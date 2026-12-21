extends Control

## Headless contract for the photo-gallery Copy path action (docs/102 §4).
##
## Covers:
##   - a focusable Copy path control in the gallery action bar, visible,
##     enabled, and focusable only while the gallery is open on a readable
##     selected entry; hidden/disabled with a valid focus fallback when
##     closed, empty, unavailable, or when the selected file vanished;
##   - exact absolute OS path copying (`ProjectSettings.globalize_path(
##     selected_path())`) for the grid selection and synced preview slideshow;
##   - headless clipboard-unavailable refusal that still records the exact
##     text, plus the injectable clipboard seam success/refusal outcomes;
##   - activation via click, Enter/Space/A, pad A, and world-routed Ctrl+C
##     consumed only while the gallery is open;
##   - ring navigation grid -> Sort -> Copy path -> Delete all with Up/Down/
##     Left/Right/Tab/pad coherence and unchanged preview/Enter/Esc behavior;
##   - EN/DE parity, distinct labels, placeholder match, bounded <=120/240
##     after pseudo expansion, and RTL mirroring through UiDirection;
##   - no photo/file/cache/save/checksum or store mutation.
##
## Prints:
##   PHOTO_COPY_PATH status=ok checks=<n> copy=1 path=1 preview=1 empty=1 focus=1 pad=1 i18n=1 readonly=1
##   PHOTO_COPY_PATH_SMOKE status=ok

const PhotoGallery = preload("res://photo_gallery.gd")
const WorldI18n = preload("res://world_i18n.gd")
const WorldScene = preload("res://world_placement.tscn")

const MAIN_DIR := "user://photo_copy_path_main"
const EMPTY_DIR := "user://photo_copy_path_empty"
const MISSING_DIR := "user://photo_copy_path_missing"
const MISSING_FILE_DIR := "user://photo_copy_path_missing_file"
const I18N_DIR := "user://photo_copy_path_i18n"
const PSEUDO_DIR := "user://photo_copy_path_pseudo"
const SHOT_DIR := "user://screenshots"
const OUTSIDE_FILE := "user://photo_copy_path_outside.png"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const COPY_KEYS := [
	"base.ui.photo.gallery.copy_path",
	"base.ui.photo.gallery.copy_path_a11y",
	"base.ui.photo.gallery.copy_path_a11y_desc",
	"base.ui.photo.gallery.copied",
	"base.ui.photo.gallery.copy_clipboard_unavailable",
	"base.ui.photo.gallery.copy_empty",
	"base.ui.photo.gallery.copy_missing",
	"base.ui.photo.gallery.copy_folder_unavailable",
	"base.ui.photo.gallery.copy_closed",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"copy": true, "path": true, "preview": true, "empty": true,
	"focus": true, "pad": true, "i18n": true, "readonly": true,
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
		printerr("PHOTO_COPY_PATH_FAIL " + ", ".join(_failures))
		print("PHOTO_COPY_PATH status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		print("PHOTO_COPY_PATH_SMOKE status=failed")
		get_tree().quit(1)
		return
	print(
		"PHOTO_COPY_PATH status=ok checks=%d copy=%d path=%d preview=%d empty=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			int(_groups["copy"]), int(_groups["path"]),
			int(_groups["preview"]), int(_groups["empty"]),
			int(_groups["focus"]), int(_groups["pad"]),
			int(_groups["i18n"]), int(_groups["readonly"]),
		]
	)
	print("PHOTO_COPY_PATH_SMOKE status=ok")
	get_tree().quit(0)


func _run() -> void:
	await _run_gallery()
	await _run_empty_missing_and_focus_fallback()
	await _run_i18n_and_rtl()
	await _run_world()


func _run_gallery() -> void:
	_remove_dir(MAIN_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(MAIN_DIR))
	_write_fixture(MAIN_DIR, "photo-1-100-20260401-000001.png", 1, "203004010000")
	_write_fixture(MAIN_DIR, "photo-1-100-20260401-000002.png", 2, "203004010000")
	_write_fixture(MAIN_DIR, "photo-1-100-20260401-000003.png", 3, "203004010000")
	_write_text(MAIN_DIR.path_join("corrupt.png"), "not a png")
	_set_file(OUTSIDE_FILE, "outside")
	var files_before := _snapshot_dir(MAIN_DIR)
	var outside_before := _snapshot_dir("user://", OUTSIDE_FILE.get_file())
	var en = WorldI18n.new("en")
	var gallery = PhotoGallery.new()
	gallery.setup(self, en, MAIN_DIR)
	await get_tree().process_frame

	var copy_ok := true
	var path_ok := true
	var preview_ok := true
	var focus_ok := true
	var readonly_ok := true

	# --- closed: hidden, disabled, non-focusable, localized refusal --------
	var closed_req: int = gallery.copy_requests()
	var closed_ann: int = gallery.announce_count()
	var closed_res: Dictionary = gallery.copy_selected_path()
	var closed_btn: Button = gallery.copy_path_button()
	copy_ok = _check(["copy", "focus"], closed_btn != null \
		and not gallery.is_open() and not gallery.copy_path_enabled() \
		and closed_btn.disabled and closed_btn.focus_mode == Control.FOCUS_NONE \
		and not closed_btn.is_visible_in_tree() \
		and not bool(closed_res.get("ok", true)) \
		and str(closed_res.get("status", "")) == "closed" \
		and str(closed_res.get("reason", "")) == "closed" \
		and str(closed_res.get("text", "x")).is_empty() \
		and gallery.copy_requests() == closed_req + 1 \
		and gallery.last_copied_text().is_empty() \
		and gallery.status_text() == en.t("base.ui.photo.gallery.copy_closed") \
		and gallery.live_region().text == en.t("base.ui.photo.gallery.copy_closed") \
		and gallery.announce_count() == closed_ann + 1, "copy.closed_refusal") and copy_ok
	closed_btn.pressed.emit()
	copy_ok = _check("copy", gallery.copy_requests() == closed_req + 1,
		"copy.closed_signal_noop") and copy_ok

	# --- open on readable entries: visible, enabled, labeled, bounded ------
	var opened: bool = gallery.open()
	var snap: Dictionary = gallery.snapshot()
	focus_ok = _check(["focus"], opened and gallery.visible_count() == 3 \
		and gallery.corrupt_count() == 1 \
		and gallery.selected_name() == "photo-1-100-20260401-000003.png" \
		and gallery.focused_button() != null \
		and gallery.focused_button().has_focus() \
		and gallery.copy_path_enabled() and gallery.focus_ring_style_ok() \
		and closed_btn.visible and closed_btn.is_visible_in_tree() \
		and not closed_btn.disabled \
		and closed_btn.focus_mode == Control.FOCUS_ALL \
		and closed_btn.has_theme_stylebox_override("focus") \
		and bool(snap.get("copy_path_enabled", false)) \
		and bool(snap.get("copy_path_visible", false)) \
		and gallery.copy_path_label_text() == en.t(
			"base.ui.photo.gallery.copy_path"
		) and closed_btn.text == en.t("base.ui.photo.gallery.copy_path") \
		and closed_btn.tooltip_text == closed_btn.text \
		and str(closed_btn.accessibility_name) == en.t(
			"base.ui.photo.gallery.copy_path_a11y"
		) and str(closed_btn.accessibility_description) == en.t(
			"base.ui.photo.gallery.copy_path_a11y_desc"
		) and str(closed_btn.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(closed_btn.accessibility_description).length() \
			<= A11Y_DESC_LIMIT, "focus.open_control") and focus_ok

	# --- grid selected path: exact absolute path, headless honest record ---
	var selected_path: String = gallery.selected_path()
	var expected_abs: String = ProjectSettings.globalize_path(selected_path)
	var root_abs: String = ProjectSettings.globalize_path(MAIN_DIR).trim_suffix("/")
	path_ok = _check(["path", "readonly"], not selected_path.is_empty() \
		and expected_abs.begins_with("/") and expected_abs.begins_with(root_abs + "/") \
		and expected_abs.get_base_dir() == root_abs \
		and expected_abs.get_file() == gallery.selected_name() \
		and not expected_abs.contains("..") \
		and not selected_path.begins_with("/"), "path.grid_absolute") and path_ok
	var cache_before: Dictionary = gallery.cache_snapshot()
	var ann: int = gallery.announce_count()
	var req: int = gallery.copy_requests()
	var res: Dictionary = gallery.copy_selected_path()
	copy_ok = _check(["copy", "path"], bool(res.get("ok", false)) \
		and str(res.get("status", "")) == "unavailable" \
		and str(res.get("reason", "")) == "headless" \
		and not bool(res.get("clipboard", true)) \
		and not bool(res.get("written", true)) \
		and str(res.get("text", "")) == expected_abs \
		and not str(res.get("text", "")).ends_with("\n") \
		and not str(res.get("text", "")).contains("\"") \
		and str(res.get("name", "")) == gallery.selected_name() \
		and str(res.get("path", "")) == selected_path \
		and gallery.copy_requests() == req + 1 \
		and gallery.last_copied_text() == expected_abs \
		and _same_dict(gallery.last_copy_result(), res), "copy.grid_headless") and copy_ok
	copy_ok = _check(["copy", "i18n"], gallery.status_text() == en.t(
		"base.ui.photo.gallery.copy_clipboard_unavailable",
		{"name": gallery.selected_name()}
	) and gallery.live_region().text == gallery.status_text() \
		and gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and gallery.status_label().visible \
		and gallery.status_label().text == gallery.status_text() \
		and str(gallery.status_label().accessibility_name).length() \
			<= A11Y_NAME_LIMIT \
		and gallery.announce_count() == ann + 1 \
		and int(gallery.live_region().accessibility_live) \
			== PhotoGallery.A11Y_LIVE_POLITE \
		and not gallery.status_text().contains("!base.ui."), "copy.status_live") and copy_ok
	readonly_ok = _check(["readonly"], _same_cache(cache_before, gallery.cache_snapshot()) \
		and _snapshot_dir(MAIN_DIR) == files_before \
		and _snapshot_dir("user://", OUTSIDE_FILE.get_file()) == outside_before,
		"readonly.copy_no_changes") and readonly_ok

	# --- injectable seam + click activation: success localized ------------
	_injected_calls = 0
	_injected_text = ""
	_injected_mode = "ok"
	gallery.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var moved: int = gallery.move_selection(1)
	var target_name: String = gallery.selected_name()
	var target_user_path: String = gallery.selected_path()
	var target_abs: String = ProjectSettings.globalize_path(target_user_path)
	ann = gallery.announce_count()
	req = gallery.copy_requests()
	gallery.copy_path_button().pressed.emit()
	var click_res: Dictionary = gallery.last_copy_result()
	copy_ok = _check(["copy", "path", "focus"], moved == 1 \
		and target_name == "photo-1-100-20260401-000002.png" \
		and _injected_calls == 1 and _injected_text == target_abs \
		and gallery.copy_path_button().has_focus() \
		and gallery.copy_path_focused() \
		and gallery.focus_area() == "copy_path" \
		and gallery.copy_requests() == req + 1 \
		and gallery.last_copied_text() == target_abs \
		and bool(click_res.get("ok", false)) \
		and str(click_res.get("status", "")) == "copied" \
		and bool(click_res.get("clipboard", false)) \
		and bool(click_res.get("written", false)) \
		and str(click_res.get("reason", "x")).is_empty() \
		and str(click_res.get("text", "")) == target_abs \
		and str(click_res.get("name", "")) == target_name \
		and not gallery.preview_visible() \
		and gallery.focused_index() == 1 \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.copied", {"name": target_name}
		) and gallery.live_region().text == gallery.status_text() \
		and gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and gallery.announce_count() == ann + 1, "copy.click_success") and copy_ok
	readonly_ok = _check(["readonly"], _same_cache(cache_before, gallery.cache_snapshot()) \
		and _snapshot_dir(MAIN_DIR) == files_before, "readonly.click_no_changes") and readonly_ok

	# Injectable seam refusal: honest unavailable while exact text recorded.
	_injected_mode = "refuse"
	ann = gallery.announce_count()
	req = gallery.copy_requests()
	var refused_res: Dictionary = gallery.copy_selected_path()
	copy_ok = _check("copy", bool(refused_res.get("ok", false)) \
		and str(refused_res.get("status", "")) == "unavailable" \
		and str(refused_res.get("reason", "")) == "no_clipboard" \
		and not bool(refused_res.get("clipboard", true)) \
		and not bool(refused_res.get("written", true)) \
		and str(refused_res.get("text", "")) == target_abs \
		and gallery.last_copied_text() == target_abs \
		and gallery.copy_requests() == req + 1 \
		and _injected_text == target_abs \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.copy_clipboard_unavailable",
			{"name": target_name}
		) and gallery.live_region().text == gallery.status_text() \
		and gallery.announce_count() == ann + 1, "copy.injected_refusal") and copy_ok
	_injected_mode = "ok"

	# --- keyboard activation (activate) and ring navigation ----------------
	ann = gallery.announce_count()
	req = gallery.copy_requests()
	var activated: bool = gallery.activate()
	copy_ok = _check(["copy", "focus"], activated \
		and gallery.copy_requests() == req + 1 \
		and gallery.last_copied_text() == target_abs \
		and not gallery.preview_visible() \
		and gallery.copy_path_focused() \
		and gallery.copy_path_button().has_focus() \
		and gallery.announce_count() == ann + 1, "copy.activate_keyboard") and copy_ok
	focus_ok = _check("focus", gallery.cycle_focus(1) == "copy_metadata" \
		and gallery.copy_metadata_focused() \
		and gallery.copy_metadata_button().has_focus() \
		and gallery.cycle_focus(1) == "export_tsv" \
		and gallery.export_tsv_focused() \
		and gallery.export_tsv_button().has_focus() \
		and gallery.cycle_focus(1) == "delete_all" \
		and gallery.delete_all_focused() \
		and gallery.delete_all_button().has_focus() \
		and gallery.cycle_focus(1) == "grid" \
		and gallery.focused_button().has_focus() \
		and gallery.cycle_focus(-1) == "delete_all" \
		and gallery.cycle_focus(-1) == "export_tsv" \
		and gallery.cycle_focus(-1) == "copy_metadata" \
		and gallery.cycle_focus(-1) == "copy_path" \
		and gallery.copy_path_focused() \
		and gallery.copy_path_button().has_focus() \
		and gallery.cycle_focus(-1) == "sort" \
		and gallery.sort_focused() \
		and gallery.cycle_focus(1) == "copy_path" \
		and gallery.copy_path_focused(), "focus.ring_order") and focus_ok
	focus_ok = _check("focus", gallery.focus_copy_path() \
		and gallery.copy_path_button().has_focus() \
		and gallery.focus_area() == "copy_path" \
		and gallery.focus_sort() and gallery.focus_delete_all() \
		and gallery.focus_grid() and gallery.focused_button().has_focus(),
		"focus.direct_methods") and focus_ok
	focus_ok = _check("focus", gallery.copy_path_button().has_focus() == false \
		and gallery.focus_copy_path() \
		and gallery.copy_path_button().has_focus(), "focus.refocus") and focus_ok

	# --- preview slideshow: active preview photo path stays in sync --------
	var preview_open: bool = gallery.preview()
	var preview_path: String = gallery.selected_path()
	var preview_abs: String = ProjectSettings.globalize_path(preview_path)
	preview_ok = _check(["preview", "focus"], preview_open \
		and gallery.preview_visible() \
		and gallery.preview_index() == gallery.focused_index() \
		and preview_path == str(
			gallery._entries[gallery.preview_index()]["path"]
		) and gallery.preview_name() == preview_path.get_file() \
		and not gallery.copy_path_focused() \
		and not gallery.focus_copy_path() \
		and gallery.preview_close_button().has_focus(), "preview.open_sync") and preview_ok
	req = gallery.copy_requests()
	ann = gallery.announce_count()
	var preview_res: Dictionary = gallery.copy_selected_path()
	preview_ok = _check(["preview", "copy", "path"], \
		bool(preview_res.get("ok", false)) \
		and str(preview_res.get("status", "")) == "copied" \
		and str(preview_res.get("text", "")) == preview_abs \
		and str(preview_res.get("name", "")) == gallery.preview_name() \
		and gallery.last_copied_text() == preview_abs \
		and gallery.preview_visible() \
		and gallery.copy_requests() == req + 1 \
		and gallery.live_region().text == en.t(
			"base.ui.photo.gallery.copied", {"name": gallery.preview_name()}
		) and gallery.announce_count() == ann + 1, "preview.copy_exact") and preview_ok
	var stepped: bool = gallery.preview_step(1)
	var stepped_path: String = gallery.selected_path()
	var stepped_abs: String = ProjectSettings.globalize_path(stepped_path)
	var stepped_res: Dictionary = gallery.copy_selected_path()
	preview_ok = _check(["preview", "path", "copy"], stepped \
		and stepped_path != preview_path \
		and gallery.selected_path() == str(
			gallery._entries[gallery.preview_index()]["path"]
		) and gallery.preview_name() == gallery.selected_name() \
		and gallery.focused_index() == gallery.preview_index() \
		and str(stepped_res.get("text", "")) == stepped_abs \
		and gallery.last_copied_text() == stepped_abs \
		and gallery.preview_visible(), "preview.step_copy_sync") and preview_ok
	req = gallery.copy_requests()
	var preview_closed: bool = gallery.activate()
	preview_ok = _check(["preview", "focus"], preview_closed \
		and not gallery.preview_visible() \
		and gallery.copy_requests() == req \
		and gallery.focused_button().has_focus() \
		and gallery.focus_area() == "grid", "preview.activate_closes") and preview_ok

	# --- RTL mirrors the action row through UiDirection --------------------
	gallery.apply_direction("rtl")
	var rtl_ok: bool = gallery._root.layout_direction == Control.LAYOUT_DIRECTION_RTL \
		and gallery.copy_path_button().is_layout_rtl()
	gallery.apply_direction("ltr")
	var ltr_ok: bool = gallery._root.layout_direction == Control.LAYOUT_DIRECTION_LTR \
		and not gallery.copy_path_button().is_layout_rtl()
	_check(["i18n", "focus"], rtl_ok and ltr_ok, "i18n.rtl_mirror")

	readonly_ok = _check(["readonly"], _same_cache(cache_before, gallery.cache_snapshot()) \
		and _snapshot_dir(MAIN_DIR) == files_before \
		and _snapshot_dir("user://", OUTSIDE_FILE.get_file()) == outside_before,
		"readonly.gallery_unchanged") and readonly_ok
	gallery.dispose()
	_remove_dir(MAIN_DIR)
	_remove_dir(OUTSIDE_FILE)


func _run_empty_missing_and_focus_fallback() -> void:
	_remove_dir(EMPTY_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(EMPTY_DIR))
	_write_text(EMPTY_DIR.path_join("corrupt.png"), "still not a png")
	var en = WorldI18n.new("en")

	# Empty gallery: hidden/disabled/focusable=no, localized empty refusal.
	var empty_gallery = PhotoGallery.new()
	empty_gallery.setup(self, en, EMPTY_DIR)
	await get_tree().process_frame
	var empty_open: bool = empty_gallery.open()
	var empty_btn: Button = empty_gallery.copy_path_button()
	var empty_ann: int = empty_gallery.announce_count()
	var empty_req: int = empty_gallery.copy_requests()
	var empty_res: Dictionary = empty_gallery.copy_selected_path()
	_check(["empty", "focus"], empty_open \
		and empty_gallery.visible_count() == 0 \
		and not empty_gallery.copy_path_enabled() \
		and empty_btn != null and empty_btn.disabled \
		and empty_btn.focus_mode == Control.FOCUS_NONE \
		and not empty_btn.is_visible_in_tree() \
		and bool(empty_gallery.snapshot().get("empty_visible", false)) \
		and not bool(empty_gallery.snapshot().get("sort_visible", true)) \
		and empty_gallery.focus_area() == "root" \
		and not empty_gallery.focus_copy_path() \
		and empty_gallery.cycle_focus(1).is_empty() \
		and not bool(empty_res.get("ok", true)) \
		and str(empty_res.get("status", "")) == "empty" \
		and str(empty_res.get("reason", "")) == "empty" \
		and str(empty_res.get("text", "x")).is_empty() \
		and empty_gallery.copy_requests() == empty_req + 1 \
		and empty_gallery.last_copied_text().is_empty() \
		and empty_gallery.status_text() == en.t(
			"base.ui.photo.gallery.copy_empty"
		) and empty_gallery.live_region().text == empty_gallery.status_text() \
		and empty_gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and empty_gallery.announce_count() == empty_ann + 1, "empty.refusal") \
		and _check("empty", empty_gallery.activate() == false, "empty.activate_noop")
	empty_btn.pressed.emit()
	_check("empty", empty_gallery.copy_requests() == empty_req + 1,
		"empty.pressed_noop")
	empty_gallery.dispose()
	_remove_dir(EMPTY_DIR)

	# Missing folder: localized unavailable refusal, hidden/disabled.
	_remove_dir(MISSING_DIR)
	var missing_gallery = PhotoGallery.new()
	missing_gallery.setup(self, en, MISSING_DIR)
	await get_tree().process_frame
	var missing_open: bool = missing_gallery.open()
	var missing_ann: int = missing_gallery.announce_count()
	var missing_res: Dictionary = missing_gallery.copy_selected_path()
	_check(["empty", "i18n"], missing_open \
		and missing_gallery.visible_count() == 0 \
		and missing_gallery.corrupt_count() == 0 \
		and not missing_gallery.copy_path_enabled() \
		and missing_gallery.copy_path_button().disabled \
		and missing_gallery.copy_path_button().focus_mode \
			== Control.FOCUS_NONE \
		and not missing_gallery.copy_path_button().is_visible_in_tree() \
		and bool(missing_gallery.snapshot().get("empty_visible", false)) \
		and not bool(missing_gallery.snapshot().get("sort_visible", true)) \
		and missing_gallery.focus_area() == "root" \
		and not bool(missing_res.get("ok", true)) \
		and str(missing_res.get("status", "")) == "unavailable" \
		and str(missing_res.get("reason", "")) == "unavailable" \
		and str(missing_res.get("text", "x")).is_empty() \
		and missing_gallery.status_text() == en.t(
			"base.ui.photo.gallery.copy_folder_unavailable"
		) and missing_gallery.live_region().text \
			== missing_gallery.status_text() \
		and missing_gallery.announce_count() == missing_ann + 1,
		"missing.folder_refusal")
	missing_gallery.dispose()

	# Selected file vanished: refusal, button disabled/hidden, focus falls
	# back validly to the grid, then empty refresh falls back to the root.
	_remove_dir(MISSING_FILE_DIR)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(MISSING_FILE_DIR)
	)
	_write_fixture(MISSING_FILE_DIR, "gone-1-100-20260402-000002.png", 2,
		"203004020000")
	_write_fixture(MISSING_FILE_DIR, "stays-1-100-20260402-000001.png", 1,
		"203004020000")
	var vanish = PhotoGallery.new()
	vanish.setup(self, en, MISSING_FILE_DIR)
	await get_tree().process_frame
	var vanish_open: bool = vanish.open()
	var vanish_focus: bool = vanish.focus_copy_path()
	var gone_name: String = vanish.selected_name()
	var gone_path: String = vanish.selected_path()
	var vanish_btn: Button = vanish.copy_path_button()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(gone_path))
	var vanish_ann: int = vanish.announce_count()
	var vanish_res: Dictionary = vanish.copy_selected_path()
	_check(["focus", "empty", "path"], vanish_open and vanish_focus \
		and not bool(vanish_res.get("ok", true)) \
		and str(vanish_res.get("status", "")) == "missing" \
		and str(vanish_res.get("reason", "")) == "missing" \
		and str(vanish_res.get("text", "x")).is_empty() \
		and str(vanish_res.get("name", "")) == gone_name \
		and not vanish.copy_path_enabled() \
		and vanish_btn.disabled \
		and vanish_btn.focus_mode == Control.FOCUS_NONE \
		and not vanish_btn.is_visible_in_tree() \
		and not vanish.copy_path_focused() \
		and vanish.focus_area() == "grid" \
		and vanish.focused_button() != null \
		and vanish.focused_button().has_focus() \
		and vanish.status_text() == en.t(
			"base.ui.photo.gallery.copy_missing", {"name": gone_name}
		) and vanish.live_region().text == vanish.status_text() \
		and vanish.live_region().text.length() <= A11Y_NAME_LIMIT \
		and vanish.announce_count() == vanish_ann + 1,
		"missing.selected_file_focus_fallback")
	var refreshed: int = vanish.refresh()
	_check(["empty", "focus"], refreshed == 1 \
		and vanish.visible_count() == 1 \
		and vanish.selected_name() == "stays-1-100-20260402-000001.png" \
		and vanish.copy_path_enabled() \
		and not vanish.copy_path_button().disabled \
		and vanish.copy_path_button().is_visible_in_tree(), "missing.refresh_recovers")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(
		MISSING_FILE_DIR.path_join("stays-1-100-20260402-000001.png")
	))
	var emptied: int = vanish.refresh()
	vanish._sync_focus()
	_check(["empty", "focus"], emptied == 0 \
		and vanish.visible_count() == 0 \
		and not vanish.copy_path_enabled() \
		and vanish.copy_path_button().disabled \
		and vanish.copy_path_button().focus_mode == Control.FOCUS_NONE \
		and not vanish.copy_path_button().is_visible_in_tree() \
		and not bool(vanish.snapshot().get("sort_visible", true)) \
		and vanish.focus_area() == "root" \
		and not vanish.focus_copy_path() \
		and vanish.cycle_focus(1).is_empty() \
		and vanish._root.has_focus(), "empty.refresh_root_focus")
	vanish.dispose()
	_remove_dir(MISSING_FILE_DIR)


func _run_i18n_and_rtl() -> void:
	_remove_dir(I18N_DIR)
	_remove_dir(PSEUDO_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(I18N_DIR))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PSEUDO_DIR))
	_write_fixture(I18N_DIR, "de-1-100-20260403-000001.png", 1, "203004030000")
	_write_fixture(PSEUDO_DIR, "ps-1-100-20260403-000001.png", 1, "203004030000")
	var en = WorldI18n.new("en")
	var german = WorldI18n.new("de")
	var keys_ok := true
	for key in COPY_KEYS:
		var template_en: String = en.raw(key, "en")
		var template_de: String = german.raw(key, "de")
		if template_en.is_empty() or template_de.is_empty() \
				or template_en == template_de \
				or template_en.begins_with("!") or template_de.begins_with("!"):
			keys_ok = false
			continue
		if _placeholders(template_en) != _placeholders(template_de):
			keys_ok = false
		var params := {"name": "x.png"}
		var text_en: String = en.t(key, params)
		var text_de: String = german.t(key, params)
		if text_en.is_empty() or text_de.is_empty() or text_en == text_de \
				or text_en.contains("!") or text_de.contains("!"):
			keys_ok = false
		for template in [template_en, template_de]:
			var pseudo_len := maxi(
				template.length() + 2,
				int(ceil(float(template.length()) * 1.3))
			)
			var limit := A11Y_DESC_LIMIT \
				if key.ends_with("_a11y_desc") else A11Y_NAME_LIMIT
			if pseudo_len > limit:
				keys_ok = false
	_check(["i18n"], keys_ok, "i18n.keys_placeholders_bounds")

	var de_gallery = PhotoGallery.new()
	de_gallery.setup(self, german, I18N_DIR)
	await get_tree().process_frame
	var de_open: bool = de_gallery.open()
	var de_path: String = de_gallery.selected_path()
	var de_abs: String = ProjectSettings.globalize_path(de_path)
	_injected_calls = 0
	_injected_text = ""
	_injected_mode = "ok"
	de_gallery.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var de_copy: Dictionary = de_gallery.copy_selected_path()
	var de_label_ok: bool = de_open \
		and de_gallery.copy_path_button().text == german.t(
			"base.ui.photo.gallery.copy_path"
		) and de_gallery.copy_path_button().text != en.t(
			"base.ui.photo.gallery.copy_path"
		) and str(de_gallery.copy_path_button().accessibility_name) == german.t(
			"base.ui.photo.gallery.copy_path_a11y"
		) and str(de_gallery.copy_path_button().accessibility_description) \
			== german.t("base.ui.photo.gallery.copy_path_a11y_desc") \
		and str(de_gallery.copy_path_button().accessibility_name).length() \
			<= A11Y_NAME_LIMIT \
		and str(de_gallery.copy_path_button().accessibility_description).length() \
			<= A11Y_DESC_LIMIT \
		and bool(de_copy.get("ok", false)) \
		and str(de_copy.get("text", "")) == de_abs \
		and de_gallery.last_copied_text() == de_abs \
		and de_gallery.status_text() == german.t(
			"base.ui.photo.gallery.copied",
			{"name": de_gallery.selected_name()}
		) and de_gallery.live_region().text == de_gallery.status_text() \
		and de_gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and _injected_text == de_abs
	_check(["i18n", "copy", "path"], de_label_ok, "i18n.de_label_copy")
	de_gallery.set_clipboard_writer(Callable())
	de_gallery.close()
	var de_closed: Dictionary = de_gallery.copy_selected_path()
	_check(["i18n", "empty"], not bool(de_closed.get("ok", true)) \
		and str(de_closed.get("status", "")) == "closed" \
		and de_gallery.status_text() == german.t(
			"base.ui.photo.gallery.copy_closed"
		) and de_gallery.live_region().text == de_gallery.status_text() \
		and de_gallery.live_region().text.length() <= A11Y_NAME_LIMIT,
		"i18n.de_closed")
	de_gallery.dispose()

	var pseudo_i18n = WorldI18n.new("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in COPY_KEYS:
		if en_rows.has(key):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
		else:
			pseudo_table[key] = "missing"
	pseudo_i18n.set_override_table(pseudo_table)
	var pseudo_gallery = PhotoGallery.new()
	pseudo_gallery.setup(self, pseudo_i18n, PSEUDO_DIR)
	await get_tree().process_frame
	var pseudo_open: bool = pseudo_gallery.open()
	pseudo_gallery.refresh()
	var pseudo_btn: Button = pseudo_gallery.copy_path_button()
	var pseudo_copy: Dictionary = pseudo_gallery.copy_selected_path()
	var pseudo_path: String = ProjectSettings.globalize_path(
		pseudo_gallery.selected_path()
	)
	_check(["i18n", "copy"], pseudo_open \
		and pseudo_btn.text.contains("«") \
		and not pseudo_btn.text.contains("!base.ui.") \
		and str(pseudo_btn.accessibility_name).contains("«") \
		and str(pseudo_btn.accessibility_description).contains("«") \
		and str(pseudo_btn.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(pseudo_btn.accessibility_description).length() \
			<= A11Y_DESC_LIMIT \
		and pseudo_gallery.status_text().contains("«") \
		and not pseudo_gallery.status_text().contains("!base.ui.") \
		and pseudo_gallery.status_text().length() <= A11Y_NAME_LIMIT \
		and pseudo_gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and str(pseudo_gallery.status_label().accessibility_name).length() \
			<= A11Y_NAME_LIMIT \
		and str(pseudo_copy.get("text", "")) == pseudo_path \
		and pseudo_gallery.last_copied_text() == pseudo_path \
		and not pseudo_path.contains("«"), "i18n.pseudo_bounds")
	pseudo_gallery.dispose()
	pseudo_i18n.set_override_table({})
	_remove_dir(I18N_DIR)
	_remove_dir(PSEUDO_DIR)


func _run_world() -> void:
	_remove_dir(SHOT_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOT_DIR))
	_write_fixture(SHOT_DIR, "shot-1-100-20260404-000001.png", 1, "203004040000")
	_write_fixture(SHOT_DIR, "shot-1-100-20260404-000002.png", 2, "203004040000")
	_write_fixture(SHOT_DIR, "shot-1-100-20260404-000003.png", 3, "203004040000")
	var files_before := _snapshot_dir(SHOT_DIR)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var before_checks: Dictionary = _world_checksums(world.core)
	var save_before: PackedByteArray = _read_bytes(world.save_path)
	var entered: bool = world._enter_photo_mode()
	var gallery = world.photo_gallery
	var pad_ok := true
	var focus_ok := true
	var readonly_ok := true
	var copy_ok := true

	pad_ok = _check(["pad"], entered and world.photo_mode.is_active() \
		and gallery != null and not gallery.is_open(), "world.photo_ready") and pad_ok
	if gallery == null:
		world.queue_free()
		await get_tree().process_frame
		_remove_dir(SHOT_DIR)
		return
	# Gallery closed: Ctrl+C is not claimed by the gallery copy action.
	var closed_req: int = gallery.copy_requests()
	var closed_event: bool = world._handle_photo_gallery_event(_key(KEY_C, true))
	world._input(_key(KEY_C, true))
	pad_ok = _check(["pad", "copy"], not closed_event \
		and gallery.copy_requests() == closed_req \
		and not gallery.is_open() \
		and not world.dashboard_visible, "world.ctrl_c_closed_unclaimed") and pad_ok

	# Open through the world path; Ctrl+C is consumed and copies exact path.
	pad_ok = _check(["pad", "focus"], world._open_photo_gallery() \
		and gallery.is_open() and gallery.copy_path_enabled() \
		and gallery.focused_index() == 0 \
		and gallery.focused_button().has_focus(), "world.open_gallery") and pad_ok
	var selected_path: String = gallery.selected_path()
	var expected_abs: String = ProjectSettings.globalize_path(selected_path)
	var cache_after_open: Dictionary = gallery.cache_snapshot()
	var req: int = gallery.copy_requests()
	var ann: int = gallery.announce_count()
	world._input(_key(KEY_C, true))
	copy_ok = _check(["copy", "path", "pad"], gallery.copy_requests() == req + 1 \
		and gallery.last_copied_text() == expected_abs \
		and str(gallery.last_copy_result().get("text", "")) == expected_abs \
		and str(gallery.last_copy_result().get("status", "")) == "unavailable" \
		and str(gallery.last_copy_result().get("reason", "")) == "headless" \
		and gallery.selected_path() == selected_path \
		and not gallery.preview_visible() \
		and gallery.is_open() and world.photo_mode.is_active() \
		and gallery.status_text() == world.i18n.t(
			"base.ui.photo.gallery.copy_clipboard_unavailable",
			{"name": gallery.selected_name()}
		) and gallery.live_region().text == gallery.status_text() \
		and gallery.live_region().text.length() <= A11Y_NAME_LIMIT \
		and gallery.announce_count() == ann + 1 \
		and not world.dashboard_visible, "world.ctrl_c_copy") and copy_ok
	var shift_req: int = gallery.copy_requests()
	var shift_claimed: bool = world._handle_photo_gallery_event(
		_key(KEY_C, true, true)
	)
	copy_ok = _check(["copy"], not shift_claimed \
		and gallery.copy_requests() == shift_req, "world.ctrl_shift_c_unclaimed") \
		and copy_ok
	readonly_ok = _check(["readonly"], \
		_same_cache(cache_after_open, gallery.cache_snapshot()),
		"world.copy_cache_static") and readonly_ok

	# Keyboard Enter/Space/A activation on the focused Copy path control.
	for keycode in [KEY_ENTER, KEY_SPACE, KEY_A]:
		gallery.focus_copy_path()
		var before_req: int = gallery.copy_requests()
		var handled: bool = world._handle_photo_gallery_event(_key(keycode))
		copy_ok = _check(["copy", "focus", "pad"], handled \
			and gallery.copy_requests() == before_req + 1 \
			and gallery.last_copied_text() == expected_abs \
			and not gallery.preview_visible() \
			and gallery.copy_path_focused() \
			and gallery.copy_path_button().has_focus(),
			"world.key%02d_copy" % keycode) and copy_ok

	# Ring and Up/Down/Left/Right/Tab coherence through world keys/pads.
	gallery.focus_grid()
	_check(["focus", "pad"], world._handle_photo_gallery_event(_key(KEY_TAB)) \
		and gallery.sort_focused() \
		and world._handle_photo_gallery_event(_key(KEY_TAB)) \
		and gallery.copy_path_focused() \
		and gallery.copy_path_button().has_focus(), "world.tab_copy_path")
	_check(["focus", "pad"], world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.copy_metadata_focused() \
		and world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.export_tsv_focused() \
		and world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.delete_all_focused() \
		and world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.sort_focused() \
		and world._handle_photo_gallery_event(_key(KEY_DOWN)) \
		and gallery.focused_button().has_focus(), "world.up_chain_wrap")
	gallery.focus_copy_path()
	_check(["focus", "pad"], world._handle_photo_gallery_event(_key(KEY_RIGHT)) \
		and gallery.copy_metadata_focused() \
		and world._handle_photo_gallery_event(_key(KEY_LEFT)) \
		and gallery.copy_path_focused() \
		and world._handle_photo_gallery_event(_key(KEY_LEFT)) \
		and gallery.sort_focused(), "world.action_left_right")
	gallery.focus_grid()
	_check(["pad", "focus"], world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_UP)) \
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
		and gallery.focused_button().has_focus(), "pad.up_down_ring")
	gallery.focus_copy_path()
	req = gallery.copy_requests()
	var pad_copied: bool = world._handle_photo_gallery_event(_pad(JOY_BUTTON_A))
	pad_ok = _check(["pad", "copy"], pad_copied \
		and gallery.copy_requests() == req + 1 \
		and gallery.last_copied_text() == expected_abs \
		and not gallery.preview_visible() \
		and gallery.copy_path_focused(), "pad.a_copy") and pad_ok
	gallery.focus_copy_path()
	_check(["pad", "focus"], world._handle_photo_gallery_event(
		_pad(JOY_BUTTON_DPAD_RIGHT)
	) and gallery.copy_metadata_focused() \
		and world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_LEFT)) \
		and gallery.copy_path_focused(), "pad.left_right_ring")

	# Preview: Ctrl+C copies the synced active preview photo and Enter/Esc
	# still navigate/close the slideshow. Pad B closes the gallery directly.
	gallery.focus_grid()
	_check(["preview", "focus"], world._handle_photo_gallery_event(_key(KEY_ENTER)) \
		and gallery.preview_visible() \
		and gallery.preview_index() == gallery.focused_index() \
		and gallery.preview_close_button().has_focus(), "world.preview_open")
	var preview_path: String = gallery.selected_path()
	var preview_abs: String = ProjectSettings.globalize_path(preview_path)
	req = gallery.copy_requests()
	world._input(_key(KEY_C, true))
	_check(["preview", "copy"], gallery.preview_visible() \
		and gallery.last_copied_text() == preview_abs \
		and gallery.copy_requests() == req + 1 \
		and gallery.selected_path() == preview_path \
		and gallery.preview_name() == preview_path.get_file(), "world.preview_copy")
	world._input(_key(KEY_RIGHT))
	var stepped_path: String = gallery.selected_path()
	var stepped_abs: String = ProjectSettings.globalize_path(stepped_path)
	_check(["preview", "focus"], stepped_path != preview_path \
		and gallery.preview_visible() \
		and gallery.preview_name() == stepped_path.get_file() \
		and gallery.focused_index() == gallery.preview_index(),
		"world.preview_step_sync")
	world._input(_key(KEY_C, true))
	_check(["preview", "copy"], gallery.last_copied_text() == stepped_abs \
		and gallery.copy_requests() == req + 2 \
		and gallery.preview_visible(), "world.preview_step_copy")
	world._input(_key(KEY_ESCAPE))
	_check(["preview", "focus"], gallery.is_open() \
		and not gallery.preview_visible() \
		and gallery.focused_button().has_focus(), "world.esc_closes_preview")
	gallery.focus_copy_path()
	_check(["pad", "focus"], world._handle_photo_gallery_event(
		_pad(JOY_BUTTON_B)
	) and not gallery.is_open() and world.photo_mode.is_active(),
		"pad.b_closes_gallery")
	# Closed again: Ctrl+C still unclaimed after gallery close.
	var after_req: int = gallery.copy_requests()
	world._input(_key(KEY_C, true))
	pad_ok = _check(["pad", "copy"], gallery.copy_requests() == after_req \
		and not gallery.is_open(), "world.ctrl_c_closed_again") and pad_ok

	pad_ok = _check(["pad"], world._exit_photo_mode() \
		and not world.photo_mode.is_active(), "world.exit_photo") and pad_ok
	readonly_ok = _check(["readonly"], \
		_world_checksums(world.core) == before_checks \
		and _read_bytes(world.save_path) == save_before \
		and _snapshot_dir(SHOT_DIR) == files_before \
		and not FileAccess.file_exists(ProjectSettings.globalize_path(OUTSIDE_FILE)),
		"world.readonly_unchanged") and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	_remove_dir(SHOT_DIR)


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


func _same_cache(left: Dictionary, right: Dictionary) -> bool:
	return var_to_str(left) == var_to_str(right)


func _same_dict(left: Dictionary, right: Dictionary) -> bool:
	return var_to_str(left) == var_to_str(right)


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


func _write_fixture(directory: String, name: String, shade: int, mtime: String) -> String:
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
	var touch := "/usr/bin/touch" if FileAccess.file_exists("/usr/bin/touch") else "touch"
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
