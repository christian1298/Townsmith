extends SceneTree

## Headless contract for the main-menu profile picker (docs/86, docs/102 B-128).
##
## Runs against an isolated XDG user directory prepared by
## `scripts/smoke_profile_picker.sh`, drives the real main_menu scene with
## synthetic gamepad events, and proves:
##
##   show/cycle  active id shown; default + discovered profiles cycle in order
##   create      new sanitized bounded names persist; bad/empty names refuse
##   sanitize    shared `[a-z0-9_-]{1,32}` rule and malformed-file fallback
##               plus CLI/env precedence over the persisted preference
##   persist     the chosen profile survives a fresh process
##   override    --profile / TOWNSMITH_PROFILE lock the picker and never let
##               in-menu selection overwrite the preference
##   isolated    only user://profile.cfg changes; settings, saves, blueprints
##               stay byte-identical and no profile directory is copied/created
##   pad         D-pad/A/B/focus ring reach every control; Reduced motion opens
##               instantly
##   i18n        EN/DE labels differ, no raw keys, profile strings stay within
##               the 120-character pseudo bound, polite status live region
##
## Usage:
##   godot --headless --path godot -s res://profile_picker_smoke.gd -- \
##     --profile-picker-smoke --phase full
##   ... --phase restart
##   ... --phase override --profile cli_lock
##   TOWNSMITH_PROFILE=env_lock ... --phase override-env

const Design = preload("res://ui_theme.gd")
const Profile = preload("res://profile.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")
const WorldI18n = preload("res://world_i18n.gd")

const CHOSEN_PROFILE := "work_2"

var _checks := 0
var _delete_checks := 0
var _failures: PackedStringArray = []
var _phase := "full"
var _menu
var _flags := {
	"show": false, "cycle": false, "create": false, "sanitize": false,
	"persist": false, "override": false, "isolated": false, "pad": false,
	"i18n": false,
}
var _delete_flags := {
	"confirm": false, "refuse": false, "remove": false,
	"refresh": false, "pad": false, "i18n": false,
}


func _initialize() -> void:
	await _run()
	var ok := _failures.is_empty()
	if not ok:
		printerr("PROFILE_PICKER_FAIL " + ", ".join(_failures))
	if _phase == "full":
		if ok:
			print(
				"PROFILE_PICKER status=ok checks=%d show=1 cycle=1 create=1 sanitize=1 persist=1 override=1 isolated=1 pad=1 i18n=1"
				% _checks
			)
			if _delete_checks > 0:
				if (
					_delete_flags["confirm"] and _delete_flags["refuse"]
					and _delete_flags["remove"] and _delete_flags["refresh"]
					and _delete_flags["pad"] and _delete_flags["i18n"]
				):
					print(
						"PROFILE_DELETE status=ok checks=%d confirm=1 refuse=1 remove=1 refresh=1 pad=1 i18n=1"
						% _delete_checks
					)
				else:
					print(
						"PROFILE_DELETE status=error checks=%d confirm=%d refuse=%d remove=%d refresh=%d pad=%d i18n=%d"
						% [
							_delete_checks,
							int(_delete_flags["confirm"]),
							int(_delete_flags["refuse"]),
							int(_delete_flags["remove"]),
							int(_delete_flags["refresh"]),
							int(_delete_flags["pad"]),
							int(_delete_flags["i18n"]),
						]
					)
		else:
			print("PROFILE_PICKER status=error checks=%d" % _checks)
			if _delete_checks > 0:
				print("PROFILE_DELETE status=error checks=%d" % _delete_checks)
	elif _phase == "restart":
		if ok:
			print("PROFILE_PICKER_RESTART status=ok active=%s" % _argument("--expect", ""))
		else:
			print("PROFILE_PICKER_RESTART status=error active=")
	elif _phase == "override" or _phase == "override-env":
		var expected := _argument("--expect", "")
		if ok:
			print(
				"PROFILE_PICKER_OVERRIDE status=ok active=%s locked=1 persisted=%s"
				% [expected, Profile.load_preference()]
			)
		else:
			print("PROFILE_PICKER_OVERRIDE status=error")
	quit(0 if ok else 1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


## Delete-helper and delete-UI checks use their own counter so the pinned
## PROFILE_PICKER checks=22 contract stays unchanged.
func _dcheck(condition: bool, label: String) -> bool:
	_delete_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _argument(name: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for index in args.size():
		var arg := str(args[index])
		if arg == name:
			return str(args[index + 1]) if index + 1 < args.size() else fallback
		if arg.begins_with(name + "="):
			return arg.substr(name.length() + 1)
	return fallback


func _run() -> void:
	_phase = _argument("--phase", "full")
	if _phase == "full":
		await _run_full()
	elif _phase == "restart":
		await _run_restart()
	elif _phase == "override" or _phase == "override-env":
		await _run_override(_phase == "override-env")
	else:
		_check(false, "unknown_phase=" + _phase)


func _run_full() -> void:
	# Pure profile contract: sanitization, discovery, malformed preference
	# fallback, and precedence of explicit overrides over persisted preference.
	_remove_tree("user://profile.cfg")
	if not _check(Profile.load_preference() == Profile.DEFAULT_PROFILE, "missing_pref_default"):
		return
	_write_text("user://profile.cfg", "not a config {{{")
	var malformed_default := Profile.load_preference() == Profile.DEFAULT_PROFILE
	_remove_tree("user://profile.cfg")
	var future := ConfigFile.new()
	future.set_value("profile", "version", 99)
	future.set_value("profile", "active", "work")
	var future_error := future.save(ProjectSettings.globalize_path("user://profile.cfg"))
	var future_default := Profile.load_preference() == Profile.DEFAULT_PROFILE
	_remove_tree("user://profile.cfg")
	var wrong_type := ConfigFile.new()
	wrong_type.set_value("profile", "version", 1)
	wrong_type.set_value("profile", "active", 7)
	wrong_type.save(ProjectSettings.globalize_path("user://profile.cfg"))
	var type_default := Profile.load_preference() == Profile.DEFAULT_PROFILE
	_remove_tree("user://profile.cfg")
	var save_ok := Profile.save_preference("Work_2") == OK
	var loaded_chosen := Profile.load_preference() == CHOSEN_PROFILE
	_remove_tree("user://profile.cfg")
	var normalize_ok: bool = (
		Profile.normalize_new(" Work_2 ") == "work_2"
		and Profile.normalize_new("A-b_9") == "a-b_9"
		and Profile.normalize_new("default") == Profile.DEFAULT_PROFILE
		and Profile.normalize_new("../evil").is_empty()
		and Profile.normalize_new("bad space").is_empty()
		and Profile.normalize_new("").is_empty()
		and Profile.normalize_new("abcdefghijklmnopqrstuvwxyz0123456").is_empty()
		and Profile.normalize_new(null).is_empty()
		and Profile.normalize_new(7).is_empty()
	)
	var precedence_ok: bool = (
		Profile.resolve_with(["--profile", "CLI_1"], "Env_1", "pref_1") == "cli_1"
		and Profile.resolve_with(["--profile=cli_1"], "", "pref_1") == "cli_1"
		and Profile.resolve_with([], "Env_1", "pref_1") == "env_1"
		and Profile.resolve_with([], "", "Pref_1") == "pref_1"
		and Profile.resolve_with([], "", "../evil") == Profile.DEFAULT_PROFILE
		and Profile.resolve_with(["--profile", "../evil"], "env_1", "pref_1")
			== Profile.DEFAULT_PROFILE
		and Profile.has_override(["--profile", "x"], "")
		and not Profile.has_override([], "")
		and Profile.has_override([], "env")
		and Profile.override_source(["--profile", "x"], "env") == "--profile"
		and Profile.override_source([], "env") == "TOWNSMITH_PROFILE"
		and Profile.override_source([], "") == ""
	)
	check_sanitize(malformed_default and future_error == OK and future_default
		and type_default and save_ok and loaded_chosen and normalize_ok
		and precedence_ok)

	_seed_fixtures()
	var discovered := Profile.list_profiles()
	check_sanitize(
		discovered == PackedStringArray(["default", "alpha", "beta"])
		and Profile.list_profiles("work_2")
			== PackedStringArray(["default", "alpha", "beta", "work_2"])
	)
	if _failures.is_empty() and not _flags["sanitize"]:
		return

	var before := _snapshot_state()
	_menu = load("res://main_menu.tscn").instantiate()
	root.add_child(_menu)
	current_scene = _menu
	await process_frame
	await process_frame
	await process_frame

	# Show: the menu row displays the active id before Settings and joins the
	# keyboard/D-pad focus chain without moving the pinned base ITEMS list.
	var settings_index: int = _menu._index_of("settings")
	var settings_button: Button = _menu._buttons[settings_index]
	var multiplayer_button: Button = _menu._buttons[_menu._index_of("multiplayer")]
	var show_ok: bool = (
		_menu._buttons.size() == 8
		and _menu._profile_button != null
		and Design.button_label(_menu._profile_button) == "Profile: default"
		and _menu._profile_button.get_index() == settings_button.get_index() - 1
		and _menu._profile_button.focus_mode == Control.FOCUS_ALL
		and multiplayer_button.focus_neighbor_bottom
			== _menu._profile_button.get_path()
		and _menu._profile_button.focus_neighbor_top == multiplayer_button.get_path()
		and _menu._profile_button.focus_neighbor_bottom == settings_button.get_path()
		and settings_button.focus_neighbor_top == _menu._profile_button.get_path()
		and _menu._profile_button.accessibility_name.contains("default")
	)
	check_show(show_ok)
	if not _failures.is_empty():
		return

	# Pad: D-pad down reaches the profile row from the initial focus (Continue
	# is enabled by the seeded save, so walk until the row owns focus); A opens
	# the picker with focus and the visible ring on Cycle.
	for _step in 12:
		if _menu._profile_button.has_focus():
			break
		await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	var pad_ok: bool = (
		_menu._profile_button.has_focus()
		and _menu._ring_target == _menu._profile_button
		and _menu._ring_target != null
		and _menu._hint_label.text == _menu._i18n.t("base.ui.menu.hint.profile")
	)
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	pad_ok = pad_ok and (
		_menu._profile_overlay.visible
		and _menu._ring_target == _menu._profile_cycle
		and _menu._profile_cycle.has_focus()
		and _menu._profile_active_label.text.contains("default")
		and _menu._profile_list_label.text.contains("alpha")
		and _menu._profile_list_label.text.contains("beta")
	)
	check_pad(pad_ok)

	# Cycle: A on Cycle walks default -> alpha -> beta -> default; main menu
	# Settings uses the newly active profile's path and values without any
	# settings/save/blueprint file being copied or rewritten.
	var cycle_ok := true
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	cycle_ok = cycle_ok and _check(
		Profile.load_preference() == "alpha"
		and Profile.active_profile() == "alpha"
		and _menu._profile_active_id == "alpha"
		and Design.button_label(_menu._profile_button) == "Profile: alpha"
		and _menu._settings_path == "user://profiles/alpha/settings.cfg"
		and _menu._volume == 55
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/alpha")
		),
		"cycle_alpha"
	)
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	cycle_ok = cycle_ok and _check(
		Profile.load_preference() == "beta"
		and _menu._profile_active_id == "beta"
		and _menu._settings_path == "user://profiles/beta/settings.cfg"
		and _menu._volume == MenuSettings.DEFAULT_VOLUME
		and not FileAccess.file_exists("user://profiles/beta/settings.cfg"),
		"cycle_beta"
	)
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	cycle_ok = cycle_ok and _check(
		Profile.load_preference() == "default"
		and _menu._profile_active_id == "default"
		and Design.button_label(_menu._profile_button) == "Profile: default"
		and _menu._settings_path == Profile.LEGACY_SETTINGS_PATH
		and _menu._volume == 30,
		"cycle_default"
	)
	check_cycle(cycle_ok)

	# Create validation: bad names refuse and write nothing; an existing name
	# selects it; a new mixed-case name sanitizes and persists without creating
	# its directory until a save. Persisted preference loads across calls.
	var create_ok := true
	var invalid_cases := ["", "bad name", "../evil", "bad space!"]
	for invalid in invalid_cases:
		_menu._profile_name.text = invalid
		var refused: bool = _menu._on_profile_create() == false
		create_ok = create_ok and _check(
			refused
			and _menu._profile_status.text
				== _menu._i18n.t("base.ui.menu.profile.error.invalid")
			and Profile.load_preference() == "default",
			"invalid_create=" + invalid
		)
	_menu._profile_name.text = "alpha"
	var select_existing: bool = _menu._on_profile_create() == true
	create_ok = create_ok and _check(
		select_existing
		and Profile.load_preference() == "alpha"
		and _menu._profile_active_id == "alpha"
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.selected", {"name": "alpha"})
		and _menu._volume == 55,
		"create_existing_select"
	)
	_menu._profile_name.text = " Work_2 "
	var create_new: bool = _menu._on_profile_create() == true
	create_ok = create_ok and _check(
		create_new
		and Profile.load_preference() == CHOSEN_PROFILE
		and Profile.active_profile() == CHOSEN_PROFILE
		and _menu._profile_active_id == CHOSEN_PROFILE
		and Design.button_label(_menu._profile_button) == "Profile: work_2"
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.created", {"name": CHOSEN_PROFILE})
		and _menu._profile_name.text.is_empty()
		and _menu._settings_path == "user://profiles/work_2/settings.cfg"
		and _menu._volume == MenuSettings.DEFAULT_VOLUME
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/work_2")
		)
		and _menu._profile_list_label.text.contains(CHOSEN_PROFILE),
		"create_new_sanitized"
	)
	check_create(create_ok)
	check_persist(Profile.load_preference() == CHOSEN_PROFILE)

	# In-menu locked refusal: when a launch override fixes the profile, UI
	# actions refuse and the persisted preference stays untouched.
	var pref_before_lock := FileAccess.get_file_as_string("user://profile.cfg")
	_menu._profile_locked = true
	_menu._profile_locked_source = "--profile"
	var cycle_refused: bool = _menu._cycle_profile() == false
	_menu._profile_name.text = "ignored_profile"
	var create_refused: bool = _menu._on_profile_create() == false
	_menu._profile_locked = false
	_menu._profile_locked_source = ""
	check_override(
		cycle_refused
		and create_refused
		and Profile.load_preference() == CHOSEN_PROFILE
		and FileAccess.get_file_as_string("user://profile.cfg") == pref_before_lock
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.locked", {"source": "--profile"})
	)
	_menu._refresh_profile_overlay()
	_menu._set_profile_status("")

	# i18n: EN/DE labels differ, no raw keys, bounded pseudo expansion, polite
	# status live region, bounded a11y descriptions.
	_menu._apply_locale("en")
	var en_button: String = Design.button_label(_menu._profile_button)
	var en_snapshot: Dictionary = _menu.accessibility_snapshot()
	var en_title: String = _menu._profile_title.text
	var en_cycle: String = _menu._profile_cycle.text
	var en_create: String = _menu._profile_create.text
	_menu._apply_locale("de")
	var de_snapshot: Dictionary = _menu.accessibility_snapshot()
	var i18n_ok: bool = (
		Design.button_label(_menu._profile_button) == "Profil: work_2"
		and Design.button_label(_menu._profile_button) != en_button
		and _menu._profile_title.text == "Profil"
		and _menu._profile_title.text != en_title
		and _menu._profile_cycle.text != en_cycle
		and _menu._profile_create.text != en_create
		and str(de_snapshot["profile"]["button"]["name"])
			!= str(en_snapshot["profile"]["button"]["name"])
		and str(en_snapshot["live"]["profile_status"]) == "polite"
		and _menu._a11y_no_leak(en_snapshot)
		and _menu._a11y_no_leak(de_snapshot)
		and _menu._a11y_descriptions_bounded(en_snapshot)
		and _menu._a11y_descriptions_bounded(de_snapshot)
	)
	var pseudo_ok := true
	for key in _menu._menu_keys():
		var key_text := str(key)
		if not (
			key_text.begins_with("base.ui.menu.profile")
			or key_text == "base.ui.menu.hint.profile"
		):
			continue
		if not _menu._i18n.has_key(key_text, "en") or not _menu._i18n.has_key(key_text, "de"):
			pseudo_ok = false
			continue
		_menu._i18n.set_locale("en")
		var en_text: String = _menu._i18n.t(key_text)
		_menu._i18n.set_locale("de")
		var de_text: String = _menu._i18n.t(key_text)
		var pseudo_len := maxi(en_text.length() + 2, int(ceil(float(en_text.length()) * 1.3)))
		if pseudo_len > 120 or de_text.is_empty() or en_text.contains("!base.ui.") or de_text.contains("!base.ui."):
			pseudo_ok = false
	i18n_ok = i18n_ok and pseudo_ok
	_menu._apply_locale("en")
	_menu._set_menu_focusable(false)
	_menu._focus_profile_default()
	check_i18n(i18n_ok)

	# Pad close + Reduced motion instant open + ring/pad navigation inside the
	# overlay; B/Esc/B returns focus to the main-menu profile row.
	await _tap_pad(JOY_BUTTON_B)
	await process_frame
	var pad_ok2: bool = (
		not _menu._profile_overlay.visible
		and _menu._profile_button.has_focus()
		and _menu._ring_target == _menu._profile_button
	)
	MenuSettings.apply_reduced_motion(true)
	_menu._reduced_motion = true
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	pad_ok2 = pad_ok2 and (
		_menu._profile_overlay.visible
		and is_equal_approx(_menu._profile_overlay.modulate.a, 1.0)
		and not UiMotion.is_active(_menu._profile_overlay)
		and _menu._profile_cycle.has_focus()
	)
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	pad_ok2 = pad_ok2 and _menu._profile_rename_cycle.has_focus() \
		and _menu._ring_target == _menu._profile_rename_cycle
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	pad_ok2 = pad_ok2 and _menu._profile_rename_name.has_focus() \
		and _menu._ring_target == _menu._profile_rename_name
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	pad_ok2 = pad_ok2 and _menu._profile_delete_cycle.has_focus() \
		and _menu._ring_target == _menu._profile_delete_cycle
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	pad_ok2 = pad_ok2 and _menu._profile_name.has_focus() \
		and _menu._ring_target == _menu._profile_name
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	pad_ok2 = pad_ok2 and _menu._profile_create.has_focus() \
		and _menu._ring_target == _menu._profile_create
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	pad_ok2 = pad_ok2 and _menu._profile_close.has_focus() \
		and _menu._ring_target == _menu._profile_close
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	pad_ok2 = pad_ok2 and _menu._profile_cycle.has_focus()
	check_pad(pad_ok2)
	var cancel_event := InputEventAction.new()
	cancel_event.action = "ui_cancel"
	cancel_event.pressed = true
	_menu._unhandled_input(cancel_event)
	await process_frame
	pad_ok2 = pad_ok2 and not _menu._profile_overlay.visible
	MenuSettings.apply_reduced_motion(false)
	_menu._reduced_motion = false
	check_pad(pad_ok2)

	# Isolation: after every cycle/create/locale/open-close, only the global
	# preference changed. Seeded settings, saves, blueprints, and profiles
	# directories remain byte-identical and no new profile dir exists.
	var after := _snapshot_state()
	var isolated_ok: bool = (
		after == before
		and FileAccess.file_exists("user://profile.cfg")
		and not FileAccess.file_exists("user://profile.cfg.tmp")
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/work_2")
		)
		and not FileAccess.file_exists("user://profiles/beta/settings.cfg")
		and Profile.load_preference() == CHOSEN_PROFILE
	)
	check_isolated(isolated_ok)
	await _run_profile_delete_checks()


func _run_profile_delete_checks() -> void:
	# Helper: only a valid inactive non-default named directory is removed.
	# Refusals never touch global saves/slots/blueprints or the preference.
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/gamma/nested")
	)
	_write_text("user://profiles/gamma/settings.cfg", "[settings]\nversion = 1\n")
	_write_text("user://profiles/gamma/nested/deep.cfg", "deep")
	_write_text("user://profiles/gamma/keep.txt", "profile-only")
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/default")
	)
	_write_text("user://profiles/default/sentinel.cfg", "default-kept")
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://delete_sentinel")
	)
	_write_text("user://delete_sentinel/keep.txt", "outside-kept")
	_write_text("user://profiles/file_entry", "not-a-dir")

	var refuse_ok := true
	var global_before := _snapshot_global_state()
	var pref_before := FileAccess.get_file_as_string("user://profile.cfg")
	var active_now := Profile.active_profile()
	if not _dcheck(active_now == CHOSEN_PROFILE, "delete.fixture_active"):
		refuse_ok = false
	var invalid_cases: Array = [
		null, 7, "", "bad space", "../evil", "../delete_sentinel",
		"a/b", "abcdefghijklmnopqrstuvwxyz0123456",
	]
	for index in invalid_cases.size():
		var result: Dictionary = Profile.delete_profile(invalid_cases[index])
		if not _dcheck(
			str(result.get("status", "")) == "refused"
			and str(result.get("error", "")) == "invalid_id"
			and not bool(result.get("ok", true)),
			"delete.invalid_%d" % index
		):
			refuse_ok = false
	for raw_default in ["default", " DEFAULT "]:
		var default_result: Dictionary = Profile.delete_profile(raw_default)
		if not _dcheck(
			str(default_result.get("status", "")) == "refused"
			and str(default_result.get("error", "")) == "default_profile"
			and str(default_result.get("id", "")) == Profile.DEFAULT_PROFILE
			and not bool(default_result.get("ok", true)),
			"delete.default_refused"
		):
			refuse_ok = false
	for raw_active in ["work_2", " Work_2 "]:
		var active_result: Dictionary = Profile.delete_profile(raw_active)
		if not _dcheck(
			str(active_result.get("status", "")) == "refused"
			and str(active_result.get("error", "")) == "active_profile"
			and str(active_result.get("id", "")) == CHOSEN_PROFILE
			and not bool(active_result.get("ok", true)),
			"delete.active_refused"
		):
			refuse_ok = false
	if not _dcheck(
		FileAccess.file_exists("user://profiles/default/sentinel.cfg")
		and FileAccess.get_file_as_string("user://profiles/default/sentinel.cfg")
			== "default-kept"
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/gamma")
		)
		and FileAccess.file_exists("user://delete_sentinel/keep.txt")
		and FileAccess.get_file_as_string("user://delete_sentinel/keep.txt")
			== "outside-kept"
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/work_2")
		)
		and Profile.list_profiles() == PackedStringArray(
			["default", "alpha", "beta", "gamma"]
		)
		and _snapshot_global_state() == global_before
		and FileAccess.get_file_as_string("user://profile.cfg") == pref_before,
		"delete.refused_untouched"
	):
		refuse_ok = false
	var missing_one: Dictionary = Profile.delete_profile("ghost")
	var missing_two: Dictionary = Profile.delete_profile("ghost")
	if not _dcheck(
		str(missing_one.get("status", "")) == "missing"
		and str(missing_one.get("error", "")) == ""
		and bool(missing_one.get("ok", false))
		and str(missing_two.get("status", "")) == "missing"
		and str(missing_two.get("error", "")) == ""
		and str(missing_two.get("id", "")) == "ghost",
		"delete.missing_idempotent"
	):
		refuse_ok = false
	var file_result: Dictionary = Profile.delete_profile("file_entry")
	if not _dcheck(
		str(file_result.get("status", "")) == "error"
		and str(file_result.get("error", "")) == "not_directory"
		and FileAccess.file_exists("user://profiles/file_entry"),
		"delete.not_directory"
	):
		refuse_ok = false
	_delete_flags["refuse"] = refuse_ok

	# Recursive removal of one inactive named profile, with global fixtures
	# and preference byte-identical and discovery refreshed.
	var remove_ok := true
	var remove_result: Dictionary = Profile.delete_profile(" Gamma ")
	if not _dcheck(
		str(remove_result.get("status", "")) == "removed"
		and str(remove_result.get("error", "")) == ""
		and str(remove_result.get("id", "")) == "gamma"
		and bool(remove_result.get("ok", false)),
		"delete.gamma_result"
	):
		remove_ok = false
	if not _dcheck(
		not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/gamma")
		)
		and not FileAccess.file_exists("user://profiles/gamma/settings.cfg")
		and not FileAccess.file_exists("user://profiles/gamma/nested/deep.cfg")
		and Profile.list_profiles() == PackedStringArray(
			["default", "alpha", "beta"]
		)
		and Profile.list_profiles(CHOSEN_PROFILE) == PackedStringArray(
			["default", "alpha", "beta", CHOSEN_PROFILE]
		),
		"delete.gamma_removed_refresh"
	):
		remove_ok = false
	if not _dcheck(
		_snapshot_global_state() == global_before
		and FileAccess.get_file_as_string("user://profile.cfg") == pref_before
		and FileAccess.file_exists("user://profiles/default/sentinel.cfg")
		and FileAccess.file_exists("user://delete_sentinel/keep.txt"),
		"delete.globals_pref_untouched"
	):
		remove_ok = false
	var gamma_again: Dictionary = Profile.delete_profile("gamma")
	if not _dcheck(
		str(gamma_again.get("status", "")) == "missing"
		and str(gamma_again.get("error", "")) == ""
		and bool(gamma_again.get("ok", false)),
		"delete.gamma_missing_idempotent"
	):
		remove_ok = false
	_delete_flags["remove"] = remove_ok

	# UI: active/default refusal, switching active first allows deletion,
	# Cancel-default confirmation with focus restoration, recursive delete,
	# list refresh, and preference safety.
	await process_frame
	_menu._open_profile_picker()
	await process_frame
	var pad_flag := true
	var confirm_flag := true
	var refresh_flag := true
	if not _dcheck(
		_menu._profile_overlay.visible
		and _menu._profile_delete_target == CHOSEN_PROFILE
		and _menu._profile_delete.disabled
		and _menu._profile_delete.focus_mode == Control.FOCUS_NONE
		and _menu._profile_delete_note.text
			== _menu._i18n.t("base.ui.menu.profile.delete_note.active")
		and _menu._profile_delete_label.text
			== _menu._i18n.t("base.ui.menu.profile.delete_target", {"name": CHOSEN_PROFILE}),
		"delete.ui_active_disabled"
	):
		pad_flag = false
		confirm_flag = false
	if not _dcheck(
		_menu._begin_profile_delete() == false
		and not _menu._profile_confirm_overlay.visible
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.delete.active"),
		"delete.ui_active_refused"
	):
		confirm_flag = false
	if not _dcheck(
		_menu._cycle_profile_delete_target()
		and _menu._profile_delete_target == Profile.DEFAULT_PROFILE
		and _menu._profile_delete.disabled
		and _menu._profile_delete_note.text
			== _menu._i18n.t("base.ui.menu.profile.delete_note.default")
		and _menu._begin_profile_delete() == false
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.delete.default"),
		"delete.ui_default_disabled_refused"
	):
		confirm_flag = false
	if not _dcheck(
		_menu._cycle_profile_delete_target()
		and _menu._profile_delete_target == "alpha"
		and not _menu._profile_delete.disabled
		and _menu._profile_delete.focus_mode == Control.FOCUS_ALL
		and _menu._profile_delete_note.text
			== _menu._i18n.t("base.ui.menu.profile.delete_note.ready"),
		"delete.ui_alpha_ready"
	):
		confirm_flag = false

	# Switching active to alpha blocks deletion of alpha; switching back to
	# work_2 makes alpha inactive and deletable again.
	_menu._apply_profile_selection("alpha", "base.ui.menu.profile.selected")
	await process_frame
	if not _dcheck(
		Profile.load_preference() == "alpha"
		and _menu._profile_active_id == "alpha"
		and _menu._profile_delete_target == "alpha"
		and _menu._profile_delete.disabled
		and _menu._profile_delete_note.text
			== _menu._i18n.t("base.ui.menu.profile.delete_note.active")
		and _menu._begin_profile_delete() == false
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.delete.active"),
		"delete.ui_switched_active_refused"
	):
		confirm_flag = false
	_menu._apply_profile_selection(CHOSEN_PROFILE, "base.ui.menu.profile.selected")
	await process_frame
	if not _dcheck(
		Profile.load_preference() == CHOSEN_PROFILE
		and _menu._profile_active_id == CHOSEN_PROFILE
		and _menu._profile_delete_target == "alpha"
		and not _menu._profile_delete.disabled
		and _menu._profile_delete_note.text
			== _menu._i18n.t("base.ui.menu.profile.delete_note.ready"),
		"delete.ui_switched_back_ready"
	):
		confirm_flag = false

	# i18n: new delete labels/modal copy differ EN/DE, no raw keys, bounded
	# pseudo-expanded a11y names/descriptions.
	var delete_i18n_ok := true
	_menu._apply_locale("en")
	var en_a11y: Dictionary = _menu.accessibility_snapshot()
	var en_delete_label: String = _menu._profile_delete_label.text
	var en_delete_cycle: String = _menu._profile_delete_cycle.text
	var en_delete_button: String = _menu._profile_delete.text
	var en_delete_note: String = _menu._profile_delete_note.text
	var en_confirm_cancel: String = _menu._profile_confirm_cancel.text
	var en_confirm_body: String = _menu._profile_confirm_body.text
	_menu._apply_locale("de")
	var de_a11y: Dictionary = _menu.accessibility_snapshot()
	if not _dcheck(
		_menu._profile_delete_label.text != en_delete_label
		and _menu._profile_delete_cycle.text != en_delete_cycle
		and _menu._profile_delete.text != en_delete_button
		and _menu._profile_delete_note.text != en_delete_note
		and _menu._profile_confirm_cancel.text != en_confirm_cancel
		and _menu._profile_confirm_body.text != en_confirm_body
		and str(de_a11y["profile"]["delete_cycle"]["name"])
			!= str(en_a11y["profile"]["delete_cycle"]["name"])
		and _menu._a11y_no_leak(en_a11y)
		and _menu._a11y_no_leak(de_a11y)
		and _menu._a11y_descriptions_bounded(en_a11y)
		and _menu._a11y_descriptions_bounded(de_a11y),
		"delete.i18n_bounded"
	):
		delete_i18n_ok = false
	_menu._apply_locale("en")
	_delete_flags["i18n"] = delete_i18n_ok

	# Pad focus order reaches delete target then delete; Cancel is focused by
	# default, B/Esc and Cancel restore focus to Delete without deleting.
	_menu._focus_profile_default()
	var pref_before_delete := FileAccess.get_file_as_string("user://profile.cfg")
	var globals_before_delete := _snapshot_global_state()
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	if not _dcheck(
		_menu._profile_delete_cycle.has_focus()
		and _menu._ring_target == _menu._profile_delete_cycle,
		"delete.pad_cycle_focus"
	):
		pad_flag = false
	await _tap_pad(JOY_BUTTON_DPAD_DOWN)
	if not _dcheck(
		_menu._profile_delete.has_focus()
		and _menu._ring_target == _menu._profile_delete,
		"delete.pad_delete_focus"
	):
		pad_flag = false
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	if not _dcheck(
		_menu._profile_confirm_overlay.visible
		and _menu._profile_confirm_pending == "alpha"
		and _menu._profile_confirm_cancel.has_focus()
		and _menu._ring_target == _menu._profile_confirm_cancel
		and _menu._profile_confirm_cancel.disabled == false
		and _menu._profile_confirm_delete.disabled == false
		and _menu._profile_cycle.focus_mode == Control.FOCUS_NONE
		and _menu._profile_delete.focus_mode == Control.FOCUS_NONE
		and _menu._profile_confirm_body.text.contains("alpha"),
		"delete.confirm_open_cancel_focus"
	):
		pad_flag = false
		confirm_flag = false
	await _tap_pad(JOY_BUTTON_B)
	await process_frame
	if not _dcheck(
		not _menu._profile_confirm_overlay.visible
		and _menu._profile_overlay.visible
		and _menu._profile_confirm_pending.is_empty()
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/alpha")
		)
		and _menu._profile_delete.has_focus()
		and _menu._ring_target == _menu._profile_delete
		and FileAccess.get_file_as_string("user://profile.cfg")
			== pref_before_delete,
		"delete.pad_b_cancel"
	):
		pad_flag = false
		confirm_flag = false
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	await _tap_pad(JOY_BUTTON_DPAD_RIGHT)
	if not _dcheck(
		_menu._profile_confirm_delete.has_focus()
		and _menu._ring_target == _menu._profile_confirm_delete,
		"delete.pad_confirm_focus"
	):
		pad_flag = false
	await _tap_pad(JOY_BUTTON_DPAD_LEFT)
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	if not _dcheck(
		not _menu._profile_confirm_overlay.visible
		and _menu._profile_overlay.visible
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/alpha")
		)
		and _menu._profile_delete.has_focus()
		and _menu._ring_target == _menu._profile_delete
		and _menu._profile_names.has("alpha"),
		"delete.pad_cancel_button"
	):
		pad_flag = false
		confirm_flag = false

	# Confirm deletes only alpha recursively, refreshes the list, leaves the
	# preference and global fixtures untouched, and never selects it.
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	await _tap_pad(JOY_BUTTON_DPAD_RIGHT)
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	if not _dcheck(
		not _menu._profile_confirm_overlay.visible
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/alpha")
		)
		and not FileAccess.file_exists("user://profiles/alpha/settings.cfg")
		and _menu._profile_active_id == CHOSEN_PROFILE
		and Profile.active_profile() == CHOSEN_PROFILE
		and Profile.load_preference() == CHOSEN_PROFILE
		and FileAccess.get_file_as_string("user://profile.cfg")
			== pref_before_delete
		and FileAccess.file_exists("user://profile.cfg")
		and not FileAccess.file_exists("user://profile.cfg.tmp")
		and _menu._settings_path == "user://profiles/work_2/settings.cfg"
		and Design.button_label(_menu._profile_button) == "Profile: work_2"
		and _menu._profile_active_label.text.contains(CHOSEN_PROFILE)
		and _menu._profile_delete_target == Profile.DEFAULT_PROFILE
		and _menu._profile_delete.disabled
		and _menu._profile_delete_note.text
			== _menu._i18n.t("base.ui.menu.profile.delete_note.default")
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.deleted", {"name": "alpha"}),
		"delete.confirm_removes_keeps_active"
	):
		confirm_flag = false
		refresh_flag = false
	if not _dcheck(
		_menu._profile_names == PackedStringArray(
			["default", "beta", CHOSEN_PROFILE]
		)
		and Profile.list_profiles(CHOSEN_PROFILE) == PackedStringArray(
			["default", "beta", CHOSEN_PROFILE]
		)
		and not _menu._profile_list_label.text.contains("alpha")
		and _menu._profile_list_label.text.contains("beta")
		and _menu._profile_list_label.text.contains(CHOSEN_PROFILE)
		and _menu._profile_delete_cycle.has_focus()
		and _menu._ring_target == _menu._profile_delete_cycle
		and _snapshot_global_state() == globals_before_delete,
		"delete.refresh_focus_globals"
	):
		refresh_flag = false
		pad_flag = false

	# Closing and reopening the picker shows the refreshed list and keeps the
	# active profile valid; locked overrides disable/refuse deletion.
	await _tap_pad(JOY_BUTTON_B)
	await process_frame
	var closed_ok: bool = (
		not _menu._profile_overlay.visible
		and _menu._profile_button.has_focus()
	)
	await _tap_pad(JOY_BUTTON_A)
	await process_frame
	closed_ok = closed_ok and (
		_menu._profile_overlay.visible
		and _menu._profile_active_id == CHOSEN_PROFILE
		and _menu._profile_delete_target == CHOSEN_PROFILE
		and _menu._profile_delete.disabled
		and not _menu._profile_list_label.text.contains("alpha")
	)
	if not _dcheck(closed_ok, "delete.reopen_refreshed"):
		refresh_flag = false
		pad_flag = false
	_menu._profile_locked = true
	_menu._profile_locked_source = "--profile"
	_menu._refresh_profile_overlay()
	var locked_delete_ok: bool = (
		_menu._profile_delete.disabled
		and _menu._profile_delete_cycle.disabled
		and _menu._profile_delete.focus_mode == Control.FOCUS_NONE
		and _menu._profile_delete_cycle.focus_mode == Control.FOCUS_NONE
		and _menu._cycle_profile_delete_target() == false
		and _menu._begin_profile_delete() == false
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.locked", {"source": "--profile"})
	)
	_menu._profile_locked = false
	_menu._profile_locked_source = ""
	_menu._refresh_profile_overlay()
	_menu._set_profile_status("")
	if not _dcheck(locked_delete_ok, "delete.locked_refused"):
		confirm_flag = false

	# 150% UI scale keeps the new controls inside the scrollable profile panel.
	var window: Window = _menu.get_window()
	var original_size: Vector2i = window.size
	window.size = Vector2i(1280, 720)
	MenuSettings.apply_ui_scale(1.5)
	await process_frame
	await process_frame
	var viewport: Vector2 = _menu.get_viewport_rect().size
	var panel: Control = _menu._profile_overlay.find_child("ProfilePanel", true, false)
	var scroll: Control = _menu._profile_overlay.find_child("ProfileScroll", true, false)
	var layout_ok: bool = (
		panel != null
		and scroll != null
		and panel.get_combined_minimum_size().x <= viewport.x + 0.5
		and scroll.get_global_rect().end.x <= viewport.x + 0.5
		and scroll.get_global_rect().end.y <= viewport.y + 0.5
	)
	if not _dcheck(layout_ok, "delete.layout_150"):
		pad_flag = false
	MenuSettings.apply_ui_scale(1.0)
	window.size = original_size
	await process_frame

	# Nested symlinks inside a profile are unlinked, never traversed: deleting
	# the profile removes its own files and links but leaves external targets.
	var symlink_profile := "symlink_profile"
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/" + symlink_profile)
	)
	_write_text("user://profiles/" + symlink_profile + "/own.cfg", "profile-own")
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://delete_symlink_dir")
	)
	_write_text("user://delete_symlink_dir/important.txt", "external-kept")
	_write_text("user://delete_symlink_file.txt", "external-file-kept")
	var symlink_profile_abs := ProjectSettings.globalize_path(
		"user://profiles/" + symlink_profile
	)
	var symlink_dir := DirAccess.open(symlink_profile_abs)
	var symlink_ok := symlink_dir != null
	if symlink_ok:
		symlink_ok = (
			symlink_dir.create_link(
				ProjectSettings.globalize_path("user://delete_symlink_dir"),
				symlink_profile_abs.path_join("linkout")
			) == OK
			and symlink_dir.create_link(
				ProjectSettings.globalize_path("user://delete_symlink_file.txt"),
				symlink_profile_abs.path_join("filelink")
			) == OK
		)
	var symlink_result: Dictionary = Profile.delete_profile(symlink_profile)
	if not _dcheck(
		symlink_ok
		and str(symlink_result.get("status", "")) == "removed"
		and not DirAccess.dir_exists_absolute(symlink_profile_abs)
		and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://delete_symlink_dir")
		)
		and FileAccess.file_exists("user://delete_symlink_dir/important.txt")
		and FileAccess.get_file_as_string("user://delete_symlink_dir/important.txt")
			== "external-kept"
		and FileAccess.file_exists("user://delete_symlink_file.txt")
		and FileAccess.get_file_as_string("user://delete_symlink_file.txt")
			== "external-file-kept",
		"delete.nested_symlink_external_untouched"
	):
		refresh_flag = false
	_remove_tree("user://delete_symlink_dir")
	_remove_tree("user://delete_symlink_file.txt")
	_menu._close_profile_picker()
	_delete_flags["confirm"] = confirm_flag
	_delete_flags["pad"] = pad_flag
	_delete_flags["refresh"] = refresh_flag


func _run_restart() -> void:
	var expected := _argument("--expect", "")
	if not _check(Profile.load_preference() == expected, "restart_pref"):
		return
	_menu = load("res://main_menu.tscn").instantiate()
	root.add_child(_menu)
	current_scene = _menu
	await process_frame
	await process_frame
	await process_frame
	var ok: bool = (
		Profile.active_profile() == expected
		and _menu._profile_active_id == expected
		and not _menu._profile_locked
		and Design.button_label(_menu._profile_button) == "Profile: " + expected
		and _menu._settings_path == "user://profiles/%s/settings.cfg" % expected
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + expected)
		)
	)
	_menu._open_profile_picker()
	await process_frame
	ok = ok and (
		_menu._profile_overlay.visible
		and _menu._profile_active_label.text.contains(expected)
		and Design.button_label(_menu._profile_button).contains(expected)
	)
	_check(ok, "restart_menu")


func _run_override(use_env: bool) -> void:
	var expected := _argument("--expect", "")
	var source := "TOWNSMITH_PROFILE" if use_env else "--profile"
	var persisted_before := FileAccess.get_file_as_string("user://profile.cfg")
	var state_before := _snapshot_state()
	_menu = load("res://main_menu.tscn").instantiate()
	root.add_child(_menu)
	current_scene = _menu
	await process_frame
	await process_frame
	await process_frame
	var locked_ok: bool = (
		Profile.load_preference() == CHOSEN_PROFILE
		and Profile.active_profile() == expected
		and Profile.override_source(
			OS.get_cmdline_user_args(), OS.get_environment("TOWNSMITH_PROFILE")
		) == source
		and _menu._profile_active_id == expected
		and _menu._profile_locked
		and _menu._profile_locked_source == source
		and Design.button_label(_menu._profile_button) == "Profile: " + expected
		and _menu._profile_hint_text().contains(source)
		and _menu._settings_path == "user://profiles/%s/settings.cfg" % expected
	)
	_menu._open_profile_picker()
	await process_frame
	locked_ok = locked_ok and (
		_menu._profile_overlay.visible
		and _menu._profile_locked_label.visible
		and _menu._profile_locked_label.text.contains(source)
		and _menu._profile_cycle.disabled
		and _menu._profile_cycle.focus_mode == Control.FOCUS_NONE
		and _menu._profile_name.editable == false
		and _menu._profile_create.disabled
		and _menu._profile_close.has_focus()
		and _menu._ring_target == _menu._profile_close
	)
	var cycle_refused: bool = _menu._cycle_profile() == false
	_menu._profile_name.text = "overwrite_attempt"
	var create_refused: bool = _menu._on_profile_create() == false
	locked_ok = locked_ok and (
		cycle_refused
		and create_refused
		and _menu._profile_status.text
			== _menu._i18n.t("base.ui.menu.profile.error.locked", {"source": source})
		and Profile.load_preference() == CHOSEN_PROFILE
		and FileAccess.get_file_as_string("user://profile.cfg") == persisted_before
		and _snapshot_state() == state_before
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path("user://profiles/" + expected)
		)
	)
	await _tap_pad(JOY_BUTTON_B)
	await process_frame
	locked_ok = locked_ok and (
		not _menu._profile_overlay.visible
		and _menu._profile_button.has_focus()
	)
	_check(locked_ok, "override_locked")


func check_show(ok: bool) -> void:
	_flags["show"] = ok
	_check(ok, "show")


func check_cycle(ok: bool) -> void:
	_flags["cycle"] = ok
	_check(ok, "cycle")


func check_create(ok: bool) -> void:
	_flags["create"] = ok
	_check(ok, "create")


func check_sanitize(ok: bool) -> void:
	_flags["sanitize"] = ok
	_check(ok, "sanitize")


func check_persist(ok: bool) -> void:
	_flags["persist"] = ok
	_check(ok, "persist")


func check_override(ok: bool) -> void:
	_flags["override"] = ok
	_check(ok, "override")


func check_isolated(ok: bool) -> void:
	_flags["isolated"] = ok
	_check(ok, "isolated")


func check_pad(ok: bool) -> void:
	_flags["pad"] = ok
	_check(ok, "pad")


func check_i18n(ok: bool) -> void:
	_flags["i18n"] = ok
	_check(ok, "i18n")


func _seed_fixtures() -> void:
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/alpha")
	)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/beta")
	)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://profiles/IgnoreMe")
	)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://world_placement/slots")
	)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("user://blueprints/library")
	)
	_write_text("user://profiles/ignore_file", "not a directory")
	_write_text(
		"user://profiles/alpha/settings.cfg",
		"[settings]\nversion = 1\n[audio]\nmaster_volume = 55\nmuted = false\n[ui]\nlanguage = \"en\"\n"
	)
	_write_text(
		"user://settings.cfg",
		"[settings]\nversion = 1\n[audio]\nmaster_volume = 30\nmuted = false\n[ui]\nlanguage = \"en\"\n"
	)
	_write_text("user://world_placement/slots/slot-1.json", "{\"format_version\":1}")
	_write_text("user://blueprints/library/fixture.tsbp", "TSBP-FIXTURE-BYTES")


func _snapshot_state() -> Dictionary:
	var result := {}
	for root_path in [
		"user://settings.cfg",
		"user://input_bindings.cfg",
		"user://editor_prefs.cfg",
		"user://onboarding.cfg",
		"user://profiles",
		"user://world_placement",
		"user://blueprints",
	]:
		_collect_snapshot(root_path, result)
	return result


func _snapshot_global_state() -> Dictionary:
	var result := {}
	for root_path in [
		"user://settings.cfg",
		"user://world_placement",
		"user://blueprints",
	]:
		_collect_snapshot(root_path, result)
	return result


func _collect_snapshot(path: String, out: Dictionary) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		out[path] = FileAccess.get_file_as_string(path)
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
			if dir.current_is_dir():
				_collect_snapshot(child, out)
			elif FileAccess.file_exists(child):
				out[child] = FileAccess.get_file_as_string(child)
		entry = dir.get_next()
	dir.list_dir_end()


func _write_text(path: String, text: String) -> bool:
	var absolute := ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _remove_tree(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(absolute)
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
			var child := absolute.path_join(entry)
			if dir.current_is_dir():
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
			if dir.current_is_dir():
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
