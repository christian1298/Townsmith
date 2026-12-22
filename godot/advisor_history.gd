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
##                       history_key_0.. = "code|severity|target";
##                       history_day_0.. / history_time_0.. (optional simulated
##                       stamp, additive within v1)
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
##
## The same class owns the advisor-history Copy / Export TSV model
## (`base.ui.advisor.history.*`): every modeled history entry in the active
## display order independent of the visible four-row slice, scroll, or focus,
## with localized headers, `—` plus a Missing reason for absent fields, standard
## TSV quoting, an injectable clipboard seam, and a bounded atomic
## `user://exports/advisor_history.tsv` write. The session-only sort modes
## (Default, Newest, Oldest, Severity, Advisor, Name) reorder the same modeled
## set the panel displays; Default keeps the stored newest-first order, and
## every mode ends on deterministic sequence/recency tie-breakers so equal keys
## never depend on hash order. Exporting is read-only: it never mutates the
## entries, acknowledgements, mutes, dismissals, profile file, save, checksum,
## or the active sort.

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

## Session-only history display sorts. Default is the stored newest-first
## order; every other mode shares the same modeled set with the panel rows and
## Copy/Export.
const SORT_ORDER := ["default", "newest", "oldest", "severity", "advisor", "name"]
const SORT_KEYS := {
	"default": ["base.ui.advisor.history.sort.default", "Default"],
	"newest": ["base.ui.advisor.history.sort.newest", "Newest first"],
	"oldest": ["base.ui.advisor.history.sort.oldest", "Oldest first"],
	"severity": ["base.ui.advisor.history.sort.severity", "Severity"],
	"advisor": ["base.ui.advisor.history.sort.advisor", "Advisor"],
	"name": ["base.ui.advisor.history.sort.name", "Name"],
}
## Attention-first severity rank for the Severity sort; unknown values last.
const SEVERITY_RANK := {"critical": 0, "warning": 1, "info": 2}

## History export model (mirrors the toast-centre full-history contract).
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "advisor_history.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1048576
const A11Y_MAX := 120
const SIM_SECONDS_PER_DAY := 60.0
const MINUTES_PER_DAY := 1440
const MAX_DAY := 9999999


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


static func entry_for(action: String, key: String, day: int = -1, time_text: String = "") -> Dictionary:
	var clean_key := sanitize_key(key)
	if not ACTIONS.has(action) or clean_key.is_empty():
		return {}
	var entry := {
		"action": action,
		"key": clean_key,
		"code": key_code(clean_key),
		"severity": key_severity(clean_key),
	}
	var safe_day := valid_day(day)
	if safe_day >= 0:
		entry["day"] = safe_day
	var safe_time := valid_time(time_text)
	if not safe_time.is_empty():
		entry["time"] = safe_time
	return entry


## Simulated clock for an event recorded at `seconds`: day 1 starts at 0 and
## one game day lasts `SIM_SECONDS_PER_DAY`. Deterministic, never wall clock.
static func clock_at(seconds: float) -> Dictionary:
	var safe := maxf(0.0, seconds) if is_finite(seconds) else 0.0
	var total_minutes := int(floor(safe * float(MINUTES_PER_DAY) / SIM_SECONDS_PER_DAY))
	var day := total_minutes / MINUTES_PER_DAY + 1
	var minute_of_day := total_minutes % MINUTES_PER_DAY
	return {
		"day": day,
		"hour": minute_of_day / 60,
		"minute": minute_of_day % 60,
		"time": "%02d:%02d" % [minute_of_day / 60, minute_of_day % 60],
	}


## Whole positive simulated day or -1 when absent/invalid.
static func valid_day(raw) -> int:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return -1
	var value := float(raw)
	if not is_finite(value) or value != floorf(value) or value < 1.0:
		return -1
	return clampi(int(value), 1, MAX_DAY)


## Canonical `HH:MM` simulated clock text or "" when absent/invalid.
static func valid_time(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return ""
	var text := str(raw).strip_edges()
	var parts := text.split(":", true)
	if parts.size() != 2:
		return ""
	if not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return ""
	var hour := int(parts[0])
	var minute := int(parts[1])
	if hour < 0 or hour > 23 or minute < 0 or minute > 59:
		return ""
	return "%02d:%02d" % [hour, minute]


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
		history.append(entry_for(
			action, key,
			valid_day(config.get_value(SECTION, "history_day_%d" % index, -1)),
			valid_time(config.get_value(SECTION, "history_time_%d" % index, ""))
		))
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
		result.append(entry_for(
			action, key,
			valid_day(entry.get("day", -1)),
			valid_time(entry.get("time", ""))
		))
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
		var entry_day := valid_day(entry.get("day", -1))
		if entry_day >= 0:
			config.set_value(SECTION, "history_day_%d" % index, entry_day)
		var entry_time := valid_time(entry.get("time", ""))
		if not entry_time.is_empty():
			config.set_value(SECTION, "history_time_%d" % index, entry_time)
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


# --- history Copy / Export TSV model ---------------------------------------
#
# Mirrors the toast-centre full-history contract: the panel feeds the bounded
# entries plus the current acknowledgement/mute/dismissal key sets in, and this
# model builds the deterministic TSV, copies it through an injectable seam, and
# writes it atomically under row/byte caps. Nothing here mutates the store.

var _export_entries: Array = []
var _export_i18n = null
var _export_acknowledged: Dictionary = {}
var _export_muted: Dictionary = {}
var _export_dismissed: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _sort_mode := "default"
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}


## Bind one snapshot of history entries and state key sets. The entries are
## copied, never retained by reference, so an export can never mutate them.
## The active sort mode is session state and is deliberately preserved.
func configure(
	entries: Array,
	i18n = null,
	acknowledged: Array = [],
	muted: Array = [],
	dismissed: Array = []
) -> void:
	_export_entries = []
	for raw in entries:
		if raw is Dictionary:
			_export_entries.append((raw as Dictionary).duplicate(true))
	_export_i18n = i18n
	_export_acknowledged = {}
	for key in acknowledged:
		_export_acknowledged[str(key)] = true
	_export_muted = {}
	for key in muted:
		_export_muted[str(key)] = true
	_export_dismissed = {}
	for key in dismissed:
		_export_dismissed[str(key)] = true


func entry_count() -> int:
	return _export_entries.size()


# --- sort ------------------------------------------------------------------
#
# Session-only display order shared by the panel's four-row slice and Copy /
# Export. `configure()` never resets it; callers reset explicitly on reload or
# New City. No sort mode writes a file, save, or checksum.

func sort_modes() -> Array:
	return SORT_ORDER.duplicate()


func sort_mode() -> String:
	return _sort_mode


## Select a known deterministic sort mode directly. Unknown codes are refused
## and an empty string aliases Default.
func select_sort(mode: String) -> bool:
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = "default"
	if not SORT_ORDER.has(normalized):
		return false
	_sort_mode = normalized
	return true


## Cycle Default -> Newest -> Oldest -> Severity -> Advisor -> Name -> Default.
func cycle_sort(step: int = 1) -> bool:
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	_sort_mode = str(SORT_ORDER[posmod(current + step, SORT_ORDER.size())])
	return true


func reset_sort() -> void:
	_sort_mode = "default"


func sort_mode_text(mode: String = "") -> String:
	var active := _sort_mode if mode.is_empty() else mode
	var spec: Array = SORT_KEYS.get(active, [])
	if spec.size() == 2:
		return _t(str(spec[0]), str(spec[1]))
	return _t("base.ui.advisor.history.sort.default", "Default")


func sort_text() -> String:
	return _t(
		"base.ui.advisor.history.sort.label",
		"Sort: {mode}",
		{"mode": sort_mode_text()}
	)


func sort_announcement() -> String:
	if _export_entries.is_empty():
		return _t(
			"base.ui.advisor.history.sort.announce_empty",
			"Sorted by {mode}. No history rows.",
			{"mode": sort_mode_text()}
		)
	return _t(
		"base.ui.advisor.history.sort.announce",
		"Sorted by {mode}. {rows} history rows.",
		{"mode": sort_mode_text(), "rows": str(_export_entries.size())}
	)


## Bounded a11y name/description for the focusable Sort control.
func sort_a11y() -> Dictionary:
	return {
		"name": _bounded_a11y(_t(
			"base.ui.advisor.history.sort.a11y_name",
			"Sort advisor history: {mode}",
			{"mode": sort_mode_text()}
		)),
		"description": _bounded_a11y(_t(
			"base.ui.advisor.history.sort.a11y_desc",
			"Press Enter, Space, A, Left, or Right to change the history sort order."
		)),
	}


## Every modeled entry in the active order. Default returns the stored
## newest-first order unchanged; the other modes sort a decorated copy whose
## final tie-breaker is the stored sequence, so equal keys never depend on
## payload or dictionary order. Independent of the four-row visible slice,
## scroll, and focus.
func ordered_entries() -> Array:
	var decorated: Array = []
	for index in _export_entries.size():
		var raw = _export_entries[index]
		if raw is Dictionary:
			decorated.append({"entry": raw, "sequence": index})
	if _sort_mode != "default":
		decorated.sort_custom(_entry_less)
	var ordered: Array = []
	for item in decorated:
		ordered.append((item["entry"] as Dictionary).duplicate(true))
	return ordered


## Deterministic per-mode order for one decorated `{entry, sequence}` pair:
##   Newest - simulated stamp descending (day, then time), unstamped last.
##   Oldest - simulated stamp ascending, unstamped last.
##   Severity - attention-first critical -> warning -> info -> unknown.
##   Advisor - advisor code ascending.
##   Name   - localized advisor title, case-insensitive, then code.
## Every mode falls through to recency (newest first) and finally the stored
## sequence, so equal keys keep a stable, payload-independent order.
func _entry_less(left: Dictionary, right: Dictionary) -> bool:
	var a: Dictionary = left.get("entry", {})
	var b: Dictionary = right.get("entry", {})
	match _sort_mode:
		"newest":
			return _recency_less(left, right)
		"oldest":
			var a_stamp := _stamp_minutes(a)
			var b_stamp := _stamp_minutes(b)
			if (a_stamp >= 0) != (b_stamp >= 0):
				return a_stamp >= 0
			if a_stamp >= 0 and a_stamp != b_stamp:
				return a_stamp < b_stamp
		"severity":
			var a_rank := int(SEVERITY_RANK.get(
				str(a.get("severity", "")), SEVERITY_RANK.size()))
			var b_rank := int(SEVERITY_RANK.get(
				str(b.get("severity", "")), SEVERITY_RANK.size()))
			if a_rank != b_rank:
				return a_rank < b_rank
			return _recency_less(left, right)
		"advisor":
			var a_code := _entry_code(a)
			var b_code := _entry_code(b)
			if a_code != b_code:
				return a_code < b_code
			return _recency_less(left, right)
		"name":
			var a_name := _entry_name(a).to_lower()
			var b_name := _entry_name(b).to_lower()
			if a_name != b_name:
				return a_name < b_name
			var a_name_code := _entry_code(a)
			var b_name_code := _entry_code(b)
			if a_name_code != b_name_code:
				return a_name_code < b_name_code
			return _recency_less(left, right)
	return int(left.get("sequence", 0)) < int(right.get("sequence", 0))


## Newest-first recency: stamped entries by descending simulated stamp,
## unstamped entries after them, then the stored sequence.
func _recency_less(left: Dictionary, right: Dictionary) -> bool:
	var a_entry: Dictionary = left.get("entry", {})
	var b_entry: Dictionary = right.get("entry", {})
	var a_stamp := _stamp_minutes(a_entry)
	var b_stamp := _stamp_minutes(b_entry)
	if (a_stamp >= 0) != (b_stamp >= 0):
		return a_stamp >= 0
	if a_stamp >= 0 and a_stamp != b_stamp:
		return a_stamp > b_stamp
	return int(left.get("sequence", 0)) < int(right.get("sequence", 0))


## Absolute simulated minutes for a valid day/HH:MM pair, or -1 when absent.
func _stamp_minutes(entry: Dictionary) -> int:
	var day := valid_day(entry.get("day", -1))
	var time_text := valid_time(entry.get("time", ""))
	if day < 0 or time_text.is_empty():
		return -1
	var parts := time_text.split(":", true)
	return (day - 1) * MINUTES_PER_DAY + int(parts[0]) * 60 + int(parts[1])


func _entry_code(entry: Dictionary) -> String:
	var code := str(entry.get("code", "")).strip_edges()
	if code.is_empty():
		code = key_code(str(entry.get("key", "")))
	return code


func _entry_name(entry: Dictionary) -> String:
	var code := _entry_code(entry)
	var title := ""
	if not code.is_empty() and _export_i18n != null:
		title = str(_export_i18n.advisor_title(code, "")).strip_edges()
	return title if not title.is_empty() else code


func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(EXPORT_FILENAME)


func export_columns() -> Array:
	return [
		_t("base.ui.advisor.history.export.column.index", "Index"),
		_t("base.ui.advisor.history.export.column.key", "Key"),
		_t("base.ui.advisor.history.export.column.code", "Code"),
		_t("base.ui.advisor.history.export.column.severity", "Severity"),
		_t("base.ui.advisor.history.export.column.title", "Title"),
		_t("base.ui.advisor.history.export.column.detail", "Detail"),
		_t("base.ui.advisor.history.export.column.day", "Day"),
		_t("base.ui.advisor.history.export.column.time", "Time"),
		_t("base.ui.advisor.history.export.column.action", "Action"),
		_t("base.ui.advisor.history.export.column.acknowledged", "Acknowledged"),
		_t("base.ui.advisor.history.export.column.muted", "Muted"),
		_t("base.ui.advisor.history.export.column.dismissed", "Dismissed"),
		_t("base.ui.advisor.history.export.column.missing", "Missing"),
	]


## One exported history row. Absent or malformed fields render `—` plus the
## localized Missing reason in the same cell; nothing is fabricated.
func export_row(index: int, entry: Dictionary) -> Array:
	var missing: Array[String] = []
	var row: Array = []
	row.append(str(index + 1))
	var key := sanitize_key(entry.get("key", null))
	row.append(key if not key.is_empty() else _absent(missing, "key"))
	var code := str(entry.get("code", "")).strip_edges()
	if code.is_empty() and not key.is_empty():
		code = key_code(key)
	row.append(code if not code.is_empty() else _absent(missing, "code"))
	var severity := str(entry.get("severity", "")).strip_edges()
	if severity.is_empty() and not key.is_empty():
		severity = key_severity(key)
	if SEVERITIES.has(severity):
		row.append(_severity_text(severity))
	else:
		row.append(_absent(missing, "severity"))
	var title := ""
	if not code.is_empty() and _export_i18n != null:
		title = str(_export_i18n.advisor_title(code, "")).strip_edges()
	row.append(title if not title.is_empty() else _absent(missing, "title"))
	var detail := ""
	if not code.is_empty() and _export_i18n != null:
		detail = str(_export_i18n.advisor_detail(code, "", {})).strip_edges()
	# A template with an unresolved placeholder is not a modeled detail.
	if detail.contains("{"):
		detail = ""
	row.append(detail if not detail.is_empty() else _absent(missing, "detail"))
	var day := valid_day(entry.get("day", -1))
	row.append(str(day) if day >= 0 else _absent(missing, "day"))
	var time_text := valid_time(entry.get("time", ""))
	row.append(time_text if not time_text.is_empty() else _absent(missing, "time"))
	var action := str(entry.get("action", ""))
	if ACTIONS.has(action):
		row.append(_action_text(action))
	else:
		row.append(_absent(missing, "action"))
	row.append(_yes_no(action == "ack" or _export_acknowledged.has(key)))
	row.append(_yes_no(_export_muted.has(key)))
	row.append(_yes_no(action == "dismiss" or _export_dismissed.has(key)))
	row.append(" ".join(missing) if not missing.is_empty() else NOT_AVAILABLE)
	return row


func export_rows() -> Array:
	var rows: Array = []
	var ordered := ordered_entries()
	for index in ordered.size():
		var entry = ordered[index]
		rows.append(export_row(index, entry if entry is Dictionary else {}))
	return rows


func _absent(missing: Array[String], field: String) -> String:
	missing.append(_t(
		"base.ui.advisor.history.export.missing.%s" % field,
		"%s unavailable." % field.capitalize()
	))
	return NOT_AVAILABLE


func _severity_text(severity: String) -> String:
	return _t(
		"base.ui.advisor.severity.%s" % severity,
		severity.capitalize()
	)


func _action_text(action: String) -> String:
	if action == "ack":
		return _t("base.ui.advisor.history.action.ack", "Acknowledged (saved)")
	if action == "dismiss":
		return _t("base.ui.advisor.history.action.dismiss", "Dismissed (session)")
	return action


func _yes_no(value: bool) -> String:
	return _t(
		"base.ui.advisor.history.export.yes" if value else "base.ui.advisor.history.export.no",
		"Yes" if value else "No"
	)


func export_summary() -> String:
	return _t(
		"base.ui.advisor.history.export.summary",
		"{title} — {rows} rows · {acknowledged} acknowledged · {muted} muted",
		{
			"title": _t("base.ui.advisor.history.title", "Acknowledged history"),
			"rows": str(_export_entries.size()),
			"acknowledged": str(_export_acknowledged.size()),
			"muted": str(_export_muted.size()),
		}
	)


## Quote a TSV cell when it contains a tab, LF, CR, quote, or backslash: quotes
## double and backslashes become `\\`, so a literal `\t` can never be mistaken
## for a column break. Plain cells stay byte-identical.
static func escape_tsv(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n") or value.contains("\r")
		or value.contains("\"") or value.contains("\\")
	):
		return value
	return "\"" + value.replace("\\", "\\\\").replace("\"", "\"\"") + "\""


static func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(escape_tsv(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(escape_tsv(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


## Summary comment plus header and rows, LF endings, trailing newline. Empty
## entries produce an empty string so callers refuse instead of writing a
## header-only file.
func export_text() -> String:
	var rows := export_rows()
	if rows.is_empty():
		return ""
	var summary := export_summary().replace("\t", " ").replace("\r", " ").replace("\n", " ").strip_edges()
	return "# " + summary + "\n" + format_tsv(export_columns(), rows) + "\n"


## Copy the full history as TSV. The exact text is always recorded locally; the
## injectable `clipboard_seam(text) -> bool` is the headless test hook, and the
## real DisplayServer clipboard is used only when available. A headless or
## refused clipboard reports an honest unavailable status.
func copy_export(clipboard_seam := Callable()) -> Dictionary:
	var rows := export_rows()
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"text": "",
		"rows": rows.size(),
		"clipboard": false,
		"written": false,
	}
	if rows.is_empty():
		_last_copy_result = result.duplicate(true)
		return result
	var text := export_text()
	result["ok"] = true
	result["text"] = text
	_last_copied_text = text
	var headless := DisplayServer.get_name() == "headless"
	if clipboard_seam.is_valid():
		var accepted = clipboard_seam.call(text)
		if accepted == null or bool(accepted):
			result["clipboard"] = true
			result["written"] = true
			result["status"] = "copied"
		else:
			result["status"] = "unavailable"
			result["reason"] = "seam_refused"
	elif not headless and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(text)
		result["clipboard"] = true
		result["written"] = true
		result["status"] = "copied"
	else:
		result["status"] = "unavailable"
		result["reason"] = "headless" if headless else "no_clipboard"
	_last_copy_result = result.duplicate(true)
	return result


## Export the full history through a sibling `.tmp` plus rename so a partial
## file never appears under the final name. `path` overrides the configured
## target (a directory or trailing slash joins the filename). Refusal statuses
## are `empty`, `too_large` (`rows_cap` / `bytes_cap`), and `failed`
## (`mkdir_failed` / `open_failed` / `write_failed` / `rename_failed`).
func export_tsv(path: String = "") -> Dictionary:
	var rows := export_rows()
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"path": "",
		"file": "",
		"rows": rows.size(),
		"bytes": 0,
		"written": false,
		"text": "",
	}
	if rows.is_empty():
		_last_export_result = result.duplicate(true)
		return result
	var content := export_text()
	if rows.size() > _export_max_rows:
		result["status"] = "too_large"
		result["reason"] = "rows_cap"
		_last_export_result = result.duplicate(true)
		return result
	if content.to_utf8_buffer().size() > _export_max_bytes:
		result["status"] = "too_large"
		result["reason"] = "bytes_cap"
		_last_export_result = result.duplicate(true)
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(EXPORT_FILENAME)
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
	if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
		fail_reason = "mkdir_failed"
	else:
		var tmp_path := abs_path + ".tmp"
		var file := FileAccess.open(tmp_path, FileAccess.WRITE)
		if file == null:
			fail_reason = "open_failed"
		else:
			file.store_string(content)
			file.flush()
			var write_error := file.get_error()
			file.close()
			if write_error != OK:
				fail_reason = "write_failed"
				DirAccess.remove_absolute(tmp_path)
			elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
				fail_reason = "rename_failed"
				DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["reason"] = fail_reason
		_last_export_result = result.duplicate(true)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["written"] = true
	result["text"] = content
	_last_exported_text = content
	_last_export_path = abs_path
	_last_export_result = result.duplicate(true)
	return result


## Localized, bounded status copy for a Copy result.
func copy_status_text(result: Dictionary) -> String:
	match str(result.get("status", "")):
		"copied":
			return _t(
				"base.ui.advisor.history.copied",
				"Copied {rows} history rows.",
				{"rows": str(int(result.get("rows", 0)))}
			)
		"unavailable":
			return _t(
				"base.ui.advisor.history.copy_clipboard_unavailable",
				"Clipboard unavailable; {rows} rows recorded.",
				{"rows": str(int(result.get("rows", 0)))}
			)
	return _t(
		"base.ui.advisor.history.copy_empty", "No advisor history to copy.")


## Localized, bounded status copy for an Export result.
func export_status_text(result: Dictionary) -> String:
	match str(result.get("status", "")):
		"exported":
			return _t(
				"base.ui.advisor.history.exported",
				"Exported {rows} history rows to {file}.",
				{
					"rows": str(int(result.get("rows", 0))),
					"file": str(result.get("path", "")).get_file(),
				}
			)
		"too_large":
			return _t(
				"base.ui.advisor.history.export_too_large",
				"Advisor history too large to export."
			)
		"failed":
			return _t(
				"base.ui.advisor.history.export_failed",
				"History export failed: {reason}.",
				{"reason": str(result.get("reason", ""))}
			)
	return _t(
		"base.ui.advisor.history.export_empty", "No advisor history to export.")


## Bounded a11y name/description for the Copy and Export actions.
func action_a11y() -> Dictionary:
	return {
		"copy": {
			"name": _bounded_a11y(_t(
				"base.ui.advisor.history.a11y.copy", "Copy advisor history"
			)),
			"description": _bounded_a11y(_t(
				"base.ui.advisor.history.a11y.copy_desc",
				"Copies every advisor history row as TSV text."
			)),
		},
		"export": {
			"name": _bounded_a11y(_t(
				"base.ui.advisor.history.a11y.export", "Export advisor history"
			)),
			"description": _bounded_a11y(_t(
				"base.ui.advisor.history.a11y.export_desc",
				"Writes every advisor history row to a TSV file."
			)),
		},
	}


func _bounded_a11y(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_MAX:
		return trimmed.substr(0, A11Y_MAX).strip_edges()
	return trimmed


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _export_i18n == null:
		var text := fallback
		for token in params.keys():
			text = text.replace("{%s}" % str(token), str(params[token]))
		return text
	var value: String = str(_export_i18n.t(key, params))
	return fallback if value.is_empty() else value
