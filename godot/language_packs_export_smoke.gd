extends Node

## Headless contract for the language-pack details Copy / Export TSV actions
## (docs/16 §11h).
##
## Drives the real main-menu Settings Language row with fixture packs in an
## isolated pack directory:
##   copy     - focusable Copy action, click, Ctrl+C, and API copy record the
##              full modeled table; headless clipboard reports unavailable,
##              an injected seam records the exact text
##   export   - focusable Export action and API write deterministic atomic
##              `user://exports/language_packs.tsv` (injectable dir);
##              overwrite, directory target, row/byte caps, and IO refusals
##   full     - fixed 12 columns and every modeled row in order: built-in EN,
##              built-in DE, packs by code, skipped files by file name -
##              independent of the selected language, scroll, focus, and
##              payload order
##   escape   - tabs, newlines, carriage returns, and backslashes escape so the
##              column shape survives; LF endings and a trailing newline
##   missing  - skipped/absent fields render `—` with a localized Missing
##              reason; no value is fabricated
##   empty    - no modeled rows refuse Copy/Export without text or a file
##   bounds   - 1,024-row / 1 MiB caps and tightened test hooks refuse safely
##   focus    - the pair joins the settings ring with Left/Right switching
##   pad      - D-pad pair switch and accept route deterministically
##   i18n     - EN/DE header, summary, Missing reasons, bounded a11y; no raw
##              keys leak into the export
##   readonly - copy/export never touch a pack file, settings file, or locale
##
## Prints:
##   LANGUAGE_PACKS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const LanguagePacks = preload("res://language_packs.gd")
const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")

const PROFILE := "language_packs_export_smoke"
const PACK_DIR_NAME := "language_packs_export_smoke"
const EXPORT_DIR := "user://language_packs_export_smoke_exports"
const FAILURE_DIR := "user://language_packs_export_smoke_fail"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const COL_ID := 0
const COL_NAME := 1
const COL_CODE := 2
const COL_SOURCE := 3
const COL_PATH := 4
const COL_VERSION := 5
const COL_DIRECTION := 6
const COL_KEYS := 7
const COL_COMPLETE := 8
const COL_MISSING := 9
const COL_STATE := 10
const COL_REASON := 11
const COL_COUNT := 12

const EN_COLUMNS := [
	"ID", "Name", "Code", "Source", "Path", "Version", "Direction", "Keys",
	"Complete", "Missing", "State", "Reason",
]
const DE_COLUMNS := [
	"ID", "Name", "Code", "Quelle", "Pfad", "Version", "Richtung",
	"Schlüssel", "Vollständig", "Fehlend", "Status", "Grund",
]
const EN_SUMMARY := "Language packs — 5 locales · 3 packs · 2 skipped"
const DE_SUMMARY := "Sprachpakete — 5 Sprachen · 3 Pakete · 2 übersprungen"

const EXPORT_I18N_KEYS := [
	"base.ui.language_packs.export.copy",
	"base.ui.language_packs.export.export",
	"base.ui.language_packs.export.a11y.copy",
	"base.ui.language_packs.export.a11y.copy_desc",
	"base.ui.language_packs.export.a11y.export",
	"base.ui.language_packs.export.a11y.export_desc",
	"base.ui.language_packs.export.a11y.live",
	"base.ui.language_packs.export.a11y.live_idle",
	"base.ui.language_packs.export.copied",
	"base.ui.language_packs.export.copy_unavailable",
	"base.ui.language_packs.export.copy_empty",
	"base.ui.language_packs.export.exported",
	"base.ui.language_packs.export.export_failed",
	"base.ui.language_packs.export.export_too_large",
	"base.ui.language_packs.export.export_empty",
	"base.ui.language_packs.export.summary",
	"base.ui.language_packs.export.percent",
	"base.ui.language_packs.export.missing_cell",
	"base.ui.language_packs.export.column.id",
	"base.ui.language_packs.export.column.name",
	"base.ui.language_packs.export.column.code",
	"base.ui.language_packs.export.column.source",
	"base.ui.language_packs.export.column.path",
	"base.ui.language_packs.export.column.version",
	"base.ui.language_packs.export.column.direction",
	"base.ui.language_packs.export.column.keys",
	"base.ui.language_packs.export.column.complete",
	"base.ui.language_packs.export.column.missing",
	"base.ui.language_packs.export.column.state",
	"base.ui.language_packs.export.column.reason",
	"base.ui.language_packs.export.source.builtin",
	"base.ui.language_packs.export.source.user",
	"base.ui.language_packs.export.source.skipped",
	"base.ui.language_packs.export.state.enabled",
	"base.ui.language_packs.export.state.disabled",
	"base.ui.language_packs.export.reason.no_keys",
	"base.ui.language_packs.export.reason.no_reference",
	"base.ui.language_packs.export.reason.not_loaded",
	"base.ui.language_packs.export.reason.unknown_path",
	"base.ui.language_packs.export.reason.no_version",
	"base.ui.language_packs.export.reason.font",
	"base.ui.language_packs.export.reason.number_format",
	"base.ui.language_packs.export.reason.formats",
	"base.ui.language_packs.export.skip.invalid_json",
	"base.ui.language_packs.export.skip.invalid_code",
	"base.ui.language_packs.export.skip.invalid_keys",
	"base.ui.language_packs.export.skip.invalid_value",
	"base.ui.language_packs.export.skip.duplicate_code",
	"base.ui.language_packs.export.skip.too_many_packs",
	"base.ui.language_packs.export.skip.unreadable",
]

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _menu
var _pack_dir := ""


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


func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func _bytes(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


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


func _cell(row: Array, index: int) -> String:
	return str(row[index]) if index < row.size() else ""


func _row_by_id(rows: Array, id: String) -> Array:
	for row in rows:
		if _cell(row, COL_ID) == id:
			return row
	return []


func _a11y_bounded(snapshot: Dictionary) -> bool:
	var settings: Dictionary = snapshot.get("settings", {})
	for key in ["language_copy", "language_export"]:
		var entry: Dictionary = settings.get(key, {})
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty() \
				or str(entry.get("name", "")).length() > A11Y_NAME_LIMIT \
				or str(entry.get("description", "")).length() > A11Y_DESC_LIMIT:
			return false
	var live: Dictionary = settings.get("language_export_live", {})
	return str(live.get("live", "")) == "polite"


func _write_pack(file_name: String, data: Dictionary) -> void:
	_write_text(_pack_dir.path_join(file_name), JSON.stringify(data))


func _install_packs() -> void:
	_pack_dir = OS.get_user_data_dir().path_join(PACK_DIR_NAME)
	_remove_tree(_pack_dir)
	DirAccess.make_dir_recursive_absolute(_pack_dir)
	_write_pack("fr.json", {
		"code": "fr",
		"name": "Français",
		"keys": {
			"base.ui.menu.title": "Villeforge",
			"base.ui.menu.settings.language": "Langue",
		},
	})
	_write_pack("ar.json", {
		"code": "ar",
		"name": "العربية",
		"direction": "rtl",
		"keys": {"base.ui.menu.title": "مدينة"},
	})
	_write_pack("zz.json", {
		"code": "zz",
		"name": "Tab\tName\\Line\nTwo",
		"keys": {"base.ui.menu.title": "Zed"},
	})
	_write_pack("bad.json", {
		"code": "en",
		"name": "Reserved",
		"keys": {"base.ui.menu.title": "Reserved"},
	})
	_write_pack("fr2.json", {
		"code": "fr",
		"name": "Doublon",
		"keys": {"base.ui.menu.title": "Doublon"},
	})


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
	LanguagePacks.reset_export_state()

	var settings_path := MenuSettings.active_settings_path()
	var profile_dir := settings_path.get_base_dir()
	_remove_tree(ProjectSettings.globalize_path(profile_dir))
	_remove_tree(ProjectSettings.globalize_path(EXPORT_DIR))
	_remove_tree(ProjectSettings.globalize_path(FAILURE_DIR))
	_install_packs()
	WorldI18n.set_language_pack_dir(_pack_dir, true)

	copy_ok = _check(
		MenuSettings.active_profile() == PROFILE, "profile"
	) and copy_ok
	copy_ok = _check(
		settings_path.contains("/profiles/" + PROFILE + "/"), "profile_path"
	) and copy_ok

	var menu = load("res://main_menu.tscn").instantiate()
	add_child(menu)
	_menu = menu
	for _index in 3:
		await get_tree().process_frame

	# --- default path/limits and controls ------------------------------------
	_menu.language_export_set_dir("")
	_menu.language_export_set_bounds(0, 0)
	_menu.language_export_set_clipboard_seam(Callable())
	empty_ok = _check(
		_menu.language_export_filename() == "language_packs.tsv"
			and _menu.language_export_path()
				== "user://exports/language_packs.tsv"
			and _menu.language_export_limits() == {
				"rows": 1024, "bytes": 1048576,
			},
		"default_path_limits"
	) and empty_ok

	_menu._open_settings()
	await get_tree().process_frame
	var copy_button: Button = _menu.language_export_copy_button()
	var export_button: Button = _menu.language_export_export_button()
	full_ok = _check(
		_menu._settings_overlay.visible
			and copy_button != null
			and export_button != null
			and copy_button.is_visible_in_tree()
			and export_button.is_visible_in_tree()
			and copy_button.focus_mode == Control.FOCUS_ALL
			and export_button.focus_mode == Control.FOCUS_ALL
			and copy_button.text == "Copy"
			and export_button.text == "Export TSV"
			and _a11y_bounded(_menu.accessibility_snapshot()),
		"open_controls"
	) and full_ok

	# --- full modeled table, deterministic order ----------------------------
	var rows: Array = _menu.language_export_rows()
	var reference_size: int = _menu.language_export_reference_keys().size()
	full_ok = _check(
		_menu.language_export_columns() == EN_COLUMNS
			and rows.size() == 7
			and _cell(rows[0], COL_ID) == "builtin:en"
			and _cell(rows[1], COL_ID) == "builtin:de"
			and _cell(rows[2], COL_ID) == "pack:ar"
			and _cell(rows[3], COL_ID) == "pack:fr"
			and _cell(rows[4], COL_ID) == "pack:zz"
			and _cell(rows[5], COL_ID) == "skipped:bad.json"
			and _cell(rows[6], COL_ID) == "skipped:fr2.json",
		"row_order"
	) and full_ok
	full_ok = _check(
		_cell(rows[0], COL_NAME) == "English"
			and _cell(rows[1], COL_NAME) == "Deutsch"
			and _cell(rows[2], COL_NAME) == "العربية"
			and _cell(rows[3], COL_NAME) == "Français"
			and _cell(rows[0], COL_SOURCE) == "Built-in"
			and _cell(rows[3], COL_SOURCE) == "User pack"
			and _cell(rows[5], COL_SOURCE) == "Skipped"
			and _cell(rows[0], COL_PATH) == "res://world_i18n.gd"
			and _cell(rows[3], COL_PATH)
				== _pack_dir.path_join("fr.json"),
		"row_fields"
	) and full_ok
	full_ok = _check(
		_cell(rows[0], COL_STATE) == "Enabled"
			and _cell(rows[1], COL_STATE) == "Disabled"
			and _cell(rows[3], COL_STATE) == "Disabled"
			and _cell(rows[2], COL_DIRECTION) == "rtl"
			and _cell(rows[3], COL_DIRECTION) == "ltr"
			and _cell(rows[3], COL_KEYS) == "2"
			and _cell(rows[2], COL_KEYS) == "1"
			and _cell(rows[3], COL_MISSING)
				== en_i18n.format_int(reference_size - 2)
			and _cell(rows[3], COL_COMPLETE).ends_with("%"),
		"row_model"
	) and full_ok

	# Payload order must not matter.
	var loaded: Dictionary = _menu.language_export_loaded()
	var reversed_packs: Array = (loaded.get("packs", []) as Array).duplicate()
	reversed_packs.reverse()
	var reversed_rows := LanguagePacks.export_rows(
		en_i18n,
		reversed_packs,
		loaded.get("skipped", []),
		_menu.language_export_reference_keys(),
		_menu.language_export_enabled_codes(),
		_menu.language_export_options()
	)
	full_ok = _check(reversed_rows == rows, "row_order_independent") and full_ok

	var text_before: String = _menu.language_export_text()
	full_ok = _check(
		text_before.begins_with("# " + EN_SUMMARY + "\n")
			and text_before.ends_with("\n")
			and not text_before.contains("\r")
			and text_before.count("\n") == rows.size() + 2,
		"text_shape"
	) and full_ok

	# Selection and scroll never filter the export.
	_menu._settings_language.select(3)
	var scroll_nodes: Array = _menu._settings_overlay.find_children(
		"*", "ScrollContainer", true, false
	)
	var scroll: ScrollContainer = null
	if not scroll_nodes.is_empty():
		scroll = scroll_nodes[0] as ScrollContainer
	if scroll != null:
		scroll.scroll_vertical = 9999
	full_ok = _check(
		_menu.language_export_text() == text_before, "selection_scroll_independent"
	) and full_ok
	_menu._settings_language.select(0)

	# --- escaping -----------------------------------------------------------
	var zz: Array = _row_by_id(rows, "pack:zz")
	var zz_name := _cell(zz, COL_NAME)
	var zz_expected := LanguagePacks.escape_tsv("Tab\tName\\Line\nTwo")
	escape_ok = _check(
		zz_name.contains("\t")
			and zz_name.contains("\n")
			and zz_name.contains("\\")
			and LanguagePacks.escape_tsv(zz_name) == zz_expected
			and text_before.contains(zz_expected)
			and not text_before.contains(zz_name),
		"escape_cells"
	) and escape_ok

	# --- missing values -----------------------------------------------------
	var skipped_bad: Array = _row_by_id(rows, "skipped:bad.json")
	var skipped_dup: Array = _row_by_id(rows, "skipped:fr2.json")
	missing_ok = _check(
		_cell(skipped_bad, COL_NAME).begins_with("— [")
			and _cell(skipped_bad, COL_NAME).contains("Missing:")
			and _cell(skipped_bad, COL_CODE).begins_with("— [")
			and _cell(skipped_bad, COL_KEYS).begins_with("— [")
			and _cell(skipped_bad, COL_REASON) == "Invalid locale code"
			and _cell(skipped_dup, COL_REASON) == "Duplicate locale code"
			and _cell(skipped_bad, COL_STATE) == "Disabled",
		"missing_cells"
	) and missing_ok

	# --- empty refusal ------------------------------------------------------
	var empty_options := {"include_builtins": false, "pack_dir": "user://languages"}
	var empty_copy := LanguagePacks.copy_export(
		en_i18n, [], [], ["a"], [], empty_options
	)
	var empty_export := LanguagePacks.export_tsv(
		en_i18n, [], [], ["a"], [], empty_options,
		EXPORT_DIR.path_join("empty.tsv")
	)
	empty_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "no_rows"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and not FileAccess.file_exists(EXPORT_DIR.path_join("empty.tsv")),
		"empty_refusal"
	) and empty_ok

	# --- copy ---------------------------------------------------------------
	var copy_before: int = _menu.language_export_copy_requests()
	var headless_copy: Dictionary = _menu.copy_language_export()
	copy_ok = _check(
		_menu.language_export_copy_requests() == copy_before + 1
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
	_menu.language_export_set_clipboard_seam(seam)
	var seam_copy: Dictionary = _menu.copy_language_export()
	copy_ok = _check(
		bool(seam_copy.get("ok", false))
			and str(seam_copy.get("status", "")) == "copied"
			and bool(seam_copy.get("clipboard", false))
			and bool(seam_copy.get("written", false))
			and recorded.size() == 1
			and str(recorded[0]) == text_before
			and _menu.language_export_last_kind() == "copy",
		"copy_seam"
	) and copy_ok

	copy_button.grab_focus()
	var button_before: int = _menu.language_export_copy_requests()
	copy_button.pressed.emit()
	copy_ok = _check(
		_menu.language_export_copy_requests() == button_before + 1,
		"copy_button"
	) and copy_ok
	var ctrl_before: int = _menu.language_export_copy_requests()
	_menu._unhandled_input(_key(KEY_C, true))
	copy_ok = _check(
		_menu.language_export_copy_requests() == ctrl_before + 1,
		"copy_ctrl_c"
	) and copy_ok

	# --- export -------------------------------------------------------------
	_menu.language_export_set_dir(EXPORT_DIR)
	var export_result: Dictionary = _menu.export_language_tsv()
	var target := EXPORT_DIR.path_join("language_packs.tsv")
	export_ok = _check(
		bool(export_result.get("ok", false))
			and str(export_result.get("status", "")) == "exported"
			and bool(export_result.get("written", false))
			and FileAccess.file_exists(target)
			and _read_text(target) == text_before
			and _list_files(EXPORT_DIR) == ["language_packs.tsv"]
			and int(export_result.get("bytes", -1))
				== text_before.to_utf8_buffer().size(),
		"export_atomic"
	) and export_ok

	_write_text(target, "stale")
	var overwrite: Dictionary = _menu.export_language_tsv()
	export_ok = _check(
		str(overwrite.get("status", "")) == "exported"
			and _read_text(target) == text_before,
		"export_overwrite"
	) and export_ok

	var via_dir: Dictionary = _menu.export_language_tsv(EXPORT_DIR + "/")
	export_ok = _check(
		str(via_dir.get("status", "")) == "exported"
			and str(via_dir.get("path", "")).ends_with("language_packs.tsv"),
		"export_directory_target"
	) and export_ok

	# --- bounds -------------------------------------------------------------
	_menu.language_export_set_bounds(2, 1048576)
	var rows_cap: Dictionary = _menu.export_language_tsv()
	bounds_ok = _check(
		str(rows_cap.get("status", "")) == "too_large"
			and str(rows_cap.get("reason", "")) == "rows_cap"
			and not bool(rows_cap.get("written", true)),
		"rows_cap"
	) and bounds_ok
	_menu.language_export_set_bounds(1024, 10)
	var bytes_cap: Dictionary = _menu.export_language_tsv()
	bounds_ok = _check(
		str(bytes_cap.get("status", "")) == "too_large"
			and str(bytes_cap.get("reason", "")) == "bytes_cap",
		"bytes_cap"
	) and bounds_ok
	_menu.language_export_set_bounds(0, 0)
	bounds_ok = _check(
		_menu.language_export_limits() == {"rows": 1024, "bytes": 1048576},
		"bounds_restore"
	) and bounds_ok

	# A file where the export directory should be fails without clobbering.
	_write_text(FAILURE_DIR, "blocker")
	var failed: Dictionary = _menu.export_language_tsv(
		FAILURE_DIR.path_join("language_packs.tsv")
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
	var language_option: OptionButton = _menu._settings_language
	focus_ok = _check(
		language_option.focus_neighbor_bottom == copy_button.get_path()
			and copy_button.focus_neighbor_top == language_option.get_path()
			and copy_button.focus_neighbor_right == export_button.get_path()
			and export_button.focus_neighbor_left == copy_button.get_path()
			and export_button.focus_neighbor_bottom
				== _menu._settings_slider.get_path()
			and _menu._settings_slider.focus_neighbor_top
				== export_button.get_path(),
		"focus_neighbors"
	) and focus_ok
	var inside := true
	var control: Control = _menu._settings_slider
	var seen: Array = []
	var steps := 0
	while steps < 64:
		steps += 1
		seen.append(control)
		var next := control.get_node_or_null(control.focus_neighbor_bottom)
		if not (next is Control):
			inside = false
			break
		control = next
		if not _menu._settings_overlay.is_ancestor_of(control):
			inside = false
			break
		if control == _menu._settings_slider:
			break
	focus_ok = _check(
		inside
			and control == _menu._settings_slider
			and steps < 64
			and seen.has(copy_button)
			and seen.has(export_button),
		"focus_trap"
	) and focus_ok

	# --- pad routing --------------------------------------------------------
	copy_button.grab_focus()
	pad_ok = _check(
		_menu.language_export_handle_pad("ui_right")
			and export_button.has_focus(),
		"pad_right"
	) and pad_ok
	var accept_before: int = _menu.language_export_requests()
	pad_ok = _check(
		_menu.language_export_handle_pad("ui_accept")
			and _menu.language_export_requests() == accept_before + 1,
		"pad_accept"
	) and pad_ok
	pad_ok = _check(
		_menu.language_export_handle_pad("ui_left")
			and copy_button.has_focus(),
		"pad_left"
	) and pad_ok

	# --- i18n ---------------------------------------------------------------
	var all_keys_present := true
	for key in EXPORT_I18N_KEYS:
		if not en_i18n.has_key(key, "en") or not en_i18n.has_key(key, "de"):
			all_keys_present = false
			break
	var de_rows := LanguagePacks.export_rows(
		de_i18n,
		loaded.get("packs", []),
		loaded.get("skipped", []),
		_menu.language_export_reference_keys(),
		_menu.language_export_enabled_codes(),
		_menu.language_export_options()
	)
	var de_text := LanguagePacks.build_export_text(
		de_i18n,
		loaded.get("packs", []),
		loaded.get("skipped", []),
		_menu.language_export_reference_keys(),
		_menu.language_export_enabled_codes(),
		_menu.language_export_options()
	)
	var de_skipped: Array = _row_by_id(de_rows, "skipped:bad.json")
	i18n_ok = _check(
		all_keys_present
			and LanguagePacks.export_columns(de_i18n) == DE_COLUMNS
			and de_text.begins_with("# " + DE_SUMMARY + "\n")
			and _cell(de_skipped, COL_NAME).contains("[Fehlend:")
			and _cell(de_skipped, COL_REASON) == "Ungültiger Sprachcode"
			and not text_before.contains("base.ui.language_packs.")
			and not de_text.contains("base.ui.language_packs."),
		"i18n_tables"
	) and i18n_ok
	var bounded := true
	for code in ["en", "de"]:
		var probe = WorldI18n.new(code)
		for key in EXPORT_I18N_KEYS:
			if str(probe.t(key)).length() > 120:
				bounded = false
				break
	i18n_ok = _check(bounded, "i18n_bounds") and i18n_ok

	# --- readonly -----------------------------------------------------------
	var pack_bytes: Dictionary = {}
	for file_name in _list_files(_pack_dir):
		pack_bytes[file_name] = _bytes(_pack_dir.path_join(file_name))
	var settings_existed := FileAccess.file_exists(settings_path)
	var settings_bytes := _bytes(settings_path)
	var locale_before := str(_menu._i18n.locale())
	_menu.copy_language_export()
	_menu.export_language_tsv()
	var packs_unchanged := true
	var after_files := _list_files(_pack_dir)
	if after_files.size() != pack_bytes.size():
		packs_unchanged = false
	for file_name in after_files:
		if not pack_bytes.has(file_name) \
				or pack_bytes[file_name] != _bytes(_pack_dir.path_join(file_name)):
			packs_unchanged = false
	readonly_ok = _check(
		packs_unchanged
			and str(_menu._i18n.locale()) == locale_before
			and FileAccess.file_exists(settings_path) == settings_existed
			and _bytes(settings_path) == settings_bytes,
		"readonly"
	) and readonly_ok

	# --- cleanup ------------------------------------------------------------
	LanguagePacks.reset_export_state()
	WorldI18n.set_language_pack_dir("", true)
	_remove_tree(_pack_dir)
	_remove_tree(ProjectSettings.globalize_path(EXPORT_DIR))
	_remove_tree(ProjectSettings.globalize_path(profile_dir))

	var ok := _failures.is_empty()
	for label in _failures:
		print("LANGUAGE_PACKS_EXPORT_FAIL ", label)
	if ok:
		var marker := (
			"LANGUAGE_PACKS_EXPORT status=ok checks=%d copy=1 export=1 "
			+ "full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 "
			+ "i18n=1 readonly=1"
		) % _checks
		print(marker)
	else:
		print("LANGUAGE_PACKS_EXPORT status=error checks=%d" % _checks)
	get_tree().quit(0 if ok else 1)
