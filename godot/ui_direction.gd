extends RefCounted

## Small, pure direction helper for the RTL groundwork slice (docs/16 §11c).
##
## `LanguagePacks.direction()` resolves the locale direction. This module only
## turns that string into Godot's `Control` enum and applies it to a root
## container. Children inherit `layout_direction`; containers, option buttons,
## wrapped labels, and anchored panels mirror with it, so a mirrored root needs
## no per-widget restructuring.
##
## Scope in this slice:
## - `main_menu.gd` applies it to its root and overlay roots on every locale
##   change (menu, Settings, slot picker, recovery confirmation).
## - `rtl_layout_smoke.gd` applies it to its covered roots and checks that a
##   representative top-left panel and bottom-right status line mirror.
## - World HUD, dashboard, pause/settlement panels, the blueprint editor, chat,
##   and every 3D label remain LTR-only until their layouts are audited.
##
## `mirror_anchors()` flips a hand-positioned control across the vertical axis.
## It is a one-shot flip, not an idempotent "set": calling it twice restores the
## original anchors. Layout containers do not need it; they mirror themselves.

const RTL := "rtl"
const LTR := "ltr"


static func normalize(direction: String) -> String:
	return RTL if direction.strip_edges().to_lower() == RTL else LTR


static func is_rtl(direction: String) -> bool:
	return normalize(direction) == RTL


static func layout_constant(direction: String) -> int:
	return Control.LAYOUT_DIRECTION_RTL if is_rtl(direction) else Control.LAYOUT_DIRECTION_LTR


## Apply direction to one root. Null-safe so a lazily built overlay is skipped.
## `layout_direction` is inherited by every child Control; Label/Button text
## direction follows the inherited layout direction unless a child overrides
## it, and the pseudo-RTL strings carry their own isolate controls.
static func apply_root(root: Control, direction: String) -> void:
	if root == null:
		return
	root.layout_direction = layout_constant(normalize(direction))


## Apply direction to each root in `roots`.
static func apply_roots(roots: Array, direction: String) -> void:
	for root in roots:
		if root is Control:
			apply_root(root, direction)


## Mirror a hand-positioned control left<->right. Anchors are flipped around
## the 0.5 axis and horizontal offsets are negated in pairs, so the control
## keeps its width and lands the same distance from the opposite edge.
static func mirror_anchors(control: Control) -> void:
	if control == null:
		return
	var left := control.anchor_left
	var right := control.anchor_right
	var offset_left := control.offset_left
	var offset_right := control.offset_right
	control.anchor_left = 1.0 - right
	control.anchor_right = 1.0 - left
	control.offset_left = -offset_right
	control.offset_right = -offset_left
