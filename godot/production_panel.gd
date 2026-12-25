extends VBoxContainer

signal escape_requested
signal recipe_switch_requested(placement_id: int, recipe_id: String)

## Read-only "Resources & production" section for the F1 city dashboard.
##
## Consumes one deterministic `production_state(seed)` payload from the bridge:
## global stockpile rows (wood, food, hides, construction materials), a
## non-focusable workshop recipe line, and a bounded per-site list (12 rows
## sorted by placement id) with a stable overflow count. The bridge aggregates
## the existing industry, placement, construction, population, utility, and
## waste stores; this section only formats them and never runs simulation or
## writes a store or save.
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
##
## Focusable Copy and Export TSV actions write every modeled industry site in
## deterministic model order (placement id ascending, then name, kind, and
## input order tie) as localized TSV, independent of the current site filter,
## sort mode, and 12-row display cap; Ctrl+C copies while the section owns focus.
##
## A focusable Recipe action switches the selected workshop site between the
## bridge-provided `available_recipes`. The panel emits
## `recipe_switch_requested(placement_id, recipe_id)` and never mutates its
## local rows; the world calls `world_set_workshop_recipe` and feeds the
## result back through `apply_recipe_result()`. Refusals surface in the status
## line and polite live region with localized reasons and leave state unchanged.

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const A11Y_STATUS_LIMIT := 160
const DASH := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "production.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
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

const Design = preload("res://ui_theme.gd")
const UiDirection = preload("res://ui_direction.gd")
const TEXT_ROLE := "text"
const HEADER_ROLE := "text_muted"
const DETAIL_ROLE := "text_muted"
const SURPLUS_ROLE := "success"
const DEFICIT_ROLE := "danger"
const STATUS_ROLE := "success"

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
var _recipes: Label
var _filter_bar: HBoxContainer
var _search_edit: LineEdit
var _clear_button: Button
var _filter_status: Label
var _sort_button: Button
var _sort_status: Label
var _action_bar: HBoxContainer
var _recipe_button: Button
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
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
var _all_sites: Array[Dictionary] = []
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
var _last_announcement_kind := ""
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
var _available_recipes: Array[Dictionary] = []
var _recipe_target_id := -1
var _recipe_target_name := ""
var _recipe_target_recipe_id := ""
var _recipe_requests := 0
var _last_recipe_result: Dictionary = {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "ProductionTitle"
	_title.add_theme_font_size_override("font_size", 15)
	Design.set_color_role(_title, &"font_color", TEXT_ROLE)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "ProductionSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	Design.set_color_role(_summary, &"font_color", TEXT_ROLE)
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_reason = Label.new()
	_reason.name = "ProductionReason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reason.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_reason, &"font_color", DETAIL_ROLE)
	_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reason.focus_mode = Control.FOCUS_NONE
	_reason.visible = false
	add_child(_reason)

	_supplies = Label.new()
	_supplies.name = "ProductionSupplies"
	_supplies.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_supplies.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_supplies, &"font_color", DETAIL_ROLE)
	_supplies.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_supplies.focus_mode = Control.FOCUS_NONE
	add_child(_supplies)

	_waste = Label.new()
	_waste.name = "ProductionWaste"
	_waste.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_waste.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_waste, &"font_color", DETAIL_ROLE)
	_waste.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_waste.focus_mode = Control.FOCUS_NONE
	add_child(_waste)

	_recipes = Label.new()
	_recipes.name = "ProductionRecipes"
	_recipes.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_recipes.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_recipes, &"font_color", DETAIL_ROLE)
	_recipes.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_recipes.focus_mode = Control.FOCUS_NONE
	add_child(_recipes)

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
	Design.set_color_role(_search_edit, &"font_color", TEXT_ROLE)
	Design.set_color_role(_search_edit, &"font_placeholder_color", DETAIL_ROLE)
	Design.set_style_role(_search_edit, &"normal", func() -> StyleBox: return _make_field_box(false))
	Design.set_style_role(_search_edit, &"focus", func() -> StyleBox: return _make_field_box(true))
	_search_edit.text_changed.connect(_on_search_text_changed)
	_search_edit.text_submitted.connect(_on_search_submitted)
	_search_edit.gui_input.connect(_on_search_gui_input)
	_filter_bar.add_child(_search_edit)

	_clear_button = Button.new()
	_clear_button.name = "ProductionSiteFilterClear"
	_clear_button.focus_mode = Control.FOCUS_ALL
	_clear_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_clear_button.custom_minimum_size = Vector2(0.0, 28.0)
	_clear_button.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_clear_button, &"font_color", TEXT_ROLE)
	Design.set_color_role(_clear_button, &"font_focus_color", TEXT_ROLE)
	Design.set_color_role(_clear_button, &"font_hover_color", TEXT_ROLE)
	Design.set_color_role(_clear_button, &"font_pressed_color", TEXT_ROLE)
	Design.set_style_role(_clear_button, &"normal", func() -> StyleBox: return _make_button_box(false))
	Design.set_style_role(_clear_button, &"hover", func() -> StyleBox: return _make_button_box(false))
	Design.set_style_role(_clear_button, &"pressed", func() -> StyleBox: return _make_button_box(false))
	Design.set_style_role(_clear_button, &"focus", func() -> StyleBox: return _make_focus_ring())
	_clear_button.pressed.connect(_on_clear_pressed)
	_filter_bar.add_child(_clear_button)

	_sort_button = Button.new()
	_sort_button.name = "ProductionSiteSort"
	_sort_button.focus_mode = Control.FOCUS_ALL
	_sort_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_sort_button.custom_minimum_size = Vector2(0.0, 28.0)
	_sort_button.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_sort_button, &"font_color", TEXT_ROLE)
	Design.set_color_role(_sort_button, &"font_focus_color", TEXT_ROLE)
	Design.set_color_role(_sort_button, &"font_hover_color", TEXT_ROLE)
	Design.set_color_role(_sort_button, &"font_pressed_color", TEXT_ROLE)
	Design.set_style_role(_sort_button, &"normal", func() -> StyleBox: return _make_button_box(false))
	Design.set_style_role(_sort_button, &"hover", func() -> StyleBox: return _make_button_box(false))
	Design.set_style_role(_sort_button, &"pressed", func() -> StyleBox: return _make_button_box(false))
	Design.set_style_role(_sort_button, &"focus", func() -> StyleBox: return _make_focus_ring())
	_sort_button.visible = false
	_sort_button.pressed.connect(_on_sort_pressed)
	_filter_bar.add_child(_sort_button)

	_filter_status = Label.new()
	_filter_status.name = "ProductionFilterStatus"
	_filter_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_status.add_theme_font_size_override("font_size", 11)
	Design.set_color_role(_filter_status, &"font_color", HEADER_ROLE)
	_filter_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_filter_status.focus_mode = Control.FOCUS_NONE
	_filter_status.visible = false
	add_child(_filter_status)

	_sort_status = Label.new()
	_sort_status.name = "ProductionSortStatus"
	_sort_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sort_status.add_theme_font_size_override("font_size", 11)
	Design.set_color_role(_sort_status, &"font_color", HEADER_ROLE)
	_sort_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sort_status.focus_mode = Control.FOCUS_NONE
	_sort_status.visible = false
	add_child(_sort_status)

	_stock_header = Label.new()
	_stock_header.name = "ProductionStockHeader"
	_stock_header.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_stock_header, &"font_color", HEADER_ROLE)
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
	Design.set_color_role(_site_header, &"font_color", HEADER_ROLE)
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
		button.focus_entered.connect(_on_site_row_focus_entered.bind(index))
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
	Design.set_color_role(_overflow, &"font_color", DETAIL_ROLE)
	_overflow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overflow.focus_mode = Control.FOCUS_NONE
	_overflow.visible = false
	add_child(_overflow)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "ProductionActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_recipe_button = _make_action_button("Recipe", "ProductionRecipe")
	_recipe_button.custom_minimum_size = Vector2(0.0, 28.0)
	_recipe_button.visible = false
	_recipe_button.disabled = true
	_recipe_button.pressed.connect(_on_recipe_pressed)
	_action_bar.add_child(_recipe_button)

	_copy_button = _make_action_button("Copy", "ProductionCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "ProductionExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "ProductionExportStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 11)
	Design.set_color_role(_status, &"font_color", STATUS_ROLE)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_hint = Label.new()
	_hint.name = "ProductionHint"
	_hint.add_theme_font_size_override("font_size", 11)
	Design.set_color_role(_hint, &"font_color", DETAIL_ROLE)
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	add_child(_hint)

	_a11y = Label.new()
	_a11y.name = "ProductionA11y"
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.clip_text = true
	_a11y.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_a11y)

	# Numeric/data lines and input stay explicitly LTR while the section
	# mirrors as a unit (docs/16 §11c).
	UiDirection.apply_ltr_value(_search_edit)
	for label in [
		_summary, _supplies, _waste, _recipes, _filter_status, _sort_status,
		_stock_header, _site_header, _overflow, _status, _hint, _a11y,
	]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for key in STOCK_KEYS:
		var entry: Dictionary = _stock_rows[key]
		(entry["button"] as Control).text_direction = Control.TEXT_DIRECTION_LTR
		(entry["detail"] as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for entry in _site_blocks:
		(entry["button"] as Control).text_direction = Control.TEXT_DIRECTION_LTR
		(entry["detail"] as Control).text_direction = Control.TEXT_DIRECTION_LTR

	_refresh_titles()
	_apply_empty("")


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
	var previous_action := focused_action() if has_action_focus() else ""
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
	_all_sites = []
	var sites_array: Array = []
	var sites_value = source.get("sites", [])
	if sites_value is Array:
		for site in (sites_value as Array):
			if site is Dictionary:
				_all_sites.append(site)
				sites_array.append(site)
	_parse_available_recipes(source)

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
	_select_recipe_target()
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
	_render_state(previous_action)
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


func recipes_text() -> String:
	return _recipes.text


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


func recipe_button() -> Button:
	return _recipe_button


func recipe_button_text() -> String:
	if _recipe_button == null or not _recipe_button.visible:
		return ""
	return _recipe_button.text


func recipe_button_visible() -> bool:
	return _recipe_button != null and _recipe_button.is_visible_in_tree() \
		and _recipe_button.visible


func recipe_button_enabled() -> bool:
	return _recipe_button != null and _recipe_button.visible \
		and not _recipe_button.disabled


func recipe_target_id() -> int:
	return _recipe_target_id


func recipe_target_recipe_id() -> String:
	return _recipe_target_recipe_id


func recipe_available_ids() -> Array:
	var ids: Array = []
	for recipe in _available_recipes:
		ids.append(str(recipe.get("id", "")))
	return ids


func recipe_requests() -> int:
	return _recipe_requests


func last_recipe_result() -> Dictionary:
	return _last_recipe_result.duplicate(true)


func focus_recipe() -> bool:
	if _recipe_button == null or not _recipe_button.is_visible_in_tree() \
			or not _recipe_button.visible or _recipe_button.disabled:
		return false
	_recipe_button.grab_focus()
	return _recipe_button.has_focus()


func has_recipe_focus() -> bool:
	return _recipe_button != null and _recipe_button.visible \
		and _recipe_button.has_focus()


func _recipe_action_available() -> bool:
	return _recipe_button != null and _recipe_button.visible \
		and not _recipe_button.disabled


func _recipe_display_name(id: String, fallback: String = "") -> String:
	if id.is_empty():
		return fallback if not fallback.is_empty() else DASH
	var name := _resource_name(id, fallback)
	if name.is_empty():
		return id
	return name


func _parse_available_recipes(source: Dictionary) -> void:
	_available_recipes = []
	var raw = source.get("available_recipes", null)
	if not (raw is Array):
		raw = source.get("recipes", [])
	if not (raw is Array):
		return
	var seen: Dictionary = {}
	for entry in (raw as Array):
		if not (entry is Dictionary):
			continue
		var row: Dictionary = entry
		var id := str(row.get("id", "")).strip_edges()
		if id.is_empty() or seen.has(id):
			continue
		if row.has("workshop") and not bool(row.get("workshop", true)):
			continue
		seen[id] = true
		_available_recipes.append({
			"id": id,
			"name": str(row.get("name", "")),
			"workshop": true,
		})


func _site_recipe_id(site: Dictionary) -> String:
	var recipe_value = site.get("recipe", null)
	if recipe_value is Dictionary:
		return str((recipe_value as Dictionary).get("id", ""))
	var fallback = site.get("recipe_id", null)
	if fallback is String or fallback is StringName:
		return str(fallback)
	return ""


func _select_recipe_target() -> void:
	var target: Dictionary = {}
	if _recipe_target_id >= 0:
		for site in _all_sites:
			if int(site.get("placement_id", -1)) == _recipe_target_id \
					and str(site.get("kind", "")) == "workshop":
				target = site
				break
	if target.is_empty():
		for site in _all_sites:
			if str(site.get("kind", "")) == "workshop":
				target = site
				break
	if target.is_empty():
		_recipe_target_id = -1
		_recipe_target_name = ""
		_recipe_target_recipe_id = ""
		return
	_recipe_target_id = int(target.get("placement_id", -1))
	var display_name := str(target.get("name", "")).strip_edges()
	if display_name.is_empty():
		display_name = "#%d" % _recipe_target_id
	_recipe_target_name = display_name
	_recipe_target_recipe_id = _site_recipe_id(target)


func _next_recipe_id() -> String:
	if _recipe_target_id < 0 or _available_recipes.is_empty():
		return ""
	for recipe in _available_recipes:
		var id := str(recipe.get("id", ""))
		if not id.is_empty() and id != _recipe_target_recipe_id:
			return id
	return ""


func _refresh_recipe_button() -> void:
	if _recipe_button == null:
		return
	var populated := bool(_state.get("ok", false)) and bool(_state.get("open", false)) \
		and not _all_sites.is_empty()
	var has_target := populated and _recipe_target_id >= 0
	_recipe_button.visible = has_target
	if not has_target:
		_recipe_button.disabled = true
		return
	var current_id := _recipe_target_recipe_id
	var current_name := _recipe_display_name(current_id) if not current_id.is_empty() else DASH
	var next_id := _next_recipe_id()
	var next_name := _recipe_display_name(next_id) if not next_id.is_empty() else ""
	if next_id.is_empty():
		_recipe_button.text = _t(
			"base.ui.production.recipe.button_static",
			"Recipe: {current}",
			{"current": current_name}
		)
		_recipe_button.disabled = true
		_recipe_button.accessibility_name = _clip(
			_t("base.ui.production.recipe.a11y_name", "Change workshop recipe"),
			A11Y_NAME_LIMIT
		)
		_recipe_button.accessibility_description = _clip(
			_t(
				"base.ui.production.recipe.a11y_static",
				"Site #{id} uses {current}; no other recipe is available.",
				{"id": _fmt_int(_recipe_target_id), "current": current_name}
			),
			A11Y_DESCRIPTION_LIMIT
		)
		return
	_recipe_button.disabled = false
	_recipe_button.text = _t(
		"base.ui.production.recipe.button",
		"Recipe: {current} → {next}",
		{"current": current_name, "next": next_name}
	)
	_recipe_button.accessibility_name = _clip(
		_t("base.ui.production.recipe.a11y_name", "Change workshop recipe"),
		A11Y_NAME_LIMIT
	)
	_recipe_button.accessibility_description = _clip(
		_t(
			"base.ui.production.recipe.a11y_desc",
			"Site #{id} ({name}): {current} → {next}. Activate to switch.",
			{
				"id": _fmt_int(_recipe_target_id),
				"name": _recipe_target_name,
				"current": current_name,
				"next": next_name,
			}
		),
		A11Y_DESCRIPTION_LIMIT
	)


func _request_recipe_switch() -> bool:
	if not is_visible_in_tree() or _recipe_target_id < 0:
		return false
	var next_id := _next_recipe_id()
	if next_id.is_empty():
		return false
	_recipe_requests += 1
	recipe_switch_requested.emit(_recipe_target_id, next_id)
	return true


func _on_recipe_pressed() -> void:
	if _recipe_button != null and _recipe_button.visible and not _recipe_button.disabled:
		_recipe_button.grab_focus()
	_request_recipe_switch()


func _on_site_row_focus_entered(index: int) -> void:
	if index < 0 or index >= _site_data.size():
		return
	var site: Dictionary = _site_data[index]
	if str(site.get("kind", "")) != "workshop":
		return
	var id := int(site.get("placement_id", -1))
	if id < 0 or id == _recipe_target_id:
		return
	_recipe_target_id = id
	var display_name := str(site.get("name", "")).strip_edges()
	if display_name.is_empty():
		display_name = "#%d" % id
	_recipe_target_name = display_name
	_recipe_target_recipe_id = _site_recipe_id(site)
	_refresh_recipe_button()


## Feed the authoritative bridge mutation result back into the panel status and
## polite live region. Never mutates rows or recipes; the next refresh reads the
## bridge state.
func apply_recipe_result(result: Dictionary) -> void:
	var source: Dictionary = result if result is Dictionary else {}
	_last_recipe_result = source.duplicate(true)
	if bool(source.get("ok", false)):
		var recipe_id := str(source.get("recipe_id", ""))
		var recipe_name := _recipe_display_name(recipe_id, str(source.get("recipe_name", "")))
		var placement_id := int(source.get("placement_id", _recipe_target_id))
		var msg := _t(
			"base.ui.production.recipe.changed",
			"Recipe for site #{id} changed to {recipe}.",
			{"id": _fmt_int(placement_id), "recipe": recipe_name}
		)
		Design.set_color_role(_status, &"font_color", STATUS_ROLE)
		_set_status(msg)
		_announce(msg, "recipe")
		return
	var code := str(source.get("error_code", source.get("code", "")))
	if code.is_empty():
		code = "unknown"
	var reason := _recipe_error_label(code)
	var msg := _t(
		"base.ui.production.recipe.refused",
		"Recipe change refused: {reason} ({code}).",
		{"reason": reason, "code": code}
	)
	Design.set_color_role(_status, &"font_color", DEFICIT_ROLE)
	_set_status(msg)
	_announce(msg, "recipe")


func _recipe_error_label(code: String) -> String:
	var fallback: String = str({
		"content_read_only": "Read-only content.",
		"unknown_placement": "Placement not found.",
		"unknown_site": "Industry site not found.",
		"not_workshop": "This site is not a workshop.",
		"unknown_recipe": "Unknown recipe.",
		"recipe_not_workshop": "Recipe needs no workshop.",
		"same_recipe": "Recipe already in use.",
		"invalid_seed": "Invalid world seed.",
		"invalid_placement": "Invalid placement id.",
		"seed_mismatch": "World seed mismatch.",
		"no_world": "No world open.",
		"no_jobs": "Site has no job slots.",
		"industry_closed": "No industry store open.",
		"industry_failed": "Workshop recipe not changed.",
	}.get(code, "Recipe change failed."))
	return _t("base.ui.production.recipe.error.%s" % code, fallback)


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
		var site: Dictionary = _site_data[index]
		if str(site.get("kind", "")) == "workshop":
			var id := int(site.get("placement_id", -1))
			if id >= 0 and id != _recipe_target_id:
				_recipe_target_id = id
				_recipe_target_name = _site_display_name(index)
				_recipe_target_recipe_id = _site_recipe_id(site)
				_refresh_recipe_button()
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
	return has_row_focus() or has_filter_focus() or has_action_focus()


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
			"ui_up":
				if not _rows.is_empty():
					_rows[_rows.size() - 1].grab_focus()
					return has_row_focus()
				return false
			"ui_down":
				if filter_visible() and focus_search():
					return true
				if not _rows.is_empty():
					_rows[0].grab_focus()
					return has_row_focus()
				return false
		return false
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


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return is_visible_in_tree() and _action_bar != null \
		and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible \
		and _has_entries()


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
	if _recipe_button != null and _recipe_button.visible and _recipe_button.has_focus():
		return true
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func focused_action() -> String:
	if _recipe_button != null and _recipe_button.visible and _recipe_button.has_focus():
		return "recipe"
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
	var buttons: Array = [_copy_button, _export_button]
	if _recipe_action_available():
		buttons.append(_recipe_button)
	for button in buttons:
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


func _release_action_focus() -> void:
	if _recipe_button != null and _recipe_button.has_focus():
		_recipe_button.release_focus()
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()


func _switch_action(step: int) -> void:
	var actions: Array = []
	if _recipe_action_available():
		actions.append(_recipe_button)
	actions.append(_copy_button)
	actions.append(_export_button)
	var index := 0
	for i in actions.size():
		if (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	(actions[next] as Button).grab_focus()


func _activate_action() -> void:
	if _recipe_button != null and _recipe_button.visible and _recipe_button.has_focus():
		_request_recipe_switch()
	elif _copy_button != null and _copy_button.has_focus():
		copy_production()
	elif _export_button != null and _export_button.has_focus():
		export_production()


func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	var logical_code := code
	if is_layout_rtl():
		if code == KEY_LEFT:
			logical_code = KEY_RIGHT
		elif code == KEY_RIGHT:
			logical_code = KEY_LEFT
	if ctrl and not shift and logical_code == KEY_C:
		copy_production()
		return true
	if has_action_focus():
		if not shift and logical_code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
			_activate_action()
			return true
		if not shift and not ctrl and logical_code == KEY_LEFT:
			_switch_action(-1)
			return true
		if not shift and not ctrl and logical_code == KEY_RIGHT:
			_switch_action(1)
			return true
	return false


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


func _has_entries() -> bool:
	return bool(_state.get("ok", false)) and bool(_state.get("open", false)) \
		and not _all_sites.is_empty()


func _missing_status() -> String:
	if not bool(_state.get("ok", false)):
		return "unavailable"
	if not is_visible_in_tree():
		return "closed"
	if not bool(_state.get("open", false)):
		return "store_closed"
	if _all_sites.is_empty():
		return "empty"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.production.copy_empty" if is_copy
			else "base.ui.production.export_empty",
			"No industry sites to copy." if is_copy
			else "No industry sites to export."
		)
	if status == "closed":
		return _t(
			"base.ui.production.copy_closed" if is_copy
			else "base.ui.production.export_closed",
			"Production panel closed; nothing to copy." if is_copy
			else "Production panel closed; nothing to export."
		)
	if status == "store_closed":
		return _t(
			"base.ui.production.copy_store_closed" if is_copy
			else "base.ui.production.export_store_closed",
			"Industry store closed; nothing to copy." if is_copy
			else "Industry store closed; nothing to export."
		)
	return _t(
		"base.ui.production.copy_unavailable" if is_copy
		else "base.ui.production.export_unavailable",
		"Production data unavailable; nothing to copy." if is_copy
		else "Production data unavailable; nothing to export."
	)


func export_columns() -> Array:
	return [
		_t("base.ui.production.export.column.id", "ID"),
		_t("base.ui.production.export.column.name", "Name"),
		_t("base.ui.production.export.column.blueprint", "Blueprint"),
		_t("base.ui.production.export.column.kind", "Kind"),
		_t("base.ui.production.export.column.status", "Status"),
		_t("base.ui.production.export.column.active", "Active"),
		_t("base.ui.production.export.column.reason", "Reason"),
		_t("base.ui.production.export.column.workers", "Workers"),
		_t("base.ui.production.export.column.slots", "Slots"),
		_t("base.ui.production.export.column.condition", "Condition"),
		_t("base.ui.production.export.column.condition_factor", "Condition factor"),
		_t("base.ui.production.export.column.output_per_worker", "Output/worker/day"),
		_t("base.ui.production.export.column.output_per_day", "Output/day"),
		_t("base.ui.production.export.column.produced_per_day", "Produced/day"),
		_t("base.ui.production.export.column.lifetime_produced", "Lifetime produced"),
		_t("base.ui.production.export.column.inputs_per_day", "Inputs/day"),
		_t("base.ui.production.export.column.stock", "Stock"),
		_t("base.ui.production.export.column.missing", "Missing"),
	]


## Every modeled industry site in deterministic model order (placement id
## ascending, then name ascending, kind ascending, input order tie),
## independent of the current site filter, sort mode, 12-row display cap, and
## payload order. Absent or non-finite fields stay `—` and a localized reason
## joins the Missing cell.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_entries():
		return rows
	var ordered: Array = []
	for index in _all_sites.size():
		ordered.append({"site": _all_sites[index], "orig": index})
	ordered.sort_custom(_export_site_less)
	for raw_entry in ordered:
		var site: Dictionary = (raw_entry as Dictionary).get("site", {})
		rows.append(_build_export_row(site))
	return rows


func _export_site_less(a: Dictionary, b: Dictionary) -> bool:
	var site_a: Dictionary = a.get("site", {})
	var site_b: Dictionary = b.get("site", {})
	var id_a := int(site_a.get("placement_id", 0))
	var id_b := int(site_b.get("placement_id", 0))
	if id_a != id_b:
		return id_a < id_b
	var name_a := str(site_a.get("name", ""))
	var name_b := str(site_b.get("name", ""))
	if name_a != name_b:
		return name_a < name_b
	var kind_a := str(site_a.get("kind", ""))
	var kind_b := str(site_b.get("kind", ""))
	if kind_a != kind_b:
		return kind_a < kind_b
	return int(a.get("orig", 0)) < int(b.get("orig", 0))


func _site_text(site: Dictionary, key: String) -> String:
	var value = site.get(key, null)
	if value is String or value is StringName:
		return str(value).strip_edges()
	return ""


func _build_export_row(site: Dictionary) -> Array:
	var missing: PackedStringArray = PackedStringArray()
	var id_number = _number_or_null(site.get("placement_id", null))
	var id_value := int(id_number) if id_number != null else -1
	var id_text := _fmt_int(id_value) if id_value >= 0 else DASH
	if id_text == DASH:
		missing.append(_t("base.ui.production.missing.id", "Site id unavailable."))
	var name_raw := _site_text(site, "name")
	var name_text := name_raw if not name_raw.is_empty() else DASH
	if name_text == DASH:
		missing.append(_t("base.ui.production.missing.name", "Building name unavailable."))
	var blueprint_raw := _site_text(site, "blueprint_id")
	var blueprint_text := blueprint_raw if not blueprint_raw.is_empty() else DASH
	if blueprint_text == DASH:
		missing.append(_t("base.ui.production.missing.blueprint", "Blueprint unavailable."))
	var kind_code := _site_text(site, "kind")
	var kind_text := _kind_label(kind_code) if not kind_code.is_empty() else DASH
	if kind_text == DASH:
		missing.append(_t("base.ui.production.missing.kind", "Industry kind unavailable."))
	var status_code := _site_text(site, "status")
	var status_text := DASH
	var active_text := DASH
	if not status_code.is_empty():
		status_text = _status_label(status_code)
		if status_code == "working":
			active_text = _t("base.ui.production.export.yes", "Yes")
		elif status_code in ["stalled", "no_workers", "no_power", "missing"]:
			active_text = _t("base.ui.production.export.no", "No")
		else:
			active_text = DASH
			missing.append(_t("base.ui.production.missing.active", "Active flag unavailable."))
	else:
		missing.append(_t("base.ui.production.missing.status", "Status unavailable."))
	var reason_code := _site_text(site, "reason")
	var reason_text := DASH
	if not reason_code.is_empty():
		reason_text = _reason_label(reason_code)
	elif status_code in ["stalled", "no_workers", "no_power", "missing"]:
		missing.append(_t("base.ui.production.missing.reason", "Shortage reason unavailable."))
	var workers_value = _number_or_null(site.get("workers", null))
	var workers_text := DASH
	if workers_value != null:
		workers_text = _fmt_int(roundi(float(workers_value)))
	else:
		missing.append(_t("base.ui.production.missing.workers", "Worker count unavailable."))
	var slots_value = _number_or_null(site.get("slots", null))
	var slots_text := DASH
	if slots_value != null:
		slots_text = _fmt_rate(float(slots_value))
	else:
		missing.append(_t("base.ui.production.missing.slots", "Job slots unavailable."))
	var condition_value = _number_or_null(site.get("condition", null))
	var condition_text := DASH
	if condition_value != null:
		condition_text = _fmt_float(
			clampf(float(condition_value), 0.0, 1.0) * 100.0, 0
		) + "%"
	else:
		missing.append(_t("base.ui.production.missing.condition", "Condition unavailable."))
	var factor_value = _number_or_null(site.get("condition_factor", null))
	var factor_text := DASH
	if factor_value != null:
		factor_text = _fmt_float(
			clampf(float(factor_value), 0.0, 1.0) * 100.0, 0
		) + "%"
	else:
		missing.append(_t(
			"base.ui.production.missing.condition_factor",
			"Condition factor unavailable."
		))
	var worker_flow := _format_export_flow(site.get("output_per_worker_day", null), missing)
	var day_flow := _format_export_flow(site.get("output_per_day", null), missing)
	var produced_value = _number_or_null(site.get("produced_per_day", null))
	var produced_text := _fmt_rate(float(produced_value)) if produced_value != null else DASH
	if produced_value == null:
		missing.append(_t(
			"base.ui.production.missing.produced",
			"Produced per day unavailable."
		))
	var lifetime_value = _number_or_null(site.get("lifetime_produced", null))
	var lifetime_text := _fmt_rate(float(lifetime_value)) if lifetime_value != null else DASH
	if lifetime_value == null:
		missing.append(_t(
			"base.ui.production.missing.lifetime",
			"Lifetime production unavailable."
		))
	var inputs_text := _format_export_inputs(site.get("input_per_day", null), missing)
	var stock_text := DASH
	var stock_value = _number_or_null(site.get("stock", null))
	var stock_tracked := bool(site.get("stock_tracked", false))
	if stock_value != null and stock_tracked:
		stock_text = _fmt_rate(float(stock_value))
	else:
		missing.append(_t(
			"base.ui.production.missing.stock",
			"Per-site stock not tracked; city stockpile authoritative."
		))
	var missing_text := DASH if missing.is_empty() else " ".join(missing)
	return [
		id_text,
		name_text,
		blueprint_text,
		kind_text,
		status_text,
		active_text,
		reason_text,
		workers_text,
		slots_text,
		condition_text,
		factor_text,
		worker_flow,
		day_flow,
		produced_text,
		lifetime_text,
		inputs_text,
		stock_text,
		missing_text,
	]


func _kind_label(code: String) -> String:
	if code.is_empty():
		return DASH
	return _t("base.ui.production.kind.%s" % code, code.capitalize())


func _status_label(code: String) -> String:
	if code.is_empty():
		return DASH
	return _t("base.ui.production.status.%s" % code, code.capitalize())


func _format_export_flow(value, missing: PackedStringArray) -> String:
	if not (value is Dictionary):
		missing.append(_t(
			"base.ui.production.missing.output",
			"Output rates unavailable."
		))
		return DASH
	var flow: Dictionary = value
	if flow.is_empty():
		missing.append(_t(
			"base.ui.production.missing.output",
			"Output rates unavailable."
		))
		return DASH
	var parts: PackedStringArray = PackedStringArray()
	var any_missing := false
	for key in RESOURCE_KEYS:
		var amount = _number_or_null(flow.get(key, null))
		var resource := _resource_name(key)
		if amount == null:
			parts.append("%s %s" % [resource, DASH])
			any_missing = true
		else:
			parts.append("%s %s" % [resource, _fmt_rate(float(amount))])
	if any_missing:
		missing.append(_t(
			"base.ui.production.missing.output_partial",
			"Some output rates unavailable."
		))
	return " · ".join(parts)


func _format_export_inputs(value, missing: PackedStringArray) -> String:
	if not (value is Dictionary):
		missing.append(_t(
			"base.ui.production.missing.inputs",
			"Recipe inputs not modelled."
		))
		return DASH
	var inputs: Dictionary = value
	if inputs.is_empty():
		missing.append(_t(
			"base.ui.production.missing.inputs",
			"Recipe inputs not modelled."
		))
		return DASH
	var keys: Array = []
	for key in inputs.keys():
		keys.append(str(key))
	keys.sort()
	var parts: PackedStringArray = PackedStringArray()
	for key in keys:
		var amount = _number_or_null(inputs.get(key, null))
		var name_text := _resource_name(key)
		if amount == null:
			parts.append("%s %s" % [name_text, DASH])
			missing.append(_t(
				"base.ui.production.missing.inputs_partial",
				"Some input rates unavailable."
			))
		else:
			parts.append("%s %s" % [name_text, _fmt_rate(float(amount))])
	return " · ".join(parts)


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
	if not _has_entries():
		return ""
	var summary := _summary.text
	if summary.is_empty() or summary == DASH:
		summary = _t(
			"base.ui.production.summary",
			"{sites} sites · {working} working · {stalled} stalled · {workers}/{slots} workers",
			{
				"sites": _fmt_int(int(_state.get("site_count", 0))),
				"working": _fmt_int(int(_state.get("working_sites", 0))),
				"stalled": _fmt_int(int(_state.get("stalled_sites", 0))),
				"workers": _fmt_int(int(_state.get("total_workers", 0))),
				"slots": _fmt_int(int(_state.get("total_slots", 0))),
			}
		)
	var summary_line := _t(
		"base.ui.production.export.summary",
		"{title} — {summary}",
		{"title": _title.text, "summary": summary}
	)
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	return "# " + summary_line.replace("\n", " ") + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _has_entries():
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


## Record every modeled industry site as TSV in the clipboard (headless
## reports the unavailable clipboard instead of pretending it wrote).
## Unavailable, closed, and empty states refuse with explicit status and no text.
func copy_production() -> Dictionary:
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
	var msg: String
	if result["status"] == "copied":
		msg = _t(
			"base.ui.production.copied",
			"Copied {rows} industry site rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.production.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} industry site rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled industry site list as deterministic TSV. Writes
## through a `.tmp` sibling plus rename so a partial file never appears under
## the final name. Unavailable/closed/empty/oversized panels refuse before any
## filesystem write. `path` overrides `user://exports/production.tsv`.
func export_production(path: String = "") -> Dictionary:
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
			"base.ui.production.export_too_large",
			"Production sites too large to export."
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
			"base.ui.production.export_failed",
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
		"base.ui.production.exported",
		"Exported {rows} industry site rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	copy_production()


func _on_export_pressed() -> void:
	export_production()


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
		"recipe": str(_recipe_button.accessibility_name) if _recipe_button != null else "",
		"recipe_desc": str(_recipe_button.accessibility_description) if _recipe_button != null else "",
		"copy": str(_copy_button.accessibility_name) if _copy_button != null else "",
		"copy_desc": str(_copy_button.accessibility_description) if _copy_button != null else "",
		"export": str(_export_button.accessibility_name) if _export_button != null else "",
		"export_desc": str(_export_button.accessibility_description) if _export_button != null else "",
		"status": str(_status.accessibility_name) if _status != null else "",
		"live_level": int(_a11y.accessibility_live),
	}


func _render_state(previous_action: String = "") -> void:
	_refresh_titles()
	var ok := bool(_state.get("ok", false))
	var open := bool(_state.get("open", false))
	var empty := bool(_state.get("empty", false))
	var populated_actions := ok and open and not _all_sites.is_empty()
	if _action_bar != null:
		_action_bar.visible = populated_actions
	if _copy_button != null:
		_copy_button.disabled = not populated_actions
	if _export_button != null:
		_export_button.disabled = not populated_actions
	_refresh_recipe_button()
	if not populated_actions:
		_release_action_focus()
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
	if populated_actions and previous_action != "" and focused_action().is_empty():
		if previous_action == "recipe":
			if not focus_recipe():
				focus_copy()
		elif previous_action == "copy":
			focus_copy()
		else:
			focus_export()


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
	_hint.text = _t(
		"base.ui.production.hint", "Enter: details · Ctrl+C copies")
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
	if _copy_button != null:
		_copy_button.text = _t("base.ui.production.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(
			_t(
				"base.ui.production.copy_desc",
				"Copy all industry sites as TSV."
			),
			A11Y_DESCRIPTION_LIMIT
		)
	if _export_button != null:
		_export_button.text = _t(
			"base.ui.production.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(
			_t(
				"base.ui.production.export_desc",
				"Save all industry sites as a TSV file."
			),
			A11Y_DESCRIPTION_LIMIT
		)
	if _status != null and not _status_text.is_empty():
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)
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
	if _action_bar != null:
		_action_bar.visible = false
	if _recipe_button != null:
		_recipe_button.visible = false
		_recipe_button.disabled = true
	if _copy_button != null:
		_copy_button.disabled = true
	if _export_button != null:
		_export_button.disabled = true
	_release_action_focus()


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


## Esc inside the search field asks the host to close the dashboard, matching
## the panel's keyboard contract even though LineEdit consumes Escape before
## unhandled input.
func _on_search_gui_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	var code := key.keycode if key.keycode != 0 else key.physical_keycode
	if code == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		escape_requested.emit()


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
	var recipes_value = source.get("recipes", [])
	var recipes: Array = recipes_value if recipes_value is Array else []
	_recipes.text = _format_recipes(recipes, open)
	_recipes.accessibility_name = _clip(_recipes.text, A11Y_NAME_LIMIT)
	_recipes.accessibility_description = _clip(_recipes.text, A11Y_DESCRIPTION_LIMIT)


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


func _format_recipes(rows: Array, open: bool) -> String:
	if not open or rows.is_empty():
		return _t("base.ui.production.recipes_none", "Recipes: —")
	var parts: PackedStringArray = PackedStringArray()
	for row in rows:
		if not (row is Dictionary):
			continue
		var entry: Dictionary = row
		var name := str(entry.get("name", entry.get("id", "")))
		var produced = _number_or_null(entry.get("produced_per_day", null))
		var consumed = _number_or_null(entry.get("consumed_per_day", null))
		if name.is_empty() or produced == null or consumed == null:
			continue
		var item := _t(
			"base.ui.production.recipe_item",
			"{name} {produced}/d · in {consumed}/d",
			{
				"name": name,
				"produced": _fmt_rate(float(produced)),
				"consumed": _fmt_rate(float(consumed)),
			}
		)
		var reason := str(entry.get("reason", ""))
		if not reason.is_empty():
			item += " (%s)" % _reason_label(reason)
		parts.append(item)
	if parts.is_empty():
		return _t("base.ui.production.recipes_none", "Recipes: —")
	return _t(
		"base.ui.production.recipes",
		"Recipes: {items}",
		{"items": " · ".join(parts)}
	)


func _format_recipe_flows(value) -> String:
	if not (value is Array):
		return DASH
	var parts: PackedStringArray = PackedStringArray()
	for flow in value:
		if not (flow is Dictionary):
			continue
		var entry: Dictionary = flow
		var good := str(entry.get("good", ""))
		var amount = _number_or_null(entry.get("amount", null))
		if good.is_empty() or amount == null:
			continue
		parts.append("%s %s" % [_resource_name(good), _fmt_rate(float(amount))])
	if parts.is_empty():
		return DASH
	return " · ".join(parts)


func _format_site_recipe(recipe: Dictionary) -> String:
	var name := str(recipe.get("name", recipe.get("id", "")))
	var text := _t(
		"base.ui.production.site.recipe",
		"Recipe {name}: in {inputs} · out {outputs}",
		{
			"name": name,
			"inputs": _format_recipe_flows(recipe.get("inputs_per_day", [])),
			"outputs": _format_recipe_flows(recipe.get("outputs_per_day", [])),
		}
	)
	var reason := str(recipe.get("stalled_reason", ""))
	if not reason.is_empty():
		text += " · %s" % _reason_label(reason)
	return text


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
			Design.set_color_role(button, &"font_color", DETAIL_ROLE)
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
			var role := TEXT_ROLE
			if status_code == "surplus":
				role = SURPLUS_ROLE
			elif status_code == "deficit":
				role = DEFICIT_ROLE
			Design.set_color_role(button, &"font_color", role)
		var expanded := bool(_stock_expanded.get(key, false)) and available
		if not available:
			_stock_expanded[key] = false
		button.text = "%s %s" % [_row_marker(expanded), row_text]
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
		button.text = "%s %s" % [_row_marker(expanded), row_text]
		Design.set_color_role(
			button, &"font_color",
			DETAIL_ROLE if status_code != "working" else TEXT_ROLE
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
	var recipe_value = site.get("recipe", null)
	if recipe_value is Dictionary:
		detail_text += "\n" + _format_site_recipe(recipe_value)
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
	var recipe_value = site.get("recipe", null)
	if recipe_value is Dictionary:
		var outputs_value = (recipe_value as Dictionary).get("outputs_per_day", [])
		if outputs_value is Array:
			for flow in outputs_value:
				if not (flow is Dictionary):
					continue
				var good := str((flow as Dictionary).get("good", ""))
				var amount = _number_or_null((flow as Dictionary).get("amount", null))
				if good.is_empty() or amount == null or RESOURCE_KEYS.has(good):
					continue
				parts.append(_t(
					"base.ui.production.output_item",
					"{name} {amount}/day",
					{
						"name": _resource_name(good),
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
		button.text = "%s %s" % [_row_marker(expanded), row_text]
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
		button.text = "%s %s" % [_row_marker(expanded), row_text]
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
	if not is_inside_tree():
		return
	_wire_action_neighbors()
	if _rows.is_empty():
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
		if is_layout_rtl():
			_clear_button.focus_neighbor_left = _sort_button.get_path()
			_clear_button.focus_neighbor_right = _search_edit.get_path()
		else:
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


func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	var recipe_on := _recipe_action_available()
	if recipe_on:
		_recipe_button.focus_neighbor_left = _export_button.get_path()
		_recipe_button.focus_neighbor_right = _copy_button.get_path()
		_copy_button.focus_neighbor_left = _recipe_button.get_path()
		_copy_button.focus_neighbor_right = _export_button.get_path()
		_export_button.focus_neighbor_left = _copy_button.get_path()
		_export_button.focus_neighbor_right = _recipe_button.get_path()
	else:
		_copy_button.focus_neighbor_left = _export_button.get_path()
		_copy_button.focus_neighbor_right = _export_button.get_path()
		_export_button.focus_neighbor_left = _copy_button.get_path()
		_export_button.focus_neighbor_right = _copy_button.get_path()
	if _rows.is_empty():
		var fallback: Control = _search_edit \
			if filter_visible() and _search_edit != null else _copy_button
		_copy_button.focus_neighbor_top = fallback.get_path()
		_export_button.focus_neighbor_top = fallback.get_path()
		if _recipe_button != null:
			_recipe_button.focus_neighbor_top = fallback.get_path()
			_recipe_button.focus_neighbor_bottom = fallback.get_path()
		_copy_button.focus_neighbor_bottom = fallback.get_path()
		_export_button.focus_neighbor_bottom = fallback.get_path()
		return
	var last_row: Control = _rows[_rows.size() - 1]
	var bottom: Control = _rows[0]
	if filter_visible() and _search_edit != null:
		bottom = _search_edit
	_copy_button.focus_neighbor_top = last_row.get_path()
	_export_button.focus_neighbor_top = last_row.get_path()
	_copy_button.focus_neighbor_bottom = bottom.get_path()
	_export_button.focus_neighbor_bottom = bottom.get_path()
	if _recipe_button != null:
		_recipe_button.focus_neighbor_top = last_row.get_path()
		_recipe_button.focus_neighbor_bottom = bottom.get_path()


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
		"missing_inputs": "Recipe inputs missing",
		"output_full": "Output storage full",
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


func _announce(text: String, kind: String = "summary") -> void:
	var message := _clip(text, A11Y_DESCRIPTION_LIMIT)
	if message.is_empty():
		return
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_a11y.text = message
	_a11y.accessibility_name = _clip(message, A11Y_NAME_LIMIT)
	_a11y.accessibility_description = _clip(message, A11Y_DESCRIPTION_LIMIT)
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _row_marker(expanded: bool) -> String:
	if expanded:
		return "▾"
	return "◂" if is_layout_rtl() else "▸"


func _make_row_button(button_name: String) -> Button:
	var button := Button.new()
	button.name = button_name
	button.focus_mode = Control.FOCUS_ALL
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.custom_minimum_size = Vector2(0.0, 22.0)
	button.clip_text = true
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.add_theme_font_size_override("font_size", 13)
	button.text_direction = Control.TEXT_DIRECTION_LTR
	Design.set_color_role(button, &"font_color", TEXT_ROLE)
	Design.set_color_role(button, &"font_focus_color", TEXT_ROLE)
	Design.set_color_role(button, &"font_hover_color", TEXT_ROLE)
	button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	Design.set_style_role(button, &"focus", func() -> StyleBox: return _make_focus_ring())
	return button


func _make_detail_label(label_name: String) -> Label:
	var detail := Label.new()
	detail.name = label_name
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail.add_theme_font_size_override("font_size", 11)
	detail.text_direction = Control.TEXT_DIRECTION_LTR
	Design.set_color_role(detail, &"font_color", DETAIL_ROLE)
	detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	detail.focus_mode = Control.FOCUS_NONE
	return detail


func _make_focus_ring() -> StyleBoxFlat:
	return Design.box(Color(Design.accent(), 0.14), Design.focus(), 2, 5, Vector4.ZERO)


func _make_field_box(focus: bool) -> StyleBoxFlat:
	if focus:
		return Design.box(Design.surface(), Design.focus(), 2, 4, Vector4(4, 4, 4, 4))
	return Design.box(
		Color(Design.surface_alt(), 0.78),
		Color(Design.border_strong(), 0.9),
		1, 4, Vector4(4, 4, 4, 4)
	)


func _make_button_box(focus: bool) -> StyleBoxFlat:
	if focus:
		return Design.box(Color(Design.accent(), 0.14), Design.focus(), 2, 4, Vector4(5, 5, 5, 5))
	return Design.box(
		Color(Design.surface_alt(), 0.72),
		Color(Design.border_strong(), 0.9),
		1, 4, Vector4(5, 5, 5, 5)
	)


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
