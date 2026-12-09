extends RefCounted

## Shared mouse-look mapping for the editor and world cameras (docs/86,
## docs/102 §2).
##
## Every camera that turns relative mouse motion into yaw/pitch goes through
## `look_delta`, so the persisted Settings values (`sensitivity`, `invert_y`)
## apply everywhere with one implementation:
##
##     var delta := CameraLook.look_delta(event.relative)
##     _yaw = wrapf(_yaw + delta.x, -PI, PI)
##     _pitch = clampf(_pitch + delta.y, -PITCH_LIMIT, PITCH_LIMIT)
##
## The result is radians: positive X turns right (yaw increases), positive Y
## looks up. `invert_y` flips only Y. `BASE_SENSITIVITY` is the old fixed
## editor constant, so a 1.0x setting reproduces the previous feel exactly.
##
## The live values come from `MenuSettings`, which sanitizes them to
## `0.25`..`3.0`. `safe_look_sensitivity` guarantees a positive divisor-free
## multiplier, so headless runs cannot divide by zero and no timer or display
## call is made here.

const MenuSettings = preload("res://menu_settings.gd")

## Radians per pixel at 1.0x. Matches the editor camera's former constant.
const BASE_SENSITIVITY := 0.0022


## Live multiplier (always in `SENSITIVITY_MIN`..`SENSITIVITY_MAX`).
static func sensitivity() -> float:
	return MenuSettings.safe_look_sensitivity()


## Live vertical-invert flag.
static func invert_y() -> bool:
	return MenuSettings.look_invert_y


## Relative mouse motion (pixels) to look radians. `Vector2.ZERO` input yields
## `Vector2.ZERO`, and a zero/NaN/inf setting falls back to the default.
static func look_delta(relative: Vector2) -> Vector2:
	var scale := sensitivity()
	var delta := Vector2(
		-relative.x * BASE_SENSITIVITY * scale,
		-relative.y * BASE_SENSITIVITY * scale
	)
	if MenuSettings.look_invert_y:
		delta.y = -delta.y
	return delta
