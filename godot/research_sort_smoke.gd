extends Node

## Headless contract for deterministic sort modes in the Ctrl+R research tree
## modal (docs/61, docs/102).
##
## Drives the real ResearchPanel, world scene, and bridge:
##   - Default preserves the exact unfiltered age-grouped age/cost/id order,
##     group headers, copy/export text, and session reset on open;
##   - Name (localized case-insensitive), Status (available, completed,
##     age_locked, prerequisites_missing, not_enough_points), Cost (ascending),
##     and Age (age rank, cost, id) sort after search/status filters and hide
##     age groups for flat non-default modes;
##   - deterministic id tie-breakers for equal names, statuses, costs, and
##     ages, independent of payload order and repeated refreshes;
##   - Copy/Export TSV order matches the displayed sorted model rows while
##     remaining the full modeled tree independent of search/status filters;
##   - focusable sort chips with focus ring, Tab/Shift+Tab, Left/Right,
##     Enter/Space/A, mouse press, pad D-pad/A, RTL mirroring, typed-key
##     isolation in search, Esc/B close, and session state;
##   - EN/DE labels/indicator/announcements/hints differ without raw keys and
##     pseudo-expanded a11y/status/live copy stays bounded <=120 chars;
##   - read-only: sorting never mutates bridge stores, checksums, or saves.
##
## Run with `--headless`; prints exactly:
##   RESEARCH_SORT status=ok checks=<n> name=1 status=1 cost=1 age=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const ResearchPanel = preload("res://research_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")

const A11Y_LIMIT := 120
const EXPECTED_ROWS := 14
const SEED := 2026
const EXPORT_PATH := "user://research_sort_smoke.tsv"
const SORT_ORDER := ["default", "name", "status", "cost", "age"]
const SORT_I18N_KEYS := [
	"base.ui.research.sort.label",
	"base.ui.research.sort.a11y_name",
	"base.ui.research.sort.a11y_desc",
	"base.ui.research.sort.default",
	"base.ui.research.sort.name",
	"base.ui.research.sort.status",
	"base.ui.research.sort.cost",
	"base.ui.research.sort.age",
	"base.ui.research.sort.chip_a11y",
	"base.ui.research.sort.chip_desc",
	"base.ui.research.sort.indicator",
	"base.ui.research.sort.announce",
	"base.ui.research.sort.announce_empty",
	"base.ui.research.hint_sort",
]
const DEFAULT_ORDER := [
	"construction.timber_frame", "industry.farming", "utilities.well",
	"utilities.aqueduct", "construction.masonry", "services.school",
	"industry.factory", "construction.concrete", "utilities.power",
	"construction.steel", "services.hospital", "utilities.solar",
	"services.university", "construction.composite",
]
const NAME_ORDER := [
	"utilities.aqueduct", "utilities.well", "construction.composite",
	"industry.farming", "industry.factory", "services.hospital",
	"construction.masonry", "utilities.power", "construction.concrete",
	"services.school", "utilities.solar", "construction.steel",
	"construction.timber_frame", "services.university",
]
const STATUS_ORDER := [
	"construction.timber_frame", "industry.farming", "utilities.well",
	"construction.composite", "construction.concrete",
	"construction.masonry", "construction.steel", "industry.factory",
	"services.hospital", "services.school", "services.university",
	"utilities.aqueduct", "utilities.power", "utilities.solar",
]
const COST_ORDER := [
	"construction.timber_frame", "industry.farming", "utilities.well",
	"utilities.aqueduct", "construction.masonry", "services.school",
	"industry.factory", "construction.concrete", "utilities.power",
	"construction.steel", "services.hospital", "utilities.solar",
	"services.university", "construction.composite",
]
const TIE_DEFAULT := [
	"test.alpha", "test.beta", "test.zeta", "test.gamma",
	"test.delta", "test.epsilon", "test.eta",
]
const TIE_NAME := [
	"test.beta", "test.delta", "test.epsilon", "test.eta",
	"test.gamma", "test.alpha", "test.zeta",
]
const TIE_STATUS := [
	"test.alpha", "test.beta", "test.zeta", "test.gamma",
	"test.delta", "test.epsilon", "test.eta",
]
const TIE_COST := [
	"test.gamma", "test.alpha", "test.beta", "test.delta",
	"test.epsilon", "test.eta", "test.zeta",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _panel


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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_world.reset_notification_history()

	_panel = _world.research_panel
	if not _check(_panel != null, "setup.panel"):
		_restore_and_report()
		return
	if not _check(not _panel.is_open(), "setup.closed"):
		_restore_and_report()
		return

	var state0: Dictionary = _world.core.research_state(SEED)
	_check(bool(state0.get("ok", false)), "baseline.state_ok")
	_check(int(state0.get("node_count", 0)) == EXPECTED_ROWS, "baseline.tree_14")
	var placement_before := str(_world.core.world_placement_checksum())
	var construction_before := str(_world.core.construction_checksum())
	var population_before := str(_world.core.population_checksum())
	var economy_before := str(_world.core.economy_checksum())
	var services_before := str(_world.core.services_checksum())
	var utilities_before := str(_world.core.utilities_checksum())
	var research_before := str(_world.core.research_checksum())
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)

	# --- open: default preserves the exact age-grouped tree ----------------
	_world._build_pad.grab_focus()
	_smoke_key(KEY_R, true)
	await get_tree().process_frame
	_check(_panel.is_open(), "open.ctrl_r")
	_check(_panel.sort_mode() == "default", "default.mode")
	_check(not _panel.sort_active(), "default.inactive")
	_check(_panel.row_count() == EXPECTED_ROWS, "default.rows_14")
	_check(_panel.row_ids() == DEFAULT_ORDER, "default.order")
	_check(_panel.group_ids() == [
		"wood", "masonry", "industrial", "modern", "information",
	], "default.groups")
	_check(_panel.group_labels()[0] == "Wood (3)", "default.group_label")
	_check(_panel.sort_chip_ids() == SORT_ORDER, "default.chip_order")
	_check(_panel.sort_label_text() == "Sort", "default.label")
	_check(_panel.sort_indicator_text() == "Order: Default", "default.indicator")
	_check(
		_panel.sort_chip_text("default") == "Default"
			and _panel.sort_chip_text("name") == "Name"
			and _panel.sort_chip_text("status") == "Status"
			and _panel.sort_chip_text("cost") == "Cost"
			and _panel.sort_chip_text("age") == "Age",
		"default.chip_labels"
	)
	_check(_panel.sort_chip_selected("default"), "default.chip_selected")
	_check(not _panel.sort_chip_selected("name"), "default.chip_unselected")
	for code in SORT_ORDER:
		var chip: Button = _panel.sort_chip_node(str(code))
		_check(chip != null and chip.focus_mode == Control.FOCUS_ALL, "default.chip_focus_%s" % str(code))
	_check(_panel.focus_ring_style_ok(), "default.focus_ring")
	_check(_panel.filter_bar_visible(), "default.filter_bar")
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == DEFAULT_ORDER[0], "default.focus_first")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "default.a11y_bounds")
	var default_export_text: String = _panel.export_text()
	var default_export_ids: Array = _export_ids(_panel)
	_check(default_export_ids == DEFAULT_ORDER, "default.export_order")
	_check(default_export_text.begins_with("# Research tree — Age Wood"), "default.export_summary")
	var default_copy: Dictionary = _panel.copy_research()
	_check(
		bool(default_copy.get("ok", false))
			and str(default_copy.get("text", "")) == default_export_text
			and int(default_copy.get("rows", -1)) == EXPECTED_ROWS,
		"default.copy_matches_export"
	)
	_check(not _panel.select_sort("bogus"), "default.reject_unknown")
	_check(_panel.sort_mode() == "default", "default.unknown_unchanged")

	# --- Name: localized case-insensitive ascending, id tie-break -----------
	_check(_panel.select_sort("name"), "name.set")
	_check(_panel.sort_mode() == "name" and _panel.sort_active(), "name.mode")
	_check(_panel.row_ids() == NAME_ORDER, "name.order")
	_check(_panel.group_ids().is_empty() and _panel.group_labels().is_empty(), "name.flat_no_groups")
	_check(_panel.sort_chip_selected("name") and not _panel.sort_chip_selected("default"), "name.selected")
	_check(_panel.sort_indicator_text() == "Order: Name", "name.indicator")
	_check(_panel.last_announcement_kind() == "sort", "name.announce_kind")
	_check(
		_panel.last_announcement()
			== "Sorted by Name. Showing 14 of 14 technologies.",
		"name.announce_text"
	)
	_check(_panel.last_announcement().length() <= A11Y_LIMIT, "name.announce_bounded")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "name.a11y_bounds")

	# --- Copy/Export TSV order matches sorted rows -------------------------
	var name_export_ids: Array = _export_ids(_panel)
	var name_export_text: String = _panel.export_text()
	_check(name_export_ids == NAME_ORDER, "export.name_order")
	_check(name_export_ids == _panel.row_ids(), "export.matches_displayed")
	_check(name_export_text != default_export_text, "export.changed_with_sort")
	_check(
		name_export_text.contains(
			"utilities.aqueduct\tAqueducts\tMasonry\tAge locked"
		),
		"export.name_first_row"
	)
	var name_copy: Dictionary = _panel.copy_research()
	_check(
		bool(name_copy.get("ok", false))
			and str(name_copy.get("text", "")) == name_export_text
			and int(name_copy.get("rows", -1)) == EXPECTED_ROWS
			and not bool(name_copy.get("filtered", true)),
		"export.copy_matches_sorted"
	)
	var export_path_abs := ProjectSettings.globalize_path(EXPORT_PATH)
	if FileAccess.file_exists(export_path_abs):
		DirAccess.remove_absolute(export_path_abs)
	var name_export: Dictionary = _panel.export_research(EXPORT_PATH)
	_check(
		bool(name_export.get("ok", false))
			and str(name_export.get("text", "")) == name_export_text
			and FileAccess.file_exists(export_path_abs)
			and FileAccess.get_file_as_string(export_path_abs) == name_export_text,
		"export.file_sorted"
	)
	_check(
		bool(_panel.export_within_bounds()) and _panel.export_limits().get("rows", -1) == 1024,
		"export.caps_after_sort"
	)
	if FileAccess.file_exists(export_path_abs):
		DirAccess.remove_absolute(export_path_abs)

	# --- filter + sort: filters first, then deterministic sort --------------
	_panel.set_search_text("timber", true)
	_check(
		_panel.row_ids() == ["construction.masonry", "construction.timber_frame"],
		"filter.search_then_name"
	)
	_check(_panel.group_ids().is_empty(), "filter.sorted_no_groups")
	_check(_panel.filter_status_text() == "2 of 14 technologies", "filter.result_count")
	_panel.set_status_filter("locked", true)
	_check(_panel.row_ids() == ["construction.masonry"], "filter.status_locked_name")
	_panel.set_status_filter("available", true)
	_check(_panel.row_ids() == ["construction.timber_frame"], "filter.status_available_name")
	_check(_panel.status_chip_counts() == {
		"all": 14, "available": 3, "completed": 0, "locked": 11,
	}, "filter.counts_all_nodes")
	_check(
		_panel.export_rows().size() == EXPECTED_ROWS
			and _export_ids(_panel) == NAME_ORDER,
		"filter.export_full_tree_sorted"
	)
	_panel.set_status_filter("all", false)
	_panel.clear_search(false)
	_check(_panel.row_ids() == NAME_ORDER, "filter.restored_name_order")
	_panel.set_status_filter("available", true)
	_panel.select_sort("cost")
	_check(
		_panel.row_ids() == [
			"construction.timber_frame", "industry.farming", "utilities.well",
		],
		"filter.available_cost_order"
	)
	_panel.set_status_filter("all", false)

	# --- Status: available, completed, age_locked, prereq, points ----------
	_check(_panel.select_sort("status"), "status.set")
	_check(_panel.sort_mode() == "status", "status.mode")
	_check(_panel.row_ids() == STATUS_ORDER, "status.order")
	_check(_panel.sort_indicator_text() == "Order: Status", "status.indicator")
	_check(
		_panel.last_announcement()
			== "Sorted by Status. Showing 14 of 14 technologies.",
		"status.announce"
	)
	var status_rank_ok := true
	var previous_rank := -1
	for raw_id in _panel.row_ids():
		var rank := _status_rank(_panel.row_status_code(str(raw_id)))
		if rank < previous_rank:
			status_rank_ok = false
		previous_rank = rank
	_check(status_rank_ok, "status.monotonic_rank")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "status.a11y_bounds")

	# --- Cost: ascending cost, id tie-break --------------------------------
	_check(_panel.select_sort("cost"), "cost.set")
	_check(_panel.sort_mode() == "cost", "cost.mode")
	_check(_panel.row_ids() == COST_ORDER, "cost.order")
	_check(_panel.sort_indicator_text() == "Order: Cost", "cost.indicator")
	_check(
		_panel.last_announcement()
			== "Sorted by Cost. Showing 14 of 14 technologies.",
		"cost.announce"
	)
	_check(_panel.row_cost_text("construction.timber_frame") == "20", "cost.first_20")
	_check(_panel.row_cost_text("construction.composite") == "9,000", "cost.last_9000")
	_check(_export_ids(_panel) == COST_ORDER, "cost.export_order")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "cost.a11y_bounds")

	# --- Age: age rank/cost/id order, flat non-default presentation --------
	_check(_panel.select_sort("age"), "age.set")
	_check(_panel.sort_mode() == "age", "age.mode")
	_check(_panel.row_ids() == DEFAULT_ORDER, "age.order")
	_check(_panel.group_ids().is_empty(), "age.flat_no_groups")
	_check(_panel.sort_indicator_text() == "Order: Age", "age.indicator")
	_check(
		_panel.last_announcement()
			== "Sorted by Age. Showing 14 of 14 technologies.",
		"age.announce"
	)
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "age.a11y_bounds")

	# --- Default restore: exact legacy groups/order/export ------------------
	_check(_panel.select_sort("default"), "default.restore_set")
	_check(_panel.sort_mode() == "default", "default.restored_mode")
	_check(_panel.row_ids() == DEFAULT_ORDER, "default.restored_order")
	_check(_panel.group_ids() == [
		"wood", "masonry", "industrial", "modern", "information",
	], "default.restored_groups")
	_check(_panel.group_labels()[0] == "Wood (3)", "default.restored_group_label")
	_check(_panel.export_text() == default_export_text, "default.restored_export")
	_check(_panel.last_announcement_kind() == "sort", "default.announce_kind")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "default.restored_a11y")

	# --- refresh preserves sort mode; open resets to Default ----------------
	_panel.select_sort("cost", false)
	_world._refresh_research_panel()
	_check(_panel.sort_mode() == "cost", "refresh.sort_preserved")
	_check(_panel.row_ids() == COST_ORDER, "refresh.sorted_rows")
	_check(_panel.select_sort("name", false), "focus.name_before_close")
	_smoke_key(KEY_ESCAPE)
	_check(not _panel.is_open(), "close.esc")
	_world._build_pad.grab_focus()
	_smoke_key(KEY_R, true)
	await get_tree().process_frame
	_check(_panel.is_open(), "reopen.ctrl_r")
	_check(_panel.sort_mode() == "default", "reopen.sort_reset")
	_check(_panel.row_ids() == DEFAULT_ORDER, "reopen.default_order")
	_check(_panel.group_labels()[0] == "Wood (3)", "reopen.groups_restored")
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == DEFAULT_ORDER[0], "reopen.focus_first")

	# --- focus ring: Tab/Shift+Tab, Left/Right, activation, RTL -------------
	_check(_panel._focus_sort_chip("default", false), "focus.sort_default")
	_check(
		_panel.focused_kind() == "sort_chip"
			and _panel.focused_sort_chip() == "default"
			and _focus_is(_panel.sort_chip_node("default")),
		"focus.sort_owner"
	)
	_check(_panel.hint_text().contains("sort"), "focus.sort_hint")
	_smoke_key(KEY_RIGHT)
	_check(_panel.focused_sort_chip() == "name", "focus.right_name")
	_check(_panel.sort_mode() == "default", "focus.move_does_not_apply")
	_smoke_key(KEY_LEFT)
	_check(_panel.focused_sort_chip() == "default", "focus.left_default")
	_smoke_key(KEY_ENTER)
	_check(_panel.sort_mode() == "default", "focus.enter_apply_default")
	_smoke_key(KEY_RIGHT)
	_smoke_key(KEY_ENTER)
	_check(_panel.sort_mode() == "name", "focus.enter_apply_name")
	_check(
		_panel.focused_kind() == "sort_chip"
			and _panel.focused_sort_chip() == "name",
		"focus.kept_after_sort"
	)
	_smoke_key(KEY_RIGHT)
	_smoke_key(KEY_SPACE)
	_check(_panel.sort_mode() == "status", "focus.space_apply_status")
	_smoke_key(KEY_RIGHT)
	_smoke_key(KEY_A)
	_check(_panel.sort_mode() == "cost", "focus.a_apply_cost")
	_smoke_key(KEY_END)
	_check(_panel.focused_sort_chip() == "age", "focus.end_age")
	_smoke_key(KEY_HOME)
	_check(_panel.focused_sort_chip() == "default", "focus.home_default")
	_smoke_key(KEY_TAB, false, true)
	_check(
		_panel.focused_kind() == "status_chip"
			and _panel.focused_chip() == "locked",
		"focus.shift_tab_to_status"
	)
	_smoke_key(KEY_TAB)
	_check(
		_panel.focused_kind() == "sort_chip"
			and _panel.focused_sort_chip() == "default",
		"focus.tab_from_status_to_sort"
	)
	for _i in 5:
		_smoke_key(KEY_TAB)
	_check(
		_panel.focused_kind() == "row" and _panel.focused_id() == _panel.row_ids()[0],
		"focus.tab_sort_to_row"
	)
	# Mouse press works on a sort chip.
	var age_chip: Button = _panel.sort_chip_node("age")
	age_chip.pressed.emit()
	_check(_panel.sort_mode() == "age", "focus.mouse_press_age")
	_check(_panel.sort_chip_selected("age"), "focus.mouse_selected_age")
	# RTL mirroring across sort chips.
	_check(_panel._focus_sort_chip("name", false), "rtl.seed_name")
	_panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await get_tree().process_frame
	_check(_panel.is_layout_rtl(), "rtl.layout")
	var panel_rect: Rect2 = _panel.panel_node().get_global_rect()
	var rtl_ok := true
	for control in [
		_panel.sort_chip_node("default"), _panel.sort_chip_node("name"),
		_panel.sort_chip_node("status"), _panel.sort_chip_node("cost"),
		_panel.sort_chip_node("age"), _panel._sort_indicator,
	]:
		var rect: Rect2 = control.get_global_rect()
		if rect.size.x <= 0.0 or rect.position.x < panel_rect.position.x - 0.5 \
				or rect.end.x > panel_rect.end.x + 0.5:
			rtl_ok = false
	_check(rtl_ok, "rtl.sort_bounded")
	_smoke_key(KEY_LEFT)
	_check(_panel.focused_sort_chip() == "status", "rtl.left_mirrors_next")
	_smoke_key(KEY_RIGHT)
	_check(_panel.focused_sort_chip() == "name", "rtl.right_mirrors_prev")
	_panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await get_tree().process_frame
	_check(not _panel.is_layout_rtl(), "rtl.restored_ltr")
	_smoke_key(KEY_LEFT)
	_check(_panel.focused_sort_chip() == "default", "ltr.left_prev")

	# --- pad: D-pad moves to/among sort chips and A activates ----------------
	_panel.select_sort("default", false)
	_panel._focus_search(false)
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(
		_panel.focused_kind() == "status_chip"
			and _panel.focused_chip() == "all",
		"pad.right_status_all"
	)
	for _i in 4:
		_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(
		_panel.focused_kind() == "sort_chip"
			and _panel.focused_sort_chip() == "default",
		"pad.right_sort_default"
	)
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.focused_sort_chip() == "name", "pad.right_sort_name")
	_pad(_world, JOY_BUTTON_A)
	_check(_panel.sort_mode() == "name", "pad.a_sort_name")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.focused_sort_chip() == "cost", "pad.right_sort_cost")
	_pad(_world, JOY_BUTTON_A)
	_check(_panel.sort_mode() == "cost", "pad.a_sort_cost")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(_panel.focused_sort_chip() == "status", "pad.left_sort_status")
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_check(
		_panel.focused_kind() == "row"
			and _panel.focused_id() == _panel.row_ids()[_panel.row_ids().size() - 1],
		"pad.up_to_last_row"
	)
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(
		_panel.focused_kind() == "row" and _panel.focused_id() == _panel.row_ids()[0],
		"pad.down_to_first_row"
	)
	_check(_panel.handle_pad("ui_up"), "pad.handle_up")
	_check(_panel._focus_sort_chip("status", false), "pad.seed_status")
	_check(_panel.handle_pad("ui_accept"), "pad.handle_accept")
	_check(_panel.sort_mode() == "status", "pad.handle_accept_status")

	# --- typed keys isolated in search --------------------------------------
	_smoke_key(KEY_F, true)
	_check(_panel.focused_kind() == "search", "keys.search_focus")
	_type_query("solar")
	var sort_before_keys: String = _panel.sort_mode()
	for code in [KEY_A, KEY_S, KEY_C, KEY_N, KEY_D, KEY_B, KEY_SPACE]:
		_check(not _panel.handle_key(code), "keys.unclaimed_%d" % code)
		_smoke_key(code)
		_check(_panel.is_open(), "keys.stays_open_%d" % code)
		_check(_panel.focused_kind() == "search", "keys.focus_%d" % code)
		_check(_panel.sort_mode() == sort_before_keys, "keys.sort_unchanged_%d" % code)
		_check(_panel.search_text() == "solar", "keys.query_unchanged_%d" % code)
	_panel.clear_search(false)
	_panel.select_sort("default", false)
	_panel._focus_sort_chip("name", false)
	_smoke_key(KEY_B)
	_check(not _panel.is_open(), "close.b_from_sort")
	_world._build_pad.grab_focus()
	_smoke_key(KEY_R, true)
	await get_tree().process_frame
	_check(_panel.is_open() and _panel.sort_mode() == "default", "reopen.after_b_reset")

	# --- synthetic tie determinism across payload order/refresh -------------
	await _tie_checks()
	_check(_panel.is_open(), "tie.world_still_open")
	_panel.select_sort("name", true)

	# --- EN/DE and pseudo-expanded bounded copy -----------------------------
	var en_label: String = _panel.sort_label_text()
	var en_indicator: String = _panel.sort_indicator_text()
	var en_chip_default: String = _panel.sort_chip_text("default")
	var en_chip_cost: String = _panel.sort_chip_text("cost")
	var en_chip_age: String = _panel.sort_chip_text("age")
	var en_announce: String = _panel.last_announcement()
	var en_hint: String = _panel.hint_text()
	_check(en_label == "Sort" and en_indicator == "Order: Name", "i18n.en_labels")
	_check(en_announce == "Sorted by Name. Showing 14 of 14 technologies.", "i18n.en_announce")
	_world.i18n.set_locale("de")
	_panel.configure(_world.i18n)
	_check(_panel.sort_label_text() == "Sortierung" and _panel.sort_label_text() != en_label, "i18n.de_label")
	_check(
		_panel.sort_indicator_text() == "Reihenfolge: Name"
			and _panel.sort_indicator_text() != en_indicator,
		"i18n.de_indicator"
	)
	_check(
		_panel.sort_chip_text("default") == "Standard"
			and _panel.sort_chip_text("default") != en_chip_default,
		"i18n.de_default"
	)
	_check(
		_panel.sort_chip_text("cost") == "Kosten"
			and _panel.sort_chip_text("cost") != en_chip_cost,
		"i18n.de_cost"
	)
	_check(
		_panel.sort_chip_text("age") == "Zeitalter"
			and _panel.sort_chip_text("age") != en_chip_age,
		"i18n.de_age"
	)
	_panel.select_sort("cost", true)
	_check(
		_panel.last_announcement()
			== "Sortiert nach Kosten. Zeige 14 von 14 Technologien.",
		"i18n.de_announce"
	)
	_panel._focus_sort_chip("cost", false)
	_check(
		_panel.hint_text() != en_hint
			and not _panel.hint_text().contains("!base."),
		"i18n.de_hint_sort"
	)
	_check(
		not _panel.sort_chip_node("cost").accessibility_name.contains("!base.")
			and _panel.sort_chip_node("cost").accessibility_name != "Sort by Cost",
		"i18n.de_chip_a11y"
	)
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "i18n.de_a11y")
	_world.i18n.set_locale("en")
	_panel.configure(_world.i18n)
	_check(_panel.sort_label_text() == en_label, "i18n.en_restore_label")
	_check(_panel.sort_indicator_text() == "Order: Cost", "i18n.en_restore_indicator")
	_check(_panel.sort_chip_text("default") == en_chip_default, "i18n.en_restore_chip")

	var long_text := "«" + "Long pseudo expanded research sort text ".repeat(5) + "»"
	var pseudo_table := {}
	for key in SORT_I18N_KEYS:
		pseudo_table[str(key)] = long_text
	_world.i18n.set_override_table(pseudo_table)
	_panel.configure(_world.i18n)
	_panel.select_sort("name", true)
	_panel._focus_sort_chip("name", false)
	_check(_panel.sort_label_text().length() <= A11Y_LIMIT, "pseudo.label")
	_check(_panel.sort_indicator_text().length() <= A11Y_LIMIT, "pseudo.indicator")
	_check(_panel.sort_chip_text("default").length() <= A11Y_LIMIT, "pseudo.chip")
	_check(_panel.hint_text().length() <= A11Y_LIMIT, "pseudo.hint")
	_check(_panel.last_announcement().length() <= A11Y_LIMIT, "pseudo.announce")
	var pseudo_snap: Dictionary = _panel.accessibility_snapshot()
	_check(
		str(pseudo_snap.get("sort_label", "")).length() <= A11Y_LIMIT
			and str(pseudo_snap.get("sort_indicator", "")).length() <= A11Y_LIMIT
			and not str(pseudo_snap.get("sort_label", "")).contains("!base.")
			and not str(pseudo_snap.get("sort_indicator", "")).contains("!base."),
		"pseudo.snapshot_fields"
	)
	var pseudo_chips_ok := true
	for chip in pseudo_snap.get("sort_chips", []):
		var entry: Dictionary = chip
		for field in ["text", "name", "description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.is_empty() \
					or value.contains("!base."):
				pseudo_chips_ok = false
	_check(pseudo_chips_ok, "pseudo.chips_bounded")
	_check(_a11y_bounded(pseudo_snap), "pseudo.a11y_bounds")
	_world.i18n.set_override_table({})
	_panel.configure(_world.i18n)
	_check(_panel.sort_label_text() == en_label, "pseudo.restore")

	# --- true empty tree still hides sort controls --------------------------
	var empty_panel = ResearchPanel.new()
	add_child(empty_panel)
	await get_tree().process_frame
	empty_panel.configure(_world.i18n)
	_check(empty_panel.open({"ok": true, "nodes": []}), "empty.open")
	_check(empty_panel.sort_mode() == "default", "empty.sort_default")
	_check(not empty_panel.filter_bar_visible(), "empty.filter_bar_hidden")
	_check(empty_panel.sort_chip_node("default").disabled, "empty.sort_disabled")
	_check(empty_panel.select_sort("name"), "empty.sort_valid_session")
	_check(empty_panel.sort_mode() == "name", "empty.sort_mode_session")
	empty_panel.close()
	empty_panel.queue_free()

	# --- final readonly sweep ------------------------------------------------
	_check(str(_world.core.world_placement_checksum()) == placement_before, "readonly.placements")
	_check(str(_world.core.construction_checksum()) == construction_before, "readonly.construction")
	_check(str(_world.core.population_checksum()) == population_before, "readonly.population")
	_check(str(_world.core.economy_checksum()) == economy_before, "readonly.economy")
	_check(str(_world.core.services_checksum()) == services_before, "readonly.services")
	_check(str(_world.core.utilities_checksum()) == utilities_before, "readonly.utilities")
	_check(str(_world.core.research_checksum()) == research_before, "readonly.research")
	_check(FileAccess.file_exists(save_path) == save_existed_before, "readonly.no_save")
	_check(_panel.unlock_requests() == 0, "readonly.no_unlock_requests")
	_check(int(_world.core.research_state(SEED).get("completed_count", 0)) == 0, "readonly.completed_0")
	_check(
		absf(float(_world.core.research_state(SEED).get("points", 0.0)) - 50.0) < 0.001,
		"readonly.points_50"
	)
	_check(not FileAccess.file_exists(export_path_abs), "readonly.export_cleaned")

	_restore_and_report()


func _tie_checks() -> void:
	var i18n = _world.i18n
	var nodes: Array = [
		_tie_node("test.eta", "Eta", "masonry", 10.0, false, false, true, false),
		_tie_node("test.gamma", "Gamma", "masonry", 5.0, true, false, true, true),
		_tie_node("test.beta", "Beta", "wood", 10.0, false, false, true, true),
		_tie_node("test.delta", "Delta", "masonry", 10.0, false, true, true, true),
		_tie_node("test.zeta", "Same", "wood", 10.0, false, false, true, true),
		_tie_node("test.alpha", "same", "wood", 10.0, false, false, true, true),
		_tie_node("test.epsilon", "Epsilon", "masonry", 10.0, false, false, false, true),
	]
	var state := {
		"ok": true, "age": "wood", "points": 50.0, "rate_per_day": 0.0,
		"completed_count": 1, "node_count": nodes.size(), "nodes": nodes,
	}
	var tie_panel = ResearchPanel.new()
	add_child(tie_panel)
	await get_tree().process_frame
	tie_panel.configure(i18n)
	_check(tie_panel.open(state), "tie.open")
	_check(tie_panel.sort_mode() == "default", "tie.default_mode")
	_check(tie_panel.row_ids() == TIE_DEFAULT, "tie.default_order")
	_check(tie_panel.group_ids() == ["wood", "masonry"], "tie.default_groups")
	_check(tie_panel.group_labels()[0] == "Wood (3)", "tie.default_group_label")
	_check(tie_panel.select_sort("name"), "tie.name_set")
	_check(tie_panel.row_ids() == TIE_NAME, "tie.name_case_id")
	_check(tie_panel.group_ids().is_empty(), "tie.name_flat")
	_check(tie_panel.row_ids().find("test.alpha") < tie_panel.row_ids().find("test.zeta"), "tie.name_alpha_before_zeta")
	_check(tie_panel.select_sort("status"), "tie.status_set")
	_check(tie_panel.row_ids() == TIE_STATUS, "tie.status_order")
	_check(tie_panel.select_sort("cost"), "tie.cost_set")
	_check(tie_panel.row_ids() == TIE_COST, "tie.cost_id_tie")
	_check(tie_panel.select_sort("age"), "tie.age_set")
	_check(tie_panel.row_ids() == TIE_DEFAULT, "tie.age_order")
	_check(tie_panel.group_ids().is_empty(), "tie.age_flat")
	_check(tie_panel.select_sort("name"), "tie.name_repeat_set")
	var first_name_order: Array = tie_panel.row_ids().duplicate()
	_check(tie_panel.refresh(state) == nodes.size(), "tie.refresh_count")
	_check(tie_panel.sort_mode() == "name", "tie.refresh_mode_preserved")
	_check(tie_panel.row_ids() == first_name_order, "tie.refresh_repeatable")
	# Same keys with reversed payload order produce the exact same sort order.
	var reversed_nodes: Array = nodes.duplicate(true)
	reversed_nodes.reverse()
	var reversed_state := state.duplicate(true)
	reversed_state["nodes"] = reversed_nodes
	tie_panel.refresh(reversed_state)
	_check(tie_panel.row_ids() == TIE_NAME, "tie.reversed_payload_same_order")
	_check(tie_panel.select_sort("cost"), "tie.reversed_cost_set")
	_check(tie_panel.row_ids() == TIE_COST, "tie.reversed_cost_same_order")
	tie_panel.close()
	tie_panel.queue_free()
	await get_tree().process_frame


func _tie_node(
	id: String, name: String, age: String, cost: float,
	unlocked: bool, age_locked: bool, prerequisites_met: bool, affordable: bool
) -> Dictionary:
	return {
		"id": id,
		"name": name,
		"age": age,
		"cost": cost,
		"prerequisites": [],
		"unlocks": [],
		"unlocked": unlocked,
		"age_locked": age_locked,
		"prerequisites_met": prerequisites_met,
		"affordable": affordable,
		"available": not unlocked and not age_locked \
			and prerequisites_met and affordable,
	}


func _status_rank(code: String) -> int:
	match code:
		"available":
			return 0
		"completed":
			return 1
		"age_locked":
			return 2
		"prerequisites_missing":
			return 3
		"not_enough_points":
			return 4
	return 5


func _export_ids(panel) -> Array:
	var ids: Array = []
	for row in panel.export_rows():
		ids.append(str((row as Array)[0]))
	return ids


func _type_query(text: String) -> void:
	if _panel.focused_kind() != "search":
		_smoke_key(KEY_F, true)
	var edit: LineEdit = _panel.search_node()
	edit.text = text
	edit.text_changed.emit(text)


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


func _focus_is(control: Control) -> bool:
	return _panel.get_viewport().gui_get_focus_owner() == control


func _restore_and_report() -> void:
	MenuSettings.apply_reduced_motion(false)
	if _world != null and _world.i18n != null:
		_world.i18n.set_override_table({})
	_report()


func _report() -> void:
	if _failures.is_empty():
		print(
			"RESEARCH_SORT status=ok checks=%d name=1 status=1 cost=1 age=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Research sort smoke failed: " + ", ".join(_failures))
	print("RESEARCH_SORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close", "search", "search_placeholder",
		"search_desc", "clear", "clear_desc", "search_status",
		"status_filter_label", "status_filter_label_desc",
		"sort_label", "sort_label_desc", "sort_indicator",
	]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	for chip in snapshot.get("status_chips", []):
		var entry: Dictionary = chip
		for field in ["text", "name", "description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty():
			return false
	for chip in snapshot.get("sort_chips", []):
		var entry: Dictionary = chip
		for field in ["text", "name", "description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty():
			return false
	for group in snapshot.get("groups", []):
		var entry: Dictionary = group
		for field in ["name", "description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base.") or value.is_empty():
				return false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		for field in ["name", "description", "status", "cost_text", "unlock_text"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base.") or value.is_empty():
				return false
	var confirm: Dictionary = snapshot.get("confirm", {})
	if bool(confirm.get("open", false)):
		for field in [
			"text", "description", "cancel", "cancel_description",
			"confirm", "confirm_description",
		]:
			var value := str(confirm.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base.") or value.is_empty():
				return false
	return true
