extends VBoxContainer

## Expandable monthly budget breakdown for the F1 city dashboard.
##
## The section consumes one `budget_breakdown(seed)` payload from the bridge.
## That payload is derived from the treasury's own ledger categories: resident,
## business, and settlement tax; refunds; wages; building, utility, and civic
## service upkeep; loan service; and construction. The panel adds no category
## of its own and never runs a second simulation.
##
## A category the bridge marks `available=false` (construction and refunds have
## no monthly window in the ledger yet) renders as the explicit `—` state. A
## zero is only ever shown when the ledger actually reported zero.
##
## Layout is built once in `_init()`; `refresh()` rewrites text and visibility
## only, so the dashboard's 0.5 s cadence allocates no nodes. Each category row
## is a focusable button that reuses the build strip's gold focus ring; Enter or
## a pad press expands the row to its top contributors. A focusable Sort
## control cycles session-only presentation modes Default (canonical order),
## Name (localized label ascending, key tie), and Amount (absolute amount
## descending, unavailable last, key tie); Copy/Export stay canonical full-model
## TSV.

const Design = preload("res://ui_theme.gd")

const CATEGORY_INCOME := [
	"resident_tax",
	"business_tax",
	"settlement_tax",
	"refunds",
]
const CATEGORY_EXPENSE := [
	"wages",
	"building_upkeep",
	"utility_upkeep",
	"service_funding",
	"loan_service",
	"construction",
]
const CATEGORY_KEYS := [
	"resident_tax",
	"business_tax",
	"settlement_tax",
	"refunds",
	"wages",
	"building_upkeep",
	"utility_upkeep",
	"service_funding",
	"loan_service",
	"construction",
]
## Optional split of the resident and business totals by painted zone kind.
## These rows are a breakdown, never additional income, so they do not enter
## the signed total.
const ZONE_KEYS := [
	"zone_residential",
	"zone_commercial",
	"zone_industrial",
]
const ALL_ROW_KEYS := [
	"resident_tax",
	"business_tax",
	"settlement_tax",
	"refunds",
	"wages",
	"building_upkeep",
	"utility_upkeep",
	"service_funding",
	"loan_service",
	"construction",
	"zone_residential",
	"zone_commercial",
	"zone_industrial",
]
const MAX_CONTRIBUTORS := 3
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_LIMIT := 160
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "budget_breakdown.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const SORT_DEFAULT := "default"
const SORT_NAME := "name"
const SORT_AMOUNT := "amount"
const SORT_ORDER: Array[String] = [SORT_DEFAULT, SORT_NAME, SORT_AMOUNT]
const SORT_KEYS := {
	"default": "base.ui.budget.sort.default",
	"name": "base.ui.budget.sort.name",
	"amount": "base.ui.budget.sort.amount",
}
const SORT_FALLBACKS := {
	"default": "Default",
	"name": "Name",
	"amount": "Amount",
}
const EXPORT_ROW_ORDER := [
	"resident_tax",
	"business_tax",
	"settlement_tax",
	"refunds",
	"zone_residential",
	"zone_commercial",
	"zone_industrial",
	"wages",
	"building_upkeep",
	"utility_upkeep",
	"service_funding",
	"loan_service",
	"construction",
]

var _i18n
var _title: Label
var _period: Label
var _rows_box: VBoxContainer
var _income_header: Label
var _expense_header: Label
var _sort_button: Button
var _sort_mode := SORT_DEFAULT
var _total: Label
var _hint: Label
var _rows: Array[Button] = []
var _row_blocks: Dictionary = {}
var _amounts: Dictionary = {}
var _contributors: Dictionary = {}
var _expanded: Dictionary = {}
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _period_values: Dictionary = {}
var _open := false
var _zones_available := false
var _total_amount: Variant = null
var _has_model := false
var _reasons: Dictionary = {}
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
var _live: Label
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
	_title.name = "BudgetTitle"
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_title, "font_color", "text")
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_period = Label.new()
	_period.name = "BudgetPeriod"
	_period.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_period, "font_color", "text_muted")
	_period.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_period.focus_mode = Control.FOCUS_NONE
	add_child(_period)

	_income_header = _make_header("BudgetIncomeHeader")
	_expense_header = _make_header("BudgetExpenseHeader")

	# Blocks are built once for every category; only their parent order differs
	# between the income and expense groups, or the flat sorted views.
	_add_rows(ALL_ROW_KEYS)
	_rows_box = VBoxContainer.new()
	_rows_box.name = "BudgetRows"
	_rows_box.add_theme_constant_override("separation", 3)
	add_child(_rows_box)
	_rows_box.add_child(_income_header)
	for key in CATEGORY_INCOME:
		_rows_box.add_child(_row_blocks[key]["block"])
	for key in ZONE_KEYS:
		_rows_box.add_child(_row_blocks[key]["block"])
	_rows_box.add_child(_expense_header)
	for key in CATEGORY_EXPENSE:
		_rows_box.add_child(_row_blocks[key]["block"])

	_total = Label.new()
	_total.name = "BudgetTotal"
	_total.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_total, "font_color", "text")
	_total.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_total.focus_mode = Control.FOCUS_NONE
	add_child(_total)

	_sort_button = _make_action_button("Sort: Default", "BudgetSort")
	_sort_button.pressed.connect(_on_sort_pressed)
	add_child(_sort_button)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "BudgetActions"
	_action_bar.add_theme_constant_override("separation", 6)
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "BudgetCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "BudgetExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "BudgetStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_status, "font_color", "success")
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_hint = Label.new()
	_hint.name = "BudgetHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_hint, "font_color", "text_muted")
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	add_child(_hint)

	_live = Label.new()
	_live.name = "BudgetLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	for key in ALL_ROW_KEYS:
		_amounts[key] = null
		_contributors[key] = []
		_expanded[key] = false
		_a11y_names[key] = ""
		_a11y_descriptions[key] = ""
		_reasons[key] = ""
	# Numeric rows, period, totals, contributor lines, and status stay
	# explicitly LTR while the section mirrors as a unit (docs/16 §11c).
	for label in [_period, _total, _status, _live]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for button in _rows:
		button.text_direction = Control.TEXT_DIRECTION_LTR
		var contributors: VBoxContainer = _row_blocks[str(button.get_meta("budget_key"))]["contributors"]
		for child in contributors.get_children():
			if child is Control:
				(child as Control).text_direction = Control.TEXT_DIRECTION_LTR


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
	_hint.text = _t("base.ui.budget.expand_hint", "Enter: show contributors")
	_apply_display_order()


## Rewrite every row from one `budget_breakdown()` payload. Returns the parsed
## state for the caller and the smoke.
func refresh(data: Dictionary) -> Dictionary:
	var was_open := _open
	_open = bool(data.get("ok", false)) and bool(data.get("open", false))
	# Session-only sort: closing the ledger or opening the section starts at
	# the canonical Default order; opens are reset by the dashboard toggle too.
	if not _open or not was_open:
		_sort_mode = SORT_DEFAULT
	_refresh_titles()
	_period_values = {}
	_total_amount = null
	if not _open:
		_zones_available = false
		_has_model = false
		_period_values = {}
		for key in ALL_ROW_KEYS:
			_amounts[key] = null
			_contributors[key] = []
			_reasons[key] = ""
		_refresh_period()
		_refresh_all_rows()
		_apply_display_order()
		return _state()
	var period = data.get("period", {})
	if period is Dictionary:
		_period_values = period
	_zones_available = bool(data.get("zones_available", false))
	var parsed: Dictionary = {}
	var modeled := 0
	for line in data.get("lines", []):
		if not (line is Dictionary):
			continue
		var key := str(line.get("category", ""))
		if not CATEGORY_KEYS.has(key):
			continue
		var available := bool(line.get("available", false))
		var amount = line.get("amount", null)
		var reason := str(line.get("reason", "")).strip_edges()
		parsed[key] = {
			"amount": _number_or_null(amount) if available else null,
			"contributors": _parse_contributors(line.get("contributors", [])),
			"reason": reason,
		}
		modeled += 1
	var zone_reason := str(data.get("zone_reason", "")).strip_edges()
	for key in ZONE_KEYS:
		var zone_amount = _number_or_null(data.get(key, null)) if _zones_available else null
		parsed[key] = {
			"amount": zone_amount,
			"contributors": [],
			"reason": zone_reason,
		}
		if zone_amount != null:
			modeled += 1
	_has_model = modeled > 0
	var total := 0.0
	var has_total := false
	for key in ALL_ROW_KEYS:
		var entry: Dictionary = parsed.get(key, {})
		var amount = entry.get("amount", null)
		_amounts[key] = amount
		_contributors[key] = entry.get("contributors", [])
		_reasons[key] = str(entry.get("reason", ""))
		if amount != null and CATEGORY_KEYS.has(key):
			has_total = true
			total += float(amount) if CATEGORY_INCOME.has(key) else -float(amount)
	_total_amount = total if has_total else null
	_refresh_period()
	_refresh_all_rows()
	_apply_display_order()
	return _state()


func row_text(key: String) -> String:
	var block: Dictionary = _row_blocks.get(key, {})
	if block.is_empty():
		return ""
	return str((block["button"] as Button).text)


func row_a11y_name(key: String) -> String:
	return str(_a11y_names.get(key, ""))


func row_a11y_description(key: String) -> String:
	return str(_a11y_descriptions.get(key, ""))


func is_expanded(key: String) -> bool:
	return bool(_expanded.get(key, false))


func toggle(key: String) -> bool:
	if not _row_blocks.has(key):
		return false
	var expanding := not bool(_expanded[key])
	if expanding:
		# Accordion: keep at most one expanded row, so the dashboard panel
		# stays inside its fixed height when contributors appear.
		for other in ALL_ROW_KEYS:
			if other != key and bool(_expanded[other]):
				_expanded[other] = false
				_refresh_row(other)
	_expanded[key] = expanding
	_refresh_row(key)
	_refresh_hint()
	return expanding


## Text of every visible contributor row (empty when collapsed or absent).
func contributor_texts(key: String) -> PackedStringArray:
	var texts: PackedStringArray = []
	var block: Dictionary = _row_blocks.get(key, {})
	if block.is_empty() or not bool(_expanded.get(key, false)):
		return texts
	var container: VBoxContainer = block["contributors"]
	for child in container.get_children():
		var label := child as Label
		if label != null and label.visible and not label.text.is_empty():
			texts.append(label.text)
	return texts


func period_text() -> String:
	return _period.text


func total_text() -> String:
	return _total.text


func is_open() -> bool:
	return _open


func income_count() -> int:
	return CATEGORY_INCOME.size()


func expense_count() -> int:
	return CATEGORY_EXPENSE.size()


func rows() -> Array[Button]:
	return _rows.duplicate()


func focus_first() -> bool:
	if _rows.is_empty():
		return false
	_rows[0].grab_focus()
	return has_row_focus()


func focus_last() -> bool:
	if _rows.is_empty():
		return false
	_rows[_rows.size() - 1].grab_focus()
	return has_row_focus()


## Focus one budget category row by stable key (advisor action target). Does
## not expand or mutate any ledger value; returns false for an unknown key.
func focus_key(key: String) -> bool:
	for row in _rows:
		if str(row.get_meta("budget_key", "")) != key:
			continue
		if not row.is_visible_in_tree():
			return false
		row.grab_focus()
		return row.has_focus()
	return false


func has_row_focus() -> bool:
	for row in _rows:
		if row.has_focus():
			return true
	return false


func focused_index() -> int:
	for index in _rows.size():
		if _rows[index].has_focus():
			return index
	return -1


func move_focus(step: int) -> int:
	if _rows.is_empty():
		return -1
	var index := focused_index()
	if index < 0:
		index = 0 if step >= 0 else _rows.size() - 1
	else:
		index = posmod(index + step, _rows.size())
	_rows[index].grab_focus()
	return index


## Handle the four pad actions the section owns. The host closes the dashboard
## on `ui_cancel`; the section leaves it unhandled so the normal back gesture
## still works. Other pad actions fall through to the world build loop.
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
			"ui_right":
				return cycle_sort(1)
			"ui_accept":
				return cycle_sort(1)
			"ui_up":
				return focus_last()
			"ui_down":
				return focus_copy()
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
			toggle(str(_rows[index].get_meta("budget_key")))
			return true
	return false


## Keyboard path for focused Sort/Copy/Export controls and Ctrl+C. Row
## expansion keeps its existing Button/Enter/Space path; unknown keys fall
## through.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_budget()
		return true
	if has_sort_focus():
		if not shift and not ctrl:
			if code == KEY_LEFT:
				cycle_sort(-1)
				return true
			if code == KEY_RIGHT or code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
				cycle_sort(1)
				return true
		return false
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


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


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
	return _sort_button != null and _sort_button.has_focus()


func focus_sort_available() -> bool:
	return _sort_button != null and _sort_button.is_visible_in_tree() \
		and not _sort_button.disabled


func focus_sort() -> bool:
	if not focus_sort_available():
		return false
	_sort_button.grab_focus()
	return _sort_button.has_focus()


## Cycle the session-only presentation sort mode (Default -> Name -> Amount).
## Keeps focus on the sort control, preserves expanded rows/row focus by stable
## key, and announces politely. Never touches the bridge or an export.
func cycle_sort(step: int = 1) -> bool:
	if not _open or _sort_button == null:
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	var next := posmod(current + step, SORT_ORDER.size())
	_sort_mode = str(SORT_ORDER[next])
	_after_sort_change(true)
	return true


## Select a known deterministic sort mode directly. Unknown codes are refused;
## empty is Default. Session-only and never touches stores, saves, or exports.
func select_sort(mode: String, announce_change: bool = true) -> bool:
	if not _open or _sort_button == null:
		return false
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = SORT_DEFAULT
	if not SORT_ORDER.has(normalized):
		return false
	_sort_mode = normalized
	_after_sort_change(announce_change)
	return true


func set_sort_mode(mode: String, announce_change: bool = true) -> bool:
	return select_sort(mode, announce_change)


## Reset session sort to Default without touching focus unless the reorder
## moves a focused row (which stays focused by key). Used on dashboard toggle.
func reset_sort(announce_change: bool = false) -> void:
	_sort_mode = SORT_DEFAULT
	_apply_display_order()
	_refresh_sort_label()
	if announce_change and _open:
		_announce(_sort_announcement(), "sort")


func displayed_keys() -> Array:
	var keys: Array = []
	for row in _rows:
		keys.append(str(row.get_meta("budget_key", "")))
	return keys


func focused_action() -> String:
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


## Any budget-panel control owns focus (a category row or Sort/Copy/Export).
func has_control_focus() -> bool:
	return has_row_focus() or has_sort_focus() or has_action_focus()


func focus_copy() -> bool:
	if _copy_button == null or not _copy_button.is_visible_in_tree():
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not _export_button.is_visible_in_tree():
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
	var sort_name := _sort_button.accessibility_name if _sort_button != null else ""
	var sort_desc := _sort_button.accessibility_description if _sort_button != null else ""
	return {
		"title": _title.accessibility_name if _title != null else "",
		"copy": copy_name,
		"copy_desc": copy_desc,
		"export": export_name,
		"export_desc": export_desc,
		"sort": sort_name,
		"sort_desc": sort_desc,
		"sort_text": sort_text(),
		"sort_mode": _sort_mode,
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
		_t("base.ui.budget.export.column.section", "Section"),
		_t("base.ui.budget.export.column.key", "Key"),
		_t("base.ui.budget.export.column.kind", "Kind"),
		_t("base.ui.budget.export.column.amount", "Amount"),
		_t("base.ui.budget.export.column.state", "State"),
		_t("base.ui.budget.export.column.reason", "Reason"),
		_t("base.ui.budget.export.column.contributor_id", "Contributor ID"),
		_t("base.ui.budget.export.column.contributor", "Contributor"),
	]


## All modeled category, zone, and contributor rows in display order. Rows are
## exported whether the UI row is expanded or collapsed; contributors retain
## the payload's deterministic rank order.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_model:
		return rows
	for key in EXPORT_ROW_ORDER:
		var amount = _amounts.get(key, null)
		var is_zone := ZONE_KEYS.has(key)
		var kind_key := (
			"base.ui.budget.export.kind.zone" if is_zone else (
				"base.ui.budget.export.kind.income" if CATEGORY_INCOME.has(key)
				else "base.ui.budget.export.kind.expense"
			)
		)
		var kind_fallback := "Zone" if is_zone else (
			"Income" if CATEGORY_INCOME.has(key) else "Expense")
		var section_key := (
			"base.ui.budget.export.section.zone" if is_zone
			else "base.ui.budget.export.section.category"
		)
		var section_fallback := "Zone" if is_zone else "Category"
		var available := amount != null
		rows.append([
			_t(section_key, section_fallback),
			key,
			_t(kind_key, kind_fallback),
			_fmt_amount_or_dash(key, amount),
			_t(
				"base.ui.budget.export.state.available" if available
				else "base.ui.budget.export.state.unavailable",
				"Available" if available else "Unavailable"
			),
			"" if available else _reason_text(key),
			"",
			_category_name(key),
		])
		var contributor_list: Array = _contributors.get(key, [])
		for entry in contributor_list:
			if not (entry is Dictionary):
				continue
			var item: Dictionary = entry
			var item_amount := float(item.get("amount", 0.0))
			rows.append([
				_t("base.ui.budget.export.section.contributor", "Contributor"),
				key,
				_t(kind_key, kind_fallback),
				_fmt_amount(_signed_amount(key, item_amount)),
				_t("base.ui.budget.export.state.available", "Available"),
				"",
				str(int(item.get("id", 0))),
				_contributor_name(str(item.get("label", "?"))),
			])
	return rows


func contributor_row_count() -> int:
	var count := 0
	if not _has_model:
		return 0
	for key in EXPORT_ROW_ORDER:
		count += (_contributors.get(key, []) as Array).size()
	return count


func _export_summary_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	var period := _period.text
	lines.append(_t(
		"base.ui.budget.export.summary",
		"{title} — {period}",
		{"title": _title.text, "period": period}
	))
	lines.append(_total.text)
	var income_total = _sum_kind(CATEGORY_INCOME)
	var expense_total = _sum_kind(CATEGORY_EXPENSE)
	lines.append(_t(
		"base.ui.budget.export.totals",
		"Income: {income} · Expenses: {expenses}",
		{
			"income": _fmt_amount_or_dash("resident_tax", income_total),
			"expenses": _fmt_amount_or_dash("wages", expense_total),
		}
	))
	var income_names: PackedStringArray = PackedStringArray()
	for key in CATEGORY_INCOME:
		income_names.append(_category_name(key))
	lines.append(_t(
		"base.ui.budget.export.income_categories",
		"Income categories: {categories}",
		{"categories": " · ".join(income_names)}
	))
	var expense_names: PackedStringArray = PackedStringArray()
	for key in CATEGORY_EXPENSE:
		expense_names.append(_category_name(key))
	lines.append(_t(
		"base.ui.budget.export.expense_categories",
		"Expense categories: {categories}",
		{"categories": " · ".join(expense_names)}
	))
	if _zones_available:
		var zone_parts: PackedStringArray = PackedStringArray()
		for key in ZONE_KEYS:
			zone_parts.append("%s %s" % [
				_category_name(key),
				_fmt_amount_or_dash(key, _amounts.get(key, null)),
			])
		lines.append(_t(
			"base.ui.budget.export.zones",
			"Zones: {zones}",
			{"zones": " · ".join(zone_parts)}
		))
	var unavailable: PackedStringArray = PackedStringArray()
	for key in EXPORT_ROW_ORDER:
		if _amounts.get(key, null) != null:
			continue
		unavailable.append(_t(
			"base.ui.budget.export.unavailable_item",
			"{name} — {reason}",
			{"name": _category_name(key), "reason": _reason_text(key)}
		))
	if not unavailable.is_empty():
		lines.append(_t(
			"base.ui.budget.export.unavailable",
			"Unavailable: {items}",
			{"items": " · ".join(unavailable)}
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
	if not _has_model:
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
	if not _has_model:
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


## Record the modeled breakdown as TSV in the clipboard (headless reports the
## unavailable clipboard instead of pretending it wrote). Empty/unavailable
## models refuse with explicit status and no text.
func copy_budget() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable" if not _has_model and not _open else "empty",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"contributors": 0,
		"filtered": false,
		"reason": "",
	}
	if not _has_model:
		var missing_status := "unavailable" if not _open else "empty"
		result["status"] = missing_status
		result["reason"] = "closed" if not _open else "empty"
		_last_copy_result = result
		var missing_msg: String = _t(
			"base.ui.budget.copy_empty" if missing_status == "empty"
			else "base.ui.budget.copy_unavailable",
			"No budget rows to copy." if missing_status == "empty"
			else "Budget unavailable; nothing to copy."
		)
		_set_status(missing_msg)
		_announce(missing_msg, "copy")
		return result
	var text := export_text()
	var rows := export_rows().size()
	result["ok"] = true
	result["rows"] = rows
	result["contributors"] = contributor_row_count()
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
			"base.ui.budget.copied",
			"Copied {rows} budget rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.budget.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} budget rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled breakdown (category, zone, and contributor rows)
## as deterministic TSV. Writes through a `.tmp` sibling plus rename so a
## partial file never appears under the final name. Empty/unavailable/oversized
## models refuse before any filesystem write. `path` overrides the default
## `user://exports/budget_breakdown.tsv`.
func export_budget(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"contributors": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	if not _has_model:
		var missing_status := "unavailable" if not _open else "empty"
		result["status"] = missing_status
		result["error"] = "closed" if not _open else "empty"
		_last_export_result = result
		var missing_msg: String = _t(
			"base.ui.budget.export_empty" if missing_status == "empty"
			else "base.ui.budget.export_unavailable",
			"No budget rows to export." if missing_status == "empty"
			else "Budget unavailable; nothing to export."
		)
		_set_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	result["contributors"] = contributor_row_count()
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		var large_msg := _t(
			"base.ui.budget.export_too_large",
			"Budget breakdown too large to export."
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
			"base.ui.budget.export_failed",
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
		"base.ui.budget.exported",
		"Exported {rows} budget rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	copy_budget()


func _on_export_pressed() -> void:
	export_budget()


func _on_sort_pressed() -> void:
	if _sort_button != null and not _sort_button.has_focus():
		_sort_button.grab_focus()
	cycle_sort(1)


func _after_sort_change(announce_change: bool) -> void:
	_apply_display_order()
	_refresh_sort_label()
	if announce_change:
		_announce(_sort_announcement(), "sort")


func _switch_action(step: int) -> void:
	var actions: Array = [_copy_button, _export_button, _sort_button]
	var index := 0
	for i in actions.size():
		var control = actions[i]
		if control != null and (control as Control).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	var target = actions[next]
	if target != null:
		(target as Control).grab_focus()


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
			"base.ui.budget.a11y.live",
			"Budget breakdown announcements"), A11Y_NAME_LIMIT)
		_live.accessibility_description = message
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _sum_kind(keys: Array) -> Variant:
	var total := 0.0
	var has_any := false
	for key in keys:
		var amount = _amounts.get(key, null)
		if amount == null:
			continue
		has_any = true
		total += _signed_amount(key, float(amount))
	return total if has_any else null


func _fmt_amount_or_dash(key: String, amount) -> String:
	if amount == null:
		return "—"
	return _fmt_amount(_signed_amount(key, float(amount)))


func _reason_text(key: String) -> String:
	var reason := str(_reasons.get(key, "")).strip_edges()
	if not reason.is_empty():
		return reason
	if ZONE_KEYS.has(key):
		return _t(
			"base.ui.budget.export.reason.zone",
			"no painted zone mix"
		)
	return _t(
		"base.ui.budget.export.reason.category",
		"no monthly ledger window"
	)


func _make_header(node_name: String) -> Label:
	var header := Label.new()
	header.name = node_name
	header.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(header, "font_color", "text_muted")
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.focus_mode = Control.FOCUS_NONE
	return header


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "budget_action", _render_action_button.bind(button))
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


func _add_rows(keys: Array) -> void:
	for key in keys:
		var block := VBoxContainer.new()
		block.name = "%sBlock" % key.capitalize()
		block.add_theme_constant_override("separation", 1)

		var button := Button.new()
		button.name = "%sRow" % key.capitalize()
		button.focus_mode = Control.FOCUS_ALL
		button.flat = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.custom_minimum_size = Vector2(0.0, 22.0)
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		Design.set_color_role(button, "font_color", "text")
		Design.set_color_role(button, "font_focus_color", "text")
		Design.set_color_role(button, "font_hover_color", "text")
		_apply_row_chrome(button)
		button.set_meta("budget_key", key)
		button.pressed.connect(_on_row_pressed.bind(key))
		block.add_child(button)

		var contributors := VBoxContainer.new()
		contributors.name = "%sContributors" % key.capitalize()
		contributors.add_theme_constant_override("separation", 1)
		contributors.visible = false
		contributors.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for _index in MAX_CONTRIBUTORS:
			var line := Label.new()
			line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			line.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
			Design.set_color_role(line, "font_color", "text_muted")
			line.mouse_filter = Control.MOUSE_FILTER_IGNORE
			line.focus_mode = Control.FOCUS_NONE
			line.visible = false
			contributors.add_child(line)
		block.add_child(contributors)

		_rows.append(button)
		_row_blocks[key] = {"block": block, "button": button, "contributors": contributors}


func _on_row_pressed(key: String) -> void:
	var block: Dictionary = _row_blocks.get(key, {})
	if block.is_empty():
		return
	(block["button"] as Button).grab_focus()
	toggle(key)


func _wire_focus_ring() -> void:
	for index in _rows.size():
		var previous := _rows[(index - 1 + _rows.size()) % _rows.size()]
		var next := _rows[(index + 1) % _rows.size()]
		_rows[index].focus_neighbor_top = previous.get_path()
		_rows[index].focus_neighbor_bottom = next.get_path()
	if _copy_button != null and _export_button != null and not _rows.is_empty():
		_copy_button.focus_neighbor_left = _export_button.get_path()
		_copy_button.focus_neighbor_right = _export_button.get_path()
		_export_button.focus_neighbor_left = _copy_button.get_path()
		_export_button.focus_neighbor_right = _copy_button.get_path()
		_copy_button.focus_neighbor_top = _rows[_rows.size() - 1].get_path()
		_export_button.focus_neighbor_top = _rows[_rows.size() - 1].get_path()
		_copy_button.focus_neighbor_bottom = _rows[0].get_path()
		_export_button.focus_neighbor_bottom = _rows[0].get_path()
	if _sort_button != null and _copy_button != null and not _rows.is_empty():
		_sort_button.focus_neighbor_top = _rows[_rows.size() - 1].get_path()
		_sort_button.focus_neighbor_bottom = _copy_button.get_path()
		_sort_button.focus_neighbor_left = _sort_button.get_path()
		_sort_button.focus_neighbor_right = _sort_button.get_path()


## Shared chrome for the flat category rows: transparent resting row, hover
## and selected tints, and the 2 px focus ring.
func _apply_row_chrome(button: Button) -> void:
	Design.set_style_role(button, "normal", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
	Design.set_style_role(button, "hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(button, "pressed", func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED))
	Design.set_style_role(button, "focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))


func _refresh_titles() -> void:
	_title.text = _t("base.ui.budget.title", "Budget breakdown")
	_title.accessibility_name = _t("base.ui.budget.a11y.title", "Budget breakdown")
	_income_header.text = _t("base.ui.budget.section.income", "Income")
	_expense_header.text = _t("base.ui.budget.section.expenses", "Expenses")
	_refresh_sort_label()
	if _copy_button != null:
		_copy_button.text = _t("base.ui.budget.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(_t(
			"base.ui.budget.copy_desc",
			"Copy the monthly budget breakdown as TSV."), A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t("base.ui.budget.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(_t(
			"base.ui.budget.export_desc",
			"Save the monthly budget breakdown as a TSV file."), A11Y_DESCRIPTION_LIMIT)
	if _live != null:
		_live.accessibility_name = _clip(_t(
			"base.ui.budget.a11y.live",
			"Budget breakdown announcements"), A11Y_NAME_LIMIT)
		if _last_announcement.is_empty():
			_live.accessibility_description = _live.accessibility_name
	for key in ALL_ROW_KEYS:
		if _a11y_names.get(key, "") == "":
			_a11y_names[key] = _empty_a11y_name(key)
			_a11y_descriptions[key] = ""


func _refresh_period() -> void:
	if not _open or _period_values.is_empty():
		_period.text = _t("base.ui.budget.period_unavailable", "This month · —")
		return
	var days := int(_period_values.get("month_days", 0))
	var day := int(_period_values.get("day_of_month", 0))
	if days <= 0 or day <= 0:
		_period.text = _t("base.ui.budget.period_unavailable", "This month · —")
		return
	_period.text = _t(
		"base.ui.budget.period",
		"This month · day {day} of {days}",
		{"day": _fmt_int(day), "days": _fmt_int(days)}
	)


func _refresh_all_rows() -> void:
	for key in ALL_ROW_KEYS:
		_refresh_row(key)
	_refresh_total()
	_refresh_hint()


func _refresh_hint() -> void:
	var any_expanded := false
	for key in ALL_ROW_KEYS:
		if bool(_expanded[key]):
			any_expanded = true
	_hint.text = _t(
		"base.ui.budget.collapse_hint" if any_expanded else "base.ui.budget.expand_hint",
		"Enter: hide contributors" if any_expanded else "Enter: show contributors"
	)


func _refresh_row(key: String) -> void:
	var block: Dictionary = _row_blocks[key]
	var button: Button = block["button"]
	var name := _category_name(key)
	var amount = _amounts.get(key, null)
	var expanded := bool(_expanded.get(key, false))
	var contributor_list: Array = _contributors.get(key, [])
	var marker := "▾" if expanded else ("◂" if is_layout_rtl() else "▸")
	var amount_text := "—"
	var body := ""
	if amount == null:
		amount_text = "—"
		body = _t(
			"base.ui.budget.row_unavailable",
			"{name}: {amount}",
			{"name": name, "amount": amount_text}
		)
	else:
		var signed := _signed_amount(key, float(amount))
		amount_text = _fmt_amount(signed)
		body = _t(
			"base.ui.budget.row",
			"{name}: {amount}",
			{"name": name, "amount": amount_text}
		)
	button.text = "%s %s" % [marker, body]
	var row_role := "text_muted"
	if amount != null:
		row_role = "danger" if CATEGORY_EXPENSE.has(key) else "success"
	Design.set_color_role(button, "font_color", row_role)

	var container: VBoxContainer = block["contributors"]
	container.visible = expanded
	var labels := container.get_children()
	for index in labels.size():
		var label := labels[index] as Label
		label.visible = false
		label.text = ""
	if expanded:
		if contributor_list.is_empty():
			if not labels.is_empty():
				var empty := labels[0] as Label
				empty.text = _t("base.ui.budget.contributor_none", "No contributor detail.")
				empty.visible = true
		else:
			var sign_key := key
			for index in mini(contributor_list.size(), labels.size()):
				var entry: Dictionary = contributor_list[index]
				var label := labels[index] as Label
				var label_token := str(entry.get("label", "?"))
				label.text = _t(
					"base.ui.budget.contributor",
					"{label} #{id} · {amount}",
					{
						"label": _contributor_name(label_token),
						"id": _fmt_int(int(entry.get("id", 0))),
						"amount": _fmt_amount(_signed_amount(sign_key, float(entry.get("amount", 0.0)))),
					}
				)
				label.visible = true

	var period_phrase := _a11y_period()
	var signed_text := amount_text
	var name_text: String
	if amount == null:
		name_text = _t(
			"base.ui.budget.a11y.row_unavailable",
			"{name}: not available, {period}",
			{"name": name, "period": period_phrase}
		)
	else:
		name_text = _t(
			"base.ui.budget.a11y.row",
			"{name}: {amount}, {period}",
			{"name": name, "amount": signed_text, "period": period_phrase}
		)
	var detail_text := _contributor_summary(contributor_list) if expanded else _t(
		"base.ui.budget.a11y.collapsed",
		"Enter to show contributors."
	)
	_a11y_names[key] = _clip(name_text, A11Y_NAME_LIMIT)
	_a11y_descriptions[key] = _clip(detail_text, A11Y_DESCRIPTION_LIMIT)
	button.accessibility_name = _a11y_names[key]
	button.accessibility_description = _a11y_descriptions[key]


func _refresh_total() -> void:
	if _total_amount == null:
		_total.text = _t("base.ui.budget.total_unavailable", "Total: —")
		_total.accessibility_name = _t(
			"base.ui.budget.a11y.total_unavailable",
			"Total: not available, {period}",
			{"period": _a11y_period()}
		)
		return
	var signed := float(_total_amount)
	_total.text = _t(
		"base.ui.budget.total",
		"Total: {amount}",
		{"amount": _fmt_amount(signed)}
	)
	_total.accessibility_name = _t(
		"base.ui.budget.a11y.total",
		"Total: {amount}, {period}",
		{"amount": _fmt_amount(signed), "period": _a11y_period()}
	)


func _apply_display_order() -> void:
	if _rows_box == null:
		return
	var focused_key := _focused_row_key()
	var ordered := _ordered_keys()
	var default_layout := _sort_mode == SORT_DEFAULT
	var desired: Array = []
	if default_layout:
		desired.append(_income_header)
		for key in CATEGORY_INCOME:
			desired.append(_row_blocks[key]["block"])
		for key in ZONE_KEYS:
			desired.append(_row_blocks[key]["block"])
		desired.append(_expense_header)
		for key in CATEGORY_EXPENSE:
			desired.append(_row_blocks[key]["block"])
	else:
		for key in ordered:
			desired.append(_row_blocks[key]["block"])
	_income_header.visible = default_layout
	_expense_header.visible = default_layout
	for index in desired.size():
		_rows_box.move_child(desired[index], index)
	_rows.clear()
	for key in ordered:
		_rows.append(_row_blocks[key]["button"] as Button)
	if is_inside_tree():
		_wire_focus_ring()
	if not focused_key.is_empty():
		if _row_blocks.has(focused_key):
			(_row_blocks[focused_key]["button"] as Button).grab_focus()
		elif not _rows.is_empty():
			_rows[0].grab_focus()


func _ordered_keys() -> Array:
	if _sort_mode == SORT_DEFAULT:
		return ALL_ROW_KEYS.duplicate()
	var keys: Array = ALL_ROW_KEYS.duplicate()
	keys.sort_custom(_sort_key_less)
	return keys


## Deterministic non-Default ordering:
##   Name   - localized row label ascending (case-insensitive), row key tie.
##   Amount - absolute monthly amount descending; unavailable rows last;
##            row key ascending tie.
func _sort_key_less(a, b) -> bool:
	var key_a := str(a)
	var key_b := str(b)
	if _sort_mode == SORT_NAME:
		var name_a := _category_name(key_a).strip_edges().to_lower()
		var name_b := _category_name(key_b).strip_edges().to_lower()
		if name_a != name_b:
			return name_a < name_b
		return key_a < key_b
	if _sort_mode == SORT_AMOUNT:
		var amount_a = _amounts.get(key_a, null)
		var amount_b = _amounts.get(key_b, null)
		var valid_a: bool = amount_a != null
		var valid_b: bool = amount_b != null
		if valid_a != valid_b:
			return valid_a
		if valid_a:
			var abs_a := absf(float(amount_a))
			var abs_b := absf(float(amount_b))
			if abs_a != abs_b:
				return abs_a > abs_b
		return key_a < key_b
	return key_a < key_b


func _sort_mode_text(mode: String) -> String:
	if SORT_KEYS.has(mode):
		return _t(
			str(SORT_KEYS[mode]),
			str(SORT_FALLBACKS.get(mode, "Default"))
		)
	return _t("base.ui.budget.sort.default", "Default")


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var mode_text := _sort_mode_text(_sort_mode)
	var label := _t(
		"base.ui.budget.sort.label",
		"Sort: {mode}",
		{"mode": mode_text}
	)
	_sort_button.text = _clip(label, A11Y_NAME_LIMIT)
	_sort_button.accessibility_name = _clip(
		_t(
			"base.ui.budget.sort.a11y_name",
			"Sort budget rows: {mode}",
			{"mode": mode_text}
		),
		A11Y_NAME_LIMIT
	)
	_sort_button.accessibility_description = _clip(
		_t(
			"base.ui.budget.sort.desc",
			"Press Enter, Space, A, Left, or Right to change the row sort order."
		),
		A11Y_DESCRIPTION_LIMIT
	)


func _sort_announcement() -> String:
	var mode_text := _sort_mode_text(_sort_mode)
	if _rows.is_empty():
		return _t(
			"base.ui.budget.sort.announce_empty",
			"Sorted by {mode}. No rows.",
			{"mode": mode_text}
		)
	return _t(
		"base.ui.budget.sort.announce",
		"Sorted by {mode}. {count} rows.",
		{"mode": mode_text, "count": _fmt_int(_rows.size())}
	)


func _focused_row_key() -> String:
	for row in _rows:
		if row.has_focus():
			return str(row.get_meta("budget_key", ""))
	return ""


func _state() -> Dictionary:
	var amounts: Dictionary = {}
	for key in ALL_ROW_KEYS:
		amounts[key] = _amounts.get(key, null)
	return {
		"ok": true,
		"open": _open,
		"amounts": amounts,
		"total": _total_amount,
		"period": _period.text,
		"sort": _sort_mode,
	}


func _signed_amount(key: String, amount: float) -> float:
	if CATEGORY_EXPENSE.has(key):
		return -absf(amount)
	return absf(amount)


func _fmt_amount(value: float) -> String:
	if not is_finite(value):
		return "—"
	if absf(value - roundf(value)) <= 0.0005:
		var whole := int(roundf(value))
		if whole > 0:
			return "+" + _fmt_int(whole)
		return _fmt_int(whole)
	var text := _fmt_float(value)
	if value > 0.0 and not text.begins_with("-"):
		return "+" + text
	return text


func _fmt_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _fmt_float(value: float) -> String:
	if _i18n != null:
		return _i18n.format_float(value, 1)
	return "%.1f" % value


func _category_name(key: String) -> String:
	return _t(
		"base.ui.budget.category.%s" % key,
		key.capitalize().replace("_", " ")
	)


func _contributor_name(token: String) -> String:
	return _t(
		"base.ui.budget.contributor.%s" % token,
		token.capitalize().replace("_", " ")
	)


func _a11y_period() -> String:
	var days := int(_period_values.get("month_days", 0))
	if not _open or days <= 0:
		return _t("base.ui.budget.a11y.period_unavailable", "this month, length unavailable")
	return _t(
		"base.ui.budget.a11y.period",
		"this month, {days} days",
		{"days": _fmt_int(days)}
	)


func _contributor_summary(contributor_list: Array) -> String:
	if contributor_list.is_empty():
		return _t("base.ui.budget.contributor_none", "No contributor detail.")
	var parts: PackedStringArray = []
	for entry in contributor_list:
		var item: Dictionary = entry
		parts.append(_t(
			"base.ui.budget.contributor",
			"{label} #{id} · {amount}",
			{
				"label": _contributor_name(str(item.get("label", "?"))),
				"id": _fmt_int(int(item.get("id", 0))),
				"amount": _fmt_amount(float(item.get("amount", 0.0))),
			}
		))
	return " · ".join(parts)


func _empty_a11y_name(key: String) -> String:
	return _category_name(key)


func _parse_contributors(source) -> Array:
	var parsed: Array = []
	if not (source is Array):
		return parsed
	for entry in source:
		if not (entry is Dictionary):
			continue
		var amount = _number_or_null(entry.get("amount", null))
		if amount == null:
			continue
		parsed.append({
			"id": int(entry.get("id", 0)),
			"label": str(entry.get("label", "?")),
			"amount": amount,
		})
	return parsed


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
