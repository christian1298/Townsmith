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
## a pad press expands the row to its top contributors.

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

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const HEADER_COLOR := Color(0.7, 0.76, 0.85)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const INCOME_COLOR := Color(0.62, 0.86, 0.66)
const EXPENSE_COLOR := Color(0.94, 0.72, 0.62)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

var _i18n
var _title: Label
var _period: Label
var _income_header: Label
var _expense_header: Label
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


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "BudgetTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_period = Label.new()
	_period.name = "BudgetPeriod"
	_period.add_theme_font_size_override("font_size", 12)
	_period.add_theme_color_override("font_color", DETAIL_COLOR)
	_period.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_period.focus_mode = Control.FOCUS_NONE
	add_child(_period)

	_income_header = _make_header("BudgetIncomeHeader")
	_expense_header = _make_header("BudgetExpenseHeader")

	# Blocks are built once for every category; only their parent order differs
	# between the income and expense groups.
	_add_rows(ALL_ROW_KEYS)
	add_child(_income_header)
	for key in CATEGORY_INCOME:
		add_child(_row_blocks[key]["block"])
	for key in ZONE_KEYS:
		add_child(_row_blocks[key]["block"])
	add_child(_expense_header)
	for key in CATEGORY_EXPENSE:
		add_child(_row_blocks[key]["block"])

	_total = Label.new()
	_total.name = "BudgetTotal"
	_total.add_theme_font_size_override("font_size", 13)
	_total.add_theme_color_override("font_color", TEXT_COLOR)
	_total.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_total.focus_mode = Control.FOCUS_NONE
	add_child(_total)

	_hint = Label.new()
	_hint.name = "BudgetHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.add_theme_color_override("font_color", DETAIL_COLOR)
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	add_child(_hint)

	for key in ALL_ROW_KEYS:
		_amounts[key] = null
		_contributors[key] = []
		_expanded[key] = false
		_a11y_names[key] = ""
		_a11y_descriptions[key] = ""


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	_hint.text = _t("base.ui.budget.expand_hint", "Enter: show contributors")


## Rewrite every row from one `budget_breakdown()` payload. Returns the parsed
## state for the caller and the smoke.
func refresh(data: Dictionary) -> Dictionary:
	_refresh_titles()
	_open = bool(data.get("ok", false)) and bool(data.get("open", false))
	_period_values = {}
	_total_amount = null
	if not _open:
		_zones_available = false
		for key in ALL_ROW_KEYS:
			_amounts[key] = null
			_contributors[key] = []
		_refresh_period()
		_refresh_all_rows()
		return _state()
	var period = data.get("period", {})
	if period is Dictionary:
		_period_values = period
	_zones_available = bool(data.get("zones_available", false))
	var parsed: Dictionary = {}
	for line in data.get("lines", []):
		if not (line is Dictionary):
			continue
		var key := str(line.get("category", ""))
		if not CATEGORY_KEYS.has(key):
			continue
		var available := bool(line.get("available", false))
		var amount = line.get("amount", null)
		parsed[key] = {
			"amount": _number_or_null(amount) if available else null,
			"contributors": _parse_contributors(line.get("contributors", [])),
		}
	for key in ZONE_KEYS:
		parsed[key] = {
			"amount": _number_or_null(data.get(key, null)) if _zones_available else null,
			"contributors": [],
		}
	var total := 0.0
	var has_total := false
	for key in ALL_ROW_KEYS:
		var entry: Dictionary = parsed.get(key, {})
		var amount = entry.get("amount", null)
		_amounts[key] = amount
		_contributors[key] = entry.get("contributors", [])
		if amount != null and CATEGORY_KEYS.has(key):
			has_total = true
			total += float(amount) if CATEGORY_INCOME.has(key) else -float(amount)
	_total_amount = total if has_total else null
	_refresh_period()
	_refresh_all_rows()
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


func _make_header(node_name: String) -> Label:
	var header := Label.new()
	header.name = node_name
	header.add_theme_font_size_override("font_size", 12)
	header.add_theme_color_override("font_color", HEADER_COLOR)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.focus_mode = Control.FOCUS_NONE
	return header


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
		button.add_theme_font_size_override("font_size", 13)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("focus", _make_focus_ring())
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
			line.add_theme_font_size_override("font_size", 11)
			line.add_theme_color_override("font_color", DETAIL_COLOR)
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


func _make_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


func _refresh_titles() -> void:
	_title.text = _t("base.ui.budget.title", "Budget breakdown")
	_title.accessibility_name = _t("base.ui.budget.a11y.title", "Budget breakdown")
	_income_header.text = _t("base.ui.budget.section.income", "Income")
	_expense_header.text = _t("base.ui.budget.section.expenses", "Expenses")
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
	var marker := "▾" if expanded else "▸"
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
	button.add_theme_color_override(
		"font_color",
		EXPENSE_COLOR if CATEGORY_EXPENSE.has(key) and amount != null else (
			INCOME_COLOR if amount != null else DETAIL_COLOR
		)
	)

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
