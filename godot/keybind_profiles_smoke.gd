extends SceneTree

## Headless contract for keybind profile export/import (docs/102, docs/100 B-32).
##
## Asserts the exported document's schema, an exact export → reset → import
## round-trip (movement keys, action keys, modifiers, and pad buttons), a
## refused malformed document with no binding change, a refused version
## mismatch, a refused unknown action, a refused modified entry, a refused
## duplicate inside one action, a refused unsupported event, a reported (not
## blocked) conflict after import, and EN/DE copy for the new rows.
##
## Every file is written under `user://keybind_profiles_smoke/` and the binding
## fixture uses `user://keybind_profiles_smoke.cfg`, so a developer's real
## profile is never read or written. Run it with:
##
##   godot --headless --path godot --script res://keybind_profiles_smoke.gd

const InputBindings = preload("res://input_bindings.gd")
const KeybindConflicts = preload("res://keybind_conflicts.gd")
const KeybindProfiles = preload("res://keybind_profiles.gd")
const Design = preload("res://ui_theme.gd")
const WorldI18n = preload("res://world_i18n.gd")

const DIR := "user://keybind_profiles_smoke"
const CFG := "user://keybind_profiles_smoke.cfg"
## Fixed timestamp, so two exports of the same bindings compare exactly.
const CREATED := "2026-12-13T10:00:00"
## Distinct from the defaults and from each other, and not reserved.
const CAPTURED_MOVEMENT := {
	"forward": KEY_I, "back": KEY_K, "left": KEY_J, "right": KEY_L,
}
const CAPTURED_ACTIONS := {
	"build": KEY_B,
	"rotate": KEY_T,
	"delete": KEY_Y,
	"snap": KEY_H,
	"camera_preset_1": KEY_N,
	"camera_preset_2": KEY_M,
	"time_pause": KEY_5,
	"time_1x": KEY_6,
	"time_2x": KEY_7,
	"time_4x": KEY_8,
}

var _checks := 0
var _status := "ok"


func _init() -> void:
	_clear_fixture()

	# 1. A freshly built document carries the schema, one entry per catalog
	# action, and a checksum over its own canonical body.
	var doc := KeybindProfiles.build("Combat layout", null, CREATED)
	_check(str(doc.get("format", "")) == KeybindProfiles.FORMAT, "format")
	_check(int(doc.get("version", 0)) == KeybindProfiles.VERSION, "version")
	_check(str(doc.get("name", "")) == "Combat layout", "name")
	_check(str(doc.get("created", "")) == CREATED, "created")
	var actions: Dictionary = doc.get("actions", {})
	_check(actions.size() == KeybindConflicts.ids().size(), "action_count")
	var missing := ""
	for action_id in KeybindConflicts.ids():
		if not actions.has(action_id):
			missing = str(action_id)
	_check(missing.is_empty(), "action_missing_" + missing)

	# 2. Keys keep the physical code and all four modifiers; the shipped Snap
	# chord keeps its Shift, and the pad slots survive as joy_button events.
	var forward_events: Array = actions.get("forward", [])
	var forward_event: Dictionary = forward_events[0] if not forward_events.is_empty() else {}
	_check(str(forward_event.get("type", "")) == KeybindProfiles.EVENT_KEY, "key_type")
	_check(int(forward_event.get("code", 0)) == KEY_W, "key_code")
	_check(int(forward_event.get("physical_keycode", 0)) == KEY_W, "key_physical")
	for modifier in ["ctrl", "shift", "alt", "meta"]:
		_check(typeof(forward_event.get(modifier, null)) == TYPE_BOOL, "key_mod_" + modifier)
	_check(not bool(forward_event.get("ctrl", true)), "key_mod_default")
	var snap_events: Array = actions.get("snap", [])
	_check(
		not snap_events.is_empty() and bool((snap_events[0] as Dictionary).get("shift", false)),
		"snap_shift_chord"
	)
	_check(_joy_buttons(actions, "ui_accept").has(JOY_BUTTON_A), "pad_accept")
	_check(_joy_buttons(actions, "ui_cancel").has(JOY_BUTTON_B), "pad_cancel")
	_check(
		_joy_buttons(actions, "camera_view_store_1").has(JOY_BUTTON_DPAD_UP),
		"pad_dpad"
	)
	var axis_events := KeybindProfiles.events_from_slots([
		{"kind": "axis", "code": JOY_AXIS_LEFT_X, "value": -1.0},
	])
	_check(
		axis_events.size() == 1 \
				and str((axis_events[0] as Dictionary).get("type", "")) == KeybindProfiles.EVENT_JOY_AXIS \
				and int((axis_events[0] as Dictionary).get("axis", -1)) == JOY_AXIS_LEFT_X,
		"axis_schema"
	)

	# 3. A sealed document round-trips through text unchanged and validates.
	var sealed := KeybindProfiles.seal(doc)
	_check(str(sealed.get("checksum", "")).length() == 64, "checksum_length")
	var text := KeybindProfiles.to_text(sealed)
	var parsed := KeybindProfiles.parse(text)
	_check(str(parsed.get("status", "")) == "ok", "parse_" + str(parsed.get("detail", "")))
	_check(int(parsed.get("code", -1)) == KeybindProfiles.CODE_OK, "parse_code")
	_check(_canonical(parsed.get("payload", {})) == _canonical(sealed), "parse_body")

	# 4. Export writes the file into a profile directory and lists it.
	var target_dir := DIR.path_join("export")
	var exported := KeybindProfiles.export_profile("Combat layout", null, target_dir)
	_check(str(exported.get("status", "")) == "ok", "export_status")
	var export_path := str(exported.get("path", ""))
	_check(FileAccess.file_exists(export_path), "export_file")
	_check(export_path.begins_with(target_dir), "export_dir")
	_check(str(exported.get("file", "")) == "combat-layout.json", "export_slug")
	var listed := KeybindProfiles.list_profiles(target_dir)
	_check(listed.size() == 1, "list_count")
	_check(
		not listed.is_empty() and bool((listed[0] as Dictionary).get("valid", false)),
		"list_valid"
	)
	_check(not listed.is_empty() and str((listed[0] as Dictionary).get("name", "")) == "Combat layout", "list_name")
	# A second export of the same name must not overwrite the first.
	var second := KeybindProfiles.export_profile("Combat layout", null, target_dir)
	_check(str(second.get("file", "")) == "combat-layout-2.json", "export_unique")
	_check(KeybindProfiles.list_profiles(target_dir).size() == 2, "list_unique")
	# 4b. Deterministic bounded picker entries: valid first name/file order,
	# invalid files marked last, limit clamped, missing dir -> empty.
	var broken := FileAccess.open(
		target_dir.path_join("broken.json"), FileAccess.WRITE
	)
	_check(broken != null, "picker_broken_write")
	if broken != null:
		broken.store_string("{ \"format\": \"townsmith.keybind-profile\",")
		broken.close()
	var picker_all := KeybindProfiles.picker_entries(target_dir)
	var picker_entries: Array = picker_all.get("entries", [])
	_check(int(picker_all.get("total", -1)) == 3, "picker_total")
	_check(int(picker_all.get("shown", -1)) == 3, "picker_shown")
	_check(not bool(picker_all.get("truncated", true)), "picker_not_truncated")
	_check(picker_entries.size() == 3, "picker_entries_size")
	_check(
		bool((picker_entries[0] as Dictionary).get("valid", false))
		and bool((picker_entries[1] as Dictionary).get("valid", false))
		and not bool((picker_entries[2] as Dictionary).get("valid", true))
		and str((picker_entries[2] as Dictionary).get("file", "")) == "broken.json",
		"picker_invalid_last"
	)
	var picker_bounded := KeybindProfiles.picker_entries(target_dir, 2)
	_check(
		int(picker_bounded.get("total", -1)) == 3
		and int(picker_bounded.get("shown", -1)) == 2
		and bool(picker_bounded.get("truncated", false))
		and (picker_bounded.get("entries", []) as Array).size() == 2,
		"picker_bounded"
	)
	var picker_capped := KeybindProfiles.picker_entries(target_dir, 9999)
	_check(
		int(picker_capped.get("limit", 0)) == KeybindProfiles.PICKER_LIMIT
		and not bool(picker_capped.get("truncated", true)),
		"picker_limit_cap"
	)
	var picker_empty := KeybindProfiles.picker_entries(target_dir.path_join("missing"))
	_check(
		int(picker_empty.get("total", -1)) == 0
		and (picker_empty.get("entries", []) as Array).is_empty()
		and not bool(picker_empty.get("truncated", true)),
		"picker_empty"
	)

	# 5. Round-trip: capture a full custom layout, export, reset, import, and
	# read every key back. The re-exported action map must be identical.
	_remove(CFG)
	InputBindings.load_bindings(CFG)
	for action in InputBindings.ACTIONS:
		InputBindings.begin_capture(action)
		InputBindings.capture_key(action, int(CAPTURED_MOVEMENT[action]))
	for action in InputBindings.ACTION_SET:
		InputBindings.begin_capture(action)
		InputBindings.capture_key(action, int(CAPTURED_ACTIONS[action]))
	_check(InputBindings.scheme() == "custom", "roundtrip_scheme_custom")
	var before_map := KeybindProfiles.actions_map()
	var roundtrip := KeybindProfiles.export_profile("Round trip", null, target_dir)
	_check(str(roundtrip.get("status", "")) == "ok", "roundtrip_export")
	InputBindings.reset_defaults()
	_check(InputBindings.key_for("forward") == KEY_W, "roundtrip_reset")
	var imported := KeybindProfiles.import_file(str(roundtrip.get("path", "")))
	_check(
		str(imported.get("status", "")) == "ok",
		"roundtrip_import_" + str(imported.get("detail", ""))
	)
	_check(InputBindings.scheme() == "custom", "roundtrip_scheme")
	for action in InputBindings.ACTIONS:
		_check(
			InputBindings.key_for(action) == int(CAPTURED_MOVEMENT[action]),
			"roundtrip_move_" + action
		)
	for action in InputBindings.ACTION_SET:
		_check(
			InputBindings.key_for_action(action) == int(CAPTURED_ACTIONS[action]),
			"roundtrip_action_" + action
		)
	_check(
		_canonical(KeybindProfiles.actions_map()) == _canonical(before_map),
		"roundtrip_actions_map"
	)
	var reexported := KeybindProfiles.export_profile("Round trip again", null, target_dir)
	_check(
		_canonical(reexported.get("actions", {})) == _canonical(before_map),
		"roundtrip_reexport"
	)
	# The pad column survives the trip unchanged (UI accept is still A).
	_check(
		_joy_buttons(reexported.get("actions", {}), "ui_accept").has(JOY_BUTTON_A),
		"roundtrip_pad"
	)

	# 6. Rejection: every refused document must leave the live bindings exactly
	# as they were. `before` is the canonical snapshot of the current state.
	var before := _state()
	var cases := _rejection_cases()
	for case in cases:
		var path := _write(str(case["file"]), str(case["text"]))
		var result := KeybindProfiles.import_file(path)
		_check(
			str(result.get("status", "")) == "error",
			"refused_" + str(case["id"])
		)
		_check(
			int(result.get("code", -1)) == int(case["code"]),
			"refused_code_" + str(case["id"]) + "_" + str(result.get("code", -1))
		)
		if case.has("action"):
			_check(
				str(result.get("action", "")) == str(case["action"]),
				"refused_action_" + str(case["id"])
			)
		_check(_state() == before, "refused_kept_" + str(case["id"]))

	# 7. A conflict is applied and reported, never blocked: import a profile
	# that puts Build on Rotate's key, then read the conflict report back.
	var conflict_map := {
		"scheme": InputBindings.scheme(),
		"movement": _movement_map(),
		"actions": InputBindings.action_keys(),
	}
	var conflict_actions: Dictionary = conflict_map["actions"]
	conflict_actions["build"] = int(conflict_actions["rotate"])
	var conflict_doc := KeybindProfiles.seal(
		KeybindProfiles.build("Conflict", conflict_map, CREATED)
	)
	var conflict_path := _write("conflict.json", KeybindProfiles.to_text(conflict_doc))
	var conflict_result := KeybindProfiles.import_file(conflict_path)
	_check(str(conflict_result.get("status", "")) == "ok", "conflict_import")
	_check(int(conflict_result.get("conflict_count", 0)) >= 1, "conflict_count")
	_check(
		InputBindings.key_for_action("build") == InputBindings.key_for_action("rotate"),
		"conflict_applied"
	)
	var named := _conflict_names(conflict_result.get("conflicts", []))
	_check(named.has("build") and named.has("rotate"), "conflict_named")
	_check(
		KeybindConflicts.conflict_count() == int(conflict_result.get("conflict_count", -1)),
		"conflict_live"
	)
	InputBindings.reset_defaults()
	_check(KeybindConflicts.conflict_count() == 0, "conflict_reset")

	# 8. EN/DE copy exists for the export/import surface and the main errors.
	var i18n := WorldI18n.new()
	var keys := [
		"base.ui.menu.settings.profiles",
		"base.ui.menu.settings.profiles.export",
		"base.ui.menu.settings.profiles.import",
		"base.ui.menu.settings.profiles.exported",
		"base.ui.menu.settings.profiles.imported",
		"base.ui.menu.settings.profiles.imported_conflicts",
		"base.ui.menu.settings.profiles.empty",
		"base.ui.menu.settings.profiles.a11y.title",
		"base.ui.menu.settings.profiles.a11y.export",
		"base.ui.menu.settings.profiles.a11y.import",
		"base.ui.menu.settings.profiles.a11y.hint",
		"base.ui.menu.settings.profiles.picker.title",
		"base.ui.menu.settings.profiles.picker.body",
		"base.ui.menu.settings.profiles.picker.row",
		"base.ui.menu.settings.profiles.picker.row_invalid",
		"base.ui.menu.settings.profiles.picker.truncated",
		"base.ui.menu.settings.profiles.picker.a11y.row",
		"base.ui.menu.settings.profiles.picker.a11y.invalid",
		"base.ui.menu.settings.profiles.picker.a11y.cancel",
		"base.ui.menu.settings.profiles.error.io",
		"base.ui.menu.settings.profiles.error.schema",
		"base.ui.menu.settings.profiles.error.format",
		"base.ui.menu.settings.profiles.error.version",
		"base.ui.menu.settings.profiles.error.modified",
		"base.ui.menu.settings.profiles.error.unknown_action",
		"base.ui.menu.settings.profiles.error.missing_action",
		"base.ui.menu.settings.profiles.error.event",
		"base.ui.menu.settings.profiles.error.duplicate",
		"base.ui.menu.settings.profiles.error.scheme",
		"base.ui.menu.settings.profiles.error.mismatch",
		"base.ui.menu.settings.actions.time_pause",
		"base.ui.menu.settings.actions.time_1x",
		"base.ui.menu.settings.actions.time_2x",
		"base.ui.menu.settings.actions.time_4x",
	]
	i18n.set_locale("en")
	var english := {}
	for key in keys:
		_check(i18n.has_key(str(key), "en"), "i18n_en_" + str(key))
		english[str(key)] = i18n.t(str(key))
	i18n.set_locale("de")
	for key in keys:
		_check(i18n.has_key(str(key), "de"), "i18n_de_" + str(key))
		_check(i18n.t(str(key)) != str(english[str(key)]), "i18n_differs_" + str(key))
	var version_text := i18n.t(
		"base.ui.menu.settings.profiles.error.version", {"version": 7, "expected": 1}
	)
	_check(version_text.contains("7"), "i18n_version_param")

	# 9. Management-UI tones stay on the design-system palette: a valid picker
	# entry reads as a normal row, an invalid file keeps a danger tone in every
	# state, and result codes/conflict counts map to accent, danger, and muted.
	var valid_entry := {"valid": true}
	var invalid_entry := {"valid": false}
	for state in [Design.ROW_NORMAL, Design.ROW_HOVER, Design.ROW_SELECTED]:
		_check(
			KeybindProfiles.entry_row_style(valid_entry, state).bg_color
				== Design.row_style(state).bg_color,
			"tone_entry_valid_" + state
		)
		_check(
			KeybindProfiles.entry_row_style(invalid_entry, state).border_color
				== Design.DANGER,
			"tone_entry_invalid_" + state
		)
	_check(KeybindProfiles.entry_tone(valid_entry) == Design.TEXT, "tone_text_valid")
	_check(
		KeybindProfiles.entry_tone(invalid_entry) == Design.DANGER,
		"tone_text_invalid"
	)
	_check(
		KeybindProfiles.code_tone(KeybindProfiles.CODE_OK) == Design.ACCENT,
		"tone_code_ok"
	)
	_check(
		KeybindProfiles.code_tone(KeybindProfiles.CODE_SCHEMA) == Design.DANGER,
		"tone_code_error"
	)
	_check(
		KeybindProfiles.conflict_tone(0) == Design.TEXT_MUTED,
		"tone_conflict_clean"
	)
	_check(
		KeybindProfiles.conflict_tone(2) == Design.DANGER,
		"tone_conflict_dirty"
	)

	_clear_fixture()
	InputBindings.reset_defaults()
	if _status != "ok":
		print("KEYBIND_PROFILES status=error checks=%d problem=%s" % [_checks, _status])
		quit(1)
		return
	print((
		"KEYBIND_PROFILES status=ok checks=%d export=1 import=1 roundtrip=1 "
		+ "malformed=1 version=1 conflict=1 pad=1 i18n=1"
	) % _checks)
	quit(0)


## Documents that must be refused, each with the code the parser reports.
## `modified` edits a sealed body so its checksum no longer matches; every
## other case re-seals, so the failure is the field under test and not the
## integrity check.
func _rejection_cases() -> Array:
	var cases: Array = []
	var valid := KeybindProfiles.seal(
		KeybindProfiles.build("Valid", _live_map(), CREATED)
	)

	cases.append({
		"id": "malformed",
		"file": "malformed.json",
		"text": "{\"format\": \"townsmith.keybind-profile\",",
		"code": KeybindProfiles.CODE_SCHEMA,
	})
	cases.append({
		"id": "not_object",
		"file": "array.json",
		"text": "[1, 2, 3]",
		"code": KeybindProfiles.CODE_SCHEMA,
	})
	cases.append({
		"id": "format",
		"file": "format.json",
		"text": KeybindProfiles.to_text(_reseal(valid, "format", "other.profile")),
		"code": KeybindProfiles.CODE_FORMAT,
	})
	cases.append({
		"id": "version",
		"file": "version.json",
		"text": KeybindProfiles.to_text(_reseal(valid, "version", 2)),
		"code": KeybindProfiles.CODE_VERSION,
	})
	cases.append({
		"id": "modified",
		"file": "modified.json",
		"text": KeybindProfiles.to_text(_edited_key(valid, "build", KEY_Q)),
		"code": KeybindProfiles.CODE_MODIFIED,
	})
	var unknown := valid.duplicate(true)
	var unknown_actions: Dictionary = unknown["actions"]
	unknown_actions["teleport"] = [{
		"type": "key", "code": KEY_Q, "physical_keycode": KEY_Q,
		"ctrl": false, "shift": false, "alt": false, "meta": false,
	}]
	cases.append({
		"id": "unknown_action",
		"file": "unknown.json",
		"text": KeybindProfiles.to_text(_reseal_body(unknown)),
		"code": KeybindProfiles.CODE_UNKNOWN_ACTION,
		"action": "teleport",
	})
	var absent := valid.duplicate(true)
	var absent_actions: Dictionary = absent["actions"]
	absent_actions.erase("snap")
	cases.append({
		"id": "missing_action",
		"file": "missing.json",
		"text": KeybindProfiles.to_text(_reseal_body(absent)),
		"code": KeybindProfiles.CODE_MISSING_ACTION,
		"action": "snap",
	})
	var repeated := valid.duplicate(true)
	var repeated_actions: Dictionary = repeated["actions"]
	var repeated_events: Array = repeated_actions["build"]
	var repeated_first: Dictionary = (repeated_events[0] as Dictionary).duplicate(true)
	repeated_actions["build"] = [repeated_events[0], repeated_first]
	cases.append({
		"id": "duplicate",
		"file": "duplicate.json",
		"text": KeybindProfiles.to_text(_reseal_body(repeated)),
		"code": KeybindProfiles.CODE_DUPLICATE,
		"action": "build",
	})
	var bad_event := valid.duplicate(true)
	var bad_actions: Dictionary = bad_event["actions"]
	bad_actions["build"] = [{"type": "joy_button", "button": 9999}]
	cases.append({
		"id": "event",
		"file": "event.json",
		"text": KeybindProfiles.to_text(_reseal_body(bad_event)),
		"code": KeybindProfiles.CODE_EVENT,
		"action": "build",
	})
	var fixed_mismatch := valid.duplicate(true)
	var fixed_actions: Dictionary = fixed_mismatch["actions"]
	fixed_actions["ui_accept"] = [{
		"type": "key", "code": KEY_ENTER, "physical_keycode": KEY_ENTER,
		"ctrl": false, "shift": false, "alt": false, "meta": false,
	}]
	cases.append({
		"id": "fixed_mismatch",
		"file": "fixed.json",
		"text": KeybindProfiles.to_text(_reseal_body(fixed_mismatch)),
		"code": KeybindProfiles.CODE_MISMATCH,
		"action": "ui_accept",
	})
	var extra_pad := valid.duplicate(true)
	var extra_actions: Dictionary = extra_pad["actions"]
	var extra_events: Array = (extra_actions["build"] as Array).duplicate(true)
	extra_events.append({"type": "joy_button", "button": JOY_BUTTON_X})
	extra_actions["build"] = extra_events
	cases.append({
		"id": "extra_pad",
		"file": "extra_pad.json",
		"text": KeybindProfiles.to_text(_reseal_body(extra_pad)),
		"code": KeybindProfiles.CODE_MISMATCH,
		"action": "build",
	})
	var wrong_scheme := valid.duplicate(true)
	wrong_scheme["scheme"] = "wasd"
	cases.append({
		"id": "scheme",
		"file": "scheme.json",
		"text": KeybindProfiles.to_text(_reseal_body(wrong_scheme)),
		"code": KeybindProfiles.CODE_SCHEME,
	})
	return cases


func _reseal(payload: Dictionary, key: String, value) -> Dictionary:
	var body := payload.duplicate(true)
	body.erase("checksum")
	body[key] = value
	return KeybindProfiles.seal(body)


## Re-seal a body that was already edited, so the integrity check passes and
## the field under test is what refuses the file.
func _reseal_body(payload: Dictionary) -> Dictionary:
	var body := payload.duplicate(true)
	body.erase("checksum")
	return KeybindProfiles.seal(body)


## Edit one key after sealing: the checksum no longer matches the body.
func _edited_key(payload: Dictionary, action: String, key: int) -> Dictionary:
	var body := payload.duplicate(true)
	var actions: Dictionary = body["actions"]
	var events: Array = (actions[action] as Array).duplicate(true)
	var first: Dictionary = events[0]
	first["code"] = key
	first["physical_keycode"] = key
	actions[action] = events
	return body


func _live_map() -> Dictionary:
	return {
		"scheme": InputBindings.scheme(),
		"movement": _movement_map(),
		"actions": InputBindings.action_keys(),
	}


func _movement_map() -> Dictionary:
	var movement := {}
	for action in InputBindings.ACTIONS:
		movement[action] = InputBindings.key_for(action)
	return movement


func _joy_buttons(actions, action_id: String) -> Array:
	var buttons: Array = []
	var events = actions.get(action_id, []) if actions is Dictionary else []
	for raw in (events as Array):
		var event: Dictionary = raw
		if str(event.get("type", "")) == KeybindProfiles.EVENT_JOY_BUTTON:
			buttons.append(int(event.get("button", -1)))
	return buttons


func _conflict_names(conflicts) -> Array:
	var names: Array = []
	for raw in (conflicts as Array):
		var entry: Dictionary = raw
		for side in ["a", "b"]:
			var name := str(entry.get(side, ""))
			if not name.is_empty() and not names.has(name):
				names.append(name)
	return names


func _state() -> String:
	return _canonical(InputBindings.snapshot())


func _canonical(value) -> String:
	return KeybindProfiles._canonical(value)


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition and _status == "ok":
		_status = label


func _write(file: String, text: String) -> String:
	DirAccess.make_dir_recursive_absolute(DIR)
	var path := DIR.path_join(file)
	var handle := FileAccess.open(path, FileAccess.WRITE)
	handle.store_string(text)
	handle.close()
	return path


func _clear_fixture() -> void:
	_remove(CFG)
	if not DirAccess.dir_exists_absolute(DIR):
		return
	for file in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR.path_join(str(file))))
	for sub in DirAccess.get_directories_at(DIR):
		var subdir := DIR.path_join(str(sub))
		for file in DirAccess.get_files_at(subdir):
			DirAccess.remove_absolute(
				ProjectSettings.globalize_path(subdir.path_join(str(file)))
			)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(subdir))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR))


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
