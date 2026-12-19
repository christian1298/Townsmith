extends PanelContainer

## Read-only placement preview card (docs/100 B-100, docs/101).
##
## The world owns every bridge read and passes one state dictionary here while
## a blueprint is armed for placement. This node only formats and draws facts
## that already exist in `starter_library(SEED)`, `world_blueprint_info`, and
## `world_validate_placement`: name, category, age availability, rotated
## footprint, cost/installment, material quantity, capacity, structural limits,
## and the requirement/age-lock note. Service/utility effect and ongoing
## upkeep/tax class are not exposed by the current blueprint payloads, so those
## rows render `—` plus a localized reason instead of inventing values.
##
## The card is passive: it never takes focus, pointer input, or a shortcut, and
## it never calls the bridge or writes a store, save, or checksum. The world
## updates it only when the armed blueprint/rotation/age/visibility changes,
## so there is no per-frame refresh or allocation. All labels, values, and
## bounded (<=120 char) accessibility strings follow EN/DE.

const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const ContentI18n = preload("res://content_i18n.gd")

const NOT_AVAILABLE := "—"
const A11Y_LIMIT := 120
const LABEL_MIN_WIDTH := 104.0
const FONT_SIZE := 12

const ROWS := [
	{"id": "blueprint", "key": "base.ui.placement_stats.row.blueprint", "fallback": "Blueprint"},
	{"id": "category", "key": "base.ui.placement_stats.row.category", "fallback": "Category"},
	{"id": "age", "key": "base.ui.placement_stats.row.age", "fallback": "Age"},
	{"id": "footprint", "key": "base.ui.placement_stats.row.footprint", "fallback": "Footprint"},
	{"id": "cost", "key": "base.ui.placement_stats.row.cost", "fallback": "Cost"},
	{"id": "materials", "key": "base.ui.placement_stats.row.materials", "fallback": "Materials"},
	{"id": "capacity", "key": "base.ui.placement_stats.row.capacity", "fallback": "Capacity"},
	{"id": "effect", "key": "base.ui.placement_stats.row.effect", "fallback": "Effect"},
	{"id": "upkeep", "key": "base.ui.placement_stats.row.upkeep", "fallback": "Upkeep / tax"},
	{"id": "structure", "key": "base.ui.placement_stats.row.structure", "fallback": "Structure"},
	{"id": "requirement", "key": "base.ui.placement_stats.row.requirement", "fallback": "Requirement"},
]

const KIND_LABELS := {
	"residential": ["base.ui.building_detail.kind.residential", "Residential"],
	"industry": ["base.ui.building_detail.kind.industry", "Industry"],
	"civic": ["base.ui.building_detail.kind.civic", "Civic"],
}

const AGE_FALLBACKS := {
	"wood": "Wood",
	"masonry": "Masonry",
	"industrial": "Industrial",
	"modern": "Modern",
	"information": "Information",
}

var _i18n
var _state: Dictionary = {}
var _applied := false
var _refresh_count := 0
var _row_widgets: Dictionary = {}
var _row_values: Dictionary = {}
var _row_reasons: Dictionary = {}
var _row_missing: Dictionary = {}
var _title: Label
var _grid: GridContainer


func _ready() -> void:
	if _i18n == null:
		_i18n = WorldI18n.new()
	_connect_locale()
	_build_ui()
	_apply_direction()
	_apply_labels()
	if _applied:
		_apply_state()


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	_connect_locale()
	if _title == null:
		_build_ui()
	_apply_direction()
	_apply_labels()
	if _applied:
		_apply_state()


func _connect_locale() -> void:
	if _i18n == null:
		return
	if not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)


## Active layout direction ("ltr"/"rtl") for the placement preview card.
func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(_i18n.direction())


## Mirror the card for `direction`. Labels/title inherit the mirrored layout;
## value cells keep explicit LTR text flow so footprint, costs, litres, capacity,
## and structure numbers stay readable.
func apply_direction(direction: String) -> void:
	UiDirection.apply_root(self, UiDirection.normalize(direction))
	for widgets in _row_widgets.values():
		var value: Label = (widgets as Dictionary).get("value", null)
		if value != null:
			value.text_direction = Control.TEXT_DIRECTION_LTR


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


func _on_locale_changed(_locale: String) -> void:
	_apply_direction()


func _build_ui() -> void:
	if _title != null:
		return
	name = "PlacementStats"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.10, 0.72)
	style.border_color = Color(0.45, 0.72, 0.9, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(6)
	add_theme_stylebox_override("panel", style)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.focus_mode = Control.FOCUS_NONE
	column.add_theme_constant_override("separation", 2)
	add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	_title.add_theme_font_size_override("font_size", FONT_SIZE + 1)
	_title.add_theme_color_override("font_color", Color(0.82, 0.94, 1.0))
	column.add_child(_title)

	_grid = GridContainer.new()
	_grid.name = "Rows"
	_grid.columns = 2
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grid.focus_mode = Control.FOCUS_NONE
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 2)
	column.add_child(_grid)

	for row_def in ROWS:
		var field := str(row_def["id"])
		var label := Label.new()
		label.name = "Label_%s" % field
		label.custom_minimum_size = Vector2(LABEL_MIN_WIDTH, 0.0)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.focus_mode = Control.FOCUS_NONE
		label.add_theme_font_size_override("font_size", FONT_SIZE)
		label.add_theme_color_override("font_color", Color(0.66, 0.74, 0.82))
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_grid.add_child(label)
		var value := Label.new()
		value.name = "Value_%s" % field
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.mouse_filter = Control.MOUSE_FILTER_IGNORE
		value.focus_mode = Control.FOCUS_NONE
		value.add_theme_font_size_override("font_size", FONT_SIZE)
		value.add_theme_color_override("font_color", Color(0.9, 0.93, 0.97))
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_grid.add_child(value)
		_row_widgets[field] = {"label": label, "value": value}


func _apply_labels() -> void:
	if _title == null:
		return
	_title.text = _t("base.ui.placement_stats.title", "Placement preview")
	_title.accessibility_name = _bounded(_title.text)
	_title.accessibility_description = _bounded(_title.text)
	accessibility_name = _bounded(_t("base.ui.placement_stats.a11y.title", "Placement preview"))
	accessibility_description = _bounded(_t(
		"base.ui.placement_stats.a11y.description",
		"Read-only placement facts for the armed blueprint."))
	for row_def in ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _row_widgets.get(field, {})
		if widgets.is_empty():
			continue
		var label: Label = widgets["label"]
		label.text = _t(str(row_def["key"]), str(row_def["fallback"]))
		label.accessibility_name = _bounded(label.text)
		label.accessibility_description = accessibility_description


## Replace the displayed state. Cheap duplicate only; the world already skips
## calls when its own state key is unchanged.
func refresh(state: Dictionary) -> bool:
	if _title == null:
		_build_ui()
	_state = state.duplicate(true)
	_applied = true
	_apply_labels()
	_apply_state()
	_refresh_count += 1
	return true


## Show or hide the card without changing focus or pointer ownership.
func set_shown(shown: bool) -> bool:
	var changed := visible != shown
	visible = shown
	return changed


func is_shown() -> bool:
	return visible


func refresh_count() -> int:
	return _refresh_count


func title_text() -> String:
	return _title.text if _title != null else ""


func row_count() -> int:
	return ROWS.size()


func row_order() -> PackedStringArray:
	var order := PackedStringArray()
	for row_def in ROWS:
		order.append(str(row_def["id"]))
	return order


func row_label(field: String) -> String:
	var widgets: Dictionary = _row_widgets.get(field, {})
	return (widgets["label"] as Label).text if not widgets.is_empty() else ""


func row_value(field: String) -> String:
	return str(_row_values.get(field, NOT_AVAILABLE))


func row_reason(field: String) -> String:
	return str(_row_reasons.get(field, ""))


func row_missing(field: String) -> bool:
	return bool(_row_missing.get(field, false))


## The visible text of one value cell (`— · reason` while missing).
func row_rendered(field: String) -> String:
	var widgets: Dictionary = _row_widgets.get(field, {})
	return (widgets["value"] as Label).text if not widgets.is_empty() else ""


func accessibility_snapshot() -> Dictionary:
	var title_entry = _row_widgets.get("blueprint", {}).get("label", null)
	var rows: Array = []
	for row_def in ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _row_widgets.get(field, {})
		var label: Label = widgets.get("label", null)
		var value: Label = widgets.get("value", null)
		rows.append({
			"id": field,
			"label": _bounded(label.accessibility_name) if label != null else "",
			"value": row_value(field),
			"reason": row_reason(field),
			"missing": row_missing(field),
			"name": _bounded(label.accessibility_name) if label != null else "",
			"description": _bounded(value.accessibility_description) if value != null else "",
		})
	return {
		"title": _bounded(_title.accessibility_name) if _title != null else "",
		"panel": _bounded(accessibility_name),
		"description": _bounded(accessibility_description),
		"rows": rows,
		"title_node": _bounded(title_entry.accessibility_name) if title_entry != null else "",
	}


func _apply_state() -> void:
	if _title == null:
		return
	_apply_labels()
	for row_def in ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _row_widgets.get(field, {})
		if widgets.is_empty():
			continue
		var label: Label = widgets["label"]
		var value_label: Label = widgets["value"]
		var raw := _row_text(field)
		var missing := raw == NOT_AVAILABLE or raw.strip_edges().is_empty()
		var value := NOT_AVAILABLE if missing else raw
		var reason := _row_reason(field, missing)
		var rendered := value if not missing else NOT_AVAILABLE
		if missing and reason != "":
			rendered += " · " + reason
		_row_values[field] = value
		_row_missing[field] = missing
		_row_reasons[field] = reason if missing else ""
		label.text = _t(str(row_def["key"]), str(row_def["fallback"]))
		value_label.text = rendered
		var row_name := _bounded("%s: %s" % [label.text, rendered])
		var row_desc := _bounded(reason if missing and reason != "" else rendered)
		label.accessibility_name = row_name
		label.accessibility_description = row_desc
		value_label.accessibility_name = row_name
		value_label.accessibility_description = row_desc


func _row_text(field: String) -> String:
	match field:
		"blueprint":
			var id := str(_state.get("blueprint_id", ""))
			var fallback := str(_state.get("name", "")).strip_edges()
			var display := _starter_display(id, fallback)
			return display if display != "" else NOT_AVAILABLE
		"category":
			var code := str(_state.get("category", "")).strip_edges()
			if code == "":
				return NOT_AVAILABLE
			var entry = KIND_LABELS.get(code, null)
			if entry == null:
				return code
			return _t(str(entry[0]), str(entry[1]))
		"age":
			var age := str(_state.get("age", "")).strip_edges()
			if age == "":
				return NOT_AVAILABLE
			var available := bool(_state.get("age_available", true))
			var key := "base.ui.placement_stats.age_available" if available \
				else "base.ui.placement_stats.age_locked"
			var fallback := "{age} · Available" if available else "{age} · Locked"
			return _t(key, fallback, {"age": _age_text(age)})
		"footprint":
			var footprint = _state.get("footprint", null)
			if not (footprint is Array or footprint is PackedFloat32Array) \
					or footprint.size() != 2:
				return NOT_AVAILABLE
			return "%s × %s m" % [
				_float(float(footprint[0]), 1),
				_float(float(footprint[1]), 1),
			]
		"cost":
			if not _state.has("material_cost"):
				return NOT_AVAILABLE
			var total := float(_state.get("material_cost", 0.0))
			if not is_finite(total) or total < 0.0:
				return NOT_AVAILABLE
			if _state.has("first_payment"):
				var first := float(_state.get("first_payment", 0.0))
				if not is_finite(first) or first < 0.0:
					first = 0.0
				return _t(
					"base.ui.placement_stats.cost_value",
					"{total} total · {first} first payment",
					{"total": _float(total, 0), "first": _float(first, 2)})
			return _t(
				"base.ui.placement_stats.cost_total_only",
				"{total} total",
				{"total": _float(total, 0)})
		"materials":
			if not _state.has("solid_voxels"):
				return NOT_AVAILABLE
			var quantity := int(_state.get("solid_voxels", 0))
			if quantity < 0:
				return NOT_AVAILABLE
			return _t(
				"base.ui.placement_stats.materials_value",
				"{quantity} L",
				{"quantity": _int(quantity)})
		"capacity":
			var has_residents := _state.has("resident_capacity")
			var has_jobs := _state.has("job_slots")
			if not has_residents and not has_jobs:
				return NOT_AVAILABLE
			var residents := maxi(0, int(_state.get("resident_capacity", 0))) \
				if has_residents else 0
			var jobs := maxi(0, int(_state.get("job_slots", 0))) \
				if has_jobs else 0
			return _t(
				"base.ui.placement_stats.capacity_value",
				"Residents {residents} · Jobs {jobs}",
				{"residents": _int(residents), "jobs": _int(jobs)})
		"effect":
			var effect := str(_state.get("effect", "")).strip_edges()
			return effect if effect != "" else NOT_AVAILABLE
		"upkeep":
			var upkeep := str(_state.get("upkeep", "")).strip_edges()
			return upkeep if upkeep != "" else NOT_AVAILABLE
		"structure":
			var structure = _state.get("structure", {})
			if not (structure is Dictionary) or (structure as Dictionary).is_empty():
				return NOT_AVAILABLE
			if not bool(structure.get("present", false)):
				return NOT_AVAILABLE
			if not bool(structure.get("valid", false)):
				return NOT_AVAILABLE
			return _t(
				"base.ui.placement_stats.structure_value",
				"{system} · {stories}/{max_stories} stories · {height}/{max_height} m",
				{
					"system": _system_text(structure),
					"stories": _int(int(structure.get("stories", 0))),
					"max_stories": _int(int(structure.get("effective_max_stories", 0))),
					"height": _float(float(structure.get("height_m", 0.0)), 1),
					"max_height": _float(float(structure.get("effective_max_height_m", 0.0)), 1),
				})
		"requirement":
			var requirement = _state.get("requirement", {})
			if not (requirement is Dictionary) or (requirement as Dictionary).is_empty():
				return NOT_AVAILABLE
			match str(requirement.get("kind", "")):
				"age_locked":
					return _t(
						"base.ui.placement_stats.requirement_age_locked",
						"Requires the {age} age (city: {current})",
						{
							"age": _age_text(str(requirement.get("age", ""))),
							"current": _age_text(str(requirement.get("city_age", ""))),
						})
				"structure_locked":
					return _t(
						"base.ui.placement_stats.requirement_structure_locked",
						"Structure requires a later age (city: {current})",
						{"current": _age_text(str(requirement.get("city_age", "")))})
				"none":
					return _t("base.ui.placement_stats.requirement_none", "None")
			return NOT_AVAILABLE
	return NOT_AVAILABLE


func _row_reason(field: String, missing: bool) -> String:
	if not missing:
		return ""
	var missing_map: Dictionary = _state.get("missing", {})
	var key := str(missing_map.get(field, ""))
	if key != "":
		return _t(key, _fallback_reason(key))
	return _t(
		"base.ui.placement_stats.missing.generic",
		"No value is reported for this field.")


func _fallback_reason(key: String) -> String:
	match key:
		"base.ui.placement_stats.missing.name":
			return "Blueprint metadata reports no name."
		"base.ui.placement_stats.missing.category":
			return "Blueprint is not in the starter catalog."
		"base.ui.placement_stats.missing.age":
			return "Blueprint metadata reports no age."
		"base.ui.placement_stats.missing.footprint":
			return "Blueprint metadata reports no footprint."
		"base.ui.placement_stats.missing.cost":
			return "Blueprint metadata reports no material cost."
		"base.ui.placement_stats.missing.materials":
			return "Blueprint metadata reports no solid voxel count."
		"base.ui.placement_stats.missing.capacity":
			return "Blueprint metadata reports no capacity."
		"base.ui.placement_stats.missing.no_effect":
			return "Blueprint metadata reports no service or utility effect."
		"base.ui.placement_stats.missing.no_upkeep":
			return "Blueprint metadata reports no upkeep or tax class."
		"base.ui.placement_stats.missing.no_structure":
			return "Blueprint metadata reports no structure."
		"base.ui.placement_stats.missing.structure_invalid":
			return "Blueprint structure report is invalid."
		"base.ui.placement_stats.missing.no_requirement":
			return "Blueprint metadata reports no age requirement."
	return "No value is reported for this field."


func _starter_display(id: String, fallback: String) -> String:
	if not id.begins_with("base:"):
		return fallback
	var key := "base.content.starter.%s" % id.get_slice(":", 1)
	var locale: String = _i18n.locale() if _i18n != null else "en"
	var localized := ContentI18n.display(key, locale)
	return fallback if localized == key else localized


func _age_text(age: String) -> String:
	if age == "":
		return NOT_AVAILABLE
	return _t(
		"base.ui.build_catalog.age.%s" % age,
		str(AGE_FALLBACKS.get(age, age.capitalize())))


func _system_text(structure: Dictionary) -> String:
	var id := str(structure.get("system", ""))
	var fallback := str(structure.get("system_name", id))
	if id == "":
		return fallback
	var key := "base.ui.placement_stats.system.%s" % id
	var value := _t(key, fallback)
	if value.begins_with("!") and value.ends_with("!"):
		return fallback
	return value


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(params)
	var value := str(_i18n.t(key, params))
	if value.begins_with("!") and value.ends_with("!"):
		return fallback.format(params)
	return value


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_LIMIT:
		return trimmed.substr(0, A11Y_LIMIT).strip_edges()
	return trimmed


func _int(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _float(value: float, decimals: int) -> String:
	return _i18n.format_float(value, decimals) if _i18n != null else str(value)
