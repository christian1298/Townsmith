extends Control

## Headless contract for the design system (docs/13 §7, docs/102).
##
## Pins every dark, light, and high-contrast palette/spacing/radius/type token,
## builds each Theme twice and requires identical item values, checks WCAG AA
## contrast for the text tokens in every mode (AAA for primary text, and the
## large-text 3:1 floor for accent/focus), asserts the `UiTheme` autoload
## applied a non-null theme to the scene-tree root, resolves common controls
## through that theme (Button font size, Panel stylebox, 2 px focus ring), and
## proves the light and high-contrast themes apply live when selected while
## their styleboxes differ from dark and light. Per-control overrides must
## still win over the Theme.
##
## Run:
##   godot --headless --path godot res://ui_theme_smoke.tscn
##
## Success marker:
##   UI_THEME status=ok checks=<n> tokens=1 chrome=1 deterministic=1 contrast=1 autoload=1 controls=1 overrides=1 light=1 high_contrast=1

const Design = preload("res://ui_theme.gd")
const ContrastAudit = preload("res://contrast_audit.gd")

const AA_NORMAL := 4.5
const AA_LARGE := 3.0
const AAA_NORMAL := 7.0

var _checks := 0
var _failures: PackedStringArray = []
var _sections := {}


func _ready() -> void:
	_run("tokens", _check_tokens)
	_run("chrome", _check_chrome)
	_run("deterministic", _check_determinism)
	_run("contrast", _check_contrast)
	_run("autoload", _check_autoload)
	var controls_before := _failures.size()
	await _check_controls()
	_sections["controls"] = _failures.size() == controls_before
	var overrides_before := _failures.size()
	_check_overrides()
	_sections["overrides"] = _failures.size() == overrides_before
	_run("light", _check_light)
	_run("high_contrast", _check_high_contrast)
	_report()


func _run(section: String, task: Callable) -> void:
	var before := _failures.size()
	task.call()
	_sections[section] = _failures.size() == before


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _report() -> void:
	for failure in _failures:
		print("UI_THEME_FAIL ", failure)
	var parts := PackedStringArray()
	parts.append("UI_THEME status=%s" % ("ok" if _failures.is_empty() else "failed"))
	parts.append("checks=%d" % _checks)
	for section in ["tokens", "chrome", "deterministic", "contrast", "autoload", "controls", "overrides", "light", "high_contrast"]:
		parts.append("%s=%d" % [section, 1 if _sections.get(section, false) else 0])
	print(" ".join(parts))
	get_tree().quit(0 if _failures.is_empty() else 1)


# --- Token pins ------------------------------------------------------------

func _check_tokens() -> void:
	var expected_palette := {
		"bg": "0e1318",
		"surface": "151c23",
		"surface_alt": "1b242d",
		"surface_raised": "212c36",
		"border": "2c3945",
		"border_strong": "3a4a59",
		"text": "e8edf2",
		"text_muted": "9aa7b4",
		"text_faint": "818d99",
		"accent": "e8b453",
		"accent_hover": "f3c56a",
		"accent_pressed": "d19e3e",
		"on_accent": "1a1305",
		"danger": "e06a5f",
		"success": "62c186",
		"info": "6fb3e0",
		"focus": "f3c56a",
	}
	var palette := Design.palette()
	_check(palette.size() == expected_palette.size(), "palette.count=%d" % palette.size())
	for key in expected_palette:
		if not _check(palette.has(key), "palette.%s.missing" % key):
			continue
		var actual: Color = palette[key]
		_check(actual == Color(expected_palette[key]), "palette.%s=%s" % [key, actual.to_html(false)])

	var expected_light := {
		"bg": "f2efe6",
		"surface": "fffdf8",
		"surface_alt": "ece6da",
		"surface_raised": "e0d8c8",
		"border": "cdc4b1",
		"border_strong": "a3977f",
		"text": "1b1915",
		"text_muted": "5a544a",
		"text_faint": "6c655a",
		"accent": "8a5a00",
		"accent_hover": "a56b00",
		"accent_pressed": "6d4700",
		"on_accent": "fff8ec",
		"danger": "b3261e",
		"success": "1e6b3a",
		"info": "1d5b8c",
		"focus": "6d4700",
	}
	var light_palette := Design.palette_for(Design.MODE_LIGHT)
	_check(
		light_palette.size() == expected_light.size(),
		"light.palette.count=%d" % light_palette.size()
	)
	for key in expected_light:
		if not _check(light_palette.has(key), "light.palette.%s.missing" % key):
			continue
		var light_actual: Color = light_palette[key]
		_check(
			light_actual == Color(expected_light[key]),
			"light.palette.%s=%s" % [key, light_actual.to_html(false)]
		)
	for key in expected_palette:
		_check(
			light_palette.has(key) and light_palette[key] != palette[key],
			"light.palette.%s.differs" % key
		)

	var expected_high_contrast := {
		"bg": "000000",
		"surface": "000000",
		"surface_alt": "1a1a1a",
		"surface_raised": "262626",
		"border": "ffffff",
		"border_strong": "ffffff",
		"text": "ffffff",
		"text_muted": "cccccc",
		"text_faint": "a6a6a6",
		"accent": "ffd60a",
		"accent_hover": "ffe45c",
		"accent_pressed": "e6be00",
		"on_accent": "000000",
		"danger": "ff6b6b",
		"success": "6bff9e",
		"info": "7cc7ff",
		"focus": "ffffff",
	}
	var high_palette := Design.palette_for(Design.MODE_HIGH_CONTRAST)
	_check(
		high_palette.size() == expected_high_contrast.size(),
		"high_contrast.palette.count=%d" % high_palette.size()
	)
	for key in expected_high_contrast:
		if not _check(high_palette.has(key), "high_contrast.palette.%s.missing" % key):
			continue
		var high_actual: Color = high_palette[key]
		_check(
			high_actual == Color(expected_high_contrast[key]),
			"high_contrast.palette.%s=%s" % [key, high_actual.to_html(false)]
		)
	for key in expected_palette:
		_check(
			high_palette.has(key)
				and high_palette[key] != palette[key]
				and high_palette[key] != light_palette[key],
			"high_contrast.palette.%s.differs" % key
		)
	_check(
		Design.MODE_DARK == "dark" and Design.MODE_LIGHT == "light"
			and Design.MODE_HIGH_CONTRAST == "high_contrast",
		"mode.names"
	)
	_check(Design.MODES == ["dark", "light", "high_contrast"], "mode.list")
	_check(Design.mode() == Design.MODE_DARK, "mode.default")
	_check(Design.sanitize_mode("light") == Design.MODE_LIGHT, "mode.sanitize_light")
	_check(Design.sanitize_mode("LIGHT") == Design.MODE_LIGHT, "mode.sanitize_case")
	_check(
		Design.sanitize_mode("high_contrast") == Design.MODE_HIGH_CONTRAST,
		"mode.sanitize_high_contrast"
	)
	_check(
		Design.sanitize_mode("HIGH_CONTRAST") == Design.MODE_HIGH_CONTRAST,
		"mode.sanitize_high_contrast_case"
	)
	_check(Design.sanitize_mode("bogus") == Design.MODE_DARK, "mode.sanitize_unknown")
	_check(Design.sanitize_mode(null) == Design.MODE_DARK, "mode.sanitize_null")
	_check(Design.set_mode("light") == Design.MODE_LIGHT, "mode.set_light")
	_check(Design.mode() == Design.MODE_LIGHT, "mode.set_light_read")
	_check(
		Design.set_mode("high_contrast") == Design.MODE_HIGH_CONTRAST,
		"mode.set_high_contrast"
	)
	_check(
		Design.mode() == Design.MODE_HIGH_CONTRAST, "mode.set_high_contrast_read"
	)
	_check(Design.set_mode("dark") == Design.MODE_DARK, "mode.set_dark")
	_check(Design.mode() == Design.MODE_DARK, "mode.set_dark_read")

	# Mode-aware accessors resolve the active palette at call time; the dark
	# `const` tokens stay the defaults external call sites read.
	_check(Design.surface() == Design.SURFACE, "accessor.dark.surface")
	_check(Design.text() == Design.TEXT, "accessor.dark.text")
	_check(Design.token("accent") == Design.ACCENT, "accessor.dark.token")
	Design.set_mode(Design.MODE_LIGHT)
	_check(Design.surface() == Design.LIGHT_SURFACE, "accessor.light.surface")
	_check(Design.text() == Design.LIGHT_TEXT, "accessor.light.text")
	_check(Design.text_muted() == Design.LIGHT_TEXT_MUTED, "accessor.light.text_muted")
	_check(Design.token("accent") == Design.LIGHT_ACCENT, "accessor.light.token")
	_check(Design.token("unknown") == Design.LIGHT_TEXT, "accessor.fallback")
	Design.set_mode(Design.MODE_HIGH_CONTRAST)
	_check(Design.surface() == Design.HC_SURFACE, "accessor.high_contrast.surface")
	_check(Design.text() == Design.HC_TEXT, "accessor.high_contrast.text")
	_check(
		Design.text_faint() == Design.HC_TEXT_FAINT,
		"accessor.high_contrast.text_faint"
	)
	_check(Design.token("accent") == Design.HC_ACCENT, "accessor.high_contrast.token")
	Design.set_mode(Design.MODE_DARK)

	var expected_spacing := {"xs": 4, "s": 8, "m": 12, "l": 16, "xl": 24, "xxl": 32}
	var spacing := Design.spacing()
	_check(spacing.size() == expected_spacing.size(), "spacing.count=%d" % spacing.size())
	for key in expected_spacing:
		_check(spacing.get(key) == expected_spacing[key], "spacing.%s=%s" % [key, str(spacing.get(key))])
	var spacing_order := ["xs", "s", "m", "l", "xl", "xxl"]
	for index in range(1, spacing_order.size()):
		_check(
			spacing[spacing_order[index]] > spacing[spacing_order[index - 1]],
			"spacing.monotonic.%s" % spacing_order[index]
		)

	var expected_radii := {"small": 6, "card": 10, "modal": 14}
	var radii := Design.radii()
	_check(radii.size() == expected_radii.size(), "radii.count=%d" % radii.size())
	for key in expected_radii:
		_check(radii.get(key) == expected_radii[key], "radii.%s=%s" % [key, str(radii.get(key))])

	var expected_type := {"caption": 11, "small": 12, "body": 14, "title": 16, "heading": 20, "display": 28}
	var type_scale := Design.type_scale()
	_check(type_scale.size() == expected_type.size(), "type.count=%d" % type_scale.size())
	for key in expected_type:
		_check(type_scale.get(key) == expected_type[key], "type.%s=%s" % [key, str(type_scale.get(key))])
	var type_order := ["caption", "small", "body", "title", "heading", "display"]
	for index in range(1, type_order.size()):
		_check(
			type_scale[type_order[index]] > type_scale[type_order[index - 1]],
			"type.monotonic.%s" % type_order[index]
		)


# --- Panel chrome helpers --------------------------------------------------

func _check_chrome() -> void:
	var header := Design.panel_header_style()
	_check(header.bg_color == Design.SURFACE_ALT, "chrome.header.bg")
	_check(header.border_color == Design.BORDER, "chrome.header.border")
	_check(header.border_width_bottom == 1, "chrome.header.border_bottom")
	_check(
		header.border_width_top == 0 and header.border_width_left == 0
			and header.border_width_right == 0,
		"chrome.header.border_other"
	)
	_check(header.corner_radius_top_left == Design.RADIUS_CARD, "chrome.header.radius_top")
	_check(
		header.corner_radius_bottom_left == 0 and header.corner_radius_bottom_right == 0,
		"chrome.header.radius_bottom"
	)
	_check(
		header.content_margin_left == Design.SPACE_L
			and header.content_margin_top == Design.SPACE_S,
		"chrome.header.margins"
	)
	_check(
		_same_stylebox(Design.panel_header_style(), header),
		"chrome.header.deterministic"
	)

	var body := Design.panel_body_style()
	_check(body.bg_color == Design.SURFACE, "chrome.body.bg")
	_check(body.border_color == Design.BORDER, "chrome.body.border")
	_check(
		body.border_width_left == 1 and body.border_width_top == 1
			and body.border_width_right == 1 and body.border_width_bottom == 1,
		"chrome.body.border_width"
	)
	_check(body.corner_radius_top_left == Design.RADIUS_CARD, "chrome.body.radius")
	_check(
		body.content_margin_left == Design.CARD_MARGINS.x
			and body.content_margin_bottom == Design.CARD_MARGINS.w,
		"chrome.body.margins"
	)
	_check(
		_same_stylebox(Design.panel_body_style(), body),
		"chrome.body.deterministic"
	)

	var normal := Design.row_style(Design.ROW_NORMAL)
	var hover := Design.row_style(Design.ROW_HOVER)
	var focus := Design.row_style(Design.ROW_FOCUS)
	var selected := Design.row_style(Design.ROW_SELECTED)
	_check(normal.bg_color.a == 0.0, "chrome.row.normal.transparent")
	_check(normal.border_width_left == 0, "chrome.row.normal.border")
	_check(hover.bg_color == Design.SURFACE_ALT, "chrome.row.hover.bg")
	_check(hover.border_color == Design.BORDER_STRONG, "chrome.row.hover.border")
	_check(focus.border_color == Design.FOCUS, "chrome.row.focus.border")
	_check(focus.border_width_left == 2, "chrome.row.focus.width")
	_check(selected.border_color == Design.ACCENT, "chrome.row.selected.border")
	_check(selected.bg_color != hover.bg_color, "chrome.row.selected.fill")
	var signatures := {}
	for style in [normal, hover, focus, selected]:
		signatures[_style_signature(style)] = true
	_check(signatures.size() == 4, "chrome.row.states.distinct=%d" % signatures.size())
	_check(
		_same_stylebox(Design.row_style("pressed"), selected),
		"chrome.row.pressed_is_selected"
	)
	_check(
		_same_stylebox(Design.row_style("unknown"), normal),
		"chrome.row.unknown_is_normal"
	)
	_check(
		_same_stylebox(Design.row_style(Design.ROW_FOCUS), focus),
		"chrome.row.deterministic"
	)

	var label := Design.section_label(Label.new(), "Zones")
	_check(label.text == "Zones", "chrome.section_label.text")
	_check(
		label.get_theme_color("font_color") == Design.TEXT_MUTED,
		"chrome.section_label.color"
	)
	_check(
		label.get_theme_font_size("font_size") == Design.TYPE_SMALL,
		"chrome.section_label.size"
	)
	Design.section_label(label)
	_check(label.text == "Zones", "chrome.section_label.keeps_text")
	label.free()

	var close := Design.close_button_style()
	_check(close.bg_color == Design.SURFACE_ALT, "chrome.close.bg")
	_check(close.border_color == Design.BORDER, "chrome.close.border")
	_check(close.corner_radius_top_left == Design.RADIUS_SMALL, "chrome.close.radius")
	_check(close.content_margin_left == Design.SPACE_S, "chrome.close.margins")
	_check(
		_same_stylebox(Design.close_button_style(), close),
		"chrome.close.deterministic"
	)

	var panel := PanelContainer.new()
	var applied := Design.apply_panel(panel)
	_check(applied == panel, "chrome.apply_panel.returns")
	_check(
		_same_stylebox(panel.get_theme_stylebox("panel"), Design.panel_body_style()),
		"chrome.apply_panel.style"
	)
	panel.free()

	# Scroll chrome for containers outside the root theme: only the scroll
	# types, and the grabber matches the VScrollBar entry of the full theme.
	var scroll_theme := Design.scroll_theme()
	_check(scroll_theme.get_type_list().has("VScrollBar"), "chrome.scroll.vscroll")
	_check(scroll_theme.get_type_list().has("ScrollContainer"), "chrome.scroll.container")
	_check(not scroll_theme.get_type_list().has("Button"), "chrome.scroll.only_scroll")
	_check(
		_same_stylebox(
			scroll_theme.get_stylebox("grabber", "VScrollBar"),
			Design.build().get_stylebox("grabber", "VScrollBar")
		),
		"chrome.scroll.grabber_matches_theme"
	)
	_check(
		_same_stylebox(
			Design.scroll_theme().get_stylebox("grabber", "VScrollBar"),
			scroll_theme.get_stylebox("grabber", "VScrollBar")
		),
		"chrome.scroll.deterministic"
	)


# --- Determinism -----------------------------------------------------------

func _check_determinism() -> void:
	var first := Design.build()
	var second := Design.build()
	var signature_a := _theme_signature(first)
	var signature_b := _theme_signature(second)
	_check(not signature_a.is_empty(), "determinism.empty")
	_check(signature_a == signature_b, "determinism.signature")
	_check(first.default_font_size == Design.TYPE_BODY, "determinism.default_font_size=%d" % first.default_font_size)
	_check(
		_same_stylebox(first.get_stylebox("normal", "Button"), second.get_stylebox("normal", "Button")),
		"determinism.button_normal"
	)
	_check(
		_same_stylebox(first.get_stylebox("focus", "Button"), second.get_stylebox("focus", "Button")),
		"determinism.button_focus"
	)
	for type in [
		"Button", "Panel", "PanelContainer", "LineEdit", "TextEdit", "CheckBox",
		"CheckButton", "OptionButton", "SpinBox", "ScrollContainer", "VScrollBar",
		"HScrollBar", "PopupMenu", "TooltipPanel", "TabBar", "Tree", "ItemList",
		"ProgressBar", "HSlider", "VSlider", "Label", "RichTextLabel",
	]:
		_check(first.get_type_list().has(type), "determinism.coverage.%s" % type)
	_check(first.get_type_variation_base("PrimaryButton") == "Button", "determinism.variation.primary")
	_check(first.get_type_variation_base("GhostButton") == "Button", "determinism.variation.ghost")
	_check(first.get_type_variation_base("DangerButton") == "Button", "determinism.variation.danger")
	_check(first.get_type_variation_base("CardPanel") == "PanelContainer", "determinism.variation.card")

	# The light set is deterministic too, differs from dark, and uses the same
	# component factory: `build()` follows the mode while the explicit builders
	# ignore it.
	var light_first := Design.build_light()
	var light_second := Design.build_light()
	var light_signature_a := _theme_signature(light_first)
	var light_signature_b := _theme_signature(light_second)
	_check(not light_signature_a.is_empty(), "determinism.light.empty")
	_check(light_signature_a == light_signature_b, "determinism.light.signature")
	_check(light_signature_a != signature_a, "determinism.light.differs_from_dark")
	_check(
		light_first.get_type_list() == first.get_type_list(),
		"determinism.light.same_components"
	)
	_check(
		light_first.default_font_size == first.default_font_size,
		"determinism.light.same_font_size"
	)
	var dark_button := first.get_stylebox("normal", "Button") as StyleBoxFlat
	var light_button := light_first.get_stylebox("normal", "Button") as StyleBoxFlat
	_check(
		dark_button != null and light_button != null
			and dark_button.bg_color != light_button.bg_color,
		"determinism.mode_styleboxes_differ"
	)
	var dark_focus := first.get_stylebox("focus", "Button") as StyleBoxFlat
	var light_focus := light_first.get_stylebox("focus", "Button") as StyleBoxFlat
	_check(
		dark_focus != null and light_focus != null
			and dark_focus.border_color != light_focus.border_color,
		"determinism.mode_focus_differs"
	)

	# The high-contrast set is deterministic too, uses the same factory, and
	# differs from both shipped sets.
	var high_first := Design.build_high_contrast()
	var high_second := Design.build_high_contrast()
	var high_signature_a := _theme_signature(high_first)
	var high_signature_b := _theme_signature(high_second)
	_check(not high_signature_a.is_empty(), "determinism.high_contrast.empty")
	_check(
		high_signature_a == high_signature_b,
		"determinism.high_contrast.signature"
	)
	_check(
		high_signature_a != signature_a,
		"determinism.high_contrast.differs_from_dark"
	)
	_check(
		high_signature_a != light_signature_a,
		"determinism.high_contrast.differs_from_light"
	)
	_check(
		high_first.get_type_list() == first.get_type_list(),
		"determinism.high_contrast.same_components"
	)
	_check(
		high_first.default_font_size == first.default_font_size,
		"determinism.high_contrast.same_font_size"
	)
	var high_button := high_first.get_stylebox("normal", "Button") as StyleBoxFlat
	_check(
		dark_button != null and light_button != null and high_button != null
			and high_button.bg_color != dark_button.bg_color
			and high_button.bg_color != light_button.bg_color,
		"determinism.high_contrast.styleboxes_differ"
	)
	var high_focus := high_first.get_stylebox("focus", "Button") as StyleBoxFlat
	_check(
		high_focus != null and dark_focus != null and light_focus != null
			and high_focus.border_color != dark_focus.border_color
			and high_focus.border_color != light_focus.border_color,
		"determinism.high_contrast.focus_differs"
	)
	Design.set_mode(Design.MODE_LIGHT)
	_check(
		_theme_signature(Design.build()) == light_signature_a,
		"determinism.build_follows_mode"
	)
	_check(
		_theme_signature(Design.build_dark()) == signature_a,
		"determinism.build_dark_explicit"
	)
	Design.set_mode(Design.MODE_HIGH_CONTRAST)
	_check(
		_theme_signature(Design.build()) == high_signature_a,
		"determinism.build_high_contrast_follows_mode"
	)
	Design.set_mode(Design.MODE_DARK)
	_check(
		_theme_signature(Design.build()) == signature_a,
		"determinism.build_dark_active"
	)


## Stable text signature of every theme item: any drift in colours, font
## sizes, constants, stylebox metrics, or variations changes it.
func _theme_signature(theme: Theme) -> PackedStringArray:
	var lines := PackedStringArray()
	var types := theme.get_type_list()
	types.sort()
	for type in types:
		lines.append("type:%s" % type)
		var colors := theme.get_color_list(type)
		colors.sort()
		for item in colors:
			lines.append("color:%s/%s=%s" % [type, item, theme.get_color(item, type).to_html(true)])
		var font_sizes := theme.get_font_size_list(type)
		font_sizes.sort()
		for item in font_sizes:
			lines.append("font_size:%s/%s=%d" % [type, item, theme.get_font_size(item, type)])
		var constants := theme.get_constant_list(type)
		constants.sort()
		for item in constants:
			lines.append("constant:%s/%s=%d" % [type, item, theme.get_constant(item, type)])
		var styleboxes := theme.get_stylebox_list(type)
		styleboxes.sort()
		for item in styleboxes:
			lines.append("stylebox:%s/%s=%s" % [type, item, _style_signature(theme.get_stylebox(item, type))])
		lines.append("variation:%s=%s" % [type, str(theme.get_type_variation_base(type))])
	return lines


func _style_signature(style: StyleBox) -> String:
	var parts := PackedStringArray([style.get_class()])
	var minimum := style.get_minimum_size()
	parts.append("min=%.2f,%.2f" % [minimum.x, minimum.y])
	parts.append("margins=%.2f,%.2f,%.2f,%.2f" % [
		style.content_margin_left, style.content_margin_top,
		style.content_margin_right, style.content_margin_bottom,
	])
	if style is StyleBoxFlat:
		var flat := style as StyleBoxFlat
		parts.append("bg=%s" % flat.bg_color.to_html(true))
		parts.append("border=%s" % flat.border_color.to_html(true))
		parts.append("widths=%d,%d,%d,%d" % [
			flat.border_width_left, flat.border_width_top,
			flat.border_width_right, flat.border_width_bottom,
		])
		parts.append("radii=%d,%d,%d,%d" % [
			flat.corner_radius_top_left, flat.corner_radius_top_right,
			flat.corner_radius_bottom_right, flat.corner_radius_bottom_left,
		])
	elif style is StyleBoxLine:
		var line := style as StyleBoxLine
		parts.append("color=%s" % line.color.to_html(true))
		parts.append("thickness=%d" % line.thickness)
	return "|".join(parts)


func _same_stylebox(a: StyleBox, b: StyleBox) -> bool:
	if a == null or b == null:
		return false
	return _style_signature(a) == _style_signature(b)


# --- Contrast --------------------------------------------------------------

func _check_contrast() -> void:
	for theme_mode in Design.MODES:
		var tokens := Design.palette_for(theme_mode)
		var prefix := str(theme_mode) + "."
		# Primary text is the reading surface: AA everywhere, and AAA (7:1)
		# wherever the palette allows it - every shipped set clears it.
		_check_ratio(prefix + "text.surface", tokens["text"], tokens["surface"], AAA_NORMAL)
		_check_ratio(prefix + "text.bg", tokens["text"], tokens["bg"], AAA_NORMAL)
		_check_ratio(
			prefix + "text_muted.surface", tokens["text_muted"], tokens["surface"], AA_NORMAL
		)
		_check_ratio(prefix + "text_muted.bg", tokens["text_muted"], tokens["bg"], AA_NORMAL)
		# Faint placeholder / disabled copy is readable text: AA on every
		# surface it is used on, and still a visible step below muted.
		_check_ratio(prefix + "text_faint.surface", tokens["text_faint"], tokens["surface"], AA_NORMAL)
		_check_ratio(
			prefix + "text_faint.surface_alt", tokens["text_faint"], tokens["surface_alt"], AA_NORMAL
		)
		_check_ratio(prefix + "text_faint.bg", tokens["text_faint"], tokens["bg"], AA_NORMAL)
		var faint_gap := ContrastAudit.ratio(tokens["text_faint"], tokens["text_muted"])
		_check(faint_gap >= 1.2, "contrast.%stext_faint.distinct=%.3f" % [prefix, faint_gap])
		_check_ratio(
			prefix + "on_accent.accent", tokens["on_accent"], tokens["accent"], AA_NORMAL
		)
		_check_ratio(
			prefix + "accent.surface.large", tokens["accent"], tokens["surface"], AA_LARGE
		)
		_check_ratio(prefix + "accent.bg.large", tokens["accent"], tokens["bg"], AA_LARGE)
		_check_ratio(
			prefix + "focus.surface.large", tokens["focus"], tokens["surface"], AA_LARGE
		)
		_check_ratio(prefix + "focus.bg.large", tokens["focus"], tokens["bg"], AA_LARGE)

		# Accent is reserved for focus, selection, fills, and large text: no
		# normal-size font colour may be the accent.
		var theme: Theme
		match theme_mode:
			Design.MODE_LIGHT:
				theme = Design.build_light()
			Design.MODE_HIGH_CONTRAST:
				theme = Design.build_high_contrast()
			_:
				theme = Design.build_dark()
		for type in theme.get_type_list():
			for item in theme.get_color_list(type):
				if theme.get_color(item, type) != tokens["accent"]:
					continue
				if item.begins_with("font_") and item != "font_focus_color":
					_check(false, "%saccent.font_use:%s/%s" % [prefix, type, item])
		var focus_style := theme.get_stylebox("focus", "Button")
		_check(focus_style is StyleBoxFlat, prefix + "accent.focus.type")
		if focus_style is StyleBoxFlat:
			_check(
				(focus_style as StyleBoxFlat).border_color == tokens["focus"],
				prefix + "accent.focus.color"
			)


func _check_ratio(label: String, foreground: Color, background: Color, minimum: float) -> void:
	var value := ContrastAudit.ratio(foreground, background)
	_check(value >= minimum, "contrast.%s=%.3f<%.1f" % [label, value, minimum])


# --- Autoload --------------------------------------------------------------

func _check_autoload() -> void:
	var autoload = get_node_or_null("/root/UiTheme")
	if not _check(autoload != null, "autoload.node"):
		return
	var root_theme: Theme = get_tree().root.theme
	if not _check(root_theme != null, "autoload.root_theme"):
		return
	_check(autoload.applied_theme != null, "autoload.applied_theme")
	_check(root_theme == autoload.applied_theme, "autoload.same_theme")
	_check(
		root_theme.get_font_size("font_size", "Button") == Design.TYPE_BODY,
		"autoload.button_font_size=%d" % root_theme.get_font_size("font_size", "Button")
	)
	_check(root_theme.get_color("font_color", "Label") == Design.TEXT, "autoload.label_color")


# --- Light theme applies live ----------------------------------------------

func _check_light() -> void:
	var autoload = get_node_or_null("/root/UiTheme")
	if not _check(autoload != null, "light.autoload"):
		return
	var dark_theme: Theme = get_tree().root.theme
	if not _check(dark_theme != null, "light.dark_root"):
		return
	var dark_signature := _theme_signature(dark_theme)
	var dark_button := dark_theme.get_stylebox("normal", "Button") as StyleBoxFlat
	var applied := str(autoload.apply_mode(Design.MODE_LIGHT))
	_check(applied == Design.MODE_LIGHT, "light.mode=%s" % applied)
	_check(Design.mode() == Design.MODE_LIGHT, "light.static_mode")
	var light_theme: Theme = get_tree().root.theme
	if not _check(light_theme != null, "light.root"):
		return
	_check(light_theme == autoload.applied_theme, "light.same_theme")
	_check(
		_theme_signature(light_theme) == _theme_signature(Design.build_light()),
		"light.signature"
	)
	_check(_theme_signature(light_theme) != dark_signature, "light.differs_from_dark")
	var light_button := light_theme.get_stylebox("normal", "Button") as StyleBoxFlat
	_check(
		dark_button != null and light_button != null
			and dark_button.bg_color != light_button.bg_color,
		"light.styleboxes_differ"
	)
	_check(
		light_theme.get_color("font_color", "Label") == Design.LIGHT_TEXT,
		"light.label_color"
	)
	_check(
		light_theme.get_color("font_color", "Label") != Design.TEXT,
		"light.label_differs"
	)
	# The dark default is restored so later checks and the next open start
	# from the shipped look.
	autoload.apply_mode(Design.MODE_DARK)
	_check(Design.mode() == Design.MODE_DARK, "light.restore_mode")
	_check(get_tree().root.theme == autoload.applied_theme, "light.restore_theme")
	_check(
		get_tree().root.theme.get_color("font_color", "Label") == Design.TEXT,
		"light.restore_label_color"
	)


# --- High-contrast theme applies live --------------------------------------

func _check_high_contrast() -> void:
	var autoload = get_node_or_null("/root/UiTheme")
	if not _check(autoload != null, "high_contrast.autoload"):
		return
	var dark_theme: Theme = get_tree().root.theme
	if not _check(dark_theme != null, "high_contrast.dark_root"):
		return
	var dark_signature := _theme_signature(dark_theme)
	var dark_button := dark_theme.get_stylebox("normal", "Button") as StyleBoxFlat
	var light_theme := Design.build_light()
	var light_signature := _theme_signature(light_theme)
	var light_button := light_theme.get_stylebox("normal", "Button") as StyleBoxFlat
	var applied := str(autoload.apply_mode(Design.MODE_HIGH_CONTRAST))
	_check(applied == Design.MODE_HIGH_CONTRAST, "high_contrast.mode=%s" % applied)
	_check(
		Design.mode() == Design.MODE_HIGH_CONTRAST,
		"high_contrast.static_mode"
	)
	var high_theme: Theme = get_tree().root.theme
	if not _check(high_theme != null, "high_contrast.root"):
		return
	_check(high_theme == autoload.applied_theme, "high_contrast.same_theme")
	_check(
		_theme_signature(high_theme) == _theme_signature(Design.build_high_contrast()),
		"high_contrast.signature"
	)
	_check(
		_theme_signature(high_theme) != dark_signature,
		"high_contrast.differs_from_dark"
	)
	_check(
		_theme_signature(high_theme) != light_signature,
		"high_contrast.differs_from_light"
	)
	var high_button := high_theme.get_stylebox("normal", "Button") as StyleBoxFlat
	_check(
		dark_button != null and light_button != null and high_button != null
			and high_button.bg_color != dark_button.bg_color
			and high_button.bg_color != light_button.bg_color,
		"high_contrast.styleboxes_differ"
	)
	_check(
		high_theme.get_color("font_color", "Label") == Design.HC_TEXT,
		"high_contrast.label_color"
	)
	_check(
		high_theme.get_color("font_color", "Label") != Design.TEXT
			and high_theme.get_color("font_color", "Label") != Design.LIGHT_TEXT,
		"high_contrast.label_differs"
	)
	# The dark default is restored so later checks and the next open start
	# from the shipped look.
	autoload.apply_mode(Design.MODE_DARK)
	_check(Design.mode() == Design.MODE_DARK, "high_contrast.restore_mode")
	_check(
		get_tree().root.theme == autoload.applied_theme,
		"high_contrast.restore_theme"
	)
	_check(
		get_tree().root.theme.get_color("font_color", "Label") == Design.TEXT,
		"high_contrast.restore_label_color"
	)


# --- Controls --------------------------------------------------------------

func _check_controls() -> void:
	var button := Button.new()
	add_child(button)
	var panel := PanelContainer.new()
	add_child(panel)
	var label := Label.new()
	add_child(label)
	var line := LineEdit.new()
	add_child(line)
	var progress := ProgressBar.new()
	add_child(progress)
	# Theme propagation reaches controls added this frame on the next one.
	await get_tree().process_frame
	_check(
		button.get_theme_font_size("font_size") == Design.TYPE_BODY,
		"control.button.font_size=%d" % button.get_theme_font_size("font_size")
	)
	_check(button.get_theme_color("font_color") == Design.TEXT, "control.button.font_color")
	var normal := button.get_theme_stylebox("normal")
	_check(normal is StyleBoxFlat, "control.button.normal.type")
	if normal is StyleBoxFlat:
		_check((normal as StyleBoxFlat).bg_color == Design.SURFACE_ALT, "control.button.normal.bg")
	var focus := button.get_theme_stylebox("focus")
	_check(focus is StyleBoxFlat, "control.button.focus.type")
	if focus is StyleBoxFlat:
		var ring := focus as StyleBoxFlat
		_check(ring.border_width_left == 2, "control.button.focus.width=%d" % ring.border_width_left)
		_check(ring.border_color == Design.FOCUS, "control.button.focus.color")

	var panel_style := panel.get_theme_stylebox("panel")
	_check(panel_style is StyleBoxFlat, "control.panel.type")
	if panel_style is StyleBoxFlat:
		_check((panel_style as StyleBoxFlat).bg_color == Design.SURFACE, "control.panel.bg")

	_check(label.get_theme_color("font_color") == Design.TEXT, "control.label.color")
	_check(label.get_theme_font_size("font_size") == Design.TYPE_BODY, "control.label.font_size")

	var line_normal := line.get_theme_stylebox("normal")
	_check(line_normal is StyleBoxFlat, "control.line_edit.normal.type")
	if line_normal is StyleBoxFlat:
		_check((line_normal as StyleBoxFlat).bg_color == Design.SURFACE, "control.line_edit.normal.bg")
	var line_focus := line.get_theme_stylebox("focus")
	_check(line_focus is StyleBoxFlat, "control.line_edit.focus.type")
	if line_focus is StyleBoxFlat:
		_check((line_focus as StyleBoxFlat).border_width_left == 2, "control.line_edit.focus.width")

	var fill := progress.get_theme_stylebox("fill")
	_check(fill is StyleBoxFlat, "control.progress.fill.type")
	if fill is StyleBoxFlat:
		_check((fill as StyleBoxFlat).bg_color == Design.ACCENT, "control.progress.fill.bg")

	for control in [button, panel, label, line, progress]:
		control.queue_free()


# --- Overrides win ---------------------------------------------------------

func _check_overrides() -> void:
	var button := Button.new()
	add_child(button)
	var style_override := StyleBoxFlat.new()
	style_override.bg_color = Color.MAGENTA
	button.add_theme_stylebox_override("normal", style_override)
	_check(button.get_theme_stylebox("normal") == style_override, "override.stylebox")
	button.add_theme_color_override("font_color", Color.LIME)
	_check(button.get_theme_color("font_color") == Color.LIME, "override.color")
	button.add_theme_font_size_override("font_size", 99)
	_check(button.get_theme_font_size("font_size") == 99, "override.font_size")

	var panel := Panel.new()
	add_child(panel)
	var panel_override := StyleBoxFlat.new()
	panel_override.bg_color = Color.BLACK
	panel.add_theme_stylebox_override("panel", panel_override)
	_check(panel.get_theme_stylebox("panel") == panel_override, "override.panel")

	button.queue_free()
	panel.queue_free()
