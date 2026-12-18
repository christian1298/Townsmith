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
## Duplicates collapse: when the newest entry has the same text, severity, and
## category and fired in the same simulated second, its `count` increments
## instead of adding a row. Each entry also keeps its source category
## (`construction`, `economy`, `citizens`, `multiplayer`, or `system`) so the
## pause overlay can filter the history without touching the model. The cap is
## `MAX_ENTRIES`; pushing past it drops the oldest.
##
## Age text is mixed: recent entries read `just now` or `2 min ago`, older
## ones fall back to the recorded stamp `day 4 · 09:12`. Severity, message,
## and age are all localized; the screen-reader name uses comma separators
## (`Severity, message, time`) while the visible row uses `·`.
##
## A toast may also carry an optional world anchor: a position (or a cell) and
## an optional radius. That anchor is the only thing that makes a row
## actionable: the panel can close, resume the game, and ease the camera to the
## recorded point. The payload is normalized to six finite numeric fields, so a
## restored history focuses the same cell and its size cannot grow without
## bound. Entries without an anchor stay read-only.

const MAX_ENTRIES := 50
const SIM_SECONDS_PER_DAY := 60.0
const MINUTES_PER_DAY := 1440
const AGE_NOW_SECONDS := 60.0
const AGE_STAMP_SECONDS := 3600.0
const SEVERITIES := ["info", "warning", "error"]
## Source categories mirror `MenuSettings.NOTIFICATION_CATEGORIES`; unknown or
## malformed values fold into `system` instead of creating a sixth bucket.
const CATEGORIES := ["construction", "economy", "citizens", "multiplayer", "system"]
const DEFAULT_CATEGORY := "system"
## A row's message is capped so the bounded history also has a bounded size.
const MAX_TEXT_LENGTH := 240
## Fixed world-anchor schema. Every stored focus has exactly these keys, so a
## JSON round-trip is exact and one entry can never carry an arbitrary payload.
const FOCUS_KEYS := ["x", "y", "z", "radius", "cell_x", "cell_z"]
const MAX_ABS_COORD := 10000000.0
const MAX_RADIUS_M := 5000.0
const FOCUS_SNAP := 0.001

var _entries: Array[Dictionary] = []
var _i18n = null


## The pause overlay and the world share one `WorldI18n`; storing the object
## (not a copy) means a locale change reaches already-recalled entries.
func configure(p_i18n) -> void:
	_i18n = p_i18n


## Record one toast. Returns the stored entry (the existing one when the push
## collapsed into a duplicate; an empty dictionary when the text is blank).
## `focus` is optional: a position dictionary, a cell, or a `Vector3` under
## `position`, plus an optional `radius`. A malformed anchor is dropped instead
## of guessed, and the row stays non-actionable. `category` is additive and
## defaults to `system` for callers that predate history filters.
func record(
	text: String,
	severity: String = "info",
	now_seconds: float = 0.0,
	focus = {},
	category: String = DEFAULT_CATEGORY
) -> Dictionary:
	var message := _bounded_text(text)
	if message.is_empty():
		return {}
	var safe_severity := severity if SEVERITIES.has(severity) else "info"
	var safe_category := sanitize_category(category)
	var at := maxf(0.0, now_seconds) if is_finite(now_seconds) else 0.0
	var safe_focus := sanitize_focus(focus)
	if not _entries.is_empty():
		var newest: Dictionary = _entries[0]
		if str(newest.get("text", "")) == message \
				and str(newest.get("severity", "")) == safe_severity \
				and str(newest.get("category", DEFAULT_CATEGORY)) == safe_category \
				and floori(float(newest.get("at_seconds", 0.0))) == floori(at) \
				and same_focus(newest.get("focus", {}), safe_focus):
			newest["count"] = int(newest.get("count", 1)) + 1
			return newest
	var clock := clock_at(at)
	var entry := {
		"text": message,
		"severity": safe_severity,
		"category": safe_category,
		"at_seconds": at,
		"day": int(clock.get("day", 1)),
		"time": str(clock.get("time", "00:00")),
		"count": 1,
	}
	if not safe_focus.is_empty():
		entry["focus"] = safe_focus
	_entries.push_front(entry)
	if _entries.size() > MAX_ENTRIES:
		_entries.resize(MAX_ENTRIES)
	return entry


## Stable serialized form. The history stays presentation-only in the world
## save, but this payload is the one documented shape a restore or a diagnostic
## capture may round-trip. `restore()` is the matching reader.
func to_payload() -> Dictionary:
	return {
		"version": 1,
		"capacity": MAX_ENTRIES,
		"entries": _entries.duplicate(true),
	}


## Replace the history from `to_payload()` output (or a bare entry array).
## Malformed rows are skipped, the count is capped, and every stamp is derived
## from `at_seconds` so a hand-edited day/time can never disagree. Returns
## false only when the top-level payload has the wrong type.
func restore(payload) -> bool:
	var rows: Array = []
	if payload is Dictionary:
		var value = (payload as Dictionary).get("entries", [])
		if value is Array:
			rows = value
	elif payload is Array:
		rows = payload
	else:
		return false
	_entries.clear()
	for row in rows:
		if _entries.size() >= MAX_ENTRIES:
			break
		if row is Dictionary:
			var entry := _sanitize_entry(row)
			if not entry.is_empty():
				_entries.append(entry)
	return true


## Normalized anchor for one entry, or `{}` when it has none.
func focus_target(entry: Dictionary) -> Dictionary:
	return sanitize_focus(entry.get("focus", {}))


## Whether activating this row can do anything. Only a valid anchor qualifies;
## a row without one is read-only by construction.
func has_focus(entry: Dictionary) -> bool:
	return not sanitize_focus(entry.get("focus", {})).is_empty()


static func focus_position(entry: Dictionary) -> Vector3:
	var focus := sanitize_focus(entry.get("focus", {}))
	if focus.is_empty():
		return Vector3.ZERO
	return Vector3(float(focus["x"]), float(focus["y"]), float(focus["z"]))


## 1 m terrain cell the anchor sits in, or `(-1, -1)` for no anchor.
static func focus_cell(entry: Dictionary) -> Vector2i:
	var focus := sanitize_focus(entry.get("focus", {}))
	if focus.is_empty():
		return Vector2i(-1, -1)
	return Vector2i(int(focus["cell_x"]), int(focus["cell_z"]))


## Accept a position dictionary (`x`/`y`/`z` or `position` as Vector3/array), a
## cell (`cell_x`/`cell_z`), plus an optional `radius`. Returns exactly
## `FOCUS_KEYS`, or `{}` when the input is missing, non-finite, or out of
## bounds. No coordinate is ever invented.
static func sanitize_focus(value) -> Dictionary:
	if not (value is Dictionary):
		return {}
	var source: Dictionary = value
	var x := 0.0
	var y := 0.0
	var z := 0.0
	var has_position := false
	var position = source.get("position")
	if position is Vector3:
		var point := position as Vector3
		x = point.x
		y = point.y
		z = point.z
		has_position = true
	elif position is Array and (position as Array).size() == 3:
		var parts: Array = position
		for part in parts:
			if not (part is int or part is float):
				return {}
		x = float(parts[0])
		y = float(parts[1])
		z = float(parts[2])
		has_position = true
	elif position is PackedFloat32Array and (position as PackedFloat32Array).size() == 3:
		var packed: PackedFloat32Array = position
		x = packed[0]
		y = packed[1]
		z = packed[2]
		has_position = true
	elif source.has("x") and source.has("z"):
		for key in ["x", "y", "z"]:
			if source.has(key) and not (source[key] is int or source[key] is float):
				return {}
		x = float(source.get("x", 0.0))
		y = float(source.get("y", 0.0))
		z = float(source.get("z", 0.0))
		has_position = true
	elif source.has("cell_x") and source.has("cell_z"):
		var cell_x = source.get("cell_x", -1)
		var cell_z = source.get("cell_z", -1)
		if not (cell_x is int or cell_x is float) or not (cell_z is int or cell_z is float):
			return {}
		x = float(int(cell_x)) + 0.5
		z = float(int(cell_z)) + 0.5
		y = float(source.get("y", 0.0))
		has_position = true
	if not has_position:
		return {}
	for number in [x, y, z]:
		if not is_finite(float(number)) or absf(float(number)) > MAX_ABS_COORD:
			return {}
	if not (source.get("radius", 0.0) is int or source.get("radius", 0.0) is float):
		return {}
	var radius := float(source.get("radius", 0.0))
	if not is_finite(radius):
		return {}
	radius = clampf(radius, 0.0, MAX_RADIUS_M)
	# Millimetre snap keeps a JSON round-trip stable without inventing a cell.
	x = snappedf(x, FOCUS_SNAP)
	y = snappedf(y, FOCUS_SNAP)
	z = snappedf(z, FOCUS_SNAP)
	return {
		"x": x,
		"y": y,
		"z": z,
		"radius": radius,
		"cell_x": floori(x),
		"cell_z": floori(z),
	}


## True when two anchors describe the same normalized target, including "both
## empty". Godot's Dictionary `==` is identity, so fields are compared here.
static func same_focus(first, second) -> bool:
	var a := sanitize_focus(first)
	var b := sanitize_focus(second)
	if a.is_empty() or b.is_empty():
		return a.is_empty() and b.is_empty()
	for key in FOCUS_KEYS:
		if key == "cell_x" or key == "cell_z":
			if int(a[key]) != int(b[key]):
				return false
		elif not is_equal_approx(float(a[key]), float(b[key])):
			return false
	return true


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
		"actionable": has_focus(entry),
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


## Known category or `system`. Keeps restored or hand-edited rows inside the
## five authoritative buckets without coupling the model to menu prefs.
static func sanitize_category(raw) -> String:
	var value := str(raw).strip_edges().to_lower() if raw != null else ""
	return value if CATEGORIES.has(value) else DEFAULT_CATEGORY


## Trimmed, length-capped message. A very long line is truncated rather than
## rejected, so a restored history stays bounded.
static func _bounded_text(text: String) -> String:
	var message := text.strip_edges()
	if message.length() > MAX_TEXT_LENGTH:
		message = message.substr(0, MAX_TEXT_LENGTH).strip_edges()
	return message


## One restored row: only known fields survive and the stamp is re-derived.
static func _sanitize_entry(row: Dictionary) -> Dictionary:
	var message := _bounded_text(str(row.get("text", "")))
	if message.is_empty():
		return {}
	var severity := str(row.get("severity", "info"))
	if not SEVERITIES.has(severity):
		severity = "info"
	var category := sanitize_category(row.get("category", DEFAULT_CATEGORY))
	var at := float(row.get("at_seconds", 0.0))
	if not is_finite(at) or at < 0.0:
		at = 0.0
	var clock := clock_at(at)
	var count := int(row.get("count", 1))
	var entry := {
		"text": message,
		"severity": severity,
		"category": category,
		"at_seconds": at,
		"day": int(clock.get("day", 1)),
		"time": str(clock.get("time", "00:00")),
		"count": maxi(1, count),
	}
	var focus := sanitize_focus(row.get("focus", {}))
	if not focus.is_empty():
		entry["focus"] = focus
	return entry


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	return str(_i18n.t(key, values))
