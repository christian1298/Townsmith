extends RefCounted
class_name LandValueHeatmap

## Pure read-only projection for the F7 land-value metric (docs/57 §5.1).
##
## `TownsmithCore.land_value_state()` returns the cached per-placement values
## and rents; `world_placements()` supplies each placement centre. This helper
## joins those two authoritative payloads without ticking or writing either
## store, maps finite values onto the fixed `0.0..3.0` score domain, and keeps
## missing / unpaired / cloned rows visible in the diagnostic state instead of
## fabricating a value or a coordinate.
##
## Buckets match `LandValuePanel` / `core_city::land_value`: Low is `< 0.85`,
## Fair is `0.85..<1.25` (neutral 1.0), and High is `>= 1.25`. Values outside
## the fixed domain are counted and clamped for the ramp/legend, never used to
## rescale other placements. A uniform (zero-range) set still normalises
## against the fixed domain, so no division by a zero peak occurs.

const SCALE_MIN := 0.0
const SCALE_MAX := 3.0
const LOW_BELOW := 0.85
const HIGH_FROM := 1.25

const STATE_OK := "ok"
const STATE_EMPTY := "empty"
const STATE_CLOSED := "closed"
const STATE_UNAVAILABLE := "unavailable"


static func is_finite_number(value) -> bool:
	var kind := typeof(value)
	if kind != TYPE_INT and kind != TYPE_FLOAT:
		return false
	return is_finite(float(value))


## Normalise a finite value onto the fixed `0.0..=1.0` ramp domain.
## Non-finite input returns `NAN` so callers cannot silently colour it.
static func normalize(value: float) -> float:
	if not is_finite(value):
		return NAN
	return clampf((value - SCALE_MIN) / (SCALE_MAX - SCALE_MIN), 0.0, 1.0)


## Fixed Low/Fair/High bucket on the 0..3 land-value scale.
static func bucket_for(value: float) -> String:
	if not is_finite(value):
		return "missing"
	if value < LOW_BELOW:
		return "low"
	if value >= HIGH_FROM:
		return "high"
	return "fair"


static func _base_state(land_state: Dictionary) -> Dictionary:
	var checksum := str(land_state.get("checksum", ""))
	return {
		"ok": true,
		"metric": "land_value",
		"source": "land_value_state",
		"state": STATE_CLOSED,
		"available": false,
		"open": bool(land_state.get("open", false)),
		"error_code": "",
		"total": 0,
		"count": 0,
		"missing": 0,
		"unpaired": 0,
		"truncated": 0,
		"clamped": 0,
		"negative": 0,
		"over": 0,
		"skipped": 0,
		"low": 0,
		"fair": 0,
		"high": 0,
		"scale_min": SCALE_MIN,
		"scale_max": SCALE_MAX,
		"low_below": LOW_BELOW,
		"high_from": HIGH_FROM,
		"range_min": 0.0,
		"range_max": 0.0,
		"raw_min": 0.0,
		"raw_max": 0.0,
		"average": 0.0,
		"zero_range": false,
		"land_checksum": checksum,
		"checksum": checksum,
		"markers": [],
	}


## Build the read-only state and deterministic marker list. `land_state` is the
## bridge's `land_value_state()` payload; `placements` is `world_placements()`.
## `max_markers` caps rendered markers in ascending bridge row order.
static func build(land_state: Dictionary, placements: Dictionary, max_markers: int) -> Dictionary:
	var state := _base_state(land_state)
	if not bool(land_state.get("ok", false)):
		state["ok"] = false
		state["state"] = STATE_UNAVAILABLE
		state["error_code"] = str(land_state.get("error_code", "unavailable"))
		return state
	if not bool(land_state.get("open", false)):
		state["state"] = STATE_CLOSED
		return state
	state["available"] = true
	var cap := maxi(0, max_markers)
	var placement_by_id := {}
	var placement_list = placements.get("placements", [])
	if placement_list is Array:
		for placement in placement_list:
			if placement is Dictionary:
				var placement_id := int((placement as Dictionary).get("id", -1))
				if placement_id >= 0:
					placement_by_id[placement_id] = placement
	var rows = land_state.get("placements", [])
	var row_list: Array = rows if rows is Array else []
	state["total"] = row_list.size()
	var markers: Array[Dictionary] = []
	var low_count := 0
	var fair_count := 0
	var high_count := 0
	var missing := 0
	var unpaired := 0
	var truncated := 0
	var clamped := 0
	var negative := 0
	var over := 0
	var range_min := INF
	var range_max := -INF
	var raw_min := INF
	var raw_max := -INF
	var value_sum := 0.0
	for row in row_list:
		if not (row is Dictionary):
			unpaired += 1
			continue
		var item: Dictionary = row
		if not item.has("value"):
			missing += 1
			continue
		var raw = item.get("value", null)
		if not is_finite_number(raw):
			missing += 1
			continue
		var placement_id := int(item.get("placement_id", -1))
		if placement_id < 0:
			unpaired += 1
			continue
		var placement = placement_by_id.get(placement_id, null)
		if not (placement is Dictionary) or (placement as Dictionary).is_empty():
			unpaired += 1
			continue
		var center = (placement as Dictionary).get("center", null)
		if not (center is Array or center is PackedFloat32Array or center is PackedInt32Array):
			unpaired += 1
			continue
		if center.size() != 3:
			unpaired += 1
			continue
		var x := float(center[0])
		var y := float(center[1])
		var z := float(center[2])
		if not (is_finite(x) and is_finite(y) and is_finite(z)):
			unpaired += 1
			continue
		if markers.size() >= cap:
			truncated += 1
			continue
		var value := float(raw)
		var clamped_value := clampf(value, SCALE_MIN, SCALE_MAX)
		if value < SCALE_MIN:
			clamped += 1
			negative += 1
		elif value > SCALE_MAX:
			clamped += 1
			over += 1
		var bucket := bucket_for(clamped_value)
		match bucket:
			"low":
				low_count += 1
			"high":
				high_count += 1
			_:
				fair_count += 1
		value_sum += value
		range_min = minf(range_min, clamped_value)
		range_max = maxf(range_max, clamped_value)
		raw_min = minf(raw_min, value)
		raw_max = maxf(raw_max, value)
		markers.append({
			"placement_id": placement_id,
			"kind": str(item.get("kind", "")),
			"x": x,
			"y": y,
			"z": z,
			"value": value,
			"clamped_value": clamped_value,
			"normalized": normalize(clamped_value),
			"bucket": bucket,
		})
	state["markers"] = markers
	var count := markers.size()
	state["count"] = count
	state["missing"] = missing
	state["unpaired"] = unpaired
	state["truncated"] = truncated
	state["clamped"] = clamped
	state["negative"] = negative
	state["over"] = over
	state["skipped"] = missing + unpaired + truncated
	state["low"] = low_count
	state["fair"] = fair_count
	state["high"] = high_count
	if count == 0:
		state["state"] = STATE_EMPTY
		return state
	state["state"] = STATE_OK
	state["range_min"] = range_min
	state["range_max"] = range_max
	state["raw_min"] = raw_min
	state["raw_max"] = raw_max
	state["average"] = value_sum / float(count)
	state["zero_range"] = range_min == range_max
	return state
