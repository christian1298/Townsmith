extends VBoxContainer

## Read-only "Age roadmap" section for the F1 city dashboard.
##
## Consumes the existing `progression_state(seed)` payload (including the
## additive all-ages roadmap rows derived by `core_city::age_roadmap`) and the
## existing `starter_library(seed)` catalog entries. Starter blueprints are
## grouped by each entry's `age` field so the panel never duplicates the
## catalog table.
##
## The five age rows are focusable read-only buttons reusing the build strip's
## gold focus ring; Up/Down move between them, Enter/A announces the focused
## row through a bounded polite live region, and Esc/B closes the dashboard
## through the existing world pad chain. Layout is built once in `_init()`;
## `refresh()` only rewrites text and accessibility properties. The panel
## reveal goes through `UiMotion`, so Reduced motion is respected. Nothing is
## charged, simulated, or written to a store, save, or checksum.

const UiMotion = preload("res://ui_motion.gd")
const ContentI18n = preload("res://content_i18n.gd")

const REVEAL_SECONDS := 0.10
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const NOT_AVAILABLE := "—"

const AGE_ORDER: Array[String] = [
	"wood", "masonry", "industrial", "modern", "information",
]
const AGE_FALLBACKS := {
	"wood": "Wood",
	"masonry": "Masonry",
	"industrial": "Industrial",
	"modern": "Modern",
	"information": "Information",
}
const AGE_STATES: Array[String] = ["reached", "current", "next", "locked"]
const STATE_FALLBACKS := {
	"reached": "Reached",
	"current": "Current",
	"next": "Next",
	"locked": "Locked",
}

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const CURRENT_COLOR := Color(0.98, 0.82, 0.45)
const NEXT_COLOR := Color(0.72, 0.86, 0.95)
const REACHED_COLOR := Color(0.58, 0.82, 0.62)
const LOCKED_COLOR := Color(0.66, 0.71, 0.78)
const REASON_COLOR := Color(0.94, 0.78, 0.58)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

var _i18n
var _title: Label
var _summary: Label
var _reason: Label
var _rows: Array[Button] = []
var _row_by_age: Dictionary = {}
var _detail_by_age: Dictionary = {}
var _texts: Dictionary = {}
var _details: Dictionary = {}
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _live: Label
var _state: Dictionary = {}
var _last_reveal_instant := true
var _reveal_tween = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "AgeRoadmapTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "AgeRoadmapSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	_summary.add_theme_color_override("font_color", TEXT_COLOR)
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_reason = Label.new()
	_reason.name = "AgeRoadmapReason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reason.add_theme_font_size_override("font_size", 12)
	_reason.add_theme_color_override("font_color", REASON_COLOR)
	_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reason.focus_mode = Control.FOCUS_NONE
	_reason.visible = false
	add_child(_reason)

	for age in AGE_ORDER:
		var block := VBoxContainer.new()
		block.name = "%sBlock" % age.capitalize()
		block.add_theme_constant_override("separation", 0)
		add_child(block)

		var button := Button.new()
		button.name = "%sRow" % age.capitalize()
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
		button.set_meta("age_roadmap_age", age)
		button.pressed.connect(_on_row_pressed.bind(age))
		block.add_child(button)

		var detail := Label.new()
		detail.name = "%sDetail" % age.capitalize()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", 11)
		detail.add_theme_color_override("font_color", DETAIL_COLOR)
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		block.add_child(detail)

		_rows.append(button)
		_row_by_age[age] = button
		_detail_by_age[age] = detail
		_texts[age] = ""
		_details[age] = ""
		_a11y_names[age] = ""
		_a11y_descriptions[age] = ""

	_live = Label.new()
	_live.name = "AgeRoadmapLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	_refresh_titles()
	_render_state(_unavailable_state("unavailable"))


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if _state.is_empty():
		_render_state(_unavailable_state("unavailable"))
	else:
		_render_state(_state)


## Rewrite the section from one `progression_state(seed)` payload and the
## existing `starter_library(seed)` catalog. Returns the normalized snapshot.
func refresh(progression: Dictionary, catalog: Dictionary = {}) -> Dictionary:
	_refresh_titles()
	var state := _normalize(progression, catalog)
	_render_state(state)
	return _state.duplicate(true)


func reveal() -> void:
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0


func last_reveal_instant() -> bool:
	return _last_reveal_instant


# --- smoke / integration interface -----------------------------------------

func title_text() -> String:
	return _title.text if _title != null else ""


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func reason_text() -> String:
	return _reason.text if _reason != null and _reason.visible else ""


func row_text(age: String) -> String:
	return str(_texts.get(age, ""))


func row_detail_text(age: String) -> String:
	return str(_details.get(age, ""))


func row_a11y_name(age: String) -> String:
	return str(_a11y_names.get(age, ""))


func row_a11y_description(age: String) -> String:
	return str(_a11y_descriptions.get(age, ""))


func rows() -> Array[Button]:
	return _rows.duplicate()


func row_count() -> int:
	return _rows.size()


func live_region() -> Label:
	return _live


func live_text() -> String:
	return _live.text if _live != null else ""


func state() -> Dictionary:
	return _state.duplicate(true)


func is_available() -> bool:
	return bool(_state.get("available", false))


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
			_announce_row(str(AGE_ORDER[index]))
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


func accessibility_snapshot() -> Dictionary:
	var rows: Dictionary = {}
	for age in AGE_ORDER:
		rows[age] = {
			"name": str(_a11y_names.get(age, "")),
			"description": str(_a11y_descriptions.get(age, "")),
		}
	return {
		"title": {
			"name": _title.accessibility_name,
			"description": _title.accessibility_description,
		},
		"summary": {
			"name": _summary.accessibility_name,
			"description": _summary.accessibility_description,
		},
		"reason": {
			"name": _reason.accessibility_name,
			"description": _reason.accessibility_description,
		},
		"rows": rows,
		"live": {
			"name": _live.accessibility_name,
			"description": _live.accessibility_description,
			"text": _live.text,
			"level": int(_live.accessibility_live),
		},
	}


# --- parsing and rendering -------------------------------------------------

func _unavailable_state(reason: String) -> Dictionary:
	return {
		"available": false,
		"reason": reason,
		"population": 0,
		"current_age": "",
		"next_age": "",
		"next_threshold": 0,
		"progress": 0.0,
		"remaining": 0,
		"final_age": false,
		"catalog_available": false,
		"catalog_reason": "",
		"ages": [],
	}


func _normalize(progression: Dictionary, catalog: Dictionary) -> Dictionary:
	if not bool(progression.get("ok", false)):
		return _unavailable_state(_reason_code(progression, "unavailable"))
	var raw_ages = progression.get("ages", null)
	if not (raw_ages is Array) or (raw_ages as Array).size() != AGE_ORDER.size():
		return _unavailable_state("invalid")
	var by_age: Dictionary = {}
	for raw in raw_ages:
		if not (raw is Dictionary):
			return _unavailable_state("invalid")
		var entry: Dictionary = raw
		var age := str(entry.get("age", ""))
		if not AGE_ORDER.has(age) or by_age.has(age):
			return _unavailable_state("invalid")
		var threshold = _int_value(entry.get("threshold", null))
		if threshold == null or int(threshold) < 0:
			return _unavailable_state("invalid")
		var status := str(entry.get("state", ""))
		if not AGE_STATES.has(status):
			return _unavailable_state("invalid")
		var raw_materials = entry.get("materials", null)
		if not (raw_materials is Array):
			return _unavailable_state("invalid")
		var materials: Array[String] = []
		for material in raw_materials:
			if not (material is String) or str(material).is_empty():
				return _unavailable_state("invalid")
			materials.append(str(material))
		by_age[age] = {
			"age": age,
			"threshold": int(threshold),
			"state": status,
			"materials": materials,
		}
	var ordered: Array = []
	for age in AGE_ORDER:
		if not by_age.has(age):
			return _unavailable_state("invalid")
		ordered.append(by_age[age])
	var population = _int_value(progression.get("population", null))
	if population == null or int(population) < 0:
		return _unavailable_state("invalid")
	var current_age := str(progression.get("age", ""))
	if not AGE_ORDER.has(current_age):
		return _unavailable_state("invalid")
	var next_age := str(progression.get("next_age", ""))
	if not next_age.is_empty() and not AGE_ORDER.has(next_age):
		return _unavailable_state("invalid")
	var next_threshold = _int_value(progression.get("next_threshold", null))
	if next_threshold == null or int(next_threshold) < 0:
		return _unavailable_state("invalid")
	var progress_value = _number(progression.get("progress", null))
	if progress_value == null:
		return _unavailable_state("invalid")
	var progress := clampf(float(progress_value), 0.0, 1.0)
	var final_age := bool(progression.get("final_age", next_age.is_empty()))
	var remaining := 0
	if not next_age.is_empty():
		remaining = maxi(0, int(next_threshold) - int(population))

	var catalog_ok := bool(catalog.get("ok", false))
	var catalog_reason := _reason_code(catalog, "catalog_unavailable")
	var starters_by_age: Dictionary = {}
	for age in AGE_ORDER:
		starters_by_age[age] = []
	if catalog_ok:
		var raw_items = catalog.get("items", null)
		if not (raw_items is Array):
			catalog_ok = false
			catalog_reason = "catalog_unavailable"
		else:
			for raw in raw_items:
				if not (raw is Dictionary):
					continue
				var item: Dictionary = raw
				var item_age := str(item.get("age", ""))
				if not AGE_ORDER.has(item_age):
					continue
				var item_id := str(item.get("id", ""))
				var item_name := str(item.get("name", item_id))
				if item_id.is_empty() and item_name.is_empty():
					continue
				(starters_by_age[item_age] as Array).append({
					"id": item_id,
					"name": item_name,
					"category": str(item.get("category", "")),
				})
	for entry in ordered:
		var age := str(entry.get("age", ""))
		entry["starters"] = (starters_by_age.get(age, []) as Array).duplicate(true)

	return {
		"available": true,
		"reason": "",
		"population": int(population),
		"current_age": current_age,
		"next_age": next_age,
		"next_threshold": int(next_threshold),
		"progress": progress,
		"remaining": remaining,
		"final_age": final_age,
		"catalog_available": catalog_ok,
		"catalog_reason": "" if catalog_ok else catalog_reason,
		"ages": ordered,
	}


func _reason_code(data: Dictionary, fallback: String) -> String:
	var raw := str(
		data.get("reason", data.get("error_code", data.get("code", "")))
	).strip_edges().to_lower()
	if raw.is_empty():
		return fallback
	return raw


func _reason_label(code: String) -> String:
	match code:
		"closed":
			return _t("base.ui.age_roadmap.reason.closed", "progression closed")
		"invalid":
			return _t("base.ui.age_roadmap.reason.invalid", "invalid data")
		"unavailable":
			return _t("base.ui.age_roadmap.reason.unavailable", "unavailable")
		"catalog_unavailable":
			return _t(
				"base.ui.age_roadmap.reason.catalog_unavailable",
				"starter catalog unavailable"
			)
	return code if not code.is_empty() else _t(
		"base.ui.age_roadmap.reason.unavailable", "unavailable"
	)


func _render_state(state: Dictionary) -> void:
	if _title == null:
		return
	_refresh_titles()
	_live.text = ""
	if _live.accessibility_name.is_empty():
		_live.accessibility_name = _clip(
			_t("base.ui.age_roadmap.a11y.live", "Age roadmap announcements"),
			A11Y_NAME_LIMIT
		)
	if not bool(state.get("available", false)):
		var reason_code := str(state.get("reason", "unavailable"))
		var reason_text := _reason_label(reason_code)
		_summary.text = _t(
			"base.ui.age_roadmap.unavailable", "Age roadmap unavailable"
		)
		_summary.accessibility_name = _clip(_summary.text, A11Y_NAME_LIMIT)
		_summary.accessibility_description = _clip(
			_summary.text, A11Y_DESCRIPTION_LIMIT
		)
		_reason.text = _t(
			"base.ui.age_roadmap.unavailable_reason",
			"Age roadmap unavailable: {reason}.",
			{"reason": reason_text}
		)
		_reason.visible = true
		_reason.accessibility_name = _clip(_reason.text, A11Y_NAME_LIMIT)
		_reason.accessibility_description = _clip(
			_reason.text, A11Y_DESCRIPTION_LIMIT
		)
		for age in AGE_ORDER:
			var age_label := _age_label(age)
			var header := _t(
				"base.ui.age_roadmap.row_unavailable",
				"{age} · — · {reason}",
				{"age": age_label, "reason": reason_text}
			)
			var row_name := _t(
				"base.ui.age_roadmap.a11y.row_unavailable",
				"{age}: not available, {reason}",
				{"age": age_label, "reason": reason_text}
			)
			_set_row(
				age, header, NOT_AVAILABLE, "unavailable", row_name, reason_text
			)
		_state = state
		return

	var population := int(state.get("population", 0))
	var current_age := str(state.get("current_age", "wood"))
	var next_age := str(state.get("next_age", ""))
	var next_threshold := int(state.get("next_threshold", 0))
	var progress_percent := roundi(float(state.get("progress", 0.0)) * 100.0)
	var remaining := int(state.get("remaining", 0))
	var current_label := _age_label(current_age)
	var summary_text := ""
	var summary_a11y := ""
	if next_age.is_empty():
		var final_params := {
			"age": current_label,
			"population": _fmt_int(population),
		}
		summary_text = _t(
			"base.ui.age_roadmap.summary_final",
			"Current: {age} · {population} residents · final age",
			final_params
		)
		summary_a11y = _t(
			"base.ui.age_roadmap.a11y.summary_final",
			"Age roadmap: current {age}, population {population}, final age",
			final_params
		)
	else:
		var next_label := _age_label(next_age)
		var summary_params := {
			"age": current_label,
			"population": _fmt_int(population),
			"progress": _fmt_int(progress_percent),
			"next": next_label,
			"threshold": _fmt_int(next_threshold),
			"remaining": _fmt_int(remaining),
		}
		summary_text = _t(
			"base.ui.age_roadmap.summary",
			"Current: {age} · {population} residents · {progress}% to {next} · {remaining} remaining",
			summary_params
		)
		summary_a11y = _t(
			"base.ui.age_roadmap.a11y.summary",
			"Age roadmap: {age}, population {population}, {progress}% to {next}, {remaining} left",
			summary_params
		)
	_summary.text = summary_text
	_summary.accessibility_name = _clip(summary_a11y, A11Y_NAME_LIMIT)
	_summary.accessibility_description = _clip(
		summary_text, A11Y_DESCRIPTION_LIMIT
	)

	var catalog_ok := bool(state.get("catalog_available", false))
	var catalog_reason_text := _reason_label(
		str(state.get("catalog_reason", "catalog_unavailable"))
	)
	if catalog_ok:
		_reason.text = ""
		_reason.visible = false
	else:
		_reason.text = _t(
			"base.ui.age_roadmap.catalog_unavailable",
			"Starter catalog unavailable: {reason}.",
			{"reason": catalog_reason_text}
		)
		_reason.visible = true
	_reason.accessibility_name = _clip(_reason.text, A11Y_NAME_LIMIT)
	_reason.accessibility_description = _clip(
		_reason.text, A11Y_DESCRIPTION_LIMIT
	)

	for entry in state.get("ages", []):
		if not (entry is Dictionary):
			continue
		var age := str(entry.get("age", ""))
		if not AGE_ORDER.has(age):
			continue
		var threshold := int(entry.get("threshold", 0))
		var status := str(entry.get("state", "locked"))
		var age_label := _age_label(age)
		var state_label := _state_label(status)
		var header := _t(
			"base.ui.age_roadmap.row",
			"{age} · {threshold} · {state}",
			{
				"age": age_label,
				"threshold": _fmt_int(threshold),
				"state": state_label,
			}
		)
		var material_names: Array[String] = []
		var raw_materials = entry.get("materials", [])
		if raw_materials is Array:
			for material in raw_materials:
				material_names.append(_material_label(str(material)))
		var materials_text := ", ".join(material_names) \
			if not material_names.is_empty() else NOT_AVAILABLE
		var materials_line := _t(
			"base.ui.age_roadmap.materials",
			"Materials: {materials}",
			{"materials": materials_text}
		)
		var blueprints_text := NOT_AVAILABLE
		var blueprints_line := ""
		if not catalog_ok:
			blueprints_text = NOT_AVAILABLE
			blueprints_line = _t(
				"base.ui.age_roadmap.blueprints_missing",
				"Blueprints: — · {reason}",
				{"reason": catalog_reason_text}
			)
		else:
			var starter_names: Array[String] = []
			var raw_starters = entry.get("starters", [])
			if raw_starters is Array:
				for raw in raw_starters:
					if raw is Dictionary:
						starter_names.append(_starter_label(
							str(raw.get("id", "")), str(raw.get("name", ""))
						))
			if starter_names.is_empty():
				blueprints_line = _t(
					"base.ui.age_roadmap.blueprints_none",
					"Blueprints: — · none unlock at this age"
				)
			else:
				blueprints_text = ", ".join(starter_names)
				blueprints_line = _t(
					"base.ui.age_roadmap.blueprints",
					"Blueprints: {blueprints}",
					{"blueprints": blueprints_text}
				)
		var detail := materials_line + "\n" + blueprints_line
		var row_name := _t(
			"base.ui.age_roadmap.a11y.row",
			"{age}: {state}, threshold {threshold}, materials {materials}, blueprints {blueprints}",
			{
				"age": age_label,
				"state": state_label,
				"threshold": _fmt_int(threshold),
				"materials": materials_text,
				"blueprints": blueprints_text,
			}
		)
		_set_row(age, header, detail, status, row_name, detail)
	_state = state


func _set_row(
	age: String,
	header: String,
	detail: String,
	status: String,
	a11y_name: String,
	a11y_description: String
) -> void:
	var button = _row_by_age.get(age, null)
	var detail_label = _detail_by_age.get(age, null)
	if button == null or detail_label == null:
		return
	button.text = header
	detail_label.text = detail
	detail_label.visible = true
	var color := DETAIL_COLOR
	match status:
		"current":
			color = CURRENT_COLOR
		"next":
			color = NEXT_COLOR
		"reached":
			color = REACHED_COLOR
		"locked":
			color = LOCKED_COLOR
		"unavailable":
			color = REASON_COLOR
		_:
			color = DETAIL_COLOR
	button.add_theme_color_override("font_color", color)
	_texts[age] = header
	_details[age] = detail
	_a11y_names[age] = _clip(a11y_name, A11Y_NAME_LIMIT)
	_a11y_descriptions[age] = _clip(
		a11y_description, A11Y_DESCRIPTION_LIMIT
	)
	button.accessibility_name = _a11y_names[age]
	button.accessibility_description = _a11y_descriptions[age]


func _refresh_titles() -> void:
	if _title == null:
		return
	_title.text = _t("base.ui.age_roadmap.title", "Age roadmap")
	_title.accessibility_name = _clip(
		_t("base.ui.age_roadmap.a11y.title", "Age roadmap"),
		A11Y_NAME_LIMIT
	)
	_title.accessibility_description = _clip(
		_t(
			"base.ui.age_roadmap.a11y.description",
			"Read-only age roadmap. Lists all five ages, thresholds, materials, and unlocking blueprints. Changes nothing."
		),
		A11Y_DESCRIPTION_LIMIT
	)
	if _live != null:
		_live.accessibility_live = A11Y_LIVE_POLITE
		if _live.text.is_empty():
			_live.accessibility_name = _clip(
				_t("base.ui.age_roadmap.a11y.live", "Age roadmap announcements"),
				A11Y_NAME_LIMIT
			)


func _announce_row(age: String) -> void:
	if _live == null or not AGE_ORDER.has(age):
		return
	var header := row_text(age)
	var detail := row_detail_text(age)
	var message := "%s. %s" % [header, detail] if not detail.is_empty() else header
	var bounded := _clip(message, A11Y_NAME_LIMIT)
	_live.text = bounded
	_live.accessibility_name = bounded
	_live.accessibility_description = _clip(message, A11Y_DESCRIPTION_LIMIT)
	_live.accessibility_live = A11Y_LIVE_POLITE


func _on_row_pressed(age: String) -> void:
	var button = _row_by_age.get(age, null)
	if button != null:
		button.grab_focus()
		_announce_row(age)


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


func _age_label(age: String) -> String:
	return _t(
		"base.ui.age_roadmap.age.%s" % age,
		str(AGE_FALLBACKS.get(age, age.capitalize()))
	)


func _state_label(status: String) -> String:
	return _t(
		"base.ui.age_roadmap.state.%s" % status,
		str(STATE_FALLBACKS.get(status, status.capitalize()))
	)


func _material_label(material: String) -> String:
	var fallback := material.replace("_", " ")
	if not fallback.is_empty():
		fallback = fallback.substr(0, 1).to_upper() + fallback.substr(1)
	return _t("base.ui.age_roadmap.material.%s" % material, fallback)


func _starter_label(id: String, fallback: String) -> String:
	if not id.begins_with("base:"):
		return fallback if not fallback.is_empty() else NOT_AVAILABLE
	var key := "base.content.starter.%s" % id.get_slice(":", 1)
	var locale := _locale()
	var localized := str(ContentI18n.display(key, locale))
	if localized.is_empty() or localized == key:
		return fallback if not fallback.is_empty() else NOT_AVAILABLE
	return localized


func _locale() -> String:
	if _i18n != null and _i18n.has_method("locale"):
		var active := str(_i18n.locale())
		if not active.is_empty():
			return active
	return "en"


func _number(value):
	if value is int:
		return float(value)
	if value is float and is_finite(value):
		return value
	return null


func _int_value(value):
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(floor(value))
	if value is String and value.is_valid_int():
		return int(value)
	return null


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n != null and _i18n.has_method("t"):
		var localized := str(_i18n.t(key, params))
		if not localized.is_empty() and not localized.begins_with("!"):
			return localized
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
