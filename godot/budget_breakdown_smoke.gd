extends Control

## Headless contract for the dashboard monthly budget breakdown.
##
## The panel is fed the same payload `budget_breakdown(seed)` returns: the
## ledger's categories, one 30-day month at the live rates, per-category
## contributors, and the `available` flag that distinguishes "no monthly data"
## from a real zero. No bridge or world scene is loaded.
##
## Marker (printed once):
##   BUDGET_BREAKDOWN status=ok checks=<n> income=4 expense=6 total=1 expand=1 empty=1 pad=1 period=1 zones=1

const WorldI18n = preload("res://world_i18n.gd")
const BudgetBreakdown = preload("res://budget_breakdown.gd")

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	var panel = BudgetBreakdown.new()
	panel.name = "BudgetBreakdown"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame

	var total_ok := true
	var expand_ok := true
	var empty_ok := true
	var pad_ok := true
	var period_ok := true
	var zones_ok := true
	var locale_ok := true

	# 1. Fixture ledger: four income categories and six expense categories at
	# the live rates, with construction and refunds unavailable (the ledger has
	# no monthly window for them).
	var first: Dictionary = panel.refresh(_fixture())
	total_ok = _expect(panel.income_count() == 4, "fixture.income_count") and total_ok
	total_ok = _expect(panel.expense_count() == 6, "fixture.expense_count") and total_ok

	total_ok = _expect(_row(panel, "resident_tax").contains("Resident tax"), "row.resident_name") and total_ok
	total_ok = _expect(_row(panel, "resident_tax").contains("+4,800"), "row.resident_sign") and total_ok
	total_ok = _expect(_row(panel, "business_tax").contains("+1,200"), "row.business_sign") and total_ok
	total_ok = _expect(_row(panel, "settlement_tax").contains("+300"), "row.settlement_sign") and total_ok
	total_ok = _expect(_row(panel, "wages").contains("Wages") and _row(panel, "wages").contains("-6,000"), "row.wages_sign") and total_ok
	total_ok = _expect(_row(panel, "building_upkeep").contains("-500"), "row.building_sign") and total_ok
	total_ok = _expect(_row(panel, "utility_upkeep").contains("-90"), "row.utility_sign") and total_ok
	total_ok = _expect(_row(panel, "service_funding").contains("-240"), "row.service_sign") and total_ok
	total_ok = _expect(_row(panel, "loan_service").contains("-400"), "row.loan_sign") and total_ok
	total_ok = _expect(not _row(panel, "wages").contains("+6,000"), "row.expense_not_positive") and total_ok

	# 2. The signed total equals the sum of the available rows.
	var sum := 0.0
	var amounts: Dictionary = first.get("amounts", {})
	for key in ["resident_tax", "business_tax", "settlement_tax", "wages", "building_upkeep", "utility_upkeep", "service_funding", "loan_service"]:
		var amount = amounts.get(key, null)
		total_ok = _expect(amount != null, "total.%s_available" % key) and total_ok
		if amount != null:
			sum += float(amount) if key in ["resident_tax", "business_tax", "settlement_tax"] else -float(amount)
	total_ok = _expect(is_equal_approx(sum, -930.0), "total.fixture_sum") and total_ok
	total_ok = _expect(panel.total_text().contains("-930"), "total.rendered") and total_ok
	total_ok = _expect(panel.total_text().contains("Total"), "total.label") and total_ok

	# 2b. Without a painted-zone mix the three zone rows stay unavailable.
	zones_ok = _expect(_row(panel, "zone_residential").contains("—"), "zones.absent_residential_dash") and zones_ok
	zones_ok = _expect(_row(panel, "zone_commercial").contains("—"), "zones.absent_commercial_dash") and zones_ok
	zones_ok = _expect(_row(panel, "zone_industrial").contains("—"), "zones.absent_industrial_dash") and zones_ok

	# 3. Expanding a row reveals its top contributors, and a second press hides
	# them. Contributors come from the payload; the panel does not invent data.
	expand_ok = _expect(not panel.is_expanded("utility_upkeep"), "expand.collapsed_initially") and expand_ok
	expand_ok = _expect(panel.toggle("utility_upkeep"), "expand.utility_toggle") and expand_ok
	expand_ok = _expect(panel.is_expanded("utility_upkeep"), "expand.utility_state") and expand_ok
	var utility_rows: PackedStringArray = panel.contributor_texts("utility_upkeep")
	expand_ok = _expect(utility_rows.size() == 2, "expand.utility_rows") and expand_ok
	expand_ok = _expect(
		" ".join(utility_rows).contains("Water #3") and " ".join(utility_rows).contains("60"),
		"expand.utility_water"
	) and expand_ok
	expand_ok = _expect(" ".join(utility_rows).contains("Power #7") and " ".join(utility_rows).contains("30"), "expand.utility_power") and expand_ok
	expand_ok = _expect(not panel.toggle("utility_upkeep"), "expand.utility_toggle_back") and expand_ok
	expand_ok = _expect(panel.contributor_texts("utility_upkeep").is_empty(), "expand.utility_hidden") and expand_ok
	panel.toggle("service_funding")
	expand_ok = _expect(panel.contributor_texts("service_funding").size() == 3, "expand.service_rows") and expand_ok
	expand_ok = _expect(" ".join(panel.contributor_texts("service_funding")).contains("School #9"), "expand.service_school") and expand_ok
	panel.toggle("service_funding")

	# 4. Construction and refunds have no monthly window: `—`, never `0`.
	empty_ok = _expect(_row(panel, "construction").contains("—"), "empty.construction_dash") and empty_ok
	empty_ok = _expect(_row(panel, "construction").contains("Construction"), "empty.construction_name") and empty_ok
	empty_ok = _expect(not _row(panel, "construction").contains(": 0"), "empty.construction_no_zero") and empty_ok
	empty_ok = _expect(_row(panel, "refunds").contains("—"), "empty.refunds_dash") and empty_ok
	empty_ok = _expect(not _row(panel, "refunds").contains("-0"), "empty.refunds_no_signed_zero") and empty_ok
	empty_ok = _expect(panel.row_a11y_name("construction").contains("not available"), "empty.construction_a11y") and empty_ok
	panel.toggle("refunds")
	empty_ok = _expect(
		" ".join(panel.contributor_texts("refunds")).contains("No contributor detail"),
		"empty.refunds_contributor_none"
	) and empty_ok
	panel.toggle("refunds")
	var unavailable: Dictionary = panel.refresh({"ok": true, "open": false})
	empty_ok = _expect(not bool(unavailable.get("open", true)), "empty.closed_open") and empty_ok
	for key in ["resident_tax", "wages", "construction"]:
		empty_ok = _expect(_row(panel, key).contains("—"), "empty.closed_%s" % key) and empty_ok
	empty_ok = _expect(panel.total_text().contains("—"), "empty.closed_total") and empty_ok
	empty_ok = _expect(panel.row_a11y_name("resident_tax").contains("not available"), "empty.closed_a11y") and empty_ok

	# 5. Period states the month and the day count.
	panel.refresh(_fixture())
	for row in panel.rows():
		row.release_focus()
	period_ok = _expect(panel.period_text().contains("This month"), "period.this_month") and period_ok
	period_ok = _expect(panel.period_text().contains("11"), "period.day") and period_ok
	period_ok = _expect(panel.period_text().contains("30"), "period.days") and period_ok
	period_ok = _expect(panel.row_a11y_name("resident_tax").contains("this month, 30 days"), "period.a11y") and period_ok
	period_ok = _expect(panel.row_a11y_name("resident_tax").contains("+4,800"), "period.a11y_amount") and period_ok
	period_ok = _expect(panel.row_a11y_name("wages").contains("-6,000"), "period.a11y_expense") and period_ok

	# 5b. A painted-zone mix splits the resident and business totals without
	# changing them: the three rows are a breakdown, not extra income.
	var zone_fixture := _zone_fixture()
	panel.refresh(zone_fixture)
	zones_ok = _expect(_row(panel, "zone_residential").contains("Residential zone"), "zones.residential_name") and zones_ok
	zones_ok = _expect(_row(panel, "zone_residential").contains("+4,800"), "zones.residential_amount") and zones_ok
	zones_ok = _expect(
		_row(panel, "zone_commercial").contains("Commercial zone") and _row(panel, "zone_commercial").contains("+800"),
		"zones.commercial_amount"
	) and zones_ok
	zones_ok = _expect(
		_row(panel, "zone_industrial").contains("Industrial zone") and _row(panel, "zone_industrial").contains("+400"),
		"zones.industrial_amount"
	) and zones_ok
	var zone_amounts: Dictionary = panel.refresh(zone_fixture).get("amounts", {})
	var zone_residential := float(zone_amounts.get("zone_residential", 0.0))
	var zone_commercial := float(zone_amounts.get("zone_commercial", 0.0))
	var zone_industrial := float(zone_amounts.get("zone_industrial", 0.0))
	zones_ok = _expect(is_equal_approx(zone_residential, 4800.0), "zones.residential_total") and zones_ok
	zones_ok = _expect(is_equal_approx(zone_commercial + zone_industrial, 1200.0), "zones.business_sum") and zones_ok
	zones_ok = _expect(
		is_equal_approx(zone_commercial, 800.0) and is_equal_approx(zone_industrial, 400.0),
		"zones.business_split"
	) and zones_ok
	zones_ok = _expect(panel.total_text().contains("-930"), "zones.total_unchanged") and zones_ok
	zones_ok = _expect(panel.income_count() == 4 and panel.expense_count() == 6, "zones.aggregate_counts") and zones_ok
	zones_ok = _expect(panel.row_a11y_name("zone_residential").contains("+4,800"), "zones.a11y_amount") and zones_ok

	# 6. Accessibility bounds: every row has a bounded name and description.
	for key in ["resident_tax", "wages", "utility_upkeep", "construction", "zone_commercial"]:
		period_ok = _expect(panel.row_a11y_name(key).length() <= 120, "a11y.%s_name_bound" % key) and period_ok
		period_ok = _expect(panel.row_a11y_description(key).length() <= 240, "a11y.%s_desc_bound" % key) and period_ok
		period_ok = _expect(not panel.row_a11y_name(key).is_empty(), "a11y.%s_name" % key) and period_ok

	# 7. Pad reachability and the shared focus ring.
	var rows_before := panel.get_child_count()
	pad_ok = _expect(panel.focused_index() == -1, "pad.no_focus_initially") and pad_ok
	pad_ok = _expect(panel.focus_first(), "pad.focus_first") and pad_ok
	pad_ok = _expect(panel.focused_index() == 0, "pad.focus_index_zero") and pad_ok
	pad_ok = _expect(panel.handle_pad("ui_down") and panel.focused_index() == 1, "pad.down") and pad_ok
	pad_ok = _expect(panel.handle_pad("ui_up") and panel.focused_index() == 0, "pad.up") and pad_ok
	pad_ok = _expect(panel.handle_pad("ui_up") and panel.focused_index() == panel.rows().size() - 1, "pad.up_wrap") and pad_ok
	pad_ok = _expect(panel.handle_pad("ui_down") and panel.focused_index() == 0, "pad.down_wrap") and pad_ok
	pad_ok = _expect(panel.handle_pad("ui_accept") and panel.is_expanded("resident_tax"), "pad.accept_expand") and pad_ok
	pad_ok = _expect(panel.handle_pad("ui_accept") and not panel.is_expanded("resident_tax"), "pad.accept_collapse") and pad_ok
	pad_ok = _expect(not panel.handle_pad("ui_cancel"), "pad.cancel_passthrough") and pad_ok
	pad_ok = _expect(panel.focus_style_present(), "pad.focus_style") and pad_ok
	pad_ok = _expect(panel.focus_neighbors_ok(), "pad.focus_neighbors") and pad_ok
	pad_ok = _expect((panel.rows()[0] as Button).focus_mode == Control.FOCUS_ALL, "pad.focus_mode") and pad_ok
	for _index in 20:
		panel.refresh(_fixture())
	pad_ok = _expect(panel.get_child_count() == rows_before, "pad.no_new_nodes") and pad_ok

	# 8. DE parity for the title, period, categories, zone rows, and total.
	i18n.set_locale("de")
	panel.refresh(_zone_fixture())
	var de_resident := _row(panel, "resident_tax")
	var de_wages := _row(panel, "wages")
	var de_missing := _row(panel, "construction")
	locale_ok = _expect(de_resident.contains("Einwohnersteuer") and de_resident.contains("+4.800"), "locale.de_resident") and locale_ok
	locale_ok = _expect(de_wages.contains("Löhne") and de_wages.contains("-6.000"), "locale.de_wages") and locale_ok
	locale_ok = _expect(panel.period_text().contains("Dieser Monat") and panel.period_text().contains("30"), "locale.de_period") and locale_ok
	locale_ok = _expect(panel.total_text().contains("Gesamt") and panel.total_text().contains("-930"), "locale.de_total") and locale_ok
	locale_ok = _expect(de_missing.contains("Bauausgaben") and de_missing.contains("—"), "locale.de_missing") and locale_ok
	locale_ok = _expect(
		_row(panel, "zone_commercial").contains("Gewerbezone") and _row(panel, "zone_commercial").contains("+800"),
		"locale.de_zone_commercial"
	) and locale_ok
	locale_ok = _expect(_row(panel, "zone_industrial").contains("Industriezone"), "locale.de_zone_industrial") and locale_ok
	locale_ok = _expect(panel.row_a11y_name("resident_tax").contains("dieser Monat"), "locale.de_a11y_period") and locale_ok
	locale_ok = _expect(not de_resident.contains("!base.ui.") and not de_wages.contains("!base.ui."), "locale.de_no_missing_key") and locale_ok

	i18n.set_locale("en")
	panel.refresh(_fixture())

	var flags := {
		"income": panel.income_count(),
		"expense": panel.expense_count(),
		"total": 1 if total_ok else 0,
		"expand": 1 if expand_ok else 0,
		"empty": 1 if empty_ok else 0,
		"pad": 1 if pad_ok else 0,
		"period": 1 if period_ok else 0,
		"zones": 1 if zones_ok else 0,
	}
	if _failures.is_empty() and locale_ok:
		print(
			"BUDGET_BREAKDOWN status=ok checks=%d income=%d expense=%d total=%d expand=%d empty=%d pad=%d period=%d zones=%d"
			% [
				_checks,
				flags["income"],
				flags["expense"],
				flags["total"],
				flags["expand"],
				flags["empty"],
				flags["pad"],
				flags["period"],
				flags["zones"],
			]
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("BUDGET_BREAKDOWN_FAIL %s" % failure)
		if not locale_ok:
			printerr("BUDGET_BREAKDOWN_FAIL locale")
		print(
			"BUDGET_BREAKDOWN status=failed checks=%d income=%d expense=%d total=%d expand=%d empty=%d pad=%d period=%d zones=%d"
			% [
				_checks,
				flags["income"],
				flags["expense"],
				flags["total"],
				flags["expand"],
				flags["empty"],
				flags["pad"],
				flags["period"],
				flags["zones"],
			]
		)
		get_tree().quit(1)


func _expect(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _row(panel, key: String) -> String:
	return panel.row_text(key)


func _zone_fixture() -> Dictionary:
	var data := _fixture()
	# The business split is 800 commercial + 400 industrial = the 1,200
	# business total; the residential row is the whole 4,800 resident total.
	data["zones_available"] = true
	data["zone_residential"] = 4800.0
	data["zone_commercial"] = 800.0
	data["zone_industrial"] = 400.0
	return data


func _fixture() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"complete": false,
		"period": {"month_days": 30, "day_of_month": 11, "days_elapsed": 10.5},
		"lines": [
			{"category": "resident_tax", "kind": "income", "available": true, "amount": 4800.0, "contributors": []},
			{"category": "business_tax", "kind": "income", "available": true, "amount": 1200.0, "contributors": []},
			{"category": "settlement_tax", "kind": "income", "available": true, "amount": 300.0, "contributors": []},
			{"category": "refunds", "kind": "income", "available": false, "contributors": []},
			{"category": "wages", "kind": "expense", "available": true, "amount": 6000.0, "contributors": []},
			{"category": "building_upkeep", "kind": "expense", "available": true, "amount": 500.0, "contributors": []},
			{
				"category": "utility_upkeep",
				"kind": "expense",
				"available": true,
				"amount": 90.0,
				"contributors": [
					{"id": 7, "label": "power", "amount": 30.0},
					{"id": 3, "label": "water", "amount": 60.0},
				],
			},
			{
				"category": "service_funding",
				"kind": "expense",
				"available": true,
				"amount": 240.0,
				"contributors": [
					{"id": 9, "label": "school", "amount": 120.0},
					{"id": 10, "label": "fire", "amount": 60.0},
					{"id": 11, "label": "clinic", "amount": 60.0},
				],
			},
			{
				"category": "loan_service",
				"kind": "expense",
				"available": true,
				"amount": 400.0,
				"contributors": [{"id": 1, "label": "loan", "amount": 400.0}],
			},
			{"category": "construction", "kind": "expense", "available": false, "contributors": []},
		],
		"income_total": 6300.0,
		"expense_total": 7230.0,
		"total": -930.0,
	}
