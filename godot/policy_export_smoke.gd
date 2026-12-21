extends Control

## Headless contract for the standalone district policy editor Copy / Export TSV
## actions (docs/57 §4.2, docs/102). Covers exact EN/DE TSV, full modeled rows
## independent of UI selection/payload order, escaping, absent/wrong-type/
## non-finite fields with localized Missing reasons, headless clipboard seam,
## empty/closed/hidden/unavailable/bounds/IO refusals, atomic `.tmp`+rename,
## 1,024-row / 1 MiB caps, focus/Ctrl+C/pad routing, bounded status/live/a11y
## text, pseudo-locale bounds, and unchanged bridge registry/checksums.

const PolicyEditorScene = preload("res://policy_editor.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const Profile = preload("res://profile.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()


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


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		var start := match.get_start()
		var raw := text.substr(cursor, start - cursor)
		for ch in raw:
			body += str(PSEUDO_ACCENTS.get(ch, ch))
		body += match.get_string()
		cursor = match.get_end()
	var tail := text.substr(cursor)
	for ch in tail:
		body += str(PSEUDO_ACCENTS.get(ch, ch))
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _remove(path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(abs_path) or DirAccess.dir_exists_absolute(abs_path):
		var dir := DirAccess.open(abs_path)
		if dir != null:
			for file_name in dir.get_files():
				DirAccess.remove_absolute(abs_path.path_join(file_name))
			for child in dir.get_directories():
				_remove_tree(abs_path.path_join(child))
		DirAccess.remove_absolute(abs_path)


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


func _key_event(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _en_columns() -> Array:
	return [
		"District ID",
		"Name",
		"Center X (m)",
		"Center Z (m)",
		"Radius (m)",
		"Tax multiplier",
		"Service funding",
		"Service funding (%)",
		"Residential rate (%)",
		"Commercial rate (%)",
		"Industrial rate (%)",
		"Construction allowed",
		"Blueprint allowlist",
		"Allowlist count",
		"Overlaps",
		"Present",
		"Missing",
		"Reason",
	]


func _row_by_id(rows: Array, id_text: String, col_id: int = 0) -> Array:
	for row in rows:
		var cells: Array = row
		if cells.size() > col_id and str(cells[col_id]) == id_text:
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

	var base := OS.get_user_data_dir().path_join("policy_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(base))
	var default_abs := ProjectSettings.globalize_path("user://exports/policy_editor.tsv")
	_remove("user://exports/policy_editor.tsv")
	var preset_path := Profile.policy_presets_path()
	var preset_existed := FileAccess.file_exists(preset_path)

	var editor = PolicyEditorScene.instantiate()
	add_child(editor)
	await get_tree().process_frame
	editor._i18n.set_locale("en")
	editor._refresh_export_labels()
	editor.set_export_dir(base.path_join("default"))

	# --- UI defaults and empty refusals ------------------------------------
	full_ok = _check(
		editor.copy_button() != null
			and editor.copy_button().focus_mode == Control.FOCUS_ALL
			and editor.copy_button().disabled
			and editor.export_button() != null
			and editor.export_button().focus_mode == Control.FOCUS_ALL
			and editor.export_button().disabled
			and editor.export_filename() == "policy_editor.tsv"
			and editor.export_path() == base.path_join("default").path_join("policy_editor.tsv")
			and editor.export_limits() == {"rows": 1024, "bytes": 1048576}
			and editor.export_columns() == _en_columns(),
		"ui.defaults"
	) and full_ok
	var startup_copy: Dictionary = editor.copy_policies()
	var startup_copy_status: String = editor.status_text()
	var startup_copy_live: String = editor.live_text()
	var startup_export: Dictionary = editor.export_policies(base.path_join("empty.tsv"))
	empty_ok = _check(
		not bool(startup_copy.get("ok", true))
			and str(startup_copy.get("status", "")) == "empty"
			and str(startup_copy.get("reason", "")) == "empty"
			and str(startup_copy.get("text", "x")).is_empty()
			and startup_copy_status == "No district policies to copy."
			and not startup_copy_live.is_empty()
			and startup_copy_live.length() <= A11Y_LIVE_LIMIT
			and startup_copy_status.length() <= A11Y_STATUS_LIMIT
			and not editor.focus_copy()
			and not bool(startup_export.get("ok", true))
			and str(startup_export.get("status", "")) == "empty"
			and str(startup_export.get("error", "")) == "empty"
			and not bool(startup_export.get("written", true))
			and editor.status_text() == "No district policies to export."
			and not FileAccess.file_exists(base.path_join("empty.tsv")),
		"empty.refusal"
	) and empty_ok

	# --- deterministic model fixture through the real bridge --------------
	editor._i18n.set_locale("en")
	editor._set_form(
		"Riverside", 0.0, 0.0, 64.0, 1.25, 135.0, true,
		"base:house, base:workshop"
	)
	var created_first: Dictionary = editor._create_from_form()
	var first_id := int((created_first.get("policy", {}) as Dictionary).get("id", 0))
	editor._set_form("Harbour", 96.0, 0.0, 32.0, 2.0, 75.0, false, "")
	var created_second: Dictionary = editor._create_from_form()
	var second_id := int((created_second.get("policy", {}) as Dictionary).get("id", 0))
	var rates_result: Dictionary = editor._core.district_policy_set_zone_tax_rates(
		editor._seed, first_id, 120, 90, 110
	)
	editor._refresh()
	editor._select_policy(first_id)
	full_ok = _check(
		bool(created_first.get("ok", false)) and first_id == 1
			and bool(created_second.get("ok", false)) and second_id == 2
			and bool(rates_result.get("ok", false)),
		"fixture.create"
	) and full_ok
	full_ok = _check(
		not editor.copy_button().disabled
			and not editor.export_button().disabled
			and editor.copy_button().visible
			and editor.export_button().visible,
		"fixture.actions_enabled"
	) and full_ok

	var state_before := JSON.stringify(editor._core.district_policies_state(editor._seed))
	var checksum_before: String = editor._checksum
	var selected_before: int = editor._selected_id
	var form_before := JSON.stringify(editor._form_snapshot())
	var rows_before: Array = editor.export_rows()
	var text_before: String = editor.export_text()
	var first_row: Array = _row_by_id(rows_before, "1")
	var second_row: Array = _row_by_id(rows_before, "2")
	full_ok = _check(
		rows_before.size() == 2
			and editor.export_columns() == _en_columns()
			and not first_row.is_empty()
			and not second_row.is_empty()
			and first_row.size() == 18
			and str(first_row[0]) == "1"
			and str(first_row[1]) == "Riverside"
			and str(first_row[2]) == "0.0"
			and str(first_row[3]) == "0.0"
			and str(first_row[4]) == "64.0"
			and str(first_row[5]) == "1.25"
			and str(first_row[6]) == "1.35"
			and str(first_row[7]) == "135"
			and str(first_row[8]) == "120"
			and str(first_row[9]) == "90"
			and str(first_row[10]) == "110"
			and str(first_row[11]) == "Yes"
			and str(first_row[12]) == "base:house, base:workshop"
			and str(first_row[13]) == "2"
			and str(first_row[14]) == "2"
			and str(first_row[15]) == "Complete"
			and str(first_row[16]).is_empty()
			and str(first_row[17]) == "Construction allowed · allowlist restricts 2 blueprints"
			and str(second_row[0]) == "2"
			and str(second_row[1]) == "Harbour"
			and str(second_row[2]) == "96.0"
			and str(second_row[4]) == "32.0"
			and str(second_row[5]) == "2.00"
			and str(second_row[6]) == "0.75"
			and str(second_row[7]) == "75"
			and str(second_row[8]) == "100"
			and str(second_row[11]) == "No"
			and str(second_row[12]) == "None"
			and str(second_row[13]) == "0"
			and str(second_row[14]) == "1"
			and str(second_row[15]) == "Complete"
			and str(second_row[17]) == "Construction blocked · allowlist unrestricted",
		"full.rows"
	) and full_ok
	full_ok = _check(
		text_before.begins_with("# District policies — 2 · 2 overlapping · seed ")
			and text_before.contains(checksum_before)
			and text_before.ends_with("\n")
			and not text_before.ends_with("\n\n")
			and text_before.split("\n").size() == 5,
		"full.summary_header"
	) and full_ok

	# Selection, scroll, pending form edits, and payload input order do not
	# change the modeled export.
	editor._select_policy(second_id)
	editor._list.ensure_current_is_visible()
	editor._name_edit.text = "Unsaved draft name"
	editor._allowlist_edit.text = "base:draft"
	full_ok = _check(
		editor.export_text() == text_before
			and editor.export_rows() == rows_before
			and editor.export_rows().size() == 2,
		"full.selection_form_independence"
	) and full_ok

	# --- escaping helper and synthetic escaping / absent fields ------------
	escape_ok = _check(
		editor.tsv_escape("plain") == "plain"
			and editor.tsv_escape("a\tb") == "\"a\tb\""
			and editor.tsv_escape("a\nb") == "\"a\nb\""
			and editor.tsv_escape("a\rb") == "\"a\rb\""
			and editor.tsv_escape("a\"b") == "\"a\"\"b\"",
		"escape.helper"
	) and escape_ok

	var original_policies: Array = editor._policies.duplicate()
	var tricky_name := "Tricky \"Q\"\tName\nLine\rEnd"
	var tricky_policy := {
		"id": 4,
		"name": tricky_name,
		"center": PackedFloat32Array([0.0, 0.0]),
		"radius_m": 64.0,
		"tax_multiplier": 1.0,
		"service_funding": 1.0,
		"service_funding_percent": 100,
		"zone_rates": {
			"residential": 100, "commercial": 100, "industrial": 100,
		},
		"construction_allowed": true,
		"blueprint_allowlist": ["base:a\tb", "base:\"q\""],
	}
	var absent_policy := {
		"id": 9,
		"name": "   ",
		"center": PackedFloat32Array([NAN, 4.0]),
		"radius_m": INF,
		"tax_multiplier": "1.2",
		"service_funding": -1.0,
		"service_funding_percent": null,
		"zone_rates": {
			"residential": 120, "commercial": NAN, "industrial": "x",
		},
		"construction_allowed": "yes",
		"blueprint_allowlist": 42,
	}
	editor._policies = [absent_policy, tricky_policy, {}, "not a policy"]
	var synthetic_rows: Array = editor.export_rows()
	var synthetic_text: String = editor.export_text()
	var tricky_row: Array = _row_by_id(synthetic_rows, "4")
	var absent_row: Array = _row_by_id(synthetic_rows, "9")
	var empty_row: Array = _row_by_id(synthetic_rows, "—")
	escape_ok = _check(
		synthetic_rows.size() == 3
			and not tricky_row.is_empty()
			and tricky_row.size() == 18
			and str(tricky_row[1]) == tricky_name
			and str(tricky_row[12]) == "base:\"q\", base:a\tb"
			and synthetic_text.contains("\"Tricky \"\"Q\"\"\tName\nLine\rEnd\"")
			and synthetic_text.contains("\"base:\"\"q\"\", base:a\tb\""),
		"escape.rows"
	) and escape_ok
	var expected_absent_reasons := " · ".join(PackedStringArray([
		"name unavailable",
		"center X unavailable",
		"radius unavailable",
		"tax multiplier unavailable",
		"service funding unavailable",
		"service funding percent unavailable",
		"commercial rate unavailable",
		"industrial rate unavailable",
		"construction permission unavailable",
		"blueprint allowlist unavailable",
		"allowlist count unavailable",
		"overlap status unavailable",
	]))
	absent_ok = _check(
		not absent_row.is_empty()
			and str(absent_row[0]) == "9"
			and str(absent_row[1]) == "—"
			and str(absent_row[2]) == "—"
			and str(absent_row[3]) == "4.0"
			and str(absent_row[4]) == "—"
			and str(absent_row[5]) == "—"
			and str(absent_row[6]) == "—"
			and str(absent_row[7]) == "—"
			and str(absent_row[8]) == "120"
			and str(absent_row[9]) == "—"
			and str(absent_row[10]) == "—"
			and str(absent_row[11]) == "—"
			and str(absent_row[12]) == "—"
			and str(absent_row[13]) == "—"
			and str(absent_row[14]) == "—"
			and str(absent_row[15]) == "Partial"
			and str(absent_row[16]) == expected_absent_reasons
			and str(absent_row[17]) == "—"
			and not empty_row.is_empty()
			and str(empty_row[0]) == "—"
			and str(empty_row[15]) == "Missing"
			and str(empty_row[16]).contains("district id unavailable"),
		"absent.en"
	) and absent_ok

	# Localized DE Missing reasons differ without raw keys.
	editor._i18n.set_locale("de")
	var de_absent_rows: Array = editor.export_rows()
	var de_absent_row: Array = _row_by_id(de_absent_rows, "9")
	var de_absent_missing := str(de_absent_row[16]) if not de_absent_row.is_empty() else ""
	absent_ok = _check(
		not de_absent_row.is_empty()
			and str(de_absent_row[1]) == "—"
			and de_absent_missing != expected_absent_reasons
			and not de_absent_missing.contains("!base.")
			and de_absent_missing.contains("Name nicht verfügbar")
			and de_absent_missing.contains("Überlappungsstatus nicht verfügbar"),
		"absent.de"
	) and absent_ok
	editor._i18n.set_locale("en")
	editor._refresh_export_labels()
	editor._policies = original_policies
	editor._refresh()
	editor._select_policy(first_id)
	editor._i18n.set_locale("en")
	editor._refresh()

	# --- copy (headless clipboard seam) ------------------------------------
	copy_ok = _check(
		editor.export_text() == text_before
			and editor.export_rows() == rows_before,
		"copy.restore_fixture"
	) and copy_ok
	var copy_requests_before: int = editor.copy_requests()
	var copy_result: Dictionary = editor.copy_policies()
	var copy_status: String = editor.status_text()
	var copy_live: String = editor.live_text()
	copy_ok = _check(
		editor.copy_requests() == copy_requests_before + 1
			and bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and str(copy_result.get("reason", "")) == "headless"
			and not bool(copy_result.get("clipboard", true))
			and not bool(copy_result.get("written", true))
			and int(copy_result.get("rows", -1)) == 2
			and str(copy_result.get("text", "")) == text_before
			and editor.last_copied_text() == text_before
			and editor.last_copy_result() == copy_result
			and editor.last_announcement_kind() == "copy"
			and not copy_status.is_empty()
			and copy_status.length() <= A11Y_STATUS_LIMIT
			and copy_status.contains("Clipboard unavailable")
			and not copy_status.contains("!base.")
			and not copy_live.is_empty()
			and copy_live.length() <= A11Y_LIVE_LIMIT
			and editor.live_region() != null
			and editor.live_region().accessibility_live == editor.A11Y_LIVE_POLITE
			and not FileAccess.file_exists(editor.export_path()),
		"copy.headless"
	) and copy_ok

	# --- export atomics, overwrite, directory/default, bounds, IO ----------
	var target := base.path_join("out").path_join("policy_export.tsv")
	var export_requests_before: int = editor.export_requests()
	var exported: Dictionary = editor.export_policies(target)
	var abs_target := ProjectSettings.globalize_path(target)
	export_ok = _check(
		editor.export_requests() == export_requests_before + 1
			and bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and str(exported.get("path", "")) == abs_target
			and int(exported.get("rows", -1)) == 2
			and int(exported.get("bytes", -1)) == text_before.to_utf8_buffer().size()
			and str(exported.get("text", "")) == text_before
			and editor.last_export_path() == abs_target
			and editor.last_exported_text() == text_before
			and editor.last_export_result() == exported
			and editor.last_announcement_kind() == "export",
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp")
			and not editor.status_text().is_empty()
			and editor.status_text().length() <= A11Y_STATUS_LIMIT
			and editor.live_text().length() <= A11Y_LIVE_LIMIT
			and not editor.status_text().contains("!base."),
		"export.atomic"
	) and export_ok
	var overwritten: Dictionary = editor.export_policies(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_target))
	var dir_result: Dictionary = editor.export_policies(dir_target)
	var slash_result: Dictionary = editor.export_policies(dir_target + "/")
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("path", "")) == ProjectSettings.globalize_path(
				dir_target.path_join("policy_editor.tsv")
			)
			and bool(slash_result.get("ok", false))
			and FileAccess.get_file_as_string(
				dir_target.path_join("policy_editor.tsv")
			) == text_before,
		"export.directory_target"
	) and export_ok
	editor.set_export_dir("")
	var default_result: Dictionary = editor.export_policies()
	export_ok = _check(
		bool(default_result.get("ok", false))
			and str(default_result.get("path", "")) == default_abs
			and FileAccess.get_file_as_string(default_abs) == text_before,
		"export.default_path"
	) and export_ok
	_remove("user://exports/policy_editor.tsv")
	editor.set_export_dir(base.path_join("default"))

	var file_before_bounds := FileAccess.get_file_as_string(target)
	editor.set_export_bounds(1, 0)
	var too_many: Dictionary = editor.export_policies(target)
	editor.set_export_bounds(0, 20)
	var too_big: Dictionary = editor.export_policies(target)
	editor.set_export_bounds(0, 0)
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and not bool(too_big.get("ok", true))
			and str(too_big.get("status", "")) == "too_large"
			and str(too_big.get("error", "")) == "too_large"
			and editor.export_limits() == {"rows": 1024, "bytes": 1048576}
			and FileAccess.get_file_as_string(target) == file_before_bounds
			and not FileAccess.file_exists(target + ".tmp")
			and editor.status_text().length() <= A11Y_STATUS_LIMIT
			and editor.live_text().length() <= A11Y_LIVE_LIMIT,
		"bounds.refusals"
	) and bounds_ok

	var blocker := base.path_join("blocker")
	var blocker_file := FileAccess.open(blocker, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.store_string("sentinel")
		blocker_file.close()
	var blocked_target := blocker.path_join("policy.tsv")
	var blocked_result: Dictionary = editor.export_policies(blocked_target)
	var tmp_target := base.path_join("tmp_blocked").path_join("policy.tsv")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(tmp_target.get_base_dir()))
	var tmp_final := FileAccess.open(tmp_target, FileAccess.WRITE)
	if tmp_final != null:
		tmp_final.store_string("keep")
		tmp_final.close()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(tmp_target + ".tmp"))
	var tmp_blocked: Dictionary = editor.export_policies(tmp_target)
	export_ok = _check(
		not bool(blocked_result.get("ok", true))
			and str(blocked_result.get("status", "")) == "failed"
			and str(blocked_result.get("error", "")) in ["mkdir_failed", "open_failed"]
			and FileAccess.get_file_as_string(blocker) == "sentinel"
			and not FileAccess.file_exists(blocked_target)
			and not bool(tmp_blocked.get("ok", true))
			and str(tmp_blocked.get("status", "")) == "failed"
			and str(tmp_blocked.get("error", "")) == "open_failed"
			and FileAccess.get_file_as_string(tmp_target) == "keep"
			and editor.status_text().contains("Export failed")
			and editor.status_text().length() <= A11Y_STATUS_LIMIT
			and editor.live_text().length() <= A11Y_LIVE_LIMIT,
		"export.io_refusals"
	) and export_ok
	_remove(tmp_target + ".tmp")

	# --- focus / Ctrl+C / click / Enter/Space/A routing ---------------------
	editor._refresh()
	editor.focus_copy()
	focus_ok = _check(
		editor.focus_copy()
			and editor.has_action_focus()
			and editor.focused_action() == "copy"
			and editor._gamepad_focus == "copy",
		"focus.copy"
	) and focus_ok
	focus_ok = _check(
		editor.focus_export()
			and editor.has_action_focus()
			and editor.focused_action() == "export"
			and editor._gamepad_focus == "export",
		"focus.export"
	) and focus_ok
	var click_copy_before: int = editor.copy_requests()
	var click_export_before: int = editor.export_requests()
	editor.copy_button().pressed.emit()
	editor.export_button().pressed.emit()
	focus_ok = _check(
		editor.copy_requests() == click_copy_before + 1
			and editor.export_requests() == click_export_before + 1,
		"focus.click"
	) and focus_ok
	editor.focus_copy()
	var ctrlc_before: int = editor.copy_requests()
	editor._unhandled_input(_key_event(KEY_C, true))
	focus_ok = _check(
		editor.copy_requests() == ctrlc_before + 1
			and editor.last_announcement_kind() == "copy"
			and editor.has_action_focus()
			and editor.focused_action() == "copy",
		"focus.ctrl_c"
	) and focus_ok
	var enter_before: int = editor.copy_requests()
	editor._unhandled_input(_key_event(KEY_ENTER))
	focus_ok = _check(
		editor.copy_requests() == enter_before + 1,
		"focus.enter_copy"
	) and focus_ok
	editor.focus_export()
	var space_before: int = editor.export_requests()
	editor._unhandled_input(_key_event(KEY_SPACE))
	focus_ok = _check(
		editor.export_requests() == space_before + 1,
		"focus.space_export"
	) and focus_ok
	editor.focus_copy()
	var a_before: int = editor.copy_requests()
	editor._unhandled_input(_key_event(KEY_A))
	focus_ok = _check(
		editor.copy_requests() == a_before + 1,
		"focus.a_copy"
	) and focus_ok

	# --- pad routing (focus ring preserved) --------------------------------
	editor.focus_copy()
	var pad: Dictionary = editor.gamepad_action("ui_right")
	pad_ok = _check(
		str(pad.get("focus", "")) == "export"
			and editor.focused_action() == "export"
			and str(pad.get("last_action", "")) == "ui_right",
		"pad.right_export"
	) and pad_ok
	pad = editor.gamepad_action("ui_left")
	pad_ok = _check(
		str(pad.get("focus", "")) == "copy"
			and editor.focused_action() == "copy",
		"pad.left_copy"
	) and pad_ok
	var pad_copy_before: int = editor.copy_requests()
	pad = editor.gamepad_action("ui_accept")
	pad_ok = _check(
		editor.copy_requests() == pad_copy_before + 1
			and str(pad.get("focus", "")) == "copy",
		"pad.accept_copy"
	) and pad_ok
	editor.focus_export()
	var pad_export_before: int = editor.export_requests()
	editor.gamepad_action("ui_accept")
	pad_ok = _check(
		editor.export_requests() == pad_export_before + 1,
		"pad.accept_export"
	) and pad_ok
	pad = editor.gamepad_action("ui_cancel")
	pad_ok = _check(
		str(pad.get("focus", "")) == "list"
			and not bool(pad.get("active", true))
			and not editor.has_action_focus(),
		"pad.cancel"
	) and pad_ok
	editor._gamepad_focus = "list"
	editor._gamepad_active = false
	pad = editor.gamepad_action("ui_left")
	pad_ok = _check(
		str(pad.get("focus", "")) == "preset_balanced",
		"pad.ring_preserved_left"
	) and pad_ok
	pad = editor.gamepad_action("ui_right")
	pad_ok = _check(
		str(pad.get("focus", "")) == "list",
		"pad.ring_preserved_right"
	) and pad_ok
	editor._gamepad_focus = "list"
	editor._gamepad_active = false

	# --- i18n EN/DE + pseudo bounds ----------------------------------------
	var en_copy_label: String = editor.copy_button().text
	var en_export_label: String = editor.export_button().text
	var en_columns: Array = editor.export_columns()
	editor.copy_policies()
	var en_copied_status: String = editor.status_text()
	editor._i18n.set_locale("de")
	editor._refresh_export_labels()
	editor._refresh()
	var de_columns: Array = editor.export_columns()
	var de_rows: Array = editor.export_rows()
	var de_first: Array = _row_by_id(de_rows, "1")
	i18n_ok = _check(
		editor.copy_button().text == "Kopieren"
			and editor.export_button().text == "TSV exportieren"
			and editor.copy_button().text != en_copy_label
			and editor.export_button().text != en_export_label
			and de_columns[0] == "Bezirks-ID"
			and de_columns != en_columns
			and not de_first.is_empty()
			and str(de_first[5]) == "1,25"
			and str(de_first[2]) == "0,0"
			and str(de_first[12]) == "base:house, base:workshop"
			and editor.export_text().contains("Bezirksrichtlinien")
			and editor.export_text().contains("2.026"),
		"i18n.de_labels_columns"
	) and i18n_ok
	editor.copy_policies()
	i18n_ok = _check(
		editor.status_text() != en_copied_status
			and not editor.status_text().contains("!base.")
			and editor.status_text().length() <= A11Y_STATUS_LIMIT
			and editor.live_text().length() <= A11Y_LIVE_LIMIT
			and not editor.live_text().contains("!base."),
		"i18n.de_status"
	) and i18n_ok
	editor._i18n.set_locale("en")
	editor._refresh_export_labels()
	editor._refresh()
	i18n_ok = _check(
		editor.copy_button().text == en_copy_label
			and editor.export_button().text == en_export_label
			and editor.export_columns() == en_columns,
		"i18n.en_restore"
	) and i18n_ok

	var pseudo_table := {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.policy_editor."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	editor._i18n.set_override_table(pseudo_table)
	editor._refresh_export_labels()
	editor._refresh()
	var pseudo_rows: Array = editor.export_rows()
	var pseudo_snapshot: Dictionary = editor.accessibility_snapshot()
	var pseudo_copy_result: Dictionary = editor.copy_policies()
	var pseudo_status: String = editor.status_text()
	var pseudo_live: String = editor.live_text()
	var pseudo_export: Dictionary = editor.export_policies(base.path_join("pseudo.tsv"))
	var pseudo_text: String = str(pseudo_export.get("text", ""))
	i18n_ok = _check(
		editor.copy_button().text.contains("«")
			and editor.export_button().text.contains("«")
			and not editor.copy_button().text.contains("!base.")
			and not editor.export_button().text.contains("!base.")
			and bool(pseudo_copy_result.get("ok", false))
			and pseudo_status.length() <= A11Y_STATUS_LIMIT
			and not pseudo_status.contains("!base.")
			and pseudo_live.length() <= A11Y_LIVE_LIMIT
			and not pseudo_live.contains("!base.")
			and not pseudo_text.is_empty()
			and pseudo_text.contains("«")
			and not pseudo_text.contains("!base.")
			and pseudo_rows.size() == 2,
		"i18n.pseudo_labels_text"
	) and i18n_ok
	i18n_ok = _check(
		(pseudo_snapshot.get("counts", {}) as Dictionary).get("unlabelled", []).is_empty()
			and not pseudo_snapshot.get("entries", {}).get("copy", {}).get("name", "").is_empty()
			and _pseudo_length(str(pseudo_snapshot.get("entries", {}).get("copy", {}).get("name", ""))) <= A11Y_NAME_LIMIT
			and _pseudo_length(str(pseudo_snapshot.get("entries", {}).get("export", {}).get("name", ""))) <= A11Y_NAME_LIMIT
			and _pseudo_length(str(pseudo_snapshot.get("entries", {}).get("copy", {}).get("description", ""))) <= A11Y_DESC_LIMIT
			and _pseudo_length(str(pseudo_snapshot.get("entries", {}).get("export", {}).get("description", ""))) <= A11Y_DESC_LIMIT
			and _pseudo_length(str(_pseudo_text(en_copy_label))) <= A11Y_NAME_LIMIT,
		"i18n.pseudo_a11y_bounds"
	) and i18n_ok
	editor._i18n.set_override_table({})
	editor._i18n.set_locale("en")
	editor._refresh_export_labels()
	editor._refresh()

	# --- readonly verification before close/hide/unavailable refusals ------
	editor._select_policy(first_id)
	editor._i18n.set_locale("en")
	editor._refresh()
	var state_after := JSON.stringify(editor._core.district_policies_state(editor._seed))
	var checksum_after: String = editor._checksum
	readonly_ok = _check(
		state_after == state_before
			and checksum_after == checksum_before
			and editor._selected_id == selected_before
			and JSON.stringify(editor._form_snapshot()) == form_before,
		"readonly.registry_form"
	) and readonly_ok
	readonly_ok = _check(
		FileAccess.file_exists(preset_path) == preset_existed
			and editor._core.district_policies_state(editor._seed).get("policies", []).size() == 2,
		"readonly.no_side_effects"
	) and readonly_ok

	# --- closed / hidden / unavailable refusals ----------------------------
	var refuse_target := base.path_join("refuse").path_join("policy.tsv")
	var closed_copy: Dictionary = {}
	editor._refresh()
	if editor.close():
		closed_copy = editor.copy_policies()
	var closed_copy_status: String = editor.status_text()
	var closed_export: Dictionary = editor.export_policies(refuse_target)
	var closed_export_status: String = editor.status_text()
	editor.open()
	editor._refresh()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and closed_copy_status == "Policy editor closed; nothing to copy."
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and closed_export_status == "Policy editor closed; nothing to export."
			and editor.copy_button().disabled == false
			and not FileAccess.file_exists(refuse_target),
		"empty.closed_refusals"
	) and empty_ok

	editor.visible = false
	var hidden_copy: Dictionary = editor.copy_policies()
	var hidden_copy_status: String = editor.status_text()
	var hidden_export: Dictionary = editor.export_policies(refuse_target)
	var hidden_export_status: String = editor.status_text()
	editor.visible = true
	empty_ok = _check(
		not bool(hidden_copy.get("ok", true))
			and str(hidden_copy.get("status", "")) == "hidden"
			and str(hidden_copy.get("reason", "")) == "hidden"
			and hidden_copy_status == "Policy editor hidden; nothing to copy."
			and not bool(hidden_export.get("ok", true))
			and str(hidden_export.get("status", "")) == "hidden"
			and str(hidden_export.get("error", "")) == "hidden"
			and hidden_export_status == "Policy editor hidden; nothing to export."
			and not FileAccess.file_exists(refuse_target),
		"empty.hidden_refusals"
	) and empty_ok

	editor.set_available(false)
	var unavailable_copy: Dictionary = editor.copy_policies()
	var unavailable_copy_status: String = editor.status_text()
	var unavailable_export: Dictionary = editor.export_policies(refuse_target)
	var unavailable_export_status: String = editor.status_text()
	editor.set_available(true)
	empty_ok = _check(
		not bool(unavailable_copy.get("ok", true))
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "unavailable"
			and unavailable_copy_status == "Policy registry unavailable; nothing to copy."
			and not bool(unavailable_export.get("ok", true))
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and unavailable_export_status == "Policy registry unavailable; nothing to export."
			and not FileAccess.file_exists(refuse_target)
			and editor.status_text().length() <= A11Y_STATUS_LIMIT
			and editor.live_text().length() <= A11Y_LIVE_LIMIT,
		"empty.unavailable_refusals"
	) and empty_ok
	readonly_ok = _check(
		JSON.stringify(editor._core.district_policies_state(editor._seed)) == state_before
			and editor._checksum == checksum_before,
		"readonly.after_refusals"
	) and readonly_ok

	editor.queue_free()
	await get_tree().process_frame
	_remove_tree(base)
	_remove("user://exports/policy_editor.tsv")

	var all_flags := _check(
		copy_ok and export_ok and full_ok and escape_ok and absent_ok
			and empty_ok and bounds_ok and focus_ok and pad_ok and i18n_ok
			and readonly_ok,
		"flags"
	)
	if all_flags and _failures.is_empty():
		print(
			"POLICY_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		print("POLICY_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	_report()


func _report() -> void:
	push_error("Policy export smoke failed: " + ", ".join(_failures))
	print("POLICY_EXPORT status=error checks=%d failures=%s" % [
		_checks, ", ".join(_failures),
	])
	get_tree().quit(1)
