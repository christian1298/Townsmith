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
## The card is read-only: it never calls the bridge or writes a store, save,
## or checksum. The world updates it only when the armed blueprint/rotation/
## age/visibility changes, so there is no per-frame refresh or allocation.
##
## Copy / Export TSV (docs/100 B-115, docs/101):
##   - Focusable **Copy** and **Export TSV** actions sit under the rows and are
##     visible/enabled only while the card is shown with an applied state.
##     They form a closed Left/Right focus pair and never take focus on their
##     own; the card itself stays FOCUS_NONE.
##   - Both export the FULL modeled row list in the fixed `ROWS` order,
##     independent of scroll, selection, or state dictionary insertion order:
##     a localized summary comment plus a localized 4-column header (Field,
##     Label, Value, Missing) and one row per modeled field. Values keep the
##     unit/percent text the card formats; missing values are `—` with the
##     localized Missing reason in its own column.
##   - TSV escaping replaces backslashes, tabs, carriage returns, and newlines
##     with `\\`, `\t`, `\r`, and `\n` so the column shape always survives.
##   - Copy records the exact text and writes through the injectable clipboard
##     seam; headless/no-clipboard runs report the unavailable clipboard
##     honestly. Export writes atomically (`.tmp` sibling plus rename) to
##     `user://exports/placement_stats.tsv` and refuses empty/hidden/oversized
##     or failed writes without touching the final file.
##   - Actions and their bounded status/accessibility strings follow EN/DE;
##     copy/export never mutates the state, the world, or a save.

const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const ContentI18n = preload("res://content_i18n.gd")
## Shared design system: the preview card lives under the HUD CanvasLayer, so
## it records semantic roles and replays them from the active theme mode.
const Design = preload("res://ui_theme.gd")

const NOT_AVAILABLE := "—"
const A11Y_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const STATUS_LIMIT := 160
const LABEL_MIN_WIDTH := 104.0
const FONT_SIZE := 12

const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "placement_stats.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const A11Y_LIVE_POLITE := 1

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
var _actions: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
var _clipboard_writer: Callable
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}


func _ready() -> void:
	if _i18n == null:
		_i18n = WorldI18n.new()
	_connect_locale()
	_build_ui()
	if is_inside_tree() and not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_apply_direction()
	_apply_labels()
	if _applied:
		_apply_state()
	_sync_actions()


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
	_sync_actions()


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
	Design.set_style_role(self, "panel", _panel_style)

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
	Design.set_color_role(_title, "font_color", "info")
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
		Design.set_color_role(label, "font_color", "text_muted")
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_grid.add_child(label)
		var value := Label.new()
		value.name = "Value_%s" % field
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.mouse_filter = Control.MOUSE_FILTER_IGNORE
		value.focus_mode = Control.FOCUS_NONE
		value.add_theme_font_size_override("font_size", FONT_SIZE)
		Design.set_color_role(value, "font_color", "text")
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_grid.add_child(value)
		_row_widgets[field] = {"label": label, "value": value}

	_actions = HBoxContainer.new()
	_actions.name = "Actions"
	_actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_actions.focus_mode = Control.FOCUS_NONE
	_actions.add_theme_constant_override("separation", 6)
	column.add_child(_actions)
	_copy_button = _make_action_button("CopyButton", "copy")
	_actions.add_child(_copy_button)
	_export_button = _make_action_button("ExportButton", "export")
	_actions.add_child(_export_button)

	_status = Label.new()
	_status.name = "Status"
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", FONT_SIZE)
	Design.set_color_role(_status, "font_color", "text_muted")
	_status.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_status)


func _make_action_button(node_name: String, which: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = "Copy" if which == "copy" else "Export TSV"
	button.focus_mode = Control.FOCUS_NONE
	button.disabled = true
	button.visible = false
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(96.0, 26.0)
	button.add_theme_font_size_override("font_size", FONT_SIZE)
	for item in [
		"font_color", "font_focus_color", "font_hover_color", "font_pressed_color",
	]:
		Design.set_color_role(button, item, "text")
	Design.set_style_role(button, "normal", _action_style.bind("normal"))
	Design.set_style_role(button, "hover", _action_style.bind("hover"))
	Design.set_style_role(button, "pressed", _action_style.bind("pressed"))
	Design.set_style_role(button, "focus", _action_style.bind("focus"))
	button.accessibility_name = button.text
	button.accessibility_description = button.text
	if which == "copy":
		button.pressed.connect(_on_copy_pressed)
	else:
		button.pressed.connect(_on_export_pressed)
	button.focus_entered.connect(_on_action_focus_entered.bind(which))
	return button


## Card surface: a nearly opaque design surface so the preview reads over any
## terrain in either theme, with the standard hairline border.
func _panel_style() -> StyleBoxFlat:
	return Design.box(
		Color(Design.surface(), 0.92),
		Design.border_strong(),
		1,
		Design.RADIUS_SMALL,
		Vector4(6, 6, 6, 6)
	)


## Action-button chrome for one interaction state, resolved from the active
## mode each time it is applied.
func _action_style(state: String) -> StyleBoxFlat:
	match state:
		"hover", "pressed":
			return Design.box(
				Design.surface_raised(), Design.focus(), 1, Design.RADIUS_SMALL,
				Vector4(5, 5, 5, 5))
		"focus":
			return Design.box(
				Color(Design.surface_raised(), 0.86), Design.focus(), 2,
				Design.RADIUS_SMALL, Vector4(5, 5, 5, 5))
		_:
			return Design.box(
				Color(Design.surface_alt(), 0.85), Design.border_strong(), 1,
				Design.RADIUS_SMALL, Vector4(5, 5, 5, 5))


## Re-resolve the card from the active theme mode. Connected to the root theme
## change; visual only and safe to call repeatedly.
func apply_theme() -> void:
	if _title == null:
		return
	Design.replay_roles(self)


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
	if _copy_button != null:
		var copy_text := _t("base.ui.placement_stats.copy", "Copy")
		_copy_button.text = _bounded(copy_text)
		_copy_button.accessibility_name = _bounded(
			_t("base.ui.placement_stats.copy_a11y", "Copy placement stats"))
		_copy_button.accessibility_description = _bounded_desc(_t(
			"base.ui.placement_stats.copy_desc",
			"Copy every placement stat row as TSV."))
	if _export_button != null:
		var export_text := _t("base.ui.placement_stats.export", "Export TSV")
		_export_button.text = _bounded(export_text)
		_export_button.accessibility_name = _bounded(
			_t("base.ui.placement_stats.export_a11y", "Export placement stats"))
		_export_button.accessibility_description = _bounded_desc(_t(
			"base.ui.placement_stats.export_desc",
			"Export every placement stat row as a TSV file."))
	if _status != null:
		_status.accessibility_name = _bounded(
			_t("base.ui.placement_stats.status_a11y", "Placement stats status"))
		_status.accessibility_description = _bounded_desc(_status_text)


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
	_sync_actions()
	return true


## Show or hide the card. Visibility only: it never takes focus by itself, and
## hidden cards release any Copy/Export focus they owned.
func set_shown(shown: bool) -> bool:
	var changed := visible != shown
	visible = shown
	_sync_actions()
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
		"copy": _bounded(_copy_button.accessibility_name) if _copy_button != null else "",
		"copy_desc": _bounded_desc(_copy_button.accessibility_description) \
			if _copy_button != null else "",
		"export": _bounded(_export_button.accessibility_name) \
			if _export_button != null else "",
		"export_desc": _bounded_desc(_export_button.accessibility_description) \
			if _export_button != null else "",
		"status": _bounded(_status_text),
		"status_name": _bounded(_status.accessibility_name) \
			if _status != null else "",
		"copy_visible": _copy_button != null and _copy_button.visible,
		"copy_enabled": _copy_button != null and not _copy_button.disabled,
		"export_visible": _export_button != null and _export_button.visible,
		"export_enabled": _export_button != null and not _export_button.disabled,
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
			var cost_text := ""
			if _state.has("first_payment"):
				var first := float(_state.get("first_payment", 0.0))
				if not is_finite(first) or first < 0.0:
					first = 0.0
				cost_text = _t(
					"base.ui.placement_stats.cost_value",
					"{total} total · {first} first payment",
					{"total": _float(total, 0), "first": _float(first, 2)})
			else:
				cost_text = _t(
					"base.ui.placement_stats.cost_total_only",
					"{total} total",
					{"total": _float(total, 0)})
			if str(_state.get("pricing_source", "")) == "live":
				cost_text += " · " + _t(
					"base.ui.placement_stats.live_price", "Live pack price")
			return cost_text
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


# --- Copy / Export TSV -----------------------------------------------------


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func status_label() -> Label:
	return _status


func status_text() -> String:
	return _status_text


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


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


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable; a
## non-positive value restores the shipped constant.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


## Test hook: inject a recorded clipboard writer. Empty restores the default
## DisplayServer/headless behavior.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


func clear_clipboard_writer() -> void:
	_clipboard_writer = Callable()


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _has_export_model() -> bool:
	return _applied and not _state.is_empty()


func _actions_wanted() -> bool:
	if not _has_export_model() or not visible:
		return false
	if is_inside_tree() and not is_visible_in_tree():
		return false
	return true


func _sync_actions() -> void:
	var wanted := _actions_wanted()
	for button in [_copy_button, _export_button]:
		if button == null or not is_instance_valid(button):
			continue
		button.visible = wanted
		button.disabled = not wanted
		button.focus_mode = Control.FOCUS_ALL if wanted else Control.FOCUS_NONE
	if not wanted and has_action_focus():
		release_action_focus()
	if _actions != null:
		_actions.visible = wanted
	if is_inside_tree():
		_wire_action_focus_ring()


func _wire_action_focus_ring() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	var copy_path := _copy_button.get_path()
	var export_path := _export_button.get_path()
	_copy_button.focus_neighbor_left = export_path
	_copy_button.focus_neighbor_right = export_path
	_copy_button.focus_neighbor_top = export_path
	_copy_button.focus_neighbor_bottom = export_path
	_export_button.focus_neighbor_left = copy_path
	_export_button.focus_neighbor_right = copy_path
	_export_button.focus_neighbor_top = copy_path
	_export_button.focus_neighbor_bottom = copy_path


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


func focus_copy() -> bool:
	if _copy_button == null or not _copy_button.is_visible_in_tree() \
			or _copy_button.disabled \
			or _copy_button.focus_mode == Control.FOCUS_NONE:
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not _export_button.is_visible_in_tree() \
			or _export_button.disabled \
			or _export_button.focus_mode == Control.FOCUS_NONE:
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


func release_action_focus() -> void:
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()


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
		copy_stats()
	elif _export_button != null and _export_button.has_focus():
		export_stats()


func _on_copy_pressed() -> void:
	copy_stats()


func _on_export_pressed() -> void:
	export_stats()


func _on_action_focus_entered(which: String) -> void:
	var button := _copy_button if which == "copy" else _export_button
	if button != null and _status != null:
		_status.accessibility_description = _bounded_desc(
			str(button.accessibility_description))


## Keyboard contract while a Copy/Export action owns focus: Ctrl+C copies,
## Enter/Space/A activates, Left/Right switch the pair, Esc/B releases focus.
## Unfocused keys fall through to existing world shortcuts unchanged.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not is_visible_in_tree() or not has_action_focus():
		return false
	if ctrl and not shift and code == KEY_C:
		copy_stats()
		return true
	if not shift and not ctrl and code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
		_activate_action()
		return true
	if not shift and not ctrl and code == KEY_LEFT:
		_switch_action(-1)
		return true
	if not shift and not ctrl and code == KEY_RIGHT:
		_switch_action(1)
		return true
	if not shift and not ctrl and code in [KEY_ESCAPE, KEY_B]:
		release_action_focus()
		return true
	return false


## Gamepad contract while a Copy/Export action owns focus.
func handle_pad(action: String) -> bool:
	if not is_visible_in_tree() or not has_action_focus():
		return false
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
		"ui_cancel":
			release_action_focus()
			return true
		"ui_up", "ui_down":
			return true
	return false


func _export_refusal() -> Dictionary:
	if not _applied:
		return {"status": "unavailable", "reason": "absent"}
	if _state.is_empty():
		return {"status": "empty", "reason": "empty"}
	if not visible:
		return {"status": "unavailable", "reason": "hidden"}
	if is_inside_tree() and not is_visible_in_tree():
		return {"status": "unavailable", "reason": "hidden"}
	return {}


func _refusal_message(status: String, reason: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.placement_stats.copy_empty" if is_copy
			else "base.ui.placement_stats.export_empty",
			"No placement stats to copy." if is_copy
			else "No placement stats to export.")
	if reason == "hidden":
		return _t(
			"base.ui.placement_stats.copy_hidden" if is_copy
			else "base.ui.placement_stats.export_hidden",
			"Placement preview hidden; nothing to copy." if is_copy
			else "Placement preview hidden; nothing to export.")
	return _t(
		"base.ui.placement_stats.copy_unavailable" if is_copy
		else "base.ui.placement_stats.export_unavailable",
		"Placement stats unavailable; nothing to copy." if is_copy
		else "Placement stats unavailable; nothing to export.")


func export_columns() -> Array:
	return [
		_t("base.ui.placement_stats.export.column.field", "Field"),
		_t("base.ui.placement_stats.export.column.label", "Label"),
		_t("base.ui.placement_stats.export.column.value", "Value"),
		_t("base.ui.placement_stats.export.column.missing", "Missing"),
	]


## Every modeled stat row in fixed `ROWS` order, independent of scroll,
## selection, focus, or state dictionary insertion order. Values keep the
## unit/percent text the card formats; missing rows stay `—` with the
## localized reason in the Missing column.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_export_model():
		return rows
	for row_def in ROWS:
		var field := str(row_def["id"])
		var missing := row_missing(field)
		rows.append([
			field,
			row_label(field),
			row_value(field),
			row_reason(field) if missing
				else _t("base.ui.placement_stats.export.none", "None"),
		])
	return rows


## Escape backslashes, tabs, carriage returns, and newlines so one row always
## stays on one line with its column shape intact.
func tsv_escape(value: String) -> String:
	var escaped := value.replace("\\", "\\\\")
	escaped = escaped.replace("\t", "\\t")
	escaped = escaped.replace("\r", "\\r")
	escaped = escaped.replace("\n", "\\n")
	return escaped


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for index in columns.size():
			var cell := str(cells[index]) if index < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func _export_summary_line() -> String:
	var rows := export_rows()
	var missing := 0
	for row in rows:
		var cells: Array = row
		if cells.size() >= 3 and str(cells[2]) == NOT_AVAILABLE:
			missing += 1
	return _t(
		"base.ui.placement_stats.export.summary",
		"Placement preview — {rows} rows · {missing} missing",
		{"rows": _int(rows.size()), "missing": _int(missing)})


func export_text() -> String:
	if not _has_export_model():
		return ""
	var summary := _export_summary_line().replace("\t", " ").replace("\r", " ") \
		.replace("\n", " ").strip_edges()
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if table.is_empty():
		return ""
	return "# " + summary + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _has_export_model():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
	if _clipboard_writer.is_valid():
		var injected = _clipboard_writer.call(text)
		if injected is Dictionary:
			var data: Dictionary = injected
			var written := bool(data.get("written", data.get("clipboard", false)))
			return {
				"clipboard": bool(data.get("clipboard", written)),
				"written": written,
				"reason": str(data.get("reason", "" if written else "refused")),
			}
		if injected is bool:
			return {
				"clipboard": injected,
				"written": injected,
				"reason": "" if injected else "refused",
			}
		if injected == null:
			return {"clipboard": true, "written": true, "reason": ""}
		return {"clipboard": false, "written": false, "reason": "refused"}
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


## Copy the full modeled stat table as deterministic localized TSV. The exact
## text is recorded even when the clipboard is unavailable; the state and every
## row value stay untouched.
func copy_stats() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"reason": "",
	}
	var refusal := _export_refusal()
	if not refusal.is_empty():
		var status := str(refusal.get("status", "unavailable"))
		var reason := str(refusal.get("reason", "unavailable"))
		result["status"] = status
		result["reason"] = reason
		_last_copy_result = result.duplicate(true)
		_set_status(_refusal_message(status, reason, "copy"))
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
	_last_copy_result = result.duplicate(true)
	var message: String
	if str(result["status"]) == "copied":
		message = _t(
			"base.ui.placement_stats.copied",
			"Copied {rows} placement rows.",
			{"rows": _int(rows)})
	else:
		message = _t(
			"base.ui.placement_stats.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} placement rows recorded.",
			{"rows": _int(rows)})
	_set_status(message)
	return result


## Export the full modeled stat table as deterministic localized TSV. Writes
## through a `.tmp` sibling plus rename so a partial file never appears under
## the final name. Refusals leave an existing file untouched.
func export_stats(path: String = "") -> Dictionary:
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
	var refusal := _export_refusal()
	if not refusal.is_empty():
		var status := str(refusal.get("status", "unavailable"))
		var reason := str(refusal.get("reason", "unavailable"))
		result["status"] = status
		result["error"] = reason
		_last_export_result = result.duplicate(true)
		_set_status(_refusal_message(status, reason, "export"))
		return result
	var rows := export_rows()
	result["rows"] = rows.size()
	if rows.size() > _export_max_rows:
		result["status"] = "too_large"
		result["error"] = "rows_cap"
		_last_export_result = result.duplicate(true)
		_set_status(_t(
			"base.ui.placement_stats.export_too_large",
			"Placement stats too large to export."))
		return result
	var content := export_text()
	if content.to_utf8_buffer().size() > _export_max_bytes:
		result["status"] = "too_large"
		result["error"] = "bytes_cap"
		_last_export_result = result.duplicate(true)
		_set_status(_t(
			"base.ui.placement_stats.export_too_large",
			"Placement stats too large to export."))
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	if DirAccess.dir_exists_absolute(abs_path):
		fail_reason = "target_is_directory"
	else:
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
		_last_export_result = result.duplicate(true)
		_set_status(_t(
			"base.ui.placement_stats.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}))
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
	_last_export_result = result.duplicate(true)
	_set_status(_t(
		"base.ui.placement_stats.exported",
		"Exported {rows} placement rows to {file}.",
		{"rows": _int(rows.size()), "file": abs_path.get_file()}))
	return result


func _set_status(text: String) -> void:
	_status_text = _bounded_status(text)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _bounded(
			_t("base.ui.placement_stats.status_a11y", "Placement stats status"))
		_status.accessibility_description = _bounded_desc(_status_text)


func _bounded_status(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > STATUS_LIMIT:
		return trimmed.substr(0, STATUS_LIMIT).strip_edges()
	return trimmed


func _bounded_desc(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESC_LIMIT:
		return trimmed.substr(0, A11Y_DESC_LIMIT).strip_edges()
	return trimmed
