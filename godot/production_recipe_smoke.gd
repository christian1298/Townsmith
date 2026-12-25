extends Node

## Headless contract for switching a workshop site's recipe from the F1
## Resources & production panel through the authoritative bridge mutation.
##
## Boots the real world scene with a completed Workshop + Cottage fixture,
## drives the panel's focusable Recipe action via keyboard, pad, and click,
## and checks:
##   - bridge payload exposes available_recipes and the workshop recipe;
##   - each accepted switch changes the site recipe/current production in the
##     bridge and refreshes the panel from authoritative state only;
##   - unknown recipe/placement/site, not-workshop, same-recipe, invalid args,
##     and read-only content refusals surface localized status/live text and
##     leave every store/checksum/save unchanged;
##   - save/reload preserves the switched recipe with deterministic bytes and
##     checksum;
##   - Copy/Export, focus/pad, EN/DE, pseudo-bounded a11y, and panel refresh
##     remain green.
##
## Prints one stable line:
##   PRODUCTION_RECIPE status=ok checks=<n> bridge=1 switch=1 persist=1 refusal=1 readonly=1 focus=1 pad=1 copy=1 export=1 i18n=1 checksum=<16hex>

const WorldScene = preload("res://world_placement.tscn")
const ProductionPanel = preload("res://production_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PACK_ID := "example:copper_age"
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _workshop_id := -1
var _cottage_id := -1
var _other_id := -1


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _key(code: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	return event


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
		var char := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(char, char))
	return out


func _smoke_dir() -> String:
	var root := OS.get_user_data_dir().path_join("production_recipe_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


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


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(text)
	file.close()


func _write_example_pack(pack_dir: String, pack_id: String) -> void:
	var repo := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var manifest_path := repo.path_join("content/mods/example.mod.json")
	var manifest := FileAccess.get_file_as_string(manifest_path).replace(PACK_ID, pack_id)
	_write_text(pack_dir.path_join("mod.json"), manifest)
	for name in ["materials.json", "rooms.json", "props.json"]:
		var source := repo.path_join("content/mods/example").path_join(name)
		_write_text(pack_dir.path_join("content").path_join(name), FileAccess.get_file_as_string(source))


func _place_starter(starter_id: String, x: float, z: float) -> int:
	var blueprint: Dictionary = _world.core.starter_blueprint(SEED, starter_id)
	if not bool(blueprint.get("ok", false)):
		_check(false, "fixture.blueprint_%s" % starter_id)
		return -1
	var placed: Dictionary = _world.core.world_place_blueprint(
		SEED, str(blueprint.get("path", "")), x, z, 0.0
	)
	if not _check(bool(placed.get("ok", false)), "fixture.place_%s:%s" % [
			starter_id, str(placed.get("error_code", "?"))]):
		return -1
	var placement = placed.get("placement", {})
	if not (placement is Dictionary):
		return -1
	return int((placement as Dictionary).get("id", -1))


func _complete(id: int) -> bool:
	_world.core.construction_add_materials(1_000_000)
	for _step in range(16):
		if bool(_world._construction_site_for(id).get("complete", false)):
			return true
		_world._advance_construction(1000.0)
	return bool(_world._construction_site_for(id).get("complete", false))


func _site_row(payload: Dictionary, placement_id: int) -> Dictionary:
	for site in payload.get("sites", []):
		if site is Dictionary and int((site as Dictionary).get("placement_id", -1)) == placement_id:
			return site
	return {}


func _recipe_row(payload: Dictionary, recipe_id: String) -> Dictionary:
	for row in payload.get("recipes", []):
		if row is Dictionary and str((row as Dictionary).get("id", "")) == recipe_id:
			return row
	return {}


func _recipe_ids(payload: Dictionary) -> Array:
	var ids: Array = []
	for row in payload.get("available_recipes", []):
		if row is Dictionary:
			ids.append(str((row as Dictionary).get("id", "")))
	return ids


func _non_industry_checksums(core) -> Dictionary:
	return {
		"world": str(core.world_placement_checksum()),
		"road": str(core.road_checksum()),
		"construction": str(core.construction_checksum()),
		"population": str(core.population_checksum()),
		"economy": str(core.economy_checksum()),
		"utilities": str(core.utilities_checksum()),
		"services": str(core.services_checksum()),
		"waste": str(core.waste_state().get("checksum", 0)),
	}


func _run() -> void:
	var bridge_ok := true
	var switch_ok := true
	var persist_ok := true
	var refusal_ok := true
	var readonly_ok := true
	var focus_ok := true
	var pad_ok := true
	var copy_ok := true
	var export_ok := true
	var i18n_ok := true
	var smoke_dir := _smoke_dir()
	_remove_tree(smoke_dir)
	DirAccess.make_dir_recursive_absolute(smoke_dir)

	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.time_paused = true
	_world._autosave_allowed = false
	_world._autosave_enabled = false
	MenuSettings.apply_reduced_motion(false)
	_world.reset_notification_history()

	_cottage_id = _place_starter("base:cottage", 169.0, 125.0)
	_workshop_id = _place_starter("base:workshop", 169.0, 141.0)
	_other_id = _place_starter("base:workshop", 183.0, 153.0)
	if _cottage_id < 0 or _workshop_id < 0 or _other_id < 0:
		_report(bridge_ok, switch_ok, persist_ok, refusal_ok, readonly_ok,
			focus_ok, pad_ok, copy_ok, export_ok, i18n_ok, "")
		return
	bridge_ok = _check(_complete(_cottage_id), "fixture.complete_cottage") and bridge_ok
	bridge_ok = _check(_complete(_workshop_id), "fixture.complete_workshop") and bridge_ok
	var added: Dictionary = _world.core.industry_add_site(SEED, _workshop_id, "workshop")
	bridge_ok = _check(bool(added.get("ok", false)), "fixture.industry_add:%s" % str(added)) and bridge_ok
	if not bridge_ok:
		_report(bridge_ok, switch_ok, persist_ok, refusal_ok, readonly_ok,
			focus_ok, pad_ok, copy_ok, export_ok, i18n_ok, "")
		return

	var initial: Dictionary = _world.core.production_state(SEED)
	bridge_ok = _check(bool(initial.get("ok", false)), "bridge.ok") and bridge_ok
	bridge_ok = _check(_recipe_ids(initial) == ["planks", "clothing"], "bridge.available_recipes") and bridge_ok
	var initial_site := _site_row(initial, _workshop_id)
	bridge_ok = _check(str(initial_site.get("kind", "")) == "workshop", "bridge.site_kind") and bridge_ok
	bridge_ok = _check(str((initial_site.get("recipe", {}) as Dictionary).get("id", "")) == "planks", "bridge.initial_recipe") and bridge_ok
	bridge_ok = _check(not _recipe_row(initial, "planks").is_empty(), "bridge.initial_recipe_rows") and bridge_ok

	_world._update_dashboard()
	_world._toggle_dashboard()
	var panel = _world.production_panel
	bridge_ok = _check(panel != null and panel.is_visible_in_tree(), "panel.visible") and bridge_ok
	if panel == null:
		_report(bridge_ok, switch_ok, persist_ok, refusal_ok, readonly_ok,
			focus_ok, pad_ok, copy_ok, export_ok, i18n_ok, "")
		return
	bridge_ok = _check(panel.recipe_button_visible(), "panel.recipe_visible") and bridge_ok
	bridge_ok = _check(panel.recipe_button_enabled(), "panel.recipe_enabled") and bridge_ok
	bridge_ok = _check(panel.recipe_target_id() == _workshop_id, "panel.recipe_target") and bridge_ok
	bridge_ok = _check(panel.recipe_available_ids() == ["planks", "clothing"], "panel.recipe_ids") and bridge_ok
	bridge_ok = _check(panel.recipe_button_text().contains("Planks") and panel.recipe_button_text().contains("Clothing"), "panel.recipe_text") and bridge_ok

	var before_non_industry := _non_industry_checksums(_world.core)
	var before_industry := str(_world.core.industry_checksum())

	# Keyboard Enter activates the focused Recipe action.
	focus_ok = _check(panel.focus_recipe(), "focus.recipe") and focus_ok
	focus_ok = _check(panel.has_recipe_focus() and panel.focused_action() == "recipe", "focus.recipe_state") and focus_ok
	focus_ok = _check(panel.action_focus_neighbors_ok(), "focus.neighbors") and focus_ok
	focus_ok = _check(panel.recipe_button().has_theme_stylebox_override("focus"), "focus.style") and focus_ok
	_world._unhandled_input(_key(KEY_ENTER))
	var first_result: Dictionary = _world.last_production_recipe_result
	switch_ok = _check(int(_world._production_recipe_calls) == 1, "switch.calls_keyboard") and switch_ok
	switch_ok = _check(bool(first_result.get("ok", false)), "switch.ok_keyboard") and switch_ok
	switch_ok = _check(str(first_result.get("recipe_id", "")) == "clothing", "switch.recipe_keyboard") and switch_ok
	switch_ok = _check(str(first_result.get("recipe_name", "")) == "Clothing", "switch.name_keyboard") and switch_ok
	switch_ok = _check(int(first_result.get("placement_id", -1)) == _workshop_id, "switch.placement_keyboard") and switch_ok
	var after_first: Dictionary = _world.core.production_state(SEED)
	var first_site := _site_row(after_first, _workshop_id)
	switch_ok = _check(str((first_site.get("recipe", {}) as Dictionary).get("id", "")) == "clothing", "switch.bridge_site_recipe") and switch_ok
	switch_ok = _check(str((first_site.get("recipe", {}) as Dictionary).get("name", "")) == "Clothing", "switch.bridge_site_name") and switch_ok
	switch_ok = _check(not _recipe_row(after_first, "clothing").is_empty(), "switch.bridge_clothing_row") and switch_ok
	switch_ok = _check(_recipe_row(after_first, "planks").is_empty(), "switch.bridge_planks_row_gone") and switch_ok
	var clothing_inputs: Array = _recipe_row(after_first, "clothing").get("inputs", [])
	switch_ok = _check(clothing_inputs.size() == 1 and str((clothing_inputs[0] as Dictionary).get("good", "")) == "hides", "switch.bridge_inputs") and switch_ok
	switch_ok = _check(str(_world.core.industry_checksum()) != before_industry, "switch.industry_changed") and switch_ok
	switch_ok = _check(str(_world.core.industry_checksum()) == str(first_result.get("checksum", "")), "switch.checksum") and switch_ok
	switch_ok = _check(_non_industry_checksums(_world.core) == before_non_industry, "switch.non_industry_unchanged") and switch_ok
	switch_ok = _check(panel.status_visible() and panel.status_text().contains("Clothing"), "switch.panel_status") and switch_ok
	switch_ok = _check(panel.last_announcement_kind() == "recipe" and panel.last_announcement().contains("Clothing"), "switch.panel_live") and switch_ok
	switch_ok = _check(panel.has_recipe_focus() and panel.focused_action() == "recipe", "switch.focus_preserved") and switch_ok
	switch_ok = _check(panel.recipe_button_text().contains("Clothing") and panel.recipe_button_text().contains("Planks"), "switch.button_refreshed") and switch_ok

	# Pad A switches back to planks; click switches to clothing again.
	pad_ok = _check(_world._dispatch_gamepad("ui_accept"), "pad.accept_dispatch") and pad_ok
	var second_result: Dictionary = _world.last_production_recipe_result
	pad_ok = _check(int(_world._production_recipe_calls) == 2 and bool(second_result.get("ok", false))
		and str(second_result.get("recipe_id", "")) == "planks", "pad.accept_switch") and pad_ok
	pad_ok = _check(str(((_site_row(_world.core.production_state(SEED), _workshop_id).get("recipe", {})) as Dictionary).get("id", "")) == "planks", "pad.bridge_planks") and pad_ok
	panel.recipe_button().pressed.emit()
	var third_result: Dictionary = _world.last_production_recipe_result
	pad_ok = _check(int(_world._production_recipe_calls) == 3 and bool(third_result.get("ok", false))
		and str(third_result.get("recipe_id", "")) == "clothing", "click.switch") and pad_ok
	pad_ok = _check(panel.recipe_requests() == 3, "panel.request_count") and pad_ok

	# Refusals: unknown recipe / same recipe / unknown site / not workshop /
	# unknown placement / invalid seed. Each surfaces localized text and leaves
	# the bridge state and checksum unchanged.
	var refusal_cases: Array = [
		["unknown_recipe", _workshop_id, "nope"],
		["same_recipe", _workshop_id, "clothing"],
		["unknown_site", _other_id, "planks"],
		["unknown_placement", 999999, "planks"],
		["invalid_seed", _workshop_id, "planks"],
	]
	for entry in refusal_cases:
		var code := str(entry[0])
		var placement_id := int(entry[1])
		var recipe_id := str(entry[2])
		var seed_arg := -1 if code == "invalid_seed" else SEED
		var state_before := JSON.stringify(_world.core.production_state(SEED))
		var checksum_before := str(_world.core.industry_checksum())
		var refused: Dictionary = _world.core.world_set_workshop_recipe(seed_arg, placement_id, recipe_id)
		refusal_ok = _check(not bool(refused.get("ok", true)), "refuse.%s.ok" % code) and refusal_ok
		refusal_ok = _check(str(refused.get("error_code", "")) == code, "refuse.%s.code:%s" % [code, str(refused)]) and refusal_ok
		refusal_ok = _check(not str(refused.get("error", "")).is_empty(), "refuse.%s.message" % code) and refusal_ok
		refusal_ok = _check(str(_world.core.industry_checksum()) == checksum_before, "refuse.%s.checksum" % code) and refusal_ok
		refusal_ok = _check(JSON.stringify(_world.core.production_state(SEED)) == state_before, "refuse.%s.state" % code) and refusal_ok
		panel.apply_recipe_result(refused)
		refusal_ok = _check(panel.status_visible() and panel.status_text().contains(code)
			and panel.last_announcement_kind() == "recipe"
			and not panel.status_text().contains("!base.ui.")
			and not panel.last_announcement().contains("!base.ui."),
			"refuse.%s.panel" % code) and refusal_ok
		_world._update_dashboard()
		refusal_ok = _check(str(panel.recipe_target_recipe_id()) == "clothing", "refuse.%s.panel_state" % code) and refusal_ok

	# Add a non-workshop industry site and confirm not_workshop refusal.
	var lumber: Dictionary = _world.core.industry_add_site(SEED, _other_id, "lumberjack")
	refusal_ok = _check(bool(lumber.get("ok", false)), "refuse.not_workshop.setup") and refusal_ok
	var not_workshop_before := str(_world.core.industry_checksum())
	var not_workshop: Dictionary = _world.core.world_set_workshop_recipe(SEED, _other_id, "clothing")
	refusal_ok = _check(not bool(not_workshop.get("ok", true))
		and str(not_workshop.get("error_code", "")) == "not_workshop", "refuse.not_workshop.code") and refusal_ok
	refusal_ok = _check(str(_world.core.industry_checksum()) == not_workshop_before, "refuse.not_workshop.checksum") and refusal_ok
	panel.apply_recipe_result(not_workshop)
	refusal_ok = _check(panel.status_text().contains("not_workshop")
		and panel.last_announcement().contains("not a workshop")
		and panel.last_announcement_kind() == "recipe", "refuse.not_workshop.panel") and refusal_ok
	_world._update_dashboard()

	# Persistence: save/load preserves the switched recipe and deterministic bytes.
	var save_path := smoke_dir.path_join("recipe_world.json")
	var save_second := smoke_dir.path_join("recipe_world_second.json")
	var expected_checksum := str(_world.core.industry_checksum())
	var saved: Dictionary = _world.core.world_save(save_path)
	persist_ok = _check(bool(saved.get("ok", false)), "persist.save:%s" % str(saved)) and persist_ok
	var save_bytes := FileAccess.get_file_as_string(save_path)
	var loaded: Dictionary = _world.core.world_load(save_path, SEED)
	persist_ok = _check(bool(loaded.get("ok", false)), "persist.load:%s" % str(loaded)) and persist_ok
	persist_ok = _check(str(_world.core.industry_checksum()) == expected_checksum, "persist.checksum") and persist_ok
	var reloaded_payload: Dictionary = _world.core.production_state(SEED)
	var reloaded_site := _site_row(reloaded_payload, _workshop_id)
	persist_ok = _check(str((reloaded_site.get("recipe", {}) as Dictionary).get("id", "")) == "clothing", "persist.recipe") and persist_ok
	persist_ok = _check(not _recipe_row(reloaded_payload, "clothing").is_empty(), "persist.recipe_row") and persist_ok
	_world._update_dashboard()
	persist_ok = _check(panel.recipe_target_recipe_id() == "clothing"
		and panel.recipe_button_text().contains("Clothing"), "persist.panel") and persist_ok
	var resaved: Dictionary = _world.core.world_save(save_second)
	persist_ok = _check(bool(resaved.get("ok", false))
		and FileAccess.get_file_as_string(save_second) == save_bytes, "persist.deterministic_bytes") and persist_ok

	# Copy/Export remain available and deterministic alongside the recipe action.
	panel.set_export_dir(smoke_dir.path_join("exports"))
	var copy_result: Dictionary = panel.copy_production()
	copy_ok = _check(bool(copy_result.get("ok", false)), "copy.ok") and copy_ok
	copy_ok = _check(int(copy_result.get("rows", 0)) >= 2
		and not panel.last_copied_text().contains("!base.ui."), "copy.rows") and copy_ok
	copy_ok = _check(panel.last_copied_text().contains("Workshop")
		and panel.last_copied_text().contains("base:workshop")
		and panel.last_copied_text().contains("Lumberjack"), "copy.text") and copy_ok
	var export_result: Dictionary = panel.export_production()
	export_ok = _check(bool(export_result.get("ok", false)) and bool(export_result.get("written", false)), "export.ok") and export_ok
	var export_path := str(export_result.get("path", ""))
	export_ok = _check(not export_path.is_empty() and FileAccess.file_exists(export_path)
		and FileAccess.get_file_as_string(export_path) == panel.last_copied_text(), "export.file") and export_ok

	# EN/DE labels and pseudo-bounded a11y/status.
	var en_recipe_label: String = panel.recipe_button_text()
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_world._update_dashboard()
	var de_recipe_label: String = panel.recipe_button_text()
	i18n_ok = _check(de_recipe_label.contains("Rezept")
		and de_recipe_label.contains("Kleidung")
		and de_recipe_label.contains("Bretter")
		and de_recipe_label != en_recipe_label, "i18n.de_label:%s" % de_recipe_label) and i18n_ok
	panel.apply_recipe_result(third_result)
	i18n_ok = _check(panel.status_text().contains("Rezept")
		and not panel.status_text().contains("!base.ui."), "i18n.de_status") and i18n_ok
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	var pseudo_table: Dictionary = {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.production."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	_world.i18n.set_override_table(pseudo_table)
	panel.configure(_world.i18n)
	_world._update_dashboard()
	var pseudo_snapshot: Dictionary = panel.a11y_snapshot()
	var pseudo_ok: bool = (
		panel.recipe_button_text().contains("«")
		and not panel.recipe_button_text().contains("!base.ui.")
		and str(pseudo_snapshot.get("recipe", "")).length() <= A11Y_NAME_LIMIT
		and str(pseudo_snapshot.get("recipe_desc", "")).length() <= A11Y_DESC_LIMIT
		and panel.recipe_button_text().length() <= A11Y_NAME_LIMIT
	)
	panel.apply_recipe_result(third_result)
	i18n_ok = _check(pseudo_ok
		and panel.status_text().length() <= A11Y_STATUS_LIMIT
		and panel.last_announcement().length() <= A11Y_NAME_LIMIT
		and not panel.status_text().contains("!base.ui.")
		and not panel.last_announcement().contains("!base.ui."), "i18n.pseudo_bounds") and i18n_ok
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_world._update_dashboard()

	# Read-only content freeze: real content-bound save opened with missing pack
	# refuses the bridge mutation and surfaces the localized reason.
	var base := smoke_dir.path_join("readonly")
	DirAccess.make_dir_recursive_absolute(base)
	var pack_dir := base.path_join("pack")
	_write_example_pack(pack_dir, PACK_ID)
	var package := base.path_join("freeze_house.tsbp")
	var ro_save := base.path_join("world.json")
	var writer = TownsmithCore.new()
	var content_loaded: Dictionary = writer.content_load_dir(pack_dir)
	readonly_ok = _check(bool(content_loaded.get("ok", false)), "readonly.content_load") and readonly_ok
	if bool(content_loaded.get("ok", false)) \
			and writer.create_editor_volume(0, 0, 0) \
			and writer.editor_build_acceptance_house():
		var saved_bp: Dictionary = writer.editor_save_blueprint(package, "local:freeze_house", "Freeze House")
		var placed_ro: Dictionary = writer.world_place_blueprint(SEED, package, 169.0, 125.0, 0)
		var saved_ro: Dictionary = writer.world_save(ro_save)
		readonly_ok = _check(bool(saved_bp.get("ok", false))
			and bool(placed_ro.get("ok", false))
			and bool(saved_ro.get("ok", false)), "readonly.writer") and readonly_ok
		var save_before := FileAccess.get_file_as_string(ro_save)
		var reader = TownsmithCore.new()
		var loaded_ro: Dictionary = reader.world_load_content_checked(ro_save, SEED, true)
		readonly_ok = _check(bool(loaded_ro.get("ok", false))
			and bool(loaded_ro.get("content_read_only", false)), "readonly.load") and readonly_ok
		var ro_payload_before := JSON.stringify(reader.production_state(SEED))
		var ro_checksum_before := str(reader.industry_checksum())
		var ro_result: Dictionary = reader.world_set_workshop_recipe(SEED, 1, "clothing")
		readonly_ok = _check(not bool(ro_result.get("ok", true))
			and str(ro_result.get("error_code", "")) == "content_read_only", "readonly.bridge") and readonly_ok
		readonly_ok = _check(JSON.stringify(reader.production_state(SEED)) == ro_payload_before
			and str(reader.industry_checksum()) == ro_checksum_before, "readonly.state") and readonly_ok
		var ro_panel = ProductionPanel.new()
		add_child(ro_panel)
		ro_panel.configure(WorldI18n.new("en"))
		ro_panel.refresh(reader.production_state(SEED))
		ro_panel.apply_recipe_result(ro_result)
		readonly_ok = _check(ro_panel.status_visible()
			and ro_panel.status_text().contains("Read-only content")
			and ro_panel.status_text().contains("content_read_only")
			and ro_panel.last_announcement_kind() == "recipe"
			and not ro_panel.status_text().contains("!base.ui."), "readonly.panel") and readonly_ok
		readonly_ok = _check(FileAccess.get_file_as_string(ro_save) == save_before, "readonly.save_bytes") and readonly_ok
		ro_panel.queue_free()
	else:
		readonly_ok = _check(false, "readonly.fixture") and readonly_ok

	var final_checksum := str(_world.core.industry_checksum()).left(16)
	_report(bridge_ok, switch_ok, persist_ok, refusal_ok, readonly_ok,
		focus_ok, pad_ok, copy_ok, export_ok, i18n_ok, final_checksum)


func _report(bridge_ok: bool, switch_ok: bool, persist_ok: bool, refusal_ok: bool,
		readonly_ok: bool, focus_ok: bool, pad_ok: bool, copy_ok: bool,
		export_ok: bool, i18n_ok: bool, checksum: String) -> void:
	var flags := {
		"bridge": bridge_ok, "switch": switch_ok, "persist": persist_ok,
		"refusal": refusal_ok, "readonly": readonly_ok, "focus": focus_ok,
		"pad": pad_ok, "copy": copy_ok, "export": export_ok, "i18n": i18n_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok and not checksum.is_empty():
		print(
			"PRODUCTION_RECIPE status=ok checks=%d bridge=1 switch=1 persist=1 refusal=1 readonly=1 focus=1 pad=1 copy=1 export=1 i18n=1 checksum=%s"
			% [_checks, checksum]
		)
		print("PRODUCTION_RECIPE_SMOKE OK")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("PRODUCTION_RECIPE_FAIL %s" % failure)
	print("PRODUCTION_RECIPE status=failed checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
