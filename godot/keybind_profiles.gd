extends RefCounted

## Keybind profile export/import (docs/102, docs/100 B-32).
##
## A profile is a human-readable, versioned JSON document that carries every
## action the game owns, not just the rebindable ones. `keybind_conflicts.gd`
## is the catalog, so the file is generated from the same table the conflict
## audit uses and cannot drift from it:
##
##     {
##       "format": "townsmith.keybind-profile",
##       "version": 1,
##       "name": "Combat layout",
##       "created": "2026-12-13T09:41:02",
##       "scheme": "custom",
##       "actions": {
##         "forward": [{"type": "key", "code": 87, "physical_keycode": 87,
##                      "ctrl": false, "shift": false, "alt": false, "meta": false}],
##         ...
##         "ui_accept": [{"type": "key", ...}, {"type": "joy_button", "button": 0}]
##       },
##       "checksum": "<64 hex chars>"
##     }
##
## Keys carry the binding keycode, the physical keycode, and the four modifier
## flags; pad slots carry a `joy_button` index, and `joy_axis` (axis + value)
## is accepted by the schema for a future analog binding. `checksum` is the
## SHA-256 of the canonical (sorted, compact) JSON body, so a hand-edited file
## is refused as modified instead of half-applying.
##
## Import is all-or-nothing. Every field is validated **before** anything is
## written to `InputBindings`: format, version, checksum, name, created,
## scheme, the exact action set, each event's kind/code/modifiers, and
## duplicates inside one action. A rejected profile leaves the live bindings
## byte-identical, because the candidate is verified after install and rolled
## back from a snapshot when it differs.
##
## Duplicate keys **across** actions are deliberately allowed: a profile may
## ship a conflict, and `KeybindConflicts.scan()` reports it after the import
## (the Settings conflict row and its one-click reset keep working). Import
## never blocks on a conflict and never moves a key on its own.

const InputBindings = preload("res://input_bindings.gd")
const KeybindConflicts = preload("res://keybind_conflicts.gd")
const Profile = preload("res://profile.gd")

const FORMAT := "townsmith.keybind-profile"
const VERSION := 1
## Headless marker prefix, mirroring `KEYBIND_CONFLICTS`.
const MARKER := "KEYBIND_PROFILES"
## Profiles live beside the other per-profile files, never inside the slot
## root: `default` keeps `user://keybind_profiles/`, a named profile uses
## `user://profiles/<id>/keybind_profiles/`.
const DIR_NAME := "keybind_profiles"
const SUFFIX := ".json"
## A name is a label, not a description.
const NAME_MAX := 64
## Above this size a file is refused rather than parsed.
const FILE_LIMIT := 128 * 1024
## The import picker lists at most this many exported profiles at once.
const PICKER_LIMIT := 32
## Timestamps are short ISO-ish strings; the exact format is not validated.
const CREATED_MAX := 40

## Result codes. The UI maps these to localized text through `message_key`.
const CODE_OK := 0
const CODE_IO := 1
const CODE_SCHEMA := 2
const CODE_FORMAT := 3
const CODE_VERSION := 4
const CODE_MODIFIED := 5
const CODE_UNKNOWN_ACTION := 6
const CODE_MISSING_ACTION := 7
const CODE_EVENT := 8
const CODE_DUPLICATE := 9
const CODE_SCHEME := 10
const CODE_MISMATCH := 11

const EVENT_KEY := "key"
const EVENT_JOY_BUTTON := "joy_button"
const EVENT_JOY_AXIS := "joy_axis"
const MODIFIERS := ["ctrl", "shift", "alt", "meta"]


# --- paths -----------------------------------------------------------------

## Directory holding exported profiles for `profile_id` (the live profile when
## empty). The id is sanitized by `profile.gd`, so an invalid id resolves to
## the `default` directory instead of escaping it.
static func profiles_dir(profile_id: String = "") -> String:
	var id := (
		Profile.active_profile() if profile_id.is_empty()
		else Profile.sanitize(profile_id)
	)
	if id == Profile.DEFAULT_PROFILE:
		return "user://" + DIR_NAME
	return Profile.PROFILE_ROOT.path_join(id).path_join(DIR_NAME)


## Lowercase ASCII slug for a file name. Anything outside `a-z0-9` becomes a
## single `-`; a blank result falls back to `profile`. Bounded so a long name
## cannot overflow the file name limit.
static func slugify(raw) -> String:
	var text := str(raw).to_lower()
	var out := ""
	var last_dash := false
	for index in text.length():
		var code := text.unicode_at(index)
		var allowed := (code >= 97 and code <= 122) or (code >= 48 and code <= 57)
		if allowed:
			out += String.chr(code)
			last_dash = false
		elif not last_dash:
			out += "-"
			last_dash = true
	out = out.strip_edges().trim_prefix("-").trim_suffix("-")
	if out.is_empty():
		out = "profile"
	if out.length() > 48:
		out = out.substr(0, 48).trim_suffix("-")
	return out


# --- build / export --------------------------------------------------------

## `{action -> [events]}` for the whole catalog resolved against `bindings`.
## Sorted by action id, so the same bindings always serialize identically.
static func actions_map(bindings = null) -> Dictionary:
	var map: Dictionary = bindings if bindings != null else KeybindConflicts.live_bindings()
	var result := {}
	for action_id in KeybindConflicts.ids():
		result[str(action_id)] = events_from_slots(
			KeybindConflicts.slots(str(action_id), map)
		)
	return result


## Catalog slot list (`{kind, code, mod}`) to profile events. Key slots become
## one `key` event with the four modifier flags; `pad` slots become
## `joy_button`; an `axis` slot (unused by the shipped catalog) becomes
## `joy_axis` with its `value`.
static func events_from_slots(slots: Array) -> Array:
	var events: Array = []
	for raw in slots:
		var slot: Dictionary = raw
		var kind := str(slot.get("kind", "key"))
		var code := int(slot.get("code", 0))
		var mod := str(slot.get("mod", "none"))
		if kind == "key":
			events.append({
				"type": EVENT_KEY,
				"code": code,
				"physical_keycode": code,
				"ctrl": mod == "ctrl",
				"shift": mod == "shift",
				"alt": mod == "alt",
				"meta": mod == "meta",
			})
		elif kind == "pad":
			events.append({"type": EVENT_JOY_BUTTON, "button": code})
		elif kind == "axis":
			events.append({
				"type": EVENT_JOY_AXIS,
				"axis": code,
				"value": float(slot.get("value", 0.0)),
			})
	return events


## Unsealed payload for `name`. `created` defaults to the system UTC time; the
## smoke passes a fixed value so two runs compare exactly.
static func build(name: String, bindings = null, created: String = "") -> Dictionary:
	var map: Dictionary = bindings if bindings != null else KeybindConflicts.live_bindings()
	return {
		"format": FORMAT,
		"version": VERSION,
		"name": _clean_name(name),
		"created": created if not created.is_empty() else Time.get_datetime_string_from_system(true),
		"scheme": str(map.get("scheme", InputBindings.scheme())),
		"actions": actions_map(map),
	}


## Attach the checksum. Numbers are normalized first so an integral float that
## came back from `JSON.parse` hashes the same as the int that was written.
static func seal(payload: Dictionary) -> Dictionary:
	var body := _normalize(payload) as Dictionary
	body.erase("checksum")
	var sealed := body.duplicate(true)
	sealed["checksum"] = _canonical(body).sha256_text()
	return sealed


## Human-readable JSON for a sealed payload (2-space indent, sorted keys).
static func to_text(payload: Dictionary) -> String:
	return JSON.stringify(payload, "  ", true, true) + "\n"


## Write the live (or supplied) bindings to `dir` under a unique slug of
## `name`. Returns `{status, code, path, file, name, checksum}`.
static func export_profile(name: String, bindings = null, dir: String = "") -> Dictionary:
	var target_dir := dir if not dir.is_empty() else profiles_dir()
	var created := Time.get_datetime_string_from_system(true)
	var payload := seal(build(name, bindings, created))
	var path := _unique_path(target_dir, slugify(payload["name"]))
	var make_error := DirAccess.make_dir_recursive_absolute(target_dir)
	if make_error != OK and make_error != ERR_ALREADY_EXISTS:
		return _result("error", CODE_IO, {"path": path, "name": payload["name"]})
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return _result("error", CODE_IO, {"path": path, "name": payload["name"]})
	file.store_string(to_text(payload))
	file.close()
	return _result("ok", CODE_OK, {
		"path": path,
		"file": path.get_file(),
		"name": str(payload["name"]),
		"checksum": str(payload.get("checksum", "")),
		"actions": (payload["actions"] as Dictionary).duplicate(true),
		"scheme": str(payload["scheme"]),
		"created": created,
	})


static func _unique_path(dir: String, slug: String) -> String:
	var base := dir.path_join(slug)
	var path := base + SUFFIX
	var index := 2
	while FileAccess.file_exists(path) and index < 1000:
		path = "%s-%d%s" % [base, index, SUFFIX]
		index += 1
	return path


# --- parse / validate ------------------------------------------------------

## Read and validate one file. Returns `{status, code, detail, ...payload}`
## plus the candidate `snapshot` the UI applies after a successful parse.
static func read_profile(path: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return _result("error", CODE_IO, {"path": path, "detail": "missing file"})
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _result("error", CODE_IO, {"path": path, "detail": "unreadable file"})
	var size := file.get_length()
	if size <= 0 or size > FILE_LIMIT:
		file.close()
		return _result("error", CODE_SCHEMA, {"path": path, "detail": "empty or oversized"})
	var text := file.get_as_text()
	file.close()
	var parsed := parse(text)
	parsed["path"] = path
	parsed["file"] = path.get_file()
	if parsed.get("status", "error") == "ok":
		parsed["name"] = str((parsed["payload"] as Dictionary)["name"])
	return parsed


## Validate a profile document. Pure: nothing is written to `InputBindings`.
static func parse(text: String) -> Dictionary:
	var trimmed := text.strip_edges()
	if trimmed.is_empty() or trimmed.length() > FILE_LIMIT:
		return _result("error", CODE_SCHEMA, {"detail": "empty or oversized"})
	var json := JSON.new()
	if json.parse(trimmed) != OK:
		return _result("error", CODE_SCHEMA, {
			"detail": "invalid JSON at line %d" % json.get_error_line()
		})
	var parsed = json.data
	if typeof(parsed) != TYPE_DICTIONARY:
		return _result("error", CODE_SCHEMA, {"detail": "not a JSON object"})
	var body: Dictionary = parsed

	if str(body.get("format", "")) != FORMAT:
		return _result("error", CODE_FORMAT, {
			"detail": "format is %s" % str(body.get("format", ""))
		})
	var raw_version = body.get("version", null)
	if not _is_int(raw_version):
		return _result("error", CODE_VERSION, {"detail": "version is missing"})
	if int(raw_version) != VERSION:
		return _result("error", CODE_VERSION, {
			"detail": "version is %d" % int(raw_version), "version": int(raw_version)
		})

	var checksum := str(body.get("checksum", ""))
	if checksum.length() != 64:
		return _result("error", CODE_MODIFIED, {"detail": "checksum is missing"})
	var unsealed := body.duplicate(true)
	unsealed.erase("checksum")
	if _canonical(unsealed).sha256_text() != checksum:
		return _result("error", CODE_MODIFIED, {"detail": "checksum mismatch"})

	var name = body.get("name", null)
	if typeof(name) != TYPE_STRING:
		return _result("error", CODE_SCHEMA, {"detail": "name is missing"})
	var clean_name := _clean_name(str(name))
	if clean_name.is_empty():
		return _result("error", CODE_SCHEMA, {"detail": "name is blank"})

	if typeof(body.get("created", null)) != TYPE_STRING:
		return _result("error", CODE_SCHEMA, {"detail": "created is missing"})
	var created := str(body["created"]).strip_edges()
	if created.is_empty() or created.length() > CREATED_MAX:
		return _result("error", CODE_SCHEMA, {"detail": "created is invalid"})

	var scheme := str(body.get("scheme", ""))
	if not InputBindings.SCHEMES.has(scheme):
		return _result("error", CODE_SCHEME, {"detail": "scheme is %s" % scheme})

	var raw_actions = body.get("actions", null)
	if typeof(raw_actions) != TYPE_DICTIONARY:
		return _result("error", CODE_SCHEMA, {"detail": "actions is missing"})
	var actions: Dictionary = (raw_actions as Dictionary).duplicate(true)

	# Action names: the file must name the catalog exactly. An unknown id is
	# refused by name so a hand-edited file cannot smuggle an action that the
	# game would ignore. Older exported profiles predate the `pad_*` rows and
	# stay importable: missing pad rows fall back to their shipped defaults.
	for raw_id in actions.keys():
		var action_id := str(raw_id)
		if not KeybindConflicts.exists(action_id):
			return _result("error", CODE_UNKNOWN_ACTION, {
				"detail": "unknown action %s" % action_id, "action": action_id
			})
	var catalog_ids := KeybindConflicts.ids()
	for raw_id in catalog_ids:
		var action_name := str(raw_id)
		if actions.has(action_name):
			continue
		if KeybindConflicts.is_pad_rebindable(action_name):
			var base := KeybindConflicts.pad_action_of(action_name)
			var default_button := InputBindings.default_pad_action_button(base)
			actions[action_name] = events_from_slots([{
				"kind": "pad", "code": default_button, "mod": "none",
			}])
			continue
		return _result("error", CODE_MISSING_ACTION, {
			"detail": "missing action %s" % action_name, "action": action_name
		})
	if actions.size() != catalog_ids.size():
		return _result("error", CODE_MISSING_ACTION, {
			"detail": "action count is %d" % actions.size()
		})

	# Events: structural validation, duplicates, and the per-action shape the
	# catalog expects. Nothing is applied until every action passes.
	var movement := {}
	var action_keys := {}
	var pad_actions := {}
	for action_id in catalog_ids:
		var raw_events = actions[action_id]
		if typeof(raw_events) != TYPE_ARRAY:
			return _result("error", CODE_EVENT, {
				"detail": "%s is not an event list" % str(action_id),
				"action": str(action_id),
			})
		var events: Array = raw_events
		var seen := {}
		for raw_event in events:
			if typeof(raw_event) != TYPE_DICTIONARY:
				return _result("error", CODE_EVENT, {
					"detail": "%s has a non-object event" % str(action_id),
					"action": str(action_id),
				})
			var problem := _validate_event(raw_event as Dictionary)
			if not problem.is_empty():
				return _result("error", CODE_EVENT, {
					"detail": "%s: %s" % [str(action_id), problem],
					"action": str(action_id),
				})
			var signature := _event_signature(raw_event as Dictionary)
			if seen.has(signature):
				return _result("error", CODE_DUPLICATE, {
					"detail": "%s repeats %s" % [str(action_id), signature],
					"action": str(action_id),
				})
			seen[signature] = true
		if not KeybindConflicts.is_rebindable(str(action_id)):
			# Fixed shipped shortcuts are compile-time; a file that disagrees
			# is modified, not a profile.
			var expected := events_from_slots(KeybindConflicts.slots(str(action_id)))
			if _signature_list(events) != _signature_list(expected):
				return _result("error", CODE_MISMATCH, {
					"detail": "%s does not match the shipped slot" % str(action_id),
					"action": str(action_id),
				})
			continue
		if KeybindConflicts.is_pad_rebindable(str(action_id)):
			var button := _single_pad_button(events)
			if button < 0:
				return _result("error", CODE_MISMATCH, {
					"detail": "%s needs exactly one gamepad button" % str(action_id),
					"action": str(action_id),
				})
			pad_actions[KeybindConflicts.pad_action_of(str(action_id))] = button
		else:
			var key := _single_key(events)
			if key <= 0:
				return _result("error", CODE_MISMATCH, {
					"detail": "%s needs exactly one key" % str(action_id),
					"action": str(action_id),
				})
			if InputBindings.is_move_action(str(action_id)):
				movement[str(action_id)] = key
			else:
				action_keys[str(action_id)] = key

	# Every rebindable action must own one matching event and nothing else,
	# so the multiset rule also refuses an extra event on a row of the other
	# input kind.
	var candidate := {
		"scheme": scheme,
		"movement": movement,
		"actions": action_keys,
		"pad_actions": pad_actions,
	}
	for action_id in catalog_ids:
		if not KeybindConflicts.is_rebindable(str(action_id)):
			continue
		var expected := events_from_slots(KeybindConflicts.slots(str(action_id), candidate))
		if _signature_list(actions[action_id] as Array) != _signature_list(expected):
			return _result("error", CODE_MISMATCH, {
				"detail": "%s carries an unsupported event" % str(action_id),
				"action": str(action_id),
			})

	# The declared scheme must agree with the four movement keys. `custom` is
	# the fallback label and is accepted for any distinct set; `wasd`/`arrows`
	# name a shipped layout and must hold it exactly.
	var derived := _derive_scheme(movement)
	if scheme != "custom" and scheme != derived:
		return _result("error", CODE_SCHEME, {"detail": "scheme does not match the keys"})
	if scheme == "custom" and movement.size() != InputBindings.ACTIONS.size():
		return _result("error", CODE_SCHEME, {"detail": "custom needs four movement keys"})

	return _result("ok", CODE_OK, {
		"detail": "",
		"payload": body,
		"snapshot": {
			"scheme": derived,
			"keys": movement,
			"actions": action_keys,
			"pad_actions": pad_actions,
		},
		"scheme": derived,
		"declared_scheme": scheme,
	})


## `""` when the event is valid, otherwise a short reason. Ranges mirror the
## engine constants instead of a second invented table.
static func _validate_event(event: Dictionary) -> String:
	var kind := str(event.get("type", ""))
	match kind:
		EVENT_KEY:
			var code = event.get("code", null)
			if not _is_int(code) or int(code) <= 0:
				return "key code is missing"
			var physical = event.get("physical_keycode", code)
			if not _is_int(physical):
				return "physical keycode is invalid"
			if int(physical) != int(code):
				return "physical keycode does not match"
			for modifier in MODIFIERS:
				if typeof(event.get(modifier, false)) != TYPE_BOOL:
					return "modifier %s is not a bool" % modifier
			return ""
		EVENT_JOY_BUTTON:
			var button = event.get("button", null)
			if not _is_int(button) or int(button) < 0 or int(button) > JOY_BUTTON_MAX:
				return "gamepad button is out of range"
			return ""
		EVENT_JOY_AXIS:
			var axis = event.get("axis", null)
			if not _is_int(axis) or int(axis) < 0 or int(axis) > JOY_AXIS_MAX:
				return "gamepad axis is out of range"
			if typeof(event.get("value", null)) != TYPE_FLOAT \
					and typeof(event.get("value", null)) != TYPE_INT:
				return "gamepad axis value is missing"
			var value := float(event.get("value", 0.0))
			if value < -1.0 or value > 1.0:
				return "gamepad axis value is out of range"
			return ""
	return "unknown event type %s" % kind


## Stable identity for an event, so duplicates and slot comparisons share one
## spelling: `key:87:none` or `pad:0` or `axis:0:-1.0`.
static func _event_signature(event: Dictionary) -> String:
	var kind := str(event.get("type", ""))
	if kind == EVENT_KEY:
		var mod := "none"
		for modifier in MODIFIERS:
			if bool(event.get(modifier, false)):
				mod = modifier
				break
		return "key:%d:%s" % [int(event.get("code", 0)), mod]
	if kind == EVENT_JOY_BUTTON:
		return "pad:%d" % int(event.get("button", 0))
	if kind == EVENT_JOY_AXIS:
		return "axis:%d:%.2f" % [
			int(event.get("axis", 0)), float(event.get("value", 0.0))
		]
	return "unknown"


static func _signature_list(events: Array) -> Array:
	var list: Array = []
	for raw in events:
		list.append(_event_signature(raw as Dictionary))
	list.sort()
	return list


## The one key event a rebindable action must own, or `0`.
static func _single_key(events: Array) -> int:
	if events.size() != 1:
		return 0
	var event: Dictionary = events[0]
	if str(event.get("type", "")) != EVENT_KEY:
		return 0
	return int(event.get("code", 0))


## The one joy button a pad-rebindable action must own, or `-1`.
static func _single_pad_button(events: Array) -> int:
	if events.size() != 1:
		return -1
	var event: Dictionary = events[0]
	if str(event.get("type", "")) != EVENT_JOY_BUTTON:
		return -1
	var button := int(event.get("button", -1))
	return button if button >= 0 else -1


static func _derive_scheme(movement: Dictionary) -> String:
	var wasd: Dictionary = InputBindings.SCHEME_KEYS[InputBindings.DEFAULT_SCHEME]
	var arrows: Dictionary = InputBindings.SCHEME_KEYS["arrows"]
	var same_wasd := true
	var same_arrows := true
	for action in InputBindings.ACTIONS:
		if int(movement.get(action, 0)) != int(wasd.get(action, 0)):
			same_wasd = false
		if int(movement.get(action, 0)) != int(arrows.get(action, 0)):
			same_arrows = false
	if same_wasd:
		return InputBindings.DEFAULT_SCHEME
	if same_arrows:
		return "arrows"
	return InputBindings.CUSTOM_SCHEME


# --- apply -----------------------------------------------------------------

## Install a parsed profile atomically. A failed install is rolled back to the
## exact pre-import snapshot. Success returns the post-import conflict report;
## conflicts are reported, never blocked.
static func apply(parsed: Dictionary) -> Dictionary:
	if str(parsed.get("status", "error")) != "ok":
		return parsed
	var candidate: Dictionary = parsed["snapshot"]
	var backup := InputBindings.snapshot()
	InputBindings.install(candidate)
	if _canonical(InputBindings.snapshot()) != _canonical(candidate):
		InputBindings.install(backup)
		return _result("error", CODE_MISMATCH, {"detail": "apply did not stick"})
	var conflicts := KeybindConflicts.scan()
	return _result("ok", CODE_OK, {
		"detail": "",
		"path": str(parsed.get("path", "")),
		"file": str(parsed.get("file", "")),
		"name": str(parsed.get("name", "")),
		"payload": parsed.get("payload", {}),
		"snapshot": candidate,
		"scheme": str(candidate.get("scheme", "")),
		"conflicts": conflicts,
		"conflict_count": conflicts.size(),
	})


## Read, validate, and apply in one call. Nothing changes on any error.
static func import_file(path: String) -> Dictionary:
	return apply(read_profile(path))


# --- listing ---------------------------------------------------------------

## Exported profiles in `dir`, sorted by file name. A malformed file is still
## listed (with `valid=false`) so the user can select it and read the error.
static func list_profiles(dir: String = "") -> Array:
	var target_dir := dir if not dir.is_empty() else profiles_dir()
	var result: Array = []
	if not DirAccess.dir_exists_absolute(target_dir):
		return result
	var names := DirAccess.get_files_at(target_dir)
	if names == null:
		return result
	var files: Array = []
	for raw in names:
		var file_name := str(raw)
		if file_name.ends_with(SUFFIX):
			files.append(file_name)
	files.sort()
	for file_name in files:
		var path := target_dir.path_join(str(file_name))
		var parsed := read_profile(path)
		var payload: Dictionary = (
			parsed.get("payload", {}) if parsed.get("status", "error") == "ok" else {}
		)
		result.append({
			"path": path,
			"file": str(file_name),
			"name": str(payload.get("name", "")) if not payload.is_empty() else str(file_name),
			"created": str(payload.get("created", "")),
			"valid": parsed.get("status", "error") == "ok",
			"code": int(parsed.get("code", CODE_SCHEMA)),
			"action": str(parsed.get("action", "")),
			"version": int(parsed.get("version", VERSION)),
		})
	return result


## Deterministic bounded listing for the import picker. Valid profiles come
## first, sorted case-insensitively by display name then file name; invalid
## files stay visible (marked and sorted by file name) so selecting one can
## report its refusal code. Missing directories are an honest empty list.
static func picker_entries(dir: String = "", limit: int = PICKER_LIMIT) -> Dictionary:
	var entries := list_profiles(dir)
	entries.sort_custom(_picker_entry_before)
	var total := entries.size()
	var cap := clampi(limit, 1, PICKER_LIMIT)
	var shown: Array = entries
	if shown.size() > cap:
		shown.resize(cap)
	return {
		"entries": shown,
		"total": total,
		"shown": shown.size(),
		"truncated": total > shown.size(),
		"limit": cap,
	}


static func _picker_entry_before(a: Dictionary, b: Dictionary) -> bool:
	var a_valid := bool(a.get("valid", false))
	var b_valid := bool(b.get("valid", false))
	if a_valid != b_valid:
		return a_valid
	var a_name := str(a.get("name", a.get("file", ""))).to_lower()
	var b_name := str(b.get("name", b.get("file", ""))).to_lower()
	if a_name != b_name:
		return a_name < b_name
	return str(a.get("file", "")) < str(b.get("file", ""))


# --- helpers ---------------------------------------------------------------

## Formatting arguments for `message_key`. Action names are bounded so an
## invalid file cannot inject an unbounded string into a status label.
static func message_args(result: Dictionary) -> Dictionary:
	var action := str(result.get("action", ""))
	if action.length() > 64:
		action = action.substr(0, 64)
	return {
		"version": str(result.get("version", VERSION)),
		"expected": str(VERSION),
		"action": action,
	}


## i18n key for a result code, so the UI never carries English copy.
static func message_key(code: int) -> String:
	match code:
		CODE_IO:
			return "base.ui.menu.settings.profiles.error.io"
		CODE_SCHEMA:
			return "base.ui.menu.settings.profiles.error.schema"
		CODE_FORMAT:
			return "base.ui.menu.settings.profiles.error.format"
		CODE_VERSION:
			return "base.ui.menu.settings.profiles.error.version"
		CODE_MODIFIED:
			return "base.ui.menu.settings.profiles.error.modified"
		CODE_UNKNOWN_ACTION:
			return "base.ui.menu.settings.profiles.error.unknown_action"
		CODE_MISSING_ACTION:
			return "base.ui.menu.settings.profiles.error.missing_action"
		CODE_EVENT:
			return "base.ui.menu.settings.profiles.error.event"
		CODE_DUPLICATE:
			return "base.ui.menu.settings.profiles.error.duplicate"
		CODE_SCHEME:
			return "base.ui.menu.settings.profiles.error.scheme"
		CODE_MISMATCH:
			return "base.ui.menu.settings.profiles.error.mismatch"
	return "base.ui.menu.settings.profiles.error.schema"


static func _clean_name(raw) -> String:
	var text := str(raw).strip_edges()
	if text.length() > NAME_MAX:
		text = text.substr(0, NAME_MAX).strip_edges()
	return text


## `true` for an int or an integral float, because `JSON.parse` hands every
## number back as a float.
static func _is_int(value) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) == TYPE_FLOAT:
		var number := float(value)
		return number == floor(number) and absf(number) <= 9007199254740992.0
	return false


## Recursively turn integral floats into ints so a parsed document hashes and
## compares exactly like the dictionary that produced it.
static func _normalize(value):
	match typeof(value):
		TYPE_FLOAT:
			var number := float(value)
			if number == floor(number) and absf(number) <= 9007199254740992.0:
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


## Canonical JSON: compact, sorted keys, full float precision.
static func _canonical(value) -> String:
	return JSON.stringify(_normalize(value), "", true, true)


static func _result(status: String, code: int, extra: Dictionary = {}) -> Dictionary:
	var result := {
		"status": status,
		"code": code,
		"detail": "",
		"action": "",
		"conflicts": [],
		"conflict_count": 0,
	}
	result.merge(extra, true)
	return result
