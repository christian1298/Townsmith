extends VBoxContainer

## Read-only "Zone mix" section for the F1 city dashboard.
##
## Consumes the deterministic `zone_mix_state(seed)` payload from the bridge:
## city-wide painted-zone counts plus per-settlement counts attributed by each
## 4 m cell's world centre (nearest containing settlement, lower id on an exact
## tie; cells outside every settlement stay in the city-wide total only). When
## a settlement is selected the section shows that settlement's mix and labels
## the attribution rule; otherwise it shows the city-wide total. With no
## painted cells the rows read `—` and a named empty state appears. The section
## never runs simulation and never writes a store or a save.

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const DASH := "—"
const ZONE_ORDER: Array[String] = [
	"residential", "commercial", "industrial", "park",
]

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

var _i18n
var _title: Label
var _scope: Label
var _rows: Array[Button] = []
var _row_by_key: Dictionary = {}
var _empty: Label
var _total: Label
var _mix: Label
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _scope_a11y := ""
var _state: Dictionary = {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "ZoneMixTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_scope = Label.new()
	_scope.name = "ZoneMixScope"
	_scope.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_scope.add_theme_font_size_override("font_size", 12)
	_scope.add_theme_color_override("font_color", DETAIL_COLOR)
	_scope.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scope.focus_mode = Control.FOCUS_NONE
	add_child(_scope)

	for key in ZONE_ORDER:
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
		button.set_meta("zone_mix_key", key)
		button.pressed.connect(_on_row_pressed.bind(key))
		add_child(button)
		_rows.append(button)
		_row_by_key[key] = button
		_a11y_names[key] = ""
		_a11y_descriptions[key] = ""

	_total = Label.new()
	_total.name = "ZoneMixTotal"
	_total.add_theme_font_size_override("font_size", 13)
	_total.add_theme_color_override("font_color", TEXT_COLOR)
	_total.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_total.focus_mode = Control.FOCUS_NONE
	add_child(_total)

	_mix = Label.new()
	_mix.name = "ZoneMixContext"
	_mix.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mix.add_theme_font_size_override("font_size", 11)
	_mix.add_theme_color_override("font_color", DETAIL_COLOR)
	_mix.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mix.focus_mode = Control.FOCUS_NONE
	add_child(_mix)

	_empty = Label.new()
	_empty.name = "ZoneMixEmpty"
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.add_theme_font_size_override("font_size", 12)
	_empty.add_theme_color_override("font_color", DETAIL_COLOR)
	_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty.focus_mode = Control.FOCUS_NONE
	_empty.visible = false
	add_child(_empty)

	_refresh_titles()


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if not _state.is_empty():
		_render_state(_state)


## Rewrite the section from one `zone_mix_state(seed)` payload. A negative
## `selected_settlement_id` shows the city-wide total; otherwise the matching
## settlement record's counts are shown and labelled with the attribution rule.
## Returns the parsed state for the caller and the smoke.
func refresh(data: Dictionary, selected_settlement_id: int = -1) -> Dictionary:
	_refresh_titles()
	var ok := bool(data.get("ok", false))
	var scope := "city"
	var settlement_name := ""
	var available := false
	var counts := _parse_counts({})
	var mix_source = {}
	if selected_settlement_id >= 0:
		scope = "settlement"
		var entries_value = data.get("settlements", [])
		var entries: Array = entries_value if entries_value is Array else []
		var entry: Dictionary = {}
		for item in entries:
			if item is Dictionary and int(item.get("id", -1)) == selected_settlement_id:
				entry = item
				break
		if not entry.is_empty():
			available = ok
			settlement_name = str(entry.get("name", ""))
			counts = _parse_counts(entry.get("counts", {}))
			var entry_mix = entry.get("mix", {})
			if entry_mix is Dictionary:
				mix_source = entry_mix
	else:
		available = ok
		counts = _parse_counts(data.get("counts", {}))
		var data_mix = data.get("mix", {})
		if data_mix is Dictionary:
			mix_source = data_mix
	var total := int(counts.get("total", 0))
	var mix_info := _mix_from_counts(counts, mix_source)
	var state := {
		"ok": available,
		"scope": scope,
		"settlement_id": selected_settlement_id,
		"settlement_name": settlement_name,
		"available": available,
		"empty": available and total == 0,
		"total": total,
		"counts": counts,
		"home_cells": mix_info["home_cells"],
		"work_cells": mix_info["work_cells"],
		"home_share": mix_info["home_share"],
		"work_share": mix_info["work_share"],
	}
	_render_state(state)
	return _state.duplicate(true)


func state() -> Dictionary:
	return _state.duplicate(true)


func title_text() -> String:
	return _title.text


func scope_text() -> String:
	return _scope.text


func row_text(key: String) -> String:
	var button = _row_by_key.get(key, null)
	return str(button.text) if button != null else ""


func row_a11y_name(key: String) -> String:
	return str(_a11y_names.get(key, ""))


func row_a11y_description(key: String) -> String:
	return str(_a11y_descriptions.get(key, ""))


func total_text() -> String:
	return _total.text


func mix_text() -> String:
	return _mix.text


func empty_text() -> String:
	return _empty.text


func empty_visible() -> bool:
	return _empty.visible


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


## Handle the pad actions the section owns. Rows are read-only, so Accept only
## reports focus; the host closes the dashboard on `ui_cancel`.
func handle_pad(action: String) -> bool:
	match action:
		"ui_up":
			move_focus(-1)
			return true
		"ui_down":
			move_focus(1)
			return true
		"ui_accept":
			return has_row_focus()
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


func _render_state(state: Dictionary) -> void:
	_title.text = _t("base.ui.zone_mix.title", "Zone mix")
	_title.accessibility_name = _clip(
		_t("base.ui.zone_mix.a11y.title", "Zone mix"),
		A11Y_NAME_LIMIT
	)

	var available := bool(state.get("available", false))
	var empty := bool(state.get("empty", false))
	var total := int(state.get("total", 0))
	var scope := str(state.get("scope", "city"))
	var settlement_name := str(state.get("settlement_name", ""))
	var scope_key := "base.ui.zone_mix.scope_city"
	var scope_fallback := "Total city · all painted cells"
	var scope_a11y_key := "base.ui.zone_mix.a11y.scope_city"
	var scope_a11y_fallback := "Zone mix, total city, all painted cells"
	var scope_params := {}
	if not available:
		scope_key = "base.ui.zone_mix.scope_unavailable"
		scope_fallback = "Zone mix unavailable"
	elif scope == "settlement":
		scope_key = "base.ui.zone_mix.scope_settlement"
		scope_fallback = "Settlement: {name} · cells attributed by centre"
		scope_a11y_key = "base.ui.zone_mix.a11y.scope_settlement"
		scope_a11y_fallback = "Zone mix for {name}, cells attributed by centre"
		if settlement_name.is_empty():
			settlement_name = "#%d" % int(state.get("settlement_id", 0))
		scope_params = {"name": settlement_name}
	_scope.text = _t(scope_key, scope_fallback, scope_params)
	var scope_a11y_text := _t(scope_a11y_key, scope_a11y_fallback, scope_params) \
		if available else _scope.text
	_scope.accessibility_name = _clip(scope_a11y_text, A11Y_NAME_LIMIT)
	_scope_a11y = _clip(scope_a11y_text, A11Y_DESCRIPTION_LIMIT)

	var counts: Dictionary = state.get("counts", {})
	var has_rows := available and total > 0
	for index in ZONE_ORDER.size():
		var key := ZONE_ORDER[index]
		var row_name := _t("base.ui.world.zone_%s" % key, key.capitalize())
		var row_text_value := ""
		var a11y_name_text := ""
		if has_rows:
			var count := int(counts.get(key, 0))
			var percent := _fmt_float(float(count) * 100.0 / float(total), 0)
			row_text_value = _t("base.ui.zone_mix.row", "{name}: {count} cells · {percent}%", {
				"name": row_name,
				"count": _fmt_int(count),
				"percent": percent,
			})
			a11y_name_text = _t("base.ui.zone_mix.a11y.row", "{name}: {count} cells, {percent}%", {
				"name": row_name,
				"count": _fmt_int(count),
				"percent": percent,
			})
		else:
			row_text_value = _t("base.ui.zone_mix.row_unavailable", "{name}: {value}", {
				"name": row_name,
				"value": DASH,
			})
			a11y_name_text = _t("base.ui.zone_mix.a11y.row_unavailable", "{name}: not available", {
				"name": row_name,
			})
		var button: Button = _rows[index]
		button.text = row_text_value
		button.add_theme_color_override("font_color", TEXT_COLOR if has_rows else DETAIL_COLOR)
		_a11y_names[key] = _clip(a11y_name_text, A11Y_NAME_LIMIT)
		_a11y_descriptions[key] = _scope_a11y
		button.accessibility_name = _a11y_names[key]
		button.accessibility_description = _a11y_descriptions[key]

	if has_rows:
		var count_text := _fmt_int(total)
		_total.text = _t("base.ui.zone_mix.total", "Total zoned cells: {count}", {"count": count_text})
		_total.accessibility_name = _clip(
			_t("base.ui.zone_mix.a11y.total", "Total zoned cells: {count}", {"count": count_text}),
			A11Y_NAME_LIMIT
		)
	else:
		_total.text = _t("base.ui.zone_mix.total_unavailable", "Total zoned cells: {value}", {"value": DASH})
		_total.accessibility_name = _clip(
			_t("base.ui.zone_mix.a11y.total_unavailable", "Total zoned cells: not available"),
			A11Y_NAME_LIMIT
		)

	var home_cells := int(state.get("home_cells", 0))
	var work_cells := int(state.get("work_cells", 0))
	if has_rows and home_cells + work_cells > 0:
		var home_pct := _fmt_float(clampf(float(state.get("home_share", 0.0)), 0.0, 1.0) * 100.0, 0)
		var work_pct := _fmt_float(clampf(float(state.get("work_share", 0.0)), 0.0, 1.0) * 100.0, 0)
		_mix.text = _t("base.ui.zone_mix.mix", "Home {home}% · Work {work}% · park neutral", {
			"home": home_pct,
			"work": work_pct,
		})
		_mix.accessibility_name = _clip(
			_t("base.ui.zone_mix.a11y.mix", "Home {home} percent, work {work} percent, park neutral", {
				"home": home_pct,
				"work": work_pct,
			}),
			A11Y_NAME_LIMIT
		)
	else:
		_mix.text = _t("base.ui.zone_mix.mix_unavailable", "Home/work mix: {value}", {"value": DASH})
		_mix.accessibility_name = _clip(
			_t("base.ui.zone_mix.a11y.mix_unavailable", "Home and work mix: not available"),
			A11Y_NAME_LIMIT
		)

	_empty.visible = empty
	if empty:
		_empty.text = _t("base.ui.zone_mix.empty", "No zoned cells yet")
		_empty.accessibility_name = _clip(
			_t("base.ui.zone_mix.a11y.empty", "No zoned cells yet"),
			A11Y_NAME_LIMIT
		)
	else:
		_empty.text = ""
		_empty.accessibility_name = ""

	_state = state


func _refresh_titles() -> void:
	_title.text = _t("base.ui.zone_mix.title", "Zone mix")
	_title.accessibility_name = _clip(
		_t("base.ui.zone_mix.a11y.title", "Zone mix"),
		A11Y_NAME_LIMIT
	)
	if _scope.text.is_empty():
		_scope.text = _t("base.ui.zone_mix.scope_city", "Total city · all painted cells")


func _on_row_pressed(key: String) -> void:
	var button = _row_by_key.get(key, null)
	if button != null:
		button.grab_focus()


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


func _parse_counts(source) -> Dictionary:
	return parse_zone_counts(source)


## Shared read-only count parser for the dashboard and standalone district
## overview. Non-negative integer counts only; `total` is recomputed from the
## four kinds so a malformed payload can never make percentages disagree.
static func parse_zone_counts(source) -> Dictionary:
	var counts: Dictionary = {}
	var total := 0
	for key in ZONE_ORDER:
		var value := 0
		if source is Dictionary:
			value = maxi(_int_or_zero(source.get(key, 0)), 0)
		counts[key] = value
		total += value
	counts["total"] = total
	return counts


## Deterministic integer percentages for the four kinds.
##
## Uses largest remainder (Hamilton) in stable `ZONE_ORDER`: each kind gets
## floor(count * 100 / total), then the leftover points go to the largest
## remainders, ties broken by `ZONE_ORDER`. For any positive total the four
## values sum to exactly 100; for total <= 0 every value is 0 (callers render
## a dash/empty state instead of a fabricated percentage).
static func largest_remainder_percentages(counts: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	var total := 0
	for key in ZONE_ORDER:
		var count := maxi(_int_or_zero(counts.get(key, 0)), 0)
		result[key] = 0
		total += count
	if total <= 0:
		return result
	var remainders: Dictionary = {}
	var assigned := 0
	for key in ZONE_ORDER:
		var scaled := maxi(_int_or_zero(counts.get(key, 0)), 0) * 100
		var base := scaled / total
		result[key] = base
		assigned += base
		remainders[key] = scaled % total
	var remaining := 100 - assigned
	while remaining > 0:
		var best := ""
		for key in ZONE_ORDER:
			if int(remainders[key]) <= 0:
				continue
			if best.is_empty() or int(remainders[key]) > int(remainders[best]):
				best = key
		if best.is_empty():
			break
		result[best] = int(result[best]) + 1
		remainders[best] = 0
		remaining -= 1
	return result


func _mix_from_counts(counts: Dictionary, source) -> Dictionary:
	var home_cells := int(counts.get("residential", 0))
	var work_cells := int(counts.get("commercial", 0)) + int(counts.get("industrial", 0))
	var home_share := 0.0
	var work_share := 0.0
	var denominator := home_cells + work_cells
	if denominator > 0:
		home_share = float(home_cells) / float(denominator)
		work_share = float(work_cells) / float(denominator)
	if source is Dictionary and int(source.get("total", 0)) == int(counts.get("total", 0)):
		if source.has("home_cells") or source.has("work_cells"):
			home_cells = maxi(_int_or_zero(source.get("home_cells", home_cells)), 0)
			work_cells = maxi(_int_or_zero(source.get("work_cells", work_cells)), 0)
		denominator = home_cells + work_cells
		if denominator > 0:
			var home_value = source.get("home_share", null)
			var work_value = source.get("work_share", null)
			if home_value is float and is_finite(float(home_value)):
				home_share = clampf(float(home_value), 0.0, 1.0)
			if work_value is float and is_finite(float(work_value)):
				work_share = clampf(float(work_value), 0.0, 1.0)
	return {
		"home_cells": home_cells,
		"work_cells": work_cells,
		"home_share": home_share,
		"work_share": work_share,
	}


static func _int_or_zero(value) -> int:
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(value)
	if value is String and value.is_valid_int():
		return int(value)
	return 0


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
