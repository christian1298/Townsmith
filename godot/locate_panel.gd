extends Control

## Read-only Locate building search modal (Ctrl+F / Locate HUD button,
## docs/100 B-137, docs/101, docs/102).
##
## Presentation only. The world supplies raw placement rows built from the
## existing `world_placements()` read plus district/settlement names; the panel
## never calls the bridge, mutates a store, selects a building, or writes a
## save. Rows are deterministic: normalized to unique placement ids sorted
## ascending and capped at `MAX_RESULTS` visible rows, with the overflow count
## reported in the status line.
##
## Search:
##   - the LineEdit filters case-insensitively over the placement id (with and
##     without `#`), raw name, localized starter name (EN/DE), blueprint id and
##     slug, kind code and localized kinds, district name, and settlement name.
##     An empty query shows the first `MAX_RESULTS` placements sorted by id.
##
## Interaction:
##   - On open focus moves to the search field when there are rows (or Close
##     when the city/store is empty/unavailable); opening resets the query.
##   - While the search field owns focus, typed text stays with the field;
##     Enter jumps to the first result, Esc closes, Tab cycles focus, and
##     Up/Down/PageUp/PageDown enter the result rows.
##   - Rows are focusable buttons: Up/Down or the D-pad wrap, PageUp/PageDown
##     step eight rows, Home/End jump to the ends, Enter/KP Enter/Space/A emits
##     `jump_requested(id)` for the focused row, and Esc/B closes.
##   - Mouse click focuses and activates a row; Clear resets the query.
##   - Every focused control announces a bounded (<=120 char) polite live
##     message; open, filter result count, jump, failure, and close announce
##     through the zero-alpha 1x1 live region.
##   - Reduced motion skips the short fade and reveals the panel immediately.

signal jump_requested(id: int)
signal closed

const WorldI18n = preload("res://world_i18n.gd")
const ContentI18n = preload("res://content_i18n.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIVE_POLITE := 1
const A11Y_MAX := 120
const OPEN_SECONDS := 0.10
const PANEL_MIN_W := 880.0
const SCROLL_MIN_H := 360.0
const MAX_RESULTS := 32
const PAGE_STEP := 8
const SEARCH_MAX_LENGTH := 64
const FILTER_ALL := "all"

const KIND_KEYS := {
	"residential": "base.ui.building_detail.kind.residential",
	"industry": "base.ui.building_detail.kind.industry",
	"civic": "base.ui.building_detail.kind.civic",
}
const KIND_FALLBACKS := {
	"residential": "Residential",
	"industry": "Industry",
	"civic": "Civic",
	"other": "Other",
}
const KIND_DE_FALLBACKS := {
	"residential": "Wohngebäude",
	"industry": "Gewerbe",
	"civic": "Gemeinwesen",
	"other": "Sonstige",
}
const KIND_FILTER_ORDER: Array[String] = [
	"residential", "industry", "civic", "other",
]
const AGE_FILTER_ORDER: Array[String] = [
	"wood", "masonry", "industrial", "modern", "information", "other",
]
const AGE_KEYS := {
	"wood": "base.ui.locate.age.wood",
	"masonry": "base.ui.locate.age.masonry",
	"industrial": "base.ui.locate.age.industrial",
	"modern": "base.ui.locate.age.modern",
	"information": "base.ui.locate.age.information",
	"other": "base.ui.locate.age.other",
}
const AGE_FALLBACKS := {
	"wood": "Wood",
	"masonry": "Masonry",
	"industrial": "Industrial",
	"modern": "Modern",
	"information": "Information",
	"other": "Unknown",
}
const AGE_DE_FALLBACKS := {
	"wood": "Holz",
	"masonry": "Mauerwerk",
	"industrial": "Industrie",
	"modern": "Moderne",
	"information": "Information",
	"other": "Unbekannt",
}

var _i18n
var _open := false
var _last_reveal_instant := true
var _state: Dictionary = {}
var _search_text := ""
var _kind_filter := FILTER_ALL
var _age_filter := FILTER_ALL
var _filter_updating := false
var _store_ok := false
var _store_open := false
var _error_code := ""
var _items: Array = []
var _items_by_id: Dictionary = {}
var _total := 0
var _matched := 0
var _hidden := 0
var _row_order: Array = []
var _row_widgets: Dictionary = {}
var _focused_kind := ""
var _focused_id := -1
var _focused_code := ""
var _suppress_focus_announce := false
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _status_text := ""
var _status_is_error := false

var _content: Control
var _panel: PanelContainer
var _title: Label
var _subtitle: Label
var _filter_bar: VBoxContainer
var _search_label: Label
var _search_edit: LineEdit
var _kind_label: Label
var _kind_chips_row: HBoxContainer
var _kind_chip_buttons: Dictionary = {}
var _age_label: Label
var _age_chips_row: HBoxContainer
var _age_chip_buttons: Dictionary = {}
var _clear_button: Button
var _filter_status: Label
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _empty_label: Label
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
		_rebuild_rows()
		_apply_labels()
		_restore_focus()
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


func result_ids() -> Array:
	return _row_order.duplicate()


func total_count() -> int:
	return _total


func matched_count() -> int:
	return _matched


func hidden_count() -> int:
	return _hidden


func search_text() -> String:
	return _search_text


func kind_filter() -> String:
	return _kind_filter


func category_filter() -> String:
	return _kind_filter


func age_filter() -> String:
	return _age_filter


func kind_label_text() -> String:
	return _kind_label.text if _kind_label != null else ""


func age_label_text() -> String:
	return _age_label.text if _age_label != null else ""


func search_node() -> LineEdit:
	return _search_edit


func kind_chip_node(code: String) -> Button:
	if not _kind_chip_buttons.has(code):
		return null
	var button = _kind_chip_buttons[code]
	if button != null and is_instance_valid(button):
		return button
	return null


func age_chip_node(code: String) -> Button:
	if not _age_chip_buttons.has(code):
		return null
	var button = _age_chip_buttons[code]
	if button != null and is_instance_valid(button):
		return button
	return null


func kind_chip_text(code: String) -> String:
	var button := kind_chip_node(code)
	return button.text if button != null else ""


func age_chip_text(code: String) -> String:
	var button := age_chip_node(code)
	return button.text if button != null else ""


func clear_button() -> Button:
	return _clear_button


func filter_bar_visible() -> bool:
	return _filter_bar != null and _filter_bar.visible


func filter_status_text() -> String:
	return _filter_status.text if _filter_status != null else ""


func focused_kind() -> String:
	return _focused_kind if _open else ""


func focused_id() -> int:
	return _focused_id if _open else -1


func focused_filter_code() -> String:
	return _focused_code if _open and (_focused_kind == "kind_chip" or _focused_kind == "age_chip") else ""


func focus_owner_path() -> String:
	if not is_inside_tree() or get_viewport() == null:
		return ""
	var owner := get_viewport().gui_get_focus_owner()
	return str(owner.get_path()) if owner != null else ""


func row_info(id: int) -> Dictionary:
	if not _items_by_id.has(id):
		return {}
	return (_items_by_id[id] as Dictionary).duplicate(true)


func row_text(id: int) -> String:
	if not _items_by_id.has(id):
		return ""
	return _row_text(_items_by_id[id])


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func focus_ring_style_ok() -> bool:
	if _close_button == null or not _close_button.has_theme_stylebox_override("focus"):
		return false
	if _search_edit == null or not _search_edit.has_theme_stylebox_override("focus"):
		return false
	if _clear_button == null or not _clear_button.has_theme_stylebox_override("focus"):
		return false
	for code in [FILTER_ALL] + KIND_FILTER_ORDER:
		var kind_chip := kind_chip_node(code)
		if kind_chip == null or not kind_chip.has_theme_stylebox_override("focus"):
			return false
	for code in [FILTER_ALL] + AGE_FILTER_ORDER:
		var age_chip := age_chip_node(code)
		if age_chip == null or not age_chip.has_theme_stylebox_override("focus"):
			return false
	for id in _row_order:
		var button := _row_button(int(id))
		if button == null or not button.has_theme_stylebox_override("focus"):
			return false
	return true


func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	for raw_id in _row_order:
		var id := int(raw_id)
		var button := _row_button(id)
		rows.append({
			"id": id,
			"name": _bounded(str(button.accessibility_name)) if button != null else "",
			"description": _bounded(str(button.accessibility_description)) if button != null else "",
			"text": _bounded(row_text(id)),
		})
	var kind_chips: Array = []
	for code in [FILTER_ALL] + KIND_FILTER_ORDER:
		var chip := kind_chip_node(code)
		kind_chips.append({
			"code": code,
			"text": _bounded(chip.text) if chip != null else "",
			"name": _bounded(str(chip.accessibility_name)) if chip != null else "",
			"description": _bounded(str(chip.accessibility_description)) if chip != null else "",
			"selected": chip.button_pressed if chip != null else false,
		})
	var age_chips: Array = []
	for code in [FILTER_ALL] + AGE_FILTER_ORDER:
		var chip := age_chip_node(code)
		age_chips.append({
			"code": code,
			"text": _bounded(chip.text) if chip != null else "",
			"name": _bounded(str(chip.accessibility_name)) if chip != null else "",
			"description": _bounded(str(chip.accessibility_description)) if chip != null else "",
			"selected": chip.button_pressed if chip != null else false,
		})
	return {
		"title": _bounded(_title.accessibility_name) if _title != null else "",
		"panel": _bounded(accessibility_name),
		"description": _bounded(accessibility_description),
		"subtitle": _bounded(_subtitle.text) if _subtitle != null else "",
		"hint": _bounded(_hint.text) if _hint != null else "",
		"empty": _bounded(_empty_label.text) if _empty_label != null else "",
		"status": _bounded(_status_text),
		"live": _bounded(_a11y.accessibility_name) if _a11y != null else "",
		"close": _bounded(_close_button.accessibility_name) if _close_button != null else "",
		"search": _bounded(_search_edit.accessibility_name) if _search_edit != null else "",
		"search_placeholder": _bounded(_search_edit.placeholder_text) if _search_edit != null else "",
		"search_desc": _bounded(_search_edit.accessibility_description) if _search_edit != null else "",
		"clear": _bounded(_clear_button.accessibility_name) if _clear_button != null else "",
		"clear_desc": _bounded(_clear_button.accessibility_description) if _clear_button != null else "",
		"filter_status": _bounded(_filter_status.text) if _filter_status != null else "",
		"kind_label": _bounded(_kind_label.text) if _kind_label != null else "",
		"age_label": _bounded(_age_label.text) if _age_label != null else "",
		"kind_chips": kind_chips,
		"age_chips": age_chips,
		"rows": rows,
	}


## Open the modal with a fresh placement snapshot. Empty or unavailable stores
## are normal open states: the localized reason is shown and focus goes to
## Close. Opening always resets the query to empty.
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
	_focused_id = -1
	_focused_code = ""
	_last_announcement = ""
	_last_announcement_kind = ""
	_search_text = ""
	_kind_filter = FILTER_ALL
	_age_filter = FILTER_ALL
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
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if is_inside_tree() and get_viewport() != null:
		var owner := get_viewport().gui_get_focus_owner()
		if owner != null and is_ancestor_of(owner):
			owner.release_focus()
	_status_text = ""
	_status_is_error = false
	if _status != null:
		_status.text = ""
	_announce(_t("base.ui.locate.closed", "Locate closed."), "close")
	closed.emit()
	return true


## Rebuild rows from a fresh state while preserving the query and the focus
## owner. Never announces over the open line.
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


## Programmatic search setter (same rebuild/announce path as typing).
func set_search_text(text: String, announce: bool = true) -> void:
	if not _open:
		return
	_search_text = text
	_sync_search_field()
	_apply_filter_change(announce)


## Reset the query to empty without changing the kind/age filters.
func clear_search(announce: bool = true) -> void:
	if not _open:
		return
	_search_text = ""
	_sync_search_field()
	_apply_filter_change(announce)


## Select the kind/category filter (all or a known kind). Unknown codes are
## ignored and never fake a match.
func set_kind_filter(code: String, announce: bool = true) -> bool:
	if not _open:
		return false
	var normalized := str(code).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = FILTER_ALL
	if normalized != FILTER_ALL and not KIND_FILTER_ORDER.has(normalized):
		return false
	_kind_filter = normalized
	_apply_filter_change(announce)
	return true


## Alias for callers that name the kind dimension "category".
func set_category_filter(code: String, announce: bool = true) -> bool:
	return set_kind_filter(code, announce)


## Select the age filter (all or a known age). Unknown codes are ignored.
func set_age_filter(code: String, announce: bool = true) -> bool:
	if not _open:
		return false
	var normalized := str(code).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = FILTER_ALL
	if normalized != FILTER_ALL and not AGE_FILTER_ORDER.has(normalized):
		return false
	_age_filter = normalized
	_apply_filter_change(announce)
	return true


## Reset the query plus kind and age filters to All.
func clear_filters(announce: bool = true) -> void:
	if not _open:
		return
	_search_text = ""
	_kind_filter = FILTER_ALL
	_age_filter = FILTER_ALL
	_sync_search_field()
	_apply_filter_change(announce)


func chip_filters_active() -> bool:
	return _kind_filter != FILTER_ALL or _age_filter != FILTER_ALL


func filters_active() -> bool:
	return not _search_text.strip_edges().is_empty() or chip_filters_active()


func report_failure(code: String) -> void:
	var code_text := code.strip_edges()
	if code_text.is_empty():
		code_text = "unknown"
	var msg := _t(
		"base.ui.locate.jump_failed",
		"Jump failed: {code}",
		{"code": code_text}
	)
	_set_status(msg, true)
	_announce(msg, "error")


## Polite confirmation after the world closed the modal and moved the camera.
func report_jump(name: String) -> void:
	var msg := _t("base.ui.locate.jumped", "Focused: {name}", {"name": name})
	_set_status(msg, false)
	_announce(msg, "jump")


# --- input -----------------------------------------------------------------

func handle_key(code: int, shift: bool = false, _ctrl: bool = false) -> bool:
	if not _open:
		return false
	# While the search field owns focus, text-entry keys belong to the field;
	# only modal navigation keys are claimed here.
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
				_move_page(-1)
				return true
			KEY_PAGEDOWN:
				_move_page(1)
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
			_cycle_focus(-1)
			return true
		KEY_RIGHT:
			_cycle_focus(1)
			return true
		KEY_UP:
			_move_rows(-1)
			return true
		KEY_DOWN:
			_move_rows(1)
			return true
		KEY_PAGEUP:
			_move_page(-1)
			return true
		KEY_PAGEDOWN:
			_move_page(1)
			return true
		KEY_HOME:
			_focus_edge(true)
			return true
		KEY_END:
			_focus_edge(false)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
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
			_cycle_focus(-1)
			return true
		"ui_right":
			_cycle_focus(1)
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


func _submit_search() -> void:
	if not _open or _focused_kind != "search":
		return
	if _row_order.is_empty():
		return
	_activate_row(int(_row_order[0]))


func _move_rows(step: int) -> void:
	if _row_order.is_empty():
		_focus_close(true)
		return
	if _focused_kind != "row":
		var edge := int(_row_order[0]) if step >= 0 else int(_row_order[_row_order.size() - 1])
		_focus_row(edge, true)
		return
	var index := _row_order.find(_focused_id)
	if index < 0:
		index = 0 if step >= 0 else _row_order.size() - 1
	var next := posmod(index + step, _row_order.size())
	_focus_row(int(_row_order[next]), true)


func _move_page(direction: int) -> void:
	if _row_order.is_empty():
		_focus_close(true)
		return
	if _focused_kind != "row":
		var edge := 0 if direction >= 0 else _row_order.size() - 1
		_focus_row(int(_row_order[edge]), true)
		return
	var index := _row_order.find(_focused_id)
	if index < 0:
		index = 0
	var next := clampi(index + direction * PAGE_STEP, 0, _row_order.size() - 1)
	_focus_row(int(_row_order[next]), true)


func _focus_edge(first: bool) -> void:
	if _row_order.is_empty():
		_focus_close(true)
		return
	if first:
		_focus_row(int(_row_order[0]), true)
	else:
		_focus_row(int(_row_order[_row_order.size() - 1]), true)


func _cycle_focus(step: int) -> void:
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


func _focus_tokens() -> Array[String]:
	var ring: Array[String] = []
	if filter_bar_visible():
		ring.append("search")
		for code in [FILTER_ALL] + KIND_FILTER_ORDER:
			var kind_chip := kind_chip_node(code)
			if kind_chip != null and not kind_chip.disabled:
				ring.append("kind:%s" % code)
		for code in [FILTER_ALL] + AGE_FILTER_ORDER:
			var age_chip := age_chip_node(code)
			if age_chip != null and not age_chip.disabled:
				ring.append("age:%s" % code)
		if _clear_button != null and not _clear_button.disabled:
			ring.append("clear")
	for raw_id in _row_order:
		ring.append("row:%d" % int(raw_id))
	ring.append("close")
	return ring


func _current_focus_token() -> String:
	match _focused_kind:
		"search":
			return "search"
		"kind_chip":
			return "kind:%s" % _focused_code
		"age_chip":
			return "age:%s" % _focused_code
		"clear":
			return "clear"
		"row":
			return "row:%d" % _focused_id
		"close":
			return "close"
	return ""


func _focus_token(token: String, announce: bool) -> bool:
	if token == "close":
		_focus_close(announce)
		return true
	if token == "search":
		return _focus_search(announce)
	if token == "clear":
		return _focus_clear(announce)
	if token.begins_with("row:"):
		return _focus_row(int(token.substr(4)), announce)
	if token.begins_with("kind:"):
		return _focus_filter_chip("kind", token.substr(5), announce)
	if token.begins_with("age:"):
		return _focus_filter_chip("age", token.substr(4), announce)
	return false


func _activate_focused() -> void:
	match _focused_kind:
		"close":
			close()
			return
		"search":
			_submit_search()
			return
		"kind_chip":
			set_kind_filter(_focused_code, true)
			return
		"age_chip":
			set_age_filter(_focused_code, true)
			return
		"clear":
			clear_filters(true)
			return
	var id := _focused_id
	if id < 0 and not _row_order.is_empty():
		id = int(_row_order[0])
	if id < 0:
		close()
		return
	_activate_row(id)


func _activate_row(id: int) -> void:
	if not _open or not _items_by_id.has(id):
		return
	jump_requested.emit(id)


func _on_row_pressed(id: int) -> void:
	if not _open:
		return
	_focus_row(id, false)
	_activate_row(id)


func _on_row_focus_entered(id: int) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "row"
	_focused_id = id
	_focused_code = ""
	var button := _row_button(id)
	if button != null:
		_announce(_bounded(str(button.accessibility_name)), "focus")


func _on_close_focus_entered() -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "close"
	_focused_id = -1
	_focused_code = ""
	if _close_button != null:
		_announce(_bounded(str(_close_button.accessibility_name)), "focus")


func _on_search_focus_entered() -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "search"
	_focused_id = -1
	_focused_code = ""
	if _search_edit != null:
		_announce(_bounded(str(_search_edit.accessibility_name)), "focus")


func _on_clear_focus_entered() -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "clear"
	_focused_id = -1
	_focused_code = ""
	if _clear_button != null:
		_announce(_bounded(str(_clear_button.accessibility_name)), "focus")


func _on_kind_chip_focus_entered(code: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "kind_chip"
	_focused_id = -1
	_focused_code = code
	var chip := kind_chip_node(code)
	if chip != null:
		_announce(_bounded(str(chip.accessibility_name)), "focus")


func _on_age_chip_focus_entered(code: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "age_chip"
	_focused_id = -1
	_focused_code = code
	var chip := age_chip_node(code)
	if chip != null:
		_announce(_bounded(str(chip.accessibility_name)), "focus")


func _on_kind_chip_pressed(code: String) -> void:
	if not _open:
		return
	_focus_filter_chip("kind", code, false)
	set_kind_filter(code, true)


func _on_age_chip_pressed(code: String) -> void:
	if not _open:
		return
	_focus_filter_chip("age", code, false)
	set_age_filter(code, true)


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
	clear_filters(true)


# --- focus ----------------------------------------------------------------

func _row_button(id: int) -> Button:
	if not _row_widgets.has(id):
		return null
	var widget: Dictionary = _row_widgets[id]
	var button = widget.get("button", null)
	if button != null and is_instance_valid(button):
		return button
	return null


func _focus_search(announce: bool = true) -> bool:
	if not _open or not filter_bar_visible() or _search_edit == null \
			or not is_instance_valid(_search_edit):
		return false
	_focused_kind = "search"
	_focused_id = -1
	_focused_code = ""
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
	_focused_id = -1
	_focused_code = ""
	_suppress_focus_announce = true
	_clear_button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(_clear_button.accessibility_name)), "focus")
	return true


func _focus_filter_chip(group: String, code: String, announce: bool = true) -> bool:
	if not _open or not filter_bar_visible():
		return false
	var chip: Button = kind_chip_node(code) if group == "kind" else age_chip_node(code)
	if chip == null or not is_instance_valid(chip) or chip.disabled:
		return false
	_focused_kind = "kind_chip" if group == "kind" else "age_chip"
	_focused_id = -1
	_focused_code = code
	_suppress_focus_announce = true
	chip.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(chip.accessibility_name)), "focus")
	return true


func _focus_row(id: int, announce: bool = true) -> bool:
	if not _open:
		return false
	var button := _row_button(id)
	if button == null or not is_instance_valid(button) or button.disabled:
		return false
	if button.focus_mode == Control.FOCUS_NONE:
		return false
	_focused_kind = "row"
	_focused_id = id
	_focused_code = ""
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
	_focused_id = -1
	_focused_code = ""
	_suppress_focus_announce = true
	_close_button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(_close_button.accessibility_name)), "focus")


func _initial_focus(announce: bool) -> void:
	if _row_order.is_empty():
		_focus_close(announce)
		return
	if _focus_search(announce):
		return
	_focus_row(int(_row_order[0]), announce)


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
		"kind_chip":
			if _focus_filter_chip("kind", _focused_code, false):
				return
		"age_chip":
			if _focus_filter_chip("age", _focused_code, false):
				return
		"clear":
			if _focus_clear(false):
				return
			if _focus_search(false):
				return
		"row":
			if _row_order.has(_focused_id) and _focus_row(_focused_id, false):
				return
			if not _row_order.is_empty() and _focus_row(int(_row_order[0]), false):
				return
			if _focus_search(false):
				return
	_initial_focus(false)


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	name = "LocatePanel"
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
	_filter_bar.add_theme_constant_override("separation", 6)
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
	_clear_button.name = "ClearFilters"
	_clear_button.custom_minimum_size = Vector2(112.0, 30.0)
	_clear_button.focus_mode = Control.FOCUS_ALL
	_style_action_button(_clear_button)
	_clear_button.pressed.connect(_on_clear_pressed)
	_clear_button.focus_entered.connect(_on_clear_focus_entered)
	search_row.add_child(_clear_button)

	_kind_label = _filter_group_label("KindLabel")
	_filter_bar.add_child(_kind_label)
	var kind_row := HBoxContainer.new()
	kind_row.name = "KindChipsRow"
	kind_row.add_theme_constant_override("separation", 6)
	_filter_bar.add_child(kind_row)
	_kind_chips_row = kind_row
	for code in [FILTER_ALL] + KIND_FILTER_ORDER:
		var chip := _build_filter_chip("KindChip_%s" % code)
		chip.pressed.connect(_on_kind_chip_pressed.bind(code))
		chip.focus_entered.connect(_on_kind_chip_focus_entered.bind(code))
		_kind_chips_row.add_child(chip)
		_kind_chip_buttons[code] = chip

	_age_label = _filter_group_label("AgeLabel")
	_filter_bar.add_child(_age_label)
	var age_row := HBoxContainer.new()
	age_row.name = "AgeChipsRow"
	age_row.add_theme_constant_override("separation", 6)
	_filter_bar.add_child(age_row)
	_age_chips_row = age_row
	for code in [FILTER_ALL] + AGE_FILTER_ORDER:
		var chip := _build_filter_chip("AgeChip_%s" % code)
		chip.pressed.connect(_on_age_chip_pressed.bind(code))
		chip.focus_entered.connect(_on_age_chip_focus_entered.bind(code))
		_age_chips_row.add_child(chip)
		_age_chip_buttons[code] = chip

	_filter_status = Label.new()
	_filter_status.name = "FilterStatus"
	_filter_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_filter_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_status.add_theme_font_size_override("font_size", 12)
	_filter_status.add_theme_color_override("font_color", Color(0.66, 0.78, 0.88))
	_filter_status.visible = false
	_filter_bar.add_child(_filter_status)

	_scroll = ScrollContainer.new()
	_scroll.name = "RowsScroll"
	_scroll.custom_minimum_size = Vector2(0.0, SCROLL_MIN_H)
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
	_empty_label.add_theme_font_size_override("font_size", 16)
	_empty_label.add_theme_color_override("font_color", Color(0.72, 0.78, 0.86))
	_empty_label.visible = false
	column.add_child(_empty_label)

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.98, 0.86, 0.50))
	_status.custom_minimum_size = Vector2(0.0, 18.0)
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

	_close_button = Button.new()
	_close_button.name = "Close"
	_close_button.custom_minimum_size = Vector2(140.0, 36.0)
	_close_button.focus_mode = Control.FOCUS_ALL
	_style_action_button(_close_button)
	_close_button.pressed.connect(close)
	_close_button.focus_entered.connect(_on_close_focus_entered)
	actions.add_child(_close_button)

	# Zero-alpha polite live region on the always-visible root, so the close and
	# jump announcements still reach a screen reader after the content hides.
	_a11y = Label.new()
	_a11y.name = "LocateA11y"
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


func _filter_group_label(node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", Color(0.72, 0.78, 0.86))
	return label


func _build_filter_chip(node_name: String) -> Button:
	var chip := Button.new()
	chip.name = node_name
	chip.toggle_mode = true
	chip.focus_mode = Control.FOCUS_ALL
	chip.custom_minimum_size = Vector2(0.0, 28.0)
	chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_action_button(chip)
	_style_filter_chip(chip, false)
	chip.add_theme_font_size_override("font_size", 11)
	return chip


func _style_filter_chip(button: Button, selected: bool) -> void:
	if button == null:
		return
	var normal := StyleBoxFlat.new()
	if selected:
		normal.bg_color = Color(0.28, 0.24, 0.10, 0.96)
		normal.border_color = Color(0.98, 0.78, 0.25, 0.95)
		button.add_theme_color_override("font_color", Color(1.0, 0.94, 0.72))
	else:
		normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
		normal.border_color = Color(0.30, 0.36, 0.44, 0.7)
		button.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(4)
	normal.set_content_margin_all(4)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.14, 0.18, 0.23, 0.96)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.85)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _focus_style())


func _style_row_button(button: Button) -> void:
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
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


# --- model / filter --------------------------------------------------------

func _rebuild_model() -> void:
	_items.clear()
	_items_by_id.clear()
	_row_order.clear()
	_store_ok = bool(_state.get("ok", false))
	_store_open = bool(_state.get("open", false))
	_error_code = str(_state.get("error_code", _state.get("error", "")))
	if _error_code.is_empty() and not _store_ok:
		_error_code = "unknown"
	if not _store_ok or not _store_open:
		_total = 0
		_matched = 0
		_hidden = 0
		return
	var raw_items = _state.get("placements", [])
	if not (raw_items is Array):
		raw_items = []
	var seen := {}
	for raw in raw_items:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var id := int(item.get("id", -1))
		if id < 0 or seen.has(id):
			continue
		seen[id] = true
		var blueprint_id := str(item.get("blueprint_id", "")).strip_edges()
		var kind := _normalize_kind(item.get("kind", ""))
		var age := _normalize_age(item.get("age", ""))
		var district := str(item.get("district", "")).strip_edges()
		var settlement := str(item.get("settlement", "")).strip_edges()
		var settlement_id := int(item.get("settlement_id", -1))
		var center_value = item.get("center", [])
		var center: Array = []
		center_value = center_value if center_value is Array or center_value is PackedFloat32Array else []
		for axis in center_value:
			center.append(float(axis))
		var normalized := {
			"id": id,
			"name": str(item.get("name", "")).strip_edges(),
			"blueprint_id": blueprint_id,
			"kind": kind,
			"age": age,
			"district": district,
			"settlement": settlement,
			"settlement_id": settlement_id,
			"rotation_deg": float(item.get("rotation_deg", 0.0)),
			"center": center,
		}
		_items.append(normalized)
		_items_by_id[id] = normalized
	_items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("id", 0)) < int(b.get("id", 0))
	)
	_total = _items.size()


func _rebuild_rows() -> void:
	if _rows_box == null:
		return
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.queue_free()
	_row_order.clear()
	_row_widgets.clear()
	_matched = 0
	_hidden = 0
	if not _store_ok or not _store_open:
		return
	for raw in _items:
		var info: Dictionary = raw
		if not _matches_filters(info):
			continue
		_matched += 1
		if _row_order.size() >= MAX_RESULTS:
			continue
		var id := int(info.get("id", -1))
		var button := Button.new()
		button.name = "Row_%d" % id
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.focus_mode = Control.FOCUS_ALL
		button.custom_minimum_size = Vector2(0.0, 34.0)
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.clip_text = false
		_style_row_button(button)
		button.pressed.connect(_on_row_pressed.bind(id))
		button.focus_entered.connect(_on_row_focus_entered.bind(id))
		_rows_box.add_child(button)
		_row_order.append(id)
		_row_widgets[id] = {"button": button}
	_hidden = maxi(0, _matched - _row_order.size())


func _normalize_kind(raw) -> String:
	var kind := str(raw).strip_edges().to_lower()
	if kind == "residential" or kind == "industry" or kind == "civic":
		return kind
	return "other"


func _normalize_age(raw) -> String:
	var age := str(raw).strip_edges().to_lower()
	for known in AGE_FILTER_ORDER:
		if known != "other" and age == known:
			return known
	return "other"


func _matches_filters(info: Dictionary) -> bool:
	if _kind_filter != FILTER_ALL and str(info.get("kind", "other")) != _kind_filter:
		return false
	if _age_filter != FILTER_ALL and str(info.get("age", "other")) != _age_filter:
		return false
	return _matches_search(info)


func _matches_search(info: Dictionary) -> bool:
	var needle := _search_text.strip_edges().to_lower()
	if needle.is_empty():
		return true
	for field in _search_fields(info):
		if str(field).to_lower().contains(needle):
			return true
	return false


func _search_fields(info: Dictionary) -> Array:
	var id := int(info.get("id", -1))
	var blueprint_id := str(info.get("blueprint_id", ""))
	var raw_name := str(info.get("name", ""))
	var fields: Array = [
		str(id), "#%d" % id, raw_name, blueprint_id,
		_display_name(info),
		str(info.get("district", "")),
		str(info.get("settlement", "")),
	]
	if blueprint_id.begins_with("base:"):
		var slug := blueprint_id.get_slice(":", 1)
		fields.append(slug)
		var key := "base.content.starter.%s" % slug
		for locale_code in ["en", "de"]:
			var localized := ContentI18n.display(key, locale_code)
			if localized != key:
				fields.append(localized)
	var kind := str(info.get("kind", "other"))
	fields.append(kind)
	fields.append(_kind_text(kind))
	fields.append(str(KIND_FALLBACKS.get(kind, kind.capitalize())))
	fields.append(str(KIND_DE_FALLBACKS.get(kind, "")))
	return fields


func _display_name(info: Dictionary) -> String:
	var blueprint_id := str(info.get("blueprint_id", ""))
	if blueprint_id.begins_with("base:"):
		var key := "base.content.starter.%s" % blueprint_id.get_slice(":", 1)
		var localized := ContentI18n.display(key, _locale())
		if localized != key:
			return localized
		var english := ContentI18n.display(key, "en")
		if english != key:
			return english
	var raw_name := str(info.get("name", "")).strip_edges()
	if not raw_name.is_empty():
		return raw_name
	if not blueprint_id.is_empty():
		return blueprint_id
	return "#%d" % int(info.get("id", 0))


func _kind_text(kind: String) -> String:
	if KIND_KEYS.has(kind):
		return _t(
			str(KIND_KEYS[kind]),
			str(KIND_FALLBACKS.get(kind, kind.capitalize()))
		)
	return _t("base.ui.locate.kind.other", "Other")


func _age_text(age: String) -> String:
	if AGE_KEYS.has(age):
		return _t(
			str(AGE_KEYS[age]),
			str(AGE_FALLBACKS.get(age, age.capitalize()))
		)
	return _t("base.ui.locate.age.other", "Unknown")


func _sync_search_field() -> void:
	if _search_edit == null:
		return
	if _search_edit.text == _search_text:
		return
	_filter_updating = true
	_search_edit.text = _search_text
	_filter_updating = false


func _apply_filter_change(announce: bool) -> void:
	_rebuild_rows()
	_apply_labels()
	if _open:
		if _focused_kind == "row" and not _row_order.has(_focused_id):
			if not _focus_search(false):
				_initial_focus(false)
		else:
			_restore_focus()
		if announce:
			_announce_filter_result()


func _announce_filter_result() -> void:
	if _matched == 0 and _total > 0:
		_announce(_t(
			"base.ui.locate.filter.announce_empty",
			"No matches. Showing 0 of {total} buildings.",
			{"total": _fmt_int(_total)}
		), "filter")
		return
	_announce(_t(
		"base.ui.locate.filter.announce",
		"Showing {shown} of {matched} matches ({total} buildings).",
		{
			"shown": _fmt_int(_row_order.size()),
			"matched": _fmt_int(_matched),
			"total": _fmt_int(_total),
		}
	), "filter")


func _apply_labels() -> void:
	if _title == null:
		return
	var description := _bounded(_t(
		"base.ui.locate.a11y.description",
		"Read-only building search. Type to filter, arrows move, Enter jumps the camera, Escape closes."
	))
	var title := _t("base.ui.locate.title", "Locate building")
	_title.text = title
	_title.accessibility_name = _bounded(title)
	_title.accessibility_description = description
	accessibility_name = _bounded(_t("base.ui.locate.a11y.title", "Locate building"))
	accessibility_description = description
	_panel.accessibility_name = accessibility_name
	_panel.accessibility_description = description
	_content.accessibility_name = accessibility_name
	_content.accessibility_description = description

	var has_items := _store_ok and _store_open and _total > 0
	if has_items:
		_subtitle.text = _t(
			"base.ui.locate.subtitle",
			"{count} buildings",
			{"count": _fmt_int(_total)}
		)
	else:
		_subtitle.text = ""
	_subtitle.accessibility_name = _bounded(_subtitle.text)
	_subtitle.accessibility_description = _bounded(_subtitle.text)

	if _filter_bar != null:
		_filter_bar.visible = has_items
	if _kind_label != null:
		var kind_label_text := _t("base.ui.locate.filter.kind_label", "Kind")
		var kind_group_desc := _t(
			"base.ui.locate.filter.kind_a11y_group",
			"Filter buildings by kind"
		)
		_kind_label.text = kind_label_text
		_kind_label.accessibility_name = _bounded(kind_label_text)
		_kind_label.accessibility_description = _bounded(kind_group_desc)
	if _age_label != null:
		var age_label_text := _t("base.ui.locate.filter.age_label", "Age")
		var age_group_desc := _t(
			"base.ui.locate.filter.age_a11y_group",
			"Filter buildings by age"
		)
		_age_label.text = age_label_text
		_age_label.accessibility_name = _bounded(age_label_text)
		_age_label.accessibility_description = _bounded(age_group_desc)
	var chip_desc := _t(
		"base.ui.locate.filter.chip_desc",
		"Press Enter or A to filter by this option."
	)
	for code in [FILTER_ALL] + KIND_FILTER_ORDER:
		var chip := kind_chip_node(code)
		if chip == null:
			continue
		var text := _t("base.ui.locate.filter.all", "All") if code == FILTER_ALL \
			else _kind_text(code)
		var a11y_text := _t(
			"base.ui.locate.filter.all_kinds",
			"All kinds"
		) if code == FILTER_ALL else _t(
			"base.ui.locate.filter.kind_chip",
			"Kind: {kind}",
			{"kind": text}
		)
		chip.text = text
		chip.set_pressed_no_signal(code == _kind_filter)
		chip.disabled = not has_items
		chip.accessibility_name = _bounded(a11y_text)
		chip.accessibility_description = _bounded(chip_desc)
		_style_filter_chip(chip, code == _kind_filter)
	for code in [FILTER_ALL] + AGE_FILTER_ORDER:
		var chip := age_chip_node(code)
		if chip == null:
			continue
		var text := _t("base.ui.locate.filter.all", "All") if code == FILTER_ALL \
			else _age_text(code)
		var a11y_text := _t(
			"base.ui.locate.filter.all_ages",
			"All ages"
		) if code == FILTER_ALL else _t(
			"base.ui.locate.filter.age_chip",
			"Age: {age}",
			{"age": text}
		)
		chip.text = text
		chip.set_pressed_no_signal(code == _age_filter)
		chip.disabled = not has_items
		chip.accessibility_name = _bounded(a11y_text)
		chip.accessibility_description = _bounded(chip_desc)
		_style_filter_chip(chip, code == _age_filter)
	if _search_label != null:
		var search_name := _t("base.ui.locate.search.a11y_name", "Search buildings")
		var search_desc := _t(
			"base.ui.locate.search.a11y_desc",
			"Case-insensitive filter over name, kind, id, district, settlement, and blueprint."
		)
		_search_label.text = _t("base.ui.locate.search.label", "Search")
		_search_label.accessibility_name = _bounded(search_name)
		_search_label.accessibility_description = _bounded(search_desc)
		if _search_edit != null:
			_search_edit.placeholder_text = _t(
				"base.ui.locate.search.placeholder",
				"Name, kind, id, district, or settlement"
			)
			if _search_edit.text != _search_text:
				_filter_updating = true
				_search_edit.text = _search_text
				_filter_updating = false
			_search_edit.accessibility_name = _bounded(search_name)
			_search_edit.accessibility_description = _bounded(search_desc)
	if _clear_button != null:
		var clear_text := _t("base.ui.locate.clear", "Clear filters")
		_clear_button.text = clear_text
		_clear_button.accessibility_name = _bounded(clear_text)
		_clear_button.accessibility_description = _bounded(_t(
			"base.ui.locate.clear_desc",
			"Clear the search and filters and show all buildings."
		))
		_clear_button.disabled = not has_items or not filters_active()
	if _filter_status != null:
		_filter_status.visible = has_items
		if has_items:
			var status_text := _t(
				"base.ui.locate.showing",
				"Showing {shown} of {matched} matches ({total} buildings)",
				{
					"shown": _fmt_int(_row_order.size()),
					"matched": _fmt_int(_matched),
					"total": _fmt_int(_total),
				}
			)
			if _hidden > 0:
				status_text += _t(
					"base.ui.locate.more",
					" · {hidden} more",
					{"hidden": _fmt_int(_hidden)}
				)
			_filter_status.text = status_text
		else:
			_filter_status.text = ""
		_filter_status.accessibility_name = _bounded(_filter_status.text)
		_filter_status.accessibility_description = _bounded(_filter_status.text)

	for raw_id in _row_order:
		var id := int(raw_id)
		var button := _row_button(id)
		if button == null:
			continue
		var text := row_text(id)
		button.text = text
		button.accessibility_name = _bounded(text)
		button.accessibility_description = _bounded(_t(
			"base.ui.locate.row_desc",
			"Press Enter or A to move the camera to this building."
		))

	var has_rows := not _row_order.is_empty()
	_scroll.visible = has_rows
	_empty_label.visible = not has_rows
	if not has_rows:
		if not _store_ok:
			_empty_label.text = _t(
				"base.ui.locate.unavailable",
				"Placements unavailable: {code}",
				{"code": _error_code if not _error_code.is_empty() else "unknown"}
			)
		elif not _store_open:
			_empty_label.text = _t(
				"base.ui.locate.store_closed",
				"Placement store is not open."
			)
		elif _total == 0:
			_empty_label.text = _t(
				"base.ui.locate.empty_city",
				"No buildings placed yet."
			)
		elif chip_filters_active():
			_empty_label.text = _t(
				"base.ui.locate.no_matches_filters",
				"No matches. Clear the filters to show all buildings."
			)
		else:
			_empty_label.text = _t(
				"base.ui.locate.no_matches",
				"No matches. Clear the search to show all buildings."
			)
	else:
		_empty_label.text = ""
	_empty_label.accessibility_name = _bounded(_empty_label.text)
	_empty_label.accessibility_description = _bounded(_empty_label.text)

	var hint := _t(
		"base.ui.locate.hint",
		"Up/Down · PgUp/PgDn/Home/End · Enter/A/Space jump · Esc/B close"
	)
	_hint.text = hint
	_hint.accessibility_name = _bounded(hint)
	_hint.accessibility_description = _bounded(hint)

	var close_text := _t("base.ui.locate.close", "Close")
	_close_button.text = close_text
	_close_button.accessibility_name = _bounded(close_text)
	_close_button.accessibility_description = _bounded(_t(
		"base.ui.locate.close_desc",
		"Close the locate panel and return to the world."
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
			"base.ui.locate.a11y.live",
			"Locate building announcements"
		))
		if _last_announcement.is_empty():
			_a11y.accessibility_name = _a11y.accessibility_description


func _row_text(info: Dictionary) -> String:
	var id := int(info.get("id", -1))
	var name := _display_name(info)
	var kind := _kind_text(str(info.get("kind", "other")))
	var blueprint_id := str(info.get("blueprint_id", ""))
	var district := str(info.get("district", "")).strip_edges()
	var district_text := district if not district.is_empty() \
		else _t("base.ui.locate.no_district", "No district")
	var settlement := str(info.get("settlement", "")).strip_edges()
	var settlement_id := int(info.get("settlement_id", -1))
	var settlement_text := settlement
	if settlement_text.is_empty():
		if settlement_id >= 0:
			settlement_text = _t(
				"base.ui.locate.settlement_fallback",
				"Settlement #{id}",
				{"id": _fmt_int(settlement_id)}
			)
		else:
			settlement_text = _t(
				"base.ui.locate.outside_settlements",
				"Outside settlements"
			)
	var rotation := _fmt_int(roundi(float(info.get("rotation_deg", 0.0)))) + "°"
	return _t(
		"base.ui.locate.row",
		"{name} #{id} · {kind} · {blueprint} · {district} · {settlement} · {rotation}",
		{
			"name": name,
			"id": _fmt_int(id),
			"kind": kind,
			"blueprint": blueprint_id if not blueprint_id.is_empty() else "—",
			"district": district_text,
			"settlement": settlement_text,
			"rotation": rotation,
		}
	)


# --- helpers ---------------------------------------------------------------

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


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _set_status(text: String, is_error: bool = false) -> void:
	_status_text = text.strip_edges()
	_status_is_error = is_error
	if _status != null:
		_status.text = _status_text
		_status.visible = _status_text != ""
		_status.add_theme_color_override(
			"font_color",
			Color(1.0, 0.55, 0.42) if is_error else Color(0.75, 1.0, 0.75)
		)
		_status.accessibility_name = _bounded(_status_text)
		_status.accessibility_description = _bounded(_status_text)


func _announce(text: String, kind: String) -> void:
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


func _announce_open() -> void:
	if _row_order.is_empty():
		_announce(_t(
			"base.ui.locate.opened_empty",
			"Locate opened. {reason}",
			{"reason": _empty_label.text}
		), "open")
		return
	_announce(_t(
		"base.ui.locate.opened",
		"Locate opened. {count} buildings.",
		{"count": _fmt_int(_total)}
	), "open")
