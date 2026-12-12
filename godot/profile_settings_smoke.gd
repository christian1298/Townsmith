extends SceneTree

## Headless contract for per-profile settings storage (docs/102).
##
## Asserts the profile resolver, the legacy `default` paths, the named-profile
## path layout, lazy directory creation, and that a named save leaves the
## legacy files and their values untouched. The shell wrapper runs this script
## once per argument scenario (`--profile`, env, invalid id) and twice for the
## restart round-trip.
##
## Run it with:
##   godot --headless --path godot --script res://profile_settings_smoke.gd
##   godot --headless --path godot --script res://profile_settings_smoke.gd \
##     -- --profile Work_1 --expect work_1

const Profile = preload("res://profile.gd")
const MenuSettings = preload("res://menu_settings.gd")
const InputBindings = preload("res://input_bindings.gd")

## Fixed ids used by the in-process isolation and restart checks.
const SMOKE_PROFILE := "profilesmoke"
const LONG_ID := "abcdefghijklmnopqrstuvwxyz0123456"  # 33 characters

var _checks := 0
var _status := "ok"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var expected := Profile.sanitize(_arg_value(args, "--expect", Profile.DEFAULT_PROFILE))
	var phase := _arg_value(args, "--phase", "")

	var active_ok := _check(Profile.active_profile() == expected, "active_profile")
	var sanitize_ok := _run_sanitize_checks()
	var default_ok := _run_default_checks(expected)
	var legacy_before := {
		"settings": _snapshot(Profile.LEGACY_SETTINGS_PATH),
		"bindings": _snapshot(Profile.LEGACY_INPUT_BINDINGS_PATH),
		"state": MenuSettings.load_from(Profile.LEGACY_SETTINGS_PATH),
	}
	var isolate_ok := _run_isolation_checks(legacy_before)
	var persist_ok := false
	if phase == "save":
		persist_ok = _run_restart_save(expected, legacy_before)
	elif phase == "load":
		persist_ok = _run_restart_load(expected, legacy_before)
	else:
		persist_ok = _run_in_process_roundtrip(legacy_before)

	_remove_tree(Profile.PROFILE_ROOT.path_join(SMOKE_PROFILE))
	if phase == "load":
		_remove_tree(Profile.PROFILE_ROOT.path_join(expected))

	var ok := (
		active_ok
		and sanitize_ok
		and default_ok
		and isolate_ok
		and persist_ok
		and _status == "ok"
	)
	if not ok:
		print("PROFILE_SETTINGS status=error checks=%d problem=%s" % [_checks, _status])
		quit(1)
		return
	if phase == "save":
		print("PROFILE_SETTINGS_SAVE status=ok checks=%d profile=%s" % [_checks, expected])
	else:
		print(
			"PROFILE_SETTINGS status=ok checks=%d "
			% _checks
			+ "default=1 legacy=1 isolate=1 sanitize=1 persist=1"
		)
	quit(0)


## Lowercase ids stay, mixed case lowercases, and every malformed value falls
## back to `default`. The flag beats the environment variable.
func _run_sanitize_checks() -> bool:
	var ok := true
	ok = _check(Profile.sanitize("Work_1") == "work_1", "sanitize_case") and ok
	ok = _check(Profile.sanitize("A-b_9") == "a-b_9", "sanitize_charset") and ok
	ok = _check(Profile.sanitize("default") == "default", "sanitize_default") and ok
	ok = _check(Profile.sanitize("../evil") == "default", "sanitize_traversal") and ok
	ok = _check(Profile.sanitize("bad space") == "default", "sanitize_space") and ok
	ok = _check(Profile.sanitize("") == "default", "sanitize_empty") and ok
	ok = _check(Profile.sanitize(LONG_ID) == "default", "sanitize_long") and ok
	ok = _check(Profile.sanitize(null) == "default", "sanitize_null") and ok
	ok = _check(Profile.sanitize(7) == "default", "sanitize_type") and ok

	ok = _check(
		Profile.parse_profile_id(["--profile", "Work_1"], "") == "work_1",
		"parse_flag"
	) and ok
	ok = _check(
		Profile.parse_profile_id(["--profile=Work_1"], "") == "work_1",
		"parse_equals"
	) and ok
	ok = _check(
		Profile.parse_profile_id([], "Env_2") == "env_2",
		"parse_env"
	) and ok
	ok = _check(
		Profile.parse_profile_id(["--profile", "Work_1"], "Env_2") == "work_1",
		"parse_flag_wins"
	) and ok
	ok = _check(
		Profile.parse_profile_id(["--profile", "../evil"], "Env_2") == "default",
		"parse_invalid"
	) and ok
	ok = _check(
		Profile.parse_profile_id(["--profile"], "Env_2") == "default",
		"parse_missing_value"
	) and ok
	return ok


## `default` is exactly the three legacy paths; a name maps under profiles/.
func _run_default_checks(expected: String) -> bool:
	var ok := true
	var active_paths := Profile.profile_paths(expected)
	ok = _check(
		MenuSettings.active_settings_path() == str(active_paths["settings"]),
		"active_settings_path"
	) and ok
	ok = _check(
		MenuSettings.active_editor_prefs_path() == str(active_paths["editor_prefs"]),
		"active_editor_prefs_path"
	) and ok
	var legacy := Profile.profile_paths("default")
	ok = _check(
		str(legacy["settings"]) == "user://settings.cfg"
		and str(legacy["input_bindings"]) == "user://input_bindings.cfg"
		and str(legacy["editor_prefs"]) == "user://editor_prefs.cfg"
		and str(legacy["onboarding"]) == "user://onboarding.cfg",
		"default_paths"
	) and ok
	var named := Profile.profile_paths("Work_1")
	ok = _check(
		str(named["settings"]) == "user://profiles/work_1/settings.cfg"
		and str(named["input_bindings"]) == "user://profiles/work_1/input_bindings.cfg"
		and str(named["editor_prefs"]) == "user://profiles/work_1/editor_prefs.cfg"
		and str(named["onboarding"]) == "user://profiles/work_1/onboarding.cfg",
		"named_paths"
	) and ok
	var invalid := Profile.profile_paths("../evil")
	ok = _check(
		str(invalid["settings"]) == "user://settings.cfg"
		and str(invalid["input_bindings"]) == "user://input_bindings.cfg"
		and str(invalid["editor_prefs"]) == "user://editor_prefs.cfg"
		and str(invalid["onboarding"]) == "user://onboarding.cfg",
		"invalid_paths"
	) and ok
	return ok


## Saving a named profile creates only its own directory on first write and
## leaves the legacy files and their loaded values byte-identical.
func _run_isolation_checks(legacy_before: Dictionary) -> bool:
	var ok := true
	var profile_dir := Profile.PROFILE_ROOT.path_join(SMOKE_PROFILE)
	var paths := Profile.profile_paths(SMOKE_PROFILE)
	_remove_tree(profile_dir)
	ok = _check(not DirAccess.dir_exists_absolute(profile_dir), "isolate_clean_start") and ok
	var named_defaults := MenuSettings.load_from(str(paths["settings"]))
	InputBindings.load_bindings(str(paths["input_bindings"]))
	ok = _check(not DirAccess.dir_exists_absolute(profile_dir), "isolate_load_lazy") and ok
	ok = _check(not bool(named_defaults["loaded"]), "isolate_named_defaults") and ok
	ok = _check(int(named_defaults["volume"]) == MenuSettings.DEFAULT_VOLUME, "isolate_default_volume") and ok

	ok = _check(
		MenuSettings.save_to(
			str(paths["settings"]), 42, true, "borderless", false, 60, 1.25,
			1.5, true, "deuteranopia", 300, true, "de", "population", "off"
		) == OK,
		"isolate_save_settings"
	) and ok
	InputBindings.set_scheme("arrows")
	ok = _check(
		InputBindings.save_bindings(str(paths["input_bindings"])) == OK,
		"isolate_save_bindings"
	) and ok
	ok = _check(DirAccess.dir_exists_absolute(profile_dir), "isolate_dir") and ok
	ok = _check(FileAccess.file_exists(str(paths["settings"])), "isolate_settings_file") and ok
	ok = _check(
		FileAccess.file_exists(str(paths["input_bindings"])),
		"isolate_bindings_file"
	) and ok
	ok = _check(
		not FileAccess.file_exists(str(paths["editor_prefs"])),
		"isolate_no_editor_prefs"
	) and ok

	ok = _check(
		_snapshot(Profile.LEGACY_SETTINGS_PATH) == legacy_before["settings"],
		"isolate_legacy_settings"
	) and ok
	ok = _check(
		_snapshot(Profile.LEGACY_INPUT_BINDINGS_PATH) == legacy_before["bindings"],
		"isolate_legacy_bindings"
	) and ok
	ok = _check(
		MenuSettings.load_from(Profile.LEGACY_SETTINGS_PATH) == legacy_before["state"],
		"isolate_default_values"
	) and ok
	ok = _check(
		Profile.LEGACY_EDITOR_PREFS_PATH == "user://editor_prefs.cfg",
		"isolate_legacy_editor"
	) and ok
	return ok


## Save and reload a named profile in one process.
func _run_in_process_roundtrip(legacy_before: Dictionary) -> bool:
	var paths := Profile.profile_paths(SMOKE_PROFILE)
	var loaded := MenuSettings.load_from(str(paths["settings"]))
	var ok := true
	ok = _check(bool(loaded["loaded"]), "roundtrip_loaded") and ok
	ok = _check(int(loaded["volume"]) == 42, "roundtrip_volume") and ok
	ok = _check(bool(loaded["muted"]), "roundtrip_muted") and ok
	ok = _check(str(loaded["window_mode"]) == "borderless", "roundtrip_window") and ok
	ok = _check(str(loaded["slot_sort"]) == "population", "roundtrip_sort") and ok
	ok = _check(str(loaded["language"]) == "de", "roundtrip_language") and ok
	ok = _check(InputBindings.load_bindings(str(paths["input_bindings"])) == "arrows", "roundtrip_bindings") and ok
	ok = _check(
		_snapshot(Profile.LEGACY_SETTINGS_PATH) == legacy_before["settings"]
		and _snapshot(Profile.LEGACY_INPUT_BINDINGS_PATH) == legacy_before["bindings"],
		"roundtrip_legacy"
	) and ok
	return ok


## First half of the restart check: the named profile is empty before Save.
func _run_restart_save(expected: String, legacy_before: Dictionary) -> bool:
	var ok := true
	ok = _check(expected != Profile.DEFAULT_PROFILE, "restart_named") and ok
	if expected == Profile.DEFAULT_PROFILE:
		return ok
	var profile_dir := Profile.PROFILE_ROOT.path_join(expected)
	var paths := Profile.profile_paths(expected)
	_remove_tree(profile_dir)
	ok = _check(not DirAccess.dir_exists_absolute(profile_dir), "restart_clean_start") and ok
	ok = _check(
		MenuSettings.save_to(str(paths["settings"]), 23, false, "fullscreen") == OK,
		"restart_save_settings"
	) and ok
	InputBindings.set_scheme("arrows")
	ok = _check(
		InputBindings.save_bindings(str(paths["input_bindings"])) == OK,
		"restart_save_bindings"
	) and ok
	ok = _check(DirAccess.dir_exists_absolute(profile_dir), "restart_dir") and ok
	ok = _check(
		_snapshot(Profile.LEGACY_SETTINGS_PATH) == legacy_before["settings"]
		and _snapshot(Profile.LEGACY_INPUT_BINDINGS_PATH) == legacy_before["bindings"],
		"restart_legacy"
	) and ok
	return ok


## Second half, in a fresh process: the values survive the restart, and the
## default profile is still unchanged.
func _run_restart_load(expected: String, legacy_before: Dictionary) -> bool:
	var ok := true
	ok = _check(expected != Profile.DEFAULT_PROFILE, "restart_load_named") and ok
	if expected == Profile.DEFAULT_PROFILE:
		return ok
	var paths := Profile.profile_paths(expected)
	var loaded := MenuSettings.load_from(str(paths["settings"]))
	ok = _check(bool(loaded["loaded"]), "restart_loaded") and ok
	ok = _check(int(loaded["volume"]) == 23, "restart_volume") and ok
	ok = _check(not bool(loaded["muted"]), "restart_muted") and ok
	ok = _check(str(loaded["window_mode"]) == "fullscreen", "restart_window") and ok
	ok = _check(InputBindings.load_bindings(str(paths["input_bindings"])) == "arrows", "restart_bindings") and ok
	ok = _check(
		MenuSettings.load_from(Profile.LEGACY_SETTINGS_PATH) == legacy_before["state"],
		"restart_default_values"
	) and ok
	return ok


func _check(condition: bool, problem: String) -> bool:
	_checks += 1
	if condition:
		return true
	if _status == "ok":
		_status = problem
	return false


func _arg_value(args, name: String, fallback: String) -> String:
	var index := 0
	while index < args.size():
		var arg := str(args[index])
		if arg == name:
			return str(args[index + 1]) if index + 1 < args.size() else fallback
		if arg.begins_with(name + "="):
			return arg.substr(name.length() + 1)
		index += 1
	return fallback


func _snapshot(path: String) -> Dictionary:
	var exists := FileAccess.file_exists(path)
	return {
		"exists": exists,
		"text": FileAccess.get_file_as_string(path) if exists else "",
	}


func _remove_tree(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(absolute):
		return
	var dir := DirAccess.open(absolute)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := absolute.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute)
