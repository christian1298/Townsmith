extends VBoxContainer

## Read-only "City events" section for the F1 city dashboard.
##
## Consumes the existing `events_state()` payload and formats a compact summary
## plus up to `MAX_ROWS` focusable read-only rows: active events first sorted
## by soonest end day, then the next scheduled events sorted by soonest start
## day (ties broken by start/end day and id). Each row also exposes a read-only
## effect line with day progress/total, recorded attendance (active rows only,
## `—` preview fallback for upcoming rows), treasury cost, happiness boost, and
## the active/upcoming day countdown; only state-backed values render, with `—`
## for absent, non-finite, negative, or wrong-type fields. Countdowns use the
## same simulated day arithmetic as the events calendar and HUD countdown. No
## bridge call, store mutation, save field, or checksum change happens here;
## activating a row emits `event_requested` so the world can open the existing
## events calendar and, for an upcoming row, focus its matching cancel action.
##
## Layout is built once in `_init()`. `refresh()` only rewrites text, visibility,
## focus neighbors, and accessibility properties, so the dashboard's 0.5 s
## cadence allocates no nodes. Rows reuse the build strip's gold focus ring;
## `reveal()` goes through `UiMotion` so Reduced motion is instant and announces
## the summary through a bounded zero-alpha polite live region.
##
## Sort:
##   - a focusable **Sort** control joins the row/action focus ring and cycles
##     session-only presentation modes Default, Time, Kind, and Status;
##   - Default preserves the exact existing active-then-upcoming model order;
##     Time sorts by start_day / end_day / id, Kind by canonical
##     festival / market / fair tokens (unknown tokens after, lexical), and
##     Status by active / upcoming tokens (unknown tokens after, lexical);
##     every non-default mode ends with start_day / end_day / id and the
##     original row sequence as stable tie-breakers;
##   - the ordered set feeds the visible rows, accessibility text, and
##     Copy/Export TSV, so every consumer agrees; Default keeps the exact
##     legacy order and bytes;
##   - sorting never mutates a store, save field, or checksum, keeps the mode
##     across refresh/configure, and resets to Default when `reveal()` opens
##     the dashboard.

signal event_requested(event_id: int, kind: String, status: String)

const UiMotion = preload("res://ui_motion.gd")

const REVEAL_SECONDS := 0.10
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const A11Y_STATUS_LIMIT := 160
const MAX_ROWS := 6
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "events_summary.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const SORT_DEFAULT := "default"
const SORT_TIME := "time"
const SORT_KIND := "kind"
const SORT_STATUS := "status"
const SORT_ORDER: Array[String] = [SORT_DEFAULT, SORT_TIME, SORT_KIND, SORT_STATUS]
const SORT_KEYS := {
	"default": "base.ui.events_summary.sort.default",
	"time": "base.ui.events_summary.sort.time",
	"kind": "base.ui.events_summary.sort.kind",
	"status": "base.ui.events_summary.sort.status",
}
const SORT_FALLBACKS := {
	"default": "Default",
	"time": "Time",
	"kind": "Kind",
	"status": "Status",
}
const SORT_KIND_ORDER: Array[String] = ["festival", "market", "fair"]
const SORT_STATUS_ORDER: Array[String] = ["active", "upcoming"]

const Design = preload("res://ui_theme.gd")
const UiTruncation = preload("res://ui_truncation.gd")

var _i18n
var _title: Label
var _summary: Label
var _overflow: Label
var _rows: Array[Button] = []
var _slots: Array[VBoxContainer] = []
var _details: Array[Label] = []
var _visible_rows: Array[Button] = []
var _entry_by_button: Dictionary = {}
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _a11y_base_descriptions: Dictionary = {}
var _action_bar: HBoxContainer
var _sort_button: Button
var _sort_mode := SORT_DEFAULT
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
var _live: Label
var _raw_state: Dictionary = {}
var _model: Dictionary = {}
var _signature := ""
var _has_signature := false
var _announce_count := 0
var _last_reveal_instant := true
var _reveal_tween = null
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _last_announcement := ""
var _last_announcement_kind := ""


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "EventsSummaryTitle"
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_title, "font_color", "text")
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "EventsSummarySummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_summary, "font_color", "text")
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_overflow = Label.new()
	_overflow.name = "EventsSummaryOverflow"
	_overflow.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overflow.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_overflow, "font_color", "text_muted")
	_overflow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overflow.focus_mode = Control.FOCUS_NONE
	_overflow.visible = false
	add_child(_overflow)

	for index in MAX_ROWS:
		var slot := VBoxContainer.new()
		slot.name = "EventsSummarySlot%d" % index
		slot.add_theme_constant_override("separation", 0)
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.focus_mode = Control.FOCUS_NONE
		slot.visible = false
		add_child(slot)

		var button := Button.new()
		button.name = "EventsSummaryRow%d" % index
		button.focus_mode = Control.FOCUS_ALL
		button.flat = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_filter = Control.MOUSE_FILTER_PASS
		button.custom_minimum_size = Vector2(0.0, 22.0)
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		Design.set_color_role(button, "font_color", "text")
		Design.set_color_role(button, "font_focus_color", "text")
		Design.set_color_role(button, "font_hover_color", "text")
		Design.set_style_role(button, "normal", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
		Design.set_style_role(button, "hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
		Design.set_style_role(button, "pressed", func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED))
		Design.set_style_role(button, "focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))
		button.set_meta("events_summary_slot", index)
		button.pressed.connect(_on_row_pressed.bind(index))
		button.resized.connect(_update_row_tooltip.bind(index))
		slot.add_child(button)

		var detail := Label.new()
		detail.name = "EventsSummaryEffect%d" % index
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		Design.set_color_role(detail, "font_color", "text_muted")
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		detail.visible = false
		slot.add_child(detail)

		_rows.append(button)
		_slots.append(slot)
		_details.append(detail)
		_a11y_names[index] = ""
		_a11y_descriptions[index] = ""

	_action_bar = HBoxContainer.new()
	_action_bar.name = "EventsSummaryActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_sort_button = _make_action_button("Sort: Default", "EventsSummarySort")
	_sort_button.clip_text = true
	_sort_button.pressed.connect(_on_sort_pressed)
	_action_bar.add_child(_sort_button)

	_copy_button = _make_action_button("Copy", "EventsSummaryCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "EventsSummaryExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "EventsSummaryStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_status, "font_color", "success")
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "EventsSummaryLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	# Data rows/details and count/status lines stay explicitly LTR while the
	# section mirrors as a unit (docs/16 §11c).
	for label in [_summary, _overflow, _status, _live]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for button in _rows:
		button.text_direction = Control.TEXT_DIRECTION_LTR
	for detail in _details:
		detail.text_direction = Control.TEXT_DIRECTION_LTR

	_refresh_titles()
	_model = _unavailable_model()
	_render()


func _ready() -> void:
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_wire_focus_ring()


## Re-resolve every recorded semantic role from the active theme mode. The
## dashboard panels live under the HUD CanvasLayer, outside the root theme's
## reach; visual only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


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
	reset_sort(false)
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


func row_tooltip(index: int) -> String:
	if index < 0 or index >= _visible_rows.size():
		return ""
	return _visible_rows[index].tooltip_text


func row_truncated(index: int) -> bool:
	if index < 0 or index >= _visible_rows.size():
		return false
	return bool(_visible_rows[index].get_meta("events_summary_truncated", false))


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


func row_detail_text(index: int) -> String:
	if index < 0 or index >= _visible_rows.size():
		return ""
	var entry: Dictionary = _entry_by_button.get(_visible_rows[index], {})
	return str(entry.get("detail", ""))


func row_detail_visible(index: int) -> bool:
	if index < 0 or index >= _visible_rows.size():
		return false
	var slot := int(_visible_rows[index].get_meta("events_summary_slot", -1))
	if slot < 0 or slot >= _details.size():
		return false
	return _details[slot].visible


func row_effects(index: int) -> Dictionary:
	if index < 0 or index >= _visible_rows.size():
		return {}
	var entry: Dictionary = _entry_by_button.get(_visible_rows[index], {})
	var effects = entry.get("effects", {})
	if effects is Dictionary:
		return (effects as Dictionary).duplicate(true)
	return {}


func announce_count() -> int:
	return _announce_count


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
	if is_layout_rtl():
		if action == "ui_left":
			action = "ui_right"
		elif action == "ui_right":
			action = "ui_left"
	if has_sort_focus():
		match action:
			"ui_left":
				return cycle_sort(-1)
			"ui_right", "ui_accept":
				return cycle_sort(1)
			"ui_up":
				if _visible_rows.is_empty():
					return false
				_visible_rows[_visible_rows.size() - 1].grab_focus()
				return true
			"ui_down":
				if _copy_button != null and _copy_button.is_visible_in_tree() \
						and not _copy_button.disabled:
					_copy_button.grab_focus()
					return true
				return false
		return false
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
				if _visible_rows.is_empty():
					return false
				_visible_rows[_visible_rows.size() - 1].grab_focus()
				return true
		return false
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
	if has_action_focus():
		_activate_action()
		return true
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
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": _copy_button.accessibility_description if _copy_button != null else "",
		"export": _export_button.accessibility_name if _export_button != null else "",
		"export_desc": _export_button.accessibility_description if _export_button != null else "",
		"sort": _sort_button.accessibility_name if _sort_button != null else "",
		"sort_desc": _sort_button.accessibility_description if _sort_button != null else "",
		"sort_text": _sort_button.text if _sort_button != null else "",
		"sort_mode": _sort_mode,
		"status": _status.accessibility_name if _status != null else "",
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


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _action_bar != null and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible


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


func sort_button() -> Button:
	return _sort_button


func sort_mode() -> String:
	return _sort_mode


func sort_active() -> bool:
	return _sort_mode != SORT_DEFAULT


func sort_text() -> String:
	return _sort_button.text if _sort_button != null else ""


func sort_a11y_name() -> String:
	return str(_sort_button.accessibility_name) if _sort_button != null else ""


func sort_a11y_description() -> String:
	return str(_sort_button.accessibility_description) \
		if _sort_button != null else ""


func has_sort_focus() -> bool:
	return _sort_button != null and _sort_button.visible \
		and _sort_button.has_focus()


func focus_sort() -> bool:
	if _sort_button == null or not _sort_button.is_visible_in_tree() \
			or _sort_button.disabled:
		return false
	_sort_button.grab_focus()
	return _sort_button.has_focus()


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func has_action_focus() -> bool:
	if _sort_button != null and _sort_button.has_focus():
		return true
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func has_control_focus() -> bool:
	return has_row_focus() or has_action_focus()


func focused_action() -> String:
	if _sort_button != null and _sort_button.has_focus():
		return "sort"
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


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


func _switch_action(step: int) -> void:
	var actions: Array = [_sort_button, _copy_button, _export_button]
	var index := 0
	for i in actions.size():
		if actions[i] != null and (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	if actions[next] != null:
		(actions[next] as Button).grab_focus()


func _activate_action() -> void:
	if _sort_button != null and _sort_button.has_focus():
		cycle_sort(1)
	elif _copy_button != null and _copy_button.has_focus():
		copy_events()
	elif _export_button != null and _export_button.has_focus():
		export_events()


func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_events()
		return true
	if has_sort_focus():
		if not shift and not ctrl:
			if code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
				return cycle_sort(1)
			if code == KEY_LEFT:
				return cycle_sort(-1)
			if code == KEY_RIGHT:
				return cycle_sort(1)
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


## Override the export directory for tests; empty restores `user://exports`.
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
	return root.path_join(export_filename())


func _populated() -> bool:
	return bool(_model.get("available", false)) and not bool(_model.get("empty", false)) \
		and not (_model.get("all_rows", []) as Array).is_empty()


func _export_kind_text(kind: String) -> String:
	return _t("base.ui.events.kind.%s" % kind, kind.capitalize())


func _export_state_text(status: String) -> String:
	return _t("base.ui.events.status.%s" % status, status.capitalize())


func export_columns() -> Array:
	return [
		_t("base.ui.events_summary.export.column.kind", "Kind"),
		_t("base.ui.events_summary.export.column.state", "State"),
		_t("base.ui.events_summary.export.column.id", "ID"),
		_t("base.ui.events_summary.export.column.start_day", "Start day"),
		_t("base.ui.events_summary.export.column.end_day", "End day"),
		_t("base.ui.events_summary.export.column.countdown", "Countdown"),
		_t("base.ui.events_summary.export.column.schedule", "Schedule"),
		_t("base.ui.events_summary.export.column.attendance", "Attendance"),
		_t("base.ui.events_summary.export.column.cost", "Cost"),
		_t("base.ui.events_summary.export.column.happiness_per_day", "Happiness/day"),
		_t("base.ui.events_summary.export.column.happiness_total", "Happiness total"),
		_t("base.ui.events_summary.export.column.current_day", "Current day"),
		_t("base.ui.events_summary.export.column.remaining_days", "Remaining days"),
		_t("base.ui.events_summary.export.column.duration_days", "Duration days"),
	]


## Every modeled event in the same deterministic order as the panel
## (active soonest-end first, then upcoming soonest-start), independent of the
## six-row visible cap. Non-state values stay `—` and are never fabricated.
func export_rows() -> Array:
	var rows: Array = []
	if not _populated():
		return rows
	var current_day := maxi(0, _int_field(_model, "day", 0))
	for raw in _model.get("all_rows", []):
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var status := str(item.get("status", "upcoming"))
		var kind := str(item.get("kind", ""))
		var start_day := _int_field(item, "start_day", 0)
		var end_day := _int_field(item, "end_day", start_day + 1)
		var countdown := ""
		if status == "active":
			var left := maxi(1, end_day - current_day)
			countdown = _t("base.ui.events_summary.countdown_active_one", "1 day left") \
				if left == 1 else _t("base.ui.events_summary.countdown_active", "{days} days left", {"days": _fmt_int(left)})
		else:
			var days := maxi(1, start_day - current_day)
			countdown = _t("base.ui.events_summary.countdown_upcoming_one", "in 1 day") \
				if days == 1 else _t("base.ui.events_summary.countdown_upcoming", "in {days} days", {"days": _fmt_int(days)})
		var days_info := _days_effect(item, status, start_day, end_day, current_day)
		var total_days := int(days_info.get("total_days", 1))
		var attendance_value = _finite_nonneg(item, "attendance_total")
		var attendance := NOT_AVAILABLE
		if status == "active" and attendance_value != null:
			attendance = _fmt_int(int(round(float(attendance_value))))
		var cost_value = _finite_nonneg(item, "cost")
		var cost := _format_cost(float(cost_value)) if cost_value != null else NOT_AVAILABLE
		var happiness_value = _finite_nonneg(item, "happiness_per_day")
		var happiness := _fmt_float(float(happiness_value), 2) if happiness_value != null else NOT_AVAILABLE
		var happiness_total_value = _finite_nonneg(item, "happiness_total")
		if happiness_total_value == null and happiness_value != null:
			happiness_total_value = float(happiness_value) * float(total_days)
		var happiness_total := (
			_fmt_float(float(happiness_total_value), 2)
			if happiness_total_value != null else NOT_AVAILABLE
		)
		var current := int(days_info.get("current_day", 0))
		var remaining := int(days_info.get("remaining_days", 0))
		rows.append([
			_export_kind_text(kind),
			_export_state_text(status),
			_fmt_int(_int_field(item, "id", 0)),
			_fmt_int(start_day),
			_fmt_int(end_day),
			countdown,
			str(days_info.get("text", "")),
			attendance,
			cost,
			happiness,
			happiness_total,
			_fmt_int(current) if status == "active" else NOT_AVAILABLE,
			_fmt_int(remaining),
			_fmt_int(total_days),
		])
	return rows


func tsv_escape(value: String) -> String:
	if not (value.contains("\t") or value.contains("\n")
			or value.contains("\r") or value.contains("\"")):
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
	if not _populated():
		return ""
	var summary_line := _t(
		"base.ui.events_summary.export.summary",
		"{title} — {summary}",
		{"title": _title.text, "summary": _summary.text}
	)
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	return "# " + summary_line.replace("\n", " ") + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _populated():
		return false
	if export_rows().size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {"clipboard": false, "written": false, "reason": "headless" if headless else "no_clipboard"}


func copy_events() -> Dictionary:
	_copy_requests += 1
	var result := {"ok": false, "status": "unavailable", "text": "", "rows": 0,
		"clipboard": false, "written": false, "reason": ""}
	if not _populated():
		var missing_status := "unavailable" if not bool(_model.get("available", false)) else "empty"
		result["status"] = missing_status
		result["reason"] = missing_status
		_last_copy_result = result
		_announce(_t(
			"base.ui.events_summary.copy_empty" if missing_status == "empty"
			else "base.ui.events_summary.copy_unavailable",
			"No scheduled events to copy." if missing_status == "empty"
			else "Events unavailable; nothing to copy."
		), "copy")
		return result
	var text := export_text()
	var row_count := export_rows().size()
	result["ok"] = true
	result["rows"] = row_count
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	_last_copy_result = result
	var msg: String = _t(
		"base.ui.events_summary.copied", "Copied {rows} event rows.",
		{"rows": _fmt_int(row_count)}
	) if result["status"] == "copied" else _t(
		"base.ui.events_summary.copy_clipboard_unavailable",
		"Clipboard unavailable; {rows} event rows recorded.",
		{"rows": _fmt_int(row_count)}
	)
	_announce(msg, "copy")
	return result


func export_events(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {"ok": false, "status": "unavailable", "path": "", "file": "",
		"rows": 0, "bytes": 0, "written": false, "text": "", "error": ""}
	if not _populated():
		var missing_status := "unavailable" if not bool(_model.get("available", false)) else "empty"
		result["status"] = missing_status
		result["error"] = missing_status
		_last_export_result = result
		_announce(_t(
			"base.ui.events_summary.export_empty" if missing_status == "empty"
			else "base.ui.events_summary.export_unavailable",
			"No scheduled events to export." if missing_status == "empty"
			else "Events unavailable; nothing to export."
		), "export")
		return result
	var row_count := export_rows().size()
	result["rows"] = row_count
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		_announce(_t("base.ui.events_summary.export_too_large",
			"Event summary too large to export."), "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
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
		_last_export_result = result
		_announce(_t(
			"base.ui.events_summary.export_failed", "Export failed: {reason}.",
			{"reason": fail_reason}
		), "export")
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
	_last_export_result = result
	_announce(_t(
		"base.ui.events_summary.exported", "Exported {rows} event rows to {file}.",
		{"rows": _fmt_int(row_count), "file": abs_path.get_file()}
	), "export")
	return result


func _on_copy_pressed() -> void:
	copy_events()


func _on_export_pressed() -> void:
	export_events()


func _on_sort_pressed() -> void:
	if _sort_button != null and not _sort_button.has_focus() and is_inside_tree():
		_sort_button.grab_focus()
	cycle_sort(1)


## Select a deterministic presentation sort mode (Default / Time / Kind /
## Status). Session-only: never mutates a store, save, or wire payload; rebuilds
## the model so visible rows, a11y text, and Copy/Export share the order, keeps
## focus, and announces the ordered result politely. Returns false when
## unavailable, empty, unknown, or unchanged.
func select_sort(mode: String, announce_change: bool = true) -> bool:
	if not SORT_ORDER.has(mode) or not _populated() or mode == _sort_mode:
		return false
	_sort_mode = mode
	_model = _build_model(_raw_state)
	_signature = _model_signature(_model)
	_render()
	if announce_change:
		_announce(_sort_announcement(), "sort")
	return true


func set_sort_mode(mode: String, announce_change: bool = true) -> bool:
	return select_sort(mode, announce_change)


## Cycle the session-only sort mode by `step` (forward by default).
func cycle_sort(step: int = 1, announce_change: bool = true) -> bool:
	if not _populated() or _sort_button == null:
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	var next := str(SORT_ORDER[posmod(current + step, SORT_ORDER.size())])
	return select_sort(next, announce_change)


## Restore Default (the exact legacy order) without requiring an announcement.
func reset_sort(announce_change: bool = false) -> void:
	if _sort_mode == SORT_DEFAULT:
		_refresh_sort_label()
		return
	_sort_mode = SORT_DEFAULT
	if _populated():
		_model = _build_model(_raw_state)
		_signature = _model_signature(_model)
		_render()
	else:
		_refresh_sort_label()
	if announce_change:
		_announce(_sort_announcement(), "sort")


func _sort_mode_text(mode: String) -> String:
	if SORT_KEYS.has(mode):
		return _t(
			str(SORT_KEYS[mode]),
			str(SORT_FALLBACKS.get(mode, "Default"))
		)
	return _t("base.ui.events_summary.sort.default", "Default")


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var mode_text := _sort_mode_text(_sort_mode)
	_sort_button.text = _clip(_t(
		"base.ui.events_summary.sort.label",
		"Sort: {mode}",
		{"mode": mode_text}
	), A11Y_NAME_LIMIT)
	_sort_button.tooltip_text = _sort_button.text
	_sort_button.accessibility_name = _clip(_t(
		"base.ui.events_summary.sort.a11y_name",
		"Sort events summary: {mode}",
		{"mode": mode_text}
	), A11Y_NAME_LIMIT)
	_sort_button.accessibility_description = _clip(_t(
		"base.ui.events_summary.sort.desc",
		"Press Enter, Space, A, Left, or Right to change the event summary sort order."
	), A11Y_DESCRIPTION_LIMIT)


func _sort_announcement() -> String:
	var mode_text := _sort_mode_text(_sort_mode)
	var count: int = (_model.get("all_rows", []) as Array).size()
	return _t(
		"base.ui.events_summary.sort.announce",
		"Sorted by {mode}. {count} events.",
		{"mode": mode_text, "count": _fmt_int(count)}
	)


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_STATUS_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_DESCRIPTION_LIMIT)
		_status.accessibility_description = _clip(_status_text, A11Y_DESCRIPTION_LIMIT)


func _make_action_button(label: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = label
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "events_action", _render_action_button.bind(button))
	_render_action_button(button)
	button.accessibility_name = label
	button.accessibility_description = label
	return button


## Re-resolve one action button preset from the active mode. Split so a replay
## never rewrites the role registry it is iterating.
func _render_action_button(button: Button) -> void:
	var styles := Design.button_styles(Design.BUTTON_SECONDARY)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(Design.BUTTON_SECONDARY)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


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
	if state.is_empty() or not (state.get("ok", false) is bool) \
			or not bool(state.get("ok", false)):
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
	var all_rows: Array = _order_rows(active_rows + upcoming_rows)
	var visible: Array = all_rows.slice(0, MAX_ROWS)
	return {
		"status": "ok",
		"available": true,
		"empty": all_rows.is_empty(),
		"day": maxi(0, _int_field(state, "day", 0)),
		"active_count": active_rows.size(),
		"upcoming_count": upcoming_rows.size(),
		"rows": visible,
		"all_rows": all_rows,
		"total": all_rows.size(),
		"overflow": maxi(0, all_rows.size() - visible.size()),
	}


func _valid_row(row: Dictionary) -> bool:
	var raw_kind = row.get("kind", null)
	if not (raw_kind is String):
		return false
	if str(raw_kind).is_empty():
		return false
	var id_value = _finite_number(row, "id")
	var start_value = _finite_number(row, "start_day")
	var end_value = _finite_number(row, "end_day")
	if id_value == null or start_value == null or end_value == null:
		return false
	var event_id := float(id_value)
	var start_day := float(start_value)
	var end_day := float(end_value)
	if event_id < 0.0 or event_id > 1.0e9 or event_id != floorf(event_id):
		return false
	if start_day < 0.0 or start_day > 1.0e9 or start_day != floorf(start_day):
		return false
	if end_day <= start_day or end_day > 1.0e9 or end_day != floorf(end_day):
		return false
	return true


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


## Order the modeled rows for the active presentation sort mode. Default keeps
## the exact legacy active-then-upcoming order; every other mode is a total
## order with start_day / end_day / id / original-sequence tie-breakers.
func _order_rows(rows: Array) -> Array:
	if _sort_mode == SORT_DEFAULT:
		return rows.duplicate()
	var indexed: Array = []
	for index in rows.size():
		indexed.append({"row": rows[index], "seq": index})
	indexed.sort_custom(_sort_entry_before)
	var ordered: Array = []
	for entry in indexed:
		ordered.append((entry as Dictionary).get("row"))
	return ordered


func _sort_entry_before(a: Dictionary, b: Dictionary) -> bool:
	var result := _compare_sort_rows(
		(a.get("row", {}) as Dictionary), (b.get("row", {}) as Dictionary)
	)
	if result != 0:
		return result < 0
	return int(a.get("seq", 0)) < int(b.get("seq", 0))


func _compare_sort_rows(a: Dictionary, b: Dictionary) -> int:
	match _sort_mode:
		SORT_TIME:
			return _row_time_compare(a, b)
		SORT_KIND:
			var a_kind := str(a.get("kind", ""))
			var b_kind := str(b.get("kind", ""))
			var a_rank := _token_rank(SORT_KIND_ORDER, a_kind)
			var b_rank := _token_rank(SORT_KIND_ORDER, b_kind)
			if a_rank != b_rank:
				return -1 if a_rank < b_rank else 1
			if a_kind != b_kind:
				return -1 if a_kind < b_kind else 1
			return _row_time_compare(a, b)
		SORT_STATUS:
			var a_status := str(a.get("status", ""))
			var b_status := str(b.get("status", ""))
			var a_status_rank := _token_rank(SORT_STATUS_ORDER, a_status)
			var b_status_rank := _token_rank(SORT_STATUS_ORDER, b_status)
			if a_status_rank != b_status_rank:
				return -1 if a_status_rank < b_status_rank else 1
			if a_status != b_status:
				return -1 if a_status < b_status else 1
			return _row_time_compare(a, b)
	return _row_time_compare(a, b)


func _row_time_compare(a: Dictionary, b: Dictionary) -> int:
	var a_start := int(a.get("start_day", 0))
	var b_start := int(b.get("start_day", 0))
	if a_start != b_start:
		return -1 if a_start < b_start else 1
	var a_end := int(a.get("end_day", 0))
	var b_end := int(b.get("end_day", 0))
	if a_end != b_end:
		return -1 if a_end < b_end else 1
	var a_id := int(a.get("id", -1))
	var b_id := int(b.get("id", -1))
	if a_id != b_id:
		return -1 if a_id < b_id else 1
	return 0


func _token_rank(order: Array, token: String) -> int:
	var index := order.find(token)
	return index if index >= 0 else order.size()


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
			parts.append("%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
				str(entry.get("id", "")),
				str(entry.get("kind", "")),
				str(entry.get("status", "")),
				str(entry.get("start_day", "")),
				str(entry.get("end_day", "")),
				str(entry.get("duration_days", "")),
				str(entry.get("cost", "")),
				str(entry.get("happiness_per_day", "")),
				str(entry.get("happiness_total", "")),
				str(entry.get("attendance_total", "")),
				str(entry.get("remaining_days", "")),
				str(entry.get("days_elapsed", "")),
				str(entry.get("active", "")),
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
		var block := _slots[index]
		var detail := _details[index]
		if index < entries.size():
			var entry: Dictionary = entries[index]
			block.visible = true
			button.visible = true
			button.focus_mode = Control.FOCUS_ALL
			button.disabled = false
			button.text = str(entry.get("text", ""))
			var detail_text := str(entry.get("detail", ""))
			detail.text = detail_text
			detail.visible = not detail_text.is_empty()
			detail.accessibility_name = _clip(detail_text, A11Y_NAME_LIMIT)
			detail.accessibility_description = _clip(
				detail_text, A11Y_DESCRIPTION_LIMIT
			)
			_visible_rows.append(button)
			_entry_by_button[button] = entry
			_a11y_names[slot] = _clip(button.text, A11Y_NAME_LIMIT)
			_a11y_base_descriptions[slot] = _clip(
				str(entry.get("description", "")), A11Y_DESCRIPTION_LIMIT
			)
			button.accessibility_name = _a11y_names[slot]
			_update_row_tooltip(index)
		else:
			if button.has_focus():
				button.release_focus()
			block.visible = false
			button.visible = false
			button.focus_mode = Control.FOCUS_NONE
			button.text = ""
			detail.text = ""
			detail.visible = false
			detail.accessibility_name = ""
			detail.accessibility_description = ""
			_a11y_names[slot] = ""
			_a11y_descriptions[slot] = ""
			_a11y_base_descriptions[slot] = ""
			button.accessibility_name = ""
			button.accessibility_description = ""
			button.tooltip_text = ""
			button.set_meta("events_summary_truncated", false)
	var populated := available and not empty
	if _action_bar != null:
		_action_bar.visible = populated
	if _sort_button != null:
		_sort_button.disabled = not populated
	if _copy_button != null:
		_copy_button.disabled = not populated
	if _export_button != null:
		_export_button.disabled = not populated
	if not populated and has_action_focus():
		if _sort_button != null:
			_sort_button.release_focus()
		if _copy_button != null:
			_copy_button.release_focus()
		if _export_button != null:
			_export_button.release_focus()
	_wire_focus_ring()
	_wire_action_neighbors()
	if had_focus and not _visible_rows.is_empty():
		var target := 0
		if previous_focus_event >= 0:
			for visible_index in _visible_rows.size():
				if row_event_id(visible_index) == previous_focus_event:
					target = visible_index
					break
		_visible_rows[target].grab_focus()


## Rows sit in the pinned dashboard column, so long event text clips. When the
## row text does not fit, expose it as the hover tooltip and as the bounded
## screen-reader description; fitting rows restore their semantic hint.
func _update_row_tooltip(index: int) -> void:
	if index < 0 or index >= _rows.size():
		return
	var button := _rows[index]
	var slot := int(button.get_meta("events_summary_slot", index))
	if not button.visible:
		button.tooltip_text = ""
		button.set_meta("events_summary_truncated", false)
		return
	var truncated := UiTruncation.is_truncated(button, button.text)
	button.set_meta("events_summary_truncated", truncated)
	if truncated:
		button.tooltip_text = button.text
		_a11y_descriptions[slot] = UiTruncation.bounded(button.text)
	else:
		button.tooltip_text = ""
		_a11y_descriptions[slot] = str(_a11y_base_descriptions.get(slot, ""))
	button.accessibility_description = str(_a11y_descriptions[slot])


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
	var start_day := _int_field(item, "start_day", 0)
	var end_day := _int_field(item, "end_day", start_day + 1)
	var day_text := _day_text(start_day, end_day)
	var current_day := _int_field(_model, "day", 0)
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
	var effects := _effect_summary(item, countdown, status, start_day, end_day, current_day)
	var detail := str(effects.get("text", ""))
	var hint := _t(
		"base.ui.events_summary.a11y.row_hint",
		"Opens the events calendar."
	)
	var description := detail + " " + hint if not detail.is_empty() else hint
	return {
		"placeholder": false,
		"event_id": int(item.get("id", -1)),
		"kind": kind,
		"status": status,
		"text": text,
		"detail": detail,
		"effects": effects,
		"description": description,
	}


func _effect_text(item: Dictionary) -> String:
	var value = _finite_nonneg(item, "happiness_per_day")
	if value == null:
		return NOT_AVAILABLE
	return _t(
		"base.ui.events_summary.effect",
		"+{happiness} happiness/day",
		{"happiness": _fmt_float(float(value), 2)}
	)


func _effect_summary(
	item: Dictionary,
	countdown: String,
	status: String,
	start_day: int,
	end_day: int,
	current_day: int
) -> Dictionary:
	var days := _days_effect(item, status, start_day, end_day, current_day)
	var total_days := int(days.get("total_days", 1))
	var attendance_raw = _finite_nonneg(item, "attendance_total")
	var attendance_available := status == "active" and attendance_raw != null
	var attendance := NOT_AVAILABLE
	if attendance_available:
		attendance = _fmt_int(int(round(float(attendance_raw))))
	var cost_raw = _finite_nonneg(item, "cost")
	var cost_available := cost_raw != null
	var cost := _format_cost(float(cost_raw)) if cost_available else NOT_AVAILABLE
	var happiness_raw = _finite_nonneg(item, "happiness_per_day")
	var happiness_available := happiness_raw != null
	var happiness := NOT_AVAILABLE
	if happiness_available:
		happiness = _t(
			"base.ui.events_summary.effects.happiness_value",
			"+{happiness}/day",
			{"happiness": _fmt_float(float(happiness_raw), 2)}
		)
	var happiness_total_raw = _finite_nonneg(item, "happiness_total")
	if happiness_total_raw == null and happiness_available:
		happiness_total_raw = float(happiness_raw) * float(total_days)
	var detail := _t(
		"base.ui.events_summary.effects",
		"{days} · Attendance: {attendance} · Cost: {cost} · Happiness: {happiness} · {countdown}",
		{
			"days": str(days.get("text", "")),
			"attendance": attendance,
			"cost": cost,
			"happiness": happiness,
			"countdown": countdown,
		}
	)
	return {
		"text": detail,
		"days": str(days.get("text", "")),
		"total_days": total_days,
		"current_day": int(days.get("current_day", 0)),
		"remaining_days": int(days.get("remaining_days", 0)),
		"attendance": attendance,
		"attendance_available": attendance_available,
		"attendance_recorded": (
			int(round(float(attendance_raw))) if attendance_available else -1
		),
		"cost": cost,
		"cost_available": cost_available,
		"cost_amount": float(cost_raw) if cost_available else -1.0,
		"happiness": happiness,
		"happiness_available": happiness_available,
		"happiness_per_day": float(happiness_raw) if happiness_available else -1.0,
		"happiness_total": (
			float(happiness_total_raw) if happiness_total_raw != null else -1.0
		),
		"countdown": countdown,
	}


func _days_effect(
	item: Dictionary,
	status: String,
	start_day: int,
	end_day: int,
	current_day: int
) -> Dictionary:
	var total_days := maxi(1, end_day - start_day)
	var duration_raw = _finite_number(item, "duration_days")
	if duration_raw != null:
		var duration := int(round(float(duration_raw)))
		if duration > 0:
			total_days = duration
	if status == "active":
		var day_number := 0
		var elapsed_raw = _finite_number(item, "days_elapsed")
		if elapsed_raw != null and float(elapsed_raw) >= 0.0:
			day_number = int(floor(float(elapsed_raw))) + 1
		else:
			day_number = current_day - start_day + 1
		day_number = clampi(day_number, 1, total_days)
		var remaining := maxi(1, end_day - current_day)
		return {
			"text": _t(
				"base.ui.events_summary.effects.days_active",
				"Day {current}/{total}",
				{
					"current": _fmt_int(day_number),
					"total": _fmt_int(total_days),
				}
			),
			"total_days": total_days,
			"current_day": day_number,
			"remaining_days": remaining,
		}
	return {
		"text": _t(
			"base.ui.events_summary.effects.days_upcoming",
			"total {total} days",
			{"total": _fmt_int(total_days)}
		),
		"total_days": total_days,
		"current_day": 0,
		"remaining_days": total_days,
	}


func _format_cost(value: float) -> String:
	if is_equal_approx(value, roundf(value)):
		return _fmt_int(roundi(value))
	return _fmt_float(value, 2)


func _finite_nonneg(item: Dictionary, key: String):
	var value = _finite_number(item, key)
	if value == null or float(value) < 0.0:
		return null
	return value


func _finite_number(item: Dictionary, key: String):
	if not item.has(key):
		return null
	var raw = item.get(key, null)
	if not (raw is int or raw is float):
		return null
	var value := float(raw)
	if not is_finite(value):
		return null
	return value


func _int_field(item: Dictionary, key: String, fallback: int) -> int:
	var value = _finite_number(item, key)
	if value == null:
		return fallback
	return int(round(clampf(float(value), -2.0e9, 2.0e9)))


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
	if _copy_button != null:
		_copy_button.text = _t("base.ui.events_summary.copy", "Copy")
		_copy_button.accessibility_name = _clip(_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(_t(
			"base.ui.events_summary.copy_desc", "Copy events summary as TSV."), A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t("base.ui.events_summary.export", "Export TSV")
		_export_button.accessibility_name = _clip(_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(_t(
			"base.ui.events_summary.export_desc", "Save events summary as a TSV file."), A11Y_DESCRIPTION_LIMIT)
	_refresh_sort_label()
	if _status != null and not _status_text.is_empty():
		_status.accessibility_name = _clip(_status_text, A11Y_DESCRIPTION_LIMIT)
		_status.accessibility_description = _clip(_status_text, A11Y_DESCRIPTION_LIMIT)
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


func _announce(message: String, kind: String = "summary") -> void:
	_set_status(message)
	_last_announcement = _clip(message, A11Y_DESCRIPTION_LIMIT)
	_last_announcement_kind = kind
	if _live == null:
		return
	_announce_count += 1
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


func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	var actions: Array = []
	if _sort_button != null:
		actions.append(_sort_button)
	actions.append(_copy_button)
	actions.append(_export_button)
	for index in actions.size():
		var button: Button = actions[index]
		var previous: Button = actions[
			(index - 1 + actions.size()) % actions.size()]
		var next: Button = actions[(index + 1) % actions.size()]
		button.focus_neighbor_left = (
			next.get_path() if is_layout_rtl() else previous.get_path())
		button.focus_neighbor_right = (
			previous.get_path() if is_layout_rtl() else next.get_path())
	if _visible_rows.is_empty():
		for button in actions:
			button.focus_neighbor_top = button.get_path()
			button.focus_neighbor_bottom = button.get_path()
		return
	var last_row := _visible_rows[_visible_rows.size() - 1]
	var first_row := _visible_rows[0]
	for button in actions:
		button.focus_neighbor_top = last_row.get_path()
		button.focus_neighbor_bottom = first_row.get_path()
	if _sort_button != null:
		_sort_button.focus_neighbor_bottom = _copy_button.get_path()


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
