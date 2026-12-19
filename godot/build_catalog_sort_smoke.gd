extends Node

## Headless contract for deterministic Mayor Build Catalog sort modes
## (Default, Name, Cost, Age) layered on the existing grouped/filterable modal.
##
## The sort is presentation-only and applied after the category chips + search
## filter, within each category group, before the empty/row rendering. Default
## keeps the exact existing catalog order; Name sorts by localized display name
## case-insensitively, Cost ascending by numeric cost from the existing rows,
## and Age by unlock order (wood -> information) with unknown ages last; every
## mode tie-breaks by blueprint id ascending. Sort is session-only and resets to
## Default on open.
##
## Exercises the real `world_placement.tscn` catalog plus synthetic panels for
## tie/unknown/overflow/localized-name fixtures. Prints exactly:
##   CATALOG_SORT status=ok checks=<n> default=1 name=1 cost=1 age=1 ties=1 combo=1 empty=1 focus=1 pad=1 select=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const BuildCatalog = preload("res://build_catalog.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const A11Y_LIMIT := 120
const EXPECTED_ROWS := 20
const DEFAULT_ORDER := [
	"base:cottage", "base:tent", "base:longhouse",
	"base:stone_house", "base:tenement", "base:apartment", "base:tower",
	"base:workshop", "base:farmhouse", "base:market", "base:sawmill",
	"base:bakery", "base:factory", "base:office", "base:data_center",
	"base:town_hall", "base:school", "base:clinic", "base:hospital",
	"base:university",
]
const NAME_ORDER_EN := [
	"base:apartment", "base:cottage", "base:longhouse", "base:stone_house",
	"base:tenement", "base:tent", "base:tower",
	"base:bakery", "base:data_center", "base:factory", "base:farmhouse",
	"base:market", "base:office", "base:sawmill", "base:workshop",
	"base:clinic", "base:hospital", "base:school", "base:town_hall",
	"base:university",
]
const COST_ORDER := [
	"base:tent", "base:cottage", "base:longhouse", "base:stone_house",
	"base:tenement", "base:apartment", "base:tower",
	"base:workshop", "base:market", "base:farmhouse", "base:bakery",
	"base:sawmill", "base:factory", "base:office", "base:data_center",
	"base:clinic", "base:school", "base:town_hall", "base:hospital",
	"base:university",
]
const AGE_ORDER := [
	"base:cottage", "base:longhouse", "base:tent", "base:stone_house",
	"base:tenement", "base:apartment", "base:tower",
	"base:farmhouse", "base:market", "base:sawmill", "base:workshop",
	"base:bakery", "base:factory", "base:office", "base:data_center",
	"base:clinic", "base:school", "base:town_hall", "base:hospital",
	"base:university",
]
const PSEUDO_KEYS := [
	"base.ui.build_catalog.title",
	"base.ui.build_catalog.close",
	"base.ui.build_catalog.close_desc",
	"base.ui.build_catalog.subtitle",
	"base.ui.build_catalog.group_count",
	"base.ui.build_catalog.hint",
	"base.ui.build_catalog.row",
	"base.ui.build_catalog.selected_prefix",
	"base.ui.build_catalog.status.available",
	"base.ui.build_catalog.status.locked",
	"base.ui.build_catalog.row_desc_available",
	"base.ui.build_catalog.row_desc_locked",
	"base.ui.build_catalog.row_desc_selected",
	"base.ui.build_catalog.empty",
	"base.ui.build_catalog.error",
	"base.ui.build_catalog.opened",
	"base.ui.build_catalog.opened_empty",
	"base.ui.build_catalog.closed",
	"base.ui.build_catalog.selected",
	"base.ui.build_catalog.locked_message",
	"base.ui.build_catalog.select_failed",
	"base.ui.build_catalog.a11y.title",
	"base.ui.build_catalog.a11y.description",
	"base.ui.build_catalog.a11y.group",
	"base.ui.build_catalog.a11y.live",
	"base.ui.build_catalog.search.label",
	"base.ui.build_catalog.search.placeholder",
	"base.ui.build_catalog.search.a11y_name",
	"base.ui.build_catalog.search.a11y_desc",
	"base.ui.build_catalog.filter.all",
	"base.ui.build_catalog.filter.clear",
	"base.ui.build_catalog.filter.clear_desc",
	"base.ui.build_catalog.filter.showing",
	"base.ui.build_catalog.filter.announce",
	"base.ui.build_catalog.filter.announce_empty",
	"base.ui.build_catalog.filter.empty",
	"base.ui.build_catalog.filter.a11y.group",
	"base.ui.build_catalog.filter.a11y.all",
	"base.ui.build_catalog.sort.label",
	"base.ui.build_catalog.sort.a11y_group",
	"base.ui.build_catalog.sort.default",
	"base.ui.build_catalog.sort.name",
	"base.ui.build_catalog.sort.cost",
	"base.ui.build_catalog.sort.age",
	"base.ui.build_catalog.sort.chip",
	"base.ui.build_catalog.sort.chip_desc",
	"base.ui.build_catalog.sort.announce",
	"base.ui.build_catalog.sort.announce_empty",
]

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
	MenuSettings.apply_reduced_motion(true)
	_run_synthetic_sort_checks()
	await _run_real_world_checks()
	_finish()


func _run_synthetic_sort_checks() -> void:
	var i18n = WorldI18n.new("en")
	var panel = BuildCatalog.new()
	add_child(panel)
	panel.configure(i18n)
	var selected_requests: Array = []
	panel.select_requested.connect(func(id: String) -> void:
		selected_requests.append(id)
	)
	var edge := _edge_state()

	# --- Default keeps exact insertion order within each category group -----
	_check(panel.open(edge), "edge.open")
	_check(panel.sort_mode() == "default" and not panel.sort_active(), "default.mode")
	_check(panel.sort_chip_ids() == ["default", "name", "cost", "age"], "default.chip_ids")
	_check(
		panel.sort_label_text() == "Sort"
		and panel.sort_chip_text("default") == "Default"
		and panel.sort_chip_text("name") == "Name"
		and panel.sort_chip_text("cost") == "Cost"
		and panel.sort_chip_text("age") == "Age",
		"default.labels_en"
	)
	_check(panel.sort_chip_selected("default") and not panel.sort_chip_selected("name"), "default.selected")
	_check(panel.focus_ring_style_ok(), "default.focus_ring")
	var edge_default: Array = [
		"local:zeta", "local:alpha", "local:mike", "local:bravo",
		"local:charlie", "local:kanzler", "local:echo",
		"local:delta", "local:foxtrot",
	]
	_check(panel.row_ids() == edge_default, "default.exact_order")
	_check(panel.group_ids() == ["residential", "industry"], "default.groups")
	_check(
		panel.total_count() == 9 and panel.row_count() == 9
		and panel.selected_id() == "local:kanzler"
		and panel.row_selected("local:kanzler") and not panel.row_selected("local:zeta"),
		"default.counts_selected"
	)
	_check(
		panel.row_locked("local:alpha") and panel.row_locked("local:charlie")
		and panel.row_available("local:zeta") and panel.row_available("local:kanzler"),
		"default.locked_available"
	)
	_check(not panel.set_sort_mode("bogus") and panel.sort_mode() == "default", "default.reject_unknown")
	_check(panel.set_sort_mode("", false) and panel.sort_mode() == "default", "default.empty_alias")

	# --- Name: localized display name, case-insensitive, id tie-break -------
	_check(panel.set_sort_mode("name"), "name.set")
	_check(panel.sort_mode() == "name" and panel.sort_chip_selected("name"), "name.mode")
	_check(panel.last_announcement_kind() == "sort", "name.announce_kind")
	_check(
		panel.last_announcement().contains("Sorted by Name")
		and panel.last_announcement().contains("9 of 9"),
		"name.announce"
	)
	_check(panel.row_ids() == [
		"local:alpha", "local:mike", "local:zeta",
		"local:bravo", "local:echo", "local:charlie", "local:kanzler",
		"local:delta", "local:foxtrot",
	], "name.order_ties")
	_check(panel.group_ids() == ["residential", "industry"], "name.groups_kept")
	_check(panel.row_locked("local:alpha") and panel.row_locked("local:charlie"), "name.locks_kept")
	_check(panel.selected_id() == "local:kanzler" and panel.row_selected("local:kanzler"), "name.selected_kept")
	_check(
		panel.row_text("local:kanzler").contains("Selected")
		and panel.row_text("local:zeta").contains("alpha"),
		"name.marker_text"
	)

	# --- Cost: numeric ascending, ties id ascending, formatted display kept -
	_check(panel.set_sort_mode("cost"), "cost.set")
	_check(panel.last_announcement().contains("Sorted by Cost"), "cost.announce")
	_check(panel.row_ids() == [
		"local:bravo", "local:echo",
		"local:kanzler", "local:mike", "local:zeta",
		"local:charlie", "local:alpha",
		"local:foxtrot", "local:delta",
	], "cost.order_ties")
	# 9999.5 rounds to 10,000 in the row formatter yet sorts before 10,000.
	_check(
		panel.row_cost_text("local:charlie") == "10,000"
		and panel.row_cost_text("local:alpha") == "10,000",
		"cost.formatted_equal"
	)
	_check(
		panel.row_text("local:charlie").contains("Cost 10,000")
		and panel.row_text("local:alpha").contains("Cost 10,000"),
		"cost.row_text_formatted"
	)
	_check(panel.row_locked("local:alpha") and panel.row_locked("local:charlie"), "cost.locks_kept")
	_check(panel.selected_id() == "local:kanzler", "cost.selected_kept")

	# --- Age: unlock order wood -> information, unknown/missing last --------
	_check(panel.set_sort_mode("age"), "age.set")
	_check(panel.last_announcement().contains("Sorted by Age"), "age.announce")
	_check(panel.row_ids() == [
		"local:alpha", "local:zeta", "local:kanzler", "local:echo", "local:mike",
		"local:bravo", "local:charlie",
		"local:delta", "local:foxtrot",
	], "age.order_unlock_unknown_last")
	_check(panel.row_ids().slice(5, 7) == ["local:bravo", "local:charlie"], "age.unknown_id_tie")
	_check(panel.row_locked("local:alpha") and panel.row_locked("local:charlie"), "age.locks_kept")
	_check(panel.selected_id() == "local:kanzler", "age.selected_kept")

	# --- Selection behavior: available emits, locked refuses locally --------
	_check(panel._focus_sort_chip("age", false), "select.focus_sort")
	_check(panel._focus_row("local:alpha", false), "select.focus_locked")
	var locked_before: int = panel.locked_attempts()
	var requests_before: int = panel.select_requests()
	_check(panel.handle_key(KEY_ENTER), "select.locked_enter_claimed")
	_check(panel.locked_attempts() == locked_before + 1, "select.locked_attempt")
	_check(panel.select_requests() == requests_before and selected_requests.is_empty(), "select.locked_no_request")
	_check(panel.last_announcement_kind() == "locked" and panel.status_text().contains("Locked"), "select.locked_local")
	_check(panel._focus_row("local:zeta", false), "select.focus_available")
	_check(panel.handle_key(KEY_SPACE), "select.available_space")
	_check(panel.select_requests() == requests_before + 1, "select.available_request")
	_check(selected_requests == ["local:zeta"], "select.available_id")
	_check(panel.sort_mode() == "age", "select.sort_preserved")

	# --- Refresh preserves sort; reopen resets sort to Default --------------
	_check(panel.sort_mode() == "age", "refresh.before")
	panel.refresh(edge)
	_check(panel.sort_mode() == "age" and panel.row_ids() == [
		"local:alpha", "local:zeta", "local:kanzler", "local:echo", "local:mike",
		"local:bravo", "local:charlie",
		"local:delta", "local:foxtrot",
	], "refresh.preserves_sort")
	panel.close()
	_check(panel.open(edge), "reopen.edge")
	_check(
		panel.sort_mode() == "default" and panel.sort_chip_selected("default")
		and panel.row_ids() == edge_default,
		"reopen.resets_default"
	)
	panel.close()

	# --- Localized display name sort (EN Cottage < Kanzler, DE Kate > Kanzler)
	var localized := _localized_name_state()
	_check(panel.open(localized), "localized.open_en")
	panel.set_sort_mode("name", false)
	_check(panel.row_ids() == ["base:cottage", "local:kanzler"], "localized.name_en")
	panel.close()
	i18n.set_locale("de")
	panel.configure(i18n)
	_check(panel.open(localized), "localized.open_de")
	_check(panel.sort_mode() == "default", "localized.reset_default")
	panel.set_sort_mode("name", false)
	_check(panel.row_ids() == ["local:kanzler", "base:cottage"], "localized.name_de")
	# Configure while open re-sorts with the new locale and preserves the mode.
	i18n.set_locale("en")
	panel.configure(i18n)
	_check(
		panel.is_open() and panel.sort_mode() == "name"
		and panel.row_ids() == ["base:cottage", "local:kanzler"],
		"localized.configure_resorts"
	)
	panel.close()

	# --- No row cap: all filtered/sorted rows remain visible ----------------
	var overflow := _overflow_state()
	_check(panel.open(overflow), "overflow.open")
	_check(
		panel.total_count() == 45 and panel.row_count() == 45
		and panel.rows_visible() and not panel.empty_visible(),
		"overflow.all_rows"
	)
	_check(panel.row_ids()[0] == "local:item_00" and panel.row_ids()[44] == "local:item_44", "overflow.default")
	panel.set_sort_mode("cost", false)
	_check(
		panel.row_count() == 45 and panel.row_ids()[0] == "local:item_44"
		and panel.row_ids()[44] == "local:item_00",
		"overflow.cost_all"
	)
	panel.set_sort_mode("age", false)
	_check(panel.row_count() == 45 and panel.row_ids()[0] == "local:item_00", "overflow.age_all")
	panel.close()

	# --- Empty/failed: sort controls hidden/disabled, copy stays honest -----
	_check(panel.open({"ok": true, "items": [], "age": "wood", "selected_id": ""}), "empty.open")
	_check(
		panel.row_count() == 0 and panel.empty_visible()
		and panel.empty_text() == "No starter blueprints available."
		and not panel.filter_bar_visible() and panel.sort_mode() == "default",
		"empty.honest"
	)
	_check(panel.sort_chip_node("default").disabled, "empty.sort_disabled")
	_check(panel.focused_kind() == "close", "empty.focus_close")
	panel.close()
	_check(panel.open({"ok": false, "error_code": "bridge_test", "age": "wood"}), "failed.open")
	_check(
		panel.empty_visible() and panel.empty_text() == "Catalog unavailable: bridge_test"
		and not panel.filter_bar_visible() and panel.sort_mode() == "default"
		and panel.sort_chip_node("name").disabled,
		"failed.honest"
	)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "empty.a11y_bounds")
	panel.close()
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.queue_free()


func _run_real_world_checks() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	if not _check(_world.build_catalog != null, "world.setup_panel"):
		return
	var panel = _world.build_catalog
	if not _check(_world._refresh_starter_order(), "world.fixture_order"):
		return
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if not _check(cottage_index >= 0 and _world._select_starter(cottage_index, false), "world.fixture_cottage"):
		return
	_check(str(_world.blueprint_info.get("id", "")) == "base:cottage", "world.fixture_blueprint")

	var placement_before := str(_world.core.world_placement_checksum())
	var construction_before := str(_world.core.construction_checksum())
	var population_before := str(_world.core.population_checksum())
	var economy_before := str(_world.core.economy_checksum())
	var services_before := str(_world.core.services_checksum())
	var utilities_before := str(_world.core.utilities_checksum())
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)
	var path_before: String = _world.blueprint_path
	var mode_before: String = _world.mode
	var paused_before: bool = _world.time_paused

	# --- Open via Ctrl+B: Default matches exact existing grouped order ------
	_smoke_key(KEY_B, true)
	_check(panel.is_open(), "default.open")
	_check(panel.sort_mode() == "default" and not panel.sort_active(), "default.open_mode")
	_check(panel.sort_label_text() == "Sort", "default.label_en")
	_check(
		panel.sort_chip_text("default") == "Default" and panel.sort_chip_text("name") == "Name"
		and panel.sort_chip_text("cost") == "Cost" and panel.sort_chip_text("age") == "Age",
		"default.chips_en"
	)
	_check(panel.sort_chip_node("default").focus_mode == Control.FOCUS_ALL, "default.chip_focusable")
	_check(panel.sort_chip_selected("default") and not panel.sort_chip_selected("age"), "default.chip_selected")
	_check(panel.focus_ring_style_ok(), "default.focus_ring_style")
	_check(panel.row_ids() == DEFAULT_ORDER, "default.exact_real_order")
	_check(panel.group_ids() == ["residential", "industry", "civic"], "default.real_groups")
	_check(
		panel.group_labels().size() == 3
		and str(panel.group_labels()[0]).contains("Residential (7)")
		and str(panel.group_labels()[1]).contains("Industry (8)")
		and str(panel.group_labels()[2]).contains("Civic (5)"),
		"default.group_counts"
	)
	_check(
		panel.selected_id() == "base:cottage"
		and panel.row_selected("base:cottage")
		and panel.row_text("base:cottage").contains("Selected"),
		"default.selected_marker"
	)
	_check(panel.row_locked("base:stone_house") and panel.row_available("base:cottage"), "default.locks")
	_check(panel.last_reveal_instant(), "default.reduced_instant")
	var snap_en: Dictionary = panel.accessibility_snapshot()
	_check(
		str(snap_en.get("sort_label", "")) == "Sort"
		and (snap_en.get("sort_chips", []) as Array).size() == 4
		and str((snap_en.get("sort_chips", []) as Array)[0].get("name", "")) == "Sort: Default"
		and bool((snap_en.get("sort_chips", []) as Array)[0].get("selected", false)),
		"default.a11y_snapshot"
	)
	_check(_a11y_bounded(snap_en), "default.a11y_bounds")

	# --- Name sort on the real 20-row catalog ------------------------------
	_check(panel.set_sort_mode("name"), "name.real_set")
	_check(panel.sort_mode() == "name" and panel.row_ids() == NAME_ORDER_EN, "name.real_order")
	_check(panel.sort_chip_selected("name") and not panel.sort_chip_selected("default"), "name.real_chip")
	_check(panel.last_announcement_kind() == "sort", "name.real_announce_kind")
	_check(
		panel.last_announcement().contains("Sorted by Name")
		and panel.last_announcement().contains("20 of 20"),
		"name.real_announce"
	)
	_check(panel.group_ids() == ["residential", "industry", "civic"], "name.real_groups")
	_check(
		panel.selected_id() == "base:cottage" and panel.row_selected("base:cottage")
		and not panel.row_selected("base:apartment"),
		"name.real_selected"
	)
	_check(
		panel.row_locked("base:stone_house") and panel.row_available("base:cottage")
		and panel.row_text("base:stone_house").contains("Locked (needs Masonry)"),
		"name.real_locks"
	)

	# --- Cost sort on the real 20-row catalog ------------------------------
	_check(panel.set_sort_mode("cost"), "cost.real_set")
	_check(panel.row_ids() == COST_ORDER, "cost.real_order")
	_check(panel.last_announcement().contains("Sorted by Cost"), "cost.real_announce")
	_check(
		panel.row_cost_text("base:tent") == _world.i18n.format_float(1500.0, 0)
		and panel.row_cost_text("base:cottage") == _world.i18n.format_float(12000.0, 0),
		"cost.real_format"
	)
	_check(panel.selected_id() == "base:cottage" and panel.row_selected("base:cottage"), "cost.real_selected")
	_check(panel.row_locked("base:stone_house"), "cost.real_locks")

	# --- Age sort: unlock order ascending, id tie-break --------------------
	_check(panel.set_sort_mode("age"), "age.real_set")
	_check(panel.row_ids() == AGE_ORDER, "age.real_order_unlock")
	_check(panel.last_announcement().contains("Sorted by Age"), "age.real_announce")
	_check(panel.selected_id() == "base:cottage" and panel.row_selected("base:cottage"), "age.real_selected")
	_check(panel.row_locked("base:stone_house"), "age.real_locks")

	# --- Default restores the exact prior order ----------------------------
	_check(panel.set_sort_mode("default"), "default.restore_set")
	_check(panel.row_ids() == DEFAULT_ORDER and not panel.sort_active(), "default.restore_exact")
	_check(panel.last_announcement().contains("Sorted by Default"), "default.restore_announce")

	# --- Combo: category chip + search filter then sort, before empty state -
	panel.set_category("residential", false)
	panel.set_search_text("wood", false)
	_check(panel.row_ids() == ["base:cottage", "base:tent", "base:longhouse"], "combo.filtered_default")
	_check(panel.filter_status_text() == "Showing 3 of 20 blueprints", "combo.filter_count")
	panel.set_sort_mode("cost", false)
	_check(panel.row_ids() == ["base:tent", "base:cottage", "base:longhouse"], "combo.cost")
	_check(panel.group_labels().size() == 1 and str(panel.group_labels()[0]).contains("Residential (3)"), "combo.group_count")
	panel.set_sort_mode("name", false)
	_check(panel.row_ids() == ["base:cottage", "base:longhouse", "base:tent"], "combo.name")
	panel.set_sort_mode("age", false)
	_check(panel.row_ids() == ["base:cottage", "base:longhouse", "base:tent"], "combo.age_id_tie")
	panel.set_category("industry", false)
	_check(panel.search_text() == "wood" and panel.category_filter() == "industry", "combo.state")
	panel.set_sort_mode("cost", false)
	_check(
		panel.row_ids() == ["base:workshop", "base:market", "base:farmhouse", "base:sawmill"]
		and panel.filter_status_text() == "Showing 4 of 20 blueprints",
		"combo.industry_cost"
	)
	panel.set_sort_mode("name", false)
	_check(
		panel.row_ids() == ["base:farmhouse", "base:market", "base:sawmill", "base:workshop"],
		"combo.industry_name"
	)
	panel.set_sort_mode("age", false)
	_check(
		panel.row_ids() == ["base:farmhouse", "base:market", "base:sawmill", "base:workshop"],
		"combo.industry_age_tie"
	)

	# Locked row after sorting still refuses locally without world mutation.
	panel.set_category("all", false)
	panel.set_search_text("base:stone_house", false)
	_check(
		panel.row_ids() == ["base:stone_house"] and panel.row_locked("base:stone_house")
		and panel.row_text("base:stone_house").contains("Locked (needs Masonry)"),
		"select.search_locked"
	)
	_smoke_key(KEY_DOWN)
	_check(panel.focused_kind() == "row" and panel.focused_id() == "base:stone_house", "select.focus_locked_row")
	var requests_before_locked: int = panel.select_requests()
	var locked_before: int = panel.locked_attempts()
	_smoke_key(KEY_ENTER)
	_check(panel.locked_attempts() == locked_before + 1, "select.locked_attempt")
	_check(panel.select_requests() == requests_before_locked, "select.locked_no_request")
	_check(panel.status_text().contains("Locked"), "select.locked_status")
	_check(str(_world.blueprint_info.get("id", "")) == "base:cottage", "select.locked_world_unchanged")
	_check(panel.selected_id() == "base:cottage", "select.locked_marker_unchanged")
	_check(panel.sort_mode() == "age", "select.locked_sort_kept")

	# Sorting/filtering never mutated world, bridge, or save.
	var sort_only_ok := true
	sort_only_ok = _check(str(_world.core.world_placement_checksum()) == placement_before, "readonly.sort_placements") and sort_only_ok
	sort_only_ok = _check(str(_world.core.construction_checksum()) == construction_before, "readonly.sort_construction") and sort_only_ok
	sort_only_ok = _check(str(_world.core.population_checksum()) == population_before, "readonly.sort_population") and sort_only_ok
	sort_only_ok = _check(str(_world.core.economy_checksum()) == economy_before, "readonly.sort_economy") and sort_only_ok
	sort_only_ok = _check(str(_world.core.services_checksum()) == services_before, "readonly.sort_services") and sort_only_ok
	sort_only_ok = _check(str(_world.core.utilities_checksum()) == utilities_before, "readonly.sort_utilities") and sort_only_ok
	sort_only_ok = _check(_world.blueprint_path == path_before, "readonly.sort_path") and sort_only_ok
	sort_only_ok = _check(str(_world.blueprint_info.get("id", "")) == "base:cottage", "readonly.sort_selection") and sort_only_ok
	sort_only_ok = _check(FileAccess.file_exists(save_path) == save_existed_before, "readonly.sort_no_save") and sort_only_ok
	_check(sort_only_ok, "readonly.sort_filter_no_mutation")

	# --- No-match vs true empty copy with sort active -----------------------
	panel.set_category("residential", false)
	panel.set_search_text("base:data_center", false)
	_check(
		panel.row_count() == 0 and panel.empty_visible() and not panel.rows_visible()
		and panel.filter_bar_visible(),
		"empty.no_match_state"
	)
	_check(
		panel.empty_text().contains("No blueprints match")
		and panel.empty_text().contains("Clear filters")
		and panel.filter_status_text() == "Showing 0 of 20 blueprints",
		"empty.no_match_copy_counts"
	)
	_check(panel.sort_mode() == "age" and panel.sort_chip_selected("age"), "empty.sort_preserved")
	_check(panel.set_sort_mode("cost"), "empty.sort_change")
	_check(panel.last_announcement_kind() == "sort" and panel.last_announcement().contains("No matches"), "empty.sort_announce")
	_check(panel.last_announcement().contains("Sorted by Cost") and panel.last_announcement().contains("0 of 20"), "empty.sort_announce_counts")
	_check(
		panel.row_count() == 0 and panel.empty_text().contains("No blueprints match"),
		"empty.still_honest"
	)
	panel.clear_filters(true)
	_check(
		panel.category_filter() == "all" and panel.search_text() == ""
		and panel.sort_mode() == "cost" and panel.row_ids() == COST_ORDER,
		"empty.clear_keeps_sort"
	)
	_check(
		not panel.is_filter_active() and panel.filter_status_text() == ""
		and panel.filter_bar_visible() and panel.group_ids() == ["residential", "industry", "civic"],
		"empty.clear_counts"
	)

	# --- Selecting an available sorted/filtered row uses existing path -------
	panel.set_category("residential", false)
	panel.set_search_text("wood", false)
	panel.set_sort_mode("cost", false)
	_check(panel.row_ids() == ["base:tent", "base:cottage", "base:longhouse"], "select.filtered_sorted")
	_smoke_key(KEY_DOWN)
	_check(panel.focused_kind() == "row" and panel.focused_id() == "base:tent", "select.focus_available")
	var requests_before_select: int = panel.select_requests()
	_smoke_key(KEY_ENTER)
	_check(panel.select_requests() == requests_before_select + 1, "select.request")
	_check(str(_world.blueprint_info.get("id", "")) == "base:tent", "select.world_blueprint")
	_check(panel.selected_id() == "base:tent" and panel.row_selected("base:tent"), "select.marker_moved")
	_check(not panel.row_selected("base:cottage"), "select.old_marker_clear")
	_check(
		panel.sort_mode() == "cost" and panel.category_filter() == "residential"
		and panel.search_text() == "wood"
		and panel.row_ids() == ["base:tent", "base:cottage", "base:longhouse"],
		"select.refresh_keeps_sort_filter"
	)
	_check(panel.focused_id() == "base:tent", "select.focus_stays")
	_check(panel.last_announcement_kind() == "select", "select.announce_kind")
	panel.clear_filters(false)
	panel.set_sort_mode("default", false)
	_check(panel.row_ids() == DEFAULT_ORDER, "select.clear_default_order")

	# --- Keyboard focus ring through sort/chips/search/rows/Close ------------
	_check(panel.focused_kind() == "row" and panel.focused_id() == "base:tent", "focus.row_before_search")
	_check(panel._focus_search(false), "focus.search")
	_smoke_key(KEY_TAB)
	_check(panel.focused_kind() == "sort_chip" and panel.focused_sort_code() == "default", "focus.tab_to_sort")
	_smoke_key(KEY_RIGHT)
	_check(
		panel.focused_kind() == "sort_chip" and panel.focused_sort_code() == "name"
		and panel.sort_mode() == "name" and panel.last_announcement_kind() == "sort",
		"focus.right_sort_name"
	)
	_smoke_key(KEY_ENTER)
	_check(panel.sort_mode() == "name" and panel.focused_sort_code() == "name", "focus.enter_sort")
	_smoke_key(KEY_RIGHT)
	_smoke_key(KEY_SPACE)
	_check(panel.sort_mode() == "cost" and panel.focused_sort_code() == "cost", "focus.space_sort")
	_smoke_key(KEY_RIGHT)
	_smoke_key(KEY_A)
	_check(panel.sort_mode() == "age" and panel.focused_sort_code() == "age", "focus.a_sort")
	_smoke_key(KEY_LEFT)
	_check(panel.sort_mode() == "cost" and panel.focused_sort_code() == "cost", "focus.left_sort")
	_smoke_key(KEY_TAB)
	_check(
		panel.focused_kind() == "sort_chip" and panel.focused_sort_code() == "age"
		and panel.sort_mode() == "cost",
		"focus.tab_sort_next"
	)
	_smoke_key(KEY_TAB)
	_check(panel.focused_kind() == "chip" and panel.focused_id() == "all", "focus.tab_sort_to_chip")
	_smoke_key(KEY_TAB)
	_check(panel.focused_kind() == "chip" and panel.focused_id() == "residential", "focus.tab_chip_to_chip")
	_check(panel.category_filter() == "all", "focus.tab_no_filter_change")
	_smoke_key(KEY_LEFT)
	_check(panel.focused_id() == "all" and panel.category_filter() == "all", "focus.left_chip_wrap")
	_smoke_key(KEY_LEFT)
	_check(panel.focused_id() == "civic" and panel.category_filter() == "civic", "focus.left_chip_activate")
	panel.set_category("all", false)
	_check(panel._focus_search(false), "focus.search_for_shift_tab")
	_smoke_key(KEY_TAB, false, true)
	_check(panel.focused_kind() == "close", "focus.shift_tab_to_close")
	_smoke_key(KEY_TAB)
	_check(panel.focused_kind() == "search", "focus.tab_close_to_search")
	# Search-focused typed keys never leak to world hotkeys/actions.
	var photo_before: bool = _world.photo_mode.is_active()
	var dashboard_before: bool = _world.dashboard_visible
	var path_before_search: String = _world.blueprint_path
	var requests_before_search: int = panel.select_requests()
	_check(not panel.handle_key(KEY_B), "focus.search_b_unclaimed")
	_check(not panel.handle_key(KEY_P), "focus.search_p_unclaimed")
	_check(not panel.handle_key(KEY_SPACE), "focus.search_space_unclaimed")
	_check(not panel.handle_key(KEY_A), "focus.search_a_unclaimed")
	_smoke_key(KEY_B, false)
	_smoke_key(KEY_P, false)
	_smoke_key(KEY_G, false)
	_smoke_key(KEY_F1, false)
	_check(panel.is_open() and panel.focused_kind() == "search", "focus.search_keys_stay")
	_check(_world.photo_mode.is_active() == photo_before, "focus.search_no_photo")
	_check(_world.dashboard_visible == dashboard_before, "focus.search_no_dashboard")
	_check(_world.blueprint_path == path_before_search, "focus.search_no_world")
	_check(panel.select_requests() == requests_before_search, "focus.search_no_select")

	# Refresh preserves sort focus while open.
	_check(panel._focus_sort_chip("cost", false), "focus.sort_for_refresh")
	panel.refresh(_world._build_catalog_state())
	_check(
		panel.sort_mode() == "cost" and panel.focused_kind() == "sort_chip"
		and panel.focused_sort_code() == "cost",
		"focus.refresh_preserves_sort"
	)

	# --- Pad: D-pad sort cycling/A activation, B closes, reopen resets ------
	_smoke_key(KEY_END)
	_check(panel.focused_kind() == "row", "focus.end_to_row")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(panel.focused_kind() == "chip" and panel.focused_id() == "civic", "pad.left_enters_categories")
	_check(panel._focus_sort_chip("default", false), "pad.focus_sort_default")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(
		panel.focused_kind() == "sort_chip" and panel.focused_sort_code() == "name"
		and panel.sort_mode() == "name",
		"pad.right_sort"
	)
	_pad(_world, JOY_BUTTON_A)
	_check(panel.sort_mode() == "name" and panel.focused_sort_code() == "name", "pad.a_sort")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_pad(_world, JOY_BUTTON_A)
	_check(panel.sort_mode() == "age" and panel.focused_sort_code() == "age", "pad.age_sort")
	_check(panel.refresh(_world._build_catalog_state()) == EXPECTED_ROWS, "pad.refresh")
	_check(panel.sort_mode() == "age" and panel.focused_sort_code() == "age", "pad.refresh_focus")
	_check(panel._focus_row("base:cottage", false), "pad.focus_row_for_close")
	_pad(_world, JOY_BUTTON_B)
	_check(not panel.is_open(), "pad.close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.no_pause")
	_check(not get_tree().paused, "pad.tree_running")
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "pad.focus_return")
	_smoke_key(KEY_B, true)
	_check(panel.is_open(), "reopen.open")
	_check(
		panel.sort_mode() == "default" and panel.category_filter() == "all"
		and panel.search_text() == "" and panel.row_ids() == DEFAULT_ORDER,
		"reopen.resets_default"
	)
	_check(panel.selected_id() == "base:tent" and panel.row_selected("base:tent"), "reopen.selected_kept")
	_check(panel.focused_kind() == "row" and panel.focused_id() == "base:tent", "reopen.focus_selected")
	_check(panel.last_reveal_instant(), "reopen.reduced_instant")
	_check(panel.handle_key(KEY_ESCAPE) and not panel.is_open(), "reopen.esc_close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "reopen.no_pause")

	# --- EN/DE labels, localized name sort, pseudo a11y bounds ---------------
	_smoke_key(KEY_B, true)
	panel.set_sort_mode("name", false)
	_check(panel.row_ids()[0] == "base:apartment", "i18n.name_en_first")
	var en_label: String = panel.sort_label_text()
	var en_default: String = panel.sort_chip_text("default")
	var en_announce: String = panel.last_announcement()
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_check(
		panel.sort_label_text() == "Sortierung" and panel.sort_label_text() != en_label
		and panel.sort_chip_text("default") == "Standard"
		and panel.sort_chip_text("default") != en_default
		and panel.sort_chip_text("name") == "Name"
		and panel.sort_chip_text("cost") == "Kosten"
		and panel.sort_chip_text("age") == "Zeitalter",
		"i18n.labels_de"
	)
	_check(not panel.sort_label_text().contains("!base.") and not panel.sort_chip_text("age").contains("!base."), "i18n.no_raw_de")
	_check(
		panel.sort_mode() == "name" and panel.row_ids()[0] == "base:cottage"
		and panel.row_ids().find("base:cottage") < panel.row_ids().find("base:apartment"),
		"i18n.name_de_localized"
	)
	_check(panel.row_cost_text("base:cottage") == "12.000", "i18n.cost_grouping_de")
	_check(panel.set_sort_mode("name"), "i18n.sort_name_de")
	_check(
		panel.last_announcement_kind() == "sort"
		and panel.last_announcement().contains("Sortiert nach Name")
		and panel.last_announcement() != en_announce
		and not panel.last_announcement().contains("!base."),
		"i18n.announce_de"
	)
	var snap_de: Dictionary = panel.accessibility_snapshot()
	_check(
		str(snap_de.get("sort_label", "")) == "Sortierung"
		and str((snap_de.get("sort_chips", []) as Array)[2].get("name", "")) == "Sortierung: Kosten",
		"i18n.a11y_de"
	)
	_check(_a11y_bounded(snap_de), "i18n.a11y_bounds_de")
	panel.set_search_text("zzz", false)
	panel.set_sort_mode("cost", true)
	_check(
		panel.empty_visible() and panel.empty_text().contains("Keine Baupläne passen")
		and panel.last_announcement().contains("Sortiert nach Kosten")
		and panel.last_announcement().contains("Keine Baupläne passen")
		and not panel.last_announcement().contains("!base."),
		"i18n.empty_announce_de"
	)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.empty_bounds_de")
	panel.clear_filters(false)

	# Pseudo-expanded long strings keep every live/snapshot field bounded.
	var long_text := "«" + "Long pseudo expanded catalog text ".repeat(5) + "»"
	var pseudo_table := {}
	for key in PSEUDO_KEYS:
		pseudo_table[str(key)] = long_text
	_world.i18n.set_override_table(pseudo_table)
	panel.configure(_world.i18n)
	var snap_pseudo: Dictionary = panel.accessibility_snapshot()
	_check(_a11y_bounded(snap_pseudo), "i18n.a11y_bounds_pseudo")
	_check(
		str(snap_pseudo.get("sort_label", "")).length() <= A11Y_LIMIT
		and panel.last_announcement().length() <= A11Y_LIMIT
		and panel.live_region().text.length() <= A11Y_LIMIT,
		"i18n.sort_live_pseudo_bounded"
	)
	panel.set_sort_mode("age", true)
	_check(
		panel.last_announcement().length() <= A11Y_LIMIT
		and panel.last_announcement_kind() == "sort"
		and not panel.last_announcement().contains("!base."),
		"i18n.sort_announce_pseudo_bounded"
	)
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_check(
		panel.sort_label_text() == "Sort"
		and panel.sort_chip_text("age") == "Age"
		and panel.row_ids() == AGE_ORDER
		and not panel.is_filter_active(),
		"i18n.restore_en"
	)

	# --- RTL direction still sorts/filters with bounded a11y ---------------
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	panel.set_sort_mode("cost", false)
	_check(panel.row_ids() == COST_ORDER and _a11y_bounded(panel.accessibility_snapshot()), "rtl.sort_bounds")
	panel.set_category("civic", false)
	_check(
		panel.row_ids() == ["base:clinic", "base:school", "base:town_hall", "base:hospital", "base:university"],
		"rtl.filter_sort"
	)
	panel.clear_filters(false)
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	_check(panel.set_sort_mode("default", false) and panel.row_ids() == DEFAULT_ORDER, "rtl.restore")

	# --- Photo mode still hides/closes and refuses Ctrl+B -------------------
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not panel.is_open() and not panel.visible, "photo.hidden_closed")
	_smoke_key(KEY_B, true)
	_check(not panel.is_open(), "photo.ctrl_b_blocked")
	_check(_world._exit_photo_mode() and panel.visible and not panel.is_open(), "photo.restore")
	_check(panel.visible, "photo.visible")

	# --- Final read-only: checksums/save/mode/time unchanged -----------------
	var readonly_ok := true
	readonly_ok = _check(str(_world.core.world_placement_checksum()) == placement_before, "readonly.placements") and readonly_ok
	readonly_ok = _check(str(_world.core.construction_checksum()) == construction_before, "readonly.construction") and readonly_ok
	readonly_ok = _check(str(_world.core.population_checksum()) == population_before, "readonly.population") and readonly_ok
	readonly_ok = _check(str(_world.core.economy_checksum()) == economy_before, "readonly.economy") and readonly_ok
	readonly_ok = _check(str(_world.core.services_checksum()) == services_before, "readonly.services") and readonly_ok
	readonly_ok = _check(str(_world.core.utilities_checksum()) == utilities_before, "readonly.utilities") and readonly_ok
	readonly_ok = _check(FileAccess.file_exists(save_path) == save_existed_before, "readonly.no_save") and readonly_ok
	readonly_ok = _check(_world.mode == mode_before, "readonly.mode") and readonly_ok
	readonly_ok = _check(_world.time_paused == paused_before, "readonly.time_paused") and readonly_ok
	readonly_ok = _check(not get_tree().paused, "readonly.tree_not_paused") and readonly_ok
	_check(readonly_ok, "marker.readonly")


func _edge_state() -> Dictionary:
	return {
		"ok": true,
		"age": "wood",
		"selected_id": "local:kanzler",
		"items": [
			{"id": "local:zeta", "name": "alpha", "category": "residential", "age": "masonry", "available": true, "material_cost": 5000.0},
			{"id": "local:alpha", "name": "Alpha", "category": "residential", "age": "wood", "available": false, "material_cost": 10000.0},
			{"id": "local:mike", "name": "ALPHA", "category": "residential", "age": "information", "available": true, "material_cost": 5000.0},
			{"id": "local:bravo", "name": "beta", "category": "residential", "age": "bogus", "available": true, "material_cost": 2500.0},
			{"id": "local:charlie", "name": "Gamma", "category": "residential", "available": false, "material_cost": 9999.5},
			{"id": "local:kanzler", "name": "Kanzler", "category": "residential", "age": "industrial", "available": true, "material_cost": 5000.0},
			{"id": "local:echo", "name": "delta", "category": "residential", "age": "modern", "available": true, "material_cost": 2500.0},
			{"id": "local:delta", "name": "Echo", "category": "industry", "age": "wood", "available": true, "material_cost": 5000.0},
			{"id": "local:foxtrot", "name": "Zulu", "category": "industry", "age": "information", "available": false, "material_cost": 1000.0},
		],
	}


func _localized_name_state() -> Dictionary:
	return {
		"ok": true,
		"age": "wood",
		"selected_id": "base:cottage",
		"items": [
			{"id": "base:cottage", "name": "Cottage", "category": "residential", "age": "wood", "available": true, "material_cost": 12000.0},
			{"id": "local:kanzler", "name": "Kanzler", "category": "residential", "age": "wood", "available": true, "material_cost": 12000.0},
		],
	}


func _overflow_state() -> Dictionary:
	var items: Array = []
	var ages := ["wood", "masonry", "industrial", "modern", "information"]
	for index in range(45):
		items.append({
			"id": "local:item_%02d" % index,
			"name": "Item %02d" % index,
			"category": "residential",
			"age": ages[index % ages.size()],
			"available": index % 2 == 0,
			"material_cost": float(45 - index) * 100.0,
		})
	return {
		"ok": true,
		"age": "wood",
		"selected_id": "local:item_03",
		"items": items,
	}


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close", "search", "search_placeholder",
		"search_desc", "clear", "clear_desc", "filter_status", "sort_label",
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
			or str(snapshot.get("sort_label", "")).is_empty():
		return false
	for chip in snapshot.get("chips", []):
		var chip_entry: Dictionary = chip
		for field in ["text", "name", "description"]:
			var value := str(chip_entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
		if str(chip_entry.get("name", "")).is_empty() \
				or str(chip_entry.get("description", "")).is_empty():
			return false
	for chip in snapshot.get("sort_chips", []):
		var sort_entry: Dictionary = chip
		for field in ["text", "name", "description"]:
			var value := str(sort_entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
		if str(sort_entry.get("name", "")).is_empty() \
				or str(sort_entry.get("description", "")).is_empty():
			return false
	for group in snapshot.get("groups", []):
		var entry: Dictionary = group
		for field in ["name", "description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty():
			return false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		for field in ["name", "description", "cost_text"]:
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
			"CATALOG_SORT status=ok checks=%d default=1 name=1 cost=1 age=1 ties=1 combo=1 empty=1 focus=1 pad=1 select=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Build catalog sort smoke failed: " + ", ".join(_failures))
	print("CATALOG_SORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
