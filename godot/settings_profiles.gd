extends RefCounted

## Versioned settings export/import document (docs/102).
##
## The document is deterministic JSON with a SHA-256 seal over its canonical
## (sorted-key, compact) body:
##
##     {
##       "format": "townsmith.settings",
##       "version": 1,
##       "settings": {
##         "audio": {
##           "master_volume": 80, "muted": false,
##           "sound_cues": true, "sound_cue_volume": 80
##         },
##         "display": {
##           "window_mode": "windowed", "vsync": true,
##           "fps_cap": 0, "ui_scale": 1.0
##         },
##         "input": {"sensitivity": 1.0, "invert_y": false},
##         "ui": {"language": "en"},
##         "accessibility": {
##           "color_mode": "off", "reduced_motion": false,
##           "toast_announcements": "polite", "toast_verbosity": "normal"
##         },
##         "gameplay": {
##           "autosave_seconds": 30, "slot_sort": "name",
##           "day_night": true, "weather_visuals": true,
##           "weather_affects_sim": true, "camera_edge_scroll": false,
##           "camera_zoom_to_cursor": false, "zone_auto_grow": false
##         },
##         "privacy": {"crash_reports": "ask"},
##         "notifications": {
##           "construction": "banner_history", "economy": "banner_history",
##           "citizens": "banner_history", "multiplayer": "banner_history",
##           "system": "banner_history"
##         }
##       },
##       "checksum": "<64 lowercase hex chars>"
##     }
##
## Only the MenuSettings-owned keys above are exported. Unknown sections,
## unrelated config entries, keybinds, saves, blueprints, and private data are
## excluded. Import validates the whole document before the UI mutates live
## settings: format, version, size, UTF-8, JSON object, exact field/key sets,
## checksum, and every value type/range. Anything malformed is refused with a
## stable code; nothing is repaired or coerced into defaults.

const MenuSettings = preload("res://menu_settings.gd")
const ColorMode = preload("res://color_mode.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Profile = preload("res://profile.gd")

const FORMAT := "townsmith.settings"
const VERSION := 1
const DEFAULT_EXPORT_PATH := "user://exports/settings_profile.json"
const EXPORT_FILENAME := "settings_profile.json"
const FILE_LIMIT := 64 * 1024
const SECTION_ORDER := [
	"audio", "display", "input", "ui", "accessibility", "gameplay",
	"privacy", "notifications",
]
const SECTION_KEYS := {
	"audio": ["master_volume", "muted", "sound_cues", "sound_cue_volume"],
	"display": ["window_mode", "vsync", "fps_cap", "ui_scale"],
	"input": ["sensitivity", "invert_y"],
	"ui": ["language"],
	"accessibility": [
		"color_mode", "reduced_motion", "toast_announcements", "toast_verbosity",
		"ui_theme",
	],
	"gameplay": [
		"autosave_seconds", "slot_sort", "day_night", "weather_visuals",
		"weather_affects_sim", "camera_edge_scroll", "camera_zoom_to_cursor",
		"zone_auto_grow",
	],
	"privacy": ["crash_reports"],
	"notifications": [
		"construction", "economy", "citizens", "multiplayer", "system",
	],
}
const TOP_FIELDS := ["format", "version", "settings", "checksum"]

const CODE_OK := 0
const CODE_IO := 1
const CODE_SIZE := 2
const CODE_ENCODING := 3
const CODE_SCHEMA := 4
const CODE_FORMAT := 5
const CODE_VERSION := 6
const CODE_CHECKSUM := 7
const CODE_MISSING := 8
const CODE_UNKNOWN := 9
const CODE_TYPE := 10
const CODE_RANGE := 11


# --- document build / canonical form ---------------------------------------

## Nested MenuSettings-owned settings from the flat state dictionary used by
## `MenuSettings.load_from`/`defaults` and the main-menu fields. Unrelated keys
## are ignored; missing flat keys use the documented defaults.
static func settings_from_state(state: Dictionary) -> Dictionary:
	var defaults := MenuSettings.defaults()
	var prefs: Dictionary = defaults["notification_prefs"]
	var raw_prefs = state.get("notification_prefs", prefs)
	if typeof(raw_prefs) == TYPE_DICTIONARY:
		prefs = raw_prefs
	var notifications := {}
	for category in SECTION_KEYS["notifications"]:
		notifications[category] = str(
			prefs.get(category, MenuSettings.DEFAULT_NOTIFICATION_MODE)
		)
	return {
		"audio": {
			"master_volume": int(state.get("volume", defaults["volume"])),
			"muted": bool(state.get("muted", defaults["muted"])),
			"sound_cues": bool(state.get("sound_cues", defaults["sound_cues"])),
			"sound_cue_volume": int(
				state.get("sound_cue_volume", defaults["sound_cue_volume"])
			),
		},
		"display": {
			"window_mode": str(
				state.get("window_mode", defaults["window_mode"])
			),
			"vsync": bool(state.get("vsync", defaults["vsync"])),
			"fps_cap": int(state.get("fps_cap", defaults["fps_cap"])),
			"ui_scale": float(state.get("ui_scale", defaults["ui_scale"])),
		},
		"input": {
			"sensitivity": float(
				state.get("sensitivity", defaults["sensitivity"])
			),
			"invert_y": bool(state.get("invert_y", defaults["invert_y"])),
		},
		"ui": {
			"language": str(state.get("language", defaults["language"])),
		},
		"accessibility": {
			"color_mode": str(
				state.get("color_mode", defaults["color_mode"])
			),
			"reduced_motion": bool(
				state.get("reduced_motion", defaults["reduced_motion"])
			),
			"toast_announcements": str(
				state.get(
					"toast_announcements", defaults["toast_announcements"]
				)
			),
			"toast_verbosity": str(
				state.get("toast_verbosity", defaults["toast_verbosity"])
			),
			"ui_theme": str(state.get("ui_theme", defaults["ui_theme"])),
		},
		"gameplay": {
			"autosave_seconds": int(
				state.get("autosave_seconds", defaults["autosave_seconds"])
			),
			"slot_sort": str(state.get("slot_sort", defaults["slot_sort"])),
			"day_night": bool(state.get("day_night", defaults["day_night"])),
			"weather_visuals": bool(
				state.get("weather_visuals", defaults["weather_visuals"])
			),
			"weather_affects_sim": bool(
				state.get(
					"weather_affects_sim", defaults["weather_affects_sim"]
				)
			),
			"camera_edge_scroll": bool(
				state.get(
					"camera_edge_scroll", defaults["camera_edge_scroll"]
				)
			),
			"camera_zoom_to_cursor": bool(
				state.get(
					"camera_zoom_to_cursor",
					defaults["camera_zoom_to_cursor"]
				)
			),
			"zone_auto_grow": bool(
				state.get("zone_auto_grow", defaults["zone_auto_grow"])
			),
		},
		"privacy": {
			"crash_reports": str(
				state.get("crash_reports", defaults["crash_reports"])
			),
		},
		"notifications": notifications,
	}


## Flat state dictionary matching the main-menu fields and `MenuSettings`
## parameter names, for applying a validated document.
static func state_to_flat(settings: Dictionary) -> Dictionary:
	var audio: Dictionary = settings["audio"]
	var display: Dictionary = settings["display"]
	var input: Dictionary = settings["input"]
	var ui: Dictionary = settings["ui"]
	var accessibility: Dictionary = settings["accessibility"]
	var gameplay: Dictionary = settings["gameplay"]
	var privacy: Dictionary = settings["privacy"]
	var notifications: Dictionary = settings["notifications"]
	var prefs := {}
	for category in SECTION_KEYS["notifications"]:
		prefs[category] = str(notifications[category])
	return {
		"volume": int(audio["master_volume"]),
		"muted": bool(audio["muted"]),
		"sound_cues": bool(audio["sound_cues"]),
		"sound_cue_volume": int(audio["sound_cue_volume"]),
		"window_mode": str(display["window_mode"]),
		"vsync": bool(display["vsync"]),
		"fps_cap": int(display["fps_cap"]),
		"ui_scale": float(display["ui_scale"]),
		"sensitivity": float(input["sensitivity"]),
		"invert_y": bool(input["invert_y"]),
		"language": str(ui["language"]),
		"color_mode": str(accessibility["color_mode"]),
		"reduced_motion": bool(accessibility["reduced_motion"]),
		"toast_announcements": str(accessibility["toast_announcements"]),
		"toast_verbosity": str(accessibility["toast_verbosity"]),
		"ui_theme": str(accessibility["ui_theme"]),
		"autosave_seconds": int(gameplay["autosave_seconds"]),
		"slot_sort": str(gameplay["slot_sort"]),
		"day_night": bool(gameplay["day_night"]),
		"weather_visuals": bool(gameplay["weather_visuals"]),
		"weather_affects_sim": bool(gameplay["weather_affects_sim"]),
		"camera_edge_scroll": bool(gameplay["camera_edge_scroll"]),
		"camera_zoom_to_cursor": bool(gameplay["camera_zoom_to_cursor"]),
		"zone_auto_grow": bool(gameplay["zone_auto_grow"]),
		"crash_reports": str(privacy["crash_reports"]),
		"notification_prefs": prefs,
	}


## Attach the checksum over the canonical sorted compact body.
static func seal(payload: Dictionary) -> Dictionary:
	var body := _normalize(payload) as Dictionary
	body.erase("checksum")
	var sealed := body.duplicate(true)
	sealed["checksum"] = _canonical(body).sha256_text()
	return sealed


## Complete document for a flat settings state.
static func build(state: Dictionary) -> Dictionary:
	return seal({
		"format": FORMAT,
		"version": VERSION,
		"settings": settings_from_state(state),
	})


## Deterministic human-readable UTF-8 text (2-space indent, sorted keys).
static func to_text(payload: Dictionary) -> String:
	return JSON.stringify(payload, "  ", true, true) + "\n"


## SHA-256 the canonical body of `document` (ignoring its checksum).
static func checksum_for(document: Dictionary) -> String:
	var body := _normalize(document) as Dictionary
	body.erase("checksum")
	return _canonical(body).sha256_text()


static func count_settings(settings: Dictionary) -> int:
	var total := 0
	for section in SECTION_ORDER:
		if not settings.has(section) or typeof(settings[section]) != TYPE_DICTIONARY:
			continue
		for key in SECTION_KEYS[section]:
			if (settings[section] as Dictionary).has(key):
				total += 1
	return total


# --- export ---------------------------------------------------------------

## Default export path scoped to the active (or supplied) profile.
## The legacy `default` profile keeps `user://exports/settings_profile.json`
## byte-compatibly; every named profile exports under its own directory as
## `user://profiles/<id>/exports/settings_profile.json` so profiles never
## overwrite each other's exported settings.
static func export_path_for(profile_id: String = "") -> String:
	var id := Profile.active_profile() if profile_id.is_empty() else profile_id
	var profile := Profile.sanitize(id)
	if profile == Profile.DEFAULT_PROFILE:
		return DEFAULT_EXPORT_PATH
	var profile_root := str(Profile.profile_paths(profile)["settings"]).get_base_dir()
	if profile_root.is_empty():
		return DEFAULT_EXPORT_PATH
	return profile_root.path_join("exports").path_join(EXPORT_FILENAME)


## Export a flat settings state atomically to `path` (default
## `user://exports/settings_profile.json`). Returns `{status, code, detail,
## path, checksum, count, bytes}`. An existing file is replaced only after the
## complete temporary sibling is written; failures leave it untouched.
static func export_state(
	state: Dictionary,
	path: String = DEFAULT_EXPORT_PATH,
	max_bytes: int = FILE_LIMIT
) -> Dictionary:
	var document := build(state)
	var checked := validate_document(document)
	if str(checked.get("status", "error")) != "ok":
		checked["path"] = path
		return checked
	return write_document(document, path, max_bytes)


## Alias used by the main-menu overlay and tests.
static func export_settings(
	state: Dictionary,
	path: String = DEFAULT_EXPORT_PATH,
	max_bytes: int = FILE_LIMIT
) -> Dictionary:
	return export_state(state, path, max_bytes)


## Validate and atomically write an already-built document.
static func write_document(
	document: Dictionary,
	path: String = DEFAULT_EXPORT_PATH,
	max_bytes: int = FILE_LIMIT
) -> Dictionary:
	if path.is_empty():
		return _result("error", CODE_IO, {"detail": "empty path"})
	var checked := validate_document(document)
	if str(checked.get("status", "error")) != "ok":
		return checked
	var canonical_doc: Dictionary = checked["document"]
	var text := to_text(canonical_doc)
	var bytes := text.to_utf8_buffer()
	if bytes.size() > max_bytes or bytes.size() > FILE_LIMIT:
		return _result("error", CODE_SIZE, {
			"detail": "document is %d bytes" % bytes.size(),
			"path": path,
		})
	var absolute := ProjectSettings.globalize_path(path)
	var directory := absolute.get_base_dir()
	if directory.is_empty():
		return _result("error", CODE_IO, {"detail": "no parent directory", "path": path})
	if not DirAccess.dir_exists_absolute(directory):
		var dir_error := DirAccess.make_dir_recursive_absolute(directory)
		if dir_error != OK and dir_error != ERR_ALREADY_EXISTS:
			return _result("error", CODE_IO, {
				"detail": "cannot create export directory",
				"path": path,
			})
	var tmp_path := absolute + ".tmp"
	var file := FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		return _result("error", CODE_IO, {"detail": "cannot open temporary file", "path": path})
	file.store_buffer(bytes)
	var write_error := file.get_error()
	file.flush()
	var flush_error := file.get_error()
	file.close()
	if write_error != OK or flush_error != OK:
		if FileAccess.file_exists(tmp_path):
			DirAccess.remove_absolute(tmp_path)
		return _result("error", CODE_IO, {"detail": "write failed", "path": path})
	var rename_error := DirAccess.rename_absolute(tmp_path, absolute)
	if rename_error != OK:
		if FileAccess.file_exists(tmp_path):
			DirAccess.remove_absolute(tmp_path)
		return _result("error", CODE_IO, {
			"detail": "atomic rename failed",
			"path": path,
		})
	return _result("ok", CODE_OK, {
		"path": path,
		"absolute": absolute,
		"checksum": str(canonical_doc["checksum"]),
		"count": count_settings(canonical_doc["settings"]),
		"bytes": bytes.size(),
	})


# --- read / parse / validate ----------------------------------------------

## Read and validate a file without touching any live setting or file.
static func read_file(path: String, max_bytes: int = FILE_LIMIT) -> Dictionary:
	if path.is_empty():
		return _result("error", CODE_IO, {"detail": "empty path"})
	if not FileAccess.file_exists(path):
		return _result("error", CODE_IO, {"detail": "file not found", "path": path})
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _result("error", CODE_IO, {"detail": "unreadable file", "path": path})
	var length := file.get_length()
	if length <= 0 or length > max_bytes or length > FILE_LIMIT:
		file.close()
		return _result("error", CODE_SIZE, {
			"detail": "empty or oversized",
			"path": path,
		})
	var bytes := file.get_buffer(length)
	file.close()
	if bytes.size() != length:
		return _result("error", CODE_IO, {"detail": "short read", "path": path})
	var parsed := parse_bytes(bytes, max_bytes)
	parsed["path"] = path
	parsed["file"] = path.get_file()
	return parsed


static func import_file(path: String, max_bytes: int = FILE_LIMIT) -> Dictionary:
	return read_file(path, max_bytes)


## Validate raw UTF-8 bytes. Pure; never writes anything.
static func parse_bytes(
	bytes: PackedByteArray, max_bytes: int = FILE_LIMIT
) -> Dictionary:
	if bytes.is_empty() or bytes.size() > max_bytes or bytes.size() > FILE_LIMIT:
		return _result("error", CODE_SIZE, {"detail": "empty or oversized"})
	if not _is_valid_utf8(bytes):
		return _result("error", CODE_ENCODING, {"detail": "invalid UTF-8"})
	var text := bytes.get_string_from_utf8()
	if text.to_utf8_buffer() != bytes:
		return _result("error", CODE_ENCODING, {"detail": "invalid UTF-8"})
	return parse_text(text, max_bytes)


## Validate a JSON document string. Pure; never writes anything.
static func parse_text(text: String, max_bytes: int = FILE_LIMIT) -> Dictionary:
	var bytes := text.to_utf8_buffer()
	if bytes.size() > max_bytes or bytes.size() > FILE_LIMIT:
		return _result("error", CODE_SIZE, {"detail": "oversized"})
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		return _result("error", CODE_SIZE, {"detail": "empty"})
	var json := JSON.new()
	if json.parse(trimmed) != OK:
		return _result("error", CODE_SCHEMA, {
			"detail": "invalid JSON at line %d" % json.get_error_line(),
		})
	if typeof(json.data) != TYPE_DICTIONARY:
		return _result("error", CODE_SCHEMA, {"detail": "not a JSON object"})
	return validate_document(json.data)


## Validate a parsed document dictionary. Pure.
static func validate_document(body: Dictionary) -> Dictionary:
	for raw_key in body.keys():
		var key := str(raw_key)
		if not TOP_FIELDS.has(key):
			return _fail(CODE_UNKNOWN, "unknown field %s" % _bounded(key))
	for field in TOP_FIELDS:
		if not body.has(field):
			return _fail(CODE_MISSING, "missing field %s" % field)
	if typeof(body["format"]) != TYPE_STRING:
		return _fail(CODE_TYPE, "format")
	if str(body["format"]) != FORMAT:
		return _fail(CODE_FORMAT, "format is %s" % _bounded(str(body["format"])))
	if not _is_integral(body["version"]):
		return _fail(CODE_TYPE, "version")
	if int(body["version"]) != VERSION:
		return _fail(
			CODE_VERSION,
			"version is %s" % str(body["version"]),
			{"version": str(int(body["version"]))}
		)
	if typeof(body["checksum"]) != TYPE_STRING:
		return _fail(CODE_CHECKSUM, "checksum")
	var checksum := str(body["checksum"])
	if checksum.length() != 64 or not _is_lower_hex(checksum):
		return _fail(CODE_CHECKSUM, "checksum is malformed")
	var body_without_checksum := {
		"format": body["format"],
		"version": body["version"],
		"settings": body["settings"],
	}
	if _canonical(body_without_checksum).sha256_text() != checksum:
		return _fail(CODE_CHECKSUM, "checksum mismatch")
	if typeof(body["settings"]) != TYPE_DICTIONARY:
		return _fail(CODE_TYPE, "settings")
	var validated := _validate_settings(body["settings"] as Dictionary)
	if str(validated.get("status", "error")) != "ok":
		return validated
	var settings: Dictionary = (validated["value"] as Dictionary).duplicate(true)
	var document := _normalize({
		"format": FORMAT,
		"version": VERSION,
		"settings": settings,
		"checksum": checksum,
	}) as Dictionary
	settings = document["settings"] as Dictionary
	return _result("ok", CODE_OK, {
		"document": document,
		"settings": settings,
		"flat": state_to_flat(settings),
		"checksum": checksum,
		"count": count_settings(settings),
	})


static func _validate_settings(raw: Dictionary) -> Dictionary:
	for raw_section in raw.keys():
		var section := str(raw_section)
		if not SECTION_KEYS.has(section):
			return _fail(CODE_UNKNOWN, "unknown section %s" % _bounded(section))
	var normalized := {}
	for section in SECTION_ORDER:
		if not raw.has(section):
			return _fail(CODE_MISSING, "missing section %s" % section)
		if typeof(raw[section]) != TYPE_DICTIONARY:
			return _fail(CODE_TYPE, section)
		var raw_section: Dictionary = raw[section]
		var expected: Array = SECTION_KEYS[section]
		for raw_key in raw_section.keys():
			var key := str(raw_key)
			if not expected.has(key):
				return _fail(
					CODE_UNKNOWN, "%s.%s" % [section, _bounded(key)]
				)
		for key in expected:
			if not raw_section.has(key):
				return _fail(CODE_MISSING, "%s.%s" % [section, key])
		var checked := _validate_section(section, raw_section)
		if str(checked.get("status", "error")) != "ok":
			return checked
		normalized[section] = checked["value"]
	return {"status": "ok", "code": CODE_OK, "detail": "", "value": normalized}


static func _validate_section(section: String, raw: Dictionary) -> Dictionary:
	var out := {}
	match section:
		"audio":
			var a := _check_int_range(raw["master_volume"], 0, 100, "audio.master_volume")
			if _is_error(a): return a
			var b := _check_bool(raw["muted"], "audio.muted")
			if _is_error(b): return b
			var c := _check_bool(raw["sound_cues"], "audio.sound_cues")
			if _is_error(c): return c
			var d := _check_int_range(
				raw["sound_cue_volume"], 0, 100, "audio.sound_cue_volume"
			)
			if _is_error(d): return d
			out = {
				"master_volume": a["value"],
				"muted": b["value"],
				"sound_cues": c["value"],
				"sound_cue_volume": d["value"],
			}
		"display":
			var a := _check_string_choice(
				raw["window_mode"], MenuSettings.WINDOW_MODES, "display.window_mode"
			)
			if _is_error(a): return a
			var b := _check_bool(raw["vsync"], "display.vsync")
			if _is_error(b): return b
			var c := _check_int_choice(
				raw["fps_cap"], MenuSettings.FPS_CAPS, "display.fps_cap"
			)
			if _is_error(c): return c
			var d := _check_ui_scale(raw["ui_scale"], "display.ui_scale")
			if _is_error(d): return d
			out = {
				"window_mode": a["value"],
				"vsync": b["value"],
				"fps_cap": c["value"],
				"ui_scale": d["value"],
			}
		"input":
			var a := _check_sensitivity(
				raw["sensitivity"], "input.sensitivity"
			)
			if _is_error(a): return a
			var b := _check_bool(raw["invert_y"], "input.invert_y")
			if _is_error(b): return b
			out = {"sensitivity": a["value"], "invert_y": b["value"]}
		"ui":
			var a := _check_language(raw["language"], "ui.language")
			if _is_error(a): return a
			out = {"language": a["value"]}
		"accessibility":
			var a := _check_string_choice(
				raw["color_mode"], ColorMode.MODES, "accessibility.color_mode"
			)
			if _is_error(a): return a
			var b := _check_bool(
				raw["reduced_motion"], "accessibility.reduced_motion"
			)
			if _is_error(b): return b
			var c := _check_string_choice(
				raw["toast_announcements"],
				MenuSettings.TOAST_ANNOUNCEMENT_MODES,
				"accessibility.toast_announcements"
			)
			if _is_error(c): return c
			var d := _check_string_choice(
				raw["toast_verbosity"],
				MenuSettings.TOAST_VERBOSITY_LEVELS,
				"accessibility.toast_verbosity"
			)
			if _is_error(d): return d
			var e := _check_string_choice(
				raw["ui_theme"],
				MenuSettings.UI_THEME_MODES,
				"accessibility.ui_theme"
			)
			if _is_error(e): return e
			out = {
				"color_mode": a["value"],
				"reduced_motion": b["value"],
				"toast_announcements": c["value"],
				"toast_verbosity": d["value"],
				"ui_theme": e["value"],
			}
		"gameplay":
			var a := _check_int_choice(
				raw["autosave_seconds"],
				MenuSettings.AUTOSAVE_CHOICES,
				"gameplay.autosave_seconds"
			)
			if _is_error(a): return a
			var b := _check_string_choice(
				raw["slot_sort"], MenuSettings.SLOT_SORTS, "gameplay.slot_sort"
			)
			if _is_error(b): return b
			var c := _check_bool(raw["day_night"], "gameplay.day_night")
			if _is_error(c): return c
			var d := _check_bool(
				raw["weather_visuals"], "gameplay.weather_visuals"
			)
			if _is_error(d): return d
			var e := _check_bool(
				raw["weather_affects_sim"], "gameplay.weather_affects_sim"
			)
			if _is_error(e): return e
			var f := _check_bool(
				raw["camera_edge_scroll"], "gameplay.camera_edge_scroll"
			)
			if _is_error(f): return f
			var g := _check_bool(
				raw["camera_zoom_to_cursor"],
				"gameplay.camera_zoom_to_cursor"
			)
			if _is_error(g): return g
			var h := _check_bool(
				raw["zone_auto_grow"], "gameplay.zone_auto_grow"
			)
			if _is_error(h): return h
			out = {
				"autosave_seconds": a["value"],
				"slot_sort": b["value"],
				"day_night": c["value"],
				"weather_visuals": d["value"],
				"weather_affects_sim": e["value"],
				"camera_edge_scroll": f["value"],
				"camera_zoom_to_cursor": g["value"],
				"zone_auto_grow": h["value"],
			}
		"privacy":
			var a := _check_string_choice(
				raw["crash_reports"],
				MenuSettings.CRASH_REPORT_MODES,
				"privacy.crash_reports"
			)
			if _is_error(a): return a
			out = {"crash_reports": a["value"]}
		"notifications":
			for category in SECTION_KEYS["notifications"]:
				var checked := _check_string_choice(
					raw[category],
					MenuSettings.NOTIFICATION_MODES,
					"notifications." + str(category)
				)
				if _is_error(checked): return checked
				out[category] = checked["value"]
	return _ok(out)


# --- validation helpers ----------------------------------------------------

static func _check_bool(raw, key: String) -> Dictionary:
	if typeof(raw) != TYPE_BOOL:
		return _fail(CODE_TYPE, key)
	return _ok(raw)


static func _check_int(raw, key: String) -> Dictionary:
	if not _is_integral(raw):
		return _fail(CODE_TYPE, key)
	return _ok(int(raw))


static func _check_int_range(
	raw, minimum: int, maximum: int, key: String
) -> Dictionary:
	var checked := _check_int(raw, key)
	if _is_error(checked): return checked
	var value := int(checked["value"])
	if value < minimum or value > maximum:
		return _fail(CODE_RANGE, key)
	return _ok(value)


static func _check_int_choice(raw, choices: Array, key: String) -> Dictionary:
	var checked := _check_int(raw, key)
	if _is_error(checked): return checked
	var value := int(checked["value"])
	if not choices.has(value):
		return _fail(CODE_RANGE, key)
	return _ok(value)


static func _check_string(raw, key: String) -> Dictionary:
	if typeof(raw) != TYPE_STRING:
		return _fail(CODE_TYPE, key)
	return _ok(str(raw))


static func _check_string_choice(
	raw, choices: Array, key: String
) -> Dictionary:
	var checked := _check_string(raw, key)
	if _is_error(checked): return checked
	var value := str(checked["value"])
	if not choices.has(value):
		return _fail(CODE_RANGE, key)
	return _ok(value)


static func _check_number(raw, key: String) -> Dictionary:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return _fail(CODE_TYPE, key)
	var value := float(raw)
	if not is_finite(value):
		return _fail(CODE_RANGE, key)
	return _ok(value)


static func _check_ui_scale(raw, key: String) -> Dictionary:
	var checked := _check_number(raw, key)
	if _is_error(checked): return checked
	var value := float(checked["value"])
	for percent in MenuSettings.UI_SCALE_PERCENTS:
		var allowed := float(percent) / 100.0
		if absf(value - allowed) <= 0.000001:
			return _ok(allowed)
	return _fail(CODE_RANGE, key)


static func _check_sensitivity(raw, key: String) -> Dictionary:
	var checked := _check_number(raw, key)
	if _is_error(checked): return checked
	var value := float(checked["value"])
	if value < MenuSettings.SENSITIVITY_MIN - 0.000001 \
			or value > MenuSettings.SENSITIVITY_MAX + 0.000001:
		return _fail(CODE_RANGE, key)
	var steps: float = roundf(
		(value - MenuSettings.SENSITIVITY_MIN) / MenuSettings.SENSITIVITY_STEP
	)
	var snapped: float = MenuSettings.SENSITIVITY_MIN \
		+ steps * MenuSettings.SENSITIVITY_STEP
	if absf(value - snapped) > 0.000001:
		return _fail(CODE_RANGE, key)
	return _ok(snapped)


static func _check_language(raw, key: String) -> Dictionary:
	var checked := _check_string(raw, key)
	if _is_error(checked): return checked
	var value := str(checked["value"])
	if value.is_empty() or MenuSettings.sanitize_language(value) != value:
		return _fail(CODE_RANGE, key)
	var available := false
	for code in WorldI18n.available_locales():
		var normalized := str(code).strip_edges().to_lower().replace("-", "_")
		if normalized == value:
			available = true
			break
	if not available:
		return _fail(CODE_RANGE, key)
	return _ok(value)


static func _ok(value) -> Dictionary:
	return {"status": "ok", "code": CODE_OK, "detail": "", "value": value}


static func _fail(
	code: int, detail: String, extra: Dictionary = {}
) -> Dictionary:
	var result := {
		"status": "error",
		"code": code,
		"detail": detail,
		"value": null,
	}
	result.merge(extra, true)
	return result


static func _is_error(result: Dictionary) -> bool:
	return str(result.get("status", "error")) != "ok"


# --- messages --------------------------------------------------------------

static func message_key(code: int) -> String:
	match code:
		CODE_IO:
			return "base.ui.menu.settings.transfer.error.io"
		CODE_SIZE:
			return "base.ui.menu.settings.transfer.error.size"
		CODE_ENCODING:
			return "base.ui.menu.settings.transfer.error.encoding"
		CODE_SCHEMA:
			return "base.ui.menu.settings.transfer.error.schema"
		CODE_FORMAT:
			return "base.ui.menu.settings.transfer.error.format"
		CODE_VERSION:
			return "base.ui.menu.settings.transfer.error.version"
		CODE_CHECKSUM:
			return "base.ui.menu.settings.transfer.error.checksum"
		CODE_MISSING:
			return "base.ui.menu.settings.transfer.error.missing"
		CODE_UNKNOWN:
			return "base.ui.menu.settings.transfer.error.unknown"
		CODE_TYPE:
			return "base.ui.menu.settings.transfer.error.type"
		CODE_RANGE:
			return "base.ui.menu.settings.transfer.error.range"
	return "base.ui.menu.settings.transfer.error.schema"


static func message_args(result: Dictionary) -> Dictionary:
	return {
		"detail": _bounded(str(result.get("detail", "")), 72),
		"version": str(result.get("version", "")),
		"expected": str(VERSION),
	}


# --- helpers ---------------------------------------------------------------

static func _result(status: String, code: int, extra: Dictionary = {}) -> Dictionary:
	var result := {
		"status": status,
		"code": code,
		"detail": "",
		"path": "",
		"file": "",
		"checksum": "",
		"count": 0,
		"bytes": 0,
	}
	result.merge(extra, true)
	return result


static func _bounded(text: String, limit: int = 64) -> String:
	if text.length() <= limit:
		return text
	return text.substr(0, limit)


static func _is_integral(value) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) == TYPE_FLOAT:
		var number := float(value)
		return is_finite(number) and number == floor(number) \
			and absf(number) <= 9007199254740992.0
	return false


static func _is_lower_hex(text: String) -> bool:
	if text.length() != 64:
		return false
	for index in text.length():
		var code := text.unicode_at(index)
		var digit := (code >= 48 and code <= 57) or (code >= 97 and code <= 102)
		if not digit:
			return false
	return true


## Recursively turn integral floats into ints so a parsed document hashes and
## compares exactly like the dictionary that produced it.
static func _normalize(value):
	match typeof(value):
		TYPE_FLOAT:
			var number := float(value)
			if is_finite(number) and number == floor(number) \
					and absf(number) <= 9007199254740992.0:
				return int(number)
			return number
		TYPE_DICTIONARY:
			var result := {}
			for key in (value as Dictionary).keys():
				result[key] = _normalize((value as Dictionary)[key])
			return result
		TYPE_ARRAY:
			var items: Array = []
			for item in (value as Array):
				items.append(_normalize(item))
			return items
	return value


## Strict UTF-8 byte validation (no replacement characters, no overlongs, no
## surrogate code points) so invalid imports never reach the JSON parser.
static func _is_valid_utf8(bytes: PackedByteArray) -> bool:
	var index := 0
	var length := bytes.size()
	while index < length:
		var b0 := int(bytes[index])
		if b0 <= 0x7F:
			index += 1
		elif b0 >= 0xC2 and b0 <= 0xDF:
			if index + 1 >= length:
				return false
			var b1 := int(bytes[index + 1])
			if b1 < 0x80 or b1 > 0xBF:
				return false
			index += 2
		elif b0 >= 0xE0 and b0 <= 0xEF:
			if index + 2 >= length:
				return false
			var b1 := int(bytes[index + 1])
			var b2 := int(bytes[index + 2])
			if b0 == 0xE0:
				if b1 < 0xA0 or b1 > 0xBF:
					return false
			elif b0 == 0xED:
				if b1 < 0x80 or b1 > 0x9F:
					return false
			elif b1 < 0x80 or b1 > 0xBF:
				return false
			if b2 < 0x80 or b2 > 0xBF:
				return false
			index += 3
		elif b0 >= 0xF0 and b0 <= 0xF4:
			if index + 3 >= length:
				return false
			var b1 := int(bytes[index + 1])
			var b2 := int(bytes[index + 2])
			var b3 := int(bytes[index + 3])
			if b0 == 0xF0:
				if b1 < 0x90 or b1 > 0xBF:
					return false
			elif b0 == 0xF4:
				if b1 < 0x80 or b1 > 0x8F:
					return false
			elif b1 < 0x80 or b1 > 0xBF:
				return false
			if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF:
				return false
			index += 4
		else:
			return false
	return true


## Canonical JSON: compact, sorted keys, full float precision.
static func _canonical(value) -> String:
	return JSON.stringify(_normalize(value), "", true, true)
