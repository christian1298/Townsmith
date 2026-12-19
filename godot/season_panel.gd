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

const Weather = preload("res://weather.gd")
const UiMotion = preload("res://ui_motion.gd")

const REVEAL_SECONDS := 0.10
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const NOT_AVAILABLE := "—"

const SEASON_CODES := ["spring", "summer", "autumn", "winter"]
const CONDITION_CODES := ["clear", "rain", "snow"]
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

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const REASON_COLOR := Color(0.94, 0.78, 0.58)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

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
var _live: Label
var _state: Dictionary = {"available": false, "reason": "unknown"}
var _available := false
var _visuals_enabled := true
var _forecast: Array = []
var _last_reveal_instant := true
var _reveal_tween = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "SeasonTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_reason = Label.new()
	_reason.name = "SeasonReason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reason.add_theme_font_size_override("font_size", 12)
	_reason.add_theme_color_override("font_color", REASON_COLOR)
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
		button.add_theme_font_size_override("font_size", 13)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("focus", _make_focus_ring())
		button.set_meta("season_key", key)
		button.pressed.connect(_on_row_pressed.bind(key))
		block.add_child(button)

		var detail := Label.new()
		detail.name = "%sDetail" % key.capitalize()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", 12)
		detail.add_theme_color_override("font_color", DETAIL_COLOR)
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

	_live = Label.new()
	_live.name = "SeasonPanelLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	_refresh_titles()
	_render_unavailable()


func _ready() -> void:
	_wire_focus_ring()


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
	var parsed := _parse_payload(data)
	if parsed.is_empty():
		_available = false
		_forecast = []
		_state = {"available": false, "reason": _reason_code(data)}
		_reset_expanded()
		_render_unavailable()
		return _snapshot()
	_available = true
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
			var key := str(FOCUS_ROW_KEYS[index])
			if FORECAST_KEYS.has(key):
				toggle(key)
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
		"rows": rows,
		"live": {
			"name": _live.accessibility_name,
			"description": _live.accessibility_description,
			"text": _live.text,
			"level": int(_live.accessibility_live),
		},
	}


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

	for index in FORECAST_KEYS.size():
		var key := str(FORECAST_KEYS[index])
		var offset_day := index + 1
		var raw_entry = _forecast[index] if index < _forecast.size() else null
		var entry: Dictionary = raw_entry if raw_entry is Dictionary else {}
		var expanded := bool(_expanded.get(key, false))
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
		var marker := "▾" if expanded else "▸"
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


func _announce(message: String) -> void:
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


func _make_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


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
