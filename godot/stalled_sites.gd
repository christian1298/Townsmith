extends RefCounted

## Stalled-construction tracker (docs/100 B-35).
##
## Presentation only. `observe()` is fed the authoritative site list and the
## shared simulated clock; it returns the sites that just crossed the stall
## threshold. The world turns each notice into one campaign toast, so a site
## that stays stalled is named once and never repeats until it resumes,
## completes, or leaves the store (bulldoze). Nothing here writes to the
## bridge, so the placement, construction, and world checksums cannot move.
##
## A resumed site forgets everything: a later stall is a new episode with a
## fresh threshold and its own single notice.

## Game seconds a site must stay stalled before it is worth a notification.
const DEFAULT_THRESHOLD_SECONDS := 20.0

## At or below this many stalled sites the chip keeps the original naming copy
## (`Stalled sites: N`). Above it the chip switches to the compact grouped
## summary (`N stalled`) with locale digit grouping and an overflow summary.
const GROUP_THRESHOLD := 99

## Counts above this cap render as `<cap>+` in the grouped summary so a
## pathological stalled roster can never grow the chip/button copy without
## bound. The exact total still drives the index/total cursor.
const GROUP_OVERFLOW_CAP := 9999

## Raw bridge `stall_reason` -> the short code the toast and docs name. The
## bridge reports `payment` for a treasury failure, `crew` for a missing trade
## or crew slot, and `materials` for a short stockpile.
const REASON_CODES := {
	"payment": "funds",
	"crew": "trade",
	"materials": "materials",
}

var threshold_seconds := DEFAULT_THRESHOLD_SECONDS

## site id -> game second the current stall episode was first observed.
var _since: Dictionary = {}
## site id -> raw bridge stall reason for the current episode.
var _reason: Dictionary = {}
## site id -> true once this episode has emitted its one notice.
var _notified: Dictionary = {}


## Observe the site list at `now` game-seconds. Returns one notice per site
## that crossed the threshold on this call:
## `{ id, reason, code, seconds }`. `reason` is the raw bridge string, `code`
## is the localized reason family, and `seconds` is the stalled time.
func observe(now: float, sites: Array) -> Array:
	var notices: Array = []
	var live := {}
	if is_finite(now):
		for site in sites:
			if not (site is Dictionary):
				continue
			var record: Dictionary = site
			var id := int(record.get("id", -1))
			if id < 0 or bool(record.get("complete", false)):
				continue
			var raw := str(record.get("stall_reason", ""))
			if raw.is_empty():
				continue
			live[id] = raw
			if not _since.has(id):
				_since[id] = now
				_reason[id] = raw
			if _notified.has(id):
				continue
			var elapsed := now - float(_since[id])
			if elapsed < threshold_seconds:
				continue
			_notified[id] = true
			notices.append({
				"id": id,
				"reason": raw,
				"code": reason_code(raw),
				"seconds": elapsed,
			})
	# Resume, completion, and bulldoze all land here: a site that is no longer
	# stalled (or no longer exists) is forgotten, so its next stall is new.
	for id in _since.keys().duplicate():
		if live.has(id):
			continue
		_since.erase(id)
		_reason.erase(id)
		_notified.erase(id)
	return notices


## Reason family for a raw bridge stall reason.
static func reason_code(raw: String) -> String:
	var code := str(REASON_CODES.get(raw, ""))
	return code if code != "" else "other"


## True when the stalled count should use the compact grouped display.
static func is_grouped(count: int) -> bool:
	return count > GROUP_THRESHOLD


## True when the grouped count display should show its bounded overflow
## summary instead of the exact count.
static func is_overflow(count: int) -> bool:
	return count > GROUP_OVERFLOW_CAP


## Clamp a cycling cursor into a stalled id list after the count changes.
## Returns -1 when there is nothing to cycle.
static func clamp_cursor(cursor: int, total: int) -> int:
	if total <= 0:
		return -1
	return clampi(cursor, 0, total - 1)


## Number of sites currently stalled, whether or not they were announced yet.
func count() -> int:
	return _since.size()


## Ids currently stalled, in the order they were first observed.
func stalled_ids() -> Array:
	return _since.keys()


## Ids currently stalled, sorted ascending by site/placement id. The actionable
## HUD chip cycles through this stable order so repeated activations wrap
## deterministically regardless of observation order.
func ordered_ids() -> Array:
	var ids := _since.keys()
	ids.sort()
	return ids


## True once this site's current episode has emitted its notice.
func is_notified(id: int) -> bool:
	return _notified.has(id)


## Reason family for a stalled site, or "" when it is not stalled.
func reason_for(id: int) -> String:
	if not _reason.has(id):
		return ""
	return reason_code(str(_reason[id]))


## Stalled seconds for a site at `now`, or 0.0 when it is not stalled.
func stalled_seconds(id: int, now: float) -> float:
	if not _since.has(id) or not is_finite(now):
		return 0.0
	return maxf(0.0, now - float(_since[id]))


## Forget every episode. Called when the city identity changes (load, New City)
## so a reloaded still-stalled site earns a fresh threshold instead of acting
## like an old announcement.
func reset() -> void:
	_since.clear()
	_reason.clear()
	_notified.clear()
