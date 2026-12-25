extends Node

## Townsmith design system: palette, spacing, radii, type scale, and the
## global Theme factory (docs/13 §7, docs/102).
##
## Registered as the `UiTheme` autoload. `_ready()` loads the persisted theme
## mode and assigns `build()` to the scene-tree root. Godot propagates a Window
## theme to its direct Control children and down Control chains, so
## Control-rooted scenes inherit the dashboard look automatically; UI under a
## CanvasLayer keeps its local styling until that surface is migrated. A Theme
## is only a fallback: per-control `add_theme_*_override` calls still win, which
## keeps the existing hand-styled panels working while surfaces migrate one at
## a time.
##
## Three token sets share one component factory: the default dark dashboard,
## a light variant for accessibility (docs/13 §7: "Default to dark for long
## sessions; light for accessibility"), and a maximum-contrast variant on pure
## black/white surfaces for low-vision and high-contrast users. `build()`
## follows `mode()`; `build_dark()`/`build_light()`/`build_high_contrast()`
## always build one explicit set. `set_mode()` is the pure selector,
## `apply_mode()` is the autoload method that re-applies the root theme live.
## The dark `const` tokens below stay the default values external call sites
## read; runtime helpers resolve the active mode instead.
##
## Everything here is pure and deterministic: no file, network, clock, or RNG
## access, and every stylebox is rebuilt from the same tokens. The headless
## contract (`ui_theme_smoke.gd`, `scripts/smoke_ui_theme.sh`) pins all three
## token sets, builds each theme twice, and checks WCAG AA contrast in every
## mode (AAA for primary text where the palette allows).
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
##   UiTheme.scroll_theme()
##   UiTheme.button_styles("primary" | "secondary" | "ghost" | "danger")
##   UiTheme.button_colors("primary" | "secondary" | "ghost" | "danger")
## A Button can also opt into a preset with `theme_type_variation` set to
## "PrimaryButton", "GhostButton", or "DangerButton"; "CardPanel" is the
## padded PanelContainer variation.

const MenuSettings = preload("res://menu_settings.gd")
const PackTheme = preload("res://pack_theme.gd")

# --- Theme modes -----------------------------------------------------------
const MODE_DARK := "dark"
const MODE_LIGHT := "light"
const MODE_HIGH_CONTRAST := "high_contrast"
## Display order for consumers that iterate every mode; the Settings row uses
## `MenuSettings.UI_THEME_MODES` for its own UI order.
const MODES := [MODE_DARK, MODE_LIGHT, MODE_HIGH_CONTRAST]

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
## Disabled / placeholder text. Still readable: 5.08:1 on surface, 4.64:1 on
## surface_alt, and 5.51:1 on bg (WCAG AA), while staying one visible step
## below text_muted (1.38:1 between the two).
const TEXT_FAINT := Color("818d99")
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

# --- Palette (light) -------------------------------------------------------
## Warm paper background. The same amber family as the dark set, darkened so
## every text token clears WCAG AA on the light surfaces.
const LIGHT_BG := Color("f2efe6")
const LIGHT_SURFACE := Color("fffdf8")
const LIGHT_SURFACE_ALT := Color("ece6da")
const LIGHT_SURFACE_RAISED := Color("e0d8c8")
const LIGHT_BORDER := Color("cdc4b1")
const LIGHT_BORDER_STRONG := Color("a3977f")
const LIGHT_TEXT := Color("1b1915")
const LIGHT_TEXT_MUTED := Color("5a544a")
## Disabled / placeholder text on the light set: 5.66:1 on surface, 4.63:1 on
## surface_alt, and 5.01:1 on bg, one visible step below light text_muted.
const LIGHT_TEXT_FAINT := Color("6c655a")
const LIGHT_ACCENT := Color("8a5a00")
const LIGHT_ACCENT_HOVER := Color("a56b00")
const LIGHT_ACCENT_PRESSED := Color("6d4700")
const LIGHT_ON_ACCENT := Color("fff8ec")
const LIGHT_DANGER := Color("b3261e")
const LIGHT_SUCCESS := Color("1e6b3a")
const LIGHT_INFO := Color("1d5b8c")
const LIGHT_FOCUS := Color("6d4700")

# --- Palette (high contrast) ------------------------------------------------
## Maximum-contrast variant: pure black surfaces, white text, white borders,
## and the amber accent boosted to a saturated yellow. Primary text is 21:1 on
## the black surfaces, muted is 13.1:1, and faint stays a visible step below
## muted while clearing 7:1 (WCAG AAA) on surface and surface_alt.
const HC_BG := Color("000000")
const HC_SURFACE := Color("000000")
const HC_SURFACE_ALT := Color("1a1a1a")
const HC_SURFACE_RAISED := Color("262626")
const HC_BORDER := Color("ffffff")
const HC_BORDER_STRONG := Color("ffffff")
const HC_TEXT := Color("ffffff")
const HC_TEXT_MUTED := Color("cccccc")
const HC_TEXT_FAINT := Color("a6a6a6")
## Boosted amber: the same accent family pushed to maximum chroma on black.
const HC_ACCENT := Color("ffd60a")
const HC_ACCENT_HOVER := Color("ffe45c")
const HC_ACCENT_PRESSED := Color("e6be00")
const HC_ON_ACCENT := Color("000000")
const HC_DANGER := Color("ff6b6b")
const HC_SUCCESS := Color("6bff9e")
const HC_INFO := Color("7cc7ff")
const HC_FOCUS := Color("ffffff")

## The dark token set, keyed by the names used in the docs table.
const DARK_PALETTE := {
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

## The light token set, same keys as `DARK_PALETTE`.
const LIGHT_PALETTE := {
	"bg": LIGHT_BG,
	"surface": LIGHT_SURFACE,
	"surface_alt": LIGHT_SURFACE_ALT,
	"surface_raised": LIGHT_SURFACE_RAISED,
	"border": LIGHT_BORDER,
	"border_strong": LIGHT_BORDER_STRONG,
	"text": LIGHT_TEXT,
	"text_muted": LIGHT_TEXT_MUTED,
	"text_faint": LIGHT_TEXT_FAINT,
	"accent": LIGHT_ACCENT,
	"accent_hover": LIGHT_ACCENT_HOVER,
	"accent_pressed": LIGHT_ACCENT_PRESSED,
	"on_accent": LIGHT_ON_ACCENT,
	"danger": LIGHT_DANGER,
	"success": LIGHT_SUCCESS,
	"info": LIGHT_INFO,
	"focus": LIGHT_FOCUS,
}

## The high-contrast token set, same keys as `DARK_PALETTE`.
const HIGH_CONTRAST_PALETTE := {
	"bg": HC_BG,
	"surface": HC_SURFACE,
	"surface_alt": HC_SURFACE_ALT,
	"surface_raised": HC_SURFACE_RAISED,
	"border": HC_BORDER,
	"border_strong": HC_BORDER_STRONG,
	"text": HC_TEXT,
	"text_muted": HC_TEXT_MUTED,
	"text_faint": HC_TEXT_FAINT,
	"accent": HC_ACCENT,
	"accent_hover": HC_ACCENT_HOVER,
	"accent_pressed": HC_ACCENT_PRESSED,
	"on_accent": HC_ON_ACCENT,
	"danger": HC_DANGER,
	"success": HC_SUCCESS,
	"info": HC_INFO,
	"focus": HC_FOCUS,
}

## Active theme mode. Sanitized through `set_mode`; read by every runtime
## helper, so a live switch changes newly built styleboxes too.
static var _mode := MODE_DARK

# --- Resource-pack theme layer --------------------------------------------
## Design tokens a data-only resource pack may override through the
## `ui/theme` presentation key (docs/06 §6.5) come from the shared schema via
## `pack_theme.gd`. Colors only: no spacing, fonts, styleboxes, or code.

## Validated pack overrides layered above the active base palette. Empty
## means the base token set is in use.
static var _pack_colors: Dictionary = {}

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
const COMPACT_CARD_MARGINS := Vector4(SPACE_M, SPACE_S, SPACE_M, SPACE_S)
const TOOLTIP_MARGINS := Vector4(SPACE_S, SPACE_XS, SPACE_S, SPACE_XS)
const CHECK_MARGINS := Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)
const ROW_MARGINS := Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)

# --- Icon helpers ----------------------------------------------------------
## Built-in line icons (docs/13 "Icons"): 24-unit grid, 2 px strokes, rendered
## from 48 px SVG textures so they stay sharp at 200% UI scale. Icons are
## monochrome white and tinted through Button icon colors / theme mode.
const ICON_DIR := "res://icons/"
const ICON_SIZE_SMALL := 14
const ICON_SIZE_BODY := 18
const ICON_SIZE_TILE := 24
const ICON_BUTTON_SIZE := 34
const COMPACT_ICON_BUTTON_SIZE := 26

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
	set_mode(MenuSettings.ensure_ui_theme_loaded())
	apply_theme()


## Rebuild and assign the root theme for the active mode. Returns the applied
## Theme (or null when there is no scene-tree root yet).
func apply_theme() -> Theme:
	var tree := get_tree()
	if tree == null or tree.root == null:
		return null
	applied_theme = build()
	tree.root.theme = applied_theme
	return applied_theme


## Select a mode and re-apply it live; returns the sanitized mode.
func apply_mode(mode_name: String) -> String:
	var selected := set_mode(mode_name)
	apply_theme()
	return selected


## Apply a validated pack theme layer (from `resource_packs.gd`) and update
## the root theme live. Returns `set_pack_colors()`'s result plus `changed`.
## An invalid layer is rejected whole and the base theme is re-applied.
## The root Theme instance is never swapped: the design-system items are
## merged into the instance this autoload already owns, so a font layer that
## captured it (`pack_fonts.gd`) can still restore it later. Loading or
## refreshing the same layer is a no-op.
func apply_pack_theme(colors: Dictionary) -> Dictionary:
	var before := _pack_colors.duplicate(true)
	var result := set_pack_colors(colors)
	var changed := _pack_colors != before
	if changed:
		_refresh_pack_theme()
	result["changed"] = changed
	return result


## Drop the pack layer and restore the base tokens live. A no-op when no pack
## layer is active.
func clear_pack_theme() -> void:
	if _pack_colors.is_empty():
		return
	clear_pack_colors()
	_refresh_pack_theme()


## Merge the current build into the existing root Theme in place. A root theme
## owned by another layer (for example an active pack font) is left untouched
## rather than rewritten or replaced.
func _refresh_pack_theme() -> void:
	var tree := get_tree()
	if tree == null or tree.root == null:
		return
	var current: Theme = tree.root.theme
	if current == null:
		applied_theme = build()
		tree.root.theme = applied_theme
		return
	if current != applied_theme:
		return
	current.merge_with(build())
	applied_theme = current


# --- Mode selection --------------------------------------------------------

## The active theme mode: "dark" (default), "light", or "high_contrast".
static func mode() -> String:
	return _mode


## Unknown, null, or wrong-typed values fall back to dark.
static func sanitize_mode(raw) -> String:
	if typeof(raw) == TYPE_STRING or typeof(raw) == TYPE_STRING_NAME:
		var value := str(raw).strip_edges().to_lower()
		if MODES.has(value):
			return value
	return MODE_DARK


## Pure selector: set the mode without touching the scene tree. Returns the
## sanitized mode. The autoload's `apply_mode` also re-applies the theme.
static func set_mode(mode_name: String) -> String:
	_mode = sanitize_mode(mode_name)
	return _mode


## Palette keyed by the token names used in the docs table, for `mode_name`
## (null defaults to the active mode). The validated pack layer, when one is
## applied, overrides tokens on top of either base set.
static func palette_for(mode_name = null) -> Dictionary:
	var selected := _mode if mode_name == null else str(mode_name)
	var mode_id := sanitize_mode(selected)
	var source := DARK_PALETTE
	if mode_id == MODE_LIGHT:
		source = LIGHT_PALETTE
	elif mode_id == MODE_HIGH_CONTRAST:
		source = HIGH_CONTRAST_PALETTE
	var tokens := source.duplicate()
	for key in _pack_colors:
		tokens[key] = _pack_colors[key]
	return tokens


## Palette keyed by the token names used in the docs table.
static func palette() -> Dictionary:
	return palette_for(_mode)


# --- Mode-aware token accessors -------------------------------------------
## Runtime accessors resolve the active mode (plus any pack layer) at call
## time. The dark `const` tokens above stay the default values external call
## sites read; surfaces that re-style at runtime - the CanvasLayer HUD, its
## chips, time cluster, and minimap - call these so a live theme switch
## recolours them on the next refresh without a restart.

## One palette token by the documented name; unknown names fall back to the
## active text tone.
static func token(name: String) -> Color:
	var tokens := palette()
	return tokens.get(name, tokens["text"])


static func bg() -> Color:
	return token("bg")


static func surface() -> Color:
	return token("surface")


static func surface_alt() -> Color:
	return token("surface_alt")


static func surface_raised() -> Color:
	return token("surface_raised")


static func border() -> Color:
	return token("border")


static func border_strong() -> Color:
	return token("border_strong")


static func text() -> Color:
	return token("text")


static func text_muted() -> Color:
	return token("text_muted")


static func text_faint() -> Color:
	return token("text_faint")


static func accent() -> Color:
	return token("accent")


static func accent_hover() -> Color:
	return token("accent_hover")


static func accent_pressed() -> Color:
	return token("accent_pressed")


static func on_accent() -> Color:
	return token("on_accent")


static func danger() -> Color:
	return token("danger")


static func success() -> Color:
	return token("success")


static func info() -> Color:
	return token("info")


static func focus() -> Color:
	return token("focus")


## Token names a pack may override, in canonical (alphabetical) order.
static func pack_token_keys() -> Array:
	return PackTheme.allowed_colors()


# --- Semantic role replay for hand-styled surfaces -------------------------
## Surfaces outside the root theme's reach (CanvasLayer HUD widgets, overlays
## built before a live switch) capture colours at build time. These helpers let
## them record the semantic role beside the override; `replay_roles()` resolves
## every recorded role again from the active palette after a Dark/Light/High
## contrast switch. Visual only: nothing here touches text, layout, focus, or
## behavior.
const COLOR_ROLES_META := &"ui_theme_color_roles"
const STYLE_ROLES_META := &"ui_theme_style_roles"
const REFRESH_ROLES_META := &"ui_theme_refresh_roles"

## Apply one palette token to `control` and remember it for replay. Unknown
## roles fall back to the active text tone through `token()`.
static func set_color_role(control: Control, item: StringName, role: String) -> void:
	if control == null:
		return
	var roles: Dictionary = control.get_meta(COLOR_ROLES_META, {})
	roles[item] = role
	control.set_meta(COLOR_ROLES_META, roles)
	control.add_theme_color_override(item, token(role))


## Apply a stylebox factory to `control` and remember it for replay. The
## callable runs again on every replay, so parameterised styles (a modal
## radius, a selected row) stay current without storing stale colours.
static func set_style_role(control: Control, item: StringName, factory: Callable) -> void:
	if control == null or not factory.is_valid():
		return
	var roles: Dictionary = control.get_meta(STYLE_ROLES_META, {})
	roles[item] = factory
	control.set_meta(STYLE_ROLES_META, roles)
	var style = factory.call()
	if style != null:
		control.add_theme_stylebox_override(item, style)


## Register a named refresh callback on `control`. Replays call each callback
## once, for surfaces whose state-dependent styling is more than one override
## (for example a chip that swaps tone and border together).
static func set_refresh_role(control: Control, key: String, refresh: Callable) -> void:
	if control == null or not refresh.is_valid():
		return
	var roles: Dictionary = control.get_meta(REFRESH_ROLES_META, {})
	roles[key] = refresh
	control.set_meta(REFRESH_ROLES_META, roles)


## Replay every recorded role under `root` (and on `root` itself) from the
## active mode. Returns the number of colour/style overrides re-applied.
static func replay_roles(root: Node) -> int:
	if root == null:
		return 0
	var replayed := _replay_node_roles(root)
	for node in root.find_children("*", "", true, false):
		if node is Control:
			replayed += _replay_node_roles(node)
	return replayed


static func _replay_node_roles(node: Node) -> int:
	var replayed := 0
	var colors: Dictionary = node.get_meta(COLOR_ROLES_META, {})
	for item in colors:
		(node as Control).add_theme_color_override(item, token(str(colors[item])))
		replayed += 1
	var styles: Dictionary = node.get_meta(STYLE_ROLES_META, {})
	for item in styles:
		var factory: Callable = styles[item]
		if factory.is_valid():
			var style = factory.call()
			if style != null:
				(node as Control).add_theme_stylebox_override(item, style)
				replayed += 1
	var refreshes: Dictionary = node.get_meta(REFRESH_ROLES_META, {})
	for key in refreshes:
		var refresh: Callable = refreshes[key]
		if refresh.is_valid():
			refresh.call()
			replayed += 1
	return replayed


## Active pack overrides, keyed by token. Empty means the base theme.
static func pack_colors() -> Dictionary:
	return _pack_colors.duplicate()


static func has_pack_colors() -> bool:
	return not _pack_colors.is_empty()


## Validate and replace the pack layer. All-or-nothing: one unknown token or
## non-Color value rejects the whole set and leaves the base theme in place.
## Returns `{ok, applied, rejected}` with `rejected` sorted token names.
## `UiTheme.apply_pack_theme()` additionally re-applies the root theme live.
static func set_pack_colors(colors: Dictionary) -> Dictionary:
	var accepted: Dictionary = {}
	var rejected: Array = []
	var keys: Array = colors.keys()
	keys.sort()
	var allowed: Array = PackTheme.allowed_colors()
	for raw_key in keys:
		var key := str(raw_key)
		var value: Variant = colors[raw_key]
		if not allowed.has(key) or typeof(value) != TYPE_COLOR:
			rejected.append(key)
			continue
		accepted[key] = value
	if not rejected.is_empty():
		_pack_colors = {}
		return {"ok": false, "applied": 0, "rejected": rejected}
	_pack_colors = accepted
	return {"ok": true, "applied": accepted.size(), "rejected": []}


## Drop the pack layer without touching the scene tree.
static func clear_pack_colors() -> void:
	_pack_colors = {}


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
	return _card_for(palette())


static func _card_for(tokens: Dictionary) -> StyleBoxFlat:
	return box(tokens["surface"], tokens["border"], 1, RADIUS_CARD, Vector4.ZERO)


## Card surface with the standard interior padding.
static func card_padded() -> StyleBoxFlat:
	return _card_padded_for(palette())


static func _card_padded_for(tokens: Dictionary) -> StyleBoxFlat:
	return box(tokens["surface"], tokens["border"], 1, RADIUS_CARD, CARD_MARGINS)


## Dialog / popup surface.
static func modal() -> StyleBoxFlat:
	return _modal_for(palette())


static func _modal_for(tokens: Dictionary) -> StyleBoxFlat:
	return box(tokens["surface_alt"], tokens["border_strong"], 1, RADIUS_MODAL, Vector4.ZERO)


## Two-pixel accent focus ring. The fill stays transparent so it draws over the
## control's own stylebox.
static func focus_ring(radius: int = RADIUS_SMALL) -> StyleBoxFlat:
	return _focus_ring_for(palette(), radius)


static func _focus_ring_for(tokens: Dictionary, radius: int = RADIUS_SMALL) -> StyleBoxFlat:
	return box(Color.TRANSPARENT, tokens["focus"], 2, radius, Vector4.ZERO)


## Text-field resting style.
static func input() -> StyleBoxFlat:
	return _input_for(palette())


static func _input_for(tokens: Dictionary) -> StyleBoxFlat:
	return box(tokens["surface"], tokens["border"], 1, RADIUS_SMALL, INPUT_MARGINS)


## Text-field focused style: same fill, stronger 2 px border.
static func input_focus() -> StyleBoxFlat:
	return _input_focus_for(palette())


static func _input_focus_for(tokens: Dictionary) -> StyleBoxFlat:
	return box(tokens["surface"], tokens["focus"], 2, RADIUS_SMALL, INPUT_MARGINS)


## Tooltip surface.
static func tooltip() -> StyleBoxFlat:
	return _tooltip_for(palette())


static func _tooltip_for(tokens: Dictionary) -> StyleBoxFlat:
	return box(tokens["surface_raised"], tokens["border_strong"], 1, RADIUS_SMALL, TOOLTIP_MARGINS)


# --- Panel chrome ----------------------------------------------------------

## Header strip for a panel or modal: raised fill, a single hairline bottom
## border, top-rounded corners, and compact horizontal padding.
static func panel_header_style() -> StyleBoxFlat:
	return _panel_header_style_for(palette())


static func _panel_header_style_for(tokens: Dictionary) -> StyleBoxFlat:
	var style := box(
		tokens["surface_alt"], tokens["border"], 1, RADIUS_CARD,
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
	return _panel_body_style_for(palette())


static func _panel_body_style_for(tokens: Dictionary) -> StyleBoxFlat:
	return box(tokens["surface"], tokens["border"], 1, RADIUS_CARD, CARD_MARGINS)


## Compact card surface for dense, icon-led HUD surfaces: same tokens and
## radius as `panel_body_style()` with half the padding, leaving more room for
## the world without shrinking text. Records a "panel" style role when applied
## to a Control so live theme switching keeps the surface.
static func compact_panel_style() -> StyleBoxFlat:
	return box(palette()["surface"], palette()["border"], 1, RADIUS_CARD, COMPACT_CARD_MARGINS)


## Runtime icon texture cache, owned by this autoload node rather than a
## GDScript static variable. Static Resource references can outlive the
## renderer during shutdown and crash C++ cleanup; `_exit_tree()` clears this
## dictionary while the rendering server is still alive.
var _icon_cache: Dictionary = {}


func _exit_tree() -> void:
	_icon_cache.clear()


## Cache one runtime-rasterized icon on the autoload. Called through `icon()`.
func _cached_icon(icon_name: String) -> Texture2D:
	if _icon_cache.has(icon_name):
		return _icon_cache[icon_name]
	var texture := _rasterize_icon(icon_name)
	if texture != null:
		_icon_cache[icon_name] = texture
	return texture


static func _rasterize_icon(icon_name: String) -> Texture2D:
	var path := ICON_DIR + icon_name + ".svg"
	var texture: Texture2D = null
	if FileAccess.file_exists(path):
		var source := FileAccess.get_file_as_string(path)
		if not source.is_empty():
			var image := Image.new()
			if image.load_svg_from_string(source, 2.0) == OK:
				texture = ImageTexture.create_from_image(image)
	if texture == null and ResourceLoader.exists(path):
		texture = load(path) as Texture2D
	if texture == null:
		push_warning("UiTheme.icon: missing icon %s" % icon_name)
	return texture


## Load a built-in icon by name. Uses the imported texture when available and
## falls back to rasterizing the source SVG at runtime, so freshly added icons
## never render as blank buttons before Godot's import cache is rebuilt.
## Returns null (and warns once) when missing.
static func icon(icon_name: String) -> Texture2D:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.root != null:
		var host := tree.root.get_node_or_null("UiTheme")
		if host != null and host.has_method("_cached_icon"):
			return host.call("_cached_icon", icon_name)
	return _rasterize_icon(icon_name)


## Apply an icon-only button label while preserving the localized text for
## tooltips, accessibility, and legacy metadata. `label` stays exactly what the
## text button used to say; `tooltip` defaults to it. This is the single helper
## for dense UI actions so every icon has a matching hover tooltip.
static func set_icon_button(
	button: Button,
	icon_name: String,
	label: String,
	tooltip: String = "",
	description: String = "",
	icon_size: int = ICON_SIZE_BODY
) -> void:
	if button == null:
		return
	var texture := icon(icon_name)
	if texture != null:
		button.icon = texture
	button.text = ""
	button.expand_icon = false
	button.add_theme_constant_override("icon_max_width", icon_size)
	button.add_theme_constant_override("h_separation", 2)
	button.tooltip_text = label if tooltip.is_empty() else tooltip
	button.set_meta("ui_label", label)
	button.set_meta("ui_icon", icon_name)
	button.accessibility_name = label
	if not description.is_empty():
		button.accessibility_description = description


## Legacy label for an icon-only button (or the normal text button label).
static func button_label(button: BaseButton) -> String:
	if button == null:
		return ""
	if button.has_meta("ui_label"):
		return str(button.get_meta("ui_label"))
	return button.text


## Tint the icon states of a button to match its preset and optional semantic
## tone. Used by hand-styled HUD/main-menu controls, which live outside the
## root theme's normal propagation or override its button kind.
static func apply_icon_button_colors(
	button: Button,
	kind: String = BUTTON_SECONDARY,
	tone: Color = Color.TRANSPARENT,
	toggle: bool = false
) -> void:
	if button == null:
		return
	var colors := _button_colors_for(palette(), kind)
	var normal: Color = colors["font_color"]
	var hover: Color = colors["font_hover_color"]
	var pressed: Color = colors["font_pressed_color"]
	var hover_pressed: Color = colors["font_hover_pressed_color"]
	var focus: Color = colors["font_focus_color"]
	if tone.a > 0.0:
		var hover_tone := tone.lightened(0.15) if mode() == MODE_DARK else tone.darkened(0.15)
		normal = tone
		hover = hover_tone
		pressed = tone
		hover_pressed = hover_tone
		focus = tone
	if toggle:
		pressed = palette()["on_accent"]
		hover_pressed = palette()["on_accent"]
	button.add_theme_color_override("icon_normal_color", normal)
	button.add_theme_color_override("icon_hover_color", hover)
	button.add_theme_color_override("icon_pressed_color", pressed)
	button.add_theme_color_override("icon_hover_pressed_color", hover_pressed)
	button.add_theme_color_override("icon_focus_color", focus)
	button.add_theme_color_override("icon_disabled_color", palette()["text_faint"])


## List-row surface for one interaction state. Unknown states fall back to the
## resting row, and "pressed" maps to the selected row so Button state names can
## be passed straight through. Rows add horizontal breathing room only, so a
## migrated panel keeps its existing row heights.
static func row_style(state: String = ROW_NORMAL) -> StyleBoxFlat:
	return _row_style_for(palette(), state)


static func _row_style_for(tokens: Dictionary, state: String = ROW_NORMAL) -> StyleBoxFlat:
	var margins := Vector4(SPACE_XS, 0, SPACE_XS, 0)
	match state:
		ROW_HOVER:
			return box(tokens["surface_alt"], tokens["border_strong"], 1, RADIUS_SMALL, margins)
		ROW_FOCUS:
			return box(Color(tokens["accent"], 0.12), tokens["focus"], 2, RADIUS_SMALL, margins)
		ROW_SELECTED, "pressed":
			return box(Color(tokens["accent"], 0.18), tokens["accent"], 1, RADIUS_SMALL, margins)
		_:
			return box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, margins)


## Turn an existing Label into a muted section heading (and set its text when
## one is given). Returns the same label so callers can keep their own setup.
static func section_label(label: Label, text: String = "") -> Label:
	if label == null:
		return label
	if not text.is_empty():
		label.text = text
	label.add_theme_color_override("font_color", palette()["text_muted"])
	label.add_theme_font_size_override("font_size", TYPE_SMALL)
	return label


## Resting surface for a compact close button in a panel header. Pair it with
## `button_styles(BUTTON_GHOST)` for the interactive states.
static func close_button_style() -> StyleBoxFlat:
	return _close_button_style_for(palette())


static func _close_button_style_for(tokens: Dictionary) -> StyleBoxFlat:
	return box(tokens["surface_alt"], tokens["border"], 1, RADIUS_SMALL, Vector4(SPACE_S, SPACE_XS, SPACE_S, SPACE_XS))


## Apply the shared panel body chrome to a PanelContainer and return it.
static func apply_panel(panel: PanelContainer) -> PanelContainer:
	if panel != null:
		panel.add_theme_stylebox_override("panel", panel_body_style())
	return panel


## Scroll chrome for a ScrollContainer hosted outside the root theme (for
## example under a CanvasLayer). Assign it to the container:
## `scroll.theme = UiTheme.scroll_theme()`. Only the scroll types are included,
## so labels and buttons inside keep their own overrides and look.
static func scroll_theme() -> Theme:
	var theme := Theme.new()
	_apply_scroll(theme, palette())
	return theme


# --- Button presets --------------------------------------------------------

## Stylebox set for one button kind, keyed by the Button state names.
static func button_styles(kind: String = BUTTON_SECONDARY) -> Dictionary:
	return _button_styles_for(palette(), kind)


static func _button_styles_for(tokens: Dictionary, kind: String = BUTTON_SECONDARY) -> Dictionary:
	match kind:
		BUTTON_PRIMARY:
			return {
				"normal": box(tokens["accent"], Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"hover": box(tokens["accent_hover"], Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"pressed": box(tokens["accent_pressed"], Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"disabled": box(tokens["surface_alt"], Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"focus": box(Color.TRANSPARENT, tokens["on_accent"], 2, RADIUS_SMALL, Vector4.ZERO),
			}
		BUTTON_GHOST:
			return {
				"normal": box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"hover": box(tokens["surface_alt"], Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"pressed": box(tokens["surface_raised"], Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"disabled": box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"focus": _focus_ring_for(tokens),
			}
		BUTTON_DANGER:
			return {
				"normal": box(tokens["surface_alt"], tokens["danger"], 1, RADIUS_SMALL, BUTTON_MARGINS),
				"hover": box(tokens["danger"], Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"pressed": box(tokens["danger"].darkened(0.12), Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"disabled": box(tokens["surface_alt"], Color.TRANSPARENT, 0, RADIUS_SMALL, BUTTON_MARGINS),
				"focus": _focus_ring_for(tokens),
			}
		_:
			return {
				"normal": box(tokens["surface_alt"], tokens["border"], 1, RADIUS_SMALL, BUTTON_MARGINS),
				"hover": box(tokens["surface_raised"], tokens["border_strong"], 1, RADIUS_SMALL, BUTTON_MARGINS),
				"pressed": box(tokens["surface"], tokens["border_strong"], 1, RADIUS_SMALL, BUTTON_MARGINS),
				"disabled": box(tokens["surface"], tokens["border"], 1, RADIUS_SMALL, BUTTON_MARGINS),
				"focus": _focus_ring_for(tokens),
			}


## Font colours for one button kind, keyed by the Button colour item names.
static func button_colors(kind: String = BUTTON_SECONDARY) -> Dictionary:
	return _button_colors_for(palette(), kind)


static func _button_colors_for(tokens: Dictionary, kind: String = BUTTON_SECONDARY) -> Dictionary:
	match kind:
		BUTTON_PRIMARY:
			return {
				"font_color": tokens["on_accent"],
				"font_hover_color": tokens["on_accent"],
				"font_pressed_color": tokens["on_accent"],
				"font_hover_pressed_color": tokens["on_accent"],
				"font_focus_color": tokens["on_accent"],
				"font_disabled_color": tokens["text_faint"],
			}
		BUTTON_GHOST:
			return {
				"font_color": tokens["text_muted"],
				"font_hover_color": tokens["text"],
				"font_pressed_color": tokens["text"],
				"font_hover_pressed_color": tokens["text"],
				"font_focus_color": tokens["text"],
				"font_disabled_color": tokens["text_faint"],
			}
		BUTTON_DANGER:
			return {
				"font_color": tokens["danger"],
				"font_hover_color": tokens["on_accent"],
				"font_pressed_color": tokens["on_accent"],
				"font_hover_pressed_color": tokens["on_accent"],
				"font_focus_color": tokens["danger"],
				"font_disabled_color": tokens["text_faint"],
			}
		_:
			return {
				"font_color": tokens["text"],
				"font_hover_color": tokens["text"],
				"font_pressed_color": tokens["text"],
				"font_hover_pressed_color": tokens["text"],
				"font_focus_color": tokens["text"],
				"font_disabled_color": tokens["text_faint"],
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

## Build the complete Theme for the active mode. Pure and deterministic: two
## calls return themes with identical item values.
static func build() -> Theme:
	return _build_theme(palette())


## Build the light Theme regardless of the active mode.
static func build_light() -> Theme:
	return _build_theme(palette_for(MODE_LIGHT))


## Build the high-contrast Theme regardless of the active mode.
static func build_high_contrast() -> Theme:
	return _build_theme(palette_for(MODE_HIGH_CONTRAST))


## Build the dark Theme regardless of the active mode.
static func build_dark() -> Theme:
	return _build_theme(palette_for(MODE_DARK))


## One component factory for every mode: the token set is the only input.
static func _build_theme(tokens: Dictionary) -> Theme:
	var theme := Theme.new()
	theme.default_font_size = TYPE_BODY
	_apply_buttons(theme, tokens)
	_apply_checks(theme, tokens)
	_apply_option_button(theme, tokens)
	_apply_spin_box(theme, tokens)
	_apply_text_inputs(theme, tokens)
	_apply_panels(theme, tokens)
	_apply_popup_menu(theme, tokens)
	_apply_tooltip(theme, tokens)
	_apply_tab_bar(theme, tokens)
	_apply_tree(theme, tokens)
	_apply_item_list(theme, tokens)
	_apply_progress_bar(theme, tokens)
	_apply_sliders(theme, tokens)
	_apply_scroll(theme, tokens)
	_apply_labels(theme, tokens)
	_apply_rich_text(theme, tokens)
	_apply_variations(theme, tokens)
	return theme


static func _apply_buttons(theme: Theme, tokens: Dictionary) -> void:
	var styles := _button_styles_for(tokens, BUTTON_SECONDARY)
	for state in styles:
		theme.set_stylebox(state, "Button", styles[state])
	var colors := _button_colors_for(tokens, BUTTON_SECONDARY)
	for item in colors:
		theme.set_color(item, "Button", colors[item])
	theme.set_color("icon_normal_color", "Button", tokens["text_muted"])
	theme.set_color("icon_hover_color", "Button", tokens["text"])
	theme.set_color("icon_pressed_color", "Button", tokens["text"])
	theme.set_color("icon_hover_pressed_color", "Button", tokens["text"])
	theme.set_color("icon_focus_color", "Button", tokens["text"])
	theme.set_color("icon_disabled_color", "Button", tokens["text_faint"])
	theme.set_constant("icon_max_width", "Button", ICON_SIZE_BODY)
	theme.set_constant("h_separation", "Button", 4)
	theme.set_font_size("font_size", "Button", TYPE_BODY)


static func _apply_checks(theme: Theme, tokens: Dictionary) -> void:
	for type in ["CheckBox", "CheckButton"]:
		theme.set_stylebox("normal", type, box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, CHECK_MARGINS))
		theme.set_stylebox("hover", type, box(Color(tokens["surface_alt"], 0.7), Color.TRANSPARENT, 0, RADIUS_SMALL, CHECK_MARGINS))
		theme.set_stylebox("pressed", type, box(tokens["surface_alt"], Color.TRANSPARENT, 0, RADIUS_SMALL, CHECK_MARGINS))
		theme.set_stylebox("hover_pressed", type, box(tokens["surface_raised"], Color.TRANSPARENT, 0, RADIUS_SMALL, CHECK_MARGINS))
		theme.set_stylebox("disabled", type, box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, CHECK_MARGINS))
		theme.set_stylebox("focus", type, _focus_ring_for(tokens))
		theme.set_color("font_color", type, tokens["text"])
		theme.set_color("font_hover_color", type, tokens["text"])
		theme.set_color("font_pressed_color", type, tokens["text"])
		theme.set_color("font_hover_pressed_color", type, tokens["text"])
		theme.set_color("font_focus_color", type, tokens["text"])
		theme.set_color("font_disabled_color", type, tokens["text_faint"])
		theme.set_font_size("font_size", type, TYPE_BODY)
	theme.set_color("checkbox_checked_color", "CheckBox", tokens["accent"])
	theme.set_color("checkbox_unchecked_color", "CheckBox", tokens["border_strong"])
	theme.set_color("button_checked_color", "CheckButton", tokens["accent"])
	theme.set_color("button_unchecked_color", "CheckButton", tokens["border_strong"])


static func _apply_option_button(theme: Theme, tokens: Dictionary) -> void:
	var styles := _button_styles_for(tokens, BUTTON_SECONDARY)
	for state in styles:
		theme.set_stylebox(state, "OptionButton", styles[state])
		if state != "focus":
			theme.set_stylebox("%s_mirrored" % state, "OptionButton", styles[state])
	var colors := _button_colors_for(tokens, BUTTON_SECONDARY)
	for item in colors:
		theme.set_color(item, "OptionButton", colors[item])
	theme.set_font_size("font_size", "OptionButton", TYPE_BODY)


static func _apply_spin_box(theme: Theme, tokens: Dictionary) -> void:
	var normal := box(tokens["surface_alt"], Color.TRANSPARENT, 0, RADIUS_SMALL, Vector4.ZERO)
	var hovered := box(tokens["surface_raised"], Color.TRANSPARENT, 0, RADIUS_SMALL, Vector4.ZERO)
	var pressed := box(tokens["accent_pressed"], Color.TRANSPARENT, 0, RADIUS_SMALL, Vector4.ZERO)
	var disabled := box(tokens["surface"], Color.TRANSPARENT, 0, RADIUS_SMALL, Vector4.ZERO)
	for prefix in ["up", "down"]:
		theme.set_stylebox("%s_background" % prefix, "SpinBox", normal)
		theme.set_stylebox("%s_background_hovered" % prefix, "SpinBox", hovered)
		theme.set_stylebox("%s_background_pressed" % prefix, "SpinBox", pressed)
		theme.set_stylebox("%s_background_disabled" % prefix, "SpinBox", disabled)
		theme.set_color("%s_icon_modulate" % prefix, "SpinBox", tokens["text_muted"])
		theme.set_color("%s_hover_icon_modulate" % prefix, "SpinBox", tokens["text"])
		theme.set_color("%s_pressed_icon_modulate" % prefix, "SpinBox", tokens["on_accent"])
		theme.set_color("%s_disabled_icon_modulate" % prefix, "SpinBox", tokens["text_faint"])
	var field_separator := StyleBoxLine.new()
	field_separator.vertical = true
	field_separator.thickness = 1
	field_separator.color = tokens["border"]
	field_separator.content_margin_left = SPACE_XS
	field_separator.content_margin_right = SPACE_XS
	theme.set_stylebox("field_and_buttons_separator", "SpinBox", field_separator)
	var button_separator := StyleBoxLine.new()
	button_separator.vertical = false
	button_separator.thickness = 1
	button_separator.color = tokens["border"]
	theme.set_stylebox("up_down_buttons_separator", "SpinBox", button_separator)


static func _apply_text_inputs(theme: Theme, tokens: Dictionary) -> void:
	theme.set_stylebox("normal", "LineEdit", _input_for(tokens))
	theme.set_stylebox("focus", "LineEdit", _input_focus_for(tokens))
	theme.set_stylebox("read_only", "LineEdit", box(tokens["surface_alt"], tokens["border"], 1, RADIUS_SMALL, INPUT_MARGINS))
	theme.set_color("font_color", "LineEdit", tokens["text"])
	theme.set_color("font_placeholder_color", "LineEdit", tokens["text_faint"])
	theme.set_color("font_uneditable_color", "LineEdit", tokens["text_muted"])
	theme.set_color("font_selected_color", "LineEdit", tokens["text"])
	theme.set_color("caret_color", "LineEdit", tokens["accent"])
	theme.set_color("selection_color", "LineEdit", Color(tokens["accent"], 0.35))
	theme.set_color("clear_button_color", "LineEdit", tokens["text_muted"])
	theme.set_color("clear_button_color_pressed", "LineEdit", tokens["accent"])
	theme.set_font_size("font_size", "LineEdit", TYPE_BODY)

	theme.set_stylebox("normal", "TextEdit", _input_for(tokens))
	theme.set_stylebox("focus", "TextEdit", _input_focus_for(tokens))
	theme.set_stylebox("read_only", "TextEdit", box(tokens["surface_alt"], tokens["border"], 1, RADIUS_SMALL, INPUT_MARGINS))
	theme.set_color("font_color", "TextEdit", tokens["text"])
	theme.set_color("font_readonly_color", "TextEdit", tokens["text_muted"])
	theme.set_color("font_placeholder_color", "TextEdit", tokens["text_faint"])
	theme.set_color("font_selected_color", "TextEdit", tokens["text"])
	theme.set_color("selection_color", "TextEdit", Color(tokens["accent"], 0.35))
	theme.set_color("current_line_color", "TextEdit", Color(tokens["surface_alt"], 0.6))
	theme.set_color("caret_color", "TextEdit", tokens["accent"])
	theme.set_color("caret_background_color", "TextEdit", Color.TRANSPARENT)
	theme.set_color("word_highlighted_color", "TextEdit", Color(tokens["info"], 0.25))
	theme.set_color("search_result_color", "TextEdit", Color(tokens["accent"], 0.25))
	theme.set_color("search_result_border_color", "TextEdit", tokens["accent"])
	theme.set_font_size("font_size", "TextEdit", TYPE_BODY)


static func _apply_panels(theme: Theme, tokens: Dictionary) -> void:
	theme.set_stylebox("panel", "Panel", _card_for(tokens))
	theme.set_stylebox("panel", "PanelContainer", _card_for(tokens))
	theme.set_stylebox("panel", "PopupPanel", _modal_for(tokens))
	theme.set_stylebox("panel", "AcceptDialog", _modal_for(tokens))


static func _apply_popup_menu(theme: Theme, tokens: Dictionary) -> void:
	theme.set_stylebox("panel", "PopupMenu", box(tokens["surface_raised"], tokens["border_strong"], 1, RADIUS_CARD, Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)))
	theme.set_stylebox("hover", "PopupMenu", box(Color(tokens["accent"], 0.16), Color.TRANSPARENT, 0, RADIUS_SMALL, Vector4(SPACE_S, SPACE_XS, SPACE_S, SPACE_XS)))
	var separator := StyleBoxLine.new()
	separator.thickness = 1
	separator.color = tokens["border"]
	separator.content_margin_top = SPACE_XS
	separator.content_margin_bottom = SPACE_XS
	theme.set_stylebox("separator", "PopupMenu", separator)
	theme.set_color("font_color", "PopupMenu", tokens["text"])
	theme.set_color("font_hover_color", "PopupMenu", tokens["text"])
	# The popup panel is surface_raised; hints and disabled entries use the
	# muted tone so every popup text role clears AA on that surface.
	theme.set_color("font_accelerator_color", "PopupMenu", tokens["text_muted"])
	theme.set_color("font_disabled_color", "PopupMenu", tokens["text_muted"])
	theme.set_color("font_separator_color", "PopupMenu", tokens["text_muted"])
	theme.set_font_size("font_size", "PopupMenu", TYPE_BODY)
	theme.set_font_size("font_separator_size", "PopupMenu", TYPE_SMALL)


static func _apply_tooltip(theme: Theme, tokens: Dictionary) -> void:
	theme.set_stylebox("panel", "TooltipPanel", _tooltip_for(tokens))
	theme.set_color("font_color", "TooltipLabel", tokens["text"])
	theme.set_font_size("font_size", "TooltipLabel", TYPE_SMALL)


static func _apply_tab_bar(theme: Theme, tokens: Dictionary) -> void:
	var margins := Vector4(SPACE_M, SPACE_XS, SPACE_M, SPACE_XS)
	var selected := box(tokens["surface_alt"], tokens["border"], 1, RADIUS_SMALL, margins)
	selected.corner_radius_bottom_left = 0
	selected.corner_radius_bottom_right = 0
	var hovered := box(tokens["surface"], Color.TRANSPARENT, 0, RADIUS_SMALL, margins)
	hovered.corner_radius_bottom_left = 0
	hovered.corner_radius_bottom_right = 0
	theme.set_stylebox("tab_selected", "TabBar", selected)
	theme.set_stylebox("tab_hovered", "TabBar", hovered)
	theme.set_stylebox("tab_unselected", "TabBar", box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, margins))
	theme.set_stylebox("tab_disabled", "TabBar", box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, margins))
	theme.set_stylebox("tab_focus", "TabBar", _focus_ring_for(tokens))
	theme.set_color("font_selected_color", "TabBar", tokens["text"])
	theme.set_color("font_hovered_color", "TabBar", tokens["text"])
	theme.set_color("font_unselected_color", "TabBar", tokens["text_muted"])
	theme.set_color("font_disabled_color", "TabBar", tokens["text_faint"])
	theme.set_font_size("font_size", "TabBar", TYPE_BODY)


static func _apply_tree(theme: Theme, tokens: Dictionary) -> void:
	theme.set_stylebox("panel", "Tree", box(tokens["surface"], tokens["border"], 1, RADIUS_CARD, Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)))
	theme.set_stylebox("focus", "Tree", _focus_ring_for(tokens))
	theme.set_stylebox("hovered", "Tree", box(tokens["surface_alt"], Color.TRANSPARENT, 0, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("selected", "Tree", box(Color(tokens["accent"], 0.14), Color.TRANSPARENT, 0, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("selected_focus", "Tree", box(Color(tokens["accent"], 0.22), tokens["accent"], 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("cursor", "Tree", box(Color(tokens["accent"], 0.1), tokens["accent"], 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("cursor_unfocused", "Tree", box(tokens["surface_alt"], tokens["border"], 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("title_button_normal", "Tree", box(tokens["surface_alt"], tokens["border"], 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("title_button_hover", "Tree", box(tokens["surface_raised"], tokens["border_strong"], 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("title_button_pressed", "Tree", box(tokens["surface"], tokens["border_strong"], 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_color("font_color", "Tree", tokens["text"])
	theme.set_color("font_selected_color", "Tree", tokens["text"])
	theme.set_color("font_disabled_color", "Tree", tokens["text_faint"])
	theme.set_color("guide_color", "Tree", tokens["border"])
	theme.set_font_size("font_size", "Tree", TYPE_BODY)


static func _apply_item_list(theme: Theme, tokens: Dictionary) -> void:
	theme.set_stylebox("panel", "ItemList", box(tokens["surface"], tokens["border"], 1, RADIUS_CARD, Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)))
	theme.set_stylebox("focus", "ItemList", _focus_ring_for(tokens))
	theme.set_stylebox("hovered", "ItemList", box(tokens["surface_alt"], Color.TRANSPARENT, 0, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("selected", "ItemList", box(Color(tokens["accent"], 0.14), Color.TRANSPARENT, 0, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("selected_focus", "ItemList", box(Color(tokens["accent"], 0.22), tokens["accent"], 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("cursor", "ItemList", box(Color(tokens["accent"], 0.1), tokens["accent"], 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_stylebox("cursor_unfocused", "ItemList", box(tokens["surface_alt"], tokens["border"], 1, RADIUS_SMALL, ROW_MARGINS))
	theme.set_color("font_color", "ItemList", tokens["text"])
	theme.set_color("font_selected_color", "ItemList", tokens["text"])
	theme.set_color("guide_color", "ItemList", tokens["border"])
	theme.set_font_size("font_size", "ItemList", TYPE_BODY)


static func _apply_progress_bar(theme: Theme, tokens: Dictionary) -> void:
	var margins := Vector4(0, SPACE_XS, 0, SPACE_XS)
	theme.set_stylebox("background", "ProgressBar", box(tokens["surface_alt"], tokens["border"], 1, RADIUS_SMALL, margins))
	theme.set_stylebox("fill", "ProgressBar", box(tokens["accent"], Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
	theme.set_color("font_color", "ProgressBar", tokens["text"])
	theme.set_font_size("font_size", "ProgressBar", TYPE_SMALL)


static func _apply_sliders(theme: Theme, tokens: Dictionary) -> void:
	var margins := Vector4(0, SPACE_XS, 0, SPACE_XS)
	for type in ["HSlider", "VSlider"]:
		theme.set_stylebox("slider", type, box(tokens["surface_alt"], tokens["border"], 1, RADIUS_SMALL, margins))
		theme.set_stylebox("grabber_area", type, box(tokens["accent"], Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
		theme.set_stylebox("grabber_area_highlight", type, box(tokens["accent_hover"], Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
		theme.set_stylebox("focus", type, _focus_ring_for(tokens))


static func _apply_scroll(theme: Theme, tokens: Dictionary) -> void:
	var margins := Vector4(SPACE_XS, SPACE_XS, SPACE_XS, SPACE_XS)
	for type in ["VScrollBar", "HScrollBar"]:
		theme.set_stylebox("scroll", type, box(Color.TRANSPARENT, Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
		theme.set_stylebox("scroll_focus", type, _focus_ring_for(tokens))
		theme.set_stylebox("grabber", type, box(tokens["border_strong"], Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
		theme.set_stylebox("grabber_highlight", type, box(tokens["text_faint"], Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
		theme.set_stylebox("grabber_pressed", type, box(tokens["text_muted"], Color.TRANSPARENT, 0, RADIUS_SMALL, margins))
	theme.set_stylebox("panel", "ScrollContainer", box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, Vector4.ZERO))
	theme.set_stylebox("focus", "ScrollContainer", _focus_ring_for(tokens))


static func _apply_labels(theme: Theme, tokens: Dictionary) -> void:
	theme.set_stylebox("normal", "Label", StyleBoxEmpty.new())
	theme.set_color("font_color", "Label", tokens["text"])
	theme.set_font_size("font_size", "Label", TYPE_BODY)


static func _apply_rich_text(theme: Theme, tokens: Dictionary) -> void:
	theme.set_stylebox("normal", "RichTextLabel", StyleBoxEmpty.new())
	theme.set_stylebox("focus", "RichTextLabel", _focus_ring_for(tokens))
	theme.set_color("default_color", "RichTextLabel", tokens["text"])
	theme.set_color("font_selected_color", "RichTextLabel", tokens["text"])
	theme.set_color("selection_color", "RichTextLabel", Color(tokens["accent"], 0.35))
	theme.set_font_size("normal_font_size", "RichTextLabel", TYPE_BODY)
	theme.set_font_size("bold_font_size", "RichTextLabel", TYPE_BODY)
	theme.set_font_size("italics_font_size", "RichTextLabel", TYPE_BODY)
	theme.set_font_size("bold_italics_font_size", "RichTextLabel", TYPE_BODY)
	theme.set_font_size("mono_font_size", "RichTextLabel", TYPE_BODY)


static func _apply_variations(theme: Theme, tokens: Dictionary) -> void:
	for kind in [BUTTON_PRIMARY, BUTTON_GHOST, BUTTON_DANGER]:
		var variation := button_variation(kind)
		if variation.is_empty():
			continue
		theme.set_type_variation(variation, "Button")
		var styles := _button_styles_for(tokens, kind)
		for state in styles:
			theme.set_stylebox(state, variation, styles[state])
		var colors := _button_colors_for(tokens, kind)
		for item in colors:
			theme.set_color(item, variation, colors[item])
	theme.set_type_variation("CardPanel", "PanelContainer")
	theme.set_stylebox("panel", "CardPanel", _card_padded_for(tokens))
