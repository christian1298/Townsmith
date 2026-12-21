extends Control

## Headless contract for the read-only district overview Copy / Export TSV.
##
## Covers the full modeled settlement/district rows in deterministic ascending
## settlement-id order independent of UI selection, list scroll, and payload
## order; localized summary/header/columns; exact EN/DE TSV; TSV escaping;
## absent/wrong-type/non-finite/negative fields with `—` + explicit Missing
## reasons; closed/hidden/empty/unavailable/oversize/IO refusals; atomic export,
## overwrite, directory targets, write-failure cleanup, 1,024-row/1 MiB caps;
## focusable Copy/Export actions with Enter/Space/A/click, Left/Right pair,
## Ctrl+C, preserved pad routing; EN/DE/pseudo bounded a11y; and unchanged
## selection, stores, checksums, and save bytes.

const WorldI18n = preload("res://world_i18n.gd")
const DistrictPanel = preload("res://district_panel.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

const COL_ID := 0
const COL_NAME := 1
const COL_OWNER := 2
const COL_CENTER_X := 3
const COL_CENTER_Z := 4
const COL_RADIUS := 5
const COL_TAX := 6
const COL_OWNED := 7
const COL_OWNER_ID := 8
const COL_MEMBERS := 9
const COL_REVISION := 10
const COL_DISTRICT_STATE := 11
const COL_DISTRICT_RADIUS := 12
const COL_POPULATION := 13
const COL_HOUSING := 14
const COL_VACANCIES := 15
const COL_HOUSEHOLDS := 16
const COL_JOBS := 17
const COL_EMPLOYED := 18
const COL_UNEMPLOYED := 19
const COL_HAPPINESS := 20
const COL_FOOD := 21
const COL_WATER := 22
const COL_REST := 23
const COL_COMMUTE := 24
const COL_COMPLETED := 25
const COL_SITES := 26
const COL_ZONE_RES := 27
const COL_ZONE_COM := 28
const COL_ZONE_IND := 29
const COL_ZONE_PARK := 30
const COL_ZONE_TOTAL := 31
const COL_POLICY_ID := 32
const COL_POLICY_NAME := 33
const COL_POLICY_CX := 34
const COL_POLICY_CZ := 35
const COL_POLICY_RADIUS := 36
const COL_POLICY_TAX := 37
const COL_POLICY_FUNDING := 38
const COL_POLICY_CONSTRUCTION := 39
const COL_MISSING := 40
const COL_COUNT := 41

const EN_COLUMNS := [
	"Settlement ID", "Settlement name", "Owner", "Centre X", "Centre Z",
	"Radius m", "Tax %", "Owned", "Owner ID", "Members",
	"Membership revision", "District state", "District radius m",
	"Population", "Housing capacity", "Vacancies", "Households", "Jobs",
	"Employed", "Unemployed", "Happiness %", "Food %", "Water %", "Rest %",
	"Avg commute m", "Completed buildings", "Construction sites",
	"Residential cells", "Commercial cells", "Industrial cells", "Park cells",
	"Total zoned cells", "Policy ID", "Policy name", "Policy centre X",
	"Policy centre Z", "Policy radius m", "Policy tax ×", "Policy funding ×",
	"Construction allowed", "Missing",
]
const EN_ROW_ALPHA := [
	"1", "Smoke Alpha", "player", "0", "0", "512", "0", "Yes", "7", "4",
	"4", "Available", "256", "0", "0", "0", "0", "0", "0", "0", "0%",
	"0%", "0%", "0%", "0", "0", "0", "3", "2", "2", "2", "9", "1",
	"Smoke Core", "0", "0", "300", "1.25", "0.50", "Allowed", "",
]
const EN_ROW_BETA := [
	"2", "Smoke Beta", "ai", "1,024", "0", "256", "0", "No", "—", "0",
	"0", "Available", "256", "0", "0", "0", "0", "0", "0", "0", "0%",
	"0%", "0%", "0%", "0", "0", "0", "2", "3", "0", "2", "7", "—", "—",
	"—", "—", "—", "—", "—", "—", "unowned · no containing policy",
]
const DE_ROWS_FRAGMENTS := [
	"Bezirke — 2 Siedlungen · 2 Bezirke · 1 Richtlinien",
	"Siedlungs-ID\tSiedlungsname\tEigentümer",
	"Bezirksstatus",
	"Verfügbar",
	"Nein",
	"1.024",
	"Erlaubt",
	"ohne Eigentümer",
	"keine enthaltende Richtlinie",
]

var _checks := 0
var _failures: PackedStringArray = []
var _injected_calls := 0
var _injected_text := ""
var _injected_refuse := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _inject_clipboard(text: String) -> Dictionary:
	_injected_calls += 1
	_injected_text = text
	if _injected_refuse:
		return {"clipboard": false, "written": false, "reason": "no_clipboard"}
	return {"clipboard": true, "written": true, "reason": ""}


func _key(code: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	return event


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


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


func _placeholders(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var found: Array = []
	for match in re.search_all(text):
		found.append(match.get_string())
	found.sort()
	return ",".join(found)


func _core_checksums(core, seed: int) -> String:
	return "%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.settlements().get("checksum", "")),
		str(core.district_policies_state(seed).get("checksum", "")),
		str(core.zone_state(seed).get("checksum", "")),
		str(core.zone_mix_state(seed).get("checksum", "")),
		str(core.district_summary(seed, 0.0, 0.0, 256.0).get("checksum", "")),
		str(core.district_zone_mix(seed, 0.0, 0.0, 256.0).get("checksum", "")),
	]


func _rows_by_id(rows: Array) -> Dictionary:
	var out := {}
	for raw in rows:
		if raw is Array:
			out[str((raw as Array)[COL_ID])] = raw
	return out


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for key in [
		"copy", "export", "status", "live_name",
	]:
		var value := str(snapshot.get(key, ""))
		if value.is_empty() or value.length() > A11Y_NAME_LIMIT \
				or value.contains("!base.ui."):
			return false
	for key in [
		"copy_desc", "export_desc", "status_desc", "live",
	]:
		var value := str(snapshot.get(key, ""))
		if value.is_empty() or value.length() > A11Y_DESC_LIMIT \
				or value.contains("!base.ui."):
			return false
	return true


func _panel_a11y_bounded(snapshot: Dictionary) -> bool:
	if not bool(snapshot.get("counts", {}).get("unlabelled", []).is_empty()):
		return false
	var entries: Dictionary = snapshot.get("entries", {})
	for key in ["copy", "export", "export_status", "export_live"]:
		var entry: Dictionary = entries.get(key, {})
		if entry.is_empty():
			return false
		var name := str(entry.get("name", ""))
		var description := str(entry.get("description", ""))
		if name.is_empty() or description.is_empty() \
				or name.length() > A11Y_NAME_LIMIT \
				or description.length() > A11Y_DESC_LIMIT \
				or name.contains("!base.ui.") \
				or description.contains("!base.ui."):
			return false
	return true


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

	var base := OS.get_user_data_dir().path_join("district_panel_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var panel = DistrictPanel.new()
	panel.name = "DistrictPanelExportPanel"
	add_child(panel)
	await get_tree().process_frame
	var default_dir := base.path_join("default")
	panel.set_export_dir(default_dir)
	var default_abs := ProjectSettings.globalize_path(
		default_dir.path_join("district_panel.tsv"))

	# --- defaults, initial empty refusal, hidden/closed/unavailable ---------
	full_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and panel.copy_button().has_theme_stylebox_override("focus")
			and panel.export_button().has_theme_stylebox_override("focus")
			and not panel.actions_visible()
			and panel.copy_button().disabled
			and panel.export_button().disabled,
		"ui.actions_built"
	) and full_ok
	full_ok = _check(
		panel.export_filename() == "district_panel.tsv"
			and panel.export_path() == default_dir.path_join("district_panel.tsv")
			and panel.export_limits() == {
				"rows": DistrictPanel.MAX_EXPORT_ROWS,
				"bytes": DistrictPanel.MAX_EXPORT_BYTES,
			},
		"export.defaults"
	) and full_ok
	var initial_copy: Dictionary = panel.copy_district_panel()
	var initial_copy_status: String = panel.status_text()
	var initial_copy_kind: String = panel.last_announcement_kind()
	var initial_export_path := base.path_join("initial_empty.tsv")
	var initial_export: Dictionary = panel.export_district_panel(initial_export_path)
	empty_ok = _check(
		not bool(initial_copy.get("ok", true))
			and str(initial_copy.get("status", "")) == "empty"
			and str(initial_copy.get("reason", "")) == "empty"
			and str(initial_copy.get("text", "x")).is_empty()
			and initial_copy_status == "No settlements to copy."
			and initial_copy_kind == "copy"
			and not bool(initial_export.get("ok", true))
			and str(initial_export.get("status", "")) == "empty"
			and str(initial_export.get("error", "")) == "empty"
			and not bool(initial_export.get("written", true))
			and not FileAccess.file_exists(initial_export_path),
		"empty.initial_refusal"
	) and empty_ok
	panel.set_closed(true)
	empty_ok = _check(
		not panel.actions_visible() and panel.is_closed(),
		"empty.closed_actions_hidden"
	) and empty_ok
	var closed_copy: Dictionary = panel.copy_district_panel()
	var closed_path := base.path_join("closed.tsv")
	var closed_export: Dictionary = panel.export_district_panel(closed_path)
	empty_ok = _check(
		str(closed_copy.get("status", "")) == "closed"
			and str(closed_export.get("status", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text() == "District panel closed; nothing to export."
			and not FileAccess.file_exists(closed_path),
		"empty.closed_refusal"
	) and empty_ok
	panel.set_closed(false)
	panel._load_fixture()
	await get_tree().process_frame
	var saved_core = panel._core
	panel._core = null
	panel._refresh()
	empty_ok = _check(
		not panel.actions_visible()
			and panel.export_rows().is_empty()
			and panel.export_text() == "",
		"empty.unavailable_actions_hidden"
	) and empty_ok
	var unavailable_copy: Dictionary = panel.copy_district_panel()
	var unavailable_path := base.path_join("unavailable.tsv")
	var unavailable_export: Dictionary = panel.export_district_panel(unavailable_path)
	empty_ok = _check(
		str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "no_core"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "no_core"
			and not bool(unavailable_export.get("written", true))
			and panel.status_text() == "District overview unavailable; nothing to export."
			and not FileAccess.file_exists(unavailable_path),
		"empty.unavailable_refusal"
	) and empty_ok
	panel._core = saved_core
	panel._refresh()
	panel._select_settlement(1)
	await get_tree().process_frame
	empty_ok = _check(
		panel.actions_visible() and panel._settlements.size() == 2,
		"empty.restored_fixture"
	) and empty_ok

	# --- full deterministic fixture model -----------------------------------
	full_ok = _check(panel.actions_visible()
		and panel.copy_button().visible and not panel.copy_button().disabled
		and panel.export_button().visible and not panel.export_button().disabled,
		"full.actions_visible") and full_ok
	full_ok = _check(panel.export_columns() == EN_COLUMNS
		and panel.export_columns().size() == COL_COUNT,
		"full.en_columns") and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(rows.size() == 2, "full.row_count") and full_ok
	if rows.size() == 2:
		full_ok = _check(rows[0] == EN_ROW_ALPHA, "full.alpha_row") and full_ok
		full_ok = _check(rows[1] == EN_ROW_BETA, "full.beta_row") and full_ok
		full_ok = _check(
			str(rows[0][COL_ID]) == "1" and str(rows[1][COL_ID]) == "2",
			"full.ascending_order"
		) and full_ok
	var text_en: String = panel.export_text()
	var expected_summary := "# Districts — 2 settlements · 2 districts · 1 policies"
	full_ok = _check(
		text_en.begins_with(expected_summary + "\n")
			and text_en.contains("\n" + "\t".join(EN_COLUMNS) + "\n")
			and text_en.ends_with("\n") and not text_en.ends_with("\n\n")
			and not text_en.contains("\r")
			and text_en.count("\n") == 4,
		"full.tsv_shape"
	) and full_ok
	# Selection and payload order independence.
	panel._select_settlement(2)
	full_ok = _check(
		panel.export_text() == text_en and panel.export_rows() == rows
			and panel._selected_id == 2,
		"full.selection_independent"
	) and full_ok
	var original_settlements: Array = panel._settlements.duplicate(true)
	var reversed: Array = original_settlements.duplicate(true)
	reversed.reverse()
	panel._settlements = reversed
	panel._rebuild_list()
	full_ok = _check(
		panel.export_text() == text_en and panel.export_rows() == rows,
		"full.payload_order_independent"
	) and full_ok
	panel._settlements = original_settlements.duplicate(true)
	panel._refresh()
	panel._select_settlement(1)
	await get_tree().process_frame
	var state_selected: int = panel._selected_id
	var checks_before := _core_checksums(panel._core, panel._seed)
	var save_dir := base.path_join("save")
	DirAccess.make_dir_recursive_absolute(save_dir)
	var save_one := save_dir.path_join("before.json")
	var save_two := save_dir.path_join("after.json")
	var save_before: Dictionary = panel._core.world_save(save_one)
	var save_before_bytes := FileAccess.get_file_as_string(save_one)
	readonly_ok = _check(bool(save_before.get("ok", false)),
		"readonly.save_before") and readonly_ok

	# --- copy and export ----------------------------------------------------
	var copy_req: int = panel.copy_requests()
	var copied: Dictionary = panel.copy_district_panel()
	copy_ok = _check(panel.copy_requests() == copy_req + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copied.get("ok", false))
			and int(copied.get("rows", -1)) == 2
			and str(copied.get("text", "")) == text_en
			and not bool(copied.get("filtered", true))
			and panel.last_copied_text() == text_en
			and panel.last_copy_result().get("text", "") == text_en,
		"copy.exact_text"
	) and copy_ok
	copy_ok = _check(
		str(copied.get("status", "")) == "unavailable"
			and not bool(copied.get("written", true))
			and not bool(copied.get("clipboard", true))
			and str(copied.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless",
		"copy.headless"
	) and copy_ok
	copy_ok = _check(
		panel.status_text() == "Clipboard unavailable; 2 settlement rows recorded."
			and panel.status_visible()
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and panel.live_region().accessibility_live == 1
			and panel.live_text() == panel.last_announcement(),
		"copy.status_live"
	) and copy_ok
	copy_ok = _check(
		panel._selected_id == state_selected
			and panel.export_text() == text_en
			and _core_checksums(panel._core, panel._seed) == checks_before,
		"copy.state_unchanged"
	) and copy_ok
	# Injectable clipboard seam: success writes the exact TSV and reports copied.
	_injected_calls = 0
	_injected_text = ""
	_injected_refuse = false
	panel.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var injected_copy: Dictionary = panel.copy_district_panel()
	copy_ok = _check(
		_injected_calls == 1 and _injected_text == text_en
			and bool(injected_copy.get("ok", false))
			and str(injected_copy.get("status", "")) == "copied"
			and bool(injected_copy.get("clipboard", false))
			and bool(injected_copy.get("written", false))
			and str(injected_copy.get("reason", "x")).is_empty()
			and panel.status_text() == "Copied 2 settlement rows."
			and panel.last_copied_text() == text_en,
		"copy.injectable_seam"
	) and copy_ok
	_injected_refuse = true
	var refused_copy: Dictionary = panel.copy_district_panel()
	copy_ok = _check(
		str(refused_copy.get("status", "")) == "unavailable"
			and not bool(refused_copy.get("written", true))
			and str(refused_copy.get("reason", "")) == "no_clipboard"
			and _injected_calls == 2,
		"copy.injectable_refusal"
	) and copy_ok
	panel.set_clipboard_writer(Callable())

	var target := base.path_join("out").path_join("district_panel.tsv")
	var export_req: int = panel.export_requests()
	var exported: Dictionary = panel.export_district_panel(target)
	export_ok = _check(panel.export_requests() == export_req + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 2
			and int(exported.get("bytes", -1)) == text_en.to_utf8_buffer().size()
			and str(exported.get("path", "")) == ProjectSettings.globalize_path(target)
			and str(exported.get("text", "")) == text_en
			and panel.last_exported_text() == text_en
			and panel.last_export_path() == ProjectSettings.globalize_path(target)
			and panel.last_export_result().get("text", "") == text_en,
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_en
			and not FileAccess.file_exists(target + ".tmp")
			and panel.status_text() == "Exported 2 settlement rows to district_panel.tsv."
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement_kind() == "export"
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT,
		"export.file_status"
	) and export_ok
	_write_text(target, "OLD CONTENT\n")
	var overwritten: Dictionary = panel.export_district_panel(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_en
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_district_panel(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", "")) == dir_target.path_join("district_panel.tsv")
			and FileAccess.get_file_as_string(dir_target.path_join("district_panel.tsv")) == text_en,
		"export.dir_target"
	) and export_ok
	var slash_result: Dictionary = panel.export_district_panel(dir_target + "/")
	export_ok = _check(
		bool(slash_result.get("ok", false))
			and str(slash_result.get("file", "")) == dir_target.path_join("district_panel.tsv"),
		"export.dir_slash"
	) and export_ok
	var default_result: Dictionary = panel.export_district_panel()
	export_ok = _check(
		bool(default_result.get("ok", false))
			and FileAccess.file_exists(default_abs)
			and FileAccess.get_file_as_string(default_abs) == text_en
			and str(default_result.get("file", "")) == default_dir.path_join("district_panel.tsv"),
		"export.default_path"
	) and export_ok
	var blocker := base.path_join("blocker")
	_write_text(blocker, "x")
	var fail_target := blocker.path_join("district_panel.tsv")
	var failed: Dictionary = panel.export_district_panel(fail_target)
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and not FileAccess.file_exists(fail_target)
			and not FileAccess.file_exists(fail_target + ".tmp")
			and FileAccess.get_file_as_string(target) == text_en,
		"export.failure_cleanup"
	) and export_ok
	var invalid_target := blocker.path_join("nested").path_join("district_panel.tsv")
	var invalid: Dictionary = panel.export_district_panel(invalid_target)
	export_ok = _check(
		str(invalid.get("status", "")) == "failed"
			and str(invalid.get("error", "")) == "mkdir_failed"
			and not FileAccess.file_exists(invalid_target)
			and not FileAccess.file_exists(invalid_target + ".tmp"),
		"export.invalid_dir"
	) and export_ok

	# --- closed / hidden refusal during a populated model -------------------
	panel.set_closed(true)
	empty_ok = _check(not panel.actions_visible(), "empty.closed_hides_actions") and empty_ok
	var fixture_closed_copy: Dictionary = panel.copy_district_panel()
	var fixture_closed_path := base.path_join("fixture_closed.tsv")
	var fixture_closed_export: Dictionary = panel.export_district_panel(fixture_closed_path)
	empty_ok = _check(
		str(fixture_closed_copy.get("status", "")) == "closed"
			and str(fixture_closed_export.get("status", "")) == "closed"
			and not bool(fixture_closed_export.get("written", true))
			and not FileAccess.file_exists(fixture_closed_path),
		"empty.fixture_closed_refusal"
	) and empty_ok
	panel.set_closed(false)
	await get_tree().process_frame
	panel.visible = false
	empty_ok = _check(not panel.actions_visible(), "empty.hidden_hides_actions") and empty_ok
	var hidden_copy: Dictionary = panel.copy_district_panel()
	var hidden_path := base.path_join("hidden.tsv")
	var hidden_export: Dictionary = panel.export_district_panel(hidden_path)
	empty_ok = _check(
		str(hidden_copy.get("status", "")) == "hidden"
			and str(hidden_copy.get("text", "x")).is_empty()
			and str(hidden_export.get("status", "")) == "hidden"
			and not bool(hidden_export.get("written", true))
			and panel.status_text() == "District panel hidden; nothing to export."
			and not FileAccess.file_exists(hidden_path),
		"empty.hidden_refusal"
	) and empty_ok
	panel.visible = true
	await get_tree().process_frame

	# --- escaping -----------------------------------------------------------
	escape_ok = _check(
		panel.tsv_escape("plain") == "plain"
			and panel.tsv_escape("Quote \"q\"\ttab\nline")
				== "\"Quote \"\"q\"\"\ttab\nline\""
			and panel.tsv_escape("a\rb") == "\"a\rb\"",
		"escape.fields"
	) and escape_ok
	escape_ok = _check(
		panel.format_tsv(["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z"]])
			== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.table"
	) and escape_ok
	var escape_name := "A\tB \"q\"\r\nC"
	var escape_policy := "Policy \"Tab\"\tLine\nBreak"
	panel._settlements = [{
		"id": 5, "name": escape_name, "owner": "owner\t\"x\"",
		"center": [0, 0], "radius_m": 64, "tax_rate": 0,
		"owned": true, "owner_id": 7, "members": [],
		"membership_revision": 1,
	}]
	panel._policies = [{
		"id": 3, "name": escape_policy, "center": [0, 0],
		"radius_m": 500.0, "tax_multiplier": 1.0,
		"service_funding": 1.0, "construction_allowed": true,
	}]
	panel._policy_error = ""
	panel._rebuild_list()
	var escape_text: String = panel.export_text()
	var escaped_name: String = panel.tsv_escape(escape_name)
	var escaped_policy: String = panel.tsv_escape(escape_policy)
	escape_ok = _check(
		escaped_name.contains("\"\"") and escaped_name.contains("\t")
			and escaped_policy.contains("\"\"")
			and escape_text.contains("\t%s\t" % escaped_name)
			and escape_text.contains("\t%s\t" % escaped_policy)
			and not escape_text.contains("!base.ui."),
		"escape.roundtrip"
	) and escape_ok
	var escape_path := base.path_join("escape.tsv")
	var escape_export: Dictionary = panel.export_district_panel(escape_path)
	escape_ok = _check(
		bool(escape_export.get("ok", false))
			and FileAccess.get_file_as_string(escape_path) == escape_text,
		"escape.export_file"
	) and escape_ok

	# --- absent / wrong-type / non-finite / negative fields ----------------
	panel._settlements = [
		{"id": 9},
		{
			"id": 4, "name": "", "owner": "", "center": [NAN, 0],
			"radius_m": -1, "tax_rate": -2, "owned": "yes",
			"owner_id": -3, "members": "nope", "membership_revision": 1.5,
		},
		{
			"id": 2, "name": "Partial", "owner": "player",
			"center": [0, 0], "radius_m": 64, "tax_rate": 5,
			"owned": true, "owner_id": 3, "members": [],
			"membership_revision": 0,
		},
		{
			"name": "No ID", "owner": "ai", "center": [0, 0],
			"radius_m": 16, "tax_rate": 0, "owned": false,
			"members": [], "membership_revision": 0,
		},
		"not-a-record",
	]
	panel._policies = [{
		"id": -1, "name": "", "center": [0, 0], "radius_m": 100.0,
		"tax_multiplier": -1, "service_funding": NAN,
		"construction_allowed": "yes",
	}]
	panel._policy_error = ""
	panel._rebuild_list()
	var absent_rows: Array = panel.export_rows()
	absent_ok = _check(absent_rows.size() == 4, "absent.row_count_skips_junk") and absent_ok
	if absent_rows.size() == 4:
		absent_ok = _check(
			str((absent_rows[0] as Array)[COL_ID]) == "2"
				and str((absent_rows[1] as Array)[COL_ID]) == "4"
				and str((absent_rows[2] as Array)[COL_ID]) == "9"
				and str((absent_rows[3] as Array)[COL_ID]) == "—",
			"absent.order"
		) and absent_ok
		var partial: Array = absent_rows[0]
		absent_ok = _check(
			str(partial[COL_MISSING]).contains("policy ID unavailable")
				and str(partial[COL_MISSING]).contains("policy name unavailable")
				and str(partial[COL_MISSING]).contains("policy tax unavailable")
				and str(partial[COL_MISSING]).contains("policy funding unavailable")
				and str(partial[COL_MISSING]).contains("construction switch unavailable")
				and str(partial[COL_POLICY_ID]) == "—"
				and str(partial[COL_POLICY_NAME]) == "—"
				and str(partial[COL_POLICY_TAX]) == "—"
				and str(partial[COL_POLICY_FUNDING]) == "—"
				and str(partial[COL_POLICY_CONSTRUCTION]) == "—",
			"absent.policy_fields"
		) and absent_ok
		var bad: Array = absent_rows[1]
		absent_ok = _check(
			str(bad[COL_NAME]) == "—"
				and str(bad[COL_OWNER]) == "—"
				and str(bad[COL_CENTER_X]) == "—"
				and str(bad[COL_CENTER_Z]) == "—"
				and str(bad[COL_RADIUS]) == "—"
				and str(bad[COL_TAX]) == "—"
				and str(bad[COL_OWNED]) == "—"
				and str(bad[COL_OWNER_ID]) == "—"
				and str(bad[COL_MEMBERS]) == "—"
				and str(bad[COL_REVISION]) == "—"
				and str(bad[COL_DISTRICT_STATE]) == "Unavailable"
				and str(bad[COL_POLICY_ID]) == "—"
				and str(bad[COL_MISSING]).contains("settlement name unavailable")
				and str(bad[COL_MISSING]).contains("owner unavailable")
				and str(bad[COL_MISSING]).contains("centre unavailable")
				and str(bad[COL_MISSING]).contains("radius unavailable")
				and str(bad[COL_MISSING]).contains("tax rate unavailable")
				and str(bad[COL_MISSING]).contains("ownership unavailable")
				and str(bad[COL_MISSING]).contains("owner ID unavailable")
				and str(bad[COL_MISSING]).contains("membership unavailable")
				and str(bad[COL_MISSING]).contains("membership revision unavailable")
				and str(bad[COL_MISSING]).contains("district summary unavailable")
				and str(bad[COL_MISSING]).contains("zone mix unavailable"),
			"absent.all_dash_reasons"
		) and absent_ok
		var missing: Array = absent_rows[2]
		absent_ok = _check(
			str(missing[COL_NAME]) == "—"
				and str(missing[COL_OWNER]) == "—"
				and str(missing[COL_RADIUS]) == "—"
				and str(missing[COL_TAX]) == "—"
				and str(missing[COL_OWNED]) == "—"
				and str(missing[COL_MEMBERS]) == "—"
				and str(missing[COL_REVISION]) == "—"
				and str(missing[COL_MISSING]).contains("settlement name unavailable")
				and str(missing[COL_MISSING]).contains("owner unavailable")
				and str(missing[COL_MISSING]).contains("centre unavailable")
				and str(missing[COL_MISSING]).contains("radius unavailable")
				and str(missing[COL_MISSING]).contains("tax rate unavailable")
				and str(missing[COL_MISSING]).contains("ownership unavailable")
				and str(missing[COL_MISSING]).contains("owner ID unavailable")
				and str(missing[COL_MISSING]).contains("membership unavailable")
				and str(missing[COL_MISSING]).contains("membership revision unavailable")
				and str(missing[COL_MISSING]).contains("district summary unavailable")
				and str(missing[COL_MISSING]).contains("zone mix unavailable")
				and str(missing[COL_MISSING]).contains("policy state unavailable"),
			"absent.missing_record"
		) and absent_ok
		var no_id: Array = absent_rows[3]
		absent_ok = _check(
			str(no_id[COL_ID]) == "—"
				and str(no_id[COL_OWNED]) == "No"
				and str(no_id[COL_OWNER_ID]) == "—"
				and str(no_id[COL_MISSING]).contains("settlement ID unavailable")
				and str(no_id[COL_MISSING]).contains("unowned"),
			"absent.no_id_and_unowned"
		) and absent_ok
	panel._settlements = ["junk", 42]
	panel._policies = []
	panel._policy_error = ""
	panel._rebuild_list()
	absent_ok = _check(
		panel.export_rows().is_empty() and panel.export_text() == ""
			and not panel.actions_visible(),
		"absent.no_fabricated_rows"
	) and absent_ok
	panel._refresh()
	panel._select_settlement(1)
	await get_tree().process_frame

	# --- bounds -------------------------------------------------------------
	panel.set_export_bounds(1, 0)
	var row_bounded: Dictionary = panel.export_district_panel(target)
	bounds_ok = _check(
		str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and not bool(row_bounded.get("written", true))
			and panel.status_text() == "District overview too large to export."
			and FileAccess.get_file_as_string(target) == text_en,
		"bounds.rows_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_district_panel(target)
	bounds_ok = _check(
		str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(target) == text_en,
		"bounds.bytes_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits() == {
			"rows": DistrictPanel.MAX_EXPORT_ROWS,
			"bytes": DistrictPanel.MAX_EXPORT_BYTES,
		}
			and panel.export_within_bounds(),
		"bounds.restore"
	) and bounds_ok
	var many_settlements: Array = []
	for index in 1025:
		many_settlements.append({
			"id": index + 1, "name": "Settlement %d" % index,
			"owner": "ai", "center": [0, 0], "radius_m": 16,
			"tax_rate": 0, "owned": false, "members": [],
			"membership_revision": 0,
		})
	panel._settlements = many_settlements
	panel._policies = []
	panel._policy_error = ""
	panel._rebuild_list()
	var many_export: Dictionary = panel.export_district_panel(base.path_join("many.tsv"))
	bounds_ok = _check(
		str(many_export.get("status", "")) == "too_large"
			and int(many_export.get("rows", -1)) == 1025
			and not FileAccess.file_exists(base.path_join("many.tsv")),
		"bounds.default_1024_rows"
	) and bounds_ok
	panel._settlements = [{
		"id": 1, "name": "x".repeat(1100000), "owner": "ai",
		"center": [0, 0], "radius_m": 16, "tax_rate": 0,
		"owned": false, "members": [], "membership_revision": 0,
	}]
	panel._policies = []
	panel._policy_error = ""
	panel._rebuild_list()
	var huge_export: Dictionary = panel.export_district_panel(base.path_join("huge.tsv"))
	bounds_ok = _check(
		str(huge_export.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("huge.tsv")),
		"bounds.default_1mib"
	) and bounds_ok
	panel._refresh()
	panel._select_settlement(1)
	await get_tree().process_frame

	# --- focus / keyboard / click / Ctrl+C ----------------------------------
	focus_ok = _check(panel.focus_copy() and panel.focused_action() == "copy"
		and panel.has_action_focus() and panel.action_focus_neighbors_ok(),
		"focus.copy") and focus_ok
	var snap_en: Dictionary = panel.export_snapshot()
	focus_ok = _check(
		str(snap_en.get("copy", "")) == "Copy"
			and str(snap_en.get("export", "")) == "Export TSV"
			and bool(snap_en.get("copy_visible", false))
			and bool(snap_en.get("export_visible", false))
			and bool(snap_en.get("copy_enabled", false))
			and bool(snap_en.get("export_enabled", false))
			and _a11y_bounded(snap_en)
			and _panel_a11y_bounded(panel.accessibility_snapshot()),
		"focus.a11y_snapshot"
	) and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export"
			and panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.action_pair"
	) and pad_ok
	focus_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export"
			and panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"focus.arrows_pair"
	) and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"focus.enter_copy"
	) and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.copy_requests() == copy_req + 1,
		"focus.space_copy"
	) and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_A) and panel.copy_requests() == copy_req + 1,
		"focus.a_copy"
	) and focus_ok
	focus_ok = _check(panel.focus_export() and panel.focused_action() == "export",
		"focus.export") and focus_ok
	export_req = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.export_requests() == export_req + 1,
		"focus.enter_export"
	) and focus_ok
	export_req = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.export_requests() == export_req + 1,
		"focus.space_export"
	) and focus_ok
	export_req = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_A) and panel.export_requests() == export_req + 1,
		"focus.a_export"
	) and focus_ok
	export_req = panel.export_requests()
	panel.export_button().pressed.emit()
	focus_ok = _check(panel.export_requests() == export_req + 1,
		"focus.click_export") and focus_ok
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(panel.copy_requests() == copy_req + 1,
		"focus.click_copy") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true) and panel.copy_requests() == copy_req + 1,
		"focus.ctrl_c_action"
	) and focus_ok
	panel._unhandled_input(_key(KEY_C, true))
	focus_ok = _check(panel.copy_requests() == copy_req + 2,
		"focus.unhandled_ctrl_c") and focus_ok
	# Seed text entry owns Ctrl+C instead of the panel action.
	panel._seed_edit.grab_focus()
	await get_tree().process_frame
	copy_req = panel.copy_requests()
	panel._unhandled_input(_key(KEY_C, true))
	focus_ok = _check(panel.copy_requests() == copy_req,
		"focus.seed_text_ctrl_c_isolated") and focus_ok
	panel.focus_copy()
	focus_ok = _check(panel.focused_action() == "copy", "focus.refocus_copy") and focus_ok
	# Focus releases when actions become unavailable/closed.
	panel.set_closed(true)
	focus_ok = _check(
		not panel.has_action_focus() and not panel.actions_visible(),
		"focus.released_when_closed"
	) and focus_ok
	panel.set_closed(false)
	await get_tree().process_frame
	panel.focus_copy()
	panel._core = null
	panel._refresh()
	focus_ok = _check(
		not panel.has_action_focus() and not panel.actions_visible(),
		"focus.released_when_unavailable"
	) and focus_ok
	panel._core = saved_core
	panel._refresh()
	panel._select_settlement(1)
	await get_tree().process_frame

	# --- pad routing (buttons and logical ring) -----------------------------
	panel.focus_copy()
	copy_req = panel.copy_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.copy_requests() == copy_req + 1,
		"pad.accept_copy"
	) and pad_ok
	panel.focus_export()
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.export_requests() == export_req + 1,
		"pad.accept_export"
	) and pad_ok
	panel._gamepad_focus = "list"
	panel._release_action_focus()
	copy_req = panel.copy_requests()
	var pad_snap: Dictionary = panel.gamepad_action("ui_left")
	pad_ok = _check(str(pad_snap.get("focus", "")) == "previous",
		"pad.left_previous") and pad_ok
	pad_snap = panel.gamepad_action("ui_right")
	pad_ok = _check(str(pad_snap.get("focus", "")) == "next",
		"pad.right_next") and pad_ok
	pad_snap = panel.gamepad_action("ui_right")
	pad_ok = _check(
		str(pad_snap.get("focus", "")) == "copy"
			and panel.focused_action() == "copy",
		"pad.right_copy"
	) and pad_ok
	pad_snap = panel.gamepad_action("ui_accept")
	pad_ok = _check(
		panel.copy_requests() == copy_req + 1
			and str(pad_snap.get("focus", "")) == "copy",
		"pad.accept_logical_copy"
	) and pad_ok
	pad_snap = panel.gamepad_action("ui_right")
	export_req = panel.export_requests()
	pad_ok = _check(
		str(pad_snap.get("focus", "")) == "export"
			and panel.focused_action() == "export",
		"pad.right_export"
	) and pad_ok
	pad_snap = panel.gamepad_action("ui_accept")
	pad_ok = _check(
		panel.export_requests() == export_req + 1
			and str(pad_snap.get("focus", "")) == "export",
		"pad.accept_logical_export"
	) and pad_ok
	pad_snap = panel.gamepad_action("ui_cancel")
	pad_ok = _check(
		str(pad_snap.get("focus", "")) == "list"
			and not bool(pad_snap.get("active", true))
			and not panel.has_action_focus(),
		"pad.cancel_to_list"
	) and pad_ok
	panel._select_settlement(1)

	# --- EN/DE/pseudo labels, status, a11y, keys ---------------------------
	var en_copy_label: String = panel.copy_button().text
	var en_export_label: String = panel.export_button().text
	i18n_ok = _check(
		en_copy_label == "Copy" and en_export_label == "Export TSV",
		"i18n.en_labels"
	) and i18n_ok
	panel.copy_district_panel()
	var en_copy_status: String = panel.status_text()
	panel.export_district_panel(target)
	var en_export_status: String = panel.status_text()
	i18n_ok = _check(
		en_copy_status == "Clipboard unavailable; 2 settlement rows recorded."
			and en_export_status == "Exported 2 settlement rows to district_panel.tsv.",
		"i18n.en_status"
	) and i18n_ok

	panel._i18n.set_locale("de")
	panel._render_selection()
	await get_tree().process_frame
	var de_columns: Array = panel.export_columns()
	var de_text: String = panel.export_text()
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.copy_button().text != en_copy_label
			and panel.export_button().text != en_export_label,
		"i18n.de_labels"
	) and i18n_ok
	i18n_ok = _check(
		de_columns != EN_COLUMNS
			and str(de_columns[COL_ID]) == "Siedlungs-ID"
			and str(de_columns[COL_DISTRICT_STATE]) == "Bezirksstatus"
			and str(de_columns[COL_MISSING]) == "Fehlend",
		"i18n.de_columns"
	) and i18n_ok
	var de_fragments_ok := true
	for fragment in DE_ROWS_FRAGMENTS:
		if not de_text.contains(fragment):
			de_fragments_ok = false
			_failures.append("i18n.de_fragment_%s" % fragment)
	i18n_ok = _check(de_fragments_ok and not de_text.contains("!base.ui."),
		"i18n.de_export_text") and i18n_ok
	panel.copy_district_panel()
	var de_copy_status: String = panel.status_text()
	panel.export_district_panel(target)
	var de_export_status: String = panel.status_text()
	var de_snapshot: Dictionary = panel.export_snapshot()
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Siedlungszeilen")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and not de_export_status.contains("!base.ui."),
		"i18n.de_status"
	) and i18n_ok
	i18n_ok = _check(
		str(de_snapshot.get("copy", "")) == "Kopieren"
			and str(de_snapshot.get("export", "")) == "TSV exportieren"
			and str(de_snapshot.get("copy_desc", "")) != str(snap_en.get("copy_desc", ""))
			and str(de_snapshot.get("export_desc", "")) != str(snap_en.get("export_desc", ""))
			and _a11y_bounded(de_snapshot)
			and _panel_a11y_bounded(panel.accessibility_snapshot())
			and de_copy_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT,
		"i18n.de_a11y"
	) and i18n_ok

	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	var en_rows_table: Dictionary = WorldI18n.TABLES.get("en", {})
	var key_count := 0
	for key in en_rows_table.keys():
		var key_text := str(key)
		if not key_text.begins_with("base.ui.district_panel."):
			continue
		key_count += 1
		var raw_en: String = str(en_table.raw(key_text, "en"))
		var raw_de: String = str(de_table.raw(key_text, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!")
				and _placeholders(raw_en) == _placeholders(raw_de),
			"i18n.key_%s" % key_text
		) and i18n_ok
	i18n_ok = _check(key_count >= 60, "i18n.key_count") and i18n_ok
	for key in [
		"base.ui.district_panel.copy",
		"base.ui.district_panel.export",
		"base.ui.district_panel.export.summary",
		"base.ui.district_panel.export.column.district_state",
		"base.ui.district_panel.copy_clipboard_unavailable",
		"base.ui.district_panel.exported",
	]:
		i18n_ok = _check(
			str(en_table.raw(key, "en")) != str(de_table.raw(key, "de")),
			"i18n.differs_%s" % key
		) and i18n_ok

	# Pseudo-expanded bounds.
	panel._i18n.set_locale("en")
	var pseudo_table := {}
	for key in en_rows_table.keys():
		if str(key).begins_with("base.ui.district_panel."):
			pseudo_table[key] = _pseudo_text(str(en_rows_table[key]))
	panel._i18n.set_override_table(pseudo_table)
	panel._render_selection()
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.export_snapshot()
	panel.copy_district_panel()
	var pseudo_status: String = panel.status_text()
	panel.export_district_panel(target)
	var pseudo_text: String = panel.export_text()
	var pseudo_file := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and str(pseudo_snapshot.get("copy", "")).contains("«")
			and not panel.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and panel.live_region().text.length() <= A11Y_LIVE_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("status_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snapshot.get("live_name", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("live", "")).length() <= A11Y_DESC_LIMIT
			and _panel_a11y_bounded(panel.accessibility_snapshot())
			and not pseudo_status.contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_file == pseudo_text
			and pseudo_file == panel.last_copied_text()
			and not pseudo_file.contains("!base.ui."),
		"i18n.pseudo_export"
	) and i18n_ok
	panel._i18n.set_override_table({})
	panel._i18n.set_locale("en")
	panel._render_selection()
	await get_tree().process_frame
	i18n_ok = _check(
		panel.copy_button().text == en_copy_label
			and panel.export_button().text == en_export_label
			and panel.export_columns() == EN_COLUMNS
			and panel.export_text() == text_en,
		"i18n.en_restore"
	) and i18n_ok

	# --- readonly and deterministic repeat ----------------------------------
	var checks_after := _core_checksums(panel._core, panel._seed)
	readonly_ok = _check(checks_after == checks_before,
		"readonly.core_checksums") and readonly_ok
	readonly_ok = _check(
		panel._selected_id == state_selected
			and panel._settlements.size() == 2
			and panel._policies.size() == 2,
		"readonly.selection_state"
	) and readonly_ok
	var save_after: Dictionary = panel._core.world_save(save_two)
	readonly_ok = _check(
		bool(save_after.get("ok", false))
			and save_before_bytes == FileAccess.get_file_as_string(save_two)
			and _core_checksums(panel._core, panel._seed) == checks_before,
		"readonly.save_bytes"
	) and readonly_ok
	var text_before_repeat: String = panel.export_text()
	for _index in 4:
		panel.copy_district_panel()
		panel.export_district_panel(target)
	readonly_ok = _check(
		panel.export_text() == text_before_repeat
			and FileAccess.get_file_as_string(target) == text_before_repeat
			and panel._selected_id == state_selected
			and _core_checksums(panel._core, panel._seed) == checks_before,
		"readonly.deterministic"
	) and readonly_ok

	panel.queue_free()
	await get_tree().process_frame
	_remove_tree(base)
	_report({
		"copy": copy_ok, "export": export_ok, "full": full_ok,
		"escape": escape_ok, "absent": absent_ok, "empty": empty_ok,
		"bounds": bounds_ok, "focus": focus_ok, "pad": pad_ok,
		"i18n": i18n_ok, "readonly": readonly_ok,
	})


func _report(flags: Dictionary) -> void:
	if _failures.is_empty():
		var all_ok := true
		for key in flags.keys():
			if not bool(flags[key]):
				all_ok = false
		if all_ok:
			print(
				"DISTRICT_PANEL_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
				% _checks
			)
			get_tree().quit(0)
			return
		_failures.append("flag_false")
	for failure in _failures:
		printerr("DISTRICT_PANEL_EXPORT_FAIL %s" % failure)
	print("DISTRICT_PANEL_EXPORT status=failed checks=%d" % _checks)
	get_tree().quit(1)
