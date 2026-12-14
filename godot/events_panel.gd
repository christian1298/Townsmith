extends Control

## Read-only city events calendar with schedule and cancel actions.
##
## The panel renders one `events_state` payload plus the session's completed
## rows (the bridge keeps only a completed count). It never calls the bridge
## itself: the host world owns scheduling, cancelling, ticks, and saves, and
## connects to `schedule_requested` / `cancel_requested`. Presentation only:
## the panel owns focus, the gold focus ring, accessibility names, and a
## zero-alpha polite live region.
##
## Keyboard: Tab / arrows move the action ring, Enter/Space activates, Esc or
## B closes. Pad: D-pad moves, A activates, B closes. While closed the root
## stays in the tree (so the live region is always available) and its modal
## child is hidden with pointer input ignored; photo mode hides the whole
## panel through the world's HUD item list.

signal schedule_requested(kind: String)
signal cancel_requested(id: int)
signal closed

const WorldI18n = preload("res://world_i18n.gd")

const EVENT_KINDS: Array[String] = ["festival", "market", "fair"]
const STATUS_ORDER: Array[String] = ["upcoming", "active", "completed"]
const A11Y_LIVE_POLITE := 1
const A11Y_DESC_MAX := 160
## Mirrors `core_city::events::EventKind`, used only when no calendar exists
## yet so the empty panel can still show the real quote before the first
## schedule creates the store.
const KIND_FALLBACK := {
	"festival": {"cost": 2500.0, "duration_days": 3, "cooldown_days": 20},
	"market": {"cost": 800.0, "duration_days": 2, "cooldown_days": 10},
	"fair": {"cost": 1500.0, "duration_days": 4, "cooldown_days": 15},
}
const KIND_FALLBACK_NAMES := {
	"festival": "Festival",
	"market": "Market",
	"fair": "Fair",
}
const STATUS_FALLBACK_NAMES := {
	"upcoming": "Upcoming",
	"active": "Active",
	"completed": "Completed",
}

var _i18n = null
var _open := false
var _state: Dictionary = {}
var _rows: Array = []
var _signature := ""
var _action_ids: Array = []
var _action_controls: Dictionary = {}
var _schedule_buttons: Dictionary = {}
var _cancel_buttons: Dictionary = {}
var _status_text := ""
var _status_is_error := false
var _focus_index := 0
var _suppress_focus_announce := false
var _announce_count := 0
var _last_announcement := ""
var _last_announcement_kind := ""

var _modal: Control
var _panel: PanelContainer
var _title: Label
var _summary: Label
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _empty_label: Label
var _schedule_box: HBoxContainer
var _status_label: Label
var _close_button: Button
var _hint: Label
var _a11y: Label


func _ready() -> void:
	if _i18n == null:
		_i18n = WorldI18n.new()
	_build_ui()
	_apply_labels()
	_render(true)
	_modal.visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _title != null:
		_apply_labels()
		_render(true)


# --- UI construction -------------------------------------------------------

func _build_ui() -> void:
	name = "EventsPanel"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	visible = true

	_modal = Control.new()
	_modal.name = "Modal"
	_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal.focus_mode = Control.FOCUS_NONE
	_modal.visible = false
	add_child(_modal)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(660.0, 0.0)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.focus_mode = Control.FOCUS_NONE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	style.border_color = Color(0.98, 0.78, 0.25, 0.7)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(16)
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.add_theme_font_size_override("font_size", 20)
	_title.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	column.add_child(_title)

	_summary = Label.new()
	_summary.name = "Summary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	_summary.add_theme_color_override("font_color", Color(0.86, 0.9, 0.95))
	column.add_child(_summary)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.custom_minimum_size = Vector2(620.0, 210.0)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	column.add_child(_scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "Rows"
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 4)
	_scroll.add_child(_rows_box)

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.add_theme_font_size_override("font_size", 13)
	_empty_label.add_theme_color_override("font_color", Color(0.72, 0.76, 0.82))
	_empty_label.visible = false
	column.add_child(_empty_label)

	_schedule_box = HBoxContainer.new()
	_schedule_box.name = "Schedule"
	_schedule_box.add_theme_constant_override("separation", 8)
	column.add_child(_schedule_box)
	for kind in EVENT_KINDS:
		var button := _make_button("Schedule_%s" % kind)
		button.pressed.connect(_on_schedule_pressed.bind(kind))
		_schedule_box.add_child(button)
		_schedule_buttons[kind] = button

	_status_label = Label.new()
	_status_label.name = "Status"
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.add_theme_font_size_override("font_size", 12)
	_status_label.visible = false
	column.add_child(_status_label)

	var footer := HBoxContainer.new()
	footer.name = "Footer"
	footer.add_theme_constant_override("separation", 8)
	column.add_child(footer)

	_close_button = _make_button("Close")
	_close_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_close_button.pressed.connect(_on_close_pressed)
	footer.add_child(_close_button)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.add_theme_color_override("font_color", Color(0.66, 0.72, 0.8))
	column.add_child(_hint)

	_a11y = Label.new()
	_a11y.name = "EventsA11y"
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_a11y)


func _make_button(button_name: String) -> Button:
	var button := Button.new()
	button.name = button_name
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(0.0, 34.0)
	button.add_theme_font_size_override("font_size", 13)
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.09, 0.12, 0.16, 0.92)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.9)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(6)
	button.add_theme_stylebox_override("focus", ring)
	return button


func _apply_labels() -> void:
	if _title == null:
		return
	var title := _t("base.ui.events.title", "Events calendar")
	var description := _bounded(_t(
		"base.ui.events.a11y.description",
		"Read-only calendar. Arrows move, Enter activates, Esc closes."
	))
	_title.text = title
	_title.accessibility_name = title
	_title.accessibility_description = description
	_close_button.text = _t("base.ui.events.close", "Close")
	_close_button.accessibility_name = _close_button.text
	_close_button.accessibility_description = _bounded(_t(
		"base.ui.events.close_desc", "Close the events calendar and return to the world."
	))
	_hint.text = _t(
		"base.ui.events.hint", "Arrows/Tab move · Enter/A activates · Esc/B closes"
	)
	_hint.accessibility_name = _hint.text
	_hint.accessibility_description = _bounded(_hint.text)
	accessibility_name = _t("base.ui.events.a11y.title", "Events calendar")
	accessibility_description = description
	_panel.accessibility_name = accessibility_name
	_panel.accessibility_description = description
	if _last_announcement.is_empty():
		_a11y.accessibility_name = _t("base.ui.events.a11y.live", "Event announcements")
	_a11y.accessibility_description = _bounded(
		_t("base.ui.events.a11y.live", "Event announcements")
	)
	_a11y.accessibility_live = A11Y_LIVE_POLITE


# --- state and rendering ---------------------------------------------------

## Update the calendar snapshot. Rebuilds the row/action widgets only when the
## calendar content, locale, or availability changed, so a 1 Hz refresh never
## steals focus.
func refresh(state: Dictionary) -> int:
	if state.is_empty():
		return _rows.size()
	_state = state.duplicate(true)
	_render(false)
	return _rows.size()


func open(state: Dictionary = {}) -> bool:
	if _open or _title == null:
		return false
	if not state.is_empty():
		_state = state.duplicate(true)
	_open = true
	_status_text = ""
	_status_is_error = false
	_modal.visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	_apply_labels()
	_render(true)
	var ring := _focusable_ids()
	if not ring.is_empty():
		focus_action(str(ring[0]))
	_announce(_t(
		"base.ui.events.opened",
		"Events calendar opened. {upcoming} upcoming, {active} active.",
		{
			"upcoming": _int(_list_count("upcoming")),
			"active": _int(_list_count("active")),
		}
	), "open")
	return true


func close() -> bool:
	if not _open:
		return false
	_open = false
	_modal.visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_release_panel_focus()
	_announce(_t("base.ui.events.closed", "Events calendar closed."), "close")
	closed.emit()
	return true


func _render(force: bool) -> void:
	if _title == null:
		return
	_apply_labels()
	var model := _build_model()
	var signature := _build_signature(model)
	var rebuild := force or signature != _signature
	if rebuild:
		var focused_id := focused_action_id() if _open else ""
		_signature = signature
		_rebuild_rows_and_actions(model)
		if _open:
			if focused_id == "" or not focus_action(focused_id):
				var ring := _focusable_ids()
				if not ring.is_empty():
					focus_action(str(ring[0]))
	else:
		_rows = model["rows"]
	_update_summary(model)
	_update_status_label()
	_update_empty_visibility()


func _build_model() -> Dictionary:
	var kinds_by := _kinds_by()
	var kinds_model := {}
	for kind in EVENT_KINDS:
		var src: Dictionary = kinds_by.get(kind, {})
		var fallback: Dictionary = KIND_FALLBACK.get(kind, {})
		var has_kind := not src.is_empty()
		var can_schedule := bool(src.get("can_schedule", true)) if has_kind else true
		var cost := float(src.get("cost", fallback.get("cost", 0.0)))
		var start_day := int(src.get("start_day", int(_state.get("day", 0)) + 1))
		var kind_text := _kind_text(kind)
		var cost_text := _int(roundi(cost))
		var text := ""
		if can_schedule:
			text = _t(
				"base.ui.events.schedule_button",
				"Schedule {kind} · {cost} · day {day}",
				{
					"kind": kind_text,
					"cost": cost_text,
					"day": _int(start_day),
				}
			)
		else:
			text = _t(
				"base.ui.events.schedule_unavailable",
				"Schedule {kind} · unavailable",
				{"kind": kind_text}
			)
		var desc := ""
		if can_schedule:
			desc = _t(
				"base.ui.events.schedule_desc",
				"Schedules {kind} and charges {cost}.",
				{"kind": kind_text, "cost": cost_text}
			)
		else:
			desc = _t(
				"base.ui.events.schedule_unavailable_desc",
				"{kind} cannot be scheduled right now.",
				{"kind": kind_text}
			)
		kinds_model[kind] = {
			"kind": kind,
			"kind_text": kind_text,
			"can_schedule": can_schedule,
			"cost": cost,
			"cost_text": cost_text,
			"start_day": start_day,
			"text": text,
			"desc": _bounded(desc),
		}

	var rows: Array = []
	for status in STATUS_ORDER:
		var source_key := "upcoming" if status == "upcoming" else status
		if status == "completed":
			source_key = "completed"
		var list = _state.get(source_key, [])
		if not (list is Array):
			continue
		for row in list:
			if row is Dictionary:
				rows.append(_make_row(row, status, kinds_by))

	var completed_total := int(_state.get("completed_events", 0))
	if completed_total < 0:
		completed_total = 0
	var active_event := str(_state.get("active_event", ""))
	var active_id := int(_state.get("active_event_id", 0))
	return {
		"rows": rows,
		"kinds": kinds_model,
		"active_event": active_event,
		"active_event_id": active_id,
		"completed_total": completed_total,
		"day": int(_state.get("day", 0)),
	}


func _kinds_by() -> Dictionary:
	var result := {}
	var list = _state.get("kinds", [])
	if not (list is Array):
		return result
	for row in list:
		if row is Dictionary:
			result[str(row.get("kind", ""))] = row
	return result


func _make_row(row: Dictionary, status: String, kinds_by: Dictionary) -> Dictionary:
	var kind := str(row.get("kind", ""))
	var id := int(row.get("id", -1))
	var start_day := int(row.get("start_day", 0))
	var end_day := int(row.get("end_day", start_day + 1))
	var last_day := maxi(start_day, end_day - 1)
	var day_text := _day_text(start_day, end_day)
	var kind_row: Dictionary = kinds_by.get(kind, {})
	var fallback: Dictionary = KIND_FALLBACK.get(kind, {})
	var cost := float(kind_row.get("cost", fallback.get("cost", 0.0)))
	var kind_text := _kind_text(kind)
	var status_text := _status_name(status)
	var cost_text := _int(roundi(cost))
	var text := _t(
		"base.ui.events.row",
		"{kind} · {day} · {status} · cost {cost}",
		{
			"kind": kind_text,
			"day": day_text,
			"status": status_text,
			"cost": cost_text,
		}
	)
	return {
		"id": id,
		"kind": kind,
		"kind_text": kind_text,
		"start_day": start_day,
		"end_day": end_day,
		"last_day": last_day,
		"day": day_text,
		"status": status,
		"status_text": status_text,
		"cost": cost,
		"cost_text": cost_text,
		"text": text,
	}


func _day_text(start_day: int, end_day: int) -> String:
	var last_day := maxi(start_day, end_day - 1)
	if last_day <= start_day:
		return _t("base.ui.events.day_single", "day {day}", {
			"day": _int(start_day),
		})
	return _t("base.ui.events.day_range", "days {start}–{last}", {
		"start": _int(start_day),
		"last": _int(last_day),
	})


func _build_signature(model: Dictionary) -> String:
	var parts: PackedStringArray = PackedStringArray()
	parts.append(str(_locale()))
	var kinds: Dictionary = model.get("kinds", {})
	for kind in EVENT_KINDS:
		var info: Dictionary = kinds.get(kind, {})
		parts.append("%s|%s|%s|%s|%s" % [
			kind,
			str(info.get("can_schedule", false)),
			str(info.get("cost_text", "")),
			str(info.get("start_day", "")),
			str(info.get("text", "")),
		])
	for row in model.get("rows", []):
		parts.append("%s|%s|%s|%s|%s|%s|%s" % [
			str(row.get("id", "")),
			str(row.get("kind", "")),
			str(row.get("status", "")),
			str(row.get("start_day", "")),
			str(row.get("end_day", "")),
			str(row.get("cost_text", "")),
			str(row.get("text", "")),
		])
	parts.append(str(model.get("active_event", "")))
	return "\n".join(parts)


func _rebuild_rows_and_actions(model: Dictionary) -> void:
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.free()
	_cancel_buttons.clear()
	_action_ids.clear()
	_action_controls.clear()

	var kinds: Dictionary = model.get("kinds", {})
	for kind in EVENT_KINDS:
		var button: Button = _schedule_buttons.get(kind, null)
		if button == null:
			continue
		var info: Dictionary = kinds.get(kind, {})
		button.text = str(info.get("text", ""))
		button.disabled = not bool(info.get("can_schedule", false))
		button.accessibility_name = _bounded(button.text)
		button.accessibility_description = _bounded(str(info.get("desc", "")))
		var id := "schedule:%s" % kind
		_action_ids.append(id)
		_action_controls[id] = button

	_rows = model.get("rows", [])
	for row in _rows:
		var line := HBoxContainer.new()
		line.name = "Row_%s_%d" % [str(row.get("status", "")), int(row.get("id", -1))]
		line.add_theme_constant_override("separation", 8)
		line.accessibility_name = _bounded(str(row.get("text", "")))
		line.accessibility_description = _bounded(str(row.get("text", "")))
		var label := Label.new()
		label.name = "Text"
		label.text = str(row.get("text", ""))
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_font_size_override("font_size", 13)
		label.add_theme_color_override("font_color", Color(0.9, 0.93, 0.97))
		label.accessibility_name = _bounded(label.text)
		label.accessibility_description = _bounded(label.text)
		line.add_child(label)
		if str(row.get("status", "")) == "upcoming":
			var id_int := int(row.get("id", -1))
			var cancel := _make_button("Cancel_%d" % id_int)
			cancel.text = _t("base.ui.events.cancel_button", "Cancel")
			cancel.accessibility_name = _bounded(_t(
				"base.ui.events.cancel_a11y",
				"Cancel {kind} on day {day}",
				{
					"kind": str(row.get("kind_text", "")),
					"day": _int(int(row.get("start_day", 0))),
				}
			))
			cancel.accessibility_description = _bounded(_t(
				"base.ui.events.cancel_desc",
				"Cancels this upcoming event and refunds its cost."
			))
			cancel.pressed.connect(_on_cancel_pressed.bind(id_int))
			line.add_child(cancel)
			var action_id := "cancel:%d" % id_int
			_cancel_buttons[id_int] = cancel
			_action_controls[action_id] = cancel
			_action_ids.append(action_id)
		_rows_box.add_child(line)

	var close_id := "close"
	_action_ids.append(close_id)
	_action_controls[close_id] = _close_button


func _update_summary(model: Dictionary) -> void:
	if _summary == null:
		return
	var day := int(model.get("day", 0))
	var active_count := _list_count("active")
	var upcoming_count := _list_count("upcoming")
	var completed_count := maxi(
		int(model.get("completed_total", 0)),
		_list_count("completed")
	)
	var active_event := str(model.get("active_event", ""))
	var text := ""
	if active_event != "":
		text = _t(
			"base.ui.events.summary_active",
			"Day {day} · now {kind} · {upcoming} upcoming · {completed} completed",
			{
				"day": _int(day),
				"kind": _kind_text(active_event),
				"upcoming": _int(upcoming_count),
				"completed": _int(completed_count),
			}
		)
	else:
		text = _t(
			"base.ui.events.summary",
			"Day {day} · {active} active · {upcoming} upcoming · {completed} completed",
			{
				"day": _int(day),
				"active": _int(active_count),
				"upcoming": _int(upcoming_count),
				"completed": _int(completed_count),
			}
		)
	_summary.text = text
	_summary.accessibility_name = _bounded(text)
	_summary.accessibility_description = _bounded(text)


func _update_status_label() -> void:
	if _status_label == null:
		return
	_status_label.visible = _status_text != ""
	_status_label.text = _status_text
	_status_label.add_theme_color_override(
		"font_color",
		Color(1.0, 0.55, 0.42) if _status_is_error else Color(0.75, 1.0, 0.75)
	)
	_status_label.accessibility_name = _bounded(_status_text)
	_status_label.accessibility_description = _bounded(_status_text)


func _update_empty_visibility() -> void:
	var empty := _rows.is_empty()
	if _scroll != null:
		_scroll.visible = not empty
	if _empty_label != null:
		_empty_label.visible = empty
		_empty_label.text = _t("base.ui.events.empty", "No events scheduled.")
		_empty_label.accessibility_name = _empty_label.text
		_empty_label.accessibility_description = _bounded(_empty_label.text)


func _list_count(status: String) -> int:
	var list = _state.get(status, [])
	return (list as Array).size() if list is Array else 0


# --- input and focus -------------------------------------------------------

func handle_key(code: int, shift: bool = false, _ctrl: bool = false) -> bool:
	if not _open:
		return false
	match code:
		KEY_ESCAPE, KEY_B:
			close()
			return true
		KEY_TAB:
			return _move_focus(-1 if shift else 1)
		KEY_UP, KEY_LEFT:
			return _move_focus(-1)
		KEY_DOWN, KEY_RIGHT:
			return _move_focus(1)
		KEY_HOME:
			var ring_home := _focusable_ids()
			if ring_home.is_empty():
				return false
			focus_action(str(ring_home[0]))
			_announce(_action_control(str(ring_home[0])), "focus")
			return true
		KEY_END:
			var ring_end := _focusable_ids()
			if ring_end.is_empty():
				return false
			focus_action(str(ring_end[ring_end.size() - 1]))
			_announce(_action_control(str(ring_end[ring_end.size() - 1])), "focus")
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			return _activate_focused()
	return false


func handle_pad(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_up", "ui_left":
			return _move_focus(-1)
		"ui_down", "ui_right":
			return _move_focus(1)
		"ui_accept":
			return _activate_focused()
		"ui_cancel":
			close()
			return true
	return false


func _focusable_ids() -> Array:
	var result: Array = []
	for id in _action_ids:
		var control = _action_controls.get(id, null)
		if control == null or not is_instance_valid(control):
			continue
		if not (control as Control).visible or (control as Button).disabled:
			continue
		result.append(id)
	return result


func _move_focus(step: int) -> bool:
	var ring := _focusable_ids()
	if ring.is_empty():
		return false
	var current := focused_action_id()
	var index := ring.find(current)
	if index < 0:
		index = 0
	else:
		index = posmod(index + step, ring.size())
	var id := str(ring[index])
	if not focus_action(id):
		return false
	if not _suppress_focus_announce:
		_announce(_action_control(id), "focus")
	return true


func _activate_focused() -> bool:
	var id := focused_action_id()
	if id == "":
		var ring := _focusable_ids()
		if ring.is_empty():
			return false
		id = str(ring[clampi(_focus_index, 0, ring.size() - 1)])
	return _activate_action(id)


func _activate_action(id: String) -> bool:
	if not _open:
		return false
	if id == "close":
		return close()
	if id.begins_with("schedule:"):
		schedule_requested.emit(id.substr("schedule:".length()))
		return true
	if id.begins_with("cancel:"):
		cancel_requested.emit(int(id.substr("cancel:".length())))
		return true
	return false


func _on_schedule_pressed(kind: String) -> void:
	_activate_action("schedule:%s" % kind)


func _on_cancel_pressed(id: int) -> void:
	_activate_action("cancel:%d" % id)


func _on_close_pressed() -> void:
	close()


func _release_panel_focus() -> void:
	if not is_inside_tree() or get_viewport() == null:
		return
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null and is_ancestor_of(owner):
		owner.release_focus()


func focus_action(id: String) -> bool:
	if not _open:
		return false
	var control = _action_controls.get(id, null)
	if control == null or not is_instance_valid(control):
		return false
	if not (control as Control).visible or (control as Button).disabled:
		return false
	_suppress_focus_announce = true
	(control as Control).grab_focus()
	_suppress_focus_announce = false
	_focus_index = maxi(_action_ids.find(id), 0)
	return (control as Control).has_focus()


func focused_action_id() -> String:
	for id in _action_ids:
		var control = _action_controls.get(id, null)
		if control != null and is_instance_valid(control) and (control as Control).has_focus():
			return str(id)
	return ""


func focus_inside() -> bool:
	return focused_action_id() != ""


func _action_control(id: String) -> String:
	var control = _action_controls.get(id, null)
	if control == null or not is_instance_valid(control):
		return ""
	return str((control as Control).accessibility_name)


# --- announcements and status ---------------------------------------------

func set_status(text: String, is_error: bool = false) -> void:
	_status_text = text.strip_edges()
	_status_is_error = is_error
	_update_status_label()


func announce(text: String, kind: String = "info") -> void:
	var message := text.strip_edges()
	if message.is_empty():
		return
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.text = message
		_a11y.accessibility_name = _bounded(message)
		_a11y.accessibility_description = _bounded(message)
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _announce(text: String, kind: String) -> void:
	announce(text, kind)


func announce_scheduled(kind: String, result: Dictionary) -> String:
	var text := _t(
		"base.ui.events.announce_scheduled",
		"{kind} scheduled for day {day}. Charged {cost}.",
		{
			"kind": _kind_text(kind),
			"day": _int(int(result.get("start_day", 0))),
			"cost": _int(roundi(float(result.get("cost", result.get("charged", 0.0))))),
		}
	)
	set_status(text, false)
	announce(text, "schedule")
	return text


func announce_cancelled(kind: String, start_day: int, result: Dictionary) -> String:
	var text := _t(
		"base.ui.events.announce_cancelled",
		"{kind} on day {day} cancelled. Refunded {cost}.",
		{
			"kind": _kind_text(kind),
			"day": _int(start_day),
			"cost": _int(roundi(float(result.get("refunded", 0.0)))),
		}
	)
	set_status(text, false)
	announce(text, "cancel")
	return text


func announce_failure(code: String) -> String:
	var text := _t(
		"base.ui.events.announce_failed",
		"Event request failed: {code}.",
		{"code": code}
	)
	set_status(text, true)
	announce(text, "error")
	return text


func announce_tick(result: Dictionary) -> String:
	var text := _t(
		"base.ui.events.announce_tick",
		"Event day {day}: +{delta} happiness, {attendance} attendees.",
		{
			"day": _int(int(result.get("day", 0))),
			"delta": _float(float(result.get("happiness_delta", 0.0)), 2),
			"attendance": _int(int(result.get("attendance", 0))),
		}
	)
	announce(text, "tick")
	return text


# --- queries (smoke and diagnostics) ---------------------------------------

func is_open() -> bool:
	return _open


func title_text() -> String:
	return _title.text if _title != null else ""


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func empty_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func status_text() -> String:
	return _status_text


func row_count() -> int:
	return _rows.size()


func row_info(index: int) -> Dictionary:
	if index < 0 or index >= _rows.size():
		return {}
	return (_rows[index] as Dictionary).duplicate(true)


func rows_for(status: String) -> Array:
	var result: Array = []
	for row in _rows:
		if str((row as Dictionary).get("status", "")) == status:
			result.append((row as Dictionary).duplicate(true))
	return result


func action_ids() -> Array:
	return _action_ids.duplicate()


func focusable_action_ids() -> Array:
	return _focusable_ids()


func action_text(id: String) -> String:
	var control = _action_controls.get(id, null)
	if control == null or not is_instance_valid(control):
		return ""
	return str((control as Button).text)


func action_disabled(id: String) -> bool:
	var control = _action_controls.get(id, null)
	if control == null or not is_instance_valid(control):
		return true
	return bool((control as Button).disabled)


func action_accessibility(id: String) -> Dictionary:
	var control = _action_controls.get(id, null)
	if control == null or not is_instance_valid(control):
		return {}
	var button := control as Button
	return {
		"name": str(button.accessibility_name),
		"description": str(button.accessibility_description),
		"focus_mode": button.focus_mode,
	}


func live_region() -> Label:
	return _a11y


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func accessibility_snapshot() -> Dictionary:
	var actions: Array = []
	for id in _action_ids:
		var control = _action_controls.get(id, null)
		if control == null or not is_instance_valid(control):
			continue
		var button := control as Button
		actions.append({
			"id": str(id),
			"name": str(button.accessibility_name),
			"description": str(button.accessibility_description),
			"disabled": button.disabled,
			"focus_mode": button.focus_mode,
		})
	var rows: Array = []
	for row in _rows:
		rows.append({
			"id": int((row as Dictionary).get("id", -1)),
			"status": str((row as Dictionary).get("status", "")),
			"name": _bounded(str((row as Dictionary).get("text", ""))),
			"description": _bounded(str((row as Dictionary).get("text", ""))),
		})
	return {
		"title": accessibility_name,
		"description": accessibility_description,
		"summary": str(_summary.accessibility_name) if _summary != null else "",
		"summary_description": str(_summary.accessibility_description) if _summary != null else "",
		"hint": str(_hint.accessibility_name) if _hint != null else "",
		"close": action_accessibility("close"),
		"actions": actions,
		"rows": rows,
		"live": str(_a11y.accessibility_name) if _a11y != null else "",
		"live_level": int(_a11y.accessibility_live) if _a11y != null else 0,
	}


# --- helpers ---------------------------------------------------------------

func _kind_text(kind: String) -> String:
	var fallback := str(KIND_FALLBACK_NAMES.get(kind, kind))
	return _t("base.ui.events.kind.%s" % kind, fallback)


func _status_name(status: String) -> String:
	var fallback := str(STATUS_FALLBACK_NAMES.get(status, status))
	return _t("base.ui.events.status.%s" % status, fallback)


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(params)
	var value := str(_i18n.t(key, params))
	if value.begins_with("!") and value.ends_with("!"):
		return fallback.format(params)
	return value


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESC_MAX:
		return trimmed.substr(0, A11Y_DESC_MAX).strip_edges()
	return trimmed


func _locale() -> String:
	if _i18n != null and _i18n.has_method("locale"):
		return str(_i18n.locale())
	return WorldI18n.DEFAULT_LOCALE


func _int(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _float(value: float, decimals: int) -> String:
	return _i18n.format_float(value, decimals) if _i18n != null else str(value)
