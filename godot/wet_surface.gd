extends RefCounted

## Deterministic wet-surface shading for roads and terrain.
##
## Presentation only. This controller reads the visual weather state that the
## world already derives from the deterministic forecast and simulated clock;
## it writes no simulation state, save field, RNG state, file, or checksum.
##
## Wetness rule (`wetness_step`, pure):
##   - wetness is clamped to [0, 1] and starts at 0 (dry baseline);
##   - rain (intensity above `CLEAR_THRESHOLD`) adds
##     `RAIN_WET_RATE * intensity * delta` per simulated second;
##   - snow adds `SNOW_WET_RATE * intensity * delta` (slower, melt/wet);
##   - clear, unknown, or negligible precipitation dries at
##     `DRY_RATE * delta` per simulated second and clamps to exactly 0;
##   - `enabled = false` (Weather visuals Off) returns exactly 0;
##   - `delta <= 0`, non-finite delta, or a frozen frame holds the current
##     value, so D-021 pause and photo mode freeze the wetness in place.
##
## `update()` applies the blend to already-created `StandardMaterial3D`
## targets in place (no material duplication or per-frame allocation): darker
## albedo, lower roughness, and slight metallic sheen. At wetness 0, off, or
## reset every target is restored to the exact baseline values captured once
## when it was bound.

const CLEAR_THRESHOLD := 0.001
## Per simulated second at intensity 1. Full rain wetness in 4 simulated
## seconds; full drying in 5 simulated seconds.
const RAIN_WET_RATE := 0.25
const SNOW_WET_RATE := 0.10
const DRY_RATE := 0.20
const WET_ROUGHNESS := 0.28
const WET_METALLIC := 0.18
const WET_ALBEDO_SCALE := 0.62

var wetness := 0.0
var current_condition := "clear"
var current_intensity := 0.0
var enabled := true
var _targets: Array[Dictionary] = []
var _applied := -1.0
var _updates := 0


static func sanitize_wetness(raw) -> float:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return 0.0
	var value := float(raw)
	if not is_finite(value):
		return 0.0
	return clampf(value, 0.0, 1.0)


static func sanitize_intensity(raw) -> float:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return 0.0
	var value := float(raw)
	if not is_finite(value):
		return 0.0
	return clampf(value, 0.0, 1.0)


## Pure wetness step. `delta` is simulated seconds (0 holds). `enabled` is the
## persisted Weather visuals toggle; false immediately clears to 0.
static func wetness_step(
	current,
	condition,
	intensity,
	delta,
	active := true
) -> float:
	if not bool(active):
		return 0.0
	var value := sanitize_wetness(current)
	var seconds := 0.0
	if typeof(delta) == TYPE_INT or typeof(delta) == TYPE_FLOAT:
		var raw_delta := float(delta)
		if is_finite(raw_delta) and raw_delta > 0.0:
			seconds = raw_delta
	if seconds <= 0.0:
		return value
	var level := sanitize_intensity(intensity)
	var token := str(condition).strip_edges().to_lower()
	if level > CLEAR_THRESHOLD:
		if token == "rain":
			return clampf(
				value + RAIN_WET_RATE * level * seconds, 0.0, 1.0
			)
		if token == "snow":
			return clampf(
				value + SNOW_WET_RATE * level * seconds, 0.0, 1.0
			)
	return clampf(value - DRY_RATE * seconds, 0.0, 1.0)


## Shaded albedo for a base colour and wetness in [0, 1]. Alpha is preserved.
static func shaded_albedo(base: Color, value) -> Color:
	var blend := sanitize_wetness(value)
	if blend <= 0.0:
		return base
	var scale := lerpf(1.0, WET_ALBEDO_SCALE, blend)
	return Color(base.r * scale, base.g * scale, base.b * scale, base.a)


## Shaded roughness: pulls toward `WET_ROUGHNESS` without raising a material
## that was already glossier than the wet target.
static func shaded_roughness(base_roughness: float, value) -> float:
	var blend := sanitize_wetness(value)
	if blend <= 0.0:
		return base_roughness
	var base := clampf(base_roughness, 0.0, 1.0)
	return clampf(
		lerpf(base, minf(base, WET_ROUGHNESS), blend), 0.0, 1.0
	)


## Shaded metallic: adds a small bounded sheen over the base value.
static func shaded_metallic(base_metallic: float, value) -> float:
	var blend := sanitize_wetness(value)
	if blend <= 0.0:
		return base_metallic
	var base := clampf(base_metallic, 0.0, 1.0)
	return clampf(
		lerpf(base, maxf(base, WET_METALLIC), blend), 0.0, 1.0
	)


## Register one existing material and capture its exact baseline once. Returns
## false for null, invalid, or duplicate targets.
func add_target(material: StandardMaterial3D) -> bool:
	if material == null or not is_instance_valid(material):
		return false
	for entry in _targets:
		if entry.get("material") == material:
			return false
	_targets.append({
		"material": material,
		"albedo": material.albedo_color,
		"roughness": material.roughness,
		"metallic": material.metallic,
	})
	_applied = -1.0
	return true


## Rebase one registered material onto a new unshaded palette color without
## changing wetness or any simulation state. Used when the accessibility
## colour mode remaps road materials live.
func rebase_color(material: StandardMaterial3D, color: Color) -> bool:
	if material == null or not is_instance_valid(material):
		return false
	for entry in _targets:
		if entry.get("material") == material:
			entry["albedo"] = color
			_applied = -1.0
			return true
	return false


## Restore every target to its captured baseline and drop the target list.
func clear_targets() -> void:
	restore_baseline()
	_targets.clear()
	_applied = -1.0


func target_count() -> int:
	return _targets.size()


func current_wetness() -> float:
	return wetness


func is_wet() -> bool:
	return wetness > 0.0


## One presentation update. `delta` is simulated seconds; `frozen` holds the
## current wetness in place (D-021 pause / photo mode). Returns true when the
## wetness state changed or materials were written.
func update(
	delta: float,
	condition: String,
	intensity: float,
	visuals_enabled: bool,
	frozen := false
) -> bool:
	var previous := wetness
	var next := wetness
	if not visuals_enabled:
		next = 0.0
	elif not frozen:
		next = wetness_step(wetness, condition, intensity, delta, true)
	current_condition = condition
	current_intensity = sanitize_intensity(intensity)
	enabled = visuals_enabled
	_updates += 1
	var changed := next != previous
	wetness = next
	var wrote := apply()
	return changed or wrote


## Restore every target to its captured baseline without changing wetness.
func restore_baseline() -> bool:
	var wrote := false
	for entry in _targets:
		var material: StandardMaterial3D = entry.get("material")
		if not is_instance_valid(material):
			continue
		var base_color: Color = entry.get("albedo")
		material.albedo_color = base_color
		material.roughness = float(entry.get("roughness"))
		material.metallic = float(entry.get("metallic"))
		wrote = true
	_applied = 0.0 if wetness <= 0.0 else -1.0
	return wrote


## Dry baseline + restore exact base materials. Used on reset/save reload/exit.
func reset() -> void:
	wetness = 0.0
	current_condition = "clear"
	current_intensity = 0.0
	enabled = true
	_updates += 1
	_applied = -1.0
	apply()


## Write the current wetness blend in place. Skips all material writes when
## the same wetness was already applied; no allocations on this path.
func apply() -> bool:
	if wetness == _applied:
		return false
	for entry in _targets:
		var material: StandardMaterial3D = entry.get("material")
		if not is_instance_valid(material):
			continue
		var base_color: Color = entry.get("albedo")
		if wetness <= 0.0:
			material.albedo_color = base_color
			material.roughness = float(entry.get("roughness"))
			material.metallic = float(entry.get("metallic"))
		else:
			material.albedo_color = shaded_albedo(base_color, wetness)
			material.roughness = shaded_roughness(
				float(entry.get("roughness")), wetness
			)
			material.metallic = shaded_metallic(
				float(entry.get("metallic")), wetness
			)
	_applied = wetness
	return true


## Read-only copy for smoke/accessors; never saved or passed to simulation.
func state() -> Dictionary:
	return {
		"wetness": wetness,
		"shaded": wetness > 0.0,
		"condition": current_condition,
		"intensity": current_intensity,
		"enabled": enabled,
		"targets": _targets.size(),
		"updates": _updates,
		"applied": _applied,
	}
