extends RefCounted

## Photo mode: a view-only state that hides the HUD and freezes the sim clock.
##
## Contract (docs/102 §4, docs/100 F-4y):
## - Entering saves every supplied HUD/overlay/outline visibility flag, hides
##   them, hides the developer performance HUD without changing its saved
##   preference, and freezes the simulation exactly like a pause (no auto
##   resume; the shell simply stops advancing its simulated delta).
## - The camera stays live; this module never pauses the tree, touches a camera,
##   or consumes camera input. The shell refuses editing paths separately.
## - A bottom-centre hint (`Photo mode · P to exit`) shows for 3 s, then fades
##   through `UiMotion` (instant under Reduced motion). The hint lives on its own
##   CanvasLayer below the pause overlay and is hidden again for every capture,
##   so it can never appear in a screenshot.
## - `F12` in this mode writes a viewport PNG under `user://screenshots/`. The
##   normal `F12` controls help is untouched outside the mode.
## - Entry and exit each announce once through a zero-alpha polite live region.
##
## This module owns no input, no file naming policy beyond the slug, and no
## scene knowledge. The world scene supplies the controls and takes the
## screenshot; a headless run gets a small solid fallback image because the
## framebuffer is not readable there.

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
var _last_screenshot_path := ""
var _screenshot_count := 0


## Build the hint and live region. `hud_items` and `world_items` are any nodes
## with a `visible` property (Controls, CanvasLayers, MeshInstance3D). Both are
## recorded on entry, not here, so a second session restores the new state.
## `transient_items` are hidden only for a capture (toasts and the hint).
func setup(
	host: Node,
	i18n,
	hud_items: Array,
	world_items: Array = [],
	transient_items: Array = [],
	perf_hud = null
) -> void:
	_host = host
	_i18n = i18n
	_hud_items = hud_items.duplicate()
	_world_items = world_items.duplicate()
	_transient_items = transient_items.duplicate()
	_perf_hud = perf_hud
	_root = CanvasLayer.new()
	_root.name = "PhotoMode"
	_root.layer = LAYER
	host.add_child(_root)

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
	_hint.text = _t("base.ui.photo.hint", "Photo mode · P to exit")
	_hint.modulate.a = 1.0
	_hint.visible = true
	_hint_elapsed = 0.0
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
	_hint_elapsed = 0.0
	_hint.modulate.a = 0.0
	_hint.visible = false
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


## Hide the hint and every capture-transient control, remembering their flags.
## The caller captures the viewport on a later frame, then calls `end_capture`.
func begin_capture() -> void:
	_capture_entries = _record(_transient_items)
	for entry in _capture_entries:
		(entry["item"] as Node).visible = false
	_capture_entries.append({"item": _hint, "visible": _hint.visible})
	_hint.visible = false
	_capture_hint_hidden = not _hint.visible


func end_capture() -> void:
	for entry in _capture_entries:
		var item = entry["item"]
		if item != null and is_instance_valid(item):
			(item as Node).visible = bool(entry["visible"])
	_capture_entries.clear()


## `<city>-<day>-<tick>.png` under `user://screenshots/`. The slug is bounded,
## lowercased, and contains no path separator, so a save name can never escape
## the screenshot directory.
func screenshot_path(city_name: String, day: int, tick: int) -> String:
	var slug := city_slug(city_name)
	return SCREENSHOT_DIR.path_join("%s-%d-%d.png" % [slug, maxi(day, 0), maxi(tick, 0)])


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


## Create the directory, write a temp PNG, then rename atomically. A failed
## write leaves no partial `.png` behind and returns false.
func write_screenshot(path: String, image: Image) -> bool:
	if image == null or image.is_empty() or path.is_empty():
		return false
	var directory := path.get_base_dir()
	if not directory.is_empty():
		DirAccess.make_dir_recursive_absolute(directory)
	var temp := path + ".tmp"
	var uri := ProjectSettings.globalize_path(path)
	var temp_uri := ProjectSettings.globalize_path(temp)
	if image.save_png(temp_uri) != OK:
		return false
	if DirAccess.rename_absolute(temp_uri, uri) != OK:
		DirAccess.remove_absolute(temp_uri)
		return false
	_last_screenshot_path = path
	_screenshot_count += 1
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
		"perf_shown": _perf_shown,
		"capture_hint_hidden": _capture_hint_hidden,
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


func _t(key: String, fallback: String) -> String:
	if _i18n == null:
		return fallback
	var value := str(_i18n.t(key))
	if value.is_empty() or value == "!%s!" % key:
		return fallback
	return value
