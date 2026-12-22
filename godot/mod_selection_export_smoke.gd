extends Node

## Headless contract for the read-only pack-selection Copy / Export TSV actions
## in the mod manager (`godot/mod_manager.tscn`; docs/91 §8).
##
## Drives the real panel with `tests/mod_manager/packs_detail.json` and an
## isolated `mods.cfg`, then checks:
##
## - one row per discovered pack in payload order, with the modeled id, name,
##   version, kind, enabled/selected state, requires/provides, path, status,
##   related errors, and missing-from-packs fields;
## - deterministic text independent of the selected row, filter/search, and
##   scroll (the export never consults the visible rows);
## - localized EN/DE header, summary, and `[Missing: ...]` reasons;
## - TSV escaping for tabs, newlines, carriage returns, and backslashes;
## - headless clipboard recording plus bounded polite status/live/a11y copy;
## - atomic `.tmp` + rename export to `user://exports/mod_selection.tsv`,
##   overwrite, directory target, and explicit IO failures without clobbering;
## - empty/unavailable/oversize refusals that write nothing;
## - focusable Copy/Export controls in the ring, Tab/Shift+Tab, Enter/Space/pad
##   A, focus retention, and Escape behavior;
## - read-only presentation: no config writes, no selection changes, unchanged
##   fixture, and only the output TSV when export is activated.
##
## Prints:
##   MOD_SELECTION_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 \
##     missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##   MOD_SELECTION_EXPORT_SMOKE status=ok

const ModSelection = preload("res://mod_selection.gd")
const ModManagerScene = preload("res://mod_manager.tscn")

const DEFAULT_CONFIG := "user://mod_selection_export_smoke/mods.cfg"
const DEFAULT_FIXTURE := "res://tests/mod_manager/packs_detail.json"
const EMPTY_FIXTURE := "res://tests/mod_manager/empty.json"
const EXPORT_DIR := "user://exports"
const FAILURE_DIR := "user://mod_selection_export_smoke_fail"
const ALT_EXPORT_DIR := "user://mod_selection_export_smoke_alt"
const EXPECTED_IDS := ["alpha:core", "bravo:lib", "charlie:app"]
const EXPECTED_EN_COLUMNS := [
	"ID", "Name", "Version", "Kind", "Enabled", "Selected", "State",
	"Requires", "Provides", "Path", "Status", "Error", "Missing from packs",
]
const EXPECTED_DE_COLUMNS := [
	"ID", "Name", "Version", "Art", "Aktiviert", "Ausgewählt", "Status",
	"Benötigt", "Bietet", "Pfad", "Zustand", "Fehler", "Fehlt in Paketen",
]

var _cfg := DEFAULT_CONFIG
var _fixture := DEFAULT_FIXTURE
var _checks := 0
var _failures: PackedStringArray = PackedStringArray()


func _ready() -> void:
	_parse_args()
	_clean_state()
	_run()


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--mods-cfg" and index + 1 < args.size():
			index += 1
			_cfg = args[index]
		elif arg == "--mods-json" and index + 1 < args.size():
			index += 1
			_fixture = args[index]
		index += 1


func _cfg_abs() -> String:
	return ProjectSettings.globalize_path(_cfg)


func _clean_state() -> void:
	var absolute := _cfg_abs()
	for name in ["mods.cfg", "world.json"]:
		var path := absolute.get_base_dir().path_join(name)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	var parent := absolute.get_base_dir()
	if not DirAccess.dir_exists_absolute(parent):
		DirAccess.make_dir_recursive_absolute(parent)
	_remove_tree(EXPORT_DIR)
	_remove_tree(FAILURE_DIR)
	_remove_tree(ALT_EXPORT_DIR)


func _make_panel():
	var panel = ModManagerScene.instantiate()
	panel.configure(true, _cfg)
	add_child(panel)
	panel.set_locale("en")
	return panel


func _free_panel(panel) -> void:
	if panel != null and is_instance_valid(panel):
		panel.free()


func _config_exists() -> bool:
	return FileAccess.file_exists(_cfg_abs())


func _key_event(keycode: Key, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	return event


func _remove_tree(path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(path) if path.begins_with("user://") else path
	if FileAccess.file_exists(abs_path):
		DirAccess.remove_absolute(abs_path)
		return
	var dir := DirAccess.open(abs_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := abs_path.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _dir_entries(path: String) -> Array:
	var entries: Array = []
	var dir := DirAccess.open(ProjectSettings.globalize_path(path))
	if dir == null:
		return entries
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			entries.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	entries.sort()
	return entries


func _expected_text() -> String:
	return (
		"# Mod selection — 3 packs · 3 enabled · 3 applied · 2 errors\n"
		+ "ID\tName\tVersion\tKind\tEnabled\tSelected\tState\tRequires\tProvides\tPath\tStatus\tError\tMissing from packs\n"
		+ "alpha:core\tAlpha Core\t1.0.0\t— [Missing: Pack kind unavailable.]\tYes\tYes\tEnabled\tbase, base:content@9.9.9\talpha:api, alpha:z\tmods/alpha\tok\tNone\tNo\n"
		+ "bravo:lib\tA\\tB \"q\"\\nC\t1.2.0\t— [Missing: Pack kind unavailable.]\tYes\tYes\tEnabled\talpha:core@1.0.0\tNone\tmods/bravo\tok\tNone\tNo\n"
		+ "charlie:app\tCharlie App\t1.0.0\t— [Missing: Pack kind unavailable.]\tYes\tYes\tEnabled\tNone\tcharlie:ui\tmods/charlie\terror · missing requires\\t\"quoted\"\\nsecond line\tcharlie:app: missing requires\\t\"quoted\"\\nsecond line\tNo\n"
	)


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var escape_ok := true
	var missing_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var fixture_abs := ProjectSettings.globalize_path(_fixture)
	var fixture_bytes := FileAccess.get_file_as_bytes(fixture_abs)
	var panel = _make_panel()
	_check(panel._rows.size() == 3, "setup.rows")
	_check(panel._order == EXPECTED_IDS, "setup.order")
	_check(panel.enabled_ids() == EXPECTED_IDS, "setup.enabled")
	_check(panel.applied_order() == EXPECTED_IDS, "setup.applied")
	_check(not _config_exists(), "setup.no_cfg")
	_check(panel.selection_export_filename() == "mod_selection.tsv", "setup.export_filename")
	_check(
		panel.selection_export_path() == EXPORT_DIR.path_join("mod_selection.tsv"),
		"setup.export_path"
	)
	_check(panel.export_limits().get("rows", -1) == 1024, "setup.rows_limit")
	_check(panel.export_limits().get("bytes", -1) == 1048576, "setup.bytes_limit")
	_check(
		panel.selection_copy_button() != null
			and panel.selection_copy_button().focus_mode == Control.FOCUS_ALL,
		"setup.copy_focusable"
	)
	_check(
		panel.selection_export_button() != null
			and panel.selection_export_button().focus_mode == Control.FOCUS_ALL,
		"setup.export_focusable"
	)
	_check(panel.selection_actions_visible(), "setup.actions_visible")
	_check(panel.selection_status_visible(), "setup.status_visible")

	# --- full=1: every pack in payload order, independent of selection ------
	var export_abs := ProjectSettings.globalize_path(panel.selection_export_path())
	var rows: Array = panel.selection_export_rows()
	var text: String = panel.selection_export_text()
	full_ok = _check(panel.selection_export_columns() == EXPECTED_EN_COLUMNS, "full.columns") and full_ok
	full_ok = _check(rows.size() == 3, "full.row_count") and full_ok
	for index in range(rows.size()):
		full_ok = _check(
			str((rows[index] as Array)[0]) == EXPECTED_IDS[index], "full.row_%d_id" % index
		) and full_ok
	var alpha: Array = rows[0]
	full_ok = _check(
		str(alpha[1]) == "Alpha Core"
			and str(alpha[2]) == "1.0.0"
			and str(alpha[7]) == "base, base:content@9.9.9"
			and str(alpha[8]) == "alpha:api, alpha:z"
			and str(alpha[9]) == "mods/alpha"
			and str(alpha[10]) == "ok"
			and str(alpha[11]) == "None"
			and str(alpha[12]) == "No",
		"full.alpha_values"
	) and full_ok
	full_ok = _check(text == _expected_text(), "full.exact_text") and full_ok
	full_ok = _check(
		text.ends_with("\n") and not text.contains("\r") and text.count("\n") == 5,
		"full.line_endings"
	) and full_ok
	full_ok = _check(
		panel._ordered_packs.size() == 3
			and panel._selected_index == 0
			and panel.selection_export_text() == text,
		"full.repeatable"
	) and full_ok
	# Selection, filter/search, and the hidden rows never change the table.
	panel._select_index(2)
	panel.set_filter_text("zzz-no-match")
	full_ok = _check(
		panel.no_match_visible()
			and panel._selected_index == 2
			and panel.selection_export_text() == text
			and panel.selection_export_rows().size() == 3,
		"full.filter_hidden_selected"
	) and full_ok
	panel.set_filter_text("bravo")
	full_ok = _check(
		panel.visible_pack_ids() == ["bravo:lib"]
			and panel.selection_export_text() == text,
		"full.filter_narrowed"
	) and full_ok
	panel.clear_filter()
	panel._select_index(0)

	# --- escape=1: tabs, newlines, carriage returns, backslashes -------------
	escape_ok = _check(
		ModSelection.escape_tsv("tab\there\nline\\slash\rreturn")
			== "tab\\there\\nline\\\\slash\\rreturn"
			and ModSelection.escape_tsv("plain") == "plain"
			and ModSelection.format_tsv(["A", "B"], [["x\ty", "l1\nl2"]])
				== "A\tB\nx\\ty\tl1\\nl2",
		"escape.tsv"
	) and escape_ok
	var bravo: Array = rows[1]
	escape_ok = _check(
		str(bravo[1]) == "A\tB \"q\"\nC"
			and text.contains("bravo:lib\tA\\tB \"q\"\\nC\t1.2.0\t"),
		"escape.fixture_name"
	) and escape_ok
	var saved_name = panel._ordered_packs[0]["name"]
	panel._ordered_packs[0]["name"] = "back\\slash\tand\nnewline"
	escape_ok = _check(
		panel.selection_export_text().contains(
			"alpha:core\tback\\\\slash\\tand\\nnewline\t"
		),
		"escape.backslash"
	) and escape_ok
	panel._ordered_packs[0]["name"] = saved_name

	# --- missing=1: honest `—` reasons and modeled error fields -------------
	missing_ok = _check(
		ModSelection.export_columns(null) == EXPECTED_EN_COLUMNS
			and ModSelection.missing_cell(
				null,
				"base.ui.mod_selection.export.reason.kind",
				"Pack kind unavailable."
			) == "— [Missing: Pack kind unavailable.]",
		"missing.no_i18n_fallback"
	) and missing_ok
	missing_ok = _check(
		str(bravo[3]) == "— [Missing: Pack kind unavailable.]"
			and str(bravo[8]) == "None"
			and str(rows[2][7]) == "None",
		"missing.unmodeled_kind"
	) and missing_ok
	var charlie: Array = rows[2]
	missing_ok = _check(
		str(charlie[10]).begins_with("error · missing requires")
			and str(charlie[11]).contains("charlie:app")
			and str(charlie[11]).contains("missing requires")
			and str(charlie[6]) == "Enabled",
		"missing.error_fields"
	) and missing_ok

	# --- i18n=1: EN/DE header, summary, and Missing reasons ------------------
	var english_header: Array = panel.selection_export_columns()
	panel.set_locale("de")
	var german_header: Array = panel.selection_export_columns()
	var german_text: String = panel.selection_export_text()
	i18n_ok = _check(
		english_header == EXPECTED_EN_COLUMNS
			and german_header == EXPECTED_DE_COLUMNS
			and german_header != english_header,
		"i18n.header"
	) and i18n_ok
	i18n_ok = _check(
		german_text.begins_with("# Mod-Auswahl — 3 Pakete · 3 aktiviert · 3 angewendet · 2 Fehler\n")
			and german_text.contains("— [Fehlend: Paketart nicht verfügbar.]")
			and german_text.contains("Keine\t")
			and german_text.contains("charlie:app"),
		"i18n.body"
	) and i18n_ok
	i18n_ok = _check(
		panel._selection_copy_button.text == "Auswahl kopieren"
			and panel._selection_export_button.text == "Auswahl als TSV exportieren",
		"i18n.buttons"
	) and i18n_ok
	panel.set_locale("en")
	i18n_ok = _check(
		panel.selection_export_columns() == EXPECTED_EN_COLUMNS
			and panel.selection_export_text() == text,
		"i18n.restore"
	) and i18n_ok

	# --- copy=1: headless recording, exact text, bounded polite status ------
	var copy_before: int = panel.selection_copy_requests()
	var copied: Dictionary = panel.copy_selection_table()
	copy_ok = _check(
		panel.selection_copy_requests() == copy_before + 1, "copy.requests"
	) and copy_ok
	copy_ok = _check(
		bool(copied.get("ok", false))
			and str(copied.get("status", "")) == "unavailable"
			and not bool(copied.get("clipboard", true))
			and not bool(copied.get("written", true))
			and str(copied.get("reason", "")) == "headless"
			and int(copied.get("rows", -1)) == 3
			and str(copied.get("text", "")) == text
			and panel.last_selection_copied_text() == text
			and not FileAccess.file_exists(export_abs),
		"copy.headless_record"
	) and copy_ok
	copy_ok = _check(
		panel.selection_status_text()
			== "Clipboard unavailable; 3 selection rows recorded."
			and panel.selection_status_text().length() <= 160
			and panel.selection_status_visible()
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement() == panel.selection_status_text()
			and panel.last_announcement().length() <= 160
			and panel._selection_status_label.accessibility_live == 1
			and panel._selection_status_label.accessibility_name == "Selection action status"
			and panel._selection_status_label.accessibility_description.length() <= 200
			and panel.last_selection_copy_result().get("status", "") == "unavailable",
		"copy.status_live"
	) and copy_ok
	var copy_button_before: int = panel.selection_copy_requests()
	panel.selection_copy_button().pressed.emit()
	copy_ok = _check(
		panel.selection_copy_requests() == copy_button_before + 1, "copy.button_wired"
	) and copy_ok

	# --- export=1: atomic .tmp + rename, overwrite, dir target, IO failures --
	var export_before: int = panel.selection_export_requests()
	var exported: Dictionary = panel.export_selection_table()
	export_ok = _check(
		panel.selection_export_requests() == export_before + 1, "export.requests"
	) and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 3
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == text
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp")
			and panel.selection_status_text() == "Exported 3 selection rows to mod_selection.tsv."
			and panel.last_announcement_kind() == "export"
			and panel.last_selection_exported_text() == text
			and panel.last_selection_export_path() == export_abs
			and panel.last_selection_export_result().get("status", "") == "exported",
		"export.atomic_result"
	) and export_ok
	_write_text(export_abs, "OLD\n")
	var overwritten: Dictionary = panel.export_selection_table()
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target: Dictionary = panel.export_selection_table(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("mod_selection.tsv")
			and FileAccess.get_file_as_string(export_abs) == text,
		"export.dir_target"
	) and export_ok
	var alt_abs := ProjectSettings.globalize_path(
		ALT_EXPORT_DIR.path_join("mod_selection.tsv")
	)
	panel.set_export_dir(ALT_EXPORT_DIR)
	export_ok = _check(
		panel.selection_export_path() == ALT_EXPORT_DIR.path_join("mod_selection.tsv"),
		"export.injectable_dir_path"
	) and export_ok
	var alt_result: Dictionary = panel.export_selection_table()
	export_ok = _check(
		bool(alt_result.get("ok", false))
			and FileAccess.get_file_as_string(alt_abs) == text,
		"export.injectable_dir_write"
	) and export_ok
	panel.set_export_dir("")
	var fail_root := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(fail_root)
	var dir_block := fail_root.path_join("dir_block")
	DirAccess.make_dir_recursive_absolute(dir_block.path_join("mod_selection.tsv"))
	var dir_refused: Dictionary = panel.export_selection_table(
		dir_block.path_join("mod_selection.tsv")
	)
	export_ok = _check(
		not bool(dir_refused.get("ok", true))
			and str(dir_refused.get("status", "")) == "failed"
			and str(dir_refused.get("error", "")) == "target_is_directory"
			and DirAccess.dir_exists_absolute(dir_block.path_join("mod_selection.tsv"))
			and FileAccess.get_file_as_string(export_abs) == text,
		"export.directory_refused"
	) and export_ok
	var blocker := fail_root.path_join("blocker")
	_write_text(blocker, "x")
	var failed: Dictionary = panel.export_selection_table(blocker.path_join("mod_selection.tsv"))
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and panel.selection_status_text().begins_with("Export failed:")
			and panel.selection_status_text().length() <= 160
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(blocker.path_join("mod_selection.tsv")),
		"export.failure_no_clobber"
	) and export_ok

	# --- bounds=1: row/byte/default 1 MiB caps refuse without clobbering -----
	panel.set_export_bounds(1, 0)
	var row_bounded: Dictionary = panel.export_selection_table()
	var row_copy_bounded: Dictionary = panel.copy_selection_table()
	bounds_ok = _check(
		not bool(row_bounded.get("ok", true))
			and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and panel.selection_status_text() == "Selection too large to copy."
			and not bool(row_copy_bounded.get("ok", true))
			and str(row_copy_bounded.get("status", "")) == "too_large"
			and str(row_copy_bounded.get("reason", "")) == "too_large"
			and str(row_copy_bounded.get("text", "x")).is_empty()
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.rows"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_selection_table()
	bounds_ok = _check(
		not bool(byte_bounded.get("ok", true))
			and str(byte_bounded.get("error", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.bytes"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore"
	) and bounds_ok
	var saved_message = panel._ordered_packs[0]["message"]
	panel._ordered_packs[0]["message"] = "x".repeat(1100000)
	panel._ordered_packs[0]["status"] = "error"
	var huge_export: Dictionary = panel.export_selection_table()
	bounds_ok = _check(
		not bool(huge_export.get("ok", true))
			and str(huge_export.get("error", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.default_1mib"
	) and bounds_ok
	panel._ordered_packs[0]["message"] = saved_message
	panel._ordered_packs[0]["status"] = "ok"

	# --- focus=1: ring, Tab/Shift+Tab, Enter/Space/A, retention, Escape ------
	panel._select_index(0)
	panel._set_focus("list")
	focus_ok = _check(
		panel._focus == "list"
			and panel.get_viewport().gui_get_focus_owner() == panel._rows[0],
		"focus.start"
	) and focus_ok
	for expected in ["copy", "export", "errors", "copy_selection", "export_selection"]:
		var ring: Dictionary = panel.gamepad_action("ui_right")
		focus_ok = _check(
			str(ring.get("focus", "")) == expected and panel._focus == expected,
			"focus.right_%s" % expected
		) and focus_ok
	focus_ok = _check(
		panel.get_viewport().gui_get_focus_owner() == panel.selection_export_button()
			and panel._focus_label.text == "Focus: Export selection TSV",
		"focus.export_selection_owner"
	) and focus_ok
	var ring_left: Dictionary = panel.gamepad_action("ui_left")
	focus_ok = _check(
		str(ring_left.get("focus", "")) == "copy_selection"
			and panel.get_viewport().gui_get_focus_owner() == panel.selection_copy_button(),
		"focus.left_copy_selection"
	) and focus_ok
	# Tab / Shift+Tab traverse the same ring.
	panel._set_focus("copy_selection")
	panel._unhandled_input(_key_event(KEY_TAB))
	focus_ok = _check(
		panel._focus == "export_selection"
			and panel.get_viewport().gui_get_focus_owner() == panel.selection_export_button(),
		"focus.tab_export_selection"
	) and focus_ok
	panel._unhandled_input(_key_event(KEY_TAB, false, true))
	focus_ok = _check(
		panel._focus == "copy_selection"
			and panel.get_viewport().gui_get_focus_owner() == panel.selection_copy_button(),
		"focus.shift_tab_copy_selection"
	) and focus_ok
	# Enter, Space, and gamepad A activate the focused selection action.
	panel._set_focus("copy_selection")
	var enter_before: int = panel.selection_copy_requests()
	panel._unhandled_input(_key_event(KEY_ENTER))
	focus_ok = _check(
		panel.selection_copy_requests() == enter_before + 1
			and panel._focus == "copy_selection",
		"focus.enter_copy_selection"
	) and focus_ok
	panel._set_focus("export_selection")
	var space_before: int = panel.selection_export_requests()
	panel._unhandled_input(_key_event(KEY_SPACE))
	focus_ok = _check(
		panel.selection_export_requests() == space_before + 1
			and panel._focus == "export_selection",
		"focus.space_export_selection"
	) and focus_ok
	panel._set_focus("copy_selection")
	var a_before: int = panel.selection_copy_requests()
	var a_snap: Dictionary = panel.gamepad_action("ui_accept")
	focus_ok = _check(
		panel.selection_copy_requests() == a_before + 1
			and str(a_snap.get("focus", "")) == "copy_selection",
		"focus.pad_a_copy_selection"
	) and focus_ok
	# Focus retention across selection, filter, no-match, and refresh.
	panel._set_focus("copy_selection")
	panel._select_index(1)
	focus_ok = _check(
		panel._focus == "copy_selection"
			and panel.get_viewport().gui_get_focus_owner() == panel.selection_copy_button(),
		"focus.retain_selection"
	) and focus_ok
	panel.set_filter_text("bravo")
	focus_ok = _check(
		panel._focus == "copy_selection"
			and panel.get_viewport().gui_get_focus_owner() == panel.selection_copy_button(),
		"focus.retain_filter"
	) and focus_ok
	panel._set_focus("export_selection")
	panel.set_filter_text("zzz-no-match")
	focus_ok = _check(
		panel._focus == "export_selection"
			and panel.get_viewport().gui_get_focus_owner() == panel.selection_export_button(),
		"focus.retain_nomatch"
	) and focus_ok
	panel.clear_filter()
	panel._reload()
	focus_ok = _check(
		panel._focus == "export_selection"
			and panel.get_viewport().gui_get_focus_owner() == panel.selection_export_button(),
		"focus.retain_refresh"
	) and focus_ok
	# Escape never copies/exports and returns to the list.
	panel._set_focus("export_selection")
	var esc_copy_before: int = panel.selection_copy_requests()
	var esc_export_before: int = panel.selection_export_requests()
	var esc_snap: Dictionary = panel.gamepad_action("ui_cancel")
	focus_ok = _check(
		str(esc_snap.get("focus", "")) == "list"
			and panel._focus == "list"
			and panel.selection_copy_requests() == esc_copy_before
			and panel.selection_export_requests() == esc_export_before,
		"focus.escape_list"
	) and focus_ok

	# --- pad=1: ring/action entry points remain deterministic ----------------
	var pad_local := true
	panel._set_focus("errors")
	var pad: Dictionary = panel.gamepad_action("ui_right")
	pad_local = _check(
		str(pad.get("focus", "")) == "copy_selection", "pad.right_copy_selection"
	) and pad_local
	pad = panel.gamepad_action("ui_right")
	pad_local = _check(
		str(pad.get("focus", "")) == "export_selection", "pad.right_export_selection"
	) and pad_local
	pad = panel.gamepad_action("ui_left")
	pad_local = _check(
		str(pad.get("focus", "")) == "copy_selection", "pad.left_copy_selection"
	) and pad_local
	var pad_copy_before: int = panel.selection_copy_requests()
	panel.gamepad_action("copy_selection")
	pad_local = _check(
		panel.selection_copy_requests() == pad_copy_before + 1
			and panel._last_action == "copy_selection",
		"pad.action_copy_selection"
	) and pad_local
	var pad_export_before: int = panel.selection_export_requests()
	panel.gamepad_action("export_selection")
	pad_local = _check(
		panel.selection_export_requests() == pad_export_before + 1
			and panel._last_action == "export_selection",
		"pad.action_export_selection"
	) and pad_local
	pad_ok = pad_local

	# --- empty/unavailable refusals write nothing ----------------------------
	panel._select_index(0)
	panel.set_filter_text("")
	var preserved_export := FileAccess.get_file_as_string(export_abs)
	panel._load_error = "missing_file"
	var unavailable_copy: Dictionary = panel.copy_selection_table()
	var unavailable_export: Dictionary = panel.export_selection_table()
	empty_ok = _check(
		str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "missing_file"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "missing_file"
			and panel.selection_status_text()
				== "Pack selection unavailable; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == preserved_export,
		"empty.unavailable_refuse"
	) and empty_ok
	panel._load_error = ""
	panel._payload_path = EMPTY_FIXTURE
	panel._load_payload()
	panel._render()
	empty_ok = _check(
		panel.selection_export_rows().is_empty()
			and panel.selection_export_text() == ""
			and not panel.selection_export_within_bounds()
			and not panel.selection_actions_visible()
			and panel.selection_copy_button().disabled
			and panel.selection_export_button().disabled
			and panel.selection_copy_button().focus_mode == Control.FOCUS_NONE
			and panel.selection_export_button().focus_mode == Control.FOCUS_NONE,
		"empty.state_disabled"
	) and empty_ok
	var empty_copy: Dictionary = panel.copy_selection_table()
	var empty_export: Dictionary = panel.export_selection_table()
	empty_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and panel.selection_status_text() == "No packs to export."
			and FileAccess.get_file_as_string(export_abs) == preserved_export,
		"empty.empty_refuse"
	) and empty_ok
	panel._payload_path = _fixture
	panel._load_payload()
	panel._render()
	_check(panel.selection_export_text() == text, "empty.restore_fixture")

	# --- readonly=1: no config writes, no selection change, only export file -
	var enabled_before: Array = panel.enabled_ids()
	var applied_before: Array = panel.applied_order()
	var pending_before: Dictionary = panel.pending_disable()
	var copy_requests_before: int = panel.selection_copy_requests()
	var export_requests_before: int = panel.selection_export_requests()
	panel.selection_copy_button().pressed.emit()
	panel.selection_export_button().pressed.emit()
	readonly_ok = _check(
		not _config_exists()
			and panel.enabled_ids() == enabled_before
			and panel.applied_order() == applied_before
			and panel.pending_disable() == pending_before
			and panel._world_refusal.is_empty()
			and FileAccess.get_file_as_bytes(fixture_abs) == fixture_bytes
			and _dir_entries(EXPORT_DIR) == ["mod_selection.tsv"]
			and FileAccess.get_file_as_string(export_abs) == text
			and panel.selection_copy_requests() == copy_requests_before + 1
			and panel.selection_export_requests() == export_requests_before + 1,
		"readonly.contract"
	) and readonly_ok
	var snap: Dictionary = panel.accessibility_snapshot()
	var entries: Dictionary = snap["entries"]
	readonly_ok = _check(
		(entries["selection_copy"] as Dictionary).get("name", "") == "Copy selection table"
			and (entries["selection_export"] as Dictionary).get("name", "")
				== "Export selection TSV"
			and (entries["selection_action_status"] as Dictionary).get("live", "")
				== "polite"
			and int(snap["counts"]["max_description"]) <= 200
			and (snap["counts"]["unlabelled"] as Array).is_empty()
			and panel._a11y_no_leak(snap),
		"readonly.a11y"
	) and readonly_ok

	_free_panel(panel)

	var all_ok := (
		copy_ok and export_ok and full_ok and escape_ok and missing_ok and empty_ok
		and bounds_ok and focus_ok and pad_ok and i18n_ok and readonly_ok
		and _failures.is_empty()
	)
	if all_ok:
		print(
			"MOD_SELECTION_EXPORT status=ok checks=%d copy=1 export=1 full=1 "
			% _checks
			+ "escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
		)
		print("MOD_SELECTION_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("MOD_SELECTION_EXPORT_FAIL %s" % failure)
	print("MOD_SELECTION_EXPORT status=failed checks=%d" % _checks)
	print("MOD_SELECTION_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition
