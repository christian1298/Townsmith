extends RefCounted

## Four savable Mayor-camera views per save slot (docs/102, docs/100 F-4k).
##
## A view is the orbit state the Mayor camera already owns: the focus point,
## yaw, pitch, and distance. The store writes it to the world's own
## `world_settings.cfg` beside the save slots, under one section per slot:
##
##     [camera_presets]
##     slot_1_view_1="169,41,125,0,55,90"
##
## Values are plain decimal strings so an old or hand-edited file can never
## crash a load: a malformed entry decodes to an empty view and recall of that
## slot is a no-op. Files are read on every recall, so a preset stored in one
## process is visible to the next one without a cache or a restart.
##
## Keyboard and gamepad are named actions, not raw key checks, so a future
## rebinding surface (#883) can replace the events without touching the world:
##
##     camera_view_store_1..4   Ctrl+1..4
##     camera_view_recall_1..4  Shift+1..4
##
## The pad chord is shoulder + D-pad: hold LB and a D-pad direction to store,
## hold RB and a direction to recall. Godot's InputMap cannot express a chord,
## so the D-pad button is registered on the same actions for discoverability
## and the world combines it with the live shoulder state. A plain D-pad press
## therefore still belongs to the existing build-ghost movement.

const SLOT_COUNT := 4
## Same directory as the save slots, so a copy of the world directory carries
## its camera views with it.
const SETTINGS_FILE := "world_settings.cfg"
const SECTION := "camera_presets"
## Recall eases for ~250 ms. `UiMotion.camera_duration` clamps and collapses
## this to zero when Reduced motion is on.
const EASE_SECONDS := 0.25

const STORE_ACTIONS := [
	"camera_view_store_1",
	"camera_view_store_2",
	"camera_view_store_3",
	"camera_view_store_4",
]
const RECALL_ACTIONS := [
	"camera_view_recall_1",
	"camera_view_recall_2",
	"camera_view_recall_3",
	"camera_view_recall_4",
]
const PAD_BUTTONS := [
	JOY_BUTTON_DPAD_UP,
	JOY_BUTTON_DPAD_DOWN,
	JOY_BUTTON_DPAD_LEFT,
	JOY_BUTTON_DPAD_RIGHT,
]
## Hold to store; hold to recall. The two shoulders keep the four directions
## free for the existing ghost movement when neither is held.
const STORE_MODIFIER := JOY_BUTTON_LEFT_SHOULDER
const RECALL_MODIFIER := JOY_BUTTON_RIGHT_SHOULDER

## Bounds used only to reject absurd hand-edited values. The camera's own
## `refresh()` still owns the real pitch/distance clamp.
const MAX_DISTANCE_M := 100000.0
const MIN_DISTANCE_M := 0.01
const MAX_ABS_COORD := 10000000.0

## Full-slot Copy / Export TSV (docs/102). The export is read-only presentation
## over the four modeled views of one save slot, in slot/view order independent
## of the camera, the focused control, and a view dictionary's key order.
## `NOT_AVAILABLE` marks an absent field; the matching cell also carries the
## localized Missing reason.
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "camera_presets.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1048576
## Bounded a11y names/descriptions, including after pseudo expansion.
const A11Y_MAX := 120

static var _export_dir := ""
static var _export_max_rows := MAX_EXPORT_ROWS
static var _export_max_bytes := MAX_EXPORT_BYTES
static var _last_copied_text := ""
static var _last_exported_text := ""
static var _last_export_path := ""
static var _last_copy_result: Dictionary = {}
static var _last_export_result: Dictionary = {}


static func settings_path(world_root: String) -> String:
	return world_root.path_join(SETTINGS_FILE)


static func _key(slot: int, index: int) -> String:
	return "slot_%d_view_%d" % [slot, index + 1]


## Register the eight named actions once per process. An existing action (from
## a project override or a prior call) is kept and only missing events are
## added, so this is safe from every scene entry point.
static func ensure_actions() -> void:
	for index in SLOT_COUNT:
		_ensure_action(
			str(STORE_ACTIONS[index]), KEY_1 + index, true, false, int(PAD_BUTTONS[index])
		)
		_ensure_action(
			str(RECALL_ACTIONS[index]), KEY_1 + index, false, true, int(PAD_BUTTONS[index])
		)


static func _ensure_action(action: String, keycode: int, ctrl: bool, shift: bool, button: int) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	if not _has_key_event(action, keycode, ctrl, shift):
		var event := InputEventKey.new()
		event.physical_keycode = keycode
		event.ctrl_pressed = ctrl
		event.shift_pressed = shift
		InputMap.action_add_event(action, event)
	if not _has_joy_event(action, button):
		var joy := InputEventJoypadButton.new()
		joy.button_index = button
		InputMap.action_add_event(action, joy)


static func _has_key_event(action: String, keycode: int, ctrl: bool, shift: bool) -> bool:
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			var key := event as InputEventKey
			if key.physical_keycode == keycode \
				and key.ctrl_pressed == ctrl and key.shift_pressed == shift:
				return true
	return false


static func _has_joy_event(action: String, button: int) -> bool:
	for event in InputMap.action_get_events(action):
		if event is InputEventJoypadButton and event.button_index == button:
			return true
	return false


## 0-based view index for a D-pad button, or `-1` for anything else.
static func pad_index(button: int) -> int:
	return PAD_BUTTONS.find(int(button))


## `[empty, ...]` with four entries. Missing or malformed entries stay empty.
static func load_all(world_root: String, slot: int) -> Array:
	var views: Array = []
	for index in SLOT_COUNT:
		views.append({})
	var path := settings_path(world_root)
	if path.is_empty() or not FileAccess.file_exists(path):
		return views
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return views
	for index in SLOT_COUNT:
		var view := decode(str(config.get_value(SECTION, _key(slot, index), "")))
		if not view.is_empty():
			views[index] = view
	return views


## Persist one view. Returns false when the directory/file cannot be written;
## a failed write leaves the previous preset on disk untouched.
static func store(world_root: String, slot: int, index: int, view: Dictionary) -> bool:
	if index < 0 or index >= SLOT_COUNT:
		return false
	var encoded := encode(view)
	if encoded.is_empty():
		return false
	var path := settings_path(world_root)
	if path.is_empty():
		return false
	var dir := path.get_base_dir()
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(dir)
	var config := ConfigFile.new()
	if FileAccess.file_exists(path):
		config.load(path)
	config.set_value(SECTION, _key(slot, index), encoded)
	return config.save(path) == OK


## Remove one preset. An absent key is a success: callers use this in smokes
## and a future "clear view" action without needing a pre-check.
static func clear(world_root: String, slot: int, index: int) -> bool:
	if index < 0 or index >= SLOT_COUNT:
		return false
	var path := settings_path(world_root)
	if path.is_empty() or not FileAccess.file_exists(path):
		return true
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return false
	config.erase_section_key(SECTION, _key(slot, index))
	return config.save(path) == OK


## Stable decimal form consumed by `decode`.
static func encode(view: Dictionary) -> String:
	if view.is_empty():
		return ""
	var target: Vector3 = view.get("target", Vector3.ZERO)
	var yaw := float(view.get("yaw", 0.0))
	var pitch := float(view.get("pitch", 0.0))
	var distance := float(view.get("distance", 0.0))
	var values := [target.x, target.y, target.z, yaw, pitch, distance]
	for value in values:
		if not is_finite(float(value)):
			return ""
	var parts := PackedStringArray()
	for value in values:
		parts.append(String.num(float(value), 4))
	return ",".join(parts)


## Decode a stored string into a view, or `{}` when it is malformed or out of
## the modest sanity bounds. No camera state is touched here.
static func decode(text: String) -> Dictionary:
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		return {}
	var parts := trimmed.split(",")
	if parts.size() != 6:
		return {}
	var values: Array[float] = []
	for part in parts:
		var value := part.strip_edges()
		if not value.is_valid_float():
			return {}
		var number := float(value)
		if not is_finite(number):
			return {}
		values.append(number)
	if absf(values[0]) > MAX_ABS_COORD or absf(values[1]) > MAX_ABS_COORD \
		or absf(values[2]) > MAX_ABS_COORD:
		return {}
	if absf(values[3]) > 100000.0 or absf(values[4]) > 100000.0:
		return {}
	if values[5] < MIN_DISTANCE_M or values[5] > MAX_DISTANCE_M:
		return {}
	return {
		"target": Vector3(values[0], values[1], values[2]),
		"yaw": values[3],
		"pitch": values[4],
		"distance": values[5],
	}


# --- Copy / Export TSV ------------------------------------------------------
#
# The model owns the row schema so the pause overlay (the only in-world UI for
# these presets) stays presentation only. Every function is read-only: nothing
# here writes a preset, touches the camera, or changes the world settings file.
# `views` is the active slot's four-entry array from `load_all`; entries beyond
# `SLOT_COUNT` are ignored and missing entries export as empty rows with a
# localized Missing reason.

static func _t(i18n, key: String, fallback: String, values: Dictionary = {}) -> String:
	if i18n != null and i18n.has_method("t"):
		return str(i18n.t(key, values))
	return fallback


## Standard TSV quoting: a cell containing a tab, newline, carriage return,
## quote, or backslash is wrapped in quotes, with quotes and backslashes
## doubled. Plain cells stay byte-identical.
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


static func export_columns(i18n) -> Array:
	return [
		_t(i18n, "base.ui.camera.export.column.slot", "Slot"),
		_t(i18n, "base.ui.camera.export.column.view", "View"),
		_t(i18n, "base.ui.camera.export.column.name", "Name"),
		_t(i18n, "base.ui.camera.export.column.target_x", "Target X"),
		_t(i18n, "base.ui.camera.export.column.target_y", "Target Y"),
		_t(i18n, "base.ui.camera.export.column.target_z", "Target Z"),
		_t(i18n, "base.ui.camera.export.column.yaw", "Yaw"),
		_t(i18n, "base.ui.camera.export.column.pitch", "Pitch"),
		_t(i18n, "base.ui.camera.export.column.distance", "Distance"),
		_t(i18n, "base.ui.camera.export.column.state", "State"),
		_t(i18n, "base.ui.camera.export.column.reason", "Reason"),
	]


static func view_name(i18n, index: int) -> String:
	return _t(
		i18n,
		"base.ui.camera.export.view_name",
		"Camera view {view}",
		{"view": str(index + 1)}
	)


## One `{mark} [Missing: {reason}]` cell.
static func missing_cell(i18n, reason_key: String, reason_fallback: String) -> String:
	return _t(
		i18n,
		"base.ui.camera.export.missing_cell",
		"{mark} [Missing: {reason}]",
		{
			"mark": NOT_AVAILABLE,
			"reason": _t(i18n, reason_key, reason_fallback),
		}
	)


static func _missing_for(
	i18n, empty: bool, reason_key: String, reason_fallback: String
) -> String:
	if empty:
		return missing_cell(
			i18n,
			"base.ui.camera.export.reason_empty",
			"No saved view"
		)
	return missing_cell(i18n, reason_key, reason_fallback)


static func _number_text(value: float) -> String:
	return String.num(value, 4)


static func _finite_number(value) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func _finite_vector3(value) -> bool:
	return value is Vector3 \
		and is_finite((value as Vector3).x) \
		and is_finite((value as Vector3).y) \
		and is_finite((value as Vector3).z)


static func export_row(i18n, slot: int, index: int, view) -> Array:
	var data: Dictionary = view if view is Dictionary else {}
	var empty := data.is_empty()
	var row: Array = [str(slot), str(index + 1), view_name(i18n, index)]

	var target_raw = data.get("target", null)
	var target_ok: bool = _finite_vector3(target_raw)
	var target: Vector3 = target_raw if target_ok else Vector3.ZERO
	var target_parts := [target.x, target.y, target.z]
	for axis in 3:
		if target_ok:
			row.append(_number_text(float(target_parts[axis])))
		else:
			row.append(_missing_for(
				i18n,
				empty,
				"base.ui.camera.export.missing.position",
				"No saved position"
			))

	var yaw_raw = data.get("yaw", null)
	var yaw_ok: bool = _finite_number(yaw_raw)
	row.append(
		_number_text(float(yaw_raw)) if yaw_ok else _missing_for(
			i18n, empty, "base.ui.camera.export.missing.yaw", "No saved yaw"
		)
	)

	var pitch_raw = data.get("pitch", null)
	var pitch_ok: bool = _finite_number(pitch_raw)
	row.append(
		_number_text(float(pitch_raw)) if pitch_ok else _missing_for(
			i18n, empty, "base.ui.camera.export.missing.pitch", "No saved pitch"
		)
	)

	var distance_raw = data.get("distance", null)
	var distance_ok: bool = _finite_number(distance_raw) \
		and float(distance_raw) >= MIN_DISTANCE_M \
		and float(distance_raw) <= MAX_DISTANCE_M
	row.append(
		_number_text(float(distance_raw)) if distance_ok else _missing_for(
			i18n,
			empty,
			"base.ui.camera.export.missing.distance",
			"No saved distance"
		)
	)

	var all_ok := target_ok and yaw_ok and pitch_ok and distance_ok
	var state_key := "empty"
	if not empty:
		state_key = "saved" if all_ok else "invalid"
	row.append(_t(
		i18n,
		"base.ui.camera.export.state_" + state_key,
		{"empty": "Empty", "saved": "Saved", "invalid": "Invalid"}[state_key]
	))
	var reason := ""
	if state_key == "empty":
		reason = _t(
			i18n, "base.ui.camera.export.reason_empty", "No saved view"
		)
	elif state_key == "invalid":
		reason = _t(
			i18n, "base.ui.camera.export.reason_invalid", "Invalid saved view"
		)
	row.append(reason)
	return row


## Every modeled row for one slot: exactly `SLOT_COUNT` rows in view order,
## independent of which row (if any) is focused or selected.
static func export_rows(i18n, slot: int, views) -> Array:
	var list: Array = views if views is Array else []
	var rows: Array = []
	for index in SLOT_COUNT:
		var view = list[index] if index < list.size() else {}
		rows.append(export_row(i18n, slot, index, view))
	return rows


## A slot is exportable when at least one view is a non-empty dictionary. An
## all-empty slot refuses Copy/Export instead of writing four placeholder rows.
static func has_modeled_view(views) -> bool:
	if not (views is Array):
		return false
	for view in views:
		if view is Dictionary and not (view as Dictionary).is_empty():
			return true
	return false


static func export_summary(i18n, slot: int) -> String:
	return _t(
		i18n,
		"base.ui.camera.export.summary",
		"Camera views · slot {slot}",
		{"slot": str(slot)}
	)


## Fold control characters so a summary stays one comment line.
static func export_header_safe(value: String) -> String:
	return value.replace("\t", " ").replace("\r", " ").replace("\n", " ").strip_edges()


## Summary comment plus header and rows, LF endings, trailing newline.
static func build_export_text(
	i18n, slot: int, views, summary: String = ""
) -> String:
	var columns := export_columns(i18n)
	var rows := export_rows(i18n, slot, views)
	if columns.is_empty() or rows.is_empty():
		return ""
	var summary_line := export_header_safe(summary)
	if summary_line.is_empty():
		summary_line = export_header_safe(export_summary(i18n, slot))
	if summary_line.is_empty():
		summary_line = export_header_safe(
			_t(i18n, "base.ui.camera.export.title", "Camera views")
		)
	return "# " + summary_line + "\n" + format_tsv(columns, rows) + "\n"


static func export_text(i18n, slot: int, views) -> String:
	return build_export_text(i18n, slot, views)


## Override the export directory for tests; empty restores `user://exports`.
static func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore the shipped
## constants.
static func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


static func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


static func export_filename() -> String:
	return EXPORT_FILENAME


static func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(EXPORT_FILENAME)


static func last_copied_text() -> String:
	return _last_copied_text


static func last_exported_text() -> String:
	return _last_exported_text


static func last_export_path() -> String:
	return _last_export_path


static func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


static func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


static func reset_export_state() -> void:
	_export_dir = ""
	_export_max_rows = MAX_EXPORT_ROWS
	_export_max_bytes = MAX_EXPORT_BYTES
	_last_copied_text = ""
	_last_exported_text = ""
	_last_export_path = ""
	_last_copy_result = {}
	_last_export_result = {}


## Copy the active slot's views as TSV. The exact text is always recorded
## locally; the injectable `clipboard_seam(text) -> bool` is the headless test
## hook, and the real DisplayServer clipboard is used only when available. A
## headless or refused clipboard reports an honest unavailable status instead
## of pretending the write happened.
static func copy_export(
	i18n, slot: int, views, clipboard_seam := Callable()
) -> Dictionary:
	var rows := export_rows(i18n, slot, views)
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"text": "",
		"rows": rows.size(),
		"clipboard": false,
		"written": false,
	}
	if not has_modeled_view(views):
		result["reason"] = "no_views"
		_last_copy_result = result.duplicate(true)
		return result
	var text := build_export_text(i18n, slot, views)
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


## Export the active slot's views through a sibling `.tmp` plus rename so a
## partial file never appears under the final name. `path` overrides the
## configured target (a directory or trailing slash joins the filename).
## Refusal statuses are `empty` (no modeled view), `too_large` (`rows_cap` /
## `bytes_cap`), and `failed` (`mkdir_failed` / `open_failed` / `write_failed` /
## `rename_failed`).
static func export_tsv(
	i18n, slot: int, views, path: String = ""
) -> Dictionary:
	var rows := export_rows(i18n, slot, views)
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
	if not has_modeled_view(views):
		result["reason"] = "no_views"
		_last_export_result = result.duplicate(true)
		return result
	var content := build_export_text(i18n, slot, views)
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
static func copy_status_text(i18n, result: Dictionary) -> String:
	match str(result.get("status", "")):
		"copied":
			return _t(
				i18n,
				"base.ui.camera.export.copied",
				"Copied {rows} camera views.",
				{"rows": str(int(result.get("rows", 0)))}
			)
		"unavailable":
			return _t(
				i18n,
				"base.ui.camera.export.copy_unavailable",
				"Clipboard unavailable; {rows} camera views recorded.",
				{"rows": str(int(result.get("rows", 0)))}
			)
	return _t(
		i18n,
		"base.ui.camera.export.copy_empty",
		"No camera views to copy."
	)


## Localized, bounded status copy for an Export result.
static func export_status_text(i18n, result: Dictionary) -> String:
	match str(result.get("status", "")):
		"exported":
			return _t(
				i18n,
				"base.ui.camera.export.exported",
				"Exported {rows} camera views to {file}.",
				{
					"rows": str(int(result.get("rows", 0))),
					"file": str(result.get("path", "")).get_file(),
				}
			)
		"too_large":
			return _t(
				i18n,
				"base.ui.camera.export.export_too_large",
				"Camera views too large to export."
			)
		"failed":
			return _t(
				i18n,
				"base.ui.camera.export.export_failed",
				"Export failed: {reason}.",
				{"reason": str(result.get("reason", ""))}
			)
	return _t(
		i18n,
		"base.ui.camera.export.export_empty",
		"No camera views to export."
	)


## Bounded a11y name/description for the Copy and Export actions.
static func action_a11y(i18n) -> Dictionary:
	return {
		"copy": {
			"name": _bounded_a11y(_t(
				i18n,
				"base.ui.camera.export.a11y_copy",
				"Copy camera views"
			)),
			"description": _bounded_a11y(_t(
				i18n,
				"base.ui.camera.export.a11y_copy_desc",
				"Copies every camera view of this save slot as TSV text."
			)),
		},
		"export": {
			"name": _bounded_a11y(_t(
				i18n,
				"base.ui.camera.export.a11y_export",
				"Export camera views"
			)),
			"description": _bounded_a11y(_t(
				i18n,
				"base.ui.camera.export.a11y_export_desc",
				"Writes every camera view of this save slot to a TSV file."
			)),
		},
	}


static func _bounded_a11y(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= A11Y_MAX:
		return trimmed
	return trimmed.substr(0, A11Y_MAX - 1) + "…"
