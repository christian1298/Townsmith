extends RefCounted

## Reduced-motion-aware UI transitions (docs/102, docs/101).
##
## Every animated UI surface goes through this helper, so one setting owns the
## whole policy. `duration()` is the gate: it returns `0.0` when the player
## turned **Reduced motion** on and otherwise caps the request at
## `MAX_SECONDS` (150 ms), which keeps a transition subtle. Callers pass the
## returned span to the tween, never a raw one.
##
## The live flag comes from the same accessor the campaign intro, the
## settlement-follow weight, and the Mayor camera easing already use:
## `MenuSettings.ensure_reduced_motion_loaded()`. There is no autoload and no
## cached copy, so a setting change applies to the next transition.
##
## A zero span (reduced motion on, or a non-positive request) applies the final
## state in the calling frame and returns `null`, so no Tween exists at all.
## A live tween is cancellable through `cancel()`: it kills the tween and
## writes the final alpha/origin, so a control never stops at a partial alpha.
## Starting a second transition on the same control cancels the first.
##
## The helpers are static and take a `Control`; the caller decides which
## control and which span. Focus is deliberately not touched here: the caller
## must set focus before or immediately when it starts a transition.

const MenuSettings = preload("res://menu_settings.gd")

## Longest transition this helper will run. Anything longer is clamped, so a
## caller cannot reintroduce a slow full-screen animation by accident.
const MAX_SECONDS := 0.15
## Camera recall is a viewport move rather than a UI fade, so it gets its own
## slightly longer cap (~250 ms). It is still the same Reduced-motion gate and
## never runs through the 150 ms UI limit.
const CAMERA_MAX_SECONDS := 0.25
## Metadata keys keep the tween and its final state on the control itself.
## `cancel()` can therefore restore a clean state without a side table.
const META_TWEEN := "ui_motion_tween"
const META_TARGET_ALPHA := "ui_motion_target_alpha"
const META_ORIGIN := "ui_motion_origin"


## The span a transition may use. `0.0` means "apply instantly": reduced
## motion is on, or the request was zero/negative/non-finite.
static func duration(seconds: float) -> float:
	if MenuSettings.ensure_reduced_motion_loaded():
		return 0.0
	if not is_finite(seconds) or seconds <= 0.0:
		return 0.0
	return minf(seconds, MAX_SECONDS)


## Camera-recall span. `0.0` means "apply instantly": Reduced motion is on, or
## the request was zero/negative/non-finite. Otherwise it is capped at
## `CAMERA_MAX_SECONDS`, so a caller cannot turn a view recall into a slow pan.
static func camera_duration(seconds: float = CAMERA_MAX_SECONDS) -> float:
	if MenuSettings.ensure_reduced_motion_loaded():
		return 0.0
	if not is_finite(seconds) or seconds <= 0.0:
		return 0.0
	return minf(seconds, CAMERA_MAX_SECONDS)


## Fade a control in to alpha 1.0. Returns the live Tween, or null when the
## transition was instant (reduced motion) or the control is not in the tree.
static func fade_in(control: Control, seconds: float) -> Tween:
	if control == null:
		return null
	return _fade(control, 1.0, seconds)


## Fade a control out to alpha 0.0. Returns the live Tween, or null when the
## transition was instant (reduced motion) or the control is not in the tree.
static func fade_out(control: Control, seconds: float) -> Tween:
	if control == null:
		return null
	return _fade(control, 0.0, seconds)


## Fade in while sliding from `offset` back to the control's current position.
## Reduced motion writes alpha 1.0 and the resting position in one frame and
## returns null. The resting position is remembered on the control so a cancel
## mid-slide can restore it.
static func slide_in(control: Control, offset: Vector2, seconds: float) -> Tween:
	if control == null:
		return null
	var span := duration(seconds)
	if span <= 0.0 or not control.is_inside_tree():
		_settle(control, 1.0)
		if control.has_meta(META_ORIGIN):
			control.position = control.get_meta(META_ORIGIN)
		return null
	var tween := _begin(control)
	var origin := control.position
	control.set_meta(META_ORIGIN, origin)
	control.set_meta(META_TARGET_ALPHA, 1.0)
	control.modulate.a = 0.0
	control.position = origin + offset
	tween.set_parallel(true)
	tween.tween_property(control, "modulate:a", 1.0, span)
	tween.tween_property(control, "position", origin, span)
	_finish_when_done(tween, control, 1.0)
	return tween


## Kill a transition and leave the control at a clean final state. The default
## alpha is the transition's own target (1.0 for open, 0.0 for close); pass an
## explicit value to override. Safe to call with null or an already-finished
## tween.
static func cancel(tween, control: Control, final_alpha: float = -1.0) -> void:
	if tween is Tween and tween.is_valid():
		tween.kill()
	if control == null or not is_instance_valid(control):
		return
	var target := final_alpha
	if target < 0.0:
		target = float(_meta(control, META_TARGET_ALPHA, control.modulate.a))
	control.modulate.a = clampf(target, 0.0, 1.0)
	if control.has_meta(META_ORIGIN):
		control.position = control.get_meta(META_ORIGIN)
	if _meta(control, META_TWEEN) == tween and control.has_meta(META_TWEEN):
		control.remove_meta(META_TWEEN)


## Whether the control currently has a running transition. A control that was
## settled instantly has no tween and answers false.
static func is_active(control: Control) -> bool:
	if control == null or not is_instance_valid(control):
		return false
	var tween = _meta(control, META_TWEEN)
	return tween is Tween and tween.is_valid() and tween.is_running()


## `Object.get_meta` reports a missing key when the default is an explicit
## `null`; this wrapper keeps the fallback silent and typed.
static func _meta(control: Control, key: String, fallback = null):
	return control.get_meta(key) if control.has_meta(key) else fallback


static func _fade(control: Control, target_alpha: float, seconds: float) -> Tween:
	var span := duration(seconds)
	if span <= 0.0 or not control.is_inside_tree():
		_settle(control, target_alpha)
		return null
	var tween := _begin(control)
	control.set_meta(META_TARGET_ALPHA, target_alpha)
	control.modulate.a = 1.0 - target_alpha
	tween.tween_property(control, "modulate:a", target_alpha, span)
	_finish_when_done(tween, control, target_alpha)
	return tween


## Apply a final alpha with no tween, cancelling any transition in flight.
static func _settle(control: Control, alpha: float) -> void:
	var previous = _meta(control, META_TWEEN)
	if previous is Tween and previous.is_valid():
		previous.kill()
	control.modulate.a = clampf(alpha, 0.0, 1.0)
	control.set_meta(META_TARGET_ALPHA, control.modulate.a)
	if control.has_meta(META_TWEEN):
		control.remove_meta(META_TWEEN)


## Start a tween on `control`, cancelling the previous one so two transitions
## never fight over the same alpha.
static func _begin(control: Control) -> Tween:
	var previous = _meta(control, META_TWEEN)
	if previous is Tween and previous.is_valid():
		cancel(previous, control)
	var tween := control.create_tween()
	tween.set_trans(Tween.TRANS_SINE)
	tween.set_ease(Tween.EASE_OUT)
	# UI transitions keep running while the pause overlay pauses the tree.
	tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	control.set_meta(META_TWEEN, tween)
	return tween


## Snap the exact final values when the tween completes and drop the metadata.
## A killed tween does not emit `finished`; `cancel()` covers that path.
static func _finish_when_done(tween: Tween, control: Control, alpha: float) -> void:
	tween.finished.connect(
		_finish.bind(tween, control, alpha),
		CONNECT_ONE_SHOT
	)


static func _finish(tween: Tween, control: Control, alpha: float) -> void:
	if control == null or not is_instance_valid(control):
		return
	control.modulate.a = alpha
	if control.has_meta(META_ORIGIN):
		control.position = control.get_meta(META_ORIGIN)
	if _meta(control, META_TWEEN) == tween and control.has_meta(META_TWEEN):
		control.remove_meta(META_TWEEN)
