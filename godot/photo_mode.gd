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
## - The overlay carries a focusable **Copy** / **Export TSV** pair for the
##   modeled settings (fixed row order, localized header, `—` plus Missing
##   reasons, atomic `user://exports/photo_mode.tsv`, 1,024-row / 1 MiB caps).
##   The ring is `Copy → Export`: `Tab`/`Shift+Tab` or `Left`/`Right` (while the
##   pair owns focus) wrap it, `Enter`/`Space`/pad A activate, and `Ctrl+C`
##   copies. Neither action changes the camera, filter, time, capture counter,
##   save, or a screenshot, and both are hidden for every capture.
## - Entry and exit each announce once through a zero-alpha polite live region.
##
## This module owns no input, no file naming policy beyond the slug and the
## timestamp, and no scene knowledge. The world scene supplies the controls and
## takes the screenshot; a headless run gets a small solid fallback image
## because the framebuffer is not readable there.

const UiMotion = preload("res://ui_motion.gd")
const Design = preload("res://ui_theme.gd")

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
## Read-only Copy / Export TSV of the photo-mode settings. Rows come from the
## fixed `_export_model` order, never from focus or the visible captions.
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "photo_mode.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_DASH := "—"
const A11Y_STATUS_MAX := 160
const A11Y_DESC_MAX := 240
## Focus ring for the two export actions. Tab / Shift+Tab and Left/Right
## (while an action owns focus) wrap inside the pair; pointer clicks focus too.
const ACTION_RING: Array[String] = ["copy", "export"]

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
var _export_actions: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status_label: Label
var _status_text := ""
var _focus_area := "copy"
var _clipboard_writer: Callable
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_copy_result: Dictionary = {}
var _last_exported_text := ""
var _last_export_path := ""
var _last_export_result: Dictionary = {}


## Re-resolve recorded theme roles after a live Dark/Light/High contrast switch.
func apply_theme() -> void:
	if _root != null:
		Design.replay_roles(_root)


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
	var tree := host.get_tree()
	if tree != null and not tree.root.theme_changed.is_connected(apply_theme):
		tree.root.theme_changed.connect(apply_theme)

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

	# Read-only Copy / Export TSV actions for the modeled photo-mode settings.
	# They join the overlay like the captions and are hidden for every capture,
	# so neither the buttons nor the status line can appear in a screenshot.
	_export_actions = HBoxContainer.new()
	_export_actions.name = "PhotoModeExportActions"
	_export_actions.anchor_left = 0.0
	_export_actions.anchor_right = 0.0
	_export_actions.anchor_top = 1.0
	_export_actions.anchor_bottom = 1.0
	_export_actions.offset_left = 16.0
	_export_actions.offset_right = 336.0
	_export_actions.offset_top = -96.0
	_export_actions.offset_bottom = -56.0
	_export_actions.add_theme_constant_override("separation", 8)
	_export_actions.visible = false
	_root.add_child(_export_actions)
	_copy_button = _make_export_button(
		"PhotoModeCopy", "base.ui.photo.export.copy", "Copy",
		"base.ui.photo.export.copy_a11y", "Copy photo mode settings",
		"base.ui.photo.export.copy_a11y_desc",
		"Copies the current photo-mode settings as TSV. Never changes the view or saves a photo."
	)
	_copy_button.pressed.connect(copy_settings)
	_export_actions.add_child(_copy_button)
	_export_button = _make_export_button(
		"PhotoModeExport", "base.ui.photo.export.export", "Export TSV",
		"base.ui.photo.export.export_a11y", "Export photo mode settings",
		"base.ui.photo.export.export_a11y_desc",
		"Exports the current photo-mode settings as a TSV file. Never changes the view or saves a photo."
	)
	_export_button.pressed.connect(export_settings)
	_export_actions.add_child(_export_button)
	# The pair is the whole ring; Tab/arrow navigation wraps inside it.
	_copy_button.focus_neighbor_left = _export_button.get_path()
	_copy_button.focus_neighbor_right = _export_button.get_path()
	_export_button.focus_neighbor_left = _copy_button.get_path()
	_export_button.focus_neighbor_right = _copy_button.get_path()
	_copy_button.focus_entered.connect(_on_copy_focus_entered)
	_export_button.focus_entered.connect(_on_export_focus_entered)
	_status_label = Label.new()
	_status_label.name = "PhotoModeExportStatus"
	_status_label.anchor_left = 0.0
	_status_label.anchor_right = 0.0
	_status_label.anchor_top = 1.0
	_status_label.anchor_bottom = 1.0
	_status_label.offset_left = 16.0
	_status_label.offset_right = 520.0
	_status_label.offset_top = -128.0
	_status_label.offset_bottom = -104.0
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_label.focus_mode = Control.FOCUS_NONE
	_status_label.add_theme_font_size_override("font_size", 12)
	_status_label.add_theme_color_override("font_color", Color(0.9, 0.93, 0.98))
	_status_label.add_theme_constant_override("outline_size", 4)
	_status_label.add_theme_color_override(
		"font_outline_color", Color(0.04, 0.06, 0.09, 0.9)
	)
	_status_label.accessibility_name = _bounded(_t(
		"base.ui.photo.export.status_a11y", "Photo mode export status"
	))
	_status_label.visible = false
	_root.add_child(_status_label)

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
	# Start outside the mode: actions hidden, disabled, and unfocusable.
	_sync_export_actions()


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
	return time_text_for(_time_fraction)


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
	_sync_export_actions()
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
	_status_text = ""
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()
	_sync_export_actions()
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
	# The Copy/Export pair and its status line are HUD too, never in the frame.
	if _export_actions != null:
		_capture_entries.append(
			{"item": _export_actions, "visible": _export_actions.visible}
		)
		_export_actions.visible = false
	if _status_label != null:
		_capture_entries.append(
			{"item": _status_label, "visible": _status_label.visible}
		)
		_status_label.visible = false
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


## --- Copy / Export TSV ------------------------------------------------------
## Read-only settings dump. Every cell comes from the modeled fields above; the
## fixed row order in `export_rows` is the contract, independent of focus, the
## visible captions, or which filter is active. Nothing here writes a camera,
## filter, time, counter, save, or screenshot: only the export bookkeeping
## (`_last_*`, status, request counts) changes.

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_row() -> HBoxContainer:
	return _export_actions


func copy_label_text() -> String:
	return _copy_button.text if _copy_button != null else ""


func export_label_text() -> String:
	return _export_button.text if _export_button != null else ""


func copy_enabled() -> bool:
	return _overlay_shown() and _copy_button != null \
		and not _copy_button.disabled and _copy_button.visible


func export_enabled() -> bool:
	return _overlay_shown() and _export_button != null \
		and not _export_button.disabled and _export_button.visible


func actions_enabled() -> bool:
	return copy_enabled() and export_enabled()


func copy_focused() -> bool:
	return _copy_button != null and _copy_button.has_focus()


func export_focused() -> bool:
	return _export_button != null and _export_button.has_focus()


## The action that currently owns focus, or "" when the ring is not focused.
func focused_action() -> String:
	if copy_focused():
		return "copy"
	if export_focused():
		return "export"
	return ""


func focus_area_name() -> String:
	return _focus_area


func status_text() -> String:
	return _status_text


func status_label() -> Label:
	return _status_label


func last_copied_text() -> String:
	return _last_copied_text


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


## Injectable clipboard seam for tests: `writer` receives the exact text and
## returns a Dictionary `{clipboard, written, reason}` or a bool (written).
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore defaults.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


## Move the action ring by `step` (wrapping) and focus the new action. Returns
## the focused action name, or "" when neither action can take focus.
func cycle_focus(step: int) -> String:
	if step == 0:
		return focused_action()
	var current := _focus_area if ACTION_RING.has(_focus_area) else "copy"
	var index := ACTION_RING.find(current)
	var next := str(ACTION_RING[posmod(index + step, ACTION_RING.size())])
	if not focus_action(next):
		return ""
	return next


func focus_action(action: String) -> bool:
	var button := _action_button(action)
	if button == null or not button.is_visible_in_tree() or button.disabled:
		return false
	button.grab_focus()
	_focus_area = action
	return button.has_focus()


func focus_copy() -> bool:
	return focus_action("copy")


func focus_export() -> bool:
	return focus_action("export")


## Activate the focused action. Returns its result Dictionary, or {} when no
## action owns focus.
func activate_focused() -> Dictionary:
	match focused_action():
		"copy":
			return copy_settings()
		"export":
			return export_settings()
	return {}


## Keyboard routing owned by the world scene (photo mode owns no input).
## Tab/Shift+Tab cycle the pair, Enter/Space activate the focused action,
## Ctrl+C copies, and Left/Right cycle only while an action owns focus so the
## camera arrows keep working otherwise. Returns true when consumed.
func handle_key(keycode: int, ctrl := false, shift := false) -> bool:
	if not _active:
		return false
	if ctrl and keycode == KEY_C:
		copy_settings()
		return true
	if keycode == KEY_TAB:
		cycle_focus(-1 if shift else 1)
		return true
	if keycode == KEY_LEFT or keycode == KEY_RIGHT:
		if focused_action().is_empty():
			return false
		cycle_focus(-1 if keycode == KEY_LEFT else 1)
		return true
	if keycode == KEY_ENTER or keycode == KEY_KP_ENTER or keycode == KEY_SPACE:
		if focused_action().is_empty():
			return false
		activate_focused()
		return true
	return false


## Pad routing: `accept` activates the focused action; ring steps are explicit
## so the D-pad keeps its lens meaning.
func handle_pad(action: String) -> bool:
	if not _active:
		return false
	match action:
		"accept":
			# First accept enters the ring without activating; later accepts
			# activate the focused action. Camera arrows stay live either way
			# because the camera polls input instead of waiting for events.
			if focused_action().is_empty():
				focus_action("copy")
				return true
			activate_focused()
			return true
		"focus_next":
			cycle_focus(1)
			return true
		"focus_prev":
			cycle_focus(-1)
			return true
	return false


func _action_button(action: String) -> Button:
	match action:
		"copy":
			return _copy_button
		"export":
			return _export_button
	return null


func _on_copy_focus_entered() -> void:
	_focus_area = "copy"


func _on_export_focus_entered() -> void:
	_focus_area = "export"


func _render_export_button(button: Button) -> void:
	var styles := Design.button_styles(Design.BUTTON_SECONDARY)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(Design.BUTTON_SECONDARY)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


func _make_export_button(
	node_name: String,
	label_key: String,
	label_fallback: String,
	a11y_key: String,
	a11y_fallback: String,
	desc_key: String,
	desc_fallback: String
) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = _t(label_key, label_fallback)
	button.tooltip_text = button.text
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(150.0, 36.0)
	button.add_theme_font_size_override("font_size", 14)
	Design.set_refresh_role(button, "photo_export_button", _render_export_button.bind(button))
	_render_export_button(button)
	button.accessibility_name = _bounded(_t(a11y_key, a11y_fallback))
	button.accessibility_description = _bounded_desc(_t(desc_key, desc_fallback))
	return button


## Show or hide the pair with the mode. Disabled and unfocusable outside the
## mode, so a stale focus owner can never activate an export from the world.
func _sync_export_actions() -> void:
	var ready := _export_actions_ready()
	if _export_actions != null:
		_export_actions.visible = ready
	for button in [_copy_button, _export_button]:
		if button == null:
			continue
		button.visible = ready
		button.disabled = not ready
		button.focus_mode = Control.FOCUS_ALL if ready else Control.FOCUS_NONE
	if not ready:
		if _status_label != null:
			_status_label.visible = false
		_focus_area = "copy"


func _export_actions_ready() -> bool:
	return _active


## The overlay must be on screen, not just the mode active: a hidden photo HUD
## refuses exactly like a closed one.
func _overlay_shown() -> bool:
	return _active and _root != null and _root.visible


func _export_has_model() -> bool:
	return _active


func _export_missing_status() -> String:
	if not _active:
		return "closed"
	if not _overlay_shown():
		return "hidden"
	if not _export_has_model():
		return "empty"
	return ""


func _export_missing_message(status: String) -> String:
	var fallback := ""
	match status:
		"hidden":
			fallback = "Photo mode is hidden"
		"empty":
			fallback = "No photo mode settings to export"
		_:
			fallback = "Photo mode is closed"
	return _bounded_status(_t("base.ui.photo.export.refuse_" + status, fallback))


## Record the modeled settings as localized TSV in the clipboard. Headless
## runs report the unavailable clipboard honestly while recording the exact
## text; a closed/hidden mode refuses with no text.
func copy_settings() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"reason": "",
		"text": "",
		"rows": 0,
		"clipboard": false,
		"written": false,
		"message": "",
	}
	var missing_status := _export_missing_status()
	if missing_status != "":
		var missing_msg := _export_missing_message(missing_status)
		result["status"] = missing_status
		result["reason"] = missing_status
		result["message"] = missing_msg
		_last_copy_result = result
		_set_status(missing_msg)
		_announce_settings(missing_msg)
		return result
	var text := export_text()
	var rows := export_rows().size()
	result["ok"] = true
	result["rows"] = rows
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) \
		else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	var msg := ""
	if str(result["status"]) == "copied":
		msg = _t(
			"base.ui.photo.export.copied",
			"Copied {rows} photo mode settings",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.photo.export.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} photo mode settings recorded",
			{"rows": _fmt_int(rows)}
		)
	msg = _bounded_status(msg)
	result["message"] = msg
	_last_copy_result = result
	_set_status(msg)
	_announce_settings(msg)
	return result


## Export the same TSV atomically to `user://exports/photo_mode.tsv` (or
## `path`) through a `.tmp` sibling plus rename. Refusals never touch the final
## file and failed writes clean up the temporary sibling.
func export_settings(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
		"message": "",
	}
	var missing_status := _export_missing_status()
	if missing_status != "":
		var missing_msg := _export_missing_message(missing_status)
		result["status"] = missing_status
		result["error"] = missing_status
		result["message"] = missing_msg
		_last_export_result = result
		_set_status(missing_msg)
		_announce_settings(missing_msg)
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		var large_msg := _bounded_status(_t(
			"base.ui.photo.export.too_large",
			"Photo mode settings too large to export"
		))
		result["message"] = large_msg
		_last_export_result = result
		_set_status(large_msg)
		_announce_settings(large_msg)
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	if DirAccess.dir_exists_absolute(abs_path):
		fail_reason = "target_is_directory"
	else:
		var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
		if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
			fail_reason = "mkdir_failed"
		else:
			var tmp_path := abs_path + ".tmp"
			var file := FileAccess.open(tmp_path, FileAccess.WRITE)
			if file == null:
				fail_reason = "open_failed"
			else:
				file.store_string(content)
				file.flush()
				var write_error := file.get_error()
				file.close()
				if write_error != OK:
					fail_reason = "write_failed"
					DirAccess.remove_absolute(tmp_path)
				elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
					fail_reason = "rename_failed"
					DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["error"] = fail_reason
		var failed_msg := _bounded_status(_t(
			"base.ui.photo.export.failed",
			"Export failed: {reason}",
			{"reason": fail_reason}
		))
		result["message"] = failed_msg
		_last_export_result = result
		_set_status(failed_msg)
		_announce_settings(failed_msg)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_export_path = abs_path
	_last_exported_text = content
	var msg := _bounded_status(_t(
		"base.ui.photo.export.exported",
		"Exported {rows} photo mode settings to {file}",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	))
	result["message"] = msg
	_last_export_result = result
	_set_status(msg)
	_announce_settings(msg)
	return result


func export_columns() -> Array:
	return [
		_t("base.ui.photo.export.column.field", "Field"),
		_t("base.ui.photo.export.column.label", "Label"),
		_t("base.ui.photo.export.column.value", "Value"),
		_t("base.ui.photo.export.column.default", "Default"),
		_t("base.ui.photo.export.column.state", "State"),
		_t("base.ui.photo.export.column.missing", "Missing"),
	]


## Fixed model order: mode, speed, filter, lens, time, capture counters, hint,
## environment guard. Values read the live modeled fields; the default column
## is the entry/reset value. Absent values render `—` with an explicit reason.
func export_rows() -> Array:
	var rows: Array = []
	var filter_spec: Dictionary = FILTERS[clampi(_filter_index, 0, FILTERS.size() - 1)]
	var filter_name := _t(str(filter_spec["key"]), str(filter_spec["fallback"]))
	var none_spec: Dictionary = FILTERS[0]
	var none_name := _t(str(none_spec["key"]), str(none_spec["fallback"]))
	var fov_base := clamp_fov(_lens_base_fov)
	var last_photo := _last_screenshot_path.strip_edges()
	var last_photo_missing: Array = []
	if last_photo.is_empty():
		last_photo = EXPORT_DASH
		last_photo_missing.append("last_photo")
	var env_fields := environment_snapshot().size()
	var env_missing: Array = []
	if env_fields == 0:
		env_missing.append("environment")
	rows.append(_export_row(
		"mode", _row_label("mode", "Mode"),
		_state("active") if _active else _state("inactive"),
		_state("inactive"),
		_state("editing_blocked") if editing_blocked() else _state("editable"),
		[]
	))
	rows.append(_export_row(
		"simulation_speed", _row_label("simulation_speed", "Simulation speed"),
		_speed_text(_speed), _speed_text(1.0),
		_state("frozen") if _active else _state("live"), []
	))
	rows.append(_export_row(
		"filter", _row_label("filter", "Filter"),
		filter_name, none_name,
		_state("default") if _filter_index == 0 else _state("changed"), []
	))
	rows.append(_export_row(
		"filter_index", _row_label("filter_index", "Filter index"),
		_fmt_int(_filter_index), _fmt_int(0),
		_state("default") if _filter_index == 0 else _state("changed"), []
	))
	rows.append(_export_row(
		"field_of_view", _row_label("field_of_view", "Field of view"),
		_degrees_text(_fov), _degrees_text(fov_base),
		_state("default") if is_equal_approx(_fov, fov_base) else _state("changed"),
		[]
	))
	rows.append(_export_row(
		"tilt", _row_label("tilt", "Tilt"),
		_tilt_text(_tilt), _tilt_text(0.0),
		_state("default") if is_equal_approx(_tilt, 0.0) else _state("changed"),
		[]
	))
	rows.append(_export_row(
		"time_of_day", _row_label("time_of_day", "Time of day"),
		time_text(), time_text_for(_time_base_fraction),
		_state("base") if not time_dirty() else _state("scrubbed"), []
	))
	rows.append(_export_row(
		"photos_taken", _row_label("photos_taken", "Photos taken"),
		_fmt_int(_screenshot_count), _fmt_int(0),
		_state("empty") if _screenshot_count == 0 else _state("recorded"), []
	))
	rows.append(_export_row(
		"last_photo", _row_label("last_photo", "Last photo"),
		last_photo, _state("none"),
		_state("none") if last_photo == EXPORT_DASH else _state("saved"),
		last_photo_missing
	))
	rows.append(_export_row(
		"announcements", _row_label("announcements", "Announcements"),
		_fmt_int(_announce_count), _fmt_int(0),
		_state("silent") if _announce_count == 0 else _state("announced"), []
	))
	rows.append(_export_row(
		"hint", _row_label("hint", "Hint"),
		hint_text(), _t("base.ui.photo.hint", "Photo mode · P to exit · L gallery"),
		_state("visible") if hint_visible() else _state("hidden"), []
	))
	rows.append(_export_row(
		"environment_guard", _row_label("environment_guard", "Environment guard"),
		_fields_text(env_fields) if env_fields > 0 else EXPORT_DASH,
		_fields_text(0),
		_state("captured") if env_fields > 0 else _state("not_captured"),
		env_missing
	))
	return rows


func _export_row(
	field: String,
	label: String,
	value: String,
	default_value: String,
	state: String,
	missing_keys: Array
) -> Array:
	var missing_text := ""
	if not missing_keys.is_empty():
		var parts := PackedStringArray()
		for key in missing_keys:
			parts.append(_missing_reason(str(key)))
		missing_text = " · ".join(parts)
	return [field, label, value, default_value, state, missing_text]


func _row_label(name: String, fallback: String) -> String:
	return _t("base.ui.photo.export.row." + name, fallback)


func _state(name: String) -> String:
	return _t(
		"base.ui.photo.export.state." + name,
		name.replace("_", " ").capitalize()
	)


func _missing_reason(key: String) -> String:
	match key:
		"last_photo":
			return _t(
				"base.ui.photo.export.missing.last_photo", "no capture yet"
			)
		"environment":
			return _t(
				"base.ui.photo.export.missing.environment",
				"no environment supplied"
			)
	return _t("base.ui.photo.export.missing.value", "value unavailable")


func _speed_text(value: float) -> String:
	return _t(
		"base.ui.photo.export.value.speed", "{speed}×",
		{"speed": "%d" % int(round(value))}
	)


func _degrees_text(value: float) -> String:
	return _t(
		"base.ui.photo.export.value.degrees", "{value}°",
		{"value": "%d" % int(round(value))}
	)


func _tilt_text(value: float) -> String:
	return _t(
		"base.ui.photo.export.value.tilt", "{tilt}°",
		{"tilt": tilt_label(value)}
	)


func _fields_text(value: int) -> String:
	return _t(
		"base.ui.photo.export.value.fields", "{count} fields",
		{"count": _fmt_int(value)}
	)


func _export_summary_text(rows: Array) -> String:
	var changed := 0
	for row in rows:
		var cells: Array = row
		if cells.size() > 3 and str(cells[2]) != str(cells[3]):
			changed += 1
	return _t(
		"base.ui.photo.export.summary",
		"Photo mode settings — {rows} rows · {changed} changed",
		{"rows": _fmt_int(rows.size()), "changed": _fmt_int(changed)}
	)


func _export_missing_summary_text(rows: Array) -> String:
	var count := 0
	for row in rows:
		var cells: Array = row
		if cells.size() > 5 and not str(cells[5]).is_empty():
			count += 1
	return _t(
		"base.ui.photo.export.missing_summary",
		"Missing values: {count}",
		{"count": _fmt_int(count)}
	)


## Quote a TSV cell when it contains a tab, LF, CR, quote, or backslash: quotes
## double and backslashes become `\\`, so a literal `\t` can never be mistaken
## for an escaped tab.
func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
		or value.contains("\\")
	):
		return value
	var escaped := value.replace("\\", "\\\\").replace("\"", "\"\"")
	return "\"" + escaped + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


## Localized summary comments, the localized header row, and every modeled row
## with LF endings and a deterministic trailing newline.
func export_text() -> String:
	if not _export_has_model():
		return ""
	var rows := export_rows()
	var lines := PackedStringArray()
	lines.append("# " + _one_line(_export_summary_text(rows)))
	lines.append("# " + _one_line(_export_missing_summary_text(rows)))
	var table := format_tsv(export_columns(), rows)
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _export_has_model():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _one_line(text: String) -> String:
	return text.replace("\r", " ").replace("\n", " ").replace("\t", " ")


func _write_clipboard(text: String) -> Dictionary:
	if _clipboard_writer.is_valid():
		var injected = _clipboard_writer.call(text)
		if injected is Dictionary:
			var injected_dict: Dictionary = injected
			var written := bool(injected_dict.get(
				"written", injected_dict.get("clipboard", false)
			))
			return {
				"clipboard": bool(injected_dict.get("clipboard", written)),
				"written": written,
				"reason": str(injected_dict.get(
					"reason", "" if written else "no_clipboard"
				)),
			}
		var accepted := bool(injected)
		return {
			"clipboard": accepted,
			"written": accepted,
			"reason": "" if accepted else "no_clipboard",
		}
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


func _set_status(text: String) -> void:
	_status_text = _bounded_status(text)
	if _status_label == null:
		return
	_status_label.text = _status_text
	_status_label.visible = not _status_text.is_empty() and _active
	_status_label.accessibility_name = _bounded(_status_text)


## The shared polite live region, without touching `_announce_count` (that
## counter is the entry/exit contract): changing the text is the announcement.
func _announce_settings(text: String) -> void:
	if _a11y == null:
		return
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_a11y.text = _bounded(text)


func _bounded_status(text: String) -> String:
	if text.length() <= A11Y_STATUS_MAX:
		return text
	return text.substr(0, A11Y_STATUS_MAX)


func _bounded_desc(text: String) -> String:
	if text.length() <= A11Y_DESC_MAX:
		return text
	return text.substr(0, A11Y_DESC_MAX)


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


## `HH:MM` on the 24-hour clock for an arbitrary wrapped fraction.
static func time_text_for(fraction: float) -> String:
	var total_minutes := int(round(wrap_fraction(fraction) * 24.0 * 60.0)) % (24 * 60)
	return "%02d:%02d" % [total_minutes / 60, total_minutes % 60]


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
		"copy_enabled": copy_enabled(),
		"export_enabled": export_enabled(),
		"export_path": export_path(),
		"export_status": _status_text,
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
