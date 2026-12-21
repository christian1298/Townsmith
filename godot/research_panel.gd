extends Control

## Interactive research tree modal for the Mayor HUD (docs/61, docs/101).
##
## Lists every technology node from `research_state(seed)` grouped by age in
## stable age/cost/id order, with a localized name, cost, prerequisites,
## unlocks, and one explicit status: Completed, Available, Age locked,
## Prerequisites missing, or Not enough points. The panel is presentation
## only: opening, browsing, refreshing, searching, and cancelling a
## confirmation never call the bridge or write a store. Only an explicit
## confirmation emits `unlock_requested(id)` for the world to call
## `research_unlock(seed, id)` and refresh from the bridge.
##
## Search and status filter:
##   - A focusable LineEdit and Clear search button filter visible rows live,
##     trimmed and case-insensitively, across localized node name, raw name,
##     node id, localized and raw unlock names/ids, localized and raw
##     prerequisite names/ids, age id/label, cost text/value, and status
##     label/code/key. Empty or whitespace-only queries show every node
##     exactly as before.
##   - A focusable status chip row filters by All, Available, Completed, or
##     Locked (age_locked, prerequisites_missing, and not_enough_points).
##     Chip counts derive from every unique node in the current research
##     state (not just visible rows). A row must match BOTH the search query
##     and the selected status filter. Empty query + All preserves the exact
##     unfiltered order, groups, counts, copy, and behavior.
##   - The status filter resets to All when the modal opens and is preserved
##     across refreshes while open. Groups with no matches are hidden and
##     headers show honest visible/total counts; a true empty tree/unavailable
##     state is distinct from a search/status-filter no-match state. Both
##     filters are session-only presentation state and never mutate the bridge.
##
## Interaction:
##   - Ctrl+R or the focusable Research HUD button toggles the modal; pad
##     MISC3 opens/closes it too, and photo mode hides and blocks it.
##   - On open focus starts on the first row as before. Up from the first row
##     (or Ctrl+F / Shift+Tab) focuses Search; Down from Search/clear/chip
##     enters the rows, Left/Right move the horizontal focus ring across
##     Search, an enabled Clear, and the status chips (RTL-mirrored), and Tab
##     cycles rows and Close with the previous focus ring order. Enter/Space/A
##     activates the focused status chip or row.
##   - While the search field owns focus, typed characters, Space, Backspace,
##     Left/Right, Home/End, and B stay with the LineEdit and never leak to
##     world hotkeys; Esc closes the modal, Tab leaves the field, Up/Down enter
##     rows, Page Up/Page Down and the wheel scroll, and Enter focuses the
##     first matching row.
##   - Up/Down or the D-pad move the gold focus ring between rows, Tab cycles
##     rows and Close, Home/End jump to the ends, Page Up/Page Down and the
##     wheel scroll with clamping at both ends, Enter/Space/A activates an
##     available row or the focused confirm button, and Esc/B closes the
##     confirmation first and then only this modal, returning focus.
##   - An available row opens an inline confirmation naming the node and its
##     exact point cost, with focus defaulting to Cancel.
##   - Completed, age-locked, prerequisite-missing, and unaffordable rows
##     refuse locally with a named reason and never emit an unlock request.
##   - Every focused row/control, confirmation, search result, refusal, unlock,
##     and close announces through a zero-alpha 1x1 polite live region.
##     Accessibility names and descriptions are bounded to 120 characters.
##   - Reduced motion reveals the panel immediately with no tween.

signal unlock_requested(id: String)
signal closed

const WorldI18n = preload("res://world_i18n.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIVE_POLITE := 1
const A11Y_MAX := 120
const OPEN_SECONDS := 0.10
const PANEL_MIN_W := 860.0
const SCROLL_MIN_H := 360.0
const SCROLL_STEP := 48
const SCROLL_PAGE := 240
const SEARCH_MAX_LENGTH := 64
const DAY_SECONDS := 86_400.0
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "research.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576

const AGE_ORDER: Array[String] = [
	"wood", "masonry", "industrial", "modern", "information",
]
const AGE_FALLBACKS := {
	"wood": "Wood",
	"masonry": "Masonry",
	"industrial": "Industrial",
	"modern": "Modern",
	"information": "Information",
}
const STATUS_KEYS := {
	"completed": ["base.ui.research.status.completed", "Completed"],
	"available": ["base.ui.research.status.available", "Available"],
	"age_locked": ["base.ui.research.status.age_locked", "Age locked"],
	"prerequisites_missing": [
		"base.ui.research.status.prerequisites_missing",
		"Prerequisites missing",
	],
	"not_enough_points": [
		"base.ui.research.status.not_enough_points",
		"Not enough points",
	],
}
const STATUS_COLORS := {
	"completed": Color(0.70, 0.95, 0.72),
	"available": Color(0.99, 0.90, 0.55),
	"age_locked": Color(0.64, 0.69, 0.76),
	"prerequisites_missing": Color(0.82, 0.74, 0.94),
	"not_enough_points": Color(0.95, 0.78, 0.55),
}
const STATUS_FILTER_ALL := "all"
const STATUS_FILTER_ORDER: Array[String] = [
	"all", "available", "completed", "locked",
]
const STATUS_FILTER_KEYS := {
	"all": ["base.ui.research.filter.all", "All"],
	"available": ["base.ui.research.filter.available", "Available"],
	"completed": ["base.ui.research.filter.completed", "Completed"],
	"locked": ["base.ui.research.filter.locked", "Locked"],
}
const STATUS_FILTER_LOCKED_CODES: Array[String] = [
	"age_locked", "prerequisites_missing", "not_enough_points",
]
const SORT_DEFAULT := "default"
const SORT_ORDER: Array[String] = [
	"default", "name", "status", "cost", "age",
]
const SORT_KEYS := {
	"default": ["base.ui.research.sort.default", "Default"],
	"name": ["base.ui.research.sort.name", "Name"],
	"status": ["base.ui.research.sort.status", "Status"],
	"cost": ["base.ui.research.sort.cost", "Cost"],
	"age": ["base.ui.research.sort.age", "Age"],
}
const STATUS_SORT_RANK := {
	"available": 0,
	"completed": 1,
	"age_locked": 2,
	"prerequisites_missing": 3,
	"not_enough_points": 4,
}
const NODE_FALLBACKS := {
	"construction.timber_frame": "Timber framing",
	"industry.farming": "Crop farming",
	"utilities.well": "Community wells",
	"construction.masonry": "Masonry construction",
	"utilities.aqueduct": "Aqueducts",
	"services.school": "Schools",
	"industry.factory": "Factories",
	"construction.concrete": "Reinforced concrete",
	"utilities.power": "Power grid",
	"services.hospital": "Hospitals",
	"construction.steel": "Steel frames",
	"utilities.solar": "Solar farms",
	"services.university": "Universities",
	"construction.composite": "Composite cores",
}
const UNLOCK_FALLBACKS := {
	"structure:timber_frame": "Timber frame",
	"building:farm": "Farm",
	"utility:water": "Water",
	"structure:load_bearing_stone": "Load-bearing stone",
	"structure:half_timber": "Half-timbering",
	"structure:load_bearing_brick": "Load-bearing brick",
	"utility:water:large": "Large water",
	"service:school": "School",
	"building:factory": "Factory",
	"structure:reinforced_concrete": "Reinforced concrete",
	"utility:power": "Power",
	"service:hospital": "Hospital",
	"structure:steel_frame": "Steel frame",
	"utility:solar": "Solar",
	"service:university": "University",
	"structure:composite_core": "Composite core",
}

var _i18n
var _open := false
var _last_reveal_instant := true
var _state: Dictionary = {}
var _search_text := ""
var _status_filter := STATUS_FILTER_ALL
var _sort_mode := SORT_DEFAULT
var _filter_updating := false
var _all_order: Array[String] = []
var _default_rank: Dictionary = {}
var _group_totals: Dictionary = {}
var _no_match := false
var _row_order: Array[String] = []
var _rows_by_id: Dictionary = {}
var _row_widgets: Dictionary = {}
var _group_nodes: Array = []
var _row_signature_value := ""
var _focused_kind := ""
var _focused_id := ""
var _focused_chip := ""
var _confirming_id := ""
var _confirm_focus := ""
var _suppress_focus_announce := false
var _unlock_requests := 0
var _confirm_opens := 0
var _refusal_attempts := 0
var _status_text := ""
var _status_is_error := false
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _last_requested_id := ""
var _last_result: Dictionary = {}
var _row_scroll_cache := {}
var _copy_button: Button
var _export_button: Button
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

var _content: Control
var _panel: PanelContainer
var _title: Label
var _subtitle: Label
var _filter_bar: VBoxContainer
var _search_label: Label
var _search_edit: LineEdit
var _clear_button: Button
var _search_result: Label
var _status_filter_label: Label
var _status_chips_row: HBoxContainer
var _status_chip_buttons: Dictionary = {}
var _sort_label: Label
var _sort_indicator: Label
var _sort_chips_row: HBoxContainer
var _sort_chip_buttons: Dictionary = {}
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _empty_label: Label
var _confirm_box: VBoxContainer
var _confirm_label: Label
var _confirm_row: HBoxContainer
var _cancel_button: Button
var _confirm_button: Button
var _status: Label
var _hint: Label
var _close_button: Button
var _a11y: Label


func _ready() -> void:
	if _i18n == null:
		_i18n = WorldI18n.new()
	_build_ui()
	_apply_labels()


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _panel == null:
		return
	if _open:
		_apply_search_change(false)
		_refresh_a11y_descriptions()
	else:
		_apply_labels()


func dispose() -> void:
	if _content != null and is_instance_valid(_content):
		_content.visible = false
	_open = false


func is_open() -> bool:
	return _open


func last_reveal_instant() -> bool:
	return _last_reveal_instant


func live_region() -> Label:
	return _a11y


func panel_node() -> PanelContainer:
	return _panel


func close_button() -> Button:
	return _close_button


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func focused_action() -> String:
	if _open and _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _open and _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func has_action_focus() -> bool:
	return not focused_action().is_empty()


func focus_copy() -> bool:
	return _focus_copy(false)


func focus_export() -> bool:
	return _focus_export(false)


func search_node() -> LineEdit:
	return _search_edit


func clear_button() -> Button:
	return _clear_button


func search_text() -> String:
	return _search_text


func search_active() -> bool:
	return not _search_text.strip_edges().is_empty()


func filter_bar_visible() -> bool:
	return _filter_bar != null and _filter_bar.visible


func search_status_text() -> String:
	return _search_result.text if _search_result != null else ""


func search_status_visible() -> bool:
	return _search_result != null and _search_result.visible


func status_filter() -> String:
	return _status_filter


func status_filter_active() -> bool:
	return _status_filter != STATUS_FILTER_ALL


func filter_active() -> bool:
	return search_active() or status_filter_active()


func status_filter_label_text() -> String:
	return _status_filter_label.text if _status_filter_label != null else ""


func status_chip_ids() -> Array:
	return STATUS_FILTER_ORDER.duplicate()


func status_chip_node(code: String) -> Button:
	if not _status_chip_buttons.has(code):
		return null
	var button = _status_chip_buttons[code]
	if button != null and is_instance_valid(button):
		return button
	return null


func status_chip_text(code: String) -> String:
	var button := status_chip_node(code)
	return button.text if button != null else ""


func status_chip_selected(code: String) -> bool:
	var button := status_chip_node(code)
	return button.button_pressed if button != null else false


func status_chip_counts() -> Dictionary:
	return _status_counts()


func focused_chip() -> String:
	return _focused_chip if _open and _focused_kind == "status_chip" else ""


func sort_mode() -> String:
	return _sort_mode


func sort_active() -> bool:
	return _sort_mode != SORT_DEFAULT


func sort_chip_ids() -> Array:
	return SORT_ORDER.duplicate()


func sort_chip_node(code: String) -> Button:
	if not _sort_chip_buttons.has(code):
		return null
	var button = _sort_chip_buttons[code]
	if button != null and is_instance_valid(button):
		return button
	return null


func sort_chip_text(code: String) -> String:
	var button := sort_chip_node(code)
	return button.text if button != null else ""


func sort_chip_selected(code: String) -> bool:
	var button := sort_chip_node(code)
	return button.button_pressed if button != null else false


func sort_label_text() -> String:
	return _sort_label.text if _sort_label != null else ""


func sort_indicator_text() -> String:
	return _sort_indicator.text if _sort_indicator != null else ""


func focused_sort_chip() -> String:
	return _focused_chip if _open and _focused_kind == "sort_chip" else ""


func filter_status_text() -> String:
	return search_status_text()


func filter_status_visible() -> bool:
	return search_status_visible()


func is_no_match() -> bool:
	return _no_match


func total_count() -> int:
	return _all_order.size()


func title_text() -> String:
	return _title.text if _title != null else ""


func subtitle_text() -> String:
	return _subtitle.text if _subtitle != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func status_text() -> String:
	return _status_text


func status_visible() -> bool:
	return _status != null and _status.visible


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func empty_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func rows_visible() -> bool:
	return _scroll != null and _scroll.visible


func row_count() -> int:
	return _row_order.size()


func row_ids() -> Array:
	return _row_order.duplicate()


func group_ids() -> Array:
	var ids: Array = []
	for entry in _group_nodes:
		ids.append(str((entry as Dictionary).get("id", "")))
	return ids


func group_labels() -> Array:
	var labels: Array = []
	for entry in _group_nodes:
		var heading = (entry as Dictionary).get("heading", null)
		if heading != null and is_instance_valid(heading):
			labels.append((heading as Label).text)
	return labels


func focused_kind() -> String:
	return _focused_kind if _open else ""


func focused_id() -> String:
	return _focused_id if _open else ""


func confirm_open() -> bool:
	return _open and _confirming_id != "" and _confirm_box != null \
		and _confirm_box.visible


func confirm_node_id() -> String:
	return _confirming_id if confirm_open() else ""


func confirm_focus() -> String:
	return _confirm_focus if confirm_open() else ""


func confirm_text() -> String:
	return _confirm_label.text if _confirm_label != null else ""


func cancel_button_text() -> String:
	return _cancel_button.text if _cancel_button != null else ""


func confirm_button_text() -> String:
	return _confirm_button.text if _confirm_button != null else ""


func focus_owner_path() -> String:
	if not is_inside_tree() or get_viewport() == null:
		return ""
	var owner := get_viewport().gui_get_focus_owner()
	return str(owner.get_path()) if owner != null else ""


func row_info(id: String) -> Dictionary:
	if not _rows_by_id.has(id):
		return {}
	return (_rows_by_id[id] as Dictionary).duplicate(true)


func row_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _row_text(_rows_by_id[id])


func row_name(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _node_name(_rows_by_id[id])


func row_cost_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _format_points(float((_rows_by_id[id] as Dictionary).get("cost", 0.0)))


func row_status(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _status_label(_status_code(_rows_by_id[id]))


func row_status_code(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _status_code(_rows_by_id[id])


func row_available(id: String) -> bool:
	if not _rows_by_id.has(id):
		return false
	return bool((_rows_by_id[id] as Dictionary).get("available", false))


func row_prerequisite_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _prerequisites_text(_rows_by_id[id])


func row_unlock_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _unlocks_text(_rows_by_id[id])


func unlock_requests() -> int:
	return _unlock_requests


func confirm_opens() -> int:
	return _confirm_opens


func refusal_attempts() -> int:
	return _refusal_attempts


func last_result() -> Dictionary:
	return _last_result.duplicate(true)


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func focus_ring_style_ok() -> bool:
	for button in [_close_button, _cancel_button, _confirm_button, _clear_button, \
			_copy_button, _export_button]:
		if button == null or not button.has_theme_stylebox_override("focus"):
			return false
	if _search_edit == null or not _search_edit.has_theme_stylebox_override("focus"):
		return false
	for code in STATUS_FILTER_ORDER:
		var chip := status_chip_node(str(code))
		if chip == null or not chip.has_theme_stylebox_override("focus"):
			return false
	for code in SORT_ORDER:
		var sort_chip := sort_chip_node(str(code))
		if sort_chip == null or not sort_chip.has_theme_stylebox_override("focus"):
			return false
	for id in _row_order:
		var row_button := _row_button(str(id))
		if row_button == null or not row_button.has_theme_stylebox_override("focus"):
			return false
	return true


func scroll_offset() -> int:
	return _scroll.scroll_vertical if _scroll != null else 0


func scroll_limit() -> int:
	if _scroll == null:
		return 0
	var bar := _scroll.get_v_scroll_bar()
	return int(maxf(0.0, bar.max_value - bar.page))


func scroll_to_start() -> void:
	if _scroll != null:
		_scroll.scroll_vertical = 0


func scroll_to_end() -> void:
	if _scroll != null:
		_scroll.scroll_vertical = scroll_limit()


func accessibility_snapshot() -> Dictionary:
	var groups: Array = []
	for entry in _group_nodes:
		var heading = (entry as Dictionary).get("heading", null)
		if heading == null or not is_instance_valid(heading):
			continue
		groups.append({
			"id": str((entry as Dictionary).get("id", "")),
			"name": _bounded((heading as Label).accessibility_name),
			"description": _bounded((heading as Label).accessibility_description),
		})
	var counts := _status_counts()
	var status_chips: Array = []
	for code in STATUS_FILTER_ORDER:
		var chip := status_chip_node(str(code))
		status_chips.append({
			"id": str(code),
			"text": _bounded(chip.text) if chip != null else "",
			"name": _bounded(str(chip.accessibility_name)) if chip != null else "",
			"description": _bounded(str(chip.accessibility_description)) \
				if chip != null else "",
			"selected": chip.button_pressed if chip != null else false,
			"count": int(counts.get(str(code), 0)),
		})
	var sort_chips: Array = []
	for code in SORT_ORDER:
		var sort_chip := sort_chip_node(str(code))
		sort_chips.append({
			"id": str(code),
			"text": _bounded(sort_chip.text) if sort_chip != null else "",
			"name": _bounded(str(sort_chip.accessibility_name)) \
				if sort_chip != null else "",
			"description": _bounded(str(sort_chip.accessibility_description)) \
				if sort_chip != null else "",
			"selected": sort_chip.button_pressed if sort_chip != null else false,
		})
	var rows: Array = []
	for id in _row_order:
		var button := _row_button(str(id))
		var info: Dictionary = _rows_by_id.get(str(id), {})
		rows.append({
			"id": str(id),
			"name": _bounded(str(button.accessibility_name)) if button != null else "",
			"description": _bounded(str(button.accessibility_description)) if button != null else "",
			"status": _bounded(_status_label(_status_code(info))),
			"status_code": _status_code(info),
			"available": bool(info.get("available", false)),
			"cost_text": _bounded(_format_points(float(info.get("cost", 0.0)))),
			"prerequisite_text": _bounded(_prerequisites_text(info)),
			"unlock_text": _bounded(_unlocks_text(info)),
		})
	return {
		"title": _bounded(_title.accessibility_name) if _title != null else "",
		"panel": _bounded(accessibility_name),
		"description": _bounded(accessibility_description),
		"subtitle": _bounded(_subtitle.text) if _subtitle != null else "",
		"hint": _bounded(_hint.accessibility_name) if _hint != null else "",
		"empty": _bounded(_empty_label.text) if _empty_label != null else "",
		"status": _bounded(_status_text),
		"live": _bounded(_a11y.accessibility_name) if _a11y != null else "",
		"close": _bounded(_close_button.accessibility_name) if _close_button != null else "",
		"copy": _bounded(_copy_button.accessibility_name) if _copy_button != null else "",
		"copy_desc": _bounded(_copy_button.accessibility_description) \
			if _copy_button != null else "",
		"export": _bounded(_export_button.accessibility_name) if _export_button != null else "",
		"export_desc": _bounded(_export_button.accessibility_description) \
			if _export_button != null else "",
		"copy_visible": _copy_button != null and _copy_button.visible,
		"export_visible": _export_button != null and _export_button.visible,
		"copy_enabled": _copy_button != null and not _copy_button.disabled,
		"export_enabled": _export_button != null and not _export_button.disabled,
		"search": _bounded(_search_edit.accessibility_name) if _search_edit != null else "",
		"search_placeholder": _bounded(_search_edit.placeholder_text) \
			if _search_edit != null else "",
		"search_desc": _bounded(_search_edit.accessibility_description) \
			if _search_edit != null else "",
		"clear": _bounded(_clear_button.accessibility_name) if _clear_button != null else "",
		"clear_desc": _bounded(_clear_button.accessibility_description) \
			if _clear_button != null else "",
		"search_status": _bounded(_search_result.text) if _search_result != null else "",
		"status_filter": _status_filter,
		"status_filter_label": _bounded(_status_filter_label.text) \
			if _status_filter_label != null else "",
		"status_filter_label_desc": _bounded(
			_status_filter_label.accessibility_description
		) if _status_filter_label != null else "",
		"status_chips": status_chips,
		"status_counts": counts.duplicate(true),
		"sort": _sort_mode,
		"sort_label": _bounded(_sort_label.text) if _sort_label != null else "",
		"sort_label_desc": _bounded(
			_sort_label.accessibility_description
		) if _sort_label != null else "",
		"sort_indicator": _bounded(_sort_indicator.text) \
			if _sort_indicator != null else "",
		"sort_chips": sort_chips,
		"filtered": filter_active(),
		"no_match": _no_match,
		"shown": _row_order.size(),
		"total": _all_order.size(),
		"groups": groups,
		"rows": rows,
		"confirm": {
			"open": confirm_open(),
			"text": _bounded(_confirm_label.text) if _confirm_label != null else "",
			"description": _bounded(_confirm_label.accessibility_description) \
				if _confirm_label != null else "",
			"cancel": _bounded(_cancel_button.accessibility_name) \
				if _cancel_button != null else "",
			"cancel_description": _bounded(_cancel_button.accessibility_description) \
				if _cancel_button != null else "",
			"confirm": _bounded(_confirm_button.accessibility_name) \
				if _confirm_button != null else "",
			"confirm_description": _bounded(_confirm_button.accessibility_description) \
				if _confirm_button != null else "",
		},
	}


## Open the modal with a fresh research snapshot. A failed or empty tree is a
## normal open state: it shows the localized reason and focuses Close.
func open(state: Dictionary = {}) -> bool:
	if _panel == null or _open:
		return false
	_open = true
	_content.visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_state = state.duplicate(true)
	_status_text = ""
	_status_is_error = false
	_focused_kind = ""
	_focused_id = ""
	_focused_chip = ""
	_confirming_id = ""
	_confirm_focus = ""
	_last_requested_id = ""
	_last_result = {}
	_last_announcement = ""
	_last_announcement_kind = ""
	_search_text = ""
	_status_filter = STATUS_FILTER_ALL
	_sort_mode = SORT_DEFAULT
	_filter_updating = false
	_no_match = false
	_sync_search_field()
	_row_signature_value = _row_signature()
	_rebuild_rows()
	_apply_labels()
	_initial_focus(false)
	_last_reveal_instant = UiMotion.duration(OPEN_SECONDS) <= 0.0
	if _last_reveal_instant:
		_panel.modulate.a = 1.0
	else:
		UiMotion.fade_in(_panel, OPEN_SECONDS)
	_announce_open()
	return true


func close() -> bool:
	if not _open:
		return false
	_reset_confirm()
	_open = false
	_content.visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if is_inside_tree() and get_viewport() != null:
		var owner := get_viewport().gui_get_focus_owner()
		if owner != null and is_ancestor_of(owner):
			owner.release_focus()
	_status_text = ""
	_status_is_error = false
	_focused_chip = ""
	if _status != null:
		_status.text = ""
		_status.visible = false
	_announce(_t("base.ui.research.closed", "Research closed."), "close")
	closed.emit()
	return true


## Rebuild rows from a new state while preserving focus and an open
## confirmation when the node stays available. Never mutates the bridge.
func refresh(state: Dictionary = {}) -> int:
	if _panel == null:
		return 0
	_state = state.duplicate(true)
	var signature := _row_signature()
	if signature != _row_signature_value or _all_order.is_empty():
		_row_signature_value = signature
		_rebuild_rows()
	_apply_labels()
	if _open:
		if _confirming_id != "":
			if not _rows_by_id.has(_confirming_id) \
					or not _row_order.has(_confirming_id) \
					or not bool((_rows_by_id[_confirming_id] as Dictionary).get("available", false)):
				_cancel_confirm(false)
			else:
				_apply_confirm()
				_focus_confirm(_confirm_focus if _confirm_focus != "" else "cancel", false)
		else:
			_restore_focus()
	return _row_order.size()


## World answer after a confirmation called `research_unlock(seed, id)`.
func report_unlock(result: Dictionary) -> void:
	_last_result = result.duplicate(true)
	var id := str(result.get("node", _last_requested_id))
	if id.is_empty():
		id = _last_requested_id
	var info: Dictionary = _rows_by_id.get(id, {})
	var name := _node_name(info) if not info.is_empty() else str(result.get("name", id))
	if bool(result.get("ok", false)):
		var cost := float(result.get("spent", info.get("cost", 0.0)))
		var msg := _t(
			"base.ui.research.unlocked",
			"Researched {name} · spent {cost} points.",
			{"name": name, "cost": _format_points(cost)}
		)
		_set_status(msg, false)
		_announce(msg, "unlock")
		return
	var code := str(result.get("error_code", result.get("error", "unknown")))
	var msg := _refusal_text(id, code)
	_set_status(msg, true)
	_announce(msg, "refused")


## Cancel an open confirmation without calling the bridge. Returns true only
## when a confirmation was open.
func cancel_confirm() -> bool:
	return _cancel_confirm(true)


func confirm_unlock() -> bool:
	return _confirm_unlock()


# --- input -----------------------------------------------------------------

func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not _open:
		return false
	if ctrl and not shift and code == KEY_C:
		copy_research()
		return true
	if _confirming_id != "":
		match code:
			KEY_ESCAPE, KEY_B:
				cancel_confirm()
				return true
			KEY_TAB:
				_move_confirm_focus(-1 if shift else 1)
				return true
			KEY_LEFT, KEY_UP:
				_move_confirm_focus(-1)
				return true
			KEY_RIGHT, KEY_DOWN:
				_move_confirm_focus(1)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
				_activate_confirm()
				return true
		return false
	if ctrl and code == KEY_F:
		if filter_bar_visible():
			_focus_search(true)
			return true
		return false
	# While the search field owns focus, typed characters, Space, Backspace,
	# Left/Right cursor keys, Home/End, and B stay with the LineEdit (return
	# false so the GUI field receives them and they never leak to world
	# hotkeys). Only modal navigation keys are claimed here.
	if _focused_kind == "search":
		match code:
			KEY_ESCAPE:
				close()
				return true
			KEY_TAB:
				_cycle_focus(-1 if shift else 1)
				return true
			KEY_UP:
				_move_rows(-1)
				return true
			KEY_DOWN:
				_move_rows(1)
				return true
			KEY_PAGEUP:
				_scroll_by(-SCROLL_PAGE)
				return true
			KEY_PAGEDOWN:
				_scroll_by(SCROLL_PAGE)
				return true
			KEY_ENTER, KEY_KP_ENTER:
				if not _row_order.is_empty():
					_focus_row(_row_order[0], true)
				return true
		return false
	if _focused_kind == "copy" or _focused_kind == "export":
		match code:
			KEY_ESCAPE, KEY_B:
				close()
				return true
			KEY_TAB:
				_cycle_focus(-1 if shift else 1)
				return true
			KEY_LEFT, KEY_RIGHT:
				_move_action_controls(-1 if code == KEY_LEFT else 1)
				return true
			KEY_UP:
				_move_rows(-1)
				return true
			KEY_DOWN:
				_move_rows(1)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
				_activate_focused()
				return true
		return false
	if _focused_kind == "clear":
		match code:
			KEY_ESCAPE, KEY_B:
				close()
				return true
			KEY_TAB:
				_cycle_focus(-1 if shift else 1)
				return true
			KEY_LEFT, KEY_RIGHT:
				_move_filter_controls(-1 if code == KEY_LEFT else 1)
				return true
			KEY_UP:
				_move_rows(-1)
				return true
			KEY_DOWN:
				_move_rows(1)
				return true
			KEY_PAGEUP:
				_scroll_by(-SCROLL_PAGE)
				return true
			KEY_PAGEDOWN:
				_scroll_by(SCROLL_PAGE)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
				_activate_clear()
				return true
		return false
	if _focused_kind == "status_chip":
		match code:
			KEY_ESCAPE, KEY_B:
				close()
				return true
			KEY_TAB:
				_cycle_focus(-1 if shift else 1)
				return true
			KEY_LEFT, KEY_RIGHT:
				_move_filter_controls(-1 if code == KEY_LEFT else 1)
				return true
			KEY_UP:
				_move_rows(-1)
				return true
			KEY_DOWN:
				_move_rows(1)
				return true
			KEY_PAGEUP:
				_scroll_by(-SCROLL_PAGE)
				return true
			KEY_PAGEDOWN:
				_scroll_by(SCROLL_PAGE)
				return true
			KEY_HOME:
				_focus_status_chip(STATUS_FILTER_ORDER[0], true)
				return true
			KEY_END:
				_focus_status_chip(
					STATUS_FILTER_ORDER[STATUS_FILTER_ORDER.size() - 1], true
				)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
				_activate_status_chip()
				return true
		return false
	if _focused_kind == "sort_chip":
		match code:
			KEY_ESCAPE, KEY_B:
				close()
				return true
			KEY_TAB:
				_cycle_focus(-1 if shift else 1)
				return true
			KEY_LEFT, KEY_RIGHT:
				_move_filter_controls(-1 if code == KEY_LEFT else 1)
				return true
			KEY_UP:
				_move_rows(-1)
				return true
			KEY_DOWN:
				_move_rows(1)
				return true
			KEY_PAGEUP:
				_scroll_by(-SCROLL_PAGE)
				return true
			KEY_PAGEDOWN:
				_scroll_by(SCROLL_PAGE)
				return true
			KEY_HOME:
				_focus_sort_chip(SORT_ORDER[0], true)
				return true
			KEY_END:
				_focus_sort_chip(
					SORT_ORDER[SORT_ORDER.size() - 1], true
				)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
				_activate_sort_chip()
				return true
		return false
	match code:
		KEY_ESCAPE, KEY_B:
			close()
			return true
		KEY_TAB:
			_cycle_focus(-1 if shift else 1)
			return true
		KEY_UP:
			_move_rows(-1)
			return true
		KEY_DOWN:
			_move_rows(1)
			return true
		KEY_PAGEUP:
			_scroll_by(-SCROLL_PAGE)
			return true
		KEY_PAGEDOWN:
			_scroll_by(SCROLL_PAGE)
			return true
		KEY_HOME:
			_focus_edge(true)
			return true
		KEY_END:
			_focus_edge(false)
			return true
		KEY_LEFT, KEY_RIGHT:
			if _focused_kind == "close":
				return _move_action_controls(-1 if code == KEY_LEFT else 1)
			return false
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
			_activate_focused()
			return true
	return false


func handle_pad(action: String) -> bool:
	if not _open:
		return false
	if _confirming_id != "":
		match action:
			"ui_cancel":
				cancel_confirm()
				return true
			"ui_accept":
				_activate_confirm()
				return true
			"ui_left", "ui_up":
				_move_confirm_focus(-1)
				return true
			"ui_right", "ui_down":
				_move_confirm_focus(1)
				return true
		return false
	if _focused_kind == "search" or _focused_kind == "clear" \
			or _focused_kind == "status_chip" or _focused_kind == "sort_chip":
		match action:
			"ui_cancel":
				close()
				return true
			"ui_up":
				_move_rows(-1)
				return true
			"ui_down":
				_move_rows(1)
				return true
			"ui_left":
				_move_filter_controls(-1)
				return true
			"ui_right":
				_move_filter_controls(1)
				return true
			"ui_accept":
				if _focused_kind == "clear":
					_activate_clear()
				elif _focused_kind == "status_chip":
					_activate_status_chip()
				elif _focused_kind == "sort_chip":
					_activate_sort_chip()
				elif not _row_order.is_empty():
					_focus_row(_row_order[0], true)
				return true
		return false
	if _focused_kind == "copy" or _focused_kind == "export" \
			or _focused_kind == "close":
		match action:
			"ui_cancel":
				close()
				return true
			"ui_left":
				_move_action_controls(-1)
				return true
			"ui_right":
				_move_action_controls(1)
				return true
			"ui_up":
				_move_rows(-1)
				return true
			"ui_down":
				_move_rows(1)
				return true
			"ui_accept":
				_activate_focused()
				return true
		return false
	match action:
		"ui_up":
			_move_rows(-1)
			return true
		"ui_down":
			_move_rows(1)
			return true
		"ui_accept":
			_activate_focused()
			return true
		"ui_cancel":
			close()
			return true
	return false


func handle_joy_button(button: int) -> bool:
	match button:
		JOY_BUTTON_DPAD_UP:
			return handle_pad("ui_up")
		JOY_BUTTON_DPAD_DOWN:
			return handle_pad("ui_down")
		JOY_BUTTON_DPAD_LEFT:
			return handle_pad("ui_left")
		JOY_BUTTON_DPAD_RIGHT:
			return handle_pad("ui_right")
		JOY_BUTTON_A:
			return handle_pad("ui_accept")
		JOY_BUTTON_B:
			return handle_pad("ui_cancel")
	return false


func handle_wheel(button: int) -> bool:
	if not _open:
		return false
	if button == MOUSE_BUTTON_WHEEL_UP:
		_scroll_by(-SCROLL_STEP)
		return true
	if button == MOUSE_BUTTON_WHEEL_DOWN:
		_scroll_by(SCROLL_STEP)
		return true
	return false


func _move_rows(step: int) -> void:
	if _row_order.is_empty():
		if _focused_kind == "search" or _focused_kind == "clear":
			if filter_bar_visible():
				_focus_search(true)
			else:
				_focus_close(true)
		else:
			_focus_close(true)
		return
	if _focused_kind == "search" or _focused_kind == "clear" \
			or _focused_kind == "status_chip" or _focused_kind == "sort_chip":
		var target := _row_order[0] if step >= 0 else _row_order[_row_order.size() - 1]
		_focus_row(target, true)
		return
	if _focused_kind == "close":
		var edge := _row_order[0] if step >= 0 else _row_order[_row_order.size() - 1]
		_focus_row(edge, true)
		return
	if _focused_kind == "copy" or _focused_kind == "export":
		if step < 0:
			if not _row_order.is_empty():
				_focus_row(_row_order[_row_order.size() - 1], true)
			else:
				_focus_close(true)
		else:
			_focus_close(true)
		return
	var index := _row_order.find(_focused_id)
	if index < 0:
		index = 0 if step >= 0 else _row_order.size() - 1
	if step < 0 and index == 0 and filter_bar_visible():
		_focus_search(true)
		return
	var next := posmod(index + step, _row_order.size())
	_focus_row(_row_order[next], true)


func _cycle_focus(step: int) -> void:
	if _focused_kind == "sort_chip":
		var sort_index := SORT_ORDER.find(_focused_chip)
		if sort_index < 0:
			sort_index = 0
		if step > 0:
			if sort_index < SORT_ORDER.size() - 1:
				_focus_sort_chip(SORT_ORDER[sort_index + 1], true)
			else:
				_cycle_rows_ring(step)
		else:
			if sort_index > 0:
				_focus_sort_chip(SORT_ORDER[sort_index - 1], true)
			elif _focus_status_chip(
				STATUS_FILTER_ORDER[STATUS_FILTER_ORDER.size() - 1], true
			):
				pass
			elif _clear_enabled():
				_focus_clear(true)
			else:
				_focus_search(true)
		return
	if _focused_kind == "status_chip":
		var chip_index := STATUS_FILTER_ORDER.find(_focused_chip)
		if chip_index < 0:
			chip_index = 0
		if step > 0:
			if chip_index < STATUS_FILTER_ORDER.size() - 1:
				_focus_status_chip(STATUS_FILTER_ORDER[chip_index + 1], true)
			else:
				for code in SORT_ORDER:
					if _focus_sort_chip(str(code), true):
						return
				_cycle_rows_ring(step)
		else:
			if chip_index > 0:
				_focus_status_chip(STATUS_FILTER_ORDER[chip_index - 1], true)
			elif _clear_enabled():
				_focus_clear(true)
			else:
				_focus_search(true)
		return
	if _focused_kind == "search":
		if step > 0:
			if _clear_enabled():
				_focus_clear(true)
				return
			for code in STATUS_FILTER_ORDER:
				if _focus_status_chip(str(code), true):
					return
			for code in SORT_ORDER:
				if _focus_sort_chip(str(code), true):
					return
			_cycle_rows_ring(step)
		else:
			_focus_close(true)
		return
	if _focused_kind == "clear":
		if step < 0:
			_focus_search(true)
		else:
			_cycle_rows_ring(step)
		return
	if _focused_kind == "copy" or _focused_kind == "export":
		if step > 0:
			_focus_close(true)
		else:
			_cycle_rows_ring(step)
		return
	if _focused_kind == "row" and step < 0 and not _row_order.is_empty() \
			and _focused_id == _row_order[0] and filter_bar_visible():
		_focus_search(true)
		return
	_cycle_rows_ring(step)


func _cycle_rows_ring(step: int) -> void:
	if _row_order.is_empty():
		if filter_bar_visible() and _focused_kind != "close":
			_focus_search(true)
		else:
			_focus_close(true)
		return
	if _focused_kind != "row" and _focused_kind != "close":
		if step >= 0:
			_focus_row(_row_order[0], true)
		else:
			_focus_row(_row_order[_row_order.size() - 1], true)
		return
	var ring: Array[String] = _row_order.duplicate()
	ring.append("__close__")
	var current := "__close__" if _focused_kind == "close" else _focused_id
	var index := ring.find(current)
	if index < 0:
		index = 0 if step >= 0 else ring.size() - 1
	else:
		index = posmod(index + step, ring.size())
	if str(ring[index]) == "__close__":
		_focus_close(true)
	else:
		_focus_row(str(ring[index]), true)


func _move_filter_controls(step: int) -> bool:
	if not _open or not filter_bar_visible():
		return false
	var effective := -step if is_layout_rtl() else step
	var ring: Array[String] = ["search"]
	if _clear_enabled():
		ring.append("clear")
	for code in STATUS_FILTER_ORDER:
		var chip := status_chip_node(str(code))
		if chip != null and not chip.disabled:
			ring.append("chip:%s" % str(code))
	for code in SORT_ORDER:
		var sort_chip := sort_chip_node(str(code))
		if sort_chip != null and not sort_chip.disabled:
			ring.append("sort:%s" % str(code))
	var current := ""
	match _focused_kind:
		"search":
			current = "search"
		"clear":
			current = "clear"
		"status_chip":
			current = "chip:%s" % _focused_chip
		"sort_chip":
			current = "sort:%s" % _focused_chip
		_:
			return false
	var index := ring.find(current)
	if index < 0:
		index = 0
	var token := str(ring[posmod(index + effective, ring.size())])
	if token == "search":
		return _focus_search(true)
	if token == "clear":
		return _focus_clear(true)
	if token.begins_with("chip:"):
		return _focus_status_chip(token.substr(5), true)
	if token.begins_with("sort:"):
		return _focus_sort_chip(token.substr(5), true)
	return false


func _focus_edge(first: bool) -> void:
	if _row_order.is_empty():
		_focus_close(true)
		return
	if first:
		_focus_row(_row_order[0], true)
	else:
		_focus_row(_row_order[_row_order.size() - 1], true)


func _activate_focused() -> void:
	if _focused_kind == "close":
		close()
		return
	if _focused_kind == "copy":
		copy_research()
		return
	if _focused_kind == "export":
		export_research()
		return
	if _focused_kind == "search":
		if not _row_order.is_empty():
			_focus_row(_row_order[0], true)
		return
	if _focused_kind == "clear":
		_activate_clear()
		return
	if _focused_kind == "status_chip":
		_activate_status_chip()
		return
	if _focused_kind == "sort_chip":
		_activate_sort_chip()
		return
	var id := _focused_id
	if id == "" and not _row_order.is_empty():
		id = _row_order[0]
	if id == "":
		close()
		return
	_activate_row(id)


func _activate_row(id: String) -> void:
	if not _rows_by_id.has(id) or not _row_order.has(id):
		return
	var info: Dictionary = _rows_by_id[id]
	if not bool(info.get("available", false)):
		_refuse_row(id)
		return
	_open_confirm(id)


func _on_row_pressed(id: String) -> void:
	if not _open or _confirming_id != "" or not _row_order.has(id):
		return
	_focus_row(id, false)
	_activate_row(id)


func _on_row_focus_entered(id: String) -> void:
	if _suppress_focus_announce or not _open or _confirming_id != "":
		return
	_focused_kind = "row"
	_focused_id = id
	_focused_chip = ""
	_apply_hint()
	var button := _row_button(id)
	if button != null:
		_announce(_bounded(str(button.accessibility_name)), "focus")


func _on_close_focus_entered() -> void:
	if _suppress_focus_announce or not _open or _confirming_id != "":
		return
	_focused_kind = "close"
	_focused_id = ""
	_focused_chip = ""
	_apply_hint()
	if _close_button != null:
		_announce(_bounded(str(_close_button.accessibility_name)), "focus")


func _on_copy_focus_entered() -> void:
	if _suppress_focus_announce or not _open or _confirming_id != "":
		return
	_focused_kind = "copy"
	_focused_id = ""
	_focused_chip = ""
	_apply_hint()
	if _copy_button != null:
		_announce(_bounded(str(_copy_button.accessibility_name)), "focus")


func _on_export_focus_entered() -> void:
	if _suppress_focus_announce or not _open or _confirming_id != "":
		return
	_focused_kind = "export"
	_focused_id = ""
	_focused_chip = ""
	_apply_hint()
	if _export_button != null:
		_announce(_bounded(str(_export_button.accessibility_name)), "focus")


func _on_search_focus_entered() -> void:
	if _suppress_focus_announce or not _open or _confirming_id != "":
		return
	_focused_kind = "search"
	_focused_id = ""
	_focused_chip = ""
	_apply_hint()
	if _search_edit != null:
		_announce(_bounded(str(_search_edit.accessibility_name)), "focus")


func _on_clear_focus_entered() -> void:
	if _suppress_focus_announce or not _open or _confirming_id != "":
		return
	_focused_kind = "clear"
	_focused_id = ""
	_focused_chip = ""
	_apply_hint()
	if _clear_button != null:
		_announce(_bounded(str(_clear_button.accessibility_name)), "focus")


func _on_status_chip_focus_entered(code: String) -> void:
	if _suppress_focus_announce or not _open or _confirming_id != "":
		return
	_focused_kind = "status_chip"
	_focused_id = ""
	_focused_chip = code
	_apply_hint()
	var chip := status_chip_node(code)
	if chip != null:
		_announce(_bounded(str(chip.accessibility_name)), "focus")


func _on_sort_chip_focus_entered(code: String) -> void:
	if _suppress_focus_announce or not _open or _confirming_id != "":
		return
	_focused_kind = "sort_chip"
	_focused_id = ""
	_focused_chip = code
	_apply_hint()
	var sort_chip := sort_chip_node(code)
	if sort_chip != null:
		_announce(_bounded(str(sort_chip.accessibility_name)), "focus")


func _on_cancel_focus_entered() -> void:
	if _suppress_focus_announce or not _open or _confirming_id == "":
		return
	_confirm_focus = "cancel"
	if _cancel_button != null:
		_announce(_bounded(str(_cancel_button.accessibility_name)), "focus")


func _on_confirm_button_focus_entered() -> void:
	if _suppress_focus_announce or not _open or _confirming_id == "":
		return
	_confirm_focus = "confirm"
	if _confirm_button != null:
		_announce(_bounded(str(_confirm_button.accessibility_name)), "focus")


func _open_confirm(id: String) -> void:
	if not _rows_by_id.has(id) or not _row_order.has(id):
		return
	if not bool((_rows_by_id[id] as Dictionary).get("available", false)):
		_refuse_row(id)
		return
	_confirming_id = id
	_confirm_focus = "cancel"
	_confirm_opens += 1
	_confirm_box.visible = true
	_reset_confirm_text()
	_apply_labels()
	_focus_confirm("cancel", false)
	_announce(_bounded(_confirm_label.text), "confirm_open")


func _close_confirm_visual() -> void:
	_confirming_id = ""
	_confirm_focus = ""
	if _confirm_box != null:
		_confirm_box.visible = false
	_reset_confirm_text()


func _reset_confirm_text() -> void:
	if _confirm_label != null:
		_confirm_label.text = ""
		_confirm_label.accessibility_name = ""
		_confirm_label.accessibility_description = ""
	if _cancel_button != null:
		_cancel_button.accessibility_description = ""
	if _confirm_button != null:
		_confirm_button.accessibility_description = ""


func _cancel_confirm(announce: bool) -> bool:
	if _confirming_id == "":
		return false
	var id := _confirming_id
	var info: Dictionary = _rows_by_id.get(id, {})
	var name := _node_name(info) if not info.is_empty() else id
	_close_confirm_visual()
	if announce:
		var msg := _t(
			"base.ui.research.cancelled",
			"Unlock cancelled: {name}.",
			{"name": name}
		)
		_set_status(msg, false)
		_announce(msg, "cancel")
	if _open:
		if _rows_by_id.has(id) and _focus_row(id, false):
			pass
		else:
			_restore_focus()
	_apply_labels()
	return true


func _activate_confirm() -> void:
	if _confirming_id == "":
		return
	if _confirm_focus == "confirm":
		_confirm_unlock()
	else:
		_cancel_confirm(true)


func _move_confirm_focus(step: int) -> void:
	if _confirming_id == "":
		return
	var current := "cancel" if _confirm_focus != "confirm" else "confirm"
	var next := "confirm" if current == "cancel" else "cancel"
	# Two controls wrap in both directions; step only documents intent.
	if step == 0:
		return
	_focus_confirm(next, true)


func _confirm_unlock() -> bool:
	if _confirming_id == "":
		return false
	var id := _confirming_id
	var info: Dictionary = _rows_by_id.get(id, {})
	if info.is_empty() or not _row_order.has(id):
		_close_confirm_visual()
		_apply_labels()
		if _open:
			_restore_focus()
		return false
	if not bool(info.get("available", false)):
		_close_confirm_visual()
		_focus_row(id, false)
		_apply_labels()
		_refuse_row(id)
		return false
	_last_requested_id = id
	_close_confirm_visual()
	_focus_row(id, false)
	_apply_labels()
	_unlock_requests += 1
	unlock_requested.emit(id)
	return true


func _refuse_row(id: String) -> void:
	var info: Dictionary = _rows_by_id.get(id, {})
	if info.is_empty():
		return
	_refusal_attempts += 1
	var code := _status_code(info)
	var msg := _refusal_text(id, code)
	_set_status(msg, true)
	_announce(msg, "refused")


# --- focus ----------------------------------------------------------------

func _row_button(id: String) -> Button:
	if not _row_widgets.has(id):
		return null
	var widget: Dictionary = _row_widgets[id]
	var button = widget.get("button", null)
	if button != null and is_instance_valid(button):
		return button
	return null


func _focus_row(id: String, announce: bool = true) -> bool:
	if not _open or _confirming_id != "" or not _row_order.has(id):
		return false
	var button := _row_button(id)
	if button == null or not is_instance_valid(button) or button.disabled:
		return false
	if button.focus_mode == Control.FOCUS_NONE:
		return false
	_focused_kind = "row"
	_focused_id = id
	_focused_chip = ""
	_suppress_focus_announce = true
	button.grab_focus()
	if _scroll != null:
		_scroll.ensure_control_visible(button)
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(button.accessibility_name)), "focus")
	return true


func _focus_close(announce: bool = true) -> void:
	if not _open or _confirming_id != "" or _close_button == null \
			or not is_instance_valid(_close_button):
		return
	_focused_kind = "close"
	_focused_id = ""
	_focused_chip = ""
	_suppress_focus_announce = true
	_close_button.grab_focus()
	_suppress_focus_announce = false
	_apply_hint()
	if announce:
		_announce(_bounded(str(_close_button.accessibility_name)), "focus")


func _copy_enabled() -> bool:
	return _open and _copy_button != null and is_instance_valid(_copy_button) \
		and _copy_button.visible and not _copy_button.disabled


func _export_enabled() -> bool:
	return _open and _export_button != null and is_instance_valid(_export_button) \
		and _export_button.visible and not _export_button.disabled


func _focus_copy(announce: bool = true) -> bool:
	if not _copy_enabled():
		return false
	_focused_kind = "copy"
	_focused_id = ""
	_focused_chip = ""
	_suppress_focus_announce = true
	_copy_button.grab_focus()
	_suppress_focus_announce = false
	_apply_hint()
	if announce:
		_announce(_bounded(str(_copy_button.accessibility_name)), "focus")
	return true


func _focus_export(announce: bool = true) -> bool:
	if not _export_enabled():
		return false
	_focused_kind = "export"
	_focused_id = ""
	_focused_chip = ""
	_suppress_focus_announce = true
	_export_button.grab_focus()
	_suppress_focus_announce = false
	_apply_hint()
	if announce:
		_announce(_bounded(str(_export_button.accessibility_name)), "focus")
	return true


func _move_action_controls(step: int) -> bool:
	if not _open:
		return false
	var effective := -step if is_layout_rtl() else step
	var ring: Array[String] = []
	if _copy_button != null and _copy_button.visible and not _copy_button.disabled:
		ring.append("copy")
	if _export_button != null and _export_button.visible and not _export_button.disabled:
		ring.append("export")
	ring.append("close")
	var current := _focused_kind
	if not ring.has(current):
		current = "close"
	var index := ring.find(current)
	var token := str(ring[posmod(index + effective, ring.size())])
	if token == "copy":
		return _focus_copy(true)
	if token == "export":
		return _focus_export(true)
	_focus_close(true)
	return true


func _clear_enabled() -> bool:
	return filter_bar_visible() and _clear_button != null \
		and not _clear_button.disabled


func _focus_search(announce: bool = true) -> bool:
	if not _open or _confirming_id != "" or not filter_bar_visible() \
			or _search_edit == null or not is_instance_valid(_search_edit):
		return false
	_focused_kind = "search"
	_focused_id = ""
	_focused_chip = ""
	_suppress_focus_announce = true
	_search_edit.grab_focus()
	_suppress_focus_announce = false
	_apply_hint()
	if announce:
		_announce(_bounded(str(_search_edit.accessibility_name)), "focus")
	return true


func _focus_clear(announce: bool = true) -> bool:
	if not _open or _confirming_id != "" or not filter_bar_visible() \
			or _clear_button == null or not is_instance_valid(_clear_button) \
			or _clear_button.disabled:
		return false
	_focused_kind = "clear"
	_focused_id = ""
	_focused_chip = ""
	_suppress_focus_announce = true
	_clear_button.grab_focus()
	_suppress_focus_announce = false
	_apply_hint()
	if announce:
		_announce(_bounded(str(_clear_button.accessibility_name)), "focus")
	return true


func _focus_status_chip(code: String, announce: bool = true) -> bool:
	if not _open or _confirming_id != "" or not filter_bar_visible():
		return false
	var chip := status_chip_node(code)
	if chip == null or not is_instance_valid(chip) or chip.disabled:
		return false
	_focused_kind = "status_chip"
	_focused_id = ""
	_focused_chip = code
	_suppress_focus_announce = true
	chip.grab_focus()
	_suppress_focus_announce = false
	_apply_hint()
	if announce:
		_announce(_bounded(str(chip.accessibility_name)), "focus")
	return true


func _focus_sort_chip(code: String, announce: bool = true) -> bool:
	if not _open or _confirming_id != "" or not filter_bar_visible():
		return false
	var sort_chip := sort_chip_node(code)
	if sort_chip == null or not is_instance_valid(sort_chip) or sort_chip.disabled:
		return false
	_focused_kind = "sort_chip"
	_focused_id = ""
	_focused_chip = code
	_suppress_focus_announce = true
	sort_chip.grab_focus()
	_suppress_focus_announce = false
	_apply_hint()
	if announce:
		_announce(_bounded(str(sort_chip.accessibility_name)), "focus")
	return true


func _focus_confirm(which: String, announce: bool) -> void:
	if not _open or _confirming_id == "":
		return
	var target := _cancel_button if which != "confirm" else _confirm_button
	if target == null or not is_instance_valid(target):
		return
	_confirm_focus = "cancel" if which != "confirm" else "confirm"
	_suppress_focus_announce = true
	target.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(target.accessibility_name)), "focus")


func _initial_focus(announce: bool) -> void:
	if _row_order.is_empty():
		_focus_close(announce)
		return
	_focus_row(_row_order[0], announce)


func _restore_focus() -> void:
	if _confirming_id != "":
		return
	if _focused_kind == "search":
		if _focus_search(false):
			return
	elif _focused_kind == "clear":
		if _focus_clear(false):
			return
		if _focus_search(false):
			return
	elif _focused_kind == "status_chip":
		if _focused_chip != "" and _focus_status_chip(_focused_chip, false):
			return
		if filter_bar_visible() and _focus_search(false):
			return
	elif _focused_kind == "sort_chip":
		if _focused_chip != "" and _focus_sort_chip(_focused_chip, false):
			return
		if filter_bar_visible() and _focus_search(false):
			return
	elif _focused_kind == "copy":
		if _focus_copy(false):
			return
		_focus_close(false)
		return
	elif _focused_kind == "export":
		if _focus_export(false):
			return
		_focus_close(false)
		return
	elif _focused_kind == "close":
		_focus_close(false)
		return
	elif _focused_kind == "row" and _focused_id != "" \
			and _row_order.has(_focused_id) and _focus_row(_focused_id, false):
		return
	if not _row_order.is_empty():
		_focus_row(_row_order[0], false)
		return
	if filter_bar_visible() and _focus_search(false):
		return
	_focus_close(false)


# --- copy / export ---------------------------------------------------------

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


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {
		"rows": _export_max_rows,
		"bytes": _export_max_bytes,
	}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _export_has_model() -> bool:
	return bool(_state.get("ok", false)) and not _all_order.is_empty()


func export_columns() -> Array:
	return [
		_t("base.ui.research.export.column.node_id", "Node ID"),
		_t("base.ui.research.export.column.name", "Name"),
		_t("base.ui.research.export.column.age", "Age"),
		_t("base.ui.research.export.column.status", "Status"),
		_t("base.ui.research.export.column.status_code", "Status code"),
		_t("base.ui.research.export.column.cost", "Cost (points)"),
		_t("base.ui.research.export.column.prerequisites", "Prerequisites"),
		_t("base.ui.research.export.column.unlocks", "Unlocks"),
		_t("base.ui.research.export.column.available", "Available"),
		_t("base.ui.research.export.column.unlocked", "Unlocked"),
		_t("base.ui.research.export.column.age_locked", "Age locked"),
		_t("base.ui.research.export.column.prerequisites_met", "Prerequisites met"),
		_t("base.ui.research.export.column.affordable", "Affordable"),
		_t("base.ui.research.export.column.reason", "Reason"),
	]


## Every modeled node independent of the live search query, status filter, or
## scroll visibility. Default uses the stable age/cost/id order; other sort
## modes use their deterministic order (id tie-break). Absent fields render
## `—` with a reason; nothing is fabricated.
func export_rows() -> Array:
	var rows: Array = []
	if not _export_has_model():
		return rows
	for raw_id in _export_order_ids():
		var id := str(raw_id)
		if not _rows_by_id.has(id):
			continue
		var info: Dictionary = _rows_by_id[id]
		var present: Dictionary = info.get("present", {})
		var reasons: PackedStringArray = PackedStringArray()
		var age_raw := str(info.get("age", ""))
		var age_ok := bool(present.get("age", true)) and not age_raw.is_empty()
		if not age_ok:
			reasons.append(_t(
				"base.ui.research.export.reason.age", "age unavailable"
			))
		var cost_ok := bool(present.get("cost", true)) \
			and is_finite(float(info.get("cost", 0.0)))
		if not cost_ok:
			reasons.append(_t(
				"base.ui.research.export.reason.cost", "cost unavailable"
			))
		var prerequisites_ok := bool(present.get("prerequisites", true))
		if not prerequisites_ok:
			reasons.append(_t(
				"base.ui.research.export.reason.prerequisites",
				"prerequisites unavailable"
			))
		var unlocks_ok := bool(present.get("unlocks", true))
		if not unlocks_ok:
			reasons.append(_t(
				"base.ui.research.export.reason.unlocks", "unlocks unavailable"
			))
		var status_ok := cost_ok and prerequisites_ok and unlocks_ok
		for flag in ["unlocked", "age_locked", "prerequisites_met", "affordable"]:
			if not bool(present.get(flag, true)):
				status_ok = false
		if not status_ok:
			reasons.append(_t(
				"base.ui.research.export.reason.status", "status unavailable"
			))
		var code := _status_code(info)
		rows.append([
			id,
			_node_name(info),
			_age_text(age_raw) if age_ok else "—",
			_status_label(code) if status_ok else "—",
			code if status_ok else "—",
			_format_points(float(info.get("cost", 0.0))) if cost_ok else "—",
			_prerequisites_text(info) if prerequisites_ok else "—",
			_unlocks_text(info) if unlocks_ok else "—",
			_export_bool(info, present, "available"),
			_export_bool(info, present, "unlocked"),
			_export_bool(info, present, "age_locked"),
			_export_bool(info, present, "prerequisites_met"),
			_export_bool(info, present, "affordable"),
			" · ".join(reasons),
		])
	return rows


func _export_order_ids() -> Array:
	if _sort_mode == SORT_DEFAULT:
		return _all_order.duplicate()
	var ids: Array = _all_order.duplicate()
	ids.sort_custom(_visible_id_before)
	return ids


func _export_bool(info: Dictionary, present: Dictionary, key: String) -> String:
	if not bool(present.get(key, true)):
		return "—"
	if bool(info.get(key, false)):
		return _t("base.ui.research.export.yes", "Yes")
	return _t("base.ui.research.export.no", "No")


func _export_summary_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	var missing: PackedStringArray = PackedStringArray()
	var age_raw := str(_state.get("age", ""))
	var age_ok := _state.has("age") and not age_raw.is_empty()
	if not age_ok:
		missing.append(_t(
			"base.ui.research.export.unavailable_item",
			"{name} — {reason}",
			{
				"name": _t("base.ui.research.export.column.age", "Age"),
				"reason": _t(
					"base.ui.research.export.reason.age", "age unavailable"
				),
			}
		))
	var points_ok := _state.has("points") \
		and (_state.get("points") is float or _state.get("points") is int) \
		and is_finite(float(_state.get("points", 0.0)))
	if not points_ok:
		missing.append(_t(
			"base.ui.research.export.unavailable_item",
			"{name} — {reason}",
			{
				"name": _t("base.ui.research.export.column.cost", "Cost (points)"),
				"reason": _t(
					"base.ui.research.export.reason.points", "points unavailable"
				),
			}
		))
	var rate_ok := _state.has("rate_per_day") \
		and (_state.get("rate_per_day") is float \
			or _state.get("rate_per_day") is int) \
		and is_finite(float(_state.get("rate_per_day", 0.0)))
	if not rate_ok:
		missing.append(_t(
			"base.ui.research.export.unavailable_item",
			"{name} — {reason}",
			{
				"name": _t("base.ui.research.export.column.rate", "Rate"),
				"reason": _t(
					"base.ui.research.export.reason.rate", "rate unavailable"
				),
			}
		))
	var completed_ok := _state.has("completed_count") \
		and (_state.get("completed_count") is float \
			or _state.get("completed_count") is int)
	if not completed_ok:
		missing.append(_t(
			"base.ui.research.export.unavailable_item",
			"{name} — {reason}",
			{
				"name": _t(
					"base.ui.research.export.column.completed", "Completed"
				),
				"reason": _t(
					"base.ui.research.export.reason.completed",
					"completed count unavailable"
				),
			}
		))
	var total_ok := _state.has("node_count") \
		and (_state.get("node_count") is float or _state.get("node_count") is int)
	if not total_ok:
		missing.append(_t(
			"base.ui.research.export.unavailable_item",
			"{name} — {reason}",
			{
				"name": _t("base.ui.research.export.column.total", "Total"),
				"reason": _t(
					"base.ui.research.export.reason.total",
					"node count unavailable"
				),
			}
		))
	var age_text := _age_text(age_raw) if age_ok else "—"
	var points_text := _fmt_int(roundi(float(_state.get("points", 0.0)))) \
		if points_ok else "—"
	var rate_text := _fmt_float(float(_state.get("rate_per_day", 0.0)), 1) \
		if rate_ok else "—"
	var completed_text := _fmt_int(int(_state.get("completed_count", 0))) \
		if completed_ok else "—"
	var total_text := _fmt_int(int(_state.get("node_count", 0))) \
		if total_ok else "—"
	lines.append(_t(
		"base.ui.research.export.summary",
		"Research tree — Age {age} · {points} points · +{rate}/day · {completed} of {total} completed",
		{
			"age": age_text,
			"points": points_text,
			"rate": rate_text,
			"completed": completed_text,
			"total": total_text,
		}
	))
	var counts := _status_counts()
	lines.append(_t(
		"base.ui.research.export.counts",
		"Statuses: {available} available · {completed} completed · {locked} locked",
		{
			"available": _fmt_int(int(counts.get("available", 0))),
			"completed": _fmt_int(int(counts.get("completed", 0))),
			"locked": _fmt_int(int(counts.get("locked", 0))),
		}
	))
	if not missing.is_empty():
		lines.append(_t(
			"base.ui.research.export.unavailable",
			"Unavailable: {items}",
			{"items": " · ".join(missing)}
		))
	return lines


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
	if not _export_has_model():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	for line in _export_summary_lines():
		lines.append("# " + line)
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _export_has_model():
		return false
	var rows := export_rows()
	if rows.size() > _export_max_rows:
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


func _export_refusal_status() -> String:
	if not _open or not bool(_state.get("ok", false)):
		return "unavailable"
	return "empty"


func _export_refusal_reason(status: String) -> String:
	if status == "unavailable":
		if not _open:
			return "closed"
		var code := str(_state.get("error_code", _state.get("error", "")))
		return code if not code.is_empty() else "unavailable"
	return "empty"


## Record the modeled research tree as TSV in the clipboard (headless reports
## the unavailable clipboard instead of pretending it wrote). Empty or
## unavailable trees refuse with explicit status and no text.
func copy_research() -> Dictionary:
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
	if not _export_has_model():
		var missing_status := _export_refusal_status()
		result["status"] = missing_status
		result["reason"] = _export_refusal_reason(missing_status)
		_last_copy_result = result
		var missing_msg: String = _t(
			"base.ui.research.copy_empty" if missing_status == "empty"
			else "base.ui.research.copy_unavailable",
			"No research nodes to copy." if missing_status == "empty"
			else "Research unavailable; nothing to copy."
		)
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
	_last_copy_result = result
	var msg: String
	if result["status"] == "copied":
		msg = _t(
			"base.ui.research.copied",
			"Copied {rows} research nodes.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.research.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} research nodes recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled research tree as deterministic TSV. Writes through a
## `.tmp` sibling plus rename so a partial file never appears under the final
## name. Empty/unavailable/oversized trees refuse before any filesystem write.
## `path` overrides the default `user://exports/research.tsv`.
func export_research(path: String = "") -> Dictionary:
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
	if not _export_has_model():
		var missing_status := _export_refusal_status()
		result["status"] = missing_status
		result["error"] = _export_refusal_reason(missing_status)
		_last_export_result = result
		var missing_msg: String = _t(
			"base.ui.research.export_empty" if missing_status == "empty"
			else "base.ui.research.export_unavailable",
			"No research nodes to export." if missing_status == "empty"
			else "Research unavailable; nothing to export."
		)
		_set_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		var large_msg := _t(
			"base.ui.research.export_too_large",
			"Research tree too large to export."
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
		_last_export_result = result
		var failed_msg := _t(
			"base.ui.research.export_failed",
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
	_last_export_result = result
	var msg := _t(
		"base.ui.research.exported",
		"Exported {rows} research nodes to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	if not _open:
		return
	copy_research()


func _on_export_pressed() -> void:
	if not _open:
		return
	export_research()


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	name = "ResearchPanel"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	visible = true

	_content = Control.new()
	_content.name = "Content"
	_content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_content.mouse_filter = Control.MOUSE_FILTER_STOP
	_content.focus_mode = Control.FOCUS_NONE
	_content.visible = false
	add_child(_content)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.62)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_content.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(PANEL_MIN_W, 0.0)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.focus_mode = Control.FOCUS_NONE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	style.border_color = Color(0.98, 0.78, 0.25, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(20)
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 24)
	_title.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
	column.add_child(_title)

	_subtitle = Label.new()
	_subtitle.name = "Subtitle"
	_subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_subtitle.add_theme_font_size_override("font_size", 13)
	_subtitle.add_theme_color_override("font_color", Color(0.66, 0.72, 0.80))
	column.add_child(_subtitle)

	_filter_bar = VBoxContainer.new()
	_filter_bar.name = "FilterBar"
	_filter_bar.add_theme_constant_override("separation", 4)
	_filter_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_filter_bar.visible = false
	column.add_child(_filter_bar)

	var search_row := HBoxContainer.new()
	search_row.name = "SearchRow"
	search_row.add_theme_constant_override("separation", 8)
	_filter_bar.add_child(search_row)

	_search_label = Label.new()
	_search_label.name = "SearchLabel"
	_search_label.add_theme_font_size_override("font_size", 13)
	_search_label.add_theme_color_override("font_color", Color(0.78, 0.84, 0.90))
	search_row.add_child(_search_label)

	_search_edit = LineEdit.new()
	_search_edit.name = "Search"
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.custom_minimum_size = Vector2(0.0, 30.0)
	_search_edit.focus_mode = Control.FOCUS_ALL
	_search_edit.max_length = SEARCH_MAX_LENGTH
	_search_edit.add_theme_font_size_override("font_size", 13)
	_search_edit.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
	_search_edit.add_theme_color_override("font_placeholder_color", Color(0.56, 0.62, 0.70))
	var edit_normal := StyleBoxFlat.new()
	edit_normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
	edit_normal.border_color = Color(0.30, 0.36, 0.44, 0.7)
	edit_normal.set_border_width_all(1)
	edit_normal.set_corner_radius_all(4)
	edit_normal.set_content_margin_all(5)
	_search_edit.add_theme_stylebox_override("normal", edit_normal)
	_search_edit.add_theme_stylebox_override("focus", _focus_style())
	_search_edit.text_changed.connect(_on_search_changed)
	_search_edit.text_submitted.connect(_on_search_submitted)
	_search_edit.gui_input.connect(_on_search_gui_input)
	_search_edit.focus_entered.connect(_on_search_focus_entered)
	search_row.add_child(_search_edit)

	_clear_button = Button.new()
	_clear_button.name = "ClearSearch"
	_clear_button.custom_minimum_size = Vector2(120.0, 30.0)
	_clear_button.focus_mode = Control.FOCUS_ALL
	_clear_button.disabled = true
	_style_action_button(_clear_button)
	_clear_button.pressed.connect(_on_clear_pressed)
	_clear_button.focus_entered.connect(_on_clear_focus_entered)
	search_row.add_child(_clear_button)

	_status_filter_label = Label.new()
	_status_filter_label.name = "StatusFilterLabel"
	_status_filter_label.add_theme_font_size_override("font_size", 13)
	_status_filter_label.add_theme_color_override("font_color", Color(0.78, 0.84, 0.90))
	_filter_bar.add_child(_status_filter_label)

	_status_chips_row = HBoxContainer.new()
	_status_chips_row.name = "StatusChipsRow"
	_status_chips_row.add_theme_constant_override("separation", 6)
	_filter_bar.add_child(_status_chips_row)
	for code in STATUS_FILTER_ORDER:
		var chip := Button.new()
		chip.name = "StatusChip_%s" % code
		chip.toggle_mode = true
		chip.focus_mode = Control.FOCUS_ALL
		chip.custom_minimum_size = Vector2(0.0, 28.0)
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chip.add_theme_font_size_override("font_size", 11)
		_style_action_button(chip)
		_style_status_chip(chip, code == STATUS_FILTER_ALL)
		chip.pressed.connect(_on_status_chip_pressed.bind(code))
		chip.focus_entered.connect(_on_status_chip_focus_entered.bind(code))
		_status_chips_row.add_child(chip)
		_status_chip_buttons[code] = chip

	var sort_row := HBoxContainer.new()
	sort_row.name = "SortRow"
	sort_row.add_theme_constant_override("separation", 8)
	sort_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_filter_bar.add_child(sort_row)

	_sort_label = Label.new()
	_sort_label.name = "SortLabel"
	_sort_label.add_theme_font_size_override("font_size", 13)
	_sort_label.add_theme_color_override("font_color", Color(0.78, 0.84, 0.90))
	sort_row.add_child(_sort_label)

	_sort_indicator = Label.new()
	_sort_indicator.name = "SortIndicator"
	_sort_indicator.add_theme_font_size_override("font_size", 11)
	_sort_indicator.add_theme_color_override("font_color", Color(0.66, 0.72, 0.80))
	sort_row.add_child(_sort_indicator)

	_sort_chips_row = HBoxContainer.new()
	_sort_chips_row.name = "SortChipsRow"
	_sort_chips_row.add_theme_constant_override("separation", 6)
	_sort_chips_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sort_row.add_child(_sort_chips_row)
	for code in SORT_ORDER:
		var sort_chip := Button.new()
		sort_chip.name = "SortChip_%s" % code
		sort_chip.toggle_mode = true
		sort_chip.focus_mode = Control.FOCUS_ALL
		sort_chip.custom_minimum_size = Vector2(0.0, 26.0)
		sort_chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sort_chip.add_theme_font_size_override("font_size", 11)
		_style_action_button(sort_chip)
		_style_status_chip(sort_chip, code == SORT_DEFAULT)
		sort_chip.pressed.connect(_on_sort_chip_pressed.bind(code))
		sort_chip.focus_entered.connect(_on_sort_chip_focus_entered.bind(code))
		_sort_chips_row.add_child(sort_chip)
		_sort_chip_buttons[code] = sort_chip

	_search_result = Label.new()
	_search_result.name = "SearchResult"
	_search_result.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_search_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_search_result.add_theme_font_size_override("font_size", 12)
	_search_result.add_theme_color_override("font_color", Color(0.66, 0.78, 0.88))
	_search_result.visible = false
	_filter_bar.add_child(_search_result)

	_scroll = ScrollContainer.new()
	_scroll.name = "RowsScroll"
	_scroll.custom_minimum_size = Vector2(0.0, SCROLL_MIN_H)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	_scroll.focus_mode = Control.FOCUS_NONE
	column.add_child(_scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "Rows"
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 4)
	_scroll.add_child(_rows_box)

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.custom_minimum_size = Vector2(0.0, 72.0)
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.add_theme_font_size_override("font_size", 16)
	_empty_label.add_theme_color_override("font_color", Color(0.72, 0.78, 0.86))
	_empty_label.visible = false
	column.add_child(_empty_label)

	_confirm_box = VBoxContainer.new()
	_confirm_box.name = "ConfirmBox"
	_confirm_box.add_theme_constant_override("separation", 6)
	_confirm_box.visible = false
	column.add_child(_confirm_box)

	_confirm_label = Label.new()
	_confirm_label.name = "ConfirmLabel"
	_confirm_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_label.add_theme_font_size_override("font_size", 15)
	_confirm_label.add_theme_color_override("font_color", Color(0.99, 0.88, 0.55))
	_confirm_box.add_child(_confirm_label)

	_confirm_row = HBoxContainer.new()
	_confirm_row.name = "ConfirmButtons"
	_confirm_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_confirm_row.add_theme_constant_override("separation", 12)
	_confirm_box.add_child(_confirm_row)

	_cancel_button = Button.new()
	_cancel_button.name = "Cancel"
	_cancel_button.focus_mode = Control.FOCUS_ALL
	_cancel_button.custom_minimum_size = Vector2(140.0, 36.0)
	_style_action_button(_cancel_button)
	_cancel_button.pressed.connect(_on_cancel_pressed)
	_cancel_button.focus_entered.connect(_on_cancel_focus_entered)
	_confirm_row.add_child(_cancel_button)

	_confirm_button = Button.new()
	_confirm_button.name = "Confirm"
	_confirm_button.focus_mode = Control.FOCUS_ALL
	_confirm_button.custom_minimum_size = Vector2(180.0, 36.0)
	_style_action_button(_confirm_button)
	_confirm_button.pressed.connect(_on_confirm_pressed)
	_confirm_button.focus_entered.connect(_on_confirm_button_focus_entered)
	_confirm_row.add_child(_confirm_button)

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.98, 0.86, 0.50))
	_status.custom_minimum_size = Vector2(0.0, 18.0)
	_status.visible = false
	column.add_child(_status)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 12)
	_hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76))
	column.add_child(_hint)

	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 12)
	column.add_child(actions)

	_copy_button = Button.new()
	_copy_button.name = "Copy"
	_copy_button.custom_minimum_size = Vector2(140.0, 36.0)
	_copy_button.focus_mode = Control.FOCUS_ALL
	_copy_button.visible = false
	_copy_button.disabled = true
	_style_action_button(_copy_button)
	_copy_button.pressed.connect(_on_copy_pressed)
	_copy_button.focus_entered.connect(_on_copy_focus_entered)
	actions.add_child(_copy_button)

	_export_button = Button.new()
	_export_button.name = "ExportTSV"
	_export_button.custom_minimum_size = Vector2(140.0, 36.0)
	_export_button.focus_mode = Control.FOCUS_ALL
	_export_button.visible = false
	_export_button.disabled = true
	_style_action_button(_export_button)
	_export_button.pressed.connect(_on_export_pressed)
	_export_button.focus_entered.connect(_on_export_focus_entered)
	actions.add_child(_export_button)

	_close_button = Button.new()
	_close_button.name = "Close"
	_close_button.custom_minimum_size = Vector2(140.0, 36.0)
	_close_button.focus_mode = Control.FOCUS_ALL
	_style_action_button(_close_button)
	_close_button.pressed.connect(close)
	_close_button.focus_entered.connect(_on_close_focus_entered)
	actions.add_child(_close_button)

	# Zero-alpha polite live region on the always-visible root, so a close
	# announcement still reaches a screen reader after the content hides.
	_a11y = Label.new()
	_a11y.name = "ResearchA11y"
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_a11y)


func _style_action_button(button: Button) -> void:
	button.add_theme_font_size_override("font_size", 12)
	button.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
	normal.border_color = Color(0.30, 0.36, 0.44, 0.7)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(4)
	normal.set_content_margin_all(5)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.14, 0.18, 0.23, 0.96)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.85)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = Color(0.08, 0.10, 0.13, 0.70)
	disabled.border_color = Color(0.24, 0.28, 0.34, 0.5)
	button.add_theme_stylebox_override("disabled", disabled)
	button.add_theme_stylebox_override("focus", _focus_style())


func _style_status_chip(button: Button, selected: bool) -> void:
	if button == null:
		return
	button.add_theme_color_override(
		"font_color",
		Color(0.99, 0.90, 0.55) if selected else Color(0.90, 0.93, 0.97)
	)
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.15, 0.13, 0.07, 0.96) if selected \
		else Color(0.10, 0.13, 0.17, 0.92)
	normal.border_color = Color(0.98, 0.78, 0.25, 0.85) if selected \
		else Color(0.28, 0.34, 0.42, 0.65)
	normal.set_border_width_all(2 if selected else 1)
	normal.set_corner_radius_all(5)
	normal.set_content_margin_all(4)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.18, 0.16, 0.09, 0.98) if selected \
		else Color(0.14, 0.18, 0.23, 0.96)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.95)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _focus_style())


func _style_row_button(button: Button, status_code: String) -> void:
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_color_override(
		"font_color",
		STATUS_COLORS.get(status_code, Color(0.90, 0.93, 0.97))
	)
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
	normal.border_color = Color(0.28, 0.34, 0.42, 0.65)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(5)
	normal.set_content_margin_all(6)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.14, 0.18, 0.23, 0.96)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.95)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _focus_style())


func _focus_style() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.16, 0.20, 0.24, 0.98)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.95)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	ring.set_content_margin_all(4)
	return ring


func _reset_confirm() -> void:
	_confirming_id = ""
	_confirm_focus = ""
	if _confirm_box != null:
		_confirm_box.visible = false
	_reset_confirm_text()


func _on_cancel_pressed() -> void:
	if not _open or _confirming_id == "":
		return
	_cancel_confirm(true)


func _on_confirm_pressed() -> void:
	if not _open or _confirming_id == "":
		return
	_confirm_unlock()


# --- status filter ---------------------------------------------------------

## Programmatic status filter setter (same live rebuild/announce path as chip
## activation). Unknown codes are ignored. Never mutates the bridge.
func set_status_filter(code: String, announce: bool = true) -> void:
	if not _open:
		return
	var normalized := str(code)
	if not STATUS_FILTER_ORDER.has(normalized):
		return
	_status_filter = normalized
	_apply_search_change(announce, "filter")


## Select the deterministic row sort mode. Session-only; open resets to
## Default. Unknown codes are ignored. Never touches the bridge or a store.
func select_sort(mode: String, announce: bool = true) -> bool:
	if not _open:
		return false
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = SORT_DEFAULT
	if not SORT_ORDER.has(normalized):
		return false
	_sort_mode = normalized
	_apply_search_change(announce, "sort")
	return true


func set_sort_mode(mode: String, announce: bool = true) -> void:
	select_sort(mode, announce)


func _on_sort_chip_pressed(code: String) -> void:
	if not _open or _confirming_id != "":
		return
	if not _focus_sort_chip(code, false):
		return
	select_sort(code, true)


func _activate_sort_chip() -> void:
	if _focused_kind != "sort_chip" or _focused_chip.is_empty():
		return
	select_sort(_focused_chip, true)


func _sort_mode_label(code: String) -> String:
	var spec: Array = SORT_KEYS.get(code, [])
	if spec.size() == 2:
		return _t(str(spec[0]), str(spec[1]))
	return code


func _status_sort_rank(code: String) -> int:
	return int(STATUS_SORT_RANK.get(code, STATUS_SORT_RANK.size()))


func _visible_id_before(left, right) -> bool:
	return _sort_compare_ids(str(left), str(right))


func _sort_compare_ids(left_id: String, right_id: String) -> bool:
	var left: Dictionary = _rows_by_id.get(left_id, {})
	var right: Dictionary = _rows_by_id.get(right_id, {})
	if _sort_mode == "name":
		var left_name := _node_name(left).to_lower()
		var right_name := _node_name(right).to_lower()
		if left_name != right_name:
			return left_name < right_name
	elif _sort_mode == "status":
		var left_status := _status_sort_rank(_status_code(left))
		var right_status := _status_sort_rank(_status_code(right))
		if left_status != right_status:
			return left_status < right_status
	elif _sort_mode == "cost":
		var left_cost := float(left.get("cost", 0.0))
		var right_cost := float(right.get("cost", 0.0))
		if not is_equal_approx(left_cost, right_cost):
			return left_cost < right_cost
	elif _sort_mode == "age":
		var left_age := str(left.get("age", ""))
		var right_age := str(right.get("age", ""))
		var left_rank := _age_rank(left_age)
		var right_rank := _age_rank(right_age)
		if left_rank != right_rank:
			return left_rank < right_rank
		if left_rank >= AGE_ORDER.size() and left_age != right_age:
			return left_age < right_age
		var left_age_cost := float(left.get("cost", 0.0))
		var right_age_cost := float(right.get("cost", 0.0))
		if not is_equal_approx(left_age_cost, right_age_cost):
			return left_age_cost < right_age_cost
	else:
		return int(_default_rank.get(left_id, 0)) \
			< int(_default_rank.get(right_id, 0))
	return left_id < right_id


func _on_status_chip_pressed(code: String) -> void:
	if not _open or _confirming_id != "":
		return
	if not _focus_status_chip(code, false):
		return
	set_status_filter(code, true)


func _activate_status_chip() -> void:
	if _focused_kind != "status_chip" or _focused_chip.is_empty():
		return
	set_status_filter(_focused_chip, true)


func _status_filter_label_for(code: String) -> String:
	var spec: Array = STATUS_FILTER_KEYS.get(code, [])
	if spec.size() == 2:
		return _t(str(spec[0]), str(spec[1]))
	return code


func _row_matches_status(info: Dictionary) -> bool:
	if _status_filter == STATUS_FILTER_ALL:
		return true
	var code := _status_code(info)
	if _status_filter == "available":
		return code == "available"
	if _status_filter == "completed":
		return code == "completed"
	if _status_filter == "locked":
		return STATUS_FILTER_LOCKED_CODES.has(code)
	return true


func _status_counts() -> Dictionary:
	var counts := {"all": _all_order.size(), "available": 0, "completed": 0, "locked": 0}
	for raw_id in _all_order:
		var id := str(raw_id)
		if not _rows_by_id.has(id):
			continue
		match _status_code(_rows_by_id[id]):
			"available":
				counts["available"] = int(counts["available"]) + 1
			"completed":
				counts["completed"] = int(counts["completed"]) + 1
			"age_locked", "prerequisites_missing", "not_enough_points":
				counts["locked"] = int(counts["locked"]) + 1
	return counts


# --- search ----------------------------------------------------------------

## Programmatic search setter (same live rebuild/announce path as typing).
## Bounded to the field max length; an empty or whitespace-only query restores
## the full unfiltered tree.
func set_search_text(text: String, announce: bool = true) -> void:
	if not _open:
		return
	var bounded := str(text)
	if bounded.length() > SEARCH_MAX_LENGTH:
		bounded = bounded.substr(0, SEARCH_MAX_LENGTH)
	_search_text = bounded
	_sync_search_field()
	_apply_search_change(announce)


## Reset the query to empty and show every node as before.
func clear_search(announce: bool = true) -> void:
	if not _open:
		return
	_search_text = ""
	_sync_search_field()
	_apply_search_change(announce)


func _clear_search() -> void:
	if not _open:
		return
	if _search_text.is_empty():
		if filter_bar_visible():
			_focus_search(true)
		return
	clear_search(true)


func _sync_search_field() -> void:
	if _search_edit == null:
		return
	if _search_edit.text == _search_text:
		return
	_filter_updating = true
	_search_edit.text = _search_text
	_filter_updating = false


func _on_search_changed(text: String) -> void:
	if _filter_updating or not _open:
		return
	_search_text = text
	_apply_search_change(true)


func _on_search_submitted(_text: String) -> void:
	if not _open or _focused_kind != "search":
		return
	if not _row_order.is_empty():
		_focus_row(_row_order[0], true)


func _on_search_gui_input(event: InputEvent) -> void:
	if not _open or not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	var code := key.keycode if key.keycode != 0 else key.physical_keycode
	if not (code in [
		KEY_ESCAPE, KEY_TAB, KEY_UP, KEY_DOWN, KEY_PAGEUP, KEY_PAGEDOWN,
		KEY_ENTER, KEY_KP_ENTER,
	]):
		return
	if handle_key(code, key.shift_pressed, key.ctrl_pressed):
		get_viewport().set_input_as_handled()


func _on_clear_pressed() -> void:
	if not _open:
		return
	_clear_search()


func _activate_clear() -> void:
	_clear_search()


func _apply_search_change(announce: bool, kind: String = "search") -> void:
	_rebuild_rows()
	_apply_labels()
	if not _open:
		return
	if _confirming_id != "":
		if _rows_by_id.has(_confirming_id) and _row_order.has(_confirming_id) \
				and bool((_rows_by_id[_confirming_id] as Dictionary).get("available", false)):
			_apply_confirm()
			_focus_confirm(_confirm_focus if _confirm_focus != "" else "cancel", false)
		else:
			_cancel_confirm(false)
			_restore_focus()
	else:
		_restore_focus()
	if announce:
		_announce_search_result(kind)


func _announce_search_result(kind: String = "search") -> void:
	if _all_order.is_empty():
		var reason := _empty_label.text if _empty_label != null else ""
		if not reason.is_empty():
			_announce(reason, kind)
		return
	if _row_order.is_empty():
		if kind == "sort":
			_announce(_t(
				"base.ui.research.sort.announce_empty",
				"Sorted by {mode}. No technologies shown.",
				{"mode": _sort_mode_label(_sort_mode)}
			), kind)
			return
		_announce(_t(
			"base.ui.research.search.announce_empty",
			"No matches. Showing 0 of {total} technologies.",
			{"total": _fmt_int(_all_order.size())}
		), kind)
		return
	if kind == "sort":
		_announce(_t(
			"base.ui.research.sort.announce",
			"Sorted by {mode}. Showing {shown} of {total} technologies.",
			{
				"mode": _sort_mode_label(_sort_mode),
				"shown": _fmt_int(_row_order.size()),
				"total": _fmt_int(_all_order.size()),
			}
		), kind)
		return
	_announce(_t(
		"base.ui.research.search.announce",
		"Showing {shown} of {total} technologies.",
		{
			"shown": _fmt_int(_row_order.size()),
			"total": _fmt_int(_all_order.size()),
		}
	), kind)


func _node_before(left: Dictionary, right: Dictionary) -> bool:
	var left_age := str(left.get("age", ""))
	var right_age := str(right.get("age", ""))
	var left_rank := _age_rank(left_age)
	var right_rank := _age_rank(right_age)
	if left_rank != right_rank:
		return left_rank < right_rank
	if left_rank >= AGE_ORDER.size() and left_age != right_age:
		return left_age < right_age
	var left_cost := float(left.get("cost", 0.0))
	var right_cost := float(right.get("cost", 0.0))
	if not is_equal_approx(left_cost, right_cost):
		return left_cost < right_cost
	return str(left.get("id", "")) < str(right.get("id", ""))


func _age_rank(age: String) -> int:
	var index := AGE_ORDER.find(age)
	return index if index >= 0 else AGE_ORDER.size()


func _row_matches_search(info: Dictionary, needle: String) -> bool:
	if needle.is_empty():
		return true
	for field in _search_fields(info):
		if str(field).to_lower().contains(needle):
			return true
	return false


func _search_fields(info: Dictionary) -> Array:
	var id := str(info.get("id", ""))
	var fields: Array = [id, str(info.get("name", "")), _node_name(info)]
	var age := str(info.get("age", ""))
	fields.append(age)
	fields.append(_age_text(age))
	fields.append(str(AGE_FALLBACKS.get(age, "")))
	var prerequisites = info.get("prerequisites", [])
	if prerequisites is Array:
		fields.append(_prerequisites_text(info))
		for raw in prerequisites:
			var prereq_id := str(raw)
			fields.append(prereq_id)
			var prereq_info: Dictionary = _rows_by_id.get(prereq_id, {})
			if not prereq_info.is_empty():
				fields.append(_node_name(prereq_info))
				fields.append(str(prereq_info.get("name", "")))
			else:
				fields.append(_node_name_for_id(prereq_id))
				fields.append(str(NODE_FALLBACKS.get(prereq_id, prereq_id)))
	var unlocks = info.get("unlocks", [])
	if unlocks is Array:
		fields.append(_unlocks_text(info))
		for raw in unlocks:
			var unlock_id := str(raw)
			fields.append(unlock_id)
			fields.append(_unlock_text(unlock_id))
			fields.append(str(UNLOCK_FALLBACKS.get(unlock_id, unlock_id)))
	var cost := float(info.get("cost", 0.0))
	fields.append(str(cost))
	fields.append(str(roundi(cost)))
	fields.append(_format_points(cost))
	var code := _status_code(info)
	fields.append(code)
	fields.append(_status_label(code))
	var spec: Array = STATUS_KEYS.get(code, [])
	if spec.size() == 2:
		fields.append(str(spec[0]))
		fields.append(str(spec[1]))
	return fields


func _row_signature() -> String:
	var parts := PackedStringArray()
	parts.append(str(_state.get("ok", false)))
	parts.append(str(_state.get("error_code", _state.get("error", ""))))
	parts.append(str(_state.get("age", "")))
	parts.append(str(_state.get("node_count", 0)))
	parts.append(str(_state.get("points", "")))
	parts.append(str(_state.get("rate_per_day", "")))
	parts.append(str(_state.get("completed_count", "")))
	var nodes = _state.get("nodes", [])
	if not (nodes is Array):
		nodes = []
	for raw in nodes:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		parts.append("%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
			str(item.get("id", "")),
			str(item.get("name", "")),
			str(item.get("age", "")),
			str(item.get("cost", "")),
			str(item.get("unlocked", false)),
			str(item.get("age_locked", false)),
			str(item.get("prerequisites_met", false)),
			str(item.get("affordable", false)),
			str(item.get("available", false)),
			str(item.get("prerequisites", [])),
			str(item.get("unlocks", [])),
			str(item.get("note", "")),
			str(item.has("age")),
			str(item.has("cost")),
			str(item.has("prerequisites")),
			str(item.has("unlocks")),
			str(item.has("unlocked")),
			str(item.has("age_locked")),
			str(item.has("prerequisites_met")),
			str(item.has("affordable")),
		])
	return "|".join(parts)


func _rebuild_rows() -> void:
	if _rows_box == null:
		return
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.queue_free()
	_row_order.clear()
	_all_order.clear()
	_rows_by_id.clear()
	_default_rank.clear()
	_row_widgets.clear()
	_group_nodes.clear()
	_group_totals.clear()
	_row_scroll_cache.clear()
	_no_match = false
	var nodes = _state.get("nodes", [])
	if not (nodes is Array):
		nodes = []
	var normalized: Array = []
	for raw in nodes:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var id := str(item.get("id", ""))
		if id.is_empty() or _rows_by_id.has(id):
			continue
		var prerequisites: Array = []
		if item.get("prerequisites", []) is Array:
			prerequisites = (item.get("prerequisites", []) as Array).duplicate()
		var unlocks: Array = []
		if item.get("unlocks", []) is Array:
			unlocks = (item.get("unlocks", []) as Array).duplicate()
		var info := {
			"id": id,
			"name": str(item.get("name", id)),
			"age": str(item.get("age", "")),
			"cost": float(item.get("cost", 0.0)),
			"prerequisites": prerequisites,
			"unlocks": unlocks,
			"unlocked": bool(item.get("unlocked", false)),
			"age_locked": bool(item.get("age_locked", false)),
			"prerequisites_met": bool(item.get("prerequisites_met", true)),
			"affordable": bool(item.get("affordable", false)),
			"available": bool(item.get("available", false)),
			"present": {
				"age": item.has("age"),
				"cost": item.has("cost") \
					and (item.get("cost") is float or item.get("cost") is int) \
					and is_finite(float(item.get("cost", 0.0))),
				"prerequisites": item.has("prerequisites") \
					and item.get("prerequisites", []) is Array,
				"unlocks": item.has("unlocks") and item.get("unlocks", []) is Array,
				"unlocked": item.has("unlocked"),
				"age_locked": item.has("age_locked"),
				"prerequisites_met": item.has("prerequisites_met"),
				"affordable": item.has("affordable"),
				"available": item.has("available"),
			},
		}
		_rows_by_id[id] = info
		normalized.append(info)
	normalized.sort_custom(_node_before)
	for info in normalized:
		var id := str((info as Dictionary).get("id", ""))
		_default_rank[id] = _all_order.size()
		_all_order.append(id)
		var age := str((info as Dictionary).get("age", ""))
		_group_totals[age] = int(_group_totals.get(age, 0)) + 1
	var needle := _search_text.strip_edges().to_lower()
	var visible_entries: Array = []
	for info in normalized:
		var entry: Dictionary = info
		if not _row_matches_status(entry):
			continue
		if not needle.is_empty() and not _row_matches_search(entry, needle):
			continue
		visible_entries.append(entry)
	if _sort_mode == SORT_DEFAULT:
		var visible_by_age: Dictionary = {}
		for entry in visible_entries:
			var id := str((entry as Dictionary).get("id", ""))
			var age := str((entry as Dictionary).get("age", ""))
			if not visible_by_age.has(age):
				visible_by_age[age] = []
			(visible_by_age[age] as Array).append(id)
		var ages: Array[String] = []
		for age in AGE_ORDER:
			if visible_by_age.has(age):
				ages.append(age)
		var extras: Array = []
		for age in visible_by_age.keys():
			if not AGE_ORDER.has(str(age)):
				extras.append(str(age))
		extras.sort()
		for age in extras:
			ages.append(str(age))
		for age in ages:
			var ages_items: Array = visible_by_age.get(age, [])
			if ages_items.is_empty():
				continue
			var heading := Label.new()
			heading.name = "Group_%s" % age
			heading.add_theme_font_size_override("font_size", 15)
			heading.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
			_rows_box.add_child(heading)
			_group_nodes.append({
				"id": age,
				"heading": heading,
				"count": ages_items.size(),
				"total": int(_group_totals.get(age, ages_items.size())),
			})
			for raw_id in ages_items:
				_add_row_widget(str(raw_id))
	else:
		var visible_ids: Array = []
		for entry in visible_entries:
			visible_ids.append(str((entry as Dictionary).get("id", "")))
		visible_ids.sort_custom(_visible_id_before)
		for raw_id in visible_ids:
			_add_row_widget(str(raw_id))
	_no_match = not _all_order.is_empty() and _row_order.is_empty()
	_scroll.visible = not _row_order.is_empty()
	_empty_label.visible = _row_order.is_empty()


func _add_row_widget(id: String) -> void:
	if not _rows_by_id.has(id):
		return
	var info: Dictionary = _rows_by_id[id]
	var code := _status_code(info)
	var button := Button.new()
	button.name = "Row_%s" % id.replace(".", "_")
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(0.0, 34.0)
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	button.clip_text = false
	_style_row_button(button, code)
	button.pressed.connect(_on_row_pressed.bind(id))
	button.focus_entered.connect(_on_row_focus_entered.bind(id))
	_rows_box.add_child(button)
	_row_order.append(id)
	_row_widgets[id] = {"button": button, "age": info.get("age", "")}

func _apply_hint() -> void:
	if _hint == null:
		return
	var hint_key := "base.ui.research.hint"
	var hint_fallback := "Up/Down move · Enter/A select · Esc/B close"
	if _confirming_id != "":
		hint_key = "base.ui.research.hint_confirm"
		hint_fallback = "Left/Right choose · Enter/A confirm · Esc/B cancel"
	elif _focused_kind == "search" or _focused_kind == "clear":
		hint_key = "base.ui.research.hint_search"
		hint_fallback = "Type to filter · Up/Down leave field · Esc/B close"
	elif _focused_kind == "status_chip":
		hint_key = "base.ui.research.hint_filter"
		hint_fallback = "Left/Right choose filter · Enter/A apply · Esc/B close"
	elif _focused_kind == "sort_chip":
		hint_key = "base.ui.research.hint_sort"
		hint_fallback = "Left/Right choose sort · Enter/A apply · Esc/B close"
	elif _focused_kind == "copy" or _focused_kind == "export":
		hint_key = "base.ui.research.hint_actions"
		hint_fallback = "Left/Right choose action · Enter/A activate · Esc/B close"
	var hint := _t(hint_key, hint_fallback)
	_hint.text = _bounded(hint)
	_hint.accessibility_name = _bounded(hint)
	_hint.accessibility_description = _bounded(hint)


func _apply_labels() -> void:
	if _title == null:
		return
	var description := _bounded(_t(
		"base.ui.research.a11y.description",
		"Research tree list. Arrows move, Enter opens confirmation, Escape closes."
	))
	var title := _t("base.ui.research.title", "Research")
	_title.text = _bounded(title)
	_title.accessibility_name = _bounded(title)
	_title.accessibility_description = description
	accessibility_name = _bounded(_t("base.ui.research.a11y.title", "Research tree"))
	accessibility_description = description
	_panel.accessibility_name = accessibility_name
	_panel.accessibility_description = description
	_content.accessibility_name = accessibility_name
	_content.accessibility_description = description

	var ok := bool(_state.get("ok", false))
	var has_rows := not _row_order.is_empty()
	var has_tree := ok and not _all_order.is_empty()
	if has_tree:
		var points := _fmt_int(roundi(float(_state.get("points", 0.0))))
		var rate := _fmt_float(float(_state.get("rate_per_day", 0.0)), 1)
		var completed := _fmt_int(int(_state.get("completed_count", 0)))
		var total := _fmt_int(int(_state.get("node_count", _all_order.size())))
		var age := _age_text(str(_state.get("age", "")))
		_subtitle.text = _bounded(_t(
			"base.ui.research.subtitle",
			"{points} pts · +{rate}/day · {completed} of {total} completed · Age {age}",
			{
				"points": points,
				"rate": rate,
				"completed": completed,
				"total": total,
				"age": age,
			}
		))
	else:
		_subtitle.text = ""
	_subtitle.accessibility_name = _bounded(_subtitle.text)
	_subtitle.accessibility_description = _bounded(_subtitle.text)

	if _filter_bar != null:
		_filter_bar.visible = has_tree
	if _search_label != null:
		var search_label_text := _t("base.ui.research.search.label", "Search")
		_search_label.text = _bounded(search_label_text)
		_search_label.accessibility_name = _bounded(_t(
			"base.ui.research.search.a11y_name",
			"Search technologies"
		))
		_search_label.accessibility_description = _bounded(_t(
			"base.ui.research.search.a11y_desc",
			"Type to filter technologies by name, id, unlock, prerequisite, age, cost, or status."
		))
	if _search_edit != null:
		_search_edit.placeholder_text = _bounded(_t(
			"base.ui.research.search.placeholder",
			"Name, id, unlock, prerequisite, age, cost, or status"
		))
		_search_edit.accessibility_name = _bounded(_t(
			"base.ui.research.search.a11y_name",
			"Search technologies"
		))
		_search_edit.accessibility_description = _bounded(_t(
			"base.ui.research.search.a11y_desc",
			"Type to filter technologies by name, id, unlock, prerequisite, age, cost, or status."
		))
		if _search_edit.text != _search_text:
			_filter_updating = true
			_search_edit.text = _search_text
			_filter_updating = false
	if _clear_button != null:
		var clear_text := _t("base.ui.research.search.clear", "Clear search")
		_clear_button.text = _bounded(clear_text)
		_clear_button.accessibility_name = _bounded(clear_text)
		_clear_button.accessibility_description = _bounded(_t(
			"base.ui.research.search.clear_desc",
			"Clear the research search query and show all technologies."
		))
		_clear_button.disabled = not has_tree or _search_text.is_empty()
	if _search_result != null:
		_search_result.visible = has_tree and filter_active()
		if _search_result.visible:
			_search_result.text = _bounded(_t(
				"base.ui.research.search.result",
				"{shown} of {total} technologies",
				{
					"shown": _fmt_int(_row_order.size()),
					"total": _fmt_int(_all_order.size()),
				}
			))
		else:
			_search_result.text = ""
		_search_result.accessibility_name = _bounded(_search_result.text)
		_search_result.accessibility_description = _bounded(_search_result.text)

	if _status_filter_label != null:
		_status_filter_label.text = _bounded(_t(
			"base.ui.research.filter.label",
			"Status"
		))
		_status_filter_label.accessibility_name = _bounded(_t(
			"base.ui.research.filter.a11y_name",
			"Filter technologies by status"
		))
		_status_filter_label.accessibility_description = _bounded(_t(
			"base.ui.research.filter.a11y_desc",
			"Counts include every technology in the research tree. Search and status filters combine."
		))
	var counts := _status_counts()
	for code in STATUS_FILTER_ORDER:
		var chip := status_chip_node(str(code))
		if chip == null:
			continue
		var label := _status_filter_label_for(str(code))
		var count_text := _fmt_int(int(counts.get(str(code), 0)))
		chip.text = _bounded(_t(
			"base.ui.research.filter.chip",
			"{label} ({count})",
			{"label": label, "count": count_text}
		))
		chip.accessibility_name = _bounded(_t(
			"base.ui.research.filter.chip_a11y",
			"{label}: {count} technologies",
			{"label": label, "count": count_text}
		))
		chip.accessibility_description = _bounded(_t(
			"base.ui.research.filter.chip_desc",
			"Show only {label} technologies. Counts include all research nodes.",
			{"label": label}
		))
		chip.set_pressed_no_signal(str(code) == _status_filter)
		_style_status_chip(chip, str(code) == _status_filter)
		chip.disabled = not has_tree

	if _sort_label != null:
		_sort_label.text = _bounded(_t(
			"base.ui.research.sort.label",
			"Sort"
		))
		_sort_label.accessibility_name = _bounded(_t(
			"base.ui.research.sort.a11y_name",
			"Sort technologies"
		))
		_sort_label.accessibility_description = _bounded(_t(
			"base.ui.research.sort.a11y_desc",
			"Choose how technologies are ordered. Default keeps age groups."
		))
	if _sort_indicator != null:
		_sort_indicator.text = _bounded(_t(
			"base.ui.research.sort.indicator",
			"Order: {mode}",
			{"mode": _sort_mode_label(_sort_mode)}
		))
		_sort_indicator.accessibility_name = _bounded(_sort_indicator.text)
		_sort_indicator.accessibility_description = _bounded(_sort_indicator.text)
	for code in SORT_ORDER:
		var sort_chip := sort_chip_node(str(code))
		if sort_chip == null:
			continue
		var sort_label := _sort_mode_label(str(code))
		sort_chip.text = _bounded(sort_label)
		sort_chip.accessibility_name = _bounded(_t(
			"base.ui.research.sort.chip_a11y",
			"Sort by {mode}",
			{"mode": sort_label}
		))
		sort_chip.accessibility_description = _bounded(_t(
			"base.ui.research.sort.chip_desc",
			"Press Enter, Space, or A to sort rows."
		))
		sort_chip.set_pressed_no_signal(str(code) == _sort_mode)
		_style_status_chip(sort_chip, str(code) == _sort_mode)
		sort_chip.disabled = not has_tree

	for entry in _group_nodes:
		var heading: Label = (entry as Dictionary).get("heading", null)
		if heading == null:
			continue
		var age_id := str((entry as Dictionary).get("id", ""))
		if filter_active():
			heading.text = _bounded(_t(
				"base.ui.research.group_count_filtered",
				"{age} ({shown} of {total})",
				{
					"age": _age_text(age_id),
					"shown": _fmt_int(int((entry as Dictionary).get("count", 0))),
					"total": _fmt_int(int((entry as Dictionary).get("total", 0))),
				}
			))
		else:
			heading.text = _bounded(_t(
				"base.ui.research.group_count",
				"{age} ({count})",
				{
					"age": _age_text(age_id),
					"count": _fmt_int(int((entry as Dictionary).get("count", 0))),
				}
			))
		heading.accessibility_name = _bounded(heading.text)
		heading.accessibility_description = _bounded(_t(
			"base.ui.research.a11y.group",
			"Technology age"
		))

	for id in _row_order:
		var info: Dictionary = _rows_by_id[id]
		var button := _row_button(id)
		if button == null:
			continue
		var text := _row_text(info)
		var code := _status_code(info)
		var age_text := _age_text(str(info.get("age", "")))
		button.text = text
		button.accessibility_name = _bounded(text)
		match code:
			"available":
				button.accessibility_description = _bounded(_t(
					"base.ui.research.row_desc_available",
					"Available. Press Enter or A to unlock."
				))
			"completed":
				button.accessibility_description = _bounded(_t(
					"base.ui.research.row_desc_completed",
					"Already completed."
				))
			"age_locked":
				button.accessibility_description = _bounded(_t(
					"base.ui.research.row_desc_age_locked",
					"Locked until the {age} age.",
					{"age": age_text}
				))
			"prerequisites_missing":
				button.accessibility_description = _bounded(_t(
					"base.ui.research.row_desc_prereq",
					"Complete the prerequisites first."
				))
			"not_enough_points":
				button.accessibility_description = _bounded(_t(
					"base.ui.research.row_desc_points",
					"Not enough research points."
				))
			_:
				button.accessibility_description = _bounded(_status_label(code))

	_scroll.visible = has_rows
	_empty_label.visible = not has_rows
	if not has_rows:
		if not ok:
			var code := str(_state.get("error_code", _state.get("error", "unknown")))
			if code.is_empty():
				code = "unknown"
			_empty_label.text = _bounded(_t(
				"base.ui.research.error",
				"Research unavailable: {code}",
				{"code": code}
			))
		elif _all_order.is_empty():
			_empty_label.text = _bounded(_t(
				"base.ui.research.empty",
				"No technologies in the research tree."
			))
		elif not search_active() and status_filter_active():
			_empty_label.text = _bounded(_t(
				"base.ui.research.filter_no_match",
				"No technologies match this status filter."
			))
		else:
			_empty_label.text = _bounded(_t(
				"base.ui.research.no_match",
				"No technologies match this search."
			))
	else:
		_empty_label.text = ""
	_empty_label.accessibility_name = _bounded(_empty_label.text)
	_empty_label.accessibility_description = _bounded(_empty_label.text)

	if _confirming_id != "":
		_apply_confirm()
	elif _confirm_box != null:
		_confirm_box.visible = false

	_apply_hint()

	if _copy_button != null:
		var copy_text := _t("base.ui.research.copy_button", "Copy")
		_copy_button.text = _bounded(copy_text)
		_copy_button.accessibility_name = _bounded(copy_text)
		_copy_button.accessibility_description = _bounded(_t(
			"base.ui.research.copy_desc",
			"Copy the full research tree as TSV."
		))
		_copy_button.visible = has_tree
		_copy_button.disabled = not has_tree
	if _export_button != null:
		var export_text := _t("base.ui.research.export_button", "Export TSV")
		_export_button.text = _bounded(export_text)
		_export_button.accessibility_name = _bounded(export_text)
		_export_button.accessibility_description = _bounded(_t(
			"base.ui.research.export_desc",
			"Export the full research tree as a TSV file."
		))
		_export_button.visible = has_tree
		_export_button.disabled = not has_tree

	var close_text := _t("base.ui.research.close", "Close")
	_close_button.text = _bounded(close_text)
	_close_button.accessibility_name = _bounded(close_text)
	_close_button.accessibility_description = _bounded(_t(
		"base.ui.research.close_desc",
		"Close the research tree and return to the world."
	))

	_status.text = _status_text
	_status.visible = _status_text != ""
	_status.add_theme_color_override(
		"font_color",
		Color(1.0, 0.55, 0.42) if _status_is_error else Color(0.75, 1.0, 0.75)
	)
	_status.accessibility_name = _bounded(_status_text)
	_status.accessibility_description = _bounded(_status_text)

	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.accessibility_description = _bounded(_t(
			"base.ui.research.a11y.live",
			"Research announcements"
		))
		if _last_announcement.is_empty():
			_a11y.accessibility_name = _a11y.accessibility_description


func _refresh_a11y_descriptions() -> void:
	if _panel == null:
		return
	var description := _bounded(_t(
		"base.ui.research.a11y.description",
		"Research tree list. Arrows move, Enter opens confirmation, Escape closes."
	))
	_panel.accessibility_description = description
	_content.accessibility_description = description
	_title.accessibility_description = description
	if _a11y != null:
		_a11y.accessibility_description = _bounded(_t(
			"base.ui.research.a11y.live",
			"Research announcements"
		))
	if _confirming_id != "":
		_apply_confirm()


func _apply_confirm() -> void:
	if _confirm_box == null or _confirm_label == null:
		return
	if _confirming_id == "" or not _rows_by_id.has(_confirming_id):
		_confirm_box.visible = false
		return
	var info: Dictionary = _rows_by_id[_confirming_id]
	var name := _node_name(info)
	var cost_text := _format_points(float(info.get("cost", 0.0)))
	_confirm_box.visible = true
	var text := _bounded(_t(
		"base.ui.research.confirm",
		"Unlock {name} for {cost} points?",
		{"name": name, "cost": cost_text}
	))
	_confirm_label.text = text
	_confirm_label.accessibility_name = _bounded(text)
	_confirm_label.accessibility_description = _bounded(_t(
		"base.ui.research.confirm_a11y_desc",
		"Confirmation names the technology and exact research point cost. Cancel is focused first.",
		{"name": name, "cost": cost_text}
	))
	var cancel_text := _bounded(_t("base.ui.research.cancel_button", "Cancel"))
	_cancel_button.text = cancel_text
	_cancel_button.accessibility_name = _bounded(cancel_text)
	_cancel_button.accessibility_description = _bounded(_t(
		"base.ui.research.cancel_desc",
		"Cancel without spending points."
	))
	var confirm_text := _bounded(_t("base.ui.research.confirm_button", "Confirm unlock"))
	_confirm_button.text = confirm_text
	_confirm_button.accessibility_name = _bounded(_t(
		"base.ui.research.confirm_button_a11y",
		"Confirm unlock {name} for {cost} points",
		{"name": name, "cost": cost_text}
	))
	_confirm_button.accessibility_description = _bounded(_t(
		"base.ui.research.confirm_button_desc",
		"Confirm spending {cost} points on {name}.",
		{"name": name, "cost": cost_text}
	))


func _row_text(info: Dictionary) -> String:
	var name := _node_name(info)
	var age := _age_text(str(info.get("age", "")))
	var cost := _format_points(float(info.get("cost", 0.0)))
	var status := _status_label(_status_code(info))
	var prereqs := _prerequisites_text(info)
	var unlocks := _unlocks_text(info)
	return _t(
		"base.ui.research.row",
		"{name} · {age} · {cost} pts · {status} · Prerequisites: {prereqs} · Unlocks: {unlocks}",
		{
			"name": name,
			"age": age,
			"cost": cost,
			"status": status,
			"prereqs": prereqs,
			"unlocks": unlocks,
		}
	)


func _status_code(info: Dictionary) -> String:
	if bool(info.get("unlocked", false)):
		return "completed"
	if bool(info.get("age_locked", false)):
		return "age_locked"
	if not bool(info.get("prerequisites_met", true)):
		return "prerequisites_missing"
	if not bool(info.get("affordable", true)):
		return "not_enough_points"
	return "available"


func _status_label(code: String) -> String:
	var spec: Array = STATUS_KEYS.get(code, [])
	if spec.size() == 2:
		return _t(str(spec[0]), str(spec[1]))
	return code


func _node_name(info: Dictionary) -> String:
	var id := str(info.get("id", ""))
	var fallback := str(info.get("name", NODE_FALLBACKS.get(id, id)))
	return _t("base.ui.research.node.%s" % id, fallback)


func _node_name_for_id(id: String) -> String:
	if _rows_by_id.has(id):
		return _node_name(_rows_by_id[id])
	return _t(
		"base.ui.research.node.%s" % id,
		str(NODE_FALLBACKS.get(id, id))
	)


func _unlock_text(id: String) -> String:
	var key := "base.ui.research.unlock.%s" % id.replace(":", "_")
	return _t(key, str(UNLOCK_FALLBACKS.get(id, id)))


func _prerequisites_text(info: Dictionary) -> String:
	var prerequisites = info.get("prerequisites", [])
	if not (prerequisites is Array) or (prerequisites as Array).is_empty():
		return _t("base.ui.research.prereq_none", "None")
	var names: Array[String] = []
	for raw in prerequisites:
		names.append(_node_name_for_id(str(raw)))
	return _bounded(", ".join(names))


func _unlocks_text(info: Dictionary) -> String:
	var unlocks = info.get("unlocks", [])
	if not (unlocks is Array) or (unlocks as Array).is_empty():
		return _t("base.ui.research.prereq_none", "None")
	var names: Array[String] = []
	for raw in unlocks:
		names.append(_unlock_text(str(raw)))
	return _bounded(", ".join(names))


func _missing_prereqs_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	var info: Dictionary = _rows_by_id[id]
	var prerequisites = info.get("prerequisites", [])
	if not (prerequisites is Array):
		return ""
	var names: Array[String] = []
	for raw in prerequisites:
		var prereq_id := str(raw)
		if _rows_by_id.has(prereq_id) and bool((_rows_by_id[prereq_id] as Dictionary).get("unlocked", false)):
			continue
		names.append(_node_name_for_id(prereq_id))
	if names.is_empty():
		return _prerequisites_text(info)
	return _bounded(", ".join(names))


func _refusal_text(id: String, code: String) -> String:
	var info: Dictionary = _rows_by_id.get(id, {})
	var name := _node_name(info) if not info.is_empty() else id
	match code:
		"completed", "already_unlocked":
			return _t(
				"base.ui.research.refused.completed",
				"Already completed: {name}.",
				{"name": name}
			)
		"age_locked":
			var age := _age_text(str(info.get("age", "")))
			return _t(
				"base.ui.research.refused.age_locked",
				"Age locked: {name} requires the {age} age.",
				{"name": name, "age": age}
			)
		"prerequisites_missing", "prerequisite_missing":
			var missing := _missing_prereqs_text(id)
			if missing.is_empty():
				missing = _prerequisites_text(info)
			missing = _bounded(missing)
			return _t(
				"base.ui.research.refused.prerequisites_missing",
				"Prerequisites missing for {name}: {missing}.",
				{"name": name, "missing": missing}
			)
		"not_enough_points", "insufficient_research":
			var cost := _format_points(float(info.get("cost", 0.0)))
			var points := _fmt_int(roundi(float(_state.get("points", 0.0))))
			return _t(
				"base.ui.research.refused.not_enough_points",
				"Not enough points for {name}: {cost} needed, {points} available.",
				{"name": name, "cost": cost, "points": points}
			)
		_:
			return _t(
				"base.ui.research.refused.unknown",
				"Unlock failed for {name}: {code}.",
				{"name": name, "code": code}
			)


func _apply_labels_status_only() -> void:
	_status.text = _status_text
	_status.visible = _status_text != ""
	_status.add_theme_color_override(
		"font_color",
		Color(1.0, 0.55, 0.42) if _status_is_error else Color(0.75, 1.0, 0.75)
	)
	_status.accessibility_name = _bounded(_status_text)
	_status.accessibility_description = _bounded(_status_text)


func _set_status(text: String, is_error: bool = false) -> void:
	_status_text = _bounded(text)
	_status_is_error = is_error
	_apply_labels_status_only()


func _announce(text: String, kind: String) -> void:
	var message := _bounded(text)
	if message.is_empty():
		return
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.text = message
		_a11y.accessibility_name = message
		_a11y.accessibility_description = _bounded(_t(
			"base.ui.research.a11y.live",
			"Research announcements"
		))
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _announce_open() -> void:
	if _row_order.is_empty():
		_announce(_t(
			"base.ui.research.opened_empty",
			"Research opened. {reason}",
			{"reason": _empty_label.text}
		), "open")
		return
	_announce(_t(
		"base.ui.research.opened",
		"Research opened. {points} points, {completed} of {total} completed.",
		{
			"points": _fmt_int(roundi(float(_state.get("points", 0.0)))),
			"completed": _fmt_int(int(_state.get("completed_count", 0))),
			"total": _fmt_int(int(_state.get("node_count", _row_order.size()))),
		}
	), "open")


func _scroll_by(amount: int) -> void:
	if _scroll == null:
		return
	_scroll.scroll_vertical = clampi(
		_scroll.scroll_vertical + amount, 0, scroll_limit()
	)


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(params)
	var value := str(_i18n.t(key, params))
	if value.begins_with("!") and value.ends_with("!"):
		return fallback.format(params)
	return value


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_MAX:
		return trimmed.substr(0, A11Y_MAX).strip_edges()
	return trimmed


func _locale() -> String:
	if _i18n != null and _i18n.has_method("locale"):
		return str(_i18n.locale())
	return WorldI18n.DEFAULT_LOCALE


func _age_text(age: String) -> String:
	if age.is_empty():
		return "—"
	return _t(
		"base.ui.research.age.%s" % age,
		str(AGE_FALLBACKS.get(age, age.capitalize()))
	)


func _format_points(value: float) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, 0))
	return str(roundi(value))


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _fmt_float(value: float, decimals: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return str(snappedf(value, 0.1))
