extends RefCounted

## Bounded in-memory notification history (docs/100, docs/101, docs/102).
##
## Every toast the world shows is recorded here, newest first, so the pause
## overlay's **Notifications** panel can replay what the player just missed.
## The history is presentation-only: it is never written to the save file, it
## survives opening and closing the panel, and the world clears it when a city
## is loaded or a new one starts. Each entry carries an additive bounded `seq`
## and a deterministic stable `ack_key` (sequence + category/severity + day +
## simulated tick + anchor/content signature, never wall clock or localized
## text alone); the acknowledged key set persists per profile through the
## injected `notification_ack_store.gd`, so unread state can outlive the
## session without touching saves or checksums.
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

const AckStore = preload("res://notification_ack_store.gd")

const MAX_ENTRIES := 50
## Bounded additive row sequence and simulated tick domain for stable ack keys.
const MAX_SEQ := 999999999
const MAX_TICK := 9999999999
const MAX_DAY := 9999999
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
var _next_seq := 1
var _ack_store = null
## In-memory fallback used only by standalone model instances without a
## configured profile store (the world always injects a persisted store).
var _local_acks := {}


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
	var seq := _next_seq
	_next_seq = 1 if seq >= MAX_SEQ else seq + 1
	var day := int(clock.get("day", 1))
	var entry := {
		"text": message,
		"severity": safe_severity,
		"category": safe_category,
		"at_seconds": at,
		"day": day,
		"time": str(clock.get("time", "00:00")),
		"count": 1,
		"seq": seq,
		"ack_key": build_ack_key(
			seq, safe_category, safe_severity, day, tick_at(at), safe_focus, message
		),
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
	var max_seq := 0
	var restored_index := 0
	for row in rows:
		if _entries.size() >= MAX_ENTRIES:
			break
		if row is Dictionary:
			var entry := _sanitize_entry(row, restored_index + 1)
			if not entry.is_empty():
				_entries.append(entry)
				restored_index += 1
				max_seq = maxi(max_seq, int(entry.get("seq", 1)))
	_next_seq = 1 if max_seq <= 0 or max_seq >= MAX_SEQ else max_seq + 1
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
	_next_seq = 1


## Inject the persisted per-profile acknowledgement store. `null` falls back to
## an in-memory set for standalone model tests.
func configure_ack_store(store) -> void:
	_ack_store = store


## Create and load a fresh acknowledgement store at `path`.
func configure_ack_path(path: String) -> void:
	var store = AckStore.new()
	store.configure(path)
	_ack_store = store


func ack_store():
	return _ack_store


## Stable key for one entry. Stored rows already carry `ack_key`; a manually
## crafted row derives the same deterministic bounded token from its additive
## sequence and structural fields instead of guessing from a clock.
func entry_ack_key(entry: Dictionary) -> String:
	var stored := AckStore.sanitize_key(entry.get("ack_key", ""))
	if not stored.is_empty():
		return stored
	var raw_seq = entry.get("seq", 1)
	var seq := 1
	if (typeof(raw_seq) == TYPE_INT or typeof(raw_seq) == TYPE_FLOAT):
		seq = clampi(int(raw_seq), 1, MAX_SEQ)
	var at := float(entry.get("at_seconds", 0.0))
	if not is_finite(at) or at < 0.0:
		at = 0.0
	var day := clampi(int(entry.get("day", clock_at(at).get("day", 1))), 0, MAX_DAY)
	return build_ack_key(
		seq,
		str(entry.get("category", DEFAULT_CATEGORY)),
		str(entry.get("severity", "info")),
		day,
		tick_at(at),
		entry.get("focus", {}),
		str(entry.get("text", ""))
	)


## Whether the profile has acknowledged this entry.
func is_acknowledged(entry: Dictionary) -> bool:
	var key := entry_ack_key(entry)
	if key.is_empty():
		return false
	if _ack_store != null:
		return _ack_store.has_key(key)
	return _local_acks.has(key)


## Count current history entries whose stable key is not acknowledged. The
## badge stays 0 after Clear all/New City and rises again for re-armed keys.
func unread_count() -> int:
	var unread := 0
	for entry in _entries:
		if not is_acknowledged(entry):
			unread += 1
	return unread


## Mark every current entry acknowledged and persist the bounded key set.
## Returns how many newly acknowledged keys were added (0 leaves the file
## untouched).
func mark_all_read() -> int:
	var new_keys: Array = []
	for entry in _entries:
		var key := entry_ack_key(entry)
		if key.is_empty():
			continue
		if _ack_store != null:
			if not _ack_store.has_key(key):
				new_keys.append(key)
		elif not _local_acks.has(key):
			new_keys.append(key)
	if new_keys.is_empty():
		return 0
	if _ack_store != null:
		if _ack_store.add_keys(new_keys):
			_ack_store.save()
	else:
		for key in new_keys:
			_local_acks[key] = true
	return new_keys.size()


## Forget every acknowledged key (in memory and the profile file), re-arming
## unread state for fresh campaigns / Clear all.
func clear_acknowledgements(remove_file := true) -> void:
	_local_acks.clear()
	if _ack_store != null:
		_ack_store.clear(remove_file)


## Deterministic stable acknowledgement key: readable bounded sequence/category/
## severity/day/tick plus a SHA-256 prefix of the structural signature
## (category, severity, day, tick, normalized anchor, bounded message).
static func build_ack_key(
	seq: int,
	category: String,
	severity: String,
	day: int,
	tick: int,
	focus,
	text: String
) -> String:
	var safe_seq := clampi(seq, 1, MAX_SEQ)
	var safe_category := sanitize_category(category)
	var safe_severity := severity if SEVERITIES.has(severity) else "info"
	var safe_day := clampi(day, 0, MAX_DAY)
	var safe_tick := clampi(tick, 0, MAX_TICK)
	var safe_focus := sanitize_focus(focus)
	var focus_text := "none"
	if not safe_focus.is_empty():
		focus_text = "%.3f,%.3f,%.3f,%.3f" % [
			float(safe_focus["x"]),
			float(safe_focus["y"]),
			float(safe_focus["z"]),
			float(safe_focus["radius"]),
		]
	var signature := "%s|%s|%d|%d|%s|%s" % [
		safe_category, safe_severity, safe_day, safe_tick, focus_text, text
	]
	var digest := signature.sha256_text().substr(0, 12)
	return "s%d:%s:%s:d%d:t%d:%s" % [
		safe_seq, safe_category, safe_severity, safe_day, safe_tick, digest
	]


## Simulated tenth-second tick used by the stable ack key.
static func tick_at(seconds: float) -> int:
	var safe := maxf(0.0, seconds) if is_finite(seconds) else 0.0
	return clampi(int(floor(safe * 10.0)), 0, MAX_TICK)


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


## One restored row: only known fields survive and the stamp and stable ack
## identity are re-derived from the stored fields so a hand-edited row stays
## bounded. `fallback_seq` keeps legacy payload rows deterministic.
static func _sanitize_entry(row: Dictionary, fallback_seq: int = 1) -> Dictionary:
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
	var day := int(clock.get("day", 1))
	var raw_seq = row.get("seq", 0)
	var seq := clampi(fallback_seq, 1, MAX_SEQ)
	if (typeof(raw_seq) == TYPE_INT or typeof(raw_seq) == TYPE_FLOAT) \
			and is_finite(float(raw_seq)):
		var stored_seq := int(raw_seq)
		if stored_seq >= 1 and stored_seq <= MAX_SEQ:
			seq = stored_seq
	var tick := tick_at(at)
	var focus := sanitize_focus(row.get("focus", {}))
	var count := int(row.get("count", 1))
	var entry := {
		"text": message,
		"severity": severity,
		"category": category,
		"at_seconds": at,
		"day": day,
		"time": str(clock.get("time", "00:00")),
		"count": maxi(1, count),
		"seq": seq,
		"ack_key": build_ack_key(seq, category, severity, day, tick, focus, message),
	}
	if not focus.is_empty():
		entry["focus"] = focus
	return entry


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	return str(_i18n.t(key, values))
