extends SceneTree

## Headless contract for safe local profile rename (docs/102).
##
## Runs against an isolated XDG user directory prepared by
## `scripts/smoke_profile_rename.sh` and proves:
##
##   success   an inactive named profile moves atomically to the new id with
##             every file preserved byte-identically
##   cancel    Cancel-first confirmation, Cancel button, pad B and Esc leave
##             both profile folders and `profile.cfg` untouched
##   refuse    blank/invalid/overlong/default/active/existing/missing/
##             non-directory/symlink/locked targets refuse with localized
##             reasons and no mutation
##   preserve  default legacy files, saves, blueprints, slots, other profiles,
##             settings, and symlink targets stay byte-identical
##   list      discovery, list label, rename/delete targets, and open state
##             refresh immediately
##   focus     focus returns safely on success, cancel, and refusal; reduced
##             motion opens instantly
##   pad       D-pad/pad/keyboard submit/cancel/confirm control the flow
##   i18n      EN/DE labels and a11y copy differ, no raw keys, bounded pseudo
##             <=120 and a11y descriptions, polite live status
##   readonly  no save/settings/content file is created, copied, or rewritten
##
## Usage:
##   godot --headless --path godot -s res://profile_rename_smoke.gd -- \
##     --profile-rename-smoke

const Profile = preload("res://profile.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const ACTIVE_PROFILE := "rename_other"
const OLD_PROFILE := "rename_old"
const NEW_PROFILE := "rename_new"
const EXISTING_PROFILE := "rename_existing"
const PREF_OLD := "rename_pref_old"
const PREF_NEW := "rename_pref_new"
const MISSING_PROFILE := "rename_missing"
const FILE_ENTRY := "rename_file"
const LINK_ENTRY := "rename_link"
const OUTSIDE_DIR := "user://rename_outside"
const LONG_NAME := "abcdefghijklmnopqrstuvwxyz0123456"
const TEST_PROFILES := [
	ACTIVE_PROFILE, OLD_PROFILE, NEW_PROFILE, EXISTING_PROFILE,
	PREF_OLD, PREF_NEW, MISSING_PROFILE, FILE_ENTRY, LINK_ENTRY,
]
const NEW_KEYS := [
	"base.ui.menu.profile.rename_target",
	"base.ui.menu.profile.rename_target_button",
	"base.ui.menu.profile.rename",
	"base.ui.menu.profile.rename_name_label",
	"base.ui.menu.profile.rename_name_hint",
	"base.ui.menu.profile.rename_note.default",
	"base.ui.menu.profile.rename_note.active",
	"base.ui.menu.profile.rename_note.locked",
	"base.ui.menu.profile.rename_note.missing",
	"base.ui.menu.profile.rename_note.ready",
	"base.ui.menu.profile.rename_confirm_title",
	"base.ui.menu.profile.rename_confirm_body",
	"base.ui.menu.profile.rename_confirm_cancel",
	"base.ui.menu.profile.renamed",
	"base.ui.menu.profile.error.rename.invalid",
	"base.ui.menu.profile.error.rename.default",
	"base.ui.menu.profile.error.rename.active",
	"base.ui.menu.profile.error.rename.existing",
	"base.ui.menu.profile.error.rename.missing",
	"base.ui.menu.profile.error.rename.not_directory",
	"base.ui.menu.profile.error.rename.unsafe",
	"base.ui.menu.profile.error.rename.failed",
	"base.ui.menu.profile.a11y.rename_target",
	"base.ui.menu.profile.a11y.rename_target_cycle",
	"base.ui.menu.profile.a11y.rename_name",
	"base.ui.menu.profile.a11y.rename_name_hint",
	"base.ui.menu.profile.a11y.rename",
	"base.ui.menu.profile.a11y.rename_note",
	"base.ui.menu.profile.a11y.rename_confirm_body",
	"base.ui.menu.profile.a11y.rename_confirm",
	"base.ui.menu.profile.a11y.rename_cancel",
]

var _checks := 0
var _failures: PackedStringArray = []
var _marks := {
	"success": false, "cancel": false, "refuse": false, "preserve": false,
	"list": false, "focus": false, "pad": false, "i18n": false,
	"readonly": false,
}
var _menu


func _initialize() -> void:
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	_clean_test_state()
	_seed_fixtures()
	var ok := await _run_checks()
	var marker_ok := ok and _failures.is_empty()
	for key in _marks:
		if not bool(_marks[key]):
			marker_ok = false
	if not marker_ok:
		printerr("PROFILE_RENAME_FAIL " + ", ".join(_failures))
		print(
			"PROFILE_RENAME status=error checks=%d success=%d cancel=%d refuse=%d preserve=%d list=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, int(_marks["success"]), int(_marks["cancel"]),
				int(_marks["refuse"]), int(_marks["preserve"]),
				int(_marks["list"]), int(_marks["focus"]),
				int(_marks["pad"]), int(_marks["i18n"]),
				int(_marks["readonly"]),
			]
		)
	else:
		print(
			"PROFILE_RENAME status=ok checks=%d success=1 cancel=1 refuse=1 preserve=1 list=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
	_clean_test_state()
	quit(0 if marker_ok else 1)


func _run_checks() -> bool:
	var helper_ok := _run_helper_checks()
	if not helper_ok and _failures.size() > 0:
		return false

	# Active profile is rename_other, unlocked; preference points at it.
	var pref_active := Profile.save_preference(ACTIVE_PROFILE) == OK
	_check(pref_active, "setup_pref_active")
	var global_before := _snapshot_global()
	var active_pref_before := FileAccess.get_file_as_bytes(
		ProjectSettings.globalize_path(Profile.PREFERENCE_PATH)
	)

	_menu = load("res://main_menu.tscn").instantiate()
	root.add_child(_menu)
	current_scene = _menu
	await process_frame
	await process_frame
	await process_frame
	_check(
		Profile.active_profile() == ACTIVE_PROFILE
		and _menu._profile_active_id == ACTIVE_PROFILE
		and _menu._settings_path == "user://profiles/rename_other/settings.cfg",
		"menu_active_profile"
	)

	_menu._open_profile_picker()
	await process_frame

	var names := Profile.list_profiles(ACTIVE_PROFILE)
	var list_ok := true
	list_ok = _check(
		names == PackedStringArray(
			["default", EXISTING_PROFILE, OLD_PROFILE, ACTIVE_PROFILE]
		)
		and not names.has(LINK_ENTRY)
		and not names.has(FILE_ENTRY),
		"list_discovery_raw"
	) and list_ok
	list_ok = _check(
		_menu._profile_overlay.visible
		and _menu._profile_names == names
		and _menu._profile_list_label.text.contains(OLD_PROFILE)
		and _menu._profile_list_label.text.contains(ACTIVE_PROFILE)
		and _menu._profile_rename_target == ACTIVE_PROFILE
		and _menu._profile_rename.disabled
		and _menu._profile_rename.focus_mode == Control.FOCUS_NONE
		and _menu._profile_rename_note.text
			== _menu._i18n.t("base.ui.menu.profile.rename_note.active"),
		"list_open_active_blocked"
	) and list_ok

	# Target cycle wraps active -> default -> existing -> old -> active.
	var cycle_ok := true
	cycle_ok = _check(
		_menu._cycle_profile_rename_target()
		and _menu._profile_rename_target == Profile.DEFAULT_PROFILE
		and _menu._profile_rename_label.text == _menu._i18n.t(
			"base.ui.menu.profile.rename_target",
			{"name": Profile.DEFAULT_PROFILE}
		)
		and _menu._profile_rename_note.text
			== _menu._i18n.t("base.ui.menu.profile.rename_note.default")
		and _menu._profile_rename.disabled,
		"cycle_default"
	) and cycle_ok
	cycle_ok = _check(
		_menu._cycle_profile_rename_target()
		and _menu._profile_rename_target == EXISTING_PROFILE
		and not _menu._profile_rename.disabled
		and _menu._profile_rename.focus_mode == Control.FOCUS_ALL
		and _menu._profile_rename_note.text
			== _menu._i18n.t("base.ui.menu.profile.rename_note.ready"),
		"cycle_existing_ready"
	) and cycle_ok
	cycle_ok = _check(
		_menu._cycle_profile_rename_target()
		and _menu._profile_rename_target == OLD_PROFILE
		and not _menu._profile_rename.disabled,
		"cycle_old"
	) and cycle_ok
	cycle_ok = _check(
		_menu._cycle_profile_rename_target()
		and _menu._profile_rename_target == ACTIVE_PROFILE
		and _menu._profile_rename.disabled,
		"cycle_active_blocked"
	) and cycle_ok
	list_ok = list_ok and cycle_ok

	# Refusals: default, active, invalid/blank/overlong, traversal, missing,
	# non-directory, symlink, existing target, same name, and locked.
	var refuse_ok := true
	var old_snapshot := _snapshot_tree("user://profiles/" + OLD_PROFILE)
	var existing_snapshot := _snapshot_tree("user://profiles/" + EXISTING_PROFILE)
	var pref_before_refusals := FileAccess.get_file_as_string(
		Profile.PREFERENCE_PATH
	)
	_menu._profile_rename_target = Profile.DEFAULT_PROFILE
	_menu._profile_rename_name.text = NEW_PROFILE
	_menu._refresh_profile_overlay()
	refuse_ok = _check(
		_menu._begin_profile_rename() == false
		and not _menu._profile_confirm_overlay.visible
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.rename.default")
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + OLD_PROFILE)
		),
		"refuse_default_ui"
	) and refuse_ok
	_menu._profile_rename_target = ACTIVE_PROFILE
	_menu._profile_rename_name.text = NEW_PROFILE
	_menu._refresh_profile_overlay()
	refuse_ok = _check(
		_menu._begin_profile_rename() == false
		and not _menu._profile_confirm_overlay.visible
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.rename.active"),
		"refuse_active_ui"
	) and refuse_ok

	_menu._profile_rename_target = OLD_PROFILE
	_menu._profile_rename_name.text = NEW_PROFILE
	_menu._refresh_profile_overlay()
	for invalid in ["", "   ", "bad name", "../evil", "a/b", "bad!"]:
		_menu._profile_rename_name.text = invalid
		var refused: bool = _menu._begin_profile_rename() == false
		refuse_ok = _check(
			refused
			and not _menu._profile_confirm_overlay.visible
			and _menu._profile_status.text
				== _menu._i18n.t("base.ui.menu.profile.error.rename.invalid"),
			"refuse_invalid_ui=" + invalid
		) and refuse_ok
	refuse_ok = _check(
		_menu._profile_rename_name.has_focus()
		and _menu._ring_target == _menu._profile_rename_name,
		"refuse_invalid_focus"
	) and refuse_ok

	for bad_target in ["", "../evil", "a/b", LONG_NAME]:
		var invalid_result: Dictionary = Profile.rename_profile(
			OLD_PROFILE, bad_target
		)
		refuse_ok = _check(
			str(invalid_result.get("status", "")) == "refused"
			and str(invalid_result.get("error", "")) == "invalid_id"
			and not bool(invalid_result.get("ok", true)),
			"refuse_invalid_helper=" + bad_target
		) and refuse_ok
	var long_new: Dictionary = Profile.rename_profile(OLD_PROFILE, LONG_NAME)
	refuse_ok = _check(
		str(long_new.get("error", "")) == "invalid_id",
		"refuse_overlong"
	) and refuse_ok
	var bad_from: Dictionary = Profile.rename_profile("../evil", NEW_PROFILE)
	refuse_ok = _check(
		str(bad_from.get("error", "")) == "invalid_id",
		"refuse_traversal_source"
	) and refuse_ok
	for raw_default in [Profile.DEFAULT_PROFILE, " DEFAULT "]:
		var default_from: Dictionary = Profile.rename_profile(
			raw_default, NEW_PROFILE
		)
		var default_to: Dictionary = Profile.rename_profile(
			OLD_PROFILE, raw_default
		)
		refuse_ok = _check(
			str(default_from.get("error", "")) == "default_profile"
			and str(default_to.get("error", "")) == "default_profile",
			"refuse_default_helper"
		) and refuse_ok
	var active_helper: Dictionary = Profile.rename_profile(
		ACTIVE_PROFILE, NEW_PROFILE
	)
	refuse_ok = _check(
		str(active_helper.get("error", "")) == "active_profile",
		"refuse_active_helper"
	) and refuse_ok
	var missing_helper: Dictionary = Profile.rename_profile(
		MISSING_PROFILE, NEW_PROFILE
	)
	refuse_ok = _check(
		str(missing_helper.get("error", "")) == "missing_source",
		"refuse_missing_helper"
	) and refuse_ok
	var file_helper: Dictionary = Profile.rename_profile(FILE_ENTRY, NEW_PROFILE)
	refuse_ok = _check(
		str(file_helper.get("error", "")) == "not_directory",
		"refuse_not_directory_helper"
	) and refuse_ok
	var link_from: Dictionary = Profile.rename_profile(LINK_ENTRY, NEW_PROFILE)
	var link_to: Dictionary = Profile.rename_profile(OLD_PROFILE, LINK_ENTRY)
	var link_delete: Dictionary = Profile.delete_profile(LINK_ENTRY)
	refuse_ok = _check(
		str(link_from.get("error", "")) == "unsafe_symlink"
		and str(link_to.get("error", "")) == "unsafe_symlink"
		and str(link_delete.get("error", "")) == "unsafe_symlink"
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(OUTSIDE_DIR)
		)
		and FileAccess.file_exists(OUTSIDE_DIR + "/keep.txt"),
		"refuse_symlink_helper"
	) and refuse_ok
	var locked_helper: Dictionary = Profile.rename_profile(
		OLD_PROFILE, NEW_PROFILE, {"locked": true}
	)
	refuse_ok = _check(
		str(locked_helper.get("error", "")) == "locked"
		and str(locked_helper.get("status", "")) == "refused",
		"refuse_locked_helper"
	) and refuse_ok
	var existing_helper: Dictionary = Profile.rename_profile(
		OLD_PROFILE, EXISTING_PROFILE
	)
	var same_helper: Dictionary = Profile.rename_profile(OLD_PROFILE, OLD_PROFILE)
	refuse_ok = _check(
		str(existing_helper.get("error", "")) == "existing_target"
		and str(same_helper.get("error", "")) == "existing_target",
		"refuse_existing_helper"
	) and refuse_ok

	# UI missing / non-directory / symlink / existing / same refusals.
	_menu._profile_rename_target = MISSING_PROFILE
	_menu._profile_rename_name.text = "rename_missing2"
	refuse_ok = _check(
		_menu._begin_profile_rename() == false
		and not _menu._profile_confirm_overlay.visible
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.rename.missing"),
		"refuse_missing_ui"
	) and refuse_ok
	_menu._profile_rename_target = FILE_ENTRY
	_menu._profile_rename_name.text = "rename_newfile"
	refuse_ok = _check(
		_menu._begin_profile_rename() == false
		and not _menu._profile_confirm_overlay.visible
		and _menu._profile_status.text
			== _menu._i18n.t(
				"base.ui.menu.profile.error.rename.not_directory"
			),
		"refuse_not_directory_ui"
	) and refuse_ok
	_menu._profile_rename_target = LINK_ENTRY
	_menu._profile_rename_name.text = "rename_newlink"
	refuse_ok = _check(
		_menu._begin_profile_rename() == false
		and not _menu._profile_confirm_overlay.visible
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.rename.unsafe"),
		"refuse_symlink_ui"
	) and refuse_ok
	_menu._profile_rename_target = OLD_PROFILE
	_menu._profile_rename_name.text = EXISTING_PROFILE
	refuse_ok = _check(
		_menu._begin_profile_rename() == false
		and not _menu._profile_confirm_overlay.visible
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.rename.existing"),
		"refuse_existing_ui"
	) and refuse_ok
	_menu._profile_rename_name.text = OLD_PROFILE
	refuse_ok = _check(
		_menu._begin_profile_rename() == false
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.rename.existing"),
		"refuse_same_ui"
	) and refuse_ok

	# Locked UI (CLI/env override state): controls disabled and actions refuse.
	_menu._profile_locked = true
	_menu._profile_locked_source = "--profile"
	_menu._refresh_profile_overlay()
	_menu._profile_rename_name.text = NEW_PROFILE
	var locked_cycle_refused: bool = _menu._cycle_profile_rename_target() == false
	var locked_begin_refused: bool = _menu._begin_profile_rename() == false
	refuse_ok = _check(
		_menu._profile_rename_cycle.disabled
		and _menu._profile_rename_cycle.focus_mode == Control.FOCUS_NONE
		and _menu._profile_rename_name.editable == false
		and _menu._profile_rename_name.focus_mode == Control.FOCUS_NONE
		and _menu._profile_rename.disabled
		and _menu._profile_rename.focus_mode == Control.FOCUS_NONE
		and _menu._profile_rename_note.text == _menu._i18n.t(
			"base.ui.menu.profile.rename_note.locked", {"source": "--profile"}
		)
		and locked_cycle_refused
		and locked_begin_refused
		and not _menu._profile_confirm_overlay.visible
		and _menu._profile_status.text == _menu._i18n.t(
			"base.ui.menu.profile.error.locked", {"source": "--profile"}
		),
		"refuse_locked_ui"
	) and refuse_ok
	_menu._profile_locked = false
	_menu._profile_locked_source = ""
	_menu._profile_rename_target = OLD_PROFILE
	_menu._profile_rename_name.text = NEW_PROFILE
	_menu._refresh_profile_overlay()

	refuse_ok = _check(
		_snapshot_tree("user://profiles/" + OLD_PROFILE) == old_snapshot
		and _snapshot_tree("user://profiles/" + EXISTING_PROFILE)
			== existing_snapshot
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + NEW_PROFILE)
		)
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + MISSING_PROFILE)
		)
		and FileAccess.file_exists("user://profiles/" + FILE_ENTRY)
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(OUTSIDE_DIR)
		)
		and FileAccess.get_file_as_string("user://profile.cfg")
			== pref_before_refusals
		and FileAccess.file_exists("user://profiles/" + OLD_PROFILE + "/settings.cfg")
		and FileAccess.file_exists("user://profiles/" + OLD_PROFILE + "/keep.txt")
		and FileAccess.file_exists("user://profiles/" + OLD_PROFILE + "/nested/deep.bin"),
		"refuse_no_mutation"
	) and refuse_ok
	_marks["refuse"] = refuse_ok

	# Cancel-first confirmation modal: pad B, Cancel button, Esc/Enter keyboard
	# all close without moving or rewriting anything and restore focus.
	var cancel_ok := true
	_menu._set_profile_status("")
	_menu._profile_rename_target = OLD_PROFILE
	_menu._profile_rename_name.text = NEW_PROFILE
	_menu._refresh_profile_overlay()
	cancel_ok = _check(
		_menu._begin_profile_rename() == true
		and _menu._profile_confirm_overlay.visible
		and _menu._profile_confirm_kind == "rename"
		and _menu._profile_confirm_rename_from == OLD_PROFILE
		and _menu._profile_confirm_rename_to == NEW_PROFILE
		and _menu._profile_confirm_cancel.has_focus()
		and _menu._ring_target == _menu._profile_confirm_cancel
		and _menu._profile_confirm_delete.text
			== _menu._i18n.t("base.ui.menu.profile.rename")
		and _menu._profile_confirm_cancel.text
			== _menu._i18n.t("base.ui.menu.profile.rename_confirm_cancel")
		and _menu._profile_confirm_body.text.contains(OLD_PROFILE)
		and _menu._profile_confirm_body.text.contains(NEW_PROFILE)
		and _menu._profile_cycle.focus_mode == Control.FOCUS_NONE
		and _menu._profile_rename_cycle.focus_mode == Control.FOCUS_NONE
		and _menu._profile_rename_name.focus_mode == Control.FOCUS_NONE
		and _menu._profile_rename.focus_mode == Control.FOCUS_NONE
		and _menu._profile_name.focus_mode == Control.FOCUS_NONE,
		"cancel_open_cancel_focus"
	) and cancel_ok
	await _tap_pad(JOY_BUTTON_B)
	cancel_ok = _check(
		not _menu._profile_confirm_overlay.visible
		and _menu._profile_overlay.visible
		and _menu._profile_confirm_kind.is_empty()
		and _menu._profile_rename.has_focus()
		and _menu._ring_target == _menu._profile_rename
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + OLD_PROFILE)
		)
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + NEW_PROFILE)
		)
		and _snapshot_tree("user://profiles/" + OLD_PROFILE) == old_snapshot,
		"cancel_pad_b"
	) and cancel_ok

	_menu._begin_profile_rename()
	await process_frame
	await _tap_pad(JOY_BUTTON_DPAD_RIGHT)
	cancel_ok = _check(
		_menu._profile_confirm_delete.has_focus()
		and _menu._ring_target == _menu._profile_confirm_delete,
		"cancel_confirm_focus"
	) and cancel_ok
	await _tap_pad(JOY_BUTTON_DPAD_LEFT)
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	cancel_ok = _check(
		not _menu._profile_confirm_overlay.visible
		and _menu._profile_rename.has_focus()
		and _menu._ring_target == _menu._profile_rename
		and _snapshot_tree("user://profiles/" + OLD_PROFILE) == old_snapshot
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + NEW_PROFILE)
		),
		"cancel_button_pad"
	) and cancel_ok

	# Keyboard Enter submits the rename name to open confirmation; Esc cancels.
	_menu._profile_rename_name.text = NEW_PROFILE
	_menu._profile_rename_name.text_submitted.emit(NEW_PROFILE)
	await process_frame
	cancel_ok = _check(
		_menu._profile_confirm_overlay.visible
		and _menu._profile_confirm_kind == "rename",
		"keyboard_enter_opens_confirm"
	) and cancel_ok
	var cancel_event := InputEventAction.new()
	cancel_event.action = "ui_cancel"
	cancel_event.pressed = true
	_menu._unhandled_input(cancel_event)
	await process_frame
	cancel_ok = _check(
		not _menu._profile_confirm_overlay.visible
		and _menu._profile_overlay.visible
		and _menu._profile_rename.has_focus()
		and _snapshot_tree("user://profiles/" + OLD_PROFILE) == old_snapshot
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + NEW_PROFILE)
		),
		"keyboard_esc_cancels"
	) and cancel_ok
	_marks["cancel"] = cancel_ok

	# Reduced motion + pad/keyboard focus chain/ring over the full flow.
	var focus_ok := true
	var pad_ok := true
	MenuSettings.apply_reduced_motion(true)
	_menu._reduced_motion = true
	_menu._close_profile_picker()
	await process_frame
	_menu._open_profile_picker()
	await process_frame
	focus_ok = _check(
		_menu._profile_overlay.visible
		and is_equal_approx(_menu._profile_overlay.modulate.a, 1.0)
		and not UiMotion.is_active(_menu._profile_overlay)
		and _menu._profile_cycle.has_focus()
		and _menu._ring_target == _menu._profile_cycle,
		"focus_reduced_motion_open"
	) and focus_ok
	_menu._profile_rename_target = OLD_PROFILE
	_menu._profile_delete_target = Profile.DEFAULT_PROFILE
	_menu._refresh_profile_overlay()
	_menu._focus_profile_default()
	await process_frame
	var chain := [
		[_menu._profile_rename_cycle, "rename_cycle"],
		[_menu._profile_rename_name, "rename_name"],
		[_menu._profile_rename, "rename_button"],
		[_menu._profile_delete_cycle, "delete_cycle"],
		[_menu._profile_name, "profile_name"],
		[_menu._profile_create, "profile_create"],
		[_menu._profile_close, "profile_close"],
		[_menu._profile_cycle, "profile_cycle"],
	]
	for step in chain:
		await _tap_pad(JOY_BUTTON_DPAD_DOWN)
		var target: Control = step[0]
		pad_ok = _check(
			target.has_focus()
			and _menu._ring_target == target
			and _menu._focus_ring.visible,
			"pad_chain=" + str(step[1])
		) and pad_ok
		focus_ok = focus_ok and target.has_focus()
	# Pad A on the rename-target cycle advances the target.
	_menu._ring_target = _menu._profile_rename_cycle
	_menu._profile_rename_cycle.grab_focus()
	var target_before: String = _menu._profile_rename_target
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	pad_ok = _check(
		_menu._profile_rename_target != target_before
		and _menu._profile_rename_cycle.has_focus(),
		"pad_cycle_rename_target"
	) and pad_ok
	_menu._profile_rename_target = OLD_PROFILE
	_menu._profile_delete_target = OLD_PROFILE
	_menu._profile_rename_name.text = NEW_PROFILE
	_menu._refresh_profile_overlay()
	# Keyboard Down moves focus from initial cycle to rename cycle.
	_menu._focus_profile_default()
	await _tap_key(KEY_DOWN)
	focus_ok = _check(
		_menu._profile_rename_cycle.has_focus()
		and _menu._ring_target == _menu._profile_rename_cycle,
		"keyboard_down_focus"
	) and focus_ok
	MenuSettings.apply_reduced_motion(false)
	_menu._reduced_motion = false
	_marks["focus"] = focus_ok
	_marks["pad"] = pad_ok

	# Successful rename via pad confirm: old -> new, files byte-identical,
	# targets/list/focus refresh, global state and preference untouched.
	var success_ok := true
	var old_files := _snapshot_tree("user://profiles/" + OLD_PROFILE)
	var preserve_before := _snapshot_global()
	_menu._profile_rename_target = OLD_PROFILE
	_menu._profile_rename_name.text = NEW_PROFILE
	_menu._refresh_profile_overlay()
	var begin_success: bool = _menu._begin_profile_rename() == true
	await process_frame
	await _tap_pad(JOY_BUTTON_DPAD_RIGHT)
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	var new_files := _snapshot_tree("user://profiles/" + NEW_PROFILE)
	var expected_files := {}
	for path in old_files:
		expected_files[
			str(path).replace("user://profiles/" + OLD_PROFILE, "user://profiles/" + NEW_PROFILE)
		] = old_files[path]
	var files_preserved := _snapshot_equal(expected_files, new_files)
	success_ok = _check(
		begin_success
		and not _menu._profile_confirm_overlay.visible
		and not _menu._profile_confirm_open()
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + OLD_PROFILE)
		)
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + NEW_PROFILE)
		)
		and files_preserved,
		"success_moved_files_identical"
	) and success_ok
	success_ok = _check(
		_menu._profile_status.text == _menu._i18n.t(
			"base.ui.menu.profile.renamed",
			{"from": OLD_PROFILE, "to": NEW_PROFILE}
		)
		and _menu._profile_active_id == ACTIVE_PROFILE
		and _menu._settings_path == "user://profiles/rename_other/settings.cfg"
		and Profile.load_preference() == ACTIVE_PROFILE
		and _menu._profile_rename_target == NEW_PROFILE
		and _menu._profile_delete_target == NEW_PROFILE
		and _menu._profile_delete.disabled == false
		and _menu._profile_delete_note.text
			== _menu._i18n.t("base.ui.menu.profile.delete_note.ready")
		and _menu._profile_rename_name.text.is_empty()
		and _menu._profile_rename.has_focus()
		and _menu._ring_target == _menu._profile_rename,
		"success_status_targets_focus"
	) and success_ok
	var expected_names := PackedStringArray(
		["default", EXISTING_PROFILE, NEW_PROFILE, ACTIVE_PROFILE]
	)
	success_ok = _check(
		Profile.list_profiles(ACTIVE_PROFILE) == expected_names
		and _menu._profile_names == expected_names
		and _menu._profile_list_label.text.contains(NEW_PROFILE)
		and not _menu._profile_list_label.text.contains(OLD_PROFILE)
		and _menu._profile_rename_label.text.contains(NEW_PROFILE),
		"success_list_immediate"
	) and success_ok
	success_ok = _check(
		_snapshot_global() == preserve_before
		and _snapshot_global() == global_before
		and _snapshot_equal(old_files, new_files) == false
		and FileAccess.get_file_as_bytes(
			ProjectSettings.globalize_path(Profile.PREFERENCE_PATH)
		) == active_pref_before
		and not FileAccess.file_exists("user://profile.cfg.tmp"),
		"success_globals_untouched"
	) and success_ok
	_marks["success"] = success_ok
	_marks["preserve"] = files_preserved and _snapshot_global() == global_before
	_marks["list"] = success_ok

	# Close and reopen shows the refreshed list/targets immediately.
	await _tap_pad(JOY_BUTTON_B)
	await process_frame
	var reopen_ok := _check(
		not _menu._profile_overlay.visible
		and _menu._profile_button.has_focus(),
		"reopen_closed_focus"
	)
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	reopen_ok = _check(
		_menu._profile_overlay.visible
		and _menu._profile_active_id == ACTIVE_PROFILE
		and _menu._profile_names == expected_names
		and _menu._profile_rename_target == ACTIVE_PROFILE
		and _menu._profile_delete_target == ACTIVE_PROFILE
		and not _menu._profile_list_label.text.contains(OLD_PROFILE)
		and _menu._profile_list_label.text.contains(NEW_PROFILE),
		"reopen_refreshed"
	) and reopen_ok
	_marks["list"] = bool(_marks["list"]) and reopen_ok

	# EN/DE/pseudo + a11y live/bounded/no-leak for the rename surface.
	var i18n_ok := true
	_menu._apply_locale("en")
	_menu._set_profile_status("base.ui.menu.profile.renamed", {
		"from": OLD_PROFILE, "to": NEW_PROFILE,
	})
	var en_snapshot: Dictionary = _menu.accessibility_snapshot()
	var en_label: String = _menu._profile_rename_label.text
	var en_cycle: String = _menu._profile_rename_cycle.text
	var en_button: String = _menu._profile_rename.text
	var en_name_label: String = _menu._profile_rename_name_label.text
	var en_note: String = _menu._profile_rename_note.text
	var en_confirm_title: String = _menu._i18n.t(
		"base.ui.menu.profile.rename_confirm_title"
	)
	var en_confirm_body: String = _menu._i18n.t(
		"base.ui.menu.profile.rename_confirm_body",
		{"from": OLD_PROFILE, "to": NEW_PROFILE}
	)
	var en_confirm_cancel: String = _menu._i18n.t(
		"base.ui.menu.profile.rename_confirm_cancel"
	)
	_menu._apply_locale("de")
	var de_snapshot: Dictionary = _menu.accessibility_snapshot()
	var de_keys_ok := true
	for key in NEW_KEYS:
		var key_text := str(key)
		if not _menu._i18n.has_key(key_text, "en") or not _menu._i18n.has_key(key_text, "de"):
			de_keys_ok = false
	# Bounded pseudo expansion for every profile string exposed by _menu_keys.
	for key in _menu._menu_keys():
		var key_text := str(key)
		if not (
			key_text.begins_with("base.ui.menu.profile")
			or key_text == "base.ui.menu.hint.profile"
		):
			continue
		if not _menu._i18n.has_key(key_text, "en") or not _menu._i18n.has_key(key_text, "de"):
			de_keys_ok = false
			continue
		_menu._i18n.set_locale("en")
		var en_text: String = _menu._i18n.t(key_text)
		_menu._i18n.set_locale("de")
		var de_text: String = _menu._i18n.t(key_text)
		var pseudo_len := maxi(
			en_text.length() + 2, int(ceil(float(en_text.length()) * 1.3))
		)
		if (
			pseudo_len > 120
			or de_text.is_empty()
			or en_text.contains("!base.ui.")
			or de_text.contains("!base.ui.")
		):
			de_keys_ok = false
	_menu._i18n.set_locale("de")
	var profile_snap: Dictionary = de_snapshot.get("profile", {})
	var rename_a11y_ok: bool = (
		str(profile_snap.get("rename_label", {}).get("name", "")) != ""
		and str(profile_snap.get("rename_cycle", {}).get("name", "")) != ""
		and str(profile_snap.get("rename_name", {}).get("name", "")) != ""
		and str(profile_snap.get("rename", {}).get("name", "")) != ""
		and str(profile_snap.get("rename_note", {}).get("name", "")) != ""
		and str(profile_snap.get("rename_cycle", {}).get("name", ""))
			!= str(en_snapshot.get("profile", {}).get("rename_cycle", {}).get("name", ""))
		and str(de_snapshot.get("live", {}).get("profile_status", "")) == "polite"
		and str(en_snapshot.get("live", {}).get("profile_status", "")) == "polite"
		and _menu._a11y_no_leak(en_snapshot)
		and _menu._a11y_no_leak(de_snapshot)
		and _menu._a11y_descriptions_bounded(en_snapshot)
		and _menu._a11y_descriptions_bounded(de_snapshot)
	)
	i18n_ok = _check(
		_menu._profile_rename_label.text != en_label
		and _menu._profile_rename_cycle.text != en_cycle
		and _menu._profile_rename.text != en_button
		and _menu._profile_rename_name_label.text != en_name_label
		and _menu._profile_rename_note.text != en_note
		and _menu._i18n.t("base.ui.menu.profile.rename_confirm_title")
			!= en_confirm_title
		and _menu._i18n.t(
			"base.ui.menu.profile.rename_confirm_body",
			{"from": OLD_PROFILE, "to": NEW_PROFILE}
		) != en_confirm_body
		and _menu._i18n.t("base.ui.menu.profile.rename_confirm_cancel")
			!= en_confirm_cancel
		and de_keys_ok,
		"i18n_en_de_pseudo"
	) and i18n_ok
	i18n_ok = _check(
		rename_a11y_ok,
		"i18n_a11y_live_bounded"
	) and i18n_ok
	_menu._apply_locale("en")
	_menu._set_profile_status("base.ui.menu.profile.renamed", {
		"from": OLD_PROFILE, "to": NEW_PROFILE,
	})
	_marks["i18n"] = i18n_ok

	# Read-only guarantee: settings/saves/blueprints/slots/default legacy files
	# and all other profiles stayed byte-identical through the whole run.
	var final_global := _snapshot_global()
	var readonly_ok := _check(
		final_global == global_before
		and final_global == preserve_before
		and FileAccess.file_exists("user://settings.cfg")
		and FileAccess.file_exists("user://profiles/default/sentinel.cfg")
		and FileAccess.file_exists("user://world_placement/slots/slot-1.json")
		and FileAccess.file_exists("user://blueprints/library/fixture.tsbp")
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(OUTSIDE_DIR)
		)
		and FileAccess.get_file_as_string(OUTSIDE_DIR + "/keep.txt")
			== "outside-kept"
		and Profile.load_preference() == ACTIVE_PROFILE,
		"readonly_final_snapshot"
	)
	_marks["readonly"] = readonly_ok

	# Close the menu before cleanup.
	_menu._close_profile_picker()
	await process_frame
	return helper_ok and readonly_ok


func _run_helper_checks() -> bool:
	var ok := true
	# Helper preference rule: preference pointing at an inactive profile (while
	# unlocked) updates only after a successful rename; refusal leaves it alone.
	var seed_pref_old := _write_text(
		"user://profiles/" + PREF_OLD + "/settings.cfg",
		"[settings]\nversion = 1\n[audio]\nmaster_volume = 41\n"
	)
	var set_pref := Profile.save_preference(PREF_OLD) == OK
	var bytes_before := _snapshot_tree("user://profiles/" + PREF_OLD)
	var refused_pref: Dictionary = Profile.rename_profile(PREF_OLD, "bad name")
	ok = _check(
		seed_pref_old and set_pref
		and str(refused_pref.get("error", "")) == "invalid_id"
		and Profile.load_preference() == PREF_OLD
		and _snapshot_tree("user://profiles/" + PREF_OLD) == bytes_before
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + PREF_NEW)
		),
		"helper_pref_refusal_unchanged"
	) and ok
	var renamed_pref: Dictionary = Profile.rename_profile(
		PREF_OLD, PREF_NEW, {"active_id": ACTIVE_PROFILE}
	)
	var expected_new := _snapshot_tree("user://profiles/" + PREF_NEW)
	var expected_pref_new := {}
	for path in bytes_before:
		expected_pref_new[
			str(path).replace("user://profiles/" + PREF_OLD, "user://profiles/" + PREF_NEW)
		] = bytes_before[path]
	ok = _check(
		bool(renamed_pref.get("ok", false))
		and str(renamed_pref.get("status", "")) == "renamed"
		and str(renamed_pref.get("error", "")) == ""
		and bool(renamed_pref.get("preference_updated", false))
		and Profile.load_preference() == PREF_NEW
		and _snapshot_equal(expected_pref_new, expected_new)
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + PREF_OLD)
		),
		"helper_pref_updates_after_success"
	) and ok
	# Locked helper never renames even if preference points at the source.
	Profile.save_preference(PREF_OLD)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/" + PREF_OLD)
	)
	_write_text("user://profiles/" + PREF_OLD + "/locked.txt", "locked")
	var locked_pref: Dictionary = Profile.rename_profile(
		PREF_OLD, PREF_NEW, {"locked": true}
	)
	ok = _check(
		str(locked_pref.get("error", "")) == "locked"
		and Profile.load_preference() == PREF_OLD
		and FileAccess.file_exists("user://profiles/" + PREF_OLD + "/locked.txt"),
		"helper_pref_locked_unchanged"
	) and ok
	Profile.save_preference(ACTIVE_PROFILE)
	# Clean helper-only profiles before UI run.
	_remove_tree("user://profiles/" + PREF_OLD)
	_remove_tree("user://profiles/" + PREF_NEW)
	return ok


func _seed_fixtures() -> void:
	Profile.save_preference(ACTIVE_PROFILE)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/" + OLD_PROFILE + "/nested")
	)
	_write_text(
		"user://profiles/" + OLD_PROFILE + "/settings.cfg",
		"[settings]\nversion = 1\n[audio]\nmaster_volume = 47\nmuted = false\n"
	)
	_write_text(
		"user://profiles/" + OLD_PROFILE + "/input_bindings.cfg",
		"[bindings]\nscheme = \"wasd\"\n"
	)
	_write_text(
		"user://profiles/" + OLD_PROFILE + "/keep.txt", "profile-only-keep\n"
	)
	_write_bytes(
		"user://profiles/" + OLD_PROFILE + "/nested/deep.bin",
		PackedByteArray([0, 1, 2, 255, 13, 10, 65, 66, 67, 0, 128])
	)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/" + EXISTING_PROFILE)
	)
	_write_text(
		"user://profiles/" + EXISTING_PROFILE + "/settings.cfg",
		"[settings]\nversion = 1\n[audio]\nmaster_volume = 60\n"
	)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/" + ACTIVE_PROFILE)
	)
	_write_text(
		"user://profiles/" + ACTIVE_PROFILE + "/settings.cfg",
		"[settings]\nversion = 1\n[audio]\nmaster_volume = 55\nmuted = false\n[ui]\nlanguage = \"en\"\n"
	)
	_write_text(
		"user://settings.cfg",
		"[settings]\nversion = 1\n[audio]\nmaster_volume = 30\nmuted = false\n[ui]\nlanguage = \"en\"\n"
	)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/default")
	)
	_write_text("user://profiles/default/sentinel.cfg", "default-kept")
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://world_placement/slots")
	)
	_write_text(
		"user://world_placement/slots/slot-1.json",
		"{\"format_version\":1,\"sentinel\":\"save-kept\"}"
	)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://blueprints/library")
	)
	_write_text(
		"user://blueprints/library/fixture.tsbp", "TSBP-FIXTURE-BYTES"
	)
	_write_text("user://profiles/" + FILE_ENTRY, "not-a-directory")
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(OUTSIDE_DIR)
	)
	_write_text(OUTSIDE_DIR + "/keep.txt", "outside-kept")
	var profiles_abs := ProjectSettings.globalize_path(Profile.PROFILE_ROOT)
	var profiles_dir := DirAccess.open(profiles_abs)
	if profiles_dir != null:
		profiles_dir.create_link(
			ProjectSettings.globalize_path(OUTSIDE_DIR),
			profiles_abs.path_join(LINK_ENTRY)
		)


func _snapshot_global() -> Dictionary:
	var result := {}
	for root_path in [
		"user://settings.cfg",
		"user://world_placement",
		"user://blueprints",
		"user://profiles/default",
		"user://profiles/" + ACTIVE_PROFILE,
		"user://profiles/" + EXISTING_PROFILE,
		"user://profiles/" + FILE_ENTRY,
		OUTSIDE_DIR,
	]:
		_collect_bytes(root_path, result)
	return result


func _snapshot_tree(root_path: String) -> Dictionary:
	var result := {}
	_collect_bytes(root_path, result)
	return result


func _collect_bytes(path: String, out: Dictionary) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		out[path] = FileAccess.get_file_as_bytes(absolute)
		return
	if not DirAccess.dir_exists_absolute(absolute):
		return
	var dir := DirAccess.open(absolute)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.is_link(absolute.path_join(entry)):
				out[child] = "<symlink>".to_utf8_buffer()
			elif dir.current_is_dir():
				_collect_bytes(child, out)
			elif FileAccess.file_exists(child):
				out[child] = FileAccess.get_file_as_bytes(
					ProjectSettings.globalize_path(child)
				)
		entry = dir.get_next()
	dir.list_dir_end()


func _snapshot_equal(left: Dictionary, right: Dictionary) -> bool:
	if left.size() != right.size():
		return false
	for key in left:
		if not right.has(key):
			return false
		var a = left[key]
		var b = right[key]
		if a is PackedByteArray and b is PackedByteArray:
			if (a as PackedByteArray) != (b as PackedByteArray):
				return false
		elif a != b:
			return false
	return true


func _write_text(path: String, text: String) -> bool:
	var absolute := ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _write_bytes(path: String, bytes: PackedByteArray) -> bool:
	var absolute := ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
	file.close()
	return true


func _clean_test_state() -> void:
	for profile in TEST_PROFILES:
		_remove_tree("user://profiles/" + str(profile))
	_remove_tree(OUTSIDE_DIR)
	_remove_tree(Profile.PREFERENCE_PATH)


func _remove_tree(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(absolute)
		return
	if not DirAccess.dir_exists_absolute(absolute):
		return
	var parent := DirAccess.open(absolute.get_base_dir())
	if parent != null and parent.is_link(absolute):
		DirAccess.remove_absolute(absolute)
		return
	var dir := DirAccess.open(absolute)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var child := absolute.path_join(entry)
			if dir.is_link(child):
				DirAccess.remove_absolute(child)
			elif dir.current_is_dir():
				_remove_tree_dir(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute)


func _remove_tree_dir(absolute: String) -> void:
	var dir := DirAccess.open(absolute)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var child := absolute.path_join(entry)
			if dir.is_link(child):
				DirAccess.remove_absolute(child)
			elif dir.current_is_dir():
				_remove_tree_dir(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute)


func _tap_pad(button: int) -> void:
	var pressed := InputEventJoypadButton.new()
	pressed.button_index = button
	pressed.pressed = true
	root.push_input(pressed)
	await process_frame
	var released := InputEventJoypadButton.new()
	released.button_index = button
	released.pressed = false
	root.push_input(released)
	await process_frame


func _tap_key(keycode: int) -> void:
	var pressed := InputEventKey.new()
	pressed.keycode = keycode
	pressed.physical_keycode = keycode
	pressed.pressed = true
	root.push_input(pressed)
	await process_frame
	var released := InputEventKey.new()
	released.keycode = keycode
	released.physical_keycode = keycode
	released.pressed = false
	root.push_input(released)
	await process_frame
