extends RefCounted

## Per-profile settings storage (docs/102).
##
## The active profile id comes from the `--profile <id>` user argument first,
## then the `TOWNSMITH_PROFILE` environment variable, then the persisted
## main-menu preference (`user://profile.cfg`), then `default`:
##
##     godot --path godot -- --profile work
##     TOWNSMITH_PROFILE=work godot --path godot
##
## The main-menu profile picker writes only `user://profile.cfg`; explicit CLI
## or environment overrides still win and the picker shows them as locked.
## Selecting or creating a profile never copies or rewrites settings, saves,
## or blueprints. Deleting removes only that named profile folder, and renaming
## atomically moves only that folder (never default legacy files, saves,
## blueprints, slots, or other profiles). Ids sanitize to `[a-z0-9_-]{1,32}`
## and are lowercased;
## anything else falls back to `default`. `Work_1` becomes `work_1`, while
## `../evil`, an empty string, or a 33-character id becomes `default`.
##
## `default` keeps the legacy paths byte-for-byte:
##
##     user://settings.cfg
##     user://input_bindings.cfg
##     user://editor_prefs.cfg
##     user://editor_recent_materials.cfg
##     user://onboarding.cfg
##     user://policy_presets.cfg
##     user://notifications.cfg
##     user://advisor_history.cfg
##
## A named profile maps each file under one directory:
##
##     user://profiles/<id>/settings.cfg
##     user://profiles/<id>/input_bindings.cfg
##     user://profiles/<id>/editor_prefs.cfg
##     user://profiles/<id>/editor_recent_materials.cfg
##     user://profiles/<id>/onboarding.cfg
##     user://profiles/<id>/policy_presets.cfg
##     user://profiles/<id>/notifications.cfg
##     user://profiles/<id>/advisor_history.cfg
##
## An existing install is never copied or moved: its `user://settings.cfg` is
## the `default` profile. A named profile starts from the built-in defaults
## because its files do not exist yet. Directories are created lazily by the
## save paths, never by a load.

const DEFAULT_PROFILE := "default"
const MAX_LENGTH := 32
const PROFILE_ROOT := "user://profiles"
const LEGACY_SETTINGS_PATH := "user://settings.cfg"
const LEGACY_INPUT_BINDINGS_PATH := "user://input_bindings.cfg"
const LEGACY_EDITOR_PREFS_PATH := "user://editor_prefs.cfg"
## Dedicated versioned editor recently-used-material list (docs/98 §13b).
const LEGACY_EDITOR_RECENT_MATERIALS_PATH := "user://editor_recent_materials.cfg"
const LEGACY_ONBOARDING_PATH := "user://onboarding.cfg"
const LEGACY_POLICY_PRESETS_PATH := "user://policy_presets.cfg"
const LEGACY_NOTIFICATIONS_PATH := "user://notifications.cfg"
const LEGACY_ADVISOR_HISTORY_PATH := "user://advisor_history.cfg"
## User-level preference written by the main-menu profile picker. It is global
## (not under the per-profile root) and is ignored while `--profile` or a
## non-empty `TOWNSMITH_PROFILE` explicitly fixes the profile.
const PREFERENCE_PATH := "user://profile.cfg"
const PREFERENCE_VERSION := 1


## Lowercase and validate a raw id. Non-strings, empty ids, ids longer than
## `MAX_LENGTH`, and any character outside `a-z`, `0-9`, `_`, `-` are
## `default`; nothing is trimmed or coerced.
static func sanitize(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return DEFAULT_PROFILE
	var value := str(raw).to_lower()
	if value.is_empty() or value.length() > MAX_LENGTH:
		return DEFAULT_PROFILE
	for index in value.length():
		var code := value.unicode_at(index)
		var allowed := (
			(code >= 97 and code <= 122)
			or (code >= 48 and code <= 57)
			or code == 95
			or code == 45
		)
		if not allowed:
			return DEFAULT_PROFILE
	return value


## Pick the id out of an argument list. `--profile <id>` and `--profile=<id>`
## are accepted; the first occurrence wins. When the flag is absent, `env_value`
## (normally `TOWNSMITH_PROFILE`) is used. The result is always sanitized.
static func parse_profile_id(args, env_value = "") -> String:
	var candidate = null
	var index := 0
	var count: int = args.size() if args != null else 0
	while index < count:
		var arg := str(args[index])
		if arg == "--profile":
			candidate = str(args[index + 1]) if index + 1 < count else ""
			break
		if arg.begins_with("--profile="):
			candidate = arg.substr("--profile=".length())
			break
		index += 1
	if candidate == null:
		candidate = env_value
	return sanitize(candidate)


## Whether an explicit launch override is present. A flag is an override even
## when its value is missing or invalid; an empty environment variable means
## "not set" so a starter script can clear it without overriding the menu.
static func has_override(args, env_value = "") -> bool:
	if args != null:
		for raw in args:
			var arg := str(raw)
			if arg == "--profile" or arg.begins_with("--profile="):
				return true
	return typeof(env_value) == TYPE_STRING and not str(env_value).is_empty()


## Which launch mechanism fixes the profile: `--profile`, `TOWNSMITH_PROFILE`,
## or `""` when the menu preference may be used.
static func override_source(args, env_value = "") -> String:
	if args != null:
		for raw in args:
			var arg := str(raw)
			if arg == "--profile" or arg.begins_with("--profile="):
				return "--profile"
	if typeof(env_value) == TYPE_STRING and not str(env_value).is_empty():
		return "TOWNSMITH_PROFILE"
	return ""


## Pure resolver used by `resolve()` and the headless smoke. Explicit launch
## inputs win; otherwise the persisted preference is sanitized.
static func resolve_with(args, env_value, persisted) -> String:
	if has_override(args, env_value):
		return parse_profile_id(args, env_value)
	return sanitize(persisted)


## The live id for this process. User args are the args after `--`, which is
## how every Townsmith smoke and launcher forwards them.
static func resolve() -> String:
	return resolve_with(
		OS.get_cmdline_user_args(),
		OS.get_environment("TOWNSMITH_PROFILE"),
		load_preference()
	)


## Sanitized active id (`default` when unset).
static func active_profile() -> String:
	return resolve()


## Lowercase/validate a raw id for profile creation. Unlike `sanitize`, an
## empty, over-long, or invalid name returns `""` so a picker can report an
## error instead of silently selecting `default`. Outer whitespace is trimmed
## before the shared `[a-z0-9_-]{1,32}` rule is applied.
static func normalize_new(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return ""
	var value := str(raw).strip_edges().to_lower()
	if value.is_empty() or value.length() > MAX_LENGTH:
		return ""
	for index in value.length():
		var code := value.unicode_at(index)
		var allowed := (
			(code >= 97 and code <= 122)
			or (code >= 48 and code <= 57)
			or code == 95
			or code == 45
		)
		if not allowed:
			return ""
	return value


## Existing local profiles: `default` first, then valid lowercase directories
## under `user://profiles/<id>` sorted ascending. `include` adds the currently
## active id even before its directory exists (a profile folder is created
## lazily on the first save). Discovery reads the directory on every call, so a
## delete is reflected immediately. No directory or file is created by
## discovery.
static func list_profiles(include := "") -> PackedStringArray:
	var names: Array[String] = [DEFAULT_PROFILE]
	var seen := {DEFAULT_PROFILE: true}
	var root_abs := ProjectSettings.globalize_path(PROFILE_ROOT)
	if DirAccess.dir_exists_absolute(root_abs):
		var dir := DirAccess.open(root_abs)
		if dir != null:
			dir.list_dir_begin()
			var entry := dir.get_next()
			while not entry.is_empty():
				if (
					not entry.begins_with(".")
					and dir.current_is_dir()
					and not dir.is_link(root_abs.path_join(entry))
					and entry != DEFAULT_PROFILE
					and normalize_new(entry) == entry
					and not seen.has(entry)
				):
					seen[entry] = true
					names.append(entry)
				entry = dir.get_next()
			dir.list_dir_end()
	var active_id := normalize_new(include)
	if not active_id.is_empty() and not seen.has(active_id):
		seen[active_id] = true
		names.append(active_id)
	var tail: Array = names.slice(1)
	tail.sort()
	var ordered := PackedStringArray([DEFAULT_PROFILE])
	for name in tail:
		ordered.append(str(name))
	return ordered


## Whether `absolute` itself is a symbolic link (never follows it). Used to
## keep profile discovery, deletion, and rename inside `user://profiles/<id>`.
static func _is_symlink_path(absolute: String) -> bool:
	if absolute.is_empty():
		return false
	var clean := absolute.simplify_path()
	var parent := clean.get_base_dir()
	if parent.is_empty():
		return false
	var dir := DirAccess.open(parent)
	if dir == null:
		return false
	return dir.is_link(clean)


## Read the persisted menu preference. A missing, unreadable, malformed,
## wrong-version, or invalid file falls back to `default` and never aborts.
static func load_preference(path := PREFERENCE_PATH) -> String:
	if path.is_empty() or not FileAccess.file_exists(path):
		return DEFAULT_PROFILE
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return DEFAULT_PROFILE
	var version := int(config.get_value("profile", "version", PREFERENCE_VERSION))
	if version != PREFERENCE_VERSION:
		return DEFAULT_PROFILE
	return sanitize(config.get_value("profile", "active", DEFAULT_PROFILE))


## Persist the selected profile id atomically through `<path>.tmp`. Only the
## user-level preference changes; no per-profile settings, save, or blueprint
## file is copied or rewritten. Returns the ConfigFile/DirAccess error.
static func save_preference(raw, path := PREFERENCE_PATH) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var absolute := ProjectSettings.globalize_path(path)
	var base_dir := absolute.get_base_dir()
	if not base_dir.is_empty() and not DirAccess.dir_exists_absolute(base_dir):
		var dir_error := DirAccess.make_dir_recursive_absolute(base_dir)
		if dir_error != OK:
			return dir_error
	var temp := absolute + ".tmp"
	var config := ConfigFile.new()
	config.set_value("profile", "version", PREFERENCE_VERSION)
	config.set_value("profile", "active", sanitize(raw))
	var error := config.save(temp)
	if error != OK:
		if FileAccess.file_exists(temp):
			DirAccess.remove_absolute(temp)
		return error
	var renamed := DirAccess.rename_absolute(temp, absolute)
	if renamed != OK:
		if FileAccess.file_exists(absolute):
			DirAccess.remove_absolute(absolute)
		renamed = DirAccess.rename_absolute(temp, absolute)
	if renamed != OK and FileAccess.file_exists(temp):
		DirAccess.remove_absolute(temp)
	return renamed


## The persistence paths for `id`. The id is sanitized first, so an invalid id
## returns the `default` paths. Keys: `settings`, `input_bindings`,
## `editor_prefs`, `recent_materials`, `onboarding`, `policy_presets`,
## `notifications`, and `advisor_history`.
static func profile_paths(id) -> Dictionary:
	var profile := sanitize(id)
	if profile == DEFAULT_PROFILE:
		return {
			"settings": LEGACY_SETTINGS_PATH,
			"input_bindings": LEGACY_INPUT_BINDINGS_PATH,
			"editor_prefs": LEGACY_EDITOR_PREFS_PATH,
			"recent_materials": LEGACY_EDITOR_RECENT_MATERIALS_PATH,
			"onboarding": LEGACY_ONBOARDING_PATH,
			"policy_presets": LEGACY_POLICY_PRESETS_PATH,
			"notifications": LEGACY_NOTIFICATIONS_PATH,
			"advisor_history": LEGACY_ADVISOR_HISTORY_PATH,
		}
	var root := PROFILE_ROOT.path_join(profile)
	return {
		"settings": root.path_join("settings.cfg"),
		"input_bindings": root.path_join("input_bindings.cfg"),
		"editor_prefs": root.path_join("editor_prefs.cfg"),
		"recent_materials": root.path_join("editor_recent_materials.cfg"),
		"onboarding": root.path_join("onboarding.cfg"),
		"policy_presets": root.path_join("policy_presets.cfg"),
		"notifications": root.path_join("notifications.cfg"),
		"advisor_history": root.path_join("advisor_history.cfg"),
	}


## Paths for the live id.
static func active_paths() -> Dictionary:
	return profile_paths(active_profile())


static func settings_path() -> String:
	return str(active_paths()["settings"])


static func input_bindings_path() -> String:
	return str(active_paths()["input_bindings"])


static func editor_prefs_path() -> String:
	return str(active_paths()["editor_prefs"])


static func editor_recent_materials_path() -> String:
	return str(active_paths()["recent_materials"])


static func onboarding_path() -> String:
	return str(active_paths()["onboarding"])


static func policy_presets_path() -> String:
	return str(active_paths()["policy_presets"])


static func notifications_path() -> String:
	return str(active_paths()["notifications"])


static func advisor_history_path() -> String:
	return str(active_paths()["advisor_history"])


## Explicit rename validation (no mutation). `raw_from` is the existing local
## profile id, `raw_new` the new name; both use `normalize_new`. Refusal errors:
## locked (CLI/env override or options.locked), invalid_id, default_profile,
## active_profile, unsafe_symlink, missing_source, not_directory,
## existing_target. `options.active_id` overrides the active id for callers and
## isolated tests; `user://profile.cfg` is only updated by `rename_profile`.
static func validate_rename(raw_from, raw_new, options := {}) -> Dictionary:
	var from_id := normalize_new(raw_from)
	var to_id := normalize_new(raw_new)
	var locked := has_override(
		OS.get_cmdline_user_args(), OS.get_environment("TOWNSMITH_PROFILE")
	)
	if typeof(options) == TYPE_DICTIONARY and bool(options.get("locked", false)):
		locked = true
	if locked:
		return {"ok": false, "error": "locked", "from": from_id, "to": to_id}
	if from_id.is_empty() or to_id.is_empty():
		return {
			"ok": false, "error": "invalid_id", "from": from_id, "to": to_id,
		}
	if from_id == DEFAULT_PROFILE or to_id == DEFAULT_PROFILE:
		return {
			"ok": false, "error": "default_profile",
			"from": from_id, "to": to_id,
		}
	var active_id := active_profile()
	if typeof(options) == TYPE_DICTIONARY:
		var override_active := normalize_new(options.get("active_id", ""))
		if not override_active.is_empty():
			active_id = override_active
	if from_id == active_id:
		return {
			"ok": false, "error": "active_profile",
			"from": from_id, "to": to_id,
		}
	var root_abs := ProjectSettings.globalize_path(PROFILE_ROOT).simplify_path()
	var source_abs := root_abs.path_join(from_id).simplify_path()
	var target_abs := root_abs.path_join(to_id).simplify_path()
	if (
		not root_abs.is_absolute_path()
		or source_abs.get_base_dir() != root_abs
		or target_abs.get_base_dir() != root_abs
		or not source_abs.begins_with(root_abs + "/")
		or not target_abs.begins_with(root_abs + "/")
	):
		return {
			"ok": false, "error": "invalid_id", "from": from_id, "to": to_id,
		}
	if (
		_is_symlink_path(root_abs)
		or _is_symlink_path(source_abs)
		or _is_symlink_path(target_abs)
	):
		return {
			"ok": false, "error": "unsafe_symlink",
			"from": from_id, "to": to_id,
		}
	if not DirAccess.dir_exists_absolute(source_abs):
		if FileAccess.file_exists(source_abs):
			return {
				"ok": false, "error": "not_directory",
				"from": from_id, "to": to_id,
			}
		return {
			"ok": false, "error": "missing_source",
			"from": from_id, "to": to_id,
		}
	if (
		from_id == to_id
		or DirAccess.dir_exists_absolute(target_abs)
		or FileAccess.file_exists(target_abs)
	):
		return {
			"ok": false, "error": "existing_target",
			"from": from_id, "to": to_id,
		}
	return {"ok": true, "error": "", "from": from_id, "to": to_id}


## Atomically rename one saved named profile directory under
## `user://profiles/<old>` to `user://profiles/<new>` after `validate_rename`.
## Only that directory moves: no file is copied, synthesized, or removed, and
## the default legacy paths, saves, blueprints, slots, workspace state, and
## other profiles stay byte-identical. If `user://profile.cfg` currently points
## at `from` (an inactive profile while unlocked), it is rewritten to `to` only
## after the directory move succeeds; a preference write failure rolls the
## directory back. Returns `{ok, status, error, from, to, preference_updated}`
## with status `"renamed" | "refused" | "error"`.
static func rename_profile(raw_from, raw_new, options := {}) -> Dictionary:
	var checked := validate_rename(raw_from, raw_new, options)
	var from_id := str(checked.get("from", ""))
	var to_id := str(checked.get("to", ""))
	if not bool(checked.get("ok", false)):
		return {
			"ok": false, "status": "refused",
			"error": str(checked.get("error", "invalid_id")),
			"from": from_id, "to": to_id, "preference_updated": false,
		}
	var root_abs := ProjectSettings.globalize_path(PROFILE_ROOT).simplify_path()
	var source_abs := root_abs.path_join(from_id).simplify_path()
	var target_abs := root_abs.path_join(to_id).simplify_path()
	if _is_symlink_path(source_abs) or _is_symlink_path(target_abs):
		return {
			"ok": false, "status": "refused", "error": "unsafe_symlink",
			"from": from_id, "to": to_id, "preference_updated": false,
		}
	var rename_error := DirAccess.rename_absolute(source_abs, target_abs)
	if (
		rename_error != OK
		or DirAccess.dir_exists_absolute(source_abs)
		or not DirAccess.dir_exists_absolute(target_abs)
	):
		return {
			"ok": false, "status": "error", "error": "rename_failed",
			"from": from_id, "to": to_id, "preference_updated": false,
		}
	var preference_updated := false
	var locked := has_override(
		OS.get_cmdline_user_args(), OS.get_environment("TOWNSMITH_PROFILE")
	)
	if typeof(options) == TYPE_DICTIONARY and bool(options.get("locked", false)):
		locked = true
	if not locked and load_preference() == from_id:
		var save_error := save_preference(to_id)
		if save_error != OK:
			var rolled_back := (
				DirAccess.rename_absolute(target_abs, source_abs) == OK
			)
			return {
				"ok": false, "status": "error", "error": "preference_failed",
				"from": from_id, "to": to_id,
				"preference_updated": false, "rolled_back": rolled_back,
			}
		preference_updated = true
	return {
		"ok": true, "status": "renamed", "error": "",
		"from": from_id, "to": to_id,
		"preference_updated": preference_updated,
	}


## Remove the live profile's onboarding/objective state file. Returns true when
## a file was present and removed; a missing file is already clean. New City
## calls this so a fresh campaign re-arms the editor card.
static func clear_onboarding() -> bool:
	var path := ProjectSettings.globalize_path(onboarding_path())
	if not FileAccess.file_exists(path):
		return false
	return DirAccess.remove_absolute(path) == OK


## Remove the live profile's persisted notification acknowledgements. Returns
## true when a file was present and removed; a missing file is already clean.
## New City and Restart City call this so a fresh campaign re-arms unread
## notifications instead of inheriting acknowledged keys from the old session.
static func clear_notifications() -> bool:
	var path := ProjectSettings.globalize_path(notifications_path())
	if not FileAccess.file_exists(path):
		return false
	return DirAccess.remove_absolute(path) == OK


## Delete one saved named profile directory under `user://profiles/<id>`.
## `raw` is normalized with `normalize_new` (trimmed, lowercased, `[a-z0-9_-]`
## 1-32); invalid, traversal-like, default, and active ids are refused and
## never touch the filesystem. A missing directory is a clean idempotent
## result, and only files inside that profile folder are removed: global
## saves, slots, crash reports, and `user://profile.cfg` are never touched.
## Returns `{ok, status, error, id}` with deterministic values:
##   status: "removed" | "missing" | "refused" | "error"
##   error:  "" | "invalid_id" | "default_profile" | "active_profile"
##           | "not_directory" | "remove_failed"
static func delete_profile(raw) -> Dictionary:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return {"ok": false, "status": "refused", "error": "invalid_id", "id": ""}
	var target := normalize_new(raw)
	if target.is_empty():
		return {"ok": false, "status": "refused", "error": "invalid_id", "id": ""}
	if target == DEFAULT_PROFILE:
		return {
			"ok": false, "status": "refused", "error": "default_profile",
			"id": target,
		}
	if target == active_profile():
		return {
			"ok": false, "status": "refused", "error": "active_profile",
			"id": target,
		}
	var root_abs := ProjectSettings.globalize_path(PROFILE_ROOT).simplify_path()
	var absolute := root_abs.path_join(target).simplify_path()
	if _is_symlink_path(root_abs) or _is_symlink_path(absolute):
		return {
			"ok": false, "status": "refused", "error": "unsafe_symlink",
			"id": target,
		}
	if not DirAccess.dir_exists_absolute(absolute):
		if FileAccess.file_exists(absolute):
			return {
				"ok": false, "status": "error", "error": "not_directory",
				"id": target,
			}
		return {"ok": true, "status": "missing", "error": "", "id": target}
	if not _remove_profile_dir_recursive(absolute) or DirAccess.dir_exists_absolute(absolute):
		return {
			"ok": false, "status": "error", "error": "remove_failed",
			"id": target,
		}
	return {"ok": true, "status": "removed", "error": "", "id": target}


## Recursive file/directory removal for one validated profile directory.
static func _remove_profile_dir_recursive(absolute: String) -> bool:
	var dir := DirAccess.open(absolute)
	if dir == null:
		return false
	dir.list_dir_begin()
	var entry := dir.get_next()
	var ok := true
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var child := absolute.path_join(entry)
			if _is_symlink_path(child) or dir.is_link(child):
				# Unlink the symlink itself; never recurse into its target.
				if DirAccess.remove_absolute(child) != OK:
					ok = false
			elif dir.current_is_dir():
				if not _remove_profile_dir_recursive(child):
					ok = false
			elif DirAccess.remove_absolute(child) != OK:
				ok = false
		entry = dir.get_next()
	dir.list_dir_end()
	if not ok:
		return false
	return DirAccess.remove_absolute(absolute) == OK
