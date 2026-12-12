extends RefCounted

## Pure helpers for the chunk rebuild budget profiler.
##
## Keeping the priority order, budget gate, percentile, and marker format here
## lets `terrain_streamer.gd` and the headless smokes share one definition. The
## streamer commits ready chunks in this exact order, and the time budget only
## stops the loop after at least one apply; overflow stays staged and is retried
## next frame in the same order, so a deferred chunk keeps its previous mesh.

## Priority: nearest Chebyshev ring, then squared distance, then coord.x, then
## coord.z. This matches the commit order documented in docs/15.
static func sort_coords(coords: Array[Vector2i], center: Vector2i) -> Array[Vector2i]:
	var ordered := coords.duplicate()
	ordered.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _before(a, b, center)
	)
	return ordered

static func _before(a: Vector2i, b: Vector2i, center: Vector2i) -> bool:
	var a_ring := maxi(absi(a.x - center.x), absi(a.y - center.y))
	var b_ring := maxi(absi(b.x - center.x), absi(b.y - center.y))
	if a_ring != b_ring:
		return a_ring < b_ring
	var a_distance := (a.x - center.x) * (a.x - center.x) + (a.y - center.y) * (a.y - center.y)
	var b_distance := (b.x - center.x) * (b.x - center.x) + (b.y - center.y) * (b.y - center.y)
	if a_distance != b_distance:
		return a_distance < b_distance
	if a.x != b.x:
		return a.x < b.x
	return a.y < b.y

## Percentile over an already sorted array. A fixed integer-rounded index keeps
## small samples (including the smoke fixtures) reproducible across runs.
static func percentile(sorted_values: Array[float], fraction: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	var index := clampi(int(round(float(sorted_values.size() - 1) * fraction)), 0, sorted_values.size() - 1)
	return sorted_values[index]

## A positive budget may stop the commit loop only after at least one chunk has
## been applied. A budget of zero (or less) means unlimited, preserving the
## legacy behaviour. Sub-microsecond budgets round down to zero so tests can
## force exactly one apply without depending on timer resolution.
static func budget_reached(elapsed_us: int, budget_ms: float, applied: int) -> bool:
	if budget_ms <= 0.0 or applied <= 0:
		return false
	var budget_us := maxi(0, int(round(budget_ms * 1000.0)))
	return elapsed_us >= budget_us

## The single machine-readable marker emitted by headless runs. Field names and
## order are stable; the millisecond values are the only varying part.
static func marker(profile: Dictionary) -> String:
	return "CHUNK_BUDGET status=%s frames=%d rebuilt=%d p50=%.3f p95=%.3f max=%.3f dropped=%d budget_ms=%.3f" % [
		str(profile.get("status", "ok")),
		int(profile.get("frames", 0)),
		int(profile.get("rebuilt", 0)),
		float(profile.get("p50_ms", 0.0)),
		float(profile.get("p95_ms", 0.0)),
		float(profile.get("max_ms", 0.0)),
		int(profile.get("dropped", 0)),
		float(profile.get("budget_ms", 0.0)),
	]
