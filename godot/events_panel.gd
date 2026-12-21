extends Control

## Read-only city events calendar with schedule, cancel, and location actions.
##
## The panel renders one `events_state` payload plus the session's completed
## rows (the bridge keeps only a completed count). It never calls the bridge
## itself: the host world owns scheduling, cancelling, location picking, ticks,
## and saves, and connects to `schedule_requested` / `cancel_requested`.
## Presentation only: the panel owns focus, the gold focus ring, accessibility
## names, and a zero-alpha polite live region.
##
## Kind filter:
##   - a focusable All / Festival / Market / Fair chip bar shows deterministic
##     counts derived from every modeled row (upcoming, active, and session
##     completed rows), is session-only, and resets to All on open;
##   - filtering preserves the explicit upcoming / active / completed status
##     groups and the chronological start_day / end_day / id order within each
##     group, keeps the existing status/kind text and Cancel actions, and
##     distinguishes a true empty calendar from a filter no-match;
##   - chips join the focus ring (Tab/arrows move, Left/Right cycle chips and
##     mirror in RTL, Enter/Space/A activates), rows and actions stay
##     focusable, and hiding the focused row moves focus to a valid ring
##     control; refresh keeps the active filter and focused control.
##
## Sort:
##   - a focusable **Sort** control (between the kind chips and the rows)
##     cycles deterministic, session-only, presentation-only modes Default,
##     Time, Kind, Status, and Name; it resets to Default on open and never
##     mutates a store, save, wire payload, or checksum;
##   - Default preserves the exact existing model order (upcoming, active,
##     completed groups, each by start_day / end_day / id); Time sorts by
##     start_day / end_day / id; Kind and Status sort by canonical token order
##     (`festival`, `market`, `fair` and `upcoming`, `active`, `completed`)
##     independent of locale; Name sorts raw event name ascending
##     (case-insensitive, unnamed last); every mode ends with explicit
##     start_day / end_day / id / original-sequence tie-breakers;
##   - visible rows are the kind filter applied to the ordered set, filter
##     counts stay global, and Copy/Export always cover the full modeled set in
##     the active deterministic sort order (Default keeps the exact legacy
##     calendar/model order and bytes).
##
## Location picking:
##   - the target defaults to the city centre (X 0, Z 0) and stays there until
##     the player picks another cell; scheduling reads `target_cell()`;
##   - activating the focusable **Pick location** control arms map picking,
##     hides the modal, and shows a compact prompt; the world handles the
##     terrain click and calls `pick_location(x, z)`, which validates finite
##     coordinates within ±1,000,000 m, snaps to a whole-metre cell, updates the
##     visible X/Z target, restores the modal, and returns focus to the picker;
##   - while armed, arrows/D-pad nudge the world cursor, Enter/A/Space confirms
##     the cursor cell, and Esc/B/right-click cancels without changing the
##     target and restores focus to the picker;
##   - invalid or out-of-range picks are refused with a localized status and
##     live-region message while picking remains armed.
##
## Keyboard: Tab / arrows move the action ring, Enter/Space activates, Esc or
## B closes. Pad: D-pad moves, A activates, B closes. While closed the root
## stays in the tree (so the live region is always available) and its modal
## child is hidden with pointer input ignored; photo mode hides the whole
## panel through the world's HUD item list.
##
## Copy / Export TSV:
##   - focusable **Copy** and **Export TSV** actions appear only while the
##     calendar is open with modeled event data, join the gold focus ring
##     after rows, switch with Left/Right while focused, and activate on
##     Enter/Space/A or click; Ctrl+C copies while the calendar owns input;
##   - both export the FULL modeled set (upcoming, active, and session
##     completed) in deterministic calendar/model order independent of the
##     kind filter, scroll, or any display cap, with locale-labeled headers,
##     `—` + explicit reason for unavailable/missing fields, and a trailing
##     newline; TSV escaping matches the other dashboard exporters;
##   - Export writes atomically via a sibling `.tmp` + rename to
##     `user://exports/events.tsv` under injected test dir/bounds, caps at
##     1,024 rows / 1 MiB, overwrites deterministically, and refuses
##     closed/empty/unavailable/oversized/IO failures without mutating state.

signal schedule_requested(kind: String)
signal cancel_requested(id: int)
signal location_pick_requested
signal location_pick_cancelled
signal location_nudge_requested(dx: int, dz: int)
signal location_confirm_requested
signal closed

const WorldI18n = preload("res://world_i18n.gd")

const EVENT_KINDS: Array[String] = ["festival", "market", "fair"]
const STATUS_ORDER: Array[String] = ["upcoming", "active", "completed"]
const FILTER_ALL := "all"
const FILTER_ORDER: Array[String] = [FILTER_ALL, "festival", "market", "fair"]
const SORT_DEFAULT := "default"
const SORT_TIME := "time"
const SORT_KIND := "kind"
const SORT_STATUS := "status"
const SORT_NAME := "name"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_TIME, SORT_KIND, SORT_STATUS, SORT_NAME,
]
const SORT_KEYS := {
	"default": "base.ui.events.sort.default",
	"time": "base.ui.events.sort.time",
	"kind": "base.ui.events.sort.kind",
	"status": "base.ui.events.sort.status",
	"name": "base.ui.events.sort.name",
}
const SORT_FALLBACKS := {
	"default": "Default",
	"time": "Time",
	"kind": "Kind",
	"status": "Status",
	"name": "Name",
}
const A11Y_LIVE_POLITE := 1
const A11Y_DESC_MAX := 120
const A11Y_STATUS_LIMIT := 160
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "events.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
## Mirrors `core_city::placement::MAX_WORLD_COORD_M`; the bridge validates the
## same finite parser range in `event_schedule_at`.
const EVENT_CELL_LIMIT_M := 1000000.0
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
var _row_buttons: Dictionary = {}
var _filter_bar: HBoxContainer
var _filter_group: ButtonGroup
var _filter_buttons: Dictionary = {}
var _filter_mode := FILTER_ALL
var _filter_counts: Dictionary = {}
var _sort_bar: HBoxContainer
var _sort_button: Button
var _sort_mode := SORT_DEFAULT
var _all_row_count := 0
var _no_match := false
var _target_x := 0.0
var _target_z := 0.0
var _location_custom := false
var _picking_location := false
var _status_text := ""
var _status_is_error := false
var _focus_index := 0
var _model: Dictionary = {}
var _all_model_rows: Array = []
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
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
var _location_box: HBoxContainer
var _location_label: Label
var _pick_button: Button
var _pick_banner: PanelContainer
var _pick_prompt: Label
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
	if not visibility_changed.is_connected(_sync_action_bar):
		visibility_changed.connect(_sync_action_bar)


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

	_filter_bar = HBoxContainer.new()
	_filter_bar.name = "KindFilter"
	_filter_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	_filter_bar.add_theme_constant_override("separation", 6)
	_filter_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_filter_bar)
	_filter_group = ButtonGroup.new()
	for mode in FILTER_ORDER:
		var chip := _make_button("Filter_%s" % mode)
		chip.toggle_mode = true
		chip.button_group = _filter_group
		chip.custom_minimum_size = Vector2(88.0, 30.0)
		chip.mouse_filter = Control.MOUSE_FILTER_STOP
		chip.pressed.connect(_on_filter_pressed.bind(mode))
		chip.focus_entered.connect(_on_filter_focus_entered.bind(mode))
		_filter_bar.add_child(chip)
		_filter_buttons[mode] = chip
		_style_filter_chip(chip, false)

	_sort_bar = HBoxContainer.new()
	_sort_bar.name = "SortBar"
	_sort_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	_sort_bar.add_theme_constant_override("separation", 6)
	_sort_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_sort_bar)
	_sort_button = _make_action_button("Sort: Default", "EventsSort")
	_sort_button.pressed.connect(_on_sort_pressed)
	_sort_bar.add_child(_sort_button)

	_location_box = HBoxContainer.new()
	_location_box.name = "Location"
	_location_box.add_theme_constant_override("separation", 8)
	column.add_child(_location_box)

	_location_label = Label.new()
	_location_label.name = "LocationLabel"
	_location_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_location_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_location_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_location_label.add_theme_font_size_override("font_size", 13)
	_location_label.add_theme_color_override("font_color", Color(0.98, 0.86, 0.55))
	_location_box.add_child(_location_label)

	_pick_button = _make_button("PickLocation")
	_pick_button.custom_minimum_size = Vector2(138.0, 32.0)
	_pick_button.pressed.connect(_on_pick_location_pressed)
	_location_box.add_child(_pick_button)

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

	_action_bar = HBoxContainer.new()
	_action_bar.name = "EventsActions"
	_action_bar.add_theme_constant_override("separation", 8)
	_action_bar.visible = false
	column.add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "EventsCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "EventsExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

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

	_pick_banner = PanelContainer.new()
	_pick_banner.name = "PickBanner"
	_pick_banner.anchor_left = 0.5
	_pick_banner.anchor_right = 0.5
	_pick_banner.offset_left = -340.0
	_pick_banner.offset_right = 340.0
	_pick_banner.offset_top = 28.0
	_pick_banner.offset_bottom = 92.0
	_pick_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pick_banner.focus_mode = Control.FOCUS_NONE
	_pick_banner.visible = false
	var banner_style := StyleBoxFlat.new()
	banner_style.bg_color = Color(0.07, 0.09, 0.12, 0.95)
	banner_style.border_color = Color(0.98, 0.78, 0.25, 0.85)
	banner_style.set_border_width_all(1)
	banner_style.set_corner_radius_all(8)
	banner_style.set_content_margin_all(10)
	_pick_banner.add_theme_stylebox_override("panel", banner_style)
	add_child(_pick_banner)

	_pick_prompt = Label.new()
	_pick_prompt.name = "PickPrompt"
	_pick_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pick_prompt.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_pick_prompt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_pick_prompt.add_theme_font_size_override("font_size", 14)
	_pick_prompt.add_theme_color_override("font_color", Color(0.98, 0.86, 0.55))
	_pick_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pick_prompt.focus_mode = Control.FOCUS_NONE
	_pick_banner.add_child(_pick_prompt)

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


func _make_action_button(label: String, node_name: String) -> Button:
	var button := _make_button(node_name)
	button.text = label
	button.custom_minimum_size = Vector2(150.0, 32.0)
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.add_theme_color_override("font_color", Color(0.88, 0.91, 0.95))
	button.add_theme_color_override("font_focus_color", Color(0.98, 0.86, 0.55))
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.55))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.1, 0.13, 0.17, 0.72)
	normal.border_color = Color(0.35, 0.42, 0.5, 0.8)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(4)
	normal.set_content_margin_all(4)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.16, 0.2, 0.25, 0.85)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.7)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _make_action_focus_ring())
	return button


func _make_action_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.08, 0.1, 0.14, 0.86)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.85)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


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
		"base.ui.events.hint",
		"Arrows/Tab move · Left/Right filter/sort · Enter/A activates · Esc/B closes"
	)
	_hint.accessibility_name = _hint.text
	_hint.accessibility_description = _bounded(_hint.text)
	if _filter_bar != null:
		var group_text := _bounded(_t(
			"base.ui.events.filter.a11y_group", "Filter events by kind"
		))
		_filter_bar.accessibility_name = group_text
		_filter_bar.accessibility_description = group_text
	if _copy_button != null:
		_copy_button.text = _t("base.ui.events.copy", "Copy")
		_copy_button.accessibility_name = _bounded(_copy_button.text)
		_copy_button.accessibility_description = _bounded(_t(
			"base.ui.events.copy_desc", "Copy all scheduled events as TSV."
		))
	if _export_button != null:
		_export_button.text = _t("base.ui.events.export", "Export TSV")
		_export_button.accessibility_name = _bounded(_export_button.text)
		_export_button.accessibility_description = _bounded(_t(
			"base.ui.events.export_desc",
			"Export all scheduled events as a TSV file."
		))
	_apply_filter_controls()
	_refresh_sort_label()
	accessibility_name = _t("base.ui.events.a11y.title", "Events calendar")
	accessibility_description = description
	_panel.accessibility_name = accessibility_name
	_panel.accessibility_description = description
	if _last_announcement.is_empty():
		_a11y.accessibility_name = _bounded(_t("base.ui.events.a11y.live", "Event announcements"))
	_a11y.accessibility_description = _bounded(
		_t("base.ui.events.a11y.live", "Event announcements")
	)
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	if _pick_button != null:
		_pick_button.text = _t("base.ui.events.pick_location", "Pick location")
		_pick_button.accessibility_name = _bounded(_pick_button.text)
		_pick_button.accessibility_description = _bounded(_t(
			"base.ui.events.pick_location_desc",
			"Choose the event cell. Click the world or use arrows and Enter; Esc cancels."
		))
	if _pick_prompt != null:
		_pick_prompt.text = _t(
			"base.ui.events.pick_prompt",
			"Pick event location: click the world · Enter/A confirms · Esc/B cancels"
		)
		_pick_prompt.accessibility_name = _bounded(_pick_prompt.text)
		_pick_prompt.accessibility_description = _bounded(_pick_prompt.text)
	_refresh_location_text()


func _refresh_location_text() -> void:
	if _location_label == null:
		return
	var text := _t(
		"base.ui.events.location_picked",
		"Target: X {x}, Z {z}",
		{"x": _int(roundi(_target_x)), "z": _int(roundi(_target_z))}
	)
	if not _location_custom:
		text = _t(
			"base.ui.events.location_city_centre",
			"Target: City centre · X {x}, Z {z}",
			{"x": _int(0), "z": _int(0)}
		)
	_location_label.text = text
	_location_label.accessibility_name = _bounded(text)
	_location_label.accessibility_description = _bounded(text)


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
	_picking_location = false
	_status_text = ""
	_status_is_error = false
	_filter_mode = FILTER_ALL
	_sort_mode = SORT_DEFAULT
	_no_match = false
	_modal.visible = true
	_pick_banner.visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	_apply_labels()
	_render(true)
	focus_action("pick_location")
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
	_picking_location = false
	_modal.visible = false
	_pick_banner.visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_release_panel_focus()
	_sync_action_bar()
	_render(true)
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
	_model = model
	_all_model_rows = model.get("all_rows", [])
	_all_row_count = int(model.get("total_rows", 0))
	_no_match = bool(model.get("no_match", false))
	_filter_counts = (model.get("counts", {}) as Dictionary).duplicate(true)
	if rebuild:
		var focused_id := focused_action_id() if _open and not _picking_location else ""
		_signature = signature
		_apply_filter_controls()
		_rebuild_rows_and_actions(model)
		_sync_action_bar()
		if _open and not _picking_location:
			var restored := focused_id != "" and focus_action(focused_id)
			if not restored:
				if focused_id.begins_with("row:") or focused_id.begins_with("cancel:"):
					_focus_filter_fallback()
				else:
					var ring_fallback := _focusable_ids()
					if not ring_fallback.is_empty():
						focus_action(str(ring_fallback[0]))
	else:
		_rows = model["rows"]
		_apply_filter_controls()
		_sync_action_bar()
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

	var all_rows: Array = []
	var counts: Dictionary = {FILTER_ALL: 0}
	for kind in EVENT_KINDS:
		counts[kind] = 0
	for status in STATUS_ORDER:
		var source_key := "upcoming" if status == "upcoming" else status
		if status == "completed":
			source_key = "completed"
		var list = _state.get(source_key, [])
		if not (list is Array):
			continue
		var status_rows: Array = []
		for row in list:
			if row is Dictionary:
				status_rows.append(_make_row(row, status, kinds_by))
		status_rows.sort_custom(_row_before)
		for row in status_rows:
			all_rows.append(row)
			counts[FILTER_ALL] = int(counts[FILTER_ALL]) + 1
			var row_kind := str((row as Dictionary).get("kind", ""))
			if counts.has(row_kind):
				counts[row_kind] = int(counts[row_kind]) + 1

	var ordered_all := _order_rows(all_rows)
	var rows: Array = []
	for row in ordered_all:
		if _row_matches_filter(row):
			rows.append(row)

	var completed_total := int(_state.get("completed_events", 0))
	if completed_total < 0:
		completed_total = 0
	var active_event := str(_state.get("active_event", ""))
	var active_id := int(_state.get("active_event_id", 0))
	return {
		"rows": rows,
		"all_rows": ordered_all,
		"total_rows": all_rows.size(),
		"filtered_rows": rows.size(),
		"counts": counts,
		"filter_mode": _filter_mode,
		"sort_mode": _sort_mode,
		"no_match": not all_rows.is_empty() and rows.is_empty(),
		"kinds": kinds_model,
		"active_event": active_event,
		"active_event_id": active_id,
		"completed_total": completed_total,
		"day": int(_state.get("day", 0)),
	}


func _row_before(a: Dictionary, b: Dictionary) -> bool:
	var a_start := int(a.get("start_day", 0))
	var b_start := int(b.get("start_day", 0))
	if a_start != b_start:
		return a_start < b_start
	var a_end := int(a.get("end_day", 0))
	var b_end := int(b.get("end_day", 0))
	if a_end != b_end:
		return a_end < b_end
	return int(a.get("id", -1)) < int(b.get("id", -1))


## Order rows for the active presentation sort mode. Default returns the exact
## input (legacy calendar/model) order; every other mode is a total order with
## start_day / end_day / id / original-sequence tie-breakers.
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
			var a_rank := _kind_rank(a_kind)
			var b_rank := _kind_rank(b_kind)
			if a_rank != b_rank:
				return -1 if a_rank < b_rank else 1
			if a_kind != b_kind:
				return -1 if a_kind < b_kind else 1
			return _row_time_compare(a, b)
		SORT_STATUS:
			var a_status := str(a.get("status", ""))
			var b_status := str(b.get("status", ""))
			var a_rank := _status_rank(a_status)
			var b_rank := _status_rank(b_status)
			if a_rank != b_rank:
				return -1 if a_rank < b_rank else 1
			if a_status != b_status:
				return -1 if a_status < b_status else 1
			return _row_time_compare(a, b)
		SORT_NAME:
			var a_name := _row_event_name(a)
			var b_name := _row_event_name(b)
			var a_lower := a_name.to_lower()
			var b_lower := b_name.to_lower()
			var a_empty := a_lower.is_empty()
			var b_empty := b_lower.is_empty()
			if a_empty != b_empty:
				return 1 if a_empty else -1
			if a_lower != b_lower:
				return -1 if a_lower < b_lower else 1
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


func _kind_rank(kind: String) -> int:
	var index := EVENT_KINDS.find(kind)
	return index if index >= 0 else EVENT_KINDS.size()


func _status_rank(status: String) -> int:
	var index := STATUS_ORDER.find(status)
	return index if index >= 0 else STATUS_ORDER.size()


func _row_event_name(row: Dictionary) -> String:
	var raw = row.get("raw", {})
	if not (raw is Dictionary):
		return ""
	for key in ["name", "event_name"]:
		var value = (raw as Dictionary).get(key, null)
		if value is String:
			var text := str(value).strip_edges()
			if not text.is_empty():
				return text
	return ""


func _row_matches_filter(row: Dictionary) -> bool:
	if _filter_mode == FILTER_ALL:
		return true
	return str(row.get("kind", "")) == _filter_mode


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
		"raw": row.duplicate(true),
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
	parts.append("filter|%s" % _filter_mode)
	parts.append("sort|%s" % _sort_mode)
	var counts: Dictionary = model.get("counts", {})
	for mode in FILTER_ORDER:
		parts.append("count|%s|%s" % [mode, str(counts.get(mode, 0))])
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
	for row in model.get("all_rows", []):
		parts.append("%s|%s|%s|%s|%s|%s|%s|%s" % [
			str(row.get("id", "")),
			str(row.get("kind", "")),
			str(row.get("status", "")),
			str(row.get("start_day", "")),
			str(row.get("end_day", "")),
			str(row.get("cost_text", "")),
			str(row.get("text", "")),
			_row_event_name(row),
		])
	parts.append(str(model.get("active_event", "")))
	return "\n".join(parts)


func _rebuild_rows_and_actions(model: Dictionary) -> void:
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.free()
	_cancel_buttons.clear()
	_row_buttons.clear()
	_action_ids.clear()
	_action_controls.clear()

	_action_ids.append("pick_location")
	_action_controls["pick_location"] = _pick_button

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

	for mode in FILTER_ORDER:
		var chip := filter_button(mode)
		if chip == null:
			continue
		var filter_id := "filter:%s" % mode
		_action_ids.append(filter_id)
		_action_controls[filter_id] = chip

	_action_ids.append("sort")
	_action_controls["sort"] = _sort_button

	_rows = model.get("rows", [])
	for row in _rows:
		var row_id_int := int(row.get("id", -1))
		var line := HBoxContainer.new()
		line.name = "Row_%s_%d" % [str(row.get("status", "")), row_id_int]
		line.add_theme_constant_override("separation", 8)
		line.accessibility_name = _bounded(str(row.get("text", "")))
		line.accessibility_description = _bounded(str(row.get("text", "")))
		var row_button := _make_row_button(row, row_id_int)
		row_button.pressed.connect(_on_row_pressed.bind(row_id_int))
		line.add_child(row_button)
		_row_buttons[row_id_int] = row_button
		var row_action_id := "row:%d" % row_id_int
		_action_controls[row_action_id] = row_button
		_action_ids.append(row_action_id)
		if str(row.get("status", "")) == "upcoming":
			var cancel := _make_button("Cancel_%d" % row_id_int)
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
			cancel.pressed.connect(_on_cancel_pressed.bind(row_id_int))
			line.add_child(cancel)
			var action_id := "cancel:%d" % row_id_int
			_cancel_buttons[row_id_int] = cancel
			_action_controls[action_id] = cancel
			_action_ids.append(action_id)
		_rows_box.add_child(line)

	if _actions_available():
		for pair in [["copy", _copy_button], ["export", _export_button]]:
			var action_id := str(pair[0])
			_action_ids.append(action_id)
			_action_controls[action_id] = pair[1]

	var close_id := "close"
	_action_ids.append(close_id)
	_action_controls[close_id] = _close_button


func _state_ok() -> bool:
	return bool(_state.get("ok", true))


func _actions_available() -> bool:
	return _open and not _picking_location and is_inside_tree() 		and is_visible_in_tree() and _state_ok() 		and not _all_model_rows.is_empty()


func _sync_action_bar() -> void:
	var available := _actions_available()
	if _action_bar != null:
		_action_bar.visible = available
	for button in [_copy_button, _export_button]:
		if button == null:
			continue
		button.visible = available
		button.disabled = not available
	if not available:
		if _copy_button != null and _copy_button.has_focus():
			_copy_button.release_focus()
		if _export_button != null and _export_button.has_focus():
			_export_button.release_focus()
	_wire_action_neighbors()


func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	_copy_button.focus_neighbor_left = _export_button.get_path()
	_copy_button.focus_neighbor_right = _export_button.get_path()
	_export_button.focus_neighbor_left = _copy_button.get_path()
	_export_button.focus_neighbor_right = _copy_button.get_path()
	var prior: Control = _pick_button
	for id in _action_ids:
		if id == "copy":
			break
		var control = _action_controls.get(id, null)
		if control != null and is_instance_valid(control):
			prior = control as Control
	var next: Control = _close_button
	_copy_button.focus_neighbor_top = prior.get_path()
	_export_button.focus_neighbor_top = prior.get_path()
	_copy_button.focus_neighbor_bottom = next.get_path()
	_export_button.focus_neighbor_bottom = next.get_path()
	if _sort_button != null:
		var before: Control = _pick_button
		var after: Control = _close_button
		var passed := false
		for id in _action_ids:
			if id == "sort":
				passed = true
				continue
			var control = _action_controls.get(id, null)
			if control == null or not is_instance_valid(control):
				continue
			if not passed:
				before = control as Control
			elif after == _close_button:
				after = control as Control
				if id != "close":
					break
		_sort_button.focus_neighbor_left = _sort_button.get_path()
		_sort_button.focus_neighbor_right = _sort_button.get_path()
		_sort_button.focus_neighbor_top = before.get_path()
		_sort_button.focus_neighbor_bottom = after.get_path()


func _make_row_button(row: Dictionary, row_id: int) -> Button:
	var button := _make_button("RowButton_%d" % row_id)
	button.text = str(row.get("text", ""))
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.clip_text = true
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.tooltip_text = button.text
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0.0, 30.0)
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_color_override("font_color", Color(0.9, 0.93, 0.97))
	button.add_theme_color_override("font_focus_color", Color(0.98, 0.86, 0.55))
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	button.accessibility_name = _bounded(button.text)
	button.accessibility_description = _bounded(button.text)
	return button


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
		var text := _empty_text()
		_empty_label.text = text
		_empty_label.accessibility_name = _bounded(text)
		_empty_label.accessibility_description = _bounded(text)


func _empty_text() -> String:
	if _all_row_count == 0:
		return _t("base.ui.events.empty", "No events scheduled.")
	return _t("base.ui.events.no_match", "No events match this filter.")


func _list_count(status: String) -> int:
	var list = _state.get(status, [])
	return (list as Array).size() if list is Array else 0


# --- input and focus -------------------------------------------------------

func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not _open:
		return false
	if ctrl and not shift and code == KEY_C and not _picking_location:
		copy_events()
		return true
	if _picking_location:
		match code:
			KEY_ESCAPE, KEY_B:
				cancel_location_pick()
				return true
			KEY_UP:
				location_nudge_requested.emit(0, -1)
				return true
			KEY_DOWN:
				location_nudge_requested.emit(0, 1)
				return true
			KEY_LEFT:
				location_nudge_requested.emit(-1, 0)
				return true
			KEY_RIGHT:
				location_nudge_requested.emit(1, 0)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				location_confirm_requested.emit()
				return true
			KEY_A:
				if not ctrl:
					location_confirm_requested.emit()
					return true
			KEY_TAB, KEY_HOME, KEY_END:
				return true
		return false
	if has_sort_focus():
		if not shift and not ctrl:
			if code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
				return cycle_sort(1)
			if code == KEY_LEFT:
				return _cycle_sort_focus(-1)
			if code == KEY_RIGHT:
				return _cycle_sort_focus(1)
	if has_action_focus():
		if not shift and not ctrl:
			if code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
				return _activate_focused()
			if code == KEY_LEFT:
				_switch_action(-1)
				return true
			if code == KEY_RIGHT:
				_switch_action(1)
				return true
	if code == KEY_A and not ctrl:
		return _activate_focused()
	match code:
		KEY_ESCAPE, KEY_B:
			close()
			return true
		KEY_TAB:
			return _move_focus(-1 if shift else 1)
		KEY_UP:
			return _move_focus(-1)
		KEY_DOWN:
			return _move_focus(1)
		KEY_LEFT:
			if _is_filter_focus():
				return _cycle_filter_focus(-1)
			return _move_focus(-1)
		KEY_RIGHT:
			if _is_filter_focus():
				return _cycle_filter_focus(1)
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
	if _picking_location:
		match action:
			"ui_up":
				location_nudge_requested.emit(0, -1)
				return true
			"ui_down":
				location_nudge_requested.emit(0, 1)
				return true
			"ui_left":
				location_nudge_requested.emit(-1, 0)
				return true
			"ui_right":
				location_nudge_requested.emit(1, 0)
				return true
			"ui_accept":
				location_confirm_requested.emit()
				return true
			"ui_cancel":
				cancel_location_pick()
				return true
		return false
	if has_sort_focus():
		if action == "ui_left":
			return _cycle_sort_focus(-1)
		if action == "ui_right":
			return _cycle_sort_focus(1)
		if action == "ui_accept":
			return cycle_sort(1)
	if has_action_focus():
		if action == "ui_left":
			_switch_action(-1)
			return true
		if action == "ui_right":
			_switch_action(1)
			return true
	match action:
		"ui_up":
			return _move_focus(-1)
		"ui_down":
			return _move_focus(1)
		"ui_left":
			if _is_filter_focus():
				return _cycle_filter_focus(-1)
			return _move_focus(-1)
		"ui_right":
			if _is_filter_focus():
				return _cycle_filter_focus(1)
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
	if id == "pick_location":
		return _begin_location_pick()
	if id == "sort":
		return cycle_sort(1)
	if id == "copy":
		copy_events()
		return true
	if id == "export":
		export_events()
		return true
	if id == "close":
		return close()
	if id.begins_with("filter:"):
		return select_filter(id.substr("filter:".length()))
	if id.begins_with("schedule:"):
		schedule_requested.emit(id.substr("schedule:".length()))
		return true
	if id.begins_with("cancel:"):
		cancel_requested.emit(int(id.substr("cancel:".length())))
		return true
	if id.begins_with("row:"):
		var row_id := int(id.substr("row:".length()))
		for row in _rows:
			if int((row as Dictionary).get("id", -1)) == row_id:
				announce(_bounded(str((row as Dictionary).get("text", ""))), "row")
				return true
		return false
	return false


func _on_pick_location_pressed() -> void:
	_activate_action("pick_location")


func _on_schedule_pressed(kind: String) -> void:
	_activate_action("schedule:%s" % kind)


func _on_cancel_pressed(id: int) -> void:
	_activate_action("cancel:%d" % id)


func _on_row_pressed(id: int) -> void:
	_activate_action("row:%d" % id)


func _on_filter_pressed(mode: String) -> void:
	if not _open:
		return
	if select_filter(mode) and filter_button(_filter_mode) != null:
		focus_action("filter:%s" % _filter_mode)


func _on_filter_focus_entered(mode: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	var chip := filter_button(mode)
	if chip != null:
		_announce(_bounded(str(chip.accessibility_name)), "focus")


func _on_sort_pressed() -> void:
	if not _open:
		return
	if _sort_button != null and not _sort_button.has_focus() and is_inside_tree():
		_sort_button.grab_focus()
	cycle_sort(1)


func _on_close_pressed() -> void:
	close()


func _on_copy_pressed() -> void:
	if not _open:
		return
	copy_events()


func _on_export_pressed() -> void:
	if not _open:
		return
	export_events()


func _switch_action(step: int) -> bool:
	if not _actions_available():
		return false
	var actions: Array = [_copy_button, _export_button]
	var index := 0
	for i in actions.size():
		if (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	return focus_action("copy" if next == 0 else "export")


func _cycle_filter_focus(step: int) -> bool:
	if not _is_filter_focus():
		return false
	var direction := -step if is_layout_rtl() else step
	var focused_mode := focused_filter_mode()
	var current := maxi(0, FILTER_ORDER.find(focused_mode))
	var next := str(FILTER_ORDER[posmod(current + direction, FILTER_ORDER.size())])
	return select_filter(next)


func _cycle_sort_focus(step: int) -> bool:
	if not _is_sort_focus():
		return false
	var direction := -step if is_layout_rtl() else step
	return cycle_sort(direction)


func _is_sort_focus() -> bool:
	return _open and focused_action_id() == "sort"


func _is_filter_focus() -> bool:
	return _open and focused_action_id().begins_with("filter:")


func focused_filter_mode() -> String:
	var id := focused_action_id()
	if id.begins_with("filter:"):
		return id.substr("filter:".length())
	return _filter_mode


func _announce_filter_result() -> void:
	var label := _filter_label(_filter_mode)
	if _all_row_count == 0:
		_announce(_empty_text(), "filter")
		return
	if _rows.is_empty():
		_announce(_t(
			"base.ui.events.filtered_none",
			"Filter {label}: no matching events.",
			{"label": label}
		), "filter")
		return
	_announce(_t(
		"base.ui.events.filtered",
		"Filter {label}: {count} events.",
		{"label": label, "count": _int(_rows.size())}
	), "filter")


## Select a kind filter chip (All / Festival / Market / Fair). The choice is
## session-only, stays on the selected chip when a chip was focused, and
## announces the filtered result politely. Returns false when closed or the
## mode is unknown.
func select_filter(mode: String) -> bool:
	if not _open or not FILTER_ORDER.has(mode):
		return false
	var previous_id := focused_action_id()
	var keep_filter_focus := previous_id.begins_with("filter:")
	_filter_mode = mode
	_render(true)
	var still_valid := previous_id != "" and _action_ids.has(previous_id)
	if keep_filter_focus or (previous_id != "" and not still_valid):
		if filter_button(_filter_mode) != null:
			focus_action("filter:%s" % _filter_mode)
	_announce_filter_result()
	return true


## Select a deterministic presentation sort mode (Default / Time / Kind /
## Status / Name). Session-only: never mutates a store, save, or wire payload;
## keeps the focused control (or the Sort button when it was focused) and
## announces the ordered result politely. Returns false when closed or unknown.
func select_sort(mode: String, announce_change: bool = true) -> bool:
	if not _open or not SORT_ORDER.has(mode):
		return false
	var previous_id := focused_action_id()
	var keep_sort_focus := previous_id == "sort"
	_sort_mode = mode
	_render(true)
	var still_valid := previous_id != "" and _action_ids.has(previous_id)
	if keep_sort_focus or (previous_id != "" and not still_valid):
		if _sort_button != null:
			focus_action("sort")
	if announce_change:
		_announce(_sort_announcement(), "sort")
	return true


func set_sort_mode(mode: String, announce_change: bool = true) -> bool:
	return select_sort(mode, announce_change)


## Cycle the session-only sort mode by `step` (forward by default).
func cycle_sort(step: int = 1, announce_change: bool = true) -> bool:
	if not _open or _sort_button == null:
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	var next := str(SORT_ORDER[posmod(current + step, SORT_ORDER.size())])
	return select_sort(next, announce_change)


func reset_sort(announce_change: bool = false) -> bool:
	if not _open:
		_sort_mode = SORT_DEFAULT
		_refresh_sort_label()
		return true
	return select_sort(SORT_DEFAULT, announce_change)


func _sort_mode_text(mode: String) -> String:
	if SORT_KEYS.has(mode):
		return _t(
			str(SORT_KEYS[mode]),
			str(SORT_FALLBACKS.get(mode, "Default"))
		)
	return _t("base.ui.events.sort.default", "Default")


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var mode_text := _sort_mode_text(_sort_mode)
	_sort_button.text = _bounded(_t(
		"base.ui.events.sort.label",
		"Sort: {mode}",
		{"mode": mode_text}
	))
	_sort_button.tooltip_text = _sort_button.text
	_sort_button.accessibility_name = _bounded(_t(
		"base.ui.events.sort.a11y_name",
		"Sort events: {mode}",
		{"mode": mode_text}
	))
	_sort_button.accessibility_description = _bounded(_t(
		"base.ui.events.sort.desc",
		"Press Enter, Space, A, Left, or Right to change the event sort order."
	))


func _sort_announcement() -> String:
	var mode_text := _sort_mode_text(_sort_mode)
	if _all_row_count == 0 or _rows.is_empty():
		return _t(
			"base.ui.events.sort.announce_empty",
			"Sorted by {mode}. No events.",
			{"mode": mode_text}
		)
	return _t(
		"base.ui.events.sort.announce",
		"Sorted by {mode}. {count} events.",
		{"mode": mode_text, "count": _int(_rows.size())}
	)


func _focus_filter_fallback() -> void:
	if _filter_mode != FILTER_ALL and filter_button(_filter_mode) != null:
		focus_action("filter:%s" % _filter_mode)
		return
	var ring := _focusable_ids()
	if not ring.is_empty():
		focus_action(str(ring[0]))


func _filter_label(mode: String) -> String:
	if mode == FILTER_ALL:
		return _t("base.ui.events.filter.label.all", "All")
	return _kind_text(mode)


func _filter_chip_text(mode: String) -> String:
	var label := _filter_label(mode)
	var count := _int(int(_filter_counts.get(mode, 0)))
	return _t(
		"base.ui.events.filter_chip",
		"{label} ({count})",
		{"label": label, "count": count}
	)


func _filter_a11y_name(mode: String) -> String:
	var label := _filter_label(mode)
	var count := _int(int(_filter_counts.get(mode, 0)))
	return _bounded(_t(
		"base.ui.events.filter_a11y",
		"{label}: {count} events",
		{"label": label, "count": count}
	))


func _filter_a11y_description(mode: String) -> String:
	match mode:
		"festival":
			return _bounded(_t(
				"base.ui.events.filter_desc.festival", "Show festival events."
			))
		"market":
			return _bounded(_t(
				"base.ui.events.filter_desc.market", "Show market events."
			))
		"fair":
			return _bounded(_t(
				"base.ui.events.filter_desc.fair", "Show fair events."
			))
	return _bounded(_t(
		"base.ui.events.filter_desc.all", "Show all events."
	))


func _apply_filter_controls() -> void:
	for mode in FILTER_ORDER:
		var chip := filter_button(mode)
		if chip == null:
			continue
		chip.text = _filter_chip_text(mode)
		chip.accessibility_name = _filter_a11y_name(mode)
		chip.accessibility_description = _filter_a11y_description(mode)
		chip.tooltip_text = chip.text
	_sync_filter_buttons()


func _sync_filter_buttons() -> void:
	for mode in FILTER_ORDER:
		var chip := filter_button(mode)
		if chip == null:
			continue
		chip.set_pressed_no_signal(mode == _filter_mode)
		_style_filter_chip(chip, mode == _filter_mode)


func _style_filter_chip(chip: Button, selected: bool) -> void:
	chip.add_theme_font_size_override("font_size", 12)
	chip.add_theme_color_override(
		"font_color",
		Color(0.98, 0.86, 0.50) if selected else Color(0.90, 0.93, 0.97)
	)
	chip.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	chip.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	chip.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.18, 0.16, 0.11, 0.96) if selected \
		else Color(0.09, 0.12, 0.16, 0.92)
	normal.border_color = Color(0.98, 0.78, 0.25, 0.85) if selected \
		else Color(0.30, 0.36, 0.44, 0.7)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(5)
	normal.set_content_margin_all(5)
	chip.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.15, 0.18, 0.22, 0.96)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.85)
	chip.add_theme_stylebox_override("hover", hover)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.18, 0.16, 0.11, 0.96)
	pressed.border_color = Color(0.98, 0.78, 0.25, 0.9)
	chip.add_theme_stylebox_override("pressed", pressed)


# --- location picking ------------------------------------------------------

func _begin_location_pick() -> bool:
	if not _open or _picking_location:
		return false
	_picking_location = true
	_modal.visible = false
	_pick_banner.visible = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_release_panel_focus()
	_sync_action_bar()
	var text := _t(
		"base.ui.events.pick_started_announce",
		"Pick event location. Click the world or press Enter; Esc cancels."
	)
	set_status(text, false)
	announce(text, "location_pick")
	location_pick_requested.emit()
	return true


## Validate and commit a picked world cell. Invalid or out-of-range coordinates
## are refused with localized feedback and leave picking armed.
func pick_location(x: float, z: float) -> bool:
	if not _open or not _picking_location:
		return false
	if not is_finite(x) or not is_finite(z) \
			or absf(x) > EVENT_CELL_LIMIT_M or absf(z) > EVENT_CELL_LIMIT_M:
		var error_text := _t(
			"base.ui.events.location_invalid",
			"Location unavailable: outside the world bounds."
		)
		set_status(error_text, true)
		announce(error_text, "location_error")
		return false
	_target_x = roundf(x)
	_target_z = roundf(z)
	_location_custom = true
	_finish_location_pick()
	var text := _t(
		"base.ui.events.location_picked_announce",
		"Event location set to X {x}, Z {z}.",
		{"x": _int(roundi(_target_x)), "z": _int(roundi(_target_z))}
	)
	set_status(text, false)
	announce(text, "location_pick")
	return true


func cancel_location_pick() -> bool:
	if not _picking_location:
		return false
	_finish_location_pick()
	var text := _t(
		"base.ui.events.location_pick_cancelled_announce",
		"Location picking cancelled."
	)
	set_status(text, false)
	announce(text, "location_pick_cancel")
	location_pick_cancelled.emit()
	return true


func _finish_location_pick() -> void:
	_picking_location = false
	_modal.visible = _open
	_pick_banner.visible = false
	if _open:
		mouse_filter = Control.MOUSE_FILTER_STOP
	_refresh_location_text()
	_sync_action_bar()
	if _open:
		focus_action("pick_location")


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


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _actions_available() and _action_bar != null and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible \
		and _copy_button.is_visible_in_tree() and _export_button.is_visible_in_tree()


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


func focus_copy() -> bool:
	if not _actions_available() or _copy_button == null \
			or not _copy_button.is_visible_in_tree() or _copy_button.disabled:
		return false
	return focus_action("copy")


func focus_export() -> bool:
	if not _actions_available() or _export_button == null \
			or not _export_button.is_visible_in_tree() or _export_button.disabled:
		return false
	return focus_action("export")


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


func _missing_status() -> String:
	if not _open or _picking_location or not is_visible_in_tree():
		return "closed"
	if not _state_ok():
		return "unavailable"
	if _all_model_rows.is_empty():
		return "empty"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "closed":
		return _t(
			"base.ui.events.copy_closed" if is_copy
			else "base.ui.events.export_closed",
			"Events calendar closed; nothing to copy." if is_copy
			else "Events calendar closed; nothing to export."
		)
	if status == "unavailable":
		return _t(
			"base.ui.events.copy_unavailable" if is_copy
			else "base.ui.events.export_unavailable",
			"Events unavailable; nothing to copy." if is_copy
			else "Events unavailable; nothing to export."
		)
	return _t(
		"base.ui.events.copy_empty" if is_copy
		else "base.ui.events.export_empty",
		"No scheduled events to copy." if is_copy
		else "No scheduled events to export."
	)


func export_columns() -> Array:
	return [
		_t("base.ui.events.export.column.id", "ID"),
		_t("base.ui.events.export.column.kind", "Kind"),
		_t("base.ui.events.export.column.name", "Name"),
		_t("base.ui.events.export.column.kind_label", "Kind label"),
		_t("base.ui.events.export.column.status", "Status"),
		_t("base.ui.events.export.column.state", "State"),
		_t("base.ui.events.export.column.schedule", "Schedule"),
		_t("base.ui.events.export.column.start_day", "Start day"),
		_t("base.ui.events.export.column.end_day", "End day"),
		_t("base.ui.events.export.column.last_day", "Last day"),
		_t("base.ui.events.export.column.duration_days", "Duration days"),
		_t("base.ui.events.export.column.days_elapsed", "Days elapsed"),
		_t("base.ui.events.export.column.days_remaining", "Days remaining"),
		_t("base.ui.events.export.column.countdown", "Countdown"),
		_t("base.ui.events.export.column.x", "X"),
		_t("base.ui.events.export.column.z", "Z"),
		_t("base.ui.events.export.column.target", "Target"),
		_t("base.ui.events.export.column.attendance", "Attendance"),
		_t("base.ui.events.export.column.expected", "Expected attendance"),
		_t("base.ui.events.export.column.cost", "Cost"),
		_t("base.ui.events.export.column.happiness_per_day", "Happiness/day"),
		_t("base.ui.events.export.column.happiness_total", "Happiness total"),
		_t("base.ui.events.export.column.summary", "Summary"),
		_t("base.ui.events.export.column.effects", "Effects/description"),
		_t("base.ui.events.export.column.missing", "Missing"),
	]


## Every modeled calendar event (upcoming, active, session completed) in the
## same deterministic calendar/model order as the panel, independent of the
## active kind filter, scroll position, or any display cap. Absent, invalid, or
## negative fields stay `—` and their explicit localized reasons join Missing.
func export_rows() -> Array:
	var rows: Array = []
	if not _state_ok() or _all_model_rows.is_empty():
		return rows
	var current_day := int(_model.get("day", 0))
	for raw_entry in _all_model_rows:
		if not (raw_entry is Dictionary):
			continue
		var row: Dictionary = raw_entry
		var raw = row.get("raw", {})
		var fields: Dictionary = {}
		if raw is Dictionary:
			fields = raw
		rows.append(_export_row(row, fields, current_day))
	return rows


func _export_row(row: Dictionary, raw: Dictionary, current_day: int) -> Array:
	var missing: Array = []
	var status := str(row.get("status", ""))
	var status_cell := NOT_AVAILABLE
	if not status.is_empty():
		status_cell = status
	else:
		_add_missing(missing, _export_reason("status", "Status unavailable"))
	var state_cell := NOT_AVAILABLE
	if not status.is_empty():
		state_cell = _status_name(status)
	else:
		_add_missing(missing, _export_reason("state", "State unavailable"))

	var id_value = _export_int(raw, "id", 0)
	var id_cell := NOT_AVAILABLE
	if id_value != null:
		id_cell = _int(int(id_value))
	else:
		_add_missing(missing, _export_reason("id", "ID unavailable"))

	var kind_cell := NOT_AVAILABLE
	var kind_text := ""
	var raw_kind = raw.get("kind", null)
	if raw_kind is String and not str(raw_kind).strip_edges().is_empty():
		kind_cell = str(raw_kind).strip_edges()
		kind_text = _kind_text(kind_cell)
	else:
		_add_missing(missing, _export_reason("kind", "Kind unavailable"))
	var kind_label_cell := NOT_AVAILABLE
	if not kind_text.is_empty():
		kind_label_cell = kind_text
	else:
		_add_missing(missing, _export_reason("kind_label", "Localized kind unavailable"))

	var name_cell := NOT_AVAILABLE
	var raw_name = raw.get("name", raw.get("event_name", null))
	if raw_name is String and not str(raw_name).strip_edges().is_empty():
		name_cell = str(raw_name).strip_edges()
	elif not kind_text.is_empty():
		name_cell = kind_text
	else:
		_add_missing(missing, _export_reason("name", "Event name unavailable"))

	var start_value = _export_int(raw, "start_day", 0)
	var start_cell := NOT_AVAILABLE
	if start_value != null:
		start_cell = _int(int(start_value))
	else:
		_add_missing(missing, _export_reason("start_day", "Start day unavailable"))
	var end_value = _export_int(raw, "end_day", 0)
	var end_valid := end_value != null \
		and (start_value == null or int(end_value) > int(start_value))
	var end_cell := NOT_AVAILABLE
	if end_valid:
		end_cell = _int(int(end_value))
	else:
		_add_missing(missing, _export_reason("end_day", "End day unavailable"))

	var schedule_cell := NOT_AVAILABLE
	var last_cell := NOT_AVAILABLE
	if start_value != null and end_valid:
		schedule_cell = _day_text(int(start_value), int(end_value))
		last_cell = _int(int(end_value) - 1)
	else:
		_add_missing(missing, _export_reason("schedule", "Schedule unavailable"))
		if not end_valid:
			_add_missing(missing, _export_reason("last_day", "Last day unavailable"))
		if start_value == null:
			_add_missing(missing, _export_reason("last_day", "Last day unavailable"))

	var duration_value = _export_int(raw, "duration_days", 1)
	if duration_value == null and start_value != null and end_valid:
		duration_value = int(end_value) - int(start_value)
	var duration_cell := NOT_AVAILABLE
	if duration_value != null:
		duration_cell = _int(int(duration_value))
	else:
		_add_missing(missing, _export_reason("duration_days", "Duration unavailable"))

	var elapsed_value = _export_int(raw, "days_elapsed", 0)
	var elapsed_cell := NOT_AVAILABLE
	if elapsed_value != null:
		elapsed_cell = _int(int(elapsed_value))
	else:
		_add_missing(missing, _export_reason("days_elapsed", "Days elapsed unavailable"))

	var remaining_value = _export_int(raw, "remaining_days", 0)
	if remaining_value == null and duration_value != null and elapsed_value != null:
		remaining_value = maxi(0, int(duration_value) - int(elapsed_value))
	elif remaining_value == null and status == "upcoming" and duration_value != null:
		remaining_value = int(duration_value)
	var remaining_cell := NOT_AVAILABLE
	if remaining_value != null:
		remaining_cell = _int(int(remaining_value))
	else:
		_add_missing(missing, _export_reason("days_remaining", "Days remaining unavailable"))

	var countdown_cell := NOT_AVAILABLE
	match status:
		"completed":
			_add_missing(missing, _export_reason("completed", "Event completed"))
		"active":
			var left_days = -1
			if end_valid:
				left_days = maxi(1, int(end_value) - current_day)
			elif remaining_value != null and int(remaining_value) > 0:
				left_days = int(remaining_value)
			if left_days > 0:
				countdown_cell = _t(
					"base.ui.events.export.countdown_active_one", "1 day left"
				) if left_days == 1 else _t(
					"base.ui.events.export.countdown_active",
					"{days} days left",
					{"days": _int(left_days)}
				)
			else:
				_add_missing(missing, _export_reason("countdown", "Countdown unavailable"))
		"upcoming":
			if start_value != null:
				var wait_days := maxi(1, int(start_value) - current_day)
				countdown_cell = _t(
					"base.ui.events.export.countdown_upcoming_one", "in 1 day"
				) if wait_days == 1 else _t(
					"base.ui.events.export.countdown_upcoming",
					"in {days} days",
					{"days": _int(wait_days)}
				)
			else:
				_add_missing(missing, _export_reason("countdown", "Countdown unavailable"))
		_:
			_add_missing(missing, _export_reason("countdown", "Countdown unavailable"))

	var location = _export_location(raw)
	var x_cell := NOT_AVAILABLE
	var z_cell := NOT_AVAILABLE
	var target_cell := NOT_AVAILABLE
	if location != null:
		x_cell = _format_coord(float(location[0]))
		z_cell = _format_coord(float(location[1]))
		target_cell = _t(
			"base.ui.events.export.target", "X {x}, Z {z}",
			{"x": x_cell, "z": z_cell}
		)
	else:
		_add_missing(missing, _export_reason("location", "Location unavailable"))

	var attendance_cell := NOT_AVAILABLE
	if status == "upcoming":
		_add_missing(missing, _export_reason(
			"attendance_pending", "Attendance pending: event has not started"
		))
	elif status == "active" or status == "completed":
		var attendance_value = _finite_nonneg(raw, "attendance_total")
		if attendance_value == null:
			_add_missing(missing, _export_reason("attendance", "Attendance unavailable"))
		else:
			attendance_cell = _int(int(round(float(attendance_value))))
	else:
		_add_missing(missing, _export_reason("attendance", "Attendance unavailable"))

	var expected_value = _first_nonneg(
		raw, ["expected_attendance", "expected_total", "expected"]
	)
	var expected_cell := NOT_AVAILABLE
	if expected_value != null:
		expected_cell = _format_coord(float(expected_value))
	else:
		_add_missing(missing, _export_reason(
			"expected", "Expected attendance not modeled"
		))

	var cost_value = _finite_nonneg(raw, "cost")
	var cost_cell := NOT_AVAILABLE
	if cost_value != null:
		cost_cell = _format_cost(float(cost_value))
	else:
		_add_missing(missing, _export_reason("cost", "Cost unavailable"))

	var happiness_value = _finite_nonneg(raw, "happiness_per_day")
	var happiness_cell := NOT_AVAILABLE
	if happiness_value != null:
		happiness_cell = _float(float(happiness_value), 2)
	else:
		_add_missing(missing, _export_reason(
			"happiness_per_day", "Happiness per day unavailable"
		))
	var total_value = _finite_nonneg(raw, "happiness_total")
	if total_value == null and happiness_value != null and duration_value != null:
		total_value = float(happiness_value) * float(duration_value)
	var total_cell := NOT_AVAILABLE
	if total_value != null:
		total_cell = _float(float(total_value), 2)
	else:
		_add_missing(missing, _export_reason(
			"happiness_total", "Happiness total unavailable"
		))

	var summary_cell := NOT_AVAILABLE
	var summary_text := str(row.get("text", "")).strip_edges()
	if not summary_text.is_empty():
		summary_cell = summary_text
	else:
		_add_missing(missing, _export_reason("summary", "Summary unavailable"))

	var effects_text := _format_effects(raw)
	var effects_cell := NOT_AVAILABLE
	if not effects_text.is_empty():
		effects_cell = effects_text
	else:
		_add_missing(missing, _export_reason(
			"effects", "Effects or description not modeled"
		))

	var missing_cell := "; ".join(PackedStringArray(missing))
	return [
		id_cell, kind_cell, name_cell, kind_label_cell, status_cell, state_cell,
		schedule_cell, start_cell, end_cell, last_cell, duration_cell,
		elapsed_cell, remaining_cell, countdown_cell, x_cell, z_cell, target_cell,
		attendance_cell, expected_cell, cost_cell, happiness_cell, total_cell,
		summary_cell, effects_cell, missing_cell,
	]


func _export_reason(key: String, fallback: String) -> String:
	return _t("base.ui.events.export.reason.%s" % key, fallback)


func _add_missing(missing: Array, reason: String) -> void:
	if reason.is_empty() or missing.has(reason):
		return
	missing.append(reason)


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


func _finite_nonneg(item: Dictionary, key: String):
	var value = _finite_number(item, key)
	if value == null or float(value) < 0.0:
		return null
	return value


func _first_nonneg(item: Dictionary, keys: Array):
	for key in keys:
		var value = _finite_nonneg(item, key)
		if value != null:
			return value
	return null


func _export_int(item: Dictionary, key: String, min_value: int = 0):
	var value = _finite_number(item, key)
	if value == null:
		return null
	var number := float(value)
	if number < float(min_value) or number != floorf(number):
		return null
	return int(number)


func _export_location(raw: Dictionary):
	var x_value = _finite_number(raw, "x")
	var z_value = _finite_number(raw, "z")
	if x_value != null and z_value != null:
		return [float(x_value), float(z_value)]
	for key in ["cell", "target", "location"]:
		if raw.has(key):
			var point = _export_point(raw.get(key))
			if point != null:
				return point
	return null


func _export_point(value):
	if value is Array and (value as Array).size() >= 2:
		var x_v = _value_number((value as Array)[0])
		var z_v = _value_number((value as Array)[1])
		if x_v != null and z_v != null:
			return [float(x_v), float(z_v)]
	elif value is Dictionary:
		var x_v = _finite_number(value as Dictionary, "x")
		var z_v = _finite_number(value as Dictionary, "z")
		if x_v != null and z_v != null:
			return [float(x_v), float(z_v)]
	elif typeof(value) == TYPE_VECTOR2:
		var vector: Vector2 = value
		if is_finite(vector.x) and is_finite(vector.y):
			return [vector.x, vector.y]
	return null


func _value_number(value):
	if not (value is int or value is float):
		return null
	var number := float(value)
	if not is_finite(number):
		return null
	return number


func _format_effects(raw: Dictionary) -> String:
	for key in ["effects", "effect", "description", "desc"]:
		if not raw.has(key):
			continue
		var text := _format_modeled_value(raw.get(key)).strip_edges()
		if not text.is_empty():
			return text
	return ""


func _format_modeled_value(value) -> String:
	if value is String:
		return str(value).strip_edges()
	if value is Array:
		var parts: PackedStringArray = PackedStringArray()
		for entry in (value as Array):
			var text := _format_modeled_value(entry)
			if not text.is_empty():
				parts.append(text)
		return " · ".join(parts)
	if value is Dictionary:
		var keys: Array = (value as Dictionary).keys()
		keys.sort_custom(func(a, b): return str(a) < str(b))
		var parts: PackedStringArray = PackedStringArray()
		for key in keys:
			var text := _format_modeled_value((value as Dictionary).get(key))
			if text.is_empty():
				continue
			parts.append("%s: %s" % [str(key), text])
		return "; ".join(parts)
	if value == null:
		return ""
	if value is bool:
		return "true" if bool(value) else "false"
	return str(value).strip_edges()


func _format_cost(value: float) -> String:
	if is_equal_approx(value, roundf(value)):
		return _int(roundi(value))
	return _float(value, 2)


func _format_coord(value: float) -> String:
	if is_equal_approx(value, roundf(value)):
		return _int(roundi(value))
	return _float(value, 2)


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
	if not _state_ok() or _all_model_rows.is_empty():
		return ""
	var title_text := _title.text if _title != null else ""
	var summary_text := _summary.text if _summary != null else ""
	var summary_line := _t(
		"base.ui.events.export.summary", "{title} — {summary}",
		{"title": title_text, "summary": summary_text}
	)
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	return "# " + summary_line.replace("\n", " ") + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _state_ok() or _all_model_rows.is_empty():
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


func _set_export_status(text: String, kind: String) -> void:
	set_status(text, false)
	announce(text, kind)


func copy_events() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false, "status": "closed", "text": "", "rows": 0,
		"clipboard": false, "written": false, "reason": "",
	}
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = missing_status
		_last_copy_result = result
		var missing_msg := _missing_message(missing_status, "copy")
		_set_export_status(missing_msg, "copy")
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
	var msg: String
	if result["status"] == "copied":
		msg = _t(
			"base.ui.events.copied", "Copied {rows} event rows.",
			{"rows": _int(row_count)}
		)
	else:
		msg = _t(
			"base.ui.events.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} event rows recorded.",
			{"rows": _int(row_count)}
		)
	_set_export_status(msg, "copy")
	return result


func export_events(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false, "status": "closed", "path": "", "file": "",
		"rows": 0, "bytes": 0, "written": false, "text": "", "error": "",
	}
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = missing_status
		_last_export_result = result
		var missing_msg := _missing_message(missing_status, "export")
		_set_export_status(missing_msg, "export")
		return result
	var row_count := export_rows().size()
	result["rows"] = row_count
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		_set_export_status(_t(
			"base.ui.events.export_too_large",
			"Events calendar too large to export."
		), "export")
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
		_last_export_result = result
		_set_export_status(_t(
			"base.ui.events.export_failed", "Export failed: {reason}.",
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
	_set_export_status(_t(
		"base.ui.events.exported", "Exported {rows} event rows to {file}.",
		{"rows": _int(row_count), "file": abs_path.get_file()}
	), "export")
	return result


# --- announcements and status ---------------------------------------------

func set_status(text: String, is_error: bool = false) -> void:
	_status_text = _clip_to(text, A11Y_STATUS_LIMIT)
	_status_is_error = is_error
	_update_status_label()


func announce(text: String, kind: String = "info") -> void:
	var message := text.strip_edges()
	if message.is_empty():
		return
	var bounded := _bounded(message)
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.text = bounded
		_a11y.accessibility_name = bounded
		_a11y.accessibility_description = bounded
	_last_announcement = bounded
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


func is_picking_location() -> bool:
	return _picking_location


func target_cell() -> Vector2:
	return Vector2(_target_x, _target_z)


func location_is_city_centre() -> bool:
	return not _location_custom


func location_text() -> String:
	return _location_label.text if _location_label != null else ""


func pick_prompt_text() -> String:
	return _pick_prompt.text if _pick_prompt != null else ""


func pick_banner_visible() -> bool:
	return _pick_banner != null and _pick_banner.visible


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


func rows_visible() -> bool:
	return _scroll != null and _scroll.visible


func is_no_match() -> bool:
	return _no_match


func overflow_count() -> int:
	return 0


func overflow_text() -> String:
	return ""


func filter_mode() -> String:
	return _filter_mode


func kind_filter() -> String:
	return _filter_mode


func sort_mode() -> String:
	return _sort_mode


func sort_button() -> Button:
	return _sort_button


func sort_text() -> String:
	return _sort_button.text if _sort_button != null else ""


func sort_a11y_name() -> String:
	return str(_sort_button.accessibility_name) if _sort_button != null else ""


func sort_a11y_description() -> String:
	return str(_sort_button.accessibility_description) if _sort_button != null else ""


func has_sort_focus() -> bool:
	return _open and focused_action_id() == "sort"


func focus_sort() -> bool:
	if not _open or _sort_button == null or not _sort_button.is_visible_in_tree() \
			or _sort_button.disabled:
		return false
	return focus_action("sort")


func filter_button(mode: String) -> Button:
	if not _filter_buttons.has(mode):
		return null
	var button = _filter_buttons[mode]
	if button != null and is_instance_valid(button):
		return button
	return null


func filter_text(mode: String) -> String:
	var button := filter_button(mode)
	return button.text if button != null else ""


func filter_count(mode: String) -> int:
	return int(_filter_counts.get(mode, 0))


func filter_counts() -> Dictionary:
	return _filter_counts.duplicate(true)


func filter_description_text(mode: String) -> String:
	var button := filter_button(mode)
	return button.accessibility_description if button != null else ""


func has_filter_focus() -> bool:
	return _open and focused_action_id().begins_with("filter:")


func all_row_count() -> int:
	return _all_row_count


func status_text() -> String:
	return _status_text


func row_count() -> int:
	return _rows.size()


func row_button(id: int) -> Button:
	if not _row_buttons.has(id):
		return null
	var button = _row_buttons[id]
	if button != null and is_instance_valid(button):
		return button
	return null


func row_ids() -> Array:
	var result: Array = []
	for row in _rows:
		result.append(int((row as Dictionary).get("id", -1)))
	return result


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


func focus_ring_style_ok() -> bool:
	for mode in FILTER_ORDER:
		var chip := filter_button(mode)
		if chip == null or not chip.has_theme_stylebox_override("focus"):
			return false
	for id in _action_ids:
		var control = _action_controls.get(id, null)
		if control == null or not is_instance_valid(control):
			continue
		if not (control as Button).has_theme_stylebox_override("focus"):
			return false
	return true


func accessibility_snapshot() -> Dictionary:
	var actions: Array = []
	for id in _action_ids:
		var control = _action_controls.get(id, null)
		if control == null or not is_instance_valid(control):
			continue
		var button := control as Button
		actions.append({
			"id": str(id),
			"name": _bounded(str(button.accessibility_name)),
			"description": _bounded(str(button.accessibility_description)),
			"disabled": button.disabled,
			"focus_mode": button.focus_mode,
		})
	var rows: Array = []
	for row in _rows:
		rows.append({
			"id": int((row as Dictionary).get("id", -1)),
			"kind": str((row as Dictionary).get("kind", "")),
			"status": str((row as Dictionary).get("status", "")),
			"name": _bounded(str((row as Dictionary).get("text", ""))),
			"description": _bounded(str((row as Dictionary).get("text", ""))),
		})
	var filters: Array = []
	for mode in FILTER_ORDER:
		var chip := filter_button(mode)
		filters.append({
			"mode": mode,
			"text": _bounded(chip.text) if chip != null else "",
			"name": _bounded(str(chip.accessibility_name)) if chip != null else "",
			"description": _bounded(str(chip.accessibility_description)) if chip != null else "",
			"count": filter_count(mode),
			"selected": chip != null and chip.button_pressed,
		})
	return {
		"sort": _bounded(str(_sort_button.accessibility_name)) if _sort_button != null else "",
		"sort_desc": _bounded(str(_sort_button.accessibility_description)) if _sort_button != null else "",
		"sort_text": _bounded(sort_text()),
		"sort_mode": _sort_mode,
		"copy": _bounded(str(_copy_button.accessibility_name)) if _copy_button != null else "",
		"copy_desc": _bounded(str(_copy_button.accessibility_description)) if _copy_button != null else "",
		"export": _bounded(str(_export_button.accessibility_name)) if _export_button != null else "",
		"export_desc": _bounded(str(_export_button.accessibility_description)) if _export_button != null else "",
		"status": _bounded(_status_text),
		"title": _bounded(accessibility_name),
		"description": _bounded(accessibility_description),
		"summary": _bounded(str(_summary.accessibility_name)) if _summary != null else "",
		"summary_description": _bounded(str(_summary.accessibility_description)) \
			if _summary != null else "",
		"hint": _bounded(str(_hint.accessibility_name)) if _hint != null else "",
		"close": action_accessibility("close"),
		"actions": actions,
		"rows": rows,
		"filters": filters,
		"filter_mode": _filter_mode,
		"no_match": _no_match,
		"overflow": overflow_count(),
		"live": _bounded(str(_a11y.accessibility_name)) if _a11y != null else "",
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
	return _clip_to(text, A11Y_DESC_MAX)


func _clip_to(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > limit:
		return trimmed.substr(0, limit).strip_edges()
	return trimmed


func _locale() -> String:
	if _i18n != null and _i18n.has_method("locale"):
		return str(_i18n.locale())
	return WorldI18n.DEFAULT_LOCALE


func _int(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _float(value: float, decimals: int) -> String:
	return _i18n.format_float(value, decimals) if _i18n != null else str(value)
