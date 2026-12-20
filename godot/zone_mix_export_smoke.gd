extends Control

## Headless contract for F1 dashboard Zone mix Copy / Export TSV.
## Covers the full modeled city and every settlement row in deterministic
## ascending id order independent of the selected scope and payload order;
## all zone kinds, totals, percentages, and home/work mix; TSV escaping;
## missing/zero/unavailable rows with localized reasons; atomic export,
## overwrite, directory targets, bounds/IO refusals, closed/empty/unavailable
## refusal; focusable Copy/Export actions, Enter/Space/A/click, Left/Right pair
## switching, Ctrl+C, pad/world/photo routing; EN/DE/pseudo labels and bounded
## a11y; and unchanged panel/world state, checksums, and save bytes.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const ZoneMixPanel = preload("res://zone_mix_panel.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const COL_SCOPE := 0
const COL_ID := 1
const COL_NAME := 2
const COL_RES := 3
const COL_COM := 4
const COL_IND := 5
const COL_PARK := 6
const COL_TOTAL := 7
const COL_RES_PCT := 8
const COL_COM_PCT := 9
const COL_IND_PCT := 10
const COL_PARK_PCT := 11
const COL_HOME := 12
const COL_WORK := 13
const COL_HOME_PCT := 14
const COL_WORK_PCT := 15
const COL_STATE := 16
const COL_REASON := 17
const COL_COUNT := 18

const EXPORT_KEYS := [
	"base.ui.zone_mix.copy",
	"base.ui.zone_mix.copy_desc",
	"base.ui.zone_mix.export",
	"base.ui.zone_mix.export_desc",
	"base.ui.zone_mix.copy_empty",
	"base.ui.zone_mix.copy_unavailable",
	"base.ui.zone_mix.copy_closed",
	"base.ui.zone_mix.export_empty",
	"base.ui.zone_mix.export_unavailable",
	"base.ui.zone_mix.export_closed",
	"base.ui.zone_mix.copied",
	"base.ui.zone_mix.copy_clipboard_unavailable",
	"base.ui.zone_mix.exported",
	"base.ui.zone_mix.export_failed",
	"base.ui.zone_mix.export_too_large",
	"base.ui.zone_mix.a11y.live",
	"base.ui.zone_mix.export.summary",
	"base.ui.zone_mix.export.city",
	"base.ui.zone_mix.export.scope.city",
	"base.ui.zone_mix.export.scope.settlement",
	"base.ui.zone_mix.export.state.available",
	"base.ui.zone_mix.export.state.unavailable",
	"base.ui.zone_mix.export.state.empty",
	"base.ui.zone_mix.export.reason.count",
	"base.ui.zone_mix.export.reason.mix",
	"base.ui.zone_mix.export.reason.empty",
	"base.ui.zone_mix.export.reason.id",
	"base.ui.zone_mix.export.reason.name",
	"base.ui.zone_mix.export.column.scope",
	"base.ui.zone_mix.export.column.settlement_id",
	"base.ui.zone_mix.export.column.name",
	"base.ui.zone_mix.export.column.residential",
	"base.ui.zone_mix.export.column.commercial",
	"base.ui.zone_mix.export.column.industrial",
	"base.ui.zone_mix.export.column.park",
	"base.ui.zone_mix.export.column.total",
	"base.ui.zone_mix.export.column.residential_percent",
	"base.ui.zone_mix.export.column.commercial_percent",
	"base.ui.zone_mix.export.column.industrial_percent",
	"base.ui.zone_mix.export.column.park_percent",
	"base.ui.zone_mix.export.column.home_cells",
	"base.ui.zone_mix.export.column.work_cells",
	"base.ui.zone_mix.export.column.home_percent",
	"base.ui.zone_mix.export.column.work_percent",
	"base.ui.zone_mix.export.column.state",
	"base.ui.zone_mix.export.column.reason",
]

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _counts(res: int, com: int, ind: int, park: int) -> Dictionary:
	return {
		"residential": res,
		"commercial": com,
		"industrial": ind,
		"park": park,
		"total": res + com + ind + park,
	}


func _mix(home: int, work: int) -> Dictionary:
	var total := home + work
	var home_share := 0.0
	var work_share := 0.0
	if total > 0:
		home_share = float(home) / float(total)
		work_share = float(work) / float(total)
	return {
		"home_cells": home,
		"work_cells": work,
		"total": total,
		"home_share": home_share,
		"work_share": work_share,
	}


func _payload() -> Dictionary:
	return {
		"ok": true,
		"seed": SEED,
		"cell_m": 4.0,
		"count": 13,
		"checksum": "0000000000000000",
		"counts": _counts(6, 2, 3, 2),
		"mix": _mix(6, 5),
		"settlement_count": 6,
		"settlements": [
			{
				"id": 7,
				"name": "Beta",
				"counts": _counts(1, 0, 3, 1),
			},
			{
				"id": 2,
				"name": "Alpha\t\"North\"\nAnnex",
				"counts": _counts(4, 2, 0, 1),
				"mix": _mix(4, 2),
			},
			{
				"id": 5,
				"name": "Gamma",
				"counts": _counts(0, 0, 0, 0),
				"mix": _mix(0, 0),
			},
			{
				"id": 9,
				"name": "Delta",
				"counts": {"residential": 2, "commercial": 1, "industrial": 0},
			},
			{
				"id": 11,
				"name": "NoCounts",
				"mix": null,
			},
			"not-a-record",
			{
				"name": "No id",
				"counts": _counts(1, 1, 1, 1),
			},
		],
	}


func _world_checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_checksum()),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.industry_checksum()),
		str(core.utilities_checksum()),
		str(core.services_checksum()),
		str(core.zone_state(SEED).get("checksum", "")),
		str(core.settlements().get("checksum", "")),
		str(core.zone_mix_state(SEED).get("checksum", "")),
	]


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var out := ""
	for index in text.length():
		var character := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(character, character))
	return out


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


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

	var i18n = WorldI18n.new("en")
	var panel = ZoneMixPanel.new()
	panel.name = "ZoneMixExportPanel"
	add_child(panel)
	panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join("zone_mix_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	panel.set_export_dir(base.path_join("default"))
	var payload := _payload()
	panel.refresh(payload, -1)
	await get_tree().process_frame

	# --- full model, city + sorted settlements, headings/rows ---------------
	full_ok = _check(panel.rows().size() == 4, "full.ui_rows_unchanged") and full_ok
	full_ok = _check(panel.actions_visible(), "full.actions_visible") and full_ok
	full_ok = _check(not panel.copy_button().disabled
		and not panel.export_button().disabled, "full.actions_enabled") and full_ok
	full_ok = _check(panel.copy_button().focus_mode == Control.FOCUS_ALL
		and panel.export_button().focus_mode == Control.FOCUS_ALL,
		"full.actions_focus_mode") and full_ok
	full_ok = _check(panel.export_columns().size() == COL_COUNT,
		"full.column_count") and full_ok
	full_ok = _check(panel.export_columns() == [
		"Scope", "Settlement ID", "Name",
		"Residential cells", "Commercial cells", "Industrial cells", "Park cells",
		"Total zoned cells", "Residential %", "Commercial %", "Industrial %",
		"Park %", "Home cells", "Work cells", "Home %", "Work %",
		"State", "Reason",
	], "full.en_columns") and full_ok

	var rows := panel.export_rows()
	full_ok = _check(rows.size() == 7, "full.row_count") and full_ok
	if rows.size() == 7:
		var city: Array = rows[0]
		full_ok = _check(
			str(city[COL_SCOPE]) == "City"
				and str(city[COL_ID]) == "—"
				and str(city[COL_NAME]) == "City-wide"
				and str(city[COL_RES]) == "6"
				and str(city[COL_COM]) == "2"
				and str(city[COL_IND]) == "3"
				and str(city[COL_PARK]) == "2"
				and str(city[COL_TOTAL]) == "13"
				and str(city[COL_RES_PCT]) == "46%"
				and str(city[COL_COM_PCT]) == "16%"
				and str(city[COL_IND_PCT]) == "23%"
				and str(city[COL_PARK_PCT]) == "15%"
				and str(city[COL_HOME]) == "6"
				and str(city[COL_WORK]) == "5"
				and str(city[COL_HOME_PCT]) == "55%"
				and str(city[COL_WORK_PCT]) == "45%"
				and str(city[COL_STATE]) == "Available"
				and str(city[COL_REASON]).is_empty(),
			"full.city_row"
		) and full_ok
		var alpha: Array = rows[1]
		full_ok = _check(
			str(alpha[COL_SCOPE]) == "Settlement"
				and str(alpha[COL_ID]) == "2"
				and str(alpha[COL_NAME]) == "Alpha\t\"North\"\nAnnex"
				and str(alpha[COL_RES]) == "4"
				and str(alpha[COL_COM]) == "2"
				and str(alpha[COL_IND]) == "0"
				and str(alpha[COL_PARK]) == "1"
				and str(alpha[COL_TOTAL]) == "7"
				and str(alpha[COL_RES_PCT]) == "57%"
				and str(alpha[COL_COM_PCT]) == "29%"
				and str(alpha[COL_IND_PCT]) == "0%"
				and str(alpha[COL_PARK_PCT]) == "14%"
				and str(alpha[COL_HOME]) == "4"
				and str(alpha[COL_WORK]) == "2"
				and str(alpha[COL_HOME_PCT]) == "67%"
				and str(alpha[COL_WORK_PCT]) == "33%"
				and str(alpha[COL_STATE]) == "Available"
				and str(alpha[COL_REASON]).is_empty(),
			"full.alpha_row"
		) and full_ok
		var gamma: Array = rows[2]
		full_ok = _check(
			str(gamma[COL_ID]) == "5"
				and str(gamma[COL_RES]) == "—"
				and str(gamma[COL_TOTAL]) == "—"
				and str(gamma[COL_RES_PCT]) == "—"
				and str(gamma[COL_HOME]) == "—"
				and str(gamma[COL_STATE]) == "Empty"
				and str(gamma[COL_REASON]) == "No zoned cells yet",
			"full.zero_row"
		) and full_ok
		var beta: Array = rows[3]
		full_ok = _check(
			str(beta[COL_ID]) == "7"
				and str(beta[COL_RES]) == "1"
				and str(beta[COL_COM]) == "0"
				and str(beta[COL_IND]) == "3"
				and str(beta[COL_PARK]) == "1"
				and str(beta[COL_TOTAL]) == "5"
				and str(beta[COL_RES_PCT]) == "20%"
				and str(beta[COL_COM_PCT]) == "0%"
				and str(beta[COL_IND_PCT]) == "60%"
				and str(beta[COL_PARK_PCT]) == "20%"
				and str(beta[COL_HOME]) == "1"
				and str(beta[COL_WORK]) == "3"
				and str(beta[COL_HOME_PCT]) == "25%"
				and str(beta[COL_WORK_PCT]) == "75%"
				and str(beta[COL_STATE]) == "Available",
			"full.beta_derived_mix"
		) and full_ok
		var delta: Array = rows[4]
		absent_ok = _check(
			str(delta[COL_ID]) == "9"
				and str(delta[COL_RES]) == "2"
				and str(delta[COL_COM]) == "1"
				and str(delta[COL_IND]) == "0"
				and str(delta[COL_PARK]) == "—"
				and str(delta[COL_TOTAL]) == "—"
				and str(delta[COL_RES_PCT]) == "—"
				and str(delta[COL_HOME]) == "—"
				and str(delta[COL_STATE]) == "Unavailable"
				and str(delta[COL_REASON]).contains("Cell count unavailable: Park")
				and str(delta[COL_REASON]).contains("Home/work mix unavailable"),
			"absent.missing_kind_reason"
		) and absent_ok
		var no_counts: Array = rows[5]
		absent_ok = _check(
			str(no_counts[COL_ID]) == "11"
				and str(no_counts[COL_NAME]) == "NoCounts"
				and str(no_counts[COL_RES]) == "—"
				and str(no_counts[COL_PARK]) == "—"
				and str(no_counts[COL_TOTAL]) == "—"
				and str(no_counts[COL_STATE]) == "Unavailable"
				and str(no_counts[COL_REASON]).contains(
					"Cell count unavailable: Residential")
				and str(no_counts[COL_REASON]).contains(
					"Cell count unavailable: Park")
				and str(no_counts[COL_REASON]).contains(
					"Home/work mix unavailable"),
			"absent.no_counts_reason"
		) and absent_ok
		var no_id: Array = rows[6]
		absent_ok = _check(
			str(no_id[COL_ID]) == "—"
				and str(no_id[COL_NAME]) == "No id"
				and str(no_id[COL_RES]) == "1"
				and str(no_id[COL_TOTAL]) == "4"
				and str(no_id[COL_STATE]) == "Available"
				and str(no_id[COL_REASON]) == "Settlement ID unavailable",
			"absent.missing_id_reason"
		) and absent_ok
	else:
		full_ok = _check(false, "full.rows_missing") and full_ok

	var text_before := panel.export_text()
	full_ok = _check(text_before.begins_with(
		"# Zone mix — 13 zoned cells · 6 settlements\n"), "full.summary") and full_ok
	full_ok = _check(text_before.ends_with("\n")
		and not text_before.ends_with("\n\n"), "full.trailing_newline") and full_ok
	escape_ok = _check(panel.tsv_escape("plain") == "plain"
		and panel.tsv_escape("a\tb") == "\"a\tb\""
		and panel.tsv_escape("a\"b") == "\"a\"\"b\""
		and panel.tsv_escape("a\nb") == "\"a\nb\""
		and panel.tsv_escape("a\rb") == "\"a\rb\"", "escape.fields") and escape_ok
	escape_ok = _check(
		text_before.contains("\"Alpha\t\"\"North\"\"\nAnnex\""),
		"escape.quoted_newline_name"
	) and escape_ok

	# Payload order and selected scope never change the exported full model.
	var reversed := _payload()
	var reversed_rows: Array = reversed["settlements"]
	reversed_rows.reverse()
	panel.refresh(reversed, -1)
	full_ok = _check(panel.export_text() == text_before
		and panel.export_rows() == rows, "full.payload_order") and full_ok
	panel.refresh(payload, 2)
	full_ok = _check(panel.export_text() == text_before,
		"full.selected_settlement_scope") and full_ok
	panel.refresh(payload, 5)
	full_ok = _check(panel.actions_visible()
		and panel.export_text() == text_before,
		"full.selected_empty_scope") and full_ok
	panel.refresh(payload, -1)

	# Absent settlement lists never fabricate settlement rows.
	panel.refresh({"ok": true, "counts": _counts(1, 1, 1, 1), "mix": _mix(1, 2)}, -1)
	absent_ok = _check(panel.export_rows().size() == 1
		and str(panel.export_rows()[0][COL_SCOPE]) == "City",
		"absent.no_fabricated_rows") and absent_ok
	panel.refresh({"ok": true, "counts": _counts(1, 1, 1, 1),
		"settlements": []}, -1)
	absent_ok = _check(panel.export_rows().size() == 1,
		"absent.empty_settlement_list") and absent_ok
	panel.refresh(payload, -1)
	await get_tree().process_frame

	# --- copy seam: exact TSV, headless fallback, Ctrl+C, click -------------
	var state_before := JSON.stringify(panel.state())
	panel.focus_copy()
	var announced_before := panel.announce_count()
	var copy: Dictionary = panel.copy_zone_mix()
	copy_ok = _check(bool(copy.get("ok", false))
		and int(copy.get("rows", 0)) == 7
		and str(copy.get("text", "")) == text_before
		and panel.last_copied_text() == text_before
		and panel.last_copy_result().get("text", "") == text_before,
		"copy.exact") and copy_ok
	copy_ok = _check(str(copy.get("status", "")) in ["copied", "unavailable"]
		and str(copy.get("reason", "")) in ["", "headless", "no_clipboard"]
		and panel.status_text() == panel.last_announcement()
		and panel.last_announcement_kind() == "copy"
		and panel.announce_count() == announced_before + 1,
		"copy.status") and copy_ok
	copy_ok = _check(not panel.status_text().contains("!base.ui."),
		"copy.status_localized") and copy_ok
	var requests_before := panel.copy_requests()
	copy_ok = _check(panel.handle_key(KEY_C, false, true)
		and panel.copy_requests() == requests_before + 1,
		"copy.ctrl_c") and copy_ok
	requests_before = panel.copy_requests()
	panel.copy_button().pressed.emit()
	copy_ok = _check(panel.copy_requests() == requests_before + 1,
		"copy.click_pressed") and copy_ok
	copy_ok = _check(JSON.stringify(panel.state()) == state_before,
		"copy.state_unchanged") and copy_ok

	# --- export atomic, overwrite, directory target, default filename -------
	var target := base.path_join("out").path_join("zone_mix.tsv")
	var exported: Dictionary = panel.export_zone_mix(target)
	export_ok = _check(bool(exported.get("ok", false))
		and bool(exported.get("written", false))
		and int(exported.get("rows", 0)) == 7
		and int(exported.get("bytes", -1)) == text_before.to_utf8_buffer().size(),
		"export.ok") and export_ok
	export_ok = _check(FileAccess.file_exists(target)
		and FileAccess.get_file_as_string(target) == text_before
		and not FileAccess.file_exists(target + ".tmp"),
		"export.content_atomic") and export_ok
	export_ok = _check(panel.last_exported_text() == text_before
		and panel.last_export_path() == ProjectSettings.globalize_path(target)
		and panel.last_announcement_kind() == "export"
		and panel.last_announcement() == panel.status_text(),
		"export.accessors") and export_ok
	var second: Dictionary = panel.export_zone_mix(target)
	export_ok = _check(bool(second.get("ok", false))
		and FileAccess.get_file_as_string(target) == text_before,
		"export.overwrite") and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_zone_mix(dir_target)
	export_ok = _check(bool(dir_result.get("ok", false))
		and FileAccess.file_exists(dir_target.path_join("zone_mix.tsv"))
		and FileAccess.get_file_as_string(dir_target.path_join("zone_mix.tsv"))
			== text_before,
		"export.dir_target") and export_ok
	var default_result: Dictionary = panel.export_zone_mix()
	var default_target := base.path_join("default").path_join("zone_mix.tsv")
	export_ok = _check(bool(default_result.get("ok", false))
		and panel.export_filename() == "zone_mix.tsv"
		and panel.export_path().ends_with("zone_mix.tsv")
		and FileAccess.file_exists(default_target)
		and FileAccess.get_file_as_string(default_target) == text_before,
		"export.default_path") and export_ok
	export_ok = _check(JSON.stringify(panel.state()) == state_before
		and panel.export_requests() == 4, "export.state_and_requests") and export_ok

	# --- bounds and IO failure refuse without clobbering or tmp leftovers ---
	panel.set_export_bounds(6, 1_048_576)
	var too_many: Dictionary = panel.export_zone_mix(target)
	bounds_ok = _check(str(too_many.get("status", "")) == "too_large"
		and not bool(too_many.get("written", true))
		and FileAccess.get_file_as_string(target) == text_before
		and not FileAccess.file_exists(target + ".tmp"),
		"bounds.rows_cap_no_clobber") and bounds_ok
	panel.set_export_bounds(0, 16)
	var too_big_path := base.path_join("too_big.tsv")
	var too_big: Dictionary = panel.export_zone_mix(too_big_path)
	bounds_ok = _check(str(too_big.get("status", "")) == "too_large"
		and not FileAccess.file_exists(too_big_path)
		and not FileAccess.file_exists(too_big_path + ".tmp"),
		"bounds.bytes_cap") and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(panel.export_limits() == {
		"rows": ZoneMixPanel.MAX_EXPORT_ROWS,
		"bytes": ZoneMixPanel.MAX_EXPORT_BYTES,
	}, "bounds.restore_limits") and bounds_ok
	export_ok = _check(bool(panel.export_within_bounds()), "bounds.restored_ok") and export_ok
	var blocked_parent := base.path_join("blocked_parent")
	var block := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if block != null:
		block.store_string("not a directory")
		block.close()
	var failed: Dictionary = panel.export_zone_mix(blocked_parent.path_join("x.tsv"))
	bounds_ok = _check(str(failed.get("status", "")) == "failed"
		and not str(failed.get("error", "")).is_empty()
		and not bool(failed.get("written", true))
		and panel.status_text().contains("Export failed")
		and not panel.status_text().contains("!base.ui."),
		"bounds.io_failure") and bounds_ok

	# --- empty/unavailable/closed refusal and hidden actions ----------------
	panel.refresh({"ok": true, "counts": _counts(0, 0, 0, 0),
		"settlements": [{"id": 1, "name": "Zero", "counts": _counts(0, 0, 0, 0)}]}, -1)
	empty_ok = _check(not panel.actions_visible()
		and panel.copy_button().disabled and panel.export_button().disabled,
		"empty.actions_hidden") and empty_ok
	empty_ok = _check(panel.export_rows().is_empty() and panel.export_text() == "",
		"empty.no_export_rows") and empty_ok
	var empty_copy: Dictionary = panel.copy_zone_mix()
	var empty_path := base.path_join("empty.tsv")
	var empty_export: Dictionary = panel.export_zone_mix(empty_path)
	empty_ok = _check(str(empty_copy.get("status", "")) == "empty"
		and str(empty_copy.get("text", "x")).is_empty()
		and str(empty_export.get("status", "")) == "empty"
		and not bool(empty_export.get("written", true))
		and not FileAccess.file_exists(empty_path),
		"empty.refusal") and empty_ok
	panel.refresh({"ok": false}, -1)
	empty_ok = _check(not panel.actions_visible(), "unavailable.actions_hidden") and empty_ok
	var unavailable_copy: Dictionary = panel.copy_zone_mix()
	var unavailable_path := base.path_join("unavailable.tsv")
	var unavailable_export: Dictionary = panel.export_zone_mix(unavailable_path)
	empty_ok = _check(str(unavailable_copy.get("status", "")) == "unavailable"
		and str(unavailable_copy.get("text", "x")).is_empty()
		and str(unavailable_export.get("status", "")) == "unavailable"
		and not bool(unavailable_export.get("written", true))
		and not FileAccess.file_exists(unavailable_path),
		"unavailable.refusal") and empty_ok
	panel.refresh(payload, -1)
	await get_tree().process_frame
	panel.visible = false
	empty_ok = _check(not panel.actions_visible(), "closed.actions_hidden") and empty_ok
	var closed_copy: Dictionary = panel.copy_zone_mix()
	var closed_path := base.path_join("closed.tsv")
	var closed_export: Dictionary = panel.export_zone_mix(closed_path)
	empty_ok = _check(str(closed_copy.get("status", "")) == "closed"
		and str(closed_copy.get("text", "x")).is_empty()
		and str(closed_export.get("status", "")) == "closed"
		and not bool(closed_export.get("written", true))
		and not FileAccess.file_exists(closed_path),
		"closed.refusal") and empty_ok
	panel.visible = true
	await get_tree().process_frame

	# --- focus / keyboard / pad action pair and row chain -------------------
	focus_ok = _check(panel.focus_copy() and panel.focused_action() == "copy",
		"focus.copy") and focus_ok
	focus_ok = _check(panel.action_focus_neighbors_ok(), "focus.action_neighbors") and focus_ok
	focus_ok = _check(panel.copy_button().has_theme_stylebox_override("focus")
		and panel.export_button().has_theme_stylebox_override("focus"),
		"focus.action_ring_style") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export",
		"key.right_export") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"key.left_copy") and focus_ok
	focus_ok = _check(panel.handle_pad("ui_right") and panel.focused_action() == "export",
		"pad.right_export") and focus_ok
	focus_ok = _check(panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.left_copy") and focus_ok
	requests_before = panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_ENTER)
		and panel.copy_requests() == requests_before + 1,
		"key.enter_copy") and focus_ok
	requests_before = panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_SPACE)
		and panel.copy_requests() == requests_before + 1,
		"key.space_copy") and focus_ok
	requests_before = panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_A)
		and panel.copy_requests() == requests_before + 1,
		"key.a_copy") and focus_ok
	focus_ok = _check(panel.focus_export() and panel.focused_action() == "export",
		"focus.export") and focus_ok
	requests_before = panel.export_requests()
	focus_ok = _check(panel.handle_pad("ui_accept")
		and panel.export_requests() == requests_before + 1,
		"pad.accept_export") and focus_ok
	focus_ok = _check(panel.handle_pad("ui_up") and panel.has_row_focus()
		and panel.focused_index() == panel.rows().size() - 1,
		"pad.up_to_last_row") and focus_ok
	focus_ok = _check(panel.focus_first() and panel.focused_index() == 0,
		"focus.first_row") and focus_ok
	focus_ok = _check(panel.handle_pad("ui_up") and panel.focused_index() == 3,
		"pad.row_up_wrap") and focus_ok
	focus_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"pad.row_down_wrap") and focus_ok
	var row_state_before := JSON.stringify(panel.state())
	var row_text_before := panel.row_text("residential")
	focus_ok = _check(panel.handle_pad("ui_accept")
		and JSON.stringify(panel.state()) == row_state_before
		and panel.row_text("residential") == row_text_before,
		"pad.row_accept_readonly") and focus_ok
	panel.focus_copy()
	panel.refresh({"ok": false}, -1)
	focus_ok = _check(not panel.has_action_focus()
		and not panel.actions_visible(), "focus.released_when_unavailable") and focus_ok
	panel.refresh(payload, -1)
	await get_tree().process_frame
	focus_ok = _check(panel.live_region().accessibility_live == 1
		and panel.live_text().length() <= A11Y_LIVE_LIMIT
		and panel.live_region().accessibility_name.length() <= A11Y_NAME_LIMIT
		and panel.live_region().accessibility_description.length()
			<= A11Y_DESCRIPTION_LIMIT,
		"focus.live_polite_bounded") and focus_ok

	# --- EN/DE/pseudo labels, headers, statuses, bounded a11y --------------
	var en_copy_label := panel.copy_button().text
	var en_export_label := panel.export_button().text
	var en_columns := panel.export_columns()
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	i18n_ok = _check(en_copy_label == "Copy" and en_export_label == "Export TSV",
		"i18n.en_labels") and i18n_ok
	panel.copy_zone_mix()
	var en_copy_status := panel.status_text()
	panel.export_zone_mix(target)
	var en_export_status := panel.status_text()
	i18n_ok = _check(en_copy_status.contains("Clipboard unavailable")
		and en_export_status.contains("Exported 7 zone mix rows"),
		"i18n.en_status") and i18n_ok

	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(payload, -1)
	await get_tree().process_frame
	var de_columns: Array = panel.export_columns()
	var de_text := panel.export_text()
	i18n_ok = _check(panel.copy_button().text == "Kopieren"
		and panel.export_button().text == "TSV exportieren"
		and panel.copy_button().text != en_copy_label
		and panel.export_button().text != en_export_label,
		"i18n.de_labels") and i18n_ok
	i18n_ok = _check(de_columns != en_columns
		and str(de_columns[COL_SCOPE]) == "Bereich"
		and str(de_columns[COL_TOTAL]) == "Zonenzellen gesamt"
		and str(de_columns[COL_STATE]) == "Zustand"
		and str(de_columns[COL_REASON]) == "Grund",
		"i18n.de_columns") and i18n_ok
	i18n_ok = _check(de_text.contains("Zonenzellen · 6 Siedlungen")
		and de_text.contains("Verfügbar")
		and de_text.contains("Leer")
		and de_text.contains("Nicht verfügbar")
		and de_text.contains("Zellenzahl nicht verfügbar: Park")
		and not de_text.contains("!base.ui."),
		"i18n.de_export_text") and i18n_ok
	panel.copy_zone_mix()
	var de_copy_status := panel.status_text()
	panel.export_zone_mix(target)
	var de_export_status := panel.status_text()
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	i18n_ok = _check(de_copy_status.contains("Zwischenablage")
		and de_copy_status.contains("Zonenmix-Zeilen")
		and de_copy_status != en_copy_status
		and de_export_status.contains("exportiert")
		and de_export_status != en_export_status
		and not de_export_status.contains("!base.ui."),
		"i18n.de_status") and i18n_ok
	i18n_ok = _check(
		str(de_snapshot.get("copy", "")) == "Kopieren"
			and str(de_snapshot.get("export", "")) == "TSV exportieren"
			and str(de_snapshot.get("copy_desc", ""))
				!= str(en_snapshot.get("copy_desc", ""))
			and str(de_snapshot.get("export_desc", ""))
				!= str(en_snapshot.get("export_desc", ""))
			and str(de_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(de_snapshot.get("copy_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(de_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(de_snapshot.get("export_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(de_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT
			and str(de_snapshot.get("live_name", "")).length() <= A11Y_NAME_LIMIT
			and str(de_snapshot.get("live", "")) == panel.last_announcement()
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and not str(de_snapshot.get("status", "")).contains("!base.ui."),
		"i18n.de_a11y"
	) and i18n_ok

	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in EXPORT_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!"),
			"i18n.key_%s" % key
		) and i18n_ok
	for key in ["base.ui.zone_mix.copy", "base.ui.zone_mix.export",
			"base.ui.zone_mix.export.summary", "base.ui.zone_mix.export.column.reason"]:
		i18n_ok = _check(str(en_table.raw(key, "en"))
			!= str(de_table.raw(key, "de")), "i18n.differs_%s" % key) and i18n_ok

	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows_table.keys():
		if str(key).begins_with("base.ui.zone_mix."):
			pseudo_table[key] = _pseudo_text(str(en_rows_table[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(payload, -1)
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_zone_mix()
	var pseudo_status := panel.status_text()
	panel.export_zone_mix(target)
	var pseudo_file := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		str(pseudo_snapshot.get("copy", "")).contains("«")
			and str(pseudo_snapshot.get("export", "")).contains("«")
			and panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and not panel.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().text.length() <= A11Y_NAME_LIMIT
			and panel.live_text().length() <= A11Y_LIVE_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("status_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("live_name", "")).length()
				<= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("live", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and not pseudo_status.contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(pseudo_file == panel.export_text()
		and pseudo_file == panel.last_copied_text()
		and not pseudo_file.contains("!base.ui."),
		"i18n.pseudo_export") and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(payload, -1)
	await get_tree().process_frame

	# --- real world wiring: Ctrl+C, keyboard, pad, photo, closed/readonly ---
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var world_panel = world.zone_mix_panel
	readonly_ok = _check(world_panel != null, "world.panel") and readonly_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		var before_checks := _world_checksums(world.core)
		var before_paused: bool = world.time_paused
		var before_rate: int = world.time_rate
		pad_ok = _check(world._toggle_dashboard(), "world.open_dashboard") and pad_ok
		await get_tree().process_frame
		world_panel.refresh(payload, -1)
		await get_tree().process_frame
		pad_ok = _check(world_panel.actions_visible(), "world.actions_visible") and pad_ok
		world_panel.focus_copy()
		var world_copy_req: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == text_before
				and world_panel.has_action_focus()
				and world_panel.focused_action() == "copy",
			"world.ctrl_c_copy"
		) and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(world_panel.focused_action() == "export",
			"world.key_right_action") and pad_ok
		world._unhandled_input(_key(KEY_LEFT))
		pad_ok = _check(world_panel.focused_action() == "copy",
			"world.key_left_action") and pad_ok
		world_panel.focus_export()
		var world_export_req: int = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and FileAccess.file_exists(
					ProjectSettings.globalize_path(
						base.path_join("world").path_join("zone_mix.tsv")))
				and not world.time_paused,
			"world.space_export"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy"
				and world._dispatch_gamepad("ui_right")
				and world_panel.focused_action() == "export",
			"world.pad_left_right_action"
		) and pad_ok
		world_export_req = world_panel.export_requests()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.export_requests() == world_export_req + 1,
			"world.pad_accept_export"
		) and pad_ok
		world_panel.focus_copy()
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(world_panel.copy_requests() == world_copy_req + 1,
			"world.a_copy") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world_panel.has_row_focus()
				and world_panel.focused_index()
					== world_panel.rows().size() - 1,
			"world.action_up_to_row"
		) and pad_ok
		# Photo mode hides the panel and refuses direct copy/export.
		pad_ok = _check(
			world._enter_photo_mode()
				and not world_panel.is_visible_in_tree()
				and not world_panel.actions_visible(),
			"world.photo_hidden"
		) and pad_ok
		var photo_copy: Dictionary = world_panel.copy_zone_mix()
		var photo_export_path := base.path_join("photo.tsv")
		var photo_export: Dictionary = world_panel.export_zone_mix(photo_export_path)
		pad_ok = _check(
			str(photo_copy.get("status", "")) == "closed"
				and str(photo_copy.get("text", "x")).is_empty()
				and str(photo_export.get("status", "")) == "closed"
				and not FileAccess.file_exists(photo_export_path),
			"world.photo_refuses"
		) and pad_ok
		pad_ok = _check(
			world._exit_photo_mode()
				and world_panel.is_visible_in_tree()
				and world_panel.actions_visible(),
			"world.photo_restored"
		) and pad_ok
		# Esc closes the dashboard; closed panel refuses direct API.
		world_panel.focus_copy()
		world._unhandled_input(_key(KEY_ESCAPE))
		pad_ok = _check(not world.dashboard_visible, "world.esc_close") and pad_ok
		var closed_world_copy: Dictionary = world_panel.copy_zone_mix()
		pad_ok = _check(
			str(closed_world_copy.get("status", "")) == "closed"
				and str(closed_world_copy.get("text", "x")).is_empty(),
			"world.closed_refuses_copy"
		) and pad_ok
		# Pad B / Cancel closes the dashboard from action focus too.
		world._toggle_dashboard()
		await get_tree().process_frame
		world_panel.refresh(payload, -1)
		await get_tree().process_frame
		world_panel.focus_copy()
		world._dispatch_gamepad("ui_cancel")
		pad_ok = _check(not world.dashboard_visible,
			"world.pad_cancel_closes") and pad_ok
		var after_checks := _world_checksums(world.core)
		readonly_ok = _check(
			before_checks == after_checks
				and world.time_paused == before_paused
				and world.time_rate == before_rate,
			"world.readonly_checksums"
		) and readonly_ok
	world.queue_free()
	await get_tree().process_frame

	# Real bridge fixture: copy/export leave store checksums and save bytes as-is.
	var save_core = TownsmithCore.new()
	var found: Dictionary = save_core.settlement_found(SEED, "SaveAlpha", "player", 10, 10, 16)
	var saved_ok := bool(found.get("ok", false))
	readonly_ok = _check(saved_ok, "bridge.settlement") and readonly_ok
	var paint: Dictionary = save_core.zone_paint(
		SEED, PackedInt32Array([0, 0, 1, 0, 0, 1]), "residential")
	readonly_ok = _check(bool(paint.get("ok", false)), "bridge.paint") and readonly_ok
	var save_one := base.path_join("bridge_before.json")
	var save_two := base.path_join("bridge_after.json")
	var saved_one: Dictionary = save_core.world_save(save_one)
	readonly_ok = _check(bool(saved_one.get("ok", false)), "bridge.save_before") and readonly_ok
	var bytes_one := FileAccess.get_file_as_string(save_one)
	var real_payload: Dictionary = save_core.zone_mix_state(SEED)
	var real_checks := "%s|%s" % [
		str(save_core.zone_state(SEED).get("checksum", "")),
		str(save_core.settlements().get("checksum", "")),
	]
	panel.refresh(real_payload, -1)
	await get_tree().process_frame
	var real_copy: Dictionary = panel.copy_zone_mix()
	var real_export: Dictionary = panel.export_zone_mix(base.path_join("real.tsv"))
	var saved_two: Dictionary = save_core.world_save(save_two)
	readonly_ok = _check(
		bool(real_copy.get("ok", false))
			and bool(real_export.get("ok", false))
			and bool(saved_two.get("ok", false))
			and bytes_one == FileAccess.get_file_as_string(save_two)
			and real_checks == "%s|%s" % [
				str(save_core.zone_state(SEED).get("checksum", "")),
				str(save_core.settlements().get("checksum", "")),
			],
		"bridge.readonly_save_checksums"
	) and readonly_ok
	panel.refresh(payload, -1)
	await get_tree().process_frame

	# Repeated copy/export leaves panel state and output deterministic.
	var state_after := JSON.stringify(panel.state())
	var text_after := panel.export_text()
	for _index in 4:
		panel.copy_zone_mix()
		panel.export_zone_mix(target)
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_after
			and panel.export_text() == text_after
			and FileAccess.get_file_as_string(target) == text_after
			and int(panel.last_copy_result().get("rows", -1)) == 7,
		"readonly.deterministic"
	) and readonly_ok

	panel.queue_free()
	_remove_tree(base)
	_report({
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
	})


func _report(flags: Dictionary) -> void:
	if _failures.is_empty():
		var all_ok := true
		for key in flags.keys():
			if not bool(flags[key]):
				all_ok = false
		if all_ok:
			print(
				"ZONE_MIX_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
				% _checks
			)
			print("ZONE_MIX_EXPORT_SMOKE status=ok")
			get_tree().quit(0)
			return
		_failures.append("flag_false")
	for failure in _failures:
		printerr("ZONE_MIX_EXPORT_FAIL %s" % failure)
	print("ZONE_MIX_EXPORT status=failed checks=%d" % _checks)
	print("ZONE_MIX_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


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
