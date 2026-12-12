extends RefCounted

## Bounded in-memory notification history (docs/100, docs/101, docs/102).
##
## Every toast the world shows is recorded here, newest first, so the pause
## overlay's **Notifications** panel can replay what the player just missed.
## The history is presentation-only: it is never written to the save file, it
## survives opening and closing the panel, and the world clears it when a city
## is loaded or a new one starts.
##
## Time is simulated time, passed in by the caller (`world._game_seconds`), so
## a headless contract never depends on the wall clock. The world runs one
## 24-hour day per `SIM_SECONDS_PER_DAY`; the clock text is derived from the
## fraction of that day. Entries keep the day and `HH:MM` they fired at.
##
## Duplicates collapse: when the newest entry has the same text and severity
## and fired in the same simulated second, its `count` increments instead of
## adding a row. The cap is `MAX_ENTRIES`; pushing past it drops the oldest.
##
## Age text is mixed: recent entries read `just now` or `2 min ago`, older
## ones fall back to the recorded stamp `day 4 · 09:12`. Severity, message,
## and age are all localized; the screen-reader name uses comma separators
## (`Severity, message, time`) while the visible row uses `·`.

const MAX_ENTRIES := 50
const SIM_SECONDS_PER_DAY := 60.0
const MINUTES_PER_DAY := 1440
const AGE_NOW_SECONDS := 60.0
const AGE_STAMP_SECONDS := 3600.0
const SEVERITIES := ["info", "warning", "error"]

var _entries: Array[Dictionary] = []
var _i18n = null


## The pause overlay and the world share one `WorldI18n`; storing the object
## (not a copy) means a locale change reaches already-recalled entries.
func configure(p_i18n) -> void:
	_i18n = p_i18n


## Record one toast. Returns the stored entry (the existing one when the push
## collapsed into a duplicate; an empty dictionary when the text is blank).
func record(text: String, severity: String = "info", now_seconds: float = 0.0) -> Dictionary:
	var message := text.strip_edges()
	if message.is_empty():
		return {}
	var safe_severity := severity if SEVERITIES.has(severity) else "info"
	var at := maxf(0.0, now_seconds) if is_finite(now_seconds) else 0.0
	if not _entries.is_empty():
		var newest: Dictionary = _entries[0]
		if str(newest.get("text", "")) == message \
				and str(newest.get("severity", "")) == safe_severity \
				and floori(float(newest.get("at_seconds", 0.0))) == floori(at):
			newest["count"] = int(newest.get("count", 1)) + 1
			return newest
	var clock := clock_at(at)
	var entry := {
		"text": message,
		"severity": safe_severity,
		"at_seconds": at,
		"day": int(clock.get("day", 1)),
		"time": str(clock.get("time", "00:00")),
		"count": 1,
	}
	_entries.push_front(entry)
	if _entries.size() > MAX_ENTRIES:
		_entries.resize(MAX_ENTRIES)
	return entry


## Newest first. A deep copy keeps the panel from mutating the model (the
## duplicate count is the one field `record()` edits in place).
func entries() -> Array:
	return _entries.duplicate(true)


func size() -> int:
	return _entries.size()


func is_empty() -> bool:
	return _entries.is_empty()


func clear() -> void:
	_entries.clear()


## Simulated clock for a toast that fired at `seconds`: day 1 starts at 0.
static func clock_at(seconds: float) -> Dictionary:
	var safe := maxf(0.0, seconds) if is_finite(seconds) else 0.0
	var total_minutes := int(floor(safe * float(MINUTES_PER_DAY) / SIM_SECONDS_PER_DAY))
	var day := total_minutes / MINUTES_PER_DAY + 1
	var minute_of_day := total_minutes % MINUTES_PER_DAY
	return {
		"day": day,
		"hour": minute_of_day / 60,
		"minute": minute_of_day % 60,
		"time": "%02d:%02d" % [minute_of_day / 60, minute_of_day % 60],
	}


## Display fields for one row: visible text, screen-reader name, and the
## localized severity/age used to build both.
func format_entry(entry: Dictionary, now_seconds: float) -> Dictionary:
	var severity := severity_text(str(entry.get("severity", "info")))
	var age := age_text(entry, now_seconds)
	var count := maxi(1, int(entry.get("count", 1)))
	var values := {
		"severity": severity,
		"message": str(entry.get("text", "")),
		"age": age,
		"count": str(count),
	}
	var text := _t(
		"base.ui.notifications.row_count" if count > 1 else "base.ui.notifications.row",
		"{severity} · {message} · {age} ×{count}" if count > 1 else "{severity} · {message} · {age}",
		values
	)
	var a11y := _t(
		"base.ui.notifications.a11y.row_count" if count > 1 else "base.ui.notifications.a11y.row",
		"{severity}, {message}, {time}, repeated {count} times" if count > 1 else "{severity}, {message}, {time}",
		{"severity": severity, "message": str(entry.get("text", "")), "time": age, "count": str(count)}
	)
	return {
		"text": text,
		"a11y": a11y,
		"severity": severity,
		"age": age,
		"count": count,
	}


func age_text(entry: Dictionary, now_seconds: float) -> String:
	var fired := float(entry.get("at_seconds", 0.0))
	var now := maxf(fired, now_seconds) if is_finite(now_seconds) else fired
	var age := maxf(0.0, now - fired)
	if age < AGE_NOW_SECONDS:
		return _t("base.ui.notifications.age.now", "just now")
	if age < AGE_STAMP_SECONDS:
		return _t("base.ui.notifications.age.minutes", "{minutes} min ago", {
			"minutes": str(floori(age / 60.0)),
		})
	return stamp_text(entry)


## The recorded simulated day and clock, e.g. `day 4 · 09:12`.
func stamp_text(entry: Dictionary) -> String:
	return _t("base.ui.notifications.age.stamp", "day {day} · {time}", {
		"day": str(int(entry.get("day", 1))),
		"time": str(entry.get("time", "00:00")),
	})


func severity_text(severity: String) -> String:
	var key := "base.ui.notifications.severity." + severity
	var fallback := severity.capitalize() if SEVERITIES.has(severity) else "Info"
	return _t(key, fallback)


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	return str(_i18n.t(key, values))
