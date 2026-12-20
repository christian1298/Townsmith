extends VBoxContainer

## Read-only "Resources & production" section for the F1 city dashboard.
##
## Consumes one deterministic `production_state(seed)` payload from the bridge:
## global stockpile rows (wood, food, hides, construction materials) and a
## bounded per-site list (12 rows sorted by placement id) with a stable
## overflow count. The bridge aggregates the existing industry, placement,
## construction, population, utility, and waste stores; this section only
## formats them and never runs simulation or writes a store or save.
##
## Missing or closed data renders `—` with a localized reason, never a
## fabricated zero. Stockpile and site rows are focusable buttons reusing the
## build strip's gold focus ring; Enter/pad A expands one row at a time and
## announces the change through a polite live region. Ordinary 0.5 s refreshes
## rewrite text only and add no nodes.
##
## A focusable search LineEdit and Clear action sit before the rows in the
## focus ring. The trimmed case-insensitive query filters only the exposed
## industry site rows (never the global stockpile summary rows) across raw
## payload keys/values and finalized localized row/detail fields; matching
## preserves deterministic order and happens before the 12-row cap. Site
## expansion is tracked by source identity so matching expanded rows keep
## their detail and a filtered-out focused row falls back to the search field.
## The payload's aggregate `overflow_sites` count is never searched or folded
## into filtered counts; active-filter copy states both the capped listed
## matches and the unlisted aggregate honestly. Empty/closed/unavailable states
## stay distinct from a localized no-match state, and filtering never touches a
## bridge store, save, or checksum.

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const DASH := "—"
const STOCK_KEYS: Array[String] = ["wood", "food", "hides", "materials"]
const RESOURCE_KEYS: Array[String] = ["wood", "food", "hides"]
const MAX_SITE_ROWS := 12
const SORT_DEFAULT := "default"
const SORT_NAME := "name"
const SORT_OUTPUT := "output"
const SORT_CONDITION := "condition"
const SORT_STATUS := "status"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_NAME, SORT_OUTPUT, SORT_CONDITION, SORT_STATUS,
]
const SITE_STATUS_ORDER: Array[String] = [
	"working", "stalled", "no_workers", "no_power", "missing",
]

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const HEADER_COLOR := Color(0.7, 0.76, 0.85)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const SURPLUS_COLOR := Color(0.62, 0.86, 0.66)
const DEFICIT_COLOR := Color(0.94, 0.72, 0.62)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

const STOCK_FALLBACK_NAMES := {
	"wood": "Wood",
	"food": "Food",
	"hides": "Hides",
	"materials": "Materials",
}
const STOCK_FALLBACK_UNITS := {
	"wood": "units",
	"food": "units",
	"hides": "units",
	"materials": "L",
}

var _i18n
var _title: Label
var _summary: Label
var _supplies: Label
var _waste: Label
var _filter_bar: HBoxContainer
var _search_edit: LineEdit
var _clear_button: Button
var _filter_status: Label
var _sort_button: Button
var _sort_status: Label
var _stock_header: Label
var _site_header: Label
var _reason: Label
var _overflow: Label
var _hint: Label
var _a11y: Label
var _stock_rows: Dictionary = {}
var _site_blocks: Array[Dictionary] = []
var _rows: Array[Button] = []
var _stock_data: Dictionary = {}
var _site_data: Array = []
var _site_data_orig: Array[int] = []
var _stock_expanded: Dictionary = {}
var _site_expanded: Dictionary = {}
var _filter_text := ""
var _sort_mode := SORT_DEFAULT
var _syncing_filter := false
var _state: Dictionary = {}
var _data: Dictionary = {}
var _visible_site_count := 0
var _last_reveal_instant := true
var _announce_count := 0
var _last_announcement := ""


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "ProductionTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "ProductionSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	_summary.add_theme_color_override("font_color", TEXT_COLOR)
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_reason = Label.new()
	_reason.name = "ProductionReason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reason.add_theme_font_size_override("font_size", 12)
	_reason.add_theme_color_override("font_color", DETAIL_COLOR)
	_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reason.focus_mode = Control.FOCUS_NONE
	_reason.visible = false
	add_child(_reason)

	_supplies = Label.new()
	_supplies.name = "ProductionSupplies"
	_supplies.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_supplies.add_theme_font_size_override("font_size", 12)
	_supplies.add_theme_color_override("font_color", DETAIL_COLOR)
	_supplies.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_supplies.focus_mode = Control.FOCUS_NONE
	add_child(_supplies)

	_waste = Label.new()
	_waste.name = "ProductionWaste"
	_waste.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_waste.add_theme_font_size_override("font_size", 12)
	_waste.add_theme_color_override("font_color", DETAIL_COLOR)
	_waste.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_waste.focus_mode = Control.FOCUS_NONE
	add_child(_waste)

	_filter_bar = HBoxContainer.new()
	_filter_bar.name = "ProductionFilterBar"
	_filter_bar.add_theme_constant_override("separation", 6)
	_filter_bar.visible = false
	add_child(_filter_bar)

	_search_edit = LineEdit.new()
	_search_edit.name = "ProductionSiteFilter"
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.custom_minimum_size = Vector2(0.0, 28.0)
	_search_edit.max_length = 64
	_search_edit.focus_mode = Control.FOCUS_ALL
	_search_edit.add_theme_font_size_override("font_size", 12)
	_search_edit.add_theme_color_override("font_color", TEXT_COLOR)
	_search_edit.add_theme_color_override("font_placeholder_color", DETAIL_COLOR)
	_search_edit.add_theme_stylebox_override("normal", _make_field_box(false))
	_search_edit.add_theme_stylebox_override("focus", _make_field_box(true))
	_search_edit.text_changed.connect(_on_search_text_changed)
	_search_edit.text_submitted.connect(_on_search_submitted)
	_filter_bar.add_child(_search_edit)

	_clear_button = Button.new()
	_clear_button.name = "ProductionSiteFilterClear"
	_clear_button.focus_mode = Control.FOCUS_ALL
	_clear_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_clear_button.custom_minimum_size = Vector2(0.0, 28.0)
	_clear_button.add_theme_font_size_override("font_size", 12)
	_clear_button.add_theme_color_override("font_color", TEXT_COLOR)
	_clear_button.add_theme_color_override("font_focus_color", TEXT_COLOR)
	_clear_button.add_theme_color_override("font_hover_color", TEXT_COLOR)
	_clear_button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
	_clear_button.add_theme_stylebox_override("normal", _make_button_box(false))
	_clear_button.add_theme_stylebox_override("hover", _make_button_box(false))
	_clear_button.add_theme_stylebox_override("pressed", _make_button_box(false))
	_clear_button.add_theme_stylebox_override("focus", _make_focus_ring())
	_clear_button.pressed.connect(_on_clear_pressed)
	_filter_bar.add_child(_clear_button)

	_sort_button = Button.new()
	_sort_button.name = "ProductionSiteSort"
	_sort_button.focus_mode = Control.FOCUS_ALL
	_sort_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_sort_button.custom_minimum_size = Vector2(0.0, 28.0)
	_sort_button.add_theme_font_size_override("font_size", 12)
	_sort_button.add_theme_color_override("font_color", TEXT_COLOR)
	_sort_button.add_theme_color_override("font_focus_color", TEXT_COLOR)
	_sort_button.add_theme_color_override("font_hover_color", TEXT_COLOR)
	_sort_button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
	_sort_button.add_theme_stylebox_override("normal", _make_button_box(false))
	_sort_button.add_theme_stylebox_override("hover", _make_button_box(false))
	_sort_button.add_theme_stylebox_override("pressed", _make_button_box(false))
	_sort_button.add_theme_stylebox_override("focus", _make_focus_ring())
	_sort_button.visible = false
	_sort_button.pressed.connect(_on_sort_pressed)
	_filter_bar.add_child(_sort_button)

	_filter_status = Label.new()
	_filter_status.name = "ProductionFilterStatus"
	_filter_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_status.add_theme_font_size_override("font_size", 11)
	_filter_status.add_theme_color_override("font_color", HEADER_COLOR)
	_filter_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_filter_status.focus_mode = Control.FOCUS_NONE
	_filter_status.visible = false
	add_child(_filter_status)

	_sort_status = Label.new()
	_sort_status.name = "ProductionSortStatus"
	_sort_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sort_status.add_theme_font_size_override("font_size", 11)
	_sort_status.add_theme_color_override("font_color", HEADER_COLOR)
	_sort_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sort_status.focus_mode = Control.FOCUS_NONE
	_sort_status.visible = false
	add_child(_sort_status)

	_stock_header = Label.new()
	_stock_header.name = "ProductionStockHeader"
	_stock_header.add_theme_font_size_override("font_size", 12)
	_stock_header.add_theme_color_override("font_color", HEADER_COLOR)
	_stock_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stock_header.focus_mode = Control.FOCUS_NONE
	add_child(_stock_header)

	for key in STOCK_KEYS:
		var block := VBoxContainer.new()
		block.name = "Stock%sBlock" % key.capitalize()
		block.add_theme_constant_override("separation", 1)
		add_child(block)

		var button := _make_row_button("Stock%sRow" % key.capitalize())
		button.set_meta("production_key", "stock:%s" % key)
		button.pressed.connect(_on_stock_pressed.bind(key))
		block.add_child(button)

		var detail := _make_detail_label("Stock%sDetail" % key.capitalize())
		detail.visible = false
		block.add_child(detail)

		_stock_rows[key] = {"block": block, "button": button, "detail": detail}
		_stock_expanded[key] = false

	_site_header = Label.new()
	_site_header.name = "ProductionSiteHeader"
	_site_header.add_theme_font_size_override("font_size", 12)
	_site_header.add_theme_color_override("font_color", HEADER_COLOR)
	_site_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_site_header.focus_mode = Control.FOCUS_NONE
	add_child(_site_header)

	for index in MAX_SITE_ROWS:
		var block := VBoxContainer.new()
		block.name = "Site%dBlock" % index
		block.add_theme_constant_override("separation", 1)
		block.visible = false
		add_child(block)

		var button := _make_row_button("Site%dRow" % index)
		button.set_meta("production_key", "site:%d" % index)
		button.pressed.connect(_on_site_pressed.bind(index))
		block.add_child(button)

		var detail := _make_detail_label("Site%dDetail" % index)
		detail.visible = false
		block.add_child(detail)

		var entry := {"block": block, "button": button, "detail": detail}
		_site_blocks.append(entry)
		_site_expanded[index] = false

	_overflow = Label.new()
	_overflow.name = "ProductionOverflow"
	_overflow.add_theme_font_size_override("font_size", 11)
	_overflow.add_theme_color_override("font_color", DETAIL_COLOR)
	_overflow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overflow.focus_mode = Control.FOCUS_NONE
	_overflow.visible = false
	add_child(_overflow)

	_hint = Label.new()
	_hint.name = "ProductionHint"
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.add_theme_color_override("font_color", DETAIL_COLOR)
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	add_child(_hint)

	_a11y = Label.new()
	_a11y.name = "ProductionA11y"
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_a11y)

	_refresh_titles()
	_apply_empty("")


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if not _state.is_empty():
		_render_state()


func reveal() -> void:
	modulate.a = 1.0
	_last_reveal_instant = true
	if _sort_mode != SORT_DEFAULT:
		_sort_mode = SORT_DEFAULT
		if not _state.is_empty():
			refresh(_data if _data is Dictionary else {})


func last_reveal_instant() -> bool:
	return _last_reveal_instant


## Rewrite the section from one `production_state(seed)` payload. Returns the
## normalized snapshot for callers and the smoke.
func refresh(data: Dictionary) -> Dictionary:
	var source: Dictionary = data if data is Dictionary else {}
	_data = source
	var ok := bool(source.get("ok", false))
	var open := ok and bool(source.get("open", false))
	var error_code := str(source.get("error_code", ""))
	if error_code.is_empty():
		error_code = str(source.get("code", ""))

	_stock_data = {}
	var stockpile_value = source.get("stockpile", [])
	var stockpile: Array = stockpile_value if stockpile_value is Array else []
	for row in stockpile:
		if row is Dictionary:
			var key := str((row as Dictionary).get("id", ""))
			if STOCK_KEYS.has(key):
				_stock_data[key] = row

	_site_data = []
	_site_data_orig = []
	var sites_array: Array = []
	var sites_value = source.get("sites", [])
	if sites_value is Array:
		for site in (sites_value as Array):
			if site is Dictionary:
				sites_array.append(site)

	var site_count := int(source.get("site_count", mini(sites_array.size(), MAX_SITE_ROWS))) if ok else 0
	var overflow := int(source.get("overflow_sites", maxi(0, sites_array.size() - MAX_SITE_ROWS)))
	if not ok or not open:
		overflow = 0
	else:
		overflow = maxi(0, overflow)
	var populated := ok and open and site_count > 0
	var query := _normalized_filter_text()
	var filter_active := not query.is_empty()
	var matched_pairs: Array = []
	if ok and open:
		for orig_index in sites_array.size():
			var site: Dictionary = sites_array[orig_index]
			if not filter_active or _site_matches(site, query):
				matched_pairs.append({"site": site, "orig": orig_index})
	var ordered_pairs := _sort_site_pairs(matched_pairs)
	var visible_orig: Dictionary = {}
	for pair in ordered_pairs:
		if _site_data.size() >= MAX_SITE_ROWS:
			break
		var pair_dict: Dictionary = pair
		_site_data.append(pair_dict["site"])
		var orig := int(pair_dict["orig"])
		_site_data_orig.append(orig)
		visible_orig[orig] = true
	var matched_count := matched_pairs.size()
	var shown := _site_data.size() if open else 0
	var no_match := populated and filter_active and matched_count == 0
	var filtered_overflow := maxi(0, matched_count - _site_data.size()) if filter_active and populated else 0
	var working := int(source.get("working_sites", 0)) if open else 0
	var stalled := int(source.get("stalled_sites", 0)) if open else 0
	var total_workers := int(source.get("total_workers", 0)) if open else 0
	var total_slots := int(source.get("total_slots", 0)) if open else 0

	_visible_site_count = shown
	_state = {
		"ok": ok,
		"open": open,
		"missing": not ok or not open,
		"empty": ok and open and site_count == 0,
		"error_code": error_code,
		"site_count": site_count,
		"shown_sites": shown,
		"overflow_sites": overflow,
		"working_sites": working,
		"stalled_sites": stalled,
		"total_workers": total_workers,
		"total_slots": total_slots,
		"stock_rows": _stock_data.size(),
		"site_rows": _site_data.size(),
		"listed_sites": sites_array.size(),
		"matched_sites": matched_count,
		"filtered_overflow_sites": filtered_overflow,
		"filter_visible": populated,
		"filter_active": filter_active,
		"filter_query": query,
		"sort": _sort_mode,
		"no_match": no_match,
	}
	# Drop an expanded key that no longer has a visible row.
	for key in _stock_expanded.keys():
		if not _stock_data.has(key):
			_stock_expanded[key] = false
	for key in _site_expanded.keys():
		if not visible_orig.has(int(key)):
			_site_expanded.erase(key)
	_render_state()
	return _state.duplicate(true)


func state() -> Dictionary:
	return _state.duplicate(true)


func title_text() -> String:
	return _title.text


func summary_text() -> String:
	return _summary.text


func supplies_text() -> String:
	return _supplies.text


func waste_text() -> String:
	return _waste.text


func reason_text() -> String:
	return _reason.text if _reason.visible else ""


func overflow_text() -> String:
	return _overflow.text if _overflow.visible else ""


func empty_visible() -> bool:
	return (_reason.visible and not bool(_state.get("no_match", false))) \
		or bool(_state.get("empty", false))


func stock_row_text(key: String) -> String:
	var entry: Dictionary = _stock_rows.get(key, {})
	return str((entry.get("button") as Button).text) if not entry.is_empty() else ""


func stock_detail_text(key: String) -> String:
	var entry: Dictionary = _stock_rows.get(key, {})
	return str((entry.get("detail") as Label).text) if not entry.is_empty() else ""


func site_row_text(index: int) -> String:
	if index < 0 or index >= _site_blocks.size():
		return ""
	return str((_site_blocks[index]["button"] as Button).text)


func site_detail_text(index: int) -> String:
	if index < 0 or index >= _site_blocks.size():
		return ""
	var detail: Label = _site_blocks[index]["detail"]
	return detail.text if detail.visible else ""


func stock_a11y_name(key: String) -> String:
	var entry: Dictionary = _stock_rows.get(key, {})
	return str((entry.get("button") as Button).accessibility_name) if not entry.is_empty() else ""


func site_a11y_name(index: int) -> String:
	if index < 0 or index >= _site_blocks.size():
		return ""
	return str((_site_blocks[index]["button"] as Button).accessibility_name)


func stock_expanded(key: String) -> bool:
	return bool(_stock_expanded.get(key, false))


func site_expanded(index: int) -> bool:
	if index < 0 or index >= _visible_site_count or index >= _site_data_orig.size():
		return false
	return bool(_site_expanded.get(_site_data_orig[index], false))


func search_edit() -> LineEdit:
	return _search_edit


func clear_button() -> Button:
	return _clear_button


func search_text() -> String:
	return _filter_text


func filter_query() -> String:
	return _normalized_filter_text()


func filter_active() -> bool:
	return not _normalized_filter_text().is_empty()


func filter_visible() -> bool:
	return _filter_bar != null and _filter_bar.visible


func filter_status_text() -> String:
	return str(_filter_status.text) if _filter_status != null and _filter_status.visible else ""


func no_match_visible() -> bool:
	return _reason.visible and bool(_state.get("no_match", false))


func search_a11y_name() -> String:
	return str(_search_edit.accessibility_name) if _search_edit != null else ""


func search_a11y_description() -> String:
	return str(_search_edit.accessibility_description) if _search_edit != null else ""


func clear_a11y_name() -> String:
	return str(_clear_button.accessibility_name) if _clear_button != null else ""


func clear_a11y_description() -> String:
	return str(_clear_button.accessibility_description) if _clear_button != null else ""


func sort_button() -> Button:
	return _sort_button


func sort_mode() -> String:
	return _sort_mode


func sort_text() -> String:
	if _sort_button == null or not _sort_button.visible:
		return ""
	return _sort_button.text


func sort_status_text() -> String:
	if _sort_status == null or not _sort_status.visible:
		return ""
	return _sort_status.text


func sort_a11y_name() -> String:
	return str(_sort_button.accessibility_name) if _sort_button != null else ""


func sort_a11y_description() -> String:
	return str(_sort_button.accessibility_description) if _sort_button != null else ""


func focus_sort_available() -> bool:
	return _sort_button != null and _sort_button.visible \
		and not _sort_button.disabled


func focus_sort() -> bool:
	if not focus_sort_available() or not is_visible_in_tree():
		return false
	_sort_button.grab_focus()
	return _sort_button.has_focus()


func has_sort_focus() -> bool:
	return _sort_button != null and _sort_button.visible \
		and _sort_button.has_focus()


## Cycle the session-only site sort mode (Default -> Name -> Output ->
## Condition -> Status) with wrap. Applied after the site filter and before the
## 12-row cap, keeps focus on the sort control, and announces politely.
func cycle_sort(step: int = 1) -> bool:
	if not is_visible_in_tree() or not bool(_state.get("ok", false)) \
			or not bool(_state.get("open", false)):
		return false
	if not focus_sort_available():
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	var next := posmod(current + step, SORT_ORDER.size())
	_sort_mode = str(SORT_ORDER[next])
	refresh(_data if _data is Dictionary else {})
	_announce_sort_result()
	return true


## Select a known sort mode directly (used by tests and callers that already
## know the deterministic choice). Visibility rules match cycling.
func select_sort(mode: String) -> bool:
	if not SORT_ORDER.has(mode):
		return false
	if not is_visible_in_tree() or not bool(_state.get("ok", false)) \
			or not bool(_state.get("open", false)):
		return false
	if not focus_sort_available() or mode == _sort_mode:
		return false
	_sort_mode = mode
	refresh(_data if _data is Dictionary else {})
	_announce_sort_result()
	return true


func _on_sort_pressed() -> void:
	if not is_visible_in_tree() or not focus_sort_available():
		return
	if not _sort_button.has_focus():
		_sort_button.grab_focus()
	cycle_sort(1)


func _announce_sort_result() -> void:
	if not bool(_state.get("ok", false)) or not bool(_state.get("open", false)):
		return
	var value := _sort_value_text(_sort_mode)
	if bool(_state.get("no_match", false)):
		_announce(_t(
			"base.ui.production.sort.no_match",
			"Site sort: {value}, no matching sites.",
			{"value": value}
		))
		return
	_announce(_t(
		"base.ui.production.sort.live",
		"Site sort: {value}, {count} listed sites shown.",
		{
			"value": value,
			"count": _fmt_int(int(_state.get("shown_sites", 0))),
		}
	))


func _sort_site_pairs(pairs: Array) -> Array:
	var ordered: Array = pairs.duplicate()
	ordered.sort_custom(_site_sort_less)
	return ordered


func _site_sort_less(a: Dictionary, b: Dictionary) -> bool:
	var site_a: Dictionary = a.get("site", {})
	var site_b: Dictionary = b.get("site", {})
	var orig_a := int(a.get("orig", 0))
	var orig_b := int(b.get("orig", 0))
	match _sort_mode:
		SORT_DEFAULT:
			return orig_a < orig_b
		SORT_NAME:
			var name_a := _site_sort_name(site_a)
			var name_b := _site_sort_name(site_b)
			if name_a != name_b:
				return name_a < name_b
		SORT_OUTPUT:
			var out_a = _number_or_null(site_a.get("produced_per_day", null))
			var out_b = _number_or_null(site_b.get("produced_per_day", null))
			if (out_a == null) != (out_b == null):
				return out_a != null
			if out_a != null and float(out_a) != float(out_b):
				return float(out_a) > float(out_b)
		SORT_CONDITION:
			var cond_a = _number_or_null(site_a.get("condition", null))
			var cond_b = _number_or_null(site_b.get("condition", null))
			if (cond_a == null) != (cond_b == null):
				return cond_a != null
			if cond_a != null and float(cond_a) != float(cond_b):
				return float(cond_a) > float(cond_b)
		SORT_STATUS:
			var rank_a := _site_status_rank(str(site_a.get("status", "missing")))
			var rank_b := _site_status_rank(str(site_b.get("status", "missing")))
			if rank_a != rank_b:
				return rank_a < rank_b
	return _site_sort_tie_less(a, b)


func _site_sort_name(site: Dictionary) -> String:
	var display_name := str(site.get("name", "")).strip_edges()
	if display_name.is_empty():
		display_name = "#%d" % int(site.get("placement_id", 0))
	return display_name.to_lower()


func _site_status_rank(code: String) -> int:
	var rank := SITE_STATUS_ORDER.find(code)
	return rank if rank >= 0 else SITE_STATUS_ORDER.size()


func _site_sort_tie_less(a: Dictionary, b: Dictionary) -> bool:
	var site_a: Dictionary = a.get("site", {})
	var site_b: Dictionary = b.get("site", {})
	var id_a := int(site_a.get("placement_id", 0))
	var id_b := int(site_b.get("placement_id", 0))
	if id_a != id_b:
		return id_a < id_b
	return int(a.get("orig", 0)) < int(b.get("orig", 0))


func set_filter(text: String) -> bool:
	var next := text.substr(0, 64)
	if next == _filter_text:
		return false
	_filter_text = next
	_sync_filter_edit()
	_apply_filter_change(true)
	return true


func clear_filter(announce := true) -> bool:
	if _filter_text.is_empty():
		return false
	_filter_text = ""
	_sync_filter_edit()
	_apply_filter_change(announce)
	return true


func toggle_stock(key: String) -> bool:
	if not _stock_rows.has(key):
		return false
	var expanding := not bool(_stock_expanded.get(key, false))
	_collapse_all()
	if expanding:
		_stock_expanded[key] = true
	_refresh_row_states()
	var row_name := _resource_name(key)
	_announce(_t(
		"base.ui.production.live.expanded" if expanding else "base.ui.production.live.collapsed",
		"Details shown: {name}" if expanding else "Details hidden: {name}",
		{"name": row_name}
	))
	return expanding


func toggle_site(index: int) -> bool:
	if index < 0 or index >= _visible_site_count or index >= _site_blocks.size():
		return false
	var orig := _site_orig(index)
	var expanding := not bool(_site_expanded.get(orig, false))
	_collapse_all()
	if expanding:
		_site_expanded[orig] = true
	_refresh_row_states()
	var site_name := _site_display_name(index)
	_announce(_t(
		"base.ui.production.live.expanded" if expanding else "base.ui.production.live.collapsed",
		"Details shown: {name}" if expanding else "Details hidden: {name}",
		{"name": site_name}
	))
	return expanding


func rows() -> Array[Button]:
	return _rows.duplicate()


func focus_first() -> bool:
	if not _rows.is_empty():
		_rows[0].grab_focus()
		return has_row_focus()
	if _filter_bar != null and _filter_bar.visible and focus_search():
		return true
	return false


func focus_last() -> bool:
	if _rows.is_empty():
		return false
	_rows[_rows.size() - 1].grab_focus()
	return has_row_focus()


func focus_search() -> bool:
	if _search_edit == null or _search_edit.focus_mode == Control.FOCUS_NONE \
			or not _search_edit.is_visible_in_tree() or not is_visible_in_tree():
		return false
	_search_edit.grab_focus()
	return _search_edit.has_focus()


func focus_clear() -> bool:
	if _clear_button == null or _clear_button.disabled \
			or not _clear_button.is_visible_in_tree() or not is_visible_in_tree():
		return false
	_clear_button.grab_focus()
	return _clear_button.has_focus()


func has_search_focus() -> bool:
	return _search_edit != null and _search_edit.has_focus()


func has_clear_focus() -> bool:
	return _clear_button != null and _clear_button.has_focus()


func has_filter_focus() -> bool:
	return has_search_focus() or has_clear_focus() or has_sort_focus()


func has_control_focus() -> bool:
	return has_row_focus() or has_filter_focus()


func has_row_focus() -> bool:
	for row in _rows:
		if is_instance_valid(row) and row.has_focus():
			return true
	return false


func focused_index() -> int:
	for index in _rows.size():
		if is_instance_valid(_rows[index]) and _rows[index].has_focus():
			return index
	return -1


func move_focus(step: int) -> int:
	var ring := _focus_ring()
	if ring.is_empty():
		return -1
	var current := -1
	for index in ring.size():
		if ring[index].has_focus():
			current = index
			break
	var next_index := 0 if step >= 0 else ring.size() - 1
	if current >= 0:
		next_index = posmod(current + step, ring.size())
	var target: Control = ring[next_index]
	target.grab_focus()
	if target == _search_edit or target == _clear_button or target == _sort_button:
		return -1
	return focused_index()


## Handle the pad actions the section owns. Accept toggles the focused row's
## details or clears the filter from Clear; the host closes the dashboard on
## cancel. Up from the first row crosses to Search, Down from Search crosses to
## the first row, and Search/Clear toggle horizontally.
func handle_pad(action: String) -> bool:
	if has_search_focus():
		match action:
			"ui_left", "ui_right":
				return focus_clear()
			"ui_up":
				if not _rows.is_empty():
					_rows[_rows.size() - 1].grab_focus()
					return has_row_focus()
				return focus_clear()
			"ui_down":
				if not _rows.is_empty():
					_rows[0].grab_focus()
					return has_row_focus()
				return focus_clear()
			"ui_accept":
				if not _rows.is_empty():
					_rows[0].grab_focus()
					return has_row_focus()
				return focus_clear()
		return false
	if has_clear_focus():
		match action:
			"ui_left", "ui_up":
				return focus_search()
			"ui_right":
				if focus_sort_available():
					return focus_sort()
				return focus_search()
			"ui_down":
				if not _rows.is_empty():
					_rows[0].grab_focus()
					return has_row_focus()
				return focus_search()
			"ui_accept":
				clear_filter(true)
				return true
		return false
	if has_sort_focus():
		match action:
			"ui_left":
				return cycle_sort(-1)
			"ui_right", "ui_accept":
				return cycle_sort(1)
			"ui_up":
				return focus_search()
			"ui_down":
				if not _rows.is_empty():
					_rows[0].grab_focus()
					return has_row_focus()
				return focus_search()
		return false
	if has_row_focus():
		var index := focused_index()
		match action:
			"ui_up":
				if index == 0:
					if filter_visible() and focus_search():
						return true
					_rows[_rows.size() - 1].grab_focus()
					return has_row_focus()
				_rows[index - 1].grab_focus()
				return has_row_focus()
			"ui_down":
				if index == _rows.size() - 1:
					if filter_visible() and focus_search():
						return true
					_rows[0].grab_focus()
					return has_row_focus()
				_rows[index + 1].grab_focus()
				return has_row_focus()
			"ui_accept":
				var row := _rows[index]
				var meta := str(row.get_meta("production_key", ""))
				if meta.begins_with("stock:"):
					toggle_stock(meta.trim_prefix("stock:"))
				elif meta.begins_with("site:"):
					toggle_site(int(meta.trim_prefix("site:")))
				return true
	return false


func handle_accept() -> bool:
	return handle_pad("ui_accept")


func focus_style_present() -> bool:
	if _stock_rows.is_empty():
		return false
	var button: Button = _stock_rows["wood"]["button"]
	return button.has_theme_stylebox_override("focus")


func focus_neighbors_ok() -> bool:
	if _rows.size() < 2:
		return false
	for row in _rows:
		if row.focus_neighbor_top.is_empty() or row.focus_neighbor_bottom.is_empty():
			return false
	return true


func announce_count() -> int:
	return _announce_count


func last_announcement() -> String:
	return _last_announcement


func live_region() -> Label:
	return _a11y


func a11y_snapshot() -> Dictionary:
	var names: Dictionary = {}
	for key in STOCK_KEYS:
		var entry: Dictionary = _stock_rows.get(key, {})
		if entry.is_empty():
			continue
		var button: Button = entry["button"]
		names["stock:%s" % key] = {
			"name": str(button.accessibility_name),
			"description": str(button.accessibility_description),
		}
	for index in _visible_site_count:
		if index >= _site_blocks.size():
			break
		var button: Button = _site_blocks[index]["button"]
		names["site:%d" % index] = {
			"name": str(button.accessibility_name),
			"description": str(button.accessibility_description),
		}
	return {
		"title": str(_title.accessibility_name),
		"title_description": str(_title.accessibility_description),
		"rows": names,
		"search": {
			"name": search_a11y_name(),
			"description": search_a11y_description(),
		},
		"clear": {
			"name": clear_a11y_name(),
			"description": clear_a11y_description(),
		},
		"filter_status": str(_filter_status.accessibility_name) if _filter_status != null else "",
		"sort": {
			"name": sort_a11y_name(),
			"description": sort_a11y_description(),
		},
		"sort_status": str(_sort_status.accessibility_name) if _sort_status != null else "",
		"live_level": int(_a11y.accessibility_live),
	}


func _render_state() -> void:
	_refresh_titles()
	var ok := bool(_state.get("ok", false))
	var open := bool(_state.get("open", false))
	var empty := bool(_state.get("empty", false))
	if not ok:
		_apply_empty(_unavailable_reason(str(_state.get("error_code", ""))))
	elif not open:
		_apply_empty(_t("base.ui.production.empty_closed", "No industry store yet."))
	elif empty:
		_apply_empty(_t("base.ui.production.empty_open", "No industry sites yet."))
	else:
		_apply_populated()
	_render_context(_data, open)
	_render_filter_state(ok, open)
	_render_stock_rows(ok, open)
	_render_site_rows(ok, open)
	_refresh_row_states()
	_wire_focus_ring()


func _refresh_titles() -> void:
	_title.text = _t("base.ui.production.title", "Resources & production")
	_title.accessibility_name = _clip(
		_t("base.ui.production.a11y.title", "Resources and production"),
		A11Y_NAME_LIMIT
	)
	_title.accessibility_description = _clip(
		_t(
			"base.ui.production.a11y.desc",
			"Read-only city stockpiles, daily production, and industry sites."
		),
		A11Y_DESCRIPTION_LIMIT
	)
	_stock_header.text = _t("base.ui.production.stock.header", "Stockpiles")
	_site_header.text = _t("base.ui.production.sites.header", "Industry sites")
	_hint.text = _t("base.ui.production.hint", "Enter: details")
	if _search_edit != null:
		_search_edit.placeholder_text = _t("base.ui.production.filter.placeholder", "Filter sites…")
		_search_edit.accessibility_name = _clip(
			_t("base.ui.production.filter.a11y_name", "Filter industry sites"),
			A11Y_NAME_LIMIT
		)
		_search_edit.accessibility_description = _clip(
			_t(
				"base.ui.production.filter.a11y_desc",
				"Filter sites by name, id, kind, recipe, output, storage, workers, or status."
			),
			A11Y_DESCRIPTION_LIMIT
		)
	if _clear_button != null:
		_clear_button.text = _t("base.ui.production.filter.clear", "Clear")
		_clear_button.accessibility_name = _clip(
			_t("base.ui.production.filter.clear_a11y_name", "Clear site filter"),
			A11Y_NAME_LIMIT
		)
		_clear_button.accessibility_description = _clip(
			_t(
				"base.ui.production.filter.clear_a11y_desc",
				"Clear the industry site filter and show every listed site."
			),
			A11Y_DESCRIPTION_LIMIT
		)
	_refresh_sort_label()
	_hint.accessibility_name = _clip(_hint.text, A11Y_NAME_LIMIT)
	_hint.accessibility_description = _clip(_hint.text, A11Y_DESCRIPTION_LIMIT)
	_a11y.accessibility_name = _clip(
		_t("base.ui.production.a11y.live", "Production announcements"),
		A11Y_NAME_LIMIT
	)
	_a11y.accessibility_description = _clip(
		_t("base.ui.production.a11y.live", "Production announcements"),
		A11Y_DESCRIPTION_LIMIT
	)
	_a11y.accessibility_live = A11Y_LIVE_POLITE


func _apply_empty(reason: String) -> void:
	_summary.text = DASH
	_summary.accessibility_name = DASH
	_summary.accessibility_description = _clip(reason, A11Y_DESCRIPTION_LIMIT)
	_reason.visible = true
	_reason.text = reason
	_reason.accessibility_name = _clip(reason, A11Y_NAME_LIMIT)
	_reason.accessibility_description = _clip(reason, A11Y_DESCRIPTION_LIMIT)
	_supplies.text = _format_supplies({}, false)
	_waste.text = _format_waste({}, false)
	_site_header.visible = false
	_overflow.visible = false
	_overflow.text = ""
	_overflow.accessibility_name = ""
	_overflow.accessibility_description = ""
	if _filter_bar != null:
		_filter_bar.visible = false
	if _filter_status != null:
		_filter_status.visible = false
		_filter_status.text = ""
		_filter_status.accessibility_name = ""
		_filter_status.accessibility_description = ""
	if _search_edit != null and _search_edit.has_focus():
		_search_edit.release_focus()
	if _clear_button != null and _clear_button.has_focus():
		_clear_button.release_focus()
	if _sort_button != null:
		_sort_button.visible = false
		if _sort_button.has_focus():
			_sort_button.release_focus()
	if _sort_status != null:
		_sort_status.visible = false
		_sort_status.text = ""
		_sort_status.accessibility_name = ""
		_sort_status.accessibility_description = ""


func _apply_populated() -> void:
	_reason.visible = false
	_reason.text = ""
	_reason.accessibility_name = ""
	_reason.accessibility_description = ""
	var sites := _fmt_int(int(_state.get("site_count", 0)))
	var working := _fmt_int(int(_state.get("working_sites", 0)))
	var stalled := _fmt_int(int(_state.get("stalled_sites", 0)))
	var workers := _fmt_int(int(_state.get("total_workers", 0)))
	var slots := _fmt_int(int(_state.get("total_slots", 0)))
	_summary.text = _t(
		"base.ui.production.summary",
		"{sites} sites · {working} working · {stalled} stalled · {workers}/{slots} workers",
		{
			"sites": sites,
			"working": working,
			"stalled": stalled,
			"workers": workers,
			"slots": slots,
		}
	)
	_summary.accessibility_name = _clip(_summary.text, A11Y_NAME_LIMIT)
	_summary.accessibility_description = _clip(_summary.text, A11Y_DESCRIPTION_LIMIT)
	var source: Dictionary = {}
	var data: Dictionary = _state
	# Supplies and waste are not cached in `_state`; read them in refresh via
	# `_render_context` instead. Kept here as the visible fallback.
	_supplies.text = _format_supplies(source, bool(data.get("open", false)))
	_waste.text = _format_waste(source, bool(data.get("open", false)))
	_site_header.visible = true
	var overflow := int(_state.get("overflow_sites", 0))
	if overflow > 0:
		_overflow.visible = true
		_overflow.text = _t(
			"base.ui.production.overflow",
			"{count} more sites not shown",
			{"count": _fmt_int(overflow)}
		)
		_overflow.accessibility_name = _clip(_overflow.text, A11Y_NAME_LIMIT)
		_overflow.accessibility_description = _clip(_overflow.text, A11Y_DESCRIPTION_LIMIT)
	else:
		_overflow.visible = false
		_overflow.text = ""
		_overflow.accessibility_name = ""
		_overflow.accessibility_description = ""


func _render_filter_state(ok: bool, open: bool) -> void:
	var filter_visible := bool(_state.get("filter_visible", false)) and ok and open
	if _filter_bar == null:
		return
	_filter_bar.visible = filter_visible
	if _sort_button != null:
		_sort_button.visible = filter_visible
	if _filter_status != null:
		_filter_status.visible = false
		_filter_status.text = ""
		_filter_status.accessibility_name = ""
		_filter_status.accessibility_description = ""
	if _sort_status != null:
		_sort_status.visible = false
		_sort_status.text = ""
		_sort_status.accessibility_name = ""
		_sort_status.accessibility_description = ""
	if not filter_visible:
		if _search_edit != null and _search_edit.has_focus():
			_search_edit.release_focus()
		if _clear_button != null and _clear_button.has_focus():
			_clear_button.release_focus()
		if _sort_button != null and _sort_button.has_focus():
			_sort_button.release_focus()
		return
	if _search_edit != null and _search_edit.text != _filter_text:
		_sync_filter_edit()
	_refresh_sort_label()
	if _sort_status != null:
		var sort_status := _t(
			"base.ui.production.sort.status",
			"Sort order: {value} · {shown} shown",
			{
				"value": _sort_value_text(_sort_mode),
				"shown": _fmt_int(int(_state.get("shown_sites", 0))),
			}
		)
		_sort_status.visible = true
		_sort_status.text = sort_status
		_sort_status.accessibility_name = _clip(sort_status, A11Y_NAME_LIMIT)
		_sort_status.accessibility_description = _clip(sort_status, A11Y_DESCRIPTION_LIMIT)
	if not bool(_state.get("filter_active", false)):
		return
	var no_match := bool(_state.get("no_match", false))
	if no_match:
		var no_match_text := _t(
			"base.ui.production.filter.no_match",
			"No industry sites match this filter."
		)
		_reason.visible = true
		_reason.text = no_match_text
		_reason.accessibility_name = _clip(no_match_text, A11Y_NAME_LIMIT)
		_reason.accessibility_description = _clip(no_match_text, A11Y_DESCRIPTION_LIMIT)
	else:
		var status_text := _t(
			"base.ui.production.filter.status",
			"Showing {shown} of {matched} matching listed sites",
			{
				"shown": _fmt_int(int(_state.get("shown_sites", 0))),
				"matched": _fmt_int(int(_state.get("matched_sites", 0))),
			}
		)
		_filter_status.visible = true
		_filter_status.text = status_text
		_filter_status.accessibility_name = _clip(status_text, A11Y_NAME_LIMIT)
		_filter_status.accessibility_description = _clip(status_text, A11Y_DESCRIPTION_LIMIT)
	var overflow := int(_state.get("overflow_sites", 0))
	var filtered_overflow := int(_state.get("filtered_overflow_sites", 0))
	var parts: PackedStringArray = []
	if filtered_overflow > 0:
		parts.append(_t(
			"base.ui.production.filter.overflow_listed",
			"{count} matching listed sites over the 12-row cap",
			{"count": _fmt_int(filtered_overflow)}
		))
	if overflow > 0:
		parts.append(_t(
			"base.ui.production.filter.overflow_unlisted",
			"{count} more sites not listed; filter matches listed sites only",
			{"count": _fmt_int(overflow)}
		))
	if parts.is_empty():
		_overflow.visible = false
		_overflow.text = ""
		_overflow.accessibility_name = ""
		_overflow.accessibility_description = ""
	else:
		_overflow.visible = true
		_overflow.text = " · ".join(parts)
		_overflow.accessibility_name = _clip(_overflow.text, A11Y_NAME_LIMIT)
		_overflow.accessibility_description = _clip(_overflow.text, A11Y_DESCRIPTION_LIMIT)


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var value := _sort_value_text(_sort_mode)
	_sort_button.text = _t(
		"base.ui.production.sort.control",
		"Sort: {value}",
		{"value": value}
	)
	_sort_button.accessibility_name = _clip(
		_t("base.ui.production.sort.a11y_name", "Sort industry sites"),
		A11Y_NAME_LIMIT
	)
	_sort_button.accessibility_description = _clip(
		_t(
			"base.ui.production.sort.a11y_desc",
			"Site sort order: {value}. Activate or Left/Right to cycle.",
			{"value": value}
		),
		A11Y_DESCRIPTION_LIMIT
	)


func _sort_value_text(mode: String) -> String:
	match mode:
		SORT_NAME:
			return _t("base.ui.production.sort.option.name", "Name")
		SORT_OUTPUT:
			return _t("base.ui.production.sort.option.output", "Output")
		SORT_CONDITION:
			return _t("base.ui.production.sort.option.condition", "Condition")
		SORT_STATUS:
			return _t("base.ui.production.sort.option.status", "Status")
	return _t("base.ui.production.sort.option.default", "Default")


func _normalized_filter_text() -> String:
	return _filter_text.strip_edges().to_lower()


func _sync_filter_edit() -> void:
	if _search_edit == null or _search_edit.text == _filter_text:
		return
	_syncing_filter = true
	_search_edit.text = _filter_text
	_syncing_filter = false


func _on_search_text_changed(new_text: String) -> void:
	if _syncing_filter:
		return
	_filter_text = new_text.substr(0, 64)
	_apply_filter_change(true)


func _on_search_submitted(_text: String) -> void:
	if not _rows.is_empty():
		_rows[0].grab_focus()


func _on_clear_pressed() -> void:
	if _clear_button != null and _clear_button.visible and is_visible_in_tree():
		_clear_button.grab_focus()
	clear_filter(true)


func _apply_filter_change(announce_filter: bool) -> void:
	var was_search := has_search_focus()
	var was_clear := has_clear_focus()
	var was_sort := has_sort_focus()
	var row_index := focused_index()
	var focused_stock := row_index >= 0 and row_index < STOCK_KEYS.size()
	var focused_orig := -1
	if row_index >= STOCK_KEYS.size():
		var site_index := row_index - STOCK_KEYS.size()
		if site_index >= 0 and site_index < _site_data_orig.size():
			focused_orig = int(_site_data_orig[site_index])
	refresh(_data if _data is Dictionary else {})
	if was_search:
		focus_search()
	elif was_clear:
		focus_clear()
	elif was_sort:
		focus_sort()
	elif row_index >= 0 and not focused_stock:
		var new_site := _site_data_orig.find(focused_orig) if focused_orig >= 0 else -1
		if new_site >= 0 and new_site < _site_blocks.size():
			var button: Button = _site_blocks[new_site]["button"]
			if button.visible:
				button.grab_focus()
			else:
				focus_search()
		else:
			focus_search()
	if announce_filter:
		_announce_filter_result()


func _announce_filter_result() -> void:
	if not bool(_state.get("ok", false)) or not bool(_state.get("open", false)):
		return
	if bool(_state.get("no_match", false)):
		_announce(_t(
			"base.ui.production.filter.live.no_match",
			"Site filter: no matching listed sites."
		))
		return
	if not bool(_state.get("filter_active", false)):
		_announce(_t(
			"base.ui.production.filter.live.cleared",
			"Site filter cleared: {count} listed sites shown.",
			{"count": _fmt_int(int(_state.get("shown_sites", 0)))}
		))
		return
	_announce(_t(
		"base.ui.production.filter.live.result",
		"Site filter: {shown} of {matched} matching listed sites.",
		{
			"shown": _fmt_int(int(_state.get("shown_sites", 0))),
			"matched": _fmt_int(int(_state.get("matched_sites", 0))),
		}
	))


func _site_matches(site: Dictionary, query: String) -> bool:
	if query.is_empty():
		return true
	var parts: Array = []
	var keys: Dictionary = {}
	_collect_site_fields(site, parts, keys, 0)
	var view := _site_view(site)
	for field in [
		"row_text", "detail_text", "display_name", "kind_label",
		"status_label", "output_text", "reason_code",
	]:
		var field_text := str(view.get(field, ""))
		if not field_text.is_empty():
			parts.append(field_text)
	for key in keys.keys():
		var key_text := str(key)
		if RESOURCE_KEYS.has(key_text) or key_text == "materials":
			parts.append(_resource_name(key_text))
	var haystack := ""
	for part in parts:
		haystack += str(part).to_lower() + "\n"
	return haystack.contains(query)


func _collect_site_fields(value, parts: Array, keys: Dictionary, depth: int) -> void:
	if depth > 8 or parts.size() > 240:
		return
	if value is Dictionary:
		var dictionary: Dictionary = value
		for key in dictionary.keys():
			var key_text := str(key)
			if depth > 0:
				keys[key_text] = true
				parts.append(key_text)
			_collect_site_fields(dictionary[key], parts, keys, depth + 1)
			if parts.size() > 240:
				return
	elif value is Array:
		var array: Array = value
		for item in array:
			_collect_site_fields(item, parts, keys, depth + 1)
			if parts.size() > 240:
				return
	elif value is String or value is StringName:
		var text := str(value)
		if not text.is_empty():
			parts.append(text)
	elif value is bool:
		parts.append("true" if bool(value) else "false")
	elif value is int or value is float:
		parts.append(str(value))


func _render_context(source: Dictionary, open: bool) -> void:
	var supplies_value = source.get("supplies", {})
	var supplies: Dictionary = supplies_value if supplies_value is Dictionary else {}
	_supplies.text = _format_supplies(supplies, open)
	_supplies.accessibility_name = _clip(_supplies.text, A11Y_NAME_LIMIT)
	_supplies.accessibility_description = _clip(_supplies.text, A11Y_DESCRIPTION_LIMIT)
	var waste_value = source.get("waste", {})
	var waste: Dictionary = waste_value if waste_value is Dictionary else {}
	_waste.text = _format_waste(waste, open)
	_waste.accessibility_name = _clip(_waste.text, A11Y_NAME_LIMIT)
	_waste.accessibility_description = _clip(_waste.text, A11Y_DESCRIPTION_LIMIT)


func _format_supplies(supplies: Dictionary, open: bool) -> String:
	if supplies.is_empty():
		return _t("base.ui.production.supplies_none", "Supply: —")
	var food_available := bool(supplies.get("food_available", false))
	var water_available := bool(supplies.get("water_available", false))
	var power_available := bool(supplies.get("power_available", false))
	var food_value = _number_or_null(supplies.get("food_supply", null))
	var water_value = _number_or_null(supplies.get("water_supply", null))
	var power_value = _number_or_null(supplies.get("power_supply", null))
	var food := DASH
	if food_available and food_value != null:
		food = _fmt_float(clampf(float(food_value), 0.0, 1.0) * 100.0, 0) + "%"
	var water := DASH
	if water_available and water_value != null:
		water = _fmt_float(clampf(float(water_value), 0.0, 1.0) * 100.0, 0) + "%"
	var power := DASH
	if power_available and power_value != null:
		power = _fmt_float(clampf(float(power_value), 0.0, 1.0) * 100.0, 0) + "%"
	if not open and not water_available and not power_available and food == DASH:
		return _t("base.ui.production.supplies_none", "Supply: —")
	if food == DASH and water == DASH and power == DASH:
		return _t("base.ui.production.supplies_none", "Supply: —")
	return _t(
		"base.ui.production.supplies",
		"Supply: food {food} · water {water} · power {power}",
		{"food": food, "water": water, "power": power}
	)


func _format_waste(waste: Dictionary, open: bool) -> String:
	if not open or waste.is_empty() or not bool(waste.get("open", false)):
		return _t("base.ui.production.waste_none", "Waste: —")
	var generated = _number_or_null(waste.get("generated", null))
	var diverted = _number_or_null(waste.get("diverted", null))
	var uncollected = _number_or_null(waste.get("uncollected", null))
	if generated == null or diverted == null or uncollected == null:
		return _t("base.ui.production.waste_none", "Waste: —")
	return _t(
		"base.ui.production.waste",
		"Waste {generated}/day · recycled {diverted} · uncollected {uncollected}",
		{
			"generated": _fmt_rate(float(generated)),
			"diverted": _fmt_rate(float(diverted)),
			"uncollected": _fmt_rate(float(uncollected)),
		}
	)


func _render_stock_rows(ok: bool, open: bool) -> void:
	for key in STOCK_KEYS:
		var entry: Dictionary = _stock_rows[key]
		var button: Button = entry["button"]
		var detail: Label = entry["detail"]
		var row = _stock_data.get(key, null)
		var row_dict: Dictionary = row if row is Dictionary else {}
		var name := _resource_name(key, str(row_dict.get("name", "")))
		var has_row := ok and open and not row_dict.is_empty()
		var available := has_row and bool(row_dict.get("available", false)) and not bool(row_dict.get("missing", true))
		var amount = _number_or_null(row_dict.get("amount", null)) if available else null
		if amount == null:
			available = false
		var row_text := ""
		var detail_text := ""
		if not available:
			row_text = _t(
				"base.ui.production.stock.row_unavailable",
				"{name}: {value}",
				{"name": name, "value": DASH}
			)
			var reason_code := ""
			if not ok:
				reason_code = "unavailable"
			elif not open:
				reason_code = str(row_dict.get("reason", "industry_closed"))
			elif has_row:
				reason_code = str(row_dict.get("reason", "unavailable"))
			else:
				reason_code = "unavailable"
			detail_text = _reason_label(reason_code)
			button.add_theme_color_override("font_color", DETAIL_COLOR)
		else:
			var unit := _unit_label(key, str(row_dict.get("unit", "")))
			var produced = _number_or_null(row_dict.get("produced_per_day", null))
			var consumed = _number_or_null(row_dict.get("consumed_per_day", null))
			var net = _number_or_null(row_dict.get("net_per_day", null))
			var status_code := str(row_dict.get("status", "balanced"))
			var status_label := _t(
				"base.ui.production.status.%s" % status_code,
				status_code.capitalize()
			)
			if produced == null or consumed == null or net == null:
				row_text = _t(
					"base.ui.production.stock.row_static",
					"{name}: {amount} {unit} · {status}",
					{
						"name": name,
						"amount": _fmt_rate(float(amount)),
						"unit": unit,
						"status": status_label,
					}
				)
				detail_text = _reason_label(str(row_dict.get("reason", "rates_not_modeled")))
			else:
				row_text = _t(
					"base.ui.production.stock.row",
					"{name}: {amount} {unit} · +{produced}/d · -{consumed}/d · net {net} · {status}",
					{
						"name": name,
						"amount": _fmt_rate(float(amount)),
						"unit": unit,
						"produced": _fmt_rate(float(produced)),
						"consumed": _fmt_rate(float(consumed)),
						"net": _signed_rate(float(net)),
						"status": status_label,
					}
				)
				detail_text = _t(
					"base.ui.production.stock.detail",
					"Stock {amount} {unit} · produced {produced}/d · consumed {consumed}/d · net {net}",
					{
						"amount": _fmt_rate(float(amount)),
						"unit": unit,
						"produced": _fmt_rate(float(produced)),
						"consumed": _fmt_rate(float(consumed)),
						"net": _signed_rate(float(net)),
					}
				)
			var color := TEXT_COLOR
			if status_code == "surplus":
				color = SURPLUS_COLOR
			elif status_code == "deficit":
				color = DEFICIT_COLOR
			button.add_theme_color_override("font_color", color)
		var expanded := bool(_stock_expanded.get(key, false)) and available
		if not available:
			_stock_expanded[key] = false
		button.text = "%s %s" % ["▾" if expanded else "▸", row_text]
		button.accessibility_name = _clip(button.text, A11Y_NAME_LIMIT)
		button.accessibility_description = _clip(detail_text, A11Y_DESCRIPTION_LIMIT)
		detail.text = detail_text
		detail.visible = expanded
		detail.accessibility_name = _clip(
			_t("base.ui.production.a11y.stock", "{name} stock", {"name": name}),
			A11Y_NAME_LIMIT
		)
		detail.accessibility_description = _clip(detail_text, A11Y_DESCRIPTION_LIMIT)
		entry["row_text"] = row_text
		entry["detail_text"] = detail_text


func _render_site_rows(ok: bool, open: bool) -> void:
	for index in MAX_SITE_ROWS:
		var entry: Dictionary = _site_blocks[index]
		var block: VBoxContainer = entry["block"]
		var button: Button = entry["button"]
		var detail: Label = entry["detail"]
		var visible_row := ok and open and index < _visible_site_count \
			and index < _site_data.size() and not bool(_state.get("no_match", false))
		block.visible = visible_row
		if not visible_row:
			button.text = ""
			button.accessibility_name = ""
			button.accessibility_description = ""
			detail.text = ""
			detail.visible = false
			continue
		var site: Dictionary = _site_data[index]
		var view := _site_view(site)
		var placement_id := int(view.get("placement_id", 0))
		var display_name := str(view.get("display_name", ""))
		var status_code := str(view.get("status_code", "missing"))
		var row_text := str(view.get("row_text", ""))
		var detail_text := str(view.get("detail_text", ""))
		var expanded := bool(_site_expanded.get(_site_orig(index), false))
		button.text = "%s %s" % ["▾" if expanded else "▸", row_text]
		button.add_theme_color_override(
			"font_color",
			DETAIL_COLOR if status_code != "working" else TEXT_COLOR
		)
		button.accessibility_name = _clip(button.text, A11Y_NAME_LIMIT)
		button.accessibility_description = _clip(detail_text, A11Y_DESCRIPTION_LIMIT)
		detail.text = detail_text
		detail.visible = expanded
		detail.accessibility_name = _clip(
			_t("base.ui.production.a11y.site", "Site {name}", {
				"name": "%s #%d" % [display_name, placement_id],
			}),
			A11Y_NAME_LIMIT
		)
		detail.accessibility_description = _clip(detail_text, A11Y_DESCRIPTION_LIMIT)
		entry["row_text"] = row_text
		entry["detail_text"] = detail_text
		entry["display_name"] = display_name


func _site_view(site: Dictionary) -> Dictionary:
	var placement_id := int(site.get("placement_id", 0))
	var display_name := str(site.get("name", ""))
	if display_name.is_empty():
		display_name = "#%d" % placement_id
	var kind_code := str(site.get("kind", ""))
	var kind_label := _t(
		"base.ui.production.kind.%s" % kind_code,
		kind_code.capitalize()
	)
	var workers := _fmt_int(int(site.get("workers", 0)))
	var slots_value = _number_or_null(site.get("slots", null))
	var slots := _fmt_rate(float(slots_value)) if slots_value != null else DASH
	var produced_value = _number_or_null(site.get("produced_per_day", null))
	var produced := _fmt_rate(float(produced_value)) if produced_value != null else DASH
	var status_code := str(site.get("status", "missing"))
	var status_fallback: String = str({
		"working": "Working",
		"stalled": "Stalled",
		"no_workers": "No workers",
		"no_power": "No power",
		"missing": "Missing",
	}.get(status_code, status_code.capitalize()))
	var status_label := _t(
		"base.ui.production.status.%s" % status_code,
		str(status_fallback)
	)
	var row_text := _t(
		"base.ui.production.site.row",
		"#{id} {name} · {kind} · {workers}/{slots} workers · {produced}/d · {status}",
		{
			"id": _fmt_int(placement_id),
			"name": display_name,
			"kind": kind_label,
			"workers": workers,
			"slots": slots,
			"produced": produced,
			"status": status_label,
		}
	)
	var output_text := _format_site_output(site)
	var condition_value = _number_or_null(site.get("condition", null))
	var condition := DASH
	if condition_value != null:
		condition = _fmt_float(clampf(float(condition_value), 0.0, 1.0) * 100.0, 0) + "%"
	var lifetime_value = _number_or_null(site.get("lifetime_produced", null))
	var lifetime := _fmt_rate(float(lifetime_value)) if lifetime_value != null else DASH
	var stock_value = _number_or_null(site.get("stock", null))
	var stock := _fmt_rate(float(stock_value)) if stock_value != null else DASH
	var detail_text := _t(
		"base.ui.production.site.detail",
		"Output {output} · condition {condition} · lifetime {lifetime} · stock {stock}",
		{
			"output": output_text,
			"condition": condition,
			"lifetime": lifetime,
			"stock": stock,
		}
	)
	var reason_code := str(site.get("reason", ""))
	if not reason_code.is_empty():
		detail_text += "\n" + _t(
			"base.ui.production.site.reason",
			"Reason: {reason}",
			{"reason": _reason_label(reason_code)}
		)
	return {
		"placement_id": placement_id,
		"display_name": display_name,
		"kind_code": kind_code,
		"kind_label": kind_label,
		"workers": workers,
		"slots": slots,
		"produced": produced,
		"status_code": status_code,
		"status_label": status_label,
		"row_text": row_text,
		"output_text": output_text,
		"condition": condition,
		"lifetime": lifetime,
		"stock": stock,
		"detail_text": detail_text,
		"reason_code": reason_code,
	}


func _format_site_output(site: Dictionary) -> String:
	var output_day = site.get("output_per_day", {})
	var output_worker = site.get("output_per_worker_day", {})
	var day_dict: Dictionary = output_day if output_day is Dictionary else {}
	var worker_dict: Dictionary = output_worker if output_worker is Dictionary else {}
	var parts: PackedStringArray = []
	for key in RESOURCE_KEYS:
		var recipe = _number_or_null(worker_dict.get(key, null))
		if recipe == null:
			continue
		var amount = _number_or_null(day_dict.get(key, null))
		if amount == null:
			continue
		parts.append(_t(
			"base.ui.production.output_item",
			"{name} {amount}/day",
			{
				"name": _resource_name(key),
				"amount": _fmt_rate(float(amount)),
			}
		))
	if parts.is_empty():
		return DASH
	return " · ".join(parts)


func _refresh_row_states() -> void:
	for key in STOCK_KEYS:
		var entry: Dictionary = _stock_rows[key]
		var has_row := not _stock_data.is_empty()
		var available := has_row and bool((_stock_data[key] as Dictionary).get("available", false)) if _stock_data.has(key) else false
		var expanded := available and bool(_stock_expanded.get(key, false))
		if not available:
			_stock_expanded[key] = false
		var button: Button = entry["button"]
		var detail: Label = entry["detail"]
		var row_text := str(entry.get("row_text", ""))
		button.text = "%s %s" % ["▾" if expanded else "▸", row_text]
		button.accessibility_name = _clip(button.text, A11Y_NAME_LIMIT)
		button.accessibility_description = _clip(str(entry.get("detail_text", "")), A11Y_DESCRIPTION_LIMIT)
		detail.visible = expanded
	for index in MAX_SITE_ROWS:
		var entry: Dictionary = _site_blocks[index]
		var block: VBoxContainer = entry["block"]
		if not block.visible:
			continue
		var expanded := bool(_site_expanded.get(_site_orig(index), false))
		var button: Button = entry["button"]
		var detail: Label = entry["detail"]
		var row_text := str(entry.get("row_text", ""))
		button.text = "%s %s" % ["▾" if expanded else "▸", row_text]
		button.accessibility_name = _clip(button.text, A11Y_NAME_LIMIT)
		button.accessibility_description = _clip(str(entry.get("detail_text", "")), A11Y_DESCRIPTION_LIMIT)
		detail.visible = expanded
	_rebuild_rows()


func _rebuild_rows() -> void:
	_rows.clear()
	for key in STOCK_KEYS:
		var entry: Dictionary = _stock_rows.get(key, {})
		if not entry.is_empty():
			_rows.append(entry["button"] as Button)
	for index in MAX_SITE_ROWS:
		if index >= _site_blocks.size():
			break
		var entry: Dictionary = _site_blocks[index]
		var block: VBoxContainer = entry["block"]
		if block.visible:
			_rows.append(entry["button"] as Button)


func _focus_ring() -> Array[Control]:
	var ring: Array[Control] = []
	if filter_visible():
		if _search_edit != null and _search_edit.focus_mode != Control.FOCUS_NONE \
				and _search_edit.visible:
			ring.append(_search_edit)
		if _clear_button != null and not _clear_button.disabled and _clear_button.visible:
			ring.append(_clear_button)
		if focus_sort_available():
			ring.append(_sort_button)
	for row in _rows:
		if is_instance_valid(row) and row.visible:
			ring.append(row)
	return ring


func _wire_focus_ring() -> void:
	if _rows.is_empty() or not is_inside_tree():
		return
	var filter_on := filter_visible() and _search_edit != null and _clear_button != null \
		and _sort_button != null
	if filter_on:
		var last_row := _rows[_rows.size() - 1]
		var first_row := _rows[0]
		_search_edit.focus_neighbor_top = last_row.get_path()
		_search_edit.focus_neighbor_bottom = first_row.get_path()
		_search_edit.focus_neighbor_left = _clear_button.get_path()
		_search_edit.focus_neighbor_right = _clear_button.get_path()
		_clear_button.focus_neighbor_top = _search_edit.get_path()
		_clear_button.focus_neighbor_bottom = first_row.get_path()
		_clear_button.focus_neighbor_left = _search_edit.get_path()
		_clear_button.focus_neighbor_right = _sort_button.get_path()
		_sort_button.focus_neighbor_top = _search_edit.get_path()
		_sort_button.focus_neighbor_bottom = first_row.get_path()
		_sort_button.focus_neighbor_left = _clear_button.get_path()
		_sort_button.focus_neighbor_right = _clear_button.get_path()
	else:
		for control in [_search_edit, _clear_button, _sort_button]:
			if control == null:
				continue
			control.focus_neighbor_top = NodePath()
			control.focus_neighbor_bottom = NodePath()
			control.focus_neighbor_left = NodePath()
			control.focus_neighbor_right = NodePath()
	for index in _rows.size():
		var row := _rows[index]
		row.focus_neighbor_left = NodePath()
		row.focus_neighbor_right = NodePath()
		if filter_on:
			row.focus_neighbor_top = _search_edit.get_path() if index == 0 \
				else _rows[index - 1].get_path()
			row.focus_neighbor_bottom = _search_edit.get_path() \
				if index == _rows.size() - 1 \
				else _rows[index + 1].get_path()
		else:
			row.focus_neighbor_top = _rows[(index - 1 + _rows.size()) % _rows.size()].get_path()
			row.focus_neighbor_bottom = _rows[(index + 1) % _rows.size()].get_path()


func _site_orig(index: int) -> int:
	if index < 0 or index >= _site_data_orig.size():
		return index
	return _site_data_orig[index]


func _collapse_all() -> void:
	for key in _stock_expanded.keys():
		_stock_expanded[key] = false
	for key in _site_expanded.keys():
		_site_expanded[key] = false


func _site_display_name(index: int) -> String:
	if index < 0 or index >= _site_data.size():
		return ""
	var site: Dictionary = _site_data[index]
	var name := str(site.get("name", ""))
	if name.is_empty():
		name = "#%d" % int(site.get("placement_id", 0))
	return name


func _resource_name(key: String, payload_name: String = "") -> String:
	var fallback := str(STOCK_FALLBACK_NAMES.get(key, key.capitalize()))
	if not payload_name.is_empty() and not _i18n_has_key("base.ui.production.resource.%s" % key):
		fallback = payload_name
	return _t("base.ui.production.resource.%s" % key, fallback)


func _unit_label(key: String, payload_unit: String) -> String:
	var unit_key := "litres" if payload_unit == "litres" or key == "materials" else "units"
	var fallback := str(STOCK_FALLBACK_UNITS.get(key, "units"))
	return _t("base.ui.production.unit.%s" % unit_key, fallback)


func _reason_label(code: String) -> String:
	var fallback: String = str({
		"under_construction": "Under construction",
		"no_workers": "No workers assigned",
		"no_power": "No power supply",
		"placement_missing": "Placement missing",
		"industry_closed": "Industry store closed",
		"world_closed": "No world open",
		"rates_not_modeled": "Daily rates are not tracked",
		"unavailable": "Production data unavailable",
	}.get(code, "Unavailable"))
	return _t("base.ui.production.reason.%s" % code, str(fallback))


func _unavailable_reason(error_code: String) -> String:
	var base := _t("base.ui.production.unavailable", "Production data unavailable.")
	if error_code.is_empty():
		return base
	return "%s (%s)" % [base, error_code]


func _on_stock_pressed(key: String) -> void:
	var entry: Dictionary = _stock_rows.get(key, {})
	if not entry.is_empty():
		(entry["button"] as Button).grab_focus()
	toggle_stock(key)


func _on_site_pressed(index: int) -> void:
	if index >= 0 and index < _site_blocks.size():
		(_site_blocks[index]["button"] as Button).grab_focus()
	toggle_site(index)


func _announce(text: String) -> void:
	var message := _clip(text, A11Y_DESCRIPTION_LIMIT)
	if message.is_empty():
		return
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_a11y.text = message
	_a11y.accessibility_name = _clip(message, A11Y_NAME_LIMIT)
	_a11y.accessibility_description = _clip(message, A11Y_DESCRIPTION_LIMIT)
	_last_announcement = message
	_announce_count += 1


func _make_row_button(button_name: String) -> Button:
	var button := Button.new()
	button.name = button_name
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
	return button


func _make_detail_label(label_name: String) -> Label:
	var detail := Label.new()
	detail.name = label_name
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail.add_theme_font_size_override("font_size", 11)
	detail.add_theme_color_override("font_color", DETAIL_COLOR)
	detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	detail.focus_mode = Control.FOCUS_NONE
	return detail


func _make_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


func _make_field_box(focus: bool) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = FOCUS_FILL if focus else Color(0.1, 0.13, 0.17, 0.78)
	box.border_color = FOCUS_BORDER if focus else Color(0.34, 0.41, 0.5, 0.9)
	box.set_border_width_all(2 if focus else 1)
	box.set_corner_radius_all(4)
	box.set_content_margin_all(4)
	return box


func _make_button_box(focus: bool) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = FOCUS_FILL if focus else Color(0.12, 0.15, 0.19, 0.72)
	box.border_color = FOCUS_BORDER if focus else Color(0.34, 0.41, 0.5, 0.9)
	box.set_border_width_all(2 if focus else 1)
	box.set_corner_radius_all(4)
	box.set_content_margin_all(5)
	return box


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
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _fmt_float(value: float, decimals: int = 0) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return ("%." + str(decimals) + "f") % value


func _fmt_rate(value: float) -> String:
	if not is_finite(value):
		return DASH
	if absf(value - roundf(value)) <= 0.05:
		return _fmt_int(roundi(value))
	return _fmt_float(value, 1)


func _signed_rate(value: float) -> String:
	if not is_finite(value):
		return DASH
	var text := _fmt_rate(value)
	if value > 0.05 and not text.begins_with("-"):
		return "+" + text
	return text


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n != null:
		var localized := str(_i18n.t(key, params))
		if not localized.is_empty() and not localized.begins_with("!"):
			return localized
	if params.is_empty():
		return fallback
	var text := fallback
	for name in params:
		text = text.replace("{%s}" % name, str(params[name]))
	return text


func _i18n_has_key(key: String) -> bool:
	if _i18n == null or not _i18n.has_method("raw"):
		return false
	var raw := str(_i18n.raw(key, "en"))
	return not raw.is_empty() and not raw.begins_with("!")


func _clip(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped
