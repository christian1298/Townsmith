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
##   - empty and failed catalogs show localized reasons and never crash;
##   - Reduced motion reveals instantly; photo mode hides the panel and blocks
##     Ctrl+B; the HUD button is focusable; `B` still cycles the starter kit;
##   - no world, construction, population, or economy checksum and no save file
##     is written.
##
## Run with `--headless`; prints exactly:
##   BUILD_CATALOG status=ok checks=<n> open=1 rows=20 select=1 locked=1 cost=1 close=1 pad=1 readonly=1 i18n=1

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


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close",
	]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	if str(snapshot.get("title", "")).is_empty() \
			or str(snapshot.get("panel", "")).is_empty() \
			or str(snapshot.get("description", "")).is_empty() \
			or str(snapshot.get("hint", "")).is_empty() \
			or str(snapshot.get("close", "")).is_empty():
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
		get_tree().quit(0)
		return
	push_error("Build catalog smoke failed: " + ", ".join(_failures))
	print("BUILD_CATALOG status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
