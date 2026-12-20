extends RefCounted

## Per-profile bounded advisor acknowledgement/history store (docs/57 §5.14).
##
## Only stable sanitized warning keys (`code|severity|target`) are stored, never
## localized titles/details or row positions. The file lives beside the active
## profile's other settings (`Profile.advisor_history_path()`):
##
##   default: user://advisor_history.cfg
##   named:   user://profiles/<id>/advisor_history.cfg
##
## Schema (`[advisor]`):
##   version = 1
##   ack_count = N; ack_0.. = "code|severity|target"
##   mute_count = N; mute_0.. = "code|severity|target" (optional in v1 files)
##   history_count = N; history_action_0.. = "ack"|"dismiss";
##                       history_key_0.. = "code|severity|target"
##
## Active acknowledgements suppress a warning across reloads until the warning
## leaves the report; persisted mutes hide a warning until explicitly unmuted
## (they survive report refreshes and absence) and are capped at 64. Session
## dismissals never persist suppression but their key/action is bounded in the
## recent history. Acknowledgements and history are capped at 32 with
## newest-first deterministic history order. The mute keys are additive within
## schema version 1: older v1 files without `mute_count` load with no mutes,
## and older readers ignore the added keys. Writes are atomic (`<path>.tmp`
## -> rename), the directory is created lazily by the first save, and a missing,
## corrupt, wrong-version, or oversized (>64 KiB) file falls back to an empty
## state without creating or deleting anything.

const Profile = preload("res://profile.gd")

const SECTION := "advisor"
const VERSION := 1
const MAX_ACKNOWLEDGED := 32
const MAX_MUTED := 64
const MAX_HISTORY := 32
const MAX_KEY_LENGTH := 160
const MAX_CODE_LENGTH := 64
const MAX_TARGET_LENGTH := 80
const MAX_FILE_BYTES := 65536
const ACTIONS := ["ack", "dismiss"]
const SEVERITIES := ["critical", "warning", "info"]

const KNOWN_CODES := {
	"city.bankrupt": true,
	"city.budget_deficit": true,
	"city.clinic_shortage": true,
	"city.construction_active": true,
	"city.construction_stalled": true,
	"city.debt": true,
	"city.fire_shortage": true,
	"city.food_shortage": true,
	"city.healthy": true,
	"city.long_commutes": true,
	"city.no_residents": true,
	"city.no_roads": true,
	"city.police_shortage": true,
	"city.power_shortage": true,
	"city.quiet": true,
	"city.school_shortage": true,
	"city.services_healthy": true,
	"city.traffic_disconnected": true,
	"city.unemployment": true,
	"city.unhappy": true,
	"city.vacant_homes": true,
	"city.water_shortage": true,
}


static func path_for_profile(id = "") -> String:
	if typeof(id) == TYPE_STRING or typeof(id) == TYPE_STRING_NAME:
		if not str(id).is_empty():
			return str(Profile.profile_paths(str(id)).get(
				"advisor_history", Profile.LEGACY_ADVISOR_HISTORY_PATH
			))
	return Profile.advisor_history_path()


static func _target_path(path: String) -> String:
	return path if not path.is_empty() else Profile.advisor_history_path()


## Validate one stable warning key (`code|severity|target`). Invalid keys
## return "" so callers skip/prune them. This is syntax/sanitization only;
## persisted loading and saving additionally require a known advisor code.
static func sanitize_key(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return ""
	var text := str(raw).strip_edges()
	if text.is_empty() or text.length() > MAX_KEY_LENGTH:
		return ""
	var parts := text.split("|", true)
	if parts.size() != 3:
		return ""
	var code := parts[0]
	var severity := parts[1]
	var token := parts[2]
	if code.is_empty() or code.length() > MAX_CODE_LENGTH:
		return ""
	if not code.begins_with("city."):
		return ""
	for index in code.length():
		var c := code.unicode_at(index)
		var ok := (c >= 97 and c <= 122) or (c >= 48 and c <= 57) \
			or c == 95 or c == 46
		if not ok:
			return ""
	if not SEVERITIES.has(severity):
		return ""
	if token.is_empty() or token.length() > MAX_TARGET_LENGTH:
		return ""
	for index in token.length():
		var c := token.unicode_at(index)
		var ok := (c >= 97 and c <= 122) or (c >= 48 and c <= 57) \
			or c == 95 or c == 46 or c == 58 or c == 45 or c == 44
		if not ok:
			return ""
	return "%s|%s|%s" % [code, severity, token]


static func is_known_key(key: String) -> bool:
	var parts := key.split("|", true)
	if parts.size() != 3:
		return false
	return bool(KNOWN_CODES.get(parts[0], false))


static func key_code(key: String) -> String:
	var parts := key.split("|", true)
	return parts[0] if parts.size() == 3 else ""


static func key_severity(key: String) -> String:
	var parts := key.split("|", true)
	return parts[1] if parts.size() == 3 else ""


static func entry_for(action: String, key: String) -> Dictionary:
	var clean_key := sanitize_key(key)
	if not ACTIONS.has(action) or clean_key.is_empty():
		return {}
	return {
		"action": action,
		"key": clean_key,
		"code": key_code(clean_key),
		"severity": key_severity(clean_key),
	}


static func empty_state(path: String) -> Dictionary:
	return {
		"ok": false,
		"status": "missing",
		"path": path,
		"acknowledged": [],
		"muted": [],
		"history": [],
	}


## Load and sanitize the per-profile file. Any missing/read/corrupt/version/
## size problem falls back to an empty in-memory state; the file is untouched.
static func load_state(path := "") -> Dictionary:
	var target := _target_path(path)
	var result := empty_state(target)
	if not FileAccess.file_exists(target):
		return result
	var file := FileAccess.open(target, FileAccess.READ)
	if file == null:
		result["status"] = "unreadable"
		return result
	var length := file.get_length()
	file.close()
	if length > MAX_FILE_BYTES:
		result["status"] = "oversized"
		return result
	var config := ConfigFile.new()
	if config.load(target) != OK:
		result["status"] = "corrupt"
		return result
	var raw_version = config.get_value(SECTION, "version", null)
	if typeof(raw_version) != TYPE_INT and typeof(raw_version) != TYPE_FLOAT:
		result["status"] = "invalid_version"
		return result
	if int(raw_version) != VERSION:
		result["status"] = "invalid_version"
		return result
	var raw_ack_count = config.get_value(SECTION, "ack_count", null)
	var raw_history_count = config.get_value(SECTION, "history_count", null)
	if (typeof(raw_ack_count) != TYPE_INT and typeof(raw_ack_count) != TYPE_FLOAT) \
			or (typeof(raw_history_count) != TYPE_INT
				and typeof(raw_history_count) != TYPE_FLOAT):
		result["status"] = "invalid_count"
		return result
	var ack_limit := clampi(int(raw_ack_count), 0, MAX_ACKNOWLEDGED)
	var history_limit := clampi(int(raw_history_count), 0, MAX_HISTORY)
	# Mutes are additive in v1: absent or malformed count means zero mutes.
	var mute_limit := 0
	var raw_mute_count = null
	if config.has_section_key(SECTION, "mute_count"):
		raw_mute_count = config.get_value(SECTION, "mute_count", null)
	if typeof(raw_mute_count) == TYPE_INT or typeof(raw_mute_count) == TYPE_FLOAT:
		mute_limit = clampi(int(raw_mute_count), 0, MAX_MUTED)
	var acknowledged: Array = []
	var seen_ack := {}
	for index in ack_limit:
		var raw_key = config.get_value(SECTION, "ack_%d" % index, "")
		var key := sanitize_key(raw_key)
		if key.is_empty() or not is_known_key(key) or seen_ack.has(key):
			continue
		seen_ack[key] = true
		acknowledged.append(key)
	var muted: Array = []
	var seen_mute := {}
	for index in mute_limit:
		var raw_key = config.get_value(SECTION, "mute_%d" % index, "")
		var key := sanitize_key(raw_key)
		if key.is_empty() or not is_known_key(key) or seen_mute.has(key):
			continue
		seen_mute[key] = true
		muted.append(key)
	var history: Array = []
	var seen_history := {}
	for index in history_limit:
		var raw_action = config.get_value(SECTION, "history_action_%d" % index, "")
		if typeof(raw_action) != TYPE_STRING and typeof(raw_action) != TYPE_STRING_NAME:
			continue
		var action := str(raw_action)
		if not ACTIONS.has(action):
			continue
		var raw_key = config.get_value(SECTION, "history_key_%d" % index, "")
		var key := sanitize_key(raw_key)
		if key.is_empty() or not is_known_key(key):
			continue
		var dedupe := "%s|%s" % [action, key]
		if seen_history.has(dedupe):
			continue
		seen_history[dedupe] = true
		history.append(entry_for(action, key))
	result["ok"] = true
	result["status"] = "ok"
	result["acknowledged"] = acknowledged
	result["muted"] = muted
	result["history"] = history
	return result


static func _normalize_ack_list(raw) -> Array:
	var result: Array = []
	var seen := {}
	if not (raw is Array):
		return result
	for item in raw:
		var key := sanitize_key(item)
		if key.is_empty() or not is_known_key(key) or seen.has(key):
			continue
		seen[key] = true
		result.append(key)
		if result.size() >= MAX_ACKNOWLEDGED:
			break
	return result


static func _normalize_mute_list(raw) -> Array:
	var result: Array = []
	var seen := {}
	if not (raw is Array):
		return result
	for item in raw:
		var key := sanitize_key(item)
		if key.is_empty() or not is_known_key(key) or seen.has(key):
			continue
		seen[key] = true
		result.append(key)
		if result.size() >= MAX_MUTED:
			break
	return result


static func _normalize_history_list(raw) -> Array:
	var result: Array = []
	var seen := {}
	if not (raw is Array):
		return result
	for item in raw:
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item
		var action := str(entry.get("action", ""))
		if not ACTIONS.has(action):
			continue
		var key := sanitize_key(entry.get("key", ""))
		if key.is_empty() or not is_known_key(key):
			continue
		var dedupe := "%s|%s" % [action, key]
		if seen.has(dedupe):
			continue
		seen[dedupe] = true
		result.append(entry_for(action, key))
		if result.size() >= MAX_HISTORY:
			break
	return result


## Atomically replace the file with a bounded sanitized snapshot. Returns
## `{ok, error, status, path, acknowledged_count, muted_count, history_count}`.
## `muted` is an optional fourth argument so existing callers stay compatible.
static func save_state(acknowledged, history, path := "", muted = []) -> Dictionary:
	var target := _target_path(path)
	var ack := _normalize_ack_list(acknowledged)
	var mutes := _normalize_mute_list(muted)
	var entries := _normalize_history_list(history)
	var absolute := ProjectSettings.globalize_path(target)
	var base_dir := absolute.get_base_dir()
	if not base_dir.is_empty():
		var dir_error := DirAccess.make_dir_recursive_absolute(base_dir)
		if dir_error != OK and dir_error != ERR_ALREADY_EXISTS:
			return {
				"ok": false, "error": dir_error, "status": "directory_error",
				"path": target, "acknowledged_count": 0, "muted_count": 0,
				"history_count": 0,
			}
	var config := ConfigFile.new()
	config.set_value(SECTION, "version", VERSION)
	config.set_value(SECTION, "ack_count", ack.size())
	for index in ack.size():
		config.set_value(SECTION, "ack_%d" % index, str(ack[index]))
	config.set_value(SECTION, "mute_count", mutes.size())
	for index in mutes.size():
		config.set_value(SECTION, "mute_%d" % index, str(mutes[index]))
	config.set_value(SECTION, "history_count", entries.size())
	for index in entries.size():
		var entry: Dictionary = entries[index]
		config.set_value(SECTION, "history_action_%d" % index, str(entry.get("action", "")))
		config.set_value(SECTION, "history_key_%d" % index, str(entry.get("key", "")))
	var temp := absolute + ".tmp"
	var error := config.save(temp)
	if error != OK:
		if FileAccess.file_exists(temp):
			DirAccess.remove_absolute(temp)
		return {
			"ok": false, "error": error, "status": "save_error",
			"path": target, "acknowledged_count": 0, "muted_count": 0,
			"history_count": 0,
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
			"ok": false, "error": renamed, "status": "rename_error",
			"path": target, "acknowledged_count": 0, "muted_count": 0,
			"history_count": 0,
		}
	return {
		"ok": true, "error": OK, "status": "ok", "path": target,
		"acknowledged_count": ack.size(), "muted_count": mutes.size(),
		"history_count": entries.size(),
	}


## Remove the profile's advisor history file (and any leftover temp). Missing
## is clean/idempotent and never reported as an error.
static func clear(path := "") -> Dictionary:
	var target := _target_path(path)
	var absolute := ProjectSettings.globalize_path(target)
	var removed := false
	var error := OK
	if FileAccess.file_exists(absolute):
		error = DirAccess.remove_absolute(absolute)
		if error == OK:
			removed = true
		else:
			return {"ok": false, "error": error, "removed": false, "path": target}
	var temp := absolute + ".tmp"
	if FileAccess.file_exists(temp):
		DirAccess.remove_absolute(temp)
	return {"ok": true, "error": OK, "removed": removed, "path": target}
