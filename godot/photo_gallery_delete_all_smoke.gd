extends Node

## Headless contract for the photo-gallery confirmed Delete all action.
##
## Prints:
##   PHOTO_GALLERY_DELETE_ALL status=ok checks=<n> button=1 confirm=1 cancel=1 pad=1 empty=1 full=1 partial=1 missing=1 safety=1 cache=1 focus=1 i18n=1

const PhotoGallery = preload("res://photo_gallery.gd")
const WorldI18n = preload("res://world_i18n.gd")
const WorldScene = preload("res://world_placement.tscn")

const MAIN_DIR := "user://photo_gallery_delete_all_main"
const PARTIAL_DIR := "user://photo_gallery_delete_all_partial"
const READONLY_DIR := "user://photo_gallery_delete_all_readonly"
const MISSING_FILE_DIR := "user://photo_gallery_delete_all_missing_file"
const EMPTY_DIR := "user://photo_gallery_delete_all_empty"
const MISSING_DIR := "user://photo_gallery_delete_all_missing"
const I18N_DIR := "user://photo_gallery_delete_all_i18n"
const OUTSIDE_FILE := "user://photo_gallery_delete_all_outside.png"
const SHOT_DIR := "user://screenshots"
const DELETE_ALL_KEYS := [
	"base.ui.photo.gallery.delete_all",
	"base.ui.photo.gallery.delete_all_a11y",
	"base.ui.photo.gallery.delete_all_a11y_desc",
	"base.ui.photo.gallery.delete_all_confirm_title",
	"base.ui.photo.gallery.delete_all_confirm",
	"base.ui.photo.gallery.delete_all_confirm_action",
	"base.ui.photo.gallery.delete_all_success",
	"base.ui.photo.gallery.delete_all_partial",
	"base.ui.photo.gallery.delete_all_empty",
	"base.ui.photo.gallery.delete_all_unavailable",
	"base.ui.photo.gallery.delete_all_live",
	"base.ui.photo.gallery.confirm_title",
]

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"button": true, "confirm": true, "cancel": true, "pad": true,
	"empty": true, "full": true, "partial": true, "missing": true,
	"safety": true, "cache": true, "focus": true, "i18n": true,
}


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
		printerr("PHOTO_GALLERY_DELETE_ALL_FAIL " + ", ".join(_failures))
		print("PHOTO_GALLERY_DELETE_ALL status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		get_tree().quit(1)
		return
	var values: Array = [_checks]
	for key in [
		"button", "confirm", "cancel", "pad", "empty", "full", "partial",
		"missing", "safety", "cache", "focus", "i18n",
	]:
		values.append(int(_groups[key]))
	print(
		"PHOTO_GALLERY_DELETE_ALL status=ok checks=%d button=%d confirm=%d cancel=%d pad=%d empty=%d full=%d partial=%d missing=%d safety=%d cache=%d focus=%d i18n=%d"
		% values
	)
	get_tree().quit(0)


func _run() -> void:
	await _run_main_cancel_full()
	await _run_world_keys_and_pad()
	await _run_empty_and_unavailable()
	await _run_partial_failure()
	await _run_readonly_failure()
	await _run_missing_ignore()
	await _run_i18n()


func _run_main_cancel_full() -> void:
	for directory in [MAIN_DIR, OUTSIDE_FILE]:
		_remove_dir(directory)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(MAIN_DIR))
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(MAIN_DIR.path_join("nested"))
	)
	_write_fixture(MAIN_DIR, "photo-1-100-20260201-000001.png", 1, "203002010000")
	_write_fixture(MAIN_DIR, "photo-1-100-20260201-000002.png", 2, "203002010000")
	_write_fixture(MAIN_DIR, "photo-1-100-20260201-000003.png", 3, "203002010000")
	_write_fixture(MAIN_DIR, "photo-1-100-20260201-000004.png", 4, "203002010000")
	_write_fixture(MAIN_DIR.path_join("nested"), "inner.png", 5, "203002010000")
	_write_text(MAIN_DIR.path_join("corrupt.png"), "not a png")
	_write_fixture("user://", "photo_gallery_delete_all_outside.png", 6, "203002010000")
	var en = WorldI18n.new("en")
	var gallery = PhotoGallery.new()
	gallery.setup(self, en, MAIN_DIR)
	await get_tree().process_frame
	var opened: bool = gallery.open()
	_check("button", opened and gallery.visible_count() == 4 \
		and gallery.corrupt_count() == 1 \
		and gallery.delete_all_enabled(), "button.open")

	var delete_all: Button = gallery.delete_all_button()
	_check("button", delete_all != null \
		and delete_all.focus_mode == Control.FOCUS_ALL \
		and not delete_all.disabled \
		and delete_all.visible and delete_all.text == en.t(
			"base.ui.photo.gallery.delete_all"
		), "button.focusable_label")
	_check(["button", "i18n"], delete_all.tooltip_text == delete_all.text \
		and str(delete_all.accessibility_name) == en.t(
			"base.ui.photo.gallery.delete_all_a11y"
		) and str(delete_all.accessibility_description) == en.t(
			"base.ui.photo.gallery.delete_all_a11y_desc"
		) and delete_all.accessibility_name.length() <= 120 \
		and delete_all.accessibility_description.length() <= 120, "button.a11y")
	_check(["button", "focus"], gallery.focus_ring_style_ok() \
		and delete_all.has_theme_stylebox_override("focus"), "button.focus_ring")
	_check(["button", "focus"], gallery.cycle_focus(1) == "sort" \
		and gallery.sort_focused() \
		and gallery.cycle_focus(1) == "copy_path" \
		and gallery.copy_path_focused() \
		and gallery.cycle_focus(1) == "copy_metadata" \
		and gallery.copy_metadata_focused() \
		and gallery.cycle_focus(1) == "export_tsv" \
		and gallery.export_tsv_focused() \
		and gallery.cycle_focus(1) == "delete_all" \
		and gallery.delete_all_focused() \
		and delete_all.has_focus() \
		and gallery.focus_area() == "delete_all", "button.ring_forward")
	_check(["button", "focus"], gallery.cycle_focus(1) == "grid" \
		and gallery.focused_button().has_focus() \
		and gallery.cycle_focus(-1) == "delete_all" \
		and gallery.delete_all_focused() \
		and delete_all.has_focus(), "button.ring_backward")

	var files_before := _snapshot_dir(MAIN_DIR)
	var outside_before := _snapshot_dir("user://", "photo_gallery_delete_all_outside.png")
	var cache_before_ask: Dictionary = gallery.cache_snapshot()
	var ann: int = gallery.announce_count()
	var asked: bool = gallery.activate()
	_check(["confirm", "button"], asked and gallery.confirm_visible() \
		and gallery.confirm_action() == "delete_all" \
		and gallery.confirm_focus() == "cancel" \
		and gallery.cancel_button().has_focus() \
		and gallery.confirm_title_text() == en.t(
			"base.ui.photo.gallery.delete_all_confirm_title"
		) and gallery.confirm_text() == en.t(
			"base.ui.photo.gallery.delete_all_confirm", {"count": 4}
		) and gallery.delete_button().text == en.t(
			"base.ui.photo.gallery.delete_all_confirm_action"
		) and gallery.announce_count() == ann + 1 \
		and gallery.live_region().text == en.t(
			"base.ui.photo.gallery.delete_all_confirm", {"count": 4}
		), "confirm.open_cancel_default")
	_check(["confirm", "focus"], gallery.focus_confirm(1) == "delete" \
		and gallery.delete_button().has_focus(), "confirm.toggle_delete")
	_check(["confirm", "focus"], gallery.focus_confirm(1) == "cancel" \
		and gallery.cancel_button().has_focus(), "confirm.toggle_cancel")
	var cancelled_back: bool = gallery.back() == "confirm"
	_check(["cancel", "focus"], cancelled_back \
		and not gallery.confirm_visible() \
		and gallery.delete_all_focused() \
		and gallery.delete_all_button().has_focus() \
		and gallery.delete_button().text == en.t("base.ui.photo.gallery.delete")
		, "cancel.back_focus_restore")
	_check(["cancel", "focus"], gallery.live_region().text == en.t(
		"base.ui.photo.gallery.cancelled"
	) and gallery.delete_all_enabled(), "cancel.announce")
	_check(["cancel", "safety"], _snapshot_dir(MAIN_DIR) == files_before \
		and _snapshot_dir("user://", "photo_gallery_delete_all_outside.png") \
			== outside_before \
		and _same_cache(cache_before_ask, gallery.cache_snapshot()),
		"cancel.readonly_no_changes")

	# Cancel again via direct method and confirm no writes.
	gallery.request_delete_all()
	_check(["cancel", "focus"], gallery.cancel_delete() \
		and not gallery.confirm_visible() \
		and gallery.delete_all_button().has_focus() \
		and _snapshot_dir(MAIN_DIR) == files_before, "cancel.direct_restore")

	# Full delete: prepare nested/outside safety files and verify corrupt stays.
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(MAIN_DIR.path_join("nested"))
	)
	_write_fixture(MAIN_DIR.path_join("nested"), "inner.png", 5, "203002010000")
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(MAIN_DIR.path_join("nested"))
	)
	var nested_before := _snapshot_dir(MAIN_DIR.path_join("nested"))
	var cache_before := gallery.cache_snapshot()
	gallery.request_delete_all()
	gallery.focus_confirm(1)
	ann = gallery.announce_count()
	var removed_all: bool = gallery.activate()
	var cache_after := gallery.cache_snapshot()
	var result: Dictionary = gallery.last_delete_result()
	_check(["full", "confirm"], removed_all \
		and not gallery.confirm_visible() \
		and gallery.visible_count() == 0 \
		and gallery.corrupt_count() == 1 \
		and bool(gallery.snapshot().get("empty_visible", false)) \
		and not bool(gallery.snapshot().get("sort_visible", true)) \
		and gallery.focused_index() == -1 \
		and gallery.selected_name().is_empty() \
		and gallery.focus_area() == "root"
		, "full.empty_state")
	_check(["full", "button"], not gallery.delete_all_enabled() \
		and gallery.delete_all_button().disabled \
		and gallery.delete_all_button().focus_mode == Control.FOCUS_NONE \
		and not gallery.delete_all_focused(), "full.button_disabled")
	_check(["full", "i18n"], gallery.status_text() == en.t(
		"base.ui.photo.gallery.delete_all_success",
		{"removed": 4, "total": 4}
	) and gallery.status_label().visible \
		and gallery.status_label().text == gallery.status_text() \
		and gallery.live_region().text == en.t(
			"base.ui.photo.gallery.delete_all_live",
			{"removed": 4, "failed": 0, "total": 4}
		) and gallery.announce_count() == ann + 1, "full.status_live")
	_check("full", int(result.get("removed", -1)) == 4 \
		and int(result.get("failed", -1)) == 0 \
		and int(result.get("total", -1)) == 4 \
		and str(result.get("status", "")) == "success" \
		and result.get("failed_paths", [1]).is_empty(), "full.result_counts")
	_check(["cache", "full"], _delta(cache_before, cache_after, "invalidations") == 4 \
		and int(cache_after["entries"]) == 0 \
		and int(cache_after["bytes"]) == 0 \
		and _delta(cache_before, cache_after, "decodes") == 0 \
		and not _snapshot_has_path(cache_after, MAIN_DIR.path_join(
			"photo-1-100-20260201-000004.png"
		)) and not gallery.preview_visible() \
		and gallery.preview_texture() == null, "full.cache_preview_cleared")
	_check("full", not FileAccess.file_exists(ProjectSettings.globalize_path(
		MAIN_DIR.path_join("photo-1-100-20260201-000004.png")
	)) and not FileAccess.file_exists(ProjectSettings.globalize_path(
		MAIN_DIR.path_join("photo-1-100-20260201-000003.png")
	)) and not FileAccess.file_exists(ProjectSettings.globalize_path(
		MAIN_DIR.path_join("photo-1-100-20260201-000002.png")
	)) and not FileAccess.file_exists(ProjectSettings.globalize_path(
		MAIN_DIR.path_join("photo-1-100-20260201-000001.png")
	)), "full.files_deleted")
	_check("safety", FileAccess.file_exists(ProjectSettings.globalize_path(
		MAIN_DIR.path_join("corrupt.png")
	)) and _snapshot_dir(MAIN_DIR.path_join("nested")) == nested_before \
		and _snapshot_dir("user://", "photo_gallery_delete_all_outside.png") \
			== outside_before, "full.safety_untouched")
	var empty_again: bool = gallery.request_delete_all()
	_check(["empty", "full"], not empty_again \
		and not gallery.confirm_visible() \
		and gallery.status_text() == en.t(
			"base.ui.photo.gallery.delete_all_empty"
		) and gallery.live_region().text == en.t(
			"base.ui.photo.gallery.delete_all_empty"
		) and str(gallery.last_delete_result().get("status", "")) == "empty",
		"full.empty_refusal")
	gallery.dispose()
	_remove_dir(MAIN_DIR)
	_remove_dir(OUTSIDE_FILE)


func _run_world_keys_and_pad() -> void:
	_remove_dir(SHOT_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOT_DIR))
	_write_fixture(SHOT_DIR, "shot-1-100-20260301-000001.png", 1, "203003010000")
	_write_fixture(SHOT_DIR, "shot-1-100-20260301-000002.png", 2, "203003010000")
	_write_fixture(SHOT_DIR, "shot-1-100-20260301-000003.png", 3, "203003010000")
	var files_before := _snapshot_dir(SHOT_DIR)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var gallery = world.photo_gallery
	_check("pad", gallery != null, "world.gallery_present")
	if gallery == null:
		world.queue_free()
		return
	gallery.open()
	_check(["button", "focus"], world._handle_photo_gallery_event(_key(KEY_TAB)) \
		and gallery.sort_focused() \
		and world._handle_photo_gallery_event(_key(KEY_TAB)) \
		and gallery.copy_path_focused() \
		and world._handle_photo_gallery_event(_key(KEY_TAB)) \
		and gallery.copy_metadata_focused() \
		and world._handle_photo_gallery_event(_key(KEY_TAB)) \
		and gallery.export_tsv_focused() \
		and world._handle_photo_gallery_event(_key(KEY_TAB)) \
		and gallery.delete_all_focused() \
		and gallery.delete_all_button().has_focus(), "world.tab_delete_all")
	_check(["confirm", "focus"], world._handle_photo_gallery_event(_key(KEY_ENTER)) \
		and gallery.confirm_visible() \
		and gallery.confirm_action() == "delete_all" \
		and gallery.cancel_button().has_focus(), "world.enter_confirm")
	_check(["confirm", "focus"], world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_RIGHT)) \
		and gallery.confirm_focus() == "delete" \
		and gallery.delete_button().has_focus(), "world.confirm_right")
	_check(["confirm", "focus"], world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_LEFT)) \
		and gallery.confirm_focus() == "cancel" \
		and gallery.cancel_button().has_focus(), "world.confirm_left")
	_check(["cancel", "focus"], world._handle_photo_gallery_event(_key(KEY_ESCAPE)) \
		and not gallery.confirm_visible() \
		and gallery.delete_all_focused() \
		and gallery.delete_all_button().has_focus() \
		and _snapshot_dir(SHOT_DIR) == files_before, "world.esc_cancel_restore")
	_check(["pad", "focus"], world._handle_photo_gallery_event(_pad(JOY_BUTTON_A)) \
		and gallery.confirm_visible() \
		and gallery.cancel_button().has_focus(), "world.pad_a_confirm")
	_check(["pad", "cancel", "focus"], world._handle_photo_gallery_event(_pad(JOY_BUTTON_B)) \
		and not gallery.confirm_visible() \
		and gallery.delete_all_focused() \
		and gallery.delete_all_button().has_focus() \
		and _snapshot_dir(SHOT_DIR) == files_before, "world.pad_b_cancel_restore")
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
		and gallery.delete_all_button().has_focus(), "world.pad_up_ring")
	_check(["pad", "focus"], world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_DOWN)) \
		and not gallery.delete_all_focused() \
		and gallery.focused_button().has_focus(), "world.pad_down_grid")
	gallery.close()
	world.queue_free()
	await get_tree().process_frame
	_remove_dir(SHOT_DIR)


func _run_empty_and_unavailable() -> void:
	_remove_dir(EMPTY_DIR)
	_remove_dir(MISSING_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(EMPTY_DIR))
	_write_text(EMPTY_DIR.path_join("corrupt.png"), "still not a png")
	var en = WorldI18n.new("en")
	var empty_gallery = PhotoGallery.new()
	empty_gallery.setup(self, en, EMPTY_DIR)
	await get_tree().process_frame
	_check("empty", empty_gallery.open() \
		and empty_gallery.visible_count() == 0 \
		and empty_gallery.corrupt_count() == 1 \
		and not empty_gallery.delete_all_enabled() \
		and empty_gallery.delete_all_button().disabled \
		and empty_gallery.delete_all_button().focus_mode == Control.FOCUS_NONE \
		and not empty_gallery.focus_delete_all(), "empty.button_disabled")
	var ann: int = empty_gallery.announce_count()
	var refused: bool = empty_gallery.request_delete_all()
	_check(["empty", "confirm", "focus"], not refused \
		and not empty_gallery.confirm_visible() \
		and empty_gallery.focus_area() == "root" \
		and empty_gallery.status_text() == en.t(
			"base.ui.photo.gallery.delete_all_empty"
		) and empty_gallery.status_label().visible \
		and empty_gallery.live_region().text == en.t(
			"base.ui.photo.gallery.delete_all_empty"
		) and empty_gallery.announce_count() == ann + 1 \
		and str(empty_gallery.last_delete_result().get("status", "")) == "empty" \
		and int(empty_gallery.last_delete_result().get("total", -1)) == 0,
		"empty.refusal_status")
	_check(["empty", "safety"], FileAccess.file_exists(ProjectSettings.globalize_path(
		EMPTY_DIR.path_join("corrupt.png")
	)), "empty.corrupt_untouched")
	empty_gallery.dispose()
	_remove_dir(EMPTY_DIR)

	var missing_gallery = PhotoGallery.new()
	missing_gallery.setup(self, en, MISSING_DIR)
	await get_tree().process_frame
	_check("empty", missing_gallery.open() \
		and missing_gallery.visible_count() == 0 \
		and not missing_gallery.delete_all_enabled() \
		and not missing_gallery.request_delete_all() \
		and not missing_gallery.confirm_visible() \
		and missing_gallery.status_text() == en.t(
			"base.ui.photo.gallery.delete_all_unavailable"
		) and missing_gallery.live_region().text == en.t(
			"base.ui.photo.gallery.delete_all_unavailable"
		) and str(missing_gallery.last_delete_result().get(
			"status", ""
		)) == "unavailable", "missing.unavailable_refusal")
	# A closed gallery also refuses unavailable with no confirmation.
	missing_gallery.close()
	var closed_refused: bool = missing_gallery.request_delete_all()
	_check(["empty", "focus"], not closed_refused \
		and not missing_gallery.confirm_visible() \
		and missing_gallery.status_text() == en.t(
			"base.ui.photo.gallery.delete_all_unavailable"
		), "missing.closed_refusal")
	missing_gallery.dispose()
	_remove_dir(MISSING_DIR)


func _run_partial_failure() -> void:
	_remove_dir(PARTIAL_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PARTIAL_DIR))
	_write_fixture(PARTIAL_DIR, "part-1-100-20260202-000001.png", 1, "203002020000")
	_write_fixture(PARTIAL_DIR, "part-1-100-20260202-000002.png", 2, "203002020000")
	_write_fixture(PARTIAL_DIR, "part-1-100-20260202-000003.png", 3, "203002020000")
	_write_fixture(PARTIAL_DIR, "part-1-100-20260202-000004.png", 4, "203002020000")
	_write_text(PARTIAL_DIR.path_join("corrupt.png"), "not a png")
	var en = WorldI18n.new("en")
	var gallery = PhotoGallery.new()
	gallery.setup(self, en, PARTIAL_DIR)
	await get_tree().process_frame
	var opened: bool = gallery.open()
	var failed_name := "part-1-100-20260202-000002.png"
	var failed_path := PARTIAL_DIR.path_join(failed_name)
	var failed_abs := ProjectSettings.globalize_path(failed_path)
	# Sabotage one listed entry into a non-empty directory so removal fails
	# deterministically while the other three entries delete normally.
	DirAccess.remove_absolute(failed_abs)
	DirAccess.make_dir_recursive_absolute(failed_abs.path_join("child"))
	_write_text(failed_abs.path_join("child").path_join("keep.png"), "keep")
	var child_before := _snapshot_dir(failed_path.path_join("child"))
	_check("partial", opened and gallery.visible_count() == 4 \
		and gallery.corrupt_count() == 1, "partial.fixture")
	var cache_before: Dictionary = gallery.cache_snapshot()
	gallery.request_delete_all()
	_check(["partial", "confirm"], gallery.confirm_visible() \
		and gallery.confirm_focus() == "cancel" \
		and gallery.confirm_text() == en.t(
			"base.ui.photo.gallery.delete_all_confirm", {"count": 4}
		), "partial.confirm_count")
	gallery.focus_confirm(1)
	var ann: int = gallery.announce_count()
	var partial_result: bool = gallery.activate()
	var cache_after: Dictionary = gallery.cache_snapshot()
	var result: Dictionary = gallery.last_delete_result()
	_check(["partial", "full"], not partial_result \
		and not gallery.confirm_visible() \
		and int(result.get("removed", -1)) == 3 \
		and int(result.get("failed", -1)) == 1 \
		and int(result.get("total", -1)) == 4 \
		and str(result.get("status", "")) == "partial" \
		and result.get("failed_paths", []) == [failed_path], "partial.counts")
	_check(["partial", "i18n"], gallery.status_text() == en.t(
		"base.ui.photo.gallery.delete_all_partial",
		{"removed": 3, "failed": 1, "total": 4}
	) and gallery.live_region().text == en.t(
		"base.ui.photo.gallery.delete_all_live",
		{"removed": 3, "failed": 1, "total": 4}
	) and gallery.announce_count() == ann + 1 \
		and gallery.status_label().visible, "partial.status_live")
	_check(["partial", "safety"], DirAccess.dir_exists_absolute(failed_abs) \
		and _snapshot_dir(failed_path.path_join("child")) == child_before \
		and FileAccess.file_exists(ProjectSettings.globalize_path(
			PARTIAL_DIR.path_join("corrupt.png")
		)), "partial.failed_preserved")
	_check(["partial", "safety"], not FileAccess.file_exists(
		ProjectSettings.globalize_path(PARTIAL_DIR.path_join(
			"part-1-100-20260202-000004.png"
		))
	) and not FileAccess.file_exists(ProjectSettings.globalize_path(
		PARTIAL_DIR.path_join("part-1-100-20260202-000003.png")
	)) and not FileAccess.file_exists(ProjectSettings.globalize_path(
		PARTIAL_DIR.path_join("part-1-100-20260202-000001.png")
	)), "partial.others_deleted")
	_check(["partial", "cache"], _delta(cache_before, cache_after, "invalidations") == 4 \
		and int(cache_after["entries"]) == 0 \
		and int(cache_after["bytes"]) == 0 \
		and not _snapshot_has_path(cache_after, PARTIAL_DIR.path_join(
			"part-1-100-20260202-000004.png"
		)) and not _snapshot_has_path(cache_after, failed_path),
		"partial.cache_recomputed")
	# Refresh recomputed the list; the directory row is no longer a listed photo.
	_check(["partial", "full"], gallery.visible_count() == 0 \
		and bool(gallery.snapshot().get("empty_visible", false)) \
		and not gallery.delete_all_enabled(), "partial.refresh_empty")
	gallery.dispose()
	DirAccess.remove_absolute(failed_abs.path_join("child").path_join("keep.png"))
	DirAccess.remove_absolute(failed_abs.path_join("child"))
	DirAccess.remove_absolute(failed_abs)
	_remove_dir(PARTIAL_DIR)


func _run_readonly_failure() -> void:
	_remove_dir(READONLY_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(READONLY_DIR))
	_write_fixture(READONLY_DIR, "ro-1-100-20260203-000001.png", 1, "203002030000")
	_write_fixture(READONLY_DIR, "ro-1-100-20260203-000002.png", 2, "203002030000")
	var files_before := _snapshot_dir(READONLY_DIR)
	var en = WorldI18n.new("en")
	var gallery = PhotoGallery.new()
	gallery.setup(self, en, READONLY_DIR)
	await get_tree().process_frame
	var opened: bool = gallery.open()
	gallery.focus_delete_all()
	_check(["focus", "button"], opened and gallery.delete_all_focused() \
		and gallery.delete_all_button().has_focus(), "readonly.focus_action")
	var cache_before: Dictionary = gallery.cache_snapshot()
	_check("partial", _chmod(READONLY_DIR, "555"), "readonly.chmod")
	gallery.request_delete_all()
	gallery.focus_confirm(1)
	var readonly_result: bool = gallery.activate()
	var cache_after: Dictionary = gallery.cache_snapshot()
	_chmod(READONLY_DIR, "755")
	var result: Dictionary = gallery.last_delete_result()
	_check(["partial", "focus"], not readonly_result \
		and int(result.get("removed", -1)) == 0 \
		and int(result.get("failed", -1)) == 2 \
		and int(result.get("total", -1)) == 2 \
		and result.get("failed_paths", []).size() == 2 \
		and gallery.visible_count() == 2 \
		and _snapshot_dir(READONLY_DIR) == files_before \
		and gallery.delete_all_enabled() \
		and gallery.delete_all_focused() \
		and gallery.delete_all_button().has_focus(), "readonly.failed_entries_kept_focus")
	_check(["partial", "cache"], _delta(cache_before, cache_after, "invalidations") == 0 \
		and _delta(cache_before, cache_after, "hits") == 2 \
		and _delta(cache_before, cache_after, "decodes") == 0 \
		and int(cache_after["entries"]) == 2, "readonly.cache_static")
	_check(["partial", "i18n"], gallery.status_text() == en.t(
		"base.ui.photo.gallery.delete_all_partial",
		{"removed": 0, "failed": 2, "total": 2}
	) and gallery.live_region().text == en.t(
		"base.ui.photo.gallery.delete_all_live",
		{"removed": 0, "failed": 2, "total": 2}
	), "readonly.status_live")
	gallery.dispose()
	_remove_dir(READONLY_DIR)


func _run_missing_ignore() -> void:
	_remove_dir(MISSING_FILE_DIR)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(MISSING_FILE_DIR)
	)
	_write_fixture(MISSING_FILE_DIR, "gone-1-100-20260204-000001.png", 1, "203002040000")
	_write_fixture(MISSING_FILE_DIR, "gone-1-100-20260204-000002.png", 2, "203002040000")
	_write_fixture(MISSING_FILE_DIR, "gone-1-100-20260204-000003.png", 3, "203002040000")
	var en = WorldI18n.new("en")
	var gallery = PhotoGallery.new()
	gallery.setup(self, en, MISSING_FILE_DIR)
	await get_tree().process_frame
	var opened: bool = gallery.open()
	# A listed file vanishes externally before confirmation.
	DirAccess.remove_absolute(ProjectSettings.globalize_path(
		MISSING_FILE_DIR.path_join("gone-1-100-20260204-000003.png")
	))
	var cache_before: Dictionary = gallery.cache_snapshot()
	gallery.request_delete_all()
	gallery.focus_confirm(1)
	var removed: bool = gallery.activate()
	var cache_after: Dictionary = gallery.cache_snapshot()
	var result: Dictionary = gallery.last_delete_result()
	_check(["missing", "full"], opened and removed \
		and int(result.get("removed", -1)) == 3 \
		and int(result.get("failed", -1)) == 0 \
		and int(result.get("total", -1)) == 3 \
		and gallery.visible_count() == 0 \
		and bool(gallery.snapshot().get("empty_visible", false)), "missing.ignored_results")
	_check(["missing", "cache"], _delta(cache_before, cache_after, "invalidations") == 3 \
		and int(cache_after["entries"]) == 0 \
		and int(cache_after["bytes"]) == 0, "missing.cache_cleared")
	gallery.dispose()
	_remove_dir(MISSING_FILE_DIR)


func _run_i18n() -> void:
	_remove_dir(I18N_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(I18N_DIR))
	_write_fixture(I18N_DIR, "de-1-100-20260205-000001.png", 1, "203002050000")
	var en = WorldI18n.new("en")
	var german = WorldI18n.new("de")
	var keys_ok := true
	for key in DELETE_ALL_KEYS:
		var template_en: String = en.raw(key, "en")
		var template_de: String = german.raw(key, "de")
		if template_en.is_empty() or template_de.is_empty() \
				or template_en == template_de:
			keys_ok = false
			continue
		if _placeholders(template_en) != _placeholders(template_de):
			keys_ok = false
		var params := {
			"count": 3, "removed": 2, "failed": 1, "total": 3,
			"name": "x.png",
		}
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
			if pseudo_len > 120:
				keys_ok = false
	_check("i18n", keys_ok, "i18n.keys_placeholders_bounds")

	var de_gallery = PhotoGallery.new()
	de_gallery.setup(self, german, I18N_DIR)
	await get_tree().process_frame
	var de_open: bool = de_gallery.open()
	var de_ask: bool = de_gallery.request_delete_all()
	_check(["i18n", "confirm"], de_open and de_ask \
		and de_gallery.delete_all_button().text == german.t(
			"base.ui.photo.gallery.delete_all"
		) and de_gallery.confirm_title_text() == german.t(
			"base.ui.photo.gallery.delete_all_confirm_title"
		) and de_gallery.confirm_text() == german.t(
			"base.ui.photo.gallery.delete_all_confirm", {"count": 1}
		) and de_gallery.delete_button().text == german.t(
			"base.ui.photo.gallery.delete_all_confirm_action"
		) and str(de_gallery.delete_all_button().accessibility_name) == german.t(
			"base.ui.photo.gallery.delete_all_a11y"
		) and str(de_gallery.delete_all_button().accessibility_description) \
			== german.t("base.ui.photo.gallery.delete_all_a11y_desc")
		and str(de_gallery.delete_all_button().accessibility_name).length() <= 120 \
		and str(de_gallery.delete_all_button().accessibility_description).length() \
			<= 120, "i18n.de_confirm")
	de_gallery.focus_confirm(1)
	var de_deleted: bool = de_gallery.activate()
	_check(["i18n", "full"], de_deleted \
		and de_gallery.status_text() == german.t(
			"base.ui.photo.gallery.delete_all_success",
			{"removed": 1, "total": 1}
		) and de_gallery.live_region().text == german.t(
			"base.ui.photo.gallery.delete_all_live",
			{"removed": 1, "failed": 0, "total": 1}
		) and de_gallery.live_region().text.length() <= 120, "i18n.de_status_live")
	_check("i18n", not de_gallery.request_delete_all() \
		and de_gallery.status_text() == german.t(
			"base.ui.photo.gallery.delete_all_empty"
		), "i18n.de_empty")
	de_gallery.dispose()
	_remove_dir(I18N_DIR)


func _key(keycode: int, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.pressed = true
	event.echo = false
	event.shift_pressed = shift
	return event


func _pad(button: int) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	return event


func _delta(before: Dictionary, after: Dictionary, key: String) -> int:
	return int(after.get(key, 0)) - int(before.get(key, 0))


func _same_cache(left: Dictionary, right: Dictionary) -> bool:
	return var_to_str(left) == var_to_str(right)


func _snapshot_has_path(snapshot: Dictionary, path: String) -> bool:
	var paths: Array = snapshot.get("paths", [])
	return paths.has(path)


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


func _chmod(directory: String, mode: String) -> bool:
	var chmod := "/bin/chmod" if FileAccess.file_exists("/bin/chmod") else "chmod"
	return OS.execute(chmod, [mode, ProjectSettings.globalize_path(directory)]) == 0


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


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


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
