extends Control

## Headless contract for the in-game district policy rate editor Copy / Export
## TSV (docs/57 §5.3).
##
## Covers every modeled row in fixed ROW_KEYS order independent of focus,
## scroll, or selection; localized summary/header/columns; exact EN/DE TSV;
## escaping; absent/wrong-type/non-finite fields with `—` + localized Missing
## reasons; closed/hidden/unavailable/bounds/IO refusals; atomic export,
## overwrite, directory and default targets, write-failure cleanup, and the
## 1,024-row / 1 MiB caps; focusable Copy/Export actions with Enter/Space,
## Left/Right pair switching, Ctrl+C, pad routing, and click; EN/DE/pseudo
## bounded a11y; and unchanged modeled state.

const WorldI18n = preload("res://world_i18n.gd")
const DistrictPolicyPanel = preload("res://district_policy_panel.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

const COL_POLICY_ID := 0
const COL_POLICY_NAME := 1
const COL_ROW := 2
const COL_COMMITTED := 3
const COL_PENDING := 4
const COL_STATE := 5
const COL_PROJECTION := 6
const COL_PRESENT := 7
const COL_MISSING := 8
const COL_COUNT := 9

const EN_COLUMNS := [
	"Policy ID", "Policy name", "Row", "Committed %", "Pending %",
	"State", "Projection", "Present", "Missing",
]
const EN_SUMMARY := (
	"# District policy rates — Riverside Policy · id 7 · 0 pending · 4 rows"
)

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


## Deterministic host preview standing in for the read-only bridge
## projections the world scene injects.
func _preview(_pending_values: Dictionary) -> Dictionary:
	return {
		"zone": {"ok": true, "monthly_income": 1234.0},
		"funding": {
			"ok": true, "projected_upkeep_per_day": 10.0, "delta_per_day": 1.0,
		},
		"month_days": 30.0,
		"service_base_per_day": 9.0,
	}


func _model() -> Dictionary:
	return {
		"ok": true,
		"policy_id": 7,
		"policy_name": "Riverside Policy",
		"committed": {
			"residential": 100, "commercial": 120,
			"industrial": 90, "funding": 105,
		},
		"preview": Callable(self, "_preview"),
		"projection_residents": 1000,
		"projection_jobs": 500,
	}


func _inject_clipboard(text: String) -> Dictionary:
	_injected_calls += 1
	_injected_text = text
	if _injected_refuse:
		return {"clipboard": false, "written": false, "reason": "no_clipboard"}
	return {"clipboard": true, "written": true, "reason": ""}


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


## Modeled state only: copy/export may write their own status and counters.
func _model_state(panel) -> String:
	return "%d|%s|%s|%s|%s|%d" % [
		panel._policy_id,
		panel._policy_name,
		str(panel._committed),
		str(panel._pending),
		str(panel._projection),
		panel.confirm_requests(),
	]


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var escape_ok := true
	var absent_ok := true
	var refuse_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var base := OS.get_user_data_dir().path_join("district_policy_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var panel = DistrictPolicyPanel.new()
	panel.name = "DistrictPolicyExportPanel"
	add_child(panel)
	await get_tree().process_frame
	panel.configure(WorldI18n.new("en"))
	var default_dir := base.path_join("default")
	panel.set_export_dir(default_dir)
	var default_abs := ProjectSettings.globalize_path(
		default_dir.path_join("district_policy_panel.tsv"))

	# --- defaults, full model, pending state --------------------------------
	full_ok = _check(panel.open_panel(_model()), "open.panel") and full_ok
	await get_tree().process_frame
	full_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and panel.copy_button().has_theme_stylebox_override("focus")
			and panel.export_button().has_theme_stylebox_override("focus")
			and panel.actions_visible()
			and not panel.copy_button().disabled
			and not panel.export_button().disabled
			and panel.export_filename() == "district_policy_panel.tsv"
			and panel.export_path() == default_dir.path_join("district_policy_panel.tsv")
			and panel.export_limits() == {"rows": 1024, "bytes": 1048576}
			and panel.export_columns() == EN_COLUMNS
			and panel.export_columns().size() == COL_COUNT,
		"ui.defaults"
	) and full_ok
	var rows: Array = panel.export_rows()
	var text_en: String = panel.export_text()
	full_ok = _check(rows.size() == 4, "full.row_count") and full_ok
	if rows.size() == 4:
		full_ok = _check(
			str(rows[0][COL_POLICY_ID]) == "7"
				and str(rows[0][COL_POLICY_NAME]) == "Riverside Policy"
				and str(rows[0][COL_ROW]) == "Residential rate"
				and str(rows[0][COL_COMMITTED]) == "100"
				and str(rows[0][COL_PENDING]) == "100"
				and str(rows[0][COL_STATE]) == "Unchanged"
				and str(rows[0][COL_PROJECTION]).contains("1,234")
				and str(rows[0][COL_PRESENT]) == "Complete"
				and str(rows[0][COL_MISSING]).is_empty()
				and str(rows[1][COL_ROW]) == "Commercial rate"
				and str(rows[1][COL_COMMITTED]) == "120"
				and str(rows[2][COL_ROW]) == "Industrial rate"
				and str(rows[2][COL_COMMITTED]) == "90"
				and str(rows[3][COL_ROW]) == "Service funding"
				and str(rows[3][COL_COMMITTED]) == "105"
				and str(rows[3][COL_PROJECTION]).contains("300")
				and str(rows[3][COL_PROJECTION]).contains("270"),
			"full.rows"
		) and full_ok
	full_ok = _check(
		text_en.begins_with(EN_SUMMARY + "\n")
			and text_en.contains("\n" + "\t".join(EN_COLUMNS) + "\n")
			and text_en.ends_with("\n") and not text_en.ends_with("\n\n")
			and not text_en.contains("\r")
			and text_en.count("\n") == 6,
		"full.tsv_shape"
	) and full_ok
	panel._step_row("residential", 5)
	full_ok = _check(
		panel.pending_value("residential") == 105
			and str(panel.export_rows()[0][COL_PENDING]) == "105"
			and str(panel.export_rows()[0][COL_STATE]) == "Pending"
			and panel.export_text() != text_en,
		"full.pending_state"
	) and full_ok
	# Focus, scroll, and payload dictionary order never change the model.
	panel.focus_export()
	var text_focused: String = panel.export_text()
	panel.focus_row("commercial")
	full_ok = _check(panel.export_text() == text_focused,
		"full.focus_independent") and full_ok
	var reordered := {}
	for key in ["funding", "industrial", "commercial", "residential"]:
		reordered[key] = panel._committed.get(key, 100)
	panel._committed = reordered
	full_ok = _check(panel.export_text() == text_focused,
		"full.payload_order_independent") and full_ok
	panel._committed = {
		"residential": 100, "commercial": 120, "industrial": 90, "funding": 105,
	}
	panel._pending = panel._clamped_pending_from(panel._committed)
	panel._refresh_projection()
	panel._refresh_controls(false)
	text_en = panel.export_text()
	var state_before := _model_state(panel)

	# --- copy (headless clipboard seam) ------------------------------------
	var copy_req: int = panel.copy_requests()
	var copied: Dictionary = panel.copy_policy_rates()
	copy_ok = _check(panel.copy_requests() == copy_req + 1,
		"copy.requests") and copy_ok
	copy_ok = _check(
		bool(copied.get("ok", false))
			and int(copied.get("rows", -1)) == 4
			and str(copied.get("text", "")) == text_en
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
		panel.status_text()
			== "Clipboard unavailable; 4 district policy rows recorded."
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT,
		"copy.status"
	) and copy_ok
	copy_ok = _check(_model_state(panel) == state_before,
		"copy.state_unchanged") and copy_ok
	_injected_calls = 0
	_injected_text = ""
	_injected_refuse = false
	panel.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var injected: Dictionary = panel.copy_policy_rates()
	copy_ok = _check(
		_injected_calls == 1 and _injected_text == text_en
			and bool(injected.get("ok", false))
			and str(injected.get("status", "")) == "copied"
			and bool(injected.get("clipboard", false))
			and bool(injected.get("written", false))
			and str(injected.get("reason", "x")).is_empty()
			and panel.status_text() == "Copied 4 district policy rows.",
		"copy.injectable_seam"
	) and copy_ok
	_injected_refuse = true
	var refused: Dictionary = panel.copy_policy_rates()
	copy_ok = _check(
		str(refused.get("status", "")) == "unavailable"
			and str(refused.get("reason", "")) == "no_clipboard"
			and _injected_calls == 2,
		"copy.injectable_refusal"
	) and copy_ok
	panel.set_clipboard_writer(Callable())

	# --- export atomics, overwrite, directory/default, IO -------------------
	var target := base.path_join("out").path_join("district_policy_panel.tsv")
	var abs_target := ProjectSettings.globalize_path(target)
	var export_req: int = panel.export_requests()
	var exported: Dictionary = panel.export_policy_rates(target)
	export_ok = _check(panel.export_requests() == export_req + 1,
		"export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 4
			and int(exported.get("bytes", -1)) == text_en.to_utf8_buffer().size()
			and str(exported.get("path", "")) == abs_target
			and str(exported.get("text", "")) == text_en
			and panel.last_exported_text() == text_en
			and panel.last_export_path() == abs_target,
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_en
			and not FileAccess.file_exists(target + ".tmp")
			and panel.status_text()
				== "Exported 4 district policy rows to district_policy_panel.tsv."
			and panel.status_text().length() <= A11Y_STATUS_LIMIT,
		"export.file_status"
	) and export_ok
	_write_text(target, "OLD CONTENT\n")
	var overwritten: Dictionary = panel.export_policy_rates(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_en
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_policy_rates(dir_target)
	var slash_result: Dictionary = panel.export_policy_rates(dir_target + "/")
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("district_policy_panel.tsv")
			and bool(slash_result.get("ok", false))
			and FileAccess.get_file_as_string(
				dir_target.path_join("district_policy_panel.tsv")) == text_en,
		"export.dir_target"
	) and export_ok
	var default_result: Dictionary = panel.export_policy_rates()
	export_ok = _check(
		bool(default_result.get("ok", false))
			and FileAccess.file_exists(default_abs)
			and FileAccess.get_file_as_string(default_abs) == text_en,
		"export.default_path"
	) and export_ok
	var blocker := base.path_join("blocker")
	_write_text(blocker, "x")
	var fail_target := blocker.path_join("district_policy_panel.tsv")
	var failed: Dictionary = panel.export_policy_rates(fail_target)
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and not FileAccess.file_exists(fail_target)
			and not FileAccess.file_exists(fail_target + ".tmp"),
		"export.failure_cleanup"
	) and export_ok

	# --- escaping ----------------------------------------------------------
	escape_ok = _check(
		panel.tsv_escape("plain") == "plain"
			and panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("a\rb") == "\"a\rb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\"",
		"escape.helper"
	) and escape_ok
	escape_ok = _check(
		panel.format_tsv(["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z"]])
			== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.table"
	) and escape_ok
	var escape_name := "Tricky \"Q\"\tName\nLine\rEnd"
	panel._policy_name = escape_name
	var escape_text: String = panel.export_text()
	var escaped_name: String = panel.tsv_escape(escape_name)
	escape_ok = _check(
		escaped_name.contains("\"\"") and escaped_name.contains("\t")
			and escape_text.contains("\t%s\t" % escaped_name)
			and not escape_text.contains("!base.ui."),
		"escape.roundtrip"
	) and escape_ok
	var escape_path := base.path_join("escape.tsv")
	var escape_export: Dictionary = panel.export_policy_rates(escape_path)
	escape_ok = _check(
		bool(escape_export.get("ok", false))
			and FileAccess.get_file_as_string(escape_path) == escape_text,
		"escape.export_file"
	) and escape_ok
	panel._policy_name = "Riverside Policy"

	# --- absent / wrong-type / non-finite fields ---------------------------
	panel._policy_id = 0
	panel._policy_name = ""
	panel._committed = {
		"residential": "bad", "commercial": NAN, "industrial": null, "funding": true,
	}
	panel._pending = {
		"residential": 105, "commercial": 100, "industrial": INF, "funding": 100,
	}
	panel._projection = {}
	var absent_rows: Array = panel.export_rows()
	absent_ok = _check(absent_rows.size() == 4, "absent.row_count") and absent_ok
	if absent_rows.size() == 4:
		var first: Array = absent_rows[0]
		absent_ok = _check(
			str(first[COL_POLICY_ID]) == "—"
				and str(first[COL_POLICY_NAME]) == "—"
				and str(first[COL_COMMITTED]) == "—"
				and str(first[COL_PENDING]) == "105"
				and str(first[COL_STATE]) == "—"
				and str(first[COL_PROJECTION]) == "—"
				and str(first[COL_PRESENT]) == "Partial"
				and str(first[COL_MISSING]).contains("policy ID unavailable")
				and str(first[COL_MISSING]).contains("policy name unavailable")
				and str(first[COL_MISSING]).contains("committed value unavailable")
				and str(first[COL_MISSING]).contains("projection unavailable"),
			"absent.reasons"
		) and absent_ok
		absent_ok = _check(
			str(absent_rows[2][COL_PENDING]) == "—"
				and str(absent_rows[2][COL_MISSING]).contains(
					"pending value unavailable"),
			"absent.pending_nonfinite"
		) and absent_ok
	panel._i18n.set_locale("de")
	var de_absent: Array = panel.export_rows()
	absent_ok = _check(
		not de_absent.is_empty()
			and str(de_absent[0][COL_MISSING]) != str(absent_rows[0][COL_MISSING])
			and str(de_absent[0][COL_MISSING]).contains(
				"Richtlinien-ID nicht verfügbar")
			and not str(de_absent[0][COL_MISSING]).contains("!base."),
		"absent.de"
	) and absent_ok
	panel._i18n.set_locale("en")
	panel._committed = {
		"residential": 100, "commercial": 120, "industrial": 90, "funding": 105,
	}
	panel.close()

	# --- closed / hidden / unavailable refusals ----------------------------
	var closed_path := base.path_join("closed.tsv")
	var closed_copy: Dictionary = panel.copy_policy_rates()
	var closed_export: Dictionary = panel.export_policy_rates(closed_path)
	refuse_ok = _check(
		str(closed_copy.get("status", "")) == "closed"
			and str(closed_export.get("status", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text()
				== "District policy editor closed; nothing to export."
			and not FileAccess.file_exists(closed_path),
		"refuse.closed"
	) and refuse_ok
	panel.open_panel(_model())
	await get_tree().process_frame
	panel.visible = false
	var hidden_path := base.path_join("hidden.tsv")
	var hidden_copy: Dictionary = panel.copy_policy_rates()
	var hidden_export: Dictionary = panel.export_policy_rates(hidden_path)
	refuse_ok = _check(
		str(hidden_copy.get("status", "")) == "hidden"
			and str(hidden_export.get("status", "")) == "hidden"
			and not FileAccess.file_exists(hidden_path),
		"refuse.hidden"
	) and refuse_ok
	panel.visible = true
	panel.close()
	panel.open_panel({"ok": false})
	await get_tree().process_frame
	var unavailable_path := base.path_join("unavailable.tsv")
	var unavailable_copy: Dictionary = panel.copy_policy_rates()
	var unavailable_export: Dictionary = panel.export_policy_rates(unavailable_path)
	refuse_ok = _check(
		str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and not FileAccess.file_exists(unavailable_path),
		"refuse.unavailable"
	) and refuse_ok
	panel.close()
	panel.open_panel(_model())
	await get_tree().process_frame

	# --- bounds -----------------------------------------------------------
	panel.set_export_bounds(1, 0)
	var row_bounded: Dictionary = panel.export_policy_rates(target)
	bounds_ok = _check(
		str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and not bool(row_bounded.get("written", true))
			and panel.status_text() == "Policy rates too large to export."
			and FileAccess.get_file_as_string(target) == text_en,
		"bounds.rows_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_policy_rates(target)
	bounds_ok = _check(
		str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(target) == text_en,
		"bounds.bytes_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits() == {"rows": 1024, "bytes": 1048576}
			and panel.export_within_bounds(),
		"bounds.restore"
	) and bounds_ok
	panel._policy_name = "x".repeat(1100000)
	var huge_path := base.path_join("huge.tsv")
	var huge_export: Dictionary = panel.export_policy_rates(huge_path)
	bounds_ok = _check(
		str(huge_export.get("status", "")) == "too_large"
			and not FileAccess.file_exists(huge_path),
		"bounds.default_1mib"
	) and bounds_ok
	panel._policy_name = "Riverside Policy"
	panel._refresh_controls(false)

	# --- focus / keyboard / pad / click ------------------------------------
	focus_ok = _check(
		panel.focus_copy() and panel.focused_id() == "copy"
			and panel.focused_action() == "copy"
			and panel.has_action_focus(),
		"focus.copy"
	) and focus_ok
	focus_ok = _check(
		panel.focus_export() and panel.focused_id() == "export"
			and panel.focused_action() == "export",
		"focus.export"
	) and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.focused_id() == "copy"
			and panel.handle_pad("ui_right") and panel.focused_id() == "export",
		"pad.action_pair"
	) and pad_ok
	focus_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.focused_id() == "copy"
			and panel.handle_key(KEY_RIGHT) and panel.focused_id() == "export",
		"focus.arrows_pair"
	) and focus_ok
	panel.focus_copy()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"focus.enter_copy"
	) and focus_ok
	panel.focus_export()
	export_req = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.export_requests() == export_req + 1,
		"focus.space_export"
	) and focus_ok
	panel.focus_copy()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true) and panel.copy_requests() == copy_req + 1,
		"focus.ctrl_c"
	) and focus_ok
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
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(panel.copy_requests() == copy_req + 1,
		"focus.click_copy") and focus_ok
	focus_ok = _check(
		not panel.copy_button().focus_neighbor_left.is_empty()
			and not panel.copy_button().focus_neighbor_right.is_empty()
			and not panel.copy_button().focus_neighbor_top.is_empty()
			and not panel.copy_button().focus_neighbor_bottom.is_empty()
			and not panel.export_button().focus_neighbor_left.is_empty()
			and not panel.export_button().focus_neighbor_right.is_empty(),
		"focus.neighbors"
	) and focus_ok

	# --- EN/DE labels, columns, status, a11y -------------------------------
	var en_copy_label: String = panel.copy_button().text
	var en_export_label: String = panel.export_button().text
	panel._i18n.set_locale("de")
	panel._refresh_controls(false)
	var de_text: String = panel.export_text()
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.copy_button().text != en_copy_label
			and panel.export_button().text != en_export_label
			and panel.export_columns()[COL_ROW] == "Zeile"
			and panel.export_columns()[COL_MISSING] == "Fehlend"
			and de_text != text_en
			and de_text.contains("Bezirks-Richtliniensätze")
			and not de_text.contains("!base.ui."),
		"i18n.de_labels_columns"
	) and i18n_ok
	panel.copy_policy_rates()
	var de_copy_status: String = panel.status_text()
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status
				!= "Clipboard unavailable; 4 district policy rows recorded."
			and de_copy_status.length() <= A11Y_STATUS_LIMIT
			and not de_copy_status.contains("!base.ui."),
		"i18n.de_status"
	) and i18n_ok
	panel._i18n.set_locale("en")
	panel._refresh_controls(false)

	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	var en_rows_table: Dictionary = WorldI18n.TABLES.get("en", {})
	var key_count := 0
	for key in en_rows_table.keys():
		var key_text := str(key)
		if not key_text.begins_with("base.ui.district_policy."):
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
	i18n_ok = _check(key_count >= 85, "i18n.key_count") and i18n_ok

	var pseudo_table := {}
	for key in en_rows_table.keys():
		if str(key).begins_with("base.ui.district_policy."):
			pseudo_table[key] = _pseudo_text(str(en_rows_table[key]))
	panel._i18n.set_override_table(pseudo_table)
	panel._refresh_controls(false)
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_policy_rates()
	var pseudo_status: String = panel.status_text()
	panel.export_policy_rates(target)
	var pseudo_text: String = panel.export_text()
	i18n_ok = _check(
		panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and not panel.copy_button().text.contains("!base.ui.")
			and not panel.export_button().text.contains("!base.ui.")
			and pseudo_status.length() <= A11Y_STATUS_LIMIT
			and not pseudo_status.contains("!base.ui.")
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and not pseudo_text.contains("!base.ui."),
		"i18n.pseudo_text"
	) and i18n_ok
	var pseudo_entries: Dictionary = pseudo_snapshot.get("entries", {})
	i18n_ok = _check(
		str(pseudo_entries.get("copy", {}).get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_entries.get("export", {}).get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_entries.get("copy", {}).get("description", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_entries.get("export", {}).get("description", "")).length() <= A11Y_DESC_LIMIT,
		"i18n.pseudo_a11y"
	) and i18n_ok
	panel._i18n.set_override_table({})
	panel._i18n.set_locale("en")
	panel._refresh_controls(false)
	i18n_ok = _check(
		panel.copy_button().text == en_copy_label
			and panel.export_button().text == en_export_label
			and panel.export_columns() == EN_COLUMNS,
		"i18n.en_restore"
	) and i18n_ok

	# --- readonly and deterministic repeat --------------------------------
	readonly_ok = _check(_model_state(panel) == state_before,
		"readonly.model_state") and readonly_ok
	var text_before_repeat: String = panel.export_text()
	for _index in 4:
		panel.copy_policy_rates()
		panel.export_policy_rates(target)
	readonly_ok = _check(
		panel.export_text() == text_before_repeat
			and FileAccess.get_file_as_string(target) == text_before_repeat
			and _model_state(panel) == state_before,
		"readonly.deterministic"
	) and readonly_ok

	panel.queue_free()
	await get_tree().process_frame
	_remove_tree(base)
	_report({
		"copy": copy_ok, "export": export_ok, "full": full_ok,
		"escape": escape_ok, "absent": absent_ok, "refuse": refuse_ok,
		"bounds": bounds_ok, "focus": focus_ok, "pad": pad_ok,
		"i18n": i18n_ok, "readonly": readonly_ok,
	})


func _report(flags: Dictionary) -> void:
	var all_ok := true
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if _failures.is_empty() and all_ok:
		print(
			"DISTRICT_POLICY_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 refuse=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		print("DISTRICT_POLICY_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	if _failures.is_empty():
		_failures.append("flag_false")
	for failure in _failures:
		printerr("DISTRICT_POLICY_EXPORT_FAIL %s" % failure)
	print("DISTRICT_POLICY_EXPORT status=failed checks=%d" % _checks)
	get_tree().quit(1)
