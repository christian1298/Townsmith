extends RefCounted

## Per-profile settings storage (docs/102).
##
## The active profile id comes from the `--profile <id>` user argument first,
## then the `TOWNSMITH_PROFILE` environment variable, then `default`:
##
##     godot --path godot -- --profile work
##     TOWNSMITH_PROFILE=work godot --path godot
##
## Ids sanitize to `[a-z0-9_-]{1,32}` and are lowercased; anything else falls
## back to `default`. `Work_1` becomes `work_1`, while `../evil`, an empty
## string, or a 33-character id becomes `default`.
##
## `default` keeps the legacy paths byte-for-byte:
##
##     user://settings.cfg
##     user://input_bindings.cfg
##     user://editor_prefs.cfg
##     user://onboarding.cfg
##
## A named profile maps each file under one directory:
##
##     user://profiles/<id>/settings.cfg
##     user://profiles/<id>/input_bindings.cfg
##     user://profiles/<id>/editor_prefs.cfg
##     user://profiles/<id>/onboarding.cfg
##     user://profiles/<id>/policy_presets.cfg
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
const LEGACY_ONBOARDING_PATH := "user://onboarding.cfg"
const LEGACY_POLICY_PRESETS_PATH := "user://policy_presets.cfg"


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


## The live id for this process. User args are the args after `--`, which is
## how every Townsmith smoke and launcher forwards them.
static func resolve() -> String:
	return parse_profile_id(
		OS.get_cmdline_user_args(),
		OS.get_environment("TOWNSMITH_PROFILE")
	)


## Sanitized active id (`default` when unset).
static func active_profile() -> String:
	return resolve()


## The persistence paths for `id`. The id is sanitized first, so an invalid id
## returns the `default` paths. Keys: `settings`, `input_bindings`,
## `editor_prefs`, `onboarding`, and `policy_presets`.
static func profile_paths(id) -> Dictionary:
	var profile := sanitize(id)
	if profile == DEFAULT_PROFILE:
		return {
			"settings": LEGACY_SETTINGS_PATH,
			"input_bindings": LEGACY_INPUT_BINDINGS_PATH,
			"editor_prefs": LEGACY_EDITOR_PREFS_PATH,
			"onboarding": LEGACY_ONBOARDING_PATH,
			"policy_presets": LEGACY_POLICY_PRESETS_PATH,
		}
	var root := PROFILE_ROOT.path_join(profile)
	return {
		"settings": root.path_join("settings.cfg"),
		"input_bindings": root.path_join("input_bindings.cfg"),
		"editor_prefs": root.path_join("editor_prefs.cfg"),
		"onboarding": root.path_join("onboarding.cfg"),
		"policy_presets": root.path_join("policy_presets.cfg"),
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


static func onboarding_path() -> String:
	return str(active_paths()["onboarding"])


static func policy_presets_path() -> String:
	return str(active_paths()["policy_presets"])


## Remove the live profile's onboarding/objective state file. Returns true when
## a file was present and removed; a missing file is already clean. New City
## calls this so a fresh campaign re-arms the editor card.
static func clear_onboarding() -> bool:
	var path := ProjectSettings.globalize_path(onboarding_path())
	if not FileAccess.file_exists(path):
		return false
	return DirAccess.remove_absolute(path) == OK
