extends Control

## Headless contract for Ctrl+E city events calendar Copy / Export TSV.
## Uses a deterministic synthetic events_state payload to cover the full
## modeled calendar set (upcoming, active, session completed) independent of
## the active kind filter and any display cap, deterministic calendar/model
## order, locale-labeled headers and TSV escaping, `—` plus explicit reasons
## for missing/invalid fields, atomic export/overwrite/directory targets,
## row/byte bounds and IO refusals, closed/empty/unavailable/photo refusals,
## focusable Copy/Export actions on the existing focus ring with keyboard/pad
## activation, EN/DE/pseudo-bounded a11y and live copy, and no store/save
## mutation.

const WorldI18n = preload("res://world_i18n.gd")
const EventsPanel = preload("res://events_panel.gd")
const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _panel


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _event(id: int, kind: String, start_day: int, end_day: int, extra: Dictionary = {}) -> Dictionary:
	var row := {
		"id": id,
		"kind": kind,
		"start_day": start_day,
		"end_day": end_day,
	}
	for key in extra:
		row[key] = extra[key]
	return row


func _payload() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"day": 5,
		"event_count": 8,
		"completed_events": 0,
		"kinds": [],
		"active": [
			_event(5, "fair", 3, 8, {
				"name": "Harvest Fair", "duration_days": 5, "days_elapsed": 2,
				"remaining_days": 3, "attendance_total": 42, "cost": 120.5,
				"happiness_per_day": 1.25, "happiness_total": 6.25,
				"x": 3.0, "z": -4.0,
				"effects": "Lanterns\t\"Live\"\nShow",
			}),
			_event(2, "market", 2, 7, {
				"duration_days": 5, "days_elapsed": 3, "remaining_days": 2,
				"attendance_total": 17, "cost": 50, "happiness_per_day": 0.5,
				"x": 0.5, "z": 0.0,
			}),
		],
		"upcoming": [
			_event(9, "fair", 9, 12, {
				"name": "Night Fair", "duration_days": 3, "days_elapsed": 0,
				"remaining_days": 3, "cost": 80, "happiness_per_day": 1.0,
				"x": 12.5, "z": -3.0,
				"description": "Street\t\"food\"\nmap",
			}),
			_event(7, "festival", 7, 10, {
				"duration_days": 3, "days_elapsed": 0, "remaining_days": 3,
				"cost": 2500, "happiness_per_day": 0.15,
				"x": 2.0, "z": 4.0,
			}),
			_event(8, "market", 6, 8, {
				"duration_days": 2, "days_elapsed": 0, "remaining_days": 2,
				"cost": 800, "happiness_per_day": 0.08,
				"expected_attendance": 24, "attendance_total": 0,
				"x": -6.0, "z": 7.25,
			}),
			_event(3, "fair", 6, 7, {
				"duration_days": 1, "days_elapsed": 0,
				"cost": 0, "happiness_per_day": 0.0,
				"x": 0.0, "z": 0.0,
			}),
		],
		"completed": [
			_event(1, "festival", 1, 4, {
				"duration_days": 3, "days_elapsed": 3, "remaining_days": 0,
				"attendance_total": 100, "cost": 2500, "happiness_per_day": 0.15,
				"x": 1.0, "z": 1.0,
			}),
			_event(4, "market", 2, 4, {
				"duration_days": 2, "days_elapsed": 2, "remaining_days": 0,
				"attendance_total": 9, "cost": 800, "happiness_per_day": 0.08,
				"x": -2.25, "z": 5.5,
			}),
		],
	}


func _missing_payload() -> Dictionary:
	return {
		"ok": true, "open": true, "day": 10, "event_count": 2,
		"completed_events": 0, "kinds": [],
		"upcoming": [
			{
				"id": 20, "kind": "fair", "start_day": 12, "end_day": 14,
				"cost": "bad", "happiness_per_day": -1, "x": NAN, "z": 2,
				"attendance_total": 5, "description": "",
			},
		],
		"active": [],
		"completed": [{"id": 21, "kind": ""}],
	}


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var filter_ok := true
	var status_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = WorldI18n.new("en")
	_panel = EventsPanel.new()
	_panel.name = "EventsExportPanel"
	add_child(_panel)
	await get_tree().process_frame
	_panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join("events_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	_panel.set_export_dir(base.path_join("default"))
	await get_tree().process_frame

	# --- closed / empty / unavailable absent actions and refusals ----------
	absent_ok = _check(not _panel.actions_visible()
		and _panel.copy_button() != null and not _panel.copy_button().visible
		and _panel.export_button() != null and not _panel.export_button().visible
		and _panel.copy_button().disabled and _panel.export_button().disabled
		and not _panel.action_ids().has("copy")
		and not _panel.action_ids().has("export"), "absent.initial_closed") and absent_ok
	var initial_copy: Dictionary = _panel.copy_events()
	var initial_export: Dictionary = _panel.export_events(base.path_join("closed.tsv"))
	empty_ok = _check(str(initial_copy.get("status", "")) == "closed"
		and str(initial_copy.get("reason", "")) == "closed"
		and str(initial_copy.get("text", "x")).is_empty()
		and str(initial_export.get("status", "")) == "closed"
		and str(initial_export.get("error", "")) == "closed"
		and not bool(initial_export.get("written", true))
		and _panel.status_text() == "Events calendar closed; nothing to export."
		and not FileAccess.file_exists(base.path_join("closed.tsv")),
		"empty.closed_refusal") and empty_ok

	_panel.open({"ok": true, "open": true, "day": 0, "event_count": 0,
		"completed_events": 0, "kinds": [], "active": [], "upcoming": [], "completed": []})
	absent_ok = _check(_panel.is_open() and not _panel.actions_visible()
		and not _panel.action_ids().has("copy")
		and not _panel.action_ids().has("export"), "absent.empty") and absent_ok
	var empty_copy: Dictionary = _panel.copy_events()
	var empty_export: Dictionary = _panel.export_events(base.path_join("empty.tsv"))
	empty_ok = _check(str(empty_copy.get("status", "")) == "empty"
		and str(empty_export.get("status", "")) == "empty"
		and not bool(empty_export.get("written", true))
		and _panel.status_text() == "No scheduled events to export."
		and not FileAccess.file_exists(base.path_join("empty.tsv")),
		"empty.empty_refusal") and empty_ok
	_panel.close()

	_panel.open({"ok": false})
	absent_ok = _check(not _panel.actions_visible()
		and not _panel.action_ids().has("copy")
		and not _panel.action_ids().has("export"), "absent.unavailable") and absent_ok
	var unavailable_copy: Dictionary = _panel.copy_events()
	var unavailable_export: Dictionary = _panel.export_events(base.path_join("unavailable.tsv"))
	empty_ok = _check(str(unavailable_copy.get("status", "")) == "unavailable"
		and str(unavailable_export.get("status", "")) == "unavailable"
		and not bool(unavailable_export.get("written", true))
		and _panel.status_text() == "Events unavailable; nothing to export."
		and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"empty.unavailable_refusal") and empty_ok
	_panel.close()

	# --- open populated calendar: full model, order, fields, escaping ------
	var payload := _payload()
	_panel.open(payload)
	await get_tree().process_frame
	var state_before := JSON.stringify(_panel._state)
	full_ok = _check(_panel.is_open() and _panel.actions_visible()
		and not _panel.copy_button().disabled and not _panel.export_button().disabled
		and _panel.copy_button().text == "Copy"
		and _panel.export_button().text == "Export TSV"
		and _panel.focus_ring_style_ok(), "schema.actions_visible") and full_ok
	var columns: Array = _panel.export_columns()
	full_ok = _check(columns.size() == 25
		and str(columns[0]) == "ID" and str(columns[1]) == "Kind"
		and str(columns[2]) == "Name" and str(columns[3]) == "Kind label"
		and str(columns[4]) == "Status" and str(columns[5]) == "State"
		and str(columns[6]) == "Schedule" and str(columns[7]) == "Start day"
		and str(columns[8]) == "End day" and str(columns[9]) == "Last day"
		and str(columns[10]) == "Duration days"
		and str(columns[11]) == "Days elapsed"
		and str(columns[12]) == "Days remaining"
		and str(columns[13]) == "Countdown"
		and str(columns[14]) == "X" and str(columns[15]) == "Z"
		and str(columns[16]) == "Target" and str(columns[17]) == "Attendance"
		and str(columns[18]) == "Expected attendance" and str(columns[19]) == "Cost"
		and str(columns[20]) == "Happiness/day"
		and str(columns[21]) == "Happiness total"
		and str(columns[22]) == "Summary"
		and str(columns[23]) == "Effects/description"
		and str(columns[24]) == "Missing", "schema.columns") and full_ok

	var rows: Array = _panel.export_rows()
	full_ok = _check(rows.size() == 8, "full.rows_8") and full_ok
	var ids: Array = []
	for row in rows:
		ids.append(str(row[0]))
	full_ok = _check(ids == ["3", "8", "7", "9", "2", "5", "1", "4"],
		"full.order") and full_ok
	var statuses: Array = []
	for row in rows:
		statuses.append(str(row[4]))
	full_ok = _check(statuses == [
		"upcoming", "upcoming", "upcoming", "upcoming",
		"active", "active", "completed", "completed",
	], "full.status_order") and full_ok

	var row3: Array = rows[0]
	full_ok = _check(str(row3[1]) == "fair" and str(row3[2]) == "Fair"
		and str(row3[3]) == "Fair" and str(row3[5]) == "Upcoming"
		and str(row3[6]) == "day 6" and str(row3[7]) == "6"
		and str(row3[8]) == "7" and str(row3[9]) == "6"
		and str(row3[10]) == "1" and str(row3[11]) == "0"
		and str(row3[12]) == "1" and str(row3[13]) == "in 1 day"
		and str(row3[14]) == "0" and str(row3[15]) == "0"
		and str(row3[16]) == "X 0, Z 0" and str(row3[17]) == "—"
		and str(row3[18]) == "—" and str(row3[19]) == "0"
		and str(row3[20]) == "0.00" and str(row3[21]) == "0.00"
		and str(row3[24]).contains("Attendance pending: event has not started")
		and str(row3[24]).contains("Expected attendance not modeled")
		and str(row3[24]).contains("Effects or description not modeled"),
		"full.row3") and full_ok
	var row7: Array = rows[2]
	full_ok = _check(str(row7[2]) == "Festival" and str(row7[3]) == "Festival"
		and str(row7[13]) == "in 2 days" and str(row7[19]) == "2,500"
		and str(row7[20]) == "0.15" and str(row7[21]) == "0.45", "full.row7") and full_ok
	var row9: Array = rows[3]
	full_ok = _check(str(row9[2]) == "Night Fair" and str(row9[14]) == "12.50"
		and str(row9[15]) == "-3" and str(row9[16]) == "X 12.50, Z -3"
		and str(row9[23]) == "Street\t\"food\"\nmap", "full.row9_desc") and full_ok
	var row2: Array = rows[4]
	full_ok = _check(str(row2[2]) == "Market" and str(row2[5]) == "Active"
		and str(row2[6]) == "days 2–6" and str(row2[13]) == "2 days left"
		and str(row2[14]) == "0.50" and str(row2[15]) == "0"
		and str(row2[17]) == "17" and str(row2[19]) == "50"
		and str(row2[20]) == "0.50" and str(row2[21]) == "2.50", "full.row2") and full_ok
	var row5: Array = rows[5]
	full_ok = _check(str(row5[2]) == "Harvest Fair" and str(row5[4]) == "active"
		and str(row5[5]) == "Active" and str(row5[13]) == "3 days left"
		and str(row5[17]) == "42" and str(row5[19]) == "120.50"
		and str(row5[20]) == "1.25" and str(row5[21]) == "6.25"
		and str(row5[23]) == "Lanterns\t\"Live\"\nShow", "full.row5") and full_ok
	var row1: Array = rows[6]
	full_ok = _check(str(row1[5]) == "Completed" and str(row1[13]) == "—"
		and str(row1[17]) == "100" and str(row1[24]).contains("Event completed"),
		"full.row1_completed") and full_ok
	var row4: Array = rows[7]
	full_ok = _check(str(row4[14]) == "-2.25" and str(row4[15]) == "5.50"
		and str(row4[16]) == "X -2.25, Z 5.50"
		and str(row4[17]) == "9", "full.row4_coords") and full_ok

	var text_before: String = _panel.export_text()
	escape_ok = _check(text_before.begins_with("# Events calendar — Day 5")
		and text_before.contains("\nID\tKind\tName\tKind label\tStatus\tState\tSchedule\t")
		and text_before.contains("\tMissing\n")
		and text_before.ends_with("\n") and text_before.contains("\t—\t")
		and _panel.tsv_escape("a\tb") == "\"a\tb\""
		and _panel.tsv_escape("a\"b") == "\"a\"\"b\""
		and _panel.tsv_escape("a\nb") == "\"a\nb\""
		and _panel.tsv_escape("a\rb") == "\"a\rb\""
		and _panel.tsv_escape("plain") == "plain", "escape.text") and escape_ok
	escape_ok = _check(text_before.contains("\"Lanterns\t\"\"Live\"\"\nShow\"")
		and text_before.contains("\"Street\t\"\"food\"\"\nmap\""),
		"escape.escaped_cells") and escape_ok

	# Filter and kind flips never change the exported full modeled set.
	var rows_before := JSON.stringify(_panel.export_rows())
	filter_ok = _check(_panel.select_filter("market") and _panel.row_count() == 3,
		"filter.market_rows") and filter_ok
	filter_ok = _check(_panel.actions_visible()
		and JSON.stringify(_panel.export_rows()) == rows_before
		and _panel.export_text() == text_before, "filter.export_full") and filter_ok
	filter_ok = _check(_panel.select_filter("all") and _panel.row_count() == 8,
		"filter.all_rows") and filter_ok
	# Filter with zero matches still keeps the full export and actions.
	filter_ok = _check(_panel.select_filter("market") and _panel.filter_count("market") == 3,
		"filter.market_count") and filter_ok
	var no_match_state := payload.duplicate(true)
	no_match_state["upcoming"] = [
		_event(30, "festival", 20, 23, {
			"duration_days": 3, "days_elapsed": 0, "remaining_days": 3,
			"cost": 2500, "happiness_per_day": 0.15, "x": 1.0, "z": 1.0,
		}),
	]
	no_match_state["active"] = []
	no_match_state["completed"] = []
	_panel.refresh(no_match_state)
	var no_match_rows: Array = _panel.export_rows()
	filter_ok = _check(_panel.row_count() == 0 and _panel.is_no_match()
		and _panel.actions_visible() and no_match_rows.size() == 1
		and str(no_match_rows[0][0]) == "30", "filter.no_match_export_full") and filter_ok
	_panel.refresh(payload)
	_panel.select_filter("all")
	text_before = _panel.export_text()
	rows_before = JSON.stringify(_panel.export_rows())

	# --- missing fields keep `—` with explicit reasons ---------------------
	_panel.close()
	_panel.open(_missing_payload())
	await get_tree().process_frame
	var missing_rows: Array = _panel.export_rows()
	status_ok = _check(missing_rows.size() == 2, "missing.rows") and status_ok
	var mrow20: Array = missing_rows[0]
	status_ok = _check(str(mrow20[0]) == "20" and str(mrow20[1]) == "fair"
		and str(mrow20[2]) == "Fair" and str(mrow20[3]) == "Fair"
		and str(mrow20[4]) == "upcoming" and str(mrow20[5]) == "Upcoming"
		and str(mrow20[6]) == "days 12–13" and str(mrow20[7]) == "12"
		and str(mrow20[8]) == "14" and str(mrow20[9]) == "13"
		and str(mrow20[10]) == "2" and str(mrow20[11]) == "—"
		and str(mrow20[12]) == "2" and str(mrow20[13]) == "in 2 days"
		and str(mrow20[14]) == "—" and str(mrow20[15]) == "—"
		and str(mrow20[16]) == "—" and str(mrow20[17]) == "—"
		and str(mrow20[18]) == "—" and str(mrow20[19]) == "—"
		and str(mrow20[20]) == "—" and str(mrow20[21]) == "—"
		and str(mrow20[23]) == "—", "missing.row20_cells") and status_ok
	var m20: String = str(mrow20[24])
	status_ok = _check(m20.contains("Cost unavailable")
		and m20.contains("Location unavailable")
		and m20.contains("Attendance pending: event has not started")
		and m20.contains("Expected attendance not modeled")
		and m20.contains("Happiness per day unavailable")
		and m20.contains("Happiness total unavailable")
		and m20.contains("Days elapsed unavailable")
		and m20.contains("Effects or description not modeled"),
		"missing.row20_reasons") and status_ok
	var mrow21: Array = missing_rows[1]
	status_ok = _check(str(mrow21[0]) == "21" and str(mrow21[1]) == "—"
		and str(mrow21[2]) == "—" and str(mrow21[3]) == "—"
		and str(mrow21[5]) == "Completed" and str(mrow21[6]) == "—"
		and str(mrow21[7]) == "—" and str(mrow21[8]) == "—"
		and str(mrow21[9]) == "—" and str(mrow21[10]) == "—"
		and str(mrow21[11]) == "—" and str(mrow21[12]) == "—"
		and str(mrow21[13]) == "—" and str(mrow21[17]) == "—",
		"missing.row21_cells") and status_ok
	var m21: String = str(mrow21[24])
	status_ok = _check(m21.contains("Kind unavailable")
		and m21.contains("Start day unavailable")
		and m21.contains("End day unavailable")
		and m21.contains("Schedule unavailable")
		and m21.contains("Last day unavailable")
		and m21.contains("Duration unavailable")
		and m21.contains("Days elapsed unavailable")
		and m21.contains("Event completed")
		and m21.contains("Attendance unavailable"), "missing.row21_reasons") and status_ok
	_panel.close()

	# --- copy exact/clipboard seam; export atomic/overwrite/dir ------------
	_panel.open(payload)
	await get_tree().process_frame
	text_before = _panel.export_text()
	var target := base.path_join("out").path_join("events.tsv")
	_panel.focus_copy()
	var copy_result: Dictionary = _panel.copy_events()
	copy_ok = _check(bool(copy_result.get("ok", false))
		and str(copy_result.get("text", "")) == text_before
		and int(copy_result.get("rows", 0)) == 8
		and _panel.last_copied_text() == text_before
		and _panel.last_announcement() == _panel.status_text()
		and _panel.last_announcement_kind() == "copy"
		and JSON.stringify(_panel._state) == state_before, "copy.exact_state") and copy_ok
	copy_ok = _check(str(copy_result.get("status", "")) in ["copied", "unavailable"]
		and (_panel.status_text() == "Clipboard unavailable; 8 event rows recorded."
			or _panel.status_text() == "Copied 8 event rows."),
		"copy.status") and copy_ok
	var copy_req: int = _panel.copy_requests()
	copy_ok = _check(_panel.handle_key(KEY_C, false, true)
		and _panel.copy_requests() == copy_req + 1, "copy.ctrl_c") and copy_ok
	copy_ok = _check(JSON.stringify(_panel._state) == state_before,
		"copy.non_mutating") and copy_ok

	var export_before_main: int = _panel.export_requests()
	var exported: Dictionary = _panel.export_events(target)
	export_ok = _check(bool(exported.get("ok", false))
		and bool(exported.get("written", false))
		and int(exported.get("rows", 0)) == 8
		and int(exported.get("bytes", 0)) == text_before.to_utf8_buffer().size(),
		"export.ok") and export_ok
	export_ok = _check(FileAccess.file_exists(target)
		and FileAccess.get_file_as_string(target) == text_before
		and not FileAccess.file_exists(target + ".tmp"), "export.content") and export_ok
	export_ok = _check(_panel.last_exported_text() == text_before
		and _panel.last_export_path() == ProjectSettings.globalize_path(target)
		and _panel.last_announcement_kind() == "export"
		and _panel.status_text() == "Exported 8 event rows to events.tsv.",
		"export.accessors") and export_ok
	var overwritten: Dictionary = _panel.export_events(target)
	export_ok = _check(bool(overwritten.get("ok", false))
		and FileAccess.get_file_as_string(target) == text_before
		and not FileAccess.file_exists(target + ".tmp"), "export.overwrite_atomic") and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = _panel.export_events(dir_target)
	export_ok = _check(bool(dir_result.get("ok", false))
		and str(dir_result.get("file", "")) == dir_target.path_join("events.tsv")
		and FileAccess.file_exists(dir_target.path_join("events.tsv"))
		and FileAccess.get_file_as_string(dir_target.path_join("events.tsv")) == text_before,
		"export.dir_target") and export_ok
	var default_path := base.path_join("default").path_join("events.tsv")
	var default_result: Dictionary = _panel.export_events()
	export_ok = _check(bool(default_result.get("ok", false))
		and FileAccess.file_exists(default_path)
		and _panel.export_filename() == "events.tsv"
		and _panel.export_path() == base.path_join("default").path_join("events.tsv"),
		"export.default_path") and export_ok
	export_ok = _check(JSON.stringify(_panel._state) == state_before
		and _panel.export_requests() == export_before_main + 4,
		"export.state_requests") and export_ok

	# --- bounds and IO failure never clobber final files -------------------
	_panel.set_export_bounds(7, 0)
	var too_many: Dictionary = _panel.export_events(base.path_join("too_many.tsv"))
	bounds_ok = _check(str(too_many.get("status", "")) == "too_large"
		and str(too_many.get("error", "")) == "too_large"
		and not bool(too_many.get("written", true))
		and _panel.status_text() == "Events calendar too large to export."
		and not FileAccess.file_exists(base.path_join("too_many.tsv"))
		and not FileAccess.file_exists(base.path_join("too_many.tsv") + ".tmp")
		and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows") and bounds_ok
	_panel.set_export_bounds(0, 20)
	var too_big: Dictionary = _panel.export_events(base.path_join("too_big.tsv"))
	bounds_ok = _check(str(too_big.get("status", "")) == "too_large"
		and not FileAccess.file_exists(base.path_join("too_big.tsv")),
		"bounds.bytes") and bounds_ok
	_panel.set_export_bounds(0, 0)
	bounds_ok = _check(_panel.export_limits().get("rows", -1) == 1024
		and _panel.export_limits().get("bytes", -1) == 1048576, "bounds.restore") and bounds_ok
	var blocked_parent := base.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failure_target := blocked_parent.path_join("events.tsv")
	var failed: Dictionary = _panel.export_events(failure_target)
	bounds_ok = _check(str(failed.get("status", "")) == "failed"
		and not str(failed.get("error", "")).is_empty()
		and not bool(failed.get("written", true))
		and _panel.status_text().begins_with("Export failed:")
		and _panel.status_text().length() <= A11Y_STATUS_LIMIT
		and not FileAccess.file_exists(failure_target), "bounds.io_failure") and bounds_ok

	# --- focus ring, keyboard, pad, closed/esc behavior ---------------------
	_panel.refresh(payload)
	await get_tree().process_frame
	focus_ok = _check(_panel.focus_copy() and _panel.focused_action() == "copy"
		and _panel.has_action_focus(), "focus.copy") and focus_ok
	focus_ok = _check(_panel.action_focus_neighbors_ok()
		and _panel.copy_button().focus_mode == Control.FOCUS_ALL
		and _panel.export_button().focus_mode == Control.FOCUS_ALL
		and _panel.copy_button().has_theme_stylebox_override("focus")
		and _panel.export_button().has_theme_stylebox_override("focus"),
		"focus.neighbors_ring") and focus_ok
	pad_ok = _check(_panel.handle_pad("ui_right") and _panel.focused_action() == "export"
		and _panel.handle_pad("ui_left") and _panel.focused_action() == "copy",
		"pad.action_switch") and pad_ok
	focus_ok = _check(_panel.handle_key(KEY_RIGHT) and _panel.focused_action() == "export"
		and _panel.handle_key(KEY_LEFT) and _panel.focused_action() == "copy",
		"key.action_switch") and focus_ok
	var copy_before: int = _panel.copy_requests()
	focus_ok = _check(_panel.handle_key(KEY_ENTER)
		and _panel.copy_requests() == copy_before + 1, "key.enter_copy") and focus_ok
	copy_before = _panel.copy_requests()
	focus_ok = _check(_panel.handle_key(KEY_SPACE)
		and _panel.copy_requests() == copy_before + 1, "key.space_copy") and focus_ok
	copy_before = _panel.copy_requests()
	focus_ok = _check(_panel.handle_key(KEY_A)
		and _panel.copy_requests() == copy_before + 1, "key.a_copy") and focus_ok
	focus_ok = _check(_panel.focus_export() and _panel.focused_action() == "export",
		"focus.export") and focus_ok
	var export_before: int = _panel.export_requests()
	pad_ok = _check(_panel.handle_pad("ui_accept")
		and _panel.export_requests() == export_before + 1, "pad.accept_export") and pad_ok
	export_before = _panel.export_requests()
	focus_ok = _check(_panel.handle_key(KEY_ENTER)
		and _panel.export_requests() == export_before + 1, "key.enter_export") and focus_ok
	_panel.focus_copy()
	pad_ok = _check(_panel.handle_pad("ui_up") and _panel.focused_action_id().begins_with("row:"),
		"pad.up_to_row") and pad_ok
	_panel.focus_copy()
	pad_ok = _check(_panel.handle_pad("ui_down") and _panel.focused_action() == "export",
		"pad.down_action") and pad_ok
	# Focus restore across refresh and release when model empties.
	_panel.focus_copy()
	_panel.refresh(payload)
	focus_ok = _check(_panel.has_action_focus() and _panel.focused_action() == "copy",
		"focus.survives_refresh") and focus_ok
	var empty_state := payload.duplicate(true)
	empty_state["upcoming"] = []
	empty_state["active"] = []
	empty_state["completed"] = []
	_panel.refresh(empty_state)
	focus_ok = _check(not _panel.has_action_focus() and not _panel.focus_copy()
		and not _panel.actions_visible(), "focus.releases_empty") and focus_ok
	_panel.refresh(payload)
	# Location picker hides actions and cancel restores them/focus picker.
	_panel.focus_action("pick_location")
	_smoke_key(_panel, KEY_ENTER)
	focus_ok = _check(_panel.is_picking_location() and not _panel.actions_visible()
		and not _panel.copy_button().visible, "picker.hides_actions") and focus_ok
	_smoke_key(_panel, KEY_ESCAPE)
	focus_ok = _check(not _panel.is_picking_location() and _panel.actions_visible()
		and _panel.focused_action_id() == "pick_location", "picker.restores_actions") and focus_ok
	# Esc/B behavior unchanged while action focused.
	_panel.focus_copy()
	_smoke_key(_panel, KEY_ESCAPE)
	focus_ok = _check(not _panel.is_open()
		and not _panel.actions_visible()
		and not _panel.action_ids().has("copy"), "focus.esc_closes") and focus_ok
	_panel.open(payload)
	await get_tree().process_frame
	_panel.focus_export()
	_smoke_key(_panel, KEY_B)
	focus_ok = _check(not _panel.is_open(), "focus.b_closes") and focus_ok
	_panel.open(payload)
	await get_tree().process_frame

	# --- EN/DE/pseudo labels, headers, statuses and a11y bounds ------------
	var en_copy_label: String = _panel.copy_button().text
	var en_export_label: String = _panel.export_button().text
	var en_columns: Array = _panel.export_columns().duplicate()
	_panel.copy_events()
	var en_copy_status: String = _panel.status_text()
	var en_snapshot: Dictionary = _panel.accessibility_snapshot()
	i18n.set_locale("de")
	_panel.configure(i18n)
	_panel.refresh(payload)
	await get_tree().process_frame
	var de_copy_label: String = _panel.copy_button().text
	var de_export_label: String = _panel.export_button().text
	var de_columns: Array = _panel.export_columns()
	_panel.copy_events()
	var de_copy_status: String = _panel.status_text()
	var de_snapshot: Dictionary = _panel.accessibility_snapshot()
	var de_target := base.path_join("de.tsv")
	var de_result: Dictionary = _panel.export_events(de_target)
	i18n_ok = _check(de_copy_label == "Kopieren"
		and de_export_label == "TSV exportieren"
		and de_copy_label != en_copy_label
		and de_export_label != en_export_label
		and str(de_columns[1]) == "Art"
		and str(de_columns[5]) == "Zustand"
		and str(de_columns[8]) == "Endtag"
		and str(de_columns[24]) == "Fehlend"
		and de_columns != en_columns, "i18n.de_labels_columns") and i18n_ok
	i18n_ok = _check(de_copy_status.contains("Zwischenablage")
		and de_copy_status.contains("Veranstaltungszeilen")
		and de_copy_status != en_copy_status
		and _panel.status_text().contains("Veranstaltungszeilen")
		and not _panel.status_text().contains("!base.ui.")
		and not FileAccess.get_file_as_string(de_target).contains("!base.ui.")
		and bool(de_result.get("ok", false)), "i18n.de_status") and i18n_ok
	i18n_ok = _check(str(de_snapshot.get("copy", "")) == "Kopieren"
		and str(de_snapshot.get("export", "")) == "TSV exportieren"
		and str(de_snapshot.get("copy_desc", "")) != str(en_snapshot.get("copy_desc", ""))
		and str(de_snapshot.get("export_desc", "")) != str(en_snapshot.get("export_desc", ""))
		and str(de_snapshot.get("status", "")) != str(en_snapshot.get("status", ""))
		and not str(de_snapshot.get("status", "")).is_empty()
		and not str(de_snapshot.get("status", "")).contains("!base.ui."),
		"i18n.de_a11y") and i18n_ok
	# DE missing reasons are localized.
	_panel.close()
	_panel.open(_missing_payload())
	await get_tree().process_frame
	var de_missing_rows: Array = _panel.export_rows()
	var de_reason: String = str(de_missing_rows[0][24])
	i18n_ok = _check(de_reason.contains("Kosten nicht verfügbar")
		and de_reason.contains("Ort nicht verfügbar")
		and de_reason.contains("Teilnahme ausstehend")
		and not de_reason.contains("Cost unavailable"), "i18n.de_reasons") and i18n_ok
	_panel.close()
	i18n.set_locale("en")
	_panel.configure(i18n)
	_panel.open(payload)
	await get_tree().process_frame

	# Pseudo expansion bounds.
	var pseudo_table := {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.events."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	i18n.set_override_table(pseudo_table)
	_panel.configure(i18n)
	_panel.refresh(payload)
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = _panel.accessibility_snapshot()
	_panel.copy_events()
	var pseudo_status: String = _panel.status_text()
	var pseudo_live: String = _panel.live_region().text
	var pseudo_announcement: String = _panel.last_announcement()
	var pseudo_target := base.path_join("pseudo.tsv")
	var pseudo_result: Dictionary = _panel.export_events(pseudo_target)
	var pseudo_file: String = FileAccess.get_file_as_string(pseudo_target)
	i18n_ok = _check(_panel.copy_button().text.contains("«")
		and _panel.export_button().text.contains("«")
		and str(pseudo_snapshot.get("copy", "")).contains("«")
		and str(pseudo_snapshot.get("export", "")).contains("«")
		and not _panel.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels") and i18n_ok
	i18n_ok = _check(pseudo_status.length() <= A11Y_STATUS_LIMIT
		and pseudo_live.length() <= A11Y_NAME_LIMIT
		and pseudo_announcement.length() <= A11Y_NAME_LIMIT
		and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
		and str(pseudo_snapshot.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT
		and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
		and str(pseudo_snapshot.get("export_desc", "")).length() <= A11Y_DESC_LIMIT
		and str(pseudo_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT
		and not pseudo_status.contains("!base.ui."),
		"i18n.pseudo_bounds") and i18n_ok
	i18n_ok = _check(bool(pseudo_result.get("ok", false))
		and pseudo_file == _panel.export_text()
		and pseudo_file == _panel.last_copied_text(),
		"i18n.pseudo_export") and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	_panel.configure(i18n)
	_panel.refresh(payload)
	await get_tree().process_frame
	i18n_ok = _check(_panel.copy_button().text == en_copy_label
		and _panel.export_button().text == en_export_label
		and _panel.export_columns() == en_columns, "i18n.en_restore") and i18n_ok

	# --- real world routing: Ctrl+C, pad, photo, readonly checksums --------
	var reduced_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	readonly_ok = _check(world.events_panel != null, "world.panel") and readonly_ok
	if world.events_panel != null:
		var world_panel = world.events_panel
		world_panel.set_export_dir(base.path_join("world"))
		var road: Dictionary = world._add_road(180.0, 125.0, 200.0, 125.0)
		pad_ok = _check(bool(road.get("ok", false)), "world.road_fixture") and pad_ok
		var sched: Dictionary = world.core.event_schedule_at(world.SEED, "market", 0.0, 0.0)
		pad_ok = _check(bool(sched.get("ok", false)), "world.schedule_fixture") and pad_ok
		world._refresh_events_state(true)
		var before_checks := _world_checksums(world.core)
		var save_ok: bool = world._save_world(false)
		pad_ok = _check(save_ok and FileAccess.file_exists(world.save_path),
			"world.save_fixture") and pad_ok
		var save_before: PackedByteArray = FileAccess.get_file_as_bytes(world.save_path)
		pad_ok = _check(world._open_events_panel() and world_panel.is_open()
			and world_panel.actions_visible(), "world.open_calendar") and pad_ok
		await get_tree().process_frame
		world_panel.focus_copy()
		var world_copy_req: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(world_panel.copy_requests() == world_copy_req + 1
			and world_panel.has_action_focus()
			and world_panel.focused_action() == "copy", "world.ctrl_c_copy") and pad_ok
		world_panel.focus_export()
		var world_export_req: int = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(world_panel.export_requests() == world_export_req + 1
			and FileAccess.file_exists(base.path_join("world").path_join("events.tsv")),
			"world.space_export") and pad_ok
		world._unhandled_input(_key(KEY_LEFT))
		pad_ok = _check(world_panel.focused_action() == "copy", "world.key_left_switch") and pad_ok
		world._input(_pad_event(JOY_BUTTON_DPAD_RIGHT))
		pad_ok = _check(world_panel.focused_action() == "export",
			"world.pad_right_switch") and pad_ok
		world_panel.focus_export()
		world_export_req = world_panel.export_requests()
		world._input(_pad_event(JOY_BUTTON_A))
		pad_ok = _check(world_panel.export_requests() == world_export_req + 1,
			"world.pad_a_export") and pad_ok
		# Photo mode closes/hides the calendar and refuses actions.
		pad_ok = _check(world._enter_photo_mode(), "world.photo_enter") and pad_ok
		pad_ok = _check(not world_panel.is_open() and not world_panel.visible
			and not world_panel.actions_visible(), "world.photo_hides") and pad_ok
		var photo_copy: Dictionary = world_panel.copy_events()
		pad_ok = _check(str(photo_copy.get("status", "")) == "closed"
			and str(photo_copy.get("text", "x")).is_empty()
			and not world._open_events_panel(), "world.photo_refuses") and pad_ok
		pad_ok = _check(world._exit_photo_mode() and world_panel.visible
			and not world_panel.is_open(), "world.photo_restores") and pad_ok
		readonly_ok = _check(_world_checksums(world.core) == before_checks
			and FileAccess.get_file_as_bytes(world.save_path) == save_before
			and str(world.events_state_cache.get("checksum", "")) != "",
			"world.readonly_checksums") and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)

	# --- repeated copy/export deterministic and state untouched ------------
	_panel.refresh(payload)
	var model_state := JSON.stringify(_panel._state)
	var stable_text: String = _panel.export_text()
	var stable_rows := JSON.stringify(_panel.export_rows())
	for _index in 3:
		_panel.copy_events()
		_panel.export_events(target)
	readonly_ok = _check(JSON.stringify(_panel._state) == model_state
		and _panel.export_text() == stable_text
		and JSON.stringify(_panel.export_rows()) == stable_rows
		and FileAccess.get_file_as_string(target) == stable_text,
		"readonly.deterministic") and readonly_ok

	_panel.queue_free()
	_remove_tree(base)
	_report(copy_ok, export_ok, full_ok, filter_ok, status_ok, escape_ok,
		absent_ok, empty_ok, bounds_ok, focus_ok, pad_ok, i18n_ok, readonly_ok)


func _report(copy_ok: bool, export_ok: bool, full_ok: bool, filter_ok: bool,
		status_ok: bool, escape_ok: bool, absent_ok: bool, empty_ok: bool,
		bounds_ok: bool, focus_ok: bool, pad_ok: bool, i18n_ok: bool,
		readonly_ok: bool) -> void:
	var flags := {
		"copy": copy_ok, "export": export_ok, "full": full_ok,
		"filter": filter_ok, "status": status_ok, "escape": escape_ok,
		"absent": absent_ok, "empty": empty_ok, "bounds": bounds_ok,
		"focus": focus_ok, "pad": pad_ok, "i18n": i18n_ok,
		"readonly": readonly_ok,
	}
	if _failures.is_empty():
		print(
			"EVENTS_EXPORT status=ok checks=%d copy=%d export=%d full=%d filter=%d status=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(copy_ok), _flag(export_ok), _flag(full_ok),
				_flag(filter_ok), _flag(status_ok), _flag(escape_ok),
				_flag(absent_ok), _flag(empty_ok), _flag(bounds_ok),
				_flag(focus_ok), _flag(pad_ok), _flag(i18n_ok),
				_flag(readonly_ok),
			]
		)
		print("EVENTS_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("EVENTS_EXPORT_FAIL %s" % failure)
	print(
		"EVENTS_EXPORT status=failed checks=%d copy=%d export=%d full=%d filter=%d status=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks, _flag(copy_ok), _flag(export_ok), _flag(full_ok),
			_flag(filter_ok), _flag(status_ok), _flag(escape_ok),
			_flag(absent_ok), _flag(empty_ok), _flag(bounds_ok),
			_flag(focus_ok), _flag(pad_ok), _flag(i18n_ok),
			_flag(readonly_ok),
		]
	)
	print("EVENTS_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _smoke_key(panel, code: int, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	panel.handle_key(code, false, ctrl)


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _pad_event(button: int) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	return event


func _world_checksums(core) -> Dictionary:
	var population: Dictionary = core.population_state()
	var economy: Dictionary = core.economy_state()
	var construction: Dictionary = core.construction_sites()
	var events_state: Dictionary = core.events_state()
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(core.utilities_checksum()),
		"services": str(core.services_checksum()),
		"events": str(events_state.get("checksum", "")),
	}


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
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
