extends Control

## Headless contract for the F1 District budgets readout and its read-only
## bridge payload. Exercises the real `TownsmithCore` ledger, construction,
## population, policy, settlement, zone, utility, and service stores through
## `district_budget_state(seed)`, then drives the panel through EN/DE, empty,
## closed, unavailable, pad, and read-only paths. No display is required.
##
## Marker (printed once):
##   DISTRICT_BUDGET status=ok checks=<n> rows=1 reconcile=1 funding=1 empty=1 readonly=1 pad=1 i18n=1

const WorldI18n = preload("res://world_i18n.gd")
const DistrictBudgetPanel = preload("res://district_budget_panel.gd")

const SEED := 2026
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const ADVANCE_STEP := 60.0
const MAX_COMPLETE_CALLS := 400
const I18N_KEYS := [
	"base.ui.district_budget.title",
	"base.ui.district_budget.scope",
	"base.ui.district_budget.scope_closed",
	"base.ui.district_budget.scope_unavailable",
	"base.ui.district_budget.empty",
	"base.ui.district_budget.unavailable_code",
	"base.ui.district_budget.reason_treasury_closed",
	"base.ui.district_budget.overflow",
	"base.ui.district_budget.row",
	"base.ui.district_budget.kind.district",
	"base.ui.district_budget.kind.settlement",
	"base.ui.district_budget.kind.outside",
	"base.ui.district_budget.outside",
	"base.ui.district_budget.detail.mix",
	"base.ui.district_budget.detail.people",
	"base.ui.district_budget.detail.resident_tax",
	"base.ui.district_budget.detail.business_tax",
	"base.ui.district_budget.detail.settlement_tax",
	"base.ui.district_budget.detail.wages",
	"base.ui.district_budget.detail.building_upkeep",
	"base.ui.district_budget.detail.utility_upkeep",
	"base.ui.district_budget.detail.civic_upkeep",
	"base.ui.district_budget.detail.construction",
	"base.ui.district_budget.detail.net",
	"base.ui.district_budget.hint_expand",
	"base.ui.district_budget.hint_collapse",
	"base.ui.district_budget.a11y.title",
	"base.ui.district_budget.a11y.scope",
	"base.ui.district_budget.a11y.scope_closed",
	"base.ui.district_budget.a11y.scope_unavailable",
	"base.ui.district_budget.a11y.empty",
	"base.ui.district_budget.a11y.row",
	"base.ui.district_budget.a11y.hint",
	"base.ui.district_budget.a11y.expanded",
	"base.ui.district_budget.a11y.collapsed",
]

var _checks := 0
var _failures: PackedStringArray = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var rows_ok := true
	var reconcile_ok := true
	var funding_ok := true
	var empty_ok := true
	var readonly_ok := true
	var pad_ok := true
	var locale_ok := true

	var i18n = WorldI18n.new("en")
	var panel = DistrictBudgetPanel.new()
	panel.name = "DistrictBudgetPanel"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame

	# 1. Empty world payload + neutral no-district world save bytes.
	var base := OS.get_user_data_dir().path_join("district_budget_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var empty_core = TownsmithCore.new()
	var empty_payload: Dictionary = empty_core.district_budget_state(SEED)
	empty_ok = _check(bool(empty_payload.get("ok", false)), "empty_payload.ok") and empty_ok
	empty_ok = _check(not bool(empty_payload.get("open", true)), "empty_payload.closed") and empty_ok
	empty_ok = _check(int(empty_payload.get("row_count", -1)) == 0, "empty_payload.row_count") and empty_ok
	var empty_state: Dictionary = panel.refresh(empty_payload)
	empty_ok = _check(bool(empty_state.get("empty", false)), "empty.state") and empty_ok
	empty_ok = _check(panel.empty_visible(), "empty.visible") and empty_ok
	empty_ok = _check(panel.empty_text().contains("No named districts or settlements yet"), "empty.text") and empty_ok
	empty_ok = _check(panel.row_count() == 0, "empty.rows") and empty_ok
	empty_ok = _check(panel.scope_text().contains("Treasury closed"), "empty.scope") and empty_ok
	empty_ok = _check(not panel.title_text().contains("!base.ui."), "empty.no_missing_key") and empty_ok
	empty_ok = _check(panel.row_a11y_name(0) == "", "empty.no_a11y") and empty_ok

	# Unavailable payload stays explicit.
	var unavailable_state: Dictionary = panel.refresh({"ok": false, "error_code": "seed_mismatch"})
	empty_ok = _check(not bool(unavailable_state.get("available", true)), "unavailable.state") and empty_ok
	empty_ok = _check(not panel.empty_visible(), "unavailable.no_empty") and empty_ok
	empty_ok = _check(panel.scope_text().contains("District budgets unavailable"), "unavailable.scope") and empty_ok
	empty_ok = _check(panel.reason_text().contains("seed_mismatch"), "unavailable.reason") and empty_ok
	empty_ok = _check(panel.row_count() == 0, "unavailable.rows") and empty_ok

	# Neutral/no-district world with one placement: query leaves save bytes and
	# every store checksum unchanged and reports one explicit outside row.
	var neutral_core = TownsmithCore.new()
	_check(bool(neutral_core.economy_borrow(SEED, 100000.0).get("ok", false)), "neutral.borrow")
	var neutral_path := _starter_path(neutral_core, "base:cottage", "neutral.blueprint")
	var neutral_id := _place(neutral_core, neutral_path, 400.0, 125.0)
	if not _check(neutral_id >= 0, "neutral.place"):
		return _report(rows_ok, reconcile_ok, funding_ok, empty_ok, readonly_ok, pad_ok, locale_ok)
	var neutral_save_path := base.path_join("neutral.json")
	var neutral_before_placement := str(neutral_core.world_placement_checksum())
	var neutral_before_construction := str(neutral_core.construction_checksum())
	var neutral_before_population := str(neutral_core.population_checksum())
	var neutral_before_economy := str(neutral_core.economy_checksum())
	var neutral_save_before: Dictionary = neutral_core.world_save(neutral_save_path)
	var neutral_text_before := FileAccess.get_file_as_string(neutral_save_path)
	var neutral_payload: Dictionary = neutral_core.district_budget_state(SEED)
	var neutral_payload_again: Dictionary = neutral_core.district_budget_state(SEED)
	var neutral_save_after: Dictionary = neutral_core.world_save(neutral_save_path)
	var neutral_text_after := FileAccess.get_file_as_string(neutral_save_path)
	readonly_ok = _check(bool(neutral_save_before.get("ok", false)), "readonly.neutral_save_before") and readonly_ok
	readonly_ok = _check(bool(neutral_save_after.get("ok", false)), "readonly.neutral_save_after") and readonly_ok
	readonly_ok = _check(neutral_text_before == neutral_text_after, "readonly.neutral_bytes") and readonly_ok
	readonly_ok = _check(not neutral_text_before.contains("\"policies\""), "readonly.neutral_no_policies") and readonly_ok
	readonly_ok = _check(not neutral_text_before.contains("\"settlements\""), "readonly.neutral_no_settlements") and readonly_ok
	readonly_ok = _check(str(neutral_payload) == str(neutral_payload_again), "readonly.neutral_deterministic") and readonly_ok
	readonly_ok = _check(
		str(neutral_core.world_placement_checksum()) == neutral_before_placement
			and str(neutral_core.construction_checksum()) == neutral_before_construction
			and str(neutral_core.population_checksum()) == neutral_before_population
			and str(neutral_core.economy_checksum()) == neutral_before_economy,
		"readonly.neutral_checksums"
	) and readonly_ok
	var neutral_rows: Array = neutral_payload.get("rows", [])
	rows_ok = _check(bool(neutral_payload.get("ok", false)), "neutral.ok") and rows_ok
	rows_ok = _check(neutral_rows.size() == 1, "neutral.row_count") and rows_ok
	if neutral_rows.size() == 1:
		rows_ok = _check(str(neutral_rows[0].get("kind", "")) == "outside", "neutral.outside_kind") and rows_ok
		rows_ok = _check(int(neutral_rows[0].get("placement_count", -1)) == 1, "neutral.outside_placement") and rows_ok
	reconcile_ok = _check(bool(neutral_payload.get("reconciles", false)), "neutral.reconciles") and reconcile_ok

	# 2. Real fixture: home in Alpha district, workshop in Beta settlement,
	# one outside home; utility + school on the workshop; settlement tax.
	var core = TownsmithCore.new()
	var funded: Dictionary = core.economy_borrow(SEED, 250000.0)
	_check(bool(funded.get("ok", false)), "fixture.borrow")
	var cottage_path := _starter_path(core, "base:cottage", "fixture.cottage_path")
	var workshop_path := _starter_path(core, "base:workshop", "fixture.workshop_path")
	if not _check(not cottage_path.is_empty() and not workshop_path.is_empty(), "fixture.blueprints"):
		return _report(rows_ok, reconcile_ok, funding_ok, empty_ok, readonly_ok, pad_ok, locale_ok)
	var home_id := _place(core, cottage_path, 169.0, 125.0)
	var workshop_id := _place(core, workshop_path, 100.0, 125.0)
	var outside_id := _place(core, cottage_path, 400.0, 125.0)
	if not _check(home_id >= 0 and workshop_id >= 0 and outside_id >= 0, "fixture.place"):
		return _report(rows_ok, reconcile_ok, funding_ok, empty_ok, readonly_ok, pad_ok, locale_ok)
	_check(core.construction_add_materials(1000000), "fixture.materials")
	core.construction_set_trades(SEED)
	if not _check(_advance_until_complete(core, [home_id, workshop_id, outside_id]), "fixture.complete"):
		return _report(rows_ok, reconcile_ok, funding_ok, empty_ok, readonly_ok, pad_ok, locale_ok)
	var utility_added: Dictionary = core.utility_add_site(SEED, workshop_id, "water")
	_check(bool(utility_added.get("ok", false)), "fixture.utility")
	var service_added: Dictionary = core.service_add_site(SEED, workshop_id, "school")
	_check(bool(service_added.get("ok", false)), "fixture.service")
	for _step in 30:
		var city: Dictionary = core.city_summary()
		if int(city.get("population", 0)) > 0 and int(city.get("employed", 0)) > 0:
			break
		core.population_tick(SEED, 120.0)
	var city_after: Dictionary = core.city_summary()
	if not _check(
		int(city_after.get("population", 0)) > 0
			and int(city_after.get("employed", 0)) > 0,
		"fixture.people"
	):
		return _report(rows_ok, reconcile_ok, funding_ok, empty_ok, readonly_ok, pad_ok, locale_ok)
	var home_center := _placement_center(core, home_id)
	var workshop_center := _placement_center(core, workshop_id)
	var policy_result: Dictionary = core.district_policy_create(
		SEED, "Alpha", home_center.x, home_center.y, 16.0, 1.5, 1.25, true, PackedStringArray()
	)
	_check(bool(policy_result.get("ok", false)), "fixture.policy")
	var policy: Dictionary = policy_result.get("policy", {})
	var policy_id := int(policy.get("id", 0)) if policy is Dictionary else 0
	var beta_result: Dictionary = core.settlement_found(
		SEED, "Beta", "player", int(round(workshop_center.x)), int(round(workshop_center.y)), 48
	)
	_check(bool(beta_result.get("ok", false)), "fixture.settlement")
	var beta_id := int(beta_result.get("settlement", {}).get("id", 0)) if beta_result.get("settlement", {}) is Dictionary else 0
	var player_registered: Dictionary = core.players_register("Mayor")
	var player_id := int(player_registered.get("player", {}).get("id", 0)) if player_registered.get("player", {}) is Dictionary else 0
	var claim_result: Dictionary = core.settlement_claim(beta_id, player_id, 0)
	_check(bool(claim_result.get("ok", false)), "fixture.claim")
	var tax_result: Dictionary = core.settlement_set_tax(beta_id, 10)
	_check(bool(tax_result.get("ok", false)), "fixture.tax")
	var tick_result: Dictionary = core.economy_tick(SEED, 86400.0)
	_check(bool(tick_result.get("ok", false)), "fixture.tick")

	# Zone cells attributed by centre: Alpha residential, Beta industrial,
	# outside residential.
	var home_cell := [int(floor(home_center.x / 4.0)), int(floor(home_center.y / 4.0))]
	var workshop_cell := [int(floor(workshop_center.x / 4.0)), int(floor(workshop_center.y / 4.0))]
	var outside_cell := [int(floor(400.0 / 4.0)), int(floor(125.0 / 4.0))]
	_check(bool(core.zone_paint(SEED, PackedInt32Array([home_cell[0], home_cell[1]]), "residential").get("ok", false)), "fixture.zone_alpha")
	_check(bool(core.zone_paint(SEED, PackedInt32Array([workshop_cell[0], workshop_cell[1]]), "industrial").get("ok", false)), "fixture.zone_beta")
	_check(bool(core.zone_paint(SEED, PackedInt32Array([outside_cell[0], outside_cell[1]]), "residential").get("ok", false)), "fixture.zone_outside")

	var fixture_save := base.path_join("fixture.json")
	_check(bool(core.world_save(fixture_save).get("ok", false)), "readonly.save_before")
	var fixture_before_text := FileAccess.get_file_as_string(fixture_save)
	var before_placement := str(core.world_placement_checksum())
	var before_construction := str(core.construction_checksum())
	var before_population := str(core.population_checksum())
	var before_economy := str(core.economy_checksum())
	var before_settlements := str(core.settlement_checksum())
	var before_policies := str(core.district_policies_state(SEED).get("checksum", ""))
	var before_zones := str(core.zone_state(SEED).get("checksum", ""))
	var before_utilities := str(core.utilities_checksum())
	var before_services := str(core.services_checksum())

	var payload: Dictionary = core.district_budget_state(SEED)
	var payload_again: Dictionary = core.district_budget_state(SEED)
	readonly_ok = _check(str(core.utilities_checksum()) == before_utilities, "readonly.utilities_pre_save") and readonly_ok
	readonly_ok = _check(str(core.services_checksum()) == before_services, "readonly.services_pre_save") and readonly_ok
	_check(bool(core.world_save(fixture_save).get("ok", false)), "readonly.save_after")
	var fixture_after_text := FileAccess.get_file_as_string(fixture_save)
	readonly_ok = _check(fixture_before_text == fixture_after_text, "readonly.fixture_bytes") and readonly_ok
	readonly_ok = _check(str(core.world_placement_checksum()) == before_placement, "readonly.placement") and readonly_ok
	readonly_ok = _check(str(core.construction_checksum()) == before_construction, "readonly.construction") and readonly_ok
	readonly_ok = _check(str(core.population_checksum()) == before_population, "readonly.population") and readonly_ok
	readonly_ok = _check(str(core.economy_checksum()) == before_economy, "readonly.economy") and readonly_ok
	readonly_ok = _check(str(core.settlement_checksum()) == before_settlements, "readonly.settlements") and readonly_ok
	readonly_ok = _check(str(core.district_policies_state(SEED).get("checksum", "")) == before_policies, "readonly.policies") and readonly_ok
	readonly_ok = _check(str(core.zone_state(SEED).get("checksum", "")) == before_zones, "readonly.zones") and readonly_ok
	readonly_ok = _check(str(core.utilities_checksum()) == before_utilities, "readonly.utilities") and readonly_ok
	readonly_ok = _check(str(core.services_checksum()) == before_services, "readonly.services") and readonly_ok
	readonly_ok = _check(str(payload) == str(payload_again), "readonly.deterministic") and readonly_ok

	var budget: Dictionary = core.budget_breakdown(SEED)
	rows_ok = _check(bool(payload.get("ok", false)) and bool(payload.get("open", false)), "bridge.open") and rows_ok
	rows_ok = _check(bool(budget.get("open", false)), "bridge.budget_open") and rows_ok
	var bridge_rows: Array = payload.get("rows", [])
	rows_ok = _check(bridge_rows.size() == 3, "bridge.row_count") and rows_ok
	var alpha_row: Dictionary = {}
	var beta_row: Dictionary = {}
	var outside_row: Dictionary = {}
	for entry in bridge_rows:
		if not (entry is Dictionary):
			continue
		match str(entry.get("kind", "")):
			"district":
				if int(entry.get("id", -1)) == policy_id:
					alpha_row = entry
			"settlement":
				if int(entry.get("id", -1)) == beta_id:
					beta_row = entry
			"outside":
				outside_row = entry
	rows_ok = _check(not alpha_row.is_empty() and not beta_row.is_empty() and not outside_row.is_empty(), "bridge.rows_kinds") and rows_ok
	if not alpha_row.is_empty() and not beta_row.is_empty() and not outside_row.is_empty():
		rows_ok = _check(str(alpha_row.get("name", "")) == "Alpha", "bridge.alpha_name") and rows_ok
		rows_ok = _check(int(alpha_row.get("completed_buildings", -1)) == 1, "bridge.alpha_buildings") and rows_ok
		rows_ok = _check(int(alpha_row.get("population", 0)) > 0, "bridge.alpha_population") and rows_ok
		rows_ok = _check(int(alpha_row.get("cells", {}).get("residential", -1)) == 1, "bridge.alpha_cells") and rows_ok
		rows_ok = _check(str(beta_row.get("name", "")) == "Beta", "bridge.beta_name") and rows_ok
		rows_ok = _check(int(beta_row.get("completed_buildings", -1)) == 1, "bridge.beta_buildings") and rows_ok
		rows_ok = _check(int(beta_row.get("employed", 0)) > 0, "bridge.beta_employed") and rows_ok
		rows_ok = _check(int(beta_row.get("utility_sites", -1)) == 1, "bridge.beta_utility_sites") and rows_ok
		rows_ok = _check(int(beta_row.get("service_sites", -1)) == 1, "bridge.beta_service_sites") and rows_ok
		rows_ok = _check(int(beta_row.get("cells", {}).get("industrial", -1)) == 1, "bridge.beta_cells") and rows_ok
		rows_ok = _check(float(beta_row.get("utility_upkeep_per_day", 0.0)) > 0.0, "bridge.beta_utility_upkeep") and rows_ok
		rows_ok = _check(float(beta_row.get("service_upkeep_per_day", 0.0)) > 0.0, "bridge.beta_service_upkeep") and rows_ok
		rows_ok = _check(float(beta_row.get("settlement_tax", 0.0)) > 0.0, "bridge.beta_settlement_tax") and rows_ok
		rows_ok = _check(int(outside_row.get("cells", {}).get("residential", -1)) == 1, "bridge.outside_cells") and rows_ok
		rows_ok = _check(int(outside_row.get("population", 0)) > 0, "bridge.outside_population") and rows_ok

	funding_ok = _check(int(alpha_row.get("service_funding_percent", -1)) == 125, "funding.alpha_percent") and funding_ok
	funding_ok = _check(int(beta_row.get("service_funding_percent", -1)) == 100, "funding.beta_mean") and funding_ok
	funding_ok = _check(str(payload.get("reasons", {}).get("construction", "")) == "no_monthly_window", "funding.construction_reason") and funding_ok
	funding_ok = _check(
		str(alpha_row.get("net_contribution", null)) != null
			and is_equal_approx(
				float(alpha_row.get("income_total", 0.0)) - float(alpha_row.get("expense_total", 0.0)),
				float(alpha_row.get("net_contribution", 0.0))
			),
		"funding.alpha_net"
	) and funding_ok

	# Reconciliation against the existing citywide budget lines.
	reconcile_ok = _check(bool(payload.get("reconciles", false)), "reconcile.flag") and reconcile_ok
	var line_by_category := {}
	for line in budget.get("lines", []):
		if line is Dictionary:
			line_by_category[str(line.get("category", ""))] = line
	for field in ["resident_tax", "business_tax", "settlement_tax", "wages", "building_upkeep", "utility_upkeep", "service_funding"]:
		var row_sum := 0.0
		for entry in bridge_rows:
			if entry is Dictionary and entry.has(field):
				row_sum += float(entry.get(field, 0.0))
		var city_line: Dictionary = line_by_category.get(field, {})
		var city_amount := float(city_line.get("amount", 0.0)) if bool(city_line.get("available", false)) else 0.0
		reconcile_ok = _check(absf(row_sum - city_amount) <= 0.01, "reconcile.%s" % field) and reconcile_ok
	var settlement_line: Dictionary = line_by_category.get("settlement_tax", {})
	var settlement_city := float(settlement_line.get("amount", -2.0)) if bool(settlement_line.get("available", false)) else -2.0
	reconcile_ok = _check(
		is_equal_approx(float(payload.get("totals", {}).get("settlement_tax", -1.0)), settlement_city),
		"reconcile.settlement_total"
	) and reconcile_ok

	# 3. Panel rows, details, funding, polite live announcement, motion-free.
	panel.refresh(payload)
	rows_ok = _check(panel.row_count() == 3, "panel.row_count") and rows_ok
	rows_ok = _check(panel.scope_text().contains("One 30-day month"), "panel.scope") and rows_ok
	rows_ok = _check(panel.row_text(0).contains("Alpha") and panel.row_text(0).contains("district"), "panel.alpha_row") and rows_ok
	rows_ok = _check(panel.row_text(1).contains("Beta") and panel.row_text(1).contains("settlement"), "panel.beta_row") and rows_ok
	rows_ok = _check(panel.row_text(2).contains("Outside districts") and panel.row_text(2).contains("outside"), "panel.outside_row") and rows_ok
	rows_ok = _check(panel.row_text(0).contains("net"), "panel.row_net") and rows_ok
	rows_ok = _check(panel.live_region().accessibility_live == 1, "panel.live_polite") and rows_ok
	rows_ok = _check(not panel.uses_motion(), "panel.no_motion") and rows_ok
	rows_ok = _check(not panel.is_expanded(0) and panel.detail_texts(0).is_empty(), "panel.collapsed_initially") and rows_ok
	var live_before := panel.live_region_text()
	rows_ok = _check(panel.toggle(0), "panel.expand") and rows_ok
	rows_ok = _check(panel.is_expanded(0), "panel.expanded_state") and rows_ok
	var details: PackedStringArray = panel.detail_texts(0)
	rows_ok = _check(details.size() == 11, "panel.detail_count") and rows_ok
	var joined := " ".join(details)
	rows_ok = _check(joined.contains("Mix: R 1"), "panel.detail_mix") and rows_ok
	rows_ok = _check(joined.contains("Resident tax: +"), "panel.detail_resident") and rows_ok
	rows_ok = _check(joined.contains("Business tax:"), "panel.detail_business") and rows_ok
	rows_ok = _check(joined.contains("Settlement surcharge:"), "panel.detail_settlement") and rows_ok
	rows_ok = _check(joined.contains("Wages:"), "panel.detail_wages") and rows_ok
	rows_ok = _check(joined.contains("Building upkeep:"), "panel.detail_building") and rows_ok
	rows_ok = _check(joined.contains("Utility upkeep:"), "panel.detail_utility") and rows_ok
	rows_ok = _check(joined.contains("Civic upkeep:") and joined.contains("funding 125%"), "panel.detail_civic") and rows_ok
	rows_ok = _check(joined.contains("Construction: — · no monthly window"), "panel.detail_construction") and rows_ok
	rows_ok = _check(joined.contains("Net contribution: +"), "panel.detail_net") and rows_ok
	rows_ok = _check(panel.live_region_text() != live_before and panel.live_region_text().contains("budget details shown"), "panel.live_announce") and rows_ok
	rows_ok = _check(not panel.toggle(0) and not panel.is_expanded(0) and panel.detail_texts(0).is_empty(), "panel.collapse") and rows_ok
	panel.toggle(1)
	var beta_details := " ".join(panel.detail_texts(1))
	funding_ok = _check(beta_details.contains("funding 100%"), "funding.panel_beta") and funding_ok
	funding_ok = _check(beta_details.contains("Construction: — · no monthly window"), "funding.panel_construction") and funding_ok
	panel.toggle(1)

	# Net contribution preserves its sign: negative renders '-', positive '+'.
	var neg_payload: Dictionary = payload.duplicate(true)
	for entry in neg_payload.get("rows", []):
		if entry is Dictionary and str(entry.get("kind", "")) == "district":
			entry["net_contribution"] = -1500.0
			break
	panel.refresh(neg_payload)
	rows_ok = _check(
		panel.row_text(0).contains("-1,500")
			and not panel.row_text(0).contains("+1,500"),
		"panel.net_negative_row"
	) and rows_ok
	panel.toggle(0)
	var neg_details := " ".join(panel.detail_texts(0))
	rows_ok = _check(
		neg_details.contains("Net contribution: -1,500")
			and not neg_details.contains("Net contribution: +1,500"),
		"panel.net_negative_detail"
	) and rows_ok
	panel.toggle(0)
	var pos_payload: Dictionary = payload.duplicate(true)
	for entry in pos_payload.get("rows", []):
		if entry is Dictionary and str(entry.get("kind", "")) == "district":
			entry["net_contribution"] = 1500.0
			break
	panel.refresh(pos_payload)
	rows_ok = _check(
		panel.row_text(0).contains("+1,500"),
		"panel.net_positive_row"
	) and rows_ok
	panel.refresh(payload)

	# Closed treasury payload renders dashes with a visible reason.
	var closed_payload: Dictionary = payload.duplicate(true)
	closed_payload["open"] = false
	panel.refresh(closed_payload)
	empty_ok = _check(panel.row_text(0).contains("—"), "closed.row_dash") and empty_ok
	empty_ok = _check(panel.reason_text().contains("treasury is closed"), "closed.reason") and empty_ok
	empty_ok = _check(panel.scope_text().contains("Treasury closed"), "closed.scope") and empty_ok
	panel.toggle(0)
	empty_ok = _check(" ".join(panel.detail_texts(0)).contains("Resident tax: —"), "closed.detail_dash") and empty_ok
	panel.toggle(0)

	# 4. Pad focus ring, expansion, node reuse.
	panel.refresh(payload)
	var pool_box: Node = panel.get_node("DistrictBudgetRows")
	var first_button: Button = panel.rows()[0]
	var child_count := panel.get_child_count()
	var box_child_count := pool_box.get_child_count()
	for _index in 20:
		panel.refresh(payload)
	pad_ok = _check(panel.get_child_count() == child_count, "pad.no_new_panel_nodes") and pad_ok
	pad_ok = _check(pool_box.get_child_count() == box_child_count, "pad.no_new_row_nodes") and pad_ok
	pad_ok = _check(panel.rows()[0] == first_button, "pad.node_reuse") and pad_ok
	rows_ok = _check(panel.row_count() == 3, "pad.rows_after_refresh") and rows_ok
	pad_ok = _check(panel.focused_index() == -1, "pad.no_focus_initially") and pad_ok
	pad_ok = _check(panel.focus_first() and panel.focused_index() == 0, "pad.focus_first") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == 1, "pad.down") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == 2, "pad.down_2") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == 0, "pad.down_wrap") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_up") and panel.focused_index() == 2, "pad.up_wrap") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_up") and panel.focused_index() == 1, "pad.up") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_accept") and panel.is_expanded(1), "pad.accept_expand") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_accept") and not panel.is_expanded(1), "pad.accept_collapse") and pad_ok
	pad_ok = _check(not panel.handle_pad("ui_cancel"), "pad.cancel_passthrough") and pad_ok
	pad_ok = _check(panel.focus_style_present(), "pad.focus_style") and pad_ok
	pad_ok = _check(panel.focus_neighbors_ok(), "pad.focus_neighbors") and pad_ok
	for button in panel.rows():
		pad_ok = _check(button.focus_mode == Control.FOCUS_ALL, "pad.focus_mode") and pad_ok
		button.release_focus()

	# 5. EN/DE labels, differing copy, bounded pseudo lengths/a11y.
	for index in panel.row_count():
		locale_ok = _check(not panel.row_a11y_name(index).is_empty(), "i18n.en_a11y_name_%d" % index) and locale_ok
		locale_ok = _check(panel.row_a11y_name(index).length() <= 120, "i18n.en_a11y_len_%d" % index) and locale_ok
		locale_ok = _check(_pseudo_length(panel.row_a11y_name(index)) <= 120, "i18n.en_a11y_pseudo_%d" % index) and locale_ok
		locale_ok = _check(panel.row_a11y_description(index).length() <= 240, "i18n.en_a11y_desc_%d" % index) and locale_ok
	i18n.set_locale("de")
	panel.refresh(payload)
	locale_ok = _check(panel.title_text().contains("Bezirksbudgets"), "i18n.de_title") and locale_ok
	locale_ok = _check(panel.scope_text().contains("Ein 30-Tage-Monat"), "i18n.de_scope") and locale_ok
	locale_ok = _check(panel.row_text(0).contains("Bezirk"), "i18n.de_kind_district") and locale_ok
	locale_ok = _check(panel.row_text(1).contains("Siedlung"), "i18n.de_kind_settlement") and locale_ok
	locale_ok = _check(panel.row_text(2).contains("Außerhalb der Bezirke"), "i18n.de_outside") and locale_ok
	locale_ok = _check(panel.hint_text().contains("Eingabe/A"), "i18n.de_hint") and locale_ok
	panel.toggle(0)
	var de_details := " ".join(panel.detail_texts(0))
	locale_ok = _check(de_details.contains("Einwohnersteuer") and de_details.contains("Mix: W"), "i18n.de_details") and locale_ok
	locale_ok = _check(de_details.contains("Bauausgaben: — · kein Monatsfenster"), "i18n.de_construction") and locale_ok
	locale_ok = _check(not de_details.contains("!base.ui."), "i18n.de_no_missing_key") and locale_ok
	for index in panel.row_count():
		locale_ok = _check(panel.row_a11y_name(index).length() <= 120, "i18n.de_a11y_len_%d" % index) and locale_ok
		locale_ok = _check(_pseudo_length(panel.row_a11y_name(index)) <= 120, "i18n.de_a11y_pseudo_%d" % index) and locale_ok
	panel.toggle(0)
	i18n.set_locale("en")
	var en = WorldI18n.new("en")
	var de = WorldI18n.new("de")
	for key in I18N_KEYS:
		var en_text := str(en.raw(key, "en"))
		var de_text := str(de.raw(key, "de"))
		locale_ok = _check(not en_text.is_empty() and not de_text.is_empty(), "i18n.nonempty_%s" % key) and locale_ok
		locale_ok = _check(str(en.t(key, {})) != "" and not str(de.t(key, {})).begins_with("!"), "i18n.resolve_%s" % key) and locale_ok
		locale_ok = _check(en_text != de_text, "i18n.differs_%s" % key) and locale_ok
		var pseudo_len := maxi(en_text.length() + 2, int(ceil(float(en_text.length()) * 1.3)))
		locale_ok = _check(pseudo_len <= 120, "i18n.pseudo_bound_%s" % key) and locale_ok
	panel.refresh(payload)
	await get_tree().process_frame
	_remove_tree(base)
	_report(rows_ok, reconcile_ok, funding_ok, empty_ok, readonly_ok, pad_ok, locale_ok)


func _report(
	rows_ok: bool,
	reconcile_ok: bool,
	funding_ok: bool,
	empty_ok: bool,
	readonly_ok: bool,
	pad_ok: bool,
	locale_ok: bool
) -> void:
	var flags := {
		"rows": 1 if rows_ok else 0,
		"reconcile": 1 if reconcile_ok else 0,
		"funding": 1 if funding_ok else 0,
		"empty": 1 if empty_ok else 0,
		"readonly": 1 if readonly_ok else 0,
		"pad": 1 if pad_ok else 0,
		"i18n": 1 if locale_ok else 0,
	}
	if _failures.is_empty() and locale_ok:
		print(
			"DISTRICT_BUDGET status=ok checks=%d rows=%d reconcile=%d funding=%d empty=%d readonly=%d pad=%d i18n=%d"
			% [
				_checks,
				flags["rows"],
				flags["reconcile"],
				flags["funding"],
				flags["empty"],
				flags["readonly"],
				flags["pad"],
				flags["i18n"],
			]
		)
		print("DISTRICT_BUDGET_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("DISTRICT_BUDGET_FAIL %s" % failure)
	if not locale_ok:
		printerr("DISTRICT_BUDGET_FAIL locale")
	print(
		"DISTRICT_BUDGET status=failed checks=%d rows=%d reconcile=%d funding=%d empty=%d readonly=%d pad=%d i18n=%d"
		% [
			_checks,
			flags["rows"],
			flags["reconcile"],
			flags["funding"],
			flags["empty"],
			flags["readonly"],
			flags["pad"],
			flags["i18n"],
		]
	)
	print("DISTRICT_BUDGET_SMOKE status=failed")
	get_tree().quit(1)


func _starter_path(core, id: String, label: String) -> String:
	var result: Dictionary = core.starter_blueprint(SEED, id)
	_check(bool(result.get("ok", false)), label)
	return str(result.get("path", "")) if bool(result.get("ok", false)) else ""


func _find_spot(core, path: String, x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var probe: Dictionary = core.world_validate_placement(
					SEED, path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _place(core, path: String, x: float, z: float) -> int:
	var spot := _find_spot(core, path, x, z)
	var result: Dictionary = core.world_place_blueprint(SEED, path, spot.x, spot.y, 0)
	if not bool(result.get("ok", false)):
		_check(false, "place:%s" % str(result.get("error_code", result.get("error", "unknown"))))
		return -1
	var placement: Dictionary = result.get("placement", {})
	return int(placement.get("id", -1)) if placement is Dictionary else -1


func _placement_by_id(core, id: int) -> Dictionary:
	var state: Dictionary = core.world_placements()
	for placement in state.get("placements", []):
		if placement is Dictionary and int(placement.get("id", -1)) == id:
			return placement
	return {}


func _placement_center(core, id: int) -> Vector2:
	var placement := _placement_by_id(core, id)
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if center.size() != 3:
		return Vector2.ZERO
	return Vector2(center[0], center[2])


func _all_complete(core, ids: Array) -> bool:
	var sites := {}
	var state: Dictionary = core.construction_sites()
	for site in state.get("sites", []):
		if site is Dictionary:
			sites[int(site.get("id", -1))] = site
	for raw_id in ids:
		var site: Dictionary = sites.get(int(raw_id), {})
		if site.is_empty() or not bool(site.get("complete", false)):
			return false
	return true


func _advance_until_complete(core, ids: Array) -> bool:
	for _call in MAX_COMPLETE_CALLS:
		if _all_complete(core, ids):
			return true
		core.construction_tick(ADVANCE_STEP)
	return _all_complete(core, ids)


func _pseudo_length(text: String) -> int:
	var length := text.length()
	return maxi(length + 2, int(ceil(float(length) * 1.3)))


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
