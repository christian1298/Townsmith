extends Node

## Headless contract for the Mayor build catalog palette (Ctrl+B / Catalog HUD
## button, docs/100 B-77, docs/101, docs/102).
##
## Boots the real `world_placement.tscn` and drives the real panel and world:
##   - Ctrl+B opens a 20-row catalog grouped by category with name, category,
##     age, availability, and locale-formatted cost; the active starter row is
##     marked Selected and focused; another available row selects through the
##     existing starter path and updates the ghost/preview;
##   - locked-by-age rows show a localized reason and refuse selection without
##     changing the active blueprint, path, or checksum;
##   - keyboard Up/Down/Home/End and Enter select; pad D-pad/A selects and B
##     closes; Esc and close button close without pausing and restore focus;
##   - EN/DE labels differ, never leak raw keys, and a11y name/description
##     fields stay bounded at 120 characters even under expanded pseudo text;
##   - the filter bar adds category chips with counts, a search field matching
##     localized EN/DE names, id, category, and age, a filtered count,
##     clear-filter affordance, reset-on-open, deterministic focus, and polite
##     filtered-result announcements; search-focused text keys never trigger
##     world hotkeys while row navigation/selection stays unchanged;
##   - empty and failed catalogs show localized reasons and never crash;
##   - Reduced motion reveals instantly; photo mode hides the panel and blocks
##     Ctrl+B; the HUD button is focusable; `B` still cycles the starter kit;
##   - no world, construction, population, or economy checksum and no save file
##     is written.
##
## Run with `--headless`; prints exactly:
##   BUILD_CATALOG status=ok checks=<n> open=1 rows=20 select=1 locked=1 cost=1 close=1 pad=1 readonly=1 i18n=1
##   BUILD_CATALOG_FILTER status=ok checks=<n> all=1 category=1 search=1 de=1 empty=1 clear=1 select=1 readonly=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIMIT := 120
const EXPECTED_ROWS := 20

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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()

	if not _check(_world.build_catalog != null, "setup.panel"):
		_restore_and_report()
		return
	var panel = _world.build_catalog
	if not _check(not panel.is_open(), "setup.closed"):
		_restore_and_report()
		return
	if not _check(_world.catalog_button != null, "setup.button"):
		_restore_and_report()
		return
	_check(_world.catalog_button.focus_mode == Control.FOCUS_ALL, "setup.button_focus")
	_check(
		_world.catalog_button.mouse_filter == Control.MOUSE_FILTER_STOP,
		"setup.button_mouse"
	)
	_check(
		not str(_world.catalog_button.accessibility_name).is_empty()
		and not str(_world.catalog_button.accessibility_description).is_empty(),
		"setup.button_a11y"
	)

	# Baseline: existing starter selection path picks the cottage, so the
	# catalog has an active row to mark and focus.
	if not _check(_world._refresh_starter_order(), "fixture.order"):
		_restore_and_report()
		return
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if not _check(
		cottage_index >= 0 and _world._select_starter(cottage_index, false),
		"fixture.select_cottage"
	):
		_restore_and_report()
		return
	_check(
		str(_world.blueprint_info.get("id", "")) == "base:cottage",
		"fixture.cottage_blueprint"
	)

	var placement_before := str(_world.core.world_placement_checksum())
	var construction_before := str(_world.core.construction_checksum())
	var population_before := str(_world.core.population_checksum())
	var economy_before := str(_world.core.economy_checksum())
	var services_before := str(_world.core.services_checksum())
	var utilities_before := str(_world.core.utilities_checksum())
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)

	# --- Ctrl+B opens the grouped catalog, 20 rows, selected + costs -------
	_smoke_key(KEY_B, true)
	_check(panel.is_open(), "open.ctrl_b")
	_check(panel.title_text() == "Build catalog", "open.title")
	_check(
		panel.subtitle_text().contains("Wood")
		and panel.subtitle_text().contains("7 of 20 available"),
		"open.subtitle"
	)
	_check(panel.row_count() == EXPECTED_ROWS, "open.rows_20")
	var ids: Array = panel.row_ids()
	var unique_ids := {}
	for id in ids:
		unique_ids[str(id)] = true
	_check(unique_ids.size() == EXPECTED_ROWS, "open.unique_rows")
	_check(
		ids.has("base:cottage") and ids.has("base:workshop")
		and ids.has("base:stone_house") and ids.has("base:university"),
		"open.all_catalog_ids"
	)
	_check(panel.group_ids() == ["residential", "industry", "civic"], "open.groups")
	var group_labels: Array = panel.group_labels()
	_check(
		group_labels.size() == 3
		and str(group_labels[0]).contains("Residential (7)")
		and str(group_labels[1]).contains("Industry (8)")
		and str(group_labels[2]).contains("Civic (5)"),
		"open.group_counts"
	)
	_check(panel.selected_id() == "base:cottage", "open.selected_id")
	_check(panel.row_selected("base:cottage"), "open.selected_row")
	_check(not panel.row_selected("base:tent"), "open.only_one_selected")
	var cottage_text: String = panel.row_text("base:cottage")
	_check(cottage_text.contains("Selected"), "open.selected_marker")
	_check(
		cottage_text.contains("Cottage")
		and cottage_text.contains("Residential")
		and cottage_text.contains("Wood")
		and cottage_text.contains("Available"),
		"open.row_fields"
	)
	_check(panel.row_available("base:cottage"), "open.cottage_available")
	_check(panel.row_locked("base:stone_house"), "locked.stone_house")
	var locked_text: String = panel.row_text("base:stone_house")
	_check(
		locked_text.contains("Locked (needs Masonry)")
		and locked_text.contains("Stone House")
		and locked_text.contains("Masonry"),
		"locked.text"
	)
	_check(
		panel.row_text("base:tower").contains("Locked (needs Information)"),
		"locked.information"
	)

	# Cost uses the same locale formatter the HUD uses (12,000 EN).
	var expected_cottage_cost: String = _world.i18n.format_float(12000.0, 0)
	_check(expected_cottage_cost == "12,000", "cost.formatter_en")
	_check(panel.row_cost_text("base:cottage") == expected_cottage_cost, "cost.cottage")
	_check(cottage_text.contains("Cost 12,000"), "cost.row_text_en")
	_check(panel.row_text("base:stone_house").contains("Cost 32,000"), "cost.locked_row")
	_check(panel.row_text("base:data_center").contains("Cost 160,000"), "cost.large")

	# Reduced motion and focus/a11y scaffolding.
	_check(panel.last_reveal_instant(), "reduced.instant")
	_check(not UiMotion.is_active(panel.panel_node()), "reduced.no_tween")
	_check(is_equal_approx(panel.panel_node().modulate.a, 1.0), "reduced.alpha")
	_check(panel.focus_ring_style_ok(), "a11y.focus_ring")
	_check(panel.focus_owner_path() != "", "a11y.focus_owner")
	_check(panel.focused_id() == "base:cottage", "a11y.focus_selected")
	var live: Label = panel.live_region()
	_check(
		live != null
		and live.modulate.a == 0.0
		and live.custom_minimum_size == Vector2(1.0, 1.0)
		and live.focus_mode == Control.FOCUS_NONE
		and live.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and live.accessibility_live == 1,
		"a11y.live_polite"
	)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "a11y.bounds_en")
	_check(panel.last_announcement_kind() == "open", "a11y.open_announce")
	_check(panel.announce_count() >= 1, "a11y.announce_count")

	# --- modal swallowing and keyboard navigation ---------------------------
	var dashboard_before: bool = _world.dashboard_visible
	var photo_before: bool = _world.photo_mode.is_active()
	_smoke_key(KEY_F1)
	_smoke_key(KEY_P)
	_check(_world.dashboard_visible == dashboard_before, "modal.swallow_f1")
	_check(_world.photo_mode.is_active() == photo_before, "modal.swallow_p")
	_check(not get_tree().paused, "modal.no_pause")

	_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "base:tent", "key.down")
	_smoke_key(KEY_HOME)
	_check(panel.focused_id() == "base:cottage", "key.home")
	_smoke_key(KEY_END)
	_check(panel.focused_id() == str(ids[ids.size() - 1]), "key.end")
	_smoke_key(KEY_HOME)
	for _step in 3:
		_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "base:stone_house", "key.focus_locked")

	# Locked row refuses locally and leaves the active blueprint untouched.
	var locked_path: String = _world.blueprint_path
	var locked_requests: int = panel.select_requests()
	_smoke_key(KEY_ENTER)
	_check(panel.last_announcement_kind() == "locked", "locked.announce_kind")
	_check(panel.status_text().contains("Locked"), "locked.status_text")
	_check(
		panel.last_announcement().contains("Masonry"),
		"locked.announce_age"
	)
	_check(panel.locked_attempts() >= 1, "locked.attempt_count")
	_check(panel.select_requests() == locked_requests, "locked.no_select_request")
	_check(_world.blueprint_path == locked_path, "locked.path_unchanged")
	_check(
		str(_world.blueprint_info.get("id", "")) == "base:cottage",
		"locked.selection_unchanged"
	)
	_check(panel.selected_id() == "base:cottage", "locked.marker_unchanged")

	# Enter selects the available Tent through the existing starter path.
	_smoke_key(KEY_HOME)
	_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "base:tent", "key.focus_tent")
	_smoke_key(KEY_ENTER)
	_check(panel.select_requests() == locked_requests + 1, "select.request")
	_check(
		str(_world.blueprint_info.get("id", "")) == "base:tent",
		"select.blueprint"
	)
	_check(_world.blueprint_path != locked_path, "select.path_changed")
	_check(
		_world.starter_index == _world.starter_ids.find("base:tent"),
		"select.starter_index"
	)
	_check(panel.selected_id() == "base:tent", "select.panel_selected")
	_check(panel.row_selected("base:tent"), "select.panel_row")
	_check(not panel.row_selected("base:cottage"), "select.old_row_clear")
	_check(panel.row_text("base:tent").contains("Selected"), "select.marker_moved")
	_check(panel.last_announcement_kind() == "select", "select.announce_kind")
	_check(panel.status_text().contains("Selected"), "select.status_text")
	_check(panel.focused_id() == "base:tent", "select.focus_stays")
	_check(_world.preview_validation.has("ok"), "select.preview_refreshed")

	# --- pad: D-pad moves, A selects, B closes without pausing --------------
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_id() == "base:longhouse", "pad.move_down")
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_check(panel.focused_id() == "base:tent", "pad.move_up")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_pad(_world, JOY_BUTTON_A)
	_check(
		str(_world.blueprint_info.get("id", "")) == "base:longhouse",
		"pad.select_blueprint"
	)
	_check(panel.selected_id() == "base:longhouse", "pad.select_panel")
	_check(panel.row_selected("base:longhouse"), "pad.select_marker")
	_check(panel.last_announcement_kind() == "select", "pad.select_announce")
	_pad(_world, JOY_BUTTON_B)
	_check(not panel.is_open(), "pad.close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.no_pause")
	_check(not get_tree().paused, "pad.tree_running")
	var owner: Control = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "pad.focus_return")

	# --- Esc closes; HUD button opens; plain B closes the panel and still
	# cycles the starter when closed -----------------------------------------
	_smoke_key(KEY_B, true)
	_check(panel.is_open(), "esc.open")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "esc.close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "esc.no_pause")
	owner = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "esc.focus_return")
	_world.catalog_button.pressed.emit()
	_check(panel.is_open(), "button.open")
	_smoke_key(KEY_B, false)
	_check(not panel.is_open(), "panel_b.close")
	_check(
		str(_world.blueprint_info.get("id", "")) == "base:longhouse",
		"panel_b.no_cycle"
	)
	_smoke_key(KEY_B, false)
	_check(
		str(_world.blueprint_info.get("id", "")) == "base:workshop",
		"cycle_b.works")
	_check(_world.starter_index == _world.starter_ids.find("base:workshop"), "cycle_b.index")

	# --- EN/DE labels, selected marker, cost, and bounded a11y --------------
	_smoke_key(KEY_B, true)
	_check(panel.is_open(), "i18n.open")
	var en_title: String = panel.title_text()
	var en_hint: String = panel.hint_text()
	var en_group: String = str(panel.group_labels()[0])
	var en_cottage: String = panel.row_text("base:cottage")
	var en_locked: String = panel.row_text("base:stone_house")
	var en_selected: String = panel.row_text("base:workshop")
	var en_close: String = panel.close_button().text
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	var de_title: String = panel.title_text()
	var de_hint: String = panel.hint_text()
	var de_group: String = str(panel.group_labels()[0])
	var de_cottage: String = panel.row_text("base:cottage")
	var de_locked: String = panel.row_text("base:stone_house")
	var de_selected: String = panel.row_text("base:workshop")
	_check(de_title == "Baukatalog" and de_title != en_title, "i18n.title")
	_check(de_hint != en_hint and not de_hint.contains("!base."), "i18n.hint")
	_check(de_group != en_group and de_group.contains("Wohngebäude"), "i18n.group")
	_check(
		de_cottage != en_cottage and de_cottage.contains("Kate")
		and de_cottage.contains("Holz") and de_cottage.contains("Verfügbar")
		and de_cottage.contains("Kosten 12.000"),
		"i18n.row_cost"
	)
	_check(
		de_locked != en_locked and de_locked.contains("Gesperrt (braucht Mauerwerk)"),
		"i18n.locked"
	)
	_check(
		de_selected != en_selected and de_selected.contains("Ausgewählt")
		and de_selected.contains("Werkstatt"),
		"i18n.selected"
	)
	_check(de_selected.contains("Kosten 14.000"), "i18n.cost_grouping")
	_check(panel.close_button().text != en_close, "i18n.close")
	_check(not de_title.contains("!base.") and not de_cottage.contains("!base."), "i18n.raw")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "a11y.bounds_de")
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_check(panel.title_text() == en_title, "i18n.restore")

	# Pseudo-expanded long strings are clipped to the 120-char a11y bound.
	var long_text := "«" + "Long pseudo expanded catalog text ".repeat(5) + "»"
	var pseudo_table := {}
	for key in [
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
	]:
		pseudo_table[str(key)] = long_text
	_world.i18n.set_override_table(pseudo_table)
	panel.configure(_world.i18n)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "a11y.bounds_pseudo")
	_world.i18n.set_override_table({})
	panel.configure(_world.i18n)
	_check(panel.title_text() == en_title, "i18n.pseudo_restore")

	# --- photo mode hides the panel and blocks Ctrl+B -----------------------
	_check(panel.is_open(), "photo.open_before")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not panel.is_open(), "photo.closed")
	_check(not panel.visible, "photo.hidden")
	_smoke_key(KEY_B, true)
	_check(not panel.is_open(), "photo.ctrl_b_blocked")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(panel.visible, "photo.restored")
	_check(not panel.is_open(), "photo.stays_closed")
	_check(_world.catalog_button.visible, "photo.button_restored")

	# --- empty and failed catalogs show localized reasons, never crash ------
	_world.i18n.set_locale("en")
	_check(
		panel.open({"ok": false, "error_code": "bridge_test", "age": "wood", "selected_id": ""}),
		"failed.open"
	)
	_check(panel.is_open(), "failed.is_open")
	_check(panel.row_count() == 0 and panel.empty_visible(), "failed.empty_visible")
	_check(not panel.rows_visible(), "failed.rows_hidden")
	_check(
		panel.empty_text() == "Catalog unavailable: bridge_test",
		"failed.reason"
	)
	_check(panel.focused_kind() == "close", "failed.close_focus")
	_check(_check_esc(panel), "failed.esc_close")
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_check(
		panel.open({"ok": false, "error_code": "bridge_test"})
		and panel.empty_text().contains("Katalog nicht verfügbar")
		and panel.empty_text().contains("bridge_test"),
		"failed.reason_de"
	)
	_check(_check_esc(panel), "failed.esc_close_de")
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_check(panel.open({"ok": true, "items": [], "age": "wood", "selected_id": ""}), "empty.open")
	_check(
		panel.row_count() == 0 and panel.empty_visible()
		and panel.empty_text() == "No starter blueprints available.",
		"empty.reason"
	)
	_check(_check_esc(panel), "empty.esc_close")

	# --- category chips + search + clear + filtered selection --------------
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_smoke_key(KEY_B, true)
	_check(panel.is_open(), "filter.open")
	_check(panel.category_filter() == "all", "filter.reset_category_open")
	_check(panel.search_text() == "", "filter.reset_search_open")
	_check(panel.total_count() == EXPECTED_ROWS, "filter.total_count")
	_check(panel.row_count() == EXPECTED_ROWS, "filter.all_rows")
	_check(panel.filter_bar_visible(), "filter.bar_visible")
	_check(not panel.is_filter_active(), "filter.not_active_open")
	_check(panel.filter_status_text() == "", "filter.status_hidden_open")
	_check(panel.chip_ids() == ["all", "residential", "industry", "civic"], "filter.chip_ids")
	_check(
		panel.chip_text("all") == "All (20)"
		and panel.chip_text("residential") == "Residential (7)"
		and panel.chip_text("industry") == "Industry (8)"
		and panel.chip_text("civic") == "Civic (5)",
		"filter.chip_counts"
	)
	_check(panel.chip_selected("all"), "filter.all_selected")
	_check(
		not panel.chip_selected("residential")
		and not panel.chip_selected("industry")
		and not panel.chip_selected("civic"),
		"filter.only_all_selected"
	)
	var filter_clear: Button = panel.clear_button()
	_check(filter_clear != null and filter_clear.disabled, "filter.clear_disabled_open")
	var filter_search: LineEdit = panel.search_node()
	_check(
		filter_search != null
		and filter_search.focus_mode == Control.FOCUS_ALL
		and not str(filter_search.placeholder_text).is_empty(),
		"filter.search_field"
	)
	_check(filter_search.placeholder_text == "Name, id, category, or age", "filter.search_placeholder")
	_check(panel.focus_ring_style_ok(), "filter.focus_ring")
	_check(panel.focused_id() == "base:workshop", "filter.initial_focus_selected")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "filter.a11y_bounds_open")

	# Left from a row enters the filter bar; Left/Right on a chip changes the
	# active category immediately and keeps chip focus.
	_smoke_key(KEY_LEFT)
	_check(
		panel.focused_kind() == "chip" and panel.focused_id() == "civic",
		"filter.left_enters_bar"
	)
	_check(panel.category_filter() == "all", "filter.focus_no_change")
	_smoke_key(KEY_LEFT)
	_check(
		panel.category_filter() == "industry"
		and panel.focused_kind() == "chip"
		and panel.focused_id() == "industry",
		"filter.chip_left_industry"
	)
	_check(panel.row_count() == 8, "filter.industry_count")
	_check(panel.group_ids() == ["industry"], "filter.industry_groups")
	_check(str(panel.group_labels()[0]).contains("Industry (8)"), "filter.industry_heading")
	_check(panel.filter_status_text() == "Showing 8 of 20 blueprints", "filter.industry_status")
	_check(not filter_clear.disabled, "filter.clear_enabled")
	_check(panel.last_announcement_kind() == "filter", "filter.announce_kind")
	_check(panel.last_announcement().contains("8 of 20"), "filter.announce_count")
	_check(panel.selected_id() == "base:workshop", "filter.selection_kept")
	var industry_rows_ok := true
	for id in panel.row_ids():
		var info: Dictionary = panel.row_info(str(id))
		if str(info.get("category", "")) != "industry":
			industry_rows_ok = false
			break
	_check(industry_rows_ok, "filter.industry_rows")
	_check(
		panel.row_ids().has("base:bakery")
		and panel.row_locked("base:bakery")
		and panel.row_ids().has("base:data_center")
		and panel.row_locked("base:data_center"),
		"filter.locked_rows_retained"
	)
	_smoke_key(KEY_LEFT)
	_check(
		panel.category_filter() == "residential"
		and panel.focused_id() == "residential",
		"filter.chip_left_residential"
	)
	_check(panel.row_count() == 7, "filter.residential_count")
	_check(
		panel.row_ids().has("base:stone_house") and panel.row_locked("base:stone_house"),
		"filter.residential_locked_retained"
	)
	_check(
		panel.selected_id() == "base:workshop"
		and str(_world.blueprint_info.get("id", "")) == "base:workshop",
		"filter.hidden_selection_unchanged"
	)
	_smoke_key(KEY_DOWN)
	_check(
		panel.focused_kind() == "row" and panel.focused_id() == "base:cottage",
		"filter.down_first_row"
	)
	for _step in 3:
		_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "base:stone_house", "filter.focus_locked_row")
	var filter_locked_requests: int = panel.select_requests()
	var filter_locked_attempts: int = panel.locked_attempts()
	_smoke_key(KEY_ENTER)
	_check(panel.locked_attempts() == filter_locked_attempts + 1, "filter.locked_attempt")
	_check(panel.select_requests() == filter_locked_requests, "filter.locked_no_select")
	_check(panel.status_text().contains("Locked"), "filter.locked_status")
	_check(
		str(_world.blueprint_info.get("id", "")) == "base:workshop",
		"filter.locked_world_unchanged"
	)

	# Reach the search field through the Tab ring: End -> last row, Tab -> Close,
	# Tab -> Search. Text-entry keys stay with the field and never trigger world
	# hotkeys or row selection.
	_smoke_key(KEY_END)
	_smoke_key(KEY_TAB)
	_check(panel.focused_kind() == "close", "filter.tab_to_close")
	_smoke_key(KEY_TAB)
	_check(panel.focused_kind() == "search", "filter.tab_to_search")
	_check(panel.focus_owner_path() != "", "filter.search_focused")
	var photo_before_search: bool = _world.photo_mode.is_active()
	var dashboard_before_search: bool = _world.dashboard_visible
	var search_path_before: String = _world.blueprint_path
	var search_requests: int = panel.select_requests()
	_check(not panel.handle_key(KEY_B), "filter.search_b_unclaimed")
	_check(not panel.handle_key(KEY_SPACE), "filter.search_space_unclaimed")
	_check(not panel.handle_key(KEY_A), "filter.search_a_unclaimed")
	_smoke_key(KEY_B, false)
	_smoke_key(KEY_P, false)
	_smoke_key(KEY_G, false)
	_smoke_key(KEY_F1, false)
	_check(panel.is_open(), "filter.search_keys_keep_open")
	_check(panel.focused_kind() == "search", "filter.search_keys_keep_focus")
	_check(_world.photo_mode.is_active() == photo_before_search, "filter.search_no_photo")
	_check(_world.dashboard_visible == dashboard_before_search, "filter.search_no_dashboard")
	_check(_world.blueprint_path == search_path_before, "filter.search_no_world")
	_check(panel.select_requests() == search_requests, "filter.search_no_select")

	panel.set_search_text("  COTTAGE  ", true)
	_check(panel.row_count() == 1 and panel.row_ids() == ["base:cottage"], "filter.search_name")
	_check(panel.focused_kind() == "search", "filter.search_focus_stays")
	_check(panel.filter_status_text() == "Showing 1 of 20 blueprints", "filter.search_count")
	_check(str(panel.group_labels()[0]).contains("Residential (1)"), "filter.search_heading")
	_check(panel.last_announcement_kind() == "filter", "filter.search_announce_kind")
	_check(panel.last_announcement().contains("1 of 20"), "filter.search_announce_count")
	_check(not filter_clear.disabled, "filter.search_clear_enabled")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "filter.a11y_bounds_search")

	panel.set_search_text("base:stone_house", true)
	_check(
		panel.row_count() == 1 and panel.row_ids() == ["base:stone_house"]
		and panel.row_locked("base:stone_house"),
		"filter.search_id_locked"
	)
	panel.set_category("all", false)
	panel.set_search_text("Kate", true)
	_check(panel.row_ids() == ["base:cottage"], "filter.search_de_name_in_en")
	panel.set_search_text("wohngebäude", true)
	_check(panel.row_count() == 7, "filter.search_de_category")
	panel.set_search_text("holz", true)
	_check(panel.row_count() == 7, "filter.search_de_age")
	panel.set_search_text("masonry", true)
	_check(panel.row_count() == 5, "filter.search_age")
	panel.set_search_text("industry", true)
	_check(panel.row_count() == 8, "filter.search_category")
	panel.set_category("industry", false)
	panel.set_search_text("workshop", true)
	_check(panel.row_ids() == ["base:workshop"], "filter.search_and_category")

	# Zero matches show the localized empty state + clear affordance; clear is
	# reachable beside the search field and restores All/empty.
	panel.set_category("residential", true)
	panel.set_search_text("base:data_center", true)
	_check(panel.row_count() == 0, "filter.empty_rows")
	_check(panel.empty_visible() and not panel.rows_visible(), "filter.empty_visible")
	_check(
		panel.empty_text().contains("No blueprints match")
		and panel.empty_text().contains("Clear filters"),
		"filter.empty_text"
	)
	_check(panel.filter_status_text() == "Showing 0 of 20 blueprints", "filter.empty_status")
	_check(panel.last_announcement_kind() == "filter", "filter.empty_announce_kind")
	_check(panel.last_announcement().contains("0 of 20"), "filter.empty_announce")
	_check(not panel.empty_text().contains("!base."), "filter.empty_no_raw")
	_check(panel.selected_id() == "base:workshop", "filter.empty_selection_kept")
	_check(panel.focused_kind() == "search", "filter.empty_focus_kept")
	_smoke_key(KEY_TAB)
	_check(panel.focused_kind() == "clear", "filter.tab_to_clear")
	_smoke_key(KEY_ENTER)
	_check(
		panel.category_filter() == "all" and panel.search_text() == ""
		and panel.row_count() == EXPECTED_ROWS and not panel.is_filter_active(),
		"filter.clear_restores"
	)
	_check(panel.row_ids().has("base:workshop"), "filter.clear_rows_back")
	_check(filter_clear.disabled, "filter.clear_disabled_again")
	_check(panel.focused_kind() == "search", "filter.clear_focus_fallback")
	_check(panel.last_announcement_kind() == "filter", "filter.clear_announce_kind")
	_check(panel.last_announcement().contains("20 of 20"), "filter.clear_announce")

	# EN/DE filter labels differ; German search matches localized German names,
	# category, age, empty copy, and count; a11y stays bounded.
	panel.set_search_text("wood", true)
	_check(panel.row_count() == 7, "filter.en_wood")
	var en_search_placeholder: String = filter_search.placeholder_text
	var en_search_name: String = str(filter_search.accessibility_name)
	var en_clear_text: String = filter_clear.text
	var en_all_chip: String = panel.chip_text("all")
	var en_filter_status: String = panel.filter_status_text()
	var en_empty_note: String = ""
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_check(
		filter_search.placeholder_text != en_search_placeholder
		and not filter_search.placeholder_text.contains("!base."),
		"filter.de_placeholder"
	)
	_check(
		str(filter_search.accessibility_name) != en_search_name
		and not str(filter_search.accessibility_name).is_empty(),
		"filter.de_search_a11y"
	)
	_check(
		filter_clear.text != en_clear_text
		and not filter_clear.text.contains("!base."),
		"filter.de_clear"
	)
	_check(panel.chip_text("all") != en_all_chip and panel.chip_text("all") == "Alle (20)", "filter.de_all")
	_check(panel.chip_text("residential").contains("Wohngebäude (7)"), "filter.de_category_chip")
	panel.set_search_text("holz", true)
	_check(panel.row_count() == 7, "filter.de_holz")
	_check(
		panel.filter_status_text().contains("7 von 20")
		and panel.filter_status_text() != en_filter_status,
		"filter.de_status"
	)
	panel.set_search_text("zzz", true)
	_check(
		panel.empty_visible() and panel.empty_text().contains("Keine Baupläne passen"),
		"filter.de_empty"
	)
	_check(not panel.empty_text().contains("!base."), "filter.de_empty_raw")
	_check(panel.last_announcement_kind() == "filter", "filter.de_announce_kind")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "filter.a11y_bounds_de")
	panel.configure(_world.i18n)
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_check(filter_search.placeholder_text == en_search_placeholder, "filter.en_restore")
	panel.set_search_text("", true)
	_check(panel.row_count() == EXPECTED_ROWS, "filter.en_restore_rows")

	# Selection through a filtered row uses the existing starter path and keeps
	# the active filter/search after the world refreshes the catalog.
	panel.set_category("residential", false)
	panel.set_search_text("tent", true)
	_check(panel.row_ids() == ["base:tent"], "filter.select_filtered_row")
	_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "base:tent", "filter.select_focus_row")
	var filter_select_requests: int = panel.select_requests()
	_smoke_key(KEY_ENTER)
	_check(panel.select_requests() == filter_select_requests + 1, "filter.select_request")
	_check(str(_world.blueprint_info.get("id", "")) == "base:tent", "filter.select_world")
	_check(panel.selected_id() == "base:tent", "filter.select_panel")
	_check(
		panel.category_filter() == "residential" and panel.search_text() == "tent"
		and panel.row_ids() == ["base:tent"],
		"filter.select_refresh_keeps_filter"
	)
	_check(panel.focused_id() == "base:tent", "filter.select_focus_stays")
	_check(panel.last_announcement_kind() == "select", "filter.select_announce_kind")
	_check(_world.preview_validation.has("ok"), "filter.select_preview")

	# Pad: Left reaches the filter bar, A activates a chip, Right cycles chips,
	# Down enters filtered rows, and B closes without pausing; reopening resets
	# the filter to All/empty.
	panel.clear_filters(false)
	_check(panel.row_count() == EXPECTED_ROWS, "filter.pad_clear")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(
		panel.focused_kind() == "chip" and panel.focused_id() == "civic",
		"filter.pad_enter_bar"
	)
	_pad(_world, JOY_BUTTON_A)
	_check(
		panel.category_filter() == "civic" and panel.row_count() == 5,
		"filter.pad_activate_chip"
	)
	_check(panel.last_announcement().contains("5 of 20"), "filter.pad_chip_announce")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(
		panel.category_filter() == "all" and panel.row_count() == EXPECTED_ROWS,
		"filter.pad_cycle_all"
	)
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(
		panel.focused_kind() == "row" and panel.focused_id() == "base:cottage",
		"filter.pad_to_rows"
	)
	_pad(_world, JOY_BUTTON_B)
	_check(not panel.is_open(), "filter.pad_close")
	_check(not get_tree().paused, "filter.pad_no_pause")
	_check(
		_world.get_viewport().gui_get_focus_owner() == _world._build_pad,
		"filter.pad_focus_return"
	)
	_smoke_key(KEY_B, true)
	_check(panel.is_open(), "filter.reopen")
	_check(
		panel.category_filter() == "all" and panel.search_text() == ""
		and panel.row_count() == EXPECTED_ROWS and not panel.is_filter_active()
		and filter_clear.disabled and panel.filter_status_text() == "",
		"filter.reopen_resets"
	)
	_check(panel.selected_id() == "base:tent", "filter.reopen_selected_id")
	_check(panel.focused_id() == "base:tent", "filter.reopen_focus_selected")
	_check(panel.last_reveal_instant(), "filter.reduced_instant")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "filter.close_esc")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "filter.close_no_pause")

	# --- bounded layout at 150/200%: footer reachable, modal above the HUD ---
	var layout_ok := await _check_scaled_layout(panel)
	_check(layout_ok, "marker.layout_fit")

	# --- read-only: no world/simulation checksum or save file changed -------
	var readonly_ok := true
	readonly_ok = _check(
		str(_world.core.world_placement_checksum()) == placement_before,
		"readonly.placements"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.construction_checksum()) == construction_before,
		"readonly.construction"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.population_checksum()) == population_before,
		"readonly.population"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.economy_checksum()) == economy_before,
		"readonly.economy"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.services_checksum()) == services_before,
		"readonly.services"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.utilities_checksum()) == utilities_before,
		"readonly.utilities"
	) and readonly_ok
	readonly_ok = _check(
		FileAccess.file_exists(save_path) == save_existed_before,
		"readonly.no_save"
	) and readonly_ok
	_check(readonly_ok, "marker.readonly")

	_report()


func _check_esc(panel) -> bool:
	_check(panel.handle_key(KEY_ESCAPE), "close.key")
	return not panel.is_open()


func _settle_frames(count: int) -> void:
	for _index in count:
		await get_tree().process_frame


## 150/200% UI-scale contract (docs/102): the catalog body shrinks inside a
## bounded panel, the hint and Copy/Export/Close footer stay inside the
## viewport, the modal draws above the HUD chips and time cluster sharing its
## CanvasLayer, and 100% keeps the authored panel height.
func _check_scaled_layout(panel) -> bool:
	var ok := true
	var window := get_window()
	var original_size: Vector2i = window.size
	var original_scale := float(window.content_scale_factor)
	window.size = Vector2i(1920, 1080)
	await _settle_frames(3)
	_smoke_key(KEY_B, true)
	await _settle_frames(6)
	ok = _check(panel.is_open(), "layout.open_100") and ok
	var authored_height: float = panel.panel_node().size.y
	ok = _check(authored_height > 0.0, "layout.authored_height") and ok
	for percent in [150, 200]:
		MenuSettings.apply_ui_scale(percent / 100.0)
		await _settle_frames(6)
		var viewport := get_viewport().get_visible_rect()
		ok = _check(
			viewport.size.is_equal_approx(
				Vector2(1920.0, 1080.0) / (percent / 100.0)
			),
			"layout.%d.viewport" % percent
		) and ok
		var panel_rect: Rect2 = panel.panel_node().get_global_rect()
		ok = _check(
			panel_rect.position.y >= -0.5 and panel_rect.end.y <= viewport.end.y + 0.5,
			"layout.%d.panel_inside" % percent
		) and ok
		var scroll: ScrollContainer = panel.panel_node().find_child(
			"RowsScroll", true, false
		)
		var hint: Control = panel.panel_node().find_child("Hint", true, false)
		var actions: Control = panel.panel_node().find_child("Actions", true, false)
		ok = _check(scroll != null and scroll.size.y <= 360.0,
			"layout.%d.body_bounded" % percent) and ok
		for entry in [["scroll", scroll], ["hint", hint], ["actions", actions]]:
			if entry[1] == null:
				continue
			var rect: Rect2 = (entry[1] as Control).get_global_rect()
			ok = _check(
				rect.position.y >= -0.5 and rect.end.y <= viewport.end.y + 0.5,
				"layout.%d.%s_inside" % [percent, entry[0]]
			) and ok
		for action in [panel.copy_button(), panel.export_button(), panel.close_button()]:
			if action == null:
				continue
			var rect: Rect2 = action.get_global_rect()
			ok = _check(
				action.visible and rect.end.y <= viewport.end.y + 0.5
				and rect.position.x >= -0.5 and rect.end.x <= viewport.end.x + 0.5,
				"layout.%d.action_inside.%s" % [percent, action.name]
			) and ok
		ok = _check(
			panel.z_index > _world.catalog_button.z_index,
			"layout.%d.above_catalog_button" % percent
		) and ok
		ok = _check(
			panel.z_index > _world.time_controls.z_index,
			"layout.%d.above_time_cluster" % percent
		) and ok
		if percent == 200:
			ok = _check(scroll.size.y < 360.0, "layout.200.body_shrank") and ok
			var bar := scroll.get_v_scroll_bar()
			ok = _check(bar.max_value > bar.page, "layout.200.rows_scrollable") and ok
	MenuSettings.apply_ui_scale(original_scale)
	await _settle_frames(6)
	ok = _check(
		is_equal_approx(panel.panel_node().size.y, authored_height),
		"layout.100.authored_height"
	) and ok
	_smoke_key(KEY_ESCAPE)
	await _settle_frames(2)
	window.size = original_size
	await _settle_frames(2)
	return ok


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close", "search", "search_placeholder",
		"search_desc", "clear", "clear_desc", "filter_status",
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
			or str(snapshot.get("clear_desc", "")).is_empty():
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


func _restore_and_report() -> void:
	MenuSettings.apply_reduced_motion(false)
	_report()


func _report() -> void:
	MenuSettings.apply_reduced_motion(false)
	if _failures.is_empty():
		print(
			"BUILD_CATALOG status=ok checks=%d open=1 rows=%d select=1 locked=1 cost=1 close=1 pad=1 readonly=1 i18n=1"
			% [_checks, EXPECTED_ROWS]
		)
		print(
			"BUILD_CATALOG_FILTER status=ok checks=%d all=1 category=1 search=1 de=1 empty=1 clear=1 select=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Build catalog smoke failed: " + ", ".join(_failures))
	print("BUILD_CATALOG status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	print("BUILD_CATALOG_FILTER status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
