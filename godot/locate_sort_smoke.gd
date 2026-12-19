extends Node

## Headless contract for deterministic Locate building sort modes
## (default ID, Name, Age, Distance) layered on the existing read-only modal.
##
## Exercises the panel directly with the deterministic 40-row fixture, an
## 8-row tie/missing-metadata fixture, and a localized-name fixture, then boots
## the real `world_placement.tscn` fixture to prove the bridge/world path stays
## read-only and photo-mode behavior is unchanged.
##
## Run with `--headless`; prints exactly:
##   LOCATE_SORT status=ok checks=<n> id=1 name=1 age=1 distance=1 filters=1 cap=1 empty=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const LocatePanel = preload("res://locate_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_LIMIT := 120
const MAX_RESULTS := 32
const FIXTURE_BASES := [
	Vector2(160.0, 180.0),
	Vector2(169.0, 125.0),
	Vector2(183.0, 153.0),
	Vector2(205.0, 112.0),
]
const FIXTURE_STARTERS := ["base:cottage", "base:cottage", "base:workshop", "base:sawmill"]
const FIXTURE_ROTATIONS := [0.0, 90.0, 180.0, 270.0]
const SORT_KEYS := [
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
	_run_synthetic_sort_checks()
	await _run_real_world_checks()
	_finish()


func _run_synthetic_sort_checks() -> void:
	var i18n = WorldI18n.new("en")
	var panel = LocatePanel.new()
	add_child(panel)
	panel.configure(i18n)
	var jumps: Array = []
	panel.jump_requested.connect(func(id: int) -> void: jumps.append(id))
	var state := _synthetic_state()
	var edge := _edge_state()

	# --- default ID exactly matches prior ascending numeric placement ids ----
	_check(panel.open(state), "id.open")
	_check(panel.sort_mode() == "id", "id.default")
	_check(panel.matched_count() == 40 and panel.total_count() == 40, "id.counts")
	_check(panel.row_count() == MAX_RESULTS and panel.hidden_count() == 8, "cap.hidden")
	var expected_id: Array = []
	for id in range(1, 33):
		expected_id.append(id)
	_check(panel.result_ids() == expected_id, "id.order_cap")
	_check(panel.filter_status_text().contains("Showing 32 of 40 matches (40 buildings)"), "cap.status")
	_check(panel.filter_status_text().contains("8 more"), "cap.overflow_text")
	_check(panel.last_reveal_instant() and is_equal_approx(panel.panel_node().modulate.a, 1.0), "reduced_motion.open")
	_check(panel.sort_label_text() == "Sort", "labels.sort_en")
	_check(
		panel.sort_chip_text("id") == "ID" and panel.sort_chip_text("name") == "Name"
		and panel.sort_chip_text("age") == "Age"
		and panel.sort_chip_text("distance") == "Distance",
		"labels.chips_en"
	)
	_check(panel.sort_chip_node("id") != null and panel.sort_chip_node("id").focus_mode == Control.FOCUS_ALL, "focus.sort_chip_focusable")
	_check(panel.sort_chip_node("id").button_pressed, "chips.id_selected")
	_check(panel.focus_ring_style_ok(), "focus.ring_ok")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "a11y.en")
	var snap: Dictionary = panel.accessibility_snapshot()
	_check(
		str(snap.get("sort_label", "")) == "Sort"
		and (snap.get("sort_chips", []) as Array).size() == 4
		and bool((snap.get("sort_chips", []) as Array)[0].get("selected", false)),
		"a11y.sort_snapshot"
	)
	_check(not panel.set_sort_mode("bogus") and panel.sort_mode() == "id", "id.reject_unknown")
	_check(panel.set_sort_mode("", false) and panel.sort_mode() == "id", "id.empty_alias")
	panel._focus_filter_chip("kind", "all", false)
	var before_focus_shift: int = panel.announce_count()
	_check(panel.handle_key(KEY_LEFT) and panel.focused_kind() == "search", "focus.left_to_search")
	_check(panel.announce_count() > before_focus_shift, "focus.announce")
	_check(panel.handle_key(KEY_TAB) and panel.focused_kind() == "kind_chip", "focus.tab_to_kind")
	_check(panel.focused_filter_code() == "all", "focus.tab_kind_all")

	# --- Name: localized display name, case-insensitive, tie-break id --------
	_check(panel.set_sort_mode("name"), "name.set")
	_check(panel.sort_mode() == "name", "name.mode")
	_check(panel.last_announcement_kind() == "sort" and panel.last_announcement().contains("Sorted by Name"), "name.announce")
	_check(panel.last_announcement().contains("32 of 40"), "name.announce_counts")
	var name_order: Array = [3, 7, 20, 35]
	for raw_id in [1, 2, 4, 5, 6, 8, 9, 10, 11, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32]:
		name_order.append(int(raw_id))
	_check(panel.result_ids() == name_order, "name.order_cap")
	_check(panel.matched_count() == 40 and panel.hidden_count() == 8, "name.counts")
	_check(panel.filter_status_text().contains("Showing 32 of 40 matches (40 buildings)") and panel.filter_status_text().contains("8 more"), "name.status")
	_check(panel.sort_chip_node("name").button_pressed and not panel.sort_chip_node("id").button_pressed, "name.chip_selected")
	_check(panel.last_reveal_instant() and is_equal_approx(panel.panel_node().modulate.a, 1.0), "reduced_motion.sort")

	# --- Age: newest era first, missing/invalid last, tie-break id -----------
	_check(panel.set_sort_mode("age"), "age.set")
	var age_order: Array = [5, 10, 15, 25, 30, 4, 9, 14, 19, 24, 29, 34, 8, 13, 18, 23, 28, 33, 38, 2, 17, 20, 22, 27, 32, 37, 1, 3, 6, 7, 11, 12]
	_check(panel.result_ids() == age_order, "age.order_cap")
	_check(panel.matched_count() == 40 and panel.hidden_count() == 8, "age.counts")
	_check(panel.last_announcement_kind() == "sort" and panel.last_announcement().contains("Sorted by Age"), "age.announce")

	# --- Distance with provided origin, nearest first, cap/overflow ----------
	var far_origin := _with_origin(state, [40.0, 0.0, 40.0])
	panel.close()
	_check(panel.open(far_origin) and panel.sort_mode() == "id", "distance.reopen_reset")
	_check(panel.set_sort_mode("distance"), "distance.set")
	_check(not panel.sort_fallback_active(), "distance.origin_present")
	var far_order: Array = []
	for id in range(40, 8, -1):
		far_order.append(id)
	_check(panel.result_ids() == far_order, "distance.order_cap")
	_check(panel.matched_count() == 40 and panel.hidden_count() == 8, "distance.counts")
	_check(panel.last_announcement_kind() == "sort" and panel.last_announcement().contains("Sorted by Distance"), "distance.announce")

	# --- Distance without metadata: honest deterministic ID fallback ----------
	panel.close()
	_check(panel.open(state) and panel.sort_mode() == "id", "fallback.open")
	_check(panel.set_sort_mode("distance"), "fallback.set")
	_check(panel.sort_fallback_active(), "fallback.active")
	_check(panel.result_ids() == expected_id, "fallback.id_order")
	_check(panel.matched_count() == 40 and panel.hidden_count() == 8, "fallback.counts")
	_check(panel.last_announcement_kind() == "sort" and panel.last_announcement().contains("Distance unavailable. ID order:"), "fallback.announce")
	# Invalid origin and an alias origin both behave deterministically.
	var bad_origin := _with_origin(state, [NAN, 0.0, 0.0])
	panel.close()
	panel.open(bad_origin)
	panel.set_sort_mode("distance", false)
	_check(panel.sort_fallback_active() and panel.result_ids() == expected_id, "fallback.invalid_origin")
	panel.close()
	var camera_origin := state.duplicate(true)
	camera_origin["camera_target"] = Vector3(40.0, 0.0, 40.0)
	panel.open(camera_origin)
	panel.set_sort_mode("distance", false)
	_check(not panel.sort_fallback_active() and panel.result_ids() == far_order, "distance.camera_target_alias")
	panel.close()
	var cursor_origin := state.duplicate(true)
	cursor_origin["cursor"] = Vector2(0.0, 0.0)
	panel.open(cursor_origin)
	panel.set_sort_mode("distance", false)
	_check(not panel.sort_fallback_active() and panel.result_ids() == expected_id, "distance.cursor_alias")
	# Refresh preserves sort mode and re-reads the updated origin while open.
	panel.refresh(far_origin)
	_check(panel.sort_mode() == "distance" and panel.result_ids() == far_order, "distance.refresh_origin")
	panel.refresh(state)
	_check(panel.sort_mode() == "distance" and panel.sort_fallback_active() and panel.result_ids() == expected_id, "distance.refresh_fallback")

	# --- Edge fixture: ties, missing/invalid age, missing centers -------------
	panel.close()
	_check(panel.open(edge), "edge.open")
	var edge_id: Array = [1, 2, 4, 5, 6, 7, 8, 9]
	_check(panel.result_ids() == edge_id, "edge.id_order")
	panel.set_sort_mode("name", false)
	_check(panel.result_ids() == [2, 5, 6, 9, 4, 1, 7, 8], "edge.name_ties")
	panel.set_sort_mode("age", false)
	_check(panel.result_ids() == [6, 2, 9, 1, 4, 5, 7, 8], "edge.age_ties_missing_last")
	panel.close()
	panel.open(_with_origin(edge, [0.0, 0.0, 0.0]))
	panel.set_sort_mode("distance", false)
	_check(panel.result_ids() == [6, 2, 5, 9, 1, 8, 4, 7], "edge.distance_ties_missing_last")
	# Missing-center rows sort last on Distance and tie-break by id.
	_check(int(panel.result_ids()[panel.result_ids().size() - 1]) == 7, "edge.distance_missing_center_last")
	# Check Age again on the edge fixture without a cap: missing/invalid last.
	panel.close()
	panel.open(edge)
	panel.set_sort_mode("age", false)
	_check(panel.result_ids().slice(6, 8) == [7, 8], "edge.age_invalid_last")
	panel.close()

	# --- Sort applies after kind/age/text filters and before the cap ----------
	var near_cottage := _with_origin(state, [7.0, 0.0, 7.0])
	panel.open(near_cottage)
	panel.set_search_text("cottage", false)
	_check(panel.result_ids() == [3, 7], "filters.id_order")
	panel.set_sort_mode("distance", false)
	_check(panel.result_ids() == [7, 3], "filters.distance_after_search")
	_check(panel.matched_count() == 2 and panel.total_count() == 40 and panel.hidden_count() == 0, "filters.distance_counts")
	panel.set_sort_mode("name", false)
	_check(panel.result_ids() == [3, 7], "filters.name_after_search")
	panel.set_sort_mode("age", false)
	_check(panel.result_ids() == [3, 7], "filters.age_after_search")
	panel.set_kind_filter("residential", false)
	panel.set_age_filter("wood", false)
	_check(panel.result_ids() == [3, 7] and panel.matched_count() == 2 and panel.hidden_count() == 0, "filters.combined_kind_age_search")
	# Cap/overflow after sorting remains honest.
	panel.clear_filters(false)
	_check(panel.sort_mode() == "age", "filters.clear_keeps_sort")
	_check(panel.result_ids() == age_order and panel.matched_count() == 40 and panel.hidden_count() == 8, "filters.clear_cap")
	_check(panel.filter_status_text().contains("Showing 32 of 40 matches (40 buildings)") and panel.filter_status_text().contains("8 more"), "filters.clear_status")
	_check(panel.set_kind_filter("residential") and panel.matched_count() == 37 and panel.row_count() == MAX_RESULTS and panel.hidden_count() == 5, "filters.kind_cap")
	var residential_age_head: Array = []
	for id in [5, 10, 15, 25, 30, 4, 9, 14, 19, 24, 29, 34, 8, 13, 18, 23, 28, 33, 38, 2, 17, 22, 27, 32, 37, 1, 3, 6, 7, 11, 16, 21]:
		residential_age_head.append(int(id))
	_check(panel.result_ids() == residential_age_head, "filters.kind_age_sorted_cap")
	panel.set_age_filter("wood", false)
	_check(panel.result_ids() == [1, 3, 6, 7, 11, 16, 21, 26, 31, 36] and panel.hidden_count() == 0, "filters.combined_order")
	panel.set_search_text("workshop", false)
	_check(panel.row_count() == 0 and panel.matched_count() == 0 and panel.empty_visible() and panel.empty_text().contains("No matches"), "filters.no_match")
	panel.clear_button().pressed.emit()
	_check(panel.search_text() == "" and panel.kind_filter() == "all" and panel.age_filter() == "all" and panel.sort_mode() == "age" and panel.row_count() == MAX_RESULTS, "filters.clear_button_restores")

	# --- Empty / no-match states stay distinct with sort controls hidden -----
	panel.close()
	_check(panel.open({"ok": false, "error_code": "bridge_test", "placements": []}), "empty.unavailable_open")
	_check(panel.row_count() == 0 and panel.empty_visible() and panel.empty_text() == "Placements unavailable: bridge_test", "empty.unavailable")
	_check(not panel.filter_bar_visible() and panel.sort_mode() == "id" and panel.focused_kind() == "close", "empty.unavailable_controls")
	_check(panel.sort_chip_node("name").disabled, "empty.sort_disabled")
	panel.close()
	panel.open({"ok": true, "open": false, "placements": []})
	_check(panel.empty_text() == "Placement store is not open.", "empty.store_closed")
	panel.close()
	panel.open({"ok": true, "open": true, "placements": []})
	_check(panel.empty_text() == "No buildings placed yet." and panel.focused_kind() == "close", "empty.city")
	panel.close()
	panel.open(edge)
	panel.set_sort_mode("name", false)
	panel.set_search_text("zzz-no-such-building", false)
	_check(
		panel.row_count() == 0 and panel.matched_count() == 0 and panel.hidden_count() == 0
		and panel.empty_visible() and not panel.rows_visible()
		and panel.empty_text() == "No matches. Clear the search to show all buildings.",
		"empty.no_match_search"
	)
	_check(panel.sort_mode() == "name" and panel.focused_kind() == "search", "empty.sort_preserved")
	panel.set_kind_filter("civic", false)
	_check(panel.empty_text() == "No matches. Clear the filters to show all buildings.", "empty.no_match_filters")
	panel.clear_filters(false)
	_check(panel.result_ids() == [2, 5, 6, 9, 4, 1, 7, 8] and panel.sort_mode() == "name", "empty.clear_restores_sorted")

	# --- Keyboard/pad/mouse sort focus ring and activation --------------------
	panel.close()
	panel.open(near_cottage)
	_check(panel.focused_kind() == "search" and panel.sort_mode() == "id", "focus.reopen_defaults")
	var tabs := 0
	while panel.focused_kind() != "sort_chip" and tabs < 40:
		panel.handle_key(KEY_TAB)
		tabs += 1
	_check(panel.focused_kind() == "sort_chip" and panel.focused_sort_code() == "id" and tabs > 0, "focus.tab_to_sort_id")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_sort_code() == "name", "focus.right_sort_name")
	_check(panel.handle_key(KEY_ENTER) and panel.sort_mode() == "name" and panel.focused_kind() == "sort_chip" and panel.focused_sort_code() == "name", "focus.enter_sort_name")
	_check(panel.last_announcement_kind() == "sort" and panel.last_announcement().contains("Sorted by Name"), "focus.sort_announce")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_sort_code() == "age", "focus.right_sort_age")
	_check(panel.handle_key(KEY_SPACE) and panel.sort_mode() == "age" and panel.focused_sort_code() == "age", "focus.space_sort_age")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_sort_code() == "distance", "focus.right_sort_distance")
	_check(panel.handle_key(KEY_A) and panel.sort_mode() == "distance" and panel.focused_sort_code() == "distance", "focus.a_sort_distance")
	_check(panel.handle_key(KEY_LEFT) and panel.focused_sort_code() == "age", "focus.left_sort_age")
	_check(panel.handle_key(KEY_A) and panel.sort_mode() == "age", "focus.a_activate_previous")
	# Search-focused A remains a text key; row-focused A jumps.
	_check(panel._focus_search(false), "focus.search_for_a")
	_check(not panel.handle_key(KEY_A), "focus.search_a_unclaimed")
	panel.set_search_text("cottage", false)
	panel.handle_key(KEY_DOWN)
	_check(panel.focused_kind() == "row" and panel.focused_id() == 3, "focus.row_for_a")
	jumps.clear()
	_check(panel.handle_key(KEY_A) and jumps == [3], "focus.a_jumps_row")
	# Pad left/right/accept and focus restore on refresh.
	_check(panel._focus_sort_chip("id", false), "pad.focus_sort_id")
	_check(panel.handle_pad("ui_right") and panel.focused_sort_code() == "name", "pad.right_sort")
	_check(panel.handle_pad("ui_accept") and panel.sort_mode() == "name" and panel.focused_sort_code() == "name", "pad.accept_sort")
	_check(panel.handle_pad("ui_right") and panel.focused_sort_code() == "age", "pad.right_age")
	_check(panel.handle_pad("ui_accept") and panel.sort_mode() == "age", "pad.accept_age")
	_check(panel.refresh(near_cottage) == 2 and panel.sort_mode() == "age" and panel.focused_sort_code() == "age", "pad.refresh_preserves_sort_focus")
	_check(panel.handle_joy_button(JOY_BUTTON_DPAD_RIGHT) and panel.focused_sort_code() == "distance", "pad.joy_right")
	_check(panel.handle_joy_button(JOY_BUTTON_A) and panel.sort_mode() == "distance", "pad.joy_a_accept")
	# Mouse press on a sort chip selects and focuses it.
	panel.sort_chip_node("name").pressed.emit()
	_check(panel.sort_mode() == "name" and panel.focused_kind() == "sort_chip" and panel.focused_sort_code() == "name", "mouse.sort_chip")
	# Selecting a sort keeps the search field focus if search owned it.
	panel._focus_search(false)
	panel.set_sort_mode("age", true)
	_check(panel.focused_kind() == "search", "focus.search_preserved_on_sort")
	# Reopen resets session-only sort to ID.
	panel.close()
	panel.open(edge)
	_check(panel.sort_mode() == "id" and panel.focused_kind() == "search", "open.resets_sort_id")
	_check(panel.handle_key(KEY_ESCAPE) and not panel.is_open(), "focus.esc_close")

	# --- EN/DE labels, localized name sort, pseudo bounds ---------------------
	panel.open(state)
	panel.set_sort_mode("name", false)
	i18n.set_locale("de")
	panel.configure(i18n)
	_check(panel.sort_label_text() == "Sortierung", "i18n.sort_label_de")
	_check(
		panel.sort_chip_text("id") == "ID" and panel.sort_chip_text("name") == "Name"
		and panel.sort_chip_text("age") == "Alter"
		and panel.sort_chip_text("distance") == "Entfernung",
		"i18n.sort_chips_de"
	)
	var snap_de: Dictionary = panel.accessibility_snapshot()
	_check(
		str(snap_de.get("sort_label", "")) == "Sortierung"
		and str((snap_de.get("sort_chips", []) as Array)[2].get("name", "")) == "Sortierung: Alter",
		"i18n.sort_a11y_de"
	)
	_check(_a11y_bounded(snap_de), "i18n.sort_a11y_de_bounds")
	_check(panel.set_sort_mode("age", true), "i18n.sort_age_de")
	_check(panel.last_announcement().contains("Sortiert nach Alter") and not panel.last_announcement().contains("!base."), "i18n.sort_announce_de")
	panel.set_search_text("zzz", true)
	_check(panel.set_sort_mode("name", true) and panel.last_announcement().contains("Keine Treffer") and not panel.last_announcement().contains("!base."), "i18n.sort_announce_empty_de")
	panel.clear_search(false)
	panel.close()
	# Localized display name sorting: EN Cottage < Kanzler, DE Kate > Kanzler.
	var localized := _localized_name_state()
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.open(localized)
	panel.set_sort_mode("name", false)
	_check(panel.result_ids() == [1, 2], "i18n.name_sort_en_localized")
	panel.close()
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.open(localized)
	panel.set_sort_mode("name", false)
	_check(panel.result_ids() == [2, 1], "i18n.name_sort_de_localized")
	panel.close()
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.open(localized)
	panel.set_sort_mode("name", false)
	_check(panel.result_ids() == [1, 2], "i18n.name_sort_en_reconfigure")
	# Pseudo-expanded strings stay bounded in the snapshot.
	i18n.set_override_table(_pseudo_table())
	panel.configure(i18n)
	var snap_pseudo: Dictionary = panel.accessibility_snapshot()
	_check(_a11y_bounded(snap_pseudo), "i18n.sort_a11y_pseudo")
	_check(str(snap_pseudo.get("sort_label", "")).length() <= A11Y_LIMIT, "i18n.sort_label_pseudo_bound")
	i18n.set_override_table({})
	panel.configure(i18n)
	_check(panel.sort_label_text() == "Sort", "i18n.pseudo_restore")
	panel.close()

	# Empty/no-match sort announcement and counters on the 40-row state.
	panel.open(state)
	panel.set_search_text("cottage", false)
	panel.clear_filters(false)
	_check(panel.focused_kind() == "search", "focus.final_search")
	panel.close()
	panel.queue_free()


func _edge_state() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"placements": [
			{"id": 6, "name": "alpha", "blueprint_id": "local:a", "kind": "residential", "age": "information", "district": "D", "settlement": "S", "settlement_id": 1, "rotation_deg": 0.0, "center": [0.0, 0.0, 0.0]},
			{"id": 2, "name": "Alpha", "blueprint_id": "local:a", "kind": "residential", "age": "modern", "district": "D", "settlement": "S", "settlement_id": 1, "rotation_deg": 0.0, "center": [3.0, 0.0, 4.0]},
			{"id": 9, "name": "ALPHA", "blueprint_id": "local:a", "kind": "residential", "age": "modern", "district": "D", "settlement": "S", "settlement_id": 1, "rotation_deg": 0.0, "center": [4.0, 0.0, 3.0]},
			{"id": 4, "name": "beta", "blueprint_id": "local:b", "kind": "industry", "age": "wood", "district": "", "settlement": "", "settlement_id": -1, "rotation_deg": 0.0, "center": []},
			{"id": 8, "name": "Gamma", "blueprint_id": "local:g", "kind": "industry", "age": "bogus", "district": "", "settlement": "", "settlement_id": -1, "rotation_deg": 0.0, "center": [0.0, 0.0, 10.0]},
			{"id": 1, "name": "Delta", "blueprint_id": "local:d", "kind": "civic", "age": "masonry", "district": "D", "settlement": "S", "settlement_id": 1, "rotation_deg": 0.0, "center": [0.0, 0.0, 10.0]},
			{"id": 7, "name": "Epsilon", "blueprint_id": "local:e", "kind": "residential", "district": "D", "settlement": "S", "settlement_id": 1, "rotation_deg": 0.0, "center": [0.0, 0.0]},
			{"id": 5, "name": "alpha", "blueprint_id": "local:a", "kind": "residential", "age": "wood", "district": "D", "settlement": "S", "settlement_id": 1, "rotation_deg": 0.0, "center": [0.0, 0.0, 5.0]},
		],
	}


func _localized_name_state() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"placements": [
			{"id": 1, "name": "", "blueprint_id": "base:cottage", "kind": "residential", "age": "wood", "district": "D", "settlement": "S", "settlement_id": 1, "rotation_deg": 0.0, "center": [0.0, 0.0, 0.0]},
			{"id": 2, "name": "Kanzler", "blueprint_id": "local:kanzler", "kind": "residential", "age": "wood", "district": "D", "settlement": "S", "settlement_id": 1, "rotation_deg": 0.0, "center": [1.0, 0.0, 0.0]},
		],
	}


func _with_origin(state: Dictionary, origin) -> Dictionary:
	var copy := state.duplicate(true)
	copy["distance_origin"] = origin
	return copy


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

	# Default ID order matches the exact prior fixture order.
	_smoke_key(KEY_F, true)
	_check(panel.is_open() and panel.sort_mode() == "id", "world.open_id")
	_check(panel.result_ids() == _fixture_ids, "world.id_order")
	var state: Dictionary = _world.locate_building_state()
	var origin = state.get("distance_origin", null)
	_check(origin is Array and (origin as Array).size() == 2 and is_finite(float(origin[0])) and is_finite(float(origin[1])), "world.distance_origin")
	# Name sort: Cottage a,b; Sawmill d; Workshop c.
	panel.set_sort_mode("name", false)
	_check(panel.result_ids() == [_fixture_ids[0], _fixture_ids[1], _fixture_ids[3], _fixture_ids[2]], "world.name_order")
	# Age sort: all wood -> id tie-break; filter combo industry+name reorders.
	panel.set_sort_mode("age", false)
	_check(panel.result_ids() == _fixture_ids, "world.age_order")
	panel.set_kind_filter("industry", false)
	panel.set_sort_mode("name", false)
	_check(panel.result_ids() == [_fixture_ids[3], _fixture_ids[2]], "world.filter_industry_name")
	panel.set_search_text("workshop", false)
	_check(panel.result_ids() == [_fixture_ids[2]] and panel.matched_count() == 1 and panel.hidden_count() == 0, "world.filter_combined")
	panel.clear_filters(false)
	# Distance sort with world-provided camera target origin.
	panel.set_sort_mode("distance", false)
	_check(not panel.sort_fallback_active(), "world.distance_active")
	var expected_distance: Array = _expected_distance_order(origin, _fixture_centers)
	_check(panel.result_ids() == expected_distance, "world.distance_order")
	_check(panel.matched_count() == 4 and panel.hidden_count() == 0, "world.distance_counts")
	# Real keyboard/pad sort chip activation and focus preservation.
	panel._focus_sort_chip("id", false)
	_smoke_key(KEY_RIGHT)
	_check(panel.focused_kind() == "sort_chip" and panel.focused_sort_code() == "name", "world.key_right_sort")
	_smoke_key(KEY_ENTER)
	_check(panel.sort_mode() == "name" and panel.focused_sort_code() == "name", "world.key_enter_sort")
	_smoke_key(KEY_RIGHT)
	_smoke_key(KEY_SPACE)
	_check(panel.sort_mode() == "age" and panel.focused_sort_code() == "age", "world.key_space_sort")
	_smoke_key(KEY_RIGHT)
	_smoke_key(KEY_A)
	_check(panel.sort_mode() == "distance" and panel.focused_sort_code() == "distance", "world.key_a_sort")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(panel.focused_sort_code() == "age", "world.pad_left_sort")
	_pad(_world, JOY_BUTTON_A)
	_check(panel.sort_mode() == "age", "world.pad_a_sort")
	_check(_world.get_viewport().gui_get_focus_owner() != null, "world.focus_present")
	# Reopen resets sort; photo mode still closes and refuses opening.
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "world.esc_close")
	_world.locate_button.pressed.emit()
	panel.set_sort_mode("name", false)
	_check(panel.sort_mode() == "name", "world.sort_before_photo")
	_check(_world._enter_photo_mode(), "world.photo_enter")
	_check(not panel.is_open() and not panel.visible, "world.photo_closed")
	_smoke_key(KEY_F, true)
	_check(not panel.is_open(), "world.photo_ctrl_f_blocked")
	_check(_world._open_locate_panel() == false, "world.photo_open_refused")
	_check(_world._exit_photo_mode(), "world.photo_exit")
	_check(panel.visible and not panel.is_open(), "world.photo_exit_state")
	_check(_world._open_locate_panel() and panel.sort_mode() == "id" and panel.result_ids() == _fixture_ids, "world.reopen_resets_id")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "world.final_close")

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


func _expected_distance_order(origin, centers: Array) -> Array:
	var rows: Array = []
	var ox := float(origin[0])
	var oz := float(origin[1])
	for index in _fixture_ids.size():
		var center: Vector2 = centers[index]
		var dx := center.x - ox
		var dz := center.y - oz
		rows.append({"id": int(_fixture_ids[index]), "d": dx * dx + dz * dz})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da := float(a.get("d", 0.0))
		var db := float(b.get("d", 0.0))
		if da != db:
			return da < db
		return int(a.get("id", 0)) < int(b.get("id", 0))
	)
	var result: Array = []
	for row in rows:
		result.append(int((row as Dictionary).get("id", -1)))
	return result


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


func _pseudo_table() -> Dictionary:
	var long_text := "«" + "Long pseudo expanded locate building text ".repeat(5) + "»"
	var table := {}
	for key in LOCATE_KEYS + SORT_KEYS:
		table[str(key)] = long_text
	return table


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close", "search", "search_placeholder",
		"search_desc", "clear", "clear_desc", "filter_status",
		"kind_label", "age_label", "sort_label",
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
			or str(snapshot.get("sort_label", "")).is_empty():
		return false
	for group in ["kind_chips", "age_chips", "sort_chips"]:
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
			"LOCATE_SORT status=ok checks=%d id=1 name=1 age=1 distance=1 filters=1 cap=1 empty=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Locate sort smoke failed: " + ", ".join(_failures))
	print("LOCATE_SORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
