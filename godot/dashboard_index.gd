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
const MAX_ROWS := 16

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const DISABLED_COLOR := Color(0.52, 0.57, 0.64)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

var _i18n
var _title: Label
var _hint: Label
var _live: Label
var _rows: Array[Button] = []
var _entries: Array[Dictionary] = []
var _entry_by_id: Dictionary = {}
var _pending_jump_id := ""
var _last_jump_id := ""
var _last_jump_ok := false
var _jump_count := 0
var _refusal_count := 0
var _last_announcement := ""
var _live_active := false
var _last_reveal_instant := true


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 1)

	_title = Label.new()
	_title.name = "DashboardIndexTitle"
	_title.add_theme_font_size_override("font_size", 13)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_hint = Label.new()
	_hint.name = "DashboardIndexHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 10)
	_hint.add_theme_color_override("font_color", DETAIL_COLOR)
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
		button.add_theme_font_size_override("font_size", 12)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", _row_style(Color(0.12, 0.15, 0.19, 0.55), Color(0.35, 0.42, 0.5, 0.9)))
		button.add_theme_stylebox_override("pressed", _row_style(Color(0.08, 0.1, 0.14, 0.8), FOCUS_BORDER))
		button.add_theme_stylebox_override("focus", _make_focus_ring())
		button.visible = false
		button.pressed.connect(_on_row_pressed.bind(index))
		add_child(button)
		_rows.append(button)

	_live = Label.new()
	_live.name = "DashboardIndexLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = 1
	add_child(_live)

	_refresh_titles()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	_render_entries()


func refresh(entries: Array) -> Dictionary:
	var had_focus := has_row_focus()
	var previous_id := focused_id()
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
		var entry := {
			"id": id,
			"label": label,
			"enabled": enabled,
			"reason": reason,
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
	match action:
		"ui_up":
			move_focus(-1)
			return true
		"ui_down":
			move_focus(1)
			return true
		"ui_accept":
			return activate_focused()
		"ui_left", "ui_right":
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
			button.accessibility_name = ""
			button.accessibility_description = ""
			button.set_meta("section_id", "")
			button.set_meta("index_enabled", false)
			button.set_meta("index_reason", "")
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
			button.add_theme_color_override("font_color", TEXT_COLOR)
			button.add_theme_color_override("font_focus_color", TEXT_COLOR)
			button.add_theme_color_override("font_hover_color", TEXT_COLOR)
			button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
			button.add_theme_color_override("font_disabled_color", TEXT_COLOR)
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
			button.add_theme_color_override("font_color", DISABLED_COLOR)
			button.add_theme_color_override("font_focus_color", DISABLED_COLOR)
			button.add_theme_color_override("font_hover_color", DISABLED_COLOR)
			button.add_theme_color_override("font_pressed_color", DISABLED_COLOR)
			button.add_theme_color_override("font_disabled_color", DISABLED_COLOR)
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
	_wire_focus_ring()


func _wire_focus_ring() -> void:
	if _entries.is_empty() or not is_inside_tree():
		return
	for index in _entries.size():
		var previous_index := posmod(index - 1, _entries.size())
		var next_index := posmod(index + 1, _entries.size())
		_rows[index].focus_neighbor_top = _rows[previous_index].get_path()
		_rows[index].focus_neighbor_bottom = _rows[next_index].get_path()


func _announce(text: String) -> void:
	var clipped := _clip(text, A11Y_NAME_LIMIT)
	_last_announcement = clipped
	_live_active = true
	_live.text = clipped
	_live.accessibility_name = clipped
	_live.accessibility_description = _clip(clipped, A11Y_DESCRIPTION_LIMIT)
	_live.accessibility_live = 1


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


func _row_style(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	return style


func _make_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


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
