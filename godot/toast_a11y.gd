extends RefCounted

## Screen-reader announcements for transient toasts (docs/100, docs/101,
## docs/102).
##
## The visible toast line is one-at-a-time and gets replaced by the next event.
## A screen reader cannot follow that: changing a live region twice in one frame
## either interrupts the first message or drops it. This model queues every
## accepted toast and emits one at a time, holding each for `HOLD_SECONDS` so
## assistive technology has time to read it. An item is never dropped because a
## newer toast arrived.
##
## Levels follow severity. Under the default `polite` mode informational and
## completion toasts are polite and errors (blockers) are assertive. Under
## `assertive` every announcement is assertive. Under `off` nothing is queued
## and any current text is cleared.
##
## Verbosity (`minimal` / `normal` / `verbose`, default `normal`) is the
## second, orthogonal filter and lives here so every caller obeys it without
## touching its own call site:
##
##   minimal  - errors and `critical` (focus-critical) announcements only
##   normal   - everything that shipped before the setting; `routine` lines
##              are dropped
##   verbose  - also `routine` confirmations (camera presets, filter changes)
##
## `off` always wins: `announce` returns before the verbosity rule runs, so a
## silenced install never queues anything. An error is never filtered at any
## level, and a `critical` line survives `minimal` because losing it would
## strand a keyboard or screen-reader user mid-task. Filtered items are counted
## (`filtered_count`) but never queued or emitted.
##
## Dedupe matches the history's newest-entry rule, widened to time: an identical
## text accepted less than `DEDUPE_SECONDS` after the previous accepted text is
## ignored instead of queued, so a burst of the same event announces once. The
## history keeps its own same-simulated-second count; this model merely counts
## the suppressed announcements.
##
## Time is caller-supplied simulated seconds (`world._game_seconds`), so the
## headless contract never depends on the wall clock.

const MODES := ["off", "polite", "assertive"]
const DEFAULT_MODE := "polite"
## Announcement classes. `routine` is the chatty confirmation class only
## `verbose` surfaces; `critical` is a focus-critical line `minimal` keeps
## beside errors. Anything unknown is `standard`.
const VERBOSITIES := ["minimal", "normal", "verbose"]
const DEFAULT_VERBOSITY := "normal"
const KINDS := ["standard", "routine", "critical"]
const DEFAULT_KIND := "standard"
## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants).
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2
const DEDUPE_SECONDS := 2.0
## How long one announcement owns the live region before the next queued item
## is written. Long enough for a short sentence at a normal screen-reader rate.
const HOLD_SECONDS := 2.0
const SEVERITIES := ["info", "warning", "error"]

var _mode := DEFAULT_MODE
var _verbosity := DEFAULT_VERBOSITY
var _pending: Array[Dictionary] = []
var _current: Dictionary = {}
var _remaining := 0.0
var _last_text := ""
var _last_at := -INF
var _accepted_count := 0
var _deduped_count := 0
var _filtered_count := 0
var _queue_peak := 0
var _emitted_count := 0


func configure(mode = DEFAULT_MODE, verbosity = DEFAULT_VERBOSITY) -> void:
	set_mode(mode)
	set_verbosity(verbosity)


## `off`, `polite`, or `assertive`; unknown values fall back to `polite`.
func set_mode(mode) -> String:
	_mode = sanitize_mode(mode)
	if _mode == "off":
		_pending.clear()
		_current = {}
		_remaining = 0.0
	return _mode


func mode() -> String:
	return _mode


## `minimal`, `normal`, or `verbose`; unknown values fall back to `normal`.
## Changing the level keeps an already-queued line: an error must never be
## swallowed by a settings preview.
func set_verbosity(verbosity) -> String:
	_verbosity = sanitize_verbosity(verbosity)
	return _verbosity


func verbosity() -> String:
	return _verbosity


static func sanitize_verbosity(raw) -> String:
	var value := str(raw).strip_edges().to_lower() if raw != null else ""
	return value if VERBOSITIES.has(value) else DEFAULT_VERBOSITY


static func sanitize_kind(raw) -> String:
	var value := str(raw).strip_edges().to_lower() if raw != null else ""
	return value if KINDS.has(value) else DEFAULT_KIND


## The verbosity rule on its own, so a caller or a smoke can ask without
## queueing. `off` is handled by `announce`/`tick` before this runs.
func allows(severity: String, kind: String = DEFAULT_KIND) -> bool:
	var safe_kind := sanitize_kind(kind)
	if _verbosity == "verbose":
		return true
	if severity == "error" or safe_kind == "critical":
		return true
	if _verbosity == "minimal":
		return false
	return safe_kind != "routine"


static func sanitize_mode(raw) -> String:
	var value := str(raw).strip_edges().to_lower() if raw != null else ""
	return value if MODES.has(value) else DEFAULT_MODE


## Queue one announcement. Returns true only when it was accepted. A repeated
## identical text inside `DEDUPE_SECONDS` is counted but not queued, and a line
## the current verbosity filters is counted but never queued.
func announce(
	text: String,
	severity: String = "info",
	now_seconds: float = 0.0,
	kind: String = DEFAULT_KIND
) -> bool:
	if _mode == "off":
		return false
	var message := text.strip_edges()
	if message.is_empty():
		return false
	var safe_severity := severity if SEVERITIES.has(severity) else "info"
	var safe_kind := sanitize_kind(kind)
	if not allows(safe_severity, safe_kind):
		_filtered_count += 1
		return false
	var at := maxf(0.0, now_seconds) if is_finite(now_seconds) else 0.0
	if message == _last_text and at >= _last_at and at - _last_at < DEDUPE_SECONDS:
		_deduped_count += 1
		return false
	_pending.append({
		"text": message,
		"severity": safe_severity,
		"kind": safe_kind,
		"at_seconds": at,
	})
	_last_text = message
	_last_at = at
	_accepted_count += 1
	_queue_peak = maxi(_queue_peak, _pending.size())
	return true


## Advance the queue by `delta` seconds and return the item that currently owns
## the live region, or `{}` when it should be empty. When one item's hold ends
## the next queued item takes over in the same call, so a queue drains in order
## with no idle frame between messages.
func tick(delta: float) -> Dictionary:
	if _mode == "off":
		_pending.clear()
		_current = {}
		_remaining = 0.0
		return {}
	if _current.is_empty():
		if _pending.is_empty():
			return {}
		_current = _pending.pop_front()
		_remaining = HOLD_SECONDS
		_emitted_count += 1
		return _current.duplicate(true)
	_remaining -= maxf(0.0, delta) if is_finite(delta) else 0.0
	if _remaining > 0.0:
		return _current.duplicate(true)
	_current = {}
	_remaining = 0.0
	if _pending.is_empty():
		return {}
	_current = _pending.pop_front()
	_remaining = HOLD_SECONDS
	_emitted_count += 1
	return _current.duplicate(true)


## The severity-to-live-level rule, independent of queue state.
func level_for(severity: String) -> int:
	if _mode == "off":
		return A11Y_LIVE_OFF
	if _mode == "assertive" or severity == "error":
		return A11Y_LIVE_ASSERTIVE
	return A11Y_LIVE_POLITE


func current_text() -> String:
	return str(_current.get("text", ""))


func current_level() -> int:
	if _current.is_empty():
		return A11Y_LIVE_OFF
	return level_for(str(_current.get("severity", "info")))


func pending_size() -> int:
	return _pending.size()


func queue_peak() -> int:
	return _queue_peak


func accepted_count() -> int:
	return _accepted_count


func emitted_count() -> int:
	return _emitted_count


func deduped_count() -> int:
	return _deduped_count


## Lines the current verbosity dropped (never queued, never emitted).
func filtered_count() -> int:
	return _filtered_count


## Drop queued and current text and reset the counters. Used by the smoke
## between independent scenarios.
func reset_queue() -> void:
	_pending.clear()
	_current = {}
	_remaining = 0.0
	_last_text = ""
	_last_at = -INF
	_accepted_count = 0
	_deduped_count = 0
	_filtered_count = 0
	_queue_peak = 0
	_emitted_count = 0


func snapshot() -> Dictionary:
	return {
		"mode": _mode,
		"verbosity": _verbosity,
		"current": current_text(),
		"level": current_level(),
		"pending": _pending.size(),
		"peak": _queue_peak,
		"accepted": _accepted_count,
		"emitted": _emitted_count,
		"deduped": _deduped_count,
		"filtered": _filtered_count,
	}
