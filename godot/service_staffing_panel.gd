extends VBoxContainer

## Read-only "Service staffing" section for the F1 city dashboard.
##
## Consumes one `service_staffing_state(seed)` payload from the bridge and only
## formats it: per-kind required/assigned staff, staffing status, service
## supply and uncovered buildings, plus one indented line per site in stable
## kind/placement-id order. The four kind rows reuse the shared gold focus
## ring and can be stepped with the keyboard or D-pad; Accept is read-only.
##
## A closed service store or missing workers state renders `—` with a localized
## reason instead of fabricated zeroes. Layout is built once in `_init()`;
## `refresh()` only rewrites text, visibility, and accessibility properties.
##
## Status filter:
##   - a focusable All / Staffed / Short / Empty chip bar shows deterministic
##     counts derived from the normalized per-kind rows (by what each row
##     displays: Staffed, Short, Empty; incomplete, no-sites, and unavailable
##     rows remain included in All only and uncounted, matching the summary);
##   - filtering only hides kind rows in their existing school, clinic, fire,
##     police order and never rewrites kind/site text or per-kind detail caps;
##   - the session-only selection resets to All when `reveal()` opens the
##     dashboard and is preserved across 0.5 s `refresh()` calls; a no-match
##     note is separate from the true no-sites and unavailable reason labels;
##   - chips join the focus ring, Left/Right cycle the selected status, and
##     filter result changes announce through a zero-alpha polite live region.

const UiMotion = preload("res://ui_motion.gd")
const Design = preload("res://ui_theme.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const DASH := "—"
const KIND_ORDER: Array[String] = ["school", "clinic", "fire", "police"]
const FILTER_ALL := "all"
const FILTER_STAFFED := "staffed"
const FILTER_SHORT := "short"
const FILTER_EMPTY := "empty"
const FILTER_ORDER: Array[String] = [
	FILTER_ALL, FILTER_STAFFED, FILTER_SHORT, FILTER_EMPTY,
]
const REVEAL_SECONDS := 0.10
const MAX_SITE_LINES_PER_KIND := 16
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "service_staffing.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const A11Y_STATUS_LIMIT := 160

const TEXT_ROLE := "text"
const DETAIL_ROLE := "text_muted"
const STAFFED_ROLE := "success"
const SHORT_ROLE := "accent"
const EMPTY_ROLE := "danger"

var _i18n
var _title: Label
var _summary: Label
var _filter_bar: HFlowContainer
var _filter_label: Label
var _filter_group: ButtonGroup
var _filter_buttons: Dictionary = {}
var _filter_mode := FILTER_ALL
var _filter_counts: Dictionary = {}
var _visible_kinds: Array[String] = []
var _no_match := false
var _filter_note: Label
var _reason: Label
var _sections: Dictionary = {}
var _rows: Array[Button] = []
var _details: Array[Label] = []
var _row_by_kind: Dictionary = {}
var _detail_by_kind: Dictionary = {}
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _live: Label
var _last_announcement := ""
var _announce_count := 0
var _state: Dictionary = {}
var _last_reveal_instant := true
var _reveal_tween = null
var _last_announcement_kind := ""
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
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
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "ServiceStaffingTitle"
	_title.add_theme_font_size_override("font_size", 15)
	Design.set_color_role(_title, &"font_color", TEXT_ROLE)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "ServiceStaffingSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	Design.set_color_role(_summary, &"font_color", TEXT_ROLE)
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_filter_bar = HFlowContainer.new()
	_filter_bar.name = "ServiceStaffingFilterBar"
	_filter_bar.add_theme_constant_override("h_separation", 4)
	_filter_bar.add_theme_constant_override("v_separation", 4)
	_filter_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_filter_bar)

	_filter_label = Label.new()
	_filter_label.name = "ServiceStaffingFilterLabel"
	_filter_label.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_filter_label, &"font_color", DETAIL_ROLE)
	_filter_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_filter_label.focus_mode = Control.FOCUS_NONE
	_filter_bar.add_child(_filter_label)

	_filter_group = ButtonGroup.new()
	for mode in FILTER_ORDER:
		var chip := Button.new()
		chip.name = "ServiceStaffingFilter%s" % mode.capitalize()
		chip.toggle_mode = true
		chip.button_group = _filter_group
		chip.focus_mode = Control.FOCUS_ALL
		chip.mouse_filter = Control.MOUSE_FILTER_STOP
		chip.custom_minimum_size = Vector2(0.0, 24.0)
		chip.add_theme_font_size_override("font_size", 12)
		chip.pressed.connect(_on_filter_pressed.bind(mode))
		_filter_bar.add_child(chip)
		_filter_buttons[mode] = chip

	_reason = Label.new()
	_reason.name = "ServiceStaffingReason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reason.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_reason, &"font_color", DETAIL_ROLE)
	_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reason.focus_mode = Control.FOCUS_NONE
	add_child(_reason)

	_filter_note = Label.new()
	_filter_note.name = "ServiceStaffingNoMatch"
	_filter_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_note.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_filter_note, &"font_color", SHORT_ROLE)
	_filter_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_filter_note.focus_mode = Control.FOCUS_NONE
	_filter_note.visible = false
	add_child(_filter_note)

	for kind in KIND_ORDER:
		var row := VBoxContainer.new()
		row.name = "%sSection" % kind.capitalize()
		row.add_theme_constant_override("separation", 0)
		add_child(row)
		_sections[kind] = row

		var button := Button.new()
		button.name = "%sRow" % kind.capitalize()
		button.focus_mode = Control.FOCUS_ALL
		button.flat = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.custom_minimum_size = Vector2(0.0, 22.0)
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.add_theme_font_size_override("font_size", 13)
		Design.set_color_role(button, &"font_color", TEXT_ROLE)
		Design.set_color_role(button, &"font_focus_color", TEXT_ROLE)
		Design.set_color_role(button, &"font_hover_color", TEXT_ROLE)
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		Design.set_style_role(button, &"focus", func() -> StyleBox: return _make_focus_ring())
		button.set_meta("service_staffing_kind", kind)
		button.pressed.connect(_on_row_pressed.bind(kind))
		row.add_child(button)

		var detail := Label.new()
		detail.name = "%sSites" % kind.capitalize()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", 11)
		Design.set_color_role(detail, &"font_color", DETAIL_ROLE)
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		row.add_child(detail)

		_rows.append(button)
		_details.append(detail)
		_row_by_kind[kind] = button
		_detail_by_kind[kind] = detail
		_a11y_names[kind] = ""
		_a11y_descriptions[kind] = ""

	_action_bar = HBoxContainer.new()
	_action_bar.name = "ServiceStaffingActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "ServiceStaffingCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "ServiceStaffingExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "ServiceStaffingStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 11)
	Design.set_color_role(_status, &"font_color", STAFFED_ROLE)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "ServiceStaffingA11y"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	visibility_changed.connect(_on_visibility_changed)
	# Data rows/details and numeric status lines stay explicitly LTR while the
	# section mirrors as a unit (docs/16 §11c).
	_summary.text_direction = Control.TEXT_DIRECTION_LTR
	_filter_note.text_direction = Control.TEXT_DIRECTION_LTR
	_reason.text_direction = Control.TEXT_DIRECTION_LTR
	_status.text_direction = Control.TEXT_DIRECTION_LTR
	_live.text_direction = Control.TEXT_DIRECTION_LTR
	for button in _rows:
		button.text_direction = Control.TEXT_DIRECTION_LTR
	for detail in _details:
		detail.text_direction = Control.TEXT_DIRECTION_LTR
	_refresh_titles()
	_render_state(_empty_state())


func _ready() -> void:
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_wire_focus_ring()
	_wire_action_neighbors()
	_sync_actions()


## Re-resolve every recorded semantic role from the active theme mode. The
## dashboard panels live under the HUD CanvasLayer, outside the root theme's
## reach; visual only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if _state.is_empty():
		_render_state(_empty_state())
	else:
		_render_state(_state)


## Rewrite the section from one `service_staffing_state(seed)` payload.
func refresh(data: Dictionary) -> Dictionary:
	_refresh_titles()
	var state := _normalize(data)
	_render_state(state)
	return _state.duplicate(true)


func reveal() -> void:
	var changed := _filter_mode != FILTER_ALL
	if changed:
		_filter_mode = FILTER_ALL
		_render_state(_state)
		_announce_filter_result()
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0


func last_reveal_instant() -> bool:
	return _last_reveal_instant


func title_text() -> String:
	return _title.text


func summary_text() -> String:
	return _summary.text


func reason_text() -> String:
	return _reason.text


func row_text(kind: String) -> String:
	var button = _row_by_kind.get(kind, null)
	return str(button.text) if button != null else ""


func row_detail_text(kind: String) -> String:
	var detail = _detail_by_kind.get(kind, null)
	return str(detail.text) if detail != null else ""


func row_a11y_name(kind: String) -> String:
	return str(_a11y_names.get(kind, ""))


func row_a11y_description(kind: String) -> String:
	return str(_a11y_descriptions.get(kind, ""))


func a11y_names() -> Dictionary:
	return {
		"title": _title.accessibility_name,
		"summary": _summary.accessibility_name,
		"reason": _reason.accessibility_name,
		"school": _a11y_names.get("school", ""),
		"clinic": _a11y_names.get("clinic", ""),
		"fire": _a11y_names.get("fire", ""),
		"police": _a11y_names.get("police", ""),
	}


func a11y_descriptions() -> Dictionary:
	return {
		"title": _title.accessibility_description,
		"summary": _summary.accessibility_description,
		"reason": _reason.accessibility_description,
		"school": _a11y_descriptions.get("school", ""),
		"clinic": _a11y_descriptions.get("clinic", ""),
		"fire": _a11y_descriptions.get("fire", ""),
		"police": _a11y_descriptions.get("police", ""),
	}


func state() -> Dictionary:
	return _state.duplicate(true)


func is_available() -> bool:
	return bool(_state.get("available", false))


func rows() -> Array[Button]:
	var visible: Array[Button] = []
	for kind in _visible_kinds:
		var button = _row_by_kind.get(kind, null)
		if button != null:
			visible.append(button)
	return visible


func filter_mode() -> String:
	return _filter_mode


func filter_counts() -> Dictionary:
	return _filter_counts.duplicate(true)


func filter_count(mode: String) -> int:
	return int(_filter_counts.get(mode, 0))


func filter_text(mode: String) -> String:
	var chip = _filter_buttons.get(mode, null)
	return str(chip.text) if chip != null else ""


func filter_a11y_name(mode: String) -> String:
	var chip = _filter_buttons.get(mode, null)
	return str(chip.accessibility_name) if chip != null else ""


func filter_a11y_description(mode: String) -> String:
	var chip = _filter_buttons.get(mode, null)
	return str(chip.accessibility_description) if chip != null else ""


func filter_a11y_names() -> Dictionary:
	var names: Dictionary = {}
	for mode in FILTER_ORDER:
		names[mode] = filter_a11y_name(mode)
	return names


func filter_a11y_descriptions() -> Dictionary:
	var descriptions: Dictionary = {}
	for mode in FILTER_ORDER:
		descriptions[mode] = filter_a11y_description(mode)
	return descriptions


func visible_kinds() -> Array[String]:
	return _visible_kinds.duplicate()


func row_visible(kind: String) -> bool:
	return _visible_kinds.has(kind)


func visible_count() -> int:
	return _visible_kinds.size()


func no_match() -> bool:
	return _no_match


func no_match_text() -> String:
	return _filter_note.text if _filter_note != null and _filter_note.visible else ""


func last_announcement() -> String:
	return _last_announcement


func announce_count() -> int:
	return _announce_count


func live_region() -> Label:
	return _live


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _action_bar != null and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible \
		and is_visible_in_tree()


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


func accessibility_snapshot() -> Dictionary:
	var row_entries: Dictionary = {}
	for kind in KIND_ORDER:
		row_entries[kind] = {
			"name": row_a11y_name(kind),
			"description": row_a11y_description(kind),
		}
	return {
		"copy": str(_copy_button.accessibility_name) if _copy_button != null else "",
		"copy_desc": str(_copy_button.accessibility_description) if _copy_button != null else "",
		"export": str(_export_button.accessibility_name) if _export_button != null else "",
		"export_desc": str(_export_button.accessibility_description) if _export_button != null else "",
		"status": str(_status.accessibility_name) if _status != null else "",
		"title": {
			"name": str(_title.accessibility_name),
			"description": str(_title.accessibility_description),
		},
		"summary": {
			"name": str(_summary.accessibility_name),
			"description": str(_summary.accessibility_description),
		},
		"rows": row_entries,
		"live": {
			"name": str(_live.accessibility_name),
			"description": str(_live.accessibility_description),
		},
		"live_level": int(_live.accessibility_live),
	}


func focus_first() -> bool:
	if not _visible_kinds.is_empty():
		var first: Button = _row_by_kind[_visible_kinds[0]]
		first.grab_focus()
		return first.has_focus()
	return focus_filter_mode(_filter_mode)


func focus_last() -> bool:
	if not _visible_kinds.is_empty():
		var last: Button = _row_by_kind[_visible_kinds[_visible_kinds.size() - 1]]
		last.grab_focus()
		return last.has_focus()
	return focus_filter_mode(_filter_mode)


func focus_filter() -> bool:
	return focus_filter_mode(_filter_mode)


func focus_filter_mode(mode: String) -> bool:
	if not FILTER_ORDER.has(mode):
		return false
	if not is_visible_in_tree():
		return false
	var chip = _filter_buttons.get(mode, null)
	if chip == null or not chip.visible or chip.disabled:
		return false
	chip.grab_focus()
	return chip.has_focus()


func focused_filter_mode() -> String:
	for mode in FILTER_ORDER:
		var chip = _filter_buttons.get(mode, null)
		if chip != null and chip.has_focus():
			return str(mode)
	return ""


func has_filter_focus() -> bool:
	return focused_filter_mode() != ""


func has_row_focus() -> bool:
	for row in _rows:
		if row.visible and row.has_focus():
			return true
	return false


func has_control_focus() -> bool:
	return has_row_focus() or has_filter_focus() or has_action_focus()


func can_focus_section() -> bool:
	if not is_visible_in_tree():
		return false
	if not _visible_kinds.is_empty():
		return true
	for mode in FILTER_ORDER:
		var chip = _filter_buttons.get(mode, null)
		if chip != null and chip.visible and not chip.disabled \
				and chip.focus_mode != Control.FOCUS_NONE:
			return true
	return false


func focused_index() -> int:
	for index in _visible_kinds.size():
		var row = _row_by_kind.get(_visible_kinds[index], null)
		if row != null and row.has_focus():
			return index
	return -1


func at_first_control() -> bool:
	if has_row_focus():
		return focused_index() == 0
	return has_filter_focus() and _visible_kinds.is_empty()


func at_last_control() -> bool:
	return has_filter_focus()


func move_focus(step: int) -> int:
	var visible := rows()
	if has_filter_focus():
		if visible.is_empty():
			return -1
		var target := 0 if step >= 0 else visible.size() - 1
		visible[target].grab_focus()
		return target if visible[target].has_focus() else -1
	if visible.is_empty():
		focus_filter_mode(_filter_mode)
		return -1
	var index := focused_index()
	if index < 0:
		index = 0 if step >= 0 else visible.size() - 1
		visible[index].grab_focus()
		return index if visible[index].has_focus() else -1
	var next := index + step
	if next < 0 or next >= visible.size():
		focus_filter_mode(_filter_mode)
		return -1
	visible[next].grab_focus()
	return next if visible[next].has_focus() else -1


func handle_pad(action: String) -> bool:
	if is_layout_rtl():
		if action == "ui_left":
			action = "ui_right"
		elif action == "ui_right":
			action = "ui_left"
	return _handle_pad_logical(action)


func _handle_pad_logical(action: String) -> bool:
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
				var visible_actions := rows()
				if not visible_actions.is_empty():
					visible_actions[visible_actions.size() - 1].grab_focus()
					return true
				return focus_filter_mode(_filter_mode)
			"ui_down":
				return focus_filter_mode(_filter_mode)
		return false
	if has_filter_focus():
		match action:
			"ui_left":
				return cycle_filter(-1)
			"ui_right":
				return cycle_filter(1)
			"ui_accept":
				return handle_accept()
			"ui_up":
				var visible := rows()
				if not visible.is_empty():
					visible[visible.size() - 1].grab_focus()
				return true
			"ui_down":
				var visible := rows()
				if not visible.is_empty():
					visible[0].grab_focus()
				return true
		return false
	match action:
		"ui_up":
			move_focus(-1)
			return has_control_focus()
		"ui_down":
			move_focus(1)
			return has_control_focus()
		"ui_accept":
			return handle_accept()
	return false


func handle_accept() -> bool:
	if has_action_focus():
		_activate_action()
		return true
	if has_filter_focus():
		var mode := focused_filter_mode()
		if mode.is_empty():
			return false
		return select_filter(mode)
	return has_row_focus()


func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not is_visible_in_tree():
		return false
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_staffing()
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
	if code == KEY_A and not ctrl:
		return handle_accept()
	match code:
		KEY_ESCAPE, KEY_B:
			return false
		KEY_UP:
			return _handle_pad_logical("ui_up")
		KEY_DOWN:
			return _handle_pad_logical("ui_down")
		KEY_LEFT:
			if has_filter_focus():
				return _handle_pad_logical("ui_left")
			return _handle_pad_logical("ui_up")
		KEY_RIGHT:
			if has_filter_focus():
				return _handle_pad_logical("ui_right")
			return _handle_pad_logical("ui_down")
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if shift:
				return false
			return handle_accept()
	return false


func cycle_filter(step: int = 1) -> bool:
	if not is_visible_in_tree():
		return false
	var current := maxi(0, FILTER_ORDER.find(_filter_mode))
	var next := posmod(current + step, FILTER_ORDER.size())
	return select_filter(str(FILTER_ORDER[next]))


func select_filter(mode: String) -> bool:
	if not FILTER_ORDER.has(mode):
		return false
	if not is_visible_in_tree():
		return false
	var filter_focused := has_filter_focus()
	_filter_mode = mode
	_render_state(_state)
	if filter_focused:
		focus_filter_mode(_filter_mode)
	_announce_filter_result()
	return true


# --- copy / export ---------------------------------------------------------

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


func export_columns() -> Array:
	return [
		_t("base.ui.service_staffing.export.column.type", "Type"),
		_t("base.ui.service_staffing.export.column.kind", "Kind"),
		_t("base.ui.service_staffing.export.column.status", "Status"),
		_t("base.ui.service_staffing.export.column.required_staff", "Required staff"),
		_t("base.ui.service_staffing.export.column.assigned_staff", "Assigned staff"),
		_t("base.ui.service_staffing.export.column.supply", "Supply %"),
		_t("base.ui.service_staffing.export.column.uncovered", "Uncovered buildings"),
		_t("base.ui.service_staffing.export.column.placement_id", "Placement ID"),
		_t("base.ui.service_staffing.export.column.name", "Name"),
		_t("base.ui.service_staffing.export.column.tier", "Tier"),
		_t("base.ui.service_staffing.export.column.operational", "Operational"),
		_t("base.ui.service_staffing.export.column.build_days", "Build days remaining"),
		_t("base.ui.service_staffing.export.column.reason", "Reason"),
		_t("base.ui.service_staffing.export.column.missing", "Missing"),
	]


func _modeled_site_count() -> int:
	var counts_value = _state.get("counts", {})
	if counts_value is Dictionary:
		var declared := int((counts_value as Dictionary).get("sites", 0))
		if declared > 0:
			return declared
	var sites_value = _state.get("sites", {})
	if not (sites_value is Dictionary):
		return 0
	var total := 0
	for kind in KIND_ORDER:
		var entries = (sites_value as Dictionary).get(kind, [])
		if entries is Array:
			total += (entries as Array).size()
	return total


func _populated() -> bool:
	return bool(_state.get("available", false)) and _modeled_site_count() > 0


func _missing_status() -> String:
	if not bool(_state.get("ok", false)) \
			or not bool(_state.get("available", false)):
		return "unavailable"
	if not _populated():
		return "empty"
	if not is_visible_in_tree():
		return "closed"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.service_staffing.copy_empty" if is_copy \
			else "base.ui.service_staffing.export_empty",
			"No service staffing data to copy." if is_copy \
			else "No service staffing data to export."
		)
	if status == "closed":
		return _t(
			"base.ui.service_staffing.copy_closed" if is_copy \
			else "base.ui.service_staffing.export_closed",
			"Service staffing closed; nothing to copy." if is_copy \
			else "Service staffing closed; nothing to export."
		)
	return _t(
		"base.ui.service_staffing.copy_unavailable" if is_copy \
		else "base.ui.service_staffing.export_unavailable",
		"Service staffing unavailable; nothing to copy." if is_copy \
		else "Service staffing unavailable; nothing to export."
	)


func _missing_reason(code: String) -> String:
	var fallback := code
	match code:
		"kind":
			fallback = "Service kind data unavailable."
		"status":
			fallback = "Status unavailable."
		"required_staff":
			fallback = "Required staff unavailable."
		"assigned_staff":
			fallback = "Assigned staff unavailable."
		"supply":
			fallback = "Supply unavailable."
		"uncovered_buildings":
			fallback = "Uncovered buildings unavailable."
		"placement_id":
			fallback = "Placement ID unavailable."
		"name":
			fallback = "Site name unavailable."
		"tier":
			fallback = "Tier unavailable."
		"operational":
			fallback = "Operational state unavailable."
		"build_days_remaining":
			fallback = "Build days remaining unavailable."
		"reason":
			fallback = "Reason unavailable."
	return _t(
		"base.ui.service_staffing.export.missing.%s" % code, fallback)


func _join_missing(reasons: Array[String]) -> String:
	if reasons.is_empty():
		return DASH
	return " ".join(reasons)


func _int_or_null(value) -> Variant:
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(value)
	if value is String and value.is_valid_int():
		return int(value)
	return null


func _nonneg_int_or_null(value) -> Variant:
	var parsed = _int_or_null(value)
	if parsed == null or int(parsed) < 0:
		return null
	return parsed


func _float_or_null(value) -> Variant:
	if value is float and is_finite(value):
		return value
	if value is int:
		return float(value)
	if value is String and value.is_valid_float():
		var parsed := float(value)
		if is_finite(parsed):
			return parsed
	return null


func _bool_or_null(value) -> Variant:
	if value is bool:
		return value
	if value is int and (value == 0 or value == 1):
		return value != 0
	return null


func _text_or_null(value) -> Variant:
	if value is String:
		return value
	if value is StringName:
		return str(value)
	return null


func _field_or_null(source: Dictionary, key: String) -> Variant:
	if not source.has(key):
		return null
	return source.get(key)


func _site_export_less(a: Dictionary, b: Dictionary) -> bool:
	var a_id = _nonneg_int_or_null(a.get("placement_id", null))
	var b_id = _nonneg_int_or_null(b.get("placement_id", null))
	var a_key := 9223372036854775807 if a_id == null else int(a_id)
	var b_key := 9223372036854775807 if b_id == null else int(b_id)
	if a_key != b_key:
		return a_key < b_key
	return JSON.stringify(a) < JSON.stringify(b)


func _export_kind_row(kind: String) -> Array:
	var kinds_value = _state.get("kinds", {})
	var row: Dictionary = {}
	if kinds_value is Dictionary:
		var raw = (kinds_value as Dictionary).get(kind, {})
		if raw is Dictionary:
			row = raw
	var source: Dictionary = {}
	var raw_source = row.get("source", {})
	if raw_source is Dictionary:
		source = raw_source
	var present := not source.is_empty()
	var missing: Array[String] = []
	var status_text := DASH
	var required_text := DASH
	var assigned_text := DASH
	var supply_text := DASH
	var uncovered_text := DASH
	var reason_text := DASH
	if not present:
		missing.append(_missing_reason("kind"))
	else:
		var sites_value = _field_or_null(source, "sites")
		var sites_count := 0
		if sites_value != null:
			var parsed_sites = _nonneg_int_or_null(sites_value)
			if parsed_sites != null:
				sites_count = int(parsed_sites)
		var raw_status = _field_or_null(source, "status")
		var status_code = _text_or_null(raw_status)
		if status_code == null or str(status_code).strip_edges().is_empty():
			missing.append(_missing_reason("status"))
		else:
			var shown := str(status_code) if sites_count > 0 else "none"
			status_text = _status_label(shown)
		var raw_required = _field_or_null(source, "required_staff")
		var parsed_required = _nonneg_int_or_null(raw_required)
		if parsed_required == null:
			missing.append(_missing_reason("required_staff"))
		else:
			required_text = _fmt_int(int(parsed_required))
		var raw_assigned = _field_or_null(source, "assigned_staff")
		var parsed_assigned = _nonneg_int_or_null(raw_assigned)
		if parsed_assigned == null:
			missing.append(_missing_reason("assigned_staff"))
		else:
			assigned_text = _fmt_int(int(parsed_assigned))
		var raw_supply = _field_or_null(source, "supply")
		var parsed_supply = _float_or_null(raw_supply)
		if parsed_supply == null:
			missing.append(_missing_reason("supply"))
		else:
			supply_text = _fmt_float(
				clampf(float(parsed_supply), 0.0, 1.0) * 100.0, 0) + "%"
		var raw_uncovered = _field_or_null(source, "uncovered_buildings")
		var parsed_uncovered = _nonneg_int_or_null(raw_uncovered)
		if parsed_uncovered == null:
			missing.append(_missing_reason("uncovered_buildings"))
		else:
			uncovered_text = _fmt_int(int(parsed_uncovered))
		var raw_reason = _field_or_null(source, "reason")
		var reason_code = _text_or_null(raw_reason)
		if reason_code == null:
			missing.append(_missing_reason("reason"))
		elif not str(reason_code).is_empty():
			reason_text = _reason_label_text(str(reason_code))
	return [
		_t("base.ui.service_staffing.export.type.kind", "Kind"),
		_kind_label(kind),
		status_text,
		required_text,
		assigned_text,
		supply_text,
		uncovered_text,
		DASH,
		DASH,
		DASH,
		DASH,
		DASH,
		reason_text,
		_join_missing(missing),
	]


func _export_site_row(kind: String, site: Dictionary) -> Array:
	var missing: Array[String] = []
	var status_text := DASH
	var required_text := DASH
	var assigned_text := DASH
	var placement_text := DASH
	var name_text := DASH
	var tier_text := DASH
	var operational_text := DASH
	var days_text := DASH
	var reason_text := DASH
	var raw_status = _field_or_null(site, "status")
	var status_code = _text_or_null(raw_status)
	if status_code == null or str(status_code).strip_edges().is_empty():
		missing.append(_missing_reason("status"))
	else:
		status_text = _status_label(str(status_code))
	var parsed_required = _nonneg_int_or_null(_field_or_null(site, "required_staff"))
	if parsed_required == null:
		missing.append(_missing_reason("required_staff"))
	else:
		required_text = _fmt_int(int(parsed_required))
	var parsed_assigned = _nonneg_int_or_null(_field_or_null(site, "assigned_staff"))
	if parsed_assigned == null:
		missing.append(_missing_reason("assigned_staff"))
	else:
		assigned_text = _fmt_int(int(parsed_assigned))
	var parsed_id = _nonneg_int_or_null(_field_or_null(site, "placement_id"))
	if parsed_id == null:
		missing.append(_missing_reason("placement_id"))
	else:
		placement_text = _fmt_int(int(parsed_id))
	var raw_name = _field_or_null(site, "name")
	var name_value = _text_or_null(raw_name)
	if name_value != null and not str(name_value).strip_edges().is_empty():
		name_text = str(name_value)
	elif parsed_id != null:
		name_text = "%s #%s" % [_kind_label(kind), placement_text]
	else:
		missing.append(_missing_reason("name"))
	var raw_tier = _field_or_null(site, "tier")
	var tier_code = _text_or_null(raw_tier)
	if tier_code == null or str(tier_code).strip_edges().is_empty():
		missing.append(_missing_reason("tier"))
	else:
		tier_text = _tier_label(str(tier_code))
	var parsed_operational = _bool_or_null(_field_or_null(site, "operational"))
	if parsed_operational == null:
		missing.append(_missing_reason("operational"))
	else:
		operational_text = _t(
			"base.ui.service_staffing.export.yes" if bool(parsed_operational) \
			else "base.ui.service_staffing.export.no",
			"Yes" if bool(parsed_operational) else "No"
		)
	var parsed_days = _float_or_null(_field_or_null(site, "build_days_remaining"))
	if parsed_days == null or float(parsed_days) < 0.0:
		missing.append(_missing_reason("build_days_remaining"))
	else:
		days_text = _fmt_float(float(parsed_days), 1)
	var raw_reason = _field_or_null(site, "reason")
	var reason_code = _text_or_null(raw_reason)
	if reason_code == null:
		missing.append(_missing_reason("reason"))
	elif not str(reason_code).is_empty():
		reason_text = _reason_label_text(str(reason_code))
	return [
		_t("base.ui.service_staffing.export.type.site", "Site"),
		_kind_label(kind),
		status_text,
		required_text,
		assigned_text,
		DASH,
		DASH,
		placement_text,
		name_text,
		tier_text,
		operational_text,
		days_text,
		reason_text,
		_join_missing(missing),
	]


## Full modeled payload: all four kinds in fixed school/clinic/fire/police
## order, then every per-site row in deterministic kind-then-placement-id
## order, independent of the panel filter, per-kind site-line cap, and payload
## order.
func export_rows() -> Array:
	var rows: Array = []
	if not _populated():
		return rows
	for kind in KIND_ORDER:
		rows.append(_export_kind_row(kind))
	var sites_value = _state.get("sites", {})
	if not (sites_value is Dictionary):
		return rows
	for kind in KIND_ORDER:
		var raw_sites = (sites_value as Dictionary).get(kind, [])
		if not (raw_sites is Array):
			continue
		var ordered: Array = (raw_sites as Array).duplicate(true)
		ordered.sort_custom(_site_export_less)
		for raw_site in ordered:
			if raw_site is Dictionary:
				rows.append(_export_site_row(kind, raw_site))
	return rows


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes
## using standard double-quote escaping so column shape survives round trips.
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


func _export_summary_text() -> String:
	var counts_value = _state.get("counts", {})
	var counts: Dictionary = counts_value if counts_value is Dictionary else {}
	var summary := _t(
		"base.ui.service_staffing.summary",
		"{operational} operational · {incomplete} building · {short} short · {empty} empty",
		{
			"operational": _fmt_int(int(counts.get("operational", 0))),
			"incomplete": _fmt_int(int(counts.get("incomplete", 0))),
			"short": _fmt_int(int(counts.get("short_kinds", 0))),
			"empty": _fmt_int(int(counts.get("empty_kinds", 0))),
		}
	)
	return _t(
		"base.ui.service_staffing.export.summary",
		"{title} — {summary}",
		{"title": _title.text, "summary": summary}
	)


func export_text() -> String:
	if not _populated():
		return ""
	var summary_line := _export_summary_text().replace("\n", " ")
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	return "# " + summary_line + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _populated():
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


## Copy the full modeled service staffing table as TSV to the clipboard
## (headless reports the unavailable clipboard and still records the text).
## Unavailable, closed, and empty states refuse with explicit localized status.
func copy_staffing() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"filtered": false,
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
			"base.ui.service_staffing.copied",
			"Copied {rows} service staffing rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.service_staffing.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} service staffing rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled service staffing table as deterministic TSV.
## Writes through a `.tmp` sibling plus rename so a partial file never appears
## under the final name. Unavailable/closed/empty/oversized panels refuse
## before any filesystem write. `path` overrides
## `user://exports/service_staffing.tsv`.
func export_staffing(path: String = "") -> Dictionary:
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
			"base.ui.service_staffing.export_too_large",
			"Service staffing too large to export."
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
			"base.ui.service_staffing.export_failed",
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
		"base.ui.service_staffing.exported",
		"Exported {rows} service staffing rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func copy_service_staffing() -> Dictionary:
	return copy_staffing()


func export_service_staffing(path: String = "") -> Dictionary:
	return export_staffing(path)


func _on_copy_pressed() -> void:
	copy_staffing()


func _on_export_pressed() -> void:
	export_staffing()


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
	button.add_theme_font_size_override("font_size", 12)
	Design.set_refresh_role(button, "panel_action", _render_action_button.bind(button))
	_render_action_button(button)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
	return button


func _sync_actions() -> void:
	var enabled := _populated() and is_inside_tree() and is_visible_in_tree()
	if _action_bar != null:
		_action_bar.visible = enabled
	if _copy_button != null:
		_copy_button.disabled = not enabled
	if _export_button != null:
		_export_button.disabled = not enabled
	if not enabled and has_action_focus():
		_release_action_focus()


func _on_visibility_changed() -> void:
	if not is_inside_tree():
		return
	_sync_actions()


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
		copy_staffing()
	elif _export_button != null and _export_button.has_focus():
		export_staffing()


func focus_style_present() -> bool:
	if _rows.is_empty():
		return false
	return _rows[0].has_theme_stylebox_override("focus")


func focus_neighbors_ok() -> bool:
	if _rows.size() < 2:
		return false
	for row in _rows:
		if row.focus_neighbor_top.is_empty() or row.focus_neighbor_bottom.is_empty():
			return false
	return true


func _empty_state() -> Dictionary:
	return {
		"ok": false,
		"open": false,
		"available": false,
		"workers_available": false,
		"reason": "no_service_store",
		"counts": {},
		"kinds": {},
		"sites": {},
	}


func _normalize(data: Dictionary) -> Dictionary:
	var ok := bool(data.get("ok", false))
	var open := ok and bool(data.get("open", false))
	var available := ok and bool(data.get("available", false))
	var workers_available := ok and bool(data.get("workers_available", false))
	var reason := str(data.get("reason", ""))
	if not ok and reason.is_empty():
		reason = str(data.get("error_code", data.get("code", "unavailable")))
	var counts_source = data.get("counts", {})
	var counts: Dictionary = {}
	if counts_source is Dictionary:
		for key in ["sites", "operational", "incomplete", "required_staff", "assigned_staff",
				"staffed_kinds", "short_kinds", "empty_kinds", "uncovered_buildings"]:
			counts[key] = _int_or_zero(counts_source.get(key, 0))
		var shortage = counts_source.get("shortage_kinds", [])
		counts["shortage_kinds"] = shortage.duplicate() if shortage is Array else []
	var kinds: Dictionary = {}
	var raw_kinds = data.get("kinds", [])
	if raw_kinds is Array:
		for item in raw_kinds:
			if not (item is Dictionary):
				continue
			var kind := str(item.get("kind", ""))
			if not KIND_ORDER.has(kind):
				continue
			kinds[kind] = _normalize_kind(item)
	var sites: Dictionary = {}
	for kind in KIND_ORDER:
		sites[kind] = []
	var raw_sites = data.get("sites", [])
	if raw_sites is Array:
		for item in raw_sites:
			if not (item is Dictionary):
				continue
			var site_kind := str(item.get("kind", ""))
			if not KIND_ORDER.has(site_kind):
				continue
			(sites[site_kind] as Array).append(item.duplicate(true))
	return {
		"ok": ok,
		"open": open,
		"available": available,
		"workers_available": workers_available,
		"reason": reason,
		"counts": counts,
		"kinds": kinds,
		"sites": sites,
	}


func _normalize_kind(item: Dictionary) -> Dictionary:
	return {
		"kind": str(item.get("kind", "")),
		"source": item.duplicate(true),
		"available": bool(item.get("available", false)),
		"sites": _int_or_zero(item.get("sites", 0)),
		"operational": _int_or_zero(item.get("operational", 0)),
		"incomplete": _int_or_zero(item.get("incomplete", 0)),
		"required_staff": _int_or_zero(item.get("required_staff", 0)),
		"assigned_staff": _int_or_zero(item.get("assigned_staff", 0)),
		"ratio": _float_or_zero(item.get("ratio", 0.0)),
		"status": str(item.get("status", "unavailable")),
		"reason": str(item.get("reason", "")),
		"supply": _float_or_zero(item.get("supply", 0.0)),
		"coverage": _float_or_zero(item.get("coverage", 0.0)),
		"demand": _float_or_zero(item.get("demand", 0.0)),
		"capacity": _float_or_zero(item.get("capacity", 0.0)),
		"covered_buildings": _int_or_zero(item.get("covered_buildings", 0)),
		"uncovered_buildings": _int_or_zero(item.get("uncovered_buildings", 0)),
	}


func _render_state(state: Dictionary) -> void:
	_title.text = _t("base.ui.service_staffing.title", "Service staffing")
	_title.accessibility_name = _clip(
		_t("base.ui.service_staffing.a11y.title", "Civic service staffing"),
		A11Y_NAME_LIMIT
	)
	_title.accessibility_description = _clip(_title.text, A11Y_DESCRIPTION_LIMIT)

	var available := bool(state.get("available", false))
	var reason_code := str(state.get("reason", ""))
	var model := _compute_filter_model(state)
	_apply_filter_controls(model)

	if not available:
		var reason_text := _reason_label_text(reason_code)
		var unavailable_text := _t(
			"base.ui.service_staffing.summary_unavailable",
			"Service staffing unavailable"
		)
		_apply_filter_summary(unavailable_text, unavailable_text, model)
		_reason.text = reason_text
		_reason.accessibility_name = _clip(
			_t("base.ui.service_staffing.a11y.unavailable", "Service staffing unavailable: {reason}", {
				"reason": reason_text,
			}),
			A11Y_NAME_LIMIT
		)
		_reason.accessibility_description = _clip(_reason.text, A11Y_DESCRIPTION_LIMIT)
		for kind in KIND_ORDER:
			var name := _kind_label(kind)
			var header := _t("base.ui.service_staffing.row_unavailable", "{name}: — · {reason}", {
				"name": name,
				"reason": reason_text,
			})
			var row_name := _t(
				"base.ui.service_staffing.a11y.row_unavailable",
				"{name}: not available, {reason}",
				{"name": name, "reason": reason_text}
			)
			_set_row(kind, header, reason_text, "unavailable", row_name, reason_text, reason_code)
		_apply_filter_rows(model)
		_state = state
		_sync_actions()
		_wire_focus_ring()
		return

	var counts: Dictionary = state.get("counts", {})
	var sites: Dictionary = state.get("sites", {})
	var kinds: Dictionary = state.get("kinds", {})
	var operational := _fmt_int(int(counts.get("operational", 0)))
	var incomplete := _fmt_int(int(counts.get("incomplete", 0)))
	var short_count := _fmt_int(int(counts.get("short_kinds", 0)))
	var empty_count := _fmt_int(int(counts.get("empty_kinds", 0)))
	var summary_params := {
		"operational": operational,
		"incomplete": incomplete,
		"short": short_count,
		"empty": empty_count,
	}
	var summary_text := _t(
		"base.ui.service_staffing.summary",
		"{operational} operational · {incomplete} building · {short} short · {empty} empty",
		summary_params
	)
	var summary_a11y := _t(
		"base.ui.service_staffing.a11y.summary",
		"Civic service staffing: {operational} operational, {incomplete} building, {short} short, {empty} empty",
		summary_params
	)
	_apply_filter_summary(summary_text, summary_a11y, model)

	var total_sites := int(counts.get("sites", 0))
	if total_sites == 0:
		_reason.text = _reason_label_text("no_sites")
	else:
		_reason.text = ""
	var reason_a11y := _reason.text
	if reason_a11y.is_empty():
		reason_a11y = _t("base.ui.service_staffing.a11y.title", "Civic service staffing")
	_reason.accessibility_name = _clip(reason_a11y, A11Y_NAME_LIMIT)
	_reason.accessibility_description = _clip(reason_a11y, A11Y_DESCRIPTION_LIMIT)

	for kind in KIND_ORDER:
		var row: Dictionary = kinds.get(kind, _normalize_kind({"kind": kind}))
		var kind_sites: Array = sites.get(kind, [])
		var name := _kind_label(kind)
		var status := str(row.get("status", "unavailable"))
		var site_count := int(row.get("sites", 0))
		var operational_count := int(row.get("operational", 0))
		var incomplete_count := int(row.get("incomplete", 0))
		var required := _fmt_int(int(row.get("required_staff", 0)))
		var assigned := _fmt_int(int(row.get("assigned_staff", 0)))
		var supply := _fmt_float(clampf(float(row.get("supply", 0.0)), 0.0, 1.0) * 100.0, 0)
		var uncovered := _fmt_int(int(row.get("uncovered_buildings", 0)))
		var shown_status := status
		if site_count == 0:
			shown_status = "none"
		var status_label := _status_label(shown_status)
		var header := ""
		var row_name := ""
		var row_reason := str(row.get("reason", ""))
		if site_count == 0:
			header = _t("base.ui.service_staffing.row_none", "{name}: {status}", {
				"name": name,
				"status": status_label,
			})
			row_name = _t("base.ui.service_staffing.a11y.row_none", "{name}: no sites", {
				"name": name,
			})
		elif operational_count == 0 and incomplete_count > 0:
			header = _t(
				"base.ui.service_staffing.row_building",
				"{name}: {status} · {incomplete} building",
				{
					"name": name,
					"status": status_label,
					"incomplete": _fmt_int(incomplete_count),
				}
			)
			row_name = _t(
				"base.ui.service_staffing.a11y.row_building",
				"{name}: {status}, {incomplete} building",
				{
					"name": name,
					"status": status_label,
					"incomplete": _fmt_int(incomplete_count),
				}
			)
		else:
			header = _t(
				"base.ui.service_staffing.row",
				"{name}: {status} · {assigned}/{required} staff · supply {supply}% · uncovered {uncovered}",
				{
					"name": name,
					"status": status_label,
					"assigned": assigned,
					"required": required,
					"supply": supply,
					"uncovered": uncovered,
				}
			)
			row_name = _t(
				"base.ui.service_staffing.a11y.row",
				"{name}: {status}, {assigned} of {required} staff, supply {supply} percent",
				{
					"name": name,
					"status": status_label,
					"assigned": assigned,
					"required": required,
					"supply": supply,
				}
			)
		var detail := _site_lines(kind, kind_sites, bool(state.get("workers_available", false)))
		_set_row(kind, header, detail, shown_status, row_name, detail if not detail.is_empty() else header, row_reason)
	_apply_filter_rows(model)
	_state = state
	_sync_actions()
	_wire_focus_ring()


func _set_row(
	kind: String,
	header: String,
	detail: String,
	status: String,
	a11y_name: String,
	a11y_description: String,
	reason: String = ""
) -> void:
	var button: Button = _row_by_kind[kind]
	var label: Label = _detail_by_kind[kind]
	button.text = header
	label.text = detail
	label.visible = not detail.is_empty()
	var role := DETAIL_ROLE
	match status:
		"staffed":
			role = STAFFED_ROLE
		"short":
			role = SHORT_ROLE
		"empty":
			role = EMPTY_ROLE
		"incomplete":
			role = SHORT_ROLE
		_:
			role = DETAIL_ROLE
	Design.set_color_role(button, &"font_color", role)
	_a11y_names[kind] = _clip(a11y_name, A11Y_NAME_LIMIT)
	var description := a11y_description
	if not reason.is_empty() and status != "staffed" and status != "unavailable":
		description = _reason_label_text(reason) + " · " + description
	_a11y_descriptions[kind] = _clip(description, A11Y_DESCRIPTION_LIMIT)
	button.accessibility_name = _a11y_names[kind]
	button.accessibility_description = _a11y_descriptions[kind]


func _site_lines(kind: String, sites: Array, workers_available: bool) -> String:
	if sites.is_empty():
		return ""
	var lines: Array[String] = []
	var limit := mini(sites.size(), MAX_SITE_LINES_PER_KIND)
	for index in limit:
		var site: Dictionary = sites[index]
		var name := _kind_label(kind)
		var site_id := _fmt_int(_int_or_zero(site.get("placement_id", 0)))
		var tier := _tier_label(str(site.get("tier", "basic")))
		var status := str(site.get("status", "unavailable"))
		var status_label := _status_label(status)
		var required := _fmt_int(_int_or_zero(site.get("required_staff", 0)))
		var assigned := _fmt_int(_int_or_zero(site.get("assigned_staff", 0)))
		var line := ""
		if not bool(site.get("operational", true)):
			var days := _fmt_float(_float_or_zero(site.get("build_days_remaining", 0.0)), 1)
			line = _t(
				"base.ui.service_staffing.site_building",
				"{name} #{id} · {tier} · building {days} d",
				{"name": name, "id": site_id, "tier": tier, "days": days}
			)
		elif not workers_available or status == "unavailable":
			var reason_text := _reason_label_text(str(site.get("reason", "unavailable")))
			line = _t(
				"base.ui.service_staffing.site_unavailable",
				"{name} #{id} · {tier} · — · {reason}",
				{"name": name, "id": site_id, "tier": tier, "reason": reason_text}
			)
		else:
			line = _t(
				"base.ui.service_staffing.site",
				"{name} #{id} · {tier} · {assigned}/{required} staff · {status}",
				{
					"name": name,
					"id": site_id,
					"tier": tier,
					"assigned": assigned,
					"required": required,
					"status": status_label,
				}
			)
		lines.append(line)
	if sites.size() > limit:
		lines.append(_t("base.ui.service_staffing.more", "+{count} more sites", {
			"count": _fmt_int(sites.size() - limit),
		}))
	return "\n".join(lines)


func _reason_label_text(code: String) -> String:
	if code.is_empty():
		return DASH
	return _t(
		"base.ui.service_staffing.reason.%s" % code,
		_missing_reason_fallback(code)
	)


func _missing_reason_fallback(code: String) -> String:
	match code:
		"no_service_store":
			return "No civic service store is open."
		"no_workers_state":
			return "No household workers state is available."
		"no_sites":
			return "No civic service sites yet."
		"site_building":
			return "Site is still under construction."
		"understaffed":
			return "Below required staffing."
		"no_workers":
			return "No workers assigned."
		_:
			return code


func _kind_label(kind: String) -> String:
	return _t("base.ui.service_staffing.kind.%s" % kind, kind.capitalize())


func _tier_label(tier: String) -> String:
	return _t("base.ui.service_staffing.tier.%s" % tier, tier.capitalize())


func _status_label(status: String) -> String:
	return _t("base.ui.service_staffing.status.%s" % status, status.capitalize())


func _refresh_titles() -> void:
	_title.text = _t("base.ui.service_staffing.title", "Service staffing")
	_title.accessibility_name = _clip(
		_t("base.ui.service_staffing.a11y.title", "Civic service staffing"),
		A11Y_NAME_LIMIT
	)
	if _filter_label != null:
		_filter_label.text = _t("base.ui.service_staffing.filter.label", "Status")
	if _copy_button != null:
		_copy_button.text = _t("base.ui.service_staffing.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(_t(
			"base.ui.service_staffing.copy_desc",
			"Copy all service staffing as TSV."
		), A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t(
			"base.ui.service_staffing.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(_t(
			"base.ui.service_staffing.export_desc",
			"Save all service staffing as a TSV file."
		), A11Y_DESCRIPTION_LIMIT)
	if _status != null and not _status_text.is_empty():
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)
	if _live != null:
		_live.accessibility_name = _clip(
			_t("base.ui.service_staffing.a11y.live", "Service staffing announcements"),
			A11Y_NAME_LIMIT
		)
		_live.accessibility_live = A11Y_LIVE_POLITE


func _compute_filter_model(state: Dictionary) -> Dictionary:
	var available := bool(state.get("available", false))
	var kinds: Dictionary = state.get("kinds", {})
	var counts: Dictionary = {
		FILTER_ALL: 0,
		FILTER_STAFFED: 0,
		FILTER_SHORT: 0,
		FILTER_EMPTY: 0,
	}
	var buckets: Dictionary = {}
	for kind in KIND_ORDER:
		var row: Dictionary = kinds.get(kind, _normalize_kind({"kind": kind}))
		var bucket := _kind_bucket(row, available)
		buckets[kind] = bucket
		counts[FILTER_ALL] = int(counts[FILTER_ALL]) + 1
		if bucket == FILTER_STAFFED or bucket == FILTER_SHORT or bucket == FILTER_EMPTY:
			counts[bucket] = int(counts[bucket]) + 1
	var visible: Array[String] = []
	for kind in KIND_ORDER:
		if _filter_mode == FILTER_ALL or str(buckets.get(kind, "")) == _filter_mode:
			visible.append(kind)
	var no_match := _filter_mode != FILTER_ALL and visible.is_empty()
	return {
		"counts": counts,
		"buckets": buckets,
		"visible": visible,
		"shown": visible.size(),
		"all": KIND_ORDER.size(),
		"no_match": no_match,
	}


## Classification follows the row's displayed status so it stays consistent
## with the payload summary counts: unavailable/missing rows, no-site rows,
## and incomplete ("Building") rows are counted in All only and never as
## staffed/short/empty.
func _kind_bucket(row: Dictionary, available: bool) -> String:
	if not available:
		return "unavailable"
	var sites := int(row.get("sites", 0))
	if sites <= 0:
		return "none"
	var operational := int(row.get("operational", 0))
	var incomplete := int(row.get("incomplete", 0))
	if operational == 0 and incomplete > 0:
		return "incomplete"
	match str(row.get("status", "unavailable")):
		FILTER_STAFFED, FILTER_SHORT, FILTER_EMPTY:
			return str(row.get("status", ""))
	return "other"


func _apply_filter_controls(model: Dictionary) -> void:
	_filter_counts = (model.get("counts", {}) as Dictionary).duplicate(true)
	_visible_kinds.clear()
	for kind in model.get("visible", []):
		_visible_kinds.append(str(kind))
	_no_match = bool(model.get("no_match", false))
	_filter_label.text = _t("base.ui.service_staffing.filter.label", "Status")
	if _filter_bar != null:
		_filter_bar.accessibility_name = _clip(
			_t("base.ui.service_staffing.filter.a11y_group", "Filter service staffing by status"),
			A11Y_NAME_LIMIT
		)
		_filter_bar.accessibility_description = _clip(
			_t(
				"base.ui.service_staffing.filter.a11y_group_desc",
				"Status filter: {label}, {shown} of {all} service kinds shown",
				{
					"label": _filter_value_label(_filter_mode),
					"shown": _fmt_int(int(model.get("shown", 0))),
					"all": _fmt_int(int(model.get("all", 0))),
				}
			),
			A11Y_DESCRIPTION_LIMIT
		)
	for mode in FILTER_ORDER:
		var chip: Button = _filter_buttons.get(mode, null)
		if chip == null:
			continue
		chip.text = _filter_chip_text(mode)
		chip.tooltip_text = chip.text
		chip.accessibility_name = _clip(_filter_a11y_name(mode), A11Y_NAME_LIMIT)
		chip.accessibility_description = _clip(
			_filter_a11y_description(mode), A11Y_DESCRIPTION_LIMIT
		)
		chip.set_pressed_no_signal(mode == _filter_mode)
		_style_filter_chip(chip, mode == _filter_mode)
	if _filter_note != null:
		_filter_note.visible = _no_match
		if _no_match:
			_filter_note.text = _t(
				"base.ui.service_staffing.filter.no_match",
				"Status {label}: no service kinds match this filter",
				{"label": _filter_value_label(_filter_mode)}
			)
		else:
			_filter_note.text = ""
		_filter_note.accessibility_name = _clip(_filter_note.text, A11Y_NAME_LIMIT)
		_filter_note.accessibility_description = _clip(
			_filter_note.text, A11Y_DESCRIPTION_LIMIT
		)


func _apply_filter_rows(model: Dictionary) -> void:
	var focused_kind := _focused_kind()
	var visible: Array = model.get("visible", [])
	for kind in KIND_ORDER:
		var section = _sections.get(kind, null)
		if section != null:
			section.visible = visible.has(kind)
	_wire_focus_ring()
	if not focused_kind.is_empty() and not visible.has(focused_kind) \
			and is_inside_tree():
		focus_filter_mode(_filter_mode)


func _apply_filter_summary(
	base_text: String,
	base_a11y_name: String,
	model: Dictionary
) -> void:
	var text := base_text
	var a11y_name := base_a11y_name
	if _filter_mode != FILTER_ALL:
		var label := _filter_value_label(_filter_mode)
		text = _t(
			"base.ui.service_staffing.filter.summary",
			"{base} · {label} filter: {shown} of {all} service kinds",
			{
				"base": base_text,
				"label": label,
				"shown": _fmt_int(int(model.get("shown", 0))),
				"all": _fmt_int(int(model.get("all", 0))),
			}
		)
		var filter_a11y := _t(
			"base.ui.service_staffing.filter.a11y_summary",
			"Status filter {label}: {shown} of {all} service kinds shown",
			{
				"label": label,
				"shown": _fmt_int(int(model.get("shown", 0))),
				"all": _fmt_int(int(model.get("all", 0))),
			}
		)
		a11y_name = _t(
			"base.ui.service_staffing.filter.a11y_summary_join",
			"{base}, {filter}",
			{"base": base_a11y_name, "filter": filter_a11y}
		)
	_summary.text = text
	_summary.accessibility_name = _clip(a11y_name, A11Y_NAME_LIMIT)
	_summary.accessibility_description = _clip(text, A11Y_DESCRIPTION_LIMIT)


func _filter_value_label(mode: String) -> String:
	match mode:
		FILTER_STAFFED:
			return _t("base.ui.service_staffing.status.staffed", "Staffed")
		FILTER_SHORT:
			return _t("base.ui.service_staffing.status.short", "Short")
		FILTER_EMPTY:
			return _t("base.ui.service_staffing.status.empty", "Empty")
	return _t("base.ui.service_staffing.filter.all", "All")


func _filter_chip_text(mode: String) -> String:
	return _t(
		"base.ui.service_staffing.filter.chip",
		"{label} ({count})",
		{
			"label": _filter_value_label(mode),
			"count": _fmt_int(int(_filter_counts.get(mode, 0))),
		}
	)


func _filter_a11y_name(mode: String) -> String:
	return _t(
		"base.ui.service_staffing.filter.a11y",
		"{label}: {count} service kinds",
		{
			"label": _filter_value_label(mode),
			"count": _fmt_int(int(_filter_counts.get(mode, 0))),
		}
	)


func _filter_a11y_description(mode: String) -> String:
	match mode:
		FILTER_STAFFED:
			return _t(
				"base.ui.service_staffing.filter.desc.staffed",
				"Show staffed service kinds."
			)
		FILTER_SHORT:
			return _t(
				"base.ui.service_staffing.filter.desc.short",
				"Show short-staffed service kinds."
			)
		FILTER_EMPTY:
			return _t(
				"base.ui.service_staffing.filter.desc.empty",
				"Show empty service kinds."
			)
	return _t("base.ui.service_staffing.filter.desc.all", "Show all service kinds.")


func _style_filter_chip(chip: Button, selected: bool) -> void:
	Design.set_color_role(chip, &"font_color", "accent" if selected else TEXT_ROLE)
	Design.set_color_role(chip, &"font_focus_color", TEXT_ROLE)
	Design.set_color_role(chip, &"font_hover_color", TEXT_ROLE)
	Design.set_color_role(chip, &"font_pressed_color", "accent" if selected else TEXT_ROLE)
	Design.set_style_role(chip, &"normal", func() -> StyleBox: return _make_chip_box(selected, false))
	Design.set_style_role(chip, &"hover", func() -> StyleBox: return _make_chip_box(false, true))
	Design.set_style_role(chip, &"pressed", func() -> StyleBox: return _make_chip_box(selected, false))
	Design.set_style_role(chip, &"focus", func() -> StyleBox: return _make_focus_ring())


func _make_chip_box(selected: bool, hover: bool) -> StyleBoxFlat:
	var fill: Color = Design.surface_alt()
	var border: Color = Color(Design.border_strong(), 0.7)
	if hover:
		fill = Design.surface_raised()
		border = Design.accent()
	elif selected:
		fill = Color(Design.accent(), 0.18)
		border = Design.accent()
	return Design.box(fill, border, 1, 5, Vector4(6, 2, 6, 2))


func _announce_filter_result() -> void:
	if _live == null:
		return
	var label := _filter_value_label(_filter_mode)
	var model := _compute_filter_model(_state)
	if bool(model.get("no_match", false)):
		_announce(_t(
			"base.ui.service_staffing.filter.announce_none",
			"Status {label}: no service kinds match",
			{"label": label}
		))
		return
	_announce(_t(
		"base.ui.service_staffing.filter.announce",
		"Status {label}: {shown} of {all} service kinds shown",
		{
			"label": label,
			"shown": _fmt_int(int(model.get("shown", 0))),
			"all": _fmt_int(int(model.get("all", 0))),
		}
	))


func _announce(text: String, kind: String = "summary") -> void:
	var clipped := _clip(text, A11Y_NAME_LIMIT)
	_last_announcement = clipped
	_last_announcement_kind = kind
	_announce_count += 1
	_live.text = clipped
	_live.accessibility_name = _clip(
		_t("base.ui.service_staffing.a11y.live", "Service staffing announcements"),
		A11Y_NAME_LIMIT
	)
	_live.accessibility_description = clipped
	_live.accessibility_live = A11Y_LIVE_POLITE


func _focused_kind() -> String:
	for kind in KIND_ORDER:
		var row = _row_by_kind.get(kind, null)
		if row != null and row.has_focus():
			return str(kind)
	return ""


func _on_filter_pressed(mode: String) -> void:
	if not is_visible_in_tree():
		return
	if select_filter(mode):
		focus_filter_mode(_filter_mode)


func _on_row_pressed(kind: String) -> void:
	var button = _row_by_kind.get(kind, null)
	if button != null:
		button.grab_focus()


func _wire_focus_ring() -> void:
	if not is_inside_tree():
		return
	var visible_button: Array[Button] = rows()
	var selected_chip: Button = _filter_buttons.get(
		_filter_mode, _filter_buttons.get(FILTER_ALL, null)
	)
	var selected_path: NodePath = selected_chip.get_path() if selected_chip != null else NodePath()
	var visible_count := visible_button.size()
	for kind in KIND_ORDER:
		var row: Button = _row_by_kind.get(kind, null)
		if row == null:
			continue
		var row_index := -1
		for index in _visible_kinds.size():
			if str(_visible_kinds[index]) == str(kind):
				row_index = index
				break
		if row_index < 0:
			row.focus_neighbor_top = NodePath()
			row.focus_neighbor_bottom = NodePath()
			row.focus_neighbor_left = NodePath()
			row.focus_neighbor_right = NodePath()
			continue
		var previous_path := selected_path
		if row_index > 0:
			previous_path = visible_button[row_index - 1].get_path()
		var next_path := selected_path
		if row_index < visible_count - 1:
			next_path = visible_button[row_index + 1].get_path()
		row.focus_neighbor_top = previous_path
		row.focus_neighbor_bottom = next_path
		row.focus_neighbor_left = NodePath()
		row.focus_neighbor_right = NodePath()
	var chip_paths: Array[NodePath] = []
	for mode in FILTER_ORDER:
		var chip: Button = _filter_buttons.get(mode, null)
		chip_paths.append(chip.get_path() if chip != null else NodePath())
	var rtl := is_layout_rtl()
	for index in FILTER_ORDER.size():
		var mode := FILTER_ORDER[index]
		var chip: Button = _filter_buttons.get(mode, null)
		if chip == null:
			continue
		var previous_path := chip_paths[(index - 1 + FILTER_ORDER.size()) % FILTER_ORDER.size()]
		var next_path := chip_paths[(index + 1) % FILTER_ORDER.size()]
		if rtl:
			var swap := previous_path
			previous_path = next_path
			next_path = swap
		chip.focus_neighbor_left = previous_path
		chip.focus_neighbor_right = next_path
		if visible_count > 0:
			chip.focus_neighbor_top = visible_button[visible_count - 1].get_path()
			chip.focus_neighbor_bottom = visible_button[0].get_path()
		else:
			chip.focus_neighbor_top = chip.get_path()
			chip.focus_neighbor_bottom = chip.get_path()
	_wire_action_neighbors()


func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	_copy_button.focus_neighbor_left = _export_button.get_path()
	_copy_button.focus_neighbor_right = _export_button.get_path()
	_export_button.focus_neighbor_left = _copy_button.get_path()
	_export_button.focus_neighbor_right = _copy_button.get_path()
	var visible := rows()
	var selected_chip: Button = _filter_buttons.get(
		_filter_mode, _filter_buttons.get(FILTER_ALL, null))
	if not visible.is_empty():
		var first_row: Button = visible[0]
		var last_row: Button = visible[visible.size() - 1]
		_copy_button.focus_neighbor_top = last_row.get_path()
		_export_button.focus_neighbor_top = last_row.get_path()
		_copy_button.focus_neighbor_bottom = first_row.get_path()
		_export_button.focus_neighbor_bottom = first_row.get_path()
		return
	var fallback: Control = selected_chip
	if fallback == null:
		fallback = _copy_button
	_copy_button.focus_neighbor_top = fallback.get_path()
	_export_button.focus_neighbor_top = fallback.get_path()
	_copy_button.focus_neighbor_bottom = fallback.get_path()
	_export_button.focus_neighbor_bottom = fallback.get_path()


func _make_focus_ring() -> StyleBoxFlat:
	return Design.box(Color(Design.accent(), 0.14), Design.focus(), 2, 5, Vector4.ZERO)



func _render_action_button(button: Button) -> void:
	var normal := Design.box(
		Color(Design.surface_alt(), 0.72),
		Color(Design.border_strong(), 0.8),
		1, 4, Vector4(4, 4, 4, 4)
	)
	button.add_theme_stylebox_override("normal", normal)
	var hover := Design.box(
		Color(Design.surface_raised(), 0.85),
		Color(Design.accent(), 0.7),
		1, 4, Vector4(4, 4, 4, 4)
	)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _make_focus_ring())
	for item in ["font_color", "font_focus_color", "font_hover_color", "font_pressed_color"]:
		button.add_theme_color_override(item, Design.text())


func _int_or_zero(value) -> int:
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(value)
	if value is String and value.is_valid_int():
		return int(value)
	return 0


func _float_or_zero(value) -> float:
	if value is float and is_finite(value):
		return value
	if value is int:
		return float(value)
	if value is String and value.is_valid_float():
		return float(value)
	return 0.0


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _fmt_float(value: float, decimals: int = 0) -> String:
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
