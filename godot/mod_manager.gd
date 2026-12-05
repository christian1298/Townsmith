extends Control

## Standalone read-only mod/pack manager panel.
##
## This page is deliberately outside the world scene and the in-game dashboard.
## By default it consumes `TownsmithCore.content_packs_json(dir)`:
##
##   {"status":"ok","format_version":1,
##    "order":["copper:age","example:copper_age"],
##    "packs":[{"id":"copper:age","version":"0.1.0","namespace":"copper",
##              "requires":[],"provides":["copper:demo"],
##              "path":"content/mods/copper-age"}],
##    "errors":[]}
##
## `--mods-dir <path>` selects the directory passed to the bridge (default
## `content/mods`). `--mods-json <path>` reads a fixture payload instead, which
## is also the fallback when the bridge class is not registered. A relative
## `--mods-dir` resolves from the process working directory; the smoke passes
## an absolute path. The panel prints one source marker per smoke run so a
## caller can tell which path produced the rows.
##
## `order` is authoritative: the list renders exactly that sequence and never
## iterates the `packs` array for display order. A pack may carry `status`
## (`ok`/`error`) and `message`; those messages and the top-level `errors`
## array are shown in the read-only error section. A bridge error envelope
## (`{"status":"error","code":"content.*","message":"..."}`) is shown as the
## read-only load error without inventing pack rows.
##
## The panel is read-only by design. There are no enable/disable toggles, no
## reordering controls, and no writes of any kind. The server owns pack order
## and pack selection; the footer states this.
##
## Run:
##   godot --path godot res://mod_manager.tscn -- --mods-dir content/mods
##   godot --path godot res://mod_manager.tscn -- --mods-json /abs/packs.json
##   godot --headless --path godot res://mod_manager.tscn -- --smoke \
##       --mods-dir /abs/content/mods
##
## Headless markers (one each):
##   MOD_MANAGER_SOURCE source=bridge packs=2
##   MOD_MANAGER status=ok packs=2 order=copper:age,example:copper_age errors=0
##   MOD_MANAGER_A11Y status=ok checks=<n>
##   MOD_MANAGER_EMPTY status=ok
##
## `--smoke` also proves the deterministic focus model (Up/Down/Enter/Escape),
## the focus ring, and the screen-reader contract. Strings are English-only
## developer text for now; pack ids, versions, paths, error text, and bridge
## codes stay verbatim.

const WorldI18n = preload("res://world_i18n.gd")

const DEFAULT_PAYLOAD := "res://tests/mod_manager/packs.json"
const DEFAULT_MODS_DIR := "content/mods"
const BRIDGE_CLASS := "TownsmithCore"
const SUPPORTED_FORMAT := 1

const OK_COLOR := Color(0.36, 0.86, 0.55)
const ERROR_COLOR := Color(0.96, 0.42, 0.38)
const MUTED_COLOR := Color(0.66, 0.71, 0.78)
const TEXT_COLOR := Color(0.88, 0.91, 0.95)

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). The pack list and focus line are polite; the error
## list is assertive while it contains errors, and the footer status is
## assertive only for a load failure.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2

const MAX_A11Y_DESCRIPTION := 200

## Deterministic focus/navigation actions. Up/Down step the pack selection in
## the payload's `order` sequence with wrap, Left/Right walk the focus ring,
## Enter activates the focused control, and Escape returns to the pack list.
## Nothing here mutates the payload or writes a file.
const GAMEPAD_ACTIONS := [
	"ui_up",
	"ui_down",
	"ui_left",
	"ui_right",
	"ui_accept",
	"ui_cancel",
]
const STICK_DEADZONE := 0.5
const GAMEPAD_FOCUS_RING := ["list", "errors", "reload"]

var smoke_mode := false

var _i18n
var _payload_path := DEFAULT_PAYLOAD
var _resolved_path := ""
var _load_error := ""
## Extra human-readable detail for a bridge error envelope. Empty otherwise.
var _load_detail := ""
## `bridge` when rows come from `content_packs_json`, `fixture` otherwise.
var _source := "fixture"
## True when `--mods-json` was passed explicitly; it outranks the bridge.
var _payload_explicit := false
## Raw `--mods-dir` value; blank means `DEFAULT_MODS_DIR`.
var _mods_dir := ""
## True when the bridge class (or its `content_packs_json` method) is missing
## and the fixture payload is in use.
var _bridge_unavailable := false
## One `TownsmithCore` instance while the bridge source is active.
var _core = null
var _format_version := 0
var _raw_pack_count := 0
var _order: Array = []
var _ordered_packs: Array = []
var _errors: Array = []
var _selected_index := 0
var _message_is_error := false

## Whether the last handled navigation came from a gamepad action.
var _gamepad_active := false
## Last accepted navigation action name. Diagnostic only.
var _last_action := ""
## Logical focus target: one `GAMEPAD_FOCUS_RING` entry.
var _focus := "list"
var _stick_held := false

var _title_label: Label
var _subtitle_label: Label
var _path_label: Label
var _reload_button: Button
var _focus_label: Label
var _state_label: Label
var _list: ItemList
var _detail_title: Label
var _detail_id: Label
var _detail_version: Label
var _detail_namespace: Label
var _detail_requires: Label
var _detail_provides: Label
var _detail_path: Label
var _detail_status: Label
var _errors_title: Label
var _errors_list: ItemList
var _footer_label: Label
var _message_label: Label


func _ready() -> void:
	_parse_args()
	_choose_source()
	var locale := "en" if smoke_mode else ""
	_i18n = WorldI18n.new(locale)
	_build_ui()
	_load_payload()
	_render()
	if not _load_error.is_empty():
		var detail := _load_error
		if not _load_detail.is_empty():
			detail += ": " + _load_detail
		_set_message("Cannot read payload (%s)." % detail, true)
	elif _bridge_unavailable:
		_set_message("Bridge unavailable; using fixture payload.", false)
	elif _source == "bridge":
		_set_message("Read-only pack list loaded from the content bridge.", false)
	elif _raw_pack_count == 0 and _order.is_empty():
		_set_message("No packs in this payload.", false)
	else:
		_set_message("Read-only payload loaded.", false)
	if smoke_mode:
		_run_smoke()


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--smoke":
			smoke_mode = true
		elif arg == "--mods-json" and index + 1 < args.size():
			index += 1
			_payload_path = args[index]
			_payload_explicit = true
		elif arg == "--mods-dir" and index + 1 < args.size():
			index += 1
			_mods_dir = args[index]
		index += 1


## Pick the payload source once. An explicit `--mods-json` always wins; without
## it the bridge is used unless the class is not registered, in which case the
## fixture payload keeps the panel and its smoke usable.
func _choose_source() -> void:
	if _payload_explicit:
		_source = "fixture"
		return
	if not ClassDB.class_exists(BRIDGE_CLASS):
		_source = "fixture"
		_payload_path = DEFAULT_PAYLOAD
		_bridge_unavailable = true
		return
	_core = ClassDB.instantiate(BRIDGE_CLASS)
	if _core == null:
		_source = "fixture"
		_payload_path = DEFAULT_PAYLOAD
		_bridge_unavailable = true
		return
	# A stale extension can register the class without the current bridge API
	# (GD-02). Probe the optional call once so `_ready` never crashes on it.
	if not _core.has_method("content_packs_json"):
		_core = null
		_source = "fixture"
		_payload_path = DEFAULT_PAYLOAD
		_bridge_unavailable = true
		return
	_source = "bridge"


func _bridge_dir() -> String:
	return _mods_dir if not _mods_dir.is_empty() else DEFAULT_MODS_DIR


# --- Payload -----------------------------------------------------------------

func _resolve_path(raw: String) -> String:
	var trimmed := raw.strip_edges()
	if trimmed.is_empty():
		return ""
	# `globalize_path` leaves an absolute path unchanged and resolves a
	# `res://`/`user://` path. The smoke passes an absolute fixture path.
	return ProjectSettings.globalize_path(trimmed)


func _reset_payload() -> void:
	_load_error = ""
	_load_detail = ""
	_format_version = 0
	_raw_pack_count = 0
	_order = []
	_ordered_packs = []
	_errors = []
	_selected_index = 0


func _load_payload() -> void:
	if _source == "bridge" and _core != null:
		_load_from_bridge()
		return
	_source = "fixture"
	_load_from_path()


## Read the read-only pack list straight from the content bridge. The bridge
## returns the same payload shape the fixture uses, plus a typed error envelope
## (`status:error` + `code:content.*` + `message`) that is shown as a load
## error rather than rendered as an empty pack list.
func _load_from_bridge() -> void:
	# Defensive guard: a stale extension that registers the class without the
	# bridge method (GD-02) falls back to the fixture payload instead of
	# raising a missing-method error out of `_ready`.
	if _core == null or not _core.has_method("content_packs_json"):
		_core = null
		_source = "fixture"
		_bridge_unavailable = true
		_payload_path = DEFAULT_PAYLOAD
		_load_from_path()
		return
	_reset_payload()
	_resolved_path = _resolve_mods_dir(_bridge_dir())
	if _resolved_path.is_empty():
		_load_error = "no_path"
		return
	var raw = _core.content_packs_json(_resolved_path)
	if not (raw is String):
		_load_error = "bridge_invalid_payload"
		return
	var parser := JSON.new()
	var parse_status := parser.parse(raw)
	if parse_status != OK:
		_load_error = "bridge_json_parse_%d" % parse_status
		return
	var data = parser.data
	if not (data is Dictionary):
		_load_error = "bridge_invalid_payload"
		return
	var payload: Dictionary = data
	if str(payload.get("status", "")).strip_edges() == "error":
		var code := str(payload.get("code", "")).strip_edges()
		_load_error = code if not code.is_empty() else "content.unknown"
		_load_detail = str(payload.get("message", "")).strip_edges()
		# Show the stable code/message in the read-only error section; never
		# invent pack rows for a failed discovery.
		_apply_payload({
			"format_version": SUPPORTED_FORMAT,
			"order": [],
			"packs": [],
			"errors": [{"code": _load_error, "message": _load_detail}],
		})
		return
	_apply_payload(payload)


## A relative directory is passed to the bridge unchanged; the bridge resolves
## it from the process working directory. `res://`/`user://` paths are made
## absolute first so the bridge never sees a Godot-only scheme.
func _resolve_mods_dir(raw: String) -> String:
	var trimmed := raw.strip_edges()
	if trimmed.is_empty():
		return ""
	if trimmed.begins_with("res://") or trimmed.begins_with("user://"):
		return ProjectSettings.globalize_path(trimmed)
	return trimmed


func _load_from_path() -> void:
	_reset_payload()
	_resolved_path = _resolve_path(_payload_path)
	if _resolved_path.is_empty():
		_load_error = "no_path"
		return
	if not FileAccess.file_exists(_resolved_path):
		_load_error = "missing_file"
		return
	var file := FileAccess.open(_resolved_path, FileAccess.READ)
	if file == null:
		_load_error = "open_error_%d" % FileAccess.get_open_error()
		return
	var text := file.get_as_text()
	file.close()
	var parser := JSON.new()
	var parse_status := parser.parse(text)
	if parse_status != OK:
		_load_error = "json_parse_%d" % parse_status
		return
	var data = parser.data
	if not (data is Dictionary):
		_load_error = "invalid_payload"
		return
	_apply_payload(data)


func _apply_payload(payload: Dictionary) -> void:
	var version = payload.get("format_version", null)
	if not (version is int or version is float):
		_load_error = "format_version"
		return
	_format_version = int(version)
	if _format_version != SUPPORTED_FORMAT:
		_load_error = "unsupported_format_%d" % _format_version
		return

	var raw_order = payload.get("order", null)
	var raw_packs = payload.get("packs", null)
	if not (raw_order is Array) or not (raw_packs is Array):
		_load_error = "invalid_payload"
		return
	_raw_pack_count = (raw_packs as Array).size()

	# Payload-level errors first, in payload order. These are data, not a
	# failure to read the payload; the panel still renders and reports them.
	var raw_errors = payload.get("errors", [])
	if raw_errors is Array:
		for value in raw_errors:
			_errors.append("Payload: %s" % _stringify_error(value))
	elif raw_errors != null:
		_errors.append("Payload errors field is not an array; ignored.")

	_order = []
	for value in raw_order:
		_order.append(str(value))

	var by_id := {}
	for pack_value in raw_packs:
		if not (pack_value is Dictionary):
			_errors.append("Ignored a pack entry that is not an object.")
			continue
		var pack: Dictionary = pack_value
		var id := str(pack.get("id", "")).strip_edges()
		if id.is_empty():
			_errors.append("Ignored a pack without an id.")
			continue
		if by_id.has(id):
			_errors.append("Duplicate pack id `%s`; the later entry is ignored." % id)
			continue
		by_id[id] = pack

	var seen_order := {}
	for id in _order:
		var ordered_id := str(id)
		if seen_order.has(ordered_id):
			_errors.append(
				"Duplicate id `%s` in load order; the later entry is ignored." % ordered_id
			)
			continue
		seen_order[ordered_id] = true
		if by_id.has(ordered_id):
			_ordered_packs.append(by_id[ordered_id])
		else:
			_ordered_packs.append({
				"id": ordered_id,
				"version": "",
				"namespace": "",
				"requires": [],
				"provides": [],
				"path": "",
				"status": "error",
				"message": "listed in load order but missing from packs",
				"_missing": true,
			})
			_errors.append(
				"`%s` is in load order but missing from packs." % ordered_id
			)

	# Packs absent from `order` are never displayed: the payload's order is
	# authoritative, and the panel does not invent a second ordering by
	# iterating the packs array.
	for pack_value in raw_packs:
		if not (pack_value is Dictionary):
			continue
		var pack: Dictionary = pack_value
		var id := str(pack.get("id", "")).strip_edges()
		if not id.is_empty() and not seen_order.has(id):
			_errors.append(
				"`%s` is not in the resolved load order and is not shown." % id
			)

	for pack_value in _ordered_packs:
		var pack: Dictionary = pack_value
		if bool(pack.get("_missing", false)):
			continue
		if str(pack.get("status", "ok")).strip_edges() == "error":
			var message := str(pack.get("message", "")).strip_edges()
			_errors.append(
				"%s: %s" % [
					str(pack.get("id", "")),
					message if not message.is_empty() else "status error",
				]
			)


func _stringify_error(value) -> String:
	if value is Dictionary:
		var entry: Dictionary = value
		var parts := PackedStringArray()
		var id := str(entry.get("id", "")).strip_edges()
		var code := str(entry.get("code", "")).strip_edges()
		var message := str(entry.get("message", "")).strip_edges()
		if not id.is_empty():
			parts.append(id)
		if not code.is_empty():
			parts.append(code)
		if not message.is_empty():
			parts.append(message)
		if parts.is_empty():
			return JSON.stringify(entry)
		return ": ".join(parts)
	return str(value)


# --- Rendering ---------------------------------------------------------------

func _render() -> void:
	if _selected_index < 0 or _selected_index >= _ordered_packs.size():
		_selected_index = 0
	_rebuild_list()
	_render_selection()
	_render_errors()
	_refresh_state_label()
	_refresh_path_label()
	_update_focus_label()
	_refresh_accessibility()


func _refresh_path_label() -> void:
	if _path_label == null:
		return
	var path := _resolved_path
	if path.is_empty():
		path = _resolve_path(_payload_path)
	if path.is_empty():
		path = "—"
	_path_label.text = "%s  ·  source %s" % [path, _source]


func _rebuild_list() -> void:
	if _list == null:
		return
	_list.clear()
	for index in range(_ordered_packs.size()):
		var pack: Dictionary = _ordered_packs[index]
		_list.add_item(_row_text(pack, index))
		_list.set_item_metadata(index, index)
		if index == _selected_index:
			_list.select(index)


func _row_text(pack: Dictionary, index: int) -> String:
	var status := ""
	if bool(pack.get("_missing", false)):
		status = "  ·  MISSING"
	elif str(pack.get("status", "ok")).strip_edges() == "error":
		status = "  ·  ERROR"
	return "#%s  %s  v%s  ·  namespace %s  ·  requires %s  ·  provides %s%s" % [
		str(index + 1),
		_text_or_dash(pack.get("id", "")),
		_text_or_dash(pack.get("version", "")),
		_text_or_dash(pack.get("namespace", "")),
		_format_list(pack.get("requires", [])),
		_format_list(pack.get("provides", [])),
		status,
	]


func _render_selection() -> void:
	if _ordered_packs.is_empty():
		_detail_title.text = "No pack selected"
		_detail_id.text = "Id: —"
		_detail_version.text = "Version: —"
		_detail_namespace.text = "Namespace: —"
		_detail_requires.text = "Requires: —"
		_detail_provides.text = "Provides: —"
		_detail_path.text = "Path: —"
		_detail_status.text = "Status: —"
		return
	var pack: Dictionary = _ordered_packs[_selected_index]
	_detail_title.text = "#%s %s" % [
		str(_selected_index + 1),
		_text_or_dash(pack.get("id", "")),
	]
	_detail_id.text = "Id: %s" % _text_or_dash(pack.get("id", ""))
	_detail_version.text = "Version: %s" % _text_or_dash(pack.get("version", ""))
	_detail_namespace.text = "Namespace: %s" % _text_or_dash(pack.get("namespace", ""))
	_detail_requires.text = "Requires: %s" % _format_list(pack.get("requires", []))
	_detail_provides.text = "Provides: %s" % _format_list(pack.get("provides", []))
	_detail_path.text = "Path: %s" % _text_or_dash(pack.get("path", ""))
	_detail_status.text = "Status: %s" % _status_text(pack)


func _render_errors() -> void:
	if _errors_title == null or _errors_list == null:
		return
	_errors_title.text = "Load errors (%s)" % _i18n.format_int(_errors.size())
	_errors_list.clear()
	if _errors.is_empty():
		_errors_list.add_item("No errors.")
		_errors_list.set_item_disabled(0, true)
		return
	for index in range(_errors.size()):
		_errors_list.add_item("%s. %s" % [str(index + 1), str(_errors[index])])


func _refresh_state_label() -> void:
	if _state_label == null:
		return
	_state_label.text = "Format %s · %s %s · %s %s · order %s" % [
		_i18n.format_int(_format_version),
		_i18n.format_int(_ordered_packs.size()),
		_plural(_ordered_packs.size(), "pack", "packs"),
		_i18n.format_int(_errors.size()),
		_plural(_errors.size(), "error", "errors"),
		_order_text(),
	]


func _set_message(text: String, is_error: bool) -> void:
	if _message_label == null:
		return
	_message_is_error = is_error
	_message_label.text = text
	_message_label.add_theme_color_override(
		"font_color", ERROR_COLOR if is_error else OK_COLOR
	)
	_refresh_accessibility()


func _status_text(pack: Dictionary) -> String:
	if bool(pack.get("_missing", false)):
		return "error · listed in load order but missing from packs"
	var status := str(pack.get("status", "ok")).strip_edges()
	if status.is_empty():
		status = "ok"
	var message := str(pack.get("message", "")).strip_edges()
	if status == "ok":
		return "ok"
	return "%s · %s" % [status, message if not message.is_empty() else "no message"]


func _text_or_dash(value) -> String:
	var text := str(value).strip_edges()
	return text if not text.is_empty() else "—"


func _format_list(value) -> String:
	if value == null:
		return "—"
	if value is PackedStringArray or value is Array:
		var parts := PackedStringArray()
		for item in value:
			parts.append(str(item))
		return "—" if parts.is_empty() else ", ".join(parts)
	return str(value)


func _order_text() -> String:
	if _order.is_empty():
		return "—"
	return " → ".join(_packed_order())


func _order_marker() -> String:
	if _order.is_empty():
		return "none"
	return ",".join(_packed_order())


func _packed_order() -> PackedStringArray:
	var parts := PackedStringArray()
	for id in _order:
		parts.append(str(id))
	return parts


func _plural(count: int, singular: String, plural: String) -> String:
	return singular if count == 1 else plural


func _on_reload_pressed() -> void:
	_reload()


func _reload() -> void:
	_load_payload()
	_render()
	if _load_error.is_empty():
		_set_message("Reloaded read-only payload.", false)
	else:
		_set_message("Cannot read payload (%s)." % _load_error, true)


func _on_list_selected(index: int) -> void:
	if index < 0 or index >= _ordered_packs.size():
		return
	_selected_index = index
	_render_selection()
	_refresh_accessibility()


# --- Focus and navigation ----------------------------------------------------

func _focus_display(focus: String) -> String:
	match focus:
		"list":
			return "Packs"
		"errors":
			return "Load errors"
		"reload":
			return "Reload file"
	return focus


func _update_focus_label() -> void:
	if _focus_label == null:
		return
	_focus_label.text = "Focus: %s" % _focus_display(_focus)
	_focus_label.accessibility_name = "Focus"
	var focus_text := (
		"Current focus: %s. Up/Down steps packs; "
		+ "Left/Right moves the focus ring; Enter activates; "
		+ "Escape returns to the pack list."
	) % _focus_display(_focus)
	_focus_label.accessibility_description = _bounded(focus_text)
	_focus_label.accessibility_live = A11Y_LIVE_POLITE


func _set_focus(focus: String) -> void:
	_focus = focus
	match focus:
		"list":
			if _list != null:
				_list.grab_focus()
		"errors":
			if _errors_list != null:
				_errors_list.grab_focus()
		"reload":
			if _reload_button != null:
				_reload_button.grab_focus()
	_update_focus_label()


func _select_index(index: int) -> void:
	if index < 0 or index >= _ordered_packs.size():
		return
	_selected_index = index
	if _list != null:
		_list.select(index)
	_render_selection()
	_refresh_accessibility()


## Apply one named navigation action and return the resulting snapshot.
## Unknown actions are ignored and leave the last action unchanged. This is
## the synthetic entry point used by the headless smoke; live keyboard and
## joypad events call the same dispatch through `_unhandled_input`.
func gamepad_action(action: String) -> Dictionary:
	_dispatch_action(action)
	return gamepad_snapshot()


func gamepad_snapshot() -> Dictionary:
	return {
		"active": _gamepad_active,
		"last_action": _last_action,
		"focus": _focus,
		"selected": _selected_index,
		"selected_id": (
			str((_ordered_packs[_selected_index] as Dictionary).get("id", ""))
			if _selected_index >= 0 and _selected_index < _ordered_packs.size()
			else ""
		),
		"packs": _ordered_packs.size(),
		"order": _order_marker(),
		"errors": _errors.size(),
	}


func _dispatch_action(action: String) -> bool:
	if not GAMEPAD_ACTIONS.has(action):
		return false
	var handled := false
	match action:
		"ui_up":
			handled = _step_selection(-1)
		"ui_down":
			handled = _step_selection(1)
		"ui_left":
			handled = _move_focus(-1)
		"ui_right":
			handled = _move_focus(1)
		"ui_accept":
			handled = _accept_focused()
		"ui_cancel":
			handled = _cancel_focus()
	if not handled:
		return false
	_gamepad_active = action != "ui_cancel"
	_last_action = action
	return true


func _step_selection(step: int) -> bool:
	if _ordered_packs.is_empty():
		return false
	_focus = "list"
	var index := _selected_index
	if index < 0 or index >= _ordered_packs.size():
		index = 0
	else:
		index = posmod(index + step, _ordered_packs.size())
	_select_index(index)
	if _list != null:
		_list.grab_focus()
	_update_focus_label()
	return true


func _move_focus(direction: int) -> bool:
	var index := GAMEPAD_FOCUS_RING.find(_focus)
	if index < 0:
		index = 0
	var focus: String = GAMEPAD_FOCUS_RING[
		posmod(index + direction, GAMEPAD_FOCUS_RING.size())
	]
	_set_focus(focus)
	return true


func _accept_focused() -> bool:
	match _focus:
		"list":
			if _ordered_packs.is_empty():
				return false
			_select_index(_selected_index)
			if _list != null:
				_list.grab_focus()
			return true
		"errors":
			if _errors_list != null:
				_errors_list.grab_focus()
			return true
		"reload":
			_reload()
			return true
	return false


func _cancel_focus() -> bool:
	_focus = "list"
	if _list != null:
		_list.grab_focus()
	_update_focus_label()
	return true


func _unhandled_input(event: InputEvent) -> void:
	var action := _action_for_event(event)
	if action.is_empty():
		return
	if _dispatch_action(action):
		get_viewport().set_input_as_handled()


func _action_for_event(event: InputEvent) -> String:
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return ""
		match key.keycode:
			KEY_UP:
				return "ui_up"
			KEY_DOWN:
				return "ui_down"
			KEY_LEFT:
				return "ui_left"
			KEY_RIGHT:
				return "ui_right"
			KEY_ENTER, KEY_KP_ENTER:
				return "ui_accept"
			KEY_ESCAPE:
				return "ui_cancel"
		return ""
	if event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		if not button.pressed:
			return ""
		for action in GAMEPAD_ACTIONS:
			if InputMap.event_is_action(button, action):
				return action
		match button.button_index:
			JOY_BUTTON_A:
				return "ui_accept"
			JOY_BUTTON_B:
				return "ui_cancel"
			JOY_BUTTON_DPAD_UP:
				return "ui_up"
			JOY_BUTTON_DPAD_DOWN:
				return "ui_down"
			JOY_BUTTON_DPAD_LEFT:
				return "ui_left"
			JOY_BUTTON_DPAD_RIGHT:
				return "ui_right"
		return ""
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if motion.axis != JOY_AXIS_LEFT_X and motion.axis != JOY_AXIS_LEFT_Y:
			return ""
		if absf(motion.axis_value) < STICK_DEADZONE:
			_stick_held = false
			return ""
		if _stick_held:
			return ""
		_stick_held = true
		if motion.axis == JOY_AXIS_LEFT_X:
			return "ui_right" if motion.axis_value > 0.0 else "ui_left"
		return "ui_down" if motion.axis_value > 0.0 else "ui_up"
	return ""


# --- UI construction ---------------------------------------------------------

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var background := ColorRect.new()
	background.color = Color(0.055, 0.065, 0.08)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_bottom", 20)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)

	_title_label = Label.new()
	_title_label.text = "Mod manager"
	_title_label.add_theme_font_size_override("font_size", 30)
	_title_label.add_theme_color_override("font_color", TEXT_COLOR)
	root.add_child(_title_label)

	_subtitle_label = Label.new()
	_subtitle_label.text = (
		"Read-only view of the resolved pack load order (docs/91 §8). "
		+ "By default the rows come from the bridge `content_packs_json`; "
		+ "a fixture JSON payload stands in when the bridge is unavailable. "
		+ "The server owns order and selection. This panel never enables, "
		+ "disables, reorders, or writes packs."
	)
	_subtitle_label.add_theme_color_override("font_color", MUTED_COLOR)
	_subtitle_label.add_theme_font_size_override("font_size", 14)
	_subtitle_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_subtitle_label)

	root.add_child(_build_toolbar())

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(columns)
	columns.add_child(_build_list_panel())
	columns.add_child(_build_detail_panel())

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	root.add_child(footer)

	_footer_label = Label.new()
	_footer_label.text = (
		"Read-only: the server owns pack order. No enable/disable, reorder, "
		+ "or write controls exist on this page."
	)
	_footer_label.add_theme_color_override("font_color", MUTED_COLOR)
	_footer_label.add_theme_font_size_override("font_size", 13)
	_footer_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(_footer_label)

	_message_label = Label.new()
	_message_label.text = "Ready."
	_message_label.add_theme_font_size_override("font_size", 13)
	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	footer.add_child(_message_label)


func _build_toolbar() -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _panel_style())

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	panel.add_child(row)

	var payload_label := Label.new()
	payload_label.text = "Payload"
	row.add_child(payload_label)

	_path_label = Label.new()
	_path_label.text = "—"
	_path_label.add_theme_color_override("font_color", MUTED_COLOR)
	_path_label.add_theme_font_size_override("font_size", 13)
	_path_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_path_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(_path_label)

	_reload_button = Button.new()
	_reload_button.text = "Reload file"
	_reload_button.tooltip_text = "Re-reads the JSON payload from disk. No files are written."
	_reload_button.pressed.connect(_on_reload_pressed)
	row.add_child(_reload_button)

	_focus_label = Label.new()
	_focus_label.text = "Focus: Packs"
	_focus_label.add_theme_color_override("font_color", TEXT_COLOR)
	_focus_label.add_theme_font_size_override("font_size", 13)
	row.add_child(_focus_label)

	_state_label = Label.new()
	_state_label.add_theme_color_override("font_color", TEXT_COLOR)
	_state_label.add_theme_font_size_override("font_size", 13)
	_state_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_state_label)
	return panel


func _build_list_panel() -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(600.0, 0.0)
	panel.add_theme_stylebox_override("panel", _panel_style())

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	var heading := Label.new()
	heading.text = "Packs (resolved load order)"
	heading.add_theme_font_size_override("font_size", 18)
	heading.add_theme_color_override("font_color", TEXT_COLOR)
	box.add_child(heading)

	var hint := Label.new()
	hint.text = (
		"Rows follow the payload `order` array exactly. The server owns this "
		+ "order; the panel does not reorder or enable/disable packs."
	)
	hint.add_theme_color_override("font_color", MUTED_COLOR)
	hint.add_theme_font_size_override("font_size", 12)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)

	_list = ItemList.new()
	_list.focus_mode = Control.FOCUS_ALL
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_list_selected)
	box.add_child(_list)
	return panel


func _build_detail_panel() -> Control:
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED

	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _panel_style())
	scroll.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	_detail_title = Label.new()
	_detail_title.text = "No pack selected"
	_detail_title.add_theme_font_size_override("font_size", 18)
	_detail_title.add_theme_color_override("font_color", TEXT_COLOR)
	box.add_child(_detail_title)

	_detail_id = _add_detail_label(box, "Id: —")
	_detail_version = _add_detail_label(box, "Version: —")
	_detail_namespace = _add_detail_label(box, "Namespace: —")
	_detail_requires = _add_detail_label(box, "Requires: —")
	_detail_provides = _add_detail_label(box, "Provides: —")
	_detail_path = _add_detail_label(box, "Path: —")
	_detail_status = _add_detail_label(box, "Status: —")

	_errors_title = Label.new()
	_errors_title.text = "Load errors (0)"
	_errors_title.add_theme_font_size_override("font_size", 16)
	_errors_title.add_theme_color_override("font_color", MUTED_COLOR)
	box.add_child(_errors_title)

	_errors_list = ItemList.new()
	_errors_list.focus_mode = Control.FOCUS_ALL
	_errors_list.custom_minimum_size = Vector2(0.0, 140.0)
	_errors_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_errors_list)

	var hint := Label.new()
	hint.text = (
		"Top-level `errors` entries and per-pack `status:error` messages are "
		+ "listed here. They are read-only data from the payload."
	)
	hint.add_theme_color_override("font_color", MUTED_COLOR)
	hint.add_theme_font_size_override("font_size", 12)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)
	return scroll


func _add_detail_label(box: VBoxContainer, text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", TEXT_COLOR)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(label)
	return label


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.105, 0.125)
	style.border_color = Color(0.20, 0.24, 0.30)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.content_margin_left = 14.0
	style.content_margin_top = 12.0
	style.content_margin_right = 14.0
	style.content_margin_bottom = 12.0
	return style


# --- Screen-reader semantics -------------------------------------------------

func _a11y_entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {
			"name": "",
			"description": "",
			"role": role,
			"class": "",
			"live": "off",
			"visible": false,
			"focus_mode": "none",
			"reachable": false,
		}
	var live := "off"
	if control.accessibility_live == A11Y_LIVE_POLITE:
		live = "polite"
	elif control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		live = "assertive"
	var focus_mode := "none"
	if control.focus_mode == Control.FOCUS_ALL:
		focus_mode = "all"
	elif control.focus_mode == Control.FOCUS_CLICK:
		focus_mode = "click"
	return {
		"name": control.accessibility_name,
		"description": control.accessibility_description,
		"role": role,
		"class": control.get_class(),
		"live": live,
		"visible": control.visible,
		"focus_mode": focus_mode,
		"reachable": (
			control.is_inside_tree()
			and control.visible
			and control.focus_mode == Control.FOCUS_ALL
		),
	}


func accessibility_snapshot() -> Dictionary:
	var entries := {
		"title": _a11y_entry(_title_label, "heading"),
		"subtitle": _a11y_entry(_subtitle_label, "label"),
		"path": _a11y_entry(_path_label, "status"),
		"focus": _a11y_entry(_focus_label, "status"),
		"list": _a11y_entry(_list, "list"),
		"detail_title": _a11y_entry(_detail_title, "heading"),
		"detail_id": _a11y_entry(_detail_id, "label"),
		"detail_version": _a11y_entry(_detail_version, "label"),
		"detail_namespace": _a11y_entry(_detail_namespace, "label"),
		"detail_requires": _a11y_entry(_detail_requires, "label"),
		"detail_provides": _a11y_entry(_detail_provides, "label"),
		"detail_path": _a11y_entry(_detail_path, "label"),
		"detail_status": _a11y_entry(_detail_status, "status"),
		"errors_title": _a11y_entry(_errors_title, "heading"),
		"errors": _a11y_entry(_errors_list, "list"),
		"reload": _a11y_entry(_reload_button, "button"),
		"footer": _a11y_entry(_footer_label, "label"),
		"state": _a11y_entry(_state_label, "status"),
		"message": _a11y_entry(_message_label, "status"),
	}
	var unlabelled: Array[String] = []
	var longest := 0
	var live := {}
	for key in entries.keys():
		var entry: Dictionary = entries[key]
		var name := str(entry["name"]).strip_edges()
		var description := str(entry["description"]).strip_edges()
		if name.is_empty() or description.is_empty():
			unlabelled.append(str(key))
		longest = maxi(longest, str(entry["description"]).length())
		live[key] = entry["live"]
	return {
		"entries": entries,
		"live": live,
		"rows": _row_texts(),
		"error_rows": _error_texts(),
		"order": _order.duplicate(),
		"counts": {
			"total": entries.size(),
			"labelled": entries.size() - unlabelled.size(),
			"unlabelled": unlabelled,
			"packs": _ordered_packs.size(),
			"errors": _errors.size(),
			"max_description": longest,
			"bound": MAX_A11Y_DESCRIPTION,
		},
	}


func _row_texts() -> Array:
	var rows: Array = []
	if _list == null:
		return rows
	for index in _list.item_count:
		rows.append(_list.get_item_text(index))
	return rows


func _error_texts() -> Array:
	var rows: Array = []
	if _errors_list == null:
		return rows
	for index in _errors_list.item_count:
		rows.append(_errors_list.get_item_text(index))
	return rows


func _refresh_accessibility() -> void:
	if _title_label == null:
		return
	_title_label.accessibility_name = "Mod manager"
	_title_label.accessibility_description = _bounded(
		"Read-only mod and content-pack manager. The server owns pack order. "
		+ "No enable, disable, reorder, or write action exists."
	)
	if _subtitle_label != null:
		_set_a11y_text(_subtitle_label, "About this panel", _subtitle_label.text)
	if _path_label != null:
		_path_label.accessibility_name = "Payload source"
		_path_label.accessibility_description = _bounded(
			"Pack source: %s. Path: %s. Read-only; no files are written."
			% [
				_source,
				_resolved_path if not _resolved_path.is_empty() else "none",
			]
		)
	if _focus_label != null:
		_update_focus_label()
	if _list != null:
		_list.accessibility_name = "Packs in resolved load order"
		var selected_row := _selected_row_text()
		_list.accessibility_description = _bounded(
			"%s %s in resolved load order. Selected: %s." % [
				_i18n.format_int(_ordered_packs.size()),
				_plural(_ordered_packs.size(), "pack", "packs"),
				selected_row if not selected_row.is_empty() else "none",
			]
		)
		_list.accessibility_live = A11Y_LIVE_POLITE
	if _detail_title != null:
		_detail_title.accessibility_name = "Selected pack"
		_set_a11y_text(_detail_title, "Selected pack", _detail_title.text)
		_detail_title.accessibility_live = A11Y_LIVE_POLITE
	if _detail_id != null:
		_set_a11y_text(_detail_id, "Selected pack id", "Pack id in the payload.")
	if _detail_version != null:
		_set_a11y_text(_detail_version, "Selected pack version", "Pack version.")
	if _detail_namespace != null:
		_set_a11y_text(_detail_namespace, "Selected pack namespace", "Pack namespace.")
	if _detail_requires != null:
		_set_a11y_text(
			_detail_requires, "Selected pack requires", "Pack dependencies, in payload order."
		)
	if _detail_provides != null:
		_set_a11y_text(
			_detail_provides, "Selected pack provides", "Content ids provided by the pack."
		)
	if _detail_path != null:
		_set_a11y_text(_detail_path, "Selected pack path", "Pack path from the payload.")
	if _detail_status != null:
		_set_a11y_text(
			_detail_status, "Selected pack status", "Pack status and error message."
		)
	if _errors_title != null:
		_errors_title.accessibility_name = "Load errors heading"
		_set_a11y_text(_errors_title, "Load errors heading", _errors_title.text)
	if _errors_list != null:
		_errors_list.accessibility_name = "Load errors"
		var first_error := str(_errors[0]) if not _errors.is_empty() else "No errors."
		_errors_list.accessibility_description = _bounded(
			"%s %s. %s" % [
				_i18n.format_int(_errors.size()),
				_plural(_errors.size(), "error", "errors"),
				first_error,
			]
		)
		_errors_list.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if not _errors.is_empty() else A11Y_LIVE_POLITE
		)
	if _reload_button != null:
		_reload_button.accessibility_name = "Reload file"
		_reload_button.accessibility_description = _bounded(
			"Re-reads the JSON payload from disk. No files are written."
		)
	if _footer_label != null:
		_footer_label.accessibility_name = "Read-only notice"
		_set_a11y_text(_footer_label, "Read-only notice", _footer_label.text)
	if _state_label != null:
		_state_label.accessibility_name = "Panel state"
		_set_a11y_text(_state_label, "Panel state", _state_label.text)
	if _message_label != null:
		_message_label.accessibility_name = "Panel status"
		_set_a11y_text(_message_label, "Panel status", _message_label.text)
		_message_label.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if _message_is_error else A11Y_LIVE_POLITE
		)


func _selected_row_text() -> String:
	if _list == null:
		return ""
	for index in _list.item_count:
		if int(_list.get_item_metadata(index)) == _selected_index:
			return _list.get_item_text(index)
	return ""


func _set_a11y_text(control: Control, name: String, fallback: String) -> void:
	if control == null:
		return
	control.accessibility_name = name
	var text := ""
	if control is Label:
		text = (control as Label).text.strip_edges()
	elif control is Button:
		text = (control as Button).text.strip_edges()
	control.accessibility_description = _bounded(text if not text.is_empty() else fallback)


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= MAX_A11Y_DESCRIPTION:
		return trimmed
	return trimmed.left(MAX_A11Y_DESCRIPTION - 1).strip_edges() + "…"


func _a11y_no_leak(snapshot: Dictionary) -> bool:
	var entries: Dictionary = snapshot["entries"]
	for key in entries:
		var entry: Dictionary = entries[key]
		for field in ["name", "description"]:
			var text := str(entry[field])
			if text.contains("!base.ui.") or text.begins_with("!"):
				return false
	return true


# --- Headless smoke ----------------------------------------------------------

func _run_smoke() -> void:
	print("MOD_MANAGER_SOURCE source=%s packs=%d" % [_source, _ordered_packs.size()])
	if not _load_error.is_empty():
		print("MOD_MANAGER status=failed reason=%s" % _load_error)
		get_tree().quit(1)
		return

	var status := "ok"
	var checks := 0

	checks += 1
	if _format_version != SUPPORTED_FORMAT:
		status = "format"
	checks += 1
	if _ordered_packs.size() != _order.size():
		status = "order_size"
	for index in range(_ordered_packs.size()):
		checks += 1
		if (
			status == "ok"
			and str((_ordered_packs[index] as Dictionary).get("id", ""))
			!= str(_order[index])
		):
			status = "order_%d" % index
	checks += 1
	if _list.item_count != _ordered_packs.size():
		status = "list_count"
	checks += 1
	for index in range(_list.item_count):
		if int(_list.get_item_metadata(index)) != index:
			status = "list_metadata"
			break
	checks += 1
	if _selected_index != 0:
		status = "selection"
	checks += 1
	if _errors_list.item_count != maxi(1, _errors.size()):
		status = "errors_list"
	checks += 1
	if _footer_label == null or not _footer_label.text.contains("server"):
		status = "footer"

	# GD-02 bridge contract: the bridge source is only reported when the
	# optional `content_packs_json` call is actually present.
	checks += 1
	if _source == "bridge" and (_core == null or not _core.has_method("content_packs_json")):
		status = "bridge_contract"
	if _source == "fixture" and _bridge_unavailable:
		checks += 1
		if _payload_path != DEFAULT_PAYLOAD:
			status = "bridge_fallback_payload"

	# Empty payload contract. A payload with packs but no order is not
	# "empty": it renders the structural errors instead.
	if _raw_pack_count == 0 and _order.is_empty() and _ordered_packs.is_empty():
		print("MOD_MANAGER_EMPTY status=ok")
		get_tree().quit(0)
		return

	var gamepad := _run_gamepad_smoke()
	if status == "ok" and str(gamepad["status"]) != "ok":
		status = "gamepad_" + str(gamepad["status"])

	var a11y := _run_a11y_smoke()
	if status == "ok" and str(a11y["status"]) != "ok":
		status = "a11y_" + str(a11y["status"])

	var marker := "MOD_MANAGER status=%s packs=%d order=%s errors=%d" % [
		"ok" if status == "ok" else "failed",
		_ordered_packs.size(),
		_order_marker(),
		_errors.size(),
	]
	if status != "ok":
		marker += " reason=" + status
	print(marker)
	if status != "ok":
		push_error("Mod manager smoke failed: " + status)
	get_tree().quit(0 if status == "ok" else 1)


func _run_gamepad_smoke() -> Dictionary:
	var checks := 0
	var status := "ok"
	var start_index := _selected_index
	var start_focus := _focus
	var start_order := _order_marker()
	if _ordered_packs.is_empty():
		print("MOD_MANAGER_GAMEPAD status=setup checks=0")
		return {"status": "setup", "checks": 0}

	_select_index(0)
	_set_focus("list")

	var pad: Dictionary
	if _ordered_packs.size() >= 2:
		pad = gamepad_action("ui_down")
		checks += 1
		if int(pad["selected"]) != 1 or str(pad["focus"]) != "list":
			status = "down"
		pad = gamepad_action("ui_down")
		checks += 1
		if status == "ok" and int(pad["selected"]) != 0:
			status = "wrap_down"
		pad = gamepad_action("ui_up")
		checks += 1
		if status == "ok" and int(pad["selected"]) != 1:
			status = "wrap_up"
	else:
		pad = gamepad_action("ui_down")
		checks += 1
		if int(pad["selected"]) != 0:
			status = "single_down"

	pad = gamepad_action("ui_left")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "reload":
		status = "left_wrap"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "list":
		status = "right_wrap"
	pad = gamepad_action("ui_right")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "errors":
		status = "right_errors"
	pad = gamepad_action("ui_accept")
	checks += 1
	if status == "ok" and str(pad["focus"]) != "errors":
		status = "accept_errors"
	pad = gamepad_action("ui_unknown")
	checks += 1
	if status == "ok" and (
		str(pad["focus"]) != "errors" or str(pad["last_action"]) != "ui_accept"
	):
		status = "unknown"
	pad = gamepad_action("ui_cancel")
	checks += 1
	if status == "ok" and (str(pad["focus"]) != "list" or bool(pad["active"])):
		status = "cancel"
	checks += 1
	if status == "ok" and _order_marker() != start_order:
		status = "order_mutated"

	# Leave the scene as the walkthrough found it for the accessibility and
	# marker blocks that follow.
	_select_index(start_index)
	_set_focus(start_focus)

	print("MOD_MANAGER_GAMEPAD status=%s checks=%d" % [status, checks])
	return {"status": status, "checks": checks}


func _run_a11y_smoke() -> Dictionary:
	var checks := 0
	var status := "ok"
	var start_index := _selected_index
	var start_focus := _focus
	_i18n.set_locale("en")
	_selected_index = 0
	_focus = "list"
	_update_focus_label()
	_refresh_accessibility()
	var snap := accessibility_snapshot()
	var entries: Dictionary = snap["entries"]

	checks += 1
	if not (snap["counts"]["unlabelled"] as Array).is_empty():
		status = "unlabelled"

	var required := [
		"title",
		"subtitle",
		"path",
		"focus",
		"list",
		"detail_title",
		"detail_id",
		"detail_version",
		"detail_namespace",
		"detail_requires",
		"detail_provides",
		"detail_path",
		"detail_status",
		"errors_title",
		"errors",
		"reload",
		"footer",
		"state",
		"message",
	]
	for key in required:
		checks += 1
		if status == "ok" and not entries.has(key):
			status = "missing_" + str(key)

	checks += 1
	if status == "ok" and str(snap["live"]["list"]) != "polite":
		status = "live_list"
	checks += 1
	var expected_errors_live := "assertive" if not _errors.is_empty() else "polite"
	if status == "ok" and str(snap["live"]["errors"]) != expected_errors_live:
		status = "live_errors"
	checks += 1
	if status == "ok" and str(snap["live"]["message"]) != "polite":
		status = "live_message"
	checks += 1
	if status == "ok" and not _a11y_no_leak(snap):
		status = "leak"
	checks += 1
	if status == "ok" and int((snap["counts"] as Dictionary)["max_description"]) > MAX_A11Y_DESCRIPTION:
		status = "bound"
	checks += 1
	if status == "ok" and str(entries["title"]["name"]) != "Mod manager":
		status = "title_name"
	checks += 1
	if status == "ok" and not str(entries["list"]["description"]).contains(
		"%s %s" % [
			_i18n.format_int(_ordered_packs.size()),
			_plural(_ordered_packs.size(), "pack", "packs"),
		]
	):
		status = "list_count"
	checks += 1
	if status == "ok" and (snap["rows"] as Array).size() != _ordered_packs.size():
		status = "rows_count"
	checks += 1
	if status == "ok":
		var rows: Array = snap["rows"]
		for index in range(rows.size()):
			if not str(rows[index]).contains(str(_order[index])):
				status = "rows_order"
				break
	checks += 1
	if status == "ok" and not str(entries["detail_id"]["description"]).contains(
		str(_order[0]) if not _order.is_empty() else "—"
	):
		status = "detail_id"
	checks += 1
	if status == "ok" and not str(entries["state"]["description"]).contains("order"):
		status = "state_order"
	checks += 1
	if status == "ok" and not str(entries["footer"]["description"]).contains("server"):
		status = "footer_server"
	checks += 1
	if status == "ok" and not str(entries["reload"]["description"]).contains("No files"):
		status = "reload_read_only"
	checks += 1
	if status == "ok" and not str(entries["errors"]["description"]).contains(
		"%s %s" % [
			_i18n.format_int(_errors.size()),
			_plural(_errors.size(), "error", "errors"),
		]
	):
		status = "errors_count"

	print("MOD_MANAGER_A11Y status=%s checks=%d" % [status, checks])

	_selected_index = start_index
	_focus = start_focus
	_render()
	return {"status": status, "checks": checks}
