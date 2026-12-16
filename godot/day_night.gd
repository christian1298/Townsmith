extends RefCounted

## Visual day/night cycle driven by the simulation clock.
##
## The world already owns the authoritative simulated seconds (`_game_seconds`)
## that drive the HUD clock, construction, and the paused design freeze. This
## module only *reads* that clock: it never advances time, writes save data, or
## changes a checksum. Pausing (or photo mode, which uses the same freeze) stops
## `_game_seconds`, so the light stays exactly where it was and resumes on the
## next simulated tick.
##
## One `DirectionalLight3D` represents the sun by day and the moon by night.
## The environment uses a procedural `ProceduralSkyMaterial` sky gradient plus
## `AMBIENT_SOURCE_COLOR`: no texture, no SSAO/SSIL, no post-processing, and no
## per-frame allocations. Night keeps a deliberate ambient floor so the city
## stays readable and playable instead of going pitch black.
##
## `day_night = false` in `[gameplay]` pins the visual at noon; that is the
## "stop the sky moving" counterpart to Reduced motion. It is a visual choice
## only: simulation rate, saves, and checksums are untouched.
##
## Photo mode may present another time of day through `apply_override()`
## without touching the simulation clock or saved setting; `restore_override()`
## (or the next normal `apply(..., true)`) puts the pinned/live state back.

## Same cadence the HUD clock uses (one game day per 60 simulated seconds).
const SECONDS_PER_DAY := 60.0
const NOON_FRACTION := 0.5
## Minimum ambient energy at the darkest hour. Tuned so unlit voxel faces stay
## legible at night while the scene still reads as night.
const NIGHT_AMBIENT_FLOOR := 0.22
const DAY_AMBIENT_ENERGY := 0.55
const NIGHT_LIGHT_ENERGY := 0.22
const DAY_LIGHT_ENERGY := 1.25
## Pitching below this would graze the world; keeping the light overhead even
## at the horizon avoids kilometre-long shadow frusta.
const MIN_PITCH_DEG := 10.0
const MAX_PITCH_DEG := 70.0
const BASE_YAW_DEG := 35.0
## Degrees of east-to-west travel across daylight.
const YAW_TRAVEL_DEG := 110.0
## The sun's colour at noon, warm at the horizon, cool for the moon.
const SUN_NOON_COLOR := Color(1.0, 0.97, 0.92)
const SUN_HORIZON_COLOR := Color(1.0, 0.62, 0.34)
const MOON_COLOR := Color(0.55, 0.66, 0.96)
const AMBIENT_DAY_COLOR := Color(0.75, 0.8, 0.9)
const AMBIENT_NIGHT_COLOR := Color(0.42, 0.52, 0.78)
const SKY_DAY_COLOR := Color(0.55, 0.72, 0.9)
const SKY_DUSK_COLOR := Color(0.72, 0.5, 0.42)
const SKY_NIGHT_COLOR := Color(0.045, 0.06, 0.11)
## Art-directed procedural sky gradient. Every colour is tweened from the same
## day fraction as the sun/moon; there is no external texture asset.
const SKY_ZENITH_DAY := Color(0.18, 0.43, 0.78)
const SKY_ZENITH_NIGHT := Color(0.015, 0.025, 0.07)
const SKY_HORIZON_DAY := Color(0.70, 0.83, 0.95)
const SKY_HORIZON_NIGHT := Color(0.085, 0.11, 0.20)
const SKY_HORIZON_DAWN := Color(0.94, 0.63, 0.53)
const SKY_HORIZON_DUSK := Color(0.98, 0.55, 0.29)
const SKY_GROUND_DAY := Color(0.22, 0.28, 0.35)
const SKY_GROUND_NIGHT := Color(0.02, 0.03, 0.05)
const SKY_CURVE := 0.16
const SKY_GROUND_CURVE := 0.05
const SKY_SUN_ANGLE_MAX := 12.0
const SKY_SUN_CURVE := 0.1
const NOON_SIM_SECONDS := SECONDS_PER_DAY * NOON_FRACTION

var light: DirectionalLight3D
var environment: Environment
var enabled := true

## Last applied values, exposed for the headless contract and the debug HUD.
var day_fraction := NOON_FRACTION
var body_elevation_deg := 0.0
var light_pitch_deg := 0.0
var light_yaw_deg := 0.0
var light_color := SUN_NOON_COLOR
var light_energy := DAY_LIGHT_ENERGY
var ambient_color := AMBIENT_DAY_COLOR
var ambient_energy := DAY_AMBIENT_ENERGY
var sky_color := SKY_DAY_COLOR
var sky_zenith_color := SKY_ZENITH_DAY
var sky_horizon_color := SKY_HORIZON_DAY
var sky_ground_color := SKY_GROUND_DAY
var sky_material: ProceduralSkyMaterial
var sky: Sky

var _last_seconds := INF
var _last_enabled := true
## Last normal clock/setting passed to `apply`, so a photo override can be
## cleared even when the caller only knows the visual controller.
var _normal_sim_seconds := NOON_SIM_SECONDS
var _normal_cycle_enabled := false


## Normalised time of day in [0, 1); 0 is midnight, 0.5 is noon.
static func fraction_for(sim_seconds: float) -> float:
	if not is_finite(sim_seconds):
		return NOON_FRACTION
	return fposmod(sim_seconds, SECONDS_PER_DAY) / SECONDS_PER_DAY


## Celestial height in [-1, 1]: +1 at noon, 0 at sunrise/sunset, -1 at
## midnight. Ordered noon > dusk > night for the contract.
static func celestial_height(fraction: float) -> float:
	return sin((fraction - 0.25) * TAU)


## Bind the one light and the cheap colour-background environment.
func setup(sun: DirectionalLight3D, world_environment: Environment) -> void:
	light = sun
	environment = world_environment
	if light != null:
		light.shadow_enabled = true
		# One bounded shadow frustum; the streamer keeps the detailed world
		# close to the camera, so a long range buys nothing but cost.
		light.directional_shadow_max_distance = 180.0
	if environment != null:
		sky_material = ProceduralSkyMaterial.new()
		sky_material.sky_top_color = sky_zenith_color
		sky_material.sky_horizon_color = sky_horizon_color
		sky_material.sky_curve = SKY_CURVE
		sky_material.ground_bottom_color = sky_ground_color
		sky_material.ground_horizon_color = sky_horizon_color
		sky_material.ground_curve = SKY_GROUND_CURVE
		sky_material.sun_angle_max = SKY_SUN_ANGLE_MAX
		sky_material.sun_curve = SKY_SUN_CURVE
		sky = Sky.new()
		sky.sky_material = sky_material
		sky.radiance_size = Sky.RADIANCE_SIZE_32
		environment.sky = sky
		environment.background_mode = Environment.BG_SKY
	_last_seconds = INF
	_last_enabled = not enabled


## Apply the state for `sim_seconds`. Returns true when a value changed.
## `force` skips the "same second, same setting" short circuit (setup, smoke).
## No Dictionary is built here: this runs once per rendered frame.
func apply(sim_seconds: float, cycle_enabled: bool, force := false) -> bool:
	_normal_sim_seconds = sim_seconds if is_finite(sim_seconds) else NOON_SIM_SECONDS
	_normal_cycle_enabled = cycle_enabled
	var fraction := NOON_FRACTION
	if cycle_enabled:
		fraction = fraction_for(sim_seconds)
	if not force and cycle_enabled == _last_enabled \
			and is_equal_approx(fraction, _last_seconds):
		return false
	_last_enabled = cycle_enabled
	_last_seconds = fraction
	enabled = cycle_enabled
	_compute(fraction)
	_write_visuals()
	return true


## Presentation-only photo-mode override: present `fraction` (wrapped to
## [0, 1), non-finite falls back to noon) without touching the simulation
## clock, persistence, or the `enabled` setting. Returns true when applied.
func apply_override(fraction: float) -> bool:
	var next := NOON_FRACTION
	if is_finite(fraction):
		next = fposmod(fraction, 1.0)
	_last_seconds = next
	_last_enabled = enabled
	_compute(next)
	_write_visuals()
	return true


## Clear a photo override by replaying the last normal clock/setting state.
func restore_override(force := true) -> bool:
	return apply(_normal_sim_seconds, _normal_cycle_enabled, force)


## Copy of the current values; used by the headless contract only.
func snapshot() -> Dictionary:
	return {
		"enabled": enabled,
		"day_fraction": day_fraction,
		"body_elevation_deg": body_elevation_deg,
		"light_pitch_deg": light_pitch_deg,
		"light_yaw_deg": light_yaw_deg,
		"light_color": light_color,
		"light_energy": light_energy,
		"ambient_color": ambient_color,
		"ambient_energy": ambient_energy,
		"sky_color": sky_color,
		"sky_zenith_color": sky_zenith_color,
		"sky_horizon_color": sky_horizon_color,
		"sky_ground_color": sky_ground_color,
	}


## Pure sample for the contract: no node, no display, no allocation on the
## world path. Off pins noon, exactly like `apply`.
static func sample(sim_seconds: float, cycle_enabled: bool) -> Dictionary:
	var state := new()
	state.enabled = cycle_enabled
	state._compute(NOON_FRACTION if not cycle_enabled else fraction_for(sim_seconds))
	return state.snapshot()


func _compute(fraction: float) -> void:
	day_fraction = fraction
	var height := celestial_height(fraction)
	body_elevation_deg = height * MAX_PITCH_DEG
	# The moon mirrors the sun below the horizon, keeping one light above the
	# world at night instead of an unlit (and unreadable) city.
	var above := absf(height)
	light_pitch_deg = -(MIN_PITCH_DEG + above * (MAX_PITCH_DEG - MIN_PITCH_DEG))
	if height >= 0.0:
		var travel := clampf((fraction - 0.25) / 0.5, 0.0, 1.0)
		light_yaw_deg = -YAW_TRAVEL_DEG * 0.5 + YAW_TRAVEL_DEG * travel
	else:
		var night_travel := clampf(fposmod(fraction - 0.75, 1.0) / 0.5, 0.0, 1.0)
		light_yaw_deg = 180.0 - YAW_TRAVEL_DEG * 0.5 \
			+ YAW_TRAVEL_DEG * night_travel

	# 0 at the horizon, 1 high in the day sky; drives colour and energy.
	var daylight := smoothstep(-0.12, 0.30, height)
	light_energy = lerpf(NIGHT_LIGHT_ENERGY, DAY_LIGHT_ENERGY, daylight)
	ambient_energy = maxf(NIGHT_AMBIENT_FLOOR, lerpf(
		NIGHT_AMBIENT_FLOOR, DAY_AMBIENT_ENERGY, daylight
	))
	if height >= 0.0:
		light_color = SUN_HORIZON_COLOR.lerp(
			SUN_NOON_COLOR, smoothstep(0.0, 0.5, height)
		)
	else:
		light_color = SUN_HORIZON_COLOR.lerp(
			MOON_COLOR, smoothstep(0.0, 0.4, -height)
		)
	ambient_color = AMBIENT_NIGHT_COLOR.lerp(AMBIENT_DAY_COLOR, daylight)
	# Warm band only near the horizon, then the night sky wins below it.
	var twilight := maxf(0.0, 1.0 - absf(height) * 4.0)
	sky_color = SKY_NIGHT_COLOR.lerp(SKY_DAY_COLOR, daylight).lerp(
		SKY_DUSK_COLOR, twilight * 0.45
	)
	# Sky gradient: night/day dominate the zenith and ground; dawn and dusk
	# warm the horizon (and lightly tint the zenith) with distinct palettes.
	var warm_horizon := SKY_HORIZON_DAWN if fraction < 0.5 else SKY_HORIZON_DUSK
	var gradient_twilight := maxf(0.0, 1.0 - absf(height) * 3.2)
	sky_zenith_color = SKY_ZENITH_NIGHT.lerp(
		SKY_ZENITH_DAY, daylight
	).lerp(warm_horizon.darkened(0.45), gradient_twilight * 0.22)
	sky_horizon_color = SKY_HORIZON_NIGHT.lerp(
		SKY_HORIZON_DAY, daylight
	).lerp(warm_horizon, gradient_twilight * 0.85)
	sky_ground_color = SKY_GROUND_NIGHT.lerp(
		SKY_GROUND_DAY, daylight
	).lerp(warm_horizon.darkened(0.55), gradient_twilight * 0.3)


## Push the computed light, ambient, background, and sky gradient to the live
## nodes. The only environment write path; separate from `_compute` so the
## smoke can sample pure values without nodes.
func _write_visuals() -> void:
	if light != null:
		light.rotation_degrees = Vector3(light_pitch_deg, light_yaw_deg, 0.0)
		light.light_color = light_color
		light.light_energy = light_energy
	if environment != null:
		environment.background_mode = (
			Environment.BG_SKY if sky_material != null else Environment.BG_COLOR
		)
		environment.background_color = sky_color
		environment.ambient_light_color = ambient_color
		environment.ambient_light_energy = ambient_energy
	if sky_material != null:
		sky_material.sky_top_color = sky_zenith_color
		sky_material.sky_horizon_color = sky_horizon_color
		sky_material.ground_bottom_color = sky_ground_color
		sky_material.ground_horizon_color = sky_horizon_color
