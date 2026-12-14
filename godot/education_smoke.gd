extends Control

## Headless contract for the dashboard Education row and the bridge fields.
##
## The panel is fed the same dictionaries the world dashboard passes from
## `city_summary()`: `school_covered` (students), `school_capacity` (seats),
## and `qualified_share`. Fixtures cover a spare-seat city, a full city, a
## decayed qualification value, the unavailable `—` state, EN/DE parity, and
## screen-reader bounds. A fresh `TownsmithCore` pins the bridge's neutral
## defaults when no school exists.
##
## Marker (printed once):
##   EDUCATION status=ok checks=<n> cover=1 capacity=1 qualify=1 decay=1 neutral=1 i18n=1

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

	var cover_ok := true
	var capacity_ok := true
	var qualify_ok := true
	var decay_ok := true
	var neutral_ok := true
	var i18n_ok := true

	# 1. Spare seats: students and seats are both visible.
	var first := panel.refresh(_city(120.0, 200.0, 0.75), _utilities())
	cover_ok = _expect(str(first.get("education", "")) == "over", "fixture.education_state") and cover_ok
	var text := panel.row_text("education")
	var detail := panel.row_detail_text("education")
	cover_ok = _expect(detail.contains("120") and detail.contains("200"), "fixture.education_values") and cover_ok
	cover_ok = _expect(detail.contains("students") and detail.contains("seats"), "fixture.education_units") and cover_ok
	capacity_ok = _expect(text.contains("Over capacity") and text.contains("students vs seats"), "fixture.education_labels") and capacity_ok

	# 2. Full seats, qualified share is rendered as a percentage.
	panel.refresh(_city(200.0, 200.0, 1.0), _utilities())
	qualify_ok = _expect(panel.status_for("education") == "balanced", "qualify.balanced") and qualify_ok
	qualify_ok = _expect(panel.row_detail_text("education").contains("100%"), "qualify.full_percent") and qualify_ok
	qualify_ok = _expect(panel.row_a11y_description("education").contains("Unit:"), "qualify.a11y_unit") and qualify_ok

	# 3. Decay is visible: a lower qualified share rewrites the same row.
	panel.refresh(_city(120.0, 200.0, 0.7), _utilities())
	decay_ok = _expect(panel.row_detail_text("education").contains("70%"), "decay.seventy") and decay_ok
	panel.refresh(_city(120.0, 200.0, 0.5), _utilities())
	decay_ok = _expect(panel.row_detail_text("education").contains("50%"), "decay.fifty") and decay_ok

	# 4. Closed or empty education renders as `—`, never a fabricated number.
	panel.refresh({"ok": false}, {})
	neutral_ok = _expect(panel.status_for("education") == "unavailable", "neutral.unavailable") and neutral_ok
	neutral_ok = _expect(panel.row_text("education").contains("—"), "neutral.dash") and neutral_ok
	panel.refresh(_city(0.0, 0.0, 0.0), _utilities())
	neutral_ok = _expect(panel.status_for("education") == "unavailable", "neutral.zero_capacity") and neutral_ok
	neutral_ok = _expect(not panel.row_detail_text("education").contains("0 students"), "neutral.no_fake") and neutral_ok

	# 5. The bridge stays neutral with no school store: zero fields, no error.
	var core = TownsmithCore.new()
	var city: Dictionary = core.city_summary()
	neutral_ok = _expect(bool(city.get("ok", false)), "bridge.ok") and neutral_ok
	neutral_ok = _expect(float(city.get("school_capacity", -1.0)) == 0.0, "bridge.capacity_zero") and neutral_ok
	neutral_ok = _expect(float(city.get("school_covered", -1.0)) == 0.0, "bridge.covered_zero") and neutral_ok
	neutral_ok = _expect(float(city.get("qualified_share", -1.0)) == 0.0, "bridge.qualified_zero") and neutral_ok
	var services: Dictionary = core.services_state()
	neutral_ok = _expect(float(services.get("qualified_share", -1.0)) == 0.0, "bridge.services_neutral") and neutral_ok

	# 6. Accessibility bounds.
	var name := panel.row_a11y_name("education")
	var desc := panel.row_a11y_description("education")
	i18n_ok = _expect(name.length() <= 120 and desc.length() <= 240, "a11y.bounds") and i18n_ok
	i18n_ok = _expect(name.contains("Education") or name.contains("Bildung"), "a11y.name") and i18n_ok

	# 7. EN/DE parity for the education row.
	i18n.set_locale("de")
	panel.refresh(_city(120.0, 200.0, 0.75), _utilities())
	var de_text := panel.row_text("education")
	var de_detail := panel.row_detail_text("education")
	i18n_ok = _expect(de_text.contains("Bildung") and de_detail.contains("Schüler"), "locale.de_row") and i18n_ok
	i18n_ok = _expect(de_detail.contains("Plätze") and de_detail.contains("qualifiziert"), "locale.de_values") and i18n_ok
	i18n_ok = _expect(not de_text.contains("!base.ui.") and not de_detail.contains("!base.ui."), "locale.no_missing_keys") and i18n_ok

	var flags := {
		"cover": 1 if cover_ok else 0,
		"capacity": 1 if capacity_ok else 0,
		"qualify": 1 if qualify_ok else 0,
		"decay": 1 if decay_ok else 0,
		"neutral": 1 if neutral_ok else 0,
		"i18n": 1 if i18n_ok else 0,
	}
	if _failures.is_empty():
		print(
			"EDUCATION status=ok checks=%d cover=%d capacity=%d qualify=%d decay=%d neutral=%d i18n=%d"
			% [
				_checks,
				flags["cover"],
				flags["capacity"],
				flags["qualify"],
				flags["decay"],
				flags["neutral"],
				flags["i18n"],
			]
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("EDUCATION_FAIL %s" % failure)
		print(
			"EDUCATION status=failed checks=%d cover=%d capacity=%d qualify=%d decay=%d neutral=%d i18n=%d"
			% [
				_checks,
				flags["cover"],
				flags["capacity"],
				flags["qualify"],
				flags["decay"],
				flags["neutral"],
				flags["i18n"],
			]
		)
		get_tree().quit(1)


func _expect(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _city(students: float, seats: float, qualified: float) -> Dictionary:
	return {
		"ok": true,
		"population": 100,
		"housing_capacity": 100,
		"jobs": 100,
		"employed": 100,
		"unemployed": 0,
		"school_covered": students,
		"school_capacity": seats,
		"qualified_share": qualified,
	}


func _utilities() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"water_demand": 100.0,
		"water_capacity": 100.0,
		"water_served": 100.0,
		"power_demand": 100.0,
		"power_capacity": 100.0,
		"power_served": 100.0,
	}
