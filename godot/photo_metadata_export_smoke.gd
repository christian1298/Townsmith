extends Control

## Headless contract for photo gallery Copy metadata / Export TSV (docs/102 §4).
##
## Prints:
##   PHOTO_METADATA_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##   PHOTO_METADATA_EXPORT_SMOKE status=ok

const PhotoGallery = preload("res://photo_gallery.gd")
const WorldI18n = preload("res://world_i18n.gd")
const WorldScene = preload("res://world_placement.tscn")

const MAIN_DIR := "user://photo_metadata_export_main"
const ESCAPE_DIR := "user://photo_metadata_export_escape"
const ABSENT_DIR := "user://photo_metadata_export_absent"
const BOUNDS_DIR := "user://photo_metadata_export_bounds"
const EMPTY_DIR := "user://photo_metadata_export_empty"
const MISSING_DIR := "user://photo_metadata_export_missing"
const I18N_DIR := "user://photo_metadata_export_i18n"
const PSEUDO_DIR := "user://photo_metadata_export_pseudo"
const SHOT_DIR := "user://screenshots"
const EXPORT_DIR := "user://photo_metadata_export_exports"
const I18N_EXPORT_DIR := "user://photo_metadata_export_i18n_exports"
const PSEUDO_EXPORT_DIR := "user://photo_metadata_export_pseudo_exports"
const BOUNDS_EXPORT_DIR := "user://photo_metadata_export_bounds_exports"
const WORLD_EXPORT_DIR := "user://photo_metadata_export_world_exports"
const FAILURE_DIR := "user://photo_metadata_export_failure"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const EN_COLUMNS := [
	"Index", "Name", "Path", "Size (bytes)", "Availability", "Missing", "Reason",
]
const DE_COLUMNS := [
	"Index", "Name", "Pfad", "Größe (Bytes)", "Verfügbarkeit", "Fehlend", "Grund",
]
const NEW_KEYS := [
	"base.ui.photo.gallery.copy_metadata",
	"base.ui.photo.gallery.copy_metadata_a11y",
	"base.ui.photo.gallery.copy_metadata_a11y_desc",
	"base.ui.photo.gallery.export_tsv",
	"base.ui.photo.gallery.export_tsv_a11y",
	"base.ui.photo.gallery.export_tsv_a11y_desc",
	"base.ui.photo.gallery.metadata_copied",
	"base.ui.photo.gallery.metadata_copy_clipboard_unavailable",
	"base.ui.photo.gallery.metadata_exported",
	"base.ui.photo.gallery.metadata_export_failed",
	"base.ui.photo.gallery.metadata_export_too_large",
	"base.ui.photo.gallery.metadata_copy_empty",
	"base.ui.photo.gallery.metadata_copy_closed",
	"base.ui.photo.gallery.metadata_copy_hidden",
	"base.ui.photo.gallery.metadata_copy_unavailable",
	"base.ui.photo.gallery.metadata_export_empty",
	"base.ui.photo.gallery.metadata_export_closed",
	"base.ui.photo.gallery.metadata_export_hidden",
	"base.ui.photo.gallery.metadata_export_unavailable",
	"base.ui.photo.gallery.export.summary",
	"base.ui.photo.gallery.export.missing_summary",
	"base.ui.photo.gallery.export.column.index",
	"base.ui.photo.gallery.export.column.name",
	"base.ui.photo.gallery.export.column.path",
	"base.ui.photo.gallery.export.column.size",
	"base.ui.photo.gallery.export.column.availability",
	"base.ui.photo.gallery.export.column.missing",
	"base.ui.photo.gallery.export.column.reason",
	"base.ui.photo.gallery.export.availability.available",
	"base.ui.photo.gallery.export.availability.unavailable",
	"base.ui.photo.gallery.export.missing.yes",
	"base.ui.photo.gallery.export.missing.no",
	"base.ui.photo.gallery.export.missing.name",
	"base.ui.photo.gallery.export.missing.path",
	"base.ui.photo.gallery.export.missing.size",
	"base.ui.photo.gallery.export.missing.availability",
	"base.ui.photo.gallery.export.missing.file",
]
const MAIN_NAMES := [
	"photo-1-100-20260401-000001.png",
	"photo-1-100-20260401-000002.png",
	"photo-1-100-20260401-000003.png",
	"photo-1-100-20260401-000004.png",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"copy": true, "export": true, "full": true, "escape": true,
	"absent": true, "empty": true, "bounds": true, "focus": true,
	"pad": true, "i18n": true, "readonly": true,
}
var _injected_calls := 0
var _injected_text := ""
var _injected_mode := "ok"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()
	_report()


func _check(group, condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
		if group is Array:
			for item in group:
				_groups[str(item)] = false
		else:
			_groups[str(group)] = false
	return condition


func _report() -> void:
	if not _failures.is_empty():
		printerr("PHOTO_METADATA_EXPORT_FAIL " + ", ".join(_failures))
		print("PHOTO_METADATA_EXPORT status=failed checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		print("PHOTO_METADATA_EXPORT_SMOKE status=failed")
		get_tree().quit(1)
		return
	print(
		"PHOTO_METADATA_EXPORT status=ok checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			int(_groups["copy"]), int(_groups["export"]),
			int(_groups["full"]), int(_groups["escape"]),
			int(_groups["absent"]), int(_groups["empty"]),
			int(_groups["bounds"]), int(_groups["focus"]),
			int(_groups["pad"]), int(_groups["i18n"]),
			int(_groups["readonly"]),
		]
	)
	print("PHOTO_METADATA_EXPORT_SMOKE status=ok")
	get_tree().quit(0)


func _run() -> void:
	for dir in [
		MAIN_DIR, ESCAPE_DIR, ABSENT_DIR, BOUNDS_DIR, EMPTY_DIR, I18N_DIR,
		PSEUDO_DIR, EXPORT_DIR, I18N_EXPORT_DIR, PSEUDO_EXPORT_DIR,
		BOUNDS_EXPORT_DIR, WORLD_EXPORT_DIR, FAILURE_DIR,
	]:
		_remove_dir(dir)
	for dir in [
		MAIN_DIR, ESCAPE_DIR, ABSENT_DIR, BOUNDS_DIR, EMPTY_DIR, I18N_DIR,
		PSEUDO_DIR, EXPORT_DIR,
	]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	_setup_main_fixtures()
	var en = WorldI18n.new("en")
	var de = WorldI18n.new("de")
	await _run_main_and_empty(en)
	await _run_escape_and_absent(en, de)
	await _run_bounds(en)
	await _run_i18n_and_rtl(en, de)
	await _run_world(en)
	_cleanup()


func _setup_main_fixtures() -> void:
	_write_fixture(MAIN_DIR, MAIN_NAMES[0], 1, "203004010000")
	_write_fixture(MAIN_DIR, MAIN_NAMES[1], 2, "203004010001")
	_write_fixture(MAIN_DIR, MAIN_NAMES[2], 3, "203004010002")
	_write_fixture(MAIN_DIR, MAIN_NAMES[3], 4, "203004010003")
	_write_text(MAIN_DIR.path_join("corrupt.png"), "not a png")


func _expected_main_rows() -> Array:
	var rows: Array = []
	for index in MAIN_NAMES.size():
		var name: String = MAIN_NAMES[index]
		var path := MAIN_DIR.path_join(name)
		rows.append([
			str(index + 1), name, path, str(_file_len(path)),
			"Available", "No", "",
		])
	return rows


func _expected_main_text() -> String:
	return _expected_tsv(
		"Photo gallery — 4 photos · 4 available",
		"Missing values: 0",
		EN_COLUMNS,
		_expected_main_rows()
	)


func _run_main_and_empty(en) -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var empty_ok := true
	var focus_ok := true
	var readonly_ok := true
	var files_before := _snapshot_dir(MAIN_DIR)
	var gallery = PhotoGallery.new()
	gallery.setup(self, en, MAIN_DIR)
	gallery.set_export_dir(EXPORT_DIR)
	await get_tree().process_frame

	# --- defaults and closed refusal ----------------------------------------
	full_ok = _check(["full"], gallery.export_filename() == "photo_gallery.tsv" \
		and gallery.export_limits() == {"rows": 1024, "bytes": 1048576} \
		and gallery.export_path() == EXPORT_DIR.path_join("photo_gallery.tsv") \
		and gallery.export_columns() == EN_COLUMNS, "full.defaults") and full_ok
	var closed_btn: Button = gallery.copy_metadata_button()
	var export_btn: Button = gallery.export_tsv_button()
	var copy_closed: Dictionary = gallery.copy_photo_metadata()
	var export_closed: Dictionary = gallery.export_photo_metadata()
	copy_ok = _check(["copy", "empty"], closed_btn != null and export_btn != null \
		and not bool(copy_closed.get("ok", true)) \
		and str(copy_closed.get("status", "")) == "closed" \
		and str(copy_closed.get("reason", "")) == "closed" \
		and str(copy_closed.get("text", "x")).is_empty() \
		and not bool(export_closed.get("ok", true)) \
		and str(export_closed.get("status", "")) == "closed" \
		and str(export_closed.get("error", "")) == "closed" \
		and not bool(export_closed.get("written", true)) \
		and gallery.metadata_copy_requests() == 1 \
		and gallery.export_requests() == 1 \
		and gallery.last_copied_metadata_text().is_empty() \
		and not gallery.copy_photo_metadata()["ok"] \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.metadata_copy_closed"
		), "copy.closed_refusal") and copy_ok
	empty_ok = _check(["empty"], not gallery.copy_metadata_enabled() \
		and not gallery.export_tsv_enabled() \
		and not gallery.metadata_actions_enabled() \
		and closed_btn.disabled and export_btn.disabled \
		and closed_btn.focus_mode == Control.FOCUS_NONE \
		and export_btn.focus_mode == Control.FOCUS_NONE \
		and not closed_btn.is_visible_in_tree() \
		and not export_btn.is_visible_in_tree() \
		and not gallery.focus_copy_metadata() \
		and not gallery.focus_export_tsv() \
		and not FileAccess.file_exists(gallery.export_path()), "empty.closed_state") \
		and empty_ok

	# --- open: full fixed rows/columns independent of UI state --------------
	var opened: bool = gallery.open()
	var expected_text := _expected_main_text()
	full_ok = _check(["full", "focus"], opened \
		and gallery.visible_count() == 4 and gallery.corrupt_count() == 1 \
		and gallery.export_columns().size() == 7 \
		and gallery.export_rows() == _expected_main_rows() \
		and gallery.export_text() == expected_text \
		and gallery.copy_metadata_enabled() \
		and gallery.export_tsv_enabled() \
		and closed_btn.visible and closed_btn.is_visible_in_tree() \
		and not closed_btn.disabled \
		and closed_btn.focus_mode == Control.FOCUS_ALL \
		and export_btn.visible and export_btn.is_visible_in_tree() \
		and not export_btn.disabled \
		and export_btn.focus_mode == Control.FOCUS_ALL \
		and closed_btn.has_theme_stylebox_override("focus") \
		and export_btn.has_theme_stylebox_override("focus") \
		and gallery.focus_ring_style_ok() \
		and closed_btn.text == en.t("base.ui.photo.gallery.copy_metadata") \
		and export_btn.text == en.t("base.ui.photo.gallery.export_tsv") \
		and closed_btn.tooltip_text == closed_btn.text \
		and export_btn.tooltip_text == export_btn.text \
		and str(closed_btn.accessibility_name) == en.t(
			"base.ui.photo.gallery.copy_metadata_a11y"
		) and str(export_btn.accessibility_name) == en.t(
			"base.ui.photo.gallery.export_tsv_a11y"
		) and str(closed_btn.accessibility_description) == en.t(
			"base.ui.photo.gallery.copy_metadata_a11y_desc"
		) and str(export_btn.accessibility_description) == en.t(
			"base.ui.photo.gallery.export_tsv_a11y_desc"
		) and str(closed_btn.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(closed_btn.accessibility_description).length() \
			<= A11Y_DESC_LIMIT \
		and str(export_btn.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(export_btn.accessibility_description).length() \
			<= A11Y_DESC_LIMIT \
		and gallery.copy_metadata_label_text() == closed_btn.text \
		and gallery.export_tsv_label_text() == export_btn.text \
		and bool(gallery.snapshot().get("copy_metadata_enabled", false)) \
		and bool(gallery.snapshot().get("export_tsv_visible", false)),
		"full.open_rows_controls") and full_ok

	# --- headless clipboard default + injectable success/refusal ------------
	var cache_before: Dictionary = gallery.cache_snapshot()
	var ann: int = gallery.announce_count()
	var path_copies: int = gallery.copy_requests()
	var meta_req: int = gallery.metadata_copy_requests()
	var copy_res: Dictionary = gallery.copy_photo_metadata()
	copy_ok = _check(["copy", "full"], bool(copy_res.get("ok", false)) \
		and str(copy_res.get("status", "")) == "unavailable" \
		and str(copy_res.get("reason", "")) == "headless" \
		and not bool(copy_res.get("clipboard", true)) \
		and not bool(copy_res.get("written", true)) \
		and str(copy_res.get("text", "")) == expected_text \
		and int(copy_res.get("rows", 0)) == 4 \
		and gallery.last_copied_metadata_text() == expected_text \
		and gallery.metadata_copy_requests() == meta_req + 1 \
		and gallery.copy_requests() == path_copies \
		and gallery.last_copied_text().is_empty() \
		and _same_dict(gallery.last_metadata_copy_result(), copy_res) \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.metadata_copy_clipboard_unavailable",
			{"rows": "4"}
		) and gallery.live_region().text == gallery.status_text() \
		and gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and gallery.status_label().visible \
		and gallery.status_label().text == gallery.status_text() \
		and str(gallery.status_label().accessibility_name).length() \
			<= A11Y_NAME_LIMIT \
		and int(gallery.live_region().accessibility_live) \
			== PhotoGallery.A11Y_LIVE_POLITE \
		and gallery.announce_count() == ann + 1 \
		and not gallery.preview_visible(), "copy.headless_record") and copy_ok

	_injected_calls = 0
	_injected_text = ""
	_injected_mode = "ok"
	gallery.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var ok_res: Dictionary = gallery.copy_photo_metadata()
	copy_ok = _check(["copy"], bool(ok_res.get("ok", false)) \
		and str(ok_res.get("status", "")) == "copied" \
		and bool(ok_res.get("clipboard", false)) \
		and bool(ok_res.get("written", false)) \
		and str(ok_res.get("reason", "x")).is_empty() \
		and str(ok_res.get("text", "")) == expected_text \
		and _injected_calls == 1 and _injected_text == expected_text \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.metadata_copied", {"rows": "4"}
		) and gallery.live_region().text == gallery.status_text() \
		and gallery.live_region().text.length() <= A11Y_NAME_LIMIT,
		"copy.injected_success") and copy_ok
	_injected_mode = "refuse"
	var refuse_res: Dictionary = gallery.copy_photo_metadata()
	copy_ok = _check(["copy", "readonly"], bool(refuse_res.get("ok", false)) \
		and str(refuse_res.get("status", "")) == "unavailable" \
		and str(refuse_res.get("reason", "")) == "no_clipboard" \
		and str(refuse_res.get("text", "")) == expected_text \
		and gallery.last_copied_metadata_text() == expected_text \
		and _injected_calls == 2 and _injected_text == expected_text \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.metadata_copy_clipboard_unavailable",
			{"rows": "4"}
		) and gallery.live_region().text == gallery.status_text(),
		"copy.injected_refusal") and copy_ok
	_injected_mode = "ok"

	# --- export: atomic file, exact content, deterministic overwrite --------
	var export_abs := ProjectSettings.globalize_path(
		EXPORT_DIR.path_join("photo_gallery.tsv")
	)
	ann = gallery.announce_count()
	var exp_req: int = gallery.export_requests()
	var exp_res: Dictionary = gallery.export_photo_metadata()
	export_ok = _check(["export", "full"], bool(exp_res.get("ok", false)) \
		and str(exp_res.get("status", "")) == "exported" \
		and bool(exp_res.get("written", false)) \
		and str(exp_res.get("path", "")) == export_abs \
		and str(exp_res.get("file", "")) \
			== EXPORT_DIR.path_join("photo_gallery.tsv") \
		and int(exp_res.get("rows", 0)) == 4 \
		and int(exp_res.get("bytes", 0)) \
			== expected_text.to_utf8_buffer().size() \
		and str(exp_res.get("text", "")) == expected_text \
		and gallery.export_requests() == exp_req + 1 \
		and gallery.last_export_path() == export_abs \
		and gallery.last_exported_text() == expected_text \
		and _same_dict(gallery.last_export_result(), exp_res) \
		and FileAccess.get_file_as_string(export_abs) == expected_text \
		and not FileAccess.file_exists(export_abs + ".tmp") \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.metadata_exported",
			{"rows": "4", "file": "photo_gallery.tsv"}
		) and gallery.live_region().text == gallery.status_text() \
		and gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and gallery.announce_count() == ann + 1, "export.default_atomic") \
		and export_ok
	# Overwrite existing data deterministically and leave no temp sibling.
	_write_text(EXPORT_DIR.path_join("photo_gallery.tsv"), "stale contents")
	var overwrite: Dictionary = gallery.export_photo_metadata()
	export_ok = _check(["export", "readonly"], bool(overwrite.get("ok", false)) \
		and FileAccess.get_file_as_string(export_abs) == expected_text \
		and not FileAccess.file_exists(export_abs + ".tmp") \
		and _snapshot_dir(MAIN_DIR) == files_before \
		and _same_cache(cache_before, gallery.cache_snapshot()),
		"export.overwrite_no_mutation") and export_ok
	# A directory/trailing-slash path resolves to the filename inside it.
	var dir_target := EXPORT_DIR.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_target))
	var dir_res: Dictionary = gallery.export_photo_metadata(dir_target + "/")
	export_ok = _check("export", bool(dir_res.get("ok", false)) \
		and FileAccess.get_file_as_string(
			ProjectSettings.globalize_path(
				dir_target.path_join("photo_gallery.tsv")
			)
		) == expected_text, "export.directory_target_resolve") and export_ok

	# --- independent of active sort, selection, slideshow, preview ----------
	gallery.focus_grid()
	for mode in [
		PhotoGallery.SORT_OLDEST, PhotoGallery.SORT_NAME,
		PhotoGallery.SORT_NEWEST,
	]:
		gallery.set_sort_mode(str(mode), false)
		gallery.move_selection(1)
		full_ok = _check(["full"], gallery.export_text() == expected_text \
			and gallery.export_rows() == _expected_main_rows(),
			"full.sort_%s" % str(mode)) and full_ok
	gallery.focus_grid()
	gallery.move_selection(1)
	var preview_open: bool = gallery.preview()
	full_ok = _check(["full", "focus"], preview_open \
		and gallery.preview_visible() \
		and gallery.export_text() == expected_text \
		and gallery.export_rows() == _expected_main_rows() \
		and not gallery.focus_copy_metadata() \
		and not gallery.focus_export_tsv(), "full.preview_independent") \
		and full_ok
	# Direct copy/export still work while the preview is open and unchanged.
	var preview_copy_res: Dictionary = gallery.copy_photo_metadata()
	var preview_exp_res: Dictionary = gallery.export_photo_metadata()
	full_ok = _check(["full"], bool(preview_copy_res.get("ok", false)) \
		and str(preview_copy_res.get("text", "")) == expected_text \
		and bool(preview_exp_res.get("ok", false)) \
		and str(preview_exp_res.get("text", "")) == expected_text \
		and gallery.preview_visible(), "full.preview_export_works") and full_ok
	gallery.close_preview()
	# A reversed model array still exports in stable path/name order.
	var current_entries: Array = gallery._entries.duplicate()
	gallery._entries.reverse()
	full_ok = _check(["full"], gallery.export_text() == expected_text \
		and gallery.export_rows() == _expected_main_rows(),
		"full.payload_order_independent") and full_ok
	gallery._entries = current_entries
	gallery.refresh()

	# --- ring order, focus methods, click/activate --------------------------
	focus_ok = _check(["focus"], gallery.focus_grid() \
		and gallery.cycle_focus(1) == "sort" \
		and gallery.cycle_focus(1) == "copy_path" \
		and gallery.cycle_focus(1) == "copy_metadata" \
		and gallery.copy_metadata_focused() \
		and closed_btn.has_focus() \
		and gallery.cycle_focus(1) == "export_tsv" \
		and gallery.export_tsv_focused() \
		and export_btn.has_focus() \
		and gallery.cycle_focus(1) == "delete_all" \
		and gallery.delete_all_focused() \
		and gallery.cycle_focus(1) == "grid" \
		and gallery.focused_button().has_focus() \
		and gallery.cycle_focus(-1) == "delete_all" \
		and gallery.cycle_focus(-1) == "export_tsv" \
		and gallery.cycle_focus(-1) == "copy_metadata" \
		and gallery.cycle_focus(-1) == "copy_path" \
		and gallery.cycle_focus(-1) == "sort",
		"focus.ring_order") and focus_ok
	focus_ok = _check(["focus"], gallery.focus_grid() \
		and gallery.focus_sort() and gallery.sort_focused() \
		and gallery.focus_copy_path() and gallery.copy_path_focused() \
		and gallery.focus_copy_metadata() \
		and gallery.copy_metadata_focused() \
		and gallery.metadata_focused_action() == "copy_metadata" \
		and gallery.focus_export_tsv() \
		and gallery.export_tsv_focused() \
		and gallery.metadata_focused_action() == "export_tsv" \
		and gallery.focus_delete_all() and gallery.delete_all_focused() \
		and gallery.focus_grid() and gallery.focused_button().has_focus(),
		"focus.direct_methods") and focus_ok

	gallery.focus_copy_metadata()
	meta_req = gallery.metadata_copy_requests()
	var activate_copy: bool = gallery.activate()
	copy_ok = _check(["copy", "focus"], activate_copy \
		and gallery.metadata_copy_requests() == meta_req + 1 \
		and gallery.last_copied_metadata_text() == expected_text \
		and _injected_text == expected_text \
		and not gallery.preview_visible() \
		and gallery.copy_metadata_focused() \
		and closed_btn.has_focus(), "focus.activate_copy") and copy_ok
	gallery.focus_export_tsv()
	var export_before: int = gallery.export_requests()
	var activate_export: bool = gallery.activate()
	export_ok = _check(["export", "focus"], activate_export \
		and gallery.export_requests() == export_before + 1 \
		and FileAccess.get_file_as_string(export_abs) == expected_text \
		and not gallery.preview_visible() \
		and gallery.export_tsv_focused() \
		and export_btn.has_focus(), "focus.activate_export") and export_ok
	# Pressed signals on both new buttons route through the same handlers.
	meta_req = gallery.metadata_copy_requests()
	closed_btn.pressed.emit()
	copy_ok = _check(["copy", "focus"], gallery.metadata_copy_requests() \
		== meta_req + 1 and gallery.copy_metadata_focused() \
		and closed_btn.has_focus() \
		and gallery.last_copied_metadata_text() == expected_text,
		"focus.pressed_copy") and copy_ok
	export_before = gallery.export_requests()
	export_btn.pressed.emit()
	export_ok = _check(["export", "focus"], gallery.export_requests() \
		== export_before + 1 and gallery.export_tsv_focused() \
		and export_btn.has_focus(), "focus.pressed_export") and export_ok
	# Existing Copy path activation is untouched.
	gallery.set_clipboard_writer(Callable())
	gallery.focus_copy_path()
	path_copies = gallery.copy_requests()
	var path_activate: bool = gallery.activate()
	copy_ok = _check(["copy", "focus"], path_activate \
		and gallery.copy_requests() == path_copies + 1 \
		and gallery.last_copied_text() == ProjectSettings.globalize_path(
			gallery.selected_path()
		) and not gallery.preview_visible() \
		and gallery.copy_path_focused(), "focus.copy_path_preserved") \
		and copy_ok

	# --- hidden refusal: buttons disable, focus falls back, no write --------
	var file_before_hidden := FileAccess.get_file_as_string(export_abs)
	gallery._root.visible = false
	gallery._sync_focus()
	var hidden_copy: Dictionary = gallery.copy_photo_metadata()
	var hidden_export: Dictionary = gallery.export_photo_metadata()
	empty_ok = _check(["empty", "focus"], not gallery.metadata_actions_enabled() \
		and closed_btn.disabled and export_btn.disabled \
		and closed_btn.focus_mode == Control.FOCUS_NONE \
		and export_btn.focus_mode == Control.FOCUS_NONE \
		and not bool(hidden_copy.get("ok", true)) \
		and str(hidden_copy.get("status", "")) == "hidden" \
		and str(hidden_copy.get("reason", "")) == "hidden" \
		and str(hidden_copy.get("text", "x")).is_empty() \
		and not bool(hidden_export.get("ok", true)) \
		and str(hidden_export.get("status", "")) == "hidden" \
		and str(hidden_export.get("error", "")) == "hidden" \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.metadata_export_hidden"
		) and FileAccess.get_file_as_string(export_abs) == file_before_hidden \
		and gallery.focus_area() == "grid" \
		and not closed_btn.has_focus() and not export_btn.has_focus(),
		"empty.hidden_refusal") and empty_ok
	gallery._root.visible = true
	gallery._sync_focus()
	empty_ok = _check(["empty", "focus"], gallery.metadata_actions_enabled() \
		and bool(gallery.focus_copy_metadata()) \
		and gallery.copy_metadata_focused(), "empty.hidden_restores") \
		and empty_ok

	# --- close hides/refuses again ------------------------------------------
	gallery.close()
	var after_close_copy: Dictionary = gallery.copy_photo_metadata()
	var after_close_export: Dictionary = gallery.export_photo_metadata()
	empty_ok = _check(["empty"], not gallery.metadata_actions_enabled() \
		and closed_btn.disabled and export_btn.disabled \
		and not closed_btn.is_visible_in_tree() \
		and not export_btn.is_visible_in_tree() \
		and str(after_close_copy.get("status", "")) == "closed" \
		and str(after_close_export.get("status", "")) == "closed" \
		and str(after_close_copy.get("text", "x")).is_empty() \
		and not bool(after_close_export.get("written", true)),
		"empty.close_refusal") and empty_ok
	readonly_ok = _check(["readonly"], _snapshot_dir(MAIN_DIR) == files_before,
		"readonly.main_unchanged") and readonly_ok
	gallery.dispose()

	# --- empty folder and missing/unavailable folder ------------------------
	_write_text(EMPTY_DIR.path_join("corrupt.png"), "still not a png")
	var empty_gallery = PhotoGallery.new()
	empty_gallery.setup(self, en, EMPTY_DIR)
	empty_gallery.set_export_dir(FAILURE_DIR)
	await get_tree().process_frame
	var empty_open: bool = empty_gallery.open()
	var empty_copy: Dictionary = empty_gallery.copy_photo_metadata()
	var empty_export: Dictionary = empty_gallery.export_photo_metadata()
	empty_ok = _check(["empty"], empty_open \
		and empty_gallery.visible_count() == 0 \
		and not empty_gallery.metadata_actions_enabled() \
		and empty_gallery.copy_metadata_button().disabled \
		and empty_gallery.export_tsv_button().disabled \
		and not empty_gallery.copy_metadata_button().is_visible_in_tree() \
		and not empty_gallery.export_tsv_button().is_visible_in_tree() \
		and not empty_gallery.focus_copy_metadata() \
		and not empty_gallery.focus_export_tsv() \
		and str(empty_copy.get("status", "")) == "empty" \
		and str(empty_copy.get("reason", "")) == "empty" \
		and str(empty_copy.get("text", "x")).is_empty() \
		and str(empty_export.get("status", "")) == "empty" \
		and not bool(empty_export.get("written", true)) \
		and empty_gallery.status_text() == en.t(
			"base.ui.photo.gallery.metadata_export_empty"
		) and empty_gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and not FileAccess.file_exists(
			ProjectSettings.globalize_path(
				FAILURE_DIR.path_join("photo_gallery.tsv")
			)
		), "empty.empty_folder_refusal") and empty_ok
	empty_gallery.dispose()

	_remove_dir(MISSING_DIR)
	var missing_gallery = PhotoGallery.new()
	missing_gallery.setup(self, en, MISSING_DIR)
	missing_gallery.set_export_dir(FAILURE_DIR)
	await get_tree().process_frame
	var missing_open: bool = missing_gallery.open()
	var missing_copy: Dictionary = missing_gallery.copy_photo_metadata()
	var missing_export: Dictionary = missing_gallery.export_photo_metadata()
	empty_ok = _check(["empty", "i18n"], missing_open \
		and missing_gallery.visible_count() == 0 \
		and not missing_gallery.metadata_actions_enabled() \
		and str(missing_copy.get("status", "")) == "unavailable" \
		and str(missing_copy.get("reason", "")) == "unavailable" \
		and str(missing_copy.get("text", "x")).is_empty() \
		and str(missing_export.get("status", "")) == "unavailable" \
		and str(missing_export.get("error", "")) == "unavailable" \
		and missing_gallery.status_text() == en.t(
			"base.ui.photo.gallery.metadata_export_unavailable"
		) and missing_gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and not FileAccess.file_exists(
			ProjectSettings.globalize_path(
				FAILURE_DIR.path_join("photo_gallery.tsv")
			)
		), "empty.missing_folder_refusal") and empty_ok
	missing_gallery.dispose()


func _run_escape_and_absent(en, de) -> void:
	# --- escaping: tabs, quotes, newlines, CR --------------------------------
	_write_fixture(ESCAPE_DIR, "plain-1-100-20260401-000001.png", 5,
		"203004010000")
	var esc_gallery = PhotoGallery.new()
	esc_gallery.setup(self, en, ESCAPE_DIR)
	esc_gallery.set_export_dir(EXPORT_DIR.path_join("escape"))
	await get_tree().process_frame
	esc_gallery.open()
	esc_gallery._entries.append({
		"name": "weird\t\"name\"\nline\r",
		"path": "weird\t\"path\"",
		"size": 5,
	})
	var escape_ok := true
	escape_ok = _check(["escape"], esc_gallery.tsv_escape("plain") == "plain" \
		and esc_gallery.tsv_escape("a\tb\"c\nd\re") \
			== "\"a\tb\"\"c\nd\re\"" \
		and esc_gallery.format_tsv(
			["a\tb", "q\"h"],
			[["x\"y", "line\nbreak"]]
		) == "\"a\tb\"\t\"q\"\"h\"\n\"x\"\"y\"\t\"line\nbreak\"\n",
		"escape.tsv_escape") and escape_ok
	var esc_text: String = esc_gallery.export_text()
	escape_ok = _check(["escape"], esc_gallery.export_rows().size() == 2 \
		and esc_text.contains(esc_gallery.tsv_escape(
			"weird\t\"name\"\nline\r"
		)) and esc_text.contains(esc_gallery.tsv_escape(
			"weird\t\"path\""
		)) and esc_text.contains("\t\"weird\t\"\"path\"\"\"\t") \
		and esc_text.ends_with("\n"), "escape.export_quoted") and escape_ok
	escape_ok = _check(["escape"], bool(
		esc_gallery.copy_photo_metadata().get("ok", false)
	) and esc_gallery.last_copied_metadata_text() == esc_text,
		"escape.copy_text") and escape_ok
	esc_gallery.dispose()
	_remove_dir(ESCAPE_DIR)

	# --- absent/invalid fields: `—` plus explicit localized reasons ---------
	_write_fixture(ABSENT_DIR, "good-1-100-20260401-000001.png", 6,
		"203004010000")
	var absent_gallery = PhotoGallery.new()
	absent_gallery.setup(self, en, ABSENT_DIR)
	absent_gallery.set_export_dir(EXPORT_DIR.path_join("absent"))
	await get_tree().process_frame
	absent_gallery.open()
	var absent_path := ABSENT_DIR.path_join("vanished.png")
	var good_path := ABSENT_DIR.path_join("good-1-100-20260401-000001.png")
	absent_gallery._entries = [
		{},
		{"name": "name-only.png"},
		{"path": absent_path, "name": "vanished.png", "size": -1},
		{
			"path": good_path,
			"name": "good-1-100-20260401-000001.png",
			"size": true,
		},
		{"name": 42, "path": "", "size": 3.5},
	]
	var absent_rows: Array = absent_gallery.export_rows()
	var absent_text: String = absent_gallery.export_text()
	var dash := PhotoGallery.EXPORT_DASH
	var all_reason := "name unavailable · path unavailable · size unavailable · availability unavailable"
	var absent_ok := true
	absent_ok = _check(["absent"], absent_rows.size() == 5 \
		and absent_rows[0][1] == dash and absent_rows[0][2] == dash \
		and absent_rows[0][3] == dash and absent_rows[0][4] == dash \
		and absent_rows[0][5] == "Yes" \
		and absent_rows[0][6] == all_reason \
		and _row_exists(absent_rows, [
			dash, dash, dash, dash, "Yes", all_reason,
		]), "absent.empty_entry") and absent_ok
	absent_ok = _check(["absent"], _row_exists(absent_rows, [
		"name-only.png", dash, dash, dash, "Yes",
		"path unavailable · size unavailable · availability unavailable",
	]) and _row_exists(absent_rows, [
		"vanished.png", absent_path, dash, "Unavailable", "Yes",
		"size unavailable · file unavailable",
	]) and _row_exists(absent_rows, [
		"good-1-100-20260401-000001.png", good_path, dash, "Available",
		"Yes", "size unavailable",
	]), "absent.reasons_and_availability") and absent_ok
	absent_ok = _check(["absent", "full"], absent_rows.size() == 5 \
		and _row_exists(absent_rows, [
			dash, dash, dash, dash, "Yes", all_reason,
		]) and absent_text.contains(dash) \
		and absent_text.contains("Missing values: 5") \
		and absent_text.contains("Photo gallery — 5 photos · 1 available") \
		and absent_text.contains("name unavailable") \
		and absent_text.contains("size unavailable") \
		and absent_text.contains("file unavailable") \
		and not absent_text.contains("!base.ui."), "absent.text") \
		and absent_ok
	# German missing reasons are localized.
	var de_absent = PhotoGallery.new()
	de_absent.setup(self, de, ABSENT_DIR)
	de_absent.set_export_dir(EXPORT_DIR.path_join("absent_de"))
	await get_tree().process_frame
	de_absent.open()
	de_absent._entries = [{"name": "x.png", "path": absent_path, "size": -1}]
	var de_absent_text: String = de_absent.export_text()
	absent_ok = _check(["absent", "i18n"], de_absent_text.contains(
		"Größe nicht verfügbar"
	) and de_absent_text.contains("Datei nicht verfügbar") \
		and de_absent_text.contains("Nicht verfügbar") \
		and de_absent_text.contains("Fehlend") \
		and de_absent_text.contains("Ja") \
		and not de_absent_text.contains("size unavailable"),
		"absent.de_reasons") and absent_ok
	de_absent.dispose()
	absent_gallery.dispose()
	_remove_dir(ABSENT_DIR)


func _run_bounds(en) -> void:
	var bounds_ok := true
	for index in 4:
		_write_fixture(
			BOUNDS_DIR,
			"bounds-1-100-20260401-%06d.png" % (index + 1),
			index + 1,
			"203004010000",
		)
	var gallery = PhotoGallery.new()
	gallery.setup(self, en, BOUNDS_DIR)
	gallery.set_export_dir(BOUNDS_EXPORT_DIR)
	await get_tree().process_frame
	gallery.open()
	var target := BOUNDS_EXPORT_DIR.path_join("photo_gallery.tsv")
	var target_abs := ProjectSettings.globalize_path(target)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(BOUNDS_EXPORT_DIR)
	)
	_write_text(target, "preserve me")

	gallery.set_export_bounds(2, 1048576)
	var row_refusal: Dictionary = gallery.export_photo_metadata()
	bounds_ok = _check(["bounds"], gallery.export_limits() == {
		"rows": 2, "bytes": 1048576,
	} and not gallery.export_within_bounds() \
		and not bool(row_refusal.get("ok", true)) \
		and str(row_refusal.get("status", "")) == "too_large" \
		and str(row_refusal.get("error", "")) == "too_large" \
		and int(row_refusal.get("rows", 0)) == 4 \
		and not bool(row_refusal.get("written", true)) \
		and str(row_refusal.get("text", "x")).is_empty() \
		and FileAccess.get_file_as_string(target_abs) == "preserve me" \
		and not FileAccess.file_exists(target_abs + ".tmp") \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.metadata_export_too_large"
		) and gallery.live_region().text.length() <= A11Y_NAME_LIMIT,
		"bounds.rows_refusal") and bounds_ok
	gallery.set_export_bounds(1024, 8)
	var byte_refusal: Dictionary = gallery.export_photo_metadata()
	bounds_ok = _check(["bounds"], not gallery.export_within_bounds() \
		and str(byte_refusal.get("status", "")) == "too_large" \
		and FileAccess.get_file_as_string(target_abs) == "preserve me" \
		and not FileAccess.file_exists(target_abs + ".tmp"),
		"bounds.bytes_refusal") and bounds_ok
	gallery.set_export_bounds(0, 0)
	bounds_ok = _check(["bounds"], gallery.export_limits() == {
		"rows": 1024, "bytes": 1048576,
	} and gallery.export_within_bounds(), "bounds.restore_defaults") \
		and bounds_ok
	var ok_export: Dictionary = gallery.export_photo_metadata()
	bounds_ok = _check(["bounds", "export"], bool(ok_export.get("ok", false)) \
		and FileAccess.get_file_as_string(target_abs) == gallery.export_text() \
		and not FileAccess.file_exists(target_abs + ".tmp"),
		"bounds.within_limits_ok") and bounds_ok

	# Exact 1,024-row cap: 1,025 modeled entries refuse, 1,024 pass.
	var saved_entries: Array = gallery._entries.duplicate()
	gallery._entries = []
	for index in 1025:
		gallery._entries.append({
			"name": "p%d.png" % index,
			"path": "user://cap/p%d.png" % index,
			"size": 1,
		})
	bounds_ok = _check(["bounds"], gallery.export_rows().size() == 1025 \
		and not gallery.export_within_bounds() \
		and str(gallery.export_photo_metadata().get("status", "")) \
			== "too_large", "bounds.row_cap_1025_refuses") and bounds_ok
	gallery._entries.pop_back()
	bounds_ok = _check(["bounds"], gallery.export_rows().size() == 1024 \
		and gallery.export_within_bounds() \
		and str(gallery.export_photo_metadata().get("status", "")) \
			== "exported", "bounds.row_cap_1024_allows") and bounds_ok
	gallery._entries = saved_entries

	# --- IO refusals: directory target, mkdir failure, open failure --------
	gallery.set_export_bounds(1024, 1048576)
	var resolve_dir := BOUNDS_EXPORT_DIR.path_join("resolve_dir")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(resolve_dir))
	var resolve_result: Dictionary = gallery.export_photo_metadata(resolve_dir)
	bounds_ok = _check(["bounds", "export"], bool(
		resolve_result.get("ok", false)
	) and str(resolve_result.get("path", "")) == ProjectSettings.globalize_path(
		resolve_dir.path_join("photo_gallery.tsv")
	) and FileAccess.get_file_as_string(ProjectSettings.globalize_path(
		resolve_dir.path_join("photo_gallery.tsv")
	)) == gallery.export_text(), "bounds.directory_resolution") and bounds_ok
	var blocker := BOUNDS_EXPORT_DIR.path_join("blocker")
	_write_text(blocker, "not a directory")
	var mkdir_result: Dictionary = gallery.export_photo_metadata(
		blocker.path_join("nested").path_join("photo_gallery.tsv")
	)
	bounds_ok = _check(["bounds", "export"], not bool(mkdir_result.get("ok", true)) \
		and str(mkdir_result.get("status", "")) == "failed" \
		and str(mkdir_result.get("error", "")) == "mkdir_failed" \
		and not bool(mkdir_result.get("written", true)) \
		and FileAccess.get_file_as_string(
			ProjectSettings.globalize_path(blocker)
		) == "not a directory" \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.metadata_export_failed",
			{"reason": "mkdir_failed"}
		), "bounds.mkdir_failed") and bounds_ok

	var dir_final := BOUNDS_EXPORT_DIR.path_join("photo_gallery.tsv")
	_remove_dir(dir_final)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_final))
	# A final filename that is itself a directory refuses without touching it.
	var target_dir_result: Dictionary = gallery.export_photo_metadata()
	bounds_ok = _check(["bounds", "export"], not bool(
		target_dir_result.get("ok", true)
	) and str(target_dir_result.get("status", "")) == "failed" \
		and str(target_dir_result.get("error", "")) == "target_is_directory" \
		and DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(
			dir_final
		)), "bounds.target_is_directory") and bounds_ok
	# Open failure: the `.tmp` sibling already exists as a directory.
	_remove_dir(dir_final)
	var tmp_dir := ProjectSettings.globalize_path(dir_final) + ".tmp"
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	var open_result: Dictionary = gallery.export_photo_metadata()
	bounds_ok = _check(["bounds", "export"], not bool(
		open_result.get("ok", true)
	) and str(open_result.get("status", "")) == "failed" \
		and str(open_result.get("error", "")) == "open_failed" \
		and not FileAccess.file_exists(ProjectSettings.globalize_path(dir_final)) \
		and DirAccess.dir_exists_absolute(tmp_dir), "bounds.open_failed") \
		and bounds_ok
	DirAccess.remove_absolute(tmp_dir)
	gallery.dispose()
	_remove_dir(BOUNDS_DIR)
	_remove_dir(BOUNDS_EXPORT_DIR)


func _run_i18n_and_rtl(en, de) -> void:
	var i18n_ok := true
	var keys_ok := true
	for key in NEW_KEYS:
		var template_en: String = en.raw(key, "en")
		var template_de: String = de.raw(key, "de")
		if template_en.is_empty() or template_de.is_empty() \
				or template_en.begins_with("!") or template_de.begins_with("!"):
			keys_ok = false
			continue
		if _placeholders(template_en) != _placeholders(template_de):
			keys_ok = false
		for locale in [["en", template_en], ["de", template_de]]:
			var template: String = str(locale[1])
			var pseudo_len := maxi(
				template.length() + 2,
				int(ceil(float(template.length()) * 1.3))
			)
			var limit := A11Y_DESC_LIMIT \
				if key.ends_with("_a11y_desc") else A11Y_NAME_LIMIT
			if template.length() > A11Y_NAME_LIMIT or pseudo_len > limit:
				keys_ok = false
	for key in [
		"base.ui.photo.gallery.copy_metadata",
		"base.ui.photo.gallery.export_tsv",
		"base.ui.photo.gallery.metadata_copied",
		"base.ui.photo.gallery.metadata_exported",
		"base.ui.photo.gallery.metadata_copy_clipboard_unavailable",
		"base.ui.photo.gallery.export.column.path",
		"base.ui.photo.gallery.export.missing.name",
	]:
		if en.t(key, {"rows": "1", "file": "f"}) \
				== de.t(key, {"rows": "1", "file": "f"}):
			keys_ok = false
	i18n_ok = _check(["i18n"], keys_ok, "i18n.parity_bounds") and i18n_ok

	_write_fixture(I18N_DIR, "de-1-100-20260403-000001.png", 1,
		"203004030000")
	_write_fixture(I18N_DIR, "de-1-100-20260403-000002.png", 2,
		"203004030000")
	var de_gallery = PhotoGallery.new()
	de_gallery.setup(self, de, I18N_DIR)
	de_gallery.set_export_dir(I18N_EXPORT_DIR)
	await get_tree().process_frame
	var de_open: bool = de_gallery.open()
	_injected_calls = 0
	_injected_text = ""
	_injected_mode = "ok"
	de_gallery.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var de_copy: Dictionary = de_gallery.copy_photo_metadata()
	var de_export: Dictionary = de_gallery.export_photo_metadata()
	var de_text: String = de_gallery.export_text()
	var de_file := FileAccess.get_file_as_string(
		ProjectSettings.globalize_path(
			I18N_EXPORT_DIR.path_join("photo_gallery.tsv")
		)
	)
	i18n_ok = _check(["i18n"], de_open \
		and de_gallery.copy_metadata_button().text == de.t(
			"base.ui.photo.gallery.copy_metadata"
		) and de_gallery.export_tsv_button().text == de.t(
			"base.ui.photo.gallery.export_tsv"
		) and de_gallery.copy_metadata_button().text != en.t(
			"base.ui.photo.gallery.copy_metadata"
		) and str(de_gallery.copy_metadata_button().accessibility_name) \
			== de.t("base.ui.photo.gallery.copy_metadata_a11y") \
		and str(de_gallery.export_tsv_button().accessibility_description) \
			== de.t("base.ui.photo.gallery.export_tsv_a11y_desc") \
		and str(de_gallery.copy_metadata_button().accessibility_description) \
			.length() <= A11Y_DESC_LIMIT \
		and bool(de_copy.get("ok", false)) \
		and str(de_copy.get("text", "")) == de_text \
		and _injected_text == de_text \
		and bool(de_export.get("ok", false)) \
		and de_file == de_text \
		and de_text.contains("\t".join(PackedStringArray(DE_COLUMNS)) + "\n") \
		and de_text.contains("Fotogalerie — 2 Fotos · 2 verfügbar") \
		and de_text.contains("Fehlende Werte: 0") \
		and de_gallery.status_text() == de.t(
			"base.ui.photo.gallery.metadata_exported",
			{"rows": "2", "file": "photo_gallery.tsv"}
		) and de_gallery.live_region().text == de_gallery.status_text() \
		and de_gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and not de_text.contains("!base.ui.") \
		and not de_gallery.status_text().contains("!base.ui."),
		"i18n.de_exact") and i18n_ok
	de_gallery.apply_direction("rtl")
	var rtl_ok: bool = de_gallery._root.layout_direction \
		== Control.LAYOUT_DIRECTION_RTL \
		and de_gallery.copy_metadata_button().is_layout_rtl() \
		and de_gallery.export_tsv_button().is_layout_rtl()
	de_gallery.apply_direction("ltr")
	var ltr_ok: bool = de_gallery._root.layout_direction \
		== Control.LAYOUT_DIRECTION_LTR \
		and not de_gallery.copy_metadata_button().is_layout_rtl() \
		and not de_gallery.export_tsv_button().is_layout_rtl()
	_check(["i18n", "focus"], rtl_ok and ltr_ok, "i18n.rtl_mirror")
	de_gallery.dispose()

	# Pseudo-expanded photo-gallery namespace stays bounded.
	_write_fixture(PSEUDO_DIR, "ps-1-100-20260403-000001.png", 1,
		"203004030000")
	var pseudo_i18n = WorldI18n.new("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.photo.gallery"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	pseudo_i18n.set_override_table(pseudo_table)
	var pseudo_gallery = PhotoGallery.new()
	pseudo_gallery.setup(self, pseudo_i18n, PSEUDO_DIR)
	pseudo_gallery.set_export_dir(PSEUDO_EXPORT_DIR)
	await get_tree().process_frame
	var pseudo_open: bool = pseudo_gallery.open()
	pseudo_gallery.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var pseudo_copy: Dictionary = pseudo_gallery.copy_photo_metadata()
	var pseudo_export: Dictionary = pseudo_gallery.export_photo_metadata()
	var pseudo_text: String = pseudo_gallery.export_text()
	var pseudo_status: String = pseudo_gallery.status_text()
	i18n_ok = _check(["i18n"], pseudo_open \
		and pseudo_gallery.copy_metadata_button().text.contains("«") \
		and pseudo_gallery.export_tsv_button().text.contains("«") \
		and pseudo_gallery.copy_metadata_button().text.length() \
			<= A11Y_NAME_LIMIT \
		and pseudo_gallery.export_tsv_button().text.length() \
			<= A11Y_NAME_LIMIT \
		and str(pseudo_gallery.copy_metadata_button().accessibility_name) \
			.contains("«") \
		and str(pseudo_gallery.copy_metadata_button() \
			.accessibility_description).length() <= A11Y_DESC_LIMIT \
		and str(pseudo_gallery.export_tsv_button() \
			.accessibility_description).length() <= A11Y_DESC_LIMIT \
		and not pseudo_gallery.copy_metadata_button().text.contains(
			"!base.ui."
		) and bool(pseudo_copy.get("ok", false)) \
		and bool(pseudo_export.get("ok", false)) \
		and pseudo_text.contains("«") \
		and not pseudo_text.contains("!base.ui.") \
		and pseudo_status.contains("«") \
		and pseudo_status.length() <= A11Y_NAME_LIMIT \
		and pseudo_gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and str(pseudo_gallery.status_label().accessibility_name).length() \
			<= A11Y_NAME_LIMIT, "i18n.pseudo_bounds") and i18n_ok
	pseudo_gallery.dispose()
	pseudo_i18n.set_override_table({})
	_remove_dir(I18N_DIR)
	_remove_dir(PSEUDO_DIR)
	_remove_dir(I18N_EXPORT_DIR)
	_remove_dir(PSEUDO_EXPORT_DIR)


func _run_world(en) -> void:
	var pad_ok := true
	var focus_ok := true
	var readonly_ok := true
	var copy_ok := true
	var export_ok := true
	_remove_dir(SHOT_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOT_DIR))
	_write_fixture(SHOT_DIR, "shot-1-100-20260404-000001.png", 1,
		"203004040000")
	_write_fixture(SHOT_DIR, "shot-1-100-20260404-000002.png", 2,
		"203004040000")
	_write_fixture(SHOT_DIR, "shot-1-100-20260404-000003.png", 3,
		"203004040000")
	var shots_before := _snapshot_dir(SHOT_DIR)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	world.i18n.set_override_table({})
	var checks_before: Dictionary = _world_checksums(world.core)
	var save_before: PackedByteArray = _read_bytes(world.save_path)
	var entered: bool = world._enter_photo_mode()
	var gallery = world.photo_gallery
	pad_ok = _check(["pad"], entered and world.photo_mode.is_active() \
		and gallery != null, "world.photo_ready") and pad_ok
	if gallery == null:
		world.queue_free()
		await get_tree().process_frame
		_remove_dir(SHOT_DIR)
		return
	gallery.set_export_dir(WORLD_EXPORT_DIR)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(WORLD_EXPORT_DIR)
	)
	_injected_calls = 0
	_injected_text = ""
	_injected_mode = "ok"
	gallery.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var opened: bool = world._open_photo_gallery()
	var expected_text: String = gallery.export_text()
	focus_ok = _check(["focus"], opened and gallery.is_open() \
		and gallery.copy_metadata_enabled() \
		and gallery.export_tsv_enabled() \
		and gallery.focused_button().has_focus(), "world.open_gallery") \
		and focus_ok

	# Tab ring: grid -> Sort -> Copy path -> Copy metadata -> Export TSV -> Delete all.
	gallery.focus_grid()
	var tabs_ok := true
	for expected in ["sort", "copy_path", "copy_metadata", "export_tsv", "delete_all"]:
		var handled: bool = world._handle_photo_gallery_event(_key(KEY_TAB))
		tabs_ok = tabs_ok and handled and gallery.focus_area() == expected
	focus_ok = _check(["focus", "pad"], tabs_ok \
		and gallery.delete_all_focused() \
		and gallery.delete_all_button().has_focus(), "world.tab_ring") \
		and focus_ok

	# Up/Down walk the full ring and wrap; Down returns to the grid.
	gallery.focus_grid()
	var up_ok: bool = world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.sort_focused() \
		and world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.copy_path_focused() \
		and world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.copy_metadata_focused() \
		and world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.export_tsv_focused() \
		and world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.delete_all_focused() \
		and world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.sort_focused() \
		and world._handle_photo_gallery_event(_key(KEY_DOWN)) \
		and gallery.focused_button().has_focus()
	focus_ok = _check(["focus", "pad"], up_ok, "world.up_chain_wrap") \
		and focus_ok

	# Left/Right step the action ring through the new metadata actions.
	gallery.focus_copy_path()
	focus_ok = _check(["focus", "pad"], \
		world._handle_photo_gallery_event(_key(KEY_RIGHT)) \
			and gallery.copy_metadata_focused() \
		and world._handle_photo_gallery_event(_key(KEY_RIGHT)) \
			and gallery.export_tsv_focused() \
		and world._handle_photo_gallery_event(_key(KEY_RIGHT)) \
			and gallery.delete_all_focused() \
		and world._handle_photo_gallery_event(_key(KEY_LEFT)) \
			and gallery.export_tsv_focused() \
		and world._handle_photo_gallery_event(_key(KEY_LEFT)) \
			and gallery.copy_metadata_focused() \
		and world._handle_photo_gallery_event(_key(KEY_LEFT)) \
			and gallery.copy_path_focused() \
		and world._handle_photo_gallery_event(_key(KEY_LEFT)) \
			and gallery.sort_focused(), "world.action_left_right") \
		and focus_ok

	# Keyboard Enter/Space/A activate the focused metadata action.
	var meta_before: int = gallery.metadata_copy_requests()
	var path_before: int = gallery.copy_requests()
	gallery.focus_copy_metadata()
	focus_ok = _check(["copy", "focus"], \
		world._handle_photo_gallery_event(_key(KEY_ENTER)) \
		and gallery.metadata_copy_requests() == meta_before + 1 \
		and _injected_text == expected_text \
		and not gallery.preview_visible() \
		and gallery.copy_metadata_focused() \
		and gallery.copy_requests() == path_before, "world.enter_copy_metadata") \
		and focus_ok
	meta_before = gallery.metadata_copy_requests()
	gallery.focus_copy_metadata()
	focus_ok = _check(["copy", "focus"], \
		world._handle_photo_gallery_event(_key(KEY_SPACE)) \
		and gallery.metadata_copy_requests() == meta_before + 1 \
		and not gallery.preview_visible() \
		and gallery.copy_metadata_focused(), "world.space_copy_metadata") \
		and focus_ok
	var export_before: int = gallery.export_requests()
	gallery.focus_export_tsv()
	focus_ok = _check(["export", "focus"], \
		world._handle_photo_gallery_event(_key(KEY_A)) \
		and gallery.export_requests() == export_before + 1 \
		and not gallery.preview_visible() \
		and gallery.export_tsv_focused(), "world.a_export_tsv") \
		and focus_ok
	export_before = gallery.export_requests()
	gallery.focus_export_tsv()
	export_ok = _check(["export", "focus"], \
		world._handle_photo_gallery_event(_key(KEY_ENTER)) \
		and gallery.export_requests() == export_before + 1 \
		and FileAccess.get_file_as_string(
			ProjectSettings.globalize_path(
				WORLD_EXPORT_DIR.path_join("photo_gallery.tsv")
			)
		) == expected_text, "world.enter_export_tsv") and export_ok

	# Pad D-pad walks/activates the ring with the same order.
	gallery.focus_grid()
	var pad_ring_ok: bool = \
		world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_UP)) \
			and gallery.sort_focused() \
		and world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_UP)) \
			and gallery.copy_path_focused() \
		and world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_UP)) \
			and gallery.copy_metadata_focused() \
		and world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_UP)) \
			and gallery.export_tsv_focused() \
		and world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_UP)) \
			and gallery.delete_all_focused() \
		and world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_DOWN)) \
			and gallery.focused_button().has_focus()
	focus_ok = _check(["pad", "focus"], pad_ring_ok, "world.pad_up_down_ring") \
		and focus_ok
	gallery.focus_copy_metadata()
	meta_before = gallery.metadata_copy_requests()
	path_before = gallery.copy_requests()
	pad_ok = _check(["pad", "copy"], \
		world._handle_photo_gallery_event(_pad(JOY_BUTTON_A)) \
		and gallery.metadata_copy_requests() == meta_before + 1 \
		and _injected_text == expected_text \
		and gallery.copy_requests() == path_before \
		and gallery.copy_metadata_focused(), "world.pad_a_copy_metadata") \
		and pad_ok
	gallery.focus_export_tsv()
	export_before = gallery.export_requests()
	pad_ok = _check(["pad", "export"], \
		world._handle_photo_gallery_event(_pad(JOY_BUTTON_A)) \
		and gallery.export_requests() == export_before + 1 \
		and gallery.export_tsv_focused(), "world.pad_a_export_tsv") \
		and pad_ok

	# Ctrl+C preserves Copy path routing and does not consume metadata copy.
	gallery.set_clipboard_writer(Callable())
	gallery.focus_grid()
	var selected_path: String = gallery.selected_path()
	var selected_abs: String = ProjectSettings.globalize_path(selected_path)
	path_before = gallery.copy_requests()
	meta_before = gallery.metadata_copy_requests()
	world._input(_key(KEY_C, true))
	copy_ok = _check(["copy", "pad"], \
		gallery.copy_requests() == path_before + 1 \
		and gallery.metadata_copy_requests() == meta_before \
		and gallery.last_copied_text() == selected_abs \
		and gallery.status_text() == world.i18n.t(
			"base.ui.photo.gallery.copy_clipboard_unavailable",
			{"name": gallery.selected_name()}
		) and not gallery.preview_visible() and gallery.is_open(),
		"world.ctrl_c_preserves_path_copy") and copy_ok
	var shift_claimed: bool = world._handle_photo_gallery_event(
		_key(KEY_C, true, true)
	)
	copy_ok = _check(["copy"], not shift_claimed \
		and gallery.copy_requests() == path_before + 1 \
		and gallery.metadata_copy_requests() == meta_before,
		"world.ctrl_shift_c_unclaimed") and copy_ok

	# Preview stays independent; export metadata is unchanged with slideshow open.
	pad_ok = _check(["pad", "focus"], \
		world._handle_photo_gallery_event(_key(KEY_ENTER)) \
		and gallery.preview_visible() \
		and gallery.export_text() == expected_text \
		and not gallery.focus_copy_metadata() \
		and not gallery.focus_export_tsv(), "world.preview_open") and pad_ok
	world._input(_key(KEY_RIGHT))
	pad_ok = _check(["pad", "export"], gallery.preview_visible() \
		and gallery.export_text() == expected_text \
		and gallery.export_rows().size() == 3, "world.preview_step_export_stable") \
		and pad_ok
	world._input(_key(KEY_ESCAPE))
	pad_ok = _check(["pad", "focus"], not gallery.preview_visible() \
		and gallery.focused_button().has_focus(), "world.esc_preview") and pad_ok

	# Read-only cache, screenshots, save, world checksums; then close/exit.
	var cache_after_actions: Dictionary = gallery.cache_snapshot()
	gallery.copy_photo_metadata()
	gallery.export_photo_metadata()
	readonly_ok = _check(["readonly"], \
		_same_cache(cache_after_actions, gallery.cache_snapshot()) \
		and _snapshot_dir(SHOT_DIR) == shots_before \
		and _read_bytes(world.save_path) == save_before \
		and _world_checksums(world.core) == checks_before,
		"world.readonly_unchanged") and readonly_ok
	pad_ok = _check(["pad", "focus"], \
		world._handle_photo_gallery_event(_pad(JOY_BUTTON_B)) \
		and not gallery.is_open() \
		and world.photo_mode.is_active(), "world.pad_b_closes") and pad_ok
	var closed_copy: Dictionary = gallery.copy_photo_metadata()
	var closed_export: Dictionary = gallery.export_photo_metadata()
	readonly_ok = _check(["readonly", "empty"], \
		str(closed_copy.get("status", "")) == "closed" \
		and str(closed_export.get("status", "")) == "closed" \
		and _world_checksums(world.core) == checks_before \
		and _read_bytes(world.save_path) == save_before \
		and _snapshot_dir(SHOT_DIR) == shots_before,
		"world.closed_readonly") and readonly_ok
	world._exit_photo_mode()
	gallery.dispose()
	world.queue_free()
	await get_tree().process_frame
	_remove_dir(SHOT_DIR)
	_remove_dir(WORLD_EXPORT_DIR)


func _row_exists(rows: Array, tail: Array) -> bool:
	for raw in rows:
		var row: Array = raw
		if row.size() != tail.size() + 1:
			continue
		var matches := true
		for index in tail.size():
			if str(row[index + 1]) != str(tail[index]):
				matches = false
				break
		if matches:
			return true
	return false


func _inject_clipboard(text: String) -> Dictionary:
	_injected_calls += 1
	_injected_text = text
	if _injected_mode == "refuse":
		return {"clipboard": false, "written": false, "reason": "no_clipboard"}
	return {"clipboard": true, "written": true, "reason": ""}


func _world_checksums(core) -> Dictionary:
	var population: Dictionary = core.population_state()
	var economy: Dictionary = core.economy_state()
	var construction: Dictionary = core.construction_sites()
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(core.utilities_checksum()),
		"services": str(core.services_checksum()),
	}


func _expected_tsv(summary: String, missing_summary: String,
		columns: Array, rows: Array) -> String:
	var lines := PackedStringArray()
	lines.append("# " + summary)
	lines.append("# " + missing_summary)
	lines.append("\t".join(PackedStringArray(columns)))
	for row in rows:
		lines.append("\t".join(PackedStringArray(row)))
	return "\n".join(lines) + "\n"


func _placeholders(template: String) -> Array:
	var found: Array = []
	var cursor := 0
	while true:
		var start := template.find("{", cursor)
		if start < 0:
			break
		var end := template.find("}", start)
		if end < 0:
			break
		found.append(template.substr(start + 1, end - start - 1))
		cursor = end + 1
	found.sort()
	return found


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


func _same_cache(left: Dictionary, right: Dictionary) -> bool:
	return var_to_str(left) == var_to_str(right)


func _same_dict(left: Dictionary, right: Dictionary) -> bool:
	return var_to_str(left) == var_to_str(right)


func _file_len(uri: String) -> int:
	var file := FileAccess.open(ProjectSettings.globalize_path(uri), FileAccess.READ)
	if file == null:
		return -1
	var length := file.get_length()
	file.close()
	return length


func _read_bytes(path: String) -> PackedByteArray:
	if path.is_empty():
		return PackedByteArray()
	var absolute := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(absolute):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(absolute)


func _key(keycode: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.keycode = keycode
	event.pressed = true
	event.echo = false
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	return event


func _pad(button: int) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	return event


func _snapshot_dir(directory: String, only_name: String = "") -> Dictionary:
	var result := {}
	var absolute := ProjectSettings.globalize_path(directory)
	if not DirAccess.dir_exists_absolute(absolute):
		return result
	var dir := DirAccess.open(absolute)
	if dir == null:
		return result
	for raw in dir.get_files():
		var name := str(raw)
		if not only_name.is_empty() and name != only_name:
			continue
		var path := directory.path_join(name)
		var st := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.READ)
		var size := st.get_length() if st != null else -1
		if st != null:
			st.close()
		result[name] = {
			"size": size,
			"md5": FileAccess.get_md5(ProjectSettings.globalize_path(path)),
			"mtime": int(FileAccess.get_modified_time(path)),
		}
	return result


func _write_fixture(directory: String, name: String, shade: int,
		mtime: String) -> String:
	var path := directory.path_join(name)
	var image := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	image.fill(Color(float(shade % 11) / 11.0, 0.3, 0.5, 1.0))
	var err := image.save_png(ProjectSettings.globalize_path(path))
	if err != OK:
		_failures.append("fixture_save:" + name)
	if not mtime.is_empty():
		_set_mtime(path, mtime)
	return path


func _set_mtime(path: String, stamp: String) -> bool:
	var touch := "/usr/bin/touch" if FileAccess.file_exists("/usr/bin/touch") \
		else "touch"
	var code := OS.execute(touch, ["-t", stamp, ProjectSettings.globalize_path(path)])
	return code == 0 and int(FileAccess.get_modified_time(path)) > 0


func _set_file(uri: String, contents: String) -> void:
	var file := FileAccess.open(ProjectSettings.globalize_path(uri), FileAccess.WRITE)
	if file != null:
		file.store_string(contents)
		file.close()


func _write_text(uri: String, text: String) -> void:
	_set_file(uri, text)


func _chmod(directory: String, mode: String) -> bool:
	var chmod := "/bin/chmod" if FileAccess.file_exists("/bin/chmod") else "chmod"
	return OS.execute(chmod, [mode, ProjectSettings.globalize_path(directory)]) == 0


func _remove_dir(uri: String) -> void:
	var absolute := ProjectSettings.globalize_path(uri)
	if DirAccess.dir_exists_absolute(absolute):
		_chmod(uri, "755")
		var dir := DirAccess.open(absolute)
		if dir != null:
			for file in dir.get_files():
				dir.remove(file)
			for sub in dir.get_directories():
				_remove_dir(uri.path_join(str(sub)))
		DirAccess.remove_absolute(absolute)
	elif FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)


func _cleanup() -> void:
	for dir in [
		MAIN_DIR, ESCAPE_DIR, ABSENT_DIR, BOUNDS_DIR, EMPTY_DIR, MISSING_DIR,
		I18N_DIR, PSEUDO_DIR, EXPORT_DIR, I18N_EXPORT_DIR,
		PSEUDO_EXPORT_DIR, BOUNDS_EXPORT_DIR, WORLD_EXPORT_DIR, FAILURE_DIR,
	]:
		_remove_dir(dir)
