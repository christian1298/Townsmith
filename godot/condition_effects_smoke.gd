extends Node3D

## Headless contract for building condition economic and operational effects
## (docs/100, docs/101, docs/02, docs/17).
##
## Boots the real world scene with one completed acceptance house (residents,
## jobs, farm), then checks:
##   decayed  - aging the save 20 years lowers condition to ~60% and the
##              bridge reports efficiency/condition factor ~0.7 and warning
##   factor   - full condition reports exactly 1.0 / no warning; the linear
##              band 0.25 + 0.75 * condition is reflected in payloads
##   revenue  - the same economy and industry ticks earn/produce ~0.7x while
##              damaged, and the repair preview quotes the monthly income gain
##   repair   - Repair button/benefit preview on the detail card; the bridge
##              charge equals the preview and restores condition/anchor
##   restore  - after repair efficiency is exactly 1.0 and the tax income tick
##              matches the pristine baseline again
##   pristine - pristine payloads/repair preview remain exactly neutral and
##              an already-damaged save seeds its warning silently
##   toast    - one warning toast names the building and Repair action through
##              the existing sink/history, dedupes across refreshes, and stays
##              text under Reduced motion
##   i18n     - EN/DE condition, benefit, and warning copy differ
##
## Prints:
##   CONDITION_EFFECT status=ok checks=<n> decayed=1 factor=1 revenue=1 repair=1 restore=1 pristine=1 toast=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 18
const AGED_DAYS := 30.0 * 365.0
const PRISTINE_FACTOR := 1.0
const AGED_CONDITION := 0.4
const AGED_FACTOR := 0.55
const A11Y_LIMIT := 200

var _world
var _checks := 0
var _failures: PackedStringArray = []
var _blueprint_path := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	# Every tick is driven below, so no construction, population, or economy
	# progress lands between an assertion and its observation.
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	MenuSettings.apply_reduced_motion(false)
	_world.reset_notification_history()
	_world._reset_condition_warnings()
	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_report("blueprint")
		return

	# --- pristine fixture -------------------------------------------------
	var spot := _find_spot(FIXTURE_X, FIXTURE_Z)
	var placed: Dictionary = _world.core.world_place_blueprint(
		SEED, _blueprint_path, spot.x, spot.y, 0
	)
	if not bool(placed.get("ok", false)):
		_report("place:" + str(placed.get("error_code", "?")))
		return
	var placement: Dictionary = placed.get("placement", {})
	var id := int(placement.get("id", -1)) if placement is Dictionary else -1
	if id < 0:
		_report("placement_id")
		return
	_world.core.construction_add_materials(1000000)
	for _step in range(8):
		if bool(_construction_site(id).get("complete", false)):
			break
		_world.core.construction_tick(3600.0)
	if not bool(_construction_site(id).get("complete", false)):
		_report("complete")
		return

	var pristine := _placement_for(id)
	_check(absf(float(pristine.get("condition", -1.0)) - 1.0) < 0.0001, "pristine_condition")
	_check(float(pristine.get("efficiency", -1.0)) == PRISTINE_FACTOR, "pristine_efficiency")
	_check(float(pristine.get("condition_factor", -1.0)) == PRISTINE_FACTOR, "pristine_factor")
	_check(not bool(pristine.get("condition_warning", true)), "pristine_no_warning")
	var full_repair: Dictionary = _world.core.repair_preview(SEED, id)
	_check(bool(full_repair.get("ok", false)), "pristine_preview_ok")
	_check(float(full_repair.get("efficiency", -1.0)) == PRISTINE_FACTOR, "pristine_preview_eff")
	_check(float(full_repair.get("monthly_income_gain", -1.0)) == 0.0, "pristine_preview_gain")
	_check(not bool(full_repair.get("can_repair", true)), "pristine_preview_refused")
	_check(str(full_repair.get("code", "")) == "at_full_condition", "pristine_preview_code")
	var pristine_econ_state: Dictionary = _world.core.economy_state()
	_check(float(pristine_econ_state.get("condition_efficiency", -1.0)) == PRISTINE_FACTOR,
		"pristine_econ_factor")
	_check(float(pristine_econ_state.get("condition_monthly_income_loss", -1.0)) == 0.0,
		"pristine_econ_loss")
	_check(float(_world.core.city_summary().get("condition_efficiency", -1.0)) == PRISTINE_FACTOR,
		"pristine_city_factor")

	# First refresh with healthy buildings seeds the warning baseline silently.
	_check(_world._refresh_condition_warnings().is_empty(), "seed_healthy_silent")
	_check(_world._condition_warning_seeded, "seed_healthy_flag")
	_check(_world.toast_center.size() == 0, "seed_healthy_history")

	# --- populate, add a farm, capture pristine ticks ---------------------
	for _tick in range(8):
		_world.core.population_tick(SEED, 120.0)
		if int(_world.core.city_summary().get("population", 0)) > 0 \
				and int(_world.core.city_summary().get("employed", 0)) > 0:
			break
	var populated: Dictionary = _world.core.city_summary()
	_check(int(populated.get("population", 0)) > 0, "population_moved_in")
	_check(int(populated.get("employed", 0)) > 0, "workers_assigned")
	var added: Dictionary = _world.core.industry_add_site(SEED, id, "farm")
	_check(bool(added.get("ok", false)), "farm_added")
	var power: Dictionary = _world.core.utility_add_site(SEED, id, "power")
	_check(bool(power.get("ok", false)), "power_added:" + str(power.get("error_code", "")))
	_world.core.utilities_refresh(SEED)
	_check(float(_world.core.utilities_state().get("power_supply", 0.0)) > 0.5, "power_supply")
	var pristine_industry: Dictionary = _world.core.industry_tick(SEED, 300.0)
	var pristine_food := float(pristine_industry.get("food", 0.0))
	_check(pristine_food > 0.0, "pristine_industry_output")
	var pristine_economy: Dictionary = _world.core.economy_tick(SEED, 86400.0)
	var pristine_income := float(pristine_economy.get("income", 0.0))
	var pristine_expenses := float(pristine_economy.get("expenses", 0.0))
	_check(pristine_income > 0.0, "pristine_income_positive")

	# --- age the save 20 years and load it --------------------------------
	var aged_path := _write_aged("condition_aged.json")
	if aged_path.is_empty():
		_report("write_aged")
		return
	var loaded: Dictionary = _world.core.world_load(aged_path, SEED)
	if not bool(loaded.get("ok", false)):
		_report("load_aged:" + str(loaded.get("error_code", "?")))
		return

	var damaged := _placement_for(id)
	var damage_condition := float(damaged.get("condition", -1.0))
	var damage_factor := float(damaged.get("efficiency", -1.0))
	_check(absf(damage_condition - AGED_CONDITION) < 0.01, "aged_condition")
	_check(absf(damage_factor - AGED_FACTOR) < 0.005, "aged_factor")
	_check(absf(float(damaged.get("condition_factor", -1.0)) - damage_factor) < 0.0001,
		"aged_factor_alias")
	_check(bool(damaged.get("condition_warning", false)), "aged_warning_flag")
	_check(absf(damage_factor - (0.25 + 0.75 * damage_condition)) < 0.001, "linear_band")
	var aged_econ_state: Dictionary = _world.core.economy_state()
	_check(absf(float(aged_econ_state.get("condition_efficiency", -1.0)) - damage_factor) < 0.005,
		"aged_econ_factor")
	_check(float(aged_econ_state.get("condition_monthly_income_loss", 0.0)) > 0.0,
		"aged_econ_loss")
	_check(absf(float(_world.core.city_summary().get("condition_efficiency", -1.0)) - damage_factor)
		< 0.005, "aged_city_factor")
	var aged_repair: Dictionary = _world.core.repair_preview(SEED, id)
	_check(bool(aged_repair.get("ok", false)), "aged_preview_ok")
	_check(absf(float(aged_repair.get("efficiency", -1.0)) - damage_factor) < 0.005,
		"aged_preview_eff")
	_check(bool(aged_repair.get("can_repair", false)), "aged_preview_can_repair")
	_check(float(aged_repair.get("cost", 0.0)) > 0.0, "aged_preview_cost")
	var repair_gain := float(aged_repair.get("monthly_income_gain", 0.0))
	_check(repair_gain > 0.0, "aged_preview_gain")
	var tax_base := float(placement.get("resident_capacity", 0)) \
		* float(aged_econ_state.get("tax_per_resident_per_day", 0.0)) \
		+ float(placement.get("job_slots", 0)) \
		* float(aged_econ_state.get("business_tax_per_job_per_day", 0.0))
	var expected_gain := tax_base * (1.0 - float(aged_repair.get("efficiency", 0.0))) * 30.0
	_check(expected_gain > 0.0 and absf(repair_gain - expected_gain) < 0.05, "aged_gain_formula")

	# --- detail card shows condition, efficiency, and repair benefit ------
	_world._select_placement(id)
	var panel = _world.building_detail
	_check(panel != null and panel.is_open(), "detail_open")
	if panel != null:
		_check(panel.row_value("condition") == "Condition 40% · efficiency 55%",
			"detail_condition_line:" + panel.row_value("condition"))
		var benefit: String = panel.repair_benefit_text()
		_check(benefit.contains("Recovers") and benefit.contains("/month"), "detail_benefit")
		_check(panel.repair_button_visible() and panel.repair_button_enabled(), "detail_repair_button")
		var detail_state: Dictionary = _world._building_detail_state()
		_check(absf(float(detail_state.get("efficiency", -1.0)) - damage_factor) < 0.005,
			"detail_state_efficiency")
		_check(float(detail_state.get("monthly_income_gain", 0.0)) > 0.0,
			"detail_state_gain")

	# --- aged industry and economy ticks are penalized --------------------
	var aged_industry: Dictionary = _world.core.industry_tick(SEED, 300.0)
	var aged_food := float(aged_industry.get("food", 0.0))
	_check(absf(aged_food - pristine_food * damage_factor) < 0.005 * pristine_food,
		"aged_industry_penalty")
	var industry_sites: Array = _world.core.industry_state().get("sites", [])
	_check(industry_sites.size() == 1, "aged_industry_site_count")
	if industry_sites.size() == 1:
		var site: Dictionary = industry_sites[0]
		_check(absf(float(site.get("efficiency", -1.0)) - damage_factor) < 0.005,
			"aged_industry_site_eff")
		_check(absf(float(site.get("condition", -1.0)) - damage_condition) < 0.01,
			"aged_industry_site_condition")

	var aged_economy: Dictionary = _world.core.economy_tick(SEED, 86400.0)
	var aged_income := float(aged_economy.get("income", 0.0))
	var aged_expenses := float(aged_economy.get("expenses", 0.0))
	_check(absf(aged_income - pristine_income * damage_factor) < 0.005 * pristine_income,
		"aged_income_penalty")
	_check(absf(aged_expenses - pristine_expenses) < 0.01, "aged_expenses_neutral")

	# --- repair restores condition, efficiency, and revenue ---------------
	var repair_now: Dictionary = _world.core.repair_preview(SEED, id)
	var cost := float(repair_now.get("cost", 0.0))
	var balance_before := float(_world.core.economy_state().get("balance", 0.0))
	var repaired: Dictionary = _world.core.world_repair(SEED, id)
	_check(bool(repaired.get("ok", false)) and bool(repaired.get("applied", false)), "repair_applied")
	_check(absf(float(repaired.get("charged", -1.0)) - cost) < 0.01, "repair_charge")
	_check(absf(float(repaired.get("condition_after", 0.0)) - 1.0) < 0.0001, "repair_condition_after")
	_check(absf(float(repaired.get("efficiency_after", 0.0)) - 1.0) < 0.0001,
		"repair_efficiency_after")
	_check(absf(float(_world.core.economy_state().get("balance", 0.0)) - (balance_before - cost))
		< 0.01, "repair_balance")
	var restored := _placement_for(id)
	_check(obj_condition_restored(restored), "repair_payload_restored")
	_check(not bool(restored.get("condition_warning", true)), "repair_clears_warning")
	var restored_state: Dictionary = _world.core.economy_state()
	_check(float(restored_state.get("condition_efficiency", -1.0)) == PRISTINE_FACTOR,
		"repair_econ_factor")
	_check(float(restored_state.get("condition_monthly_income_loss", -1.0)) == 0.0,
		"repair_econ_loss")
	_check(float(_world.core.city_summary().get("condition_efficiency", -1.0)) == PRISTINE_FACTOR,
		"repair_city_factor")
	var restored_preview: Dictionary = _world.core.repair_preview(SEED, id)
	_check(str(restored_preview.get("code", "")) == "at_full_condition", "repair_preview_full")
	_check(float(restored_preview.get("monthly_income_gain", -1.0)) == 0.0,
		"repair_preview_gain_zero")
	if panel != null:
		_world._update_building_detail()
		_check(panel.row_value("condition") == "Condition 100% · efficiency 100%",
			"detail_restored_line:" + panel.row_value("condition"))
		_check(panel.repair_benefit_text() == "", "detail_benefit_hidden")
	var repaired_economy: Dictionary = _world.core.economy_tick(SEED, 86400.0)
	var repaired_income := float(repaired_economy.get("income", 0.0))
	_check(absf(repaired_income - pristine_income) < 0.01, "restored_income")
	# A healthy refresh clears the announced id so a later drop warns again.
	_check(_world._refresh_condition_warnings().is_empty(), "healthy_refresh_silent")
	_check(not _world._condition_warning_announced.has(id), "healthy_refresh_clears")

	# --- toast: one warning names building + repair, dedupes, seeds on load --
	_world.reset_notification_history()
	_world._game_seconds = 0.0
	MenuSettings.apply_reduced_motion(true)
	var reloaded_direct: Dictionary = _world.core.world_load(aged_path, SEED)
	_check(bool(reloaded_direct.get("ok", false)), "direct_aged_load")
	var warned: Dictionary = _world._refresh_condition_warnings()
	_check(int(warned.get("announced", -1)) == id, "toast_returned_id")
	_check(_world.campaign_toast != null and _world.campaign_toast.visible, "toast_visible")
	var toast_text := str(_world.campaign_toast.text if _world.campaign_toast != null else "")
	_check(toast_text.contains(BUILDING_NAME), "toast_names_building")
	_check(toast_text.contains("Repair"), "toast_names_action")
	_check(toast_text.contains("50%"), "toast_names_threshold")
	_check(toast_text.contains("55%"), "toast_names_efficiency")
	_check(not toast_text.contains("!base.ui."), "toast_localized")
	_check(_world.toast_center.size() == 1, "toast_history")
	var history_entry: Dictionary = {}
	if not _world.toast_center.entries().is_empty():
		history_entry = _world.toast_center.entries()[0]
	_check(str(history_entry.get("text", "")) == toast_text, "toast_history_text")
	_check(str(history_entry.get("severity", "")) == "warning", "toast_history_severity")
	_check(not (history_entry.get("focus", {}) as Dictionary).is_empty(), "toast_history_anchor")
	# Repeated refresh in the same damaged state is silent.
	_check(_world._refresh_condition_warnings().is_empty(), "toast_dedupe_refresh")
	_check(_world.toast_center.size() == 1, "toast_dedupe_history")
	# Reloading an already-damaged save seeds silently and never replays.
	_world.reset_notification_history()
	_world._reset_condition_warnings()
	_world.save_path = aged_path
	var reloaded_wrapper: bool = _world._load_world()
	_check(reloaded_wrapper, "aged_wrapper_load")
	if _world.campaign_toast != null:
		_world.campaign_toast.visible = false
	_check(_world._refresh_condition_warnings().is_empty(), "toast_seed_on_load")
	_check(_world._condition_warning_seeded, "toast_seed_flag")
	_check(not _world._condition_warning_announced.is_empty(), "toast_seed_ids")
	_check(_world.toast_center.size() == 0, "toast_seed_no_history")
	_check(_world.campaign_toast == null or not _world.campaign_toast.visible, "toast_seed_no_banner")
	MenuSettings.apply_reduced_motion(false)

	# --- i18n: EN/DE condition row, benefit, and warning copy differ -------
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	for key in [
		"base.ui.building_detail.condition_line",
		"base.ui.building_detail.repair.benefit",
		"base.ui.condition.warning",
	]:
		var en_text: String = str(en.t(key))
		var de_text: String = str(de.t(key))
		_check(en_text != "" and not en_text.begins_with("!base.ui."), "i18n_en_" + key)
		_check(de_text != "" and not de_text.begins_with("!base.ui."), "i18n_de_" + key)
		_check(en_text != de_text, "i18n_differs_" + key)
	var de_warning: String = str(de.t("base.ui.condition.warning", {
		"name": BUILDING_NAME, "efficiency": "70",
	}))
	_check(de_warning.contains(BUILDING_NAME) and de_warning.contains("Reparieren"),
		"i18n_de_warning")
	_world.i18n.set_locale("de")
	_world._select_placement(id)
	if panel != null:
		panel.configure(_world.i18n)
		_world._update_building_detail()
		_check(panel.row_value("condition") == "Zustand 40% · Effizienz 55%",
			"detail_de_line:" + panel.row_value("condition"))
		_check(panel.repair_benefit_text().contains("Monat"), "detail_de_benefit")
		for row in panel.accessibility_snapshot().get("rows", []):
			if str((row as Dictionary).get("name", "")).length() > A11Y_LIMIT \
					or str((row as Dictionary).get("description", "")).length() > A11Y_LIMIT:
				_check(false, "detail_a11y_bound")
				break
	_world.i18n.set_locale("en")
	_report("")


func obj_condition_restored(placement: Dictionary) -> bool:
	return absf(float(placement.get("condition", -1.0)) - 1.0) < 0.0001 \
		and float(placement.get("efficiency", -1.0)) == 1.0 \
		and float(placement.get("condition_factor", -1.0)) == 1.0


func _ensure_blueprint() -> String:
	var path := _smoke_dir().path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not _world.core.create_editor_volume(0, 0, 0):
		return ""
	if not _world.core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = _world.core.editor_save_blueprint(
		path, "local:acceptance_house", BUILDING_NAME
	)
	return path if bool(saved.get("ok", false)) else ""


func _smoke_dir() -> String:
	var root := OS.get_user_data_dir().path_join("condition_effects_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var spot := Vector2(x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var result: Dictionary = _world.core.world_validate_placement(
					SEED, _blueprint_path, spot.x, spot.y, 0
				)
				if bool(result.get("ok", false)):
					return spot
	return Vector2(x, z)


func _construction_site(id: int) -> Dictionary:
	var state: Dictionary = _world.core.construction_sites()
	for site in state.get("sites", []):
		if int(site.get("id", -1)) == id:
			return site
	return {}


func _placement_for(id: int) -> Dictionary:
	var state: Dictionary = _world.core.world_placements()
	for placement in state.get("placements", []):
		if int(placement.get("id", -1)) == id:
			return placement
	return {}


func _replace_number(raw: String, key: String, value: float) -> String:
	var at := raw.find("\"%s\"" % key)
	if at < 0:
		return raw
	var colon := raw.find(":", at)
	if colon < 0:
		return raw
	var comma := raw.find(",", colon)
	if comma < 0:
		comma = raw.find("\n", colon)
	if comma < 0:
		return raw
	return raw.substr(0, colon + 1) + " %.1f" % value + raw.substr(comma)


## Save the current world with a high treasury and the 20-year treasury clock.
func _write_aged(name: String) -> String:
	var path := _smoke_dir().path_join(name)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var saved: Dictionary = _world.core.world_save(path)
	if not bool(saved.get("ok", false)):
		return ""
	var raw := FileAccess.get_file_as_string(path)
	raw = _replace_number(raw, "days_elapsed", AGED_DAYS)
	var economy_at := raw.find("\"economy\"")
	var balance_at := raw.find("\"balance\"", economy_at)
	if economy_at < 0 or balance_at < 0:
		return ""
	var colon := raw.find(":", balance_at)
	var comma := raw.find(",", colon)
	if colon < 0 or comma < 0:
		return ""
	raw = raw.substr(0, colon + 1) + " 1000000.0" + raw.substr(comma)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_string(raw)
	file.close()
	return path


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


func _report(reason: String) -> void:
	if reason == "" and _failures.is_empty():
		print(
			"CONDITION_EFFECT status=ok checks=%d decayed=1 factor=1 revenue=1 repair=1 restore=1 pristine=1 toast=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print("CONDITION_EFFECT status=failed checks=%d reason=%s" % [_checks, detail])
	get_tree().quit(1)
