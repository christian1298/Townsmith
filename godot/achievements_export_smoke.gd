extends Node

## Headless contract for the Ctrl+A achievements Copy / Export TSV actions
## (docs/57, docs/100 B-58, docs/101, docs/102).
##
## Prints:
##   ACHIEVEMENTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 filter=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const AchievementsPanel = preload("res://achievements_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")

const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const EXPORT_DIR := "user://achievements_export_smoke_exports"
const FAILURE_DIR := "user://achievements_export_smoke_fail"
const A11Y_LIMIT := 120
const DESC_LIMIT := 240
const STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const SYNTHETIC_KEYS := {
	"base.ui.achievements.test.alpha": "Alpha",
	"base.ui.achievements.test.beta": "Beta",
	"base.ui.achievements.test.escape": "A\tB \"q\"\nC",
}
const TSV_COLUMNS := [
	"ID", "Name", "Description", "Category", "Status", "Earned", "Claimed",
	"Progress", "Target", "Progress %", "Reward", "Missing",
]
const DE_TSV_COLUMNS := [
	"ID", "Name", "Beschreibung", "Kategorie", "Status", "Erreicht",
	"Abgeholt", "Fortschritt", "Ziel", "Fortschritt %", "Belohnung",
	"Fehlend",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var filter_ok := true
	var sort_ok := true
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

	var en_i18n = WorldI18n.new("en")
	en_i18n.set_override_table(SYNTHETIC_KEYS.duplicate())
	var panel = AchievementsPanel.new()
	panel.name = "AchievementsExportPanel"
	add_child(panel)
	await get_tree().process_frame
	panel.configure(en_i18n)
	panel.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(panel.export_path())

	# --- UI defaults before any populated state ------------------------------
	focus_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and not panel.copy_button().visible
			and panel.copy_button().disabled,
		"ui.copy_hidden_empty"
	) and focus_ok
	focus_ok = _check(
		panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.export_button().visible
			and panel.export_button().disabled,
		"ui.export_hidden_empty"
	) and focus_ok
	export_ok = _check(
		panel.export_filename() == "achievements.tsv"
			and panel.export_path() == EXPORT_DIR.path_join("achievements.tsv")
			and export_abs.is_absolute_path(),
		"path.isolated"
	) and export_ok
	export_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.defaults"
	) and export_ok

	# --- closed/unavailable refusals before any model ------------------------
	var bare = AchievementsPanel.new()
	add_child(bare)
	await get_tree().process_frame
	bare.configure(en_i18n)
	bare.set_export_dir(EXPORT_DIR)
	var bare_copy: Dictionary = bare.copy_achievements()
	empty_ok = _check(
		not bool(bare_copy.get("ok", true))
			and str(bare_copy.get("status", "")) == "unavailable"
			and str(bare_copy.get("reason", "")) == "closed"
			and int(bare_copy.get("rows", -1)) == 0
			and str(bare_copy.get("text", "x")).is_empty()
			and bare.status_text() == "Achievements closed; nothing to copy.",
		"empty.closed_copy"
	) and empty_ok
	var bare_export: Dictionary = bare.export_achievements()
	empty_ok = _check(
		not bool(bare_export.get("ok", true))
			and str(bare_export.get("status", "")) == "unavailable"
			and str(bare_export.get("error", "")) == "closed"
			and not bool(bare_export.get("written", true))
			and str(bare_export.get("path", "x")).is_empty()
			and bare.status_text() == "Achievements closed; nothing to export."
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(EXPORT_DIR)
			),
		"empty.closed_export"
	) and empty_ok
	bare.free()

	# --- synthetic model: full order, exact EN TSV, absent fields ------------
	var state := _synthetic_state()
	panel.open(state)
	await get_tree().process_frame
	focus_ok = _check(
		panel.copy_button().visible and not panel.copy_button().disabled
			and panel.export_button().visible and not panel.export_button().disabled,
		"ui.actions_visible_populated"
	) and focus_ok
	focus_ok = _check(panel.focus_ring_style_ok(), "ui.focus_ring_style") and focus_ok

	var rows: Array = panel.export_rows()
	full_ok = _check(rows.size() == 4, "full.rows_4") and full_ok
	var ids: Array = []
	for row in rows:
		ids.append(str((row as Array)[0]))
	full_ok = _check(
		ids == ["first_road", "first_home", "missing_fields", "zeta_escape"],
		"full.model_order"
	) and full_ok
	var first_road: Array = rows[0]
	full_ok = _check(
		str(first_road[0]) == "first_road"
			and str(first_road[1]) == "First road"
			and str(first_road[2]) == "Build a road"
			and str(first_road[3]) == "Infrastructure"
			and str(first_road[4]) == "Earned"
			and str(first_road[5]) == "Yes"
			and str(first_road[6]) == "No"
			and str(first_road[7]) == "1"
			and str(first_road[8]) == "1"
			and str(first_road[9]) == "100%"
			and str(first_road[10]) == "100 coins"
			and str(first_road[11]) == "",
		"full.first_road_cells"
	) and full_ok

	var escaped_name := "\"" + "A\tB \"\"q\"\"\nC" + "\""
	var escaped_desc := "\"" + "Line1\tTab \"\"quote\"\"\nLF" + "\""
	var en_lines := [
		"# Achievements — 4 achievements · 2 earned · 1 claimed",
		"# Statuses: 1 claimed · 1 earned · 1 locked · 1 unavailable",
		"\t".join(TSV_COLUMNS),
		"first_road\tFirst road\tBuild a road\tInfrastructure\tEarned\tYes\tNo\t1\t1\t100%\t100 coins\t",
		"first_home\tAlpha\t—\t—\tClaimed\tYes\tYes\t2\t2\t100%\t—\tdescription unavailable · category unavailable · reward unavailable",
		"missing_fields\tBeta\t—\t—\t—\t—\t—\t—\t4\t—\t—\tdescription unavailable · category unavailable · status unavailable · earned state unavailable · claimed state unavailable · progress unavailable · progress percent unavailable · reward unavailable",
		"zeta_escape\t" + escaped_name + "\t" + escaped_desc + "\tTest\tLocked\tNo\tNo\t3\t0\t—\t250\tprogress percent unavailable",
	]
	var en_text := "\n".join(en_lines) + "\n"
	var text: String = panel.export_text()
	full_ok = _check(text == en_text, "full.exact_en_tsv") and full_ok
	full_ok = _check(
		text.ends_with("\n") and not text.contains("\r")
			and text.count("\n") == 2 + 1 + 4 + 2,
		"full.lf_trailing"
	) and full_ok
	full_ok = _check(
		panel.tsv_escape("Quote \"q\"\ttab\nline\rret")
			== "\"Quote \"\"q\"\"\ttab\nline\rret\"",
		"escape.tsv_field"
	) and full_ok
	escape_ok = _check(
		panel.format_tsv(
			["A", "B"],
			[["x\ty", "he said \"hi\""], ["l1\nl2", "z"]]
		) == "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.tsv_table"
	) and escape_ok
	escape_ok = _check(
		text.contains("\t" + escaped_name + "\t")
			and text.contains("\t" + escaped_desc + "\t"),
		"escape.export_roundtrip"
	) and escape_ok

	# Absent/invalid/negative fields stay `—` with explicit reasons.
	var missing_row: Array = rows[2]
	absent_ok = _check(
		str(missing_row[2]) == "—"
			and str(missing_row[3]) == "—"
			and str(missing_row[4]) == "—"
			and str(missing_row[5]) == "—"
			and str(missing_row[6]) == "—"
			and str(missing_row[7]) == "—"
			and str(missing_row[8]) == "4"
			and str(missing_row[9]) == "—"
			and str(missing_row[10]) == "—"
			and str(missing_row[11]).contains("description unavailable")
			and str(missing_row[11]).contains("status unavailable")
			and str(missing_row[11]).contains("progress unavailable")
			and str(missing_row[11]).contains("progress percent unavailable")
			and str(missing_row[11]).contains("reward unavailable"),
		"absent.dash_reasons"
	) and absent_ok
	absent_ok = _check(
		not text.contains("missing_fields\tBeta\t0")
			and not text.contains("\t\t\t"),
		"absent.no_fabricated_zero"
	) and absent_ok

	# --- payload order independence -----------------------------------------
	panel.close()
	panel.open(_synthetic_state(true))
	await get_tree().process_frame
	full_ok = _check(
		panel.export_rows() == rows and panel.export_text() == text,
		"full.payload_order_independent"
	) and full_ok

	# --- filter / sort independence -----------------------------------------
	panel.select_filter("locked")
	panel.select_sort("name")
	filter_ok = _check(
		panel.row_count() < 4
			and panel.export_rows() == rows
			and panel.export_text() == text,
		"filter.rows_independent"
	) and filter_ok
	sort_ok = _check(
		panel.sort_mode() == "name"
			and panel.export_rows() == rows
			and panel.export_text() == text,
		"sort.rows_independent"
	) and sort_ok
	var filtered_copy: Dictionary = panel.copy_achievements()
	filter_ok = _check(
		bool(filtered_copy.get("ok", false))
			and str(filtered_copy.get("text", "")) == text
			and int(filtered_copy.get("rows", -1)) == 4
			and not bool(filtered_copy.get("filtered", true)),
		"filter.copy_full_model"
	) and filter_ok
	panel.select_filter("all")
	panel.select_sort("default")
	filter_ok = _check(
		panel.row_count() == 4 and panel.export_text() == text,
		"filter.restored"
	) and filter_ok

	# --- copy: headless fallback, exact text, bounded live ------------------
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_achievements()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(bool(copy_result.get("ok", false)), "copy.ok") and copy_ok
	copy_ok = _check(
		str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless",
		"copy.headless_fallback"
	) and copy_ok
	copy_ok = _check(
		int(copy_result.get("rows", -1)) == 4
			and not bool(copy_result.get("filtered", true))
			and str(copy_result.get("text", "")) == text
			and panel.last_copied_text() == text
			and panel.status_text() == "Clipboard unavailable; 4 achievements recorded."
			and panel.status_text().length() <= STATUS_LIMIT,
		"copy.text_status"
	) and copy_ok
	copy_ok = _check(
		panel.last_announcement_kind() == "copy"
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement().length() <= A11Y_LIMIT
			and panel.live_region().accessibility_live == 1
			and panel.live_region().modulate.a == 0.0
			and not FileAccess.file_exists(export_abs),
		"copy.announce"
	) and copy_ok

	# --- export: atomic write, overwrite, directory target, failure cleanup --
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_achievements()
	export_ok = _check(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 4
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == text,
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(export_abs)
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.file"
	) and export_ok
	export_ok = _check(
		panel.status_text() == "Exported 4 achievements to achievements.tsv."
			and panel.status_text().length() <= STATUS_LIMIT
			and panel.last_announcement_kind() == "export"
			and panel.last_exported_text() == text
			and panel.last_export_path() == export_abs,
		"export.status"
	) and export_ok
	_write_text(export_abs, "OLD CONTENT\n")
	var overwritten: Dictionary = panel.export_achievements()
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target: Dictionary = panel.export_achievements(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("achievements.tsv")
			and FileAccess.get_file_as_string(export_abs) == text,
		"export.dir_target"
	) and export_ok
	var failure_abs := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(failure_abs)
	var blocker := failure_abs.path_join("blocker")
	_write_text(blocker, "x")
	var failure_target := blocker.path_join("achievements.tsv")
	var failed: Dictionary = panel.export_achievements(failure_target)
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= STATUS_LIMIT
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp"),
		"export.failure_cleanup"
	) and export_ok
	var invalid_target := blocker.path_join("nested").path_join("achievements.tsv")
	var invalid: Dictionary = panel.export_achievements(invalid_target)
	export_ok = _check(
		not bool(invalid.get("ok", true))
			and str(invalid.get("status", "")) == "failed"
			and str(invalid.get("error", "")) == "mkdir_failed"
			and not FileAccess.file_exists(invalid_target)
			and not FileAccess.file_exists(invalid_target + ".tmp"),
		"export.invalid_dir"
	) and export_ok
	DirAccess.remove_absolute(blocker)

	# --- empty / unavailable / hidden refusals never clobber ----------------
	panel.close()
	panel.open({"ok": false, "error_code": "boom"})
	await get_tree().process_frame
	empty_ok = _check(
		not panel.copy_button().visible and panel.copy_button().disabled
			and not panel.export_button().visible and panel.export_button().disabled,
		"empty.buttons_hidden_unavailable"
	) and empty_ok
	var unavailable_copy: Dictionary = panel.copy_achievements()
	empty_ok = _check(
		not bool(unavailable_copy.get("ok", true))
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "boom"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and panel.status_text() == "Achievements unavailable; nothing to copy.",
		"empty.unavailable_copy"
	) and empty_ok
	var unavailable_export: Dictionary = panel.export_achievements()
	empty_ok = _check(
		not bool(unavailable_export.get("ok", true))
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "boom"
			and not bool(unavailable_export.get("written", true))
			and panel.status_text() == "Achievements unavailable; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == text,
		"empty.unavailable_export"
	) and empty_ok
	panel.close()
	panel.open({"ok": true, "rows": []})
	await get_tree().process_frame
	empty_ok = _check(
		not panel.copy_button().visible and panel.copy_button().disabled
			and not panel.export_button().visible and panel.export_button().disabled,
		"empty.buttons_hidden_no_rows"
	) and empty_ok
	var empty_copy: Dictionary = panel.copy_achievements()
	empty_ok = _check(
		not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and panel.status_text() == "No achievements to copy.",
		"empty.open_copy"
	) and empty_ok
	var empty_export: Dictionary = panel.export_achievements()
	empty_ok = _check(
		not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and panel.status_text() == "No achievements to export."
			and FileAccess.get_file_as_string(export_abs) == text,
		"empty.open_export"
	) and empty_ok
	panel.close()
	panel.open(state)
	await get_tree().process_frame
	panel.visible = false
	var hidden_copy: Dictionary = panel.copy_achievements()
	var hidden_export: Dictionary = panel.export_achievements()
	empty_ok = _check(
		not bool(hidden_copy.get("ok", true))
			and str(hidden_copy.get("reason", "")) == "hidden"
			and not bool(hidden_export.get("ok", true))
			and str(hidden_export.get("error", "")) == "hidden"
			and FileAccess.get_file_as_string(export_abs) == text,
		"empty.hidden_refusal"
	) and empty_ok
	panel.visible = true

	# --- bounds: hooks plus real 1024-row / 1 MiB defaults -------------------
	panel.set_export_bounds(2, 0)
	var row_bounded: Dictionary = panel.export_achievements()
	bounds_ok = _check(
		not bool(row_bounded.get("ok", true))
			and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and not bool(row_bounded.get("written", true))
			and panel.status_text() == "Achievements too large to export."
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.rows_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_achievements()
	bounds_ok = _check(
		not bool(byte_bounded.get("ok", true))
			and str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.bytes_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore"
	) and bounds_ok
	var many_rows: Array = []
	for index in 1025:
		many_rows.append({
			"id": "n.%04d" % index, "name": "Node %d" % index,
			"earned": false, "claimed": false, "progress": 0, "target": 1,
		})
	var many_panel = AchievementsPanel.new()
	add_child(many_panel)
	await get_tree().process_frame
	many_panel.configure(en_i18n)
	many_panel.set_export_dir(FAILURE_DIR)
	many_panel.open({"ok": true, "rows": many_rows})
	await get_tree().process_frame
	var many_export: Dictionary = many_panel.export_achievements()
	bounds_ok = _check(
		not bool(many_export.get("ok", true))
			and str(many_export.get("status", "")) == "too_large"
			and int(many_export.get("rows", -1)) == 1025
			and not FileAccess.file_exists(
				ProjectSettings.globalize_path(many_panel.export_path())
			),
		"bounds.default_1024_rows"
	) and bounds_ok
	many_panel.close()
	many_panel.open({"ok": true, "rows": [{
		"id": "big.node", "name": "Big node", "description": "x".repeat(1100000),
		"earned": false, "claimed": false, "progress": 0, "target": 1,
	}]})
	await get_tree().process_frame
	var huge_export: Dictionary = many_panel.export_achievements()
	bounds_ok = _check(
		not bool(huge_export.get("ok", true))
			and str(huge_export.get("status", "")) == "too_large"
			and not FileAccess.file_exists(
				ProjectSettings.globalize_path(many_panel.export_path())
			),
		"bounds.default_1mib"
	) and bounds_ok
	many_panel.queue_free()
	await get_tree().process_frame

	# --- focus / keyboard / pad / click -------------------------------------
	panel.close()
	panel.open(state)
	await get_tree().process_frame
	panel.copy_button().release_focus()
	panel.export_button().release_focus()
	focus_ok = _check(panel.focus_copy(), "focus.copy") and focus_ok
	focus_ok = _check(
		panel.focused_kind() == "copy"
			and panel.focused_action() == "copy"
			and panel.has_action_focus()
			and panel.focus_owner_path() != "",
		"focus.copy_state"
	) and focus_ok
	var snap: Dictionary = panel.accessibility_snapshot()
	focus_ok = _check(
		str(snap.get("copy", "")) == "Copy"
			and str(snap.get("export", "")) == "Export TSV"
			and not str(snap.get("copy_desc", "")).is_empty()
			and not str(snap.get("export_desc", "")).is_empty()
			and bool(snap.get("copy_visible", false))
			and bool(snap.get("export_visible", false))
			and bool(snap.get("copy_enabled", false))
			and bool(snap.get("export_enabled", false))
			and str(snap.get("copy", "")).length() <= A11Y_LIMIT
			and str(snap.get("export", "")).length() <= A11Y_LIMIT
			and str(snap.get("copy_desc", "")).length() <= DESC_LIMIT
			and str(snap.get("export_desc", "")).length() <= DESC_LIMIT,
		"focus.a11y_snapshot"
	) and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export",
		"pad.action_right"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.action_left"
	) and pad_ok
	var copy_req: int = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"focus.enter_copies"
	) and focus_ok
	focus_ok = _check(panel.focus_export(), "focus.export") and focus_ok
	var export_req: int = panel.export_requests()
	pad_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.export_requests() == export_req + 1,
		"focus.space_exports"
	) and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_key(KEY_A) and panel.export_requests() == export_req + 1,
		"focus.a_exports"
	) and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept")
			and panel.export_requests() == export_req + 1,
		"pad.action_accept"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"focus.left_action"
	) and pad_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true) and panel.copy_requests() == copy_req + 1,
		"focus.ctrl_c_copy"
	) and focus_ok
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(panel.copy_requests() == copy_req + 1, "focus.click_copy") and focus_ok
	panel.focus_export()
	export_req = panel.export_requests()
	panel.export_button().pressed.emit()
	focus_ok = _check(panel.export_requests() == export_req + 1, "focus.click_export") and focus_ok
	# Action ring joins after rows and before Claim all/Close.
	panel.close_button().grab_focus()
	_check(panel.handle_key(KEY_TAB), "focus.tab_handled")
	focus_ok = _check(
		panel.focused_kind() == "filter" and panel.focused_id() == "all",
		"focus.close_tab_wrap_filter"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_TAB, true, false)
			and panel.focused_kind() == "close",
		"focus.shift_tab_close"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_TAB, true, false)
			and panel.focused_kind() == "claim_all",
		"focus.shift_tab_claim_all"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_TAB, true, false)
			and panel.focused_action() == "export",
		"focus.shift_tab_export"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_TAB, true, false)
			and panel.focused_action() == "copy",
		"focus.shift_tab_copy"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_UP) and panel.focused_kind() == "row",
		"focus.copy_up_last_row"
	) and focus_ok
	focus_ok = _check(
		panel.focus_copy() and panel.handle_key(KEY_DOWN)
			and panel.focused_action() == "export",
		"focus.copy_down_export"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_DOWN) and panel.focused_kind() == "claim_all",
		"focus.export_down_claim_all"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_DOWN) and panel.focused_kind() == "close",
		"focus.claim_all_down_close"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_UP) and panel.focused_kind() == "row",
		"focus.close_up_last_row"
	) and focus_ok
	panel.filter_button("all").grab_focus()
	focus_ok = _check(
		panel.handle_key(KEY_DOWN)
			and panel.focused_kind() == "sort" and panel.focused_id() == "default",
		"focus.filter_down_sort"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_DOWN) and panel.focused_kind() == "row",
		"focus.sort_down_row"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_UP) and panel.focused_kind() == "sort",
		"focus.row_up_sort"
	) and focus_ok
	# Hidden actions (no rows) are not focusable.
	panel.close()
	panel.open({"ok": false, "error_code": "boom"})
	await get_tree().process_frame
	focus_ok = _check(
		not panel.focus_copy() and not panel.focus_export(),
		"focus.hidden_not_focusable"
	) and focus_ok

	# --- EN/DE keys, exact DE TSV, pseudo bounds -----------------------------
	panel.close()
	panel.configure(en_i18n)
	panel.open(state)
	await get_tree().process_frame
	var en_copy_status := ""
	panel.copy_achievements()
	en_copy_status = panel.status_text()
	var en_export: Dictionary = panel.export_achievements()
	var en_export_status := panel.status_text()
	i18n_ok = _check(
		panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV"
			and bool(en_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == en_text
			and en_export_status == "Exported 4 achievements to achievements.tsv.",
		"i18n.en_export"
	) and i18n_ok
	var de_i18n = WorldI18n.new("de")
	de_i18n.set_override_table(SYNTHETIC_KEYS.duplicate())
	panel.close()
	panel.configure(de_i18n)
	panel.open(state)
	await get_tree().process_frame
	var de_copy: Dictionary = panel.copy_achievements()
	var de_copy_status: String = panel.status_text()
	var de_export: Dictionary = panel.export_achievements()
	var de_export_status: String = panel.status_text()
	var de_text: String = FileAccess.get_file_as_string(export_abs)
	var de_lines := [
		"# Erfolge — 4 Erfolge · 2 erreicht · 1 abgeholt",
		"# Status: 1 abgeholt · 1 erreicht · 1 gesperrt · 1 nicht verfügbar",
		"\t".join(DE_TSV_COLUMNS),
		"first_road\tErste Straße\tBuild a road\tInfrastructure\tErreicht\tJa\tNein\t1\t1\t100%\t100 coins\t",
		"first_home\tAlpha\t—\t—\tAbgeholt\tJa\tJa\t2\t2\t100%\t—\tBeschreibung nicht verfügbar · Kategorie nicht verfügbar · Belohnung nicht verfügbar",
		"missing_fields\tBeta\t—\t—\t—\t—\t—\t—\t4\t—\t—\tBeschreibung nicht verfügbar · Kategorie nicht verfügbar · Status nicht verfügbar · Erreicht-Status nicht verfügbar · Abgeholt-Status nicht verfügbar · Fortschritt nicht verfügbar · Fortschritt in Prozent nicht verfügbar · Belohnung nicht verfügbar",
		"zeta_escape\t" + escaped_name + "\t" + escaped_desc + "\tTest\tGesperrt\tNein\tNein\t3\t0\t—\t250\tFortschritt in Prozent nicht verfügbar",
	]
	var de_expected := "\n".join(de_lines) + "\n"
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and bool(de_copy.get("ok", false)) and bool(de_export.get("ok", false))
			and de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Erfolge")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and de_text == de_expected
			and de_text == str(de_copy.get("text", ""))
			and not de_text.contains("!base."),
		"i18n.de_exact_tsv"
	) and i18n_ok
	i18n_ok = _check(
		de_i18n.t("base.ui.achievements.copy_desc")
			!= en_i18n.t("base.ui.achievements.copy_desc")
			and de_i18n.t("base.ui.achievements.export.summary")
				!= en_i18n.t("base.ui.achievements.export.summary"),
		"i18n.de_keys_differ"
	) and i18n_ok
	panel.close()
	var pseudo_table := SYNTHETIC_KEYS.duplicate()
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.achievements"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	var pseudo_i18n = WorldI18n.new("en")
	pseudo_i18n.set_override_table(pseudo_table)
	panel.configure(pseudo_i18n)
	panel.open(state)
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_achievements()
	var pseudo_status: String = panel.status_text()
	var pseudo_export: Dictionary = panel.export_achievements()
	i18n_ok = _check(
		panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and panel.copy_button().text.length() <= A11Y_LIMIT
			and panel.export_button().text.length() <= A11Y_LIMIT
			and not panel.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_LIMIT
			and panel.live_region().text.length() <= A11Y_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length() <= DESC_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length() <= DESC_LIMIT
			and not panel.status_text().contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		bool(pseudo_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == panel.export_text(),
		"i18n.pseudo_export"
	) and i18n_ok
	panel.close()
	panel.configure(en_i18n)

	# --- real world wiring: checksums, save, photo hide/refuse --------------
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_world.reset_notification_history()
	_world._refresh_achievements()
	readonly_ok = _check(_world.achievements_panel != null, "world.panel") and readonly_ok
	if _world.achievements_panel == null:
		return _report({
			"copy": copy_ok, "export": export_ok, "full": full_ok,
			"filter": filter_ok, "sort": sort_ok, "escape": escape_ok,
			"absent": absent_ok, "empty": empty_ok, "bounds": bounds_ok,
			"focus": focus_ok, "pad": pad_ok, "i18n": i18n_ok,
			"readonly": readonly_ok,
		})
	var world_panel = _world.achievements_panel
	readonly_ok = _check(not world_panel.is_open(), "world.closed") and readonly_ok
	if not _ensure_city():
		return _report({
			"copy": copy_ok, "export": export_ok, "full": full_ok,
			"filter": filter_ok, "sort": sort_ok, "escape": escape_ok,
			"absent": absent_ok, "empty": empty_ok, "bounds": bounds_ok,
			"focus": focus_ok, "pad": pad_ok, "i18n": i18n_ok,
			"readonly": readonly_ok,
		})
	var world_state: Dictionary = _world._refresh_achievements()
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)
	var placement_before := str(_world.core.world_placement_checksum())
	var construction_before := str(_world.core.construction_checksum())
	var population_before := str(_world.core.population_checksum())
	var economy_before := str(_world.core.economy_checksum())
	var services_before := str(_world.core.services_checksum())
	var utilities_before := str(_world.core.utilities_checksum())
	var achievements_before := str(_world.core.achievements_state().get("checksum", ""))
	var state_json := JSON.stringify(world_state)
	world_panel.set_export_dir(EXPORT_DIR)
	_smoke_key(KEY_A, true, false)
	await get_tree().process_frame
	focus_ok = _check(
		world_panel.is_open()
			and world_panel.copy_button().visible
			and not world_panel.copy_button().disabled
			and world_panel.export_button().visible
			and not world_panel.export_button().disabled
			and world_panel.focus_ring_style_ok(),
		"world.open_actions_visible"
	) and focus_ok
	var world_rows: Array = world_panel.export_rows()
	full_ok = _check(
		world_rows.size() == 12
			and str((world_rows[0] as Array)[0]) == "first_road"
			and str((world_rows[11] as Array)[0]) == "clean_city"
			and str((world_rows[0] as Array)[2]) == "—"
			and str((world_rows[0] as Array)[11]).contains("description unavailable"),
		"world.real_12_full"
	) and full_ok
	var world_copy_req: int = world_panel.copy_requests()
	_smoke_key(KEY_C, true)
	focus_ok = _check(
		world_panel.copy_requests() == world_copy_req + 1
			and world_panel.last_copied_text() == world_panel.export_text()
			and world_panel.last_copied_text().contains("first_road\tFirst road"),
		"world.ctrl_c_copy"
	) and focus_ok
	focus_ok = _check(world_panel.focus_export(), "world.focus_export") and focus_ok
	var world_export_req: int = world_panel.export_requests()
	_smoke_key(KEY_ENTER)
	focus_ok = _check(
		world_panel.export_requests() == world_export_req + 1
			and FileAccess.get_file_as_string(
				ProjectSettings.globalize_path(EXPORT_DIR.path_join("achievements.tsv"))
			) == world_panel.export_text(),
		"world.enter_export"
	) and focus_ok
	focus_ok = _check(
		_world._dispatch_gamepad("ui_left")
			and world_panel.focused_action() == "copy",
		"world.pad_action_switch"
	) and focus_ok
	world_panel.focus_copy()
	world_copy_req = world_panel.copy_requests()
	focus_ok = _check(
		_world._dispatch_gamepad("ui_accept")
			and world_panel.copy_requests() == world_copy_req + 1,
		"world.pad_action_accept"
	) and focus_ok
	focus_ok = _check(
		world_panel.handle_key(KEY_ESCAPE) and not world_panel.is_open()
			and not world_panel.copy_button().is_visible_in_tree(),
		"world.close_hides_actions"
	) and focus_ok
	# Photo mode closes/hides and refuses copy/export/reopen.
	_smoke_key(KEY_A, true, false)
	focus_ok = _check(world_panel.is_open(), "photo.open") and focus_ok
	_check(_world._enter_photo_mode(), "photo.enter")
	empty_ok = _check(
		not world_panel.is_open() and not world_panel.visible
			and not world_panel.copy_button().visible
			and world_panel.copy_button().disabled
			and not world_panel.export_button().visible
			and world_panel.export_button().disabled,
		"photo.hidden_actions"
	) and empty_ok
	var photo_copy: Dictionary = world_panel.copy_achievements()
	var photo_export: Dictionary = world_panel.export_achievements()
	empty_ok = _check(
		not bool(photo_copy.get("ok", true))
			and str(photo_copy.get("reason", "")) == "closed"
			and not bool(photo_export.get("ok", true))
			and str(photo_export.get("error", "")) == "closed",
		"photo.refuses_export"
	) and empty_ok
	_smoke_key(KEY_A, true, false)
	empty_ok = _check(not world_panel.is_open(), "photo.open_blocked") and empty_ok
	_check(_world._exit_photo_mode(), "photo.exit")
	empty_ok = _check(
		world_panel.visible and not world_panel.is_open(),
		"photo.restored_closed"
	) and empty_ok
	_smoke_key(KEY_A, true, false)
	focus_ok = _check(world_panel.is_open(), "world.reopen") and focus_ok
	_smoke_key(KEY_ESCAPE)
	_check(not world_panel.is_open(), "world.esc_close")

	# Read-only: all checksums, achievement state, and save bytes unchanged.
	var save_dir_abs := ProjectSettings.globalize_path(EXPORT_DIR).path_join("save")
	DirAccess.make_dir_recursive_absolute(save_dir_abs)
	var before_save := save_dir_abs.path_join("before.json")
	var saved_before: Dictionary = _world.core.world_save(before_save)
	readonly_ok = _check(bool(saved_before.get("ok", false)), "readonly.save_before") and readonly_ok
	var before_bytes := FileAccess.get_file_as_string(before_save)
	var after_save := save_dir_abs.path_join("after.json")
	var saved_after: Dictionary = _world.core.world_save(after_save)
	readonly_ok = _check(
		str(_world.core.world_placement_checksum()) == placement_before
			and str(_world.core.construction_checksum()) == construction_before
			and str(_world.core.population_checksum()) == population_before
			and str(_world.core.economy_checksum()) == economy_before
			and str(_world.core.services_checksum()) == services_before
			and str(_world.core.utilities_checksum()) == utilities_before
			and str(_world.core.achievements_state().get("checksum", ""))
				== achievements_before
			and JSON.stringify(_world.core.achievements_state()) == state_json,
		"readonly.checksums"
	) and readonly_ok
	readonly_ok = _check(
		bool(saved_after.get("ok", false))
			and before_bytes == FileAccess.get_file_as_string(after_save)
			and FileAccess.file_exists(save_path) == save_existed_before,
		"readonly.save_unchanged"
	) and readonly_ok
	panel.open(state)
	await get_tree().process_frame
	var snap_before := JSON.stringify(panel.export_rows())
	var deterministic_text := panel.export_text()
	for _index in 5:
		panel.copy_achievements()
		panel.export_achievements()
	readonly_ok = _check(
		JSON.stringify(panel.export_rows()) == snap_before
			and panel.export_text() == deterministic_text
			and FileAccess.get_file_as_string(export_abs) == deterministic_text,
		"readonly.deterministic"
	) and readonly_ok

	panel.queue_free()
	_world.queue_free()
	await get_tree().process_frame
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)

	_report({
		"copy": copy_ok, "export": export_ok, "full": full_ok,
		"filter": filter_ok, "sort": sort_ok, "escape": escape_ok,
		"absent": absent_ok, "empty": empty_ok, "bounds": bounds_ok,
		"focus": focus_ok, "pad": pad_ok, "i18n": i18n_ok,
		"readonly": readonly_ok,
	})


func _synthetic_state(shuffled: bool = false) -> Dictionary:
	var first_road := {
		"id": "first_road", "name": "base.ui.achievement.first_road",
		"earned": true, "claimed": false, "progress": 1, "target": 1,
		"description": "Build a road", "category": "Infrastructure",
		"reward": "100 coins",
	}
	var first_home := {
		"id": "first_home", "name": "base.ui.achievements.test.alpha",
		"earned": true, "claimed": true, "progress": 2, "target": 2,
	}
	var missing_fields := {
		"id": "missing_fields", "name": "base.ui.achievements.test.beta",
		"progress": -5, "target": 4, "description": "",
		"category": 7, "reward": -1,
	}
	var zeta_escape := {
		"id": "zeta_escape", "name": "base.ui.achievements.test.escape",
		"earned": false, "claimed": false, "progress": 3, "target": 0,
		"description": "Line1\tTab \"quote\"\nLF",
		"category": "Test", "reward": 250,
	}
	if shuffled:
		return {
			"ok": true,
			"rows": [zeta_escape, missing_fields, first_home, first_road],
		}
	return {
		"ok": true,
		"rows": [first_road, first_home, missing_fields, zeta_escape],
	}


func _ensure_city() -> bool:
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "city.road"):
		return false
	if not _check(_world._refresh_starter_order(), "city.starter_order"):
		return false
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if not _check(
		cottage_index >= 0 and _world._select_starter(cottage_index, false),
		"city.cottage_select"
	):
		return false
	_world.target_x = FIXTURE_X
	_world.target_z = FIXTURE_Z
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "city.place"):
		return false
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)
	return true


func _smoke_key(code: int, ctrl: bool = false, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	_world._unhandled_input(event)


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


func _flag(value: bool) -> int:
	return 1 if value else 0


func _report(flags: Dictionary) -> void:
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	var line := "ACHIEVEMENTS_EXPORT status=%s checks=%d copy=%d export=%d full=%d filter=%d sort=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d" % [
		"ok" if all_ok else "failed",
		_checks,
		_flag(flags["copy"]), _flag(flags["export"]), _flag(flags["full"]),
		_flag(flags["filter"]), _flag(flags["sort"]), _flag(flags["escape"]),
		_flag(flags["absent"]), _flag(flags["empty"]), _flag(flags["bounds"]),
		_flag(flags["focus"]), _flag(flags["pad"]), _flag(flags["i18n"]),
		_flag(flags["readonly"]),
	]
	if all_ok:
		print(line)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("ACHIEVEMENTS_EXPORT_FAIL %s" % failure)
	print(line)
	get_tree().quit(1)
