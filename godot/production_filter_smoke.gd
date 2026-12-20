extends Node

## Headless contract for the F1 Resources & production read-only live site
## filter.
##
## Covers live trimmed case-insensitive search across localized/raw payload
## fields, deterministic order, the 12-row cap with honest listed/aggregate
## overflow copy, true empty/closed/unavailable vs no-match states, exact Clear
## restoration, expanded-detail preservation and focus fallback, focus ring /
## keyboard / pad crossings, EN/DE/pseudo bounded copy, photo mode, and
## unchanged bridge/payload/world checksums.
##
## Extends the fixture with deterministic tie/missing/non-finite/localized-name
## site sort modes (Default, Name, Output, Condition, Status), filter+sort
## ordering before the 12-row cap, reveal reset, focus/pad/keyboard/a11y and
## EN/DE copy while remaining read-only.
##
## Prints exactly:
##   PRODUCTION_FILTER status=ok checks=<n> match=1 sites=1 empty=1 nomatch=1 clear=1 overflow=1 focus=1 sort=1 keys=1 pad=1 i18n=1 readonly=1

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
var _flag_ok := {
	"match": true, "sites": true, "empty": true, "nomatch": true,
	"clear": true, "overflow": true, "focus": true, "sort": true,
	"keys": true, "pad": true, "i18n": true, "readonly": true,
}
var _world


func _check_flag(flag: String, condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
		_flag_ok[flag] = false
	return condition


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _populated_payload() -> Dictionary:
	return {
		"ok": true, "seed": SEED, "open": true, "empty": false,
		"site_count": 3, "shown_sites": 3, "overflow_sites": 0,
		"working_sites": 1, "stalled_sites": 1, "total_workers": 6,
		"total_slots": 12,
		"stockpile": [
			{
				"id": "wood", "name": "Wood", "unit": "units",
				"available": true, "missing": false, "status": "surplus",
				"amount": 120.0, "produced_per_day": 16.0,
				"consumed_per_day": 0.0, "net_per_day": 16.0,
			},
			{
				"id": "food", "name": "Food", "unit": "units",
				"available": true, "missing": false, "status": "surplus",
				"amount": 80.0, "produced_per_day": 30.0,
				"consumed_per_day": 20.0, "net_per_day": 10.0,
			},
			{
				"id": "hides", "name": "Hides", "unit": "units",
				"available": true, "missing": false, "status": "balanced",
				"amount": 5.0, "produced_per_day": 4.0,
				"consumed_per_day": 4.0, "net_per_day": 0.0,
			},
			{
				"id": "materials", "name": "Materials", "unit": "litres",
				"available": true, "missing": false, "status": "not_modeled",
				"reason": "rates_not_modeled", "amount": 50000.0,
			},
		],
		"sites": [
			{
				"placement_id": 1, "name": "Valley Farm",
				"blueprint_id": "test:farm", "kind": "farm",
				"workers": 4, "slots": 6, "condition": 0.9,
				"status": "working", "reason": null,
				"output_per_worker_day": {"wood": 0.0, "food": 12.0, "hides": 0.0},
				"output_per_day": {"wood": 0.0, "food": 48.0, "hides": 0.0},
				"produced_per_day": 48.0, "lifetime_produced": 240.0,
				"stock": null, "stock_tracked": false,
				"recipe_id": "base:grain_bread",
				"input_per_day": {"grain": 4.0},
				"storage_capacity": 120.0, "storage_kind": "granary",
			},
			{
				"placement_id": 2, "name": "Hunting Lodge",
				"blueprint_id": "test:hunt", "kind": "hunt",
				"workers": 2, "slots": 4, "condition": 0.75,
				"status": "stalled", "reason": "under_construction",
				"output_per_worker_day": {"wood": 0.0, "food": 6.0, "hides": 2.0},
				"output_per_day": {"wood": 0.0, "food": 12.0, "hides": 4.0},
				"produced_per_day": 16.0, "lifetime_produced": 30.0,
				"stock": null, "stock_tracked": false,
				"recipe_id": "base:smoked_meat",
				"input_per_day": {"arrows": 1.0},
				"storage_capacity": 40.0, "storage_kind": "cold_store",
			},
			{
				"placement_id": 3, "name": "Lumber Camp",
				"blueprint_id": "test:lumber", "kind": "lumberjack",
				"workers": 0, "slots": 2, "condition": 1.0,
				"status": "no_workers", "reason": "no_workers",
				"output_per_worker_day": {"wood": 8.0, "food": 0.0, "hides": 0.0},
				"output_per_day": {"wood": 0.0, "food": 0.0, "hides": 0.0},
				"produced_per_day": 0.0, "lifetime_produced": 0.0,
				"stock": null, "stock_tracked": false,
				"recipe_id": "base:logs",
				"input_per_day": {},
				"storage_capacity": 60.0, "storage_kind": "log_yard",
			},
		],
		"supplies": {
			"food_available": true, "food_supply": 0.9,
			"water_available": true, "water_supply": 1.0,
			"power_available": true, "power_supply": 0.8,
		},
		"waste": {
			"open": true, "generated": 12.0, "collected": 9.0,
			"diverted": 3.0, "uncollected": 0.0,
		},
	}


func _closed_payload() -> Dictionary:
	return {
		"ok": true, "seed": SEED, "open": false, "empty": true,
		"site_count": 0, "shown_sites": 0, "overflow_sites": 0,
		"working_sites": 0, "stalled_sites": 0,
		"total_workers": 0, "total_slots": 0,
		"stockpile": [], "sites": [], "supplies": {},
		"waste": {"open": false},
	}


func _open_empty_payload() -> Dictionary:
	return {
		"ok": true, "seed": SEED, "open": true, "empty": true,
		"site_count": 0, "shown_sites": 0, "overflow_sites": 0,
		"working_sites": 0, "stalled_sites": 0,
		"total_workers": 0, "total_slots": 0,
		"stockpile": [], "sites": [], "supplies": {},
		"waste": {"open": false},
	}


func _unavailable_payload() -> Dictionary:
	return {"ok": false, "error_code": "seed_mismatch"}


func _overflow_payload() -> Dictionary:
	var payload := _populated_payload()
	var sites: Array = []
	for index in 14:
		var site: Dictionary = (payload["sites"][0] as Dictionary).duplicate(true)
		site["placement_id"] = 200 + index
		site["name"] = "Needle Site" if index == 13 else "Bulk Site %d" % index
		site["blueprint_id"] = "test:needle" if index == 13 else "test:bulk"
		site["status"] = "working"
		site["reason"] = null
		sites.append(site)
	payload["sites"] = sites
	payload["site_count"] = 18
	payload["overflow_sites"] = 4
	payload["working_sites"] = 18
	payload["stalled_sites"] = 0
	return payload


func _sort_site(
	placement_id: int, site_name: String, produced, condition,
	status: String
) -> Dictionary:
	return {
		"placement_id": placement_id, "name": site_name,
		"blueprint_id": "test:sort%d" % placement_id, "kind": "hunt",
		"workers": 1 if status == "working" else 0, "slots": 2,
		"condition": condition, "status": status,
		"reason": null if status == "working" else "placement_missing",
		"output_per_worker_day": {"wood": 0.0, "food": 1.0, "hides": 0.0},
		"output_per_day": {"wood": 0.0, "food": 1.0, "hides": 0.0},
		"produced_per_day": produced, "lifetime_produced": 0.0,
		"stock": null, "stock_tracked": false,
	}


func _sort_payload() -> Dictionary:
	var sites: Array = [
		_sort_site(30, "Zeta Mill", 12.0, 0.8, "working"),
		_sort_site(12, "Beta Farm", null, 0.9, "stalled"),
		_sort_site(7, "beta Farm", 12.0, 0.5, "working"),
		_sort_site(3, "", 48.0, 0.4, "no_workers"),
		_sort_site(20, "alpha Farm", NAN, NAN, "no_power"),
		_sort_site(5, "Alpha Farm", 0.0, null, "missing"),
		_sort_site(40, "Gamma Hunt", 24.0, 0.9, "stalled"),
		_sort_site(9, "delta Hunt", 0.0, 0.5, "working"),
	]
	return {
		"ok": true, "seed": SEED, "open": true, "empty": false,
		"site_count": sites.size(), "shown_sites": sites.size(),
		"overflow_sites": 0, "working_sites": 3, "stalled_sites": 2,
		"total_workers": 3, "total_slots": 16,
		"stockpile": [], "sites": sites, "supplies": {},
		"waste": {"open": false},
	}


func _site_order_ids(panel) -> Array:
	var ids: Array = []
	var re := RegEx.new()
	re.compile("#([0-9]+)")
	for index in int(panel.state().get("shown_sites", 0)):
		var found := re.search(panel.site_row_text(index))
		if found != null:
			ids.append(int(found.get_string(1)))
	return ids


func _snapshot(panel) -> Dictionary:
	var stock_keys := ["wood", "food", "hides", "materials"]
	var stock: Array = []
	var stock_details: Array = []
	for key in stock_keys:
		stock.append(panel.stock_row_text(key))
		stock_details.append(panel.stock_detail_text(key))
	var sites: Array = []
	var details: Array = []
	for index in 3:
		sites.append(panel.site_row_text(index))
		details.append(panel.site_detail_text(index))
	return {
		"stock": stock,
		"stock_details": stock_details,
		"sites": sites,
		"details": details,
		"overflow": panel.overflow_text(),
		"reason": panel.reason_text(),
		"filter_status": panel.filter_status_text(),
		"state": panel.state(),
		"no_match": panel.no_match_visible(),
		"empty": panel.empty_visible(),
		"rows": panel.rows().size(),
	}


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
		var character := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(character, character))
	return out


func _key_event(code: int) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	return event


func _run() -> void:
	var i18n = WorldI18n.new("en")
	var panel = ProductionPanel.new()
	panel.name = "ProductionFilterSmoke"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame

	var baseline_payload := _populated_payload()
	var payload_before := JSON.stringify(baseline_payload)
	panel.refresh(baseline_payload)
	var baseline := _snapshot(panel)
	var children_before := panel.get_child_count()
	_check_flag("sites", panel.rows().size() == 7, "baseline.rows")
	_check_flag("sites", panel.filter_visible(), "baseline.filter_visible")
	_check_flag("sites", panel.site_row_text(0).contains("Valley Farm"), "baseline.site0")
	_check_flag("sites", panel.site_row_text(1).contains("Hunting Lodge"), "baseline.site1")
	_check_flag("sites", panel.site_row_text(2).contains("Lumber Camp"), "baseline.site2")
	_check_flag("sites", not panel.filter_active() and panel.filter_query() == "", "baseline.inactive")
	_check_flag("sites", not panel.no_match_visible() and not panel.empty_visible(), "baseline.state")
	_check_flag("sites", panel.overflow_text() == "", "baseline.overflow_empty")
	_check_flag("sites", panel.filter_status_text() == "", "baseline.status_hidden")

	# --- matching across names, ids, recipes/resources, status, storage/worker/input
	var match_queries := [
		["  VALLEY FARM  ", "Valley Farm", "name.trim.case"],
		["#2", "Hunting Lodge", "placement_id"],
		["test:lumber", "Lumber Camp", "blueprint_id"],
		["grain", "Valley Farm", "recipe_input_raw"],
		["granary", "Valley Farm", "storage_raw"],
		["120", "Valley Farm", "storage_capacity_raw"],
		["4/6", "Valley Farm", "workers_slots_row"],
		["stalled", "Hunting Lodge", "status_raw"],
		["under construction", "Hunting Lodge", "reason_localized"],
		["HUNT", "Hunting Lodge", "kind_case"],
	]
	for item in match_queries:
		panel.set_filter(str(item[0]))
		_check_flag(
			"match",
			panel.filter_active() and int(panel.state().get("shown_sites", 0)) == 1
				and panel.site_row_text(0).contains(str(item[1]))
				and not panel.no_match_visible(),
			"match.%s" % item[2]
		)
	_check_flag(
		"match",
		panel.state().get("filter_query", "") == "hunt"
			and panel.filter_status_text() == "Showing 1 of 1 matching listed sites",
		"match.trimmed_query_status"
	)
	# A broad query keeps deterministic payload order.
	panel.set_filter("test:")
	_check_flag(
		"match",
		int(panel.state().get("shown_sites", 0)) == 3
			and panel.site_row_text(0).contains("Valley Farm")
			and panel.site_row_text(1).contains("Hunting Lodge")
			and panel.site_row_text(2).contains("Lumber Camp"),
		"match.order"
	)
	_check_flag("match", panel.filter_status_text() == "Showing 3 of 3 matching listed sites", "match.status")
	_check_flag(
		"match",
		panel.announce_count() > 0
			and panel.last_announcement().contains("3 of 3")
			and panel.last_announcement().length() <= A11Y_DESC_LIMIT,
		"match.live"
	)
	# Whitespace-only is inactive baseline.
	panel.set_filter("   ")
	_check_flag(
		"match",
		not panel.filter_active() and panel.filter_status_text() == ""
			and int(panel.state().get("shown_sites", 0)) == 3,
		"match.whitespace_inactive"
	)

	# --- no-match vs true empty / closed / unavailable -------------------
	panel.clear_filter(true)
	panel.set_filter("no-such-site-zzz")
	var no_match_state: Dictionary = panel.state()
	_check_flag(
		"nomatch",
		bool(no_match_state.get("no_match", false))
			and not bool(no_match_state.get("empty", true))
			and bool(no_match_state.get("ok", false))
			and bool(no_match_state.get("open", false)),
		"nomatch.state"
	)
	_check_flag("nomatch", panel.no_match_visible() and not panel.empty_visible(), "nomatch.visible")
	_check_flag("nomatch", panel.reason_text() == "No industry sites match this filter.", "nomatch.reason")
	_check_flag("nomatch", panel.summary_text().contains("3 sites"), "nomatch.global_summary")
	_check_flag("nomatch", panel.stock_row_text("wood").contains("Wood"), "nomatch.stock_visible")
	_check_flag("nomatch", panel.site_row_text(0) == "" and int(no_match_state.get("shown_sites", -1)) == 0, "nomatch.no_rows")
	_check_flag("nomatch", panel.filter_visible() and panel.filter_status_text() == "", "nomatch.filter_stays")
	_check_flag(
		"nomatch",
		panel.last_announcement() == "Site filter: no matching listed sites."
			and panel.live_region().accessibility_live == 1,
		"nomatch.live"
	)

	# True open-empty with and without an active query stays the empty state.
	panel.refresh(_open_empty_payload())
	var empty_state: Dictionary = panel.state()
	_check_flag(
		"empty",
		bool(empty_state.get("empty", false))
			and not bool(empty_state.get("no_match", true))
			and panel.empty_visible() and not panel.no_match_visible(),
		"empty.true_state"
	)
	_check_flag("empty", panel.reason_text() == "No industry sites yet.", "empty.reason")
	_check_flag("empty", not panel.filter_visible() and panel.filter_status_text() == "", "empty.filter_hidden")
	_check_flag("empty", panel.summary_text() == "—", "empty.summary")
	panel.set_filter("farm")
	_check_flag(
		"empty",
		bool(panel.state().get("empty", false))
			and not bool(panel.state().get("no_match", true))
			and panel.reason_text() == "No industry sites yet.",
		"empty.with_query_not_nomatch"
	)
	panel.clear_filter(false)
	panel.refresh(_closed_payload())
	_check_flag(
		"empty",
		bool(panel.state().get("missing", false))
			and not bool(panel.state().get("no_match", true))
			and not panel.no_match_visible()
			and panel.reason_text() == "No industry store yet."
			and not panel.filter_visible(),
		"empty.closed"
	)
	panel.refresh(_unavailable_payload())
	_check_flag(
		"empty",
		not bool(panel.state().get("ok", true))
			and not bool(panel.state().get("no_match", true))
			and panel.reason_text().contains("Production data unavailable")
			and panel.reason_text().contains("seed_mismatch")
			and not panel.filter_visible(),
		"empty.unavailable"
	)

	# --- clear restores the exact baseline ------------------------------
	panel.refresh(baseline_payload)
	panel.set_filter("farm")
	_check_flag("clear", panel.filter_active() and int(panel.state().get("shown_sites", 0)) == 1, "clear.pre")
	var clear_live_before: int = panel.announce_count()
	panel.clear_button().pressed.emit()
	var cleared := _snapshot(panel)
	_check_flag("clear", JSON.stringify(cleared) == JSON.stringify(baseline), "clear.exact_baseline")
	_check_flag(
		"clear",
		panel.search_text() == "" and panel.search_edit().text == "",
		"clear.search_field_empty"
	)
	_check_flag(
		"clear",
		panel.has_clear_focus() and panel.announce_count() == clear_live_before + 1
			and panel.last_announcement().contains("cleared"),
		"clear.focus_live"
	)
	var announce_before_empty_clear: int = panel.announce_count()
	_check_flag("clear", not panel.clear_filter(true), "clear.empty_noop")
	_check_flag("clear", panel.announce_count() == announce_before_empty_clear, "clear.empty_no_announce")
	_check_flag(
		"clear",
		JSON.stringify(_snapshot(panel)) == JSON.stringify(baseline),
		"clear.still_baseline"
	)

	# --- cap/overflow honesty and filter-before-cap ---------------------
	var overflow_payload := _overflow_payload()
	var overflow_before := JSON.stringify(overflow_payload)
	panel.refresh(overflow_payload)
	var unfiltered: Dictionary = panel.state()
	_check_flag(
		"overflow",
		int(unfiltered.get("site_count", 0)) == 18
			and int(unfiltered.get("listed_sites", 0)) == 14
			and int(unfiltered.get("shown_sites", 0)) == 12
			and int(unfiltered.get("overflow_sites", 0)) == 4
			and int(unfiltered.get("matched_sites", 0)) == 14
			and int(unfiltered.get("filtered_overflow_sites", 1)) == 0,
		"overflow.unfiltered_counts"
	)
	_check_flag("overflow", panel.overflow_text() == "4 more sites not shown", "overflow.unfiltered_text")
	_check_flag("overflow", panel.summary_text().contains("18 sites"), "overflow.global_summary")
	panel.set_filter("needle")
	var needle_state: Dictionary = panel.state()
	_check_flag(
		"overflow",
		int(needle_state.get("matched_sites", 0)) == 1
			and int(needle_state.get("shown_sites", 0)) == 1
			and panel.site_row_text(0).contains("Needle Site")
			and panel.filter_status_text() == "Showing 1 of 1 matching listed sites",
		"overflow.filter_before_cap"
	)
	_check_flag(
		"overflow",
		panel.overflow_text() == "4 more sites not listed; filter matches listed sites only",
		"overflow.aggregate_honest"
	)
	panel.set_filter("bulk")
	var bulk_state: Dictionary = panel.state()
	_check_flag(
		"overflow",
		int(bulk_state.get("matched_sites", 0)) == 13
			and int(bulk_state.get("shown_sites", 0)) == 12
			and int(bulk_state.get("filtered_overflow_sites", 0)) == 1
			and panel.rows().size() == 16
			and panel.site_row_text(11).contains("Bulk Site")
			and panel.filter_status_text() == "Showing 12 of 13 matching listed sites",
		"overflow.cap_after_filter"
	)
	_check_flag(
		"overflow",
		panel.overflow_text().contains("1 matching listed sites over the 12-row cap")
			and panel.overflow_text().contains("4 more sites not listed; filter matches listed sites only"),
		"overflow.both_honest"
	)
	_check_flag("overflow", int(panel.state().get("site_count", 0)) == 18, "overflow.total_preserved")
	panel.clear_filter(true)
	_check_flag(
		"overflow",
		panel.overflow_text() == "4 more sites not shown" and panel.rows().size() == 16,
		"overflow.clear_restores"
	)
	_check_flag("readonly", JSON.stringify(overflow_payload) == overflow_before, "readonly.overflow_payload")

	# --- deterministic site sort selector (after filter, before cap) -----
	panel.refresh(baseline_payload)
	panel.select_sort("default")
	var sort_button = panel.sort_button()
	var sort_status_label = panel.find_child("ProductionSortStatus", true, false) as Label
	_check_flag(
		"sort",
		sort_button != null and sort_button.has_theme_stylebox_override("focus")
			and sort_button.focus_mode == Control.FOCUS_ALL
			and sort_status_label != null,
		"sort.control_nodes"
	)
	_check_flag(
		"sort",
		panel.sort_button() == sort_button and panel.sort_mode() == "default"
			and panel.sort_text() == "Sort: Default"
			and panel.sort_status_text() == "Sort order: Default · 3 shown"
			and panel.sort_a11y_name() == "Sort industry sites"
			and panel.sort_a11y_description().contains("Left/Right")
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_description().length() <= A11Y_DESC_LIMIT,
		"sort.en_control_a11y"
	)
	var sort_payload := _sort_payload()
	var sort_payload_before := str(sort_payload)
	panel.refresh(sort_payload)
	_check_flag(
		"sort",
		panel.sort_mode() == "default"
			and str(panel.state().get("sort", "")) == "default"
			and _site_order_ids(panel) == [30, 12, 7, 3, 20, 5, 40, 9]
			and panel.sort_text() == "Sort: Default"
			and panel.sort_status_text() == "Sort order: Default · 8 shown",
		"sort.default_exact_input_order"
	)
	# Reversed input keeps Default exact; deterministic modes ignore input order.
	var reversed_payload := _sort_payload()
	(reversed_payload["sites"] as Array).reverse()
	panel.refresh(reversed_payload)
	_check_flag(
		"sort",
		_site_order_ids(panel) == [9, 40, 5, 20, 3, 7, 12, 30],
		"sort.default_reversed_input"
	)
	panel.refresh(sort_payload)
	_check_flag(
		"sort",
		panel.select_sort("name") and panel.sort_mode() == "name"
			and panel.sort_text() == "Sort: Name"
			and _site_order_ids(panel) == [3, 5, 20, 7, 12, 9, 40, 30],
		"sort.name_localized_tiebreak"
	)
	panel.refresh(reversed_payload)
	_check_flag(
		"sort",
		panel.sort_mode() == "name"
			and _site_order_ids(panel) == [3, 5, 20, 7, 12, 9, 40, 30],
		"sort.name_input_order_independent"
	)
	panel.refresh(sort_payload)
	_check_flag(
		"sort",
		panel.select_sort("output") and panel.sort_mode() == "output"
			and panel.sort_text() == "Sort: Output"
			and _site_order_ids(panel) == [3, 40, 7, 30, 5, 9, 12, 20],
		"sort.output_desc_missing_last"
	)
	_check_flag(
		"sort",
		panel.select_sort("condition") and panel.sort_mode() == "condition"
			and panel.sort_text() == "Sort: Condition"
			and _site_order_ids(panel) == [12, 40, 30, 7, 9, 3, 5, 20],
		"sort.condition_desc_missing_last"
	)
	panel.refresh(reversed_payload)
	_check_flag(
		"sort",
		panel.sort_mode() == "condition"
			and _site_order_ids(panel) == [12, 40, 30, 7, 9, 3, 5, 20],
		"sort.condition_input_order_independent"
	)
	panel.refresh(sort_payload)
	_check_flag(
		"sort",
		panel.select_sort("status") and panel.sort_mode() == "status"
			and panel.sort_text() == "Sort: Status"
			and _site_order_ids(panel) == [7, 9, 30, 12, 40, 3, 20, 5],
		"sort.status_rank_ties"
	)
	panel.refresh(reversed_payload)
	_check_flag(
		"sort",
		panel.sort_mode() == "status"
			and _site_order_ids(panel) == [7, 9, 30, 12, 40, 3, 20, 5],
		"sort.status_input_order_independent"
	)
	panel.refresh(sort_payload)
	_check_flag(
		"sort",
		not panel.select_sort("bogus")
			and not panel.select_sort("status")
			and panel.sort_mode() == "status",
		"sort.reject_unknown_and_same"
	)
	# Filter + sort combination: filter first, then sort, then 12-row cap.
	panel.select_sort("output")
	panel.set_filter("farm")
	_check_flag(
		"sort",
		int(panel.state().get("matched_sites", 0)) == 4
			and int(panel.state().get("shown_sites", 0)) == 4
			and _site_order_ids(panel) == [7, 5, 12, 20]
			and panel.sort_mode() == "output"
			and panel.sort_text() == "Sort: Output",
		"sort.filter_combo_output"
	)
	_check_flag(
		"sort",
		panel.select_sort("name")
			and _site_order_ids(panel) == [5, 20, 7, 12],
		"sort.filter_combo_name"
	)
	panel.clear_filter(true)
	_check_flag(
		"sort",
		panel.sort_mode() == "name"
			and _site_order_ids(panel) == [3, 5, 20, 7, 12, 9, 40, 30],
		"sort.clear_preserves_sort"
	)
	# Sort applies before the 12-row cap; the sorted 12 stay honest with overflow.
	panel.refresh(overflow_payload)
	panel.set_filter("bulk")
	panel.select_sort("name")
	var cap_sorted_state: Dictionary = panel.state()
	_check_flag(
		"sort",
		int(cap_sorted_state.get("matched_sites", 0)) == 13
			and int(cap_sorted_state.get("shown_sites", 0)) == 12
			and int(cap_sorted_state.get("filtered_overflow_sites", 0)) == 1
			and _site_order_ids(panel)
				== [200, 201, 210, 211, 212, 202, 203, 204, 205, 206, 207, 208],
		"sort.before_cap"
	)
	_check_flag(
		"sort",
		panel.sort_status_text() == "Sort order: Name · 12 shown"
			and panel.sort_text() == "Sort: Name",
		"sort.status_copy_after_cap"
	)
	# Reveal resets the session-only sort mode to Default.
	panel.clear_filter(false)
	panel.refresh(sort_payload)
	panel.select_sort("name")
	var sort_reveal_count: int = panel.announce_count()
	panel.reveal()
	_check_flag(
		"sort",
		panel.sort_mode() == "default"
			and panel.sort_text() == "Sort: Default"
			and _site_order_ids(panel) == [30, 12, 7, 3, 20, 5, 40, 9]
			and panel.last_reveal_instant()
			and panel.announce_count() == sort_reveal_count,
		"sort.reveal_resets_default"
	)
	# Focus ring, wrap cycling, click, Up -> Search, Down -> first row.
	_check_flag(
		"sort",
		panel.focus_sort_available() and panel.focus_sort() and panel.has_sort_focus()
			and panel.has_filter_focus() and panel.has_control_focus()
			and panel.focused_index() == -1,
		"sort.focusable"
	)
	_check_flag(
		"sort",
		panel.handle_pad("ui_left") and panel.sort_mode() == "status"
			and panel.has_sort_focus()
			and panel.handle_pad("ui_right") and panel.sort_mode() == "default"
			and panel.has_sort_focus(),
		"sort.cycle_wrap_left_right"
	)
	var sort_live_before: int = panel.announce_count()
	_check_flag(
		"sort",
		panel.handle_pad("ui_accept") and panel.sort_mode() == "name"
			and panel.handle_accept() and panel.sort_mode() == "output"
			and panel.announce_count() == sort_live_before + 2
			and panel.last_announcement().contains("Output")
			and panel.last_announcement().contains("8")
			and panel.live_region().accessibility_live == 1,
		"sort.accept_cycles_live"
	)
	var click_live_before: int = panel.announce_count()
	sort_button.pressed.emit()
	_check_flag(
		"sort",
		panel.sort_mode() == "condition" and panel.has_sort_focus()
			and panel.announce_count() == click_live_before + 1
			and panel.sort_text() == "Sort: Condition",
		"sort.click_cycles_focus"
	)
	_check_flag(
		"sort",
		panel.focus_clear() and panel.handle_pad("ui_right")
			and panel.has_sort_focus()
			and panel.handle_pad("ui_up") and panel.has_search_focus(),
		"sort.clear_right_and_up_search"
	)
	panel.focus_sort()
	_check_flag(
		"sort",
		panel.handle_pad("ui_down") and panel.has_row_focus()
			and panel.focused_index() == 0,
		"sort.down_first_row"
	)
	_check_flag(
		"sort",
		panel.focus_sort()
			and not panel.sort_button().focus_neighbor_top.is_empty()
			and not panel.sort_button().focus_neighbor_bottom.is_empty()
			and panel.clear_button().focus_neighbor_right
				== panel.sort_button().get_path(),
		"sort.focus_neighbors"
	)
	var sort_a11y: Dictionary = panel.a11y_snapshot()
	_check_flag(
		"sort",
		str(sort_a11y.get("sort", {}).get("name", "")) == "Sort industry sites"
			and str(sort_a11y.get("sort", {}).get("description", "")).contains("Condition")
			and not str(sort_a11y.get("sort_status", "")).is_empty(),
		"sort.a11y_snapshot"
	)
	# Hidden/empty states refuse sorting without changing the mode.
	panel.refresh(_open_empty_payload())
	var hidden_mode: String = panel.sort_mode()
	_check_flag(
		"sort",
		panel.filter_visible() == false
			and panel.focus_sort_available() == false
			and panel.sort_text() == ""
			and panel.sort_status_text() == ""
			and not panel.cycle_sort(1)
			and not panel.select_sort("default")
			and panel.sort_mode() == hidden_mode,
		"sort.hidden_refuses"
	)
	_check_flag(
		"sort",
		str(sort_payload) == sort_payload_before
			and JSON.stringify(overflow_payload) == overflow_before,
		"readonly.sort_payloads"
	)
	panel.clear_filter(false)
	panel.refresh(baseline_payload)
	panel.select_sort("default")

	# --- focus ring, pad crossings, detail preservation/fallback --------
	panel.refresh(baseline_payload)
	_check_flag("focus", panel.focus_search() and panel.has_search_focus(), "focus.search")
	_check_flag("focus", panel.has_control_focus() and panel.focused_index() == -1, "focus.search_control")
	_check_flag("focus", panel.focus_clear() and panel.has_clear_focus() and panel.has_filter_focus(), "focus.clear")
	_check_flag("focus", panel.focus_first() and panel.focused_index() == 0, "focus.first_row")
	_check_flag(
		"focus",
		panel.handle_pad("ui_up") and panel.has_search_focus() and panel.focused_index() == -1,
		"focus.up_first_row_to_search"
	)
	_check_flag(
		"focus",
		panel.handle_pad("ui_down") and panel.has_row_focus() and panel.focused_index() == 0,
		"focus.down_search_to_first_row"
	)
	_check_flag(
		"focus",
		panel.focus_clear() and panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"focus.down_clear_to_first_row"
	)
	_check_flag(
		"focus",
		panel.focus_clear() and panel.handle_pad("ui_up") and panel.has_search_focus(),
		"focus.up_clear_to_search"
	)
	_check_flag(
		"focus",
		panel.focus_search() and panel.handle_pad("ui_right") and panel.has_clear_focus()
			and panel.handle_pad("ui_left") and panel.has_search_focus(),
		"focus.search_clear_horizontal"
	)
	_check_flag(
		"focus",
		panel.focus_search() and panel.handle_pad("ui_accept")
			and panel.has_row_focus() and panel.focused_index() == 0,
		"focus.search_accept_to_row"
	)
	_check_flag(
		"focus",
		panel.focus_last() and panel.focused_index() == 6
			and panel.handle_pad("ui_down") and panel.has_search_focus(),
		"focus.last_row_down_to_search"
	)
	_check_flag(
		"focus",
		panel.focus_search() and panel.handle_pad("ui_up")
			and panel.focused_index() == 6,
		"focus.search_up_to_last_row"
	)
	_check_flag("focus", panel.focus_neighbors_ok(), "focus.row_neighbors")
	_check_flag(
		"focus",
		not panel.search_edit().focus_neighbor_top.is_empty()
			and not panel.search_edit().focus_neighbor_bottom.is_empty()
			and not panel.clear_button().focus_neighbor_top.is_empty()
			and not panel.clear_button().focus_neighbor_bottom.is_empty()
			and panel.search_edit().focus_neighbor_right == panel.clear_button().get_path(),
		"focus.filter_neighbors"
	)
	_check_flag("focus", not panel.handle_pad("ui_cancel"), "focus.cancel_passthrough")

	# Expanded detail follows the same site and falls back cleanly.
	_check_flag("focus", panel.toggle_site(1) and panel.site_expanded(1), "detail.expand")
	panel.set_filter("hunting")
	_check_flag(
		"focus",
		int(panel.state().get("shown_sites", 0)) == 1
			and panel.site_row_text(0).contains("Hunting Lodge")
			and panel.site_expanded(0)
			and panel.site_detail_text(0).contains("Output")
			and panel.site_detail_text(0).contains("Under construction"),
		"detail.preserved_under_filter"
	)
	panel.set_filter("hunt")
	_check_flag("focus", panel.site_expanded(0), "detail.preserved_same_match")
	panel.clear_filter(true)
	_check_flag(
		"focus",
		int(panel.state().get("shown_sites", 0)) == 3
			and panel.site_expanded(1) and not panel.site_expanded(0)
			and panel.site_detail_text(1).contains("Output"),
		"detail.restored_index"
	)
	panel.set_filter("farm")
	_check_flag(
		"focus",
		int(panel.state().get("shown_sites", 0)) == 1
			and panel.site_row_text(0).contains("Valley Farm")
			and not panel.site_expanded(0)
			and panel.site_detail_text(0) == "",
		"detail.unmatched_collapsed"
	)
	panel.clear_filter(true)
	_check_flag("focus", not panel.site_expanded(1), "detail.dropped_coherent")
	# Focused hidden site row falls back to Search; focused stock row stays.
	panel.toggle_site(1)
	var site_row := panel.rows()[5] as Button
	site_row.grab_focus()
	_check_flag("focus", panel.has_row_focus() and panel.focused_index() == 5, "focus.site_row_before")
	panel.set_filter("farm")
	_check_flag(
		"focus",
		panel.has_search_focus() and not panel.has_row_focus() and panel.focused_index() == -1,
		"focus.hidden_row_fallback_search"
	)
	panel.clear_filter(true)
	panel.focus_first()
	_check_flag(
		"focus",
		panel.focused_index() == 0 and panel.handle_pad("ui_accept") and panel.stock_expanded("wood"),
		"detail.stock_accept"
	)
	panel.toggle_stock("wood")
	_check_flag("focus", panel.focus_first() and panel.handle_pad("ui_right") == false, "focus.rows_ignore_horizontal")
	panel.set_filter("farm")
	_check_flag("focus", panel.focused_index() == 0 and panel.has_row_focus(), "focus.stock_survives_filter")
	panel.clear_filter(true)
	_check_flag(
		"focus",
		panel.focused_index() == 0 and not panel.clear_filter(false),
		"focus.clear_nofilter"
	)
	panel.set_filter("farm")
	_check_flag(
		"focus",
		panel.focus_clear() and panel.handle_pad("ui_accept")
			and not panel.filter_active() and panel.has_clear_focus()
			and int(panel.state().get("shown_sites", 0)) == 3,
		"focus.clear_accept_restores"
	)
	panel.reveal()
	_check_flag("focus", panel.last_reveal_instant(), "focus.reduced_instant")
	# Stable node count across filter edits/refreshes.
	for query in ["farm", "hunt", "zzz", "", "lumber", ""]:
		panel.set_filter(query)
	panel.refresh(baseline_payload)
	_check_flag("focus", panel.get_child_count() == children_before, "focus.no_new_nodes")
	_check_flag("focus", JSON.stringify(baseline_payload) == payload_before, "readonly.payload_unchanged")
	_check_flag(
		"focus",
		panel.search_edit().focus_mode == Control.FOCUS_ALL
			and panel.clear_button().focus_mode == Control.FOCUS_ALL
			and panel.search_edit().max_length > 0
			and not panel.search_edit().placeholder_text.is_empty(),
		"focus.search_clear_focusable"
	)

	# --- EN/DE and pseudo-localized copy --------------------------------
	panel.refresh(baseline_payload)
	_check_flag("i18n", panel.search_edit().placeholder_text == "Filter sites…", "i18n.en_placeholder")
	_check_flag("i18n", panel.clear_button().text == "Clear", "i18n.en_clear")
	_check_flag(
		"i18n",
		panel.sort_text() == "Sort: Default"
			and panel.sort_status_text() == "Sort order: Default · 3 shown"
			and panel.sort_a11y_name() == "Sort industry sites"
			and panel.sort_a11y_description().contains("Default"),
		"i18n.en_sort"
	)
	panel.set_filter("zzz")
	_check_flag("i18n", panel.reason_text() == "No industry sites match this filter.", "i18n.en_nomatch")
	panel.clear_filter(true)
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(baseline_payload)
	_check_flag("i18n", panel.search_edit().placeholder_text == "Standorte filtern…", "i18n.de_placeholder")
	_check_flag("i18n", panel.clear_button().text == "Leeren", "i18n.de_clear")
	_check_flag("i18n", panel.title_text() == "Ressourcen & Produktion", "i18n.de_title")
	_check_flag(
		"i18n",
		panel.sort_text() == "Sortierung: Standard"
			and panel.sort_status_text() == "Sortierung: Standard · 3 angezeigt"
			and panel.sort_a11y_name() == "Industriestandorte sortieren"
			and panel.sort_a11y_description().contains("Standortsortierung")
			and panel.sort_a11y_description().length() <= A11Y_DESC_LIMIT,
		"i18n.de_sort"
	)
	panel.select_sort("name")
	_check_flag(
		"i18n",
		panel.sort_text() == "Sortierung: Name"
			and panel.site_row_text(0).contains("Hunting Lodge")
			and panel.last_announcement()
				== "Standortsortierung: Name, 3 gelistete Standorte angezeigt."
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT,
		"i18n.de_sort_name_order_live"
	)
	panel.select_sort("default")
	panel.set_filter("  BAUERNHOF  ")
	_check_flag(
		"i18n",
		int(panel.state().get("shown_sites", 0)) == 1
			and panel.site_row_text(0).contains("Valley Farm")
			and panel.site_row_text(0).contains("Bauernhof")
			and panel.filter_status_text() == "1 von 1 passenden gelisteten Standorten angezeigt",
		"i18n.de_localized_kind"
	)
	_check_flag("i18n", not panel.site_row_text(0).contains("!base.ui."), "i18n.de_no_missing_kind")
	panel.set_filter("gestaut")
	_check_flag("i18n", int(panel.state().get("shown_sites", 0)) == 1 and panel.site_row_text(0).contains("Hunting Lodge"), "i18n.de_status")
	var de_desc := str(panel.a11y_snapshot().get("rows", {}).get("site:0", {}).get("description", ""))
	_check_flag("i18n", de_desc.contains("Im Bau"), "i18n.de_reason")
	panel.set_filter("holzfäller")
	_check_flag("i18n", int(panel.state().get("shown_sites", 0)) == 1 and panel.site_row_text(0).contains("Lumber Camp"), "i18n.de_kind_lumber")
	panel.set_filter("xyzzy")
	_check_flag("i18n", panel.reason_text() == "Keine Industriestandorte entsprechen diesem Filter.", "i18n.de_nomatch")
	_check_flag("i18n", panel.last_announcement() == "Standortfilter: keine passenden gelisteten Standorte.", "i18n.de_live_nomatch")
	_check_flag("i18n", not panel.search_a11y_name().contains("!base.ui."), "i18n.de_a11y_key")
	panel.clear_filter(true)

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
	panel.refresh(baseline_payload)
	var snapshot: Dictionary = panel.a11y_snapshot()
	_check_flag("i18n", str(snapshot.get("search", {}).get("name", "")).length() <= A11Y_NAME_LIMIT, "i18n.pseudo_search_name")
	_check_flag("i18n", str(snapshot.get("search", {}).get("description", "")).length() <= A11Y_DESC_LIMIT, "i18n.pseudo_search_desc")
	_check_flag("i18n", str(snapshot.get("clear", {}).get("name", "")).length() <= A11Y_NAME_LIMIT, "i18n.pseudo_clear_name")
	_check_flag("i18n", str(snapshot.get("clear", {}).get("description", "")).length() <= A11Y_DESC_LIMIT, "i18n.pseudo_clear_desc")
	_check_flag("i18n", str(snapshot.get("title", "")).length() <= A11Y_NAME_LIMIT, "i18n.pseudo_title")
	_check_flag(
		"i18n",
		str(snapshot.get("sort", {}).get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(snapshot.get("sort", {}).get("description", "")).length() <= A11Y_DESC_LIMIT
			and not str(snapshot.get("sort", {}).get("name", "")).contains("!base.ui.")
			and not str(snapshot.get("sort", {}).get("description", "")).contains("!base.ui.")
			and str(snapshot.get("sort_status", "")).length() <= A11Y_NAME_LIMIT
			and panel.sort_status_text().length() <= A11Y_DESC_LIMIT
			and panel.sort_text().length() > 0
			and not panel.sort_text().contains("!base.ui."),
		"i18n.pseudo_sort_bounds"
	)
	_check_flag("i18n", int(snapshot.get("live_level", 0)) == 1, "i18n.pseudo_live")
	var rows_snapshot: Dictionary = snapshot.get("rows", {})
	for key in rows_snapshot.keys():
		var entry: Dictionary = rows_snapshot[key]
		_check_flag("i18n", str(entry.get("name", "")).length() <= A11Y_NAME_LIMIT, "i18n.pseudo_row_name_%s" % key)
		_check_flag("i18n", str(entry.get("description", "")).length() <= A11Y_DESC_LIMIT, "i18n.pseudo_row_desc_%s" % key)
		_check_flag("i18n", not str(entry.get("name", "")).contains("!base.ui."), "i18n.pseudo_row_key_%s" % key)
	panel.set_filter("Fárm")
	_check_flag(
		"i18n",
		int(panel.state().get("shown_sites", 0)) == 1
			and panel.site_row_text(0).contains("Valley Farm")
			and panel.filter_status_text().length() <= A11Y_NAME_LIMIT
			and panel.filter_status_text().length() > 0,
		"i18n.pseudo_localized_match"
	)
	_check_flag("i18n", panel.last_announcement().length() <= A11Y_DESC_LIMIT, "i18n.pseudo_live_bound")
	panel.set_filter("zzz")
	_check_flag(
		"i18n",
		panel.reason_text().length() <= A11Y_DESC_LIMIT
			and panel.reason_text().length() > 0
			and not panel.reason_text().contains("!base.ui."),
		"i18n.pseudo_nomatch_bound"
	)
	_check_flag("i18n", panel.last_announcement().length() <= A11Y_DESC_LIMIT, "i18n.pseudo_nomatch_live_bound")
	_check_flag("i18n", not panel.search_edit().placeholder_text.contains("!base.ui."), "i18n.pseudo_placeholder")
	_check_flag("i18n", not panel.clear_button().text.contains("!base.ui."), "i18n.pseudo_clear_text")
	panel.clear_filter(true)
	var pseudo_sort_before: int = panel.announce_count()
	panel.focus_sort()
	panel.handle_pad("ui_right")
	_check_flag(
		"i18n",
		panel.sort_mode() == "name"
			and panel.announce_count() == pseudo_sort_before + 1
			and panel.last_announcement().length() <= A11Y_DESC_LIMIT
			and not panel.last_announcement().contains("!base.ui."),
		"i18n.pseudo_sort_live_bound"
	)
	panel.select_sort("default")
	i18n.set_override_table({})
	panel.configure(i18n)
	panel.refresh(baseline_payload)

	# --- World wiring: keyboard, pad, photo, read-only ------------------
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var panel_node = _world.production_panel
	if not _check_flag("keys", panel_node != null, "world.panel"):
		_report()
		return
	var world_before := _checksums(_world.core)
	_check_flag("keys", _world._toggle_dashboard() and _world.dashboard_visible, "world.open")
	panel_node.refresh(baseline_payload)
	_check_flag("keys", panel_node.filter_visible(), "world.filter_visible")

	# Typed search text stays in the field and never leaks to world hotkeys.
	var search: LineEdit = panel_node.search_edit()
	_check_flag("keys", panel_node.focus_search() and search.has_focus(), "keys.search_focus")
	var selected_before: int = _world.selected_id
	var paused_before: bool = _world.time_paused
	search.text = "  farm  "
	search.text_changed.emit(search.text)
	_check_flag("keys", search.text == "  farm  " and panel_node.has_search_focus(), "keys.typed_in_field")
	_check_flag(
		"keys",
		panel_node.filter_query() == "farm"
			and int(panel_node.state().get("shown_sites", 0)) == 1
			and panel_node.site_row_text(0).contains("Valley Farm"),
		"keys.typed_filters_live"
	)
	_world._unhandled_input(_key_event(KEY_V))
	_world._unhandled_input(_key_event(KEY_P))
	_world._unhandled_input(_key_event(KEY_X))
	_check_flag(
		"keys",
		not _world.photo_mode.is_active()
			and _world.selected_id == selected_before
			and _world.time_paused == paused_before
			and _checksums(_world.core) == world_before,
		"keys.no_world_hotkey_leak"
	)
	_check_flag("keys", panel_node.has_search_focus(), "keys.focus_stays_in_search")
	# Enter in the search moves into the first row; Up from first row returns.
	_world._unhandled_input(_key_event(KEY_ENTER))
	_check_flag("keys", panel_node.has_row_focus() and panel_node.focused_index() == 0, "keys.enter_to_row")
	_world._unhandled_input(_key_event(KEY_DOWN))
	_check_flag("keys", panel_node.focused_index() == 1, "keys.row_down")
	_world._unhandled_input(_key_event(KEY_UP))
	_check_flag("keys", panel_node.focused_index() == 0, "keys.row_up")
	_world._unhandled_input(_key_event(KEY_UP))
	_check_flag("keys", panel_node.has_search_focus(), "keys.up_first_row_to_search")
	_world._unhandled_input(_key_event(KEY_DOWN))
	_check_flag("keys", panel_node.focused_index() == 0, "keys.down_search_to_row")
	# Enter activates existing expand behavior on stock and site rows.
	_world._unhandled_input(_key_event(KEY_ENTER))
	_check_flag("keys", panel_node.stock_expanded("wood"), "keys.enter_expand_stock")
	_world._unhandled_input(_key_event(KEY_ENTER))
	_check_flag("keys", not panel_node.stock_expanded("wood"), "keys.enter_collapse_stock")
	panel_node.clear_filter(true)
	var hunt_row := panel_node.rows()[5] as Button
	hunt_row.grab_focus()
	_world._unhandled_input(_key_event(KEY_ENTER))
	_check_flag("keys", panel_node.site_expanded(1), "keys.enter_expand_site")
	_world._unhandled_input(_key_event(KEY_ENTER))
	_check_flag("keys", not panel_node.site_expanded(1), "keys.enter_collapse_site")
	# Clear button activation via keyboard.
	panel_node.set_filter("farm")
	panel_node.focus_clear()
	_world._unhandled_input(_key_event(KEY_ENTER))
	_check_flag(
		"keys",
		not panel_node.filter_active()
			and int(panel_node.state().get("shown_sites", 0)) == 3
			and panel_node.has_clear_focus(),
		"keys.enter_clear"
	)
	# Site sort keyboard: Clear Right reaches sort; Left/Right/Enter/Space/A
	# cycle with wrap; Up returns to Search and Down enters the first row.
	panel_node.refresh(baseline_payload)
	panel_node.select_sort("default")
	panel_node.focus_clear()
	_world._unhandled_input(_key_event(KEY_RIGHT))
	_check_flag(
		"keys",
		panel_node.has_sort_focus() and panel_node.has_filter_focus()
			and panel_node.sort_mode() == "default",
		"keys.clear_right_sort"
	)
	_world._unhandled_input(_key_event(KEY_RIGHT))
	_check_flag("keys", panel_node.sort_mode() == "name", "keys.sort_right_cycle")
	_world._unhandled_input(_key_event(KEY_LEFT))
	_check_flag("keys", panel_node.sort_mode() == "default", "keys.sort_left_cycle")
	_world._unhandled_input(_key_event(KEY_ENTER))
	_check_flag("keys", panel_node.sort_mode() == "name", "keys.sort_enter_cycle")
	_world._unhandled_input(_key_event(KEY_SPACE))
	_check_flag("keys", panel_node.sort_mode() == "output", "keys.sort_space_cycle")
	_world._unhandled_input(_key_event(KEY_A))
	_check_flag("keys", panel_node.sort_mode() == "condition", "keys.sort_a_cycle")
	_world._unhandled_input(_key_event(KEY_UP))
	_check_flag("keys", panel_node.has_search_focus(), "keys.sort_up_search")
	_world._unhandled_input(_key_event(KEY_DOWN))
	_check_flag(
		"keys",
		panel_node.has_row_focus() and panel_node.focused_index() == 0,
		"keys.search_down_sort_row"
	)
	panel_node.focus_sort()
	_world._unhandled_input(_key_event(KEY_DOWN))
	_check_flag(
		"keys",
		panel_node.has_row_focus() and panel_node.focused_index() == 0,
		"keys.sort_down_first_row"
	)
	_check_flag(
		"keys",
		not _world.photo_mode.is_active()
			and _world.selected_id == selected_before
			and _world.time_paused == paused_before
			and _checksums(_world.core) == world_before,
		"keys.sort_no_world_hotkey_leak"
	)
	panel_node.select_sort("default")
	# Search focus swallows Esc into the existing dashboard close.
	panel_node.focus_search()
	_world._unhandled_input(_key_event(KEY_ESCAPE))
	_check_flag("keys", not _world.dashboard_visible, "keys.esc_closes_dashboard")
	_check_flag("readonly", _checksums(_world.core) == world_before, "readonly.world_keys")

	# Pad integration across demand/search/rows/zone_mix and clear.
	_world._toggle_dashboard()
	panel_node.refresh(baseline_payload)
	panel_node.focus_search()
	_check_flag("pad", _world._dispatch_gamepad("ui_down") and panel_node.focused_index() == 0, "pad.search_down_row")
	panel_node.focus_search()
	_check_flag("pad", _world._dispatch_gamepad("ui_up") and _world.demand_panel.has_row_focus(), "pad.search_up_demand")
	_world.demand_panel.focus_last()
	_check_flag("pad", _world._dispatch_gamepad("ui_down") and panel_node.focused_index() == 0, "pad.demand_down_row")
	_world._dispatch_gamepad("ui_up")
	_check_flag("pad", panel_node.has_search_focus(), "pad.row_up_search")
	_world._dispatch_gamepad("ui_right")
	_check_flag("pad", panel_node.has_clear_focus(), "pad.search_right_clear")
	_world._dispatch_gamepad("ui_left")
	_check_flag("pad", panel_node.has_search_focus(), "pad.clear_left_search")
	panel_node.focus_clear()
	_world._dispatch_gamepad("ui_right")
	_check_flag("pad", panel_node.has_sort_focus(), "pad.clear_right_sort")
	_world._dispatch_gamepad("ui_right")
	_check_flag(
		"pad",
		panel_node.sort_mode() == "name" and panel_node.has_sort_focus(),
		"pad.sort_right_cycle"
	)
	_world._dispatch_gamepad("ui_left")
	_check_flag(
		"pad",
		panel_node.sort_mode() == "default" and panel_node.has_sort_focus(),
		"pad.sort_left_cycle"
	)
	_world._dispatch_gamepad("ui_accept")
	_check_flag("pad", panel_node.sort_mode() == "name", "pad.sort_accept_cycle")
	_world._dispatch_gamepad("ui_up")
	_check_flag("pad", panel_node.has_search_focus(), "pad.sort_up_search")
	panel_node.focus_sort()
	_world._dispatch_gamepad("ui_down")
	_check_flag(
		"pad",
		panel_node.has_row_focus() and panel_node.focused_index() == 0,
		"pad.sort_down_row"
	)
	panel_node.select_sort("default")
	panel_node.focus_search()
	_world._dispatch_gamepad("ui_accept")
	_check_flag("pad", panel_node.has_row_focus() and panel_node.focused_index() == 0, "pad.search_accept_row")
	panel_node.set_filter("farm")
	panel_node.focus_clear()
	_world._dispatch_gamepad("ui_accept")
	_check_flag(
		"pad",
		not panel_node.filter_active()
			and int(panel_node.state().get("shown_sites", 0)) == 3
			and panel_node.has_clear_focus(),
		"pad.clear_accept"
	)
	panel_node.focus_search()
	_world._dispatch_gamepad("ui_right")
	_check_flag("pad", panel_node.has_clear_focus(), "pad.search_right_clear_again")
	panel_node.focus_search()
	_world._dispatch_gamepad("ui_left")
	_check_flag("pad", panel_node.has_clear_focus(), "pad.search_left_clear")
	_check_flag("pad", panel_node.focus_last() and panel_node.focused_index() == 6, "pad.focus_last")
	_check_flag(
		"pad",
		_world._dispatch_gamepad("ui_down") and _world.zone_mix_panel != null
			and _world.zone_mix_panel.has_row_focus(),
		"pad.last_down_next_section"
	)
	if _world.zone_mix_panel != null:
		_world._dispatch_gamepad("ui_up")
		_check_flag("pad", panel_node.has_row_focus() and panel_node.focused_index() == 6, "pad.next_up_last_row")
	panel_node.focus_search()
	_world._dispatch_gamepad("ui_cancel")
	_check_flag("pad", not _world.dashboard_visible, "pad.cancel_closes")
	_check_flag("readonly", _checksums(_world.core) == world_before, "readonly.world_pad")

	# Photo mode hides and restores the populated filter state read-only.
	_world._toggle_dashboard()
	panel_node.refresh(baseline_payload)
	panel_node.set_filter("farm")
	_check_flag("readonly", _world._enter_photo_mode() and not panel_node.is_visible_in_tree(), "readonly.photo_hidden")
	_check_flag(
		"readonly",
		_world._exit_photo_mode() and panel_node.is_visible_in_tree()
			and panel_node.filter_query() == "farm"
			and int(panel_node.state().get("shown_sites", 0)) == 1,
		"readonly.photo_restored"
	)
	panel_node.clear_filter(true)
	_world._toggle_dashboard()
	_check_flag("readonly", _checksums(_world.core) == world_before, "readonly.world_photo")
	_check_flag("readonly", JSON.stringify(baseline_payload) == payload_before, "readonly.baseline_payload")

	_report()


func _report() -> void:
	var ok := _failures.is_empty()
	for flag in _flag_ok.keys():
		if not bool(_flag_ok[flag]):
			ok = false
	if ok:
		print(
			"PRODUCTION_FILTER status=ok checks=%d match=1 sites=1 empty=1 nomatch=1 clear=1 overflow=1 focus=1 sort=1 keys=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("PRODUCTION_FILTER_FAIL %s" % failure)
	var flags := {}
	for flag in _flag_ok.keys():
		flags[flag] = 1 if bool(_flag_ok[flag]) else 0
	print(
		"PRODUCTION_FILTER status=failed checks=%d match=%d sites=%d empty=%d nomatch=%d clear=%d overflow=%d focus=%d sort=%d keys=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks, flags["match"], flags["sites"], flags["empty"],
			flags["nomatch"], flags["clear"], flags["overflow"],
			flags["focus"], flags["sort"], flags["keys"], flags["pad"],
			flags["i18n"], flags["readonly"],
		]
	)
	get_tree().quit(1)
