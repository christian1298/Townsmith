extends Control

## Headless contract for F1 Maintenance item sort modes (docs/57 §5.12,
## docs/102).
##
## Drives the real MaintenancePanel plus the world scene:
##   default   - Default preserves the historical item order (placement id
##               ascending, input order tie, missing ids last), its exact Copy/
##               Export bytes, and resets on reveal/open;
##   cost      - repair cost descending with unavailable costs last;
##   condition - condition ascending (worst first) with unavailable last;
##   name      - natural case-insensitive name ascending (Depot 2 before
##               Depot 10) with empty names last;
##   tie       - equal keys fall back to placement id ascending and then input
##               order, independent of payload order;
##   export    - displayed model order, Copy, and Export TSV share the active
##               order while summary rows stay unchanged;
##   focus     - the Sort row is focusable with the gold ring and bounded a11y;
##   pad       - D-pad/keyboard cycle modes, Up/Down leave the row, empty/
##               unavailable/hidden states refuse;
##   i18n      - EN/DE labels differ without raw keys; pseudo-expanded a11y
##               stays within 120/240 characters;
##   readonly  - sorting never mutates panel state, world checksums, or saves.
##
## Run with `--headless`; prints exactly:
##   MAINTENANCE_SORT status=ok checks=<n> cost=1 condition=1 name=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const MaintenancePanel = preload("res://maintenance_panel.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const SORT_ORDER := ["default", "cost", "condition", "name"]
const SORT_I18N_KEYS := [
	"base.ui.maintenance.sort.label",
	"base.ui.maintenance.sort.default",
	"base.ui.maintenance.sort.cost",
	"base.ui.maintenance.sort.condition",
	"base.ui.maintenance.sort.name",
	"base.ui.maintenance.sort.a11y_name",
	"base.ui.maintenance.sort.a11y_desc",
	"base.ui.maintenance.sort.announce",
	"base.ui.maintenance.sort.announce_empty",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _fixture() -> Dictionary:
	return {
		"ok": true,
		"found": true,
		"count": 6,
		"eligible": 6,
		"cost": 225.0,
		"total_cost": 225.0,
		"balance": 1000.0,
		"treasury_open": true,
		"affordable": true,
		"can_repair": true,
		"code": "",
		"monthly_income_gain": 3.0,
		"skips": {"not_complete": 0, "at_full_condition": 0},
		"skipped": 0,
		"items": [
			{"id": 3, "name": "Depot 10", "condition_before": 0.5, "cost": 50.0},
			{"id": 1, "name": "Depot 2", "condition_before": 0.25, "cost": 50.0},
			{"id": 5, "name": "Annex", "condition_before": 0.9, "cost": 10.0},
			{"id": 2},
			{"id": 4, "name": "depot 1", "condition_before": 0.25, "cost": 100.0},
			{"id": 6, "name": "Annex", "condition_before": 0.9, "cost": 10.0},
		],
	}


func _tie_payload() -> Dictionary:
	var data := _fixture()
	data["count"] = 2
	data["eligible"] = 2
	data["items"] = [
		{"id": 7, "name": "Zed", "condition_before": 0.5, "cost": 5.0},
		{"id": 7, "name": "Alpha", "condition_before": 0.5, "cost": 5.0},
	]
	return data


func _missing_id_payload() -> Dictionary:
	var data := _fixture()
	data["count"] = 3
	data["eligible"] = 3
	data["items"] = [
		{"id": 9, "name": "Has id 9"},
		{"name": "No id"},
		{"id": 8, "name": "Has id 8"},
	]
	return data


func _expected_ids(mode: String) -> Array:
	match mode:
		"cost":
			return [4, 1, 3, 5, 6, 2]
		"condition":
			return [1, 4, 3, 5, 6, 2]
		"name":
			return [5, 6, 4, 1, 3, 2]
	return [1, 2, 3, 4, 5, 6]


## Placement id cells of the exported `Eligible building` Name rows, in order.
func _export_item_ids(rows: Array) -> Array:
	var ids: Array = []
	for raw in rows:
		if not (raw is Array):
			continue
		var cells: Array = raw
		if cells.size() >= 5 and str(cells[0]) == "Eligible building" \
				and str(cells[2]) == "Name":
			ids.append(str(cells[1]))
	return ids


func _summary_rows(rows: Array) -> Array:
	var summary: Array = []
	for raw in rows:
		if raw is Array and str((raw as Array)[0]) == "Summary":
			summary.append(raw)
	return summary


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	var default_ok := true
	var cost_ok := true
	var condition_ok := true
	var name_ok := true
	var tie_ok := true
	var export_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var base := OS.get_user_data_dir().path_join("maintenance_sort_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var i18n = WorldI18n.new("en")
	var panel = MaintenancePanel.new()
	panel.name = "MaintenanceSortPanel"
	add_child(panel)
	panel.configure(i18n)
	panel.set_export_dir(base.path_join("exports"))
	await get_tree().process_frame

	# --- Default: historical order, export bytes, reveal reset -------------
	panel.refresh(_fixture())
	var default_text: String = panel.export_text()
	var default_rows_json := JSON.stringify(panel.export_rows())
	default_ok = _check(panel.sort_mode() == "default", "default.initial_mode") \
		and default_ok
	default_ok = _check(
		panel.ordered_item_ids() == [1, 2, 3, 4, 5, 6],
		"default.id_order") and default_ok
	default_ok = _check(
		_export_item_ids(panel.export_rows()) == ["1", "2", "3", "4", "5", "6"],
		"default.export_order") and default_ok
	panel.select_sort("cost", false)
	panel.select_sort("default", false)
	default_ok = _check(
		panel.export_text() == default_text
			and JSON.stringify(panel.export_rows()) == default_rows_json,
		"default.roundtrip_bytes") and default_ok
	panel.select_sort("name", false)
	panel.reveal()
	default_ok = _check(
		panel.sort_mode() == "default" and panel.last_reveal_instant(),
		"default.reveal_reset") and default_ok

	# --- Cost: descending, unavailable last, id tie ------------------------
	panel.select_sort("cost", false)
	cost_ok = _check(
		panel.sort_mode() == "cost"
			and panel.ordered_item_ids() == _expected_ids("cost"),
		"cost.id_order") and cost_ok
	cost_ok = _check(
		_export_item_ids(panel.export_rows()) == ["4", "1", "3", "5", "6", "2"],
		"cost.export_order") and cost_ok
	cost_ok = _check(
		panel.sort_text() == "Sort: Cost (6)",
		"cost.label") and cost_ok

	# --- Condition: worst first, unavailable last -------------------------
	panel.select_sort("condition", false)
	condition_ok = _check(
		panel.sort_mode() == "condition"
			and panel.ordered_item_ids() == _expected_ids("condition"),
		"condition.id_order") and condition_ok
	condition_ok = _check(
		_export_item_ids(panel.export_rows())
			== ["1", "4", "3", "5", "6", "2"],
		"condition.export_order") and condition_ok
	condition_ok = _check(
		panel.sort_text() == "Sort: Condition (6)",
		"condition.label") and condition_ok

	# --- Name: natural case-insensitive, empty last ------------------------
	panel.select_sort("name", false)
	name_ok = _check(
		panel.sort_mode() == "name"
			and panel.ordered_item_ids() == _expected_ids("name"),
		"name.id_order") and name_ok
	name_ok = _check(
		panel.ordered_item_names()
			== ["Annex", "Annex", "depot 1", "Depot 2", "Depot 10", ""],
		"name.natural_order") and name_ok
	name_ok = _check(
		_export_item_ids(panel.export_rows()) == ["5", "6", "4", "1", "3", "2"],
		"name.export_order") and name_ok

	# --- Tie-breakers: placement id, then payload input order --------------
	panel.refresh(_tie_payload())
	panel.reset_sort()
	tie_ok = _check(
		panel.ordered_item_names() == ["Zed", "Alpha"],
		"tie.default_input_order") and tie_ok
	panel.select_sort("cost", false)
	tie_ok = _check(
		panel.ordered_item_names() == ["Zed", "Alpha"],
		"tie.cost_input_order") and tie_ok
	panel.select_sort("name", false)
	tie_ok = _check(
		panel.ordered_item_names() == ["Alpha", "Zed"],
		"tie.name_then_id") and tie_ok
	panel.refresh(_missing_id_payload())
	panel.reset_sort()
	tie_ok = _check(
		panel.ordered_item_ids() == [8, 9, -1],
		"tie.missing_id_last") and tie_ok

	# --- Export: active order shared by rows/text, summary unchanged ------
	panel.refresh(_fixture())
	var summary_before := JSON.stringify(_summary_rows(panel.export_rows()))
	var target := base.path_join("exports").path_join("maintenance.tsv")
	for mode in SORT_ORDER:
		panel.select_sort(str(mode), false)
		var rows: Array = panel.export_rows()
		export_ok = _check(
			panel.ordered_item_ids() == _expected_ids(str(mode)),
			"export.%s_ids" % str(mode)) and export_ok
		export_ok = _check(
			_export_item_ids(rows) == _expected_ids(str(mode)).map(
				func(value): return str(value)),
			"export.%s_export_ids" % str(mode)) and export_ok
		export_ok = _check(
			JSON.stringify(_summary_rows(rows)) == summary_before,
			"export.%s_summary" % str(mode)) and export_ok
	panel.select_sort("cost", false)
	var written: Dictionary = panel.export_maintenance(target)
	export_ok = _check(
		bool(written.get("ok", false))
			and FileAccess.get_file_as_string(target) == panel.export_text()
			and panel.export_text() != default_text,
		"export.cost_file") and export_ok
	panel.reset_sort()
	export_ok = _check(
		panel.export_text() == default_text,
		"export.default_restored") and export_ok

	# --- Focus: gold ring, bounded a11y ------------------------------------
	panel.refresh(_fixture())
	focus_ok = _check(
		panel.sort_button() != null
			and panel.sort_button().focus_mode == Control.FOCUS_ALL
			and panel.sort_button().has_theme_stylebox_override("focus"),
		"focus.style") and focus_ok
	focus_ok = _check(
		panel.focus_sort()
			and panel.focused_control_id() == "sort"
			and panel.has_sort_focus()
			and panel.has_action_focus()
			and panel.focused_action() == "sort",
		"focus.sort") and focus_ok
	focus_ok = _check(
		panel.action_focus_neighbors_ok(),
		"focus.neighbors") and focus_ok
	focus_ok = _check(
		not panel.sort_a11y_name().is_empty()
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_description().length() <= A11Y_DESC_LIMIT,
		"focus.a11y_bounds") and focus_ok

	# --- Pad / keyboard ----------------------------------------------------
	panel.focus_export()
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.has_sort_focus(),
		"pad.export_to_sort") and pad_ok
	panel.focus_sort()
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.sort_mode() == "cost",
		"pad.right") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.sort_mode() == "default",
		"pad.left") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.sort_mode() == "cost"
			and panel.last_announcement_kind() == "sort",
		"pad.accept") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_control_id() == "repair",
		"pad.up_repair") and pad_ok
	panel.focus_sort()
	pad_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.sort_mode() == "condition",
		"pad.key_right") and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.sort_mode() == "cost",
		"pad.key_left") and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.sort_mode() == "condition",
		"pad.key_enter") and pad_ok
	panel.focus_sort()
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_control_id() == "copy",
		"pad.down_copy") and pad_ok
	var kept_mode := panel.sort_mode()
	panel.refresh({"ok": true, "count": 0, "items": []})
	pad_ok = _check(
		not panel.cycle_sort() and panel.sort_mode() == kept_mode,
		"pad.empty_refuse") and pad_ok
	panel.refresh({"ok": false, "error_code": "seed_mismatch"})
	pad_ok = _check(
		not panel.select_sort("cost") and panel.sort_mode() == kept_mode,
		"pad.unavailable_refuse") and pad_ok
	panel.visible = false
	panel.refresh(_fixture())
	pad_ok = _check(
		not panel.cycle_sort() and panel.sort_mode() == kept_mode,
		"pad.hidden_refuse") and pad_ok
	panel.visible = true
	await get_tree().process_frame
	panel.refresh(_fixture())

	# --- EN / DE / pseudo --------------------------------------------------
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	var de_table: Dictionary = WorldI18n.TABLES.get("de", {})
	var keys_ok := true
	for key in SORT_I18N_KEYS:
		var raw_en := str(en_table.get(key, ""))
		var raw_de := str(de_table.get(key, ""))
		if raw_en.is_empty() or raw_de.is_empty() \
				or raw_en.begins_with("!") or raw_de.begins_with("!"):
			keys_ok = false
			_failures.append("i18n.key_%s" % key)
	panel.refresh(_fixture())
	panel.reset_sort()
	var en_label := panel.sort_text()
	var en_name := panel.sort_a11y_name()
	i18n_ok = _check(
		keys_ok and en_label == "Sort: Default (6)",
		"i18n.en_label") and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(_fixture())
	var de_label := panel.sort_text()
	i18n_ok = _check(
		de_label == "Sortierung: Standard (6)"
			and de_label != en_label,
		"i18n.de_label") and i18n_ok
	panel.cycle_sort()
	i18n_ok = _check(
		panel.sort_text().contains("Kosten")
			and panel.sort_text() != en_label
			and not panel.sort_text().contains("!base.ui."),
		"i18n.de_cost") and i18n_ok
	i18n.set_locale("en")
	var pseudo_table := {}
	for key in en_table.keys():
		if str(key).begins_with("base.ui.maintenance."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(_fixture())
	panel.reset_sort()
	var pseudo_ok := not panel.sort_text().contains("!base.ui.") \
		and panel.sort_text().length() <= A11Y_NAME_LIMIT \
		and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT \
		and panel.sort_a11y_description().length() <= A11Y_DESC_LIMIT
	panel.cycle_sort()
	pseudo_ok = pseudo_ok \
		and not panel.last_announcement().contains("!base.ui.") \
		and panel.last_announcement().length() <= A11Y_NAME_LIMIT \
		and panel.live_region().text.length() <= A11Y_NAME_LIMIT
	i18n_ok = _check(pseudo_ok, "i18n.pseudo_bounds") and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(_fixture())
	panel.reset_sort()
	i18n_ok = _check(
		panel.sort_text() == en_label
			and panel.sort_a11y_name() == en_name,
		"i18n.en_restore") and i18n_ok

	# --- Read-only: panel state, world checksums, save bytes --------------
	panel.reset_sort()
	var state_before := JSON.stringify(panel.state())
	for mode in SORT_ORDER:
		panel.select_sort(str(mode), false)
		panel.copy_maintenance()
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_before,
		"readonly.panel_state") and readonly_ok
	panel.queue_free()
	await get_tree().process_frame

	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var road_added: Dictionary = world._add_road(180, 125, 200, 125)
	pad_ok = _check(bool(road_added.get("ok", false)), "world.road_fixture") \
		and pad_ok
	var save_before_path := base.path_join("before.json")
	var save_after_path := base.path_join("after.json")
	var saved_before: Dictionary = world.core.world_save(save_before_path)
	var bytes_before := FileAccess.get_file_as_bytes(save_before_path)
	var checks_before := _world_checksums(world.core)
	world._toggle_dashboard()
	await get_tree().process_frame
	var world_panel = world.maintenance_panel
	pad_ok = _check(world_panel != null, "world.panel") and pad_ok
	if world_panel != null:
		world_panel.refresh(_fixture())
		world_panel.reveal()
		world_panel.focus_sort()
		pad_ok = _check(
			world._dispatch_gamepad("ui_right")
				and world_panel.sort_mode() == "cost",
			"world.pad_right") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_down")
				and world_panel.focused_control_id() == "copy",
			"world.pad_down_copy") and pad_ok
		pad_ok = _check(
			world_panel.focus_sort()
				and world._dispatch_gamepad("ui_up")
				and world_panel.focused_control_id() == "repair",
			"world.pad_up_repair") and pad_ok
		pad_ok = _check(
			world_panel.focus_sort()
				and world._dispatch_gamepad("ui_accept")
				and world_panel.sort_mode() == "condition",
			"world.pad_accept") and pad_ok
		var mode_before_photo: String = world_panel.sort_mode()
		var photo_entered: bool = world._toggle_photo_mode()
		pad_ok = _check(
			photo_entered and not world_panel.is_visible_in_tree(),
			"world.photo_hides") and pad_ok
		pad_ok = _check(
			not world_panel.cycle_sort()
				and world_panel.sort_mode() == mode_before_photo,
			"world.photo_refuses") and pad_ok
		pad_ok = _check(
			not world._dispatch_gamepad("ui_right")
				and world_panel.sort_mode() == mode_before_photo,
			"world.photo_pad_refuses") and pad_ok
		world._toggle_photo_mode()
		await get_tree().process_frame
		world._toggle_dashboard()
		world._toggle_dashboard()
		await get_tree().process_frame
		world_panel.refresh(_fixture())
		default_ok = _check(
			world_panel.sort_mode() == "default",
			"default.world_reopen_reset") and default_ok
	var saved_after: Dictionary = world.core.world_save(save_after_path)
	readonly_ok = _check(
		bool(saved_before.get("ok", false))
			and bool(saved_after.get("ok", false))
			and _world_checksums(world.core) == checks_before
			and FileAccess.get_file_as_bytes(save_after_path) == bytes_before,
		"readonly.world_save") and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(false)
	_remove_tree(base)

	var flags := {
		"cost": cost_ok,
		"condition": condition_ok,
		"name": name_ok,
		"tie": tie_ok,
		"default": default_ok,
		"export": export_ok,
		"focus": focus_ok,
		"pad": pad_ok,
		"i18n": i18n_ok,
		"readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"MAINTENANCE_SORT status=ok checks=%d cost=1 condition=1 name=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("MAINTENANCE_SORT_FAIL %s" % failure)
	print(
		"MAINTENANCE_SORT status=failed checks=%d cost=%d condition=%d name=%d tie=%d default=%d export=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			_flag(flags["cost"]),
			_flag(flags["condition"]),
			_flag(flags["name"]),
			_flag(flags["tie"]),
			_flag(flags["default"]),
			_flag(flags["export"]),
			_flag(flags["focus"]),
			_flag(flags["pad"]),
			_flag(flags["i18n"]),
			_flag(flags["readonly"]),
		])
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _world_checksums(core) -> Dictionary:
	var population: Dictionary = core.population_state()
	var economy: Dictionary = core.economy_state()
	var construction: Dictionary = core.construction_sites()
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(core.utilities_checksum()),
		"services": str(core.services_checksum()),
	}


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
		var ch := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(ch, ch))
	return out


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
