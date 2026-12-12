extends RefCounted

## Runtime application of stop-gap language-pack fonts (docs/16 §11, D-022).
##
## `LanguagePacks` validates and stores the declared font paths; `WorldI18n`
## owns the active locale. This module turns the active pack's fonts into Godot
## `Font` resources and installs them on the live root `Theme`, the engine
## default-theme font, and `ThemeDB.fallback_font`, so the menu, world HUD,
## dashboard, pause panels, and editor all inherit the same body font without
## per-widget wiring.
##
## Fallback chain, in order:
## 1. the pack `fallbacks` entries (validated `res://` FontFiles);
## 2. the engine's original `ThemeDB.fallback_font` captured on first apply.
##
## The pack `fonts.display` role is exposed separately (the main menu uses it
## for its title). A single pack `font` covers both roles. A pack without a
## font, a locale change to a built-in language, or an invalid declaration
## restores the exact original `ThemeDB.fallback_font`, so the default
## appearance is byte-for-byte unchanged.
##
## This module never throws: a broken font that passed the loader but fails to
## load at apply time is skipped with a warning and the UI keeps the default.

## Captured the first time a pack font is applied. Restoring it on reset keeps
## the no-font appearance identical to a process that never called this module.
static var _default_font: Font = null
static var _default_theme_font: Font = null
static var _default_font_size := 0
static var _root_theme: Theme = null
static var _root_theme_captured := false
static var _body: FontVariation = null
static var _display: FontVariation = null
static var _active_code := ""
static var _active_fallbacks: Array[Font] = []
static var _active_errors: PackedStringArray = PackedStringArray()


## Original engine fallback font. Captured lazily so a run without pack fonts
## never touches `ThemeDB`.
static func default_font() -> Font:
	if _default_font == null:
		_default_font = ThemeDB.fallback_font
	return _default_font


static func active_code() -> String:
	return _active_code


## Body font currently applied to the UI, or `null` when no pack font is active.
static func body_font() -> Font:
	return _body


## Display font currently applied, or `null`. Equal to `body_font()` when the
## pack declares a single `font` or only a body role.
static func display_font() -> Font:
	return _display


static func has_active_font() -> bool:
	return _body != null


## Fonts in the active fallback chain, excluding the applied body font itself.
static func active_fallbacks() -> Array[Font]:
	return _active_fallbacks.duplicate()


static func active_errors() -> PackedStringArray:
	return _active_errors.duplicate()


## Restore the pre-pack appearance. Idempotent and safe when nothing is active.
static func reset() -> void:
	if _body == null:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if _root_theme_captured and tree != null and tree.root != null:
		tree.root.theme = _root_theme
	if _default_theme_font != null:
		ThemeDB.get_default_theme().default_font = _default_theme_font
	if _default_font != null and ThemeDB.fallback_font != _default_font:
		ThemeDB.fallback_font = _default_font
	_body = null
	_display = null
	_active_code = ""
	_active_fallbacks.clear()
	_active_errors.clear()
	_root_theme = null
	_root_theme_captured = false


## Resolve the pack that governs `locale` and return its raw font declaration
## without loading resources. Mirrors `LanguagePacks.direction()` matching: a
## full code wins, otherwise the primary language subtag matches.
static func spec_for(packs: Array, locale: String) -> Dictionary:
	var code := locale.strip_edges().to_lower().replace("-", "_")
	var language := code.get_slice("_", 0)
	var pack: Dictionary = {}
	for candidate in packs:
		if typeof(candidate) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = candidate
		var pack_code := str(entry.get("code", "")).strip_edges().to_lower().replace("-", "_")
		if pack_code != code and pack_code != language:
			continue
		pack = entry
		break
	if pack.is_empty():
		return {"active": false, "code": "", "font_valid": true, "errors": PackedStringArray()}
	var fonts: Dictionary = pack.get("font", {})
	var body_path := str(fonts.get("body", ""))
	var display_path := str(fonts.get("display", ""))
	var errors: PackedStringArray = PackedStringArray()
	for value in pack.get("font_errors", []):
		errors.append(str(value))
	return {
		"active": not body_path.is_empty() or not display_path.is_empty(),
		"code": str(pack.get("code", "")),
		"body_path": body_path,
		"display_path": display_path,
		"fallbacks": pack.get("fallbacks", []).duplicate(),
		"font_valid": bool(pack.get("font_valid", true)),
		"errors": errors,
	}


## Apply the font of the pack that governs `locale`. Returns the resolved spec
## with `body`/`display` resources attached when a font is active.
static func apply_for(packs: Array, locale: String) -> Dictionary:
	var spec := spec_for(packs, locale)
	if not bool(spec.get("active", false)):
		reset()
		return spec

	var body_file := _load_font(str(spec.get("body_path", "")))
	var display_file := _load_font(str(spec.get("display_path", "")))
	if body_file == null:
		body_file = display_file
	if display_file == null:
		display_file = body_file
	if body_file == null:
		# The pack passed loader validation but the resource is gone now (a
		# deleted file, a changed import). Keep the default rather than crash.
		push_warning(
			"language pack '%s': pack font could not be loaded; using the default font"
			% str(spec.get("code", ""))
		)
		reset()
		spec["active"] = false
		return spec

	var chain: Array[Font] = []
	for path in spec.get("fallbacks", []):
		var fallback := _load_font(str(path))
		if fallback != null and not chain.has(fallback):
			chain.append(fallback)
	var original := default_font()
	if original != null and not chain.has(original):
		chain.append(original)

	var body := FontVariation.new()
	body.base_font = body_file
	body.fallbacks = chain
	var display := body
	if display_file != body_file:
		display = FontVariation.new()
		display.base_font = display_file
		display.fallbacks = chain

	_body = body
	_display = display
	_active_code = str(spec.get("code", ""))
	_active_fallbacks = chain.duplicate()
	_active_errors = spec.get("errors", PackedStringArray()).duplicate()
	_apply_global(body)
	spec["body"] = body
	spec["display"] = display
	spec["fallback_fonts"] = chain.duplicate()
	return spec


## Install the body font in the live scene tree and the engine defaults.
## A root `Theme` reaches every Control in the main window (labels, buttons,
## RichTextLabel, editor and HUD), while `ThemeDB` covers controls that resolve
## through the engine default. Both captures are restored by `reset()`.
static func _apply_global(font: Font) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if not _root_theme_captured:
		_root_theme = tree.root.theme if tree != null and tree.root != null else null
		_root_theme_captured = true
	if _default_theme_font == null:
		_default_theme_font = ThemeDB.get_default_theme().default_font
	if _default_font_size == 0:
		_default_font_size = ThemeDB.get_default_theme().default_font_size
		if _default_font_size <= 0:
			_default_font_size = ThemeDB.fallback_font_size
	var theme := Theme.new()
	theme.default_font = font
	theme.default_font_size = _default_font_size
	if tree != null and tree.root != null:
		tree.root.theme = theme
	ThemeDB.get_default_theme().default_font = font
	ThemeDB.fallback_font = font


static func _load_font(path: String) -> FontFile:
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	var resource = load(path)
	if resource is FontFile:
		return resource
	return null
