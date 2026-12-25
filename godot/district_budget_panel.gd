extends VBoxContainer

## Read-only "District budgets" section for the F1 city dashboard.
##
## Consumes one deterministic `district_budget_state(seed)` payload from the
## bridge: rows grouped by named district policy first and owning settlement
## as fallback (plus one explicit outside bucket when needed), with counts,
## painted-cell mix, monthly tax/upkeep split, funding percent/mean, and net
## contribution. The section only formats the payload; it never runs a second
## simulation or writes a store/save.
##
## Layout is built once in `_init()` (a bounded pool of eight expandable row
## blocks), and `refresh()` rewrites text, visibility, and accessibility
## properties only, so the dashboard's existing 0.5 s cadence allocates no
## nodes. Each row is a focusable button with the shared gold focus ring;
## Enter/Space/A or a click expands its detail lines immediately (no Tween, so
## Reduced motion is inherently instant). Expanding announces politely through
## a zero-alpha live region.

const A11Y_NAME_LIMIT := 92
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_LIMIT := 160
const DASH := "—"
const MAX_VISIBLE_ROWS := 8
const DETAIL_LINE_COUNT := 11
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "district_budget.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576

const Design = preload("res://ui_theme.gd")

var _i18n
var _title: Label
var _scope: Label
var _reason: Label
var _rows_box: VBoxContainer
var _overflow: Label
var _empty: Label
var _hint: Label
var _live: Label
var _pool: Array = []
var _active: Array = []
var _row_data: Array = []
var _a11y_names: Array = []
var _a11y_descriptions: Array = []
var _expanded_key := ""
var _state: Dictionary = {}
var _scope_a11y := ""
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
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
	_title.name = "DistrictBudgetTitle"
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_title, "font_color", "text")
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_scope = Label.new()
	_scope.name = "DistrictBudgetScope"
	_scope.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_scope.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_scope, "font_color", "text_muted")
	_scope.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scope.focus_mode = Control.FOCUS_NONE
	add_child(_scope)

	_reason = Label.new()
	_reason.name = "DistrictBudgetReason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reason.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_reason, "font_color", "accent")
	_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reason.focus_mode = Control.FOCUS_NONE
	_reason.visible = false
	add_child(_reason)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "DistrictBudgetRows"
	_rows_box.add_theme_constant_override("separation", 2)
	_rows_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows_box.focus_mode = Control.FOCUS_NONE
	add_child(_rows_box)

	for index in MAX_VISIBLE_ROWS:
		_pool.append(_make_row_block(index))

	_overflow = Label.new()
	_overflow.name = "DistrictBudgetOverflow"
	_overflow.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overflow.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_overflow, "font_color", "text_muted")
	_overflow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overflow.focus_mode = Control.FOCUS_NONE
	_overflow.visible = false
	add_child(_overflow)

	_empty = Label.new()
	_empty.name = "DistrictBudgetEmpty"
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_empty, "font_color", "text_muted")
	_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty.focus_mode = Control.FOCUS_NONE
	_empty.visible = false
	add_child(_empty)

	_hint = Label.new()
	_hint.name = "DistrictBudgetHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_hint, "font_color", "text_muted")
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	add_child(_hint)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "DistrictBudgetActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "DistrictBudgetCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "DistrictBudgetExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "DistrictBudgetStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_status, "font_color", "success")
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "DistrictBudgetA11y"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	# Numeric scope/rows/details and status lines stay explicitly LTR while
	# the section mirrors as a unit (docs/16 §11c).
	for label in [_scope, _reason, _overflow, _status, _live]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for entry in _pool:
		var button: Button = entry["button"]
		button.text_direction = Control.TEXT_DIRECTION_LTR
		var details: VBoxContainer = entry["details"]
		for child in details.get_children():
			if child is Control:
				(child as Control).text_direction = Control.TEXT_DIRECTION_LTR

	_refresh_titles()
	_apply_empty(false, "")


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
	if not _state.is_empty():
		_render(_state)


## Rewrite the section from one `district_budget_state(seed)` payload. Returns
## the parsed presentation state for callers and the smoke.
func refresh(data: Dictionary) -> Dictionary:
	_refresh_titles()
	var ok := bool(data.get("ok", false))
	var open := bool(data.get("open", false))
	var raw_rows_value = data.get("rows", [])
	var raw_rows: Array = raw_rows_value if raw_rows_value is Array else []
	var rows: Array = []
	for raw in raw_rows:
		if not (raw is Dictionary):
			continue
		var entry: Dictionary = raw
		if not bool(entry.get("ok", true)):
			continue
		rows.append(entry)
	var available := ok
	var empty := available and rows.is_empty()
	if not available:
		_expanded_key = ""
	elif not _expanded_key.is_empty():
		var still_present := false
		for entry in rows:
			if _row_key(entry) == _expanded_key:
				still_present = true
				break
		if not still_present:
			_expanded_key = ""
	_state = {
		"ok": ok,
		"available": available,
		"open": open,
		"empty": empty,
		"month_days": int(data.get("month_days", 30)),
		"day_of_month": int(data.get("day_of_month", 0)),
		"days_elapsed": float(data.get("days_elapsed", 0.0)),
		"reconciles": bool(data.get("reconciles", false)),
		"error_code": str(data.get("error_code", data.get("error", ""))),
		"rows": rows,
		"row_count": rows.size(),
		"reasons": data.get("reasons", {}) if data.get("reasons", {}) is Dictionary else {},
		"totals": data.get("totals", {}) if data.get("totals", {}) is Dictionary else {},
		"city": data.get("city", {}) if data.get("city", {}) is Dictionary else {},
	}
	_render(_state)
	return state()


func state() -> Dictionary:
	var copy: Dictionary = _state.duplicate(true)
	copy["expanded_key"] = _expanded_key
	return copy


func title_text() -> String:
	return _title.text


func scope_text() -> String:
	return _scope.text


func reason_text() -> String:
	return _reason.text if _reason.visible else ""


func hint_text() -> String:
	return _hint.text


func empty_text() -> String:
	return _empty.text


func empty_visible() -> bool:
	return _empty.visible


func overflow_text() -> String:
	return _overflow.text if _overflow.visible else ""


func live_region() -> Label:
	return _live


func live_region_text() -> String:
	return _live.text


func uses_motion() -> bool:
	return false


func row_count() -> int:
	return _active.size()


func rows() -> Array[Button]:
	var out: Array[Button] = []
	for button in _active:
		out.append(button as Button)
	return out


func row_key(index: int) -> String:
	if index < 0 or index >= _row_data.size():
		return ""
	return _row_key(_row_data[index])


func row_text(index: int) -> String:
	if index < 0 or index >= _active.size():
		return ""
	return str((_active[index] as Button).text)


func row_a11y_name(index: int) -> String:
	if index < 0 or index >= _a11y_names.size():
		return ""
	return str(_a11y_names[index])


func row_a11y_description(index: int) -> String:
	if index < 0 or index >= _a11y_descriptions.size():
		return ""
	return str(_a11y_descriptions[index])


func is_expanded(index: int) -> bool:
	if index < 0 or index >= _row_data.size():
		return false
	return _expanded_key == _row_key(_row_data[index])


func toggle(index: int) -> bool:
	if index < 0 or index >= _row_data.size():
		return false
	var key := _row_key(_row_data[index])
	var expanding := _expanded_key != key
	_expanded_key = key if expanding else ""
	_refresh_all_rows()
	var name := _display_name(_row_data[index])
	var net := _net_text(_row_data[index])
	if expanding:
		_live.text = _t(
			"base.ui.district_budget.a11y.expanded",
			"{name}: budget details shown, net {net}",
			{"name": name, "net": net}
		)
	else:
		_live.text = _t(
			"base.ui.district_budget.a11y.collapsed",
			"{name}: budget details hidden",
			{"name": name}
		)
	_live.accessibility_name = _clip(_live.text, A11Y_NAME_LIMIT)
	return expanding


func detail_texts(index: int) -> PackedStringArray:
	var texts: PackedStringArray = []
	if index < 0 or index >= _active.size():
		return texts
	if not is_expanded(index):
		return texts
	var block: Dictionary = _pool[index]
	var details: VBoxContainer = block["details"]
	for child in details.get_children():
		var label := child as Label
		if label != null and label.visible and not label.text.is_empty():
			texts.append(label.text)
	return texts


func focus_first() -> bool:
	if _active.is_empty():
		return false
	(_active[0] as Button).grab_focus()
	return has_row_focus()


func focus_last() -> bool:
	if _active.is_empty():
		return false
	(_active[_active.size() - 1] as Button).grab_focus()
	return has_row_focus()


func has_row_focus() -> bool:
	for button in _active:
		if (button as Button).has_focus():
			return true
	return false


func focused_index() -> int:
	for index in _active.size():
		if (_active[index] as Button).has_focus():
			return index
	return -1


func move_focus(step: int) -> int:
	if _active.is_empty():
		return -1
	var index := focused_index()
	if index < 0:
		index = 0 if step >= 0 else _active.size() - 1
	else:
		index = posmod(index + step, _active.size())
	(_active[index] as Button).grab_focus()
	return index


## Handle the pad actions the section owns. Rows are read-only except for
## expanding their details; the host closes the dashboard on `ui_cancel`.
func handle_pad(action: String) -> bool:
	if is_layout_rtl():
		if action == "ui_left":
			action = "ui_right"
		elif action == "ui_right":
			action = "ui_left"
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
		return false
	match action:
		"ui_up":
			move_focus(-1)
			return true
		"ui_down":
			move_focus(1)
			return true
		"ui_accept":
			var index := focused_index()
			if index < 0:
				return false
			toggle(index)
			return true
	return false


## Keyboard path for focused Copy/Export controls and Ctrl+C. Row expansion
## keeps its existing Button/Enter/Space path; unknown keys fall through.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_budget()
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
	return false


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


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func live_label() -> Label:
	return _live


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


## Any district-budget control owns focus (a row or Copy/Export).
func has_control_focus() -> bool:
	return has_row_focus() or has_action_focus()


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
	var copy_name := _copy_button.accessibility_name if _copy_button != null else ""
	var copy_desc := _copy_button.accessibility_description if _copy_button != null else ""
	var export_name := _export_button.accessibility_name if _export_button != null else ""
	var export_desc := _export_button.accessibility_description if _export_button != null else ""
	return {
		"title": _title.accessibility_name if _title != null else "",
		"copy": copy_name,
		"copy_desc": copy_desc,
		"export": export_name,
		"export_desc": export_desc,
		"status": _status.accessibility_name if _status != null else "",
		"live": _live.accessibility_description if _live != null else "",
		"live_name": _live.accessibility_name if _live != null else "",
	}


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


func export_columns() -> Array:
	return [
		_t("base.ui.district_budget.export.column.kind", "Kind"),
		_t("base.ui.district_budget.export.column.id", "ID"),
		_t("base.ui.district_budget.export.column.name", "Name"),
		_t("base.ui.district_budget.export.column.placements", "Placements"),
		_t("base.ui.district_budget.export.column.completed_buildings", "Completed buildings"),
		_t("base.ui.district_budget.export.column.population", "Population"),
		_t("base.ui.district_budget.export.column.employed", "Employed"),
		_t("base.ui.district_budget.export.column.cells_residential", "Residential cells"),
		_t("base.ui.district_budget.export.column.cells_commercial", "Commercial cells"),
		_t("base.ui.district_budget.export.column.cells_industrial", "Industrial cells"),
		_t("base.ui.district_budget.export.column.cells_park", "Park cells"),
		_t("base.ui.district_budget.export.column.cells_total", "Total cells"),
		_t("base.ui.district_budget.export.column.utility_sites", "Utility sites"),
		_t("base.ui.district_budget.export.column.service_sites", "Service sites"),
		_t("base.ui.district_budget.export.column.service_funding_percent", "Service funding %"),
		_t("base.ui.district_budget.export.column.resident_tax", "Resident tax"),
		_t("base.ui.district_budget.export.column.business_tax", "Business tax"),
		_t("base.ui.district_budget.export.column.settlement_tax", "Settlement tax"),
		_t("base.ui.district_budget.export.column.wages", "Wages"),
		_t("base.ui.district_budget.export.column.building_upkeep", "Building upkeep"),
		_t("base.ui.district_budget.export.column.utility_upkeep", "Utility upkeep"),
		_t("base.ui.district_budget.export.column.service_funding", "Civic upkeep"),
		_t("base.ui.district_budget.export.column.income_total", "Income total"),
		_t("base.ui.district_budget.export.column.expense_total", "Expense total"),
		_t("base.ui.district_budget.export.column.net_contribution", "Net contribution"),
		_t("base.ui.district_budget.export.column.state", "State"),
		_t("base.ui.district_budget.export.column.reason", "Reason"),
	]


func _populated() -> bool:
	if not bool(_state.get("available", false)):
		return false
	var rows_value = _state.get("rows", [])
	return rows_value is Array and not (rows_value as Array).is_empty()


func _kind_rank(kind: String) -> int:
	match kind:
		"district":
			return 0
		"settlement":
			return 1
		"outside":
			return 2
	return 3


func _row_sort_less(a, b) -> bool:
	var row_a: Dictionary = a
	var row_b: Dictionary = b
	var rank_a := _kind_rank(str(row_a.get("kind", "")))
	var rank_b := _kind_rank(str(row_b.get("kind", "")))
	if rank_a != rank_b:
		return rank_a < rank_b
	var id_a := int(row_a.get("id", 0))
	var id_b := int(row_b.get("id", 0))
	if id_a != id_b:
		return id_a < id_b
	return str(row_a.get("name", "")) < str(row_b.get("name", ""))


func _export_reason(open: bool) -> String:
	if not open:
		return _t(
			"base.ui.district_budget.export.reason.treasury_closed",
			"treasury closed"
		)
	return _t(
		"base.ui.district_budget.export.reason.unavailable",
		"amount unavailable"
	)


## All modeled district rows in deterministic order (district ascending id,
## then settlement ascending id, then outside), independent of the eight-row
## UI cap, expansion, or payload row order. Unavailable amounts keep `—` with
## an explicit reason and are never fabricated as zero.
func export_rows() -> Array:
	var rows: Array = []
	if not _populated():
		return rows
	var source_value = _state.get("rows", [])
	if not (source_value is Array):
		return rows
	var source: Array = (source_value as Array).duplicate()
	source.sort_custom(_row_sort_less)
	var open := bool(_state.get("open", false))
	var available_text := _t(
		"base.ui.district_budget.export.state.available", "Available")
	var unavailable_text := _t(
		"base.ui.district_budget.export.state.unavailable", "Unavailable")
	var reason_text := _export_reason(open)
	for raw in source:
		if not (raw is Dictionary):
			continue
		var row: Dictionary = raw
		var cells_value = row.get("cells", {})
		var cells: Dictionary = cells_value if cells_value is Dictionary else {}
		var net_value = _number_or_null(row.get("net_contribution", null))
		var available := open and net_value != null
		var funding = _number_or_null(row.get("service_funding_percent", null))
		var funding_text := DASH if funding == null \
			else _fmt_int(int(roundf(float(funding))))
		rows.append([
			_kind_name(row),
			str(int(row.get("id", 0))),
			_display_name(row),
			_fmt_int(_int_or_zero(row.get("placement_count", 0))),
			_fmt_int(_int_or_zero(row.get("completed_buildings", 0))),
			_fmt_int(_int_or_zero(row.get("population", 0))),
			_fmt_int(_int_or_zero(row.get("employed", 0))),
			_fmt_int(_int_or_zero(cells.get("residential", 0))),
			_fmt_int(_int_or_zero(cells.get("commercial", 0))),
			_fmt_int(_int_or_zero(cells.get("industrial", 0))),
			_fmt_int(_int_or_zero(cells.get("park", 0))),
			_fmt_int(_cell_total(row)),
			_fmt_int(_int_or_zero(row.get("utility_sites", 0))),
			_fmt_int(_int_or_zero(row.get("service_sites", 0))),
			funding_text,
			_signed_or_dash(row, "resident_tax", false),
			_signed_or_dash(row, "business_tax", false),
			_signed_or_dash(row, "settlement_tax", false),
			_signed_or_dash(row, "wages", true),
			_signed_or_dash(row, "building_upkeep", true),
			_signed_or_dash(row, "utility_upkeep", true),
			_signed_or_dash(row, "service_funding", true),
			_signed_or_dash(row, "income_total", false),
			_signed_or_dash(row, "expense_total", true),
			_signed_or_dash(row, "net_contribution", false, true),
			available_text if available else unavailable_text,
			"" if available else reason_text,
		])
	return rows


func _export_summary_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	lines.append(_t(
		"base.ui.district_budget.export.summary",
		"{title} — {scope}",
		{"title": _title.text, "scope": _scope.text}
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
	if not _populated():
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
	if not _populated():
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


## Record the modeled district budgets as TSV in the clipboard (headless
## reports the unavailable clipboard instead of pretending it wrote).
## Unavailable/empty panels refuse with explicit status and no text.
func copy_budget() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable" if not bool(_state.get("available", false)) else "empty",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"filtered": false,
		"reason": "",
	}
	if not _populated():
		var missing_status := (
			"unavailable" if not bool(_state.get("available", false)) else "empty")
		result["status"] = missing_status
		result["reason"] = (
			"unavailable" if missing_status == "unavailable" else "empty")
		_last_copy_result = result
		var missing_msg: String = _t(
			"base.ui.district_budget.copy_empty"
			if missing_status == "empty"
			else "base.ui.district_budget.copy_unavailable",
			"No district budget rows to copy." if missing_status == "empty"
			else "District budgets unavailable; nothing to copy."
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
			"base.ui.district_budget.copied",
			"Copied {rows} district budget rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.district_budget.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} district budget rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled district budgets as deterministic TSV. Writes
## through a `.tmp` sibling plus rename so a partial file never appears under
## the final name. Empty/unavailable/oversized panels refuse before any
## filesystem write. `path` overrides `user://exports/district_budget.tsv`.
func export_budget(path: String = "") -> Dictionary:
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
	if not _populated():
		var missing_status := (
			"unavailable" if not bool(_state.get("available", false)) else "empty")
		result["status"] = missing_status
		result["error"] = (
			"unavailable" if missing_status == "unavailable" else "empty")
		_last_export_result = result
		var missing_msg: String = _t(
			"base.ui.district_budget.export_empty"
			if missing_status == "empty"
			else "base.ui.district_budget.export_unavailable",
			"No district budget rows to export." if missing_status == "empty"
			else "District budgets unavailable; nothing to export."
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
			"base.ui.district_budget.export_too_large",
			"District budgets too large to export."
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
			"base.ui.district_budget.export_failed",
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
		"base.ui.district_budget.exported",
		"Exported {rows} district budget rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	copy_budget()


func _on_export_pressed() -> void:
	export_budget()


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
		copy_budget()
	elif _export_button != null and _export_button.has_focus():
		export_budget()


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_LIVE_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_DESCRIPTION_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)


func _announce(text: String, kind: String) -> void:
	var message := _clip(text, A11Y_LIVE_LIMIT)
	if _live != null:
		_live.accessibility_live = A11Y_LIVE_POLITE
		_live.text = message
		_live.accessibility_name = _clip(_t(
			"base.ui.district_budget.a11y.live",
			"District budget announcements"), A11Y_NAME_LIMIT)
		_live.accessibility_description = message
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "district_budget_action", _render_action_button.bind(button))
	_render_action_button(button)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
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


func focus_style_present() -> bool:
	if _active.is_empty():
		return false
	return (_active[0] as Button).has_theme_stylebox_override("focus")


func focus_neighbors_ok() -> bool:
	if _active.size() < 2:
		return false
	for button in _active:
		if (button as Button).focus_neighbor_top.is_empty() \
				or (button as Button).focus_neighbor_bottom.is_empty():
			return false
	return true


func _make_row_block(index: int) -> Dictionary:
	var block := VBoxContainer.new()
	block.name = "DistrictBudgetRow%d" % index
	block.add_theme_constant_override("separation", 1)
	_rows_box.add_child(block)

	var button := Button.new()
	button.name = "DistrictBudgetButton%d" % index
	button.focus_mode = Control.FOCUS_ALL
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.mouse_filter = Control.MOUSE_FILTER_STOP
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
	button.pressed.connect(_on_row_pressed.bind(index))
	block.add_child(button)

	var details := VBoxContainer.new()
	details.name = "DistrictBudgetDetails%d" % index
	details.add_theme_constant_override("separation", 1)
	details.visible = false
	details.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for _line_index in DETAIL_LINE_COUNT:
		var line := Label.new()
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
		Design.set_color_role(line, "font_color", "text_muted")
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.focus_mode = Control.FOCUS_NONE
		line.visible = false
		details.add_child(line)
	block.add_child(details)
	block.visible = false
	return {"block": block, "button": button, "details": details}


func _render(state: Dictionary) -> void:
	var available := bool(state.get("available", false))
	var open := bool(state.get("open", false))
	var rows: Array = state.get("rows", [])
	_row_data = rows
	_a11y_names = []
	_a11y_descriptions = []

	var scope_key := "base.ui.district_budget.scope"
	var scope_fallback := "One 30-day month · districts first, settlement fallback"
	var scope_a11y_key := "base.ui.district_budget.a11y.scope"
	var scope_a11y_fallback := "District budgets, one 30-day month, districts first with settlement fallback"
	if not available:
		scope_key = "base.ui.district_budget.scope_unavailable"
		scope_fallback = "District budgets unavailable"
		scope_a11y_key = "base.ui.district_budget.a11y.scope_unavailable"
		scope_a11y_fallback = "District budgets unavailable"
	elif not open:
		scope_key = "base.ui.district_budget.scope_closed"
		scope_fallback = "Treasury closed · counts and mix only"
		scope_a11y_key = "base.ui.district_budget.a11y.scope_closed"
		scope_a11y_fallback = "District budgets, treasury closed, counts and mix only"
	_scope.text = _t(scope_key, scope_fallback)
	_scope_a11y = _t(scope_a11y_key, scope_a11y_fallback)
	_scope.accessibility_name = _clip(_scope_a11y, A11Y_NAME_LIMIT)
	_scope.accessibility_description = _clip(_scope_a11y, A11Y_DESCRIPTION_LIMIT)

	if not available:
		var code := str(state.get("error_code", ""))
		if code.is_empty():
			_reason.text = _t(
				"base.ui.district_budget.scope_unavailable",
				"District budgets unavailable"
			)
		else:
			_reason.text = _t(
				"base.ui.district_budget.unavailable_code",
				"Unavailable: {code}",
				{"code": code}
			)
		_reason.visible = true
	elif not open:
		_reason.text = _t(
			"base.ui.district_budget.reason_treasury_closed",
			"Amounts unavailable: treasury is closed"
		)
		_reason.visible = true
	else:
		_reason.text = ""
		_reason.visible = false
	_reason.accessibility_name = _clip(_reason.text, A11Y_NAME_LIMIT)
	_reason.accessibility_description = _clip(_reason.text, A11Y_DESCRIPTION_LIMIT)

	var visible_count := mini(rows.size(), MAX_VISIBLE_ROWS)
	_active = []
	for index in MAX_VISIBLE_ROWS:
		var block: Dictionary = _pool[index]
		var node: VBoxContainer = block["block"]
		if index < visible_count:
			_active.append(block["button"])
			node.visible = true
		else:
			node.visible = false
			_a11y_names.append("")
			_a11y_descriptions.append("")
	_wire_focus_ring()
	_refresh_all_rows()

	var empty := available and rows.is_empty()
	_empty.visible = empty
	if empty:
		_empty.text = _t(
			"base.ui.district_budget.empty",
			"No named districts or settlements yet"
		)
		var empty_a11y := _t(
			"base.ui.district_budget.a11y.empty",
			"No named districts or settlements yet"
		)
		_empty.accessibility_name = _clip(empty_a11y, A11Y_NAME_LIMIT)
		_empty.accessibility_description = _clip(empty_a11y, A11Y_DESCRIPTION_LIMIT)
	else:
		_empty.text = ""
		_empty.accessibility_name = ""
		_empty.accessibility_description = ""

	var omitted := maxi(rows.size() - visible_count, 0)
	_overflow.visible = available and omitted > 0
	if _overflow.visible:
		_overflow.text = _t(
			"base.ui.district_budget.overflow",
			"{count} more rows not shown",
			{"count": _fmt_int(omitted)}
		)
		_overflow.accessibility_name = _clip(_overflow.text, A11Y_NAME_LIMIT)
		_overflow.accessibility_description = _clip(_overflow.text, A11Y_DESCRIPTION_LIMIT)
	else:
		_overflow.text = ""
		_overflow.accessibility_name = ""
		_overflow.accessibility_description = ""

	_hint.visible = available and visible_count > 0
	_refresh_hint()
	var populated := available and not rows.is_empty()
	if _action_bar != null:
		_action_bar.visible = populated
	if _copy_button != null:
		_copy_button.disabled = not populated
	if _export_button != null:
		_export_button.disabled = not populated
	if not populated and has_action_focus():
		if _copy_button != null:
			_copy_button.release_focus()
		if _export_button != null:
			_export_button.release_focus()
	_wire_action_neighbors()


func _refresh_all_rows() -> void:
	for index in MAX_VISIBLE_ROWS:
		_refresh_row(index)


func _refresh_row(index: int) -> void:
	var block: Dictionary = _pool[index]
	var button: Button = block["button"]
	var details: VBoxContainer = block["details"]
	if index >= _active.size():
		button.text = ""
		button.visible = false
		details.visible = false
		if index < _a11y_names.size():
			_a11y_names[index] = ""
			_a11y_descriptions[index] = ""
		return
	button.visible = true
	var row: Dictionary = _row_data[index]
	var open := bool(_state.get("open", false))
	var name := _display_name(row)
	var kind := _kind_name(row)
	var expanded := is_expanded(index)
	var marker := "▾" if expanded else ("◂" if is_layout_rtl() else "▸")
	var buildings := _fmt_int(_int_or_zero(row.get("completed_buildings", 0)))
	var cells := _fmt_int(_cell_total(row))
	var net := _net_text(row)
	button.text = _t(
		"base.ui.district_budget.row",
		"{marker} {name} ({kind}) · {buildings} buildings · {cells} cells · {net}",
		{
			"marker": marker,
			"name": name,
			"kind": kind,
			"buildings": buildings,
			"cells": cells,
			"net": net,
		}
	)
	var net_value = _number_or_null(row.get("net_contribution", null))
	var row_role := "text_muted"
	if open and net_value != null:
		row_role = "success" if float(net_value) >= 0.0 else "danger"
	Design.set_color_role(button, "font_color", row_role)

	var amount_text := _signed_or_dash(row, "resident_tax", false)
	var business_text := _signed_or_dash(row, "business_tax", false)
	var settlement_text := _signed_or_dash(row, "settlement_tax", false)
	var wages_text := _signed_or_dash(row, "wages", true)
	var building_text := _signed_or_dash(row, "building_upkeep", true)
	var utility_text := _signed_or_dash(row, "utility_upkeep", true)
	var civic_text := _signed_or_dash(row, "service_funding", true)
	var funding = _number_or_null(row.get("service_funding_percent", null))
	var funding_text := DASH if funding == null else _fmt_int(int(roundf(float(funding)))) + "%"
	var net_detail := _signed_or_dash(row, "net_contribution", false, true)
	var cells_value: Dictionary = row.get("cells", {}) if row.get("cells", {}) is Dictionary else {}
	var lines: Array = [
		_t(
			"base.ui.district_budget.detail.mix",
			"Mix: R {res} · C {com} · I {ind} · Park {park}",
			{
				"res": _fmt_int(_int_or_zero(cells_value.get("residential", 0))),
				"com": _fmt_int(_int_or_zero(cells_value.get("commercial", 0))),
				"ind": _fmt_int(_int_or_zero(cells_value.get("industrial", 0))),
				"park": _fmt_int(_int_or_zero(cells_value.get("park", 0))),
			}
		),
		_t(
			"base.ui.district_budget.detail.people",
			"{placements} placements · {residents} residents · {employed} employed",
			{
				"placements": _fmt_int(_int_or_zero(row.get("placement_count", 0))),
				"residents": _fmt_int(_int_or_zero(row.get("population", 0))),
				"employed": _fmt_int(_int_or_zero(row.get("employed", 0))),
			}
		),
		_t("base.ui.district_budget.detail.resident_tax", "Resident tax: {amount}", {"amount": amount_text}),
		_t("base.ui.district_budget.detail.business_tax", "Business tax: {amount}", {"amount": business_text}),
		_t("base.ui.district_budget.detail.settlement_tax", "Settlement surcharge: {amount}", {"amount": settlement_text}),
		_t("base.ui.district_budget.detail.wages", "Wages: {amount}", {"amount": wages_text}),
		_t("base.ui.district_budget.detail.building_upkeep", "Building upkeep: {amount}", {"amount": building_text}),
		_t("base.ui.district_budget.detail.utility_upkeep", "Utility upkeep: {amount}", {"amount": utility_text}),
		_t("base.ui.district_budget.detail.civic_upkeep", "Civic upkeep: {amount} · funding {funding}", {
			"amount": civic_text,
			"funding": funding_text,
		}),
		_t("base.ui.district_budget.detail.construction", "Construction: {amount} · no monthly window", {"amount": DASH}),
		_t("base.ui.district_budget.detail.net", "Net contribution: {amount}", {"amount": net_detail}),
	]
	details.visible = expanded
	var labels := details.get_children()
	for line_index in labels.size():
		var label := labels[line_index] as Label
		if expanded and line_index < lines.size():
			label.text = str(lines[line_index])
			label.visible = true
			label.accessibility_name = _clip(label.text, A11Y_NAME_LIMIT)
			label.accessibility_description = _clip(label.text, A11Y_DESCRIPTION_LIMIT)
		else:
			label.text = ""
			label.visible = false
			label.accessibility_name = ""
			label.accessibility_description = ""

	var a11y_name := _t(
		"base.ui.district_budget.a11y.row",
		"{name}, {kind}, {buildings} buildings, {cells} cells, net {net}",
		{
			"name": name,
			"kind": kind,
			"buildings": buildings,
			"cells": cells,
			"net": net,
		}
	)
	var hint := ""
	if expanded:
		hint = _t(
			"base.ui.district_budget.hint_collapse",
			"Enter/A: hide budget details"
		)
	else:
		hint = _t(
			"base.ui.district_budget.a11y.hint",
			"Enter to show budget details."
		)
	var description := _scope_a11y + " " + hint
	_a11y_names[index] = _clip(a11y_name, A11Y_NAME_LIMIT)
	_a11y_descriptions[index] = _clip(description, A11Y_DESCRIPTION_LIMIT)
	button.accessibility_name = _a11y_names[index]
	button.accessibility_description = _a11y_descriptions[index]


func _refresh_titles() -> void:
	_title.text = _t("base.ui.district_budget.title", "District budgets")
	_title.accessibility_name = _clip(
		_t("base.ui.district_budget.a11y.title", "District budgets"),
		A11Y_NAME_LIMIT
	)
	if _copy_button != null:
		_copy_button.text = _t("base.ui.district_budget.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(_t(
			"base.ui.district_budget.copy_desc",
			"Copy the district budgets as TSV."), A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t("base.ui.district_budget.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(_t(
			"base.ui.district_budget.export_desc",
			"Save the district budgets as a TSV file."), A11Y_DESCRIPTION_LIMIT)
	if _live != null:
		_live.accessibility_name = _clip(_t(
			"base.ui.district_budget.a11y.live",
			"District budget announcements"), A11Y_NAME_LIMIT)
		if _last_announcement.is_empty():
			_live.accessibility_description = _live.accessibility_name


func _refresh_hint() -> void:
	var any_expanded := false
	for index in _active.size():
		if is_expanded(index):
			any_expanded = true
			break
	if any_expanded:
		_hint.text = _t(
			"base.ui.district_budget.hint_collapse",
			"Enter/A: hide budget details"
		)
	else:
		_hint.text = _t(
			"base.ui.district_budget.hint_expand",
			"Enter/A: show budget details"
		)
	_hint.accessibility_name = _clip(_hint.text, A11Y_NAME_LIMIT)
	_hint.accessibility_description = _clip(_hint.text, A11Y_DESCRIPTION_LIMIT)


func _apply_empty(available: bool, code: String) -> void:
	_scope.text = _t("base.ui.district_budget.scope", "One 30-day month · districts first, settlement fallback")
	if not available:
		_scope.text = _t("base.ui.district_budget.scope_unavailable", "District budgets unavailable")
	_scope_a11y = _scope.text
	_empty.visible = false
	_hint.text = _t("base.ui.district_budget.hint_expand", "Enter/A: show budget details")
	_state = {
		"ok": false,
		"available": false,
		"open": false,
		"empty": false,
		"error_code": code,
		"rows": [],
		"row_count": 0,
		"reasons": {},
		"totals": {},
		"city": {},
	}


func _on_row_pressed(index: int) -> void:
	if index < 0 or index >= _active.size():
		return
	(_active[index] as Button).grab_focus()
	toggle(index)


func _wire_focus_ring() -> void:
	if _active.is_empty() or not is_inside_tree():
		return
	for index in _active.size():
		var previous: Button = _active[(index - 1 + _active.size()) % _active.size()]
		var next: Button = _active[(index + 1) % _active.size()]
		(_active[index] as Button).focus_neighbor_top = previous.get_path()
		(_active[index] as Button).focus_neighbor_bottom = next.get_path()
	_wire_action_neighbors()


func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	_copy_button.focus_neighbor_left = _export_button.get_path()
	_copy_button.focus_neighbor_right = _export_button.get_path()
	_export_button.focus_neighbor_left = _copy_button.get_path()
	_export_button.focus_neighbor_right = _copy_button.get_path()
	if _active.is_empty():
		return
	var last_row: Button = _active[_active.size() - 1]
	var first_row: Button = _active[0]
	_copy_button.focus_neighbor_top = last_row.get_path()
	_export_button.focus_neighbor_top = last_row.get_path()
	_copy_button.focus_neighbor_bottom = first_row.get_path()
	_export_button.focus_neighbor_bottom = first_row.get_path()


func _row_key(row: Dictionary) -> String:
	return "%s:%d" % [str(row.get("kind", "")), int(row.get("id", 0))]


func _display_name(row: Dictionary) -> String:
	if str(row.get("kind", "")) == "outside":
		return _t("base.ui.district_budget.outside", "Outside districts")
	var raw := str(row.get("name", "")).strip_edges()
	if raw.is_empty():
		return "#%d" % int(row.get("id", 0))
	return raw


func _kind_name(row: Dictionary) -> String:
	var kind := str(row.get("kind", ""))
	return _t(
		"base.ui.district_budget.kind.%s" % kind,
		kind.capitalize()
	)


func _net_text(row: Dictionary) -> String:
	if not bool(_state.get("open", false)):
		return DASH
	return _signed_or_dash(row, "net_contribution", false, true)


func _signed_or_dash(
	row: Dictionary, key: String, negative: bool, signed: bool = false
) -> String:
	if not bool(_state.get("open", false)):
		return DASH
	var value = _number_or_null(row.get(key, null))
	if value == null:
		return DASH
	var amount := float(value)
	if not signed:
		if negative:
			amount = -absf(amount)
		else:
			amount = absf(amount)
	return _fmt_amount(amount)


func _cell_total(row: Dictionary) -> int:
	var cells_value = row.get("cells", {})
	if not (cells_value is Dictionary):
		return 0
	var total = (cells_value as Dictionary).get("total", null)
	if total is int or total is float:
		return maxi(_int_or_zero(total), 0)
	var cells: Dictionary = cells_value
	return maxi(
		_int_or_zero(cells.get("residential", 0))
			+ _int_or_zero(cells.get("commercial", 0))
			+ _int_or_zero(cells.get("industrial", 0))
			+ _int_or_zero(cells.get("park", 0)),
		0
	)


func _fmt_amount(value: float) -> String:
	if not is_finite(value):
		return DASH
	if absf(value - roundf(value)) <= 0.0005:
		var whole := int(roundf(value))
		if whole > 0:
			return "+" + _fmt_int(whole)
		return _fmt_int(whole)
	var text := _fmt_float(value, 1)
	if value > 0.0 and not text.begins_with("-"):
		return "+" + text
	return text


func _int_or_zero(value) -> int:
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(value)
	if value is String and value.is_valid_int():
		return int(value)
	return 0


func _number_or_null(value) -> Variant:
	if value == null:
		return null
	if value is int:
		return float(value)
	if value is float and is_finite(value):
		return value
	if value is String and value.is_valid_float():
		return float(value)
	return null


func _fmt_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _fmt_float(value: float, decimals: int = 0) -> String:
	if _i18n != null:
		return _i18n.format_float(value, decimals)
	return ("%." + str(decimals) + "f") % value


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n != null:
		return _i18n.t(key, params)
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
