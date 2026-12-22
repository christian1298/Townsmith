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
##
## The centre also owns the full-history Copy / Export TSV contract: every
## modeled entry in a deterministic newest-first order (independent of the
## pause panel's filters, sort, scroll, and selection), localized headers,
## `NOT_AVAILABLE` plus a Missing reason for absent fields, standard TSV
## quoting with backslash escaping, an injectable clipboard seam, and an atomic
## bounded write under an injectable directory. The export is read-only: it
## never mutates the history, the save, or the profile acknowledgement file.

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

## Full-history Copy / Export TSV (docs/102). The export is read-only
## presentation over every modeled entry, independent of the pause panel's
## filters, sort, scroll, and selection. `NOT_AVAILABLE` marks an absent field;
## the matching cell also carries the localized Missing reason.
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "notifications.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1048576
## Bounded a11y names/descriptions, including after pseudo expansion.
const A11Y_MAX := 120

var _entries: Array[Dictionary] = []
var _i18n = null
var _next_seq := 1
var _ack_store = null
## In-memory fallback used only by standalone model instances without a
## configured profile store (the world always injects a persisted store).
var _local_acks := {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}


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


# --- full-history Copy / Export TSV -----------------------------------------

## Deterministic display order for the full-history export: newest simulated
## day first, then the later simulated second, then the higher additive `seq`,
## then original arrival index. `_entries` is already newest-first for live
## toasts, but a restored/captured payload may not be, so the export sorts a
## copy and never mutates the model. Independent of the pause panel's filters,
## sort mode, scroll position, and selection.
func ordered_entries() -> Array:
	var indexed: Array = []
	for index in _entries.size():
		indexed.append({"entry": _entries[index], "index": index})
	indexed.sort_custom(_ordered_before)
	var ordered: Array = []
	for item in indexed:
		var entry: Dictionary = (item as Dictionary).get("entry", {})
		ordered.append(entry.duplicate(true))
	return ordered


func _ordered_before(a: Dictionary, b: Dictionary) -> bool:
	var first: Dictionary = a.get("entry", {})
	var second: Dictionary = b.get("entry", {})
	var first_at := maxf(0.0, float(first.get("at_seconds", 0.0)))
	var second_at := maxf(0.0, float(second.get("at_seconds", 0.0)))
	var first_day := int(first.get("day", clock_at(first_at).get("day", 1)))
	var second_day := int(second.get("day", clock_at(second_at).get("day", 1)))
	if first_day != second_day:
		return first_day > second_day
	if not is_equal_approx(first_at, second_at):
		return first_at > second_at
	var first_seq := int(first.get("seq", 0))
	var second_seq := int(second.get("seq", 0))
	if first_seq != second_seq:
		return first_seq > second_seq
	return int(a.get("index", 0)) < int(b.get("index", 0))


## Localized column headers. The schema mirrors the pause panel's export: one
## row per history entry with its stamp, category, severity, anchor, message,
## duplicate count, additive sequence, and stable acknowledgement key.
func export_columns() -> Array:
	return [
		_t("base.ui.notifications.export.column.day", "Day"),
		_t("base.ui.notifications.export.column.time", "Time"),
		_t("base.ui.notifications.export.column.category", "Category"),
		_t("base.ui.notifications.export.column.severity", "Severity"),
		_t("base.ui.notifications.export.column.anchor", "Anchor"),
		_t("base.ui.notifications.export.column.message", "Message"),
		_t("base.ui.notifications.export.column.count", "Count"),
		_t("base.ui.notifications.export.column.seq", "Seq"),
		_t("base.ui.notifications.export.column.ack", "Ack key"),
	]


## Localized category bucket name (`system` for unknown values).
func category_text(category: String) -> String:
	var safe := sanitize_category(category)
	return _t(
		"base.ui.notifications.filter.category.value." + safe,
		safe.capitalize()
	)


## One exported row for a stored entry. Absent or malformed fields render
## `NOT_AVAILABLE` plus the localized Missing reason in the same cell; nothing
## is invented. Day/time derive from the simulated `at_seconds` stamp, so a
## hand-edited day/time can never disagree with the row.
func export_row(entry: Dictionary) -> Array:
	var at_raw = entry.get("at_seconds", null)
	var at := 0.0
	var has_at := (at_raw is int or at_raw is float) and is_finite(float(at_raw)) \
		and float(at_raw) >= 0.0
	if has_at:
		at = float(at_raw)
	var clock := clock_at(at)
	var day_text := str(clock.get("day", 1)) if has_at else _missing_cell(
		_t("base.ui.notifications.export.missing.time", "No simulated time")
	)
	var time_text := str(clock.get("time", "00:00")) if has_at else _missing_cell(
		_t("base.ui.notifications.export.missing.time", "No simulated time")
	)
	var raw_category = entry.get("category", null)
	var category_ok := raw_category is String \
		and CATEGORIES.has(str(raw_category).strip_edges().to_lower())
	var category_text_value := _missing_cell(_t(
		"base.ui.notifications.export.missing.category", "Unknown category"
	))
	if category_ok:
		category_text_value = category_text(str(raw_category))
	var raw_severity = entry.get("severity", null)
	var severity_ok := raw_severity is String and SEVERITIES.has(str(raw_severity))
	var severity_value := _missing_cell(_t(
		"base.ui.notifications.export.missing.severity", "Unknown severity"
	))
	if severity_ok:
		severity_value = severity_text(str(raw_severity))
	var focus := sanitize_focus(entry.get("focus", {}))
	var anchor_text := _missing_cell(_t(
		"base.ui.notifications.export.missing.anchor", "No camera location"
	))
	if not focus.is_empty():
		anchor_text = "%.3f,%.3f,%.3f,%.3f" % [
			float(focus["x"]),
			float(focus["y"]),
			float(focus["z"]),
			float(focus["radius"]),
		]
	var message := _bounded_text(str(entry.get("text", "")))
	var message_text := message
	if message.is_empty():
		message_text = _missing_cell(_t(
			"base.ui.notifications.export.missing.message", "No message"
		))
	var raw_count = entry.get("count", null)
	var count := 0
	if (raw_count is int or raw_count is float) and is_finite(float(raw_count)):
		count = int(raw_count)
	var count_text := str(count) if count >= 1 else _missing_cell(_t(
		"base.ui.notifications.export.missing.count", "No duplicate count"
	))
	var raw_seq = entry.get("seq", null)
	var seq := 0
	if (raw_seq is int or raw_seq is float) and is_finite(float(raw_seq)):
		seq = int(raw_seq)
	var seq_text := str(seq) if seq >= 1 else _missing_cell(_t(
		"base.ui.notifications.export.missing.seq", "No sequence"
	))
	var ack := entry_ack_key(entry)
	var ack_text := ack if not ack.is_empty() else _missing_cell(_t(
		"base.ui.notifications.export.missing.ack", "No acknowledgement key"
	))
	return [
		day_text,
		time_text,
		category_text_value,
		severity_value,
		anchor_text,
		message_text,
		count_text,
		seq_text,
		ack_text,
	]


## Every modeled history row in `ordered_entries()` order. This is the FULL
## set: filters, search, sort mode, the visible scroll window, and the selected
## row have no effect on it.
func export_rows() -> Array:
	var rows: Array = []
	for entry in ordered_entries():
		rows.append(export_row(entry))
	return rows


func _missing_cell(reason: String) -> String:
	return _t(
		"base.ui.notifications.export.missing_cell",
		"{mark} [Missing: {reason}]",
		{"mark": NOT_AVAILABLE, "reason": reason}
	)


## Localized summary comment line above the column header.
func export_summary() -> String:
	return _t(
		"base.ui.notifications.export.full_summary",
		"{title} — {rows} rows",
		{
			"title": _t("base.ui.notifications.title", "Notifications"),
			"rows": str(_entries.size()),
		}
	)


## Quote a TSV cell when it contains a tab, LF, CR, quote, or backslash:
## quotes double and backslashes become `\\`, so a literal `\t` can never be
## mistaken for a column break. Plain cells stay byte-identical.
static func escape_tsv(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n") or value.contains("\r")
		or value.contains("\"") or value.contains("\\")
	):
		return value
	return "\"" + value.replace("\\", "\\\\").replace("\"", "\"\"") + "\""


static func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(escape_tsv(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(escape_tsv(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


## Summary comment plus header and rows, LF endings, trailing newline. Empty
## columns or rows produce an empty string so callers refuse instead of
## writing a header-only file.
func build_export_text(columns: Array, rows: Array, summary: String = "") -> String:
	if columns.is_empty() or rows.is_empty():
		return ""
	var summary_line := export_header_safe(summary)
	if summary_line.is_empty():
		summary_line = export_header_safe(export_summary())
	return "# " + summary_line + "\n" + format_tsv(columns, rows) + "\n"


func export_text() -> String:
	return build_export_text(export_columns(), export_rows())


## Fold control characters so a summary stays one comment line.
func export_header_safe(value: String) -> String:
	return value.replace("\t", " ").replace("\r", " ").replace("\n", " ").strip_edges()


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore the shipped
## constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(EXPORT_FILENAME)


## Copy the full history as TSV. The exact text is always recorded locally; the
## injectable `clipboard_seam(text) -> bool` is the headless test hook, and the
## real DisplayServer clipboard is used only when available. A headless or
## refused clipboard reports an honest unavailable status instead of pretending
## the write happened.
func copy_export(clipboard_seam := Callable()) -> Dictionary:
	var columns := export_columns()
	var rows := export_rows()
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"text": "",
		"rows": rows.size(),
		"clipboard": false,
		"written": false,
	}
	if rows.is_empty():
		_last_copy_result = result.duplicate(true)
		return result
	var text := build_export_text(columns, rows)
	result["ok"] = true
	result["text"] = text
	_last_copied_text = text
	var headless := DisplayServer.get_name() == "headless"
	if clipboard_seam.is_valid():
		var accepted = clipboard_seam.call(text)
		if accepted == null or bool(accepted):
			result["clipboard"] = true
			result["written"] = true
			result["status"] = "copied"
		else:
			result["status"] = "unavailable"
			result["reason"] = "seam_refused"
	elif not headless and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(text)
		result["clipboard"] = true
		result["written"] = true
		result["status"] = "copied"
	else:
		result["status"] = "unavailable"
		result["reason"] = "headless" if headless else "no_clipboard"
	_last_copy_result = result.duplicate(true)
	return result


## Export the full history through a sibling `.tmp` plus rename so a partial
## file never appears under the final name. `path` overrides the configured
## target (a directory or trailing slash joins the filename). Refusal statuses
## are `empty` (no modeled rows), `too_large` (`rows_cap` / `bytes_cap`), and
## `failed` (`mkdir_failed` / `open_failed` / `write_failed` / `rename_failed`).
func export_tsv(path: String = "") -> Dictionary:
	var columns := export_columns()
	var rows := export_rows()
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"path": "",
		"file": "",
		"rows": rows.size(),
		"bytes": 0,
		"written": false,
		"text": "",
	}
	if rows.is_empty():
		_last_export_result = result.duplicate(true)
		return result
	var content := build_export_text(columns, rows)
	if rows.size() > _export_max_rows:
		result["status"] = "too_large"
		result["reason"] = "rows_cap"
		_last_export_result = result.duplicate(true)
		return result
	if content.to_utf8_buffer().size() > _export_max_bytes:
		result["status"] = "too_large"
		result["reason"] = "bytes_cap"
		_last_export_result = result.duplicate(true)
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(EXPORT_FILENAME)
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
		result["reason"] = fail_reason
		_last_export_result = result.duplicate(true)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["written"] = true
	result["text"] = content
	_last_exported_text = content
	_last_export_path = abs_path
	_last_export_result = result.duplicate(true)
	return result


## Localized, bounded status copy for a Copy result.
func copy_status_text(result: Dictionary) -> String:
	match str(result.get("status", "")):
		"copied":
			return _t(
				"base.ui.notifications.copied",
				"Copied {rows} notifications.",
				{"rows": str(int(result.get("rows", 0)))}
			)
		"unavailable":
			return _t(
				"base.ui.notifications.copy_unavailable",
				"Clipboard unavailable; {rows} notifications recorded.",
				{"rows": str(int(result.get("rows", 0)))}
			)
	return _t("base.ui.notifications.copy_empty", "No notifications to copy.")


## Localized, bounded status copy for an Export result.
func export_status_text(result: Dictionary) -> String:
	match str(result.get("status", "")):
		"exported":
			return _t(
				"base.ui.notifications.exported",
				"Exported {rows} notifications to {file}.",
				{
					"rows": str(int(result.get("rows", 0))),
					"file": str(result.get("path", "")).get_file(),
				}
			)
		"too_large":
			return _t(
				"base.ui.notifications.export_too_large",
				"Notifications list too large to export."
			)
		"failed":
			return _t(
				"base.ui.notifications.export_failed",
				"Export failed: {reason}.",
				{"reason": str(result.get("reason", ""))}
			)
	return _t("base.ui.notifications.export_empty", "No notifications to export.")


## Bounded a11y name/description for the Copy and Export actions.
func action_a11y() -> Dictionary:
	return {
		"copy": {
			"name": _bounded_a11y(_t(
				"base.ui.notifications.export.a11y.copy", "Copy notification history"
			)),
			"description": _bounded_a11y(_t(
				"base.ui.notifications.export.a11y.copy_desc",
				"Copies every notification as TSV text."
			)),
		},
		"export": {
			"name": _bounded_a11y(_t(
				"base.ui.notifications.export.a11y.export", "Export notification history"
			)),
			"description": _bounded_a11y(_t(
				"base.ui.notifications.export.a11y.export_desc",
				"Writes every notification to a TSV file."
			)),
		},
	}


func _bounded_a11y(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_MAX:
		return trimmed.substr(0, A11Y_MAX).strip_edges()
	return trimmed


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path
