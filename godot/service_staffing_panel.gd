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

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const STAFFED_COLOR := Color(0.58, 0.82, 0.62)
const SHORT_COLOR := Color(0.96, 0.78, 0.45)
const EMPTY_COLOR := Color(0.95, 0.52, 0.46)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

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


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "ServiceStaffingTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "ServiceStaffingSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	_summary.add_theme_color_override("font_color", TEXT_COLOR)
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
	_filter_label.add_theme_color_override("font_color", DETAIL_COLOR)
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
	_reason.add_theme_color_override("font_color", DETAIL_COLOR)
	_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reason.focus_mode = Control.FOCUS_NONE
	add_child(_reason)

	_filter_note = Label.new()
	_filter_note.name = "ServiceStaffingNoMatch"
	_filter_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_note.add_theme_font_size_override("font_size", 12)
	_filter_note.add_theme_color_override("font_color", SHORT_COLOR)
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
		button.add_theme_font_size_override("font_size", 13)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("focus", _make_focus_ring())
		button.set_meta("service_staffing_kind", kind)
		button.pressed.connect(_on_row_pressed.bind(kind))
		row.add_child(button)

		var detail := Label.new()
		detail.name = "%sSites" % kind.capitalize()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", 11)
		detail.add_theme_color_override("font_color", DETAIL_COLOR)
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		row.add_child(detail)

		_rows.append(button)
		_details.append(detail)
		_row_by_kind[kind] = button
		_detail_by_kind[kind] = detail
		_a11y_names[kind] = ""
		_a11y_descriptions[kind] = ""

	_live = Label.new()
	_live.name = "ServiceStaffingA11y"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	_refresh_titles()
	_render_state(_empty_state())


func _ready() -> void:
	_wire_focus_ring()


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
	return has_row_focus() or has_filter_focus()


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
	if has_filter_focus():
		match action:
			"ui_left":
				return cycle_filter(1 if is_layout_rtl() else -1)
			"ui_right":
				return cycle_filter(-1 if is_layout_rtl() else 1)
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
	if has_filter_focus():
		var mode := focused_filter_mode()
		if mode.is_empty():
			return false
		return select_filter(mode)
	return has_row_focus()


func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not is_visible_in_tree():
		return false
	if code == KEY_A and not ctrl:
		return handle_accept()
	match code:
		KEY_ESCAPE, KEY_B:
			return false
		KEY_UP:
			return handle_pad("ui_up")
		KEY_DOWN:
			return handle_pad("ui_down")
		KEY_LEFT:
			if has_filter_focus():
				return handle_pad("ui_left")
			return handle_pad("ui_up")
		KEY_RIGHT:
			if has_filter_focus():
				return handle_pad("ui_right")
			return handle_pad("ui_down")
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
	var color := DETAIL_COLOR
	match status:
		"staffed":
			color = STAFFED_COLOR
		"short":
			color = SHORT_COLOR
		"empty":
			color = EMPTY_COLOR
		"incomplete":
			color = SHORT_COLOR
		_:
			color = DETAIL_COLOR
	button.add_theme_color_override("font_color", color)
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
	chip.add_theme_color_override(
		"font_color",
		Color(0.98, 0.86, 0.50) if selected else TEXT_COLOR
	)
	chip.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	chip.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	chip.add_theme_color_override(
		"font_pressed_color", Color(0.98, 0.86, 0.50) if selected else TEXT_COLOR
	)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.18, 0.16, 0.11, 0.96) if selected \
		else Color(0.09, 0.12, 0.16, 0.92)
	normal.border_color = FOCUS_BORDER if selected else Color(0.30, 0.36, 0.44, 0.7)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(5)
	normal.content_margin_left = 6.0
	normal.content_margin_right = 6.0
	normal.content_margin_top = 2.0
	normal.content_margin_bottom = 2.0
	chip.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.15, 0.18, 0.22, 0.96)
	hover.border_color = FOCUS_BORDER
	chip.add_theme_stylebox_override("hover", hover)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.18, 0.16, 0.11, 0.96)
	pressed.border_color = Color(0.98, 0.78, 0.25, 0.9)
	chip.add_theme_stylebox_override("pressed", pressed)
	chip.add_theme_stylebox_override("focus", _make_focus_ring())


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


func _announce(text: String) -> void:
	var clipped := _clip(text, A11Y_NAME_LIMIT)
	_last_announcement = clipped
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


func _make_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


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
