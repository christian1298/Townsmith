extends Control

## Headless contract for the dashboard Demand & capacity section.
##
## The panel is fed the same dictionaries the world dashboard passes from
## `city_summary()` and `utilities_state()`. Fixtures cover short, balanced,
## over-capacity, and unavailable states in EN and DE, the visible units, the
## `—` fallback, screen-reader labels, and the pad focus ring. No bridge or
## world scene is loaded.
##
## Marker (printed once):
##   DEMAND_PANEL status=ok checks=<n> housing=1 jobs=1 utilities=1 short=1 balanced=1 pad=1

const WorldI18n = preload("res://world_i18n.gd")
const DemandPanel = preload("res://demand_panel.gd")

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	var panel = DemandPanel.new()
	panel.name = "DemandPanel"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame

	var housing_ok := true
	var jobs_ok := true
	var utilities_ok := true
	var short_ok := true
	var balanced_ok := true
	var pad_ok := true
	var locale_ok := true

	# 1. Short housing, balanced jobs, balanced utilities (water matched,
	# power over capacity). This is the marker fixture.
	var first := panel.refresh(
		_city(120, 100, 100, 100, 0),
		_utilities(300.0, 300.0, 300.0, 45.0, 300.0, 45.0)
	)
	housing_ok = _expect(str(first["housing"]) == "short", "fixture.housing_state") and housing_ok
	var housing_text := panel.row_text("housing")
	var housing_detail := panel.row_detail_text("housing")
	housing_ok = _expect(housing_detail.contains("120") and housing_detail.contains("100"), "fixture.housing_values") and housing_ok
	housing_ok = _expect(housing_detail.contains("residents") and housing_detail.contains("homes"), "fixture.housing_units") and housing_ok
	housing_ok = _expect(housing_text.contains("Short"), "fixture.housing_status_label") and housing_ok
	housing_ok = _expect(housing_text.contains("residents vs homes"), "fixture.housing_detail_unit") and housing_ok
	short_ok = _expect(panel.status_for("housing") == "short", "fixture.short_state") and short_ok

	jobs_ok = _expect(str(first["jobs"]) == "balanced", "fixture.jobs_state") and jobs_ok
	var jobs_text := panel.row_text("jobs")
	var jobs_detail := panel.row_detail_text("jobs")
	jobs_ok = _expect(jobs_detail.contains("100") and jobs_detail.contains("filled") and jobs_detail.contains("jobs"), "fixture.jobs_values") and jobs_ok
	jobs_ok = _expect(jobs_detail.contains("vacant") and jobs_detail.contains("unemployed"), "fixture.jobs_units") and jobs_ok
	jobs_ok = _expect(jobs_text.contains("Balanced"), "fixture.jobs_status_label") and jobs_ok
	jobs_ok = _expect(jobs_text.contains("workers vs jobs"), "fixture.jobs_detail_unit") and jobs_ok
	balanced_ok = _expect(panel.status_for("jobs") == "balanced", "fixture.balanced_state") and balanced_ok

	utilities_ok = _expect(str(first["utilities"]) == "balanced", "fixture.utilities_state") and utilities_ok
	var utility_text := panel.row_text("utilities")
	var utility_detail := panel.row_detail_text("utilities")
	utilities_ok = _expect(utility_detail.contains("Water") and utility_detail.contains("Power"), "fixture.utilities_kinds") and utilities_ok
	utilities_ok = _expect(utility_detail.contains("300") and utility_detail.contains("headroom"), "fixture.utilities_values") and utilities_ok
	utilities_ok = _expect(utility_text.contains("Balanced"), "fixture.utilities_status_label") and utilities_ok
	utilities_ok = _expect(utility_text.contains("demand vs capacity"), "fixture.utilities_detail_unit") and utilities_ok

	# 2. Accessibility: every row has a bounded name and description with the
	# visible units and the current state.
	var housing_name := panel.row_a11y_name("housing")
	var housing_desc := panel.row_a11y_description("housing")
	housing_ok = _expect(housing_name.contains("Housing demand") and housing_name.contains("Short"), "a11y.housing_name") and housing_ok
	housing_ok = _expect(housing_desc.contains("Unit:") and housing_desc.contains("residents"), "a11y.housing_description") and housing_ok
	housing_ok = _expect(housing_name.length() <= 80 and housing_desc.length() <= 240, "a11y.housing_bounds") and housing_ok
	jobs_ok = _expect(panel.row_a11y_description("jobs").contains("workers"), "a11y.jobs_description") and jobs_ok
	utilities_ok = _expect(panel.row_a11y_description("utilities").contains("capacity"), "a11y.utilities_description") and utilities_ok

	var rows_before := panel.get_child_count()
	for _index in 20:
		panel.refresh(
			_city(120, 100, 100, 100, 0),
			_utilities(300.0, 300.0, 300.0, 45.0, 300.0, 45.0)
		)
	housing_ok = _expect(panel.get_child_count() == rows_before, "refresh.no_new_nodes") and housing_ok

	# 3. Over capacity: housing and jobs have spare capacity, and the utilities
	# row shows only the kind that exists.
	var second := panel.refresh(
		_city(40, 100, 100, 80, 0),
		_utilities(50.0, 300.0, 50.0, 0.0, 0.0, 0.0)
	)
	housing_ok = _expect(str(second["housing"]) == "over", "over.housing_state") and housing_ok
	housing_ok = _expect(panel.row_text("housing").contains("Over capacity"), "over.housing_label") and housing_ok
	jobs_ok = _expect(str(second["jobs"]) == "over", "over.jobs_state") and jobs_ok
	jobs_ok = _expect(panel.row_text("jobs").contains("Over capacity"), "over.jobs_label") and jobs_ok
	utilities_ok = _expect(str(second["utilities"]) == "over", "over.utilities_state") and utilities_ok
	utilities_ok = _expect(not panel.row_detail_text("utilities").contains("Power"), "over.utilities_existing_only") and utilities_ok

	# 4. Short jobs and short utilities, so all three label states are covered.
	var third := panel.refresh(
		_city(120, 100, 100, 100, 20),
		_utilities(100.0, 50.0, 50.0, 0.0, 0.0, 0.0)
	)
	jobs_ok = _expect(str(third["jobs"]) == "short", "short.jobs_state") and jobs_ok
	jobs_ok = _expect(panel.row_text("jobs").contains("Short"), "short.jobs_label") and jobs_ok
	utilities_ok = _expect(str(third["utilities"]) == "short", "short.utilities_state") and utilities_ok
	utilities_ok = _expect(panel.row_text("utilities").contains("Short"), "short.utilities_label") and utilities_ok

	# 5. Missing data is `—`, never a fabricated number.
	var missing := panel.refresh({}, {})
	housing_ok = _expect(str(missing["housing"]) == "unavailable", "missing.housing_state") and housing_ok
	jobs_ok = _expect(str(missing["jobs"]) == "unavailable", "missing.jobs_state") and jobs_ok
	utilities_ok = _expect(str(missing["utilities"]) == "unavailable", "missing.utilities_state") and utilities_ok
	var dashes_ok := true
	for key in ["housing", "jobs", "utilities"]:
		dashes_ok = _expect(panel.row_text(key).contains("—"), "missing.%s_dash" % key) and dashes_ok
		dashes_ok = _expect(panel.row_detail_text(key) == "—", "missing.%s_detail" % key) and dashes_ok
	housing_ok = _expect(not panel.row_text("housing").contains("0 residents"), "missing.housing_no_fake") and housing_ok
	jobs_ok = _expect(not panel.row_text("jobs").contains("0 filled"), "missing.jobs_no_fake") and jobs_ok
	utilities_ok = _expect(panel.row_a11y_description("utilities").contains("not available"), "missing.utilities_a11y") and utilities_ok

	# 6. EN/DE parity for every row.
	i18n.set_locale("de")
	panel.refresh(
		_city(120, 100, 100, 100, 20),
		_utilities(100.0, 50.0, 50.0, 45.0, 300.0, 45.0)
	)
	var de_housing := panel.row_text("housing")
	var de_jobs := panel.row_text("jobs")
	var de_utilities := panel.row_text("utilities")
	var de_utility_detail := panel.row_detail_text("utilities")
	locale_ok = _expect(de_housing.contains("Wohnungen") and de_housing.contains("Knapp"), "locale.de_housing") and locale_ok
	locale_ok = _expect(de_jobs.contains("Arbeitsplätze") and de_jobs.contains("Knapp"), "locale.de_jobs") and locale_ok
	locale_ok = _expect(de_utilities.contains("Versorgung") and de_utility_detail.contains("Wasser"), "locale.de_utilities") and locale_ok
	locale_ok = _expect(not de_housing.contains("!base.ui.") and not de_jobs.contains("!base.ui.") and not de_utilities.contains("!base.ui."), "locale.no_missing_keys") and locale_ok

	i18n.set_locale("en")
	panel.refresh(
		_city(120, 100, 100, 100, 0),
		_utilities(300.0, 300.0, 300.0, 45.0, 300.0, 45.0)
	)

	# 6b. Safety row: high crime reads At risk with the three live values;
	# closed crime state stays `—` and never fabricates a zero.
	var safety := panel.refresh(
		_city(120, 100, 100, 100, 0),
		_utilities(300.0, 300.0, 300.0, 45.0, 300.0, 45.0),
		{},
		{"ok": true, "open": true, "rate": 0.2, "safety": 0.7, "tax_penalty": 0.98}
	)
	_expect(str(safety.get("safety", "")) == "at_risk", "safety.at_risk")
	_expect(panel.row_detail_text("safety").contains("20%"), "safety.rate_value")
	_expect(panel.row_detail_text("safety").contains("70%"), "safety.safety_value")
	_expect(panel.row_detail_text("safety").contains("98%"), "safety.tax_value")
	_expect(panel.row_text("safety").contains("At risk"), "safety.status_label")
	panel.refresh(
		_city(120, 100, 100, 100, 0),
		_utilities(300.0, 300.0, 300.0, 45.0, 300.0, 45.0),
		{},
		{}
	)
	_expect(panel.row_text("safety").contains("—"), "safety.closed_dash")
	_expect(panel.row_detail_text("safety") == "—", "safety.closed_detail")
	_expect(panel.status_for("safety") == "unavailable", "safety.closed_state")

	# 7. Pad reachability and the shared focus ring.
	pad_ok = _expect(panel.focused_index() == -1, "pad.no_focus_initially") and pad_ok
	pad_ok = _expect(panel.focus_first(), "pad.focus_first") and pad_ok
	pad_ok = _expect(panel.focused_index() == 0, "pad.focus_index_zero") and pad_ok
	var count := panel.rows().size()
	var down_ok := count == 11
	for index in range(1, count):
		down_ok = panel.handle_pad("ui_down") and panel.focused_index() == index and down_ok
	pad_ok = _expect(down_ok, "pad.down_all") and pad_ok
	pad_ok = _expect(
		panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"pad.down_wrap"
	) and pad_ok
	pad_ok = _expect(
		panel.handle_pad("ui_up") and panel.focused_index() == count - 1,
		"pad.up_wrap"
	) and pad_ok
	var up_ok := true
	for index in range(count - 2, -1, -1):
		up_ok = panel.handle_pad("ui_up") and panel.focused_index() == index and up_ok
	pad_ok = _expect(up_ok, "pad.up_all") and pad_ok
	pad_ok = _expect(panel.handle_pad("ui_accept"), "pad.accept") and pad_ok
	pad_ok = _expect(panel.focus_style_present(), "pad.focus_style") and pad_ok
	pad_ok = _expect(panel.focus_neighbors_ok(), "pad.focus_neighbors") and pad_ok
	pad_ok = _expect((panel.rows()[0] as Button).focus_mode == Control.FOCUS_ALL, "pad.focus_mode") and pad_ok

	var flags := {
		"housing": 1 if housing_ok else 0,
		"jobs": 1 if jobs_ok else 0,
		"utilities": 1 if utilities_ok else 0,
		"short": 1 if short_ok else 0,
		"balanced": 1 if balanced_ok else 0,
		"pad": 1 if pad_ok else 0,
	}
	if _failures.is_empty() and locale_ok:
		print(
			"DEMAND_PANEL status=ok checks=%d housing=%d jobs=%d utilities=%d short=%d balanced=%d pad=%d"
			% [
				_checks,
				flags["housing"],
				flags["jobs"],
				flags["utilities"],
				flags["short"],
				flags["balanced"],
				flags["pad"],
			]
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("DEMAND_PANEL_FAIL %s" % failure)
		if not locale_ok:
			printerr("DEMAND_PANEL_FAIL locale")
		print(
			"DEMAND_PANEL status=failed checks=%d housing=%d jobs=%d utilities=%d short=%d balanced=%d pad=%d"
			% [
				_checks,
				flags["housing"],
				flags["jobs"],
				flags["utilities"],
				flags["short"],
				flags["balanced"],
				flags["pad"],
			]
		)
		get_tree().quit(1)


func _expect(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _city(population: int, housing: int, jobs: int, employed: int, unemployed: int) -> Dictionary:
	return {
		"ok": true,
		"population": population,
		"housing_capacity": housing,
		"jobs": jobs,
		"employed": employed,
		"unemployed": unemployed,
	}


func _utilities(
	water_demand: float,
	water_capacity: float,
	water_served: float,
	power_demand: float,
	power_capacity: float,
	power_served: float
) -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"water_demand": water_demand,
		"water_capacity": water_capacity,
		"water_served": water_served,
		"power_demand": power_demand,
		"power_capacity": power_capacity,
		"power_served": power_served,
	}
