extends Control

## Headless contract for the F1 dashboard Resources & production section and
## its read-only `production_state(seed)` bridge payload.
##
## Covers the real closed-store bridge payload and world-scene wiring plus
## synthetic populated/empty/missing fixtures for the panel. No save, store,
## or checksum changes.
##
## Marker (printed once):
##   PRODUCTION_PANEL status=ok checks=<n> stock=1 sites=1 net=1 stalled=1 empty=1 missing=1 readonly=1 pad=1 i18n=1 recipe=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const ProductionPanel = preload("res://production_panel.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _populated_payload() -> Dictionary:
	return {
		"ok": true,
		"seed": SEED,
		"open": true,
		"empty": false,
		"site_count": 3,
		"shown_sites": 3,
		"overflow_sites": 0,
		"working_sites": 1,
		"stalled_sites": 1,
		"no_worker_sites": 1,
		"total_workers": 6,
		"total_slots": 12,
		"materials_stock": 50000,
		"stockpile": [
			{
				"id": "wood", "key": "wood", "name_key": "base.ui.production.resource.wood",
				"name": "Wood", "unit": "units", "available": true, "missing": false,
				"status": "surplus", "amount": 120.0, "produced_per_day": 16.0,
				"consumed_per_day": 0.0, "net_per_day": 16.0,
			},
			{
				"id": "food", "key": "food", "name_key": "base.ui.production.resource.food",
				"name": "Food", "unit": "units", "available": true, "missing": false,
				"status": "surplus", "amount": 80.0, "produced_per_day": 30.0,
				"consumed_per_day": 20.0, "net_per_day": 10.0,
			},
			{
				"id": "hides", "key": "hides", "name_key": "base.ui.production.resource.hides",
				"name": "Hides", "unit": "units", "available": true, "missing": false,
				"status": "balanced", "amount": 5.0, "produced_per_day": 4.0,
				"consumed_per_day": 4.0, "net_per_day": 0.0,
			},
			{
				"id": "materials", "key": "materials",
				"name_key": "base.ui.production.resource.materials",
				"name": "Materials", "unit": "litres", "available": true,
				"missing": false, "status": "not_modeled", "reason": "rates_not_modeled",
				"amount": 50000.0,
			},
		],
		"sites": [
			{
				"placement_id": 1, "name": "Valley Farm", "blueprint_id": "test:farm",
				"kind": "farm", "workers": 4, "slots": 6, "condition": 0.9,
				"status": "working", "reason": null,
				"output_per_worker_day": {"wood": 0.0, "food": 12.0, "hides": 0.0},
				"output_per_day": {"wood": 0.0, "food": 48.0, "hides": 0.0},
				"produced_per_day": 48.0, "lifetime_produced": 240.0,
				"stock": null, "stock_tracked": false,
			},
			{
				"placement_id": 2, "name": "Hunting Lodge",
				"blueprint_id": "test:hunt", "kind": "hunt", "workers": 2,
				"slots": 4, "condition": 0.75, "status": "stalled",
				"reason": "under_construction",
				"output_per_worker_day": {"wood": 0.0, "food": 6.0, "hides": 2.0},
				"output_per_day": {"wood": 0.0, "food": 12.0, "hides": 4.0},
				"produced_per_day": 16.0, "lifetime_produced": 30.0,
				"stock": null, "stock_tracked": false,
			},
			{
				"placement_id": 3, "name": "Lumber Camp",
				"blueprint_id": "test:lumber", "kind": "lumberjack", "workers": 0,
				"slots": 2, "condition": 1.0, "status": "no_workers",
				"reason": "no_workers",
				"output_per_worker_day": {"wood": 8.0, "food": 0.0, "hides": 0.0},
				"output_per_day": {"wood": 0.0, "food": 0.0, "hides": 0.0},
				"produced_per_day": 0.0, "lifetime_produced": 0.0,
				"stock": null, "stock_tracked": false,
			},
		],
		"supplies": {
			"food_available": true, "food_supply": 0.9,
			"water_available": true, "water_supply": 1.0,
			"power_available": true, "power_supply": 0.8,
		},
		"waste": {
			"open": true, "generated": 12.0, "collected": 9.0, "diverted": 3.0,
			"landfilled": 6.0, "uncollected": 0.0, "landfill_fill_percent": 25.0,
			"recycling_share": 0.25, "recycling_capacity": 500.0, "blocked_sites": 0,
		},
	}


func _recipe_payload() -> Dictionary:
	return {
		"ok": true,
		"seed": SEED,
		"open": true,
		"empty": false,
		"site_count": 1,
		"shown_sites": 1,
		"overflow_sites": 0,
		"working_sites": 1,
		"stalled_sites": 0,
		"no_worker_sites": 0,
		"total_workers": 3,
		"total_slots": 4,
		"materials_stock": 50000,
		"stockpile": [
			{
				"id": "wood", "key": "wood", "name_key": "base.ui.production.resource.wood",
				"name": "Wood", "unit": "units", "available": true, "missing": false,
				"status": "deficit", "amount": 10.0, "produced_per_day": 0.0,
				"consumed_per_day": 6.0, "net_per_day": -6.0,
			},
		],
		"recipes": [
			{
				"id": "planks", "name": "Planks", "workshop": true,
				"work_per_unit": 0.5,
				"inputs": [{"good": "wood", "name": "Wood", "amount": 2.0}],
				"outputs": [{"good": "planks", "name": "Planks", "amount": 1.0}],
				"sites": 1, "working_sites": 1, "stalled_sites": 0,
				"produced_per_day": 3.0, "consumed_per_day": 6.0,
				"stock": [{"good": "planks", "name": "Planks", "amount": 12.0}],
				"reason": null,
			},
		],
		"sites": [
			{
				"placement_id": 4, "name": "Carpenter", "blueprint_id": "test:workshop",
				"kind": "workshop", "workers": 3, "slots": 4, "condition": 1.0,
				"condition_factor": 1.0, "status": "working", "reason": null,
				"output_per_worker_day": {"wood": 0.0, "food": 0.0, "hides": 0.0},
				"output_per_day": {"wood": 0.0, "food": 0.0, "hides": 0.0},
				"produced_per_day": 3.0, "lifetime_produced": 9.0,
				"input_per_day": {"wood": 6.0},
				"stock": null, "stock_tracked": false,
				"recipe": {
					"id": "planks", "name": "Planks",
					"inputs_per_day": [{"good": "wood", "name": "Wood", "amount": 6.0}],
					"outputs_per_day": [{"good": "planks", "name": "Planks", "amount": 3.0}],
					"produced_per_day": 3.0, "consumed_per_day": 6.0,
					"stalled_reason": null,
				},
			},
		],
		"supplies": {
			"food_available": true, "food_supply": 0.9,
			"water_available": true, "water_supply": 1.0,
			"power_available": true, "power_supply": 1.0,
		},
		"waste": {"open": false},
	}


func _closed_payload() -> Dictionary:
	return {
		"ok": true,
		"seed": SEED,
		"open": false,
		"empty": true,
		"site_count": 0,
		"shown_sites": 0,
		"overflow_sites": 0,
		"working_sites": 0,
		"stalled_sites": 0,
		"no_worker_sites": 0,
		"total_workers": 0,
		"total_slots": 0,
		"stockpile": [
			{
				"id": "wood", "key": "wood", "name": "Wood", "unit": "units",
				"available": false, "missing": true, "status": "missing",
				"reason": "industry_closed",
			},
			{
				"id": "food", "key": "food", "name": "Food", "unit": "units",
				"available": false, "missing": true, "status": "missing",
				"reason": "industry_closed",
			},
			{
				"id": "hides", "key": "hides", "name": "Hides", "unit": "units",
				"available": false, "missing": true, "status": "missing",
				"reason": "industry_closed",
			},
			{
				"id": "materials", "key": "materials", "name": "Materials",
				"unit": "litres", "available": false, "missing": true,
				"status": "missing", "reason": "world_closed",
			},
		],
		"sites": [],
		"supplies": {},
		"waste": {"open": false},
	}


func _open_empty_payload() -> Dictionary:
	return {
		"ok": true,
		"seed": SEED,
		"open": true,
		"empty": true,
		"site_count": 0,
		"shown_sites": 0,
		"overflow_sites": 0,
		"working_sites": 0,
		"stalled_sites": 0,
		"no_worker_sites": 0,
		"total_workers": 0,
		"total_slots": 0,
		"stockpile": [],
		"sites": [],
		"supplies": {},
		"waste": {"open": false},
	}


func _unavailable_payload() -> Dictionary:
	return {"ok": false, "error_code": "seed_mismatch"}


func _checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_checksum()),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.industry_checksum()),
		str(core.utilities_checksum()),
		str(core.services_checksum()),
	]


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


func _run() -> void:
	var stock_ok := true
	var sites_ok := true
	var net_ok := true
	var stalled_ok := true
	var empty_ok := true
	var missing_ok := true
	var readonly_ok := true
	var pad_ok := true
	var i18n_ok := true
	var recipe_ok := true

	# 1. Real bridge closed-store payload + invalid seed are read-only and honest.
	var real_core = TownsmithCore.new()
	var bridge_before := _checksums(real_core)
	var real_first: Dictionary = real_core.production_state(SEED)
	var real_second: Dictionary = real_core.production_state(SEED)
	var bridge_after := _checksums(real_core)
	readonly_ok = _check(bridge_before == bridge_after, "bridge.readonly_empty") and readonly_ok
	readonly_ok = _check(JSON.stringify(real_first) == JSON.stringify(real_second), "bridge.deterministic") and readonly_ok
	missing_ok = _check(bool(real_first.get("ok", false)), "bridge.ok") and missing_ok
	missing_ok = _check(not bool(real_first.get("open", true)), "bridge.closed") and missing_ok
	missing_ok = _check(bool(real_first.get("empty", false)), "bridge.empty") and missing_ok
	missing_ok = _check(int(real_first.get("site_count", -1)) == 0, "bridge.site_count") and missing_ok
	var real_stock: Array = real_first.get("stockpile", [])
	missing_ok = _check(real_stock.size() == 4, "bridge.stock_rows") and missing_ok
	for row in real_stock:
		missing_ok = _check(bool(row.get("missing", false)), "bridge.row_missing") and missing_ok
		missing_ok = _check(not bool(row.get("available", true)), "bridge.row_unavailable") and missing_ok
		missing_ok = _check(row.get("amount", null) == null, "bridge.row_no_zero") and missing_ok
	var invalid: Dictionary = real_core.production_state(-1)
	missing_ok = _check(
		not bool(invalid.get("ok", true))
			and str(invalid.get("error_code", "")) == "invalid_seed",
		"bridge.invalid_seed"
	) and missing_ok

	var i18n = WorldI18n.new("en")
	var panel = ProductionPanel.new()
	panel.name = "ProductionPanelSmoke"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame

	# 2. Panel fixture: populated stockpiles, sites, net, stalled and pad.
	var state: Dictionary = panel.refresh(_populated_payload())
	sites_ok = _check(bool(state.get("ok", false)) and bool(state.get("open", false)), "state.open") and sites_ok
	sites_ok = _check(int(state.get("site_count", 0)) == 3, "state.site_count") and sites_ok
	sites_ok = _check(int(state.get("shown_sites", 0)) == 3, "state.shown_sites") and sites_ok
	sites_ok = _check(int(state.get("stalled_sites", 0)) == 1, "state.stalled_sites") and sites_ok
	stalled_ok = _check(int(state.get("stalled_sites", 0)) == 1, "stalled.flag") and stalled_ok
	stock_ok = _check(panel.summary_text().contains("3 sites"), "summary.sites") and stock_ok
	stock_ok = _check(
		panel.summary_text().contains("1 working")
			and panel.summary_text().contains("1 stalled")
			and panel.summary_text().contains("6/12"),
		"summary.counts"
	) and stock_ok
	stock_ok = _check(
		panel.supplies_text().contains("food 90%")
			and panel.supplies_text().contains("water 100%")
			and panel.supplies_text().contains("power 80%"),
		"supplies.values"
	) and stock_ok
	stock_ok = _check(
		panel.waste_text().contains("Waste 12")
			and panel.waste_text().contains("recycled 3")
			and panel.waste_text().contains("uncollected 0"),
		"waste.values"
	) and stock_ok
	var wood_row := panel.stock_row_text("wood")
	var wood_detail := panel.stock_detail_text("wood")
	stock_ok = _check(
		wood_row.contains("Wood") and wood_row.contains("120")
			and wood_row.contains("units") and wood_row.contains("+16/d")
			and wood_row.contains("-0/d") and wood_row.contains("Surplus"),
		"stock.wood_row"
	) and stock_ok
	stock_ok = _check(
		wood_detail.contains("produced 16/d")
			and wood_detail.contains("consumed 0/d")
			and wood_detail.contains("net +16"),
		"stock.wood_detail"
	) and stock_ok
	var food_row := panel.stock_row_text("food")
	var food_detail := panel.stock_detail_text("food")
	stock_ok = _check(
		food_row.contains("Food") and food_row.contains("80")
			and food_row.contains("+30/d") and food_row.contains("-20/d"),
		"stock.food_row"
	) and stock_ok
	net_ok = _check(
		food_row.contains("net +10") and food_detail.contains("produced 30/d")
			and food_detail.contains("consumed 20/d") and food_detail.contains("net +10"),
		"net.value"
	) and net_ok
	stock_ok = _check(
		panel.stock_row_text("materials").contains("Materials")
			and panel.stock_row_text("materials").contains("L")
			and panel.stock_row_text("materials").contains("Rates not tracked"),
		"stock.materials_row"
	) and stock_ok
	stock_ok = _check(
		panel.stock_detail_text("materials").contains("rates_not_modeled")
			or panel.stock_detail_text("materials").contains("Rates not tracked"),
		"stock.materials_reason"
	) and stock_ok
	var farm_row := panel.site_row_text(0)
	sites_ok = _check(
		farm_row.contains("#1") and farm_row.contains("Valley Farm")
			and farm_row.contains("Farm") and farm_row.contains("4/6")
			and farm_row.contains("48/d") and farm_row.contains("Working"),
		"site.farm_row"
	) and sites_ok
	var hunt_row := panel.site_row_text(1)
	stalled_ok = _check(
		hunt_row.contains("#2") and hunt_row.contains("Hunting Lodge")
			and hunt_row.contains("Hunt") and hunt_row.contains("2/4")
			and hunt_row.contains("Stalled"),
		"stalled.row"
	) and stalled_ok
	sites_ok = _check(
		panel.site_row_text(2).contains("Lumber Camp")
			and panel.site_row_text(2).contains("0/2")
			and panel.site_row_text(2).contains("No workers"),
		"site.no_workers_row"
	) and sites_ok
	# Expand/collapse details, polite announcements, and no per-refresh churn.
	var before_children := panel.get_child_count()
	var before_announces := panel.announce_count()
	pad_ok = _check(panel.toggle_site(1), "toggle.site_expand") and pad_ok
	var hunt_detail := panel.site_detail_text(1)
	pad_ok = _check(
		hunt_detail.contains("Output")
			and hunt_detail.contains("condition")
			and hunt_detail.contains("lifetime")
			and hunt_detail.contains("stock")
			and hunt_detail.contains("Under construction"),
		"site.detail"
	) and pad_ok
	pad_ok = _check(panel.announce_count() == before_announces + 1, "live.expand_announce") and pad_ok
	pad_ok = _check(panel.live_region().accessibility_live == 1, "live.polite") and pad_ok
	pad_ok = _check(panel.last_announcement().length() <= A11Y_NAME_LIMIT, "live.bound") and pad_ok
	var after_expand_announces := panel.announce_count()
	for _index in 20:
		panel.refresh(_populated_payload())
	pad_ok = _check(panel.get_child_count() == before_children, "refresh.no_new_nodes") and pad_ok
	pad_ok = _check(panel.announce_count() == after_expand_announces, "refresh.no_announce_spam") and pad_ok
	pad_ok = _check(not panel.toggle_site(1) and not panel.site_expanded(1), "toggle.site_collapse") and pad_ok
	pad_ok = _check(panel.toggle_stock("wood") and panel.stock_expanded("wood"), "toggle.stock") and pad_ok
	pad_ok = _check(not panel.toggle_stock("wood"), "toggle.stock_collapse") and pad_ok

	# Focus ring and pad movement over four stock + three site rows.
	pad_ok = _check(panel.focused_index() == -1, "pad.no_focus_initially") and pad_ok
	pad_ok = _check(panel.focus_first(), "pad.focus_first") and pad_ok
	pad_ok = _check(panel.focused_index() == 0, "pad.focus_index_zero") and pad_ok
	pad_ok = _check(panel.rows().size() == 7, "pad.row_count") and pad_ok
	for index in range(1, panel.rows().size()):
		pad_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == index, "pad.down_%d" % index) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down")
			and panel.has_search_focus()
			and panel.focused_index() == -1,
		"pad.down_wrap_search"
	) and pad_ok
	pad_ok = _check(panel.handle_pad("ui_up") and panel.focused_index() == panel.rows().size() - 1, "pad.up_wrap") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_accept") and panel.site_expanded(2), "pad.accept_site") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_accept") and not panel.site_expanded(2), "pad.accept_collapse") and pad_ok
	pad_ok = _check(panel.focus_last() and panel.focused_index() == 6, "pad.focus_last") and pad_ok
	pad_ok = _check(panel.focus_first() and panel.focused_index() == 0, "pad.focus_first_again") and pad_ok
	pad_ok = _check(panel.focus_style_present(), "pad.focus_style") and pad_ok
	pad_ok = _check(panel.focus_neighbors_ok(), "pad.focus_neighbors") and pad_ok
	pad_ok = _check((panel.rows()[0] as Button).focus_mode == Control.FOCUS_ALL, "pad.focus_mode") and pad_ok
	pad_ok = _check(not panel.handle_pad("ui_cancel"), "pad.cancel_passthrough") and pad_ok

	# 3. Missing (closed store), open-empty, and unavailable states show —+reason.
	var closed_state: Dictionary = panel.refresh(_closed_payload())
	missing_ok = _check(bool(closed_state.get("missing", false)), "closed.missing_flag") and missing_ok
	missing_ok = _check(panel.summary_text() == "—", "closed.summary_dash") and missing_ok
	missing_ok = _check(panel.reason_text().contains("No industry store yet"), "closed.reason") and missing_ok
	for key in ["wood", "food", "hides", "materials"]:
		missing_ok = _check(panel.stock_row_text(key).contains("—"), "closed.%s_dash" % key) and missing_ok
		missing_ok = _check(not panel.stock_row_text(key).contains("0"), "closed.%s_no_zero" % key) and missing_ok
	missing_ok = _check(panel.supplies_text() == "Supply: —", "closed.supplies_dash") and missing_ok
	missing_ok = _check(panel.waste_text() == "Waste: —", "closed.waste_dash") and missing_ok
	missing_ok = _check(panel.site_row_text(0) == "", "closed.no_site_rows") and missing_ok
	missing_ok = _check(panel.stock_detail_text("wood").contains("Industry store closed"), "closed.stock_reason") and missing_ok

	var empty_state: Dictionary = panel.refresh(_open_empty_payload())
	empty_ok = _check(bool(empty_state.get("empty", false)), "empty.flag") and empty_ok
	empty_ok = _check(panel.summary_text() == "—", "empty.summary_dash") and empty_ok
	empty_ok = _check(panel.reason_text().contains("No industry sites yet"), "empty.reason") and empty_ok
	empty_ok = _check(panel.empty_visible(), "empty.visible") and empty_ok
	empty_ok = _check(panel.stock_row_text("wood").contains("—"), "empty.stock_dash") and empty_ok
	empty_ok = _check(panel.site_row_text(0) == "", "empty.no_site_rows") and empty_ok

	var unavailable_state: Dictionary = panel.refresh(_unavailable_payload())
	missing_ok = _check(not bool(unavailable_state.get("ok", true)), "unavailable.flag") and missing_ok
	missing_ok = _check(panel.summary_text() == "—", "unavailable.summary_dash") and missing_ok
	missing_ok = _check(
		panel.reason_text().contains("Production data unavailable")
			and panel.reason_text().contains("seed_mismatch"),
		"unavailable.reason"
	) and missing_ok
	missing_ok = _check(panel.stock_row_text("wood").contains("—"), "unavailable.stock_dash") and missing_ok

	# Oversized payload: overflow count and 12-row site cap.
	var overflow_payload := _populated_payload()
	var extra_sites: Array = []
	for index in 13:
		var copy: Dictionary = (overflow_payload["sites"][0] as Dictionary).duplicate(true)
		copy["placement_id"] = 100 + index
		copy["name"] = "Extra %d" % index
		extra_sites.append(copy)
	overflow_payload["sites"] = extra_sites
	overflow_payload["site_count"] = 13
	overflow_payload["overflow_sites"] = 1
	var overflow_state: Dictionary = panel.refresh(overflow_payload)
	sites_ok = _check(int(overflow_state.get("shown_sites", 0)) == 12, "overflow.shown_cap") and sites_ok
	sites_ok = _check(int(overflow_state.get("overflow_sites", 0)) == 1, "overflow.count") and sites_ok
	sites_ok = _check(panel.overflow_text().contains("1 more sites not shown"), "overflow.text") and sites_ok
	# Restore the marker fixture.

	# 4. Workshop recipe status is additive: aggregate line, site detail, and
	# existing Inputs/day export column.
	var recipe_state: Dictionary = panel.refresh(_recipe_payload())
	recipe_ok = _check(bool(recipe_state.get("ok", false)), "recipe.state") and recipe_ok
	recipe_ok = _check(panel.recipes_text().contains("Planks"), "recipe.aggregate_name") and recipe_ok
	recipe_ok = _check(
		panel.recipes_text().contains("3/d") and panel.recipes_text().contains("in 6/d"),
		"recipe.aggregate_rates"
	) and recipe_ok
	recipe_ok = _check(panel.site_row_text(0).contains("Workshop"), "recipe.site_kind") and recipe_ok
	recipe_ok = _check(panel.toggle_site(0), "recipe.site_expand") and recipe_ok
	var recipe_detail := panel.site_detail_text(0)
	recipe_ok = _check(
		recipe_detail.contains("Recipe Planks")
			and recipe_detail.contains("in Wood 6")
			and recipe_detail.contains("out Planks 3"),
		"recipe.site_detail"
	) and recipe_ok
	var recipe_export: Array = panel.export_rows()
	recipe_ok = _check(recipe_export.size() == 1, "recipe.export_rows") and recipe_ok
	if recipe_export.size() == 1:
		var export_row: Array = recipe_export[0]
		recipe_ok = _check(str(export_row[15]).contains("Wood 6"), "recipe.export_inputs") and recipe_ok
	panel.toggle_site(0)
	panel.refresh(_populated_payload())

	# 5. Pad focus ring, a11y bounds, EN/DE, and pseudo expansion.
	i18n.set_locale("de")
	panel.configure(i18n)
	var de_state: Dictionary = panel.refresh(_populated_payload())
	i18n_ok = _check(panel.title_text() == "Ressourcen & Produktion", "locale.de_title") and i18n_ok
	i18n_ok = _check(panel.summary_text().contains("Standorte") and panel.summary_text().contains("Arbeiter"), "locale.de_summary") and i18n_ok
	i18n_ok = _check(panel.supplies_text().contains("Versorgung") and panel.supplies_text().contains("Nahrung"), "locale.de_supplies") and i18n_ok
	i18n_ok = _check(panel.waste_text().contains("Abfall") and panel.waste_text().contains("recycelt"), "locale.de_waste") and i18n_ok
	var de_wood := panel.stock_row_text("wood")
	i18n_ok = _check(de_wood.contains("Holz") and de_wood.contains("Überschuss"), "locale.de_stock") and i18n_ok
	var de_site := panel.site_row_text(0)
	i18n_ok = _check(
		de_site.contains("Bauernhof") and de_site.contains("Arbeitet")
			and panel.site_row_text(1).contains("Gestaut"),
		"locale.de_site"
	) and i18n_ok
	i18n_ok = _check(de_state.get("ok", false), "locale.de_state") and i18n_ok
	i18n_ok = _check(
		de_wood != panel.stock_row_text("wood") or de_wood.contains("Holz"),
		"locale.de_differs"
	) and i18n_ok
	for key in ["wood", "food", "hides", "materials"]:
		i18n_ok = _check(not panel.stock_row_text(key).contains("!base.ui."), "locale.de_missing_row") and i18n_ok
	for index in 3:
		i18n_ok = _check(not panel.site_row_text(index).contains("!base.ui."), "locale.de_missing_site") and i18n_ok
	i18n_ok = _check(not panel.reason_text().contains("!base.ui."), "locale.de_missing_reason") and i18n_ok

	# Pseudo expansion: every rendered a11y name/description stays bounded.
	i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	for key in i18n.keys("en"):
		var key_text := str(key)
		if key_text.begins_with("base.ui.production."):
			var raw := str(i18n.raw(key_text, "en"))
			if not raw.is_empty():
				pseudo_table[key_text] = _pseudo_text(raw)
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(_populated_payload())
	var snapshot: Dictionary = panel.a11y_snapshot()
	var rows: Dictionary = snapshot.get("rows", {})
	for key in rows.keys():
		var entry: Dictionary = rows[key]
		i18n_ok = _check(str(entry.get("name", "")).length() <= A11Y_NAME_LIMIT, "pseudo.a11y_name_%s" % key) and i18n_ok
		i18n_ok = _check(str(entry.get("description", "")).length() <= A11Y_DESC_LIMIT, "pseudo.a11y_desc_%s" % key) and i18n_ok
		i18n_ok = _check(not str(entry.get("name", "")).contains("!base.ui."), "pseudo.no_missing_%s" % key) and i18n_ok
	i18n_ok = _check(str(snapshot.get("title", "")).length() <= A11Y_NAME_LIMIT, "pseudo.title_bound") and i18n_ok
	i18n_ok = _check(int(snapshot.get("live_level", 0)) == 1, "pseudo.live_level") and i18n_ok
	i18n.set_override_table({})
	panel.configure(i18n)
	panel.refresh(_populated_payload())

	# 5. World scene: F1 panel is wired, photo mode hides it, opening/refresh is
	# read-only, pad chain remains demand <-> production, closed payload shows —.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var panel_node = _world.production_panel
	var world_ok := _check(panel_node != null, "world.panel") and true
	if panel_node == null:
		_report(stock_ok, sites_ok, net_ok, stalled_ok, empty_ok, missing_ok, readonly_ok, pad_ok, i18n_ok, recipe_ok)
		return
	var before_world_checksums := _checksums(_world.core)
	var open_ok: bool = _world._toggle_dashboard()
	readonly_ok = _check(open_ok and _world.dashboard_panel.visible, "world.dashboard_open") and readonly_ok
	readonly_ok = _check(panel_node.is_visible_in_tree(), "world.panel_visible") and readonly_ok
	readonly_ok = _check(_world.demand_panel.focused_index() == 0, "world.focus_chain_open") and readonly_ok
	readonly_ok = _check(panel_node.summary_text() == "—", "world.closed_summary") and readonly_ok
	readonly_ok = _check(panel_node.reason_text().contains("No industry store yet"), "world.closed_reason") and readonly_ok
	readonly_ok = _check(panel_node.stock_row_text("wood").contains("—"), "world.closed_row_dash") and readonly_ok
	readonly_ok = _check(panel_node.last_reveal_instant(), "world.reduced_instant") and readonly_ok
	readonly_ok = _check(panel_node.live_region().accessibility_live == 1, "world.live_polite") and readonly_ok
	for _index in 3:
		_world._update_dashboard()
		_world.core.production_state(SEED)
	var after_world_checksums := _checksums(_world.core)
	readonly_ok = _check(before_world_checksums == after_world_checksums, "world.readonly_checksums") and readonly_ok
	# Pad chain: production first row up -> demand last; demand last down -> production first.
	pad_ok = _check(panel_node.focus_first(), "world.production_focus") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_up"), "world.pad_up_dispatch") and pad_ok
	pad_ok = _check(_world.demand_panel.has_row_focus(), "world.pad_up_to_demand") and pad_ok
	pad_ok = _check(_world.demand_panel.focus_last(), "world.demand_focus_last") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_down"), "world.pad_down_dispatch") and pad_ok
	pad_ok = _check(panel_node.has_row_focus() and panel_node.focused_index() == 0, "world.pad_down_to_production") and pad_ok
	_world._dispatch_gamepad("ui_cancel")
	pad_ok = _check(not _world.dashboard_visible, "world.pad_cancel_closes") and pad_ok
	# Photo mode hides and restores the dashboard/panel.
	_world._toggle_dashboard()
	readonly_ok = _check(_world._enter_photo_mode(), "world.photo_enter") and readonly_ok
	readonly_ok = _check(not panel_node.is_visible_in_tree(), "world.photo_hidden") and readonly_ok
	readonly_ok = _check(_world._exit_photo_mode(), "world.photo_exit") and readonly_ok
	readonly_ok = _check(panel_node.is_visible_in_tree(), "world.photo_restored") and readonly_ok
	_world._toggle_dashboard()
	# The real closed bridge payload renders — honestly in the panel.
	panel.refresh(_world.core.production_state(SEED))
	missing_ok = _check(panel.stock_row_text("wood").contains("—"), "bridge_panel.closed_dash") and missing_ok
	missing_ok = _check(panel.reason_text().contains("No industry store yet"), "bridge_panel.closed_reason") and missing_ok

	_report(stock_ok, sites_ok, net_ok, stalled_ok, empty_ok, missing_ok, readonly_ok, pad_ok, i18n_ok, recipe_ok)


func _report(
	stock_ok: bool,
	sites_ok: bool,
	net_ok: bool,
	stalled_ok: bool,
	empty_ok: bool,
	missing_ok: bool,
	readonly_ok: bool,
	pad_ok: bool,
	i18n_ok: bool,
	recipe_ok: bool
) -> void:
	var flags := {
		"stock": 1 if stock_ok else 0,
		"sites": 1 if sites_ok else 0,
		"net": 1 if net_ok else 0,
		"stalled": 1 if stalled_ok else 0,
		"empty": 1 if empty_ok else 0,
		"missing": 1 if missing_ok else 0,
		"readonly": 1 if readonly_ok else 0,
		"pad": 1 if pad_ok else 0,
		"i18n": 1 if i18n_ok else 0,
		"recipe": 1 if recipe_ok else 0,
	}
	if _failures.is_empty() and stock_ok and sites_ok and net_ok and stalled_ok and empty_ok and missing_ok and readonly_ok and pad_ok and i18n_ok and recipe_ok:
		print(
			"PRODUCTION_PANEL status=ok checks=%d stock=1 sites=1 net=1 stalled=1 empty=1 missing=1 readonly=1 pad=1 i18n=1 recipe=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("PRODUCTION_PANEL_FAIL %s" % failure)
		print(
			"PRODUCTION_PANEL status=failed checks=%d stock=%d sites=%d net=%d stalled=%d empty=%d missing=%d readonly=%d pad=%d i18n=%d recipe=%d"
			% [
				_checks, flags["stock"], flags["sites"], flags["net"],
				flags["stalled"], flags["empty"], flags["missing"],
				flags["readonly"], flags["pad"], flags["i18n"], flags["recipe"],
			]
		)
		get_tree().quit(1)
