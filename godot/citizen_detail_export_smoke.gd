extends Node

## Headless contract for the read-only citizen detail card Copy / Export TSV
## actions (docs/102 Selected-citizen details).
##
## Drives the real CitizenDetail card and the real world scene:
##   copy    - focusable Copy action, Ctrl+C, click, API copy the full modeled
##             resident card as localized TSV; headless clipboard fallback
##             records exact text and announces bounded polite status
##   export  - focusable Export TSV action and API write atomic deterministic
##             `user://exports/citizen_detail.tsv` (injectable dir); overwrite,
##             directory target, directory-destination refusal, IO failure
##             cleanup, copy == export text
##   full    - all 20 modeled fields in documented fixed order independent of
##             payload key order, UI focus, or row/widget state
##   escape  - tabs, quotes, newlines, carriage returns escape with doubled
##             quotes; LF endings, deterministic trailing newline
##   absent  - absent/invalid/non-finite/negative/wrong-type values render `—`
##             with explicit localized missing reasons; no fabricated zeros/rows
##   empty   - closed/hidden/empty/unavailable cards refuse without writing or
##             clobbering the exported file; actions hide/disable
##   bounds  - 1,024-row / 1 MiB caps and tightened test hooks refuse safely
##   focus   - Copy/Export join the card ring with Focus home/workplace/Close,
##             Left/Right switch, Enter/Space/A/click/Ctrl+C activate, Focus
##             actions and missing-id refusal stay intact, a11y bounds hold
##   pad     - D-pad switches/accepts and never invokes Focus/camera or closes
##   i18n    - exact EN/DE TSV/labels/status with no raw keys; pseudo bounds
##   readonly- copy/export/refresh never touch world stores, save bytes,
##             checksums, focus-request count, or the camera target
##
## Prints:
##   CITIZEN_DETAIL_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const CitizenDetail = preload("res://citizen_detail.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const EXPORT_DIR := "user://citizen_detail_export_smoke_exports"
const FAILURE_DIR := "user://citizen_detail_export_smoke_fail"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EN_COLUMNS := ["Section", "Field", "Value", "Unit/Status", "Reason", "Missing"]
const DE_COLUMNS := ["Bereich", "Feld", "Wert", "Einheit/Status", "Grund", "Fehlt"]

var _checks := 0
var _failures: PackedStringArray = []
var _focus_requests := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _base_state() -> Dictionary:
	return {
		"id": 12,
		"slot": 2,
		"name": "Ada",
		"age_years": 30,
		"absent": false,
		"home": "Cottage (#7)",
		"home_id": 7,
		"workplace": "Workshop",
		"workplace_id": 9,
		"job_slot": 1,
		"industry": "Industry",
		"activity": {"leg": "outbound", "progress": 0.42},
		"needs": {"food": 0.8, "water": 0.55, "rest": 0.3},
		"happiness": 0.75,
		"employed": true,
		"commute_m": 120.0,
		"commute_s": 45.0,
		"missing": {},
		"action_missing": {
			"home": "",
			"workplace": "",
		},
	}


func _expected_rows_en() -> Array:
	return [
		["Identity", "Resident ID", "12", "ID", "", "No"],
		["Identity", "Name", "Ada", "", "", "No"],
		["Identity", "Age", "30", "years", "", "No"],
		["Identity", "Resident slot", "2", "slot", "", "No"],
		["Identity", "State", "Present", "Status", "", "No"],
		["Identity", "Employment", "Employed", "Status", "", "No"],
		["Home", "Home", "Cottage (#7)", "", "", "No"],
		["Home", "Home placement ID", "7", "ID", "", "No"],
		["Workplace", "Workplace", "Workshop", "", "", "No"],
		["Workplace", "Workplace placement ID", "9", "ID", "", "No"],
		["Workplace", "Job slot", "1", "slot", "", "No"],
		["Workplace", "Industry", "Industry", "", "", "No"],
		["Activity", "Activity leg", "To work", "Status", "", "No"],
		["Activity", "Activity progress", "42", "%", "", "No"],
		["Needs", "Food", "80", "%", "", "No"],
		["Needs", "Water", "55", "%", "", "No"],
		["Needs", "Rest", "30", "%", "", "No"],
		["Wellbeing", "Happiness", "75", "%", "", "No"],
		["Commute", "Commute distance", "120", "m", "", "No"],
		["Commute", "Commute time", "45", "s", "", "No"],
	]


func _expected_rows_de() -> Array:
	return [
		["Identität", "Bewohner-ID", "12", "ID", "", "Nein"],
		["Identität", "Name", "Ada", "", "", "Nein"],
		["Identität", "Alter", "30", "Jahre", "", "Nein"],
		["Identität", "Bewohnerplatz", "2", "Platz", "", "Nein"],
		["Identität", "Zustand", "Anwesend", "Status", "", "Nein"],
		["Identität", "Beschäftigung", "Beschäftigt", "Status", "", "Nein"],
		["Zuhause", "Zuhause", "Cottage (#7)", "", "", "Nein"],
		["Zuhause", "Heimatplatzierungs-ID", "7", "ID", "", "Nein"],
		["Arbeitsplatz", "Arbeitsplatz", "Workshop", "", "", "Nein"],
		["Arbeitsplatz", "Arbeitsplatz-ID", "9", "ID", "", "Nein"],
		["Arbeitsplatz", "Stellennummer", "1", "Platz", "", "Nein"],
		["Arbeitsplatz", "Branche", "Industry", "", "", "Nein"],
		["Aktivität", "Aktivitätsabschnitt", "Zur Arbeit", "Status", "", "Nein"],
		["Aktivität", "Aktivitätsfortschritt", "42", "%", "", "Nein"],
		["Bedürfnisse", "Essen", "80", "%", "", "Nein"],
		["Bedürfnisse", "Wasser", "55", "%", "", "Nein"],
		["Bedürfnisse", "Ruhe", "30", "%", "", "Nein"],
		["Wohlbefinden", "Zufriedenheit", "75", "%", "", "Nein"],
		["Arbeitsweg", "Arbeitsweg-Entfernung", "120", "m", "", "Nein"],
		["Arbeitsweg", "Arbeitsweg-Zeit", "45", "s", "", "Nein"],
	]


func _expected_tsv(summary: String, missing_summary: String,
		columns: Array, rows: Array) -> String:
	var lines: PackedStringArray = PackedStringArray()
	lines.append("# " + summary)
	lines.append("# " + missing_summary)
	lines.append("\t".join(PackedStringArray(columns)))
	for row in rows:
		lines.append("\t".join(PackedStringArray(row)))
	return "\n".join(lines) + "\n"


func _expected_en_text() -> String:
	return _expected_tsv(
		"Citizen #12 — Ada · 30 years · 20 rows",
		"Missing values: 0", EN_COLUMNS, _expected_rows_en())


func _expected_de_text() -> String:
	return _expected_tsv(
		"Bürger #12 — Ada · 30 Jahre · 20 Zeilen",
		"Fehlende Werte: 0", DE_COLUMNS, _expected_rows_de())


func _row_for(rows: Array, section: String, field: String) -> Array:
	for raw in rows:
		var cells: Array = raw
		if cells.size() >= 6 and str(cells[0]) == section \
				and str(cells[1]) == field:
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

	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	MenuSettings.apply_reduced_motion(true)

	var i18n = WorldI18n.new("en")
	var card = CitizenDetail.new()
	card.name = "CitizenDetailExportCard"
	add_child(card)
	await get_tree().process_frame
	card.configure(i18n)
	card.set_export_dir(EXPORT_DIR)
	card.focus_requested.connect(func(_target: String, _id: int) -> void:
		_focus_requests += 1)
	var export_abs := ProjectSettings.globalize_path(card.export_path())

	# --- defaults before any modeled resident --------------------------------
	focus_ok = _check(
		card.copy_button() != null and card.export_button() != null
			and not card.copy_button().visible
			and not card.export_button().visible
			and card.copy_button().disabled and card.export_button().disabled
			and not card.export_actions_available()
			and not card.focus_copy() and not card.focus_export(),
		"ui.hidden_disabled_closed") and focus_ok
	export_ok = _check(
		card.export_filename() == "citizen_detail.tsv"
			and card.export_path() == EXPORT_DIR.path_join("citizen_detail.tsv")
			and export_abs.is_absolute_path()
			and card.export_limits() == {"rows": 1024, "bytes": 1048576},
		"export.path_limits") and export_ok

	# Closed card refuses copy/export without creating anything.
	var closed_copy: Dictionary = card.copy_citizen_detail()
	var closed_copy_status: String = card.status_text()
	var closed_copy_kind: String = card.last_announcement_kind()
	var closed_export: Dictionary = card.export_citizen_detail()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and closed_copy_status == "Citizen card closed; nothing to copy."
			and closed_copy_kind == "copy"
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and card.status_text() == "Citizen card closed; nothing to export."
			and card.last_announcement_kind() == "export"
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(EXPORT_DIR)),
		"empty.closed_refused") and empty_ok

	# --- open a modeled resident and check exact full EN TSV -----------------
	var state := _base_state()
	var state_before := JSON.stringify(state)
	full_ok = _check(card.show_state(state) and card.is_open(), "ui.open") and full_ok
	await get_tree().process_frame
	focus_ok = _check(
		card.copy_button().visible and not card.copy_button().disabled
			and card.export_button().visible and not card.export_button().disabled
			and card.copy_button().focus_mode == Control.FOCUS_ALL
			and card.export_button().focus_mode == Control.FOCUS_ALL
			and card.export_actions_available()
			and card.action_focus_neighbors_ok(),
		"focus.actions_visible_enabled") and focus_ok
	var rows: Array = card.export_rows()
	full_ok = _check(rows.size() == 20, "full.row_count") and full_ok
	var expected_rows := _expected_rows_en()
	var order_ok := true
	for index in expected_rows.size():
		var actual: Array = rows[index]
		var expected: Array = expected_rows[index]
		if actual[0] != expected[0] or actual[1] != expected[1] \
				or actual[2] != expected[2] or actual[3] != expected[3] \
				or actual[4] != expected[4] or actual[5] != expected[5]:
			order_ok = false
	full_ok = _check(order_ok, "full.exact_rows_order") and full_ok
	var en_text: String = card.export_text()
	full_ok = _check(en_text == _expected_en_text(), "full.exact_en_tsv") and full_ok
	full_ok = _check(
		en_text.ends_with("\n") and not en_text.contains("\r")
			and en_text.count("\n") == 2 + 1 + 20,
		"full.lf_trailing") and full_ok
	full_ok = _check(
		card.export_columns() == EN_COLUMNS
			and JSON.stringify(card.export_rows()) == JSON.stringify(rows),
		"full.columns_deterministic") and full_ok
	# Payload key order never changes rows/text.
	var reversed := {}
	for key in state.keys():
		reversed[key] = state[key]
	var reversed_text := ""
	card.refresh(reversed)
	await get_tree().process_frame
	reversed_text = card.export_text()
	full_ok = _check(
		reversed_text == en_text
			and JSON.stringify(card.export_rows()) == JSON.stringify(rows),
		"full.payload_order_independent") and full_ok
	# Existing row display and Focus actions are preserved.
	full_ok = _check(
		card.row_value("name") == "Ada"
			and card.row_value("home") == "Cottage (#7)"
			and card.row_value("activity") == "To work · 42%"
			and card.action_text("home") == "Focus home"
			and card.action_text("workplace") == "Focus workplace"
			and card.action_enabled("home") and card.action_enabled("workplace")
			and card.action_reason("home") == ""
			and card.action_reason("workplace") == "",
		"full.rows_and_focus_actions_preserved") and full_ok

	# --- copy: headless fallback, exact text, bounded polite live ------------
	var copy_before: int = card.copy_requests()
	var focus_before := _focus_requests
	var copy_result: Dictionary = card.copy_citizen_detail()
	copy_ok = _check(
		card.copy_requests() == copy_before + 1
			and bool(copy_result.get("ok", false))
			and int(copy_result.get("rows", -1)) == 20
			and str(copy_result.get("text", "")) == en_text
			and card.last_copied_text() == en_text
			and card.last_copy_result().get("text", "") == en_text
			and _focus_requests == focus_before,
		"copy.exact") and copy_ok
	copy_ok = _check(
		DisplayServer.get_name() == "headless"
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless",
		"copy.headless_honest") and copy_ok
	copy_ok = _check(
		card.status_text()
			== "Clipboard unavailable; 20 citizen detail rows recorded."
			and card.status_text().length() <= A11Y_LIVE_LIMIT
			and card.last_announcement() == card.status_text()
			and card.last_announcement_kind() == "copy"
			and card.live_region_text() == card.status_text()
			and card.announce_count() >= 3
			and not FileAccess.file_exists(export_abs),
		"copy.status_announce") and copy_ok
	var a11y: Dictionary = card.accessibility_snapshot()
	copy_ok = _check(
		int((a11y.get("live", {}) as Dictionary).get("level", 0)) == 1
			and card._status_a11y.modulate.a == 0.0,
		"copy.polite_live") and copy_ok

	# --- export: atomic write, overwrite, directory target, refusals ---------
	var export_before: int = card.export_requests()
	var exported: Dictionary = card.export_citizen_detail()
	export_ok = _check(
		card.export_requests() == export_before + 1
			and bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 20
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1))
				== en_text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == en_text
			and card.last_export_path() == export_abs
			and card.last_exported_text() == en_text,
		"export.result") and export_ok
	export_ok = _check(
		FileAccess.file_exists(export_abs)
			and FileAccess.get_file_as_string(export_abs) == en_text
			and not FileAccess.file_exists(export_abs + ".tmp")
			and card.status_text()
				== "Exported 20 citizen detail rows to citizen_detail.tsv."
			and card.status_text().length() <= A11Y_LIVE_LIMIT
			and card.last_announcement() == card.status_text()
			and card.last_announcement_kind() == "export",
		"export.file_status") and export_ok
	_write_text(export_abs, "OLD CONTENT\n")
	var overwritten: Dictionary = card.export_citizen_detail()
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == en_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite_atomic") and export_ok
	# Existing directory target resolves to the deterministic filename inside.
	var dir_target := ProjectSettings.globalize_path(EXPORT_DIR).path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = card.export_citizen_detail(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("citizen_detail.tsv")
			and FileAccess.get_file_as_string(
				dir_target.path_join("citizen_detail.tsv")) == en_text,
		"export.directory_target") and export_ok
	# A final path that is itself a directory is refused without touching it.
	var blocked_dir := ProjectSettings.globalize_path(EXPORT_DIR).path_join("blocked_dir")
	DirAccess.make_dir_recursive_absolute(blocked_dir.path_join("citizen_detail.tsv"))
	var blocked_result: Dictionary = card.export_citizen_detail(blocked_dir)
	export_ok = _check(
		not bool(blocked_result.get("ok", true))
			and str(blocked_result.get("status", "")) == "failed"
			and str(blocked_result.get("error", "")) == "target_is_directory"
			and card.status_text() == "Export failed: target_is_directory."
			and DirAccess.dir_exists_absolute(
				blocked_dir.path_join("citizen_detail.tsv"))
			and not FileAccess.file_exists(
				blocked_dir.path_join("citizen_detail.tsv.tmp")),
		"export.directory_destination_refused") and export_ok
	# IO failure cleans up .tmp and never clobbers the valid export.
	var failure_abs := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(failure_abs)
	var blocker := failure_abs.path_join("blocker")
	_write_text(blocker, "not a directory")
	var failed: Dictionary = card.export_citizen_detail(
		blocker.path_join("citizen_detail.tsv"))
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and card.status_text().begins_with("Export failed:")
			and card.status_text().length() <= A11Y_LIVE_LIMIT
			and not FileAccess.file_exists(failure_abs.path_join("blocker").path_join("citizen_detail.tsv"))
			and FileAccess.get_file_as_string(export_abs) == en_text,
		"export.io_failure_no_clobber") and export_ok
	DirAccess.remove_absolute(blocker)
	var state_after_io := card.get_state()
	export_ok = _check(
		JSON.stringify(state_after_io) == state_before
			and JSON.stringify(card.export_rows()) == JSON.stringify(rows),
		"export.readonly_state") and export_ok

	# --- escaping ------------------------------------------------------------
	escape_ok = _check(
		card.tsv_escape("Quote \"q\"\ttab\nline\rret")
			== "\"Quote \"\"q\"\"\ttab\nline\rret\""
			and card.tsv_escape("plain") == "plain",
		"escape.field") and escape_ok
	escape_ok = _check(
		card.format_tsv(
			["A", "B"],
			[["x\ty", "he said \"hi\""], ["l1\nl2", "z"]]
		) == "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.table") and escape_ok
	var special := _base_state()
	special["name"] = "A\tB \"q\"\nC"
	card.refresh(special)
	await get_tree().process_frame
	var special_text: String = card.export_text()
	var escaped_name: String = card.tsv_escape("A\tB \"q\"\nC")
	var special_rows: Array = card.export_rows()
	var special_name_row := _row_for(special_rows, "Identity", "Name")
	escape_ok = _check(
		escaped_name.contains("\"\"") and escaped_name.contains("\t")
			and special_name_row.size() >= 6
			and str(special_name_row[2]) == "A\tB \"q\"\nC"
			and special_text.contains("\t%s\t" % escaped_name)
			and special_text.count("\n") == 2 + 1 + 20 + 1
			and not special_text.contains("\r"),
		"escape.export_roundtrip") and escape_ok
	# Summary header stays one sanitized line even with control characters.
	var summary_line := special_text.split("\n")[0]
	escape_ok = _check(
		not summary_line.contains("\t")
			and summary_line.begins_with("# Citizen #12 — A B \"q\" C · "),
		"escape.summary_single_line") and escape_ok
	card.refresh(state)
	await get_tree().process_frame

	# --- absent / invalid / non-finite / negative / wrong-type values --------
	var invalid := {
		"id": 12,
		"name": "  ",
		"age_years": -5,
		"slot": "3",
		"absent": "no",
		"employed": null,
		"home": 42,
		"home_id": -2,
		"workplace": "",
		"workplace_id": 1.5,
		"job_slot": "1",
		"industry": 9,
		"activity": {"leg": 5, "progress": 2.0},
		"needs": {"food": -0.1, "water": INF, "rest": NAN},
		"happiness": 1.5,
		"commute_m": NAN,
		"commute_s": -3.0,
		"missing": {
			"workplace": "base.ui.citizen_detail.missing.no_job",
		},
		"action_missing": {},
	}
	card.close()
	card.refresh(invalid)
	await get_tree().process_frame
	var invalid_rows: Array = card.export_rows()
	var invalid_rows_before := JSON.stringify(invalid_rows)
	absent_ok = _check(invalid_rows.size() == 20, "absent.rows_20") and absent_ok
	var expected_missing_fields := {
		"Name": "Resident name unavailable",
		"Age": "Resident age unavailable",
		"Resident slot": "Resident slot unavailable",
		"State": "Absence state unavailable",
		"Employment": "Employment state unavailable",
		"Home": "Home placement unavailable",
		"Home placement ID": "Home placement ID unavailable",
		"Workplace": "This resident has no job assignment.",
		"Workplace placement ID": "Workplace placement ID unavailable",
		"Job slot": "Job slot unavailable",
		"Industry": "Industry unavailable",
		"Activity leg": "Activity leg unavailable",
		"Activity progress": "Activity progress unavailable",
		"Food": "Food need unavailable",
		"Water": "Water need unavailable",
		"Rest": "Rest need unavailable",
		"Happiness": "Happiness unavailable",
		"Commute distance": "Commute distance unavailable",
		"Commute time": "Commute time unavailable",
	}
	for raw in invalid_rows:
		var cells: Array = raw
		var field := str(cells[1])
		if expected_missing_fields.has(field):
			if str(cells[2]) != "—" \
					or str(cells[4]) != str(expected_missing_fields[field]) \
					or str(cells[5]) != "Yes":
				absent_ok = false
		else:
			# The valid id row stays present; nothing else is fabricated.
			if field == "Resident ID" and (str(cells[2]) != "12" or str(cells[5]) != "No"):
				absent_ok = false
	var invalid_text: String = card.export_text()
	absent_ok = _check(
		absent_ok
			and invalid_text.contains("# Missing values: 19\n")
			and not invalid_text.contains("\t0\t%\t")
			and not invalid_text.contains("%\t\tNo\n"),
		"absent.dash_reasons_no_zero") and absent_ok
	card.copy_citizen_detail()
	card.export_citizen_detail()
	absent_ok = _check(
		str(card.get_state().get("name")) == "  "
			and int(card.get_state().get("id")) == 12
			and JSON.stringify(card.export_rows()) == invalid_rows_before,
		"absent.state_unchanged") and absent_ok

	# Missing household reasons from state.missing flow into rows and summary.
	var no_household := _base_state()
	no_household.erase("needs")
	no_household.erase("happiness")
	no_household.erase("commute_m")
	no_household.erase("commute_s")
	no_household.erase("employed")
	no_household["missing"] = {
		"needs": "base.ui.citizen_detail.missing.no_household",
		"happiness": "base.ui.citizen_detail.missing.no_household",
		"commute": "base.ui.citizen_detail.missing.no_household",
	}
	card.refresh(no_household)
	await get_tree().process_frame
	var no_hh_rows: Array = card.export_rows()
	var no_hh_ok := true
	for field in ["Food", "Water", "Rest", "Happiness", "Commute distance", "Commute time"]:
		var cells := _row_for(no_hh_rows, "Needs" if field in ["Food", "Water", "Rest"] else (
			"Commute" if field.begins_with("Commute") else "Wellbeing"), field)
		if cells.size() < 6 or str(cells[2]) != "—" \
				or str(cells[4]) != "The household runtime is not available for this home." \
				or str(cells[5]) != "Yes":
			no_hh_ok = false
	var employed_row := _row_for(no_hh_rows, "Identity", "Employment")
	absent_ok = _check(
		no_hh_ok
			and str(employed_row[2]) == "—"
			and str(employed_row[4]) == "Employment state unavailable"
			and card.export_text().contains("# Missing values: 7\n"),
		"absent.state_missing_reasons") and absent_ok

	# Absent resident shows Activity leg Absent and missing progress reason.
	var absent_state := _base_state()
	absent_state["absent"] = true
	card.refresh(absent_state)
	await get_tree().process_frame
	var absent_rows: Array = card.export_rows()
	var absent_leg := _row_for(absent_rows, "Activity", "Activity leg")
	var absent_prog := _row_for(absent_rows, "Activity", "Activity progress")
	var absent_state_row := _row_for(absent_rows, "Identity", "State")
	absent_ok = _check(
		str(absent_state_row[2]) == "Absent"
			and str(absent_leg[2]) == "Absent" and str(absent_leg[5]) == "No"
			and str(absent_prog[2]) == "—"
			and str(absent_prog[4]) == "Resident is absent"
			and str(absent_prog[5]) == "Yes"
			and card.export_text().contains("# Missing values: 1\n"),
		"absent.absent_activity") and absent_ok

	# --- empty / unavailable / hidden refusals without clobbering ------------
	card.show_state(state)
	await get_tree().process_frame
	card.export_citizen_detail()
	var clobber_before := FileAccess.get_file_as_string(export_abs)
	var no_id_card = CitizenDetail.new()
	add_child(no_id_card)
	await get_tree().process_frame
	no_id_card.configure(i18n)
	no_id_card.set_export_dir(EXPORT_DIR)
	no_id_card.show_state({"name": "No id"})
	await get_tree().process_frame
	empty_ok = _check(
		not no_id_card.copy_button().visible
			and not no_id_card.export_button().visible
			and no_id_card.copy_button().disabled
			and no_id_card.export_button().disabled
			and not no_id_card.export_actions_available()
			and not no_id_card.focus_copy() and not no_id_card.focus_export(),
		"empty.unavailable_controls_hidden") and empty_ok
	var unavailable_copy: Dictionary = no_id_card.copy_citizen_detail()
	var unavailable_copy_status: String = no_id_card.status_text()
	var unavailable_export: Dictionary = no_id_card.export_citizen_detail()
	empty_ok = _check(
		not bool(unavailable_copy.get("ok", true))
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "unavailable"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and unavailable_copy_status
				== "Citizen details unavailable; nothing to copy."
			and not bool(unavailable_export.get("ok", true))
			and str(unavailable_export.get("status", "")) == "unavailable"
			and no_id_card.status_text()
				== "Citizen details unavailable; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == clobber_before,
		"empty.unavailable_refused") and empty_ok
	no_id_card.close()
	no_id_card.free()
	var bare = CitizenDetail.new()
	add_child(bare)
	await get_tree().process_frame
	bare.configure(i18n)
	bare.set_export_dir(EXPORT_DIR)
	bare.open()
	await get_tree().process_frame
	var bare_copy: Dictionary = bare.copy_citizen_detail()
	var bare_copy_status: String = bare.status_text()
	var bare_export: Dictionary = bare.export_citizen_detail()
	empty_ok = _check(
		not bool(bare_copy.get("ok", true))
			and str(bare_copy.get("status", "")) == "empty"
			and bare_copy_status == "No resident details to copy."
			and not bool(bare_export.get("ok", true))
			and str(bare_export.get("status", "")) == "empty"
			and bare.status_text() == "No resident details to export."
			and not bare.copy_button().visible
			and FileAccess.get_file_as_string(export_abs) == clobber_before,
		"empty.empty_refused") and empty_ok
	bare.close()
	bare.free()
	# Hidden (photo-mode style) open card refuses and keeps the final file.
	card.visible = false
	empty_ok = _check(
		not card.export_actions_available()
			and not card.focus_copy() and not card.focus_export(),
		"empty.hidden_unavailable") and empty_ok
	var hidden_copy: Dictionary = card.copy_citizen_detail()
	var hidden_copy_status: String = card.status_text()
	var hidden_export: Dictionary = card.export_citizen_detail()
	empty_ok = _check(
		not bool(hidden_copy.get("ok", true))
			and str(hidden_copy.get("status", "")) == "hidden"
			and hidden_copy_status
				== "Citizen details hidden; nothing to copy."
			and not bool(hidden_export.get("ok", true))
			and str(hidden_export.get("status", "")) == "hidden"
			and card.status_text()
				== "Citizen details hidden; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == clobber_before,
		"empty.hidden_refused") and empty_ok
	card.visible = true
	await get_tree().process_frame
	empty_ok = _check(card.export_actions_available(), "empty.restored_visible") and empty_ok

	# --- bounds: test hooks and real 1 MiB default cap -----------------------
	card.set_export_bounds(5, 0)
	var row_bounded: Dictionary = card.export_citizen_detail()
	bounds_ok = _check(
		not bool(row_bounded.get("ok", true))
			and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and not bool(row_bounded.get("written", true))
			and card.status_text() == "Citizen details too large to export."
			and FileAccess.get_file_as_string(export_abs) == clobber_before,
		"bounds.row_hook") and bounds_ok
	card.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = card.export_citizen_detail()
	bounds_ok = _check(
		not bool(byte_bounded.get("ok", true))
			and str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == clobber_before,
		"bounds.byte_hook") and bounds_ok
	card.set_export_bounds(0, 0)
	bounds_ok = _check(
		card.export_limits() == {"rows": 1024, "bytes": 1048576}
			and card.export_within_bounds(),
		"bounds.restore") and bounds_ok

	# --- focus / keyboard / pad / click / Ctrl+C ------------------------------
	card.focus_panel()
	var home_button: Button = card.action_button("home")
	var work_button: Button = card.action_button("workplace")
	focus_ok = _check(
		card._close_button.has_focus()
			and card._close_button.focus_next == home_button.get_path()
			and card._close_button.focus_neighbor_top == work_button.get_path()
			and work_button.focus_next == card.copy_button().get_path()
			and card.copy_button().focus_next == card.export_button().get_path()
			and card.export_button().focus_next == card._close_button.get_path()
			and card._close_button.focus_previous == card.export_button().get_path()
			and card.copy_button().focus_neighbor_left == card.export_button().get_path()
			and card.export_button().focus_neighbor_right == card.copy_button().get_path(),
		"focus.ring_includes_actions") and focus_ok
	var snap: Dictionary = card.accessibility_snapshot()
	focus_ok = _check(
		str(snap.get("copy", "")) == "Copy"
			and str(snap.get("export", "")) == "Export TSV"
			and not str(snap.get("copy_desc", "")).is_empty()
			and not str(snap.get("export_desc", "")).is_empty()
			and bool(snap.get("copy_visible", false))
			and bool(snap.get("export_visible", false))
			and (snap.get("actions", {}) as Dictionary).size() == 2
			and str(snap.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(snap.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(snap.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(snap.get("export_desc", "")).length() <= A11Y_DESC_LIMIT,
		"focus.a11y_snapshot") and focus_ok
	focus_ok = _check(card.focus_copy(), "focus.copy") and focus_ok
	focus_ok = _check(
		card.export_focused_action() == "copy" and card.has_export_action_focus()
			and card.focus_inside(),
		"focus.copy_state") and focus_ok
	var copy_req: int = card.copy_requests()
	focus_ok = _check(
		card.handle_key(KEY_RIGHT) and card.export_focused_action() == "export",
		"focus.right_export") and focus_ok
	focus_ok = _check(
		card.handle_key(KEY_LEFT) and card.export_focused_action() == "copy",
		"focus.left_copy") and focus_ok
	focus_ok = _check(
		card.handle_key(KEY_ENTER) and card.copy_requests() == copy_req + 1,
		"focus.enter_copies") and focus_ok
	card.focus_export()
	var export_req: int = card.export_requests()
	focus_ok = _check(
		card.handle_key(KEY_SPACE) and card.export_requests() == export_req + 1,
		"focus.space_exports") and focus_ok
	export_req = card.export_requests()
	focus_ok = _check(
		card.handle_key(KEY_A) and card.export_requests() == export_req + 1,
		"focus.a_exports") and focus_ok
	card.focus_copy()
	var click_before: int = card.copy_requests()
	focus_ok = _check(
		card.press_action("copy")
			and card.copy_requests() == click_before + 1,
		"focus.click_copies") and focus_ok
	copy_req = card.copy_requests()
	focus_ok = _check(
		card.handle_key(KEY_C, false, true)
			and card.copy_requests() == copy_req + 1,
		"focus.ctrl_c") and focus_ok
	# Ctrl+C requires card focus.
	card.focus_panel()
	card.release_focus()
	if card.get_viewport() != null:
		card.get_viewport().gui_release_focus()
	copy_req = card.copy_requests()
	focus_ok = _check(
		not card.handle_key(KEY_C, false, true)
			and card.copy_requests() == copy_req,
		"focus.ctrl_c_requires_focus") and focus_ok
	# Focus actions still work and copy/export never emit focus_requested.
	var focus_emits_before := _focus_requests
	card.copy_citizen_detail()
	card.export_citizen_detail()
	focus_ok = _check(
		_focus_requests == focus_emits_before
			and card.focus_action("home") and card.press_action("home")
			and _focus_requests == focus_emits_before + 1
			and card.focus_action("workplace")
			and card.focus_action("copy"),
		"focus.focus_actions_preserved") and focus_ok

	# Pad ring: Left/Right switch, Accept activates, no camera/focus emit.
	pad_ok = _check(card.focus_panel(), "pad.focus_close") and pad_ok
	pad_ok = _check(
		card.handle_pad("ui_right") and card.export_focused_action() == "copy",
		"pad.close_right_copy") and pad_ok
	pad_ok = _check(
		card.handle_pad("ui_right") and card.export_focused_action() == "export",
		"pad.right_export") and pad_ok
	pad_ok = _check(
		card.handle_pad("ui_left") and card.export_focused_action() == "copy",
		"pad.left_copy") and pad_ok
	copy_req = card.copy_requests()
	pad_ok = _check(
		card.handle_pad("ui_accept") and card.copy_requests() == copy_req + 1,
		"pad.accept_copy") and pad_ok
	pad_ok = _check(
		card.handle_pad("ui_right") and card.export_focused_action() == "export",
		"pad.right_export_again") and pad_ok
	export_req = card.export_requests()
	pad_ok = _check(
		card.handle_pad("ui_accept")
			and card.export_requests() == export_req + 1,
		"pad.accept_export") and pad_ok
	card.focus_export()
	pad_ok = _check(
		card.handle_pad("ui_down") and card._close_button.has_focus(),
		"pad.down_close") and pad_ok
	card.focus_export()
	pad_ok = _check(
		card.handle_pad("ui_up") and work_button.has_focus(),
		"pad.up_workplace") and pad_ok
	pad_ok = _check(
		_focus_requests == focus_emits_before + 1,
		"pad.no_focus_request") and pad_ok

	# --- EN/DE exact TSV, labels, status, pseudo bounds ----------------------
	card.focus_copy()
	var en_copy_status := ""
	var en_export_status := ""
	card.copy_citizen_detail()
	en_copy_status = card.status_text()
	card.export_citizen_detail()
	en_export_status = card.status_text()
	var en_snapshot: Dictionary = card.accessibility_snapshot()
	card.close()
	i18n.set_locale("de")
	card.configure(i18n)
	card.show_state(state)
	await get_tree().process_frame
	var de_copy: Dictionary = card.copy_citizen_detail()
	var de_copy_status: String = card.status_text()
	var de_export: Dictionary = card.export_citizen_detail()
	var de_export_status: String = card.status_text()
	var de_text: String = card.export_text()
	var de_file: String = FileAccess.get_file_as_string(export_abs)
	i18n_ok = _check(
		card.copy_button().text == "Kopieren"
			and card.export_button().text == "TSV exportieren"
			and de_text == _expected_de_text()
			and de_file == de_text
			and str(de_copy.get("text", "")) == de_text
			and de_text.contains("\t".join(PackedStringArray(DE_COLUMNS)) + "\n")
			and not de_text.contains("!base.ui."),
		"i18n.de_exact_tsv") and i18n_ok
	i18n_ok = _check(
		en_copy_status
			== "Clipboard unavailable; 20 citizen detail rows recorded."
			and en_export_status
			== "Exported 20 citizen detail rows to citizen_detail.tsv."
			and de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Bürgerdetail-Zeilen")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and de_copy_status.length() <= A11Y_LIVE_LIMIT
			and de_export_status.length() <= A11Y_LIVE_LIMIT
			and not de_copy_status.contains("!base.ui.")
			and not de_export_status.contains("!base.ui."),
		"i18n.de_status") and i18n_ok
	var de_snapshot: Dictionary = card.accessibility_snapshot()
	i18n_ok = _check(
		str(de_snapshot.get("copy", "")) == "Kopieren"
			and str(de_snapshot.get("export", "")) == "TSV exportieren"
			and str(de_snapshot.get("copy", "")) != str(en_snapshot.get("copy", ""))
			and str(de_snapshot.get("export", "")) != str(en_snapshot.get("export", ""))
			and str(de_snapshot.get("copy_desc", "")) != str(en_snapshot.get("copy_desc", ""))
			and str(de_snapshot.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(de_snapshot.get("export_desc", "")).length() <= A11Y_DESC_LIMIT,
		"i18n.de_labels") and i18n_ok
	# Pseudo-expanded labels/descriptions/status/live stay bounded.
	card.close()
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.citizen_detail"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	card.configure(i18n)
	card.show_state(state)
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = card.accessibility_snapshot()
	var pseudo_copy: Dictionary = card.copy_citizen_detail()
	var pseudo_status: String = card.status_text()
	var pseudo_export: Dictionary = card.export_citizen_detail()
	i18n_ok = _check(
		card.copy_button().text.contains("«")
			and card.export_button().text.contains("«")
			and card.copy_button().text.length() <= A11Y_NAME_LIMIT
			and card.export_button().text.length() <= A11Y_NAME_LIMIT
			and not card.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_buttons") and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_LIVE_LIMIT
			and card.last_announcement().length() <= A11Y_LIVE_LIMIT
			and card.live_region_text().length() <= A11Y_LIVE_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length() <= A11Y_DESC_LIMIT
			and str((pseudo_snapshot.get("title", {}) as Dictionary).get("description", "")).length() <= A11Y_DESC_LIMIT
			and str((pseudo_snapshot.get("live", {}) as Dictionary).get("description", "")).length() <= A11Y_DESC_LIMIT
			and not pseudo_status.contains("!base.ui."),
		"i18n.pseudo_bounds") and i18n_ok
	i18n_ok = _check(
		bool(pseudo_copy.get("ok", false))
			and bool(pseudo_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == card.export_text(),
		"i18n.pseudo_export") and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	card.configure(i18n)
	card.close()

	# --- real world: photo hide/refuse, input, camera, checksums, save -------
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	world.i18n.set_override_table({})
	var wcard = world.citizen_detail
	readonly_ok = _check(wcard != null, "world.card") and readonly_ok
	if wcard != null:
		wcard.set_export_dir(EXPORT_DIR)
		wcard.configure(world.i18n)
		var save_path: String = world.save_path
		var save_existed_before := FileAccess.file_exists(save_path)
		var placement_before := str(world.core.world_placement_checksum())
		var construction_before := str(world.core.construction_checksum())
		var population_before := str(world.core.population_checksum())
		var named_before := str(world.core.named_citizens_state(world.SEED).get("checksum", ""))
		var economy_before := str(world.core.economy_checksum())
		var road_before := str(world.core.roads_checksum()) if world.core.has_method("roads_checksum") else ""
		var camera_target_before: Vector3 = world.mayor_camera.target
		var wstate := _base_state()
		wcard.show_state(wstate)
		await get_tree().process_frame
		focus_ok = _check(
			wcard.is_open() and wcard.export_actions_available()
				and wcard.focus_copy() and wcard.focus_inside(),
			"world.open_focus") and focus_ok
		var world_copy_req: int = wcard.copy_requests()
		var ctrl_event := InputEventKey.new()
		ctrl_event.physical_keycode = KEY_C
		ctrl_event.pressed = true
		ctrl_event.ctrl_pressed = true
		world._unhandled_input(ctrl_event)
		focus_ok = _check(
			wcard.copy_requests() == world_copy_req + 1
				and wcard.last_copied_text() == wcard.export_text()
				and wcard.last_announcement_kind() == "copy"
				and world.mayor_camera.target.is_equal_approx(camera_target_before),
			"world.ctrl_c_no_camera") and focus_ok
		wcard.focus_export()
		var world_export_req: int = wcard.export_requests()
		var enter_event := InputEventKey.new()
		enter_event.physical_keycode = KEY_ENTER
		enter_event.pressed = true
		world._unhandled_input(enter_event)
		focus_ok = _check(
			wcard.export_requests() == world_export_req + 1
				and FileAccess.get_file_as_string(export_abs) == wcard.export_text()
				and world.mayor_camera.target.is_equal_approx(camera_target_before),
			"world.enter_export_no_camera") and focus_ok
		wcard.focus_copy()
		pad_ok = _check(
			world._dispatch_gamepad("ui_right")
				and wcard.export_focused_action() == "export",
			"world.pad_switch") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and wcard.export_focused_action() == "copy",
			"world.pad_switch_back") and pad_ok
		world_copy_req = wcard.copy_requests()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and wcard.copy_requests() == world_copy_req + 1,
			"world.pad_accept") and pad_ok
		# Photo mode hides the card and copy/export refuse without writing.
		var photo_before_export := FileAccess.get_file_as_string(export_abs)
		var entered_photo: bool = world._enter_photo_mode()
		pad_ok = _check(
			entered_photo and not wcard.visible
				and not wcard.is_visible_in_tree()
				and not wcard.export_actions_available(),
			"world.photo_hides_card") and pad_ok
		var photo_copy: Dictionary = wcard.copy_citizen_detail()
		var photo_export: Dictionary = wcard.export_citizen_detail()
		pad_ok = _check(
			not bool(photo_copy.get("ok", true))
				and str(photo_copy.get("status", "")) == "hidden"
				and not bool(photo_export.get("ok", true))
				and str(photo_export.get("status", "")) == "hidden"
				and FileAccess.get_file_as_string(export_abs) == photo_before_export,
			"world.photo_refuses") and pad_ok
		world._exit_photo_mode()
		await get_tree().process_frame
		pad_ok = _check(
			wcard.visible and wcard.export_actions_available()
				and world.mayor_camera.target.is_equal_approx(camera_target_before),
			"world.photo_restores") and pad_ok
		# Read-only: checksums, save presence, camera target stay unchanged.
		readonly_ok = _check(
			str(world.core.world_placement_checksum()) == placement_before
				and str(world.core.construction_checksum()) == construction_before
				and str(world.core.population_checksum()) == population_before
				and str(world.core.named_citizens_state(world.SEED).get("checksum", ""))
					== named_before
				and str(world.core.economy_checksum()) == economy_before
				and (road_before == "" or str(world.core.roads_checksum()) == road_before)
				and FileAccess.file_exists(save_path) == save_existed_before,
			"world.readonly_checksums_save") and readonly_ok
		readonly_ok = _check(
			world.mayor_camera.target.is_equal_approx(camera_target_before),
			"world.camera_unchanged") and readonly_ok

	# Deterministic repeated export/copy.
	card.show_state(state)
	await get_tree().process_frame
	var snap_before := JSON.stringify(card.export_rows())
	var det_text := card.export_text()
	for _index in 4:
		card.copy_citizen_detail()
		card.export_citizen_detail()
	readonly_ok = _check(
		JSON.stringify(card.export_rows()) == snap_before
			and card.export_text() == det_text
			and FileAccess.get_file_as_string(export_abs) == det_text,
		"readonly.deterministic") and readonly_ok

	# --- report --------------------------------------------------------------
	card.queue_free()
	if world != null:
		world.queue_free()
	await get_tree().process_frame
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)

	var flags := {
		"copy": copy_ok,
		"export": export_ok,
		"full": full_ok,
		"escape": escape_ok,
		"absent": absent_ok,
		"empty": empty_ok,
		"bounds": bounds_ok,
		"focus": focus_ok,
		"pad": pad_ok,
		"i18n": i18n_ok,
		"readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"CITIZEN_DETAIL_EXPORT status=ok checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(flags["copy"]), _flag(flags["export"]),
				_flag(flags["full"]), _flag(flags["escape"]),
				_flag(flags["absent"]), _flag(flags["empty"]),
				_flag(flags["bounds"]), _flag(flags["focus"]),
				_flag(flags["pad"]), _flag(flags["i18n"]),
				_flag(flags["readonly"]),
			])
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("CITIZEN_DETAIL_EXPORT_FAIL %s" % failure)
		print(
			"CITIZEN_DETAIL_EXPORT status=failed checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(flags["copy"]), _flag(flags["export"]),
				_flag(flags["full"]), _flag(flags["escape"]),
				_flag(flags["absent"]), _flag(flags["empty"]),
				_flag(flags["bounds"]), _flag(flags["focus"]),
				_flag(flags["pad"]), _flag(flags["i18n"]),
				_flag(flags["readonly"]),
			])
		get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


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


func _remove_dir(path: String) -> void:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		dir.list_dir_begin()
		var name := dir.get_next()
		while not name.is_empty():
			if name != "." and name != "..":
				var child := abs_path.path_join(name)
				if dir.current_is_dir():
					_remove_dir(child)
				else:
					DirAccess.remove_absolute(child)
			name = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)
