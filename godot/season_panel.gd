extends VBoxContainer

## Read-only "Season & weather" section for the F1 city dashboard.
##
## Consumes the bridge's existing deterministic weather payloads:
##   * `weather_sim_state()` for the current day, season, condition, intensity,
##     enabled toggle, exact construction-speed / heating-demand modifiers, and
##     the additive read-only `wind_x` / `wind_z` / `wind_speed` fields;
##   * three `weather_sim_for_day(day + offset, seed, enabled)` rows for the
##     next three days.
## No new simulation rule, RNG, save field, or checksum is added. Season
## length and calendar order come from the existing `weather.gd` constants,
## matching `core_city::weather`. When the payload is missing, closed, or
## invalid every row reads `—` with a localized reason; when weather effects
## are off the modifiers are neutral and the detail names the Settings toggle.
## The deterministic wind row reads the same day/seed wind as `weather.gd`, so
## it stays honest (and says so) while simulation effects or visual particles
## are off; a payload without wind fields falls back to `Weather.wind_for`.
##
## Layout is built once in `_init()`. `refresh()` only rewrites text and
## accessibility properties, so the dashboard's 0.5 s cadence allocates no
## nodes. The eight rows are focusable buttons reusing the build strip's gold
## focus ring; Enter/A on a forecast row expands its detail and announces the
## detail through a bounded polite live region. Expansion is instant and the
## panel reveal goes through `UiMotion`, so Reduced motion is respected.
## A focusable Sort control cycles presentation-only forecast modes (Default,
## Day, Weather type, Intensity, Construction effect, Heating demand) with
## numeric-aware comparison and stable day/kind/offset tie-breakers. The sorted
## order feeds display, a11y labels, expansion identity, and Copy/Export
## together; the current-conditions rows stay pinned. Default preserves the
## exact legacy row and TSV order. Sort is session-only and resets on reveal;
## it never touches a store or save.
## Focusable Copy and Export TSV actions join the same ring (visible/enabled
## only while the panel is open with modeled weather): Copy uses a clipboard
## seam and Export writes an atomic `user://exports/season.tsv` with every
## modeled current + forecast field, localized headers/reasons, TSV escaping,
## and row/byte caps. Neither action mutates state, stores, or saves.

const Weather = preload("res://weather.gd")
const UiMotion = preload("res://ui_motion.gd")
const Design = preload("res://ui_theme.gd")

const REVEAL_SECONDS := 0.10
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const A11Y_STATUS_LIMIT := 160
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "season.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576

const SEASON_CODES := ["spring", "summer", "autumn", "winter"]
const CONDITION_CODES := ["clear", "rain", "snow"]

const SORT_DEFAULT := "default"
const SORT_DAY := "day"
const SORT_WEATHER := "weather"
const SORT_INTENSITY := "intensity"
const SORT_EFFECT := "effect"
const SORT_HEAT := "heat"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_DAY, SORT_WEATHER, SORT_INTENSITY, SORT_EFFECT, SORT_HEAT,
]
const SORT_KEYS := {
	"default": ["base.ui.season.sort.default", "Default"],
	"day": ["base.ui.season.sort.day", "Day"],
	"weather": ["base.ui.season.sort.weather", "Weather type"],
	"intensity": ["base.ui.season.sort.intensity", "Intensity"],
	"effect": ["base.ui.season.sort.effect", "Construction effect"],
	"heat": ["base.ui.season.sort.heat", "Heating demand"],
}
const SEASON_FALLBACK := {
	"spring": "Spring", "summer": "Summer", "autumn": "Autumn", "winter": "Winter",
}
const CONDITION_FALLBACK := {"clear": "Clear", "rain": "Rain", "snow": "Snow"}

const ROW_SEASON := "season"
const ROW_WEATHER := "weather"
const ROW_BUILD := "build"
const ROW_HEATING := "heating"
const ROW_WIND := "wind"
const FORECAST_KEYS := ["forecast_1", "forecast_2", "forecast_3"]
const FOCUS_ROW_KEYS := [
	ROW_SEASON,
	ROW_WEATHER,
	ROW_BUILD,
	ROW_HEATING,
	"forecast_1",
	"forecast_2",
	"forecast_3",
	ROW_WIND,
]
const WIND_FALLBACK := {
	"calm": "Calm", "n": "N", "ne": "NE", "e": "E", "se": "SE",
	"s": "S", "sw": "SW", "w": "W", "nw": "NW",
}

const TEXT_ROLE := "text"
const DETAIL_ROLE := "text_muted"
const REASON_ROLE := "accent"
const STATUS_ROLE := "success"

var _i18n
var _title: Label
var _reason: Label
var _rows: Array[Button] = []
var _blocks: Dictionary = {}
var _texts: Dictionary = {}
var _details: Dictionary = {}
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _expanded: Dictionary = {}
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _sort_button: Button
var _sort_mode := SORT_DEFAULT
var _forecast_order: Array = [0, 1, 2]
var _status: Label
var _status_text := ""
var _live: Label
var _state: Dictionary = {"available": false, "reason": "unknown"}
var _available := false
var _visuals_enabled := true
var _forecast: Array = []
var _last_reveal_instant := true
var _reveal_tween = null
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
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _export_current: Dictionary = {}
var _export_forecast: Array = []
var _refusal_status := ""


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "SeasonTitle"
	_title.add_theme_font_size_override("font_size", 15)
	Design.set_color_role(_title, &"font_color", TEXT_ROLE)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_reason = Label.new()
	_reason.name = "SeasonReason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reason.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_reason, &"font_color", REASON_ROLE)
	_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reason.focus_mode = Control.FOCUS_NONE
	_reason.visible = false
	add_child(_reason)

	for key in FOCUS_ROW_KEYS:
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
		button.add_theme_font_size_override("font_size", 13)
		Design.set_color_role(button, &"font_color", TEXT_ROLE)
		Design.set_color_role(button, &"font_focus_color", TEXT_ROLE)
		Design.set_color_role(button, &"font_hover_color", TEXT_ROLE)
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		Design.set_style_role(button, &"focus", func() -> StyleBox: return _make_focus_ring())
		button.set_meta("season_key", key)
		button.pressed.connect(_on_row_pressed.bind(key))
		block.add_child(button)

		var detail := Label.new()
		detail.name = "%sDetail" % key.capitalize()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", 12)
		Design.set_color_role(detail, &"font_color", DETAIL_ROLE)
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		block.add_child(detail)
		add_child(block)

		_rows.append(button)
		_blocks[key] = {"block": block, "button": button, "detail": detail}
		_expanded[key] = false
		_texts[key] = ""
		_details[key] = ""
		_a11y_names[key] = ""
		_a11y_descriptions[key] = ""

	_sort_button = _make_action_button("Sort: Default", "SeasonSort")
	_sort_button.pressed.connect(_on_sort_pressed)
	add_child(_sort_button)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "SeasonActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "SeasonCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "SeasonExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "SeasonStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 11)
	Design.set_color_role(_status, &"font_color", STATUS_ROLE)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "SeasonPanelLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	visibility_changed.connect(_on_visibility_changed)
	# Data rows/details and numeric status lines stay explicitly LTR while the
	# section mirrors as a unit (docs/16 §11c).
	_reason.text_direction = Control.TEXT_DIRECTION_LTR
	_status.text_direction = Control.TEXT_DIRECTION_LTR
	_live.text_direction = Control.TEXT_DIRECTION_LTR
	for key in FOCUS_ROW_KEYS:
		(_blocks[key]["button"] as Button).text_direction = Control.TEXT_DIRECTION_LTR
		(_blocks[key]["detail"] as Label).text_direction = Control.TEXT_DIRECTION_LTR
	_refresh_titles()
	_render_unavailable()


func _ready() -> void:
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_wire_focus_ring()
	_wire_action_neighbors()
	_sync_actions()


## Re-resolve every recorded semantic role from the active theme mode. The
## dashboard panels live under the HUD CanvasLayer, outside the root theme's
## reach; visual only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if _available:
		_render_available()
	else:
		_render_unavailable()


## Rewrite the section from one `weather_sim_state()` payload plus up to three
## `weather_sim_for_day()` forecast rows. `visuals_enabled` is the live
## `[gameplay] weather_visuals` flag, used only for the wind row's honest
## off-state copy. Returns the parsed snapshot for the caller and the smoke.
func refresh(data: Dictionary, forecast: Array = [], visuals_enabled := true) -> Dictionary:
	_refresh_titles()
	_visuals_enabled = bool(visuals_enabled)
	_export_current = data.duplicate(true)
	_export_forecast = []
	for index in FORECAST_KEYS.size():
		var raw = forecast[index] if index < forecast.size() else null
		_export_forecast.append(
			(raw as Dictionary).duplicate(true) if raw is Dictionary else null
		)
	var parsed := _parse_payload(data)
	if parsed.is_empty():
		_available = false
		_forecast = []
		reset_sort(false)
		_state = {"available": false, "reason": _reason_code(data)}
		_refusal_status = ""
		if data.is_empty():
			_refusal_status = "empty"
		elif _reason_code(data) == "closed":
			_refusal_status = "closed"
		else:
			_refusal_status = "unavailable"
		_reset_expanded()
		_render_unavailable()
		return _snapshot()
	_available = true
	_refusal_status = ""
	_state = parsed.duplicate(true)
	_state["available"] = true
	var rows: Array = []
	for index in FORECAST_KEYS.size():
		var raw = forecast[index] if index < forecast.size() else null
		var row: Dictionary = {}
		if raw is Dictionary:
			row = _parse_payload(raw)
			if not row.is_empty() and not (raw as Dictionary).has("enabled"):
				row["enabled"] = bool(parsed["enabled"])
		rows.append(row)
	_forecast = rows
	_state["forecast_count"] = _forecast_count()
	_render_available()
	return _snapshot()


func reveal() -> void:
	reset_sort(false)
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0


func last_reveal_instant() -> bool:
	return _last_reveal_instant


# --- smoke / integration interface -----------------------------------------

func title_text() -> String:
	return _title.text if _title != null else ""


func reason_text() -> String:
	return _reason.text if _reason != null and _reason.visible else ""


func row_text(key: String) -> String:
	return str(_texts.get(key, ""))


func row_detail_text(key: String) -> String:
	return str(_details.get(key, ""))


func row_detail_visible(key: String) -> bool:
	var block: Dictionary = _blocks.get(key, {})
	if block.is_empty():
		return false
	var detail: Label = block["detail"]
	return detail.visible


func row_a11y_name(key: String) -> String:
	return str(_a11y_names.get(key, ""))


func row_a11y_description(key: String) -> String:
	return str(_a11y_descriptions.get(key, ""))


func rows() -> Array[Button]:
	return _rows.duplicate()


func is_expanded(key: String) -> bool:
	return bool(_expanded.get(key, false))


func live_region() -> Label:
	return _live


func live_text() -> String:
	return _live.text if _live != null else ""


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _action_bar != null and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible \
		and is_visible_in_tree()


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
	return str(_sort_button.accessibility_description) if _sort_button != null else ""


func has_sort_focus() -> bool:
	return _sort_button != null and _sort_button.has_focus()


func focus_sort() -> bool:
	if _sort_button == null or not _sort_button.is_visible_in_tree() \
			or _sort_button.disabled:
		return false
	_sort_button.grab_focus()
	return _sort_button.has_focus()


## Forecast offsets (0-based) in the current display order. Default is the
## legacy 0,1,2 order; every other mode is a deterministic permutation.
func forecast_order() -> Array:
	return _forecast_order.duplicate()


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


func has_action_focus() -> bool:
	if has_sort_focus():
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


func toggle(key: String) -> bool:
	if not _available or not FORECAST_KEYS.has(key):
		return false
	var index := FORECAST_KEYS.find(key)
	if index < 0 or index >= _forecast.size():
		return false
	var entry = _forecast[index]
	if not (entry is Dictionary) or (entry as Dictionary).is_empty():
		return false
	var expanding := not bool(_expanded.get(key, false))
	_expanded[key] = expanding
	_render_available()
	if expanding:
		_announce("%s: %s" % [
			str(_a11y_names.get(key, "")),
			str(_details.get(key, "")),
		])
	else:
		_live.text = ""
		_live.accessibility_name = _t(
			"base.ui.season.a11y.live", "Season weather details"
		)
	return expanding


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
				if focus_copy():
					return true
				return focus_first()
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
				return focus_last()
			"ui_down":
				return focus_first()
		return false
	if _rows.is_empty():
		return false
	match action:
		"ui_up":
			move_focus(-1)
			return true
		"ui_down":
			move_focus(1)
			return true
		"ui_accept":
			return handle_accept()
		"ui_left":
			if focused_index() == 0:
				return focus_export()
			return false
		"ui_right":
			if focused_index() == _rows.size() - 1:
				return focus_copy()
			return false
	return false


func handle_accept() -> bool:
	if has_sort_focus():
		return cycle_sort(1)
	if has_action_focus():
		_activate_action()
		return true
	if not _available:
		return false
	var index := focused_index()
	if index < 0:
		return false
	var key := str(FOCUS_ROW_KEYS[index])
	if FORECAST_KEYS.has(key):
		toggle(key)
	return true


func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	var logical_code := code
	if is_layout_rtl():
		if code == KEY_LEFT:
			logical_code = KEY_RIGHT
		elif code == KEY_RIGHT:
			logical_code = KEY_LEFT
	if ctrl and not shift and logical_code == KEY_C:
		copy_season()
		return true
	if has_sort_focus():
		if not shift and not ctrl:
			if logical_code == KEY_LEFT:
				return cycle_sort(-1)
			if logical_code == KEY_RIGHT or logical_code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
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


func state() -> Dictionary:
	return _state.duplicate(true)


func a11y_snapshot() -> Dictionary:
	return {
		"title": {
			"name": _title.accessibility_name,
			"description": _title.accessibility_description,
		},
		"live": {
			"name": _live.accessibility_name,
			"text": _live.text,
			"level": int(_live.accessibility_live),
		},
		"names": _a11y_names.duplicate(),
		"descriptions": _a11y_descriptions.duplicate(),
	}


func accessibility_snapshot() -> Dictionary:
	var rows: Dictionary = {}
	for key in FOCUS_ROW_KEYS:
		rows[key] = {
			"name": str(_a11y_names.get(key, "")),
			"description": str(_a11y_descriptions.get(key, "")),
		}
	return {
		"title": {
			"name": _title.accessibility_name,
			"description": _title.accessibility_description,
		},
		"reason": {
			"name": _reason.accessibility_name,
			"description": _reason.accessibility_description,
		},
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": _copy_button.accessibility_description if _copy_button != null else "",
		"export": _export_button.accessibility_name if _export_button != null else "",
		"export_desc": _export_button.accessibility_description if _export_button != null else "",
		"sort": _sort_button.accessibility_name if _sort_button != null else "",
		"sort_desc": _sort_button.accessibility_description if _sort_button != null else "",
		"sort_text": _sort_button.text if _sort_button != null else "",
		"sort_mode": _sort_mode,
		"status": _status.accessibility_name if _status != null else "",
		"rows": rows,
		"live": {
			"name": _live.accessibility_name,
			"description": _live.accessibility_description,
			"text": _live.text,
			"level": int(_live.accessibility_live),
		},
	}


# --- sort -----------------------------------------------------------------


## Cycle the session-only presentation sort mode. Refuses (no state change,
## no announcement) while the section has no modeled weather.
func cycle_sort(step: int = 1) -> bool:
	if not _available or _sort_button == null:
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	var next := posmod(current + step, SORT_ORDER.size())
	_sort_mode = str(SORT_ORDER[next])
	_after_sort_change(true)
	return true


## Select a known deterministic sort mode. Unknown codes and empty/unavailable
## states are refused; empty aliases Default. Session-only: never writes a
## store, save, or export.
func select_sort(mode: String, announce_change: bool = true) -> bool:
	if not _available or _sort_button == null:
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


## Reset session sort to Default. Called when the dashboard opens (reveal) and
## when the section loses its model; focus is left alone unless a reorder moved
## a focused row (rows stay focused by widget).
func reset_sort(announce_change: bool = false) -> void:
	_sort_mode = SORT_DEFAULT
	_forecast_order = [0, 1, 2]
	if _available:
		_render_available()
	_refresh_sort_label()
	if announce_change and _available:
		_announce(_sort_announcement(), "sort")


func _on_sort_pressed() -> void:
	if _sort_button != null and not _sort_button.has_focus():
		_sort_button.grab_focus()
	cycle_sort(1)


func _after_sort_change(announce_change: bool) -> void:
	if _available:
		_render_available()
	_refresh_sort_label()
	if announce_change:
		_announce(_sort_announcement(), "sort")


func _sort_mode_text(mode: String) -> String:
	var spec: Array = SORT_KEYS.get(mode, [])
	if spec.size() == 2:
		return _t(str(spec[0]), str(spec[1]))
	return _t("base.ui.season.sort.default", "Default")


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var mode_text := _sort_mode_text(_sort_mode)
	_sort_button.text = _clip(
		_t("base.ui.season.sort.label", "Sort: {mode}", {"mode": mode_text}),
		A11Y_NAME_LIMIT
	)
	_sort_button.accessibility_name = _clip(
		_t(
			"base.ui.season.sort.a11y_name",
			"Sort forecast rows: {mode}",
			{"mode": mode_text}
		),
		A11Y_NAME_LIMIT
	)
	_sort_button.accessibility_description = _clip(
		_t(
			"base.ui.season.sort.a11y_desc",
			"Press Enter, Space, A, Left, or Right to change the forecast sort order."
		),
		A11Y_DESCRIPTION_LIMIT
	)


func _sort_announcement() -> String:
	var mode_text := _sort_mode_text(_sort_mode)
	var count := _forecast_count()
	if count == 0:
		return _t(
			"base.ui.season.sort.announce_empty",
			"Sorted by {mode}. No forecast rows.",
			{"mode": mode_text}
		)
	return _t(
		"base.ui.season.sort.announce",
		"Sorted by {mode}. {count} forecast rows.",
		{"mode": mode_text, "count": _fmt_int(count)}
	)


## Forecast offsets in deterministic display order. Default keeps the legacy
## 0,1,2 order; other modes sort a copy with stable tie-breakers so consumers
## (display, a11y, expansion identity, Copy/Export) all agree.
func _ordered_forecast_indices() -> Array:
	var indices: Array = []
	for index in _forecast.size():
		indices.append(index)
	if _sort_mode == SORT_DEFAULT or indices.size() < 2:
		return indices
	indices.sort_custom(_forecast_index_before)
	return indices


func _forecast_entry(index: int) -> Dictionary:
	if index < 0 or index >= _forecast.size():
		return {}
	var entry = _forecast[index]
	return entry if entry is Dictionary else {}


## Primary value for the active mode. `present=false` means the row is missing
## or the compared field is absent/invalid; those rows always sort last.
func _forecast_primary(index: int) -> Dictionary:
	var entry := _forecast_entry(index)
	if entry.is_empty():
		return {"present": false, "value": 0.0}
	match _sort_mode:
		SORT_DAY:
			var day = _number(entry.get("day", null))
			if day == null or float(day) < 0.0:
				return {"present": false, "value": 0.0}
			return {"present": true, "value": float(day)}
		SORT_WEATHER:
			var condition := str(entry.get("condition", ""))
			if condition.is_empty():
				return {"present": false, "value": 0.0}
			var rank := CONDITION_CODES.find(condition)
			return {
				"present": true,
				"value": float(rank if rank >= 0 else CONDITION_CODES.size()),
			}
		SORT_INTENSITY:
			var intensity = _number(entry.get("intensity", null))
			return {
				"present": intensity != null,
				"value": float(intensity) if intensity != null else 0.0,
			}
		SORT_EFFECT:
			var speed = _number(entry.get("construction_speed", null))
			return {
				"present": speed != null,
				"value": float(speed) if speed != null else 0.0,
			}
		SORT_HEAT:
			var heating = _number(entry.get("heating_demand", null))
			return {
				"present": heating != null,
				"value": float(heating) if heating != null else 0.0,
			}
	return {"present": true, "value": float(index)}


## Numeric-aware primary compare. Day/weather ascend; intensity and heating
## demand put the strongest first; construction effect puts the slowest
## (strongest slowdown) first.
func _primary_compare(left: float, right: float) -> int:
	if left == right:
		return 0
	var descending := _sort_mode in [SORT_INTENSITY, SORT_HEAT]
	if descending:
		return -1 if left > right else 1
	return -1 if left < right else 1


func _forecast_day(index: int) -> float:
	var entry := _forecast_entry(index)
	var day = _number(entry.get("day", null))
	if day == null or float(day) < 0.0:
		return INF
	return float(day)


func _forecast_kind(index: int) -> int:
	return 0 if not _forecast_entry(index).is_empty() else 1


## Stable tie-breakers: primary value, then forecast day ascending (unknown
## last), then row kind (modeled forecast before missing), then original offset.
func _forecast_index_before(left, right) -> bool:
	var left_index := int(left)
	var right_index := int(right)
	var a := _forecast_primary(left_index)
	var b := _forecast_primary(right_index)
	var a_present := bool(a["present"])
	var b_present := bool(b["present"])
	if a_present != b_present:
		return a_present
	if a_present:
		var compared := _primary_compare(float(a["value"]), float(b["value"]))
		if compared != 0:
			return compared < 0
	var left_day := _forecast_day(left_index)
	var right_day := _forecast_day(right_index)
	if left_day != right_day:
		return left_day < right_day
	var left_kind := _forecast_kind(left_index)
	var right_kind := _forecast_kind(right_index)
	if left_kind != right_kind:
		return left_kind < right_kind
	return left_index < right_index


# --- copy / export ---------------------------------------------------------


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


func export_columns() -> Array:
	return [
		_t("base.ui.season.export.column.row", "Row"),
		_t("base.ui.season.export.column.day_offset", "Day offset"),
		_t("base.ui.season.export.column.day", "Day"),
		_t("base.ui.season.export.column.day_of_season", "Day of season"),
		_t("base.ui.season.export.column.season", "Season"),
		_t("base.ui.season.export.column.next_season", "Next season"),
		_t("base.ui.season.export.column.progress", "Progress %"),
		_t("base.ui.season.export.column.days_to_next", "Days to next"),
		_t("base.ui.season.export.column.condition", "Condition"),
		_t("base.ui.season.export.column.intensity", "Intensity %"),
		_t("base.ui.season.export.column.enabled", "Weather affects simulation"),
		_t("base.ui.season.export.column.construction_speed", "Construction speed %"),
		_t("base.ui.season.export.column.heating_demand", "Heating demand %"),
		_t("base.ui.season.export.column.wind_direction", "Wind direction"),
		_t("base.ui.season.export.column.wind_speed", "Wind speed (m/s)"),
		_t("base.ui.season.export.column.wind_x", "Wind X (m/s)"),
		_t("base.ui.season.export.column.wind_z", "Wind Z (m/s)"),
		_t("base.ui.season.export.column.seed", "Seed"),
		_t("base.ui.season.export.column.detail", "Detail"),
		_t("base.ui.season.export.column.missing", "Missing"),
	]


func _populated() -> bool:
	return _available and bool(_state.get("available", false))


func _missing_status() -> String:
	if _refusal_status != "":
		return _refusal_status
	if not bool(_state.get("available", false)):
		return "unavailable"
	if not is_inside_tree() or not is_visible_in_tree():
		return "closed"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.season.copy_empty" if is_copy
			else "base.ui.season.export_empty",
			"No season data to copy." if is_copy
			else "No season data to export."
		)
	if status == "closed":
		return _t(
			"base.ui.season.copy_closed" if is_copy
			else "base.ui.season.export_closed",
			"Season weather closed; nothing to copy." if is_copy
			else "Season weather closed; nothing to export."
		)
	return _t(
		"base.ui.season.copy_unavailable" if is_copy
		else "base.ui.season.export_unavailable",
		"Season weather unavailable; nothing to copy." if is_copy
		else "Season weather unavailable; nothing to export."
	)


func _export_row_label(offset: int) -> String:
	if offset <= 0:
		return _t("base.ui.season.export.row.current", "Current")
	return _t(
		"base.ui.season.export.row.forecast",
		"Forecast +{offset}",
		{"offset": _fmt_int(offset)}
	)


func _export_missing_reason(code: String) -> String:
	var fallback := code
	match code:
		"day":
			fallback = "Day unavailable."
		"season":
			fallback = "Season unavailable."
		"condition":
			fallback = "Condition unavailable."
		"intensity":
			fallback = "Intensity unavailable."
		"enabled":
			fallback = "Weather affects simulation state unavailable."
		"construction_speed":
			fallback = "Construction speed unavailable."
		"heating_demand":
			fallback = "Heating demand unavailable."
		"wind_direction":
			fallback = "Wind direction unavailable."
		"wind_speed":
			fallback = "Wind speed unavailable."
		"wind_x":
			fallback = "Wind X unavailable."
		"wind_z":
			fallback = "Wind Z unavailable."
		"seed":
			fallback = "Seed unavailable."
		"detail":
			fallback = "Detail unavailable."
		"forecast":
			fallback = "No forecast data."
	return _t("base.ui.season.export.missing.%s" % code, fallback)


func _add_missing(reasons: Array, code: String) -> void:
	var text := _export_missing_reason(code)
	if not reasons.has(text):
		reasons.append(text)


func _bool_export(value):
	if value is bool:
		return value
	if value is int and (value == 0 or value == 1):
		return value != 0
	return null


func _forecast_refusal(raw) -> String:
	if raw is Dictionary and not (raw as Dictionary).is_empty():
		var source: Dictionary = raw
		if not bool(source.get("ok", false)):
			var raw_reason := str(
				source.get("reason", source.get("error_code", source.get("code", "")))
			).strip_edges().to_lower()
			if raw_reason == "closed":
				return _reason_label("closed")
			if raw_reason == "invalid":
				return _reason_label("invalid")
			if raw_reason != "":
				return _t("base.ui.season.forecast_empty", "No forecast data.")
	return _t("base.ui.season.forecast_empty", "No forecast data.")


func _export_row(offset: int, raw, is_current: bool) -> Array:
	var row_label := _export_row_label(offset)
	var offset_text := _fmt_int(offset)
	var cells: Array = [
		row_label, offset_text, NOT_AVAILABLE, NOT_AVAILABLE, NOT_AVAILABLE,
		NOT_AVAILABLE, NOT_AVAILABLE, NOT_AVAILABLE, NOT_AVAILABLE,
		NOT_AVAILABLE, NOT_AVAILABLE, NOT_AVAILABLE, NOT_AVAILABLE,
		NOT_AVAILABLE, NOT_AVAILABLE, NOT_AVAILABLE, NOT_AVAILABLE,
		NOT_AVAILABLE, NOT_AVAILABLE, NOT_AVAILABLE,
	]
	if not (raw is Dictionary) or (raw as Dictionary).is_empty():
		cells[19] = _forecast_refusal(raw)
		return cells
	var source: Dictionary = raw
	if not is_current and not bool(source.get("ok", false)):
		cells[19] = _forecast_refusal(source)
		return cells
	var reasons: Array = []
	var day_value = _number(source.get("day", null))
	var day_ok := day_value != null and float(day_value) >= 0.0
	var day := int(floor(float(day_value))) if day_ok else 0
	if day_ok:
		cells[2] = _fmt_int(day)
		var offset_in_season := posmod(day, int(Weather.DAYS_PER_SEASON))
		var progress := roundi(
			float(offset_in_season) / float(Weather.DAYS_PER_SEASON) * 100.0
		)
		var days_to_next := int(Weather.DAYS_PER_SEASON) - offset_in_season
		cells[3] = _fmt_int(offset_in_season + 1)
		cells[6] = "%s%%" % _fmt_int(progress)
		cells[7] = _fmt_int(days_to_next)
	else:
		_add_missing(reasons, "day")

	var season_raw = source.get("season", null)
	var season_ok := season_raw is String and SEASON_CODES.has(str(season_raw))
	var season_code := str(season_raw) if season_ok else ""
	if season_ok:
		cells[4] = _season_label(season_code)
		var season_index := SEASON_CODES.find(season_code)
		var next_code := str(
			SEASON_CODES[(season_index + 1) % SEASON_CODES.size()]
		)
		cells[5] = _season_label(next_code)
	else:
		_add_missing(reasons, "season")

	var condition_raw = source.get("condition", null)
	var condition_ok := condition_raw is String \
		and CONDITION_CODES.has(str(condition_raw))
	var condition_code := str(condition_raw) if condition_ok else ""
	if condition_ok:
		cells[8] = _condition_label(condition_code)
	else:
		_add_missing(reasons, "condition")

	var intensity_value = _number(source.get("intensity", null))
	var intensity_ok := intensity_value != null
	var intensity_percent := 0
	if intensity_ok:
		intensity_percent = _percent_value(float(intensity_value))
		cells[9] = "%s%%" % _fmt_int(intensity_percent)
	else:
		_add_missing(reasons, "intensity")

	var enabled_value = _bool_export(source.get("enabled", null))
	var enabled_ok := enabled_value != null
	if enabled_ok:
		cells[10] = _t(
			"base.ui.season.export.yes" if bool(enabled_value)
			else "base.ui.season.export.no",
			"Yes" if bool(enabled_value) else "No"
		)
	else:
		_add_missing(reasons, "enabled")

	var speed_value = _number(source.get("construction_speed", null))
	var speed_ok := speed_value != null
	if speed_ok:
		cells[11] = "%s%%" % _fmt_int(roundi(float(speed_value) * 100.0))
	else:
		_add_missing(reasons, "construction_speed")

	var heating_value = _number(source.get("heating_demand", null))
	var heating_ok := heating_value != null
	if heating_ok:
		cells[12] = "%s%%" % _fmt_int(roundi(float(heating_value) * 100.0))
	else:
		_add_missing(reasons, "heating_demand")

	var wind_x_value = _number(source.get("wind_x", null))
	var wind_z_value = _number(source.get("wind_z", null))
	var wind_speed_value = _number(source.get("wind_speed", null))
	var wind_x_ok := wind_x_value != null
	var wind_z_ok := wind_z_value != null
	var wind_speed_ok := wind_speed_value != null and float(wind_speed_value) >= 0.0
	if wind_x_ok:
		cells[15] = _fmt_float(float(wind_x_value), 2)
	else:
		_add_missing(reasons, "wind_x")
	if wind_z_ok:
		cells[16] = _fmt_float(float(wind_z_value), 2)
	else:
		_add_missing(reasons, "wind_z")
	if wind_speed_ok:
		cells[14] = _fmt_float(
			clampf(float(wind_speed_value), 0.0, Weather.WIND_MAX_SPEED), 1
		)
	else:
		_add_missing(reasons, "wind_speed")
	if wind_x_ok and wind_z_ok:
		var vector := Vector3(float(wind_x_value), 0.0, float(wind_z_value))
		if wind_speed_ok:
			var speed := clampf(float(wind_speed_value), 0.0, Weather.WIND_MAX_SPEED)
			if vector.length() > 0.0001:
				vector = vector.normalized() * speed
			else:
				vector = Vector3.ZERO
		elif vector.length() > Weather.WIND_MAX_SPEED:
			vector = vector.normalized() * Weather.WIND_MAX_SPEED
		var descriptor := Weather.wind_descriptor(vector)
		cells[13] = _wind_direction_label(str(descriptor["direction"]))
	else:
		_add_missing(reasons, "wind_direction")

	var seed_value = _number(source.get("seed", null))
	if seed_value != null:
		cells[17] = _fmt_int(int(floor(float(seed_value))))
	else:
		_add_missing(reasons, "seed")

	if is_current:
		if day_ok and season_ok:
			var season_index := SEASON_CODES.find(season_code)
			var next_code := str(
				SEASON_CODES[(season_index + 1) % SEASON_CODES.size()]
			)
			var offset_in_season := posmod(day, int(Weather.DAYS_PER_SEASON))
			var days_to_next := int(Weather.DAYS_PER_SEASON) - offset_in_season
			var next_key := (
				"base.ui.season.season_next_one"
				if days_to_next == 1
				else "base.ui.season.season_next_many"
			)
			var next_fallback := (
				"Next: {next} in 1 day"
				if days_to_next == 1
				else "Next: {next} in {days} days"
			)
			cells[18] = _t(next_key, next_fallback, {
				"next": _season_label(next_code),
				"days": _fmt_int(days_to_next),
			})
		else:
			_add_missing(reasons, "detail")
	elif day_ok and intensity_ok and condition_ok and enabled_ok:
		var condition_label := _condition_label(condition_code)
		cells[18] = _t(
			"base.ui.season.forecast_detail"
				if bool(enabled_value)
				else "base.ui.season.forecast_detail_off",
			"Day {day} · intensity {intensity}% · {condition}"
				if bool(enabled_value)
				else "Day {day} · intensity {intensity}% · effects neutral (off)",
			{
				"day": _fmt_int(day),
				"intensity": _fmt_int(intensity_percent),
				"condition": condition_label,
			}
		)
	else:
		_add_missing(reasons, "detail")
	cells[19] = NOT_AVAILABLE if reasons.is_empty() else " ".join(reasons)
	return cells


## All modeled rows in deterministic order: current day then the forecast rows
## in the active sort order (Default keeps offsets 1-3), independent of UI
## expansion, payload key order, or display caps. Fields absent or invalid in
## the payload stay `—` with an explicit localized reason.
func export_rows() -> Array:
	var rows: Array = []
	if not _populated():
		return rows
	rows.append(_export_row(0, _export_current, true))
	var order := _ordered_forecast_indices()
	if order.size() != FORECAST_KEYS.size():
		order = [0, 1, 2]
	for raw_index in order:
		var index := int(raw_index)
		var raw = _export_forecast[index] if index < _export_forecast.size() else null
		rows.append(_export_row(index + 1, raw, false))
	return rows


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes
## using standard double-quote escaping so column shape survives round trips.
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


func _export_summary_text() -> String:
	var season_code := str(_state.get("season", "spring"))
	var condition_code := str(_state.get("condition", "clear"))
	var day := int(_state.get("day", 0))
	var intensity := _fmt_int(_percent_value(float(_state.get("intensity", 0.0))))
	return _t(
		"base.ui.season.export.summary",
		"{title} — {season} · day {day} · {condition} · {intensity}%",
		{
			"title": _title.text,
			"season": _season_label(season_code),
			"day": _fmt_int(day),
			"condition": _condition_label(condition_code),
			"intensity": intensity,
		}
	)


func export_text() -> String:
	if not _populated():
		return ""
	var summary_line := _export_summary_text().replace("\n", " ")
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	return "# " + summary_line + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _populated():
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


## Copy the full modeled season/weather table as TSV through the clipboard
## seam. Headless records the exact text and reports the unavailable clipboard.
func copy_season() -> Dictionary:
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
	var row_count := export_rows().size()
	result["ok"] = true
	result["rows"] = row_count
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	_last_copy_result = result.duplicate(true)
	var msg: String = _t(
		"base.ui.season.copied", "Copied {rows} season rows.",
		{"rows": _fmt_int(row_count)}
	) if result["status"] == "copied" else _t(
		"base.ui.season.copy_clipboard_unavailable",
		"Clipboard unavailable; {rows} season rows recorded.",
		{"rows": _fmt_int(row_count)}
	)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled season/weather table as deterministic TSV. Writes
## through a `.tmp` sibling plus rename so a partial file never appears under
## the final name. Unavailable/closed/empty/oversized panels refuse first.
## `path` overrides `user://exports/season.tsv`.
func export_season(path: String = "") -> Dictionary:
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
	var row_count := export_rows().size()
	result["rows"] = row_count
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result.duplicate(true)
		var large_msg := _t(
			"base.ui.season.export_too_large",
			"Season weather data too large to export."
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
			"base.ui.season.export_failed",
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
		"base.ui.season.exported", "Exported {rows} season rows to {file}.",
		{"rows": _fmt_int(row_count), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func copy_weather() -> Dictionary:
	return copy_season()


func export_weather(path: String = "") -> Dictionary:
	return export_season(path)


func _on_copy_pressed() -> void:
	copy_season()


func _on_export_pressed() -> void:
	export_season()


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_STATUS_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT
		)


func _make_action_button(label: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = label
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", 12)
	Design.set_refresh_role(button, "panel_action", _render_action_button.bind(button))
	_render_action_button(button)
	button.accessibility_name = label
	button.accessibility_description = label
	return button


func _sync_actions() -> void:
	var enabled := _populated() and is_inside_tree() and is_visible_in_tree()
	if _action_bar != null:
		_action_bar.visible = enabled
	if _copy_button != null:
		_copy_button.disabled = not enabled
	if _export_button != null:
		_export_button.disabled = not enabled
	if not enabled and has_action_focus():
		_release_action_focus()


func _on_visibility_changed() -> void:
	if not is_inside_tree():
		return
	_sync_actions()


func _release_action_focus() -> void:
	if _sort_button != null and _sort_button.has_focus():
		_sort_button.release_focus()
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()


func _switch_action(step: int) -> void:
	var actions: Array = [_sort_button, _copy_button, _export_button]
	var index := 0
	for i in actions.size():
		if actions[i] != null and (actions[i] as Control).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	var target = actions[next]
	if target != null:
		(target as Control).grab_focus()


func _activate_action() -> void:
	if _copy_button != null and _copy_button.has_focus():
		copy_season()
	elif _export_button != null and _export_button.has_focus():
		export_season()


# --- parsing and rendering -------------------------------------------------

func _parse_payload(data: Dictionary) -> Dictionary:
	if not bool(data.get("ok", false)):
		return {}
	var day_value = _number(data.get("day", null))
	var intensity = _number(data.get("intensity", null))
	var speed = _number(data.get("construction_speed", null))
	var heating = _number(data.get("heating_demand", null))
	var season := str(data.get("season", ""))
	var condition := str(data.get("condition", ""))
	if day_value == null or intensity == null or speed == null or heating == null:
		return {}
	if float(day_value) < 0.0:
		return {}
	if not SEASON_CODES.has(season) or not CONDITION_CODES.has(condition):
		return {}
	var day := int(floor(float(day_value)))
	var seed_value = _number(data.get("seed", null))
	var seed := int(floor(float(seed_value))) if seed_value != null else Weather.DEFAULT_SEED
	var wind := _parse_wind(data, day, seed)
	return {
		"enabled": bool(data.get("enabled", false)),
		"day": day,
		"season": season,
		"condition": condition,
		"intensity": float(intensity),
		"construction_speed": float(speed),
		"heating_demand": float(heating),
		"seed": seed,
		"wind": wind["vector"],
		"wind_speed": wind["speed"],
	}


## Read the additive payload wind fields when present; older or handcrafted
## payloads fall back to the same pure `Weather.wind_for(day, seed)` vector.
func _parse_wind(data: Dictionary, day: int, seed: int) -> Dictionary:
	var x = _number(data.get("wind_x", null))
	var z = _number(data.get("wind_z", null))
	var vector := Vector3.ZERO
	if x != null and z != null:
		vector = Vector3(float(x), 0.0, float(z))
		var speed_value = _number(data.get("wind_speed", null))
		if speed_value != null:
			var speed := clampf(float(speed_value), 0.0, Weather.WIND_MAX_SPEED)
			if vector.length() > 0.0001:
				vector = vector.normalized() * speed
			else:
				vector = Vector3.ZERO
		elif vector.length() > Weather.WIND_MAX_SPEED:
			vector = vector.normalized() * Weather.WIND_MAX_SPEED
	else:
		vector = Weather.wind_for(day, seed)
	return {"vector": vector, "speed": Weather.wind_speed(vector)}


func _reason_code(data: Dictionary) -> String:
	var raw := str(
		data.get("reason", data.get("error_code", data.get("code", "")))
	).strip_edges().to_lower()
	if raw == "closed":
		return "closed"
	if raw == "invalid":
		return "invalid"
	return "unknown"


func _reason_label(code: String) -> String:
	match code:
		"closed":
			return _t("base.ui.season.reason.closed", "weather clock closed")
		"invalid":
			return _t("base.ui.season.reason.invalid", "invalid data")
	return _t("base.ui.season.reason.unknown", "unavailable")


func _forecast_count() -> int:
	var count := 0
	for entry in _forecast:
		if entry is Dictionary and not (entry as Dictionary).is_empty():
			count += 1
	return count


func _reset_expanded() -> void:
	for key in FOCUS_ROW_KEYS:
		_expanded[key] = false


func _render_unavailable() -> void:
	if _title == null:
		return
	_live.text = ""
	if _live.accessibility_name.is_empty():
		_live.accessibility_name = _t(
			"base.ui.season.a11y.live", "Season weather details"
		)
	var reason_code := str(_state.get("reason", "unknown"))
	var reason_line := _t(
		"base.ui.season.unavailable",
		"Weather calendar unavailable: {reason}.",
		{"reason": _reason_label(reason_code)}
	)
	_reason.text = reason_line
	_reason.visible = true
	_reason.accessibility_name = _clip(reason_line, A11Y_NAME_LIMIT)
	_reason.accessibility_description = _clip(reason_line, A11Y_DESCRIPTION_LIMIT)
	for key in FOCUS_ROW_KEYS:
		var label_text := _row_label(key)
		var plain := "%s · %s" % [label_text, NOT_AVAILABLE]
		_set_row(key, plain, plain, NOT_AVAILABLE, true)
	_sync_actions()


func _render_available() -> void:
	if _title == null:
		return
	_reason.visible = false
	_reason.text = ""
	_reason.accessibility_name = ""
	_reason.accessibility_description = ""

	var day := int(_state.get("day", 0))
	var season_code := str(_state.get("season", "spring"))
	var condition := str(_state.get("condition", "clear"))
	var enabled := bool(_state.get("enabled", false))
	var intensity := float(_state.get("intensity", 0.0))
	var speed := float(_state.get("construction_speed", 1.0))
	var heating := float(_state.get("heating_demand", 1.0))

	var season_index := SEASON_CODES.find(season_code)
	if season_index < 0:
		season_index = int(Weather.season_for(day))
	var next_code: String = str(SEASON_CODES[(season_index + 1) % SEASON_CODES.size()])
	var days_per_season := int(Weather.DAYS_PER_SEASON)
	var offset := posmod(day, days_per_season)
	var day_in_season := offset + 1
	var progress := roundi(float(offset) / float(days_per_season) * 100.0)
	var days_to_next := days_per_season - offset
	_state["next_season"] = next_code
	_state["day_in_season"] = day_in_season
	_state["progress_percent"] = progress
	_state["days_to_next"] = days_to_next

	var season_label := _season_label(season_code)
	var next_label := _season_label(next_code)
	var season_plain := _t(
		"base.ui.season.season_row",
		"Season · {season} · day {day} of {days} · {percent}%",
		{
			"season": season_label,
			"day": _fmt_int(day_in_season),
			"days": _fmt_int(days_per_season),
			"percent": _fmt_int(progress),
		}
	)
	var next_key := (
		"base.ui.season.season_next_one"
		if days_to_next == 1
		else "base.ui.season.season_next_many"
	)
	var next_fallback := (
		"Next: {next} in 1 day"
		if days_to_next == 1
		else "Next: {next} in {days} days"
	)
	var season_detail := _t(next_key, next_fallback, {
		"next": next_label,
		"days": _fmt_int(days_to_next),
	})
	_set_row(ROW_SEASON, season_plain, season_plain, season_detail, true)

	var condition_label := _condition_label(condition)
	var intensity_text := _fmt_int(_percent_value(intensity))
	var weather_plain := _t(
		"base.ui.season.weather_row",
		"Weather · {condition} · intensity {intensity}%",
		{"condition": condition_label, "intensity": intensity_text}
	)
	var weather_detail := _t(
		"base.ui.season.weather_on"
			if enabled
			else "base.ui.season.weather_off",
		"Weather affects simulation: On"
			if enabled
			else "Weather affects simulation: Off · effects neutral"
	)
	_set_row(ROW_WEATHER, weather_plain, weather_plain, weather_detail, true)

	var speed_text := _fmt_int(roundi(speed * 100.0))
	var build_plain := _t(
		"base.ui.season.build_row",
		"Construction speed · {speed}%",
		{"speed": speed_text}
	)
	var build_detail: String
	if not enabled:
		build_detail = _t(
			"base.ui.season.effect_off",
			"Neutral 100%: weather affects simulation is off."
		)
	elif condition == "clear" or speed >= 0.999:
		build_detail = _t(
			"base.ui.season.build_neutral", "Neutral 100%: clear weather."
		)
	else:
		build_detail = _t(
			"base.ui.season.build_active",
			"{condition} sets construction speed to {speed}%.",
			{"condition": condition_label, "speed": speed_text}
		)
	_set_row(ROW_BUILD, build_plain, build_plain, build_detail, true)

	var heating_text := _fmt_int(roundi(heating * 100.0))
	var heating_plain := _t(
		"base.ui.season.heating_row",
		"Heating demand · {heating}%",
		{"heating": heating_text}
	)
	var heating_detail: String
	if not enabled:
		heating_detail = _t(
			"base.ui.season.effect_off",
			"Neutral 100%: weather affects simulation is off."
		)
	elif heating > 1.001:
		heating_detail = _t(
			"base.ui.season.heating_active",
			"{season} sets heating demand to {heating}%.",
			{"season": season_label, "heating": heating_text}
		)
	else:
		heating_detail = _t(
			"base.ui.season.heating_neutral",
			"Neutral 100%: outside winter."
		)
	_set_row(ROW_HEATING, heating_plain, heating_plain, heating_detail, true)

	_forecast_order = _ordered_forecast_indices()
	for slot in FORECAST_KEYS.size():
		var key := str(FORECAST_KEYS[slot])
		var source_index := int(_forecast_order[slot]) \
			if slot < _forecast_order.size() else slot
		var offset_day := source_index + 1
		var identity_key := str(FORECAST_KEYS[source_index])
		var raw_entry = _forecast[source_index] \
			if source_index < _forecast.size() else null
		var entry: Dictionary = raw_entry if raw_entry is Dictionary else {}
		var expanded := bool(_expanded.get(identity_key, false))
		if entry.is_empty():
			var forecast_label := _t(
				"base.ui.season.label.forecast",
				"Forecast +{offset}",
				{"offset": _fmt_int(offset_day)}
			)
			var missing_plain := "%s · %s" % [forecast_label, NOT_AVAILABLE]
			_set_row(
				key,
				missing_plain,
				missing_plain,
				_t("base.ui.season.forecast_empty", "No forecast data."),
				true
			)
			continue
		var row_enabled := bool(entry.get("enabled", enabled))
		var row_day := int(entry.get("day", day))
		var row_season := _season_label(str(entry.get("season", "spring")))
		var row_condition_code := str(entry.get("condition", "clear"))
		var row_condition := _condition_label(row_condition_code)
		var row_intensity := _fmt_int(
			_percent_value(float(entry.get("intensity", 0.0)))
		)
		var row_speed := _fmt_int(
			roundi(float(entry.get("construction_speed", 1.0)) * 100.0)
		)
		var row_heating := _fmt_int(
			roundi(float(entry.get("heating_demand", 1.0)) * 100.0)
		)
		var plain := _t(
			"base.ui.season.forecast_row",
			"Forecast +{offset} · {season} · {condition} · build {speed}% · heat {heating}%",
			{
				"offset": _fmt_int(offset_day),
				"season": row_season,
				"condition": row_condition,
				"speed": row_speed,
				"heating": row_heating,
			}
		)
		var detail_params := {
			"day": _fmt_int(row_day),
			"intensity": row_intensity,
			"condition": row_condition,
		}
		var detail := _t(
			"base.ui.season.forecast_detail"
				if row_enabled
				else "base.ui.season.forecast_detail_off",
			"Day {day} · intensity {intensity}% · {condition}"
				if row_enabled
				else "Day {day} · intensity {intensity}% · effects neutral (off)",
			detail_params
		)
		var marker := "▾" if expanded else ("◂" if is_layout_rtl() else "▸")
		_set_row(key, "%s %s" % [marker, plain], plain, detail, expanded)

	var wind_vector: Vector3 = _state.get("wind", Vector3.ZERO)
	var wind_speed := Weather.wind_speed(wind_vector)
	var wind_desc := Weather.wind_descriptor(wind_vector)
	var wind_code := str(wind_desc["direction"])
	var wind_direction := _wind_direction_label(wind_code)
	var wind_speed_text := _fmt_float(wind_speed, 1)
	var wind_plain := _t(
		"base.ui.season.wind_row",
		"Wind · {direction} · {speed} m/s",
		{"direction": wind_direction, "speed": wind_speed_text}
	)
	var wind_detail: String
	if not _visuals_enabled and not enabled:
		wind_detail = _t(
			"base.ui.season.wind_both_off",
			"Weather visuals: Off · weather affects simulation: Off · wind still deterministic."
		)
	elif not _visuals_enabled:
		wind_detail = _t(
			"base.ui.season.wind_visuals_off",
			"Weather visuals: Off · deterministic wind still shown."
		)
	elif not enabled:
		wind_detail = _t(
			"base.ui.season.wind_effects_off",
			"Weather affects simulation: Off · wind is presentation only."
		)
	elif bool(wind_desc["calm"]):
		wind_detail = _t(
			"base.ui.season.wind_calm_detail",
			"Calm: near-zero deterministic wind speed."
		)
	else:
		wind_detail = _t(
			"base.ui.season.wind_normal",
			"Deterministic from the simulated day and seed."
		)
	_set_row(ROW_WIND, wind_plain, wind_plain, wind_detail, true)
	_state["visuals_enabled"] = _visuals_enabled
	_state["wind_speed"] = wind_speed
	_state["wind_direction"] = wind_code
	_state["wind_calm"] = bool(wind_desc["calm"])
	_sync_actions()


func _set_row(
	key: String,
	display_text: String,
	a11y_text: String,
	detail_text: String,
	detail_visible: bool
) -> void:
	var block: Dictionary = _blocks.get(key, {})
	if block.is_empty():
		return
	var button: Button = block["button"]
	var detail: Label = block["detail"]
	button.text = display_text
	detail.text = detail_text
	detail.visible = detail_visible
	_texts[key] = display_text
	_details[key] = detail_text
	_a11y_names[key] = _clip(a11y_text, A11Y_NAME_LIMIT)
	_a11y_descriptions[key] = _clip(detail_text, A11Y_DESCRIPTION_LIMIT)
	button.accessibility_name = _a11y_names[key]
	button.accessibility_description = _a11y_descriptions[key]


func _refresh_titles() -> void:
	if _title == null:
		return
	_refresh_sort_label()
	_title.text = _t("base.ui.season.title", "Season & weather")
	_title.accessibility_name = _clip(
		_t("base.ui.season.a11y.title", "Season and weather effects"),
		A11Y_NAME_LIMIT
	)
	_title.accessibility_description = _clip(
		_t(
			"base.ui.season.a11y.description",
			"Read-only season and weather effects. Changes nothing."
		),
		A11Y_DESCRIPTION_LIMIT
	)
	if _live != null:
		_live.accessibility_live = A11Y_LIVE_POLITE
		if _live.text.is_empty():
			_live.accessibility_name = _clip(
				_t("base.ui.season.a11y.live", "Season weather details"),
				A11Y_NAME_LIMIT
			)
	if _copy_button != null:
		_copy_button.text = _t("base.ui.season.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(
			_t(
				"base.ui.season.copy_desc",
				"Copy the season and weather data as TSV."
			),
			A11Y_DESCRIPTION_LIMIT
		)
	if _export_button != null:
		_export_button.text = _t("base.ui.season.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(
			_t(
				"base.ui.season.export_desc",
				"Save the season and weather data as a TSV file."
			),
			A11Y_DESCRIPTION_LIMIT
		)


func _announce(message: String, kind: String = "summary", set_status := false) -> void:
	if set_status:
		_set_status(message)
	_last_announcement = _clip(message, A11Y_DESCRIPTION_LIMIT)
	_last_announcement_kind = kind
	_announce_count += 1
	if _live == null:
		return
	var bounded := _clip(message, A11Y_NAME_LIMIT)
	_live.text = bounded
	_live.accessibility_name = bounded
	_live.accessibility_description = _clip(message, A11Y_DESCRIPTION_LIMIT)
	_live.accessibility_live = A11Y_LIVE_POLITE


func _on_row_pressed(key: String) -> void:
	var block: Dictionary = _blocks.get(key, {})
	if block.is_empty():
		return
	(block["button"] as Button).grab_focus()
	if FORECAST_KEYS.has(key):
		toggle(key)


func _wire_focus_ring() -> void:
	for index in _rows.size():
		var previous := _rows[(index - 1 + _rows.size()) % _rows.size()]
		var next := _rows[(index + 1) % _rows.size()]
		_rows[index].focus_neighbor_top = previous.get_path()
		_rows[index].focus_neighbor_bottom = next.get_path()
	_wire_action_neighbors()


func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or _sort_button == null \
			or _rows.is_empty() or not is_inside_tree():
		return
	_copy_button.focus_neighbor_left = (
		_export_button.get_path() if is_layout_rtl() else _sort_button.get_path())
	_copy_button.focus_neighbor_right = (
		_sort_button.get_path() if is_layout_rtl() else _export_button.get_path())
	_export_button.focus_neighbor_left = (
		_sort_button.get_path() if is_layout_rtl() else _copy_button.get_path())
	_export_button.focus_neighbor_right = (
		_copy_button.get_path() if is_layout_rtl() else _sort_button.get_path())
	_sort_button.focus_neighbor_left = _sort_button.get_path()
	_sort_button.focus_neighbor_right = _sort_button.get_path()
	var first_row: Button = _rows[0]
	var last_row: Button = _rows[_rows.size() - 1]
	_sort_button.focus_neighbor_top = last_row.get_path()
	_sort_button.focus_neighbor_bottom = first_row.get_path()
	_copy_button.focus_neighbor_top = last_row.get_path()
	_export_button.focus_neighbor_top = last_row.get_path()
	_copy_button.focus_neighbor_bottom = first_row.get_path()
	_export_button.focus_neighbor_bottom = first_row.get_path()
	if is_layout_rtl():
		first_row.focus_neighbor_right = _export_button.get_path()
		last_row.focus_neighbor_left = _copy_button.get_path()
	else:
		first_row.focus_neighbor_left = _export_button.get_path()
		last_row.focus_neighbor_right = _copy_button.get_path()


func _make_focus_ring() -> StyleBoxFlat:
	return Design.box(Color(Design.accent(), 0.14), Design.focus(), 2, 5, Vector4.ZERO)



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


func _row_label(key: String) -> String:
	match key:
		ROW_SEASON:
			return _t("base.ui.season.label.season", "Season")
		ROW_WEATHER:
			return _t("base.ui.season.label.weather", "Weather")
		ROW_BUILD:
			return _t("base.ui.season.label.build", "Construction speed")
		ROW_HEATING:
			return _t("base.ui.season.label.heating", "Heating demand")
		ROW_WIND:
			return _t("base.ui.season.label.wind", "Wind")
	var index := FORECAST_KEYS.find(key)
	return _t(
		"base.ui.season.label.forecast",
		"Forecast +{offset}",
		{"offset": _fmt_int(index + 1)}
	)


func _season_label(code: String) -> String:
	return _t(
		"base.ui.weather." + code,
		str(SEASON_FALLBACK.get(code, "Spring"))
	)


func _condition_label(code: String) -> String:
	return _t(
		"base.ui.weather." + code,
		str(CONDITION_FALLBACK.get(code, "Clear"))
	)


func _wind_direction_label(code: String) -> String:
	return _t(
		"base.ui.weather.compass." + code,
		str(WIND_FALLBACK.get(code, "Calm"))
	)


func _percent_value(value: float) -> int:
	if not is_finite(value):
		return 0
	return roundi(clampf(value, 0.0, 1.0) * 100.0)


func _snapshot() -> Dictionary:
	return _state.duplicate(true)


func _number(value):
	if value is int:
		return float(value)
	if value is float and is_finite(value):
		return value
	return null


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _fmt_float(value: float, decimals: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return String.num(value, decimals)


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


func _clip(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped
