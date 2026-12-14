extends Control

## Headless contract for the KEY_F spatial demand hints overlay.
##
## The overlay is fed the same dictionaries the world reads from the bridge:
## `city_summary()`, `roads()`, `world_placements()`, `lots()`, and
## `industry_state()`. Fixtures cover hints off, a city with both demand kinds,
## a jobs-only gap, an empty/unknown city (`—`, never a fabricated number), EN
## and DE text, determinism, the panel's toggle signal, and the appended
## dashboard row. No bridge, world scene, or save is loaded.
##
## Markers (printed once each):
##   DEMAND_HINTS status=ok checks=<n> hints=1 off=1 empty=1 both=1 jobs=1 legend=1 pad=1
##   DEMAND_HINTS_SMOKE status=ok

const WorldI18n = preload("res://world_i18n.gd")
const DemandHints = preload("res://demand_hints.gd")
const DemandPanel = preload("res://demand_panel.gd")

var _checks := 0
var _failures: PackedStringArray = []
var _toggle_signals := 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	var hints = DemandHints.new()
	hints.name = "DemandHints"
	add_child(hints)
	hints.configure(i18n, Callable(self, "_ground"))
	hints.set_enabled(false)
	var panel = DemandPanel.new()
	panel.name = "DemandPanel"
	add_child(panel)
	panel.configure(i18n)
	panel.hints_toggle_requested.connect(_on_toggle_requested)
	await get_tree().process_frame

	var hints_ok := true
	var off_ok := true
	var empty_ok := true
	var both_ok := true
	var jobs_ok := true
	var legend_ok := true
	var pad_ok := true
	var locale_ok := true

	# 1. Off: the gap numbers still reach the panel, but nothing is drawn.
	var off_state: Dictionary = hints.refresh(
		_city(40, 10, 5, 20, 10), _roads(), _placements(), _lots(), {}
	)
	panel.set_hints_state(off_state)
	off_ok = _expect(not bool(off_state.get("enabled", true)), "off.enabled") and off_ok
	off_ok = _expect(str(off_state.get("state", "")) == "off", "off.state") and off_ok
	off_ok = _expect(hints.hint_cells().is_empty(), "off.no_cells") and off_ok
	off_ok = _expect(int(off_state.get("housing_gap", 0)) == 30, "off.housing_gap") and off_ok
	off_ok = _expect(int(off_state.get("jobs_gap", 0)) == 25, "off.jobs_gap") and off_ok
	off_ok = _expect(panel.hints_text().contains("Off"), "off.panel_header") and off_ok

	# 2. Both demand kinds with the overlay on.
	hints_ok = _expect(hints.toggle(), "on.toggle") and hints_ok
	hints_ok = _expect(hints.is_enabled(), "on.enabled") and hints_ok
	var both: Dictionary = hints.refresh(
		_city(40, 10, 5, 20, 10), _roads(), _placements(), _lots(), {}
	)
	panel.set_hints_state(both)
	var counts := hints.counts()
	var cells := hints.hint_cells()
	both_ok = _expect(str(both.get("state", "")) == "ok", "both.state") and both_ok
	both_ok = _expect(str(both.get("largest", "")) == "housing", "both.largest") and both_ok
	both_ok = _expect(counts.x > 0 and counts.y > 0, "both.kinds") and both_ok
	both_ok = _expect(cells.size() == counts.x + counts.y, "both.counts_match") and both_ok
	both_ok = _expect(counts.x <= int(both.get("housing_gap", 0)), "both.housing_capped") and both_ok
	both_ok = _expect(counts.y <= int(both.get("jobs_gap", 0)), "both.jobs_capped") and both_ok
	var kinds: Dictionary = {}
	for cell in cells:
		kinds[str(cell.get("kind", ""))] = true
		both_ok = _expect(
			float(cell.get("intensity", 0.0)) > 0.0 and float(cell.get("intensity", 0.0)) <= 1.0,
			"both.intensity_bounds"
		) and both_ok
	both_ok = _expect(kinds.has("housing") and kinds.has("jobs"), "both.both_kinds") and both_ok
	both_ok = _expect(hints_text_contains(panel, "On"), "both.panel_on") and both_ok
	both_ok = _expect(panel.hints_reason_text().contains("30"), "both.reason_numbers") and both_ok
	both_ok = _expect(panel.hints_reason_text().contains("Why:"), "both.reason_prefix") and both_ok

	# 3. Determinism: the same city draws the same cells in the same order.
	var again: Dictionary = hints.refresh(
		_city(40, 10, 5, 20, 10), _roads(), _placements(), _lots(), {}
	)
	both_ok = _expect(_signature(hints) == _signature_from(cells, again), "both.deterministic") and both_ok

	# 4. Jobs-only gap: housing is over capacity, jobs are short.
	var jobs: Dictionary = hints.refresh(
		_city(10, 100, 2, 1, 9), _roads(), _placements(), _lots(), {}
	)
	panel.set_hints_state(jobs)
	jobs_ok = _expect(str(jobs.get("largest", "")) == "jobs", "jobs.largest") and jobs_ok
	jobs_ok = _expect(int(jobs.get("housing_cells", -1)) == 0, "jobs.no_housing") and jobs_ok
	jobs_ok = _expect(int(jobs.get("jobs_cells", 0)) > 0, "jobs.cells") and jobs_ok
	jobs_ok = _expect(panel.hints_reason_text().contains("jobs"), "jobs.reason") and jobs_ok

	# 5. Empty city: no crash, no fabricated numbers, explicit `—`.
	var empty: Dictionary = hints.refresh({}, {}, {}, {}, {})
	panel.set_hints_state(empty)
	empty_ok = _expect(not bool(empty.get("available", true)), "empty.available") and empty_ok
	empty_ok = _expect(str(empty.get("state", "")) == "unavailable", "empty.state") and empty_ok
	empty_ok = _expect(hints.hint_cells().is_empty(), "empty.no_cells") and empty_ok
	empty_ok = _expect(int(empty.get("housing_gap", -1)) == 0, "empty.no_housing_gap") and empty_ok
	empty_ok = _expect(int(empty.get("jobs_gap", -1)) == 0, "empty.no_jobs_gap") and empty_ok
	empty_ok = _expect(panel.hints_text().contains("—"), "empty.header_dash") and empty_ok
	empty_ok = _expect(panel.hints_legend_text() == "—", "empty.legend_dash") and empty_ok
	empty_ok = _expect(panel.hints_reason_text() == "—", "empty.reason_dash") and empty_ok
	empty_ok = _expect(
		not panel.hints_text().contains("0 housing"), "empty.no_fake_counts"
	) and empty_ok
	empty_ok = _expect(
		panel.hints_a11y_description().contains("not available"), "empty.a11y"
	) and empty_ok

	# 6. Open but empty city (no population yet): still `—`, never 0 short.
	var open_empty: Dictionary = hints.refresh(_city(0, 0, 0, 0, 0), {}, {}, {}, {})
	empty_ok = _expect(not bool(open_empty.get("available", true)), "open_empty.available") and empty_ok
	empty_ok = _expect(hints.hint_cells().is_empty(), "open_empty.no_cells") and empty_ok

	# 7. Legend and accessibility: both kinds named, intensity scale stated,
	# bounded strings.
	panel.set_hints_state(hints.refresh(_city(40, 10, 5, 20, 10), _roads(), _placements(), _lots(), {}))
	var legend := panel.hints_legend_text()
	legend_ok = _expect(legend.contains("Large cells") and legend.contains("Small cells"), "legend.kinds") and legend_ok
	legend_ok = _expect(legend.contains("bright"), "legend.intensity") and legend_ok
	legend_ok = _expect(not legend.contains("!base.ui."), "legend.keys") and legend_ok
	legend_ok = _expect(panel.hints_a11y_description().contains("Unit:"), "legend.a11y_unit") and legend_ok
	legend_ok = _expect(panel.hints_a11y_description().length() <= 240, "legend.a11y_bounds") and legend_ok
	legend_ok = _expect(
		(panel.hints_button() as Button).accessibility_name.length() <= 80,
		"legend.a11y_name_bounds"
	) and legend_ok

	# 8. Pad and pointer path: the appended row is focusable, A presses it, and
	# the panel only asks the world to toggle.
	pad_ok = _expect(panel.focus_last(), "pad.focus_last") and pad_ok
	pad_ok = _expect(panel.hints_button().has_focus(), "pad.hints_focus") and pad_ok
	pad_ok = _expect(panel.handle_pad("ui_accept"), "pad.accept") and pad_ok
	pad_ok = _expect(_toggle_signals == 1, "pad.signal_once") and pad_ok
	pad_ok = _expect(panel.rows().size() == 10, "pad.row_count") and pad_ok

	# 9. EN/DE parity for the row, the legend, the reason, and the `—` state.
	i18n.set_locale("de")
	var de_state: Dictionary = hints.refresh(
		_city(40, 10, 5, 20, 10), _roads(), _placements(), _lots(), {}
	)
	panel.set_hints_state(de_state)
	locale_ok = _expect(panel.hints_text().contains("Nachfragehinweise"), "locale.de_header") and locale_ok
	locale_ok = _expect(panel.hints_legend_text().contains("Große Zellen"), "locale.de_legend") and locale_ok
	locale_ok = _expect(panel.hints_reason_text().contains("Warum:"), "locale.de_reason") and locale_ok
	locale_ok = _expect(not panel.hints_reason_text().contains("!base.ui."), "locale.de_keys") and locale_ok
	var de_empty: Dictionary = hints.refresh({}, {}, {}, {}, {})
	panel.set_hints_state(de_empty)
	locale_ok = _expect(panel.hints_text().contains("—"), "locale.de_dash") and locale_ok

	i18n.set_locale("en")
	panel.set_hints_state(hints.refresh(_city(40, 10, 5, 20, 10), _roads(), _placements(), _lots(), {}))

	var flags := {
		"hints": 1 if hints_ok else 0,
		"off": 1 if off_ok else 0,
		"empty": 1 if empty_ok else 0,
		"both": 1 if both_ok else 0,
		"jobs": 1 if jobs_ok else 0,
		"legend": 1 if legend_ok else 0,
		"pad": 1 if pad_ok else 0,
	}
	var line := (
		"DEMAND_HINTS status=%s checks=%d hints=%d off=%d empty=%d both=%d jobs=%d legend=%d pad=%d"
		% [
			"ok" if _failures.is_empty() and locale_ok else "failed",
			_checks,
			flags["hints"],
			flags["off"],
			flags["empty"],
			flags["both"],
			flags["jobs"],
			flags["legend"],
			flags["pad"],
		]
	)
	if _failures.is_empty() and locale_ok:
		print(line)
		print("DEMAND_HINTS_SMOKE status=ok")
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("DEMAND_HINTS_FAIL %s" % failure)
		if not locale_ok:
			printerr("DEMAND_HINTS_FAIL locale")
		print(line)
		get_tree().quit(1)


func _on_toggle_requested() -> void:
	_toggle_signals += 1


func _ground(_x: float, _z: float) -> float:
	return 40.0


func hints_text_contains(panel, text: String) -> bool:
	return panel.hints_text().contains(text)


func _signature(hints) -> String:
	var parts: PackedStringArray = []
	for cell in hints.hint_cells():
		parts.append("%s:%.1f:%.1f" % [
			str(cell.get("kind", "")),
			float(cell.get("x", 0.0)),
			float(cell.get("z", 0.0)),
		])
	return ";".join(parts)


func _signature_from(cells: Array, _state: Dictionary) -> String:
	var parts: PackedStringArray = []
	for cell in cells:
		parts.append("%s:%.1f:%.1f" % [
			str(cell.get("kind", "")),
			float(cell.get("x", 0.0)),
			float(cell.get("z", 0.0)),
		])
	return ";".join(parts)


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


func _roads() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"roads": [
			{
				"id": 1,
				"start": PackedInt32Array([0, 0]),
				"end": PackedInt32Array([48, 0]),
				"width_m": 4,
			},
			{
				"id": 2,
				"start": PackedInt32Array([0, 0]),
				"end": PackedInt32Array([0, 48]),
				"width_m": 4,
			},
		],
	}


func _placements() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"placements": [
			{
				"id": 1,
				"center": PackedFloat32Array([100.0, 41.0, 100.0]),
				"footprint": PackedFloat32Array([20.0, 20.0]),
				"job_slots": 12,
				"resident_capacity": 0,
			},
			{
				"id": 2,
				"center": PackedFloat32Array([-100.0, 41.0, -100.0]),
				"footprint": PackedFloat32Array([10.0, 10.0]),
				"job_slots": 0,
				"resident_capacity": 8,
			},
		],
	}


func _lots() -> Dictionary:
	# One zoned lot in the open, one commercial lot that must not count as a
	# housing hint.
	return {
		"ok": true,
		"open": true,
		"lots": [
			{
				"id": 1,
				"bounds": PackedInt32Array([16, 16, 32, 32]),
				"center": PackedFloat32Array([24.0, 24.0]),
				"zone": "residential",
			},
			{
				"id": 2,
				"bounds": PackedInt32Array([48, 48, 64, 64]),
				"center": PackedFloat32Array([56.0, 56.0]),
				"zone": "commercial",
			},
		],
	}
