extends RefCounted

## Per-profile persisted notification acknowledgements (docs/102).
##
## The bounded in-memory history (`toast_center.gd`) keeps stable `ack_key`
## identities; this helper persists the set of acknowledged keys for the
## active profile in one dedicated, atomic `notifications.cfg`. The file is
## independent of `settings.cfg`, world saves, and bridge checksums:
##
##     user://notifications.cfg                       # default profile (legacy)
##     user://profiles/<id>/notifications.cfg         # named profile
##
## Schema (versioned ConfigFile):
##
##     [ack]
##     version=1
##     keys=["s1:construction:info:d1:t1000:...", ...]
##
## A missing, unreadable, corrupt, oversized, wrong-version, or wrong-typed
## file falls back to an empty acknowledged set and never aborts. Accepted
## keys are validated `[A-Za-z0-9_: -]` tokens capped at `MAX_KEYS`; the oldest
## accepted keys are dropped on overflow so the file stays bounded. Saves go
## through a `<path>.tmp` sibling and atomic rename, and the profile directory
## is created lazily by the first save, never by a load.

const VERSION := 1
const SECTION := "ack"
const MAX_KEYS := 128
const MAX_KEY_LENGTH := 96
## Bound larger than 128 * (96 + quotes/comma) so the cap fails closed before
## a hand-edited or hostile file can be parsed.
const MAX_FILE_BYTES := 32768

var _path := ""
var _keys: Array[String] = []
var _loaded := false
var _load_status := "missing"


## Point at `path` and load it. Missing/corrupt files leave an empty set while
## keeping the path so the next acknowledgement writes a fresh atomic file.
func configure(path: String) -> void:
	load_from(path)


## Read and validate `path`, replacing the in-memory set. Returns true only
## for a valid v1 file; any failure leaves the set empty and records a stable
## reason in `load_status()`.
func load_from(path: String) -> bool:
	_path = path
	_keys.clear()
	_loaded = false
	if path.is_empty():
		_load_status = "invalid_path"
		return false
	if not FileAccess.file_exists(path):
		_load_status = "missing"
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_load_status = "unreadable"
		return false
	var length := file.get_length()
	file.close()
	if length <= 0:
		_load_status = "empty"
		return false
	if length > MAX_FILE_BYTES:
		_load_status = "oversized"
		return false
	var config := ConfigFile.new()
	if config.load(path) != OK:
		_load_status = "corrupt"
		return false
	if not config.has_section_key(SECTION, "version"):
		_load_status = "corrupt"
		return false
	var version = config.get_value(SECTION, "version", null)
	if typeof(version) != TYPE_INT or int(version) != VERSION:
		_load_status = "version"
		return false
	if not config.has_section_key(SECTION, "keys"):
		_load_status = "keys"
		return false
	var raw_keys = config.get_value(SECTION, "keys", null)
	if not (raw_keys is Array):
		_load_status = "keys"
		return false
	var accepted: Array[String] = []
	var seen := {}
	for raw in raw_keys:
		var key := sanitize_key(raw)
		if key.is_empty() or seen.has(key):
			continue
		seen[key] = true
		accepted.append(key)
	while accepted.size() > MAX_KEYS:
		accepted.remove_at(0)
	_keys = accepted
	_loaded = true
	_load_status = "ok"
	return true


## Empty the acknowledged set and, by default, remove the persisted file.
## Returns true when a file was present and removed.
func clear(remove_file := true) -> bool:
	_keys.clear()
	_loaded = false
	_load_status = "missing"
	if not remove_file or _path.is_empty():
		return false
	var absolute := ProjectSettings.globalize_path(_path)
	if not FileAccess.file_exists(absolute):
		return false
	return DirAccess.remove_absolute(absolute) == OK


## True when `raw` is a valid bounded key already in the accepted set.
func has_key(raw) -> bool:
	var key := sanitize_key(raw)
	return not key.is_empty() and _keys.has(key)


## Add valid unique keys, dropping the oldest accepted keys above `MAX_KEYS`.
## Returns true when the in-memory set changed; the caller saves explicitly.
func add_keys(raw_keys) -> bool:
	if not (raw_keys is Array) and not (raw_keys is PackedStringArray):
		return false
	var changed := false
	for raw in raw_keys:
		var key := sanitize_key(raw)
		if key.is_empty() or _keys.has(key):
			continue
		_keys.append(key)
		changed = true
	while _keys.size() > MAX_KEYS:
		_keys.remove_at(0)
		changed = true
	return changed


## Add and persist in one call. Returns `OK` when unchanged or written.
func acknowledge(raw_keys) -> Error:
	if not add_keys(raw_keys):
		return OK
	return save()


func keys() -> Array:
	return _keys.duplicate()


func size() -> int:
	return _keys.size()


func path() -> String:
	return _path


func load_status() -> String:
	return _load_status


func is_loaded() -> bool:
	return _loaded


## Persist to the configured path atomically through `<path>.tmp`.
func save() -> Error:
	return save_to(_path)


## Persist to `path` atomically through `<path>.tmp`, creating the profile
## directory lazily. Returns the ConfigFile/DirAccess error.
func save_to(path: String) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var absolute := ProjectSettings.globalize_path(path)
	var base_dir := absolute.get_base_dir()
	if not base_dir.is_empty() and not DirAccess.dir_exists_absolute(base_dir):
		var dir_error := DirAccess.make_dir_recursive_absolute(base_dir)
		if dir_error != OK:
			return dir_error
	var normalized: Array[String] = []
	var seen := {}
	for raw in _keys:
		var key := sanitize_key(raw)
		if key.is_empty() or seen.has(key):
			continue
		seen[key] = true
		normalized.append(key)
	while normalized.size() > MAX_KEYS:
		normalized.remove_at(0)
	_keys = normalized
	var stored: Array = []
	for key in _keys:
		stored.append(key)
	var temp := absolute + ".tmp"
	var config := ConfigFile.new()
	config.set_value(SECTION, "version", VERSION)
	config.set_value(SECTION, "keys", stored)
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
	if renamed == OK:
		_path = path
		_loaded = true
		_load_status = "ok"
	return renamed


## Valid key token or `""`: trimmed? No trimming/reparenting; non-string,
## empty, over-long, or out-of-charset values are rejected.
static func sanitize_key(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return ""
	var key := str(raw)
	if key.is_empty() or key.length() > MAX_KEY_LENGTH:
		return ""
	for index in key.length():
		var code := key.unicode_at(index)
		var allowed := (
			(code >= 48 and code <= 57)
			or (code >= 65 and code <= 90)
			or (code >= 97 and code <= 122)
			or code == 58
			or code == 95
			or code == 45
		)
		if not allowed:
			return ""
	return key
