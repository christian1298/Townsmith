extends SceneTree

## Headless repair contract (docs/100, docs/101).
##
## Drives the real bridge: a completed house repairs for free at full
## condition, an aged record (save -> JSON condition edit -> load) previews a
## cost, the treasury refusal is honest, and a successful repair charges once
## and restores the condition.

const SEED := 2026
const WorldI18n = preload("res://world_i18n.gd")

var checks := 0
var status := "ok"

func _fail(check: String, detail := "") -> void:
	status = "error"
	print("REPAIR_TOOL status=error checks=%d preview=0 charge=0 restore=0 funds=0 full=0 i18n=0 check=%s detail=%s" % [checks, check, detail])
	quit(1)

func _ok(condition: bool, check: String, detail := "") -> void:
	if not condition:
		_fail(check, detail)
		return
	checks += 1

func _dir() -> String:
	var path := OS.get_user_data_dir().path_join("repair_tool_smoke")
	DirAccess.make_dir_recursive_absolute(path)
	return path

func _blueprint(core) -> String:
	var path := _dir().path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not core.create_editor_volume(0, 0, 0):
		return ""
	if not core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = core.editor_save_blueprint(
		path, "local:acceptance_house", "Acceptance House"
	)
	return path if bool(saved.get("ok", false)) else ""

func _find_placement(node, id: int) -> Dictionary:
	if typeof(node) == TYPE_DICTIONARY:
		var dict: Dictionary = node
		if int(dict.get("id", -1)) == id and not dict.get("blueprint_id", "") == "":
			return dict
		for key in dict:
			var found := _find_placement(dict[key], id)
			if not found.is_empty():
				return found
	elif typeof(node) == TYPE_ARRAY:
		for item in node:
			var found := _find_placement(item, id)
			if not found.is_empty():
				return found
	return {}

func _find_balance(node) -> Dictionary:
	if typeof(node) == TYPE_DICTIONARY:
		var dict: Dictionary = node
		if dict.has("balance") and typeof(dict["balance"]) == TYPE_FLOAT:
			return dict
		for key in dict:
			var found := _find_balance(dict[key])
			if not found.is_empty():
				return found
	elif typeof(node) == TYPE_ARRAY:
		for item in node:
			var found := _find_balance(item)
			if not found.is_empty():
				return found
	return {}

func _load_aged(core, path: String, condition: float, balance: float) -> bool:
	var save := _dir().path_join("world.json")
	if FileAccess.file_exists(save):
		DirAccess.remove_absolute(save)
	var saved: Dictionary = core.world_save(save)
	if not bool(saved.get("ok", false)):
		return false
	var raw := FileAccess.get_file_as_string(save)
	raw = raw.replace('"days_elapsed": 0.0', '"days_elapsed": %.1f' % (20.0 * 365.0))
	var economy_at := raw.find('"economy"')
	var balance_at := raw.find('"balance"', economy_at)
	if balance_at >= 0:
		var colon := raw.find(':', balance_at)
		var comma := raw.find(',', colon)
		raw = raw.substr(0, colon + 1) + ' %.1f' % balance + raw.substr(comma)
	var file := FileAccess.open(save, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(raw)
	file.close()
	var loaded: Dictionary = core.world_load(save, SEED)
	return bool(loaded.get("ok", false))


func _init() -> void:
	var core = TownsmithCore.new()
	var blueprint := _blueprint(core)
	_ok(blueprint != "", "blueprint")
	if status != "ok":
		return
	var placed: Dictionary = core.world_place_blueprint(SEED, blueprint, 169.0, 125.0, 0.0)
	_ok(bool(placed.get("ok", false)), "place", str(placed.get("error_code", "")))
	core.construction_add_materials(100000)
	for _step in range(4):
		core.construction_tick(3600.0)

	var full: Dictionary = core.repair_preview(SEED, 1)
	_ok(bool(full.get("ok", false)), "preview")
	_ok(not bool(full.get("can_repair", true)), "full_refused", str(full.get("code", "")))
	_ok(str(full.get("code", "")) == "at_full_condition", "full_code", str(full.get("code", "")))
	_ok(absf(float(full.get("condition", 0.0)) - 1.0) < 0.001, "full_condition")

	_ok(_load_aged(core, blueprint, 0.6, 0.0), "load_poor")
	var poor: Dictionary = core.repair_preview(SEED, 1)
	_ok(absf(float(poor.get("condition", 0.0)) - 0.6) < 0.01, "aged_condition", str(poor.get("condition", "")))
	_ok(float(poor.get("cost", 0.0)) > 0.0, "cost")
	_ok(not bool(poor.get("can_repair", true)), "funds_refused")
	_ok(str(poor.get("code", "")) == "insufficient_funds", "funds_code", str(poor.get("code", "")))
	var refused: Dictionary = core.world_repair(SEED, 1)
	_ok(not bool(refused.get("applied", false)), "funds_apply_refused")
	_ok(float(refused.get("charged", 0.0)) == 0.0, "funds_no_charge")

	_ok(_load_aged(core, blueprint, 0.6, 100000.0), "load_rich")
	var affordable: Dictionary = core.repair_preview(SEED, 1)
	_ok(bool(affordable.get("can_repair", false)), "affordable", str(affordable.get("code", "")))
	var cost := float(affordable.get("cost", 0.0))
	var balance_before := float(affordable.get("balance", 0.0))
	var repaired: Dictionary = core.world_repair(SEED, 1)
	_ok(bool(repaired.get("ok", false)) and bool(repaired.get("applied", false)), "repair", str(repaired.get("code", "")))
	_ok(absf(float(repaired.get("charged", 0.0)) - cost) < 0.01, "charge")
	_ok(absf(float(repaired.get("balance_after", 0.0)) - (balance_before - cost)) < 0.01, "balance")
	_ok(absf(float(repaired.get("condition_after", 0.0)) - 1.0) < 0.001, "restore")
	var after: Dictionary = core.repair_preview(SEED, 1)
	_ok(str(after.get("code", "")) == "at_full_condition", "full_after")

	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	_ok(en.t("base.ui.building_detail.row.condition") == "Condition", "i18n_en")
	_ok(de.t("base.ui.building_detail.row.condition") == "Zustand", "i18n_de")
	_ok(not en.t("base.ui.repair.done", {"name": "House", "cost": "10.00"}).begins_with("!"), "i18n_done")

	print("REPAIR_TOOL status=%s checks=%d preview=1 charge=1 restore=1 funds=1 full=1 i18n=1" % [status, checks])
	quit(0)

func _smoke_site_id(core) -> int:
	for site in core.construction_sites().get("sites", []):
		return int(site.get("id", site.get("placement_id", -1)))
	return -1
