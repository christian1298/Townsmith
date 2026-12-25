extends VBoxContainer

## Compact, focusable "Sections" quick-jump index for the F1 city dashboard.
##
## Lists the currently visible dashboard sections in their real top-to-bottom
## order. A row is either enabled and jumps focus to that section's first
## focusable control (the world resolves the target) or visibly disabled with a
## localized reason; activating a disabled row announces the reason and never
## moves focus. Up/Down wrap inside the index, Accept jumps, and the panel
## itself never writes a store or a save.

signal jump_requested(section_id: String)

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_POLITE := 1
const MAX_ROWS := 16
const DASH := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "dashboard_index.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576

const Design = preload("res://ui_theme.gd")

var _i18n
var _title: Label
var _hint: Label
var _live: Label
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
var _rows: Array[Button] = []
var _entries: Array[Dictionary] = []
var _entry_by_id: Dictionary = {}
var _pending_jump_id := ""
var _last_jump_id := ""
var _last_jump_ok := false
var _jump_count := 0
var _refusal_count := 0
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _live_active := false
var _last_reveal_instant := true
var _available := true
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 1)

	_title = Label.new()
	_title.name = "DashboardIndexTitle"
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_title, &"font_color", "text")
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_hint = Label.new()
	_hint.name = "DashboardIndexHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_hint, &"font_color", "text_muted")
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	add_child(_hint)

	for index in MAX_ROWS:
		var button := Button.new()
		button.name = "Section%d" % (index + 1)
		button.focus_mode = Control.FOCUS_ALL
		button.flat = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_filter = Control.MOUSE_FILTER_STOP
		button.custom_minimum_size = Vector2(0.0, 20.0)
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		for item in [&"font_color", &"font_focus_color", &"font_hover_color", &"font_pressed_color"]:
			Design.set_color_role(button, item, "text")
		Design.set_style_role(button, &"normal", _row_style_factory.bind(Design.ROW_NORMAL))
		Design.set_style_role(button, &"hover", _row_style_factory.bind(Design.ROW_HOVER))
		Design.set_style_role(button, &"pressed", _row_style_factory.bind(Design.ROW_SELECTED))
		Design.set_style_role(button, &"focus", _row_style_factory.bind(Design.ROW_FOCUS))
		button.visible = false
		button.pressed.connect(_on_row_pressed.bind(index))
		button.resized.connect(_update_row_tooltip.bind(index))
		add_child(button)
		_rows.append(button)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "DashboardIndexActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "DashboardIndexCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "DashboardIndexExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "DashboardIndexStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_status, &"font_color", "success")
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "DashboardIndexLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	# Row/section labels and status lines stay explicitly LTR while the index
	# mirrors as a unit (docs/16 §11c).
	_status.text_direction = Control.TEXT_DIRECTION_LTR
	_live.text_direction = Control.TEXT_DIRECTION_LTR
	for button in _rows:
		button.text_direction = Control.TEXT_DIRECTION_LTR

	_refresh_titles()
	_update_action_availability()


func _ready() -> void:
	_wire_focus_ring()
	_update_action_availability()
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)


## Re-resolve every recorded role from the active theme mode (docs/13 §7.1).
## The index sits under the HUD CanvasLayer, outside the root theme's Control
## chain, so it replays its roles instead of keeping colours captured at build
## time. Visual only and safe to call again at any time.
func apply_theme() -> void:
	Design.replay_roles(self)


## Row-state style factory for role replay.
func _row_style_factory(state: String) -> StyleBox:
	return Design.row_style(state)


## Re-apply one button kind's styleboxes and font colours after a theme switch.
func _apply_button_kind(button: Button, kind: String) -> void:
	if button == null:
		return
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _action_bar != null:
		_update_action_availability()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	_render_entries()


func refresh(entries: Array, available: bool = true) -> Dictionary:
	var had_focus := has_row_focus()
	var previous_id := focused_id()
	var had_action_focus := has_action_focus()
	var previous_action := focused_action() if had_action_focus else ""
	_available = available
	_entries = []
	_entry_by_id = {}
	for raw in entries:
		if not (raw is Dictionary):
			continue
		var source: Dictionary = raw
		var id := str(source.get("id", "")).strip_edges()
		if id.is_empty() or _entry_by_id.has(id):
			continue
		var label := str(source.get("label", id))
		var enabled := bool(source.get("enabled", false))
		var reason := str(source.get("reason", "")).strip_edges()
		if not enabled and reason.is_empty():
			reason = _t("base.ui.dashboard.index.unavailable", "Section unavailable.")
		var target := str(source.get("target", "")).strip_edges()
		var entry := {
			"id": id,
			"label": label,
			"enabled": enabled,
			"reason": reason,
			"target": target,
		}
		_entry_by_id[id] = entry
		_entries.append(entry)
	_render_entries()
	if had_focus:
		if not previous_id.is_empty() and _entry_by_id.has(previous_id) \
				and focus_section(previous_id):
			pass
		elif not focus_first():
			release_focus()
	elif had_action_focus and _actions_available():
		if previous_action == "export":
			focus_export()
		else:
			focus_copy()
	return state()


func title_text() -> String:
	return _title.text if _title != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func live_region() -> Label:
	return _live


func live_text() -> String:
	return _live.text if _live != null else ""


func live_level() -> int:
	return _live.accessibility_live if _live != null else 0


func uses_motion() -> bool:
	return false


func last_reveal_instant() -> bool:
	return _last_reveal_instant


func reveal() -> void:
	modulate.a = 1.0
	_last_reveal_instant = true


func state() -> Dictionary:
	return {
		"count": _entries.size(),
		"ids": section_ids(),
		"last_jump_id": _last_jump_id,
		"last_jump_ok": _last_jump_ok,
		"jump_count": _jump_count,
		"refusal_count": _refusal_count,
		"last_announcement": _last_announcement,
	}


func entries() -> Array:
	var copy: Array = []
	for entry in _entries:
		copy.append((entry as Dictionary).duplicate(true))
	return copy


func section_ids() -> Array[String]:
	var ids: Array[String] = []
	for entry in _entries:
		ids.append(str((entry as Dictionary).get("id", "")))
	return ids


func entry(section_id: String) -> Dictionary:
	if _entry_by_id.has(section_id):
		return (_entry_by_id[section_id] as Dictionary).duplicate(true)
	return {}


func target_for(section_id: String) -> String:
	if not _entry_by_id.has(section_id):
		return ""
	return str((_entry_by_id[section_id] as Dictionary).get("target", ""))


func entry_index(section_id: String) -> int:
	for index in _entries.size():
		if str((_entries[index] as Dictionary).get("id", "")) == section_id:
			return index
	return -1


func is_enabled(section_id: String) -> bool:
	if not _entry_by_id.has(section_id):
		return false
	return bool((_entry_by_id[section_id] as Dictionary).get("enabled", false))


func reason_for(section_id: String) -> String:
	if not _entry_by_id.has(section_id):
		return ""
	return str((_entry_by_id[section_id] as Dictionary).get("reason", ""))


func row_text(section_id: String) -> String:
	var index := entry_index(section_id)
	if index < 0:
		return ""
	return _rows[index].text


func row_a11y_name(section_id: String) -> String:
	var index := entry_index(section_id)
	if index < 0:
		return ""
	return str(_rows[index].accessibility_name)


func row_a11y_description(section_id: String) -> String:
	var index := entry_index(section_id)
	if index < 0:
		return ""
	return str(_rows[index].accessibility_description)


## Full row text as a tooltip when the pinned-width row clips it; empty when
## the whole label already fits (no redundant hover text).
func row_tooltip(section_id: String) -> String:
	var index := entry_index(section_id)
	if index < 0:
		return ""
	return _rows[index].tooltip_text


func row_truncated(section_id: String) -> bool:
	var index := entry_index(section_id)
	if index < 0:
		return false
	return bool(_rows[index].get_meta("index_truncated", false))


func rows() -> Array[Button]:
	var out: Array[Button] = []
	for index in _entries.size():
		out.append(_rows[index])
	return out


func visible_count() -> int:
	return _entries.size()


func focus_first() -> bool:
	if _entries.is_empty():
		return false
	_rows[0].grab_focus()
	return _rows[0].has_focus()


func focus_last() -> bool:
	if _entries.is_empty():
		return false
	var index := _entries.size() - 1
	_rows[index].grab_focus()
	return _rows[index].has_focus()


func focus_section(section_id: String) -> bool:
	var index := entry_index(section_id)
	if index < 0:
		return false
	_rows[index].grab_focus()
	return _rows[index].has_focus()


func has_row_focus() -> bool:
	for index in _entries.size():
		if _rows[index].has_focus():
			return true
	return false


func focused_index() -> int:
	for index in _entries.size():
		if _rows[index].has_focus():
			return index
	return -1


func focused_id() -> String:
	var index := focused_index()
	if index < 0:
		return ""
	return str((_entries[index] as Dictionary).get("id", ""))


func move_focus(step: int) -> int:
	if _entries.is_empty():
		return -1
	var index := focused_index()
	if index < 0:
		index = 0 if step >= 0 else _entries.size() - 1
	else:
		index = posmod(index + step, _entries.size())
	_rows[index].grab_focus()
	return focused_index()


## Handle the pad/keyboard actions the index owns. Up/Down wrap inside the
## index, Accept jumps (or announces the disabled reason), and Cancel is left
## to the host so it closes the dashboard like every other section.
func handle_pad(action: String) -> bool:
	if is_layout_rtl():
		if action == "ui_left":
			action = "ui_right"
		elif action == "ui_right":
			action = "ui_left"
	if has_action_focus():
		match action:
			"ui_left":
				_switch_action(-1)
				return true
			"ui_right":
				_switch_action(1)
				return true
			"ui_accept":
				_activate_action()
				return true
			"ui_up":
				return focus_last()
			"ui_down":
				return focus_first()
		return false
	match action:
		"ui_up":
			move_focus(-1)
			return true
		"ui_down":
			move_focus(1)
			return true
		"ui_accept":
			return activate_focused()
		"ui_left":
			if has_row_focus() and focused_index() == 0 and _actions_available():
				return focus_export()
			return has_row_focus()
		"ui_right":
			if has_row_focus() and focused_index() == _entries.size() - 1 \
					and _actions_available():
				return focus_copy()
			return has_row_focus()
	return false


func activate_focused() -> bool:
	var index := focused_index()
	if index < 0:
		return false
	return _activate_row(index)


func press_section(section_id: String) -> bool:
	var index := entry_index(section_id)
	if index < 0:
		return false
	return _activate_row(index)


func report_jump_success(section_id: String) -> void:
	_pending_jump_id = ""
	_last_jump_id = section_id
	_last_jump_ok = true
	_jump_count += 1
	var entry := _entry_by_id.get(section_id, {}) as Dictionary
	var label := str(entry.get("label", section_id))
	_announce(_t("base.ui.dashboard.index.jumped", "{label} focused.", {
		"label": label,
	}))


func report_jump_failure(section_id: String, reason: String) -> void:
	_pending_jump_id = ""
	_last_jump_id = section_id
	_last_jump_ok = false
	_refusal_count += 1
	var entry := _entry_by_id.get(section_id, {}) as Dictionary
	var label := str(entry.get("label", section_id))
	var detail := reason.strip_edges()
	if detail.is_empty():
		detail = _t("base.ui.dashboard.index.unavailable", "Section unavailable.")
	if detail.length() > 64:
		detail = detail.substr(0, 64)
	_announce(_t("base.ui.dashboard.index.refused", "{label}: {reason}", {
		"label": label,
		"reason": detail,
	}))


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _action_bar != null and _action_bar.visible \
		and is_visible_in_tree() \
		and _copy_button != null and _copy_button.visible \
		and not _copy_button.disabled \
		and _export_button != null and _export_button.visible \
		and not _export_button.disabled


func status_text() -> String:
	return _status_text


func status_visible() -> bool:
	return _status != null and _status.visible


func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


func announce_count() -> int:
	return _announce_count


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func has_action_focus() -> bool:
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func focused_action() -> String:
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func has_control_focus() -> bool:
	return has_row_focus() or has_action_focus()


func focus_copy() -> bool:
	if _copy_button == null or not _copy_button.is_visible_in_tree() \
			or _copy_button.disabled:
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not _export_button.is_visible_in_tree() \
			or _export_button.disabled:
		return false
	_export_button.grab_focus()
	return _export_button.has_focus()


func focus_actions_first() -> bool:
	return focus_copy()


func action_focus_neighbors_ok() -> bool:
	if _copy_button == null or _export_button == null:
		return false
	for button in [_copy_button, _export_button]:
		if not button.has_theme_stylebox_override("focus"):
			return false
		if button.focus_mode != Control.FOCUS_ALL:
			return false
		if button.focus_neighbor_left.is_empty() \
				or button.focus_neighbor_right.is_empty() \
				or button.focus_neighbor_top.is_empty() \
				or button.focus_neighbor_bottom.is_empty():
			return false
	return true


func _actions_available() -> bool:
	return _has_entries() and is_visible_in_tree()


func _release_action_focus() -> void:
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()


func _switch_action(step: int) -> void:
	var actions: Array = [_copy_button, _export_button]
	var index := 0
	for i in actions.size():
		if (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	(actions[next] as Button).grab_focus()


func _activate_action() -> void:
	if _copy_button != null and _copy_button.has_focus():
		copy_index()
	elif _export_button != null and _export_button.has_focus():
		export_index()


func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_index()
		return true
	if has_action_focus():
		if not shift and code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
			_activate_action()
			return true
		if not shift and not ctrl and code == KEY_LEFT:
			_switch_action(-1)
			return true
		if not shift and not ctrl and code == KEY_RIGHT:
			_switch_action(1)
			return true
	return false


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _has_entries() -> bool:
	return _available and not _entries.is_empty()


func _missing_status() -> String:
	if not _available:
		return "unavailable"
	if _entries.is_empty():
		return "empty"
	if not is_visible_in_tree():
		return "closed"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.dashboard.index.copy_empty" if is_copy
			else "base.ui.dashboard.index.export_empty",
			"No visible sections to copy." if is_copy
			else "No visible sections to export."
		)
	if status == "closed":
		return _t(
			"base.ui.dashboard.index.copy_closed" if is_copy
			else "base.ui.dashboard.index.export_closed",
			"Dashboard sections index closed; nothing to copy." if is_copy
			else "Dashboard sections index closed; nothing to export."
		)
	return _t(
		"base.ui.dashboard.index.copy_unavailable" if is_copy
		else "base.ui.dashboard.index.export_unavailable",
		"Dashboard sections index unavailable; nothing to copy." if is_copy
		else "Dashboard sections index unavailable; nothing to export."
	)


func export_columns() -> Array:
	return [
		_t("base.ui.dashboard.index.export.column.index", "Index"),
		_t("base.ui.dashboard.index.export.column.order", "Order"),
		_t("base.ui.dashboard.index.export.column.id", "ID"),
		_t("base.ui.dashboard.index.export.column.label", "Label"),
		_t("base.ui.dashboard.index.export.column.state", "State"),
		_t("base.ui.dashboard.index.export.column.enabled", "Enabled"),
		_t(
			"base.ui.dashboard.index.export.column.disabled_reason",
			"Disabled reason"),
		_t(
			"base.ui.dashboard.index.export.column.target",
			"Focusable target"),
		_t("base.ui.dashboard.index.export.column.missing", "Missing"),
	]


func _missing_export(key: String, fallback: String) -> String:
	return _t("base.ui.dashboard.index.export.missing." + key, fallback)


## Every currently visible modeled section row in exact top-to-bottom index
## order (index -> id -> label -> state -> enabled -> disabled reason ->
## focusable target), independent of row/action focus. Absent fields stay `—`
## with a localized reason joined into Missing.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_entries():
		return rows
	for position in _entries.size():
		var entry: Dictionary = _entries[position]
		var id_text := str(entry.get("id", "")).strip_edges()
		var label_text := str(entry.get("label", "")).strip_edges()
		var enabled := bool(entry.get("enabled", false))
		var reason := str(entry.get("reason", "")).strip_edges()
		var target := str(entry.get("target", "")).strip_edges()
		var missing := PackedStringArray()
		if id_text.is_empty():
			id_text = DASH
			missing.append(_missing_export("id", "Section ID unavailable."))
		if label_text.is_empty():
			label_text = DASH
			missing.append(_missing_export("label", "Section label unavailable."))
		var state_text := _t(
			"base.ui.dashboard.index.export.state.enabled", "Ready"
		) if enabled else _t(
			"base.ui.dashboard.index.export.state.disabled", "Unavailable"
		)
		var enabled_text := _t(
			"base.ui.dashboard.index.export.value.yes", "Yes"
		) if enabled else _t(
			"base.ui.dashboard.index.export.value.no", "No"
		)
		var reason_text := DASH
		if enabled:
			missing.append(_missing_export(
				"disabled_reason", "Section is enabled."))
		elif reason.is_empty():
			missing.append(_missing_export(
				"disabled_reason_empty", "Disabled reason unavailable."))
		else:
			reason_text = reason
		var target_text := DASH
		if enabled:
			if target.is_empty():
				missing.append(_missing_export(
					"target", "Focusable target unavailable."))
			else:
				target_text = target
		else:
			missing.append(_missing_export(
				"disabled_target", "Section is disabled."))
		var missing_text := " ".join(missing) if not missing.is_empty() else DASH
		rows.append([
			_fmt_int(position + 1),
			_fmt_int(position),
			id_text,
			label_text,
			state_text,
			enabled_text,
			reason_text,
			target_text,
			missing_text,
		])
	return rows


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes using
## standard double-quote escaping so column shape survives round trips.
func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func export_text() -> String:
	if not _has_entries():
		return ""
	var title_text_value := _title.text if _title != null else ""
	if title_text_value.is_empty():
		title_text_value = _t("base.ui.dashboard.index.title", "Sections")
	var summary_line := _t(
		"base.ui.dashboard.index.export.summary",
		"{title} — {count} sections",
		{"title": title_text_value, "count": _fmt_int(_entries.size())}
	)
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	return "# " + summary_line.replace("\n", " ") + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _has_entries():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


## Record every visible modeled section row as TSV in the clipboard (headless
## reports the unavailable clipboard instead of pretending it wrote).
## Unavailable, closed, and empty states refuse with explicit status and no text.
func copy_index() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"reason": "",
	}
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = missing_status
		_last_copy_result = result.duplicate(true)
		var missing_msg := _missing_message(missing_status, "copy")
		_set_status(missing_msg)
		_announce(missing_msg, "copy")
		return result
	var text := export_text()
	var rows := export_rows().size()
	result["ok"] = true
	result["rows"] = rows
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	_last_copy_result = result.duplicate(true)
	var msg: String
	if result["status"] == "copied":
		msg = _t(
			"base.ui.dashboard.index.copied",
			"Copied {rows} section rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.dashboard.index.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} section rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export every visible modeled section row as deterministic TSV. Writes
## through a `.tmp` sibling plus rename so a partial file never appears under
## the final name. Unavailable/closed/empty/oversized indexes refuse before
## any filesystem write. `path` overrides `user://exports/dashboard_index.tsv`.
func export_index(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = missing_status
		_last_export_result = result.duplicate(true)
		var missing_msg := _missing_message(missing_status, "export")
		_set_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result.duplicate(true)
		var large_msg := _t(
			"base.ui.dashboard.index.export_too_large",
			"Dashboard sections index too large to export."
		)
		_set_status(large_msg)
		_announce(large_msg, "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(export_filename())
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
		result["error"] = fail_reason
		_last_export_result = result.duplicate(true)
		var failed_msg := _t(
			"base.ui.dashboard.index.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_set_status(failed_msg)
		_announce(failed_msg, "export")
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_export_path = abs_path
	_last_exported_text = content
	_last_export_result = result.duplicate(true)
	var msg := _t(
		"base.ui.dashboard.index.exported",
		"Exported {rows} section rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	copy_index()


func _on_export_pressed() -> void:
	export_index()


func focus_style_present() -> bool:
	for index in _entries.size():
		if _rows[index].has_theme_stylebox_override("focus"):
			return true
	return false


func focus_neighbors_ok() -> bool:
	if _entries.is_empty():
		return false
	for index in _entries.size():
		if _rows[index].focus_neighbor_top.is_empty() \
				or _rows[index].focus_neighbor_bottom.is_empty():
			return false
	return true


func accessibility_snapshot() -> Dictionary:
	var row_snapshots := {}
	for entry in _entries:
		var id := str((entry as Dictionary).get("id", ""))
		row_snapshots[id] = {
			"name": row_a11y_name(id),
			"description": row_a11y_description(id),
			"enabled": is_enabled(id),
		}
	return {
		"title": {
			"name": str(_title.accessibility_name),
			"description": str(_title.accessibility_description),
		},
		"hint": {
			"name": str(_hint.accessibility_name),
			"description": str(_hint.accessibility_description),
		},
		"live": {
			"name": str(_live.accessibility_name),
			"description": str(_live.accessibility_description),
			"level": _live.accessibility_live,
			"text": _live.text,
		},
		"copy": str(_copy_button.accessibility_name) if _copy_button != null else "",
		"copy_desc": (
			str(_copy_button.accessibility_description)
			if _copy_button != null else ""),
		"export": (
			str(_export_button.accessibility_name)
			if _export_button != null else ""),
		"export_desc": (
			str(_export_button.accessibility_description)
			if _export_button != null else ""),
		"status": str(_status.accessibility_name) if _status != null else "",
		"status_desc": (
			str(_status.accessibility_description) if _status != null else ""),
		"rows": row_snapshots,
	}


func _activate_row(index: int) -> bool:
	if index < 0 or index >= _entries.size():
		return false
	var entry: Dictionary = _entries[index]
	var section_id := str(entry.get("id", ""))
	_rows[index].grab_focus()
	if not bool(entry.get("enabled", false)):
		report_jump_failure(section_id, str(entry.get("reason", "")))
		return true
	_pending_jump_id = section_id
	jump_requested.emit(section_id)
	if _pending_jump_id == section_id:
		# No listener resolved the jump; fail closed without moving focus.
		report_jump_failure(
			section_id,
			_t("base.ui.dashboard.index.unavailable", "Section unavailable.")
		)
	return true


func _on_row_pressed(index: int) -> void:
	_activate_row(index)


func _render_entries() -> void:
	_refresh_titles()
	for index in MAX_ROWS:
		var button: Button = _rows[index]
		if index >= _entries.size():
			if button.has_focus():
				button.release_focus()
			button.visible = false
			button.focus_mode = Control.FOCUS_NONE
			button.text = ""
			button.tooltip_text = ""
			button.accessibility_name = ""
			button.accessibility_description = ""
			button.set_meta("section_id", "")
			button.set_meta("index_enabled", false)
			button.set_meta("index_reason", "")
			button.set_meta("index_base_description", "")
			button.set_meta("index_truncated", false)
			continue
		var entry: Dictionary = _entries[index]
		var section_id := str(entry.get("id", ""))
		var label := str(entry.get("label", section_id))
		var enabled := bool(entry.get("enabled", false))
		var reason := str(entry.get("reason", ""))
		button.visible = true
		button.focus_mode = Control.FOCUS_ALL
		button.set_meta("section_id", section_id)
		button.set_meta("index_enabled", enabled)
		button.set_meta("index_reason", reason)
		if enabled:
			button.text = label
			for item in [
				&"font_color", &"font_focus_color", &"font_hover_color",
				&"font_pressed_color", &"font_disabled_color",
			]:
				Design.set_color_role(button, item, "text")
			button.accessibility_name = _clip(
				_t("base.ui.dashboard.index.row_a11y", "{label} · {state}", {
					"label": label,
					"state": _t("base.ui.dashboard.index.state.ready", "jump to section"),
				}),
				A11Y_NAME_LIMIT
			)
			button.accessibility_description = _clip(
				_t("base.ui.dashboard.index.a11y.ready",
					"Jump focus to the {label} section.", {"label": label}),
				A11Y_DESCRIPTION_LIMIT
			)
		else:
			button.text = _t(
				"base.ui.dashboard.index.disabled",
				"{label} · unavailable · {reason}",
				{"label": label, "reason": reason}
			)
			for item in [
				&"font_color", &"font_focus_color", &"font_hover_color",
				&"font_pressed_color", &"font_disabled_color",
			]:
				Design.set_color_role(button, item, "text_faint")
			button.accessibility_name = _clip(
				_t("base.ui.dashboard.index.a11y.disabled",
					"{label} is unavailable: {reason}",
					{"label": label, "reason": reason}),
				A11Y_NAME_LIMIT
			)
			button.accessibility_description = _clip(
				_t("base.ui.dashboard.index.a11y.disabled",
					"{label} is unavailable: {reason}",
					{"label": label, "reason": reason}),
				A11Y_DESCRIPTION_LIMIT
			)
		button.set_meta(
			"index_base_description", str(button.accessibility_description))
		_update_row_tooltip(index)
	_update_action_availability()
	_wire_focus_ring()


## The dashboard column is a pinned ~470 px, so long rows clip. When the row's
## full text does not fit the button's content width, expose that exact text as
## the hover tooltip and as the bounded screen-reader description; clear both
## again when the row fits so short labels never carry redundant tooltip text.
func _update_row_tooltip(index: int) -> void:
	if index < 0 or index >= _rows.size():
		return
	var button: Button = _rows[index]
	if index >= _entries.size() or not button.visible:
		button.tooltip_text = ""
		button.set_meta("index_truncated", false)
		return
	var truncated := _row_text_truncated(button)
	button.set_meta("index_truncated", truncated)
	if truncated:
		button.tooltip_text = button.text
		button.accessibility_description = _clip(
			button.text, A11Y_DESCRIPTION_LIMIT)
	else:
		button.tooltip_text = ""
		button.accessibility_description = str(
			button.get_meta("index_base_description", ""))


## Measure the widest rendered line against the row's content box. Buttons are
## single-line, so a newline-bearing label counts by its widest line.
func _row_text_truncated(button: Button) -> bool:
	if button == null or button.text.is_empty() or button.size.x <= 0.0:
		return false
	var margin := 0.0
	var style := button.get_theme_stylebox("normal")
	if style != null:
		margin = style.get_margin(SIDE_LEFT) + style.get_margin(SIDE_RIGHT)
	var available := button.size.x - margin
	if available <= 0.0:
		return false
	var font := button.get_theme_font("font")
	if font == null:
		return false
	var font_size := button.get_theme_font_size("font_size")
	var widest := 0.0
	for line in button.text.split("\n"):
		widest = maxf(
			widest,
			font.get_string_size(
				line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		)
	return widest > available + 0.5


func _wire_focus_ring() -> void:
	if _entries.is_empty() or not is_inside_tree():
		return
	for index in _entries.size():
		var previous_index := posmod(index - 1, _entries.size())
		var next_index := posmod(index + 1, _entries.size())
		_rows[index].focus_neighbor_top = _rows[previous_index].get_path()
		_rows[index].focus_neighbor_bottom = _rows[next_index].get_path()
		if _copy_button != null and _export_button != null:
			if is_layout_rtl():
				_rows[index].focus_neighbor_left = _export_button.get_path()
				_rows[index].focus_neighbor_right = _copy_button.get_path()
			else:
				_rows[index].focus_neighbor_left = _copy_button.get_path()
				_rows[index].focus_neighbor_right = _export_button.get_path()
		elif _copy_button != null:
			_rows[index].focus_neighbor_left = _copy_button.get_path()
		elif _export_button != null:
			_rows[index].focus_neighbor_right = _export_button.get_path()
	if _copy_button != null and _export_button != null:
		var first_path := _rows[0].get_path()
		var last_path := _rows[_entries.size() - 1].get_path()
		for button in [_copy_button, _export_button]:
			(button as Button).focus_neighbor_top = last_path
			(button as Button).focus_neighbor_bottom = first_path
		_copy_button.focus_neighbor_left = _export_button.get_path()
		_copy_button.focus_neighbor_right = _export_button.get_path()
		_export_button.focus_neighbor_left = _copy_button.get_path()
		_export_button.focus_neighbor_right = _copy_button.get_path()


func _announce(text: String, kind: String = "") -> void:
	var clipped := _clip(text, A11Y_NAME_LIMIT)
	_last_announcement = clipped
	_last_announcement_kind = kind
	_announce_count += 1
	_live_active = true
	_live.text = clipped
	_live.accessibility_name = clipped
	_live.accessibility_description = _clip(clipped, A11Y_DESCRIPTION_LIMIT)
	_live.accessibility_live = A11Y_LIVE_POLITE


func _refresh_titles() -> void:
	if _title == null:
		return
	_title.text = _t("base.ui.dashboard.index.title", "Sections")
	_title.accessibility_name = _clip(
		_t("base.ui.dashboard.index.a11y.title", "Dashboard sections index"),
		A11Y_NAME_LIMIT
	)
	_title.accessibility_description = _clip(
		_t("base.ui.dashboard.index.a11y.description",
			"Jump to a visible section. Home focuses; Up/Down wrap; Enter jumps."),
		A11Y_DESCRIPTION_LIMIT
	)
	_hint.text = _t(
		"base.ui.dashboard.index.hint",
		"Home opens · Up/Down move · Enter/A/Space jumps · Esc/B closes"
	)
	_hint.accessibility_name = _clip(_hint.text, A11Y_NAME_LIMIT)
	_hint.accessibility_description = _clip(_hint.text, A11Y_DESCRIPTION_LIMIT)
	if _copy_button != null:
		_copy_button.text = _t("base.ui.dashboard.index.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(
			_t(
				"base.ui.dashboard.index.copy_desc",
				"Copy the visible dashboard sections as TSV."),
			A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t(
			"base.ui.dashboard.index.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(
			_t(
				"base.ui.dashboard.index.export_desc",
				"Save the visible dashboard sections as a TSV file."),
			A11Y_DESCRIPTION_LIMIT)
	if _status != null and not _status_text.is_empty():
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)
	accessibility_name = _title.accessibility_name
	accessibility_description = _title.accessibility_description
	if _live != null and not _live_active:
		_live.accessibility_name = _clip(
			_t("base.ui.dashboard.index.a11y.live", "Sections announcements"),
			A11Y_NAME_LIMIT
		)
		_live.accessibility_description = _clip(
			_t("base.ui.dashboard.index.a11y.live", "Sections announcements"),
			A11Y_DESCRIPTION_LIMIT
		)


func _update_action_availability() -> void:
	if _action_bar == null:
		return
	var populated := _has_entries()
	_action_bar.visible = populated
	var open := is_visible_in_tree()
	if _copy_button != null:
		_copy_button.disabled = not populated or not open
	if _export_button != null:
		_export_button.disabled = not populated or not open
	if (not populated or not open) and has_action_focus():
		_release_action_focus()


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_STATUS_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(
		button, "button_kind", _apply_button_kind.bind(button, Design.BUTTON_SECONDARY)
	)
	_apply_button_kind(button, Design.BUTTON_SECONDARY)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
	return button


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n != null:
		return str(_i18n.t(key, params))
	var result := fallback
	for param in params.keys():
		result = result.replace("{%s}" % str(param), str(params[param]))
	return result


func _clip(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped
