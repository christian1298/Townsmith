extends Node

## Headless contract for district and settlement filters in the read-only
## Locate building modal, layered on query/kind/age filters and sort.
##
## Covers deterministic choice derivation/order/counts from structured row
## metadata (district name, settlement id/name, explicit missing/outside
## buckets), bounded choice paging/cycling, AND combination with text/kind/age
## before sort and the 32-row cap, refresh preservation, reset on open/Clear,
## distinct no-match vs empty states, focus/keyboard/pad/mouse/RTL, EN/DE and
## pseudo a11y bounds, and unchanged world checksums/save/selection/time state.
##
## Run with `--headless`; prints exactly:
##   LOCATE_DISTRICT_FILTER status=ok checks=<n> district=1 settlement=1 combo=1 sort=1 missing=1 nomatch=1 focus=1 pad=1 i18n=1 readonly=1
##   LOCATE_DISTRICT_FILTER_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const LocatePanel = preload("res://locate_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_LIMIT := 120
const MAX_RESULTS := 32
const MAX_CHOICES := 6
const PACK_DIR_NAME := "locate_district_filter_smoke_packs"
const FIXTURE_BASES := [
	Vector2(160.0, 180.0),
	Vector2(169.0, 125.0),
	Vector2(183.0, 153.0),
	Vector2(205.0, 112.0),
]
const FIXTURE_STARTERS := ["base:cottage", "base:cottage", "base:workshop", "base:sawmill"]
const FIXTURE_ROTATIONS := [0.0, 90.0, 180.0, 270.0]
const NEW_KEYS := [
	"base.ui.locate.filter.district_label",
	"base.ui.locate.filter.district_a11y_group",
	"base.ui.locate.filter.settlement_label",
	"base.ui.locate.filter.settlement_a11y_group",
	"base.ui.locate.filter.all_count",
	"base.ui.locate.filter.choice_count",
	"base.ui.locate.filter.all_districts",
	"base.ui.locate.filter.all_settlements",
	"base.ui.locate.filter.district_chip",
	"base.ui.locate.filter.settlement_chip",
	"base.ui.locate.filter.more_choices",
	"base.ui.locate.filter.more_districts",
	"base.ui.locate.filter.more_settlements",
	"base.ui.locate.filter.district_window",
	"base.ui.locate.filter.settlement_window",
]
const LOCATE_KEYS := [
	"base.ui.locate.title",
	"base.ui.locate.close",
	"base.ui.locate.close_desc",
	"base.ui.locate.subtitle",
	"base.ui.locate.hint",
	"base.ui.locate.search.label",
	"base.ui.locate.search.placeholder",
	"base.ui.locate.search.a11y_name",
	"base.ui.locate.search.a11y_desc",
	"base.ui.locate.clear",
	"base.ui.locate.clear_desc",
	"base.ui.locate.showing",
	"base.ui.locate.more",
	"base.ui.locate.filter.announce",
	"base.ui.locate.filter.announce_empty",
	"base.ui.locate.filter.all",
	"base.ui.locate.filter.kind_label",
	"base.ui.locate.filter.kind_a11y_group",
	"base.ui.locate.filter.age_label",
	"base.ui.locate.filter.age_a11y_group",
	"base.ui.locate.filter.all_kinds",
	"base.ui.locate.filter.all_ages",
	"base.ui.locate.filter.kind_chip",
	"base.ui.locate.filter.age_chip",
	"base.ui.locate.filter.chip_desc",
	"base.ui.locate.sort.label",
	"base.ui.locate.sort.a11y_group",
	"base.ui.locate.sort.id",
	"base.ui.locate.sort.name",
	"base.ui.locate.sort.age",
	"base.ui.locate.sort.distance",
	"base.ui.locate.sort.chip",
	"base.ui.locate.sort.chip_desc",
	"base.ui.locate.sort.announce",
	"base.ui.locate.sort.announce_empty",
	"base.ui.locate.sort.announce_fallback",
	"base.ui.locate.sort.announce_fallback_empty",
	"base.ui.locate.empty_city",
	"base.ui.locate.no_matches",
	"base.ui.locate.no_matches_filters",
	"base.ui.locate.age.wood",
	"base.ui.locate.age.masonry",
	"base.ui.locate.age.industrial",
	"base.ui.locate.age.modern",
	"base.ui.locate.age.information",
	"base.ui.locate.age.other",
	"base.ui.locate.store_closed",
	"base.ui.locate.unavailable",
	"base.ui.locate.opened",
	"base.ui.locate.opened_empty",
	"base.ui.locate.closed",
	"base.ui.locate.jumped",
	"base.ui.locate.jump_failed",
	"base.ui.locate.row",
	"base.ui.locate.row_desc",
	"base.ui.locate.no_district",
	"base.ui.locate.outside_settlements",
	"base.ui.locate.settlement_fallback",
	"base.ui.locate.kind.other",
	"base.ui.locate.a11y.title",
	"base.ui.locate.a11y.description",
	"base.ui.locate.a11y.live",
	"base.ui.building_detail.kind.residential",
	"base.ui.building_detail.kind.industry",
	"base.ui.building_detail.kind.civic",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _fixture_ids: Array = []
var _fixture_centers: Array = []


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
	MenuSettings.apply_reduced_motion(true)
	_run_synthetic_checks()
	await _run_real_world_checks()
	_finish()


func _run_synthetic_checks() -> void:
	var i18n = WorldI18n.new("en")
	var panel = LocatePanel.new()
	add_child(panel)
	panel.configure(i18n)
	var jumps: Array = []
	panel.jump_requested.connect(func(id: int) -> void: jumps.append(id))
	var state := _synthetic_state()
	var near := state.duplicate(true)
	near["distance_origin"] = [7.0, 0.0, 7.0]

	# --- choice derivation, deterministic order, counts, labels ------------
	_check(panel.open(state), "open.main")
	_check(panel.district_filter() == "all" and panel.settlement_filter() == "all", "open.default_all")
	_check(panel.district_label_text() == "District", "labels.district_en")
	_check(panel.settlement_label_text() == "Settlement", "labels.settlement_en")
	var d_choices: Array = panel.district_choices()
	var s_choices: Array = panel.settlement_choices()
	_check(
		d_choices.size() == 4
		and str(d_choices[0].get("code", "")) == "d:Alpha District"
		and str(d_choices[1].get("code", "")) == "d:Beta District"
		and str(d_choices[2].get("code", "")) == "d:Filler District"
		and str(d_choices[3].get("code", "")) == "none",
		"choices.district_order"
	)
	_check(
		s_choices.size() == 4
		and str(s_choices[0].get("code", "")) == "s:1"
		and str(s_choices[1].get("code", "")) == "s:2"
		and str(s_choices[2].get("code", "")) == "s:9"
		and str(s_choices[3].get("code", "")) == "outside",
		"choices.settlement_order"
	)
	_check(
		panel.district_chip_text("all") == "All (40)"
		and panel.district_chip_text("d:Alpha District") == "Alpha District (3)"
		and panel.district_chip_text("d:Beta District") == "Beta District (1)"
		and panel.district_chip_text("d:Filler District") == "Filler District (35)"
		and panel.district_chip_text("none") == "No district (1)",
		"labels.district_chips_counts"
	)
	_check(
		panel.settlement_chip_text("all") == "All (40)"
		and panel.settlement_chip_text("s:1") == "Alpha Settlement (2)"
		and panel.settlement_chip_text("s:2") == "Beta Settlement (1)"
		and panel.settlement_chip_text("s:9") == "Filler Settlement (35)"
		and panel.settlement_chip_text("outside") == "Outside settlements (2)",
		"labels.settlement_chips_counts"
	)
	_check(panel.district_overflow_node() == null and panel.settlement_overflow_node() == null, "choices.no_overflow")
	_check(
		panel.district_chip_node("all") != null
		and panel.district_chip_node("all").focus_mode == Control.FOCUS_ALL
		and panel.settlement_chip_node("all") != null
		and panel.settlement_chip_node("all").focus_mode == Control.FOCUS_ALL,
		"choices.focusable"
	)
	_check(panel.focus_ring_style_ok(), "focus.ring_style")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "a11y.en_bounds")
	var snap_en: Dictionary = panel.accessibility_snapshot()
	_check(
		str(snap_en.get("district_label", "")) == "District"
		and str(snap_en.get("settlement_label", "")) == "Settlement"
		and (snap_en.get("district_chips", []) as Array).size() == 5
		and (snap_en.get("settlement_chips", []) as Array).size() == 5
		and str(((snap_en.get("district_chips", []) as Array)[0] as Dictionary).get("name", ""))
			== "All districts (40)",
		"a11y.snapshot_groups"
	)
	_check(panel.result_ids() == _range_ids(1, 32) and panel.matched_count() == 40 and panel.hidden_count() == 8, "open.unchanged_rows")
	_check(not panel.set_district_filter("d:No Such") and not panel.set_settlement_filter("s:999"), "filter.reject_unknown")
	_check(panel.district_filter() == "all" and panel.settlement_filter() == "all", "filter.reject_keeps_all")

	# --- district-only ------------------------------------------------------
	_check(panel.set_district_filter("d:Alpha District"), "district.set_alpha")
	_check(panel.district_filter() == "d:Alpha District" and panel.result_ids() == [7, 20, 35], "district.alpha_rows")
	_check(panel.matched_count() == 3 and panel.hidden_count() == 0, "district.alpha_counts")
	_check(panel.filter_status_text() == "Showing 3 of 3 matches (40 buildings)", "district.alpha_status")
	_check(panel.district_chip_node("d:Alpha District").button_pressed, "district.chip_selected")
	_check(
		panel.district_facet_total() == 40 and int(panel.district_counts().get("d:Alpha District", -1)) == 3,
		"district.facet_counts"
	)
	_check(
		panel.settlement_facet_total() == 3
		and int(panel.settlement_counts().get("s:1", -1)) == 2
		and int(panel.settlement_counts().get("outside", -1)) == 1
		and int(panel.settlement_counts().get("s:2", -1)) == 0,
		"district.facets_other_dimension"
	)
	_check(panel.last_announcement_kind() == "filter" and panel.last_announcement().contains("3 of 3"), "district.announce")
	# Facet counts respect kind: All districts facet becomes residential-only.
	_check(panel.set_kind_filter("residential"), "combo.kind")
	_check(panel.result_ids() == [7], "combo.kind_residential")
	_check(
		panel.district_facet_total() == 37
		and int(panel.district_counts().get("d:Alpha District", -1)) == 1
		and int(panel.district_counts().get("d:Filler District", -1)) == 35
		and int(panel.district_counts().get("none", -1)) == 0,
		"combo.facet_kind"
	)
	_check(panel.district_chip_text("all") == "All (37)" and panel.district_chip_text("none") == "No district (0)", "combo.facet_text")
	panel.clear_filters(false)
	_check(panel.district_filter() == "all" and panel.settlement_filter() == "all" and panel.result_ids() == _range_ids(1, 32), "clear.resets_new")

	# --- settlement-only ----------------------------------------------------
	_check(panel.set_settlement_filter("s:2"), "settlement.set_beta")
	_check(panel.result_ids() == [3] and panel.matched_count() == 1, "settlement.beta_rows")
	_check(panel.set_settlement_filter("s:1"), "settlement.set_alpha")
	_check(panel.result_ids() == [7, 20], "settlement.alpha_rows")
	_check(panel.settlement_chip_node("s:1").button_pressed, "settlement.chip_selected")
	_check(panel.district_chip_text("d:Alpha District") == "Alpha District (2)", "settlement.district_facets")
	panel.clear_filters(false)

	# --- combined district + settlement + text/kind/age + sort -------------
	_check(panel.set_district_filter("d:Alpha District", false), "combo.set_district")
	_check(panel.set_settlement_filter("s:1", false), "combo.set_settlement")
	_check(panel.result_ids() == [7, 20], "combo.district_settlement")
	panel.set_search_text("cottage", false)
	_check(panel.result_ids() == [7], "combo.text")
	panel.set_search_text("", false)
	panel.set_kind_filter("residential", false)
	_check(panel.result_ids() == [7], "combo.kind")
	panel.set_age_filter("wood", false)
	_check(panel.result_ids() == [7], "combo.age")
	panel.set_sort_mode("age", false)
	_check(panel.result_ids() == [7], "combo.sort_preserved")
	panel.clear_filters(false)
	panel.set_district_filter("d:Alpha District", false)
	panel.set_settlement_filter("s:1", false)
	panel.set_search_text("cottage", false)
	panel.set_kind_filter("residential", false)
	panel.set_age_filter("wood", false)
	panel.set_sort_mode("name", false)
	_check(panel.result_ids() == [7] and panel.sort_mode() == "name", "combo.all_dimensions")
	_check(panel.chip_filters_active() and panel.filters_active(), "combo.active_flag")

	# --- sort runs after filters and before cap/overflow --------------------
	panel.close()
	panel.open(near)
	panel.set_district_filter("d:Alpha District", false)
	panel.set_settlement_filter("s:1", false)
	panel.set_sort_mode("distance", false)
	_check(panel.result_ids() == [7, 20], "sort.distance_after_combined_filters")
	panel.set_sort_mode("id", false)
	_check(panel.result_ids() == [7, 20], "sort.id_after_filters")
	panel.clear_filters(false)
	panel.set_district_filter("d:Filler District", false)
	panel.set_sort_mode("age", false)
	var expected_filler := _expected_age_order()
	_check(panel.matched_count() == 35 and panel.row_count() == MAX_RESULTS and panel.hidden_count() == 3, "sort.cap_counts")
	_check(panel.result_ids() == expected_filler.slice(0, MAX_RESULTS), "sort.filtered_age_cap")
	_check(
		panel.filter_status_text().contains("Showing 32 of 35 matches (40 buildings)")
		and panel.filter_status_text().contains("3 more"),
		"sort.filtered_cap_status"
	)

	# --- missing/unknown buckets + name-only/fallback settlement -----------
	panel.clear_filters(false)
	_check(panel.set_district_filter("none"), "missing.district_none")
	_check(panel.result_ids() == [12], "missing.district_none_rows")
	_check(panel.set_kind_filter("industry", false) and panel.result_ids() == [12], "missing.none_with_kind")
	panel.clear_filters(false)
	_check(panel.set_settlement_filter("outside"), "missing.settlement_outside")
	_check(panel.result_ids() == [12, 35], "missing.outside_rows")
	panel.close()
	var no_id_state := _name_only_state()
	panel.open(no_id_state)
	_check(
		panel.district_choices().size() == 3
		and str((panel.district_choices()[0] as Dictionary).get("code", "")) == "d:Alpha"
		and str((panel.district_choices()[1] as Dictionary).get("code", "")) == "d:Zeta"
		and str((panel.district_choices()[2] as Dictionary).get("code", "")) == "none",
		"missing.district_order"
	)
	_check(
		panel.settlement_choices().size() == 3
		and str((panel.settlement_choices()[0] as Dictionary).get("code", "")) == "s:7"
		and str((panel.settlement_choices()[1] as Dictionary).get("code", "")) == "sn:Uncharted"
		and str((panel.settlement_choices()[2] as Dictionary).get("code", "")) == "outside",
		"missing.settlement_id_name_order"
	)
	_check(
		panel.settlement_chip_text("s:7") == "Settlement #7 (1)"
		and panel.settlement_chip_text("sn:Uncharted") == "Uncharted (1)"
		and panel.settlement_chip_text("outside") == "Outside settlements (1)",
		"missing.settlement_labels"
	)
	_check(panel.set_settlement_filter("sn:Uncharted") and panel.result_ids() == [2], "missing.name_only_filter")
	panel.clear_filters(false)
	_check(panel.set_settlement_filter("s:7") and panel.result_ids() == [3], "missing.id_fallback_filter")
	_check(panel.set_district_filter("none") and panel.row_count() == 0, "missing.none_combined_empty")
	panel.set_settlement_filter("all", false)
	_check(panel.result_ids() == [1], "missing.none_combined")
	panel.close()

	# Long custom names stay deterministic and a11y-bounded.
	var long_state := _long_name_state()
	panel.open(long_state)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "missing.long_a11y_bounds")
	_check(panel.set_district_filter("d:" + "Long District ".repeat(8).strip_edges()), "missing.long_filterable")
	_check(panel.result_ids() == [1], "missing.long_rows")
	panel.close()

	# --- many choices: bounded chips, overflow cycle/wrap, off-window select -
	var many_state := _many_choices_state()
	panel.open(many_state)
	_check(panel.district_choices().size() == 10 and panel.settlement_choices().size() == 10, "cap.choice_totals")
	_check(panel._district_chips_row.get_child_count() == 1 + MAX_CHOICES + 1, "cap.bounded_chip_count")
	_check(panel.district_window_start() == 0 and panel.settlement_window_start() == 0, "cap.first_window")
	_check(panel.district_chip_node("d:District 00") != null and panel.district_chip_node("d:District 06") == null, "cap.first_page")
	var d_overflow := panel.district_overflow_node()
	_check(d_overflow != null and d_overflow.focus_mode == Control.FOCUS_ALL, "cap.overflow_focusable")
	_check(panel.district_chip_text("all") == "All (10)", "cap.overflow_all_count")
	_check(d_overflow != null and d_overflow.text == "+4 more", "cap.overflow_text")
	_check(panel.focus_ring_style_ok(), "cap.focus_ring")
	panel._focus_choice_overflow("district", false)
	_check(panel.handle_key(KEY_ENTER), "cap.enter_cycle")
	_check(panel.district_window_start() == 6 and panel.focused_kind() == "district_overflow", "cap.page_two")
	_check(panel.district_chip_node("d:District 06") != null and panel.district_chip_node("d:District 09") != null, "cap.page_two_chips")
	_check(panel.district_chip_node("d:District 05") == null, "cap.page_two_hidden_first")
	_check(panel.district_overflow_node().text == "+6 more", "cap.page_two_overflow_text")
	_check(panel.last_announcement_kind() == "filter" and panel.last_announcement().contains("7 to 10 of 10"), "cap.cycle_announce")
	_check(panel.handle_key(KEY_SPACE) and panel.district_window_start() == 0, "cap.space_wrap")
	_check(panel.handle_key(KEY_A) and panel.district_window_start() == 6, "cap.a_cycle")
	_check(panel.focused_kind() == "district_overflow" and panel.district_overflow_node() != null, "cap.focus_kept")
	panel._focus_choice_overflow("settlement", false)
	_check(panel.handle_pad("ui_accept") and panel.settlement_window_start() == 6, "cap.pad_cycle")
	_check(panel.settlement_chip_node("s:108") != null and panel.settlement_chip_node("s:100") == null, "cap.settlement_page_two")
	panel.clear_filters(false)
	_check(panel.district_window_start() == 0 and panel.settlement_window_start() == 0, "cap.clear_resets_windows")
	_check(panel.set_district_filter("d:District 08"), "cap.select_off_window")
	_check(panel.district_window_start() == 6 and panel.district_chip_node("d:District 08") != null, "cap.off_window_page")
	_check(panel.result_ids() == [9], "cap.off_window_rows")
	panel.clear_filters(false)
	_check(panel.set_district_filter("d:District 09", false), "cap.set_second")
	panel.set_settlement_filter("s:109", false)
	_check(panel.result_ids() == [10], "cap.combined_off_window")
	panel.close()

	# --- no-match vs empty city, honest counts ------------------------------
	panel.open(state)
	panel.set_district_filter("d:Alpha District", false)
	panel.set_kind_filter("industry", true)
	_check(
		panel.row_count() == 0 and panel.matched_count() == 0 and panel.hidden_count() == 0
		and panel.empty_visible() and not panel.rows_visible()
		and panel.empty_text() == "No matches. Clear the filters to show all buildings.",
		"nomatch.filters_state"
	)
	_check(panel.chip_filters_active() and not panel.clear_button().disabled, "nomatch.clear_enabled")
	_check(panel.filter_status_text() == "Showing 0 of 0 matches (40 buildings)", "nomatch.status_counts")
	_check(panel.last_announcement_kind() == "filter" and panel.last_announcement().contains("No matches"), "nomatch.announce")
	panel.set_search_text("cottage", false)
	_check(panel.row_count() == 0 and panel.empty_visible(), "nomatch.search_plus_filter")
	panel.clear_filters(false)
	_check(panel.result_ids() == _range_ids(1, 32) and not panel.empty_visible(), "nomatch.clear_restores")
	panel.close()
	panel.open({"ok": true, "open": true, "placements": []})
	_check(
		panel.row_count() == 0 and panel.empty_visible()
		and panel.empty_text() == "No buildings placed yet."
		and not panel.filter_bar_visible()
		and panel.focused_kind() == "close",
		"nomatch.distinct_empty_city"
	)
	panel.close()

	# --- focus ring, keyboard/pad/mouse activation, search isolation --------
	panel.open(state)
	_check(panel.focused_kind() == "search", "focus.open_search")
	_check(not panel.handle_key(KEY_A), "focus.search_a_unclaimed")
	_check(not panel.handle_key(KEY_SPACE), "focus.search_space_unclaimed")
	_check(not panel.handle_key(KEY_B), "focus.search_b_unclaimed")
	_check(not panel.handle_key(KEY_LEFT), "focus.search_left_unclaimed")
	_check(panel.district_filter() == "all", "focus.search_keys_no_filter")
	_check(panel._focus_filter_chip("age", "other", false), "focus.focus_age_other")
	_check(panel.handle_key(KEY_TAB) and panel.focused_kind() == "district_chip" and panel.focused_district_code() == "all", "focus.tab_district_all")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_district_code() == "d:Alpha District", "focus.right_district")
	_check(panel.handle_key(KEY_ENTER) and panel.district_filter() == "d:Alpha District", "focus.enter_district")
	_check(panel.focused_kind() == "district_chip" and panel.focus_owner_path() != "", "focus.district_stays")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_district_code() == "d:Beta District", "focus.right_beta")
	_check(panel.handle_key(KEY_SPACE) and panel.district_filter() == "d:Beta District", "focus.space_beta")
	_check(panel.handle_key(KEY_LEFT) and panel.focused_district_code() == "d:Alpha District", "focus.left_alpha")
	_check(panel.handle_key(KEY_A) and panel.district_filter() == "d:Alpha District", "focus.a_alpha")
	var tabs_to_settlement := 0
	while panel.focused_kind() != "settlement_chip" and tabs_to_settlement < 12:
		panel.handle_key(KEY_TAB)
		tabs_to_settlement += 1
	_check(
		panel.focused_kind() == "settlement_chip" and panel.focused_settlement_code() == "all",
		"focus.tab_settlement"
	)
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_settlement_code() == "s:1", "focus.right_settlement")
	_check(panel.handle_key(KEY_ENTER) and panel.settlement_filter() == "s:1", "focus.enter_settlement")
	_check(panel.result_ids() == [7, 20], "focus.combined_rows")
	# Refresh while open preserves filters/counts and focus.
	_check(panel.refresh(state) == 2, "refresh.rows")
	_check(
		panel.district_filter() == "d:Alpha District"
		and panel.settlement_filter() == "s:1"
		and panel.focused_kind() == "settlement_chip"
		and panel.focused_settlement_code() == "s:1",
		"refresh.preserves_filters_focus"
	)
	# Refresh with a choice removed falls back honestly to All for that dimension.
	var reduced := state.duplicate(true)
	var reduced_rows: Array = []
	for raw in reduced.get("placements", []):
		if raw is Dictionary:
			var row_district := str((raw as Dictionary).get("district", ""))
			var row_settlement := str((raw as Dictionary).get("settlement", ""))
			if row_district == "Alpha District" or row_settlement == "Alpha Settlement":
				continue
		reduced_rows.append(raw)
	reduced["placements"] = reduced_rows
	panel.refresh(reduced)
	_check(panel.settlement_filter() == "all" and panel.district_filter() == "all", "refresh.removed_choice_resets_all")
	_check(panel.set_district_filter("none") and panel.result_ids() == [12], "refresh.data_reread")
	# Pad activation and joy buttons.
	panel.clear_filters(false)
	panel.refresh(state)
	_check(panel._focus_choice_chip("district", "all", false), "pad.focus_district_all")
	_check(panel.handle_pad("ui_right") and panel.focused_district_code() == "d:Alpha District", "pad.right_district")
	_check(panel.handle_pad("ui_accept") and panel.district_filter() == "d:Alpha District", "pad.accept_district")
	_check(panel.handle_joy_button(JOY_BUTTON_DPAD_RIGHT) and panel.focused_district_code() == "d:Beta District", "pad.joy_right")
	_check(panel.handle_joy_button(JOY_BUTTON_A) and panel.district_filter() == "d:Beta District", "pad.joy_a")
	_check(panel.handle_pad("ui_cancel") and not panel.is_open(), "pad.b_close")
	# Mouse chip press selects and keeps focus.
	panel.open(state)
	panel.settlement_chip_node("s:2").pressed.emit()
	_check(
		panel.settlement_filter() == "s:2"
		and panel.focused_kind() == "settlement_chip"
		and panel.focused_settlement_code() == "s:2"
		and panel.result_ids() == [3],
		"mouse.chip_press"
	)
	# Clear button resets both new filters.
	panel.clear_button().pressed.emit()
	_check(
		panel.search_text() == "" and panel.kind_filter() == "all"
		and panel.age_filter() == "all" and panel.district_filter() == "all"
		and panel.settlement_filter() == "all" and panel.result_ids() == _range_ids(1, 32),
		"mouse.clear_resets"
	)
	# Reopen resets session-only filters/windows/focus.
	panel.set_district_filter("d:Alpha District", false)
	panel.set_settlement_filter("s:1", false)
	panel.close()
	_check(panel.open(state), "reopen.main")
	_check(
		panel.district_filter() == "all" and panel.settlement_filter() == "all"
		and panel.district_window_start() == 0 and panel.settlement_window_start() == 0
		and panel.row_count() == MAX_RESULTS and panel.focused_kind() == "search",
		"reopen.resets_filters"
	)
	# Jump/select behavior unchanged by filters.
	panel.set_district_filter("d:Alpha District", false)
	panel.set_settlement_filter("s:1", false)
	jumps.clear()
	panel._focus_search(false)
	_check(panel.handle_key(KEY_ENTER) and jumps == [7], "jump.enter_first_filtered")
	panel.handle_key(KEY_ESCAPE)
	panel.open(state)
	panel.set_district_filter("d:Alpha District", false)
	panel.set_settlement_filter("s:1", false)
	panel.handle_key(KEY_DOWN)
	_check(panel.focused_kind() == "row" and panel.focused_id() == 7, "jump.row_focus_filtered")
	_check(panel.handle_key(KEY_A) and jumps == [7, 7], "jump.a_row_filtered")

	# --- EN/DE/pseudo labels and bounds ------------------------------------
	panel.clear_filters(false)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.en_bounds_again")
	i18n.set_locale("de")
	panel.configure(i18n)
	_check(panel.district_label_text() == "Bezirk" and panel.settlement_label_text() == "Siedlung", "i18n.labels_de")
	_check(
		panel.district_chip_text("all") == "Alle (40)"
		and panel.settlement_chip_text("all") == "Alle (40)"
		and panel.district_chip_text("none") == "Kein Bezirk (1)"
		and panel.settlement_chip_text("outside") == "Außerhalb von Siedlungen (2)",
		"i18n.chips_de"
	)
	_check(panel.district_chip_node("all").accessibility_name == "Alle Bezirke (40)", "i18n.a11y_district_de")
	panel.clear_filters(false)
	_check(panel.set_district_filter("d:Alpha District"), "i18n.filter_de")
	_check(panel.last_announcement().contains("3 von 3") and not panel.last_announcement().contains("!base."), "i18n.announce_de")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.a11y_de_bounds")
	# Pseudo-expanded copy stays within the 120-char a11y bound.
	i18n.set_override_table(_pseudo_table())
	panel.configure(i18n)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.a11y_pseudo_bounds")
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	_check(panel.district_label_text() == "District" and panel.title_text() == "Locate building", "i18n.restore_en")

	# --- RTL mirroring of focus arrows/chips --------------------------------
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	panel.clear_filters(false)
	panel._focus_filter_chip("kind", "all", false)
	_check(panel.is_layout_rtl(), "rtl.flag")
	_check(panel.handle_key(KEY_LEFT) and panel.focused_filter_code() == "residential", "rtl.left_mirrors_next")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_filter_code() == "all", "rtl.right_mirrors_prev")
	panel._focus_choice_chip("district", "all", false)
	_check(panel.handle_pad("ui_left") and panel.focused_district_code() == "d:Alpha District", "rtl.pad_left_mirrors_next")
	_check(panel.handle_pad("ui_right") and panel.focused_district_code() == "all", "rtl.pad_right_mirrors_prev")
	_check(panel.handle_pad("ui_right") and panel.focused_kind() == "age_chip", "rtl.pad_right_reaches_age")
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	panel.close()
	panel.queue_free()


func _run_real_world_checks() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	if not _check(_world.locate_panel != null and _world.locate_button != null, "world.setup"):
		return
	var panel = _world.locate_panel
	if not _build_real_fixture():
		return
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)
	var placement_before := str(_world.core.world_placement_checksum())
	var construction_before := str(_world.core.construction_checksum())
	var population_before := str(_world.core.population_checksum())
	var economy_before := str(_world.core.economy_checksum())
	var services_before := str(_world.core.services_checksum())
	var utilities_before := str(_world.core.utilities_checksum())
	var roads_before := str(_world.core.road_checksum())
	var selected_before: int = _world.selected_id
	var settlement_before: int = _world.selected_settlement_id
	var paused_before: bool = _world.time_paused
	var mode_before: String = _world.mode

	_smoke_key(KEY_F, true)
	_check(panel.is_open() and panel.focused_kind() == "search", "world.open")
	_check(panel.last_reveal_instant(), "world.reduced_motion")
	_check(panel.district_filter() == "all" and panel.settlement_filter() == "all", "world.default_all")
	_check(
		panel.district_choices().size() == 3 and panel.settlement_choices().size() == 3,
		"world.choice_counts"
	)
	_check(panel.focus_ring_style_ok(), "world.focus_ring")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "world.a11y_bounds")
	var alpha_district := "d:Alpha District"
	var beta_district := "d:Beta District"
	var alpha_settlement := _fixture_settlement_code(panel, "Alpha Settlement")
	var beta_settlement := _fixture_settlement_code(panel, "Beta Settlement")
	var outside_settlement := "outside"
	_check(alpha_settlement.begins_with("s:") and beta_settlement.begins_with("s:") and alpha_settlement != beta_settlement, "world.settlement_codes")
	# District-only, settlement-only, combined, sort, text/kind/age filters.
	_check(panel.set_district_filter(alpha_district), "world.district_alpha")
	_check(panel.result_ids() == [_fixture_ids[0]] and panel.matched_count() == 1, "world.district_alpha_rows")
	panel.clear_filters(false)
	_check(panel.set_settlement_filter(beta_settlement), "world.settlement_beta")
	_check(panel.result_ids() == [_fixture_ids[1]], "world.settlement_beta_rows")
	_check(panel.set_district_filter(beta_district, false), "world.both_beta")
	_check(panel.result_ids() == [_fixture_ids[1]], "world.both_beta_rows")
	_check(panel.set_district_filter(alpha_district, false), "world.both_alpha_beta")
	_check(panel.row_count() == 0 and panel.empty_visible() and panel.empty_text().contains("Clear the filters"), "world.both_nomatch")
	panel.clear_filters(false)
	_check(panel.set_settlement_filter(outside_settlement), "world.outside")
	_check(panel.result_ids() == [_fixture_ids[2], _fixture_ids[3]], "world.outside_rows")
	panel.clear_filters(false)
	_check(panel.set_district_filter(beta_district, false), "world.filter_before_kind")
	panel.set_kind_filter("residential", false)
	_check(panel.result_ids() == [_fixture_ids[1]], "world.both_kind")
	panel.set_sort_mode("name", false)
	_check(panel.result_ids() == [_fixture_ids[1]], "world.filter_before_sort")
	# Refresh while open preserves filters; keyboard/pad activate new chips.
	var row_count: int = panel.refresh(_world.locate_building_state())
	_check(
		row_count == 1 and panel.district_filter() == beta_district
		and panel.settlement_filter() == "all" and panel.kind_filter() == "residential",
		"world.refresh_preserves"
	)
	panel.clear_filters(false)
	panel._focus_choice_chip("settlement", "all", false)
	_smoke_key(KEY_RIGHT)
	_check(panel.focused_kind() == "settlement_chip" and panel.focused_settlement_code() == alpha_settlement, "world.key_right_settlement")
	_smoke_key(KEY_ENTER)
	_check(panel.settlement_filter() == alpha_settlement and panel.result_ids() == [_fixture_ids[0]], "world.key_enter_settlement")
	# Filtered pad jump/close keeps prior jump/select/focus behavior.
	panel.set_district_filter(alpha_district, false)
	panel._focus_search(false)
	_smoke_key(KEY_DOWN)
	_check(panel.focused_kind() == "row" and panel.focused_id() == int(_fixture_ids[0]), "world.filtered_row")
	_pad(_world, JOY_BUTTON_A)
	_check(not panel.is_open(), "world.filtered_jump_closed")
	var jump: Dictionary = _world.last_locate_jump()
	_check(bool(jump.get("ok", false)) and int(jump.get("placement_id", -1)) == int(_fixture_ids[0]), "world.filtered_jump_id")
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "world.filtered_jump_focus")
	_check(_world.selected_id == selected_before and _world.selected_settlement_id == settlement_before, "world.jump_no_selection")
	# Reopen resets new filters; RTL locale mirrors root; photo mode unchanged.
	_world.locate_button.pressed.emit()
	_check(
		panel.is_open() and panel.district_filter() == "all"
		and panel.settlement_filter() == "all" and panel.kind_filter() == "all",
		"world.reopen_resets"
	)
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "world.esc_close")
	var pack_dir := _write_rtl_pack()
	if not pack_dir.is_empty():
		WorldI18n.set_language_pack_dir(pack_dir, true)
		_world.i18n.set_locale("ar")
		_check(_world.ui_direction() == "rtl", "rtl.world_direction")
		_check(panel.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl.world_locate_root")
		_world.i18n.set_locale("en")
		_check(panel.layout_direction == Control.LAYOUT_DIRECTION_LTR, "rtl.world_root_restore")
		WorldI18n.set_language_pack_dir("", true)
		_remove_dir(pack_dir)
	# Photo mode closes/refuses like before.
	_world.locate_button.pressed.emit()
	_check(panel.is_open(), "world.photo_open_before")
	_check(_world._enter_photo_mode(), "world.photo_enter")
	_check(not panel.is_open() and not panel.visible, "world.photo_closed")
	_check(_world._open_locate_panel() == false, "world.photo_refused")
	_check(_world._exit_photo_mode(), "world.photo_exit")
	_check(panel.visible and not panel.is_open(), "world.photo_exit_state")

	# Read-only: no checksum, save, selection, pause/time/mode mutation.
	var readonly_ok := true
	readonly_ok = _check(str(_world.core.world_placement_checksum()) == placement_before, "readonly.placements") and readonly_ok
	readonly_ok = _check(str(_world.core.construction_checksum()) == construction_before, "readonly.construction") and readonly_ok
	readonly_ok = _check(str(_world.core.population_checksum()) == population_before, "readonly.population") and readonly_ok
	readonly_ok = _check(str(_world.core.economy_checksum()) == economy_before, "readonly.economy") and readonly_ok
	readonly_ok = _check(str(_world.core.services_checksum()) == services_before, "readonly.services") and readonly_ok
	readonly_ok = _check(str(_world.core.utilities_checksum()) == utilities_before, "readonly.utilities") and readonly_ok
	readonly_ok = _check(str(_world.core.road_checksum()) == roads_before, "readonly.roads") and readonly_ok
	readonly_ok = _check(FileAccess.file_exists(save_path) == save_existed_before, "readonly.no_save") and readonly_ok
	readonly_ok = _check(_world.selected_id == selected_before, "readonly.selected_id") and readonly_ok
	readonly_ok = _check(_world.selected_settlement_id == settlement_before, "readonly.selected_settlement") and readonly_ok
	readonly_ok = _check(_world.time_paused == paused_before, "readonly.time_paused") and readonly_ok
	readonly_ok = _check(_world.mode == mode_before, "readonly.mode") and readonly_ok
	readonly_ok = _check(not get_tree().paused, "readonly.tree_not_paused") and readonly_ok
	_check(readonly_ok, "marker.readonly")


func _fixture_settlement_code(panel, name: String) -> String:
	for raw in panel.settlement_choices():
		var entry: Dictionary = raw
		if str(entry.get("name", "")) == name and str(entry.get("code", "")).begins_with("s:"):
			return str(entry.get("code", ""))
	return ""


func _range_ids(from_id: int, to_id: int) -> Array:
	var result: Array = []
	for id in range(from_id, to_id + 1):
		result.append(id)
	return result


func _expected_age_order() -> Array:
	var ages := ["wood", "masonry", "industrial", "modern", "information"]
	var ranks := {"wood": 1, "masonry": 2, "industrial": 3, "modern": 4, "information": 5}
	var rows: Array = []
	for id in range(1, 41):
		if id in [3, 7, 12, 20, 35]:
			continue
		var rank := int(ranks[ages[(id - 1) % ages.size()]])
		if id == 39 or id == 40:
			rank = 0
		rows.append({"id": id, "rank": rank})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.get("rank", 0)) != int(b.get("rank", 0)):
			return int(a.get("rank", 0)) > int(b.get("rank", 0))
		return int(a.get("id", 0)) < int(b.get("id", 0))
	)
	var result: Array = []
	for row in rows:
		result.append(int((row as Dictionary).get("id", -1)))
	return result


func _synthetic_state() -> Dictionary:
	var placements: Array = []
	var ages := ["wood", "masonry", "industrial", "modern", "information"]
	for id in range(40, 0, -1):
		var item := {
			"id": id,
			"name": "Tent",
			"blueprint_id": "base:tent",
			"kind": "residential",
			"age": ages[(id - 1) % ages.size()],
			"district": "Filler District",
			"settlement": "Filler Settlement",
			"settlement_id": 9,
			"rotation_deg": 0.0,
			"center": [float(id), 0.0, float(id)],
		}
		if id == 3:
			item["name"] = "Cottage"
			item["blueprint_id"] = "base:cottage"
			item["kind"] = "residential"
			item["age"] = "wood"
			item["district"] = "Beta District"
			item["settlement"] = "Beta Settlement"
			item["settlement_id"] = 2
			item["rotation_deg"] = 180.0
		elif id == 7:
			item["name"] = "Cottage"
			item["blueprint_id"] = "base:cottage"
			item["kind"] = "residential"
			item["age"] = "wood"
			item["district"] = "Alpha District"
			item["settlement"] = "Alpha Settlement"
			item["settlement_id"] = 1
			item["rotation_deg"] = 90.0
		elif id == 12:
			item["name"] = "Workshop"
			item["blueprint_id"] = "base:workshop"
			item["kind"] = "industry"
			item["age"] = "wood"
			item["district"] = ""
			item["settlement"] = ""
			item["settlement_id"] = -1
			item["rotation_deg"] = 270.0
		elif id == 20:
			item["name"] = "Custom Hall"
			item["blueprint_id"] = "local:custom_hall"
			item["kind"] = "civic"
			item["age"] = "masonry"
			item["district"] = "Alpha District"
			item["settlement"] = "Alpha Settlement"
			item["settlement_id"] = 1
			item["rotation_deg"] = 0.0
		elif id == 35:
			item["name"] = "Mystery Shed"
			item["blueprint_id"] = "local:mystery"
			item["kind"] = "mystery_kind"
			item.erase("age")
			item["district"] = "Alpha District"
			item["settlement"] = ""
			item["settlement_id"] = -1
			item["rotation_deg"] = 0.0
		elif id == 39:
			item["age"] = 17
		elif id == 40:
			item["age"] = "bogus_age"
		placements.append(item)
	placements.append("malformed-row")
	return {"ok": true, "open": true, "placements": placements}


func _name_only_state() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"placements": [
			{"id": 1, "name": "Tent", "blueprint_id": "base:tent", "kind": "residential", "age": "wood", "district": "", "settlement": "", "settlement_id": -1, "rotation_deg": 0.0, "center": [1.0, 0.0, 1.0]},
			{"id": 2, "name": "Tent", "blueprint_id": "base:tent", "kind": "residential", "age": "wood", "district": "Zeta", "settlement": "Uncharted", "settlement_id": -1, "rotation_deg": 0.0, "center": [2.0, 0.0, 2.0]},
			{"id": 3, "name": "Tent", "blueprint_id": "base:tent", "kind": "residential", "age": "wood", "district": "Alpha", "settlement": "", "settlement_id": 7, "rotation_deg": 0.0, "center": [3.0, 0.0, 3.0]},
		],
	}


func _long_name_state() -> Dictionary:
	var long_district := "Long District ".repeat(8).strip_edges()
	return {
		"ok": true,
		"open": true,
		"placements": [
			{"id": 1, "name": "Tent", "blueprint_id": "base:tent", "kind": "residential", "age": "wood", "district": long_district, "settlement": "A Very Long Settlement Name ".repeat(5).strip_edges(), "settlement_id": 4, "rotation_deg": 0.0, "center": [1.0, 0.0, 1.0]},
		],
	}


func _many_choices_state() -> Dictionary:
	var placements: Array = []
	for index in range(10):
		var id := index + 1
		placements.append({
			"id": id,
			"name": "Tent",
			"blueprint_id": "base:tent",
			"kind": "residential",
			"age": "wood",
			"district": "District %02d" % index,
			"settlement": "Settlement %02d" % index,
			"settlement_id": 100 + index,
			"rotation_deg": 0.0,
			"center": [float(id), 0.0, float(id)],
		})
	return {"ok": true, "open": true, "placements": placements}


func _build_real_fixture() -> bool:
	var fails_before := _failures.size()
	if not _check(_world._refresh_starter_order(), "fixture.starter_order"):
		return false
	for index in FIXTURE_STARTERS.size():
		var starter_id: String = str(FIXTURE_STARTERS[index])
		var blueprint: Dictionary = _world.core.starter_blueprint(SEED, starter_id)
		if not _check(bool(blueprint.get("ok", false)), "fixture.blueprint_%s" % starter_id):
			return false
		var path := str(blueprint.get("path", ""))
		var rotation := float(FIXTURE_ROTATIONS[index])
		var spot := _find_spot(path, FIXTURE_BASES[index], rotation)
		if not _check(not is_nan(spot.x), "fixture.spot_%d" % index):
			return false
		var placed: Dictionary = _world.core.world_place_blueprint(
			SEED, path, spot.x, spot.y, rotation
		)
		if not _check(
			bool(placed.get("ok", false)),
			"fixture.place_%d:%s" % [index, str(placed.get("error_code", ""))]
		):
			return false
		var placement: Dictionary = placed.get("placement", {})
		var id := int((placement as Dictionary).get("id", -1))
		if not _check(id >= 0, "fixture.id_%d" % index):
			return false
		_fixture_ids.append(id)
		_fixture_centers.append(_placement_center(id))
	var sorted_ids: Array = _fixture_ids.duplicate()
	sorted_ids.sort()
	if not _check(sorted_ids == _fixture_ids, "fixture.ids_ascending"):
		return false
	if not _check(_world.core.construction_add_materials(100000), "fixture.materials"):
		return false
	for _step in range(6):
		_world.core.construction_tick(3600.0)
	var c_a: Vector2 = _fixture_centers[0]
	var c_b: Vector2 = _fixture_centers[1]
	var found_a: Dictionary = _world.core.settlement_found(
		SEED, "Alpha Settlement", "player", roundi(c_a.x), roundi(c_a.y), 16
	)
	var found_b: Dictionary = _world.core.settlement_found(
		SEED, "Beta Settlement", "player", roundi(c_b.x), roundi(c_b.y), 16
	)
	if not _check(bool(found_a.get("ok", false)), "fixture.settlement_a"):
		return false
	if not _check(bool(found_b.get("ok", false)), "fixture.settlement_b"):
		return false
	var policy_a: Dictionary = _world.core.district_policy_create(
		SEED, "Alpha District", c_a.x, c_a.y, 16.0, 1.0, 1.0, true, PackedStringArray()
	)
	var policy_b: Dictionary = _world.core.district_policy_create(
		SEED, "Beta District", c_b.x, c_b.y, 16.0, 1.0, 1.0, true, PackedStringArray()
	)
	if not _check(bool(policy_a.get("ok", false)), "fixture.policy_a"):
		return false
	if not _check(bool(policy_b.get("ok", false)), "fixture.policy_b"):
		return false
	return _failures.size() == fails_before


func _find_spot(path: String, base: Vector2, rotation: float) -> Vector2:
	for ring in range(0, 17):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(base.x + float(dx) * 4.0, base.y + float(dz) * 4.0)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, path, candidate.x, candidate.y, rotation
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(NAN, NAN)


func _placement_center(id: int) -> Vector2:
	var state: Dictionary = _world.core.world_placements()
	for raw in state.get("placements", []):
		if not (raw is Dictionary):
			continue
		var placement: Dictionary = raw
		if int(placement.get("id", -1)) != id:
			continue
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		if center.size() >= 3:
			return Vector2(float(center[0]), float(center[2]))
	return Vector2(NAN, NAN)


func _write_rtl_pack() -> String:
	var dir := OS.get_user_data_dir().path_join(PACK_DIR_NAME)
	_remove_dir(dir)
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return ""
	var path := dir.path_join("ar.json")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_string(JSON.stringify({
		"code": "ar",
		"name": "RTL smoke",
		"version": 1,
		"direction": "rtl",
		"keys": {"base.ui.locate.title": "RTL Locate"},
	}))
	file.close()
	return dir


func _remove_dir(path: String) -> void:
	if path.is_empty() or not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		if not dir.current_is_dir():
			dir.remove(name)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _pseudo_table() -> Dictionary:
	var long_text := "«" + "Long pseudo expanded locate building text ".repeat(5) + "»"
	var table := {}
	for key in LOCATE_KEYS + NEW_KEYS:
		table[str(key)] = long_text
	return table


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close", "search", "search_placeholder",
		"search_desc", "clear", "clear_desc", "filter_status",
		"kind_label", "age_label", "district_label", "settlement_label",
		"sort_label", "district_overflow", "settlement_overflow",
	]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	if str(snapshot.get("title", "")).is_empty() \
			or str(snapshot.get("panel", "")).is_empty() \
			or str(snapshot.get("description", "")).is_empty() \
			or str(snapshot.get("hint", "")).is_empty() \
			or str(snapshot.get("close", "")).is_empty() \
			or str(snapshot.get("search", "")).is_empty() \
			or str(snapshot.get("search_placeholder", "")).is_empty() \
			or str(snapshot.get("search_desc", "")).is_empty() \
			or str(snapshot.get("clear", "")).is_empty() \
			or str(snapshot.get("clear_desc", "")).is_empty() \
			or str(snapshot.get("kind_label", "")).is_empty() \
			or str(snapshot.get("age_label", "")).is_empty() \
			or str(snapshot.get("district_label", "")).is_empty() \
			or str(snapshot.get("settlement_label", "")).is_empty() \
			or str(snapshot.get("sort_label", "")).is_empty():
		return false
	for group in ["kind_chips", "age_chips", "district_chips", "settlement_chips", "sort_chips"]:
		var chips: Array = snapshot.get(group, [])
		if not (chips is Array) or chips.is_empty():
			return false
		for raw_chip in chips:
			var chip: Dictionary = raw_chip
			for field in ["text", "name", "description"]:
				var value := str(chip.get(field, ""))
				if value.length() > A11Y_LIMIT or value.contains("!base."):
					return false
			if str(chip.get("text", "")).is_empty() \
					or str(chip.get("name", "")).is_empty() \
					or str(chip.get("description", "")).is_empty():
				return false
	for raw in snapshot.get("rows", []):
		var entry: Dictionary = raw
		for field in ["name", "description", "text"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty():
			return false
	return true


func _smoke_key(code: int, ctrl: bool = false, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	_world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _finish() -> void:
	MenuSettings.apply_reduced_motion(false)
	if _failures.is_empty():
		print(
			"LOCATE_DISTRICT_FILTER status=ok checks=%d district=1 settlement=1 combo=1 sort=1 missing=1 nomatch=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		print("LOCATE_DISTRICT_FILTER_SMOKE status=ok")
		get_tree().quit(0)
		return
	push_error("Locate district filter smoke failed: " + ", ".join(_failures))
	print("LOCATE_DISTRICT_FILTER status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
