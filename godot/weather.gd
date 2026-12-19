extends Node3D

## Visual-only weather over the camera: GPU rain streaks and soft snow points.
##
## The type and intensity are a deterministic function of the simulated day and
## a world seed, never the wall clock: the same save at the same day always has
## the same weather, on every machine. `set_weather` pins a manual type for
## screenshots and tests; `set_auto` hands the choice back to the forecast.
##
## Everything here is presentation. The module owns no simulation state, reads
## no save data, and writes no file or checksum. It builds its own meshes and
## materials in code, so it needs no texture, `.tres`, or imported asset.
##
## Both emitters are `GPUParticles3D` boxes centred above the camera. Particles
## are emitted in world space (`local_coords = false`) while the small emitter
## volume follows the camera, so a panning view continuously recycles the
## volume instead of dragging a frozen cloud of droplets with it. The whole
## layer hides itself past `MAX_VISIBLE_DISTANCE_M` orbit distance: at that
## zoom the streaks are sub-pixel and only cost fill rate.
##
## A deterministic horizontal wind vector (`wind_vector`) comes from the same
## simulated day, season, and seed hash as the forecast, never from RNG state
## or the wall clock. It tilts the rain streak direction (and aligns the
## streak quads to their velocity), drifts snow horizontally, and adds the
## matching horizontal gravity drag. Clear, hidden, or disabled weather keeps
## the wind neutral (`Vector3.ZERO`), so nothing moves when no precipitation
## is drawn. Pause/freeze still holds the whole field in place.
##
## Freezing follows the presentation rule rather than the simulation clock:
## D-021 pause (and the pause overlay, which pauses the tree) freezes the live
## particles in place (`speed_scale = 0`, no emission). Photo mode keeps them
## animating, because a frozen droplet field would read as a bug in a still;
## the day/night light itself still holds still under both, since it reads the
## frozen simulated clock. See docs/100 B-22 and docs/101.

## Matches `day_night.gd` and the HUD clock: one game day per 60 simulated
## seconds. Weather only reads `sim_seconds` to pick the day.
const SECONDS_PER_DAY := 60.0
const DAYS_PER_SEASON := 30
const SEASONS := 4
const SEASON_SPRING := 0
const SEASON_SUMMER := 1
const SEASON_AUTUMN := 2
const SEASON_WINTER := 3
const TYPES := ["clear", "rain", "snow"]
const MODE_AUTO := "auto"
const MODE_MANUAL := "manual"
const DEFAULT_SEED := 2026
const MIN_INTENSITY := 0.0
const MAX_INTENSITY := 1.0
## Below this the layer draws nothing at all, so a 0 intensity is clear.
const CLEAR_THRESHOLD := 0.001

## Emitter geometry in metres. The radius covers the playable view at the
## default orbit distance without spawning particles behind the camera.
const FIELD_RADIUS_M := 46.0
const RAIN_HEIGHT_M := 22.0
const SNOW_HEIGHT_M := 18.0
const RAIN_PARTICLES := 720
const SNOW_PARTICLES := 560
## Rain falls fast and short-lived so streaks recycle quickly; snow drifts for
## long enough to fill the view with slow flakes.
const RAIN_LIFETIME := 1.5
const SNOW_LIFETIME := 11.0
const RAIN_SPEED_MIN := 26.0
const RAIN_SPEED_MAX := 34.0
const SNOW_SPEED_MIN := 0.9
const SNOW_SPEED_MAX := 1.9
const RAIN_GRAVITY := -18.0
const SNOW_GRAVITY := -0.6
const RAIN_SPREAD_DEG := 4.0
const SNOW_SPREAD_DEG := 28.0
const SNOW_SPIN_DEG := 70.0
## Deterministic presentation wind in horizontal metres per second. The speed
## is bounded by `WIND_MAX_SPEED`; `wind_vector` returns a horizontal Vector3
## whose length is the readable strength and whose normalized form is the
## bearing. `*_TERMINAL_MPS` set how much the wind tilts each emitter's fall
## direction, and `*_GRAVITY_DRAG` scales the horizontal gravity component.
const WIND_MAX_SPEED := 5.0
const WIND_MIN_FRACTION := 0.25
## Below this horizontal speed a direction is unstable, so the HUD reports
## calm instead of a compass point.
const WIND_CALM_MPS := 0.05
## Compass codes in clockwise order from north (-Z); the readable labels are
## localized under `base.ui.weather.compass.<code>`.
const WIND_DIRECTIONS := ["n", "ne", "e", "se", "s", "sw", "w", "nw"]
const RAIN_WIND_TERMINAL_MPS := 12.0
const SNOW_WIND_TERMINAL_MPS := 3.0
const RAIN_GRAVITY_DRAG := 0.25
const SNOW_GRAVITY_DRAG := 0.8
## Orbit distance past which the layer stops drawing.
const MAX_VISIBLE_DISTANCE_M := 240.0

const RAIN_ALBEDO := Color(0.62, 0.72, 0.86, 0.55)
const SNOW_ALBEDO := Color(0.96, 0.98, 1.0, 0.9)

var enabled := true
var rain_particles: GPUParticles3D
var snow_particles: GPUParticles3D

var _type := "clear"
var _intensity := 0.0
var _mode := MODE_AUTO
var _seed := DEFAULT_SEED
var _day := 0
var _forecast_ready := false
var _in_range := true
var _frozen := false
var _visible := false

# Last applied emitter values, so the per-frame path writes a property only
# when it actually changes.
var _last_rain_ratio := -1.0
var _last_snow_ratio := -1.0
var _last_rain_visible := false
var _last_snow_visible := false
var _last_rain_emitting := false
var _last_snow_emitting := false
var _last_speed_scale := 1.0
var _wind := Vector3.ZERO
var _last_wind := Vector3.ZERO


## Build the two emitters once. Safe to call twice; the nodes are reused.
func setup(weather_seed: int = DEFAULT_SEED) -> void:
	_seed = int(weather_seed)
	if rain_particles == null:
		rain_particles = _build_rain()
		add_child(rain_particles)
	if snow_particles == null:
		snow_particles = _build_snow()
		add_child(snow_particles)
	_forecast_ready = false
	_sync_nodes()


## Choose a manual type (clear/rain/snow) and clamp the intensity. The manual
## choice sticks across day changes until `set_auto` is called.
func set_weather(type, intensity) -> void:
	_mode = MODE_MANUAL
	_type = sanitize_type(type)
	_intensity = clamp_intensity(intensity)
	_forecast_ready = false
	_sync_nodes()


## Hand the type and intensity back to the deterministic day/seed forecast.
func set_auto() -> void:
	_mode = MODE_AUTO
	_forecast_ready = false


## Enables or disables the whole visual layer. The chosen type and intensity
## are kept, so re-enabling restores the same weather.
func set_enabled(value: bool) -> void:
	enabled = value
	_sync_nodes()


## Stop particle motion in place (D-021 pause). Clearing this resumes the same
## weather without restarting the forecast.
func set_frozen(value: bool) -> void:
	if _frozen == value:
		return
	_frozen = value
	_sync_nodes()


## Per-frame entry point. Follows the camera, updates the auto forecast when
## the simulated day changes, and applies the visibility gates.
## `camera_distance` is the current orbit distance; past the maximum the layer
## hides. `visuals_enabled` is the persisted `[gameplay] weather_visuals`
## toggle. Returns true when the chosen type/intensity changed.
func update(
	sim_seconds: float,
	camera: Camera3D,
	camera_distance: float,
	visuals_enabled: bool,
	freeze := false
) -> bool:
	var changed := false
	var day := day_for(sim_seconds)
	if _mode == MODE_AUTO and (not _forecast_ready or day != _day):
		var forecast := forecast_for(day, _seed)
		_type = sanitize_type(forecast["type"])
		_intensity = clamp_intensity(forecast["intensity"])
		_day = day
		_forecast_ready = true
		changed = true
	# Manual weather still reads the simulated day for the deterministic wind.
	_day = day
	enabled = visuals_enabled
	_in_range = camera == null or camera_distance <= MAX_VISIBLE_DISTANCE_M
	if camera != null:
		var next := camera.global_position
		if not global_position.is_equal_approx(next):
			global_position = next
	set_frozen(freeze)
	_sync_nodes()
	return changed


## Current visual type (`clear`, `rain`, `snow`). Read-only; used by the
## night window lights to dim the city in precipitation without building a
## per-frame state Dictionary.
func current_type() -> String:
	return _type


## Current visual intensity in [0, 1]. Read-only companion to `current_type`.
func current_intensity() -> float:
	return _intensity


## Current applied horizontal wind in m/s. Zero when the layer is neutral
## (clear, hidden, disabled, or below the clear threshold).
func current_wind() -> Vector3:
	return _wind


## Copy of the current state. Used by the headless contract; never a save.
func weather_state() -> Dictionary:
	return {
		"type": _type,
		"intensity": _intensity,
		"enabled": enabled,
		"mode": _mode,
		"day": _day,
		"seed": _seed,
		"visible": _visible,
		"frozen": _frozen,
		"in_range": _in_range,
		"wind": _wind,
		"wind_strength": _wind.length(),
		"wind_direction": (
			_wind.normalized() if _wind.length() > 0.0001 else Vector3.ZERO
		),
		"particles": _active_particle_count(),
		"rain_visible": rain_particles != null and rain_particles.visible,
		"snow_visible": snow_particles != null and snow_particles.visible,
		"emitting": _active_emitting(),
	}


## Localized label key for a type, so the HUD or a debug row can name it in
## EN and DE without a second table.
static func label_key(type) -> String:
	return "base.ui.weather." + sanitize_type(type)


## Unknown or wrong-typed tokens fall back to clear; the write path sanitizes
## too, so a hand-edited value can never make the layer emit nothing.
static func sanitize_type(raw) -> String:
	var token := str(raw).strip_edges().to_lower()
	return token if TYPES.has(token) else "clear"


## Non-finite and wrong-typed values fall back to 0; numbers clamp to 0..1.
static func clamp_intensity(raw) -> float:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return MIN_INTENSITY
	var value := float(raw)
	if not is_finite(value):
		return MIN_INTENSITY
	return clampf(value, MIN_INTENSITY, MAX_INTENSITY)


## Simulated day index; midnight boundaries match the HUD clock.
static func day_for(sim_seconds: float) -> int:
	if not is_finite(sim_seconds) or sim_seconds <= 0.0:
		return 0
	return int(floor(sim_seconds / SECONDS_PER_DAY))


## 0 spring, 1 summer, 2 autumn, 3 winter; seasons are 30 days so the hash
## follows the same calendar the rest of the presentation uses.
static func season_for(day: int) -> int:
	return posmod(int(floor(float(day) / float(DAYS_PER_SEASON))), SEASONS)


## Deterministic forecast for a day and seed. Pure and allocation-light: the
## same pair always returns the same type and intensity, and the season only
## biases the precipitation chance and snow likelihood.
static func forecast_for(day: int, seed: int) -> Dictionary:
	var season := season_for(day)
	var hash := _mix32(int(day) * 73856093 ^ int(seed) * 19349663 ^ season * 83492791)
	var roll := float(hash % 1000) / 1000.0
	var chance := 0.30
	if season == SEASON_WINTER:
		chance = 0.46
	elif season == SEASON_AUTUMN:
		chance = 0.34
	if roll >= chance:
		return {"type": "clear", "intensity": 0.0, "season": season}
	var intensity := 0.35 + 0.65 * (float((hash >> 10) % 1000) / 1000.0)
	var snow_roll := float((hash >> 20) % 1000) / 1000.0
	var snow := (
		(season == SEASON_WINTER and snow_roll < 0.8)
		or (season == SEASON_AUTUMN and snow_roll < 0.2)
		or (season == SEASON_SPRING and snow_roll < 0.08)
	)
	return {
		"type": "snow" if snow else "rain",
		"intensity": intensity,
		"season": season,
	}


## Deterministic horizontal wind vector (m/s) for a simulated day, season
## index, and seed. Pure: the same inputs always return the same Vector3, its
## Y component is always 0, and its length stays within `[0, WIND_MAX_SPEED]`.
## Angle and strength come from the same 32-bit hash family as the forecast;
## winter biases stronger and summer weaker, while every input still stirs
## the hash so changing any of day, season, or seed changes the wind.
static func wind_vector(day: int, season: int, seed: int) -> Vector3:
	var season_index := posmod(int(season), SEASONS)
	var hash := _mix32(
		int(day) * 2654435761
		^ int(seed) * 2246822519
		^ season_index * 3266489917
	)
	var angle := TAU * float(hash & 0xFFFF) / 65536.0
	var raw := float((hash >> 16) & 0xFFFF) / 65535.0
	var strength := WIND_MIN_FRACTION + (1.0 - WIND_MIN_FRACTION) * raw
	if season_index == SEASON_WINTER:
		strength = minf(1.0, strength * 1.15)
	elif season_index == SEASON_SUMMER:
		strength *= 0.75
	var speed := clampf(strength, 0.0, 1.0) * WIND_MAX_SPEED
	return Vector3(cos(angle) * speed, 0.0, sin(angle) * speed)


## Convenience wrapper reading the season from the day, matching `forecast_for`.
static func wind_for(day: int, seed: int) -> Vector3:
	return wind_vector(day, season_for(day), seed)


## Horizontal speed of a wind vector in m/s, ignoring any accidental Y value.
static func wind_speed(vector: Vector3) -> float:
	return Vector2(vector.x, vector.z).length()


## Readable compass direction for a horizontal wind vector. North is -Z and
## east is +X (the standard Godot world axes), and the label names the
## direction the wind blows toward. Returns a dictionary with `calm`,
## `direction` (code or "calm"), `index` (-1 when calm), and `speed`.
static func wind_descriptor(vector: Vector3) -> Dictionary:
	var speed := wind_speed(vector)
	if not is_finite(speed) or speed < WIND_CALM_MPS:
		return {"calm": true, "direction": "calm", "index": -1, "speed": 0.0}
	var angle := atan2(vector.x, -vector.z)
	var index := posmod(roundi(angle / (TAU / 8.0)), WIND_DIRECTIONS.size())
	return {
		"calm": false,
		"direction": str(WIND_DIRECTIONS[index]),
		"index": index,
		"speed": speed,
	}


## 32-bit integer hash; masks keep GDScript's signed 64-bit ints stable.
static func _mix32(value: int) -> int:
	var hash := value & 0xFFFFFFFF
	hash = ((hash ^ (hash >> 16)) * 0x45D9F3B) & 0xFFFFFFFF
	hash = ((hash ^ (hash >> 16)) * 0x45D9F3B) & 0xFFFFFFFF
	hash = (hash ^ (hash >> 16)) & 0xFFFFFFFF
	return hash


func _build_rain() -> GPUParticles3D:
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.035, 0.7)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# Particle billboarding plus align_y lets each streak rotate to its
	# wind-tilted velocity instead of staying a vertical column.
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.vertex_color_use_as_albedo = true
	material.albedo_color = RAIN_ALBEDO
	mesh.material = material
	var process := _process_material(
		RAIN_SPREAD_DEG, RAIN_GRAVITY, RAIN_SPEED_MIN, RAIN_SPEED_MAX, 0.0, 0.0
	)
	process.particle_flag_align_y = true
	process.color = RAIN_ALBEDO
	return _particles(
		"Rain", mesh, process, RAIN_PARTICLES, RAIN_LIFETIME, RAIN_HEIGHT_M,
		RAIN_SPEED_MAX
	)


func _build_snow() -> GPUParticles3D:
	# A tiny unshaded sphere reads as a soft flake at any distance without a
	# texture, shader, or alpha-sorted billboard.
	var mesh := SphereMesh.new()
	mesh.radius = 0.06
	mesh.height = 0.12
	mesh.radial_segments = 4
	mesh.rings = 2
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.vertex_color_use_as_albedo = true
	material.albedo_color = SNOW_ALBEDO
	material.emission_enabled = true
	material.emission = Color(0.85, 0.9, 1.0)
	material.emission_energy_multiplier = 0.35
	mesh.material = material
	var process := _process_material(
		SNOW_SPREAD_DEG, SNOW_GRAVITY, SNOW_SPEED_MIN, SNOW_SPEED_MAX,
		SNOW_SPIN_DEG, 0.6
	)
	process.color = SNOW_ALBEDO
	return _particles(
		"Snow", mesh, process, SNOW_PARTICLES, SNOW_LIFETIME, SNOW_HEIGHT_M,
		SNOW_SPEED_MAX
	)


func _process_material(
	spread: float,
	gravity: float,
	speed_min: float,
	speed_max: float,
	spin: float,
	scale_jitter: float
) -> ParticleProcessMaterial:
	var material := ParticleProcessMaterial.new()
	material.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	material.emission_box_extents = Vector3(FIELD_RADIUS_M, 0.6, FIELD_RADIUS_M)
	material.direction = Vector3(0.0, -1.0, 0.0)
	material.spread = spread
	material.gravity = Vector3(0.0, gravity, 0.0)
	material.initial_velocity_min = speed_min
	material.initial_velocity_max = speed_max
	material.scale_min = 1.0 - scale_jitter
	material.scale_max = 1.0 + scale_jitter
	material.angular_velocity_min = -spin
	material.angular_velocity_max = spin
	return material


func _particles(
	node_name: String,
	mesh: Mesh,
	process: ParticleProcessMaterial,
	amount: int,
	lifetime: float,
	height: float,
	speed_max: float
) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = node_name
	particles.amount = amount
	particles.lifetime = lifetime
	particles.local_coords = false
	particles.emitting = false
	particles.visible = false
	particles.draw_pass_1 = mesh
	particles.process_material = process
	# The emitter centre sits above the camera; the box reaches below it so a
	# panning view keeps a full field instead of a curtain at one height.
	var top := height + 2.0
	var bottom := -(height + speed_max * lifetime)
	particles.visibility_aabb = AABB(
		Vector3(-FIELD_RADIUS_M, bottom, -FIELD_RADIUS_M),
		Vector3(FIELD_RADIUS_M * 2.0, top - bottom, FIELD_RADIUS_M * 2.0)
	)
	particles.position = Vector3(0.0, height, 0.0)
	return particles


func _sync_nodes() -> void:
	if rain_particles == null or snow_particles == null:
		return
	var active := enabled and _in_range and _intensity > CLEAR_THRESHOLD
	var rain_active := active and _type == "rain"
	var snow_active := active and _type == "snow"
	var emitting := active and not _frozen
	_visible = rain_active or snow_active
	var speed_scale := 0.0 if _frozen else 1.0
	var rain_ratio := _intensity if rain_active else 0.0
	var snow_ratio := _intensity if snow_active else 0.0
	var wind := Vector3.ZERO
	if active and (rain_active or snow_active):
		wind = wind_for(_day, _seed)
	_apply_wind(wind)
	if not is_equal_approx(rain_ratio, _last_rain_ratio):
		_last_rain_ratio = rain_ratio
		rain_particles.amount_ratio = rain_ratio
	if not is_equal_approx(snow_ratio, _last_snow_ratio):
		_last_snow_ratio = snow_ratio
		snow_particles.amount_ratio = snow_ratio
	if rain_particles.visible != rain_active:
		# Hide before stopping emission so a type switch clears in the same
		# frame instead of leaving a live tail behind.
		rain_particles.visible = rain_active
	if snow_particles.visible != snow_active:
		snow_particles.visible = snow_active
	var rain_emitting := emitting and rain_active
	var snow_emitting := emitting and snow_active
	if rain_particles.emitting != rain_emitting:
		rain_particles.emitting = rain_emitting
	if snow_particles.emitting != snow_emitting:
		snow_particles.emitting = snow_emitting
	if not is_equal_approx(speed_scale, _last_speed_scale):
		_last_speed_scale = speed_scale
		rain_particles.speed_scale = speed_scale
		snow_particles.speed_scale = speed_scale
	_last_rain_visible = rain_particles.visible
	_last_snow_visible = snow_particles.visible
	_last_rain_emitting = rain_particles.emitting
	_last_snow_emitting = snow_particles.emitting


## Apply the deterministic wind to both emitters. Clear/hidden/disabled
## weather passes `Vector3.ZERO`, resetting direction and gravity to the
## neutral straight-down fall. Writes happen only when the vector changes.
func _apply_wind(wind: Vector3) -> void:
	if wind.is_equal_approx(_last_wind):
		_wind = wind
		return
	_last_wind = wind
	_wind = wind
	var rain_process := rain_particles.process_material as ParticleProcessMaterial
	var snow_process := snow_particles.process_material as ParticleProcessMaterial
	if rain_process == null or snow_process == null:
		return
	rain_process.direction = Vector3(
		wind.x, -RAIN_WIND_TERMINAL_MPS, wind.z
	).normalized()
	snow_process.direction = Vector3(
		wind.x, -SNOW_WIND_TERMINAL_MPS, wind.z
	).normalized()
	rain_process.gravity = Vector3(
		wind.x * RAIN_GRAVITY_DRAG, RAIN_GRAVITY, wind.z * RAIN_GRAVITY_DRAG
	)
	snow_process.gravity = Vector3(
		wind.x * SNOW_GRAVITY_DRAG, SNOW_GRAVITY, wind.z * SNOW_GRAVITY_DRAG
	)


func _active_particle_count() -> int:
	if rain_particles == null or snow_particles == null:
		return 0
	if _type == "rain" and _visible:
		return rain_particles.amount
	if _type == "snow" and _visible:
		return snow_particles.amount
	return 0


func _active_emitting() -> bool:
	if rain_particles == null or snow_particles == null:
		return false
	if _type == "rain":
		return rain_particles.emitting
	if _type == "snow":
		return snow_particles.emitting
	return false
