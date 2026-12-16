extends RefCounted

## Photo mode: a view-only state that hides the HUD and freezes the sim clock.
##
## Contract (docs/102 §4, docs/100 F-4y):
## - Entering saves every supplied HUD/overlay/outline visibility flag, hides
##   them, hides the developer performance HUD without changing its saved
##   preference, and freezes the simulation exactly like a pause (no auto
##   resume; the shell simply stops advancing its simulated delta).
## - The camera stays live; this module never pauses the tree, consumes camera
##   input, or moves the orbit. The shell refuses editing paths separately.
## - `[` / `]` adjust the field of view in 5° steps inside 20°..90° and `,` / `.`
##   adjust a ±15° integer pitch offset (tilt); the pad mirrors them on the
##   D-pad. The lens is a presentation write to the live camera's `fov` and
##   orbit pitch only: no simulation, save, or checksum effect, nothing
##   persisted, and both values are captured on entry and restored exactly on
##   exit. A small caption above the filter caption names the active lens
##   (EN/DE, own a11y label + polite live region) and is hidden at defaults.
## - A bottom-centre hint (`Photo mode · P to exit`) shows for 3 s, then fades
##   through `UiMotion` (instant under Reduced motion). The hint lives on its own
##   CanvasLayer below the pause overlay and is hidden again for every capture,
##   so it can never appear in a screenshot.
## - `F12` in this mode writes a viewport PNG under `user://screenshots/` with
##   a timestamped, never-overwriting name. The normal `F12` controls help is
##   untouched outside the mode.
## - A `Photos · N` counter shows the session capture count while the mode is
##   active; it is hidden for every capture, like the hint, so it can never
##   appear in a screenshot.
## - `G` cycles the colour filter (None, Warm, Cool, Sepia, Monochrome). The
##   look is one full-screen `ColorRect` with an inline shader over the rendered
##   frame: no external asset, no texture, no `Environment` mutation, and no
##   simulation, save, or checksum effect. A small caption names the active
##   filter (EN/DE, own a11y label + polite live region). The swap is instant, so
##   Reduced motion needs no branch. The filter resets to None on every entry
##   and is never persisted. The `Environment` is snapshotted on entry and
##   restored exactly on exit, so no look change can leak past photo mode.
## - `Z` / `X` (pad **LB** / **RB**) scrub the photo-only time of day in
##   one-hour steps around the 24-hour clock, wrapping at midnight. The scrub
##   stages the presentation clock on the day/night controller while the D-021
##   simulation clock, save data, and checksums stay frozen and untouched; it
##   works even when `[gameplay] day_night = false` pins noon. A localized
##   readout caption shows the time and hint (EN/DE, own a11y label + polite
##   live region), stays static so Reduced motion needs no branch, and is hidden
##   for captures exactly like the lens/filter captions. Exit restores the
##   normal day/night state, including after scene loads/cleanup.
## - Entry and exit each announce once through a zero-alpha polite live region.
##
## This module owns no input, no file naming policy beyond the slug and the
## timestamp, and no scene knowledge. The world scene supplies the controls and
## takes the screenshot; a headless run gets a small solid fallback image
## because the framebuffer is not readable there.

const UiMotion = preload("res://ui_motion.gd")

const HINT_SECONDS := 3.0
const HINT_FADE_SECONDS := 0.4
const SCREENSHOT_DIR := "user://screenshots"
const FALLBACK_WIDTH := 64
const FALLBACK_HEIGHT := 36
## Above the world HUD (85) and below the pause overlay (90).
const LAYER := 88
## `Control.accessibility_live` polite value (Godot 4.7 exposes the property but
## no named enum constants).
const A11Y_LIVE_POLITE := 1
const SPEEDS := [1.0, 2.0, 4.0]
const CITY_SLUG_MAX := 32
## Photo lens bounds. FOV is absolute and always on the 5° grid starting at
## FOV_MIN; tilt is a signed integer pitch offset added to the entry pitch.
## Both reset on entry and are restored on exit, so nothing is persisted.
const FOV_MIN := 20.0
const FOV_MAX := 90.0
const FOV_STEP := 5.0
const FOV_DEFAULT := 75.0
const TILT_MIN := -15.0
const TILT_MAX := 15.0
const TILT_STEP := 1.0
## Photo-only time-of-day scrub: one hour per tap, wrapping around midnight.
## Mirrors the fixed Z/X keys and pad LB/RB; nothing is persisted.
const TIME_STEP_HOURS := 1.0
const TIME_STEP := TIME_STEP_HOURS / 24.0
const TIME_NOON := 0.5
const A11Y_MAX := 120
## A never-overwrite name gets `-2`, `-3`, ... up to this many attempts, then
## the write fails instead of replacing anything.
const MAX_NAME_ATTEMPTS := 1000

## Colour filters. `G` cycles this order and every entry resets to `none`, so
## the list order *is* the contract the smoke pins. The look lives in one
## full-screen shader: `tint` multiplies, `saturation` mixes toward luma, and
## `contrast` pivots around 0.5. No texture, no external asset, no saved state.
const FILTERS := [
	{
		"id": "none", "key": "base.ui.photo.filter.none", "fallback": "None",
		"tint": Color(1.0, 1.0, 1.0), "saturation": 1.0, "contrast": 1.0,
	},
	{
		"id": "warm", "key": "base.ui.photo.filter.warm", "fallback": "Warm",
		"tint": Color(1.06, 1.0, 0.9), "saturation": 1.05, "contrast": 1.02,
	},
	{
		"id": "cool", "key": "base.ui.photo.filter.cool", "fallback": "Cool",
		"tint": Color(0.9, 0.98, 1.08), "saturation": 1.02, "contrast": 1.02,
	},
	{
		"id": "sepia", "key": "base.ui.photo.filter.sepia", "fallback": "Sepia",
		"tint": Color(1.12, 0.98, 0.8), "saturation": 0.28, "contrast": 1.06,
	},
	{
		"id": "mono", "key": "base.ui.photo.filter.mono", "fallback": "Monochrome",
		"tint": Color(1.0, 1.0, 1.0), "saturation": 0.0, "contrast": 1.08,
	},
]
## One screen-space pass over the rendered frame. `hint_screen_texture` is a
## back-buffer copy, so this must stay the first child of `_root`: the hint,
## caption, and live region draw on top of it.
const FILTER_SHADER := """shader_type canvas_item;
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform vec4 tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float saturation : hint_range(0.0, 2.0) = 1.0;
uniform float contrast : hint_range(0.0, 2.0) = 1.0;

void fragment() {
	vec3 rgb = texture(screen_texture, SCREEN_UV).rgb;
	float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
	rgb = mix(vec3(luma), rgb, saturation);
	rgb = (rgb - vec3(0.5)) * contrast + vec3(0.5);
	rgb *= tint.rgb;
	COLOR = vec4(clamp(rgb, vec3(0.0), vec3(1.0)), 1.0);
}
"""
## Environment fields a look could touch. Photographed on entry and restored
## exactly on exit so a filter can never leak past photo mode. `day_night.gd`
## owns ambient/background; the adjustment block is included because it is the
## other look knob any future filter might reach for.
const ENVIRONMENT_PROPERTIES := [
	"adjustment_enabled",
	"adjustment_brightness",
	"adjustment_contrast",
	"adjustment_saturation",
	"ambient_light_color",
	"ambient_light_energy",
	"background_color",
]

var _host: Node
var _i18n
var _active := false
## Simulation speed multiplier restored on exit. The shipped shell has no speed
## row yet; the field is still the single place photo mode would pause/resume a
## rate, so the round-trip is testable and no frame can silently lose it.
var _speed := 1.0
var _hud_items: Array = []
var _world_items: Array = []
var _transient_items: Array = []
var _hud_entries: Array = []
var _world_entries: Array = []
var _capture_entries: Array = []
var _perf_hud
var _perf_shown := false
var _root: CanvasLayer
var _hint: Label
var _a11y: Label
var _hint_elapsed := 0.0
var _capture_hint_hidden := true
var _announce_count := 0
var _filter_rect: ColorRect
var _filter_material: ShaderMaterial
var _filter_caption: Label
var _filter_index := 0
var _environment: Environment
var _env_entries: Array = []
var _camera: Camera3D
var _fov := FOV_DEFAULT
var _tilt := 0.0
var _lens_base_fov := FOV_DEFAULT
var _lens_base_pitch := 0.0
var _lens_caption: Label
var _time_caption: Label
var _time_controller
var _time_fraction := TIME_NOON
var _time_base_fraction := TIME_NOON
var _time_override_applied := false
var _count_label: Label
var _last_screenshot_path := ""
var _screenshot_count := 0


## Build the hint and live region. `hud_items` and `world_items` are any nodes
## with a `visible` property (Controls, CanvasLayers, MeshInstance3D). Both are
## recorded on entry, not here, so a second session restores the new state.
## `transient_items` are hidden only for a capture (toasts and the hint).
## `environment` is the live world `Environment`; it is snapshotted on entry and
## restored on exit so the filter (or any future look) cannot leak.
func setup(
	host: Node,
	i18n,
	hud_items: Array,
	world_items: Array = [],
	transient_items: Array = [],
	perf_hud = null,
	environment: Environment = null
) -> void:
	_host = host
	_i18n = i18n
	_hud_items = hud_items.duplicate()
	_world_items = world_items.duplicate()
	_transient_items = transient_items.duplicate()
	_perf_hud = perf_hud
	_environment = environment
	_root = CanvasLayer.new()
	_root.name = "PhotoMode"
	_root.layer = LAYER
	host.add_child(_root)

	# First child: the filter pass draws under everything else this module owns.
	_filter_rect = ColorRect.new()
	_filter_rect.name = "PhotoModeFilter"
	_filter_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_filter_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_filter_rect.focus_mode = Control.FOCUS_NONE
	_filter_rect.color = Color(1.0, 1.0, 1.0, 1.0)
	_filter_rect.visible = false
	var shader := Shader.new()
	shader.code = FILTER_SHADER
	_filter_material = ShaderMaterial.new()
	_filter_material.shader = shader
	_filter_rect.material = _filter_material
	_root.add_child(_filter_rect)

	_hint = Label.new()
	_hint.name = "PhotoModeHint"
	_hint.anchor_left = 0.5
	_hint.anchor_right = 0.5
	_hint.anchor_top = 1.0
	_hint.anchor_bottom = 1.0
	_hint.offset_left = -220.0
	_hint.offset_right = 220.0
	_hint.offset_top = -96.0
	_hint.offset_bottom = -60.0
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	_hint.add_theme_font_size_override("font_size", 16)
	_hint.add_theme_color_override("font_color", Color(0.92, 0.94, 0.98))
	_hint.add_theme_constant_override("outline_size", 5)
	_hint.add_theme_color_override("font_outline_color", Color(0.04, 0.06, 0.09, 0.9))
	_hint.visible = false
	_root.add_child(_hint)

	# Filter caption: names the active filter just above the hint. It is its own
	# polite live region, so a change is spoken without the entry/exit
	# announcement count moving. Static (no fade), so Reduced motion is moot.
	_filter_caption = Label.new()
	_filter_caption.name = "PhotoModeFilterCaption"
	_filter_caption.anchor_left = 0.5
	_filter_caption.anchor_right = 0.5
	_filter_caption.anchor_top = 1.0
	_filter_caption.anchor_bottom = 1.0
	_filter_caption.offset_left = -220.0
	_filter_caption.offset_right = 220.0
	_filter_caption.offset_top = -136.0
	_filter_caption.offset_bottom = -104.0
	_filter_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_filter_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_filter_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_filter_caption.focus_mode = Control.FOCUS_NONE
	_filter_caption.add_theme_font_size_override("font_size", 14)
	_filter_caption.add_theme_color_override("font_color", Color(0.96, 0.94, 0.86))
	_filter_caption.add_theme_constant_override("outline_size", 5)
	_filter_caption.add_theme_color_override(
		"font_outline_color", Color(0.04, 0.06, 0.09, 0.9)
	)
	_filter_caption.accessibility_live = A11Y_LIVE_POLITE
	_filter_caption.accessibility_name = _t(
		"base.ui.photo.filter.a11y", "Photo filter"
	)
	_filter_caption.accessibility_description = _t(
		"base.ui.photo.filter.a11y_desc",
		"Names the active photo-mode colour filter. Press G to cycle."
	)
	_filter_caption.visible = false
	_root.add_child(_filter_caption)

	# Lens caption: field of view and tilt, just above the filter caption. Only
	# visible while the lens is off its entry defaults, and its own polite live
	# region so an adjustment is spoken without moving the filter caption.
	_lens_caption = Label.new()
	_lens_caption.name = "PhotoModeLensCaption"
	_lens_caption.anchor_left = 0.5
	_lens_caption.anchor_right = 0.5
	_lens_caption.anchor_top = 1.0
	_lens_caption.anchor_bottom = 1.0
	_lens_caption.offset_left = -240.0
	_lens_caption.offset_right = 240.0
	_lens_caption.offset_top = -176.0
	_lens_caption.offset_bottom = -144.0
	_lens_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lens_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_lens_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lens_caption.focus_mode = Control.FOCUS_NONE
	_lens_caption.add_theme_font_size_override("font_size", 14)
	_lens_caption.add_theme_color_override("font_color", Color(0.94, 0.96, 0.9))
	_lens_caption.add_theme_constant_override("outline_size", 5)
	_lens_caption.add_theme_color_override(
		"font_outline_color", Color(0.04, 0.06, 0.09, 0.9)
	)
	_lens_caption.accessibility_live = A11Y_LIVE_POLITE
	_lens_caption.accessibility_name = _t("base.ui.photo.lens.a11y", "Photo lens")
	_lens_caption.accessibility_description = _t(
		"base.ui.photo.lens.a11y_desc",
		"Names the photo-mode field of view and tilt. Bracket keys change FOV; comma and period tilt."
	)
	_lens_caption.visible = false
	_root.add_child(_lens_caption)

	# Time-of-day readout: names the photo-only clock and the scrub hint just
	# above the lens caption. Static (no fade), so Reduced motion needs no
	# branch, and its own polite live region like the filter/lens captions.
	_time_caption = Label.new()
	_time_caption.name = "PhotoModeTimeCaption"
	_time_caption.anchor_left = 0.5
	_time_caption.anchor_right = 0.5
	_time_caption.anchor_top = 1.0
	_time_caption.anchor_bottom = 1.0
	_time_caption.offset_left = -260.0
	_time_caption.offset_right = 260.0
	_time_caption.offset_top = -216.0
	_time_caption.offset_bottom = -184.0
	_time_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_time_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_time_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time_caption.focus_mode = Control.FOCUS_NONE
	_time_caption.add_theme_font_size_override("font_size", 14)
	_time_caption.add_theme_color_override("font_color", Color(0.9, 0.95, 1.0))
	_time_caption.add_theme_constant_override("outline_size", 5)
	_time_caption.add_theme_color_override(
		"font_outline_color", Color(0.04, 0.06, 0.09, 0.9)
	)
	_time_caption.accessibility_live = A11Y_LIVE_POLITE
	_time_caption.accessibility_name = _bounded(
		_t("base.ui.photo.time.a11y", "Photo time of day")
	)
	_time_caption.accessibility_description = _bounded(
		_t(
			"base.ui.photo.time.a11y_desc",
			"Names the photo-mode time of day. Z and X or LB and RB scrub it."
		)
	)
	_time_caption.visible = false
	_root.add_child(_time_caption)
	# Session capture counter. Its own label, hidden for every capture, so it
	# can never appear in a screenshot.
	_count_label = Label.new()
	_count_label.name = "PhotoModeCount"
	_count_label.anchor_left = 0.5
	_count_label.anchor_right = 0.5
	_count_label.anchor_top = 1.0
	_count_label.anchor_bottom = 1.0
	_count_label.offset_left = -220.0
	_count_label.offset_right = 220.0
	_count_label.offset_top = -176.0
	_count_label.offset_bottom = -144.0
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_count_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_count_label.focus_mode = Control.FOCUS_NONE
	_count_label.add_theme_font_size_override("font_size", 14)
	_count_label.add_theme_color_override("font_color", Color(0.82, 0.88, 0.96))
	_count_label.add_theme_constant_override("outline_size", 5)
	_count_label.add_theme_color_override(
		"font_outline_color", Color(0.04, 0.06, 0.09, 0.9)
	)
	_count_label.visible = false
	_root.add_child(_count_label)

	# Zero-alpha polite live region: present in the accessibility tree, absent
	# from the rendered frame, pointer input, focus order, and screenshots.
	_a11y = Label.new()
	_a11y.name = "PhotoModeA11y"
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_name = _t("base.ui.photo.a11y", "Photo mode")
	_a11y.accessibility_description = _t(
		"base.ui.photo.a11y_desc", "Photo mode announcements"
	)
	_root.add_child(_a11y)


func is_active() -> bool:
	return _active


## Replace the 3D surfaces hidden while the mode is active. The world scene
## creates the ghost/selection/outline after `_setup_ui`, so it supplies these
## once setup is complete.
func set_world_items(items: Array) -> void:
	_world_items = items.duplicate()


## Editing is refused by the shell while this is true. The module never edits.
func editing_blocked() -> bool:
	return _active


## The simulation multiplier for one frame. Zero while active, otherwise the
## remembered rate. A default of 1.0 keeps a run without photo mode identical.
func scaled_delta(delta: float) -> float:
	if _active or not is_finite(delta) or delta <= 0.0:
		return 0.0
	return delta * _speed


func set_speed(value: float) -> bool:
	for allowed in SPEEDS:
		if absf(value - float(allowed)) < 0.0001:
			_speed = float(allowed)
			return true
	return false


func speed() -> float:
	return _speed


## --- Colour filters -------------------------------------------------------
## Presentation only: a full-screen shader over the rendered frame. Nothing
## here reads or writes simulation state, saves, or a checksum.

func filter_count() -> int:
	return FILTERS.size()


func filter_index() -> int:
	return _filter_index


func filter_id() -> String:
	return str(FILTERS[clampi(_filter_index, 0, FILTERS.size() - 1)]["id"])


## `Filter · Warm` (EN) / `Filter · Warm` (DE) for the active filter. Empty on
## None, because the caption is hidden there.
func filter_caption_text() -> String:
	if _filter_caption == null or filter_id() == "none":
		return ""
	return _filter_caption.text


func filter_caption_visible() -> bool:
	return _filter_caption != null and _filter_caption.visible


## Always 0: the swap is a uniform write, never a tween, so Reduced motion has
## nothing to shorten. Exposed so the smoke can pin "instant" instead of
## trusting a comment.
func filter_fade_seconds() -> float:
	return 0.0


## Advance none -> warm -> cool -> sepia -> mono -> none. Returns the new id.
## Instant by construction; the caption region announces the new name politely.
func cycle_filter() -> String:
	return _set_filter((_filter_index + 1) % FILTERS.size(), true)

## Select a filter by index. Out-of-range values clamp, so a stale caller can
## never desynchronise the shader from the caption. Returns true when the look
## changed.
func set_filter(index: int) -> bool:
	var clamped := clampi(index, 0, FILTERS.size() - 1)
	var changed := clamped != _filter_index
	_apply_filter(clamped, true)
	return changed


## The Environment fields a look could touch, as they are right now. The smoke
## compares this before entry with the value after exit.
func environment_snapshot() -> Dictionary:
	var state := {}
	if _environment == null or not is_instance_valid(_environment):
		return state
	for property in ENVIRONMENT_PROPERTIES:
		state[property] = _environment.get(property)
	return state


func _set_filter(index: int, announce: bool) -> String:
	_apply_filter(index, announce)
	return filter_id()


func _apply_filter(index: int, announce: bool) -> void:
	_filter_index = clampi(index, 0, FILTERS.size() - 1)
	var spec: Dictionary = FILTERS[_filter_index]
	if _filter_material != null:
		_filter_material.set_shader_parameter("tint", spec["tint"])
		_filter_material.set_shader_parameter("saturation", float(spec["saturation"]))
		_filter_material.set_shader_parameter("contrast", float(spec["contrast"]))
	if _filter_caption != null:
		var filter_name := _t(str(spec["key"]), str(spec["fallback"]))
		_filter_caption.text = _t(
			"base.ui.photo.filter.caption", "Filter · {name}", {"name": filter_name}
		)
	# The caption is its own polite live region: changing its text is the
	# announcement, so `_announce_count` (entry/exit only) stays untouched.
	if announce and _filter_caption != null and _active:
		_filter_caption.accessibility_description = _filter_caption.text
	_apply_filter_visuals(_active and filter_id() != "none")


## Show or hide the pass and the caption together. A hidden pass costs no draw
## call at all, so None is exactly the pre-filter frame.
func _apply_filter_visuals(shown: bool) -> void:
	if _filter_rect != null:
		_filter_rect.visible = shown
	if _filter_caption != null:
		_filter_caption.visible = shown


func _capture_environment() -> void:
	_env_entries.clear()
	if _environment == null or not is_instance_valid(_environment):
		return
	for property in ENVIRONMENT_PROPERTIES:
		_env_entries.append({"property": property, "value": _environment.get(property)})


## Write back only the fields that actually drifted, so the common case costs
## zero render-state churn but an exact restore is still guaranteed.
func _restore_environment() -> void:
	if _environment == null or not is_instance_valid(_environment):
		_env_entries.clear()
		return
	for entry in _env_entries:
		var property := str(entry["property"])
		if _environment.get(property) != entry["value"]:
			_environment.set(property, entry["value"])
	_env_entries.clear()


## --- Photo time-of-day scrub ----------------------------------------------
## Presentation only: stages a time fraction on the day/night controller for
## the active photo session. The D-021 simulation clock, save data, and core
## checksums are never read or written; exit clears the override.

## Give the module the day/night controller whose presentation clock to stage.
## Passing null is legal: the readout still tracks and wraps, only the visible
## sky/sun write is skipped.
func set_time_controller(controller) -> void:
	_time_controller = controller


func time_fraction() -> float:
	return _time_fraction


func time_base_fraction() -> float:
	return _time_base_fraction


func time_dirty() -> bool:
	return not is_equal_approx(_time_fraction, _time_base_fraction)


## Always 0: the readout is static text, never a tween, so Reduced motion has
## nothing to shorten. Exposed so the smoke can pin "instant".
func time_fade_seconds() -> float:
	return 0.0


## Wrap any fraction into [0, 1); non-finite input falls back to noon instead
## of poisoning the sky.
static func wrap_fraction(fraction: float) -> float:
	if not is_finite(fraction):
		return TIME_NOON
	return fposmod(fraction, 1.0)


## `HH:MM` on the 24-hour clock for the current photo fraction. Whole-hour
## steps land on exact hours; other values round to the nearest minute.
func time_text() -> String:
	var total_minutes := int(round(wrap_fraction(_time_fraction) * 24.0 * 60.0)) % (24 * 60)
	return "%02d:%02d" % [total_minutes / 60, total_minutes % 60]


## `Time · 12:00 · Z/X or LB/RB scrub` while active, empty when hidden.
func time_caption_text() -> String:
	if _time_caption == null or not _time_caption.visible:
		return ""
	return _time_caption.text


func time_caption_visible() -> bool:
	return _time_caption != null and _time_caption.visible


func time_caption_node() -> Label:
	return _time_caption


## Move the photo-only clock by whole-hour `steps` (negative = earlier),
## wrapping around midnight. Returns the new fraction. Zero is a no-op.
func adjust_time(steps: int) -> float:
	if steps == 0:
		return _time_fraction
	set_time_fraction(_time_fraction + float(steps) * TIME_STEP)
	return _time_fraction


## Set the photo-only time fraction, wrapping into [0, 1). Returns true when
## the value changed. Staging the day/night presentation is skipped unless
## active; nothing persists.
func set_time_fraction(fraction: float) -> bool:
	var next := wrap_fraction(fraction)
	var changed := not is_equal_approx(next, _time_fraction)
	_time_fraction = next
	if _active:
		_apply_time()
	return changed


func _capture_time() -> void:
	_time_base_fraction = TIME_NOON
	if _time_controller != null and is_instance_valid(_time_controller):
		var current = _time_controller.get("day_fraction")
		if current != null:
			_time_base_fraction = wrap_fraction(float(current))
	_time_fraction = _time_base_fraction
	_time_override_applied = false


func _apply_time() -> void:
	_time_override_applied = true
	if _time_controller != null and is_instance_valid(_time_controller) \
			and _time_controller.has_method("apply_override"):
		_time_controller.apply_override(_time_fraction)
	_update_time_caption()


func _restore_time() -> void:
	if _time_override_applied and _time_controller != null \
			and is_instance_valid(_time_controller) \
			and _time_controller.has_method("restore_override"):
		_time_controller.restore_override()
	_time_override_applied = false
	_time_fraction = TIME_NOON
	_time_base_fraction = TIME_NOON


func _update_time_caption() -> void:
	if _time_caption == null:
		return
	var shown := _active
	_time_caption.text = _t(
		"base.ui.photo.time.caption",
		"Time · {time} · Z/X or LB/RB scrub",
		{"time": time_text()}
	)
	_time_caption.visible = shown
	if shown:
		_time_caption.accessibility_name = _bounded(
			_t("base.ui.photo.time.a11y", "Photo time of day")
		)
		_time_caption.accessibility_description = _bounded(_time_caption.text)


func _bounded(text: String) -> String:
	if text.length() <= A11Y_MAX:
		return text
	return text.substr(0, A11Y_MAX)


## --- Lens (field of view + tilt) ------------------------------------------
## Presentation only: two writes to the live camera, `fov` and the orbit pitch,
## captured on entry and put back on exit. Nothing here reads or writes
## simulation state, saves, or a checksum.

## The camera whose lens the mode borrows. Null is legal: the values still
## track and the caption still works, only the camera write is skipped.
func set_lens_camera(camera: Camera3D) -> void:
	_camera = camera


func fov() -> float:
	return _fov


func tilt() -> float:
	return _tilt


## Nearest point on the 20..90 step-5 grid. Non-finite input lands on FOV_MAX
## instead of poisoning the camera; out-of-range values clamp to the ends.
static func clamp_fov(degrees: float) -> float:
	if not is_finite(degrees):
		return FOV_MAX
	var steps := roundf((degrees - FOV_MIN) / FOV_STEP)
	return clampf(FOV_MIN + steps * FOV_STEP, FOV_MIN, FOV_MAX)


## Whole degrees inside -15..+15. Tilt is an offset, so non-finite input lands
## on the neutral 0 rather than a bound.
static func clamp_tilt(degrees: float) -> float:
	if not is_finite(degrees):
		return 0.0
	return clampf(roundf(degrees), TILT_MIN, TILT_MAX)


## `+5`, `-5`, `0` for the caption. ASCII sign so the value round-trips through
## `str`/`int` without a locale-specific glyph.
static func tilt_label(degrees: float) -> String:
	var whole := int(round(degrees))
	return ("+%d" % whole) if whole > 0 else ("%d" % whole)


## Absolute field of view. Always lands on the grid, so the smoke can pin one
## step per key press. Returns true when the applied value changed.
func set_fov(degrees: float) -> bool:
	var next := clamp_fov(degrees)
	var changed := not is_equal_approx(next, _fov)
	_fov = next
	_apply_lens()
	return changed


## Absolute tilt offset in whole degrees. Returns true when it changed.
func set_tilt(degrees: float) -> bool:
	var next := clamp_tilt(degrees)
	var changed := not is_equal_approx(next, _tilt)
	_tilt = next
	_apply_lens()
	return changed


## Move the field of view by `steps` 5° increments and return the new value.
## A zero step is a no-op, so a released key or a stale pad event is silent.
func adjust_fov(steps: int) -> float:
	if steps == 0:
		return _fov
	set_fov(_fov + float(steps) * FOV_STEP)
	return _fov


## Move the tilt by `steps` whole degrees and return the new value.
func adjust_tilt(steps: int) -> float:
	if steps == 0:
		return _tilt
	set_tilt(_tilt + float(steps) * TILT_STEP)
	return _tilt


## `Lens · FOV 45° · Tilt +5°` while the lens is off its entry defaults, empty
## at defaults (the caption is hidden there, mirroring the filter caption).
func lens_caption_text() -> String:
	if _lens_caption == null or not lens_caption_visible():
		return ""
	return _lens_caption.text


func lens_caption_visible() -> bool:
	return _lens_caption != null and _lens_caption.visible


## True while the lens differs from the values captured on entry. The caption
## uses this, and so does the smoke: a fresh entry is always clean.
func lens_dirty() -> bool:
	return not is_equal_approx(_fov, clamp_fov(_lens_base_fov)) \
		or not is_equal_approx(_tilt, 0.0)


## Snapshot the camera lens before the first write. A camera that never
## supplied a pitch (plain `Camera3D`) bottoms out at 0 and restores to 0.
func _capture_lens() -> void:
	_lens_base_fov = FOV_DEFAULT
	_lens_base_pitch = 0.0
	if _camera != null and is_instance_valid(_camera):
		_lens_base_fov = _camera.fov
		_lens_base_pitch = _read_camera_pitch()
	_fov = clamp_fov(_lens_base_fov)
	_tilt = 0.0


## Put the exact pre-entry lens back, including a value the grid would clamp
## (a hand-set 100° FOV enters at 90 and still exits at 100).
func _restore_lens() -> void:
	if _camera == null or not is_instance_valid(_camera):
		return
	_camera.fov = _lens_base_fov
	_write_camera_pitch(_lens_base_pitch)


func _apply_lens() -> void:
	if not _active:
		return
	if _camera != null and is_instance_valid(_camera):
		_camera.fov = _fov
		_write_camera_pitch(_lens_base_pitch + _tilt)
	_update_lens_caption()


func _update_lens_caption() -> void:
	if _lens_caption == null:
		return
	var shown := _active and lens_dirty()
	_lens_caption.text = _t(
		"base.ui.photo.lens.caption",
		"Lens · FOV {fov}° · Tilt {tilt}°",
		{"fov": "%d" % int(round(_fov)), "tilt": tilt_label(_tilt)}
	)
	_lens_caption.visible = shown
	# Changing the caption text is the announcement; the entry/exit live region
	# count is untouched, exactly like the filter caption.
	if shown:
		_lens_caption.accessibility_description = _lens_caption.text


## Orbit pitch in degrees. `mayor_camera.gd` owns a `pitch_deg` pair with
## `refresh()`; any other camera is read and written through `rotation.x`.
func _read_camera_pitch() -> float:
	if _camera == null or not is_instance_valid(_camera):
		return 0.0
	var value = _camera.get("pitch_deg")
	if value != null:
		return float(value)
	return -rad_to_deg(_camera.rotation.x)


func _write_camera_pitch(degrees: float) -> void:
	if _camera == null or not is_instance_valid(_camera):
		return
	if _camera.get("pitch_deg") != null:
		_camera.set("pitch_deg", degrees)
		if _camera.has_method("refresh"):
			_camera.call("refresh")
		return
	_camera.rotation.x = -deg_to_rad(degrees)


func enter() -> bool:
	if _active:
		return false
	_hud_entries = _record(_hud_items)
	_world_entries = _record(_world_items)
	for entry in _hud_entries:
		(entry["item"] as Node).visible = false
	for entry in _world_entries:
		(entry["item"] as Node).visible = false
	_perf_shown = _perf_hud != null and bool(_perf_hud.is_shown())
	if _perf_hud != null:
		_perf_hud.hide_hud(false)
	_active = true
	# No persistence: every entry starts on None with a clean Environment guard
	# and the lens at the camera's own field of view with zero tilt.
	_capture_environment()
	_apply_filter(0, false)
	_capture_lens()
	_apply_lens()
	_capture_time()
	_update_time_caption()
	_hint.text = _t("base.ui.photo.hint", "Photo mode · P to exit")
	_hint.text = _t("base.ui.photo.hint", "Photo mode · P to exit · L gallery")
	_hint.modulate.a = 1.0
	_hint.visible = true
	_hint_elapsed = 0.0
	_apply_count()
	if _count_label != null:
		_count_label.visible = true
	_announce("base.ui.photo.enter", "Photo mode on")
	return true


func exit() -> bool:
	if not _active:
		return false
	for entry in _hud_entries:
		var item = entry["item"]
		if item != null and is_instance_valid(item):
			(item as Node).visible = bool(entry["visible"])
	for entry in _world_entries:
		var item = entry["item"]
		if item != null and is_instance_valid(item):
			(item as Node).visible = bool(entry["visible"])
	if _perf_hud != null:
		if _perf_shown:
			_perf_hud.show_hud(false)
		else:
			_perf_hud.hide_hud(false)
	_hud_entries.clear()
	_world_entries.clear()
	# Drop the look and put the Environment/day-night sky back exactly as it
	# was on entry. The photo time override is cleared before the snapshot
	# restore so the pinned/live day/night state wins.
	_apply_filter_visuals(false)
	_filter_index = 0
	if _filter_caption != null:
		_filter_caption.visible = false
	_restore_time()
	if _time_caption != null:
		_time_caption.visible = false
	_restore_environment()
	# The lens is a borrow: hand the camera back exactly as it arrived.
	_restore_lens()
	_fov = FOV_DEFAULT
	_tilt = 0.0
	if _lens_caption != null:
		_lens_caption.visible = false
	_hint_elapsed = 0.0
	_hint.modulate.a = 0.0
	_hint.visible = false
	if _count_label != null:
		_count_label.visible = false
	_active = false
	_announce("base.ui.photo.exit", "Photo mode off")
	return true


func toggle() -> bool:
	if _active:
		return not exit()
	return enter()


## Hint lifetime. Held for HINT_SECONDS, then faded through the shared Reduced
## motion gate. A zero fade span (Reduced motion on) hides it immediately.
func tick(delta: float) -> void:
	if not _active or _hint == null or not _hint.visible:
		return
	_hint_elapsed += maxf(0.0, delta)
	var fade := UiMotion.duration(HINT_FADE_SECONDS)
	if _hint_elapsed <= HINT_SECONDS:
		_hint.modulate.a = 1.0
		return
	if fade <= 0.0 or _hint_elapsed >= HINT_SECONDS + fade:
		_hint.modulate.a = 0.0
		_hint.visible = false
		return
	_hint.modulate.a = clampf(
		1.0 - (_hint_elapsed - HINT_SECONDS) / fade, 0.0, 1.0
	)


func hint_visible() -> bool:
	return _hint != null and _hint.visible


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func hint_alpha() -> float:
	return _hint.modulate.a if _hint != null else 0.0


## True while a capture has the hint (and every transient overlay) hidden.
func hint_hidden_for_capture() -> bool:
	return _capture_hint_hidden


## `Photos · 3` (EN) / `Fotos · 3` (DE) for the session capture count.
func count_text() -> String:
	return _count_label.text if _count_label != null else ""


func count_visible() -> bool:
	return _count_label != null and _count_label.visible


func _apply_count() -> void:
	if _count_label == null:
		return
	_count_label.text = _t(
		"base.ui.photo.count", "Photos · {count}", {"count": _screenshot_count}
	)
	_count_label.accessibility_name = _count_label.text


## Hide the hint and every capture-transient control, remembering their flags.
## The caller captures the viewport on a later frame, then calls `end_capture`.
func begin_capture() -> void:
	_capture_entries = _record(_transient_items)
	for entry in _capture_entries:
		(entry["item"] as Node).visible = false
	_capture_entries.append({"item": _hint, "visible": _hint.visible})
	_hint.visible = false
	# The counter is HUD, not photo: hide and restore it with the hint.
	if _count_label != null:
		_capture_entries.append(
			{"item": _count_label, "visible": _count_label.visible}
		)
		_count_label.visible = false
	# The caption names the filter but is not part of the picture; the filter
	# pass itself stays on, so the captured frame keeps the look.
	if _filter_caption != null:
		_capture_entries.append(
			{"item": _filter_caption, "visible": _filter_caption.visible}
		)
		_filter_caption.visible = false
	# Same rule for the lens caption: names the lens, never in the frame.
	if _lens_caption != null:
		_capture_entries.append(
			{"item": _lens_caption, "visible": _lens_caption.visible}
		)
		_lens_caption.visible = false
	# And the time readout: HUD text only, never in the captured frame.
	if _time_caption != null:
		_capture_entries.append(
			{"item": _time_caption, "visible": _time_caption.visible}
		)
		_time_caption.visible = false
	_capture_hint_hidden = not _hint.visible


func end_capture() -> void:
	for entry in _capture_entries:
		var item = entry["item"]
		if item != null and is_instance_valid(item):
			(item as Node).visible = bool(entry["visible"])
	_capture_entries.clear()


## `<city>-<day>-<tick>-<YYYYMMDD>-<HHMMSS>.png` under `user://screenshots/`.
## The slug is bounded, lowercased, and contains no path separator, so a save
## name can never escape the screenshot directory. The timestamp keeps two
## shots of one tick apart; `free_path` is the last word on collisions.
func screenshot_path(city_name: String, day: int, tick: int) -> String:
	var slug := city_slug(city_name)
	return SCREENSHOT_DIR.path_join(
		"%s-%d-%d-%s.png" % [slug, maxi(day, 0), maxi(tick, 0), _stamp()]
	)


static func _stamp() -> String:
	var now := Time.get_datetime_dict_from_system()
	return "%04d%02d%02d-%02d%02d%02d" % [
		int(now.get("year", 0)), int(now.get("month", 0)), int(now.get("day", 0)),
		int(now.get("hour", 0)), int(now.get("minute", 0)),
		int(now.get("second", 0)),
	]


## First free name for `path`: the path itself when nothing is there, else
## `-2`, `-3`, ... up to `MAX_NAME_ATTEMPTS`. An empty string means every
## candidate was taken, and the caller must not write.
static func free_path(path: String) -> String:
	if path.is_empty():
		return ""
	if not FileAccess.file_exists(path):
		return path
	var base := path.get_basename()
	for index in range(2, MAX_NAME_ATTEMPTS + 1):
		var candidate := "%s-%d.png" % [base, index]
		if not FileAccess.file_exists(candidate):
			return candidate
	return ""


static func city_slug(city_name: String) -> String:
	var lower := city_name.strip_edges().to_lower()
	var out := ""
	var last_dash := false
	for index in lower.length():
		var code := lower.unicode_at(index)
		var is_digit := code >= 48 and code <= 57
		var is_lower := code >= 97 and code <= 122
		if is_digit or is_lower:
			out += lower[index]
			last_dash = false
		elif not last_dash and not out.is_empty():
			out += "-"
			last_dash = true
		if out.length() >= CITY_SLUG_MAX:
			break
	out = out.trim_suffix("-")
	return out if not out.is_empty() else "city"


## Create the directory, write a temp PNG, then rename atomically. The target
## is always a free name, so an existing photo is never replaced. A failed
## write leaves no partial `.png` behind and returns false.
func write_screenshot(path: String, image: Image) -> bool:
	if image == null or image.is_empty() or path.is_empty():
		return false
	var target := free_path(path)
	if target.is_empty():
		return false
	var directory := target.get_base_dir()
	if not directory.is_empty():
		DirAccess.make_dir_recursive_absolute(directory)
	var temp := target + ".tmp"
	var uri := ProjectSettings.globalize_path(target)
	var temp_uri := ProjectSettings.globalize_path(temp)
	if image.save_png(temp_uri) != OK:
		return false
	if DirAccess.rename_absolute(temp_uri, uri) != OK:
		DirAccess.remove_absolute(temp_uri)
		return false
	_last_screenshot_path = target
	_screenshot_count += 1
	_apply_count()
	return true


## A headless build cannot read the framebuffer. The world shell uses this for
## the nonzero-byte contract and the smoke; a headed run always prefers the
## real viewport image.
static func fallback_image() -> Image:
	var image := Image.create(
		FALLBACK_WIDTH, FALLBACK_HEIGHT, false, Image.FORMAT_RGBA8
	)
	image.fill(Color(0.07, 0.09, 0.13, 1.0))
	return image


func last_screenshot_path() -> String:
	return _last_screenshot_path


func screenshot_count() -> int:
	return _screenshot_count


func announce_count() -> int:
	return _announce_count


func live_region() -> Label:
	return _a11y


## Half of the smoke contract in one place.
func snapshot() -> Dictionary:
	return {
		"active": _active,
		"speed": _speed,
		"hint_visible": hint_visible(),
		"hint_text": hint_text(),
		"hint_alpha": hint_alpha(),
		"announce_count": _announce_count,
		"screenshot_path": _last_screenshot_path,
		"screenshot_count": _screenshot_count,
		"count_text": count_text(),
		"count_visible": count_visible(),
		"perf_shown": _perf_shown,
		"capture_hint_hidden": _capture_hint_hidden,
		"filter": filter_id(),
		"filter_index": _filter_index,
		"filter_caption": filter_caption_text(),
		"filter_fade": filter_fade_seconds(),
		"fov": _fov,
		"tilt": _tilt,
		"lens_caption": lens_caption_text(),
		"lens_base_fov": _lens_base_fov,
		"lens_base_pitch": _lens_base_pitch,
		"time_fraction": _time_fraction,
		"time_base_fraction": _time_base_fraction,
		"time_text": time_text(),
		"time_caption": time_caption_text(),
		"time_caption_visible": time_caption_visible(),
		"time_fade": time_fade_seconds(),
		"environment": environment_snapshot(),
	}


func _record(items: Array) -> Array:
	var entries: Array = []
	for item in items:
		if item == null or not is_instance_valid(item):
			continue
		entries.append({"item": item, "visible": bool((item as Node).visible)})
	return entries


func _announce(key: String, fallback: String) -> void:
	if _a11y == null:
		return
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_a11y.text = _t(key, fallback)
	_announce_count += 1


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n == null:
		return fallback if params.is_empty() else fallback.format(params)
	var value := str(_i18n.t(key, params))
	if value.is_empty() or value == "!%s!" % key:
		return fallback if params.is_empty() else fallback.format(params)
	return value
