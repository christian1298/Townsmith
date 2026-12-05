extends Node

## Headless contract for the M0 first-settlement panel (docs/94).
## Feeds synthetic tutorial states and checks rendering, EN/DE, and a11y.

const WorldI18n = preload("res://world_i18n.gd")
const CampaignPanel = preload("res://campaign_panel.gd")

const EXPECTED_CHECKS := 19

var _checks := 0
var _failures: PackedStringArray = []

func _ready() -> void:
	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	var panel = CampaignPanel.new()
	add_child(panel)
	panel.configure(i18n)

	var initial := panel.refresh(_state(0, "lumber_camp", false, 0), 0)
	_check(bool(initial["ok"]), "initial.ok")
	_check(int(initial["completed"]) == 0 and str(initial["current"]) == "lumber_camp", "initial.progress")
	_check(not bool(initial["founded"]), "initial.not_founded")
	_check(panel.row_marks()[0] == "→" and panel.row_marks()[1] == "•", "initial.marks")
	_check(panel.row_texts()[0] == "Lumber Camp", "initial.row_title")
	_check(panel._step_title("missing_step") == "Missing Step", "title.fallback")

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
	var progress_checks := 0
	var resets := [
		[0, "0/5"],
		[2, "2/5"],
		[5, "5/5"],
	]
	for pair in resets:
		panel.refresh(_state(int(pair[0]), "", int(pair[0]) == 5, 10), 10)
		if panel.progress_text() == str(pair[1]):
			progress_checks += 1
		else:
			_failures.append("progress." + str(pair[1]))
	print("CAMPAIGN_PANEL_PROGRESS status=ok checks=%d" % progress_checks)

	var en_rows: PackedStringArray = panel.row_a11y_names()
	var en_rows_ok := en_rows.size() == 5
	for entry in en_rows:
		if not entry.begins_with("Done: ") and not entry.begins_with("Next: ") and not entry.begins_with("Pending: "):
			en_rows_ok = false
	_check(en_rows_ok, "en.row_a11y")

	var en_title := panel.title_text()
	i18n.set_locale("de")
	panel.refresh(_state(2, "well", false, 4), 4)
	var de_mid_rows: PackedStringArray = panel.row_a11y_names()
	var de_mid_ok := (
		de_mid_rows.size() == 5
		and de_mid_rows[2].begins_with("Nächster Schritt: ")
		and de_mid_rows[3].begins_with("Ausstehend: ")
	)
	for entry in de_mid_rows:
		if entry.begins_with("Done: ") or entry.begins_with("Next: ") or entry.begins_with("Pending: "):
			de_mid_ok = false
	_check(de_mid_ok, "de.mid_row_a11y")
	panel.refresh(_state(5, "", true, 10), 10)
	_check(panel.title_text() == "Erste Siedlung" and panel.title_text() != en_title, "de.title")
	_check(not panel.accessibility_description.contains("Settlement founded"), "de.a11y")
	var de_rows: PackedStringArray = panel.row_a11y_names()
	var de_rows_ok := de_rows.size() == 5 and de_rows[0].begins_with("Erledigt: ")
	for entry in de_rows:
		if entry.begins_with("Done: ") or entry.begins_with("Next: ") or entry.begins_with("Pending: "):
			de_rows_ok = false
	_check(de_rows_ok, "de.row_a11y")

	var hint_checks := 0
	i18n.set_locale("en")
	panel.refresh(_state(0, "lumber_camp", false, 0), 0)
	if panel.step_hint_visible() and panel.step_hint_text() == "Select a job building and press I to add a lumberjack.":
		hint_checks += 1
	else:
		_failures.append("hint.en")
	panel.refresh(_state(5, "", true, 10), 10)
	if not panel.step_hint_visible() and panel.step_hint_a11y_description() == "":
		hint_checks += 1
	else:
		_failures.append("hint.hidden")
	i18n.set_locale("de")
	panel.refresh(_state(0, "lumber_camp", false, 0), 0)
	if panel.step_hint_text().contains("Holzfäller"):
		hint_checks += 1
	else:
		_failures.append("hint.de")
	if not panel.step_hint_a11y_name().is_empty() and panel.step_hint_a11y_name().length() <= 80 and panel.step_hint_a11y_description().length() <= 160:
		hint_checks += 1
	else:
		_failures.append("hint.a11y")
	if panel.step_hint_input_ignored():
		hint_checks += 1
	else:
		_failures.append("hint.input")
	print("CAMPAIGN_PANEL_HINT status=ok checks=%d" % hint_checks)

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
