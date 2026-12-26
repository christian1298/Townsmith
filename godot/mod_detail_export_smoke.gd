extends Node

## Headless contract for the read-only selected-pack manifest Copy / Export TSV
## actions in the mod manager (`godot/mod_manager.tscn`; docs/06).
##
## Drives the real panel with `tests/mod_manager/packs_detail.json` and an
## isolated `mods.cfg`, then checks:
##
## - canonical Field/Value rows covering every modeled detail field, sorted
##   lists, deterministic text, and filter/search independence;
## - headless clipboard recording plus bounded polite status/live/a11y copy;
## - atomic `.tmp` + rename export to `user://exports/mod_detail.tsv`, overwrite,
##   directory target, and explicit IO failures without clobbering;
## - honest `— [Missing: ...]` values for unmodeled hash/files/dependencies;
## - TSV escaping for tabs, newlines, carriage returns, and quotes;
## - empty/no-pack/unavailable/oversize refusals that write nothing;
## - focusable Copy/Export controls, ring/Tab/Shift+Tab/Enter/Space/A/Ctrl+C,
##   focus retention across selection/filter/refresh, and Escape behavior;
## - read-only presentation: no config writes, no selection changes, unchanged
##   fixture and only the output TSV when export is activated.
##
## Prints:
##   MOD_DETAIL_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 \
##     absent=1 empty=1 bounds=1 focus=1 pad=1 readonly=1
##   MOD_DETAIL_EXPORT_SMOKE status=ok

const ModManagerScene = preload("res://mod_manager.tscn")

const DEFAULT_CONFIG := "user://mod_detail_export_smoke/mods.cfg"
const DEFAULT_FIXTURE := "res://tests/mod_manager/packs_detail.json"
const EMPTY_FIXTURE := "res://tests/mod_manager/empty.json"
const EXPORT_DIR := "user://exports"
const FAILURE_DIR := "user://mod_detail_export_smoke_fail"
const ALT_EXPORT_DIR := "user://mod_detail_export_smoke_alt"
const EXPECTED_FIELDS := [
	"id", "name", "version", "namespace", "hash", "files", "enabled",
	"selected", "state", "status", "detail", "message", "order_index",
	"order_total", "requires", "requires_count", "dependencies", "provides",
	"provides_count", "path", "missing_from_packs", "pack_errors",
	"error_count", "total_packs", "enabled_count", "applied_count",
	"selection_configured", "format_version", "source",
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


func _row_map(rows: Array) -> Dictionary:
	var out := {}
	for raw in rows:
		var cells: Array = raw
		if cells.size() >= 2:
			out[str(cells[0])] = str(cells[1])
	return out


func _row_fields(rows: Array) -> Array:
	var out: Array = []
	for raw in rows:
		var cells: Array = raw
		if cells.size() >= 2:
			out.append(str(cells[0]))
	return out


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
	var readonly_ok := true

	var fixture_abs := ProjectSettings.globalize_path(_fixture)
	var fixture_bytes := FileAccess.get_file_as_bytes(fixture_abs)
	var panel = _make_panel()
	_check(panel._rows.size() == 3, "setup.rows")
	_check(panel._order == ["alpha:core", "bravo:lib", "charlie:app"], "setup.order")
	_check(panel.enabled_ids() == ["alpha:core", "bravo:lib", "charlie:app"], "setup.enabled")
	_check(panel.applied_order() == ["alpha:core", "bravo:lib", "charlie:app"], "setup.applied")
	_check(not _config_exists(), "setup.no_cfg")
	_check(panel.export_filename() == "mod_detail.tsv", "setup.export_filename")
	_check(panel.export_path() == EXPORT_DIR.path_join("mod_detail.tsv"), "setup.export_path")
	_check(panel.export_limits().get("rows", -1) == 1024, "setup.rows_limit")
	_check(panel.export_limits().get("bytes", -1) == 1048576, "setup.bytes_limit")
	_check(panel.copy_button() != null and panel.copy_button().focus_mode == Control.FOCUS_ALL,
		"setup.copy_focusable")
	_check(panel.export_button() != null and panel.export_button().focus_mode == Control.FOCUS_ALL,
		"setup.export_focusable")
	_check(panel.detail_actions_visible(), "setup.actions_visible")
	_check(panel.detail_status_visible(), "setup.status_visible")

	# --- full=1: canonical selected-pack fields, sorted lists, determinism ----
	var export_abs := ProjectSettings.globalize_path(panel.export_path())
	var rows: Array = panel.export_rows()
	var fields := _row_fields(rows)
	var by_field := _row_map(rows)
	var text: String = panel.export_text()
	full_ok = _check(
		fields == EXPECTED_FIELDS and rows.size() == 29,
		"full.fields_order") and full_ok
	full_ok = _check(
		by_field.get("id", "") == "alpha:core"
			and by_field.get("name", "") == "Alpha Core"
			and by_field.get("version", "") == "1.0.0"
			and by_field.get("namespace", "") == "alpha"
			and by_field.get("hash", "") == "blake3:1111111111111111111111111111111111111111111111111111111111111111"
			and by_field.get("files", "") == "a.txt, m/c.txt, z/b.txt"
			and by_field.get("enabled", "") == "yes"
			and by_field.get("selected", "") == "yes"
			and by_field.get("state", "") == "enabled"
			and by_field.get("status", "") == "ok"
			and by_field.get("detail", "") == "ok"
			and by_field.get("message", "") == "Loaded cleanly"
			and by_field.get("order_index", "") == "1"
			and by_field.get("order_total", "") == "3"
			and by_field.get("requires", "") == "base, base:content@9.9.9"
			and by_field.get("requires_count", "") == "2"
			and by_field.get("dependencies", "") == "base, bravo:lib@1.2.0"
			and by_field.get("provides", "") == "alpha:api, alpha:z"
			and by_field.get("provides_count", "") == "2"
			and by_field.get("path", "") == "mods/alpha"
			and by_field.get("missing_from_packs", "") == "no"
			and by_field.get("pack_errors", "") == "none"
			and by_field.get("error_count", "") == "2"
			and by_field.get("total_packs", "") == "3"
			and by_field.get("enabled_count", "") == "3"
			and by_field.get("applied_count", "") == "3"
			and by_field.get("selection_configured", "") == "no"
			and by_field.get("format_version", "") == "1"
			and by_field.get("source", "") == "fixture",
		"full.alpha_values") and full_ok
	full_ok = _check(
		text.begins_with(
			"# Mod pack manifest detail — alpha:core\n"
			+ "# Rows: 29 · Missing: 0 · Order: 1 of 3\n"
			+ "# Scope: selected pack model; independent of list filter and search\n"
			+ "Field\tValue\n"
		)
		and text.ends_with("\n") and not text.contains("\r")
		and text.count("\n") == 3 + 1 + 29,
		"full.summary_header") and full_ok
	full_ok = _check(
		text.contains("id\talpha:core\n")
			and text.contains("requires\tbase, base:content@9.9.9\n")
			and text.contains("provides\talpha:api, alpha:z\n")
			and text.contains("source\tfixture\n"),
		"full.exact_rows") and full_ok
	# Lists sort deterministically regardless of payload array order.
	var saved_files = panel._ordered_packs[0]["files"]
	var saved_requires = panel._ordered_packs[0]["requires"]
	var saved_dependencies = panel._ordered_packs[0]["dependencies"]
	var saved_provides = panel._ordered_packs[0]["provides"]
	panel._ordered_packs[0]["files"] = ["a.txt", "z/b.txt", "m/c.txt"]
	panel._ordered_packs[0]["requires"] = ["base", "base:content@9.9.9"]
	panel._ordered_packs[0]["dependencies"] = ["bravo:lib@1.2.0", "base"]
	panel._ordered_packs[0]["provides"] = ["alpha:api", "alpha:z"]
	full_ok = _check(panel.export_text() == text, "full.list_order_independent") and full_ok
	panel._ordered_packs[0]["files"] = saved_files
	panel._ordered_packs[0]["requires"] = saved_requires
	panel._ordered_packs[0]["dependencies"] = saved_dependencies
	panel._ordered_packs[0]["provides"] = saved_provides
	# Detail remains full when the filter/search hides the selected pack.
	panel._select_index(2)
	panel.set_filter_text("zzz-no-match")
	full_ok = _check(
		panel.no_match_visible() and panel._detail_title.text == "No matching packs"
			and panel._selected_index == 2
			and str(_row_map(panel.export_rows()).get("id", "")) == "charlie:app"
			and panel.export_text().contains("message\t\"missing requires\t\"\"quoted\"\"\nsecond line\"\n")
			and panel.detail_actions_visible(),
		"full.filter_hidden_selected") and full_ok
	panel.clear_filter()
	panel._select_index(1)

	# --- escape=1: standard TSV quoting over tabs/newlines/quotes ------------
	escape_ok = _check(
		panel.tsv_escape("Quote \"q\"\ttab\nline")
			== "\"Quote \"\"q\"\"\ttab\nline\""
			and panel.tsv_escape("cr\rreturn") == "\"cr\rreturn\""
			and panel.format_tsv(["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z"]])
				== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.tsv") and escape_ok
	var bravo_rows := _row_map(panel.export_rows())
	var bravo_text: String = panel.export_text()
	escape_ok = _check(
		bravo_rows.get("name", "") == "A\tB \"q\"\nC"
			and bravo_text.contains("name\t\"A\tB \"\"q\"\"\nC\"\n")
			and bravo_text.count("\n") == 3 + 1 + 29 + 1
			and bravo_text.ends_with("\n"),
		"escape.export") and escape_ok

	# --- absent=1: missing hash/files/dependencies use honest `—` reasons ----
	absent_ok = _check(
		bravo_rows.get("hash", "") == "— [Missing: Payload does not model pack hash.]"
			and bravo_rows.get("files", "") == "— [Missing: Payload does not model pack files.]"
			and bravo_rows.get("dependencies", "")
				== "— [Missing: Payload does not model dependencies.]"
			and bravo_rows.get("message", "") == "— [Missing: Payload does not model pack message.]"
			and bravo_rows.get("requires", "") == "alpha:core@1.0.0"
			and bravo_rows.get("provides", "") == "none"
			and bravo_rows.get("order_index", "") == "2"
			and bravo_text.contains("# Mod pack manifest detail — bravo:lib\n")
			and bravo_text.contains("# Rows: 29 · Missing: 4 · Order: 2 of 3\n"),
		"absent.missing_reasons") and absent_ok
	# Selected error pack exposes its status/message/pack errors.
	panel._select_index(2)
	var charlie_rows := _row_map(panel.export_rows())
	absent_ok = _check(
		charlie_rows.get("status", "") == "error"
			and str(charlie_rows.get("detail", "")).contains("error · missing requires")
			and str(charlie_rows.get("pack_errors", "")).contains("charlie:app")
			and charlie_rows.get("order_index", "") == "3"
			and int(charlie_rows.get("error_count", "0")) >= 2,
		"absent.error_pack") and absent_ok
	panel._select_index(0)
	text = panel.export_text()
	rows = panel.export_rows()

	# --- copy=1: headless recording, exact text, bounded polite live status ---
	var copy_before: int = panel.copy_requests()
	var copied: Dictionary = panel.copy_manifest_detail()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copied.get("ok", false))
			and str(copied.get("status", "")) == "unavailable"
			and not bool(copied.get("clipboard", true))
			and not bool(copied.get("written", true))
			and str(copied.get("reason", "")) == "headless"
			and int(copied.get("rows", -1)) == 29
			and str(copied.get("text", "")) == text
			and panel.last_copied_text() == text
			and not FileAccess.file_exists(export_abs),
		"copy.headless_record") and copy_ok
	copy_ok = _check(
		panel.detail_status_text() == "Clipboard unavailable; 29 manifest rows recorded."
			and panel.detail_status_text().length() <= 160
			and panel.detail_status_visible()
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement() == panel.detail_status_text()
			and panel.last_announcement().length() <= 160
			and panel._detail_status_label.accessibility_live == 1
			and panel._detail_status_label.accessibility_name == "Manifest action status"
			and panel._detail_status_label.accessibility_description.length() <= 200
			and panel.last_copy_result().get("status", "") == "unavailable",
		"copy.status_live") and copy_ok
	var copy_button_before: int = panel.copy_requests()
	panel.copy_button().pressed.emit()
	copy_ok = _check(panel.copy_requests() == copy_button_before + 1, "copy.button_wired") and copy_ok
	panel._set_focus("copy")
	var ctrl_before: int = panel.copy_requests()
	panel._unhandled_input(_key_event(KEY_C, true))
	copy_ok = _check(
		panel.copy_requests() == ctrl_before + 1 and panel._last_action == "copy_detail",
		"copy.ctrl_c_focus") and copy_ok
	panel._set_focus("search")
	panel.search_node().grab_focus()
	var search_ctrl_before: int = panel.copy_requests()
	panel._last_action = ""
	panel._unhandled_input(_key_event(KEY_C, true))
	copy_ok = _check(
		panel.copy_requests() == search_ctrl_before
			and panel._last_action == "",
		"copy.ctrl_c_search_ignored") and copy_ok
	panel._set_focus("list")

	# --- export=1: atomic .tmp + rename, overwrite, dir target, IO failures ---
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_manifest_detail()
	export_ok = _check(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false)) and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false)) and int(exported.get("rows", -1)) == 29
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == text
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp")
			and panel.detail_status_text() == "Exported 29 manifest rows to mod_detail.tsv."
			and panel.last_announcement_kind() == "export"
			and panel.last_exported_text() == text and panel.last_export_path() == export_abs
			and panel.last_export_result().get("status", "") == "exported",
		"export.atomic_result") and export_ok
	_write_text(export_abs, "OLD\n")
	var overwritten: Dictionary = panel.export_manifest_detail()
	export_ok = _check(
		bool(overwritten.get("ok", false)) and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite") and export_ok
	var dir_target: Dictionary = panel.export_manifest_detail(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("mod_detail.tsv")
			and FileAccess.get_file_as_string(export_abs) == text,
		"export.dir_target") and export_ok
	var alt_abs := ProjectSettings.globalize_path(ALT_EXPORT_DIR.path_join("mod_detail.tsv"))
	panel.set_export_dir(ALT_EXPORT_DIR)
	export_ok = _check(
		panel.export_path() == ALT_EXPORT_DIR.path_join("mod_detail.tsv"),
		"export.injectable_dir_path") and export_ok
	var alt_result: Dictionary = panel.export_manifest_detail()
	export_ok = _check(
		bool(alt_result.get("ok", false)) and FileAccess.get_file_as_string(alt_abs) == text,
		"export.injectable_dir_write") and export_ok
	panel.set_export_dir("")
	# Existing directory at the final filename is refused without touching it.
	var fail_root := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(fail_root)
	var dir_block := fail_root.path_join("dir_block")
	DirAccess.make_dir_recursive_absolute(dir_block.path_join("mod_detail.tsv"))
	var dir_refused: Dictionary = panel.export_manifest_detail(dir_block.path_join("mod_detail.tsv"))
	export_ok = _check(
		not bool(dir_refused.get("ok", true))
			and str(dir_refused.get("status", "")) == "failed"
			and str(dir_refused.get("error", "")) == "target_is_directory"
			and DirAccess.dir_exists_absolute(dir_block.path_join("mod_detail.tsv"))
			and FileAccess.get_file_as_string(export_abs) == text,
		"export.directory_refused") and export_ok
	# Parent file blocks mkdir; final file untouched.
	var blocker := fail_root.path_join("blocker")
	_write_text(blocker, "x")
	var failed: Dictionary = panel.export_manifest_detail(blocker.path_join("mod_detail.tsv"))
	export_ok = _check(
		not bool(failed.get("ok", true)) and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and panel.detail_status_text().begins_with("Export failed:")
			and panel.detail_status_text().length() <= 160
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(blocker.path_join("mod_detail.tsv")),
		"export.failure_no_clobber") and export_ok

	# --- bounds=1: row/byte/default 1 MiB caps refuse without clobbering -----
	panel.set_export_bounds(5, 0)
	var row_bounded: Dictionary = panel.export_manifest_detail()
	var row_copy_bounded: Dictionary = panel.copy_manifest_detail()
	bounds_ok = _check(
		not bool(row_bounded.get("ok", true)) and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and panel.detail_status_text() == "Pack manifest detail too large to copy."
			and not bool(row_copy_bounded.get("ok", true))
			and str(row_copy_bounded.get("status", "")) == "too_large"
			and str(row_copy_bounded.get("reason", "")) == "too_large"
			and str(row_copy_bounded.get("text", "x")).is_empty()
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.rows") and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_manifest_detail()
	bounds_ok = _check(
		not bool(byte_bounded.get("ok", true)) and str(byte_bounded.get("error", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.bytes") and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore") and bounds_ok
	var saved_message = panel._ordered_packs[0]["message"]
	panel._ordered_packs[0]["message"] = "x".repeat(1100000)
	var huge_export: Dictionary = panel.export_manifest_detail()
	bounds_ok = _check(
		not bool(huge_export.get("ok", true)) and str(huge_export.get("error", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.default_1mib") and bounds_ok
	panel._ordered_packs[0]["message"] = saved_message

	# --- focus=1: ring, Tab/Shift+Tab, Enter/Space/A, retention, Escape ------
	panel._select_index(0)
	panel._set_focus("list")
	focus_ok = _check(
		panel._focus == "list"
			and panel.get_viewport().gui_get_focus_owner() == panel._rows[0],
		"focus.start") and focus_ok
	var ring: Dictionary = panel.gamepad_action("ui_right")
	focus_ok = _check(
		str(ring.get("focus", "")) == "copy"
			and panel._focus == "copy"
			and panel.get_viewport().gui_get_focus_owner() == panel.copy_button()
			and panel._focus_label.text == "Focus: Copy manifest detail",
		"focus.right_copy") and focus_ok
	ring = panel.gamepad_action("ui_right")
	focus_ok = _check(
		str(ring.get("focus", "")) == "export"
			and panel._focus == "export"
			and panel.get_viewport().gui_get_focus_owner() == panel.export_button()
			and panel._focus_label.text == "Focus: Export manifest TSV",
		"focus.right_export") and focus_ok
	ring = panel.gamepad_action("ui_left")
	focus_ok = _check(str(ring.get("focus", "")) == "copy", "focus.left_copy") and focus_ok
	ring = panel.gamepad_action("ui_left")
	focus_ok = _check(str(ring.get("focus", "")) == "list", "focus.left_list") and focus_ok
	# Tab / Shift+Tab traverse the same ring.
	panel._set_focus("copy")
	panel._unhandled_input(_key_event(KEY_TAB))
	focus_ok = _check(
		panel._focus == "export"
			and panel.get_viewport().gui_get_focus_owner() == panel.export_button(),
		"focus.tab_export") and focus_ok
	panel._unhandled_input(_key_event(KEY_TAB, false, true))
	focus_ok = _check(
		panel._focus == "copy"
			and panel.get_viewport().gui_get_focus_owner() == panel.copy_button(),
		"focus.shift_tab_copy") and focus_ok
	panel._set_focus("search")
	panel._unhandled_input(_key_event(KEY_TAB, false, true))
	focus_ok = _check(panel._focus == "open_browser", "focus.search_shift_tab_wrap") and focus_ok
	# Enter, Space, and gamepad A activate the focused detail action.
	panel._set_focus("copy")
	var enter_before: int = panel.copy_requests()
	panel._unhandled_input(_key_event(KEY_ENTER))
	focus_ok = _check(
		panel.copy_requests() == enter_before + 1 and panel._focus == "copy",
		"focus.enter_copy") and focus_ok
	panel._set_focus("export")
	var space_before: int = panel.export_requests()
	panel._unhandled_input(_key_event(KEY_SPACE))
	focus_ok = _check(
		panel.export_requests() == space_before + 1 and panel._focus == "export",
		"focus.space_export") and focus_ok
	panel._set_focus("copy")
	var a_before: int = panel.copy_requests()
	var a_snap: Dictionary = panel.gamepad_action("ui_accept")
	focus_ok = _check(
		panel.copy_requests() == a_before + 1
			and str(a_snap.get("focus", "")) == "copy",
		"focus.pad_a_copy") and focus_ok
	panel._set_focus("export")
	var export_a_before: int = panel.export_requests()
	panel.gamepad_action("ui_accept")
	focus_ok = _check(
		panel.export_requests() == export_a_before + 1 and panel._focus == "export",
		"focus.pad_a_export") and focus_ok
	# Focus retention across selection, filter, no-match, and refresh.
	panel._set_focus("copy")
	panel._select_index(1)
	focus_ok = _check(
		panel._focus == "copy"
			and panel.get_viewport().gui_get_focus_owner() == panel.copy_button(),
		"focus.retain_selection") and focus_ok
	panel.set_filter_text("bravo")
	focus_ok = _check(
		panel._focus == "copy"
			and panel.get_viewport().gui_get_focus_owner() == panel.copy_button(),
		"focus.retain_filter") and focus_ok
	panel._set_focus("export")
	panel.set_filter_text("zzz-no-match")
	focus_ok = _check(
		panel._focus == "export"
			and panel.get_viewport().gui_get_focus_owner() == panel.export_button(),
		"focus.retain_nomatch") and focus_ok
	panel.clear_filter()
	panel._reload()
	focus_ok = _check(
		panel._focus == "export"
			and panel.get_viewport().gui_get_focus_owner() == panel.export_button()
			and panel._focus_label.text == "Focus: Export manifest TSV",
		"focus.retain_refresh") and focus_ok
	# Escape is unaffected: it never copies/exports and returns to the list.
	panel._set_focus("export")
	var esc_copy_before: int = panel.copy_requests()
	var esc_export_before: int = panel.export_requests()
	var esc_snap: Dictionary = panel.gamepad_action("ui_cancel")
	focus_ok = _check(
		str(esc_snap.get("focus", "")) == "list"
			and panel._focus == "list"
			and panel.get_viewport().gui_get_focus_owner() == panel._rows[panel._selected_index]
			and panel.copy_requests() == esc_copy_before
			and panel.export_requests() == esc_export_before,
		"focus.escape_list") and focus_ok

	# --- pad=1: pad ring/action entry points remain deterministic -------------
	var pad_ok_local := true
	panel._set_focus("list")
	var pad: Dictionary = panel.gamepad_action("ui_right")
	pad_ok_local = _check(str(pad.get("focus", "")) == "copy", "pad.right_copy") and pad_ok_local
	pad = panel.gamepad_action("ui_right")
	pad_ok_local = _check(str(pad.get("focus", "")) == "export", "pad.right_export") and pad_ok_local
	pad = panel.gamepad_action("ui_right")
	pad_ok_local = _check(str(pad.get("focus", "")) == "errors", "pad.right_errors") and pad_ok_local
	pad = panel.gamepad_action("ui_left")
	pad_ok_local = _check(str(pad.get("focus", "")) == "export", "pad.left_export") and pad_ok_local
	var pad_copy_before: int = panel.copy_requests()
	panel.gamepad_action("copy_detail")
	pad_ok_local = _check(
		panel.copy_requests() == pad_copy_before + 1 and panel._last_action == "copy_detail",
		"pad.action_copy_detail") and pad_ok_local
	var pad_export_before: int = panel.export_requests()
	panel.gamepad_action("export_detail")
	pad_ok_local = _check(
		panel.export_requests() == pad_export_before + 1 and panel._last_action == "export_detail",
		"pad.action_export_detail") and pad_ok_local
	_check(pad_ok_local, "pad.contract")
	pad_ok = pad_ok_local

	# --- empty/absent/unavailable refusals write nothing ----------------------
	var preserved_export := FileAccess.get_file_as_string(export_abs)
	panel._selected_index = 99
	var absent_copy: Dictionary = panel.copy_manifest_detail()
	var absent_export: Dictionary = panel.export_manifest_detail()
	empty_ok = _check(
		str(absent_copy.get("status", "")) == "absent"
			and str(absent_copy.get("reason", "")) == "no_pack"
			and str(absent_copy.get("text", "x")).is_empty()
			and str(absent_export.get("status", "")) == "absent"
			and str(absent_export.get("error", "")) == "no_pack"
			and panel.detail_status_text() == "No pack selected; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == preserved_export,
		"empty.absent_refuse") and empty_ok
	panel._selected_index = 0
	panel._load_error = "missing_file"
	var unavailable_copy: Dictionary = panel.copy_manifest_detail()
	var unavailable_export: Dictionary = panel.export_manifest_detail()
	empty_ok = _check(
		str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "missing_file"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "missing_file"
			and panel.detail_status_text() == "Pack manifest unavailable; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == preserved_export,
		"empty.unavailable_refuse") and empty_ok
	panel._load_error = ""
	panel._payload_path = EMPTY_FIXTURE
	panel._load_payload()
	panel._render()
	empty_ok = _check(
		panel.export_rows().is_empty() and panel.export_text() == ""
			and not panel.export_within_bounds()
			and not panel.detail_actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and panel.copy_button().focus_mode == Control.FOCUS_NONE
			and panel.export_button().focus_mode == Control.FOCUS_NONE,
		"empty.state_disabled") and empty_ok
	var empty_copy: Dictionary = panel.copy_manifest_detail()
	var empty_export: Dictionary = panel.export_manifest_detail()
	empty_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and panel.detail_status_text() == "No pack manifest to export."
			and FileAccess.get_file_as_string(export_abs) == preserved_export,
		"empty.empty_refuse") and empty_ok
	panel._payload_path = _fixture
	panel._load_payload()
	panel._render()
	_check(panel.export_text() == text, "empty.restore_fixture")

	# --- readonly=1: no config writes, no selection change, only export file --
	var export_entries: Array = []
	var export_abs_dir := ProjectSettings.globalize_path(EXPORT_DIR)
	var dir := DirAccess.open(export_abs_dir)
	if dir != null:
		dir.list_dir_begin()
		var entry := dir.get_next()
		while entry != "":
			if entry != "." and entry != "..":
				export_entries.append(entry)
			entry = dir.get_next()
		dir.list_dir_end()
	export_entries.sort()
	readonly_ok = _check(
		not _config_exists()
			and panel.enabled_ids() == ["alpha:core", "bravo:lib", "charlie:app"]
			and panel.applied_order() == ["alpha:core", "bravo:lib", "charlie:app"]
			and panel._pending_disable.is_empty()
			and panel._world_refusal.is_empty()
			and FileAccess.get_file_as_bytes(fixture_abs) == fixture_bytes
			and export_entries == ["mod_detail.tsv"]
			and FileAccess.get_file_as_string(export_abs) == text,
		"readonly.contract") and readonly_ok
	var snap: Dictionary = panel.accessibility_snapshot()
	var entries: Dictionary = snap["entries"]
	readonly_ok = _check(
		(entries["detail_copy"] as Dictionary).get("name", "") == "Copy manifest detail"
			and (entries["detail_export"] as Dictionary).get("name", "") == "Export manifest TSV"
			and (entries["detail_action_status"] as Dictionary).get("live", "") == "polite"
			and int(snap["counts"]["max_description"]) <= 200
			and (snap["counts"]["unlabelled"] as Array).is_empty()
			and panel._a11y_no_leak(snap),
		"readonly.a11y") and readonly_ok

	_free_panel(panel)

	var all_ok := (
		copy_ok and export_ok and full_ok and escape_ok and absent_ok
		and empty_ok and bounds_ok and focus_ok and pad_ok and readonly_ok
		and _failures.is_empty()
	)
	if all_ok:
		print(
			"MOD_DETAIL_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 "
			% _checks
			+ "absent=1 empty=1 bounds=1 focus=1 pad=1 readonly=1"
		)
		print("MOD_DETAIL_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("MOD_DETAIL_EXPORT_FAIL %s" % failure)
	print("MOD_DETAIL_EXPORT status=failed checks=%d" % _checks)
	print("MOD_DETAIL_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition
