extends Node

## Townsmith design system: palette, spacing, radii, type scale, and the
## global Theme factory (docs/13 §7, docs/102).
##
## Registered as the `UiTheme` autoload. `_ready()` assigns `build()` to the
## scene-tree root. Godot propagates a Window theme to its direct Control
## children and down Control chains, so Control-rooted scenes inherit the
## dark dashboard look automatically; UI under a CanvasLayer keeps its local
## styling until that surface is migrated. A Theme is only a fallback:
## per-control `add_theme_*_override` calls still win, which keeps the existing
## hand-styled panels working while surfaces migrate one at a time.
##
## Everything here is pure and deterministic: no file, network, clock, or RNG
## access, and every stylebox is rebuilt from the same tokens. The headless
## contract (`ui_theme_smoke.gd`, `scripts/smoke_ui_theme.sh`) pins the tokens,
## builds twice, and checks WCAG AA contrast.
##
## Component presets are public so later migrations can reuse them instead of
## inventing local colours:
##   UiTheme.box(fill, border, width, radius, margins)
##   UiTheme.card() / UiTheme.card_padded() / UiTheme.modal()
##   UiTheme.focus_ring() / UiTheme.input() / UiTheme.input_focus()
##   UiTheme.tooltip()
##   UiTheme.panel_header_style() / UiTheme.panel_body_style()
##   UiTheme.apply_panel(panel)
##   UiTheme.row_style("normal" | "hover" | "focus" | "selected")
##   UiTheme.section_label(label) / UiTheme.close_button_style()
##   UiTheme.button_styles("primary" | "secondary" | "ghost" | "danger")
##   UiTheme.button_colors("primary" | "secondary" | "ghost" | "danger")
## A Button can also opt into a preset with `theme_type_variation` set to
## "PrimaryButton", "GhostButton", or "DangerButton"; "CardPanel" is the
## padded PanelContainer variation.

# --- Palette (dark dashboard) ---------------------------------------------
## App background behind every surface.
const BG := Color("0e1318")
## Default card / panel fill.
const SURFACE := Color("151c23")
## Secondary fill: inputs, list rows, resting buttons.
const SURFACE_ALT := Color("1b242d")
## Raised fill: popups, hovered rows.
const SURFACE_RAISED := Color("212c36")
## Hairline borders and separators.
const BORDER := Color("2c3945")
## Emphasised borders and scrollbar grabs.
const BORDER_STRONG := Color("3a4a59")
## Primary text.
const TEXT := Color("e8edf2")
## Secondary text: still AA on every surface.
const TEXT_MUTED := Color("9aa7b4")
## Decorative / disabled text only; never body copy.
const TEXT_FAINT := Color("6c7a88")
## Brand accent: focus, selection, primary fills, large text only.
const ACCENT := Color("e8b453")
const ACCENT_HOVER := Color("f3c56a")
const ACCENT_PRESSED := Color("d19e3e")
## Text and icons drawn on an accent fill.
const ON_ACCENT := Color("1a1305")
const DANGER := Color("e06a5f")
const SUCCESS := Color("62c186")
const INFO := Color("6fb3e0")
## Focus indicator (same gold as the accent; pinned separately so a future
## palette can diverge them).
const FOCUS := Color("f3c56a")

# --- Spacing scale (px at 100% UI scale) -----------------------------------
const SPACE_XS := 4
const SPACE_S := 8
const SPACE_M := 12
const SPACE_L := 16
const SPACE_XL := 24
const SPACE_XXL := 32

# --- Corner radii ----------------------------------------------------------
const RADIUS_SMALL := 6
const RADIUS_CARD := 10
const RADIUS_MODAL := 14

# --- Type scale (px at 100% UI scale) --------------------------------------
const TYPE_CAPTION := 11
const TYPE_SMALL := 12
const TYPE_BODY := 14
const TYPE_TITLE := 16
const TYPE_HEADING := 20
const TYPE_DISPLAY := 28

# --- Component constants ---------------------------------------------------
const BUTTON_MARGINS := Vector4(SPACE_M, SPACE_S, SPACE_M, SPACE_S)
const INPUT_MARGINS := Vector4(SPACE_S, SPACE_XS, SPACE_S, SPACE_XS)
const CARD_MARGINS := Vector4(SPACE_L, SPACE_M, SPACE_L, SPACE_M)
const TOOLTIP_MARGINS := Vector4(SPACE_S, SPACE_XS, SPACE_S, SPACE_XS)
const CHECK_MARGINS := Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)
const ROW_MARGINS := Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)

# --- Button kinds ----------------------------------------------------------
const BUTTON_PRIMARY := "primary"
const BUTTON_SECONDARY := "secondary"
const BUTTON_GHOST := "ghost"
const BUTTON_DANGER := "danger"

# --- Row states ------------------------------------------------------------
const ROW_NORMAL := "normal"
const ROW_HOVER := "hover"
const ROW_FOCUS := "focus"
const ROW_SELECTED := "selected"

## The Theme this autoload applied to the root, exposed for diagnostics and
## the headless contract.
var applied_theme: Theme


func _ready() -> void:
	var tree := get_tree()
	if tree == null or tree.root == null:
		return
	applied_theme = build()
	tree.root.theme = applied_theme


# --- Token views -----------------------------------------------------------

## Palette keyed by the token names used in the docs table.
static func palette() -> Dictionary:
	return {
		"bg": BG,
		"surface": SURFACE,
		"surface_alt": SURFACE_ALT,
		"surface_raised": SURFACE_RAISED,
		"border": BORDER,
		"border_strong": BORDER_STRONG,
		"text": TEXT,
		"text_muted": TEXT_MUTED,
		"text_faint": TEXT_FAINT,
		"accent": ACCENT,
		"accent_hover": ACCENT_HOVER,
		"accent_pressed": ACCENT_PRESSED,
		"on_accent": ON_ACCENT,
		"danger": DANGER,
		"success": SUCCESS,
		"info": INFO,
		"focus": FOCUS,
	}


## Spacing scale, smallest to largest.
static func spacing() -> Dictionary:
	return {"xs": SPACE_XS, "s": SPACE_S, "m": SPACE_M, "l": SPACE_L, "xl": SPACE_XL, "xxl": SPACE_XXL}


## Corner radii.
static func radii() -> Dictionary:
	return {"small": RADIUS_SMALL, "card": RADIUS_CARD, "modal": RADIUS_MODAL}


## Type scale, smallest to largest.
static func type_scale() -> Dictionary:
	return {
		"caption": TYPE_CAPTION,
		"small": TYPE_SMALL,
		"body": TYPE_BODY,
		"title": TYPE_TITLE,
		"heading": TYPE_HEADING,
		"display": TYPE_DISPLAY,
	}


# --- StyleBox helpers ------------------------------------------------------

## Base stylebox: fill, border, corner radius, and content margins.
static func box(
	fill: Color,
	border_color: Color = Color.TRANSPARENT,
	border_width: int = 0,
	radius: int = RADIUS_SMALL,
	margins: Vector4 = BUTTON_MARGINS
) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border_color
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(radius)
	style.content_margin_left = margins.x
	style.content_margin_top = margins.y
	style.content_margin_right = margins.z
	style.content_margin_bottom = margins.w
	style.anti_aliasing = true
	return style


## Unpadded card surface. Zero content margins keep the global Panel fallback
## layout-neutral; use `card_padded()` when the surface owns its padding.
static func card() -> StyleBoxFlat:
	return box(SURFACE, BORDER, 1, RADIUS_CARD, Vector4.ZERO)


## Card surface with the standard interior padding.
static func card_padded() -> StyleBoxFlat:
	return box(SURFACE, BORDER, 1, RADIUS_CARD, CARD_MARGINS)


## Dialog / popup surface.
static func modal() -> StyleBoxFlat:
	return box(SURFACE_ALT, BORDER_STRONG, 1, RADIUS_MODAL, Vector4.ZERO)


## Two-pixel accent focus ring. The fill stays transparent so it draws over the
## control's own stylebox.
static func focus_ring(radius: int = RADIUS_SMALL) -> StyleBoxFlat:
	return box(Color.TRANSPARENT, FOCUS, 2, radius, Vector4.ZERO)


## Text-field resting style.
static func input() -> StyleBoxFlat:
	return box(SURFACE, BORDER, 1, RADIUS_SMALL, INPUT_MARGINS)


## Text-field focused style: same fill, stronger 2 px border.
static func input_focus() -> StyleBoxFlat:
	return box(SURFACE, FOCUS, 2, RADIUS_SMALL, INPUT_MARGINS)


## Tooltip surface.
static func tooltip() -> StyleBoxFlat:
	return box(SURFACE_RAISED, BORDER_STRONG, 1, RADIUS_SMALL, TOOLTIP_MARGINS)


# --- Panel chrome ----------------------------------------------------------

## Header strip for a panel or modal: raised fill, a single hairline bottom
## border, top-rounded corners, and compact horizontal padding.
static func panel_header_style() -> StyleBoxFlat:
	var style := box(
		SURFACE_ALT, BORDER, 1, RADIUS_CARD,
		Vector4(SPACE_L, SPACE_S, SPACE_L, SPACE_S)
	)
	style.border_width_top = 0
	style.border_width_left = 0
	style.border_width_right = 0
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	return style


## Body surface for a panel: card fill, hairline border, and standard padding.
static func panel_body_style() -> StyleBoxFlat:
	return box(SURFACE, BORDER, 1, RADIUS_CARD, CARD_MARGINS)


## List-row surface for one interaction state. Unknown states fall back to the
## resting row, and "pressed" maps to the selected row so Button state names can
## be passed straight through. Rows add horizontal breathing room only, so a
## migrated panel keeps its existing row heights.
static func row_style(state: String = ROW_NORMAL) -> StyleBoxFlat:
	var margins := Vector4(SPACE_XS, 0, SPACE_XS, 0)
	match state:
		ROW_HOVER:
			return box(SURFACE_ALT, BORDER_STRONG, 1, RADIUS_SMALL, margins)
		ROW_FOCUS:
			return box(Color(ACCENT, 0.12), FOCUS, 2, RADIUS_SMALL, margins)
		ROW_SELECTED, "pressed":
			return box(Color(ACCENT, 0.18), ACCENT, 1, RADIUS_SMALL, margins)
		_:
			return box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, margins)


## Turn an existing Label into a muted section heading (and set its text when
## one is given). Returns the same label so callers can keep their own setup.
static func section_label(label: Label, text: String = "") -> Label:
	if label == null:
		return label
	if not text.is_empty():
		label.text = text
	label.add_theme_color_override("font_color", TEXT_MUTED)
	label.add_theme_font_size_override("font_size", TYPE_SMALL)
	return label


## Resting surface for a compact close button in a panel header. Pair it with
## `button_styles(BUTTON_GHOST)` for the interactive states.
static func close_button_style() -> StyleBoxFlat:
	return box(SURFACE_ALT, BORDER, 1, RADIUS_SMALL, Vector4(SPACE_S, SPACE_XS, SPACE_S, SPACE_XS))


## Apply the shared panel body chrome to a PanelContainer and return it.
static func apply_panel(panel: PanelContainer) -> PanelContainer:
	if panel != null:
		panel.add_theme_stylebox_override("panel", panel_body_style())
	return panel


# --- Button presets --------------------------------------------------------

## Stylebox set for one button kind, keyed by the Button state names.
static func button_styles(kind: String = BUTTON_SECONDARY) -> Dictionary:
	match kind:
		BUTTON_PRIMARY:
			return {
				"normal": box(ACCENT, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"hover": box(ACCENT_HOVER, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"pressed": box(ACCENT_PRESSED, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"disabled": box(SURFACE_ALT, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"focus": box(Color.TRANSPARENT, ON_ACCENT, 2, RADIUS_SMALL, Vector4.ZERO),
			}
		BUTTON_GHOST:
			return {
				"normal": box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"hover": box(SURFACE_ALT, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"pressed": box(SURFACE_RAISED, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"disabled": box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"focus": focus_ring(),
			}
		BUTTON_DANGER:
			return {
				"normal": box(SURFACE_ALT, DANGER, 1, RADIUS_SMALL, BUTTON_MARGINS),
				"hover": box(DANGER, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"pressed": box(DANGER.darkened(0.12), Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"disabled": box(SURFACE_ALT, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"focus": focus_ring(),
			}
		_:
			return {
				"normal": box(SURFACE_ALT, BORDER, 1, RADIUS_SMALL, BUTTON_MARGINS),
				"hover": box(SURFACE_RAISED, BORDER_STRONG, 1, RADIUS_SMALL, BUTTON_MARGINS),
				"pressed": box(SURFACE, BORDER_STRONG, 1, RADIUS_SMALL, BUTTON_MARGINS),
				"disabled": box(SURFACE, BORDER, 1, RADIUS_SMALL, BUTTON_MARGINS),
				"focus": focus_ring(),
			}


## Font colours for one button kind, keyed by the Button colour item names.
static func button_colors(kind: String = BUTTON_SECONDARY) -> Dictionary:
	match kind:
		BUTTON_PRIMARY:
			return {
				"font_color": ON_ACCENT,
				"font_hover_color": ON_ACCENT,
				"font_pressed_color": ON_ACCENT,
				"font_hover_pressed_color": ON_ACCENT,
				"font_focus_color": ON_ACCENT,
				"font_disabled_color": TEXT_FAINT,
			}
		BUTTON_GHOST:
			return {
				"font_color": TEXT_MUTED,
				"font_hover_color": TEXT,
				"font_pressed_color": TEXT,
				"font_hover_pressed_color": TEXT,
				"font_focus_color": TEXT,
				"font_disabled_color": TEXT_FAINT,
			}
		BUTTON_DANGER:
			return {
				"font_color": DANGER,
				"font_hover_color": ON_ACCENT,
				"font_pressed_color": ON_ACCENT,
				"font_hover_pressed_color": ON_ACCENT,
				"font_focus_color": DANGER,
				"font_disabled_color": TEXT_FAINT,
			}
		_:
			return {
				"font_color": TEXT,
				"font_hover_color": TEXT,
				"font_pressed_color": TEXT,
				"font_hover_pressed_color": TEXT,
				"font_focus_color": TEXT,
				"font_disabled_color": TEXT_FAINT,
			}


## Theme type variation for a button kind ("" for the base Button style).
static func button_variation(kind: String) -> String:
	match kind:
		BUTTON_PRIMARY:
			return "PrimaryButton"
		BUTTON_GHOST:
			return "GhostButton"
		BUTTON_DANGER:
			return "DangerButton"
		_:
			return ""


# --- Theme factory ---------------------------------------------------------

## Build the complete dark dashboard Theme. Pure and deterministic: two calls
## return themes with identical item values.
static func build() -> Theme:
	var theme := Theme.new()
	theme.default_font_size = TYPE_BODY
	_apply_buttons(theme)
	_apply_checks(theme)
	_apply_option_button(theme)
	_apply_spin_box(theme)
	_apply_text_inputs(theme)
	_apply_panels(theme)
	_apply_popup_menu(theme)
	_apply_tooltip(theme)
	_apply_tab_bar(theme)
	_apply_tree(theme)
	_apply_item_list(theme)
	_apply_progress_bar(theme)
	_apply_sliders(theme)
	_apply_scroll(theme)
	_apply_labels(theme)
	_apply_rich_text(theme)
	_apply_variations(theme)
	return theme


static func _apply_buttons(theme: Theme) -> void:
	var styles := button_styles(BUTTON_SECONDARY)
	for state in styles:
		theme.set_stylebox(state, "Button", styles[state])
	var colors := button_colors(BUTTON_SECONDARY)
	for item in colors:
		theme.set_color(item, "Button", colors[item])
	theme.set_font_size("font_size", "Button", TYPE_BODY)


static func _apply_checks(theme: Theme) -> void:
	for type in ["CheckBox", "CheckButton"]:
		theme.set_stylebox("normal", type, box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, CHECK_MARGINS))
		theme.set_stylebox("hover", type, box(Color(SURFACE_ALT, 0.7), Color.TRANSPARENT, 0, RADIUS_SMALL, CHECK_MARGINS))
		theme.set_stylebox("pressed", type, box(SURFACE_ALT, Color.TRANSPARENT, 0, RADIUS_SMALL, CHECK_MARGINS))
		theme.set_stylebox("hover_pressed", type, box(SURFACE_RAISED, Color.TRANSPARENT, 0, RADIUS_SMALL, CHECK_MARGINS))
		theme.set_stylebox("disabled", type, box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, CHECK_MARGINS))
		theme.set_stylebox("focus", type, focus_ring())
		theme.set_color("font_color", type, TEXT)
		theme.set_color("font_hover_color", type, TEXT)
		theme.set_color("font_pressed_color", type, TEXT)
		theme.set_color("font_hover_pressed_color", type, TEXT)
		theme.set_color("font_focus_color", type, TEXT)
		theme.set_color("font_disabled_color", type, TEXT_FAINT)
		theme.set_font_size("font_size", type, TYPE_BODY)
	theme.set_color("checkbox_checked_color", "CheckBox", ACCENT)
	theme.set_color("checkbox_unchecked_color", "CheckBox", BORDER_STRONG)
	theme.set_color("button_checked_color", "CheckButton", ACCENT)
	theme.set_color("button_unchecked_color", "CheckButton", BORDER_STRONG)


static func _apply_option_button(theme: Theme) -> void:
	var styles := button_styles(BUTTON_SECONDARY)
	for state in styles:
		theme.set_stylebox(state, "OptionButton", styles[state])
		if state != "focus":
			theme.set_stylebox("%s_mirrored" % state, "OptionButton", styles[state])
	var colors := button_colors(BUTTON_SECONDARY)
	for item in colors:
		theme.set_color(item, "OptionButton", colors[item])
	theme.set_font_size("font_size", "OptionButton", TYPE_BODY)


static func _apply_spin_box(theme: Theme) -> void:
	var normal := box(SURFACE_ALT, Color.TRANSPARENT, 0, RADIUS_SMALL, Vector4.ZERO)
	var hovered := box(SURFACE_RAISED, Color.TRANSPARENT, 0, RADIUS_SMALL, Vector4.ZERO)
	var pressed := box(ACCENT_PRESSED, Color.TRANSPARENT, 0, RADIUS_SMALL, Vector4.ZERO)
	var disabled := box(SURFACE, Color.TRANSPARENT, 0, RADIUS_SMALL, Vector4.ZERO)
	for prefix in ["up", "down"]:
		theme.set_stylebox("%s_background" % prefix, "SpinBox", normal)
		theme.set_stylebox("%s_background_hovered" % prefix, "SpinBox", hovered)
		theme.set_stylebox("%s_background_pressed" % prefix, "SpinBox", pressed)
		theme.set_stylebox("%s_background_disabled" % prefix, "SpinBox", disabled)
		theme.set_color("%s_icon_modulate" % prefix, "SpinBox", TEXT_MUTED)
		theme.set_color("%s_hover_icon_modulate" % prefix, "SpinBox", TEXT)
		theme.set_color("%s_pressed_icon_modulate" % prefix, "SpinBox", ON_ACCENT)
		theme.set_color("%s_disabled_icon_modulate" % prefix, "SpinBox", TEXT_FAINT)
	var field_separator := StyleBoxLine.new()
	field_separator.vertical = true
	field_separator.thickness = 1
	field_separator.color = BORDER
	field_separator.content_margin_left = SPACE_XS
	field_separator.content_margin_right = SPACE_XS
	theme.set_stylebox("field_and_buttons_separator", "SpinBox", field_separator)
	var button_separator := StyleBoxLine.new()
	button_separator.vertical = false
	button_separator.thickness = 1
	button_separator.color = BORDER
	theme.set_stylebox("up_down_buttons_separator", "SpinBox", button_separator)


static func _apply_text_inputs(theme: Theme) -> void:
	theme.set_stylebox("normal", "LineEdit", input())
	theme.set_stylebox("focus", "LineEdit", input_focus())
	theme.set_stylebox("read_only", "LineEdit", box(SURFACE_ALT, BORDER, 1, RADIUS_SMALL, INPUT_MARGINS))
	theme.set_color("font_color", "LineEdit", TEXT)
	theme.set_color("font_placeholder_color", "LineEdit", TEXT_FAINT)
	theme.set_color("font_uneditable_color", "LineEdit", TEXT_MUTED)
	theme.set_color("font_selected_color", "LineEdit", TEXT)
	theme.set_color("caret_color", "LineEdit", ACCENT)
	theme.set_color("selection_color", "LineEdit", Color(ACCENT, 0.35))
	theme.set_color("clear_button_color", "LineEdit", TEXT_MUTED)
	theme.set_color("clear_button_color_pressed", "LineEdit", ACCENT)
	theme.set_font_size("font_size", "LineEdit", TYPE_BODY)

	theme.set_stylebox("normal", "TextEdit", input())
	theme.set_stylebox("focus", "TextEdit", input_focus())
	theme.set_stylebox("read_only", "TextEdit", box(SURFACE_ALT, BORDER, 1, RADIUS_SMALL, INPUT_MARGINS))
	theme.set_color("font_color", "TextEdit", TEXT)
	theme.set_color("font_readonly_color", "TextEdit", TEXT_MUTED)
	theme.set_color("font_placeholder_color", "TextEdit", TEXT_FAINT)
	theme.set_color("font_selected_color", "TextEdit", TEXT)
	theme.set_color("selection_color", "TextEdit", Color(ACCENT, 0.35))
	theme.set_color("current_line_color", "TextEdit", Color(SURFACE_ALT, 0.6))
	theme.set_color("caret_color", "TextEdit", ACCENT)
	theme.set_color("caret_background_color", "TextEdit", Color.TRANSPARENT)
	theme.set_color("word_highlighted_color", "TextEdit", Color(INFO, 0.25))
	theme.set_color("search_result_color", "TextEdit", Color(ACCENT, 0.25))
	theme.set_color("search_result_border_color", "TextEdit", ACCENT)
	theme.set_font_size("font_size", "TextEdit", TYPE_BODY)


static func _apply_panels(theme: Theme) -> void:
	theme.set_stylebox("panel", "Panel", card())
	theme.set_stylebox("panel", "PanelContainer", card())
	theme.set_stylebox("panel", "PopupPanel", modal())
	theme.set_stylebox("panel", "AcceptDialog", modal())


static func _apply_popup_menu(theme: Theme) -> void:
	theme.set_stylebox("panel", "PopupMenu", box(SURFACE_RAISED, BORDER_STRONG, 1, RADIUS_CARD, Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)))
	theme.set_stylebox("hover", "PopupMenu", box(Color(ACCENT, 0.16), Color.TRANSPARENT, 0, RADIUS_SMALL, Vector4(SPACE_S, SPACE_XS, SPACE_S, SPACE_XS)))
	var separator := StyleBoxLine.new()
	separator.thickness = 1
	separator.color = BORDER
	separator.content_margin_top = SPACE_XS
	separator.content_margin_bottom = SPACE_XS
	theme.set_stylebox("separator", "PopupMenu", separator)
	theme.set_color("font_color", "PopupMenu", TEXT)
	theme.set_color("font_hover_color", "PopupMenu", TEXT)
	theme.set_color("font_accelerator_color", "PopupMenu", TEXT_FAINT)
	theme.set_color("font_disabled_color", "PopupMenu", TEXT_FAINT)
	theme.set_color("font_separator_color", "PopupMenu", TEXT_MUTED)
	theme.set_font_size("font_size", "PopupMenu", TYPE_BODY)
	theme.set_font_size("font_separator_size", "PopupMenu", TYPE_SMALL)


static func _apply_tooltip(theme: Theme) -> void:
	theme.set_stylebox("panel", "TooltipPanel", tooltip())
	theme.set_color("font_color", "TooltipLabel", TEXT)
	theme.set_font_size("font_size", "TooltipLabel", TYPE_SMALL)


static func _apply_tab_bar(theme: Theme) -> void:
	var margins := Vector4(SPACE_M, SPACE_XS, SPACE_M, SPACE_XS)
	var selected := box(SURFACE_ALT, BORDER, 1, RADIUS_SMALL, margins)
	selected.corner_radius_bottom_left = 0
	selected.corner_radius_bottom_right = 0
	var hovered := box(SURFACE, Color.TRANSPARENT, 0, RADIUS_SMALL, margins)
	hovered.corner_radius_bottom_left = 0
	hovered.corner_radius_bottom_right = 0
	theme.set_stylebox("tab_selected", "TabBar", selected)
	theme.set_stylebox("tab_hovered", "TabBar", hovered)
	theme.set_stylebox("tab_unselected", "TabBar", box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, margins))
	theme.set_stylebox("tab_disabled", "TabBar", box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, margins))
	theme.set_stylebox("tab_focus", "TabBar", focus_ring())
	theme.set_color("font_selected_color", "TabBar", TEXT)
	theme.set_color("font_hovered_color", "TabBar", TEXT)
	theme.set_color("font_unselected_color", "TabBar", TEXT_MUTED)
	theme.set_color("font_disabled_color", "TabBar", TEXT_FAINT)
	theme.set_font_size("font_size", "TabBar", TYPE_BODY)


static func _apply_tree(theme: Theme) -> void:
	theme.set_stylebox("panel", "Tree", box(SURFACE, BORDER, 1, RADIUS_CARD, Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)))
	theme.set_stylebox("focus", "Tree", focus_ring())
	theme.set_stylebox("hovered", "Tree", box(SURFACE_ALT, Color.TRANSPARENT, 0, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("selected", "Tree", box(Color(ACCENT, 0.14), Color.TRANSPARENT, 0, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("selected_focus", "Tree", box(Color(ACCENT, 0.22), ACCENT, 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("cursor", "Tree", box(Color(ACCENT, 0.1), ACCENT, 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("cursor_unfocused", "Tree", box(SURFACE_ALT, BORDER, 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("title_button_normal", "Tree", box(SURFACE_ALT, BORDER, 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("title_button_hover", "Tree", box(SURFACE_RAISED, BORDER_STRONG, 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("title_button_pressed", "Tree", box(SURFACE, BORDER_STRONG, 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_color("font_color", "Tree", TEXT)
	theme.set_color("font_selected_color", "Tree", TEXT)
	theme.set_color("font_disabled_color", "Tree", TEXT_FAINT)
	theme.set_color("guide_color", "Tree", BORDER)
	theme.set_font_size("font_size", "Tree", TYPE_BODY)


static func _apply_item_list(theme: Theme) -> void:
	theme.set_stylebox("panel", "ItemList", box(SURFACE, BORDER, 1, RADIUS_CARD, Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)))
	theme.set_stylebox("focus", "ItemList", focus_ring())
	theme.set_stylebox("hovered", "ItemList", box(SURFACE_ALT, Color.TRANSPARENT, 0, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("selected", "ItemList", box(Color(ACCENT, 0.14), Color.TRANSPARENT, 0, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("selected_focus", "ItemList", box(Color(ACCENT, 0.22), ACCENT, 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("cursor", "ItemList", box(Color(ACCENT, 0.1), ACCENT, 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("cursor_unfocused", "ItemList", box(SURFACE_ALT, BORDER, 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_color("font_color", "ItemList", TEXT)
	theme.set_color("font_selected_color", "ItemList", TEXT)
	theme.set_color("guide_color", "ItemList", BORDER)
	theme.set_font_size("font_size", "ItemList", TYPE_BODY)


static func _apply_progress_bar(theme: Theme) -> void:
	var margins := Vector4(0, SPACE_XS, 0, SPACE_XS)
	theme.set_stylebox("background", "ProgressBar", box(SURFACE_ALT, BORDER, 1, RADIUS_SMALL, margins))
	theme.set_stylebox("fill", "ProgressBar", box(ACCENT, Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
	theme.set_color("font_color", "ProgressBar", TEXT)
	theme.set_font_size("font_size", "ProgressBar", TYPE_SMALL)


static func _apply_sliders(theme: Theme) -> void:
	var margins := Vector4(0, SPACE_XS, 0, SPACE_XS)
	for type in ["HSlider", "VSlider"]:
		theme.set_stylebox("slider", type, box(SURFACE_ALT, BORDER, 1, RADIUS_SMALL, margins))
		theme.set_stylebox("grabber_area", type, box(ACCENT, Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
		theme.set_stylebox("grabber_area_highlight", type, box(ACCENT_HOVER, Color.TRANSPARENT, 0, RADIUS_SMALL, margins))


static func _apply_scroll(theme: Theme) -> void:
	var margins := Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)
	for type in ["VScrollBar", "HScrollBar"]:
		theme.set_stylebox("scroll", type, box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
		theme.set_stylebox("scroll_focus", type, focus_ring())
		theme.set_stylebox("grabber", type, box(BORDER_STRONG, Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
		theme.set_stylebox("grabber_highlight", type, box(TEXT_FAINT, Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
		theme.set_stylebox("grabber_pressed", type, box(TEXT_MUTED, Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
	theme.set_stylebox("panel", "ScrollContainer", box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, Vector4.ZERO))
	theme.set_stylebox("focus", "ScrollContainer", focus_ring())


static func _apply_labels(theme: Theme) -> void:
	theme.set_stylebox("normal", "Label", StyleBoxEmpty.new())
	theme.set_color("font_color", "Label", TEXT)
	theme.set_font_size("font_size", "Label", TYPE_BODY)


static func _apply_rich_text(theme: Theme) -> void:
	theme.set_stylebox("normal", "RichTextLabel", StyleBoxEmpty.new())
	theme.set_stylebox("focus", "RichTextLabel", focus_ring())
	theme.set_color("default_color", "RichTextLabel", TEXT)
	theme.set_color("font_selected_color", "RichTextLabel", TEXT)
	theme.set_color("selection_color", "RichTextLabel", Color(ACCENT, 0.35))
	theme.set_font_size("normal_font_size", "RichTextLabel", TYPE_BODY)
	theme.set_font_size("bold_font_size", "RichTextLabel", TYPE_BODY)
	theme.set_font_size("italics_font_size", "RichTextLabel", TYPE_BODY)
	theme.set_font_size("bold_italics_font_size", "RichTextLabel", TYPE_BODY)
	theme.set_font_size("mono_font_size", "RichTextLabel", TYPE_BODY)


static func _apply_variations(theme: Theme) -> void:
	for kind in [BUTTON_PRIMARY, BUTTON_GHOST, BUTTON_DANGER]:
		var variation := button_variation(kind)
		if variation.is_empty():
			continue
		theme.set_type_variation(variation, "Button")
		var styles := button_styles(kind)
		for state in styles:
			theme.set_stylebox(state, variation, styles[state])
		var colors := button_colors(kind)
		for item in colors:
			theme.set_color(item, variation, colors[item])
	theme.set_type_variation("CardPanel", "PanelContainer")
	theme.set_stylebox("panel", "CardPanel", card_padded())
