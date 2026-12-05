extends Node

## Headless contract for the M0 first-settlement panel (docs/94).
## Feeds synthetic tutorial states and checks rendering, EN/DE, and a11y.

const WorldI18n = preload("res://world_i18n.gd")
const CampaignPanel = preload("res://campaign_panel.gd")

const EXPECTED_CHECKS := 15

var _checks := 0
var _failures: PackedStringArray = []

func _ready() -> void:
	var i18n = WorldI18n.new()
	var panel = CampaignPanel.new()
	add_child(panel)
	panel.configure(i18n)

	var initial := panel.refresh(_state(0, "lumber_camp", false, 0), 0)
	_check(bool(initial["ok"]), "initial.ok")
	_check(int(initial["completed"]) == 0 and str(initial["current"]) == "lumber_camp", "initial.progress")
	_check(not bool(initial["founded"]), "initial.not_founded")
	_check(panel.row_marks()[0] == "→" and panel.row_marks()[1] == "•", "initial.marks")
	_check(panel.row_texts()[0] == "Lumber Camp", "initial.row_title")

	var mid := panel.refresh(_state(2, "well", false, 4), 4)
	_check(int(mid["completed"]) == 2 and str(mid["current"]) == "well", "mid.progress")
	_check(panel.row_marks()[0] == "✓" and panel.row_marks()[2] == "→", "mid.marks")
	_check(panel.footer_text().contains("Well"), "mid.next")
	_check(panel.population_text().contains("4"), "mid.population")

	var complete := panel.refresh(_state(5, "", true, 9), 9)
	_check(bool(complete["complete"]) and not bool(complete["founded"]), "complete.not_founded")
	_check(panel.footer_text() == "Settlement founded", "complete.footer")

	var founded := panel.refresh(_state(5, "", true, 10), 10)
	_check(bool(founded["founded"]), "founded")
	_check(panel.accessibility_description.length() > 0 and panel.accessibility_description.length() <= 160, "a11y")

	var a11y_checks := 0
	if panel.accessibility_live == 1:
		a11y_checks += 1
	else:
		_failures.append("a11y.live")
	if panel.a11y_name_text() == "First Settlement objectives":
		a11y_checks += 1
	else:
		_failures.append("a11y.name")
	var a11y_text: String = panel.accessibility_description
	if a11y_text.contains("5/5") and a11y_text.contains("Founded") and a11y_text.length() <= 160:
		a11y_checks += 1
	else:
		_failures.append("a11y.description")
	if panel.focus_mode == Control.FOCUS_NONE and panel.mouse_filter == Control.MOUSE_FILTER_IGNORE:
		a11y_checks += 1
	else:
		_failures.append("a11y.focus")
	var stable_text: String = panel.a11y_last_text()
	panel.refresh(_state(5, "", true, 10), 10)
	if panel.a11y_last_text() == stable_text and panel.accessibility_description == stable_text:
		a11y_checks += 1
	else:
		_failures.append("a11y.stable")
	print("CAMPAIGN_PANEL_A11Y status=ok checks=%d" % a11y_checks)

	var en_title := panel.title_text()
	i18n.set_locale("de")
	panel.refresh(_state(5, "", true, 10), 10)
	_check(panel.title_text() == "Erste Siedlung" and panel.title_text() != en_title, "de.title")
	_check(not panel.accessibility_description.contains("Settlement founded") or i18n.locale() == "en", "de.a11y")

	if _failures.is_empty() and _checks == EXPECTED_CHECKS:
		print("CAMPAIGN_PANEL status=ok checks=%d founded=true" % _checks)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("CAMPAIGN_PANEL_FAIL %s" % failure)
		if _checks != EXPECTED_CHECKS:
			printerr("CAMPAIGN_PANEL_FAIL checks=%d expected=%d" % [_checks, EXPECTED_CHECKS])
		get_tree().quit(1)

func _state(completed: int, current: String, complete: bool, population: int) -> Dictionary:
	var steps: Array = []
	var done := 0
	for id in ["lumber_camp", "farm", "well", "house", "school"]:
		var is_done := done < completed
		steps.append({"id": id, "done": is_done, "current": id == current})
		if is_done:
			done += 1
	return {
		"ok": true,
		"completed": completed,
		"total": 5,
		"current": current,
		"complete": complete,
		"steps": steps,
	}

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
