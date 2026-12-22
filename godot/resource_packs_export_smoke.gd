extends Node

## Headless contract for the resource-pack Copy / Export TSV actions
## (docs/06 §6.0).
##
## Drives the real resource-pack preview scene with fixture packs:
##   copy     - focusable Copy action, click, Ctrl+C, and API copy record the
##              full modeled table; headless clipboard reports unavailable,
##              an injected seam records the exact text
##   export   - focusable Export action and API write deterministic atomic
##              `user://exports/resource_packs.tsv` (injectable dir);
##              overwrite, directory target, row/byte caps, and IO refusals
##   full     - fixed 12 columns and every modeled row in ID order,
##              independent of stack order, list selection, and scroll
##   escape   - tabs, newlines, carriage returns, and backslashes escape so the
##              column shape survives; LF endings and a trailing newline
##   missing  - absent/unreadable fields render `—` with a localized Missing
##              reason; no value is fabricated
##   empty    - no modeled rows refuse Copy/Export without text or a file
##   bounds   - 1,024-row / 1 MiB caps and tightened test hooks refuse safely
##   focus    - the pair joins the list ring with Left/Right switching
##   pad      - D-pad pair switch and accept route deterministically
##   i18n     - EN/DE header, summary, Missing reasons, bounded a11y; no raw
##              keys leak into the export
##   readonly - copy/export never touch a pack file, the loaded stack, or a
##              settings file
##
## Prints:
##   RESOURCE_PACKS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 \
##     escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const ResourcePacks = preload("res://resource_packs.gd")
const WorldI18n = preload("res://world_i18n.gd")

const FIXTURE_ROOT := "res://tests/resource_packs"
const STACK := [
	FIXTURE_ROOT + "/export/ghost",
	FIXTURE_ROOT + "/beta",
	FIXTURE_ROOT + "/tiles",
	FIXTURE_ROOT + "/export/escaping",
	FIXTURE_ROOT + "/alpha",
]
const EXPORT_DIR := "user://resource_packs_export_smoke_exports"
const FAILURE_DIR := "user://resource_packs_export_smoke_fail"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120

const COL_ID := 0
const COL_NAME := 1
const COL_VERSION := 2
const COL_NAMESPACE := 3
const COL_SOURCE := 4
const COL_ROOT := 5
const COL_OVERRIDES := 6
const COL_WINS := 7
const COL_MISSING := 8
const COL_BYTES := 9
const COL_STATE := 10
const COL_REASON := 11
const COL_COUNT := 12

const EN_COLUMNS := [
	"ID", "Name", "Version", "Namespace", "Source", "Root", "Overrides",
	"Wins", "Missing", "Bytes", "State", "Reason",
]
const DE_COLUMNS := [
	"ID", "Name", "Version", "Namensraum", "Quelle", "Pfad",
	"Überschreibungen", "Wirksam", "Fehlend", "Bytes", "Status", "Grund",
]
const EN_SUMMARY := "Resource packs — 5 packs · 4 effective · 2 missing"
const DE_SUMMARY := "Ressourcenpakete — 5 Pakete · 4 wirksam · 2 fehlend"

const EXPORT_I18N_KEYS := [
	"base.ui.resource_packs.export.copy",
	"base.ui.resource_packs.export.export",
	"base.ui.resource_packs.export.a11y.copy",
	"base.ui.resource_packs.export.a11y.copy_desc",
	"base.ui.resource_packs.export.a11y.export",
	"base.ui.resource_packs.export.a11y.export_desc",
	"base.ui.resource_packs.export.a11y.live",
	"base.ui.resource_packs.export.a11y.live_idle",
	"base.ui.resource_packs.export.list",
	"base.ui.resource_packs.export.list_desc",
	"base.ui.resource_packs.export.copied",
	"base.ui.resource_packs.export.copy_unavailable",
	"base.ui.resource_packs.export.copy_empty",
	"base.ui.resource_packs.export.exported",
	"base.ui.resource_packs.export.export_failed",
	"base.ui.resource_packs.export.export_too_large",
	"base.ui.resource_packs.export.export_empty",
	"base.ui.resource_packs.export.summary",
	"base.ui.resource_packs.export.missing_cell",
	"base.ui.resource_packs.export.column.id",
	"base.ui.resource_packs.export.column.name",
	"base.ui.resource_packs.export.column.version",
	"base.ui.resource_packs.export.column.namespace",
	"base.ui.resource_packs.export.column.source",
	"base.ui.resource_packs.export.column.root",
	"base.ui.resource_packs.export.column.overrides",
	"base.ui.resource_packs.export.column.wins",
	"base.ui.resource_packs.export.column.missing",
	"base.ui.resource_packs.export.column.bytes",
	"base.ui.resource_packs.export.column.state",
	"base.ui.resource_packs.export.column.reason",
	"base.ui.resource_packs.export.source.pack",
	"base.ui.resource_packs.export.state.enabled",
	"base.ui.resource_packs.export.state.disabled",
	"base.ui.resource_packs.export.reason.no_name",
	"base.ui.resource_packs.export.reason.no_version",
	"base.ui.resource_packs.export.reason.no_namespace",
	"base.ui.resource_packs.export.reason.no_root",
	"base.ui.resource_packs.export.reason.no_files",
	"base.ui.resource_packs.export.reason.missing_assets",
	"base.ui.resource_packs.export.reason.tiles",
]

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _cell(row: Array, index: int) -> String:
	return str(row[index]) if index < row.size() else ""


func _row_by_id(rows: Array, id: String) -> Array:
	for row in rows:
		if _cell(row, COL_ID) == id:
			return row
	return []


func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func _bytes(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _file_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	var size := int(file.get_length())
	file.close()
	return size


func _write_text(path: String, text: String) -> bool:
	var absolute := ProjectSettings.globalize_path(path)
	var dir := absolute.get_base_dir()
	if not dir.is_empty() and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _remove_tree(path: String) -> void:
	if path.is_empty():
		return
	var absolute := ProjectSettings.globalize_path(path)
	var dir := DirAccess.open(absolute)
	if dir == null:
		if FileAccess.file_exists(absolute):
			DirAccess.remove_absolute(absolute)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := absolute.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute)


func _list_files(dir_path: String) -> Array:
	var out: Array = []
	var absolute := ProjectSettings.globalize_path(dir_path)
	if not DirAccess.dir_exists_absolute(absolute):
		return out
	var dir := DirAccess.open(absolute)
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != ".." and not dir.current_is_dir():
			out.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


func _list_files_recursive(root: String) -> Array:
	var out: Array = []
	var absolute := ProjectSettings.globalize_path(root)
	var dir := DirAccess.open(absolute)
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := absolute.path_join(entry)
			if dir.current_is_dir():
				out.append_array(_list_files_recursive(child))
			else:
				out.append(child)
		entry = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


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

	var en_i18n = WorldI18n.new("en")
	var de_i18n = WorldI18n.new("de")
	ResourcePacks.reset_export_state()
	_remove_tree(ProjectSettings.globalize_path(EXPORT_DIR))
	_remove_tree(ProjectSettings.globalize_path(FAILURE_DIR))

	var preview = load("res://resource_preview.tscn").instantiate()
	preview.smoke_mode = true
	add_child(preview)
	for _index in 3:
		await get_tree().process_frame

	# --- default path/limits and controls ------------------------------------
	preview.export_set_dir("")
	preview.export_set_bounds(0, 0)
	preview.export_set_clipboard_seam(Callable())
	empty_ok = _check(
		preview.export_filename() == "resource_packs.tsv"
			and preview.export_path() == "user://exports/resource_packs.tsv"
			and preview.export_limits() == {"rows": 1024, "bytes": 1048576},
		"default_path_limits"
	) and empty_ok

	var status: Dictionary = preview.load_packs(STACK)
	full_ok = _check(bool(status.get("ok", false)), "stack_load") and full_ok
	full_ok = _check(int(status.get("packs", 0)) == 5, "stack_packs") and full_ok
	full_ok = _check(int(status.get("effective", 0)) == 4, "stack_effective") and full_ok
	full_ok = _check(int(status.get("missing", 0)) == 2, "stack_missing") and full_ok

	var copy_button: Button = preview.copy_button()
	var export_button: Button = preview.export_button()
	var pack_list: ItemList = preview.pack_list()
	var sort_button: Button = preview.sort_button()
	full_ok = _check(
		copy_button != null
			and export_button != null
			and pack_list != null
			and sort_button != null
			and copy_button.is_visible_in_tree()
			and export_button.is_visible_in_tree()
			and copy_button.focus_mode == Control.FOCUS_ALL
			and export_button.focus_mode == Control.FOCUS_ALL
			and sort_button.focus_mode == Control.FOCUS_ALL
			and copy_button.text == "Copy"
			and export_button.text == "Export TSV"
			and pack_list.item_count == 5,
		"controls"
	) and full_ok

	# --- full modeled table, deterministic order ----------------------------
	var rows: Array = preview.export_rows()
	full_ok = _check(
		preview.export_columns() == EN_COLUMNS
			and EN_COLUMNS.size() == COL_COUNT
			and rows.size() == 5,
		"row_header"
	) and full_ok
	var shaped := true
	for row in rows:
		if row.size() != COL_COUNT:
			shaped = false
	full_ok = _check(shaped, "row_shape") and full_ok
	var ids: Array = []
	for row in rows:
		ids.append(_cell(row, COL_ID))
	full_ok = _check(
		ids == ["alpha:ui", "beta:ui", "escape:ui", "ghost:ui", "tiles:override"],
		"row_order"
	) and full_ok

	var alpha := _row_by_id(rows, "alpha:ui")
	var beta := _row_by_id(rows, "beta:ui")
	var tile := _row_by_id(rows, "tiles:override")
	var alpha_bytes := (
		_file_size(FIXTURE_ROOT + "/alpha/textures/build.tres")
		+ _file_size(FIXTURE_ROOT + "/alpha/textures/road.tres")
	)
	full_ok = _check(
		_cell(alpha, COL_NAME) == "Alpha UI"
			and _cell(alpha, COL_VERSION) == "1.0.0"
			and _cell(alpha, COL_NAMESPACE) == "alpha"
			and _cell(alpha, COL_SOURCE) == "Resource pack"
			and _cell(alpha, COL_ROOT) == FIXTURE_ROOT + "/alpha"
			and _cell(alpha, COL_OVERRIDES) == "2"
			and _cell(alpha, COL_WINS) == "1"
			and _cell(alpha, COL_MISSING) == "0"
			and _cell(alpha, COL_BYTES) == str(alpha_bytes)
			and _cell(alpha, COL_STATE) == "Enabled"
			and _cell(beta, COL_WINS) == "2"
			and _cell(beta, COL_MISSING) == "1"
			and _cell(beta, COL_BYTES)
				== str(_file_size(FIXTURE_ROOT + "/beta/textures/build.tres"))
			and _cell(beta, COL_REASON).contains("1")
			and _cell(tile, COL_REASON).contains("Tile document rejected"),
		"row_fields"
	) and full_ok

	# A local selection only changes the Enabled cell, never the row set.
	var subset_rows: Array = preview.export_rows(["alpha:ui"])
	missing_ok = _check(
		_cell(_row_by_id(subset_rows, "alpha:ui"), COL_STATE) == "Enabled"
			and _cell(_row_by_id(subset_rows, "beta:ui"), COL_STATE)
				== "Disabled"
			and subset_rows.size() == rows.size(),
		"enabled_subset"
	) and missing_ok

	# Stack order must not matter.
	var reversed_stack: Array = STACK.duplicate()
	reversed_stack.reverse()
	var other = load("res://resource_preview.tscn").instantiate()
	other.smoke_mode = true
	add_child(other)
	await get_tree().process_frame
	other.load_packs(reversed_stack)
	full_ok = _check(other.export_rows() == rows, "row_order_independent") and full_ok
	other.queue_free()

	var text_before: String = preview.export_text()
	full_ok = _check(
		text_before.begins_with("# " + EN_SUMMARY + "\n")
			and text_before.ends_with("\n")
			and not text_before.contains("\r")
			and text_before.count("\n") == rows.size() + 2,
		"text_shape"
	) and full_ok

	# Selection and scroll never filter the export.
	pack_list.select(3)
	pack_list.get_v_scroll_bar().value = 100.0
	full_ok = _check(
		preview.export_text() == text_before, "selection_scroll_independent"
	) and full_ok
	pack_list.select(0)

	# --- escaping -----------------------------------------------------------
	var escape_row := _row_by_id(rows, "escape:ui")
	var raw_name := "Tab\tName\\Line\nTwo"
	var escaped := ResourcePacks.escape_tsv(raw_name)
	escape_ok = _check(
		_cell(escape_row, COL_NAME) == raw_name
			and escaped.contains("\\t")
			and escaped.contains("\\n")
			and escaped.contains("\\\\")
			and text_before.contains(escaped)
			and not text_before.contains(raw_name),
		"escape_cells"
	) and escape_ok

	# --- missing values -----------------------------------------------------
	var ghost := _row_by_id(rows, "ghost:ui")
	missing_ok = _check(
		_cell(ghost, COL_BYTES).begins_with("— [")
			and _cell(ghost, COL_BYTES).contains("Missing:")
			and _cell(ghost, COL_STATE) == "Enabled",
		"missing_cells"
	) and missing_ok

	# --- empty refusal ------------------------------------------------------
	var empty := ResourcePacks.new()
	var empty_target := EXPORT_DIR.path_join("empty.tsv")
	var empty_copy := empty.copy_export(en_i18n)
	var empty_export := empty.export_tsv(en_i18n, empty_target)
	empty_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "no_rows"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and not FileAccess.file_exists(empty_target),
		"empty_refusal"
	) and empty_ok

	# A stack that fails to load models no rows: refuse without writing.
	var failed_stack: Dictionary = preview.load_packs([
		FIXTURE_ROOT + "/hot_reload/broken"
	])
	var failed_target := EXPORT_DIR.path_join("failed.tsv")
	var failed_export: Dictionary = preview.export_tsv(failed_target)
	empty_ok = _check(
		not bool(failed_stack.get("ok", true))
			and preview.export_rows().is_empty()
			and str(failed_export.get("status", "")) == "empty"
			and not FileAccess.file_exists(failed_target),
		"failed_stack_refusal"
	) and empty_ok
	preview.load_packs(STACK)

	# --- copy ---------------------------------------------------------------
	var copy_before: int = preview.copy_requests()
	var headless_copy: Dictionary = preview.copy_export()
	copy_ok = _check(
		preview.copy_requests() == copy_before + 1
			and bool(headless_copy.get("ok", false))
			and str(headless_copy.get("status", "")) == "unavailable"
			and str(headless_copy.get("reason", "")) == "headless"
			and not bool(headless_copy.get("clipboard", true))
			and not bool(headless_copy.get("written", true))
			and str(headless_copy.get("text", "")) == text_before,
		"copy_headless"
	) and copy_ok

	var recorded: Array = []
	var seam := func(text: String) -> bool:
		recorded.append(text)
		return true
	preview.export_set_clipboard_seam(seam)
	var seam_copy: Dictionary = preview.copy_export()
	copy_ok = _check(
		bool(seam_copy.get("ok", false))
			and str(seam_copy.get("status", "")) == "copied"
			and bool(seam_copy.get("clipboard", false))
			and bool(seam_copy.get("written", false))
			and recorded.size() == 1
			and str(recorded[0]) == text_before
			and preview.last_kind() == "copy",
		"copy_seam"
	) and copy_ok

	var refused := func(_text: String) -> bool:
		return false
	preview.export_set_clipboard_seam(refused)
	var refused_copy: Dictionary = preview.copy_export()
	copy_ok = _check(
		str(refused_copy.get("status", "")) == "unavailable"
			and str(refused_copy.get("reason", "")) == "seam_refused"
			and not bool(refused_copy.get("written", true)),
		"copy_seam_refused"
	) and copy_ok
	preview.export_set_clipboard_seam(seam)

	copy_button.grab_focus()
	var button_before: int = preview.copy_requests()
	copy_button.pressed.emit()
	copy_ok = _check(
		preview.copy_requests() == button_before + 1, "copy_button"
	) and copy_ok
	var ctrl_before: int = preview.copy_requests()
	preview._unhandled_input(_key(KEY_C, true))
	copy_ok = _check(
		preview.copy_requests() == ctrl_before + 1, "copy_ctrl_c"
	) and copy_ok

	# --- export -------------------------------------------------------------
	preview.export_set_dir(EXPORT_DIR)
	var export_result: Dictionary = preview.export_tsv()
	var target := EXPORT_DIR.path_join("resource_packs.tsv")
	export_ok = _check(
		bool(export_result.get("ok", false))
			and str(export_result.get("status", "")) == "exported"
			and bool(export_result.get("written", false))
			and FileAccess.file_exists(target)
			and _read_text(target) == text_before
			and _list_files(EXPORT_DIR) == ["resource_packs.tsv"]
			and int(export_result.get("bytes", -1))
				== text_before.to_utf8_buffer().size(),
		"export_atomic"
	) and export_ok

	_write_text(target, "stale")
	var overwrite: Dictionary = preview.export_tsv()
	export_ok = _check(
		str(overwrite.get("status", "")) == "exported"
			and _read_text(target) == text_before,
		"export_overwrite"
	) and export_ok

	var via_dir: Dictionary = preview.export_tsv(EXPORT_DIR + "/")
	export_ok = _check(
		str(via_dir.get("status", "")) == "exported"
			and str(via_dir.get("path", "")).ends_with("resource_packs.tsv"),
		"export_directory_target"
	) and export_ok
	var export_status := str(preview.export_snapshot().get("status", ""))
	export_ok = _check(
		export_status.contains("resource_packs.tsv")
			and export_status.length() <= A11Y_STATUS_LIMIT,
		"export_status"
	) and export_ok

	# --- bounds -------------------------------------------------------------
	preview.export_set_bounds(2, 1048576)
	var rows_cap: Dictionary = preview.export_tsv()
	bounds_ok = _check(
		str(rows_cap.get("status", "")) == "too_large"
			and str(rows_cap.get("reason", "")) == "rows_cap"
			and not bool(rows_cap.get("written", true)),
		"rows_cap"
	) and bounds_ok
	preview.export_set_bounds(1024, 10)
	var bytes_cap: Dictionary = preview.export_tsv()
	bounds_ok = _check(
		str(bytes_cap.get("status", "")) == "too_large"
			and str(bytes_cap.get("reason", "")) == "bytes_cap",
		"bytes_cap"
	) and bounds_ok
	preview.export_set_bounds(0, 0)
	bounds_ok = _check(
		preview.export_limits() == {"rows": 1024, "bytes": 1048576},
		"bounds_restore"
	) and bounds_ok

	# A file where the export directory should be fails without clobbering.
	_write_text(FAILURE_DIR, "blocker")
	var failed: Dictionary = preview.export_tsv(
		FAILURE_DIR.path_join("resource_packs.tsv")
	)
	bounds_ok = _check(
		str(failed.get("status", "")) == "failed"
			and str(failed.get("reason", "")) == "mkdir_failed"
			and not bool(failed.get("written", true))
			and _read_text(FAILURE_DIR) == "blocker",
		"export_mkdir_failed"
	) and bounds_ok
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FAILURE_DIR))

	# --- focus ring ---------------------------------------------------------
	focus_ok = _check(
		pack_list.focus_neighbor_bottom == pack_list.get_path_to(copy_button)
			and pack_list.focus_neighbor_top
				== pack_list.get_path_to(sort_button)
			and copy_button.focus_neighbor_top
				== copy_button.get_path_to(pack_list)
			and copy_button.focus_neighbor_right
				== copy_button.get_path_to(export_button)
			and export_button.focus_neighbor_left
				== export_button.get_path_to(copy_button)
			and export_button.focus_neighbor_bottom
				== export_button.get_path_to(sort_button),
		"focus_neighbors"
	) and focus_ok
	var inside := true
	var control: Control = pack_list
	var seen: Array = []
	var steps := 0
	while steps < 16:
		steps += 1
		seen.append(control)
		var next := control.get_node_or_null(control.focus_neighbor_bottom)
		if not (next is Control):
			inside = false
			break
		control = next
		if control == pack_list:
			break
	focus_ok = _check(
		inside and control == pack_list
			and seen.has(copy_button) and seen.has(export_button)
			and steps < 16,
		"focus_trap"
	) and focus_ok

	# --- pad routing --------------------------------------------------------
	copy_button.grab_focus()
	pad_ok = _check(
		preview.handle_pad("ui_right") and export_button.has_focus(),
		"pad_right"
	) and pad_ok
	var accept_before: int = preview.export_requests()
	pad_ok = _check(
		preview.handle_pad("ui_accept")
			and preview.export_requests() == accept_before + 1,
		"pad_accept"
	) and pad_ok
	pad_ok = _check(
		preview.handle_pad("ui_left") and copy_button.has_focus(),
		"pad_left"
	) and pad_ok

	# --- i18n ---------------------------------------------------------------
	var all_keys_present := true
	for key in EXPORT_I18N_KEYS:
		if not en_i18n.has_key(key, "en") or not en_i18n.has_key(key, "de"):
			all_keys_present = false
			break
	preview.set_export_locale("de")
	var de_text: String = preview.export_text()
	var de_ghost := _row_by_id(preview.export_rows(), "ghost:ui")
	i18n_ok = _check(
		all_keys_present
			and preview.export_columns() == DE_COLUMNS
			and de_text.begins_with("# " + DE_SUMMARY + "\n")
			and _cell(de_ghost, COL_BYTES).contains("[Fehlend:")
			and not text_before.contains("base.ui.resource_packs.")
			and not de_text.contains("base.ui.resource_packs."),
		"i18n_tables"
	) and i18n_ok
	preview.set_export_locale("en")
	var bounded := true
	for code in ["en", "de"]:
		var probe = WorldI18n.new(code)
		for key in EXPORT_I18N_KEYS:
			if str(probe.t(key)).length() > A11Y_NAME_LIMIT:
				bounded = false
				break
	i18n_ok = _check(bounded, "i18n_bounds") and i18n_ok

	var snapshot: Dictionary = preview.export_snapshot()
	i18n_ok = _check(
		str(snapshot.get("live_name", "")).length() <= A11Y_LIVE_LIMIT
			and str(snapshot.get("live", "")).length() <= A11Y_LIVE_LIMIT
			and str(snapshot.get("status", "")).length() <= A11Y_STATUS_LIMIT
			and str(copy_button.accessibility_name).length() <= A11Y_NAME_LIMIT
			and str(copy_button.accessibility_description).length()
				<= A11Y_DESC_LIMIT
			and str(export_button.accessibility_name).length() <= A11Y_NAME_LIMIT
			and str(export_button.accessibility_description).length()
				<= A11Y_DESC_LIMIT,
		"a11y_bounds"
	) and i18n_ok

	# --- readonly -----------------------------------------------------------
	var pack_files: Dictionary = {}
	for file in _list_files_recursive(FIXTURE_ROOT):
		pack_files[file] = _bytes(file)
	var rows_before: Array = preview.export_rows()
	var status_before: Dictionary = preview._packs.status()
	preview.copy_export()
	preview.export_tsv()
	var packs_unchanged := true
	var after_files := _list_files_recursive(FIXTURE_ROOT)
	if after_files.size() != pack_files.size():
		packs_unchanged = false
	for file in after_files:
		if not pack_files.has(file) or pack_files[file] != _bytes(file):
			packs_unchanged = false
	readonly_ok = _check(
		packs_unchanged
			and preview.export_rows() == rows_before
			and preview._packs.status() == status_before,
		"readonly"
	) and readonly_ok

	# --- cleanup ------------------------------------------------------------
	preview.queue_free()
	ResourcePacks.reset_export_state()
	_remove_tree(ProjectSettings.globalize_path(EXPORT_DIR))
	_remove_tree(ProjectSettings.globalize_path(FAILURE_DIR))

	var ok := _failures.is_empty()
	for label in _failures:
		print("RESOURCE_PACKS_EXPORT_FAIL ", label)
	if ok:
		var marker := (
			"RESOURCE_PACKS_EXPORT status=ok checks=%d copy=1 export=1 "
			+ "full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 "
			+ "i18n=1 readonly=1"
		) % _checks
		print(marker)
	else:
		print("RESOURCE_PACKS_EXPORT status=error checks=%d" % _checks)
	get_tree().quit(0 if ok else 1)
