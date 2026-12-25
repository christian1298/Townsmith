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
##
## A focusable Sort control below the five age rows cycles presentation-only
## modes (Default, Name, Status, Threshold) over the modeled age rows. Default
## keeps the exact chronological Wood -> Information order and Copy/Export
## bytes; Name compares localized age labels case-insensitively and
## numeric-aware, Status ranks Current, Next, Locked, then Reached, and
## Threshold compares the population threshold numerically. Every mode ends
## with the age id as a stable tie-breaker, and the sorted order feeds the
## displayed blocks, the accessibility tree, focus traversal, and Copy/Export
## together. Sort is session-only, resets to Default on reveal, refuses while
## the roadmap is unavailable, and never writes a store or save.

const UiMotion = preload("res://ui_motion.gd")
const ContentI18n = preload("res://content_i18n.gd")
const Design = preload("res://ui_theme.gd")
## Compact padding for the dashboard's dense action buttons; the shared preset
## supplies the surface, border, radius, and focus ring.
const COMPACT_MARGINS := Vector4(Design.SPACE_S, Design.SPACE_XS, Design.SPACE_S, Design.SPACE_XS)

const REVEAL_SECONDS := 0.10
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_LIMIT := 160
const A11Y_LIVE_POLITE := 1
const NOT_AVAILABLE := "—"
const DASH := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "age_roadmap.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576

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

const SORT_DEFAULT := "default"
const SORT_NAME := "name"
const SORT_STATUS := "status"
const SORT_THRESHOLD := "threshold"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_NAME, SORT_STATUS, SORT_THRESHOLD,
]
const SORT_KEYS := {
	"default": ["base.ui.age_roadmap.sort.default", "Default"],
	"name": ["base.ui.age_roadmap.sort.name", "Name"],
	"status": ["base.ui.age_roadmap.sort.status", "Status"],
	"threshold": ["base.ui.age_roadmap.sort.threshold", "Threshold"],
}
## Status sort rank: the age the city is in first, then the next age, then
## locked ages, and already reached ages last.
const STATUS_SORT_RANK := {
	"current": 0,
	"next": 1,
	"locked": 2,
	"reached": 3,
}

## Semantic row tones from the design system: current is the accent, next is
## informational, reached is success, and locked/unavailable recede to muted.
const TEXT_ROLE := "text"
const DETAIL_ROLE := "text_muted"
const CURRENT_ROLE := "accent"
const NEXT_ROLE := "info"
const REACHED_ROLE := "success"
const LOCKED_ROLE := "text_muted"
const REASON_ROLE := "accent"

var _i18n
var _title: Label
var _summary: Label
var _reason: Label
var _rows: Array[Button] = []
var _row_order: Array[String] = []
var _row_by_age: Dictionary = {}
var _block_by_age: Dictionary = {}
var _detail_by_age: Dictionary = {}
var _texts: Dictionary = {}
var _details: Dictionary = {}
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _action_bar: HBoxContainer
var _sort_button: Button
var _sort_mode := SORT_DEFAULT
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
var _live: Label
var _state: Dictionary = {}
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
var _last_reveal_instant := true
var _reveal_tween = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", Design.SPACE_XS)

	_title = Label.new()
	_title.name = "AgeRoadmapTitle"
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_title, &"font_color", TEXT_ROLE)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "AgeRoadmapSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_summary, &"font_color", TEXT_ROLE)
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_reason = Label.new()
	_reason.name = "AgeRoadmapReason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reason.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_reason, &"font_color", REASON_ROLE)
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
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		Design.set_color_role(button, &"font_color", TEXT_ROLE)
		Design.set_color_role(button, &"font_focus_color", TEXT_ROLE)
		Design.set_color_role(button, &"font_hover_color", TEXT_ROLE)
		Design.set_style_role(button, &"normal", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
		Design.set_style_role(button, &"hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
		Design.set_style_role(button, &"pressed", func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED))
		Design.set_style_role(button, &"focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))
		button.set_meta("age_roadmap_age", age)
		button.pressed.connect(_on_row_pressed.bind(age))
		block.add_child(button)

		var detail := Label.new()
		detail.name = "%sDetail" % age.capitalize()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
		Design.set_color_role(detail, &"font_color", DETAIL_ROLE)
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		block.add_child(detail)

		_rows.append(button)
		_row_by_age[age] = button
		_block_by_age[age] = block
		_detail_by_age[age] = detail
		_texts[age] = ""
		_details[age] = ""
		_a11y_names[age] = ""
		_a11y_descriptions[age] = ""

	_sort_button = _make_action_button("Sort: Default", "AgeRoadmapSort")
	_sort_button.pressed.connect(_on_sort_pressed)
	add_child(_sort_button)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "AgeRoadmapActions"
	_action_bar.add_theme_constant_override("separation", Design.SPACE_S)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "AgeRoadmapCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "AgeRoadmapExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "AgeRoadmapStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_status, &"font_color", CURRENT_ROLE)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "AgeRoadmapLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	# Data rows/details, numeric summary, status, and error lines stay
	# explicitly LTR while the surrounding section mirrors as a unit (docs/16
	# §11c); localized titles and labels inherit the section direction.
	_summary.text_direction = Control.TEXT_DIRECTION_LTR
	_reason.text_direction = Control.TEXT_DIRECTION_LTR
	_status.text_direction = Control.TEXT_DIRECTION_LTR
	_live.text_direction = Control.TEXT_DIRECTION_LTR
	for button in _rows:
		button.text_direction = Control.TEXT_DIRECTION_LTR
	for age in AGE_ORDER:
		(_detail_by_age[age] as Label).text_direction = Control.TEXT_DIRECTION_LTR

	_refresh_titles()
	_render_state(_unavailable_state("unavailable"))


func _ready() -> void:
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_wire_focus_ring()
	_update_action_availability()


## Re-resolve every recorded semantic role from the active theme mode. The
## dashboard panels live under the HUD CanvasLayer, outside the root theme's
## reach; visual only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _action_bar != null:
		_update_action_availability()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if _state.is_empty():
		_render_state(_unavailable_state("unavailable"))
	else:
		_render_state(_state)
	_update_action_availability()


## Rewrite the section from one `progression_state(seed)` payload and the
## existing `starter_library(seed)` catalog. Returns the normalized snapshot.
func refresh(progression: Dictionary, catalog: Dictionary = {}) -> Dictionary:
	_refresh_titles()
	var state := _normalize(progression, catalog)
	_render_state(state)
	_update_action_availability()
	return _state.duplicate(true)


func reveal() -> void:
	reset_sort(false)
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0
	_update_action_availability()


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


## Age ids in current display order (Default is the chronological age order).
func age_order() -> Array:
	return _row_order.duplicate()


func sort_button() -> Button:
	return _sort_button


func sort_mode() -> String:
	return _sort_mode


func sort_active() -> bool:
	return _sort_mode != SORT_DEFAULT


func sort_text() -> String:
	return _sort_button.text if _sort_button != null else ""


func sort_a11y_name() -> String:
	return str(_sort_button.accessibility_name) if _sort_button != null else ""


func sort_a11y_description() -> String:
	return str(_sort_button.accessibility_description) \
		if _sort_button != null else ""


func has_sort_focus() -> bool:
	return _sort_button != null and _sort_button.has_focus()


func focus_sort() -> bool:
	if _sort_button == null or not _sort_button.is_visible_in_tree() \
			or _sort_button.disabled:
		return false
	_sort_button.grab_focus()
	return _sort_button.has_focus()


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


func focus_actions_first() -> bool:
	if focus_copy():
		return true
	if focus_export():
		return true
	return focus_sort()


func has_action_focus() -> bool:
	if _sort_button != null and _sort_button.has_focus():
		return true
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func has_control_focus() -> bool:
	return has_row_focus() or has_action_focus()


func focused_action() -> String:
	if _sort_button != null and _sort_button.has_focus():
		return "sort"
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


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
				if _rows.is_empty():
					return false
				_rows[_rows.size() - 1].grab_focus()
				return true
			"ui_down":
				if focus_copy():
					return true
				if _rows.is_empty():
					return false
				_rows[0].grab_focus()
				return true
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
			"ui_up":
				if _rows.is_empty():
					return false
				_rows[_rows.size() - 1].grab_focus()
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
			if index < 0 or index >= _row_order.size():
				return false
			_announce_row(_row_order[index])
			return true
	return false


## Keyboard path for focused Copy/Export controls and Ctrl+C. Age row
## Up/Down/Enter/Esc behavior is unchanged.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	var logical_code := code
	if is_layout_rtl():
		if code == KEY_LEFT:
			logical_code = KEY_RIGHT
		elif code == KEY_RIGHT:
			logical_code = KEY_LEFT
	if ctrl and not shift and logical_code == KEY_C:
		copy_age_roadmap()
		return true
	if has_sort_focus():
		if not shift and not ctrl:
			if logical_code == KEY_LEFT:
				return cycle_sort(-1)
			if logical_code == KEY_RIGHT \
					or logical_code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
				return cycle_sort(1)
		return false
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
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": (
			_copy_button.accessibility_description
			if _copy_button != null else ""),
		"export": (
			_export_button.accessibility_name if _export_button != null else ""),
		"export_desc": (
			_export_button.accessibility_description
			if _export_button != null else ""),
		"sort": _sort_button.accessibility_name if _sort_button != null else "",
		"sort_desc": (
			_sort_button.accessibility_description
			if _sort_button != null else ""),
		"sort_text": _sort_button.text if _sort_button != null else "",
		"sort_mode": _sort_mode,
		"order": _row_order.duplicate(),
		"status": _status.accessibility_name if _status != null else "",
		"status_desc": (
			_status.accessibility_description if _status != null else ""),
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
		"seed": null,
		"population": 0,
		"current_age": "",
		"current_age_index": null,
		"next_age": "",
		"next_threshold": 0,
		"progress": 0.0,
		"remaining": 0,
		"final_age": false,
		"current_materials": null,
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
				var raw_id_value = item.get("id", null)
				var item_id := ""
				if raw_id_value is String:
					item_id = str(raw_id_value)
				var raw_name_value = item.get("name", null)
				var raw_name := ""
				if raw_name_value is String \
						and not str(raw_name_value).strip_edges().is_empty():
					raw_name = str(raw_name_value)
				var item_name := raw_name if not raw_name.is_empty() else item_id
				if item_id.is_empty() and item_name.is_empty():
					continue
				var raw_category_value = item.get("category", null)
				var category_text := ""
				if raw_category_value is String:
					category_text = str(raw_category_value)
				(starters_by_age[item_age] as Array).append({
					"id": item_id,
					"name": item_name,
					"name_raw": null if raw_name.is_empty() else raw_name,
					"category": category_text,
					"category_raw": _string_or_null(raw_category_value),
					"system": _string_or_null(item.get("system", null)),
					"stories": _nonneg_int_or_null(item.get("stories", null)),
					"footprint": _footprint_or_null(item.get("footprint", null)),
					"resident_capacity": _nonneg_int_or_null(
						item.get("resident_capacity", null)),
					"job_slots": _nonneg_int_or_null(
						item.get("job_slots", null)),
					"material_cost": _nonneg_number_or_null(
						item.get("material_cost", null)),
					"available": _bool_or_null(item.get("available", null)),
				})
	for entry in ordered:
		var age := str(entry.get("age", ""))
		entry["starters"] = (starters_by_age.get(age, []) as Array).duplicate(true)

	var seed_value = _int_value(progression.get("seed", null))
	var age_index_value = _int_value(progression.get("age_index", null))
	var current_materials = _string_array_or_null(
		progression.get("materials", null))
	if current_materials != null and (current_materials as Array).is_empty():
		current_materials = null
	return {
		"available": true,
		"reason": "",
		"seed": seed_value,
		"population": int(population),
		"current_age": current_age,
		"current_age_index": age_index_value,
		"next_age": next_age,
		"next_threshold": int(next_threshold),
		"progress": progress,
		"remaining": remaining,
		"final_age": final_age,
		"current_materials": current_materials,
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
	_live.text = ""
	_refresh_titles()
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
		_update_action_availability()
		_apply_order()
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
	_update_action_availability()
	_apply_order()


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
	var role := DETAIL_ROLE
	match status:
		"current":
			role = CURRENT_ROLE
		"next":
			role = NEXT_ROLE
		"reached":
			role = REACHED_ROLE
		"locked":
			role = LOCKED_ROLE
		"unavailable":
			role = REASON_ROLE
		_:
			role = DETAIL_ROLE
	Design.set_color_role(button, &"font_color", role)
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
	if _copy_button != null:
		_copy_button.text = _t("base.ui.age_roadmap.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(
			_t(
				"base.ui.age_roadmap.copy_desc",
				"Copy the age roadmap as TSV."),
			A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t(
			"base.ui.age_roadmap.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(
			_t(
				"base.ui.age_roadmap.export_desc",
				"Save the age roadmap as a TSV file."),
			A11Y_DESCRIPTION_LIMIT)


func _announce_row(age: String) -> void:
	if _live == null or not AGE_ORDER.has(age):
		return
	var header := row_text(age)
	var detail := row_detail_text(age)
	var message := "%s. %s" % [header, detail] if not detail.is_empty() else header
	_announce(message, "row")


func _on_row_pressed(age: String) -> void:
	var button = _row_by_age.get(age, null)
	if button != null:
		button.grab_focus()
		_announce_row(age)


# --- sort -----------------------------------------------------------------

## Cycle the session-only presentation sort mode. Refuses (no state change,
## no announcement) while the roadmap has no modeled rows.
func cycle_sort(step: int = 1) -> bool:
	if not _has_roadmap_data() or _sort_button == null:
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	_sort_mode = str(SORT_ORDER[posmod(current + step, SORT_ORDER.size())])
	_apply_order()
	_announce(_sort_announcement(), "sort")
	return true


## Select a known deterministic sort mode. Unknown codes and empty/unavailable
## states are refused; an empty alias selects Default. Session-only: never
## writes a store, save, or export.
func select_sort(mode: String, announce_change: bool = true) -> bool:
	if not _has_roadmap_data() or _sort_button == null:
		return false
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = SORT_DEFAULT
	if not SORT_ORDER.has(normalized):
		return false
	_sort_mode = normalized
	_apply_order()
	if announce_change:
		_announce(_sort_announcement(), "sort")
	return true


func set_sort_mode(mode: String, announce_change: bool = true) -> bool:
	return select_sort(mode, announce_change)


## Reset session sort to Default. Called when the dashboard opens (reveal),
## when the roadmap becomes unavailable, and by tests. Never writes a save.
func reset_sort(announce_change: bool = false) -> void:
	_sort_mode = SORT_DEFAULT
	_apply_order()
	if announce_change and _has_roadmap_data():
		_announce(_sort_announcement(), "sort")


func _on_sort_pressed() -> void:
	if _sort_button != null and not _sort_button.has_focus():
		_sort_button.grab_focus()
	cycle_sort(1)


## Re-derive the display order from the current mode/state, reorder the age
## blocks, and keep the row ring in the same order so display, a11y, focus,
## and Copy/Export all agree. Default is a no-op beyond refreshing the label.
func _apply_order() -> void:
	if not bool(_state.get("available", false)):
		_sort_mode = SORT_DEFAULT
	var order := _display_order()
	if order != _row_order:
		_row_order.clear()
		for age in order:
			_row_order.append(str(age))
		_rows.clear()
		for age in _row_order:
			_rows.append(_row_by_age[age] as Button)
		_reorder_blocks(_row_order)
		if is_inside_tree():
			_wire_focus_ring()
	_refresh_sort_label()


## Age ids in deterministic display order. Default (and every unavailable
## state) keeps the chronological AGE_ORDER exactly as before.
func _display_order() -> Array:
	var order: Array = []
	for age in AGE_ORDER:
		order.append(age)
	if _sort_mode == SORT_DEFAULT or not bool(_state.get("available", false)):
		return order
	order.sort_custom(_age_before)
	return order


## Move the age blocks (button + detail) into display order while keeping the
## non-age children (title, summary, reason, sort, actions, status, live) in
## place.
func _reorder_blocks(order: Array) -> void:
	if _block_by_age.is_empty():
		return
	var base := 0x7fffffff
	for age in AGE_ORDER:
		var block = _block_by_age.get(age, null)
		if block == null:
			return
		base = mini(base, (block as Node).get_index())
	for position in order.size():
		var target = _block_by_age.get(str(order[position]), null)
		if target != null:
			move_child(target, base + position)


func _ages_by_id() -> Dictionary:
	var by_age: Dictionary = {}
	var raw_ages = _state.get("ages", null)
	if raw_ages is Array:
		for raw in raw_ages:
			if raw is Dictionary:
				var age := str(raw.get("age", ""))
				if AGE_ORDER.has(age) and not by_age.has(age):
					by_age[age] = raw
	return by_age


## Primary sort value for one age. `present=false` means the compared field is
## absent/invalid; those rows always sort last.
func _age_primary(age: String, by_age: Dictionary) -> Dictionary:
	var entry: Dictionary = by_age.get(age, {})
	match _sort_mode:
		SORT_NAME:
			var label := _age_label(age)
			return {
				"present": not label.strip_edges().is_empty(),
				"text": label,
				"value": 0.0,
			}
		SORT_STATUS:
			var code := str(entry.get("state", ""))
			return {
				"present": STATUS_SORT_RANK.has(code),
				"text": "",
				"value": float(STATUS_SORT_RANK.get(
					code, STATUS_SORT_RANK.size())),
			}
		SORT_THRESHOLD:
			var threshold = _int_or_null(entry.get("threshold", null))
			return {
				"present": threshold != null and int(threshold) >= 0,
				"text": "",
				"value": float(threshold) if threshold != null else 0.0,
			}
	return {"present": true, "text": "", "value": float(AGE_ORDER.find(age))}


## Stable comparator: present values first, then the mode's primary compare,
## then the age id (AGE_ORDER index) so equal keys never reorder arbitrarily.
func _age_before(left, right) -> bool:
	var left_age := str(left)
	var right_age := str(right)
	var by_age := _ages_by_id()
	var a := _age_primary(left_age, by_age)
	var b := _age_primary(right_age, by_age)
	var a_present := bool(a.get("present", false))
	var b_present := bool(b.get("present", false))
	if a_present != b_present:
		return a_present
	if a_present:
		var compared := 0
		if _sort_mode == SORT_NAME:
			compared = _natural_compare(
				str(a.get("text", "")), str(b.get("text", ""))
			)
		else:
			compared = _numeric_compare(
				float(a.get("value", 0.0)), float(b.get("value", 0.0))
			)
		if compared != 0:
			return compared < 0
	return AGE_ORDER.find(left_age) < AGE_ORDER.find(right_age)


func _numeric_compare(left: float, right: float) -> int:
	if left == right:
		return 0
	return -1 if left < right else 1


## Case-insensitive natural comparison: digit runs compare numerically, so
## "Age 2" precedes "Age 10" instead of sorting lexically.
func _natural_compare(left: String, right: String) -> int:
	var a := left.to_lower()
	var b := right.to_lower()
	var i := 0
	var j := 0
	while i < a.length() and j < b.length():
		var ca := a.substr(i, 1)
		var cb := b.substr(j, 1)
		if ca.is_valid_int() and cb.is_valid_int():
			var start_a := i
			while i < a.length() and a.substr(i, 1).is_valid_int():
				i += 1
			var start_b := j
			while j < b.length() and b.substr(j, 1).is_valid_int():
				j += 1
			var na := a.substr(start_a, i - start_a).to_int()
			var nb := b.substr(start_b, j - start_b).to_int()
			if na != nb:
				return -1 if na < nb else 1
		else:
			if ca != cb:
				return -1 if ca < cb else 1
			i += 1
			j += 1
	if i < a.length():
		return 1
	if j < b.length():
		return -1
	return 0


func _sort_mode_text(mode: String) -> String:
	var spec: Array = SORT_KEYS.get(mode, [])
	if spec.size() == 2:
		return _t(str(spec[0]), str(spec[1]))
	return _t("base.ui.age_roadmap.sort.default", "Default")


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var mode_text := _sort_mode_text(_sort_mode)
	_sort_button.text = _clip(
		_t("base.ui.age_roadmap.sort.label", "Sort: {mode}", {"mode": mode_text}),
		A11Y_NAME_LIMIT
	)
	_sort_button.accessibility_name = _clip(
		_t(
			"base.ui.age_roadmap.sort.a11y_name",
			"Sort age rows: {mode}",
			{"mode": mode_text}
		),
		A11Y_NAME_LIMIT
	)
	_sort_button.accessibility_description = _clip(
		_t(
			"base.ui.age_roadmap.sort.a11y_desc",
			"Press Enter, Space, A, Left, or Right to change the age sort order."
		),
		A11Y_DESCRIPTION_LIMIT
	)


func _sort_announcement() -> String:
	var mode_text := _sort_mode_text(_sort_mode)
	var count := _row_order.size()
	if count == 0:
		return _t(
			"base.ui.age_roadmap.sort.announce_empty",
			"Sorted by {mode}. No age rows.",
			{"mode": mode_text}
		)
	return _t(
		"base.ui.age_roadmap.sort.announce",
		"Sorted by {mode}. {count} ages.",
		{"mode": mode_text, "count": _fmt_int(count)}
	)


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _action_bar != null and _action_bar.visible \
		and is_visible_in_tree() \
		and _copy_button != null and _copy_button.visible \
		and not _copy_button.disabled \
		and _export_button != null and _export_button.visible \
		and not _export_button.disabled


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


func announce_count() -> int:
	return _announce_count


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func action_focus_neighbors_ok() -> bool:
	if _sort_button == null or _copy_button == null or _export_button == null:
		return false
	for button in [_sort_button, _copy_button, _export_button]:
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


func _has_roadmap_data() -> bool:
	if not bool(_state.get("available", false)):
		return false
	var ages_value = _state.get("ages", null)
	return ages_value is Array and not (ages_value as Array).is_empty()


func _missing_status() -> String:
	if not bool(_state.get("available", false)):
		return "unavailable"
	if not _has_roadmap_data():
		return "empty"
	if not is_visible_in_tree():
		return "closed"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.age_roadmap.copy_empty" if is_copy
			else "base.ui.age_roadmap.export_empty",
			"No age roadmap data to copy." if is_copy
			else "No age roadmap data to export."
		)
	if status == "closed":
		return _t(
			"base.ui.age_roadmap.copy_closed" if is_copy
			else "base.ui.age_roadmap.export_closed",
			"Age roadmap panel closed; nothing to copy." if is_copy
			else "Age roadmap panel closed; nothing to export."
		)
	return _t(
		"base.ui.age_roadmap.copy_unavailable" if is_copy
		else "base.ui.age_roadmap.export_unavailable",
		"Age roadmap unavailable; nothing to copy." if is_copy
		else "Age roadmap unavailable; nothing to export."
	)


func export_columns() -> Array:
	return [
		_t("base.ui.age_roadmap.export.column.section", "Section"),
		_t("base.ui.age_roadmap.export.column.id", "ID"),
		_t("base.ui.age_roadmap.export.column.field", "Field"),
		_t("base.ui.age_roadmap.export.column.value", "Value"),
		_t("base.ui.age_roadmap.export.column.missing", "Missing"),
	]


func _missing_export(key: String, fallback: String) -> String:
	return _t("base.ui.age_roadmap.export.missing." + key, fallback)


func _export_add(
		rows: Array, section: String, id_text: String, field: String,
		value: String, missing: String = "") -> void:
	rows.append([section, id_text, field, value, missing])


func _starter_sort_less(a: Dictionary, b: Dictionary) -> bool:
	return _starter_sort_key(a) < _starter_sort_key(b)


func _starter_sort_key(starter: Dictionary) -> String:
	var id_text := str(starter.get("id", ""))
	var id_prefix := "0" if not id_text.is_empty() else "1"
	return "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
		id_prefix,
		id_text,
		str(starter.get("name_raw", "")),
		str(starter.get("category_raw", "")),
		str(starter.get("system", "")),
		str(starter.get("stories", "")),
		str(starter.get("footprint", "")),
		str(starter.get("resident_capacity", "")),
		str(starter.get("job_slots", "")),
		str(starter.get("material_cost", "")),
		str(starter.get("available", "")),
	]


func _sorted_starters(entry: Dictionary) -> Array:
	var result: Array = []
	var raw_starters = entry.get("starters", null)
	if raw_starters is Array:
		for raw in raw_starters:
			if raw is Dictionary:
				result.append(raw)
	result.sort_custom(_starter_sort_less)
	return result


func _starter_export_name(starter: Dictionary) -> String:
	var id_text := str(starter.get("id", ""))
	var fallback := ""
	var raw_name = starter.get("name_raw", null)
	if raw_name is String:
		fallback = str(raw_name)
	return _starter_label(id_text, fallback)


## All modeled age roadmap fields as deterministic localized TSV rows.
## Summary fields come first, then every age in fixed wood -> information
## order with each age's unlocked starter blueprints sorted by stable fields,
## independent of payload order or UI focus/selection/collapse state.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_roadmap_data():
		return rows
	var section_summary := _t(
		"base.ui.age_roadmap.export.section.summary", "Summary")
	var section_age := _t(
		"base.ui.age_roadmap.export.section.age", "Age")
	var section_starter := _t(
		"base.ui.age_roadmap.export.section.starter", "Starter blueprint")
	var catalog_ok := bool(_state.get("catalog_available", false))
	var catalog_reason_text := _reason_label(
		str(_state.get("catalog_reason", "catalog_unavailable")))
	var catalog_missing_text := _t(
		"base.ui.age_roadmap.export.missing.catalog",
		"Starter catalog unavailable: {reason}.",
		{"reason": catalog_reason_text})
	var available_text := _t(
		"base.ui.age_roadmap.export.value.available", "Available")
	var unavailable_text := _t(
		"base.ui.age_roadmap.export.value.unavailable", "Unavailable")
	var yes_text := _t("base.ui.age_roadmap.export.value.yes", "Yes")
	var no_text := _t("base.ui.age_roadmap.export.value.no", "No")

	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.age_roadmap.export.field.availability", "Availability"),
		available_text if bool(_state.get("available", false)) \
			else unavailable_text)

	var seed_value = _int_or_null(_state.get("seed", null))
	if seed_value != null:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.seed", "Seed"),
			_fmt_int(int(seed_value)))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.seed", "Seed"),
			DASH, _missing_export("seed", "Seed not provided."))

	var population_value = _int_or_null(_state.get("population", null))
	if population_value != null and int(population_value) >= 0:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.population", "Population"),
			_fmt_int(int(population_value)))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.population", "Population"),
			DASH, _missing_export("population", "Population not provided."))

	var current_age := str(_state.get("current_age", ""))
	if AGE_ORDER.has(current_age):
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.current_age", "Current age"),
			_age_label(current_age))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.current_age", "Current age"),
			DASH, _missing_export("current_age", "Current age not provided."))

	var age_index_value = _int_or_null(_state.get("current_age_index", null))
	if age_index_value != null:
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.age_roadmap.export.field.current_age_index",
				"Current age index"),
			_fmt_int(int(age_index_value)))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.age_roadmap.export.field.current_age_index",
				"Current age index"),
			DASH,
			_missing_export(
				"current_age_index", "Current age index not provided."))

	var next_age := str(_state.get("next_age", ""))
	if AGE_ORDER.has(next_age):
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.next_age", "Next age"),
			_age_label(next_age))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.next_age", "Next age"),
			DASH, _missing_export("next_age", "Final age; no next age."))

	if not next_age.is_empty() and AGE_ORDER.has(next_age):
		var threshold_value = _int_or_null(_state.get("next_threshold", null))
		if threshold_value != null:
			_export_add(
				rows, section_summary, DASH,
				_t(
					"base.ui.age_roadmap.export.field.next_threshold",
					"Next threshold"),
				_fmt_int(int(threshold_value)))
		else:
			_export_add(
				rows, section_summary, DASH,
				_t(
					"base.ui.age_roadmap.export.field.next_threshold",
					"Next threshold"),
				DASH,
				_missing_export(
					"next_threshold", "Next threshold not provided."))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.age_roadmap.export.field.next_threshold",
				"Next threshold"),
			DASH,
			_missing_export(
				"next_threshold_final",
				"Final age; no next threshold."))

	var progress_value = _number_or_null(_state.get("progress", null))
	if progress_value != null:
		var progress_percent := _fmt_int(
			roundi(float(progress_value) * 100.0))
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.progress", "Progress"),
			_t(
				"base.ui.age_roadmap.export.value.progress", "{value}%",
				{"value": progress_percent}))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.progress", "Progress"),
			DASH, _missing_export("progress", "Progress not provided."))

	if not next_age.is_empty() and AGE_ORDER.has(next_age):
		var remaining_value = _int_or_null(_state.get("remaining", null))
		if remaining_value != null:
			_export_add(
				rows, section_summary, DASH,
				_t(
					"base.ui.age_roadmap.export.field.remaining",
					"Remaining residents"),
				_fmt_int(int(remaining_value)))
		else:
			_export_add(
				rows, section_summary, DASH,
				_t(
					"base.ui.age_roadmap.export.field.remaining",
					"Remaining residents"),
				DASH,
				_missing_export(
					"remaining", "Remaining residents not provided."))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.age_roadmap.export.field.remaining",
				"Remaining residents"),
			DASH,
			_missing_export(
				"remaining_final", "Final age; no remaining residents."))

	var final_age_value = _bool_or_null(_state.get("final_age", null))
	if final_age_value != null:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.final_age", "Final age"),
			yes_text if bool(final_age_value) else no_text)
	else:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.final_age", "Final age"),
			DASH, _missing_export("final_age", "Final age state not provided."))

	var current_materials = _state.get("current_materials", null)
	if current_materials is Array and not (current_materials as Array).is_empty():
		var material_names: Array[String] = []
		for material in current_materials:
			material_names.append(_material_label(str(material)))
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.age_roadmap.export.field.current_materials",
				"Current age materials"),
			", ".join(material_names))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.age_roadmap.export.field.current_materials",
				"Current age materials"),
			DASH,
			_missing_export(
				"current_materials",
				"No materials listed for the current age."))

	_export_add(
		rows, section_summary, DASH,
		_t(
			"base.ui.age_roadmap.export.field.catalog_available",
			"Starter catalog"),
		available_text if catalog_ok else unavailable_text)
	if catalog_ok:
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.age_roadmap.export.field.catalog_reason",
				"Starter catalog reason"),
			DASH,
			_missing_export("catalog_reason", "No starter catalog issue."))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.age_roadmap.export.field.catalog_reason",
				"Starter catalog reason"),
			catalog_reason_text)

	var ages_value = _state.get("ages", null)
	if ages_value is Array:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.age_count", "Age count"),
			_fmt_int((ages_value as Array).size()))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t("base.ui.age_roadmap.export.field.age_count", "Age count"),
			DASH, _missing_export("age_count", "Age count not provided."))

	var total_starters := 0
	var total_starters_ok := catalog_ok and ages_value is Array
	if total_starters_ok:
		for raw_entry in ages_value:
			if raw_entry is Dictionary:
				var entry_starters = raw_entry.get("starters", null)
				if entry_starters is Array:
					for raw in entry_starters:
						if raw is Dictionary:
							total_starters += 1
				else:
					total_starters_ok = false
	if total_starters_ok:
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.age_roadmap.export.field.starter_total",
				"Starter blueprint count"),
			_fmt_int(total_starters))
	else:
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.age_roadmap.export.field.starter_total",
				"Starter blueprint count"),
			DASH, catalog_missing_text if not catalog_ok \
				else _missing_export(
					"starter_total", "Starter blueprint count not provided."))

	var by_age: Dictionary = {}
	if ages_value is Array:
		for raw_entry in ages_value:
			if raw_entry is Dictionary:
				var age_key := str(raw_entry.get("age", ""))
				if AGE_ORDER.has(age_key) and not by_age.has(age_key):
					by_age[age_key] = raw_entry
	for age_key in _display_order():
		if not by_age.has(age_key):
			_export_add(
				rows, section_age, age_key,
				_t("base.ui.age_roadmap.export.field.age", "Age"),
				DASH, _missing_export("age_row", "Age row not provided."))
			continue
		var entry: Dictionary = by_age[age_key]
		var age_label := _age_label(age_key)
		_export_add(
			rows, section_age, age_key,
			_t("base.ui.age_roadmap.export.field.age", "Age"),
			age_label)
		var age_threshold = _int_or_null(entry.get("threshold", null))
		if age_threshold != null:
			_export_add(
				rows, section_age, age_key,
				_t("base.ui.age_roadmap.export.field.threshold", "Threshold"),
				_fmt_int(int(age_threshold)))
		else:
			_export_add(
				rows, section_age, age_key,
				_t("base.ui.age_roadmap.export.field.threshold", "Threshold"),
				DASH,
				_missing_export("threshold", "Threshold not provided."))
		var status_code := str(entry.get("state", ""))
		if AGE_STATES.has(status_code):
			_export_add(
				rows, section_age, age_key,
				_t("base.ui.age_roadmap.export.field.state", "State"),
				_state_label(status_code))
			_export_add(
				rows, section_age, age_key,
				_t(
					"base.ui.age_roadmap.export.field.state_code",
					"State code"),
				status_code)
		else:
			_export_add(
				rows, section_age, age_key,
				_t("base.ui.age_roadmap.export.field.state", "State"),
				DASH, _missing_export("state", "State not provided."))
			_export_add(
				rows, section_age, age_key,
				_t(
					"base.ui.age_roadmap.export.field.state_code",
					"State code"),
				DASH, _missing_export("state", "State not provided."))
		var age_materials = entry.get("materials", null)
		if age_materials is Array and not (age_materials as Array).is_empty():
			var age_material_names: Array[String] = []
			for material in age_materials:
				age_material_names.append(_material_label(str(material)))
			_export_add(
				rows, section_age, age_key,
				_t("base.ui.age_roadmap.export.field.materials", "Materials"),
				", ".join(age_material_names))
		else:
			_export_add(
				rows, section_age, age_key,
				_t("base.ui.age_roadmap.export.field.materials", "Materials"),
				DASH,
				_missing_export(
					"materials", "No materials listed for this age."))
		var starters_value = entry.get("starters", null)
		var sorted_starters: Array = _sorted_starters(entry)
		if not catalog_ok:
			_export_add(
				rows, section_age, age_key,
				_t(
					"base.ui.age_roadmap.export.field.starter_count",
					"Starter blueprint count"),
				DASH, catalog_missing_text)
			_export_add(
				rows, section_age, age_key,
				_t(
					"base.ui.age_roadmap.export.field.starters",
					"Starter blueprints"),
				DASH, catalog_missing_text)
		elif not (starters_value is Array):
			_export_add(
				rows, section_age, age_key,
				_t(
					"base.ui.age_roadmap.export.field.starter_count",
					"Starter blueprint count"),
				DASH,
				_missing_export(
					"starter_count", "Starter blueprint count not provided."))
			_export_add(
				rows, section_age, age_key,
				_t(
					"base.ui.age_roadmap.export.field.starters",
					"Starter blueprints"),
				DASH,
				_missing_export(
					"starters_data", "Starter blueprints not provided."))
		else:
			_export_add(
				rows, section_age, age_key,
				_t(
					"base.ui.age_roadmap.export.field.starter_count",
					"Starter blueprint count"),
				_fmt_int(sorted_starters.size()))
			if sorted_starters.is_empty():
				_export_add(
					rows, section_age, age_key,
					_t(
						"base.ui.age_roadmap.export.field.starters",
						"Starter blueprints"),
					DASH,
					_missing_export(
						"starters", "None unlock at this age."))
			else:
				var starter_names: Array[String] = []
				for raw_starter in sorted_starters:
					starter_names.append(
						_starter_export_name(raw_starter as Dictionary))
				_export_add(
					rows, section_age, age_key,
					_t(
						"base.ui.age_roadmap.export.field.starters",
						"Starter blueprints"),
					", ".join(starter_names))
		if not catalog_ok or not (starters_value is Array):
			continue
		for raw_starter in sorted_starters:
			var starter: Dictionary = raw_starter
			var starter_id := str(starter.get("id", ""))
			var starter_id_cell := starter_id if not starter_id.is_empty() else DASH
			if starter_id.is_empty():
				_export_add(
					rows, section_starter, DASH,
					_t(
						"base.ui.age_roadmap.export.field.starter_id",
						"Starter ID"),
					DASH,
					_missing_export(
						"starter_id", "Starter ID not provided."))
			_export_add(
				rows, section_starter, starter_id_cell,
				_t("base.ui.age_roadmap.export.field.age", "Age"),
				age_label)
			var starter_name := _starter_export_name(starter)
			if starter_name.is_empty() or starter_name == NOT_AVAILABLE:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t(
						"base.ui.age_roadmap.export.field.starter_name",
						"Name"),
					DASH,
					_missing_export(
						"starter_name", "Starter name not provided."))
			else:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t(
						"base.ui.age_roadmap.export.field.starter_name",
						"Name"),
					starter_name)
			var category_text = _string_or_null(starter.get("category_raw", null))
			if category_text != null:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t("base.ui.age_roadmap.export.field.category", "Category"),
					str(category_text))
			else:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t("base.ui.age_roadmap.export.field.category", "Category"),
					DASH,
					_missing_export("category", "Category not provided."))
			var system_text = _string_or_null(starter.get("system", null))
			if system_text != null:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t(
						"base.ui.age_roadmap.export.field.system",
						"Structural system"),
					str(system_text))
			else:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t(
						"base.ui.age_roadmap.export.field.system",
						"Structural system"),
					DASH,
					_missing_export(
						"system", "Structural system not provided."))
			var stories_value = _int_or_null(starter.get("stories", null))
			if stories_value != null:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t("base.ui.age_roadmap.export.field.stories", "Stories"),
					_fmt_int(int(stories_value)))
			else:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t("base.ui.age_roadmap.export.field.stories", "Stories"),
					DASH,
					_missing_export("stories", "Stories not provided."))
			var footprint = starter.get("footprint", null)
			if footprint is Array and (footprint as Array).size() == 2:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t(
						"base.ui.age_roadmap.export.field.footprint",
						"Footprint"),
					_t(
						"base.ui.age_roadmap.export.value.footprint",
						"{width} × {depth} m",
						{
							"width": _fmt_float(float(footprint[0]), 1),
							"depth": _fmt_float(float(footprint[1]), 1),
						}))
			else:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t(
						"base.ui.age_roadmap.export.field.footprint",
						"Footprint"),
					DASH,
					_missing_export("footprint", "Footprint not provided."))
			var capacity_value = _int_or_null(
				starter.get("resident_capacity", null))
			if capacity_value != null:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t(
						"base.ui.age_roadmap.export.field.resident_capacity",
						"Resident capacity"),
					_fmt_int(int(capacity_value)))
			else:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t(
						"base.ui.age_roadmap.export.field.resident_capacity",
						"Resident capacity"),
					DASH,
					_missing_export(
						"resident_capacity",
						"Resident capacity not provided."))
			var job_slots_value = _int_or_null(
				starter.get("job_slots", null))
			if job_slots_value != null:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t("base.ui.age_roadmap.export.field.job_slots", "Job slots"),
					_fmt_int(int(job_slots_value)))
			else:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t("base.ui.age_roadmap.export.field.job_slots", "Job slots"),
					DASH,
					_missing_export("job_slots", "Job slots not provided."))
			var cost_value = _number_or_null(
				starter.get("material_cost", null))
			if cost_value != null:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t(
						"base.ui.age_roadmap.export.field.material_cost",
						"Material cost"),
					_fmt_float(float(cost_value), 2))
			else:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t(
						"base.ui.age_roadmap.export.field.material_cost",
						"Material cost"),
					DASH,
					_missing_export(
						"material_cost", "Material cost not provided."))
			var available_value = _bool_or_null(
				starter.get("available", null))
			if available_value != null:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t("base.ui.age_roadmap.export.field.available", "Available"),
					yes_text if bool(available_value) else no_text)
			else:
				_export_add(
					rows, section_starter, starter_id_cell,
					_t("base.ui.age_roadmap.export.field.available", "Available"),
					DASH,
					_missing_export(
						"available", "Availability not provided."))
	return rows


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
	if not _has_roadmap_data():
		return ""
	var title := _title.text if _title != null else _t(
		"base.ui.age_roadmap.title", "Age roadmap")
	var header := ""
	if bool(_state.get("available", false)):
		var current_age := str(_state.get("current_age", ""))
		var current_label := _age_label(current_age) \
			if AGE_ORDER.has(current_age) else DASH
		var population_value = _int_or_null(_state.get("population", null))
		var population_text := _fmt_int(int(population_value)) \
			if population_value != null else DASH
		var next_age := str(_state.get("next_age", ""))
		if not AGE_ORDER.has(next_age):
			header = _t(
				"base.ui.age_roadmap.export.summary_final",
				"{title} — Current: {age} · Population: {population} · final age",
				{
					"title": title,
					"age": current_label,
					"population": population_text,
				})
		else:
			var progress_value = _number_or_null(
				_state.get("progress", null))
			var progress_text := DASH
			if progress_value != null:
				progress_text = _fmt_int(
					roundi(float(progress_value) * 100.0))
			header = _t(
				"base.ui.age_roadmap.export.summary_available",
				"{title} — Current: {age} · Population: {population} · {progress}% to {next}",
				{
					"title": title,
					"age": current_label,
					"population": population_text,
					"progress": progress_text,
					"next": _age_label(next_age),
				})
	else:
		header = _t(
			"base.ui.age_roadmap.export.summary_unavailable",
			"{title} — Unavailable",
			{"title": title})
	var lines: PackedStringArray = PackedStringArray()
	lines.append("# " + header.replace("\n", " "))
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _has_roadmap_data():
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


## Record the full modeled age roadmap as TSV in the clipboard (headless
## reports the unavailable clipboard instead of pretending it wrote).
## Unavailable/empty/closed states refuse with explicit status and no text.
func copy_age_roadmap() -> Dictionary:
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
		_last_copy_result = result.duplicate(true)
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
	_last_copy_result = result.duplicate(true)
	var msg: String
	if result["status"] == "copied":
		msg = _t(
			"base.ui.age_roadmap.copied",
			"Copied {rows} age roadmap rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.age_roadmap.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} age roadmap rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled age roadmap as deterministic TSV. Writes through a
## `.tmp` sibling plus rename so a partial file never appears under the final
## name. Unavailable/empty/closed/oversized panels refuse before any filesystem
## write. `path` overrides `user://exports/age_roadmap.tsv`.
func export_age_roadmap(path: String = "") -> Dictionary:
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
		_last_export_result = result.duplicate(true)
		var missing_msg := _missing_message(missing_status, "export")
		_set_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result.duplicate(true)
		var large_msg := _t(
			"base.ui.age_roadmap.export_too_large",
			"Age roadmap too large to export."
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
		_last_export_result = result.duplicate(true)
		var failed_msg := _t(
			"base.ui.age_roadmap.export_failed",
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
	_last_export_result = result.duplicate(true)
	var msg := _t(
		"base.ui.age_roadmap.exported",
		"Exported {rows} age roadmap rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	copy_age_roadmap()


func _on_export_pressed() -> void:
	export_age_roadmap()


func _switch_action(step: int) -> void:
	var actions: Array = [_sort_button, _copy_button, _export_button]
	var index := 0
	for i in actions.size():
		if actions[i] != null and (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	if actions[next] != null:
		(actions[next] as Button).grab_focus()


func _activate_action() -> void:
	if _sort_button != null and _sort_button.has_focus():
		cycle_sort(1)
	elif _copy_button != null and _copy_button.has_focus():
		copy_age_roadmap()
	elif _export_button != null and _export_button.has_focus():
		export_age_roadmap()


func _update_action_availability() -> void:
	if _action_bar == null:
		return
	var populated := _has_roadmap_data()
	_action_bar.visible = populated
	var open := is_visible_in_tree()
	if _sort_button != null:
		_sort_button.disabled = not populated or not open
	if _copy_button != null:
		_copy_button.disabled = not populated or not open
	if _export_button != null:
		_export_button.disabled = not populated or not open
	if (not populated or not open) and has_action_focus():
		if _sort_button != null and _sort_button.has_focus():
			_sort_button.release_focus()
		if _copy_button != null and _copy_button.has_focus():
			_copy_button.release_focus()
		if _export_button != null and _export_button.has_focus():
			_export_button.release_focus()


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_LIVE_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)


func _announce(text: String, kind: String = "summary") -> void:
	var clipped := _clip(text, A11Y_NAME_LIMIT)
	_last_announcement = clipped
	_last_announcement_kind = kind
	_announce_count += 1
	if _live != null:
		_live.text = clipped
		_live.accessibility_name = _clip(
			_t(
				"base.ui.age_roadmap.a11y.live",
				"Age roadmap announcements"),
			A11Y_NAME_LIMIT)
		_live.accessibility_description = _clip(
			text, A11Y_DESCRIPTION_LIMIT)
		_live.accessibility_live = A11Y_LIVE_POLITE


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "panel_action", _render_action_button.bind(button))
	_render_action_button(button)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
	return button


func _render_action_button(button: Button) -> void:
	var styles := Design.button_styles(Design.BUTTON_SECONDARY)
	for state in styles:
		var style: StyleBoxFlat = styles[state]
		if state != "focus":
			style.content_margin_left = COMPACT_MARGINS.x
			style.content_margin_top = COMPACT_MARGINS.y
			style.content_margin_right = COMPACT_MARGINS.z
			style.content_margin_bottom = COMPACT_MARGINS.w
		button.add_theme_stylebox_override(state, style)
	var colors := Design.button_colors(Design.BUTTON_SECONDARY)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


func _wire_focus_ring() -> void:
	for index in _rows.size():
		var previous := _rows[(index - 1 + _rows.size()) % _rows.size()]
		var next := _rows[(index + 1) % _rows.size()]
		_rows[index].focus_neighbor_top = previous.get_path()
		_rows[index].focus_neighbor_bottom = next.get_path()
	var actions: Array = []
	if _sort_button != null:
		actions.append(_sort_button)
	if _copy_button != null:
		actions.append(_copy_button)
	if _export_button != null:
		actions.append(_export_button)
	if actions.size() >= 2:
		for index in actions.size():
			var previous = actions[
				(index - 1 + actions.size()) % actions.size()]
			var next = actions[(index + 1) % actions.size()]
			(actions[index] as Button).focus_neighbor_left = (
				next.get_path() if is_layout_rtl() else previous.get_path()
			)
			(actions[index] as Button).focus_neighbor_right = (
				previous.get_path() if is_layout_rtl() else next.get_path()
			)
		var action_top: NodePath = (actions[0] as Button).get_path()
		var action_bottom: NodePath = (actions[0] as Button).get_path()
		if not _rows.is_empty():
			action_top = _rows[_rows.size() - 1].get_path()
			action_bottom = _rows[0].get_path()
		for action in actions:
			(action as Button).focus_neighbor_top = action_top
			(action as Button).focus_neighbor_bottom = action_bottom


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


func _fmt_float(value: float, decimals: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return ("%." + str(decimals) + "f") % value


func _string_or_null(value):
	if value is String:
		var text := str(value).strip_edges()
		if not text.is_empty():
			return text
	return null


func _int_or_null(value):
	if value is bool or value == null:
		return null
	if value is int:
		return value
	if value is float and is_finite(value) \
			and absf(value - roundf(value)) < 0.000001:
		return int(roundf(value))
	if value is String and value.strip_edges().is_valid_int():
		return int(value.strip_edges())
	return null


func _nonneg_int_or_null(value):
	var parsed = _int_or_null(value)
	if parsed == null or int(parsed) < 0:
		return null
	return int(parsed)


func _number_or_null(value):
	if value is bool or value == null:
		return null
	if value is int:
		return float(value)
	if value is float and is_finite(value):
		return value
	if value is String and value.strip_edges().is_valid_float():
		var parsed := float(value.strip_edges())
		return parsed if is_finite(parsed) else null
	return null


func _nonneg_number_or_null(value):
	var parsed = _number_or_null(value)
	if parsed == null or float(parsed) < 0.0:
		return null
	return float(parsed)


func _bool_or_null(value):
	if value is bool:
		return value
	if value is int and (value == 0 or value == 1):
		return value == 1
	return null


func _string_array_or_null(value):
	if not (value is Array):
		return null
	var result: Array[String] = []
	for item in value:
		if not (item is String) or str(item).is_empty():
			return null
		result.append(str(item))
	return result


func _footprint_or_null(value):
	var parts: Array = []
	if value is Array:
		parts = value
	elif value is PackedFloat32Array:
		for item in value:
			parts.append(item)
	else:
		return null
	if parts.size() != 2:
		return null
	var footprint: Array[float] = []
	for item in parts:
		var parsed = _number_or_null(item)
		if parsed == null or float(parsed) <= 0.0:
			return null
		footprint.append(float(parsed))
	return footprint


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
