extends RefCounted

## Profile-local selection of one live content pack for single-player worlds.
##
## The selection lives in the active profile's existing settings file
## (`user://settings.cfg` for `default`, `user://profiles/<id>/settings.cfg`
## for a named profile) under `[live_pack]`:
##
## ```ini
## [live_pack]
## version = 1
## pack_id = "copper:age"
## pack_dir = "/abs/content/mods"
## ```
##
## An empty `pack_id` (or a missing section) means **None (base)**. The dir is
## stored beside the id because `load_live_content(dir, id)` needs the absolute
## mods root. Writes are atomic (`<path>.tmp` sibling plus rename) and preserve
## every other section/key in the settings file. Reads never create files and
## never abort the game: a missing, unreadable, malformed, or future-version
## [live_pack] section is reported deterministically so callers can fail closed.
##
## Only the explicit Apply action in the mod manager changes this file. World
## startup reads it before UI/save setup and applies it through the bridge
## `load_live_content`/`clear_live_content` slot; CLI `--live-pack-*` flags
## override the persisted choice without rewriting it.

const MenuSettings = preload("res://menu_settings.gd")

const SECTION := "live_pack"
const KEY_VERSION := "version"
const KEY_PACK_ID := "pack_id"
const KEY_PACK_DIR := "pack_dir"
const FORMAT_VERSION := 1
const DEFAULT_MODS_DIR := "content/mods"


## Active profile's settings file, or the explicit smoke override.
static func _resolve_path(path: String) -> String:
	if not path.is_empty():
		return path
	return MenuSettings.active_settings_path()


static func sanitize_pack_id(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return ""
	return str(raw).strip_edges()


static func sanitize_pack_dir(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return ""
	return str(raw).strip_edges()


static func _dir_is_safe_absolute(dir: String) -> bool:
	if dir.is_empty() or not dir.is_absolute_path():
		return false
	for segment in dir.split("/", false):
		if segment == "." or segment == "..":
			return false
	return true


## Read the persisted selection without creating or modifying anything.
##
## Returns `{pack_id, pack_dir, configured, ok, error, path}`. `configured` is
## true when the `[live_pack]` section carries either key; `pack_id == ""`
## means None (base) and is always valid. A non-empty id needs a safe absolute
## `pack_dir`; otherwise `ok=false` with `error` in `unreadable`,
## `unsupported_version`, `missing_dir`, or `dir_not_absolute`.
static func load_selection(path: String = "") -> Dictionary:
	var resolved := _resolve_path(path)
	var result := {
		"pack_id": "",
		"pack_dir": "",
		"configured": false,
		"ok": true,
		"error": "",
		"path": resolved,
	}
	if resolved.is_empty() or not FileAccess.file_exists(resolved):
		return result
	var config := ConfigFile.new()
	var status := config.load(resolved)
	if status != OK:
		result["ok"] = false
		result["error"] = "unreadable"
		return result
	if (
		not config.has_section_key(SECTION, KEY_PACK_ID)
		and not config.has_section_key(SECTION, KEY_PACK_DIR)
	):
		return result
	var version = config.get_value(SECTION, KEY_VERSION, FORMAT_VERSION)
	if not (version is int or version is float) or int(version) != FORMAT_VERSION:
		result["ok"] = false
		result["error"] = "unsupported_version"
		return result
	var pack_id := sanitize_pack_id(config.get_value(SECTION, KEY_PACK_ID, ""))
	var pack_dir := sanitize_pack_dir(config.get_value(SECTION, KEY_PACK_DIR, ""))
	result["configured"] = true
	if pack_id.is_empty():
		result["pack_id"] = ""
		result["pack_dir"] = ""
		return result
	result["pack_id"] = pack_id
	if pack_dir.is_empty():
		result["pack_dir"] = ""
		result["ok"] = false
		result["error"] = "missing_dir"
		return result
	result["pack_dir"] = pack_dir
	if not _dir_is_safe_absolute(pack_dir):
		result["ok"] = false
		result["error"] = "dir_not_absolute"
	return result


## Persist one selection atomically in the profile settings file.
##
## `pack_id == ""` writes None (base) and clears `pack_dir`. Existing unrelated
## sections/keys are preserved. Returns
## `{ok, error, path, pack_id, pack_dir}` where `error` is one of
## `invalid_pack_dir`, `unreadable_existing`, `mkdir_failed`, `io`, or
## `rename_failed`.
static func save_selection(
	pack_id, pack_dir, path: String = ""
) -> Dictionary:
	var resolved := _resolve_path(path)
	var id := sanitize_pack_id(pack_id)
	var dir := sanitize_pack_dir(pack_dir)
	if id.is_empty():
		dir = ""
	elif not _dir_is_safe_absolute(dir):
		return {
			"ok": false,
			"error": "invalid_pack_dir",
			"path": resolved,
			"pack_id": id,
			"pack_dir": dir,
		}
	if resolved.is_empty():
		return {
			"ok": false,
			"error": "io",
			"path": resolved,
			"pack_id": id,
			"pack_dir": dir,
		}
	var absolute := ProjectSettings.globalize_path(resolved)
	var parent := absolute.get_base_dir()
	if not parent.is_empty() and not DirAccess.dir_exists_absolute(parent):
		if DirAccess.make_dir_recursive_absolute(parent) != OK:
			return {
				"ok": false,
				"error": "mkdir_failed",
				"path": resolved,
				"pack_id": id,
				"pack_dir": dir,
			}
	var config := ConfigFile.new()
	if FileAccess.file_exists(absolute):
		if config.load(absolute) != OK:
			return {
				"ok": false,
				"error": "unreadable_existing",
				"path": resolved,
				"pack_id": id,
				"pack_dir": dir,
			}
	config.set_value(SECTION, KEY_VERSION, FORMAT_VERSION)
	config.set_value(SECTION, KEY_PACK_ID, id)
	config.set_value(SECTION, KEY_PACK_DIR, dir)
	var temp := absolute + ".tmp"
	var error := config.save(temp)
	if error != OK:
		if FileAccess.file_exists(temp):
			DirAccess.remove_absolute(temp)
		return {
			"ok": false,
			"error": "io",
			"path": resolved,
			"pack_id": id,
			"pack_dir": dir,
		}
	var renamed := DirAccess.rename_absolute(temp, absolute)
	if renamed != OK:
		if FileAccess.file_exists(absolute):
			DirAccess.remove_absolute(absolute)
		renamed = DirAccess.rename_absolute(temp, absolute)
	if renamed != OK:
		if FileAccess.file_exists(temp):
			DirAccess.remove_absolute(temp)
		return {
			"ok": false,
			"error": "rename_failed",
			"path": resolved,
			"pack_id": id,
			"pack_dir": dir,
		}
	return {
		"ok": true,
		"error": "",
		"path": resolved,
		"pack_id": id,
		"pack_dir": dir,
	}


## Save the explicit None (base) choice.
static func clear_selection(path: String = "") -> Dictionary:
	return save_selection("", "", path)


## Read the active profile's selection.
static func load_active() -> Dictionary:
	return load_selection("")
