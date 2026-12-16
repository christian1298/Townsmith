extends Node

## Headless contract for the read-only placement preview stats card (docs/100
## B-100, docs/101, docs/102).
##
## Boots the real `world_placement.tscn`, selects real starter blueprints
## through the existing starter/catalog/B-cycle paths, and checks the card the
## world actually renders:
##   - fixed bounded rows for name/category/age, rotated footprint, cost and
##     first installment, solid-voxel materials, resident/job capacity,
##     service/utility effect, upkeep/tax class, structure limits, and the
##     requirement/age-lock note;
##   - real Cottage/Workshop/Longhouse metadata, rotation footprint swap, plain
##     `B` cycle, catalog selection, catalog locked refusal, and synthetic
##     locked/partial states (no fabricated zeros, `—` plus localized reasons);
##   - visible on an invalid water ghost beside the existing HUD reason;
##   - hidden in modal panels (catalog, controls help, pause), non-placement
##     modes (road, bulldoze), and photo mode; restored after exit;
##   - EN/DE labels and values differ, pseudo-expanded strings stay <=120 chars
##     in accessibility fields, Reduced motion needs no branch, and the card
##     never takes focus/input or adds a chord;
##   - unchanged updates/refresh while static (no per-frame bridge call or
##     allocation), and no world, construction, population, economy, civic,
##     utility, placement, or save change.
##
## Run with `--headless`; prints exactly:
##   PLACEMENT_STATS status=ok checks=<n> cost=1 footprint=1 capacity=1 effect=1 locked=1 missing=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIMIT := 120
const EXPECTED_ROWS := 11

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

	var panel = _world.placement_stats
	if not _check(panel != null, "setup.panel"):
		_restore_and_report()
		return
	if not _check(_world.hud_panel != null and _world.hud_panel.is_ancestor_of(panel), "setup.in_hud"):
		_restore_and_report()
		return
	if not _check(panel.focus_mode == Control.FOCUS_NONE, "setup.no_focus"):
		_restore_and_report()
		return
	_check(panel.mouse_filter == Control.MOUSE_FILTER_IGNORE, "setup.pass_pointer")
	_check(not UiMotion.is_active(panel), "setup.no_tween")
	_check(is_equal_approx(panel.modulate.a, 1.0), "setup.visible_alpha")
	_check(_world.get_viewport().gui_get_focus_owner() != panel, "setup.no_focus_steal")

	# Select the real Cottage through the existing starter path.
	if not _check(_world._refresh_starter_order(), "fixture.order"):
		_restore_and_report()
		return
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if not _check(
		cottage_index >= 0 and _world._select_starter(cottage_index, false),
		"fixture.cottage"
	):
		_restore_and_report()
		return
	_world._update_hud()

	var placement_before := str(_world.core.world_placement_checksum())
	var construction_before := str(_world.core.construction_checksum())
	var population_before := str(_world.core.population_checksum())
	var economy_before := str(_world.core.economy_checksum())
	var services_before := str(_world.core.services_checksum())
	var utilities_before := str(_world.core.utilities_checksum())
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)
	var count_before: int = _world.core.world_placement_count()

	# --- live Cottage facts ------------------------------------------------
	_check(panel.visible, "live.visible")
	_check(panel.title_text() == "Placement preview", "live.title")
	_check(panel.row_count() == EXPECTED_ROWS, "live.rows_fixed")
	_check(
		Array(panel.row_order()) == [
			"blueprint", "category", "age", "footprint", "cost", "materials",
			"capacity", "effect", "upkeep", "structure", "requirement",
		],
		"live.row_order"
	)
	_check(panel.row_label("blueprint") == "Blueprint", "live.label_blueprint")
	_check(panel.row_value("blueprint") == "Cottage", "live.name")
	_check(panel.row_value("category") == "Residential", "live.category")
	_check(panel.row_value("age") == "Wood · Available", "live.age")
	_check(panel.row_value("requirement") == "None", "live.requirement")
	_check(panel.row_value("footprint") == "6.4 × 6.4 m", "live.footprint")
	_check(
		panel.row_value("cost").contains("12,000 total")
		and panel.row_value("cost").contains("360.00 first payment"),
		"cost.value_en"
	)
	_check(
		not panel.row_missing("materials")
		and panel.row_value("materials").ends_with(" L")
		and panel.row_value("materials") != "—",
		"materials.value"
	)
	_check(
		panel.row_value("capacity") == "Residents 4 · Jobs 0",
		"capacity.value"
	)
	_check(
		panel.row_missing("effect")
		and panel.row_value("effect") == "—"
		and panel.row_rendered("effect").contains("— · ")
		and panel.row_reason("effect").contains("no service or utility effect"),
		"effect.missing"
	)
	_check(
		panel.row_missing("upkeep")
		and panel.row_value("upkeep") == "—"
		and panel.row_reason("upkeep").contains("no upkeep or tax class"),
		"upkeep.missing"
	)
	_check(
		not panel.row_missing("structure")
		and panel.row_value("structure").contains("Timber frame")
		and panel.row_value("structure").contains("stories")
		and panel.row_value("structure").contains(" m"),
		"structure.limits"
	)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "live.a11y_bounds")
	_check(not _state_has_raw_key(panel), "live.no_raw_keys")

	# --- rotation swaps footprint and updates the card ---------------------
	var longhouse_index: int = _world.starter_ids.find("base:longhouse")
	if _check(longhouse_index >= 0 and _world._select_starter(longhouse_index, false), "rotate.select"):
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		_check(panel.row_value("footprint") == "9.6 × 6.4 m", "rotate.footprint_0")
		_world._rotate_placement()
		_check(panel.row_value("footprint") == "6.4 × 9.6 m", "rotate.footprint_90")
		for _step in 3:
			_world._rotate_placement()
		_check(panel.row_value("footprint") == "9.6 × 6.4 m", "rotate.footprint_restored")

	# --- plain B cycles the armed starter and refreshes the row ------------
	var before_cycle: String = panel.row_value("blueprint")
	_smoke_key(KEY_B, false)
	_check(panel.row_value("blueprint") != before_cycle, "cycle.changed")
	_check(panel.row_value("blueprint") == "Workshop", "cycle.workshop")

	# --- build catalog modal hides the card, selects and refuses locked ----
	_world._open_build_catalog()
	_check(_world.build_catalog.is_open(), "catalog.open")
	_check(not panel.visible, "catalog.hides")
	_world._on_build_catalog_select_requested("base:cottage")
	_check(not panel.visible, "catalog.stays_hidden_on_select")
	_world._close_build_catalog()
	_check(not _world.build_catalog.is_open(), "catalog.closed")
	_check(panel.visible, "catalog.restores")
	_check(panel.row_value("blueprint") == "Cottage", "catalog.selected_cottage")
	_check(panel.row_value("category") == "Residential", "catalog.category")
	_world._open_build_catalog()
	var rejected_before: String = panel.row_value("blueprint")
	_world._on_build_catalog_select_requested("base:stone_house")
	_world._close_build_catalog()
	_check(panel.row_value("blueprint") == rejected_before, "locked.refusal_keeps_blueprint")
	_check(panel.visible, "locked.restores_card")

	# Synthetic locked starter state: proves the age-lock row and requirement
	# note even though the Wood-age catalog refuses selecting the real row.
	var locked_state := _protected_blueprint_state(
		"base:stone_house", "Stone House", "residential", "masonry", false
	)
	panel.refresh(locked_state)
	_check(panel.row_value("blueprint") == "Stone House", "locked.name")
	_check(panel.row_value("category") == "Residential", "locked.category")
	_check(panel.row_value("age") == "Masonry · Locked", "locked.age")
	_check(
		panel.row_value("requirement") == "Requires the Masonry age (city: Wood)",
		"locked.requirement"
	)
	_check(
		panel.row_value("structure").contains("Load-bearing stone"),
		"locked.system_i18n"
	)
	_check(panel.row_missing("effect") and panel.row_missing("upkeep"), "locked.missing_scope")

	# Partial/unknown metadata renders — plus a localized reason for every row,
	# never a fabricated zero.
	var missing_keys := {
		"blueprint": "base.ui.placement_stats.missing.name",
		"category": "base.ui.placement_stats.missing.category",
		"age": "base.ui.placement_stats.missing.age",
		"footprint": "base.ui.placement_stats.missing.footprint",
		"cost": "base.ui.placement_stats.missing.cost",
		"materials": "base.ui.placement_stats.missing.materials",
		"capacity": "base.ui.placement_stats.missing.capacity",
		"effect": "base.ui.placement_stats.missing.no_effect",
		"upkeep": "base.ui.placement_stats.missing.no_upkeep",
		"structure": "base.ui.placement_stats.missing.no_structure",
		"requirement": "base.ui.placement_stats.missing.no_requirement",
	}
	panel.refresh({
		"blueprint_id": "local:partial",
		"name": "",
		"city_age": "wood",
		"missing": missing_keys,
	})
	var all_missing := true
	for field in panel.row_order():
		all_missing = all_missing and panel.row_missing(str(field))
		all_missing = all_missing and panel.row_value(str(field)) == "—"
		all_missing = all_missing and not panel.row_reason(str(field)).is_empty()
		all_missing = all_missing and panel.row_rendered(str(field)).begins_with("— · ")
	_check(all_missing, "missing.all_rows")
	_check(panel.row_value("blueprint") == "—" and panel.row_reason("blueprint").contains("no name"), "missing.name")
	_check(panel.row_value("capacity") == "—" and panel.row_reason("capacity").contains("no capacity"), "missing.capacity")
	_check(panel.row_value("requirement") == "—" and panel.row_reason("requirement").contains("no age requirement"), "missing.requirement")

	# Restore the real armed blueprint through real selections; the synthetic
	# panel state never touched the world's armed blueprint.
	var tent_index: int = _world.starter_ids.find("base:tent")
	if _check(
		tent_index >= 0 and _world._select_starter(tent_index, false)
		and _world._select_starter(cottage_index, false),
		"restore.cottage"
	):
		_world._update_hud()
	_check(panel.row_value("blueprint") == "Cottage", "restore.real_state")

	# --- age change refreshes once and never per frame ---------------------
	var updates_before: int = int(_world.placement_stats_snapshot().get("updates", 0))
	_world._refresh_placement_stats("masonry")
	_check(
		int(_world.placement_stats_snapshot().get("updates", 0)) > updates_before,
		"age.updates"
	)
	_check(str(_world.placement_stats_snapshot().get("starter_age", "")) == "masonry", "age.cache_masonry")
	_world._refresh_placement_stats("wood")
	_check(str(_world.placement_stats_snapshot().get("starter_age", "")) == "wood", "age.cache_wood")
	var updates_steady: int = int(_world.placement_stats_snapshot().get("updates", 0))
	var refreshes_steady: int = panel.refresh_count()
	for _step in 5:
		_world._sync_placement_stats_visibility()
	_world._update_hud()
	_check(int(_world.placement_stats_snapshot().get("updates", 0)) == updates_steady, "steady.no_updates")
	_check(panel.refresh_count() == refreshes_steady, "steady.no_refresh")

	# --- invalid water ghost keeps the card visible beside the HUD reason ---
	_world.target_x = 128.0
	_world.target_z = 128.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	_check(not _world.preview_valid and _world.preview_error == "water", "invalid.preview")
	_check(panel.visible and panel.row_value("blueprint") == "Cottage", "invalid.card_visible")
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	_check(_world.preview_valid, "invalid.restored_preview")

	# --- hidden in non-placement modes, modals, and photo mode -------------
	_world._toggle_road_mode()
	_check(not panel.visible, "mode.road_hidden")
	_world._toggle_road_mode()
	_check(panel.visible, "mode.road_restored")
	_world._toggle_bulldoze_mode()
	_check(not panel.visible, "mode.bulldoze_hidden")
	_world._cancel_bulldoze()
	_check(panel.visible, "mode.bulldoze_restored")

	_world._open_controls_help()
	_check(_world.controls_help.is_open() and not panel.visible, "modal.controls_hidden")
	_world._close_controls_help()
	_check(panel.visible, "modal.controls_restored")

	_world._open_pause_menu()
	_check(_world.pause_menu.is_open() and not panel.visible, "modal.pause_hidden")
	_world.pause_menu.resume()
	_world._sync_placement_stats_visibility()
	_check(panel.visible, "modal.pause_restored")

	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not panel.visible, "photo.hidden")
	_world._sync_placement_stats_visibility()
	_check(not panel.visible, "photo.stays_hidden")
	_check(_world._exit_photo_mode(), "photo.exit")
	_world._sync_placement_stats_visibility()
	_check(panel.visible, "photo.restored")

	# --- EN/DE localized labels, values, and bounded a11y -------------------
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_title: String = panel.title_text()
	var en_label: String = panel.row_label("blueprint")
	var en_name: String = panel.row_value("blueprint")
	var en_category: String = panel.row_value("category")
	var en_age: String = panel.row_value("age")
	var en_cost: String = panel.row_value("cost")
	var en_capacity: String = panel.row_value("capacity")
	var en_effect: String = panel.row_reason("effect")
	var en_structure: String = panel.row_value("structure")
	var en_requirement: String = panel.row_value("requirement")
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_world._update_hud()
	_check(panel.title_text() == "Platzierungsvorschau" and panel.title_text() != en_title, "i18n.title")
	_check(panel.row_label("blueprint") == "Bauplan" and panel.row_label("blueprint") != en_label, "i18n.label")
	_check(panel.row_label("category") == "Kategorie", "i18n.label_category")
	_check(panel.row_label("footprint") == "Grundfläche", "i18n.label_footprint")
	_check(panel.row_label("structure") == "Tragwerk", "i18n.label_structure")
	_check(panel.row_label("requirement") == "Voraussetzung", "i18n.label_requirement")
	_check(panel.row_value("blueprint") == "Kate" and panel.row_value("blueprint") != en_name, "i18n.name")
	_check(panel.row_value("category") == "Wohngebäude" and panel.row_value("category") != en_category, "i18n.category")
	_check(panel.row_value("age") == "Holz · Verfügbar" and panel.row_value("age") != en_age, "i18n.age")
	_check(
		panel.row_value("cost").contains("12.000 gesamt")
		and panel.row_value("cost").contains("360,00 erste Rate")
		and panel.row_value("cost") != en_cost,
		"i18n.cost"
	)
	_check(
		panel.row_value("capacity") == "Bewohner 4 · Arbeitsplätze 0"
		and panel.row_value("capacity") != en_capacity,
		"i18n.capacity"
	)
	_check(
		panel.row_reason("effect").contains("Dienst- oder Versorgungswirkung")
		and panel.row_reason("effect") != en_effect
		and panel.row_rendered("effect").begins_with("— · "),
		"i18n.effect"
	)
	_check(
		panel.row_value("structure").contains("Fachwerk")
		and panel.row_value("structure") != en_structure,
		"i18n.structure"
	)
	_check(panel.row_value("requirement") == "Keine" and panel.row_value("requirement") != en_requirement, "i18n.requirement")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.a11y_bounds")
	_check(not _state_has_raw_key(panel), "i18n.no_raw_keys")
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_world._update_hud()
	_check(panel.title_text() == en_title, "i18n.restore")
	_check(panel.row_value("blueprint") == en_name, "i18n.restore_name")
	_check(panel.accessibility_snapshot().size() == en_snapshot.size(), "i18n.snapshot_shape")

	# Pseudo-expanded long strings are clipped to 120 chars in accessibility
	# names/descriptions while the visible row labels/layout stay bounded.
	var long_text := "«" + "Long pseudo expanded placement stats text ".repeat(4) + "»"
	var pseudo_keys := [
		"base.ui.placement_stats.title",
		"base.ui.placement_stats.a11y.title",
		"base.ui.placement_stats.a11y.description",
		"base.ui.placement_stats.row.blueprint",
		"base.ui.placement_stats.row.category",
		"base.ui.placement_stats.row.age",
		"base.ui.placement_stats.row.footprint",
		"base.ui.placement_stats.row.cost",
		"base.ui.placement_stats.row.materials",
		"base.ui.placement_stats.row.capacity",
		"base.ui.placement_stats.row.effect",
		"base.ui.placement_stats.row.upkeep",
		"base.ui.placement_stats.row.structure",
		"base.ui.placement_stats.row.requirement",
		"base.ui.placement_stats.age_available",
		"base.ui.placement_stats.cost_value",
		"base.ui.placement_stats.materials_value",
		"base.ui.placement_stats.capacity_value",
		"base.ui.placement_stats.structure_value",
		"base.ui.placement_stats.requirement_none",
		"base.ui.placement_stats.missing.no_effect",
		"base.ui.placement_stats.missing.no_upkeep",
		"base.ui.placement_stats.system.timber_frame",
		"base.ui.build_catalog.age.wood",
		"base.ui.building_detail.kind.residential",
	]
	var pseudo_table := {}
	for key in pseudo_keys:
		pseudo_table[str(key)] = long_text
	_world.i18n.set_override_table(pseudo_table)
	panel.configure(_world.i18n)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "pseudo.a11y_bounds")
	_check(not _state_has_raw_key(panel), "pseudo.no_raw_keys")
	_world.i18n.set_override_table({})
	panel.configure(_world.i18n)
	_world._update_hud()
	_check(panel.title_text() == en_title, "pseudo.restore")

	# --- read-only: no store/checksum or save file change -------------------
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
		_world.core.world_placement_count() == count_before,
		"readonly.count"
	) and readonly_ok
	readonly_ok = _check(
		FileAccess.file_exists(save_path) == save_existed_before,
		"readonly.no_save"
	) and readonly_ok
	_check(readonly_ok, "marker.readonly")
	_report()


func _protected_blueprint_state(
	id: String, name: String, category: String, age: String, available: bool
) -> Dictionary:
	return {
		"blueprint_id": id,
		"name": name,
		"category": category,
		"age": age,
		"age_available": available,
		"city_age": "wood",
		"footprint": [6.4, 6.4],
		"material_cost": 32000.0,
		"first_payment": 960.0,
		"solid_voxels": 200,
		"resident_capacity": 8,
		"job_slots": 0,
		"structure": {
			"present": true,
			"valid": true,
			"system": "load_bearing_stone",
			"system_name": "load-bearing stone",
			"stories": 2,
			"height_m": 6.4,
			"effective_max_stories": 3,
			"effective_max_height_m": 12.0,
		},
		"requirement": {
			"kind": "age_locked",
			"age": age,
			"city_age": "wood",
		},
		"missing": {
			"effect": "base.ui.placement_stats.missing.no_effect",
			"upkeep": "base.ui.placement_stats.missing.no_upkeep",
		},
	}


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in ["title", "panel", "description", "title_node"]:
		var value := str(snapshot.get(field, ""))
		if value.is_empty() or value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	if str(snapshot.get("panel", "")).is_empty():
		return false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		for field in ["label", "name", "description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
		if str(entry.get("name", "")).is_empty() or str(entry.get("label", "")).is_empty():
			return false
		if bool(entry.get("missing", false)) and str(entry.get("reason", "")).is_empty():
			return false
	return true


func _state_has_raw_key(panel) -> bool:
	var snapshot: Dictionary = panel.accessibility_snapshot()
	for field in ["title", "panel", "description", "title_node"]:
		if str(snapshot.get(field, "")).contains("!base."):
			return true
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		for field in ["label", "value", "reason", "name", "description"]:
			if str(entry.get(field, "")).contains("!base."):
				return true
	for field in panel.row_order():
		for text in [panel.row_label(str(field)), panel.row_value(str(field)), panel.row_reason(str(field)), panel.row_rendered(str(field))]:
			if str(text).contains("!base."):
				return true
	return false


func _smoke_key(code: int, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	_world._unhandled_input(event)


func _restore_and_report() -> void:
	MenuSettings.apply_reduced_motion(false)
	_report()


func _report() -> void:
	MenuSettings.apply_reduced_motion(false)
	if _failures.is_empty():
		print(
			"PLACEMENT_STATS status=ok checks=%d cost=1 footprint=1 capacity=1 effect=1 locked=1 missing=1 readonly=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Placement stats smoke failed: " + ", ".join(_failures))
	print("PLACEMENT_STATS status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
