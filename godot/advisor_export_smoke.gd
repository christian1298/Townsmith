extends Control

## Headless contract for F1 Advisor actions Copy / Export TSV.
## Covers exact EN/DE TSV, full modeled content independent of UI caps/focus/
## suppression/payload order, escaping, absent/invalid/non-finite fields with
## localized Missing reasons, empty/closed/unavailable/bounds/IO refusals,
## focus/pad/click/Ctrl+C/Enter/Space/A/Left/Right, photo hide/refuse, a11y
## bounds, and unchanged panel/world/save state.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const AdvisorPanel = preload("res://advisor_panel.gd")
const AdvisorHistory = preload("res://advisor_history.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const SAVE_PATH := "user://advisor_export_smoke_save.json"
const COL_SECTION := 0
const COL_INDEX := 1
const COL_KEY := 2
const COL_CODE := 3
const COL_SEVERITY := 4
const COL_TITLE := 5
const COL_DETAIL := 6
const COL_PARAMS := 7
const COL_TARGET := 8
const COL_ACKNOWLEDGED := 9
const COL_MUTED := 10
const COL_DISMISSED := 11
const COL_ACTION := 12
const COL_AVAILABLE := 13
const COL_TARGET_STATE := 14
const COL_MISSING := 15
const COL_COUNT := 16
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


func _pseudo_length(text: String) -> int:
	var length := text.length()
	return maxi(length + 2, int(ceil(float(length) * 1.3)))


func _msg(code: String, severity: String, title: String = "", detail: String = "", params = {}) -> Dictionary:
	var message := {
		"code": code,
		"severity": severity,
		"title": title if not title.is_empty() else code,
		"detail": detail if not detail.is_empty() else ("detail " + code),
		"params": params,
	}
	return message


func _context() -> Dictionary:
	return {
		"focus": Vector2.ZERO,
		"placements": [
			{"id": 1, "center": PackedFloat32Array([10.0, 0.0, 0.0]), "job_slots": 0, "resident_capacity": 4},
			{"id": 2, "center": PackedFloat32Array([0.0, 0.0, 10.0]), "job_slots": 3, "resident_capacity": 0},
		],
		"construction_sites": [],
		"utility_sites": [
			{"placement_id": 5, "kind": "power", "center_x": 4.0, "center_z": 2.0},
		],
		"service_sites": [
			{"placement_id": 11, "kind": "school", "center_x": 0.0, "center_z": 4.0},
		],
		"industry_sites": [
			{"placement_id": 14, "kind": "farm", "center_x": 2.0, "center_z": 0.0},
		],
	}


func _full_messages() -> Array:
	var tricky_title := "Tricky \"Tab\"\tTitle\nLine\rEnd"
	var tricky_detail := "Detail \"Q\"\tA\nB\rC"
	var messages: Array = [
		_msg("city.power_shortage", "warning", "Power", "Power detail", {"amount": 12.5}),
		_msg("city.budget_deficit", "warning", "Budget", "Budget detail", {"row": "resident_tax"}),
		_msg("city.food_shortage", "critical", "Food", "Food detail", {}),
		_msg("city.tricky_unknown", "warning", tricky_title, tricky_detail, {
			"zone": "A\tB", "n": 2, "nested": {"b": 1, "a": 2},
		}),
		_msg("city.water_shortage", "critical", "Water", "Water detail", {"pct": 40}),
		_msg("city.school_shortage", "warning", "School", "School detail", {"n": 1}),
		_msg("city.clinic_shortage", "warning", "Clinic", "Clinic detail", {"n": 1}),
		_msg("city.fire_shortage", "critical", "Fire", "Fire detail", {"n": 1}),
		_msg("city.police_shortage", "warning", "Police", "Police detail", {"n": 1}),
		_msg("city.debt", "info", "Debt", "Debt detail", {"n": 1}),
		_msg("city.bankrupt", "critical", "Bankrupt", "Bankrupt detail", {"n": 1}),
		_msg("city.unemployment", "warning", "Jobs", "Jobs detail", {"n": 1}),
		_msg("city.vacant_homes", "warning", "Vacant", "Vacant detail", {"n": 1}),
		_msg("city.unhappy", "warning", "Unhappy", "Unhappy detail", {"n": 1}),
		_msg("city.long_commutes", "warning", "Commute", "Commute detail", {"n": 1}),
		_msg("city.healthy", "info", "Healthy", "Healthy detail", {"n": 1}),
		{"code": "city.healthy", "severity": 42, "title": 123, "params": "bad"},
		{"severity": "info", "title": "No code", "detail": "Missing code detail", "params": {"a": 1}},
		_msg("city.nonfinite_unknown", "info", "Nonfinite", "Nonfinite detail", {"x": NAN, "y": INF}),
		"not a dictionary",
	]
	return messages


func _section_rows(rows: Array, section: String) -> Array:
	var out: Array = []
	for row in rows:
		var cells: Array = row
		if cells.size() == COL_COUNT and str(cells[COL_SECTION]) == section:
			out.append(cells)
	return out


func _find_message_row(rows: Array, code: String, title: String = "") -> Array:
	for row in _section_rows(rows, "Message"):
		var cells: Array = row
		if str(cells[COL_CODE]) == code \
				and (title.is_empty() or str(cells[COL_TITLE]) == title):
			return cells
	return []


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _remove_tree(path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		if FileAccess.file_exists(abs_path):
			DirAccess.remove_absolute(abs_path)
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		for file_name in dir.get_files():
			DirAccess.remove_absolute(abs_path.path_join(file_name))
		for child in dir.get_directories():
			_remove_tree(abs_path.path_join(child))
	DirAccess.remove_absolute(abs_path)


func _reset_panel_history(panel) -> void:
	panel.clear_history()
	panel.reload_history()


func _place_starter(world, kind: String, x: float, z: float) -> int:
	var index: int = world.starter_ids.find(kind)
	if index < 0:
		return -1
	if not world._select_starter(index, false):
		return -1
	var spot := _find_spot(world, x, z)
	world.target_x = spot.x
	world.target_z = spot.y
	world.rotation_deg = 0
	world._refresh_preview(true)
	if not world.preview_valid:
		return -1
	if not world._place_at_target():
		return -1
	var best := -1
	var state = world.core.world_placements()
	if state is Dictionary:
		for placement in (state as Dictionary).get("placements", []):
			if placement is Dictionary:
				best = maxi(best, int(placement.get("id", -1)))
	return best


func _find_spot(world, x: float, z: float) -> Vector2:
	for ring in range(0, 13):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(
					x + float(dx) * 8.0, z + float(dz) * 8.0)
				var probe: Dictionary = world.core.world_validate_placement(
					SEED, world.blueprint_path, candidate.x, candidate.y, 0)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _checksums(world) -> Dictionary:
	return {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(world.core.construction_sites().get("checksum", "")),
		"population": str(world.core.population_state().get("checksum", "")),
		"economy": str(world.core.economy_checksum()),
		"roads": str(world.core.road_checksum()),
		"utilities": str(world.core.utilities_checksum()),
		"services": str(world.core.services_checksum()),
		"industry": str(world.core.industry_state().get("checksum", "")),
		"settlements": str(world.core.settlements().get("checksum", "")),
		"policies": str(world.core.district_policies_state(SEED).get("checksum", "")),
		"zones": str(world.core.zone_state(SEED).get("checksum", "")),
		"land_value": str(world.core.land_value_state().get("checksum", "")),
	}


func _same_checksums(before: Dictionary, after: Dictionary) -> bool:
	for key in before.keys():
		if str(before.get(key, "")) != str(after.get(key, "")):
			return false
	return true


func _key(world, code: int, shift: bool = false, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.shift_pressed = shift
	event.ctrl_pressed = ctrl
	world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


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
	var base := OS.get_user_data_dir().path_join("advisor_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)

	# --- exact EN / DE TSV on a fresh single-message panel ------------------
	var exact = AdvisorPanel.new()
	exact.name = "AdvisorExactPanel"
	add_child(exact)
	await get_tree().process_frame
	exact.configure(i18n)
	exact.set_export_dir(base.path_join("exact"))
	_reset_panel_history(exact)
	var exact_message := _msg("city.healthy", "info", "Healthy", "Healthy detail", {"a": 1})
	exact.refresh([exact_message], _context())
	var en_expected := "\n".join(PackedStringArray([
		"# Advisor actions — 1 messages · 0 ack · 0 muted · 0 history",
		"Section\tIndex\tKey\tCode\tSeverity\tTitle\tDetail\tParams\tTarget\tAcknowledged\tMuted\tDismissed\tAction\tAvailable\tTarget state\tMissing",
		"Summary\t—\t—\t—\t—\tAdvisor actions\t1 messages · 0 acknowledged · 0 muted · 0 history\t—\t—\t—\t—\t—\t—\t—\t—\t—",
		"Message\t1\tcity.healthy|info|none\tcity.healthy\tInfo\tThe city is healthy\tNeeds, services, employment, and cash flow are all in good shape.\ta=1\t—\tNo\tNo\tNo\t—\tNo\tUnavailable\tTarget unavailable. Action unavailable.",
	])) + "\n"
	i18n_ok = _check(exact.export_text() == en_expected, "exact.en_tsv") and i18n_ok
	i18n_ok = _check(
		exact.export_columns().size() == COL_COUNT
			and exact.copy_button().text == "Copy"
			and exact.export_button().text == "Export TSV",
		"exact.en_labels"
	) and i18n_ok
	i18n.set_locale("de")
	exact.refresh([exact_message], _context())
	var de_expected := "\n".join(PackedStringArray([
		"# Berater-Aktionen — 1 Meldungen · 0 vor · 0 stumm · 0 Verlauf",
		"Abschnitt\tIndex\tSchlüssel\tCode\tSchweregrad\tTitel\tDetail\tParameter\tZiel\tVorgemerkt\tStumm\tVerworfen\tAktion\tVerfügbar\tZielstatus\tFehlend",
		"Übersicht\t—\t—\t—\t—\tBerater-Aktionen\t1 Meldungen · 0 vorgemerkt · 0 stumm · 0 Verlauf\t—\t—\t—\t—\t—\t—\t—\t—\t—",
		"Meldung\t1\tcity.healthy|info|none\tcity.healthy\tInfo\tStadt ist gesund\tBedürfnisse, Dienste, Beschäftigung und Cashflow sind in gutem Zustand.\ta=1\t—\tNein\tNein\tNein\t—\tNein\tNicht verfügbar\tZiel fehlt. Aktion fehlt.",
	])) + "\n"
	i18n_ok = _check(exact.export_text() == de_expected, "exact.de_tsv") and i18n_ok
	i18n_ok = _check(
		exact.copy_button().text == "Kopieren"
			and exact.export_button().text == "TSV exportieren",
		"exact.de_labels"
	) and i18n_ok
	i18n.set_locale("en")
	exact.refresh([exact_message], _context())

	# --- full modeled content, order independence, state columns ------------
	var panel = exact
	panel.set_export_dir(base.path_join("default"))
	_reset_panel_history(panel)
	var messages := _full_messages()
	panel.refresh(messages, _context())
	full_ok = _check(panel.actions_visible(), "full.actions_visible") and full_ok
	full_ok = _check(
		not panel.copy_button().disabled
			and not panel.export_button().disabled
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button().focus_mode == Control.FOCUS_ALL,
		"full.actions_enabled"
	) and full_ok
	var rows_before := panel.export_rows()
	var message_rows_before := _section_rows(rows_before, "Message")
	full_ok = _check(
		panel.count() <= 12 and message_rows_before.size() == 19
			and rows_before.size() == 20,
		"full.independent_of_ui_cap"
	) and full_ok
	for row in rows_before:
		full_ok = _check((row as Array).size() == COL_COUNT, "full.row_width") and full_ok
	full_ok = _check(
		str(_section_rows(rows_before, "Summary")[0][COL_SECTION]) == "Summary",
		"full.summary_row"
	) and full_ok
	# Escaping helpers and escaped fields.
	escape_ok = _check(
		panel.tsv_escape("plain") == "plain"
			and panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("a\rb") == "\"a\rb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\"",
		"escape.helper"
	) and escape_ok
	var tricky_row := _find_message_row(rows_before, "city.tricky_unknown")
	escape_ok = _check(
		not tricky_row.is_empty()
			and str(tricky_row[COL_TITLE]) == "Tricky \"Tab\"\tTitle\nLine\rEnd"
			and str(tricky_row[COL_DETAIL]) == "Detail \"Q\"\tA\nB\rC"
			and str(tricky_row[COL_PARAMS]).contains("zone=A\tB")
			and panel.export_text().contains("\"Tricky \"\"Tab\"\"\tTitle\nLine\rEnd\""),
		"escape.exported_fields"
	) and escape_ok
	# Absent / invalid / non-finite fields with localized Missing reasons.
	var weird_rows := _section_rows(rows_before, "Message")
	var no_code_row: Array = []
	var bad_severity_row: Array = []
	var nonfinite_row: Array = []
	for row in weird_rows:
		var cells: Array = row
		if str(cells[COL_TITLE]) == "No code":
			no_code_row = cells
		if str(cells[COL_MISSING]).contains("Severity unavailable."):
			bad_severity_row = cells
		if str(cells[COL_MISSING]).contains("Params unavailable.") \
				and str(cells[COL_TITLE]) == "Nonfinite":
			nonfinite_row = cells
	absent_ok = _check(
		not no_code_row.is_empty()
			and str(no_code_row[COL_CODE]) == "—"
			and str(no_code_row[COL_MISSING]).contains("Code unavailable.")
			and str(no_code_row[COL_MISSING]).contains("Key unavailable.")
			and str(no_code_row[COL_MISSING]).contains("Target unavailable.")
			and str(no_code_row[COL_MISSING]).contains("Action unavailable."),
		"absent.missing_code"
	) and absent_ok
	absent_ok = _check(
		not bad_severity_row.is_empty()
			and str(bad_severity_row[COL_SEVERITY]) == "—"
			and str(bad_severity_row[COL_TITLE]) == "—"
			and str(bad_severity_row[COL_DETAIL]) == "—"
			and str(bad_severity_row[COL_PARAMS]) == "—"
			and str(bad_severity_row[COL_MISSING]).contains("Severity unavailable.")
			and str(bad_severity_row[COL_MISSING]).contains("Title unavailable.")
			and str(bad_severity_row[COL_MISSING]).contains("Detail unavailable.")
			and str(bad_severity_row[COL_MISSING]).contains("Params unavailable."),
		"absent.wrong_types"
	) and absent_ok
	absent_ok = _check(
		not nonfinite_row.is_empty()
			and str(nonfinite_row[COL_PARAMS]) == "—"
			and str(nonfinite_row[COL_MISSING]).contains("Params unavailable."),
		"absent.non_finite"
	) and absent_ok
	# Payload input order independence on the clean model.
	var clean_text_before_order := panel.export_text()
	var reversed_messages: Array = messages.duplicate()
	reversed_messages.reverse()
	panel.refresh(reversed_messages, _context())
	full_ok = _check(
		panel.export_text() == clean_text_before_order
			and _section_rows(panel.export_rows(), "Message").size() == 19,
		"full.payload_order_independence"
	) and full_ok
	panel.refresh(messages, _context())
	# State suppression does not omit rows: ack, mute, dismiss three rows.
	var text_before_state := panel.export_text()
	panel.acknowledge_index(0)
	panel.mute_index(0)
	panel.dismiss_index(0)
	var rows_after_state := panel.export_rows()
	var message_rows_after := _section_rows(rows_after_state, "Message")
	full_ok = _check(
		message_rows_after.size() == 19
			and _section_rows(rows_after_state, "History").size() == 2
			and _section_rows(rows_after_state, "Muted").size() == 1
			and panel.acknowledged_count() == 1
			and panel.muted_count() == 1
			and panel.dismissed_count() == 1,
		"full.state_sections"
	) and full_ok
	var has_ack := false
	var has_mute := false
	var has_dismiss := false
	for row in message_rows_after:
		var cells: Array = row
		if str(cells[COL_ACKNOWLEDGED]) == "Yes":
			has_ack = true
		if str(cells[COL_MUTED]) == "Yes":
			has_mute = true
		if str(cells[COL_DISMISSED]) == "Yes":
			has_dismiss = true
	full_ok = _check(has_ack and has_mute and has_dismiss, "full.state_columns") and full_ok
	var text_after_state := panel.export_text()
	full_ok = _check(text_after_state != text_before_state, "full.state_changed_text") and full_ok
	# Focus independence while suppressed rows remain exportable.
	panel.focus_copy()
	full_ok = _check(panel.export_text() == text_after_state, "full.focus_independence") and full_ok
	panel.focus_export()
	full_ok = _check(panel.export_text() == text_after_state, "full.focus_independence_export") and full_ok
	# Restore a clean state for copy/export bounds tests.
	_reset_panel_history(panel)
	panel.reset_dismissals()
	panel.refresh(messages, _context())
	var rows_clean := panel.export_rows()
	full_ok = _check(
		_section_rows(rows_clean, "Message").size() == 19
			and _section_rows(rows_clean, "History").is_empty()
			and _section_rows(rows_clean, "Muted").is_empty(),
		"full.clean_fixture"
	) and full_ok

	# --- copy (headless clipboard seam) -------------------------------------
	var copy_requests_before: int = panel.copy_requests()
	var clean_state := JSON.stringify(panel.state())
	var export_target := base.path_join("out").path_join("advisor.tsv")
	var copy_result: Dictionary = panel.copy_advisor()
	copy_ok = _check(panel.copy_requests() == copy_requests_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and str(copy_result.get("reason", "")) == "headless"
			and not bool(copy_result.get("clipboard", true))
			and not bool(copy_result.get("written", true))
			and int(copy_result.get("rows", -1)) == panel.export_rows().size()
			and str(copy_result.get("text", "")) == panel.export_text(),
		"copy.headless_result"
	) and copy_ok
	copy_ok = _check(
		panel.last_copied_text() == panel.export_text()
			and panel.last_copy_result() == copy_result
			and not panel.status_text().is_empty()
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.status_visible()
			and not panel.live_text().is_empty()
			and panel.live_text().length() <= 80
			and not panel.status_text().contains("!base.ui."),
		"copy.status_live"
	) and copy_ok
	copy_ok = _check(
		not FileAccess.file_exists(export_target)
			and JSON.stringify(panel.state()) == clean_state,
		"copy.no_export_or_mutation"
	) and copy_ok

	# --- export: atomic, overwrite, directory/write refusals, bounds --------
	export_ok = _check(
		panel.export_filename() == "advisor.tsv"
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"export.defaults"
	) and export_ok
	var export_requests_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_advisor(export_target)
	export_ok = _check(panel.export_requests() == export_requests_before + 1, "export.requests") and export_ok
	var expected_text := panel.export_text()
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and str(exported.get("path", "")) == ProjectSettings.globalize_path(export_target)
			and int(exported.get("rows", -1)) == panel.export_rows().size()
			and int(exported.get("bytes", -1)) == expected_text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == expected_text
			and panel.last_export_path() == ProjectSettings.globalize_path(export_target)
			and panel.last_exported_text() == expected_text
			and panel.last_export_result() == exported,
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(export_target)
			and FileAccess.get_file_as_string(export_target) == expected_text
			and not FileAccess.file_exists(export_target + ".tmp")
			and expected_text.ends_with("\n")
			and not expected_text.ends_with("\n\n")
			and expected_text.begins_with("# "),
		"export.file_atomic"
	) and export_ok
	var overwritten: Dictionary = panel.export_advisor(export_target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_target) == expected_text
			and not FileAccess.file_exists(export_target + ".tmp"),
		"export.overwrite"
	) and export_ok
	# Bounds refusal leaves the existing final file untouched.
	var file_before_bounds := FileAccess.get_file_as_string(export_target)
	panel.set_export_bounds(1, 0)
	var too_many: Dictionary = panel.export_advisor(export_target)
	panel.set_export_bounds(0, 20)
	var too_big: Dictionary = panel.export_advisor(export_target)
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and not bool(too_big.get("ok", true))
			and str(too_big.get("status", "")) == "too_large"
			and str(too_big.get("error", "")) == "too_large"
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576
			and FileAccess.get_file_as_string(export_target) == file_before_bounds,
		"bounds.refusal_untouched"
	) and bounds_ok
	# Directory target and write failure refuse without touching final files.
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_target))
	var dir_result: Dictionary = panel.export_advisor(dir_target)
	var blocker := base.path_join("blocker")
	var blocker_file := FileAccess.open(blocker, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.store_string("sentinel")
		blocker_file.close()
	var blocked_target := blocker.path_join("advisor.tsv")
	var blocked_result: Dictionary = panel.export_advisor(blocked_target)
	export_ok = _check(
		not bool(dir_result.get("ok", true))
			and str(dir_result.get("status", "")) == "failed"
			and str(dir_result.get("error", "")) == "directory_target"
			and not FileAccess.file_exists(dir_target.path_join("advisor.tsv"))
			and not bool(blocked_result.get("ok", true))
			and str(blocked_result.get("status", "")) == "failed"
			and str(blocked_result.get("error", "")) in ["mkdir_failed", "open_failed"]
			and FileAccess.get_file_as_string(blocker) == "sentinel"
			and not FileAccess.file_exists(blocked_target),
		"export.io_refusals"
	) and export_ok
	# Default export path.
	panel.set_export_dir("")
	var default_export: Dictionary = panel.export_advisor()
	var default_abs := ProjectSettings.globalize_path("user://exports/advisor.tsv")
	export_ok = _check(
		bool(default_export.get("ok", false))
			and str(default_export.get("path", "")) == default_abs
			and FileAccess.get_file_as_string(default_abs) == expected_text,
		"export.default_path"
	) and export_ok
	_remove(default_abs)
	panel.set_export_dir(base.path_join("default"))

	# --- empty / closed / unavailable refusals ------------------------------
	var refusals = AdvisorPanel.new()
	refusals.name = "AdvisorRefusalPanel"
	add_child(refusals)
	await get_tree().process_frame
	refusals.configure(i18n)
	refusals.set_export_dir(base.path_join("refusals"))
	_reset_panel_history(refusals)
	var bare_copy: Dictionary = refusals.copy_advisor()
	var bare_export: Dictionary = refusals.export_advisor()
	empty_ok = _check(
		not bool(bare_copy.get("ok", true))
			and str(bare_copy.get("status", "")) == "unavailable"
			and str(bare_copy.get("reason", "")) == "unavailable"
			and not bool(bare_export.get("ok", true))
			and str(bare_export.get("status", "")) == "unavailable"
			and str(bare_export.get("error", "")) == "unavailable"
			and not refusals.actions_visible()
			and refusals.copy_button().disabled
			and refusals.export_button().disabled,
		"empty.bare_unavailable"
	) and empty_ok
	refusals.refresh([], {})
	var empty_copy: Dictionary = refusals.copy_advisor()
	var empty_copy_status: String = refusals.status_text()
	var empty_export: Dictionary = refusals.export_advisor()
	empty_ok = _check(
		not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and empty_copy_status == "No advisor data to copy."
			and str(empty_export.get("status", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and not refusals.actions_visible()
			and refusals.copy_button().disabled
			and refusals.copy_button().focus_mode == Control.FOCUS_NONE
			and refusals.status_text() == "No advisor data to export."
			and refusals.live_text().contains("No advisor data")
			and not FileAccess.file_exists(refusals.export_path()),
		"empty.refusal"
	) and empty_ok
	refusals.refresh([_msg("city.healthy", "info", "Healthy", "Healthy detail", {"a": 1})], _context())
	empty_ok = _check(refusals.actions_visible(), "closed.visible_fixture") and empty_ok
	refusals.visible = false
	var closed_copy: Dictionary = refusals.copy_advisor()
	var closed_copy_status: String = refusals.status_text()
	var closed_export: Dictionary = refusals.export_advisor()
	empty_ok = _check(
		not refusals.actions_visible()
			and refusals.copy_button().disabled
			and refusals.export_button().disabled
			and refusals.copy_button().focus_mode == Control.FOCUS_NONE
			and not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and closed_copy_status == "Advisor closed; nothing to copy."
			and str(closed_export.get("status", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and refusals.status_text() == "Advisor closed; nothing to export."
			and not FileAccess.file_exists(refusals.export_path()),
		"closed.refusal"
	) and empty_ok
	refusals.visible = true
	refusals.set_available(false)
	var unavailable_copy: Dictionary = refusals.copy_advisor()
	var unavailable_copy_status: String = refusals.status_text()
	var unavailable_export: Dictionary = refusals.export_advisor()
	empty_ok = _check(
		not refusals.actions_visible()
			and refusals.copy_button().disabled
			and not bool(unavailable_copy.get("ok", true))
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and unavailable_copy_status == "Advisor unavailable; nothing to copy."
			and str(unavailable_export.get("status", "")) == "unavailable"
			and refusals.status_text() == "Advisor unavailable; nothing to export."
			and not FileAccess.file_exists(refusals.export_path()),
		"unavailable.refusal"
	) and empty_ok
	refusals.set_available(true)
	refusals.queue_free()

	# --- world integration: focus/pad/keyboard/photo/readonly ---------------
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	world.reset_notification_history()
	var wpanel = world.advisor_panel
	if not _check(wpanel != null, "world.panel"):
		return _report()
	wpanel.set_export_dir(base.path_join("world"))
	_reset_panel_history(wpanel)
	world._refresh_starter_order()
	_check(_place_starter(world, "base:cottage", 169.0, 125.0) >= 0, "world.place")
	_key(world, KEY_F1)
	world._update_dashboard()
	var wmessages := [
		_msg("city.power_shortage", "warning", "Power", "Power detail", {"n": 1}),
		_msg("city.budget_deficit", "warning", "Budget", "Budget detail", {"n": 2}),
		_msg("city.healthy", "info", "Healthy", "Healthy detail", {"n": 3}),
	]
	wpanel.refresh(wmessages, _context())
	focus_ok = _check(
		world.dashboard_visible and wpanel.visible and wpanel.actions_visible()
			and not wpanel.copy_button().disabled
			and wpanel.export_button().disabled == false
			and wpanel.copy_button().text == "Copy"
			and wpanel.export_button().text == "Export TSV",
		"focus.actions_ready"
	) and focus_ok
	focus_ok = _check(wpanel.focus_copy() and wpanel.has_action_focus()
		and wpanel.focused_action() == "copy"
		and wpanel.action_focus_neighbors_ok(), "focus.copy") and focus_ok
	_key(world, KEY_RIGHT)
	focus_ok = _check(wpanel.focused_action() == "export", "focus.key_right") and focus_ok
	_key(world, KEY_LEFT)
	focus_ok = _check(wpanel.focused_action() == "copy", "focus.key_left") and focus_ok
	var wcopy_before: int = wpanel.copy_requests()
	_key(world, KEY_C, false, true)
	focus_ok = _check(wpanel.copy_requests() == wcopy_before + 1, "focus.ctrl_c_action") and focus_ok
	_key(world, KEY_ENTER)
	focus_ok = _check(wpanel.copy_requests() == wcopy_before + 2, "focus.enter_copy") and focus_ok
	wpanel.focus_export()
	var wexport_before: int = wpanel.export_requests()
	var pause_before: bool = world.time_paused
	_key(world, KEY_SPACE)
	focus_ok = _check(
		wpanel.export_requests() == wexport_before + 1
			and world.time_paused == pause_before,
		"focus.space_export_no_pause"
	) and focus_ok
	wpanel.focus_copy()
	_key(world, KEY_A)
	focus_ok = _check(wpanel.copy_requests() == wcopy_before + 3, "focus.a_copy") and focus_ok
	# Ctrl+C while a row owns focus (section focus).
	wpanel.focus_first()
	focus_ok = _check(wpanel.has_row_focus(), "focus.row_focus") and focus_ok
	_key(world, KEY_C, false, true)
	focus_ok = _check(wpanel.copy_requests() == wcopy_before + 4, "focus.ctrl_c_row") and focus_ok
	# Click activation.
	var click_before: int = wpanel.copy_requests()
	wpanel.copy_button().pressed.emit()
	wpanel.export_button().pressed.emit()
	focus_ok = _check(
		wpanel.copy_requests() == click_before + 1
			and wpanel.export_requests() == wexport_before + 2,
		"focus.click_activation"
	) and focus_ok
	# Row ring preserved: row -> ack -> mute.
	wpanel.focus_first()
	wpanel.handle_pad("ui_right")
	focus_ok = _check(wpanel.has_ack_focus(), "focus.row_right_ack") and focus_ok
	wpanel.handle_pad("ui_right")
	focus_ok = _check(wpanel.has_mute_focus(), "focus.row_right_mute") and focus_ok
	# Pad actions.
	pad_ok = _check(wpanel.focus_copy(), "pad.focus_copy") and pad_ok
	_pad(world, JOY_BUTTON_DPAD_RIGHT)
	pad_ok = _check(wpanel.focused_action() == "export", "pad.right_export") and pad_ok
	_pad(world, JOY_BUTTON_DPAD_LEFT)
	pad_ok = _check(wpanel.focused_action() == "copy", "pad.left_copy") and pad_ok
	var pad_copy_before: int = wpanel.copy_requests()
	_pad(world, JOY_BUTTON_A)
	pad_ok = _check(wpanel.copy_requests() == pad_copy_before + 1, "pad.a_copy") and pad_ok
	_pad(world, JOY_BUTTON_DPAD_UP)
	pad_ok = _check(
		not wpanel.has_action_focus()
			and wpanel.has_any_control_focus(),
		"pad.up_leaves_actions"
	) and pad_ok
	wpanel.focus_export()
	_pad(world, JOY_BUTTON_DPAD_DOWN)
	pad_ok = _check(
		not wpanel.has_action_focus() and world.dashboard_visible,
		"pad.down_next_section"
	) and pad_ok
	# Esc and pad B close from action focus.
	wpanel.focus_copy()
	_key(world, KEY_ESCAPE)
	pad_ok = _check(
		not world.dashboard_visible and not world.dashboard_panel.visible,
		"pad.esc_close"
	) and pad_ok
	_key(world, KEY_F1)
	world._update_dashboard()
	wpanel.refresh(wmessages, _context())
	wpanel.focus_copy()
	_pad(world, JOY_BUTTON_B)
	pad_ok = _check(
		not world.dashboard_visible and not world.dashboard_panel.visible,
		"pad.b_close"
	) and pad_ok
	_key(world, KEY_F1)
	world._update_dashboard()
	wpanel.refresh(wmessages, _context())

	# Photo mode hides actions and refuses copy/export without writing.
	var save_path := ProjectSettings.globalize_path(SAVE_PATH)
	var save_before: Dictionary = world.core.world_save(save_path)
	var save_bytes_before := FileAccess.get_file_as_string(save_path) \
		if FileAccess.file_exists(save_path) else ""
	var checksums_before := _checksums(world)
	var state_before_photo := JSON.stringify(wpanel.state())
	var photo_path := base.path_join("photo").path_join("advisor.tsv")
	var entered_photo: bool = world._enter_photo_mode()
	var photo_copy_requests: int = wpanel.copy_requests()
	var photo_copy: Dictionary = wpanel.copy_advisor()
	var photo_export: Dictionary = wpanel.export_advisor(photo_path)
	_key(world, KEY_C, false, true)
	var photo_ok := _check(
		entered_photo
			and not world.dashboard_panel.visible
			and not wpanel.actions_visible()
			and wpanel.copy_button().disabled
			and wpanel.export_button().disabled
			and wpanel.copy_button().focus_mode == Control.FOCUS_NONE
			and wpanel.export_button().focus_mode == Control.FOCUS_NONE
			and not bool(photo_copy.get("ok", true))
			and str(photo_copy.get("status", "")) == "closed"
			and not bool(photo_export.get("ok", true))
			and str(photo_export.get("status", "")) == "closed"
			and not bool(photo_export.get("written", true))
			and wpanel.copy_requests() == photo_copy_requests + 1
			and not FileAccess.file_exists(photo_path),
		"photo.hide_refuse"
	)
	pad_ok = photo_ok and pad_ok
	world._exit_photo_mode()
	var photo_restored := _check(
		world.dashboard_panel.visible and wpanel.visible and wpanel.actions_visible()
			and not wpanel.copy_button().disabled,
		"photo.restore"
	)
	pad_ok = photo_restored and pad_ok

	# --- a11y bounds / EN-DE ------------------------------------------------
	var snapshot: Dictionary = wpanel.accessibility_snapshot()
	for key in ["copy", "export", "status"]:
		var entry: Dictionary = snapshot.get("entries", {}).get(key, {})
		var name_text := str(entry.get("name", ""))
		var desc_text := str(entry.get("description", ""))
		i18n_ok = _check(
			not name_text.is_empty()
				and not name_text.contains("!base.ui.")
				and _pseudo_length(name_text) <= A11Y_NAME_LIMIT
				and not desc_text.is_empty()
				and not desc_text.contains("!base.ui.")
				and _pseudo_length(desc_text) <= A11Y_DESCRIPTION_LIMIT,
			"i18n.a11y_%s" % key
		) and i18n_ok
	i18n_ok = _check(
		wpanel.status_text().length() <= A11Y_STATUS_LIMIT
			and wpanel.live_text().length() <= 80
			and wpanel.live_region().accessibility_live == 1,
		"i18n.status_live_bounds"
	) and i18n_ok
	var en_status: String = wpanel.status_text()
	var en_copy_label: String = wpanel.copy_button().text
	world.i18n.set_locale("de")
	world._update_dashboard()
	wpanel.refresh(wmessages, _context())
	var de_ok := _check(
		wpanel.copy_button().text == "Kopieren"
			and wpanel.export_button().text == "TSV exportieren"
			and wpanel.copy_button().text != en_copy_label
			and str(wpanel.export_columns()[0]) == "Abschnitt",
		"i18n.de_labels"
	)
	i18n_ok = de_ok and i18n_ok
	wpanel.copy_advisor()
	i18n_ok = _check(
		wpanel.status_text() != en_status
			and not wpanel.status_text().contains("!base.ui.")
			and wpanel.status_text().length() <= A11Y_STATUS_LIMIT
			and wpanel.live_text().length() <= 80,
		"i18n.de_status"
	) and i18n_ok
	world.i18n.set_locale("en")
	world._update_dashboard()
	wpanel.refresh(wmessages, _context())
	i18n_ok = _check(
		wpanel.copy_button().text == en_copy_label
			and str(wpanel.export_columns()[0]) == "Section",
		"i18n.en_restore"
	) and i18n_ok

	# --- readonly: checksums / save bytes / panel state unchanged -----------
	var save_after: Dictionary = world.core.world_save(save_path)
	var save_bytes_after := FileAccess.get_file_as_string(save_path) \
		if FileAccess.file_exists(save_path) else ""
	var cs_ok := _same_checksums(checksums_before, _checksums(world))
	var save_ok := bool(save_after.get("ok", false)) \
		and save_bytes_after == save_bytes_before
	var state_ok := JSON.stringify(wpanel.state()) == state_before_photo
	readonly_ok = _check(cs_ok, "readonly.checksums") and readonly_ok
	readonly_ok = _check(save_ok, "readonly.save_bytes") and readonly_ok
	readonly_ok = _check(state_ok, "readonly.panel_state") and readonly_ok
	readonly_ok = _check(
		not wpanel.actions_visible() == false
			and wpanel.acknowledged_count() == 0
			and wpanel.muted_count() == 0
			and wpanel.dismissed_count() == 0,
		"readonly.no_suppression"
	) and readonly_ok

	_remove(SAVE_PATH)
	_remove(SAVE_PATH + ".bak")
	exact.queue_free()
	world.queue_free()

	var all_flags := _check(
		copy_ok and export_ok and full_ok and escape_ok and absent_ok
		and empty_ok and bounds_ok and focus_ok and pad_ok and i18n_ok
		and readonly_ok,
		"flags"
	)
	if all_flags and _failures.is_empty():
		print(
			"ADVISOR_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		print("ADVISOR_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	_report()


func _report() -> void:
	push_error("Advisor export smoke failed: " + ", ".join(_failures))
	print("ADVISOR_EXPORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
