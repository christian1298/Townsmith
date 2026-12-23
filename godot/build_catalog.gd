extends Control

## Mayor build catalog palette.
##
## Lists every starter blueprint from `core.starter_library(SEED)` with its
## localized name, category, age lock/availability, and cost, and marks the
## currently selected blueprint. The panel is presentation only: Enter/A
## emits `select_requested(id)` for an available row and the world performs
## the selection through the existing starter path. Locked rows refuse locally
## with a localized reason. The panel never writes a save or touches the
## bridge, and the world keeps the selection as session state.
##
## Interaction:
##   - Up/Down or the D-pad move the gold focus ring between rows, Home/End
##     jump to the ends, Tab/Shift+Tab cycle the filter controls, rows, and
##     Close, Enter/Space/A selects an available row, and Esc/B closes without
##     pausing the tree.
##   - A filter bar above the rows carries a deterministic Sort row (Default,
##     Name, Cost, Age), category chips (All plus each category present, with
##     counts), and a search field matching localized name, blueprint id,
##     category, and age (case-insensitive, trimmed). Sort is applied after
##     category/search filtering and within each category group; group order,
##     counts, locked/available state, and the selected marker are preserved.
##     Default keeps the exact existing catalog order byte-for-byte. Name sorts
##     by localized display name case-insensitively, Cost ascending by numeric
##     cost from the existing rows (locale formatting is unchanged), Age by
##     unlock order wood < masonry < industrial < modern < information with
##     unknown/missing ages last; every mode tie-breaks by blueprint id
##     ascending. Left/Right on a category chip changes category, Left/Right on
##     a sort chip changes sort, Left/Right from a row enters the filter bar,
##     and while the search field is focused, text keys are left to the field
##     and never trigger world hotkeys. Opening the catalog resets the filter to
##     All/empty and the sort to Default (session-only).
##   - Every focused control announces its bounded (<=120 char) a11y name
##     through a zero-alpha 1x1 polite live region. Open, filter change, sort
##     change, select, locked refusal, and close announce politely too.
##   - Reduced motion skips the short fade and reveals the panel immediately.

signal select_requested(id: String)
signal closed

const WorldI18n = preload("res://world_i18n.gd")
const ContentI18n = preload("res://content_i18n.gd")
const UiMotion = preload("res://ui_motion.gd")
## Shared design system (docs/13 §7). Preloaded instead of read from the
## autoload so the palette also resolves in headless smoke scenes.
const Design = preload("res://ui_theme.gd")

const A11Y_LIVE_POLITE := 1
const A11Y_MAX := 120
const OPEN_SECONDS := 0.10
const PANEL_MIN_W := 780.0
const SCROLL_MIN_H := 360.0
## Outer gap kept between the bounded panel and the viewport edge at large UI
## scales (150/200% leave only 720/540 logical px of height on 1080p).
const SCREEN_MARGIN := 16.0
## The modal owns the screen while open, so it draws above every HUD chip,
## button, and the time cluster sharing the HUD CanvasLayer, whichever order
## the world added them in. Stays below the pause overlay (layer 90).
const HUD_OVERLAY_Z := 100
const A11Y_STATUS_MAX := 160
const A11Y_DESC_MAX := 240
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "build_catalog.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_DASH := "—"
const SYSTEM_KEYS := {
	"tent": "base.ui.placement_stats.system.tent",
	"timber_shed": "base.ui.placement_stats.system.timber_shed",
	"timber_frame": "base.ui.placement_stats.system.timber_frame",
	"load_bearing_stone": "base.ui.placement_stats.system.load_bearing_stone",
	"half_timber": "base.ui.placement_stats.system.half_timber",
	"load_bearing_brick": "base.ui.placement_stats.system.load_bearing_brick",
	"reinforced_concrete": "base.ui.placement_stats.system.reinforced_concrete",
	"steel_frame": "base.ui.placement_stats.system.steel_frame",
	"composite_core": "base.ui.placement_stats.system.composite_core",
}
const SYSTEM_FALLBACKS := {
	"tent": "Tent",
	"timber_shed": "Timber shed",
	"timber_frame": "Timber frame",
	"load_bearing_stone": "Load-bearing stone",
	"half_timber": "Half-timber",
	"load_bearing_brick": "Load-bearing brick",
	"reinforced_concrete": "Reinforced concrete",
	"steel_frame": "Steel frame",
	"composite_core": "Composite core",
}

const FILTER_ALL := "all"
const SORT_DEFAULT := "default"
const SORT_NAME := "name"
const SORT_COST := "cost"
const SORT_AGE := "age"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_NAME, SORT_COST, SORT_AGE,
]
const SORT_KEYS := {
	"default": "base.ui.build_catalog.sort.default",
	"name": "base.ui.build_catalog.sort.name",
	"cost": "base.ui.build_catalog.sort.cost",
	"age": "base.ui.build_catalog.sort.age",
}
const SORT_FALLBACKS := {
	"default": "Default",
	"name": "Name",
	"cost": "Cost",
	"age": "Age",
}
const AGE_UNLOCK_ORDER: Array[String] = [
	"wood", "masonry", "industrial", "modern", "information",
]
const CATEGORY_ORDER: Array[String] = ["residential", "industry", "civic"]
const CATEGORY_KEYS := {
	"residential": "base.ui.building_detail.kind.residential",
	"industry": "base.ui.building_detail.kind.industry",
	"civic": "base.ui.building_detail.kind.civic",
}
const CATEGORY_FALLBACKS := {
	"residential": "Residential",
	"industry": "Industry",
	"civic": "Civic",
}
const CATEGORY_DE_FALLBACKS := {
	"residential": "Wohngebäude",
	"industry": "Gewerbe",
	"civic": "Gemeinwesen",
}
const AGE_FALLBACKS := {
	"wood": "Wood",
	"masonry": "Masonry",
	"industrial": "Industrial",
	"modern": "Modern",
	"information": "Information",
}
const AGE_DE_FALLBACKS := {
	"wood": "Holz",
	"masonry": "Mauerwerk",
	"industrial": "Industrie",
	"modern": "Moderne",
	"information": "Information",
}

var _i18n
var _open := false
var _last_reveal_instant := true
var _state: Dictionary = {}
var _selected_id := ""
var _focused_kind := ""
var _focused_id := ""
var _suppress_focus_announce := false
var _select_requests := 0
var _locked_attempts := 0
var _status_text := ""
var _status_is_error := false
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _category_filter := FILTER_ALL
var _search_text := ""
var _sort_mode := SORT_DEFAULT
var _filter_updating := false
var _fit_queued := false

var _catalog_items: Array = []
var _catalog_categories: Array[String] = []
var _catalog_counts: Dictionary = {}
var _row_order: Array[String] = []
var _rows_by_id: Dictionary = {}
var _row_widgets: Dictionary = {}
var _group_nodes: Array = []
var _chip_order: Array[String] = []
var _chip_buttons: Dictionary = {}
var _sort_chip_buttons: Dictionary = {}

var _content: Control
var _panel: PanelContainer
var _title: Label
var _subtitle: Label
var _filter_bar: VBoxContainer
var _search_label: Label
var _search_edit: LineEdit
var _clear_button: Button
var _sort_label: Label
var _sort_chips_row: HBoxContainer
var _chips_row: HBoxContainer
var _filter_status: Label
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _empty_label: Label
var _status: Label
var _hint: Label
var _close_button: Button
var _copy_button: Button
var _export_button: Button
var _a11y: Label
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


func _ready() -> void:
	if _i18n == null:
		_i18n = WorldI18n.new()
	_build_ui()
	_apply_labels()
	if is_inside_tree() and not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _panel == null:
		return
	if _open:
		refresh(_state)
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


func title_text() -> String:
	return _title.text if _title != null else ""


func subtitle_text() -> String:
	return _subtitle.text if _subtitle != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func status_text() -> String:
	return _status_text


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func empty_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func rows_visible() -> bool:
	return _scroll != null and _scroll.visible


func row_count() -> int:
	return _row_order.size()


func total_count() -> int:
	return _catalog_items.size()


func row_ids() -> Array:
	return _row_order.duplicate()


func category_filter() -> String:
	return _category_filter


func search_text() -> String:
	return _search_text


func search_node() -> LineEdit:
	return _search_edit


func clear_button() -> Button:
	return _clear_button


func filter_bar_visible() -> bool:
	return _filter_bar != null and _filter_bar.visible


func filter_status_text() -> String:
	return _filter_status.text if _filter_status != null else ""


func chip_ids() -> Array:
	return _chip_order.duplicate()


func chip_text(code: String) -> String:
	var button := _chip_button(code)
	return button.text if button != null else ""


func chip_selected(code: String) -> bool:
	var button := _chip_button(code)
	return button != null and button.button_pressed


func is_filter_active() -> bool:
	return _category_filter != FILTER_ALL or not _search_text.strip_edges().is_empty()


func sort_mode() -> String:
	return _sort_mode


func sort_active() -> bool:
	return _sort_mode != SORT_DEFAULT


func sort_label_text() -> String:
	return _sort_label.text if _sort_label != null else ""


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
	return button != null and button.button_pressed


func sort_chip_ids() -> Array:
	return SORT_ORDER.duplicate()


func focused_sort_code() -> String:
	return _focused_id if _open and _focused_kind == "sort_chip" else ""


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


func selected_id() -> String:
	return _selected_id


func focused_kind() -> String:
	return _focused_kind if _open else ""


func focused_id() -> String:
	return _focused_id if _open else ""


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


func row_cost_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _format_cost(float((_rows_by_id[id] as Dictionary).get("cost", 0.0)))


func row_selected(id: String) -> bool:
	return _rows_by_id.has(id) and id == _selected_id


func row_available(id: String) -> bool:
	if not _rows_by_id.has(id):
		return false
	return bool((_rows_by_id[id] as Dictionary).get("available", false))


func row_locked(id: String) -> bool:
	return _rows_by_id.has(id) and not row_available(id)


func select_requests() -> int:
	return _select_requests


func locked_attempts() -> int:
	return _locked_attempts


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func focus_ring_style_ok() -> bool:
	if _close_button == null or not _close_button.has_theme_stylebox_override("focus"):
		return false
	for action in [_copy_button, _export_button]:
		if action == null or not action.has_theme_stylebox_override("focus"):
			return false
	if _search_edit == null or not _search_edit.has_theme_stylebox_override("focus"):
		return false
	if _clear_button == null or not _clear_button.has_theme_stylebox_override("focus"):
		return false
	for code in _chip_order:
		var chip := _chip_button(str(code))
		if chip == null or not chip.has_theme_stylebox_override("focus"):
			return false
	for code in SORT_ORDER:
		var sort_chip := sort_chip_node(code)
		if sort_chip == null or not sort_chip.has_theme_stylebox_override("focus"):
			return false
	for id in _row_order:
		var button := _row_button(str(id))
		if button == null or not button.has_theme_stylebox_override("focus"):
			return false
	return true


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
	var chips: Array = []
	for code in _chip_order:
		var chip := _chip_button(str(code))
		if chip == null:
			continue
		chips.append({
			"id": str(code),
			"text": _bounded(chip.text),
			"name": _bounded(str(chip.accessibility_name)),
			"description": _bounded(str(chip.accessibility_description)),
			"selected": chip.button_pressed,
		})
	var sort_chips: Array = []
	for code in SORT_ORDER:
		var sort_chip := sort_chip_node(code)
		if sort_chip == null:
			continue
		sort_chips.append({
			"code": code,
			"text": _bounded(sort_chip.text),
			"name": _bounded(str(sort_chip.accessibility_name)),
			"description": _bounded(str(sort_chip.accessibility_description)),
			"selected": sort_chip.button_pressed,
			"disabled": sort_chip.disabled,
		})
	var rows: Array = []
	for id in _row_order:
		var button := _row_button(id)
		var info: Dictionary = _rows_by_id.get(id, {})
		rows.append({
			"id": id,
			"name": _bounded(str(button.accessibility_name)) if button != null else "",
			"description": _bounded(str(button.accessibility_description)) if button != null else "",
			"available": bool(info.get("available", false)),
			"selected": id == _selected_id,
			"cost_text": _format_cost(float(info.get("cost", 0.0))),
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
		"copy_desc": _bounded_desc(_copy_button.accessibility_description) if _copy_button != null else "",
		"export": _bounded(_export_button.accessibility_name) if _export_button != null else "",
		"export_desc": _bounded_desc(_export_button.accessibility_description) if _export_button != null else "",
		"copy_visible": _copy_button != null and _copy_button.visible,
		"export_visible": _export_button != null and _export_button.visible,
		"copy_enabled": _copy_button != null and not _copy_button.disabled,
		"export_enabled": _export_button != null and not _export_button.disabled,
		"search": _bounded(_search_edit.accessibility_name) if _search_edit != null else "",
		"search_placeholder": _bounded(_search_edit.placeholder_text) if _search_edit != null else "",
		"search_desc": _bounded(_search_edit.accessibility_description) if _search_edit != null else "",
		"clear": _bounded(_clear_button.accessibility_name) if _clear_button != null else "",
		"clear_desc": _bounded(_clear_button.accessibility_description) if _clear_button != null else "",
		"filter_status": _bounded(_filter_status.text) if _filter_status != null else "",
		"sort_label": _bounded(_sort_label.text) if _sort_label != null else "",
		"chips": chips,
		"sort_chips": sort_chips,
		"groups": groups,
		"rows": rows,
	}


## Open the modal with a fresh catalog snapshot. A failed or empty catalog is a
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
	_last_announcement = ""
	_last_announcement_kind = ""
	# Opening always starts from All/empty and Default sort so a previous search
	# or sort never hides or reorders blueprints on the next open.
	_category_filter = FILTER_ALL
	_search_text = ""
	_sort_mode = SORT_DEFAULT
	_sync_search_field()
	_rebuild_model()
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
	_open = false
	_content.visible = false
	if _copy_button != null:
		_copy_button.visible = false
		_copy_button.disabled = true
	if _export_button != null:
		_export_button.visible = false
		_export_button.disabled = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if is_inside_tree() and get_viewport() != null:
		var owner := get_viewport().gui_get_focus_owner()
		if owner != null and is_ancestor_of(owner):
			owner.release_focus()
	_status_text = ""
	_status_is_error = false
	if _status != null:
		_status.text = ""
	_announce(_t("base.ui.build_catalog.closed", "Build catalog closed."), "close")
	closed.emit()
	return true


## Rebuild rows from a new state, preserving the focused row across locale or
## selection refreshes. Never announces over the selection/open line.
func refresh(state: Dictionary = {}) -> int:
	if _panel == null:
		return 0
	_state = state.duplicate(true)
	_rebuild_model()
	_rebuild_rows()
	_apply_labels()
	if _open:
		_restore_focus()
	return _row_order.size()


## Programmatic category filter setter (smoke and chip activation). Unknown
## categories are ignored; FILTER_ALL clears the category restriction.
func set_category(code: String, announce: bool = true) -> bool:
	if not _open:
		return false
	if code != FILTER_ALL and not _catalog_categories.has(code):
		return false
	_category_filter = code
	_apply_filter_change(announce)
	return true


## Programmatic search setter. Goes through the same rebuild/announce path as
## typing into the field.
func set_search_text(text: String, announce: bool = true) -> void:
	if not _open:
		return
	_search_text = text
	_sync_search_field()
	_apply_filter_change(announce)


## Select the deterministic sort mode. Unknown codes are ignored; sort is
## session-only and reset to Default on open.
func set_sort_mode(mode: String, announce: bool = true) -> bool:
	if not _open:
		return false
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = SORT_DEFAULT
	if not SORT_ORDER.has(normalized):
		return false
	_sort_mode = normalized
	_apply_filter_change(announce, "sort")
	return true


## Reset category to All and the search field to empty (sort is preserved).
func clear_filters(announce: bool = true) -> void:
	if not _open:
		return
	_category_filter = FILTER_ALL
	_search_text = ""
	_sync_search_field()
	_apply_filter_change(announce)


## World answer after an available row was activated through Enter/A/click.
func report_selected(id: String) -> void:
	var info: Dictionary = _rows_by_id.get(id, {})
	var name := _starter_name(id, str(info.get("name", id)))
	var msg := _t("base.ui.build_catalog.selected", "Selected: {name}", {"name": name})
	_set_status(msg, false)
	_announce(msg, "select")


func report_failure(code: String) -> void:
	var msg := _t(
		"base.ui.build_catalog.select_failed",
		"Selection failed: {code}",
		{"code": code}
	)
	_set_status(msg, true)
	_announce(msg, "error")


# --- input -----------------------------------------------------------------

func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not _open:
		return false
	if ctrl and not shift and code == KEY_C:
		copy_catalog()
		return true
	# While the search field owns focus, text-entry keys (letters, digits,
	# Space, Backspace, Home/End, Left/Right, ...) belong to the field. Only
	# modal navigation keys are claimed here.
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
			KEY_ENTER, KEY_KP_ENTER:
				_submit_search()
				return true
		return false
	match code:
		KEY_ESCAPE, KEY_B:
			close()
			return true
		KEY_TAB:
			_cycle_focus(-1 if shift else 1)
			return true
		KEY_LEFT:
			_handle_left_right(-1)
			return true
		KEY_RIGHT:
			_handle_left_right(1)
			return true
		KEY_UP:
			_move_rows(-1)
			return true
		KEY_DOWN:
			_move_rows(1)
			return true
		KEY_HOME:
			_focus_edge(true)
			return true
		KEY_END:
			_focus_edge(false)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
			_activate_focused()
			return true
	return false


func handle_pad(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_up":
			_move_rows(-1)
			return true
		"ui_down":
			_move_rows(1)
			return true
		"ui_left":
			_handle_left_right(-1)
			return true
		"ui_right":
			_handle_left_right(1)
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


func _move_rows(step: int) -> void:
	if _row_order.is_empty():
		_focus_close(true)
		return
	if _focused_kind != "row":
		# Close and the filter controls enter the rows at the matching edge.
		var edge := _row_order[0] if step >= 0 else _row_order[_row_order.size() - 1]
		_focus_row(edge, true)
		return
	var index := _row_order.find(_focused_id)
	if index < 0:
		index = 0 if step >= 0 else _row_order.size() - 1
	var next := posmod(index + step, _row_order.size())
	_focus_row(_row_order[next], true)


func _cycle_focus(step: int) -> void:
	if _focused_kind == "copy" or _focused_kind == "export":
		if step > 0:
			_focus_close(true)
		elif not _row_order.is_empty():
			_focus_row(_row_order[_row_order.size() - 1], true)
		else:
			_focus_close(true)
		return
	var ring := _focus_tokens()
	if ring.is_empty():
		return
	var current := _current_focus_token()
	var index := ring.find(current)
	if index < 0:
		index = 0 if step >= 0 else ring.size() - 1
	else:
		index = posmod(index + step, ring.size())
	_focus_token(str(ring[index]), true)


func _focus_edge(first: bool) -> void:
	if _row_order.is_empty():
		_focus_close(true)
		return
	if first:
		_focus_row(_row_order[0], true)
	else:
		_focus_row(_row_order[_row_order.size() - 1], true)


func _activate_focused() -> void:
	match _focused_kind:
		"close":
			close()
			return
		"copy":
			copy_catalog()
			return
		"export":
			export_catalog()
			return
		"search":
			_submit_search()
			return
		"clear":
			clear_filters(true)
			return
		"chip":
			if _focused_id != "":
				_set_category_filter(_focused_id, true)
			return
		"sort_chip":
			if _focused_id != "":
				_set_sort_mode(_focused_id, true)
			return
	var id := _focused_id
	if id == "" and not _row_order.is_empty():
		id = _row_order[0]
	if id == "":
		close()
		return
	_activate_row(id)


func _submit_search() -> void:
	if not _open or _focused_kind != "search":
		return
	if _row_order.is_empty():
		return
	_focus_row(_row_order[0], true)


func _handle_left_right(step: int) -> void:
	if _focused_kind == "copy" or _focused_kind == "export" \
			or (_focused_kind == "close" and _actions_enabled()):
		_move_action_controls(step)
		return
	if not filter_bar_visible():
		return
	match _focused_kind:
		"chip":
			if _chip_order.is_empty():
				return
			var index := _chip_order.find(_focused_id)
			if index < 0:
				index = 0
			var next := str(_chip_order[posmod(index + step, _chip_order.size())])
			_focus_chip(next, false)
			_set_category_filter(next, true)
		"sort_chip":
			var sort_index := SORT_ORDER.find(_focused_id)
			if sort_index < 0:
				sort_index = 0
			var next_sort := SORT_ORDER[posmod(sort_index + step, SORT_ORDER.size())]
			if _focus_sort_chip(next_sort, false):
				_set_sort_mode(next_sort, true)
		"search", "clear":
			_cycle_filter_control(step)
		_:
			# Row or Close: enter the filter bar at the nearest edge.
			var tokens := _filter_tokens()
			if tokens.is_empty():
				return
			_focus_token(str(tokens[0] if step >= 0 else tokens[tokens.size() - 1]), true)


func _cycle_filter_control(step: int) -> void:
	var tokens := _filter_tokens()
	if tokens.is_empty():
		return
	var current := _current_focus_token()
	var index := tokens.find(current)
	if index < 0:
		index = 0 if step >= 0 else tokens.size() - 1
	else:
		index = posmod(index + step, tokens.size())
	_focus_token(str(tokens[index]), true)


func _filter_tokens() -> Array[String]:
	var tokens: Array[String] = []
	if not filter_bar_visible():
		return tokens
	tokens.append("search")
	if _clear_button != null and not _clear_button.disabled:
		tokens.append("clear")
	for code in SORT_ORDER:
		var sort_chip := sort_chip_node(code)
		if sort_chip != null and not sort_chip.disabled:
			tokens.append("sort:" + code)
	for code in _chip_order:
		tokens.append("chip:" + str(code))
	return tokens


func _focus_tokens() -> Array[String]:
	var ring := _filter_tokens()
	for id in _row_order:
		ring.append("row:" + str(id))
	ring.append("close")
	return ring


func _current_focus_token() -> String:
	match _focused_kind:
		"search":
			return "search"
		"clear":
			return "clear"
		"chip":
			return "chip:" + _focused_id
		"sort_chip":
			return "sort:" + _focused_id
		"row":
			return "row:" + _focused_id
		"close":
			return "close"
		"copy":
			return "copy"
		"export":
			return "export"
	return ""


func _focus_token(token: String, announce: bool) -> bool:
	if token == "close":
		_focus_close(announce)
		return true
	if token == "search":
		return _focus_search(announce)
	if token == "clear":
		return _focus_clear(announce)
	if token.begins_with("chip:"):
		return _focus_chip(token.substr(5), announce)
	if token.begins_with("sort:"):
		return _focus_sort_chip(token.substr(5), announce)
	if token.begins_with("row:"):
		return _focus_row(token.substr(4), announce)
	return false


func _activate_row(id: String) -> void:
	if not _rows_by_id.has(id):
		return
	var info: Dictionary = _rows_by_id[id]
	if not bool(info.get("available", false)):
		_locked_attempts += 1
		var age := _age_text(str(info.get("age", "")))
		var msg := _t(
			"base.ui.build_catalog.locked_message",
			"Locked: requires the {age} age.",
			{"age": age}
		)
		_set_status(msg, true)
		_announce(msg, "locked")
		return
	_select_requests += 1
	select_requested.emit(id)


func _on_row_pressed(id: String) -> void:
	if not _open:
		return
	_focus_row(id, false)
	_activate_row(id)


func _on_row_focus_entered(id: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "row"
	_focused_id = id
	var button := _row_button(id)
	if button != null:
		_announce(_bounded(str(button.accessibility_name)), "focus")


func _on_close_focus_entered() -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "close"
	_focused_id = ""
	if _close_button != null:
		_announce(_bounded(str(_close_button.accessibility_name)), "focus")


func _on_copy_focus_entered() -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "copy"
	_focused_id = ""
	if _copy_button != null:
		_announce(_bounded(str(_copy_button.accessibility_name)), "focus")


func _on_export_focus_entered() -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "export"
	_focused_id = ""
	if _export_button != null:
		_announce(_bounded(str(_export_button.accessibility_name)), "focus")


func _on_copy_pressed() -> void:
	if not _open:
		return
	_focus_copy(false)
	copy_catalog()


func _on_export_pressed() -> void:
	if not _open:
		return
	_focus_export(false)
	export_catalog()


func _on_search_focus_entered() -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "search"
	_focused_id = ""
	if _search_edit != null:
		_announce(_bounded(str(_search_edit.accessibility_name)), "focus")


func _on_clear_focus_entered() -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "clear"
	_focused_id = ""
	if _clear_button != null:
		_announce(_bounded(str(_clear_button.accessibility_name)), "focus")


func _on_chip_focus_entered(code: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "chip"
	_focused_id = code
	var chip := _chip_button(code)
	if chip != null:
		_announce(_bounded(str(chip.accessibility_name)), "focus")


func _on_chip_pressed(code: String) -> void:
	if not _open:
		return
	_focus_chip(code, false)
	_set_category_filter(code, true)


func _on_sort_chip_focus_entered(code: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "sort_chip"
	_focused_id = code
	var chip := sort_chip_node(code)
	if chip != null:
		_announce(_bounded(str(chip.accessibility_name)), "focus")


func _on_sort_chip_pressed(code: String) -> void:
	if not _open:
		return
	_focus_sort_chip(code, false)
	_set_sort_mode(code, true)


func _on_search_changed(text: String) -> void:
	if _filter_updating or not _open:
		return
	_search_text = text
	_apply_filter_change(true)


func _on_search_submitted(_text: String) -> void:
	_submit_search()


func _on_search_gui_input(event: InputEvent) -> void:
	if not _open or not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	var code := key.keycode if key.keycode != 0 else key.physical_keycode
	if not (code in [KEY_ESCAPE, KEY_TAB, KEY_UP, KEY_DOWN, KEY_ENTER, KEY_KP_ENTER]):
		return
	if handle_key(code, key.shift_pressed, key.ctrl_pressed):
		get_viewport().set_input_as_handled()


func _on_clear_pressed() -> void:
	if not _open:
		return
	clear_filters(true)


# --- focus ----------------------------------------------------------------

func _row_button(id: String) -> Button:
	if not _row_widgets.has(id):
		return null
	var widget: Dictionary = _row_widgets[id]
	var button = widget.get("button", null)
	if button != null and is_instance_valid(button):
		return button
	return null


func _chip_button(code: String) -> Button:
	if not _chip_buttons.has(code):
		return null
	var button = _chip_buttons[code]
	if button != null and is_instance_valid(button):
		return button
	return null


func _focus_search(announce: bool = true) -> bool:
	if not _open or not filter_bar_visible() or _search_edit == null \
			or not is_instance_valid(_search_edit):
		return false
	_focused_kind = "search"
	_focused_id = ""
	_suppress_focus_announce = true
	_search_edit.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(_search_edit.accessibility_name)), "focus")
	return true


func _focus_clear(announce: bool = true) -> bool:
	if not _open or not filter_bar_visible() or _clear_button == null \
			or not is_instance_valid(_clear_button) or _clear_button.disabled:
		return false
	_focused_kind = "clear"
	_focused_id = ""
	_suppress_focus_announce = true
	_clear_button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(_clear_button.accessibility_name)), "focus")
	return true


func _focus_chip(code: String, announce: bool = true) -> bool:
	if not _open or not filter_bar_visible():
		return false
	var button := _chip_button(code)
	if button == null or button.disabled or button.focus_mode == Control.FOCUS_NONE:
		return false
	_focused_kind = "chip"
	_focused_id = code
	_suppress_focus_announce = true
	button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(button.accessibility_name)), "focus")
	return true


func _focus_sort_chip(code: String, announce: bool = true) -> bool:
	if not _open or not filter_bar_visible():
		return false
	var button := sort_chip_node(code)
	if button == null or button.disabled or button.focus_mode == Control.FOCUS_NONE:
		return false
	_focused_kind = "sort_chip"
	_focused_id = code
	_suppress_focus_announce = true
	button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(button.accessibility_name)), "focus")
	return true


func _focus_row(id: String, announce: bool = true) -> bool:
	if not _open:
		return false
	var button := _row_button(id)
	if button == null or not is_instance_valid(button) or button.disabled:
		return false
	if button.focus_mode == Control.FOCUS_NONE:
		return false
	_focused_kind = "row"
	_focused_id = id
	_suppress_focus_announce = true
	button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(button.accessibility_name)), "focus")
	return true


func _focus_close(announce: bool = true) -> void:
	if not _open or _close_button == null or not is_instance_valid(_close_button):
		return
	_focused_kind = "close"
	_focused_id = ""
	_suppress_focus_announce = true
	_close_button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(_close_button.accessibility_name)), "focus")


func _actions_enabled() -> bool:
	return _copy_enabled() and _export_enabled()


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
	_suppress_focus_announce = true
	_copy_button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(_copy_button.accessibility_name)), "focus")
	return true


func _focus_export(announce: bool = true) -> bool:
	if not _export_enabled():
		return false
	_focused_kind = "export"
	_focused_id = ""
	_suppress_focus_announce = true
	_export_button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(_export_button.accessibility_name)), "focus")
	return true


func _move_action_controls(step: int) -> bool:
	if not _open:
		return false
	var effective := -step if is_layout_rtl() else step
	var ring: Array[String] = []
	if _copy_enabled():
		ring.append("copy")
	if _export_enabled():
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


func _initial_focus(announce: bool) -> void:
	if _row_order.is_empty():
		_focus_close(announce)
		return
	if _row_order.has(_selected_id) and _focus_row(_selected_id, announce):
		return
	_focus_row(_row_order[0], announce)


func _restore_focus() -> void:
	if not _open:
		return
	match _focused_kind:
		"close":
			_focus_close(false)
			return
		"search":
			if _focus_search(false):
				return
		"clear":
			if _focus_clear(false):
				return
			if _focus_search(false):
				return
		"chip":
			if _focus_chip(_focused_id, false):
				return
		"sort_chip":
			if _focus_sort_chip(_focused_id, false):
				return
		"copy":
			if _focus_copy(false):
				return
			_focus_close(false)
			return
		"export":
			if _focus_export(false):
				return
			_focus_close(false)
			return
		"row":
			if _row_order.has(_focused_id) and _focus_row(_focused_id, false):
				return
			if not _row_order.is_empty() and _focus_row(_row_order[0], false):
				return
			if _focus_search(false):
				return
	_initial_focus(false)


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	name = "BuildCatalog"
	z_index = HUD_OVERLAY_Z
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
	Design.set_style_role(_panel, "panel", _modal_style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	Design.set_color_role(_title, "font_color", "text")
	column.add_child(_title)

	_subtitle = Label.new()
	_subtitle.name = "Subtitle"
	_subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_subtitle.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_subtitle, "font_color", "text_muted")
	column.add_child(_subtitle)

	_filter_bar = VBoxContainer.new()
	_filter_bar.name = "FilterBar"
	_filter_bar.add_theme_constant_override("separation", 6)
	_filter_bar.visible = false
	column.add_child(_filter_bar)

	var search_row := HBoxContainer.new()
	search_row.name = "SearchRow"
	search_row.add_theme_constant_override("separation", 8)
	_filter_bar.add_child(search_row)

	_search_label = Label.new()
	_search_label.name = "SearchLabel"
	_search_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_search_label, "font_color", "text_muted")
	search_row.add_child(_search_label)

	_search_edit = LineEdit.new()
	_search_edit.name = "Search"
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.custom_minimum_size = Vector2(0.0, 30.0)
	_search_edit.focus_mode = Control.FOCUS_ALL
	_search_edit.max_length = 64
	_search_edit.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_search_edit, "font_color", "text")
	Design.set_color_role(_search_edit, "font_placeholder_color", "text_faint")
	Design.set_style_role(_search_edit, "normal", func() -> StyleBox: return Design.input())
	Design.set_style_role(_search_edit, "focus", func() -> StyleBox: return Design.input_focus())
	_search_edit.text_changed.connect(_on_search_changed)
	_search_edit.text_submitted.connect(_on_search_submitted)
	_search_edit.gui_input.connect(_on_search_gui_input)
	_search_edit.focus_entered.connect(_on_search_focus_entered)
	search_row.add_child(_search_edit)

	_clear_button = Button.new()
	_clear_button.name = "ClearFilters"
	_clear_button.custom_minimum_size = Vector2(112.0, 30.0)
	_clear_button.focus_mode = Control.FOCUS_ALL
	_style_action_button(_clear_button)
	_clear_button.pressed.connect(_on_clear_pressed)
	_clear_button.focus_entered.connect(_on_clear_focus_entered)
	search_row.add_child(_clear_button)

	_sort_label = Label.new()
	_sort_label.name = "SortLabel"
	_sort_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_sort_label, "font_color", "text_muted")
	_filter_bar.add_child(_sort_label)

	_sort_chips_row = HBoxContainer.new()
	_sort_chips_row.name = "SortChipsRow"
	_sort_chips_row.add_theme_constant_override("separation", 6)
	_filter_bar.add_child(_sort_chips_row)
	for code in SORT_ORDER:
		var sort_chip := Button.new()
		sort_chip.name = "SortChip_%s" % code
		sort_chip.toggle_mode = true
		sort_chip.focus_mode = Control.FOCUS_ALL
		sort_chip.custom_minimum_size = Vector2(0.0, 30.0)
		_style_filter_chip(sort_chip, false)
		sort_chip.pressed.connect(_on_sort_chip_pressed.bind(code))
		sort_chip.focus_entered.connect(_on_sort_chip_focus_entered.bind(code))
		_sort_chips_row.add_child(sort_chip)
		_sort_chip_buttons[code] = sort_chip

	_chips_row = HBoxContainer.new()
	_chips_row.name = "CategoryChips"
	_chips_row.add_theme_constant_override("separation", 6)
	_filter_bar.add_child(_chips_row)

	_filter_status = Label.new()
	_filter_status.name = "FilterStatus"
	_filter_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_filter_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_filter_status, "font_color", "text_muted")
	_filter_status.visible = false
	_filter_bar.add_child(_filter_status)

	_scroll = ScrollContainer.new()
	_scroll.name = "RowsScroll"
	_scroll.custom_minimum_size = Vector2(0.0, SCROLL_MIN_H)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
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
	_empty_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_empty_label, "font_color", "text_muted")
	_empty_label.visible = false
	column.add_child(_empty_label)

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_status, "font_color", "text_muted")
	_status.custom_minimum_size = Vector2(0.0, 18.0)
	column.add_child(_status)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_hint, "font_color", "text_muted")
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

	# Zero-alpha polite live region on the always-visible root, so the close
	# announcement still reaches a screen reader after the content hides.
	_a11y = Label.new()
	_a11y.name = "BuildCatalogA11y"
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_a11y)
	resized.connect(_queue_fit)
	_panel.resized.connect(_queue_fit)


func _style_action_button(button: Button) -> void:
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "catalog_action", _render_action_button.bind(button))
	_render_action_button(button)


## Re-resolve one action button from the active mode. Split so a replay never
## rewrites the role registry it is iterating.
func _render_action_button(button: Button) -> void:
	var styles := Design.button_styles(Design.BUTTON_SECONDARY)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(Design.BUTTON_SECONDARY)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


func _style_filter_chip(button: Button, selected: bool) -> void:
	button.set_meta(&"catalog_selected", selected)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "catalog_chip", _render_filter_chip.bind(button))
	_render_filter_chip(button)


func _render_filter_chip(button: Button) -> void:
	var selected := bool(button.get_meta(&"catalog_selected", false))
	Design.set_color_role(button, "font_color", "accent" if selected else "text")
	Design.set_color_role(button, "font_hover_color", "text")
	Design.set_color_role(button, "font_pressed_color", "accent")
	Design.set_color_role(button, "font_focus_color", "text")
	var normal_state := Design.ROW_SELECTED if selected else Design.ROW_NORMAL
	button.add_theme_stylebox_override("normal", Design.row_style(normal_state))
	button.add_theme_stylebox_override("hover", Design.row_style(Design.ROW_HOVER))
	button.add_theme_stylebox_override("pressed", Design.row_style(Design.ROW_SELECTED))
	button.add_theme_stylebox_override("focus", Design.row_style(Design.ROW_FOCUS))


func _style_row_button(button: Button, selected: bool) -> void:
	button.set_meta(&"catalog_selected", selected)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "catalog_row", _render_row_button.bind(button))
	_render_row_button(button)


func _render_row_button(button: Button) -> void:
	var selected := bool(button.get_meta(&"catalog_selected", false))
	Design.set_color_role(button, "font_color", "accent" if selected else "text")
	Design.set_color_role(button, "font_hover_color", "text")
	Design.set_color_role(button, "font_pressed_color", "accent")
	Design.set_color_role(button, "font_focus_color", "text")
	var normal_state := Design.ROW_SELECTED if selected else Design.ROW_NORMAL
	button.add_theme_stylebox_override("normal", Design.row_style(normal_state))
	button.add_theme_stylebox_override("hover", Design.row_style(Design.ROW_HOVER))
	button.add_theme_stylebox_override("pressed", Design.row_style(Design.ROW_SELECTED))
	button.add_theme_stylebox_override(
		"disabled",
		Design.box(
			Design.surface(),
			Design.border(),
			1,
			Design.RADIUS_SMALL,
			Vector4(Design.SPACE_XS, 0, Design.SPACE_XS, 0)
		)
	)
	button.add_theme_stylebox_override("focus", Design.row_style(Design.ROW_FOCUS))


## Modal surface with the catalog's interior padding, re-resolved on replay.
func _modal_style() -> StyleBoxFlat:
	var style := Design.modal()
	style.set_content_margin_all(Design.SPACE_XL)
	return style


## Bound the catalog body to the viewport so the hint and Copy/Export/Close
## footer stay pinned and reachable at 150/200% UI scale. The authored 360 px
## body is kept while it fits (100% is unchanged); when the logical viewport is
## shorter, only the shortfall is taken from the scroll area, and the rows stay
## reachable through its scrollbar. Layout only: no text, focus, or state change.
func _fit_to_viewport() -> void:
	if _scroll == null or _panel == null:
		return
	if size.y <= 0.0 or _panel.size.x <= 0.0:
		return
	var current := _scroll.custom_minimum_size.y
	var preferred := _panel.get_combined_minimum_size().y - current + SCROLL_MIN_H
	var available := maxf(0.0, size.y - SCREEN_MARGIN * 2.0)
	var body := SCROLL_MIN_H
	if preferred > available:
		body = maxf(0.0, available - (preferred - SCROLL_MIN_H))
	if is_equal_approx(current, body):
		return
	_scroll.custom_minimum_size.y = body
	# Re-measure once after the layout settles on the new body height.
	_queue_fit()


## Defer the fit until pending container sorts have run: autowrap labels report
## a huge minimum height at width 0, which would collapse the body by mistake.
## A deferred call is dropped safely if the panel is freed first.
func _queue_fit() -> void:
	if _fit_queued or not is_inside_tree():
		return
	_fit_queued = true
	_fit_deferred.call_deferred()


func _fit_deferred() -> void:
	_fit_queued = false
	_fit_to_viewport()


## Re-resolve every hand-styled control from the active theme mode. Called on a
## live root-theme change and safe to call again at any time; visual only.
func apply_theme() -> void:
	if _panel == null:
		return
	Design.replay_roles(self)
	_apply_status_tone()
	_queue_fit()


func _apply_status_tone() -> void:
	if _status == null:
		return
	Design.set_color_role(
		_status, "font_color", "danger" if _status_is_error else "success"
	)


func _rebuild_model() -> void:
	_catalog_items.clear()
	_catalog_categories.clear()
	_catalog_counts.clear()
	_rows_by_id.clear()
	var raw_items = _state.get("items", [])
	if not (raw_items is Array):
		raw_items = []
	var by_category: Dictionary = {}
	for raw in raw_items:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var id := str(item.get("id", ""))
		if id.is_empty():
			continue
		var category := str(item.get("category", ""))
		if not by_category.has(category):
			by_category[category] = []
		(by_category[category] as Array).append(item)
	var categories: Array[String] = []
	for category in CATEGORY_ORDER:
		if by_category.has(category):
			categories.append(category)
	var extra: Array = []
	for category in by_category.keys():
		var code := str(category)
		if not CATEGORY_ORDER.has(code):
			extra.append(code)
	extra.sort()
	for code in extra:
		categories.append(str(code))
	for category in categories:
		var group_items: Array = by_category[category]
		_catalog_categories.append(category)
		_catalog_counts[category] = group_items.size()
		for raw in group_items:
			var item: Dictionary = raw
			var id := str(item.get("id", ""))
			var avail_raw = item.get("available", false)
			var available := false
			if avail_raw is bool:
				available = bool(avail_raw)
			var cost_raw = item.get("material_cost", 0.0)
			var cost_value := 0.0
			if not (cost_raw is bool) and (cost_raw is int or cost_raw is float):
				cost_value = float(cost_raw)
			var info := {
				"id": id,
				"name": str(item.get("name", id)),
				"category": str(item.get("category", "")),
				"age": str(item.get("age", "")),
				"available": available,
				"cost": cost_value,
			}
			_catalog_items.append(info)
			_rows_by_id[id] = info
	if _category_filter != FILTER_ALL and not _catalog_categories.has(_category_filter):
		_category_filter = FILTER_ALL
	_rebuild_filter_chips()


func _rebuild_filter_chips() -> void:
	if _chips_row == null:
		return
	for child in _chips_row.get_children():
		_chips_row.remove_child(child)
		child.queue_free()
	_chip_order.clear()
	_chip_buttons.clear()
	if _catalog_items.is_empty():
		return
	_chip_order.append(FILTER_ALL)
	for category in _catalog_categories:
		_chip_order.append(category)
	for code in _chip_order:
		var button := Button.new()
		button.name = "Chip_%s" % code
		button.toggle_mode = true
		button.focus_mode = Control.FOCUS_ALL
		button.custom_minimum_size = Vector2(0.0, 30.0)
		_style_filter_chip(button, code == _category_filter)
		button.pressed.connect(_on_chip_pressed.bind(code))
		button.focus_entered.connect(_on_chip_focus_entered.bind(code))
		_chips_row.add_child(button)
		_chip_buttons[code] = button


func _rebuild_rows() -> void:
	if _rows_box == null:
		return
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.queue_free()
	_row_order.clear()
	_row_widgets.clear()
	_group_nodes.clear()
	_selected_id = str(_state.get("selected_id", ""))
	var visible_by_category: Dictionary = {}
	for raw in _catalog_items:
		var info: Dictionary = raw
		var category := str(info.get("category", ""))
		if _category_filter != FILTER_ALL and category != _category_filter:
			continue
		if not _matches_search(info):
			continue
		if not visible_by_category.has(category):
			visible_by_category[category] = []
		(visible_by_category[category] as Array).append(info)
	for category in _catalog_categories:
		if not visible_by_category.has(category):
			continue
		var group_items: Array = visible_by_category[category]
		if _sort_mode != SORT_DEFAULT:
			_sort_items(group_items)
		var heading := Label.new()
		heading.name = "Group_%s" % category
		heading.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
		Design.set_color_role(heading, "font_color", "accent")
		_rows_box.add_child(heading)
		_group_nodes.append({
			"id": category,
			"heading": heading,
			"count": group_items.size(),
		})
		for raw in group_items:
			var info: Dictionary = raw
			var id := str(info.get("id", ""))
			var selected := id == _selected_id
			var button := Button.new()
			button.name = "Row_%s" % id.replace(":", "_")
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.focus_mode = Control.FOCUS_ALL
			button.custom_minimum_size = Vector2(0.0, 34.0)
			button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			button.clip_text = false
			_style_row_button(button, selected)
			button.pressed.connect(_on_row_pressed.bind(id))
			button.focus_entered.connect(_on_row_focus_entered.bind(id))
			_rows_box.add_child(button)
			_row_order.append(id)
			_row_widgets[id] = {"button": button, "category": category}


func _sort_items(items: Array) -> void:
	match _sort_mode:
		SORT_NAME:
			items.sort_custom(_sort_less_name)
		SORT_COST:
			items.sort_custom(_sort_less_cost)
		SORT_AGE:
			items.sort_custom(_sort_less_age)


## Localized display name (same resolution as the row text), trimmed and
## case-folded for stable Name ordering.
func _sort_name_key(info: Dictionary) -> String:
	var id := str(info.get("id", ""))
	return _starter_name(id, str(info.get("name", id))).strip_edges().to_lower()


func _sort_less_name(a: Dictionary, b: Dictionary) -> bool:
	var name_a := _sort_name_key(a)
	var name_b := _sort_name_key(b)
	if name_a != name_b:
		return name_a < name_b
	return str(a.get("id", "")) < str(b.get("id", ""))


## Numeric cost ascending from the existing row model; non-finite costs sort
## last. The displayed locale-formatted cost is unchanged.
func _sort_less_cost(a: Dictionary, b: Dictionary) -> bool:
	var cost_a := float(a.get("cost", 0.0))
	var cost_b := float(b.get("cost", 0.0))
	var finite_a := is_finite(cost_a)
	var finite_b := is_finite(cost_b)
	if finite_a != finite_b:
		return finite_a
	if finite_a and cost_a != cost_b:
		return cost_a < cost_b
	return str(a.get("id", "")) < str(b.get("id", ""))


func _age_sort_rank(info: Dictionary) -> int:
	var age := str(info.get("age", "")).strip_edges().to_lower()
	var index := AGE_UNLOCK_ORDER.find(age)
	return index if index >= 0 else AGE_UNLOCK_ORDER.size()


## Age unlock order (wood -> information), unknown/missing ages last.
func _sort_less_age(a: Dictionary, b: Dictionary) -> bool:
	var rank_a := _age_sort_rank(a)
	var rank_b := _age_sort_rank(b)
	if rank_a != rank_b:
		return rank_a < rank_b
	return str(a.get("id", "")) < str(b.get("id", ""))


func _matches_search(info: Dictionary) -> bool:
	var needle := _search_text.strip_edges().to_lower()
	if needle.is_empty():
		return true
	for field in _search_fields(info):
		if str(field).to_lower().contains(needle):
			return true
	return false


func _search_fields(info: Dictionary) -> Array:
	var id := str(info.get("id", ""))
	var fields: Array = [id, str(info.get("name", id))]
	if id.begins_with("base:"):
		var slug := id.get_slice(":", 1)
		fields.append(slug)
		var key := "base.content.starter.%s" % slug
		for locale_code in ["en", "de"]:
			var localized := ContentI18n.display(key, locale_code)
			if localized != key:
				fields.append(localized)
	var category := str(info.get("category", ""))
	fields.append(category)
	fields.append(_category_text(category))
	fields.append(str(CATEGORY_FALLBACKS.get(category, category)))
	fields.append(str(CATEGORY_DE_FALLBACKS.get(category, "")))
	var age := str(info.get("age", ""))
	fields.append(age)
	fields.append(_age_text(age))
	fields.append(str(AGE_FALLBACKS.get(age, age)))
	fields.append(str(AGE_DE_FALLBACKS.get(age, "")))
	return fields


func _sync_search_field() -> void:
	if _search_edit == null:
		return
	if _search_edit.text == _search_text:
		return
	_filter_updating = true
	_search_edit.text = _search_text
	_filter_updating = false


func _set_category_filter(code: String, announce: bool) -> void:
	if code != FILTER_ALL and not _catalog_categories.has(code):
		return
	_category_filter = code
	_apply_filter_change(announce)


func _apply_filter_change(announce: bool, announce_kind: String = "filter") -> void:
	_rebuild_rows()
	_apply_labels()
	if _open:
		_restore_focus()
		if announce:
			if announce_kind == "sort":
				_announce_sort_result()
			else:
				_announce_filter_result()


func _set_sort_mode(mode: String, announce: bool) -> void:
	if not SORT_ORDER.has(mode):
		return
	_sort_mode = mode
	_apply_filter_change(announce, "sort")


func _sort_mode_text(mode: String) -> String:
	if SORT_KEYS.has(mode):
		return _t(
			str(SORT_KEYS[mode]),
			str(SORT_FALLBACKS.get(mode, mode.capitalize()))
		)
	return _t("base.ui.build_catalog.sort.default", "Default")


func _announce_sort_result() -> void:
	var mode_text := _sort_mode_text(_sort_mode)
	var shown := _row_order.size()
	var total := _catalog_items.size()
	if shown == 0 and total > 0:
		_announce(_t(
			"base.ui.build_catalog.sort.announce_empty",
			"Sorted by {mode}. No matches. Showing 0 of {total}.",
			{
				"mode": mode_text,
				"total": _fmt_int(total),
			}
		), "sort")
		return
	_announce(_t(
		"base.ui.build_catalog.sort.announce",
		"Sorted by {mode}. Showing {shown} of {total} blueprints.",
		{
			"mode": mode_text,
			"shown": _fmt_int(shown),
			"total": _fmt_int(total),
		}
	), "sort")


func _announce_filter_result() -> void:
	var shown := _row_order.size()
	var total := _catalog_items.size()
	if shown == 0 and total > 0:
		_announce(_t(
			"base.ui.build_catalog.filter.announce_empty",
			"No blueprints match. Showing 0 of {total}.",
			{"total": _fmt_int(total)}
		), "filter")
		return
	_announce(_t(
		"base.ui.build_catalog.filter.announce",
		"Showing {shown} of {total} blueprints.",
		{
			"shown": _fmt_int(shown),
			"total": _fmt_int(total),
		}
	), "filter")


func _apply_labels() -> void:
	if _title == null:
		return
	var description := _bounded(_t(
		"base.ui.build_catalog.a11y.description",
		"Starter blueprint list. Arrows move, Enter selects, Escape closes."
	))
	var title := _t("base.ui.build_catalog.title", "Build catalog")
	_title.text = title
	_title.accessibility_name = _bounded(title)
	_title.accessibility_description = description
	accessibility_name = _bounded(_t("base.ui.build_catalog.a11y.title", "Build catalog"))
	accessibility_description = description
	_panel.accessibility_name = accessibility_name
	_panel.accessibility_description = description
	_content.accessibility_name = accessibility_name
	_content.accessibility_description = description

	var ok := bool(_state.get("ok", false))
	var total_count := _catalog_items.size()
	var available_count := 0
	for raw in _catalog_items:
		if bool((raw as Dictionary).get("available", false)):
			available_count += 1
	if ok and total_count > 0:
		var age_code := str(_state.get("age", ""))
		var age_text := _age_text(age_code) if age_code != "" else ""
		_subtitle.text = _t(
			"base.ui.build_catalog.subtitle",
			"Age {age} · {available} of {total} available",
			{
				"age": age_text,
				"available": _fmt_int(available_count),
				"total": _fmt_int(total_count),
			}
		)
	else:
		_subtitle.text = ""
	_subtitle.accessibility_name = _bounded(_subtitle.text)
	_subtitle.accessibility_description = _bounded(_subtitle.text)

	var has_catalog_items := ok and total_count > 0
	if _filter_bar != null:
		_filter_bar.visible = has_catalog_items
	if _search_label != null:
		var search_name := _t(
			"base.ui.build_catalog.search.a11y_name",
			"Search blueprints"
		)
		var search_desc := _t(
			"base.ui.build_catalog.search.a11y_desc",
			"Case-insensitive filter over name, id, category, and age."
		)
		_search_label.text = _t("base.ui.build_catalog.search.label", "Search")
		_search_label.accessibility_name = _bounded(search_name)
		_search_label.accessibility_description = _bounded(search_desc)
		if _search_edit != null:
			_search_edit.placeholder_text = _t(
				"base.ui.build_catalog.search.placeholder",
				"Name, id, category, or age"
			)
			if _search_edit.text != _search_text:
				_filter_updating = true
				_search_edit.text = _search_text
				_filter_updating = false
			_search_edit.accessibility_name = _bounded(search_name)
			_search_edit.accessibility_description = _bounded(search_desc)
	if _clear_button != null:
		var clear_text := _t(
			"base.ui.build_catalog.filter.clear",
			"Clear filters"
		)
		_clear_button.text = clear_text
		_clear_button.accessibility_name = _bounded(clear_text)
		_clear_button.accessibility_description = _bounded(_t(
			"base.ui.build_catalog.filter.clear_desc",
			"Reset category and search filters."
		))
		_clear_button.disabled = not has_catalog_items or not is_filter_active()
	if _sort_label != null:
		var sort_label_text := _t("base.ui.build_catalog.sort.label", "Sort")
		var sort_group_desc := _t(
			"base.ui.build_catalog.sort.a11y_group",
			"Sort blueprints"
		)
		_sort_label.text = sort_label_text
		_sort_label.accessibility_name = _bounded(sort_label_text)
		_sort_label.accessibility_description = _bounded(sort_group_desc)
	var sort_chip_desc := _t(
		"base.ui.build_catalog.sort.chip_desc",
		"Press Enter, Space, or A to sort by this option."
	)
	for code in SORT_ORDER:
		var sort_chip := sort_chip_node(code)
		if sort_chip == null:
			continue
		var sort_text := _sort_mode_text(code)
		var sort_a11y_text := _t(
			"base.ui.build_catalog.sort.chip",
			"Sort: {mode}",
			{"mode": sort_text}
		)
		sort_chip.text = sort_text
		sort_chip.set_pressed_no_signal(code == _sort_mode)
		sort_chip.disabled = not has_catalog_items
		sort_chip.accessibility_name = _bounded(sort_a11y_text)
		sort_chip.accessibility_description = _bounded(sort_chip_desc)
		_style_filter_chip(sort_chip, code == _sort_mode)
	for code in _chip_order:
		var chip := _chip_button(str(code))
		if chip == null:
			continue
		var category_code := str(code)
		var chip_label := _t(
			"base.ui.build_catalog.filter.all",
			"All"
		) if category_code == FILTER_ALL else _category_text(category_code)
		var chip_count := total_count if category_code == FILTER_ALL \
			else int(_catalog_counts.get(category_code, 0))
		var chip_text := _t(
			"base.ui.build_catalog.group_count",
			"{category} ({count})",
			{
				"category": chip_label,
				"count": _fmt_int(chip_count),
			}
		)
		chip.text = chip_text
		chip.set_pressed_no_signal(category_code == _category_filter)
		_style_filter_chip(chip, category_code == _category_filter)
		chip.accessibility_name = _bounded(chip_text)
		if category_code == FILTER_ALL:
			chip.accessibility_description = _bounded(_t(
				"base.ui.build_catalog.filter.a11y.all",
				"Show all blueprint categories"
			))
		else:
			chip.accessibility_description = _bounded(_t(
				"base.ui.build_catalog.filter.a11y.group",
				"Filter blueprints by category"
			))
	if _filter_status != null:
		var filter_active := has_catalog_items and is_filter_active()
		_filter_status.visible = filter_active
		if filter_active:
			_filter_status.text = _t(
				"base.ui.build_catalog.filter.showing",
				"Showing {shown} of {total} blueprints",
				{
					"shown": _fmt_int(_row_order.size()),
					"total": _fmt_int(total_count),
				}
			)
		else:
			_filter_status.text = ""
		_filter_status.accessibility_name = _bounded(_filter_status.text)
		_filter_status.accessibility_description = _bounded(_filter_status.text)

	for entry in _group_nodes:
		var heading: Label = (entry as Dictionary).get("heading", null)
		if heading == null:
			continue
		var category := str((entry as Dictionary).get("id", ""))
		heading.text = _t(
			"base.ui.build_catalog.group_count",
			"{category} ({count})",
			{
				"category": _category_text(category),
				"count": _fmt_int(int((entry as Dictionary).get("count", 0))),
			}
		)
		heading.accessibility_name = _bounded(heading.text)
		heading.accessibility_description = _bounded(_t(
			"base.ui.build_catalog.a11y.group",
			"Blueprint category"
		))

	for id in _row_order:
		var info: Dictionary = _rows_by_id[id]
		var button := _row_button(id)
		if button == null:
			continue
		var text := _row_text(info)
		var selected := id == _selected_id
		var available := bool(info.get("available", false))
		var age_text := _age_text(str(info.get("age", "")))
		button.text = text
		button.accessibility_name = _bounded(text)
		if not available:
			button.accessibility_description = _bounded(_t(
				"base.ui.build_catalog.row_desc_locked",
				"Locked until the {age} age.",
				{"age": age_text}
			))
		elif selected:
			button.accessibility_description = _bounded(_t(
				"base.ui.build_catalog.row_desc_selected",
				"Currently selected for placement."
			))
		else:
			button.accessibility_description = _bounded(_t(
				"base.ui.build_catalog.row_desc_available",
				"Available. Press Enter or A to select."
			))

	var has_rows := not _row_order.is_empty()
	_scroll.visible = has_rows
	_empty_label.visible = not has_rows
	if not has_rows:
		if not ok:
			var code := str(_state.get("error_code", _state.get("error", "unknown")))
			if code.is_empty():
				code = "unknown"
			_empty_label.text = _t(
				"base.ui.build_catalog.error",
				"Catalog unavailable: {code}",
				{"code": code}
			)
		elif total_count > 0 and is_filter_active():
			_empty_label.text = _t(
				"base.ui.build_catalog.filter.empty",
				"No blueprints match the current filter. Clear filters to show all."
			)
		else:
			_empty_label.text = _t(
				"base.ui.build_catalog.empty",
				"No starter blueprints available."
			)
	else:
		_empty_label.text = ""
	_empty_label.accessibility_name = _bounded(_empty_label.text)
	_empty_label.accessibility_description = _bounded(_empty_label.text)

	var hint := _t(
		"base.ui.build_catalog.hint",
		"Up/Down move · Tab filters/rows · Enter/A select · Esc/B close"
	)
	_hint.text = hint
	_hint.accessibility_name = _bounded(hint)
	_hint.accessibility_description = _bounded(hint)

	var close_text := _t("base.ui.build_catalog.close", "Close")
	_close_button.text = close_text
	_close_button.accessibility_name = _bounded(close_text)
	_close_button.accessibility_description = _bounded(_t(
		"base.ui.build_catalog.close_desc",
		"Close the build catalog and return to the world."
	))

	var actions_visible := _open and has_catalog_items
	if _copy_button != null:
		var copy_text := _t("base.ui.build_catalog.copy_button", "Copy")
		_copy_button.text = copy_text
		_copy_button.visible = actions_visible
		_copy_button.disabled = not actions_visible
		_copy_button.accessibility_name = _bounded(copy_text)
		_copy_button.accessibility_description = _bounded_desc(_t(
			"base.ui.build_catalog.copy_desc",
			"Copy the full catalog as TSV."
		))
	if _export_button != null:
		var export_text := _t("base.ui.build_catalog.export_button", "Export TSV")
		_export_button.text = export_text
		_export_button.visible = actions_visible
		_export_button.disabled = not actions_visible
		_export_button.accessibility_name = _bounded(export_text)
		_export_button.accessibility_description = _bounded_desc(_t(
			"base.ui.build_catalog.export_desc",
			"Export the full catalog as a TSV file."
		))
	if not actions_visible and has_action_focus():
		if _copy_button != null and _copy_button.has_focus():
			_copy_button.release_focus()
		if _export_button != null and _export_button.has_focus():
			_export_button.release_focus()

	_status.text = _status_text
	_status.visible = _status_text != ""
	_apply_status_tone()
	_status.accessibility_name = _bounded(_status_text)
	_status.accessibility_description = _bounded(_status_text)

	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.accessibility_description = _bounded(_t(
			"base.ui.build_catalog.a11y.live",
			"Build catalog announcements"
		))
		if _last_announcement.is_empty():
			_a11y.accessibility_name = _a11y.accessibility_description
	_queue_fit()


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


func copy_build_catalog() -> Dictionary:
	return copy_catalog()


func export_build_catalog(path: String = "") -> Dictionary:
	return export_catalog(path)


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


## Full modeled catalog: every valid item dictionary with a non-empty string
## id, unique by id, sorted ascending by id so the export is deterministic and
## independent of category filter, search, sort, selection, UI cap, and payload
## input order. Duplicate ids collapse deterministically (smallest stable field
## signature). Invalid entries without a usable id are skipped, never fabricated.
func _export_entries() -> Array:
	var raw_value = _state.get("items", [])
	if not (raw_value is Array):
		return []
	var by_id: Dictionary = {}
	for raw in (raw_value as Array):
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var id_value = item.get("id", null)
		if not (id_value is String or id_value is StringName):
			continue
		var id := str(id_value).strip_edges()
		if id.is_empty():
			continue
		var sig := _export_item_signature(item)
		if not by_id.has(id) or sig < str((by_id[id] as Dictionary).get("sig", "")):
			by_id[id] = {"id": id, "sig": sig, "item": item}
	var ids: Array = by_id.keys()
	ids.sort()
	var entries: Array = []
	for id in ids:
		entries.append(by_id[str(id)])
	return entries


func _export_item_signature(item: Dictionary) -> String:
	var keys: Array = []
	for key in item.keys():
		keys.append(str(key))
	keys.sort()
	var parts: PackedStringArray = PackedStringArray()
	for key in keys:
		parts.append("%s=%s" % [str(key), _export_signature_value(item.get(key, null))])
	return "|".join(parts)


func _export_signature_value(value) -> String:
	if value is Dictionary:
		var dict: Dictionary = value
		var keys: Array = []
		for key in dict.keys():
			keys.append(str(key))
		keys.sort()
		var parts: PackedStringArray = PackedStringArray()
		for key in keys:
			parts.append("%s=%s" % [str(key), _export_signature_value(dict.get(key, null))])
		return "{" + ",".join(parts) + "}"
	if value is Array or value is PackedFloat32Array or value is PackedFloat64Array \
			or value is PackedInt32Array or value is PackedInt64Array:
		var parts: PackedStringArray = PackedStringArray()
		for item in value:
			parts.append(_export_signature_value(item))
		return "[" + ",".join(parts) + "]"
	return str(value)


func _export_has_model() -> bool:
	return bool(_state.get("ok", false)) and not _export_entries().is_empty()


func export_columns() -> Array:
	return [
		_t("base.ui.build_catalog.export.column.id", "ID"),
		_t("base.ui.build_catalog.export.column.name", "Name"),
		_t("base.ui.build_catalog.export.column.category", "Category"),
		_t("base.ui.build_catalog.export.column.age", "Age"),
		_t("base.ui.build_catalog.export.column.status", "Status"),
		_t("base.ui.build_catalog.export.column.reason", "Lock / unlock reason"),
		_t("base.ui.build_catalog.export.column.cost", "Cost"),
		_t("base.ui.build_catalog.export.column.footprint", "Footprint"),
		_t("base.ui.build_catalog.export.column.stories", "Stories"),
		_t("base.ui.build_catalog.export.column.structure", "Structure"),
		_t("base.ui.build_catalog.export.column.resident_capacity", "Resident capacity"),
		_t("base.ui.build_catalog.export.column.job_slots", "Job slots"),
		_t("base.ui.build_catalog.export.column.description", "Description"),
		_t("base.ui.build_catalog.export.column.missing", "Missing"),
	]


## Every modeled catalog row sorted by ascending id, independent of live filter,
## search, sort, selection, UI cap, and payload order. Absent, wrong-type,
## non-finite, or negative fields render `—` with an explicit Missing reason.
func export_rows() -> Array:
	var rows: Array = []
	if not bool(_state.get("ok", false)):
		return rows
	for entry in _export_entries():
		rows.append(_export_row(entry))
	return rows


func _export_text_value(item: Dictionary, key: String) -> String:
	if not item.has(key):
		return ""
	var value = item.get(key, null)
	if value is String or value is StringName:
		var text := str(value)
		if not text.strip_edges().is_empty():
			return text
	return ""


func _export_nonneg_number(value):
	if value is bool:
		return null
	if value is int:
		return float(value) if int(value) >= 0 else null
	if value is float:
		var number := float(value)
		if not is_finite(number) or number < 0.0:
			return null
		return number
	return null


func _export_nonneg_int(value):
	if value is bool:
		return null
	if value is int:
		return int(value) if int(value) >= 0 else null
	if value is float:
		var number := float(value)
		if not is_finite(number) or number < 0.0 or number != floor(number):
			return null
		return int(number)
	return null


func _export_footprint(value):
	if value is bool or value == null:
		return null
	if value is Vector2:
		var vec := value as Vector2
		value = [vec.x, vec.y]
	var values: Array = []
	if value is Array or value is PackedFloat32Array or value is PackedFloat64Array \
			or value is PackedInt32Array or value is PackedInt64Array:
		for item in value:
			values.append(item)
	else:
		return null
	if values.size() < 2:
		return null
	var width = _export_nonneg_number(values[0])
	var depth = _export_nonneg_number(values[1])
	if width == null or depth == null:
		return null
	return [float(width), float(depth)]


func _export_add_reason(reasons: Array, key: String) -> void:
	var code := "base.ui.build_catalog.export.missing.%s" % key
	if not reasons.has(code):
		reasons.append(code)


func _export_missing_fallback(key: String) -> String:
	match key:
		"name":
			return "name unavailable"
		"category":
			return "category unavailable"
		"age":
			return "age unavailable"
		"availability":
			return "availability unavailable"
		"reason":
			return "lock reason unavailable"
		"cost":
			return "cost unavailable"
		"footprint":
			return "footprint unavailable"
		"stories":
			return "stories unavailable"
		"structure":
			return "structure unavailable"
		"resident_capacity":
			return "resident capacity unavailable"
		"job_slots":
			return "job slots unavailable"
		"description":
			return "description unavailable"
	return "value unavailable"


func _system_text(system: String) -> String:
	if system == "unchecked":
		return _t("base.ui.build_catalog.export.system.unchecked", "Unchecked")
	if SYSTEM_KEYS.has(system):
		return _t(
			str(SYSTEM_KEYS[system]),
			str(SYSTEM_FALLBACKS.get(system, system))
		)
	return system


func _format_export_decimal(value: float, decimals: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return str(snappedf(value, pow(10.0, -decimals)))


func _format_export_dim(value: float) -> String:
	var rounded := roundf(value)
	if absf(value - rounded) < 0.05:
		return _fmt_int(int(rounded))
	return _format_export_decimal(value, 1)


func _export_row(entry: Dictionary) -> Array:
	var id := str(entry.get("id", ""))
	var item: Dictionary = entry.get("item", {})
	var reasons: Array = []

	var name_raw := _export_text_value(item, "name")
	var name_text := EXPORT_DASH
	if name_raw.is_empty():
		_export_add_reason(reasons, "name")
	else:
		name_text = _starter_name(id, name_raw)

	var category_raw := _export_text_value(item, "category")
	var category_text := EXPORT_DASH
	if category_raw.is_empty():
		_export_add_reason(reasons, "category")
	else:
		category_text = _category_text(category_raw)

	var age_raw := _export_text_value(item, "age")
	var age_ok := not age_raw.is_empty()
	var age_text := EXPORT_DASH
	if age_ok:
		age_text = _age_text(age_raw)
	else:
		_export_add_reason(reasons, "age")

	var avail_raw = item.get("available", null)
	var avail_ok := avail_raw is bool
	var status_text := EXPORT_DASH
	var reason_text := EXPORT_DASH
	if not avail_ok:
		_export_add_reason(reasons, "availability")
	else:
		var available := bool(avail_raw)
		status_text = _t(
			"base.ui.build_catalog.export.state.available" if available
			else "base.ui.build_catalog.export.state.locked",
			"Available" if available else "Locked"
		)
		if age_ok:
			var reason_key := "base.ui.build_catalog.export.reason.unlocked" if available \
				else "base.ui.build_catalog.export.reason.locked"
			var reason_fallback := "Available in the {age} age" if available \
				else "Requires the {age} age"
			reason_text = _t(reason_key, reason_fallback, {"age": age_text})
		else:
			_export_add_reason(reasons, "reason")

	var cost_value = _export_nonneg_number(item.get("material_cost", null))
	var cost_text := EXPORT_DASH
	if cost_value == null:
		_export_add_reason(reasons, "cost")
	else:
		cost_text = _format_cost(float(cost_value))

	var footprint = _export_footprint(item.get("footprint", null))
	var footprint_text := EXPORT_DASH
	if footprint == null:
		_export_add_reason(reasons, "footprint")
	else:
		var dims: Array = footprint
		footprint_text = _t(
			"base.ui.build_catalog.export.footprint",
			"{width} × {depth} m",
			{
				"width": _format_export_dim(float(dims[0])),
				"depth": _format_export_dim(float(dims[1])),
			}
		)

	var stories_value = _export_nonneg_int(item.get("stories", null))
	var stories_text := EXPORT_DASH
	if stories_value == null:
		_export_add_reason(reasons, "stories")
	else:
		stories_text = _fmt_int(int(stories_value))

	var structure_raw := _export_text_value(item, "system")
	var structure_text := EXPORT_DASH
	if structure_raw.is_empty():
		_export_add_reason(reasons, "structure")
	else:
		structure_text = _system_text(structure_raw)

	var residents_value = _export_nonneg_int(item.get("resident_capacity", null))
	var residents_text := EXPORT_DASH
	if residents_value == null:
		_export_add_reason(reasons, "resident_capacity")
	else:
		residents_text = _fmt_int(int(residents_value))

	var jobs_value = _export_nonneg_int(item.get("job_slots", null))
	var jobs_text := EXPORT_DASH
	if jobs_value == null:
		_export_add_reason(reasons, "job_slots")
	else:
		jobs_text = _fmt_int(int(jobs_value))

	var description_raw := _export_text_value(item, "description")
	if description_raw.is_empty():
		description_raw = _export_text_value(item, "details")
	var description_text := EXPORT_DASH
	if description_raw.is_empty():
		_export_add_reason(reasons, "description")
	else:
		description_text = description_raw

	var missing_text := ""
	if not reasons.is_empty():
		var parts: PackedStringArray = PackedStringArray()
		for code in reasons:
			var key := str(code)
			parts.append(_t(
				key,
				_export_missing_fallback(key.trim_prefix("base.ui.build_catalog.export.missing."))
			))
		missing_text = " · ".join(parts)
	return [
		id,
		name_text,
		category_text,
		age_text,
		status_text,
		reason_text,
		cost_text,
		footprint_text,
		stories_text,
		structure_text,
		residents_text,
		jobs_text,
		description_text,
		missing_text,
	]


func _export_summary_line() -> String:
	var entries := _export_entries()
	var available_count := 0
	var locked_count := 0
	for entry in entries:
		var item: Dictionary = (entry as Dictionary).get("item", {})
		var avail = item.get("available", null)
		if avail is bool:
			if bool(avail):
				available_count += 1
			else:
				locked_count += 1
	return _t(
		"base.ui.build_catalog.export.summary",
		"Build catalog — {total} blueprints · {available} available · {locked} locked",
		{
			"total": _fmt_int(entries.size()),
			"available": _fmt_int(available_count),
			"locked": _fmt_int(locked_count),
		}
	)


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
	var summary := _export_summary_line().replace("\r", " ").replace("\n", " ")
	var table := format_tsv(export_columns(), export_rows())
	return "# " + summary + "\n" + table


func export_within_bounds() -> bool:
	if not _export_has_model():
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


func _missing_status() -> String:
	if not _open:
		return "closed"
	if not visible or not is_visible_in_tree():
		return "hidden"
	if not bool(_state.get("ok", false)):
		return "unavailable"
	if _export_entries().is_empty():
		return "empty"
	return ""


func _missing_reason(status: String) -> String:
	if status == "unavailable":
		var code := str(_state.get("error_code", _state.get("error", "")))
		return code if not code.is_empty() else "unavailable"
	return status


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	match status:
		"empty":
			return _t(
				"base.ui.build_catalog.copy_empty" if is_copy
				else "base.ui.build_catalog.export_empty",
				"No blueprints to copy." if is_copy else "No blueprints to export."
			)
		"closed":
			return _t(
				"base.ui.build_catalog.copy_closed" if is_copy
				else "base.ui.build_catalog.export_closed",
				"Catalog closed; nothing to copy." if is_copy
				else "Catalog closed; nothing to export."
			)
		"hidden":
			return _t(
				"base.ui.build_catalog.copy_hidden" if is_copy
				else "base.ui.build_catalog.export_hidden",
				"Catalog hidden; nothing to copy." if is_copy
				else "Catalog hidden; nothing to export."
			)
	return _t(
		"base.ui.build_catalog.copy_unavailable" if is_copy
		else "base.ui.build_catalog.export_unavailable",
		"Catalog unavailable; nothing to copy." if is_copy
		else "Catalog unavailable; nothing to export."
	)


## Record the full modeled catalog as TSV in the clipboard (headless reports
## the unavailable clipboard instead of pretending it wrote). Closed, hidden,
## empty, or unavailable catalogs refuse with explicit status and no text.
func copy_catalog() -> Dictionary:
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
		result["reason"] = _missing_reason(missing_status)
		_last_copy_result = result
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
	_last_copy_result = result
	var msg := ""
	if result["status"] == "copied":
		msg = _t(
			"base.ui.build_catalog.copied",
			"Copied {rows} blueprints.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.build_catalog.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} blueprints recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled catalog as deterministic TSV. Writes through a
## `.tmp` sibling plus rename so a partial file never appears under the final
## name. Closed/hidden/empty/unavailable/oversized catalogs refuse before any
## filesystem write; write failures clean the `.tmp` sibling and leave any
## existing final file untouched. `path` overrides the default
## `user://exports/build_catalog.tsv`; a trailing slash or existing directory
## target receives the catalog filename.
func export_catalog(path: String = "") -> Dictionary:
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
		result["error"] = _missing_reason(missing_status)
		_last_export_result = result
		var missing_msg := _missing_message(missing_status, "export")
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
			"base.ui.build_catalog.export_too_large",
			"Catalog too large to export."
		)
		_set_status(large_msg)
		_announce(large_msg, "export")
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
		var failed_msg := _t(
			"base.ui.build_catalog.export_failed",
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
		"base.ui.build_catalog.exported",
		"Exported {rows} blueprints to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _row_text(info: Dictionary) -> String:
	var id := str(info.get("id", ""))
	var name := _starter_name(id, str(info.get("name", id)))
	if id == _selected_id:
		name = _t("base.ui.build_catalog.selected_prefix", "Selected · ") + name
	var category := _category_text(str(info.get("category", "")))
	var age := _age_text(str(info.get("age", "")))
	var available := bool(info.get("available", false))
	var status := _t("base.ui.build_catalog.status.available", "Available") \
		if available else _t(
			"base.ui.build_catalog.status.locked",
			"Locked (needs {age})",
			{"age": age}
		)
	return _t(
		"base.ui.build_catalog.row",
		"{name} · {category} · {age} · {status} · Cost {cost}",
		{
			"name": name,
			"category": category,
			"age": age,
			"status": status,
			"cost": _format_cost(float(info.get("cost", 0.0))),
		}
	)


func _starter_name(id: String, fallback: String) -> String:
	if not id.begins_with("base:"):
		return fallback
	var key := "base.content.starter.%s" % id.get_slice(":", 1)
	var localized := ContentI18n.display(key, _locale())
	return fallback if localized == key else localized


func _category_text(category: String) -> String:
	if CATEGORY_KEYS.has(category):
		return _t(
			str(CATEGORY_KEYS[category]),
			str(CATEGORY_FALLBACKS.get(category, category.capitalize()))
		)
	return category.capitalize() if not category.is_empty() else "—"


func _age_text(age: String) -> String:
	if age.is_empty():
		return "—"
	return _t(
		"base.ui.build_catalog.age.%s" % age,
		str(AGE_FALLBACKS.get(age, age.capitalize()))
	)


func _format_cost(value: float) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, 0))
	return str(roundi(value))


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


func _bounded_status(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_STATUS_MAX:
		return trimmed.substr(0, A11Y_STATUS_MAX).strip_edges()
	return trimmed


func _bounded_desc(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESC_MAX:
		return trimmed.substr(0, A11Y_DESC_MAX).strip_edges()
	return trimmed


func _locale() -> String:
	if _i18n != null and _i18n.has_method("locale"):
		return str(_i18n.locale())
	return WorldI18n.DEFAULT_LOCALE


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _set_status(text: String, is_error: bool = false) -> void:
	_status_text = _bounded_status(text)
	_status_is_error = is_error
	if _status != null:
		_status.text = _status_text
		_status.visible = _status_text != ""
		_apply_status_tone()
		_status.accessibility_name = _bounded(_status_text)
		_status.accessibility_description = _bounded_desc(_status_text)


func _announce(text: String, kind: String) -> void:
	var message := _bounded(text)
	if message.is_empty():
		return
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.text = message
		_a11y.accessibility_name = message
		_a11y.accessibility_description = message
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _announce_open() -> void:
	if _row_order.is_empty():
		_announce(_t(
			"base.ui.build_catalog.opened_empty",
			"Build catalog opened. {reason}",
			{"reason": _empty_label.text}
		), "open")
		return
	_announce(_t(
		"base.ui.build_catalog.opened",
		"Build catalog opened. {count} blueprints.",
		{"count": _fmt_int(_row_order.size())}
	), "open")
