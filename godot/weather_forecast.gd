extends Label

## Compact read-only weather forecast line for the HUD (docs/100 B-36, docs/101).
##
## Shows the next `DAYS` simulated days straight from `weather.gd`'s
## deterministic schedule: the same `forecast_for(day, seed)` the rain/snow layer
## uses. It adds no randomness, reads no wall clock, and writes no save, profile
## value, or checksum. It is presentation only: a passive `Label` fed a day, a
## seed, and the player's `[gameplay] weather_visuals` flag.
##
## The bundled Open Sans theme font has no weather pictographs (`U+2600` and
## `U+2744` are missing), so each type carries a covered ASCII-safe mark beside
## its localized name: `°` clear, `~` rain, `*` snow. The marks are decoration;
## `accessibility_name` carries the full spoken sentence instead, so a screen
## reader never reads a glyph.
##
## The line is not focusable, never animates, and holds no timer, so Reduced
## motion needs no branch. `[gameplay] weather_visuals = false` hides it and
## clears its text and screen-reader name.

const Weather = preload("res://weather.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const WorldI18n = preload("res://world_i18n.gd")

const DAYS := 3
## Hard cap on a caller-supplied count; the HUD only ever asks for `DAYS`.
const MAX_DAYS := 7
## Covered by the bundled font, unlike the sun/snowflake pictographs.
const MARKS := {"clear": "°", "rain": "~", "snow": "*"}
const FONT_SIZE := 14

var _i18n = null
var _styled := false
## True once `refresh` supplied a day; until then the line stays hidden.
var _cache_valid := false
var _day := 0
var _seed := 0
var _enabled := true
var _effect := ""
var _locale := ""

## Shared English table for the no-translator path (tests and previews).
static var _fallback_table = null


func _ready() -> void:
	_style()


## The world supplies its localization table; a missing one falls back to the
## built-in English table, so the line is never blank. A locale change makes the
## next `refresh` rebuild the line.
func configure(translations) -> void:
	_i18n = translations
	_cache_valid = false
	_render()


## The next `count` days after `day` (today excluded), as copies of the pure
## forecast. The count clamps to 1..`MAX_DAYS`; day and seed are the only
## inputs, so the same pair always yields the same list.
static func entries(day: int, seed: int, count: int = DAYS) -> Array:
	var days := clampi(int(count), 1, MAX_DAYS)
	var result: Array = []
	for offset in range(1, days + 1):
		var forecast := Weather.forecast_for(int(day) + offset, int(seed))
		result.append({
			"day": int(day) + offset,
			"type": Weather.sanitize_type(forecast["type"]),
			"intensity": float(forecast["intensity"]),
			"season": int(forecast["season"]),
		})
	return result


## Compact one-line text, e.g.
## `Next 3 days · ° Clear · ~ Rain · * Snow`. Localized names come from the
## existing `base.ui.weather.*` keys, so there is no second weather table.
static func line_for(
	day: int, seed: int, translator, count: int = DAYS, effect := ""
) -> String:
	var rows := entries(day, seed, count)
	var parts: Array[String] = []
	for row in rows:
		var type := str(row["type"])
		var mark := str(MARKS.get(type, "*"))
		parts.append("%s %s" % [mark, _t(translator, Weather.label_key(type))])
	var label := _t(translator, "base.ui.weather.forecast.label", {
		"days": _count_text(translator, rows.size()),
	})
	var line := "%s · %s" % [label, " · ".join(parts)]
	if str(effect) != "":
		line += " · " + str(effect)
	return line


## Screen-reader sentence naming every state, without the decorative marks.
static func a11y_for(
	day: int, seed: int, translator, count: int = DAYS, effect := ""
) -> String:
	var rows := entries(day, seed, count)
	var names: Array[String] = []
	for row in rows:
		names.append(_t(translator, Weather.label_key(str(row["type"]))))
	var spoken := _t(translator, "base.ui.weather.forecast.a11y", {
		"days": _count_text(translator, rows.size()),
		"states": ", ".join(names),
	})
	if str(effect) != "":
		spoken += " · " + str(effect)
	return spoken


## Per-frame entry point from the world's weather update. Returns true when the
## visible surface changed. The line only rebuilds when the simulated day, the
## seed, the visuals flag, or the locale changes, so a frame that keeps the same
## forecast writes nothing.
func refresh(day: int, seed: int, enabled: bool, effect := "") -> bool:
	_style()
	var locale := _locale_text()
	if _cache_valid and _day == day and _seed == seed and _enabled == enabled \
			and _effect == str(effect) and _locale == locale:
		return false
	_day = day
	_seed = seed
	_enabled = enabled
	_effect = str(effect)
	_locale = locale
	_cache_valid = true
	return _render()


## Copy of the current surface for the headless contract; never a save.
func snapshot() -> Dictionary:
	return {
		"text": text,
		"a11y": accessibility_name,
		"visible": visible,
		"day": _day,
		"seed": _seed,
		"enabled": _enabled,
		"effect": _effect,
		"locale": _locale,
		"rendered": _cache_valid,
	}


func _render() -> bool:
	if not _styled:
		_style()
	if not _cache_valid:
		# Nothing to draw until the caller supplies a day.
		var hidden := visible or not text.is_empty() \
			or not accessibility_name.is_empty()
		visible = false
		text = ""
		accessibility_name = ""
		return hidden
	if not _enabled and _effect == "":
		var changed := visible or not text.is_empty() \
			or not accessibility_name.is_empty()
		visible = false
		text = ""
		accessibility_name = ""
		return changed
	var line := line_for(_day, _seed, _i18n, DAYS, _effect)
	var spoken := a11y_for(_day, _seed, _i18n, DAYS, _effect)
	var changed := not visible or text != line or accessibility_name != spoken
	text = line
	accessibility_name = spoken
	visible = true
	return changed


func _style() -> void:
	if _styled:
		return
	_styled = true
	name = "WeatherForecast"
	autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_theme_font_size_override("font_size", FONT_SIZE)
	add_theme_color_override("font_color", ContrastAudit.HUD_TEXT_COLOR)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE


func _locale_text() -> String:
	if _i18n != null and _i18n.has_method("locale"):
		return str(_i18n.locale())
	return WorldI18n.DEFAULT_LOCALE


static func _t(translator, key: String, params := {}) -> String:
	if translator != null and translator.has_method("t"):
		return str(translator.t(key, params))
	return str(_fallback().t(key, params))


static func _count_text(translator, value: int) -> String:
	if translator != null and translator.has_method("format_int"):
		return str(translator.format_int(value))
	return str(value)


## One shared English table for the no-translator path (tests and previews).
static func _fallback():
	if _fallback_table == null:
		_fallback_table = WorldI18n.new()
	return _fallback_table
