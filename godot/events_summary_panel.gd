extends VBoxContainer

## Read-only "City events" section for the F1 city dashboard.
##
## Consumes the existing `events_state()` payload and formats a compact summary
## plus up to `MAX_ROWS` focusable read-only rows: active events first sorted
## by soonest end day, then the next scheduled events sorted by soonest start
## day (ties broken by start/end day and id). Countdowns use the same simulated
## day arithmetic as the events calendar and HUD countdown. No bridge call,
## store mutation, save field, or checksum change happens here; activating a
## row emits `event_requested` so the world can open the existing events
## calendar and, for an upcoming row, focus its matching cancel action.
##
## Layout is built once in `_init()`. `refresh()` only rewrites text, visibility,
## focus neighbors, and accessibility properties, so the dashboard's 0.5 s
## cadence allocates no nodes. Rows reuse the build strip's gold focus ring;
## `reveal()` goes through `UiMotion` so Reduced motion is instant and announces
## the summary through a bounded zero-alpha polite live region.

signal event_requested(event_id: int, kind: String, status: String)

const UiMotion = preload("res://ui_motion.gd")

const REVEAL_SECONDS := 0.10
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const MAX_ROWS := 6
const NOT_AVAILABLE := "—"

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

var _i18n
var _title: Label
var _summary: Label
var _overflow: Label
var _rows: Array[Button] = []
var _visible_rows: Array[Button] = []
var _entry_by_button: Dictionary = {}
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _live: Label
var _raw_state: Dictionary = {}
var _model: Dictionary = {}
var _signature := ""
var _has_signature := false
var _last_reveal_instant := true
var _reveal_tween = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "EventsSummaryTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "EventsSummarySummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	_summary.add_theme_color_override("font_color", TEXT_COLOR)
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_overflow = Label.new()
	_overflow.name = "EventsSummaryOverflow"
	_overflow.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overflow.add_theme_font_size_override("font_size", 12)
	_overflow.add_theme_color_override("font_color", DETAIL_COLOR)
	_overflow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overflow.focus_mode = Control.FOCUS_NONE
	_overflow.visible = false
	add_child(_overflow)

	for index in MAX_ROWS:
		var button := Button.new()
		button.name = "EventsSummaryRow%d" % index
		button.focus_mode = Control.FOCUS_ALL
		button.flat = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.custom_minimum_size = Vector2(0.0, 22.0)
		button.add_theme_font_size_override("font_size", 13)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("focus", _make_focus_ring())
		button.set_meta("events_summary_slot", index)
		button.pressed.connect(_on_row_pressed.bind(index))
		button.visible = false
		add_child(button)
		_rows.append(button)
		_a11y_names[index] = ""
		_a11y_descriptions[index] = ""

	_live = Label.new()
	_live.name = "EventsSummaryLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	_refresh_titles()
	_model = _unavailable_model()
	_render()


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	_render()


## Rewrite the section from one `events_state()` payload. Returns the parsed
## snapshot for the caller and the smoke.
func refresh(state: Dictionary) -> Dictionary:
	_raw_state = state.duplicate(true)
	_model = _build_model(_raw_state)
	_refresh_titles()
	var next_signature := _model_signature(_model)
	var changed := next_signature != _signature
	_signature = next_signature
	_render()
	if changed and _has_signature:
		_announce_summary()
	_has_signature = true
	return state()


func reveal() -> void:
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0
	_announce_summary()


func last_reveal_instant() -> bool:
	return _last_reveal_instant


# --- smoke / integration interface -----------------------------------------

func title_text() -> String:
	return _title.text if _title != null else ""


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func overflow_text() -> String:
	return _overflow.text if _overflow != null and _overflow.visible else ""


func is_available() -> bool:
	return bool(_model.get("available", false))


func is_empty() -> bool:
	return bool(_model.get("empty", false))


func row_count() -> int:
	return _visible_rows.size()


func rows() -> Array[Button]:
	return _visible_rows.duplicate()


func row_text(index: int) -> String:
	if index < 0 or index >= _visible_rows.size():
		return ""
	return _visible_rows[index].text


func row_a11y_name(index: int) -> String:
	if index < 0 or index >= _visible_rows.size():
		return ""
	var slot := int(_visible_rows[index].get_meta("events_summary_slot", -1))
	return str(_a11y_names.get(slot, ""))


func row_a11y_description(index: int) -> String:
	if index < 0 or index >= _visible_rows.size():
		return ""
	var slot := int(_visible_rows[index].get_meta("events_summary_slot", -1))
	return str(_a11y_descriptions.get(slot, ""))


func row_event_id(index: int) -> int:
	if index < 0 or index >= _visible_rows.size():
		return -1
	var entry: Dictionary = _entry_by_button.get(_visible_rows[index], {})
	return int(entry.get("event_id", -1))


func row_kind(index: int) -> String:
	if index < 0 or index >= _visible_rows.size():
		return ""
	var entry: Dictionary = _entry_by_button.get(_visible_rows[index], {})
	return str(entry.get("kind", ""))


func row_status(index: int) -> String:
	if index < 0 or index >= _visible_rows.size():
		return ""
	var entry: Dictionary = _entry_by_button.get(_visible_rows[index], {})
	return str(entry.get("status", ""))


func live_region() -> Label:
	return _live


func live_text() -> String:
	return _live.text if _live != null else ""


func state() -> Dictionary:
	return _model.duplicate(true)


func focus_first() -> bool:
	if _visible_rows.is_empty():
		return false
	_visible_rows[0].grab_focus()
	return has_row_focus()


func focus_last() -> bool:
	if _visible_rows.is_empty():
		return false
	_visible_rows[_visible_rows.size() - 1].grab_focus()
	return has_row_focus()


func has_row_focus() -> bool:
	for row in _visible_rows:
		if row.has_focus():
			return true
	return false


func focused_index() -> int:
	for index in _visible_rows.size():
		if _visible_rows[index].has_focus():
			return index
	return -1


func move_focus(step: int) -> int:
	if _visible_rows.is_empty():
		return -1
	var index := focused_index()
	if index < 0:
		index = 0 if step >= 0 else _visible_rows.size() - 1
	else:
		index = posmod(index + step, _visible_rows.size())
	_visible_rows[index].grab_focus()
	return index


func handle_pad(action: String) -> bool:
	match action:
		"ui_up":
			if _visible_rows.is_empty():
				return false
			move_focus(-1)
			return true
		"ui_down":
			if _visible_rows.is_empty():
				return false
			move_focus(1)
			return true
		"ui_accept":
			return handle_accept()
	return false


## Activate the focused row. Event rows emit `event_requested`; the empty or
## unavailable placeholder consumes activation as a read-only no-op.
func handle_accept() -> bool:
	var index := focused_index()
	if index < 0:
		return false
	var entry: Dictionary = _entry_by_button.get(_visible_rows[index], {})
	var event_id := int(entry.get("event_id", -1))
	if bool(entry.get("placeholder", true)) or event_id < 0:
		return true
	event_requested.emit(
		event_id,
		str(entry.get("kind", "")),
		str(entry.get("status", ""))
	)
	return true


func focus_style_present() -> bool:
	if _rows.is_empty():
		return false
	return _rows[0].has_theme_stylebox_override("focus")


func focus_neighbors_ok() -> bool:
	if _visible_rows.size() < 2:
		return false
	for row in _visible_rows:
		if row.focus_neighbor_top.is_empty() or row.focus_neighbor_bottom.is_empty():
			return false
	return true


func accessibility_snapshot() -> Dictionary:
	var row_entries: Array = []
	for index in _visible_rows.size():
		row_entries.append({
			"name": row_a11y_name(index),
			"description": row_a11y_description(index),
		})
	return {
		"title": {
			"name": _title.accessibility_name,
			"description": _title.accessibility_description,
		},
		"summary": {
			"name": _summary.accessibility_name,
			"description": _summary.accessibility_description,
		},
		"rows": row_entries,
		"live": {
			"name": _live.accessibility_name,
			"description": _live.accessibility_description,
			"text": _live.text,
			"level": int(_live.accessibility_live),
		},
	}


# --- parsing and rendering -------------------------------------------------

func _unavailable_model() -> Dictionary:
	return {
		"status": "unavailable",
		"available": false,
		"empty": false,
		"day": 0,
		"active_count": 0,
		"upcoming_count": 0,
		"rows": [],
		"total": 0,
		"overflow": 0,
	}


func _build_model(state: Dictionary) -> Dictionary:
	if state.is_empty() or not bool(state.get("ok", false)):
		return _unavailable_model()
	var raw_upcoming = state.get("upcoming", [])
	var raw_active = state.get("active", [])
	var active_rows: Array = []
	var upcoming_rows: Array = []
	if raw_active is Array:
		for raw in raw_active:
			if raw is Dictionary and _valid_row(raw):
				var active_entry: Dictionary = (raw as Dictionary).duplicate(true)
				active_entry["status"] = "active"
				active_rows.append(active_entry)
	if raw_upcoming is Array:
		for raw in raw_upcoming:
			if raw is Dictionary and _valid_row(raw):
				var upcoming_entry: Dictionary = (raw as Dictionary).duplicate(true)
				upcoming_entry["status"] = "upcoming"
				upcoming_rows.append(upcoming_entry)
	active_rows.sort_custom(_active_before)
	upcoming_rows.sort_custom(_upcoming_before)
	var all_rows: Array = active_rows + upcoming_rows
	var visible: Array = all_rows.slice(0, MAX_ROWS)
	return {
		"status": "ok",
		"available": true,
		"empty": all_rows.is_empty(),
		"day": maxi(0, int(state.get("day", 0))),
		"active_count": active_rows.size(),
		"upcoming_count": upcoming_rows.size(),
		"rows": visible,
		"total": all_rows.size(),
		"overflow": maxi(0, all_rows.size() - visible.size()),
	}


func _valid_row(row: Dictionary) -> bool:
	var event_id := int(row.get("id", -1))
	var kind := str(row.get("kind", ""))
	var start_day := int(row.get("start_day", -1))
	var end_day := int(row.get("end_day", -1))
	return event_id >= 0 and not kind.is_empty() and start_day >= 0 and end_day > start_day


func _active_before(a: Dictionary, b: Dictionary) -> bool:
	var a_end := int(a.get("end_day", 0))
	var b_end := int(b.get("end_day", 0))
	if a_end != b_end:
		return a_end < b_end
	var a_start := int(a.get("start_day", 0))
	var b_start := int(b.get("start_day", 0))
	if a_start != b_start:
		return a_start < b_start
	return int(a.get("id", 0)) < int(b.get("id", 0))


func _upcoming_before(a: Dictionary, b: Dictionary) -> bool:
	var a_start := int(a.get("start_day", 0))
	var b_start := int(b.get("start_day", 0))
	if a_start != b_start:
		return a_start < b_start
	var a_end := int(a.get("end_day", 0))
	var b_end := int(b.get("end_day", 0))
	if a_end != b_end:
		return a_end < b_end
	return int(a.get("id", 0)) < int(b.get("id", 0))


func _model_signature(model: Dictionary) -> String:
	var parts: PackedStringArray = PackedStringArray()
	parts.append("%s|%s|%s|%d|%d|%d" % [
		str(model.get("status", "")),
		str(model.get("available", false)),
		str(model.get("empty", false)),
		int(model.get("day", 0)),
		int(model.get("active_count", 0)),
		int(model.get("upcoming_count", 0)),
	])
	for row in model.get("rows", []):
		if row is Dictionary:
			var entry: Dictionary = row
			parts.append("%d|%s|%s|%d|%d|%s" % [
				int(entry.get("id", -1)),
				str(entry.get("kind", "")),
				str(entry.get("status", "")),
				int(entry.get("start_day", 0)),
				int(entry.get("end_day", 0)),
				str(entry.get("happiness_per_day", "")),
			])
	return "\n".join(parts)


func _render() -> void:
	if _title == null:
		return
	_refresh_titles()
	var status := str(_model.get("status", "unavailable"))
	var available := status == "ok"
	var empty := bool(_model.get("empty", false))
	if not available:
		_summary.text = NOT_AVAILABLE
	elif empty:
		_summary.text = _t("base.ui.events_summary.empty", "No scheduled events.")
	else:
		_summary.text = _t(
			"base.ui.events_summary.summary",
			"Day {day} · {active} active · {upcoming} upcoming",
			{
				"day": _fmt_int(int(_model.get("day", 0))),
				"active": _fmt_int(int(_model.get("active_count", 0))),
				"upcoming": _fmt_int(int(_model.get("upcoming_count", 0))),
			}
		)
	_summary.accessibility_name = _clip(_summary.text, A11Y_NAME_LIMIT)
	_summary.accessibility_description = _clip(
		_t(
			"base.ui.events_summary.a11y.description",
			"Read-only event summary. Enter opens the calendar."
		),
		A11Y_DESCRIPTION_LIMIT
	)

	var overflow_count := int(_model.get("overflow", 0))
	if available and overflow_count > 0:
		_overflow.text = _t(
			"base.ui.events_summary.more",
			"+{count} more events",
			{"count": _fmt_int(overflow_count)}
		)
		_overflow.visible = true
		_overflow.accessibility_name = _clip(_overflow.text, A11Y_NAME_LIMIT)
		_overflow.accessibility_description = _clip(_overflow.text, A11Y_DESCRIPTION_LIMIT)
	else:
		_overflow.text = ""
		_overflow.visible = false
		_overflow.accessibility_name = ""
		_overflow.accessibility_description = ""

	var entries: Array = []
	if not available:
		entries.append({
			"placeholder": true,
			"event_id": -1,
			"kind": "",
			"status": "unavailable",
			"text": "%s · %s" % [
				NOT_AVAILABLE,
				_t("base.ui.events_summary.unavailable", "Events unavailable."),
			],
			"description": _t(
				"base.ui.events_summary.a11y.unavailable_row",
				"No event data is available."
			),
		})
	elif empty:
		entries.append({
			"placeholder": true,
			"event_id": -1,
			"kind": "",
			"status": "empty",
			"text": _t(
				"base.ui.events_summary.empty_row",
				"— · No scheduled events."
			),
			"description": _t(
				"base.ui.events_summary.a11y.empty_row",
				"No scheduled events. Nothing to open."
			),
		})
	else:
		for item in _model.get("rows", []):
			if item is Dictionary:
				entries.append(_format_row(item))

	var previous_focus_event := -1
	var had_focus := is_inside_tree() and has_row_focus()
	if had_focus:
		var focused := focused_index()
		if focused >= 0:
			previous_focus_event = row_event_id(focused)
	_visible_rows.clear()
	_entry_by_button.clear()
	for index in MAX_ROWS:
		var button := _rows[index]
		var slot := int(button.get_meta("events_summary_slot", index))
		if index < entries.size():
			var entry: Dictionary = entries[index]
			button.visible = true
			button.focus_mode = Control.FOCUS_ALL
			button.disabled = false
			button.text = str(entry.get("text", ""))
			_visible_rows.append(button)
			_entry_by_button[button] = entry
			_a11y_names[slot] = _clip(button.text, A11Y_NAME_LIMIT)
			_a11y_descriptions[slot] = _clip(
				str(entry.get("description", "")), A11Y_DESCRIPTION_LIMIT
			)
			button.accessibility_name = _a11y_names[slot]
			button.accessibility_description = _a11y_descriptions[slot]
		else:
			if button.has_focus():
				button.release_focus()
			button.visible = false
			button.focus_mode = Control.FOCUS_NONE
			button.text = ""
			_a11y_names[slot] = ""
			_a11y_descriptions[slot] = ""
			button.accessibility_name = ""
			button.accessibility_description = ""
	_wire_focus_ring()
	if had_focus and not _visible_rows.is_empty():
		var target := 0
		if previous_focus_event >= 0:
			for visible_index in _visible_rows.size():
				if row_event_id(visible_index) == previous_focus_event:
					target = visible_index
					break
		_visible_rows[target].grab_focus()


func _format_row(item: Dictionary) -> Dictionary:
	var status := str(item.get("status", "upcoming"))
	var kind := str(item.get("kind", ""))
	var kind_text := _t(
		"base.ui.events.kind.%s" % kind,
		kind.capitalize()
	)
	var state_text := _t(
		"base.ui.events.status.%s" % status,
		status.capitalize()
	)
	var start_day := int(item.get("start_day", 0))
	var end_day := int(item.get("end_day", start_day + 1))
	var day_text := _day_text(start_day, end_day)
	var current_day := int(_model.get("day", 0))
	var countdown := ""
	if status == "active":
		var days_left := maxi(1, end_day - current_day)
		if days_left == 1:
			countdown = _t(
				"base.ui.events_summary.countdown_active_one", "1 day left"
			)
		else:
			countdown = _t(
				"base.ui.events_summary.countdown_active",
				"{days} days left",
				{"days": _fmt_int(days_left)}
			)
	else:
		var days := maxi(1, start_day - current_day)
		if days == 1:
			countdown = _t(
				"base.ui.events_summary.countdown_upcoming_one", "in 1 day"
			)
		else:
			countdown = _t(
				"base.ui.events_summary.countdown_upcoming",
				"in {days} days",
				{"days": _fmt_int(days)}
			)
	var text := _t(
		"base.ui.events_summary.row",
		"{kind} · {state} · {day} · {countdown} · {effect}",
		{
			"kind": kind_text,
			"state": state_text,
			"day": day_text,
			"countdown": countdown,
			"effect": _effect_text(item),
		}
	)
	var description := _t(
		"base.ui.events_summary.a11y.row_hint",
		"Opens the events calendar."
	)
	return {
		"placeholder": false,
		"event_id": int(item.get("id", -1)),
		"kind": kind,
		"status": status,
		"text": text,
		"description": description,
	}


func _effect_text(item: Dictionary) -> String:
	if not item.has("happiness_per_day"):
		return NOT_AVAILABLE
	var raw = item.get("happiness_per_day", null)
	if not (raw is int or raw is float):
		return NOT_AVAILABLE
	var value := float(raw)
	if not is_finite(value):
		return NOT_AVAILABLE
	return _t(
		"base.ui.events_summary.effect",
		"+{happiness} happiness/day",
		{"happiness": _fmt_float(value, 2)}
	)


func _day_text(start_day: int, end_day: int) -> String:
	var last_day := maxi(start_day, end_day - 1)
	if last_day <= start_day:
		return _t("base.ui.events.day_single", "day {day}", {
			"day": _fmt_int(start_day),
		})
	return _t("base.ui.events.day_range", "days {start}–{last}", {
		"start": _fmt_int(start_day),
		"last": _fmt_int(last_day),
	})


func _refresh_titles() -> void:
	if _title == null:
		return
	_title.text = _t("base.ui.events_summary.title", "City events")
	_title.accessibility_name = _clip(
		_t("base.ui.events_summary.a11y.title", "City events summary"),
		A11Y_NAME_LIMIT
	)
	_title.accessibility_description = _clip(
		_t(
			"base.ui.events_summary.a11y.description",
			"Read-only event summary. Enter opens the calendar."
		),
		A11Y_DESCRIPTION_LIMIT
	)
	if _live != null:
		_live.accessibility_live = A11Y_LIVE_POLITE
		if _live.text.is_empty():
			_live.accessibility_name = _clip(
				_t("base.ui.events_summary.a11y.live", "Event summary announcements"),
				A11Y_NAME_LIMIT
			)


func _announce_summary() -> void:
	if _live == null:
		return
	var summary_text := _summary.text if _summary != null else ""
	if summary_text.is_empty():
		summary_text = NOT_AVAILABLE
	_announce(_t(
		"base.ui.events_summary.a11y.revealed",
		"City events: {summary}",
		{"summary": summary_text}
	))


func _announce(message: String) -> void:
	if _live == null:
		return
	var bounded := _clip(message, A11Y_NAME_LIMIT)
	_live.text = bounded
	_live.accessibility_name = bounded
	_live.accessibility_description = _clip(message, A11Y_DESCRIPTION_LIMIT)
	_live.accessibility_live = A11Y_LIVE_POLITE


func _on_row_pressed(index: int) -> void:
	if index < 0 or index >= _rows.size():
		return
	var row := _rows[index]
	if not row.visible:
		return
	row.grab_focus()
	handle_accept()


func _wire_focus_ring() -> void:
	if not is_inside_tree():
		return
	for index in _visible_rows.size():
		var previous := _visible_rows[
			(index - 1 + _visible_rows.size()) % _visible_rows.size()
		]
		var next := _visible_rows[(index + 1) % _visible_rows.size()]
		_visible_rows[index].focus_neighbor_top = previous.get_path()
		_visible_rows[index].focus_neighbor_bottom = next.get_path()


func _make_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _fmt_float(value: float, decimals: int = 2) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return ("%." + str(decimals) + "f") % value


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n != null and _i18n.has_method("t"):
		var localized := str(_i18n.t(key, params))
		if not localized.is_empty() and not localized.begins_with("!"):
			return localized
	if params.is_empty():
		return fallback
	var text := fallback
	for name in params:
		text = text.replace("{%s}" % name, str(params[name]))
	return text


func _clip(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped
