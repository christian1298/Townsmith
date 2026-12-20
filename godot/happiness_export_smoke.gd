extends Control

## Headless contract for F1 Happiness breakdown Copy and Export TSV.
##
## Covers the full modeled 18-factor list independent of accordion expansion
## and payload order; localized schema columns; exact/diagnostic values,
## weights, signed contributions, statuses, remediation, advisor, reasons and
## missing-field fallbacks; TSV escaping; atomic export/overwrite/directory
## target/write failure; 1,024-row and 1 MiB bounds; empty/unavailable/closed
## refusals; focusable Copy/Export actions, focus preservation, keyboard and
## pad/world routing; EN/DE/pseudo labels and bounded a11y; and read-only
## panel/world state, checksums, and save bytes.
##
## Prints:
##   HAPPINESS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##   HAPPINESS_EXPORT_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const HappinessBreakdownPanel = preload("res://happiness_breakdown_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const SEED := 2026
const FACTOR_IDS := [
	"budget", "clinic", "commute", "condition", "employment", "fire", "food",
	"health", "housing", "land_value", "police", "power_service", "rest",
	"safety", "school", "taxes", "water", "water_service",
]
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _factor(
	id: String, group: String, exact: bool, available: bool, label: String,
	unit: String, value, weight, contribution, status: String,
	reason: String = "", reason_key: String = "", reason_label: String = "",
	remediation_key: String = "", remediation: String = "",
	advisor_code: String = ""
) -> Dictionary:
	var row := {
		"id": id,
		"group": group,
		"exact": exact,
		"available": available,
		"label_key": "base.ui.happiness.factor.%s" % id,
		"label": label,
		"unit": unit,
		"weight": weight,
		"status": status,
		"advisor_code": advisor_code,
	}
	if value != null:
		row["value"] = value
	if contribution != null:
		row["contribution"] = contribution
	if not reason.is_empty():
		row["reason"] = reason
	if not reason_key.is_empty():
		row["reason_key"] = reason_key
	if not reason_label.is_empty():
		row["reason_label"] = reason_label
	if not remediation_key.is_empty():
		row["remediation_key"] = remediation_key
	if not remediation.is_empty():
		row["remediation"] = remediation
	return row


func _full_payload() -> Dictionary:
	return {
		"ok": true,
		"seed": SEED,
		"available": true,
		"empty": false,
		"population": 100,
		"households": 40,
		"happiness": 0.65,
		"contribution_sum": 0.65,
		"reconcile_delta": 0.0,
		"reconcile": true,
		"reconcile_tolerance": 0.0001,
		"factor_count": 18,
		"exact_count": 5,
		"diagnostic_count": 13,
		"top_driver_id": "employment",
		"top_driver": _factor(
			"employment", "work", true, true, "Employment", "share",
			0.9, 0.25, 0.225, "good", "", "", "", "", "",
			"city.unemployment"
		),
		"factors": [
			_factor("budget", "finance", false, true, "Budget", "currency_per_day",
				120.0, 0.0, 0.0, "good", "", "", "", "", "", "city.budget_deficit"),
			_factor("clinic", "services", false, true, "Clinic coverage", "share",
				0.9, 0.0, 0.0, "good", "", "", "", "", "", "city.clinic_shortage"),
			_factor("commute", "work", true, true, "Commute", "m",
				120.0, 0.15, 0.125, "good", "", "", "", "", "", "city.long_commutes"),
			_factor("condition", "condition", false, true, "Building condition", "share",
				0.75, 0.0, 0.0, "neutral", "", "", "", "", "", ""),
			_factor("employment", "work", true, true, "Employment", "share",
				0.9, 0.25, 0.225, "good", "", "", "", "", "", "city.unemployment"),
			_factor("fire", "services", false, true, "Fire coverage", "share",
				0.8, 0.0, 0.0, "good", "", "", "", "", "", "city.fire_shortage"),
			_factor("food", "needs", true, true, "Food", "share",
				0.8, 0.2, 0.16, "good", "", "", "", "", "", "city.food_shortage"),
			_factor("health", "health", false, true, "Sick share", "share",
				0.05, 0.0, 0.0, "good", "", "", "", "", "", "city.clinic_shortage"),
			_factor("housing", "housing", false, true, "Housing occupancy", "share",
				0.95, 0.0, 0.0, "good", "", "", "", "", "", "city.vacant_homes"),
			_factor("land_value", "land", false, true, "Land value", "multiplier",
				1.5, 0.0, 0.0, "good", "", "", "", "", "", ""),
			_factor("police", "services", false, true, "Police coverage", "share",
				0.7, 0.0, 0.0, "neutral", "", "", "", "", "", "city.police_shortage"),
			_factor("power_service", "utilities", false, true, "Power coverage", "share",
				0.9, 0.0, 0.0, "good", "", "", "", "", "", "city.power_shortage"),
			_factor("rest", "needs", true, true, "Rest", "share",
				0.5, 0.2, 0.10, "neutral", "", "", "", "", "", "city.power_shortage"),
			_factor("safety", "safety", false, true, "Crime safety", "share",
				0.9, 0.0, 0.0, "good", "", "", "", "", "", "city.police_shortage"),
			_factor("school", "services", false, true, "School coverage", "share",
				0.8, 0.0, 0.0, "good", "", "", "", "", "", "city.school_shortage"),
			_factor("taxes", "finance", false, true, "Resident tax", "currency_per_day",
				-4.0, 0.0, 0.0, "neutral", "", "", "", "", "", ""),
			_factor("water", "needs", true, true, "Water", "share",
				0.2, 0.2, 0.04, "bad", "", "", "",
				"base.ui.happiness.action.water", "Build water sites",
				"city.water_shortage"),
			_factor("water_service", "utilities", false, false, "Water coverage", "share",
				null, 0.0, null, "unavailable", "utilities_closed",
				"base.ui.happiness.reason.utilities_closed",
				"Utilities unavailable.", "", "", "city.water_shortage"),
		],
	}


func _shuffled_payload() -> Dictionary:
	var payload := _full_payload()
	var factors: Array = payload.get("factors", [])
	factors.reverse()
	return payload


func _row_by_id(rows: Array, id: String) -> Array:
	for row in rows:
		var cells: Array = row
		if cells.size() > 1 and str(cells[1]) == id:
			return cells
	return []


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var base := ProjectSettings.globalize_path(
		"user://happiness_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	MenuSettings.apply_reduced_motion(true)
	var i18n = WorldI18n.new("en")
	var panel = HappinessBreakdownPanel.new()
	panel.name = "HappinessExportPanel"
	panel.custom_minimum_size = Vector2(520.0, 900.0)
	panel.size = Vector2(520.0, 900.0)
	add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	var export_dir := base.path_join("exports")
	panel.set_export_dir(export_dir)
	var export_abs := ProjectSettings.globalize_path(panel.export_path())
	export_ok = _check(panel.export_filename() == "happiness_breakdown.tsv",
		"path.filename") and export_ok
	export_ok = _check(panel.export_path() == export_dir.path_join("happiness_breakdown.tsv"),
		"path.isolated") and export_ok
	export_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.defaults"
	) and export_ok

	# --- populated model: full 18 rows in deterministic model order ---------
	var payload := _full_payload()
	var state_before := JSON.stringify(panel.refresh(payload))
	await get_tree().process_frame
	full_ok = _check(panel.factor_count() == 18, "full.factor_count") and full_ok
	full_ok = _check(panel.actions_visible() and panel.actions_enabled(),
		"full.actions_visible") and full_ok
	full_ok = _check(panel.copy_button().focus_mode == Control.FOCUS_ALL
		and panel.export_button().focus_mode == Control.FOCUS_ALL,
		"full.actions_focus_mode") and full_ok
	var rows: Array = panel.export_rows()
	var columns: Array = panel.export_columns()
	full_ok = _check(rows.size() == 18, "full.rows_count") and full_ok
	full_ok = _check(columns.size() == 16, "full.columns_count") and full_ok
	var ids: Array = []
	for row in rows:
		ids.append(str((row as Array)[1]))
	full_ok = _check(ids == FACTOR_IDS, "full.model_order") and full_ok

	# Exact contributor row keeps localized value, weight, signed contribution,
	# status, remediation, and advisor.
	var water_row := _row_by_id(rows, "water")
	full_ok = _check(str(water_row[0]) == "City" and str(water_row[1]) == "water"
		and str(water_row[2]) == "Needs" and str(water_row[3]) == "Water"
		and str(water_row[4]) == "Exact" and str(water_row[5]) == "share"
		and str(water_row[6]) == "20%" and str(water_row[7]) == "20.0"
		and str(water_row[8]) == "+4.0" and str(water_row[9]) == "Bad"
		and str(water_row[10]) == "Yes" and str(water_row[11]) == "—"
		and str(water_row[12]) == "Build water sites"
		and str(water_row[13]) == "city.water_shortage"
		and str(water_row[14]) == "Water shortage"
		and str(water_row[15]) == "—", "full.water_exact_row") and full_ok
	var commute_row := _row_by_id(rows, "commute")
	full_ok = _check(str(commute_row[6]) == "120 m"
		and str(commute_row[7]) == "15.0" and str(commute_row[8]) == "+12.5",
		"full.commute_units") and full_ok
	var tax_row := _row_by_id(rows, "taxes")
	full_ok = _check(str(tax_row[6]) == "-4/day" and str(tax_row[7]) == "0.0"
		and str(tax_row[8]) == "0.0" and str(tax_row[4]) == "Diagnostic",
		"full.tax_diagnostic") and full_ok
	var land_row := _row_by_id(rows, "land_value")
	full_ok = _check(str(land_row[6]) == "1.50×", "full.land_multiplier") and full_ok

	# Unavailable row: explicit dash + reason, never a fabricated zero.
	var missing_water := _row_by_id(rows, "water_service")
	full_ok = _check(str(missing_water[4]) == "Diagnostic"
		and str(missing_water[6]) == "—" and str(missing_water[7]) == "0.0"
		and str(missing_water[8]) == "—" and str(missing_water[9]) == "Unavailable"
		and str(missing_water[10]) == "No"
		and str(missing_water[11]) == "Utilities unavailable."
		and str(missing_water[13]) == "city.water_shortage"
		and str(missing_water[14]) == "Water shortage"
		and str(missing_water[15]).contains("Value unavailable.")
		and str(missing_water[15]).contains("Contribution unavailable.")
		and not str(missing_water[6]).contains("0%"), "full.unavailable_row") and full_ok

	var text_before := panel.export_text()
	var summary_expected := (
		"# Happiness breakdown — Happiness: 65% · 18 factors · 5 scored · 13 diagnostic\n"
		+ "# Top driver: Employment +22.5 pts · 100 residents · 40 households\n"
		+ "# Contribution sum +65.0 pts · delta 0.0 pts · tolerance 0.01 pts · reconciled\n"
		+ "Scope\tID\tGroup\tName\tType\tUnit\tValue\tWeight (pts)\tContribution (pts)\tStatus\tAvailable\tReason\tRemediation\tAdvisor code\tAdvisor\tMissing\n"
	)
	full_ok = _check(text_before.begins_with(summary_expected), "full.summary_header") and full_ok
	full_ok = _check(text_before.ends_with("\n")
		and not text_before.contains("\r")
		and text_before.count("\n") == 3 + 1 + 18,
		"full.line_shape") and full_ok

	# Accordion expansion and payload order never change exported text.
	panel.toggle("water")
	panel.toggle("employment")
	full_ok = _check(panel.export_text() == text_before, "full.expansion_independent") and full_ok
	panel.refresh(_shuffled_payload())
	full_ok = _check(panel.export_text() == text_before, "full.payload_order_independent") and full_ok
	full_ok = _check(JSON.stringify(panel.export_rows()) == JSON.stringify(rows),
		"full.rows_order_independent") and full_ok

	# --- copy: exact full TSV, headless fallback status, read-only ----------
	panel.refresh(payload)
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_happiness()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(bool(copy_result.get("ok", false))
		and int(copy_result.get("rows", -1)) == 18
		and str(copy_result.get("text", "")) == text_before
		and panel.last_copied_text() == text_before, "copy.text") and copy_ok
	copy_ok = _check(str(copy_result.get("status", "")) == "unavailable"
		and not bool(copy_result.get("written", true))
		and not bool(copy_result.get("clipboard", true))
		and str(copy_result.get("reason", "")) == "headless"
		and DisplayServer.get_name() == "headless", "copy.headless_fallback") and copy_ok
	copy_ok = _check(panel.status_text()
		== "Clipboard unavailable; 18 happiness factor rows recorded."
		and panel.status_visible()
		and panel.last_announcement_kind() == "copy"
		and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
		and panel.live_label().accessibility_live == 1,
		"copy.status") and copy_ok
	panel.focus_copy()
	var ctrl_before: int = panel.copy_requests()
	copy_ok = _check(panel.handle_key(KEY_C, false, true)
		and panel.copy_requests() == ctrl_before + 1, "copy.ctrl_c") and copy_ok
	copy_ok = _check(JSON.stringify(panel.refresh(payload)) == state_before,
		"copy.state_unchanged") and copy_ok

	# --- export: atomic, deterministic overwrite, directory target ----------
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_happiness()
	export_ok = _check(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _check(bool(exported.get("ok", false))
		and str(exported.get("status", "")) == "exported"
		and bool(exported.get("written", false))
		and int(exported.get("rows", -1)) == 18
		and str(exported.get("path", "")) == export_abs
		and str(exported.get("text", "")) == text_before
		and int(exported.get("bytes", -1)) == text_before.to_utf8_buffer().size(),
		"export.result") and export_ok
	export_ok = _check(FileAccess.file_exists(export_abs)
		and FileAccess.get_file_as_string(export_abs) == text_before
		and not FileAccess.file_exists(export_abs + ".tmp"), "export.file") and export_ok
	export_ok = _check(panel.status_text()
		== "Exported 18 happiness factor rows to happiness_breakdown.tsv."
		and panel.last_announcement_kind() == "export"
		and panel.last_exported_text() == text_before
		and panel.last_export_path() == export_abs, "export.status") and export_ok
	_write_text(export_abs, "OLD\n")
	var overwrite: Dictionary = panel.export_happiness()
	export_ok = _check(bool(overwrite.get("ok", false))
		and FileAccess.get_file_as_string(export_abs) == text_before
		and not FileAccess.file_exists(export_abs + ".tmp"), "export.overwrite") and export_ok
	var dir_target: Dictionary = panel.export_happiness(export_dir + "/")
	export_ok = _check(bool(dir_target.get("ok", false))
		and str(dir_target.get("file", "")) == export_dir.path_join("happiness_breakdown.tsv")
		and FileAccess.get_file_as_string(export_abs) == text_before,
		"export.dir_target") and export_ok
	var nested := base.path_join("nested").path_join("deep").path_join("out.tsv")
	var nested_result: Dictionary = panel.export_happiness(nested)
	export_ok = _check(bool(nested_result.get("ok", false))
		and FileAccess.get_file_as_string(nested) == text_before
		and not FileAccess.file_exists(nested + ".tmp"), "export.nested") and export_ok
	export_ok = _check(JSON.stringify(panel.refresh(payload)) == state_before,
		"export.state_unchanged") and export_ok

	# --- TSV escaping: quotes, tabs, CR/LF --------------------------------
	var escaped_direct: String = panel.tsv_escape("Quote \"q\"\ttab\nline")
	escape_ok = _check(escaped_direct == "\"Quote \"\"q\"\"\ttab\nline\"",
		"escape.direct") and escape_ok
	var escaped_table: String = panel.format_tsv(
		["A", "B"],
		[["x\ty", "he said \"hi\""], ["l1\nl2", "z"]]
	)
	escape_ok = _check(escaped_table
		== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.table") and escape_ok
	var special := _full_payload()
	for item in special.get("factors", []):
		if item is Dictionary and str(item.get("id", "")) == "water_service":
			item.erase("reason_key")
			item.erase("reason_label")
			item["reason"] = "utilities\t\"q\"\nline"
			item["advisor_code"] = "code\t\"z\""
			item["remediation"] = "fix\t\"x\"\nline"
	panel.refresh(special)
	var special_text: String = panel.export_text()
	var special_row := _row_by_id(panel.export_rows(), "water_service")
	escape_ok = _check(str(special_row[11]) == "utilities\t\"q\"\nline"
		and str(special_row[12]) == "fix\t\"x\"\nline"
		and str(special_row[13]) == "code\t\"z\""
		and special_text.contains(panel.tsv_escape(str(special_row[11])))
		and special_text.contains(panel.tsv_escape(str(special_row[12])))
		and special_text.contains(panel.tsv_escape(str(special_row[13]))),
		"escape.exported_cells") and escape_ok

	# --- absent fields/reasons and synthesized unavailable rows -----------
	var partial := _full_payload()
	var partial_factors: Array = partial.get("factors", [])
	var kept: Array = []
	for item in partial_factors:
		if not (item is Dictionary):
			continue
		var factor: Dictionary = item
		var id := str(factor.get("id", ""))
		if id == "taxes":
			continue
		if id == "food":
			for key in ["group", "exact", "unit", "value", "weight",
					"contribution", "status"]:
				factor.erase(key)
		if id == "rest":
			factor["value"] = INF
		kept.append(factor)
	partial["factors"] = kept
	panel.refresh(partial)
	var partial_rows: Array = panel.export_rows()
	var food_row := _row_by_id(partial_rows, "food")
	absent_ok = _check(partial_rows.size() == 18, "absent.rows_count") and absent_ok
	absent_ok = _check(str(food_row[2]) == "—" and str(food_row[4]) == "—"
		and str(food_row[5]) == "—" and str(food_row[6]) == "—"
		and str(food_row[7]) == "—" and str(food_row[8]) == "—"
		and str(food_row[9]) == "—" and str(food_row[10]) == "Yes",
		"absent.food_dashes") and absent_ok
	var food_missing := str(food_row[15])
	absent_ok = _check(food_missing.contains("Factor group unavailable.")
		and food_missing.contains("Factor type unavailable.")
		and food_missing.contains("Unit unavailable.")
		and food_missing.contains("Value unavailable.")
		and food_missing.contains("Weight unavailable.")
		and food_missing.contains("Contribution unavailable.")
		and food_missing.contains("Status unavailable."), "absent.food_reasons") and absent_ok
	absent_ok = _check(not str(food_row[6]).contains("0%")
		and not str(food_row[7]).contains("0.0"), "absent.no_fake_zero") and absent_ok
	var rest_row := _row_by_id(partial_rows, "rest")
	absent_ok = _check(str(rest_row[6]) == "—"
		and str(rest_row[15]).contains("Value unavailable."), "absent.nonfinite") and absent_ok
	var tax_missing_row := _row_by_id(partial_rows, "taxes")
	absent_ok = _check(not tax_missing_row.is_empty()
		and str(tax_missing_row[0]) == "City" and str(tax_missing_row[1]) == "taxes"
		and str(tax_missing_row[2]) == "—" and str(tax_missing_row[4]) == "—"
		and str(tax_missing_row[5]) == "—" and str(tax_missing_row[6]) == "—"
		and str(tax_missing_row[9]) == "—"
		and str(tax_missing_row[10]) == "No"
		and str(tax_missing_row[11]) == "Unavailable."
		and str(tax_missing_row[15]).contains("Factor group unavailable.")
		and str(tax_missing_row[15]).contains("Status unavailable."),
		"absent.synthesized_row") and absent_ok

	# Missing reason on an unavailable row is named, never silently blank.
	var no_reason := _full_payload()
	for item in no_reason.get("factors", []):
		if item is Dictionary and str(item.get("id", "")) == "water_service":
			item.erase("reason")
			item.erase("reason_key")
			item.erase("reason_label")
	panel.refresh(no_reason)
	var no_reason_row := _row_by_id(panel.export_rows(), "water_service")
	absent_ok = _check(str(no_reason_row[11]) == "—"
		and str(no_reason_row[15]).contains("Reason unavailable."),
		"absent.reason_reason") and absent_ok

	# --- empty / unavailable / closed refusals -----------------------------
	panel.refresh(payload)
	panel.export_happiness()
	var exported_keep := FileAccess.get_file_as_string(export_abs)
	var empty_payload := {
		"ok": true, "seed": SEED, "available": false, "empty": true,
		"empty_reason": "no_residents",
		"reason_key": "base.ui.happiness.reason.no_residents",
		"reason_label": "No residents yet.",
		"factor_count": 18, "exact_count": 5, "diagnostic_count": 13,
		"factors": [],
	}
	panel.refresh(empty_payload)
	empty_ok = _check(not panel.actions_visible()
		and not panel.actions_enabled()
		and panel.copy_button().disabled
		and panel.export_button().disabled, "empty.actions_hidden") and empty_ok
	var empty_copy: Dictionary = panel.copy_happiness()
	empty_ok = _check(not bool(empty_copy.get("ok", true))
		and str(empty_copy.get("status", "")) == "empty"
		and str(empty_copy.get("text", "x")).is_empty()
		and panel.status_text() == "No happiness factors to copy."
		and panel.last_announcement_kind() == "copy", "empty.copy_refusal") and empty_ok
	var empty_export: Dictionary = panel.export_happiness()
	empty_ok = _check(not bool(empty_export.get("ok", true))
		and str(empty_export.get("status", "")) == "empty"
		and str(empty_export.get("error", "")) == "empty"
		and not bool(empty_export.get("written", true))
		and panel.status_text() == "No happiness factors to export."
		and FileAccess.get_file_as_string(export_abs) == exported_keep,
		"empty.export_refusal") and empty_ok
	panel.refresh({})
	empty_ok = _check(not panel.actions_visible(), "unavailable.actions_hidden") and empty_ok
	var unavailable_copy: Dictionary = panel.copy_happiness()
	var unavailable_export: Dictionary = panel.export_happiness(base.path_join("unavailable.tsv"))
	empty_ok = _check(not bool(unavailable_copy.get("ok", true))
		and str(unavailable_copy.get("status", "")) == "unavailable"
		and str(unavailable_export.get("status", "")) == "unavailable"
		and not bool(unavailable_export.get("written", true))
		and not FileAccess.file_exists(base.path_join("unavailable.tsv"))
		and panel.status_text() == "Happiness breakdown unavailable; nothing to export.",
		"unavailable.refusal") and empty_ok
	panel.refresh(payload)
	panel.visible = false
	empty_ok = _check(not panel.actions_visible()
		and not panel.actions_enabled(), "closed.actions_hidden") and empty_ok
	var closed_copy: Dictionary = panel.copy_happiness()
	var closed_export: Dictionary = panel.export_happiness(base.path_join("closed.tsv"))
	empty_ok = _check(not bool(closed_copy.get("ok", true))
		and str(closed_copy.get("status", "")) == "closed"
		and str(closed_export.get("status", "")) == "closed"
		and not bool(closed_export.get("written", true))
		and not FileAccess.file_exists(base.path_join("closed.tsv"))
		and panel.status_text() == "Happiness breakdown closed; nothing to export.",
		"closed.refusal") and empty_ok
	panel.visible = true
	panel.refresh(payload)
	await get_tree().process_frame
	empty_ok = _check(panel.actions_visible() and panel.actions_enabled(),
		"closed.restored") and empty_ok

	# --- bounds and write-failure refusals ---------------------------------
	panel.refresh(payload)
	panel.export_happiness()
	var baseline_file := FileAccess.get_file_as_string(export_abs)
	bounds_ok = _check(baseline_file == panel.export_text(), "bounds.baseline") and bounds_ok
	panel.set_export_bounds(17, 0)
	var row_refused: Dictionary = panel.export_happiness()
	bounds_ok = _check(not bool(row_refused.get("ok", true))
		and str(row_refused.get("status", "")) == "too_large"
		and str(row_refused.get("error", "")) == "too_large"
		and not bool(row_refused.get("written", true))
		and panel.status_text() == "Happiness breakdown too large to export."
		and FileAccess.get_file_as_string(export_abs) == baseline_file,
		"bounds.rows") and bounds_ok
	panel.set_export_bounds(0, 32)
	var byte_refused: Dictionary = panel.export_happiness()
	bounds_ok = _check(not bool(byte_refused.get("ok", true))
		and str(byte_refused.get("status", "")) == "too_large"
		and FileAccess.get_file_as_string(export_abs) == baseline_file,
		"bounds.bytes") and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(panel.export_limits().get("rows", -1) == 1024
		and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore") and bounds_ok
	var blocker := base.path_join("blocker")
	_write_text(blocker, "not a directory")
	var failure_target := blocker.path_join("out.tsv")
	var failed: Dictionary = panel.export_happiness(failure_target)
	bounds_ok = _check(not bool(failed.get("ok", true))
		and str(failed.get("status", "")) == "failed"
		and not str(failed.get("error", "")).is_empty()
		and not bool(failed.get("written", true))
		and panel.status_text().begins_with("Export failed:")
		and panel.status_text().length() <= A11Y_STATUS_LIMIT
		and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
		and not FileAccess.file_exists(failure_target)
		and not FileAccess.file_exists(failure_target + ".tmp"),
		"bounds.failure") and bounds_ok

	# --- focus, pad, keyboard and focus preservation -----------------------
	panel.refresh(payload)
	await get_tree().process_frame
	var children_before := panel.get_child_count()
	for row in panel.rows():
		row.release_focus()
	panel.copy_button().release_focus()
	panel.export_button().release_focus()
	focus_ok = _check(panel.focus_copy() and panel.focused_action() == "copy"
		and panel.has_action_focus() and panel.has_control_focus()
		and not panel.has_row_focus(), "focus.copy") and focus_ok
	focus_ok = _check(panel.action_focus_neighbors_ok()
		and panel.copy_button().has_theme_stylebox_override("focus")
		and panel.export_button().has_theme_stylebox_override("focus"),
		"focus.neighbors") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_RIGHT)
		and panel.focused_action() == "export", "focus.key_right") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_LEFT)
		and panel.focused_action() == "copy", "focus.key_left") and focus_ok
	var copy_req: int = panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_ENTER)
		and panel.copy_requests() == copy_req + 1, "focus.enter_copy") and focus_ok
	panel.focus_export()
	var export_req: int = panel.export_requests()
	focus_ok = _check(panel.handle_key(KEY_SPACE)
		and panel.export_requests() == export_req + 1, "focus.space_export") and focus_ok
	export_req = panel.export_requests()
	focus_ok = _check(panel.handle_key(KEY_A)
		and panel.export_requests() == export_req + 1, "focus.a_export") and focus_ok
	panel.focus_copy()
	copy_req = panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_C, false, true)
		and panel.copy_requests() == copy_req + 1, "focus.ctrl_c") and focus_ok
	pad_ok = _check(panel.handle_pad("ui_right")
		and panel.focused_action() == "export", "pad.action_right") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_left")
		and panel.focused_action() == "copy", "pad.action_left") and pad_ok
	copy_req = panel.copy_requests()
	pad_ok = _check(panel.handle_pad("ui_accept")
		and panel.copy_requests() == copy_req + 1, "pad.action_accept") and pad_ok
	pad_ok = _check(not panel.handle_pad("ui_cancel"),
		"pad.action_cancel_passthrough") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_up") and panel.has_row_focus()
		and panel.focused_index() == panel.rows().size() - 1,
		"pad.action_up_to_row") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"pad.action_down_to_row") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_up") and panel.focused_index() == panel.rows().size() - 1,
		"pad.row_up_wrap") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"pad.row_down_wrap") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_accept") and panel.is_expanded("budget"),
		"pad.row_accept_expand") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_accept") and not panel.is_expanded("budget"),
		"pad.row_accept_collapse") and pad_ok
	focus_ok = _check(panel.focus_export(), "focus.export_again") and focus_ok
	panel.refresh(payload)
	focus_ok = _check(panel.focused_action() == "export",
		"focus.preserved_on_refresh") and focus_ok
	panel.refresh(empty_payload)
	focus_ok = _check(not panel.has_action_focus()
		and not panel.actions_visible(), "focus.released_on_empty") and focus_ok
	panel.refresh(payload)
	for _index in 20:
		panel.refresh(payload)
	focus_ok = _check(panel.get_child_count() == children_before,
		"focus.no_new_nodes") and focus_ok
	panel.reveal()
	focus_ok = _check(panel.last_reveal_instant()
		and not UiMotion.is_active(panel), "focus.reduced_motion") and focus_ok

	# --- EN / DE / pseudo --------------------------------------------------
	panel.refresh(payload)
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_copy_label := panel.copy_button().text
	var en_export_label := panel.export_button().text
	var en_columns: Array = panel.export_columns()
	var en_text: String = panel.export_text()
	panel.copy_happiness()
	var en_copy_status := panel.status_text()
	panel.export_happiness()
	var en_export_status := panel.status_text()
	i18n_ok = _check(en_columns[0] == "Scope" and en_columns[7] == "Weight (pts)"
		and en_columns[15] == "Missing", "i18n.en_columns") and i18n_ok
	i18n_ok = _check(en_text.begins_with("# Happiness breakdown — Happiness: 65%")
		and en_text.contains("Contribution sum") and not en_text.contains("!base.ui."),
		"i18n.en_export") and i18n_ok

	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(payload)
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	var de_text: String = panel.export_text()
	var de_export: Dictionary = panel.export_happiness()
	panel.copy_happiness()
	var de_copy_status := panel.status_text()
	panel.export_happiness()
	var de_export_status := panel.status_text()
	i18n_ok = _check(panel.copy_button().text == "Kopieren"
		and panel.export_button().text == "TSV exportieren"
		and panel.copy_button().text != en_copy_label
		and panel.export_button().text != en_export_label,
		"i18n.de_labels") and i18n_ok
	i18n_ok = _check(panel.export_columns() != en_columns
		and panel.export_columns()[0] == "Bereich"
		and panel.export_columns()[7] == "Gewicht (Pkt.)"
		and str(de_export.get("text", "")) == de_text
		and de_text.begins_with("# Zufriedenheitsanalyse — Zufriedenheit: 65%")
		and de_text.contains("Beitragssumme") and de_text.contains("abgeglichen")
		and de_text.contains("Stadt\twater\tBedürfnisse\tWasser")
		and de_text.contains("Nicht verfügbar")
		and not de_text.contains("!base.ui."), "i18n.de_export") and i18n_ok
	i18n_ok = _check(de_copy_status != en_copy_status
		and de_export_status != en_export_status
		and de_copy_status.length() <= A11Y_STATUS_LIMIT
		and de_export_status.length() <= A11Y_STATUS_LIMIT
		and not panel.status_text().contains("!base.ui."), "i18n.de_status") and i18n_ok
	for key in ["copy", "copy_desc", "export", "export_desc", "status"]:
		var value := str(de_snapshot.get(key, ""))
		i18n_ok = _check(not value.is_empty() and not value.contains("!base.ui.")
			and value.length() <= (A11Y_NAME_LIMIT if key in ["copy", "export", "status"] else A11Y_DESCRIPTION_LIMIT),
			"i18n.de_a11y_%s" % key) and i18n_ok
	i18n_ok = _check(str(de_snapshot.get("copy", "")) != str(en_snapshot.get("copy", ""))
		and str(de_snapshot.get("copy_desc", "")) != str(en_snapshot.get("copy_desc", ""))
		and str(de_snapshot.get("export_desc", "")) != str(en_snapshot.get("export_desc", "")),
		"i18n.de_a11y_diff") and i18n_ok

	# Pseudo expansion: every new happiness key stays bounded after expansion.
	i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.happiness."):
			pseudo_table[str(key)] = _pseudo_text(str(en_table[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(payload)
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_copy: Dictionary = panel.copy_happiness()
	var pseudo_status := panel.status_text()
	var pseudo_export: Dictionary = panel.export_happiness()
	var pseudo_text := FileAccess.get_file_as_string(export_abs)
	i18n_ok = _check(panel.copy_button().text.contains("«")
		and panel.export_button().text.contains("«")
		and not panel.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels") and i18n_ok
	i18n_ok = _check(str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
		and str(pseudo_snapshot.get("copy_desc", "")).length() <= A11Y_DESCRIPTION_LIMIT
		and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
		and str(pseudo_snapshot.get("export_desc", "")).length() <= A11Y_DESCRIPTION_LIMIT
		and str(pseudo_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT
		and pseudo_status.length() <= A11Y_STATUS_LIMIT
		and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
		and panel.live_label().text.length() <= A11Y_LIVE_LIMIT
		and str((pseudo_snapshot.get("live", {}) as Dictionary).get("name", "")).length()
			<= A11Y_NAME_LIMIT
		and str((pseudo_snapshot.get("live", {}) as Dictionary).get("description", "")).length()
			<= A11Y_DESCRIPTION_LIMIT,
		"i18n.pseudo_bounds") and i18n_ok
	var pseudo_rows_ok := true
	for key in FACTOR_IDS:
		pseudo_rows_ok = pseudo_rows_ok \
			and panel.row_a11y_name(key).length() <= A11Y_NAME_LIMIT \
			and panel.row_a11y_description(key).length() <= A11Y_DESCRIPTION_LIMIT
	i18n_ok = _check(pseudo_rows_ok, "i18n.pseudo_rows") and i18n_ok
	i18n_ok = _check(bool(pseudo_copy.get("ok", false))
		and bool(pseudo_export.get("ok", false))
		and pseudo_text == str(pseudo_copy.get("text", ""))
		and pseudo_text == panel.export_text()
		and not pseudo_text.contains("!base.ui."), "i18n.pseudo_export") and i18n_ok
	i18n.set_override_table({})
	panel.configure(i18n)
	panel.refresh(payload)
	panel.copy_happiness()
	panel.export_happiness()
	await get_tree().process_frame

	# --- real F1 dashboard wiring: pad, keyboard, photo, readonly ----------
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var road_added: Dictionary = world._add_road(180, 125, 200, 125)
	pad_ok = _check(bool(road_added.get("ok", false)), "world.road_fixture") and pad_ok
	var world_dir := base.path_join("world_exports")
	DirAccess.make_dir_recursive_absolute(world_dir)
	var save_base := base.path_join("world_save")
	DirAccess.make_dir_recursive_absolute(save_base)
	var before_checks: Dictionary = _checksums(world)
	var save_before_path := save_base.path_join("before.json")
	var saved_before: Dictionary = world.core.world_save(save_before_path)
	pad_ok = _check(bool(saved_before.get("ok", false)), "world.save_before") and pad_ok
	var before_bytes := FileAccess.get_file_as_string(save_before_path)
	if not world.dashboard_visible:
		world._toggle_dashboard()
	await get_tree().process_frame
	pad_ok = _check(world.dashboard_visible, "world.dashboard_open") and pad_ok
	var world_panel = world.happiness_panel
	pad_ok = _check(world_panel != null, "world.panel") and pad_ok
	if world_panel != null:
		world_panel.set_export_dir(world_dir)
		world_panel.refresh(payload)
		await get_tree().process_frame
		pad_ok = _check(world_panel.actions_visible()
			and world_panel.actions_enabled(), "world.actions_visible") and pad_ok
		# Existing Budget -> Happiness -> next-section row chain is unchanged.
		pad_ok = _check(world.budget_panel.focus_last(), "world.budget_last") and pad_ok
		world._dispatch_gamepad("ui_down")
		pad_ok = _check(world_panel.focused_index() == 0,
			"world.budget_down_happiness") and pad_ok
		world._dispatch_gamepad("ui_up")
		pad_ok = _check(world.budget_panel.focused_index()
			== world.budget_panel.rows().size() - 1,
			"world.happiness_up_budget") and pad_ok
		world._dispatch_gamepad("ui_down")
		pad_ok = _check(world_panel.focused_index() == 0,
			"world.reenter_happiness") and pad_ok
		# Row activation/expansion and Esc close behavior stay unchanged.
		world._dispatch_gamepad("ui_accept")
		pad_ok = _check(world_panel.is_expanded("budget"),
			"world.row_accept_expand") and pad_ok
		world._dispatch_gamepad("ui_accept")
		pad_ok = _check(not world_panel.is_expanded("budget"),
			"world.row_accept_collapse") and pad_ok
		var world_copy_req: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(world_panel.copy_requests() == world_copy_req + 1
			and world_panel.last_copied_text() == world_panel.export_text(),
			"world.ctrl_c_row_copy") and pad_ok
		# Action focus keyboard activation/switch and Ctrl+C.
		pad_ok = _check(world_panel.focus_copy(), "world.focus_copy") and pad_ok
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_ENTER))
		pad_ok = _check(world_panel.copy_requests() == world_copy_req + 1,
			"world.enter_copy") and pad_ok
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(world_panel.copy_requests() == world_copy_req + 1,
			"world.ctrl_c_action_copy") and pad_ok
		pad_ok = _check(world_panel.focus_export(), "world.focus_export") and pad_ok
		var world_export_req: int = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(world_panel.export_requests() == world_export_req + 1,
			"world.space_export") and pad_ok
		world_export_req = world_panel.export_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(world_panel.export_requests() == world_export_req + 1,
			"world.a_export") and pad_ok
		pad_ok = _check(world_panel.focus_export()
			and world._dispatch_gamepad("ui_left")
			and world_panel.focused_action() == "copy",
			"world.pad_action_switch") and pad_ok
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(world_panel.copy_requests() == world_copy_req + 1,
			"world.action_left_a_copy") and pad_ok
		world._dispatch_gamepad("ui_right")
		pad_ok = _check(world_panel.focused_action() == "export",
			"world.pad_action_right") and pad_ok
		world_export_req = world_panel.export_requests()
		world._dispatch_gamepad("ui_accept")
		pad_ok = _check(world_panel.export_requests() == world_export_req + 1,
			"world.pad_action_accept") and pad_ok
		pad_ok = _check(world._dispatch_gamepad("ui_up")
			and world_panel.has_row_focus()
			and world_panel.focused_index() == world_panel.rows().size() - 1,
			"world.action_up_to_row") and pad_ok
		# Focus survives a populated refresh and releases when empty.
		world_panel.focus_export()
		world_panel.refresh(payload)
		pad_ok = _check(world_panel.focused_action() == "export",
			"world.action_focus_refresh") and pad_ok
		# Photo mode hides and refuses without mutating world state.
		var world_file := world_dir.path_join("happiness_breakdown.tsv")
		if FileAccess.file_exists(world_file):
			DirAccess.remove_absolute(world_file)
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_enter") and pad_ok
		pad_ok = _check(not world_panel.is_visible_in_tree()
			and not world_panel.actions_visible()
			and not world_panel.actions_enabled()
			and world_panel.copy_button().disabled
			and world_panel.export_button().disabled, "world.photo_hidden") and pad_ok
		var photo_copy: Dictionary = world_panel.copy_happiness()
		var photo_export: Dictionary = world_panel.export_happiness()
		pad_ok = _check(not bool(photo_copy.get("ok", true))
			and str(photo_copy.get("status", "")) == "closed"
			and not bool(photo_export.get("ok", true))
			and str(photo_export.get("status", "")) == "closed"
			and not FileAccess.file_exists(world_file),
			"world.photo_refuses") and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_exit") and pad_ok
		pad_ok = _check(world_panel.is_visible_in_tree()
			and world_panel.actions_visible()
			and world_panel.actions_enabled()
			and not world_panel.copy_button().disabled
			and not world_panel.export_button().disabled, "world.photo_restored") and pad_ok
		pad_ok = _check(world_panel.focus_first(), "world.photo_refocus_row") and pad_ok
		world._dispatch_gamepad("ui_cancel")
		pad_ok = _check(not world.dashboard_visible, "world.pad_cancel_closes") and pad_ok
		world._toggle_dashboard()
		await get_tree().process_frame
		pad_ok = _check(world.dashboard_visible, "world.reopen") and pad_ok
		var before_esc: Dictionary = _checksums(world)
		world._unhandled_input(_key(KEY_ESCAPE))
		pad_ok = _check(not world.dashboard_visible, "world.esc_closes") and pad_ok
		readonly_ok = _check(_checksums(world) == before_esc, "readonly.esc") and readonly_ok
		world._toggle_dashboard()
		await get_tree().process_frame
	var after_checks: Dictionary = _checksums(world)
	var save_after_path := save_base.path_join("after.json")
	var saved_after: Dictionary = world.core.world_save(save_after_path)
	readonly_ok = _check(before_checks == after_checks,
		"readonly.world_checksums") and readonly_ok
	readonly_ok = _check(bool(saved_after.get("ok", false))
		and before_bytes == FileAccess.get_file_as_string(save_after_path),
		"readonly.world_save_bytes") and readonly_ok
	world.queue_free()
	await get_tree().process_frame

	# Panel copy/export repeated leaves model/state/export bytes deterministic.
	panel.refresh(payload)
	var rows_snapshot := JSON.stringify(panel.export_rows())
	var state_snapshot := JSON.stringify(panel.state())
	for _index in 5:
		panel.copy_happiness()
		panel.export_happiness()
	readonly_ok = _check(JSON.stringify(panel.export_rows()) == rows_snapshot
		and JSON.stringify(panel.state()) == state_snapshot
		and FileAccess.get_file_as_string(export_abs) == panel.export_text(),
		"readonly.panel_deterministic") and readonly_ok
	panel.queue_free()
	await get_tree().process_frame
	_remove_tree(base)
	_report(copy_ok, export_ok, full_ok, escape_ok, absent_ok, empty_ok,
		bounds_ok, focus_ok, pad_ok, i18n_ok, readonly_ok)


func _report(
	copy_ok: bool, export_ok: bool, full_ok: bool, escape_ok: bool,
	absent_ok: bool, empty_ok: bool, bounds_ok: bool, focus_ok: bool,
	pad_ok: bool, i18n_ok: bool, readonly_ok: bool
) -> void:
	var flags := {
		"copy": 1 if copy_ok else 0,
		"export": 1 if export_ok else 0,
		"full": 1 if full_ok else 0,
		"escape": 1 if escape_ok else 0,
		"absent": 1 if absent_ok else 0,
		"empty": 1 if empty_ok else 0,
		"bounds": 1 if bounds_ok else 0,
		"focus": 1 if focus_ok else 0,
		"pad": 1 if pad_ok else 0,
		"i18n": 1 if i18n_ok else 0,
		"readonly": 1 if readonly_ok else 0,
	}
	if _failures.is_empty():
		print(
			"HAPPINESS_EXPORT status=ok checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, flags["copy"], flags["export"], flags["full"],
				flags["escape"], flags["absent"], flags["empty"], flags["bounds"],
				flags["focus"], flags["pad"], flags["i18n"], flags["readonly"],
			]
		)
		print("HAPPINESS_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("HAPPINESS_EXPORT_FAIL %s" % failure)
	print("HAPPINESS_EXPORT status=failed checks=%d" % _checks)
	print("HAPPINESS_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _checksums(world) -> Dictionary:
	var population: Dictionary = world.core.population_state()
	var economy: Dictionary = world.core.economy_state()
	var construction: Dictionary = world.core.construction_sites()
	var health: Dictionary = world.core.health_state()
	var crime: Dictionary = world.core.crime_state()
	var land: Dictionary = world.core.land_value_state()
	return {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(world.core.utilities_checksum()),
		"services": str(world.core.services_checksum()),
		"health": str(health.get("checksum", "")),
		"crime": str(crime.get("checksum", "")),
		"land": str(land.get("checksum", "")),
	}


func _key(code: Key, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _pseudo_text(text: String) -> String:
	var body := ""
	var i := 0
	while i < text.length():
		var ch := text.substr(i, 1)
		if ch == "{":
			var end := text.find("}", i)
			if end >= 0:
				body += text.substr(i, end - i + 1)
				i = end + 1
				continue
		body += str(PSEUDO_ACCENTS.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _remove_tree(path: String) -> void:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		if FileAccess.file_exists(abs_path):
			DirAccess.remove_absolute(abs_path)
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		dir.list_dir_begin()
		var name := dir.get_next()
		while not name.is_empty():
			if name != "." and name != "..":
				var child := abs_path.path_join(name)
				if dir.current_is_dir():
					_remove_tree(child)
				else:
					DirAccess.remove_absolute(child)
			name = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)
