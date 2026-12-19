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
## - `world_placement.gd` applies it to `HudRoot` and the open HUD/dashboard
##   roots on locale change; anchored HUD panels, bottom clusters, chips,
##   toasts, and modals mirror with the root.
## - Standalone overlay legends and CanvasLayer modals use
##   `apply_standalone()` so their own anchors flip even though a CanvasLayer
##   has no `layout_direction`.
## - `editor.gd` applies it to the blueprint editor's 2D shell, help/onboarding/
##   objectives modal roots, and dialog windows (`apply_window()`) on every
##   locale change; the 3D volume, grid, camera, and mirror-plane tools are
##   untouched.
## - The benchmark report screen (`bench_screen.gd`) and Q-101 playtest capture
##   form (`playtest_capture.gd`) apply direction to their full-rect roots on
##   startup and on `WorldI18n.locale_changed`; mirrored cards, rows, panels,
##   buttons, dropdowns, and graphs inherit RTL while measurement/data fields,
##   inputs, graph axes, paths, and numeric values stay LTR-readable.
## - 3D labels remain LTR-only until their layouts are audited.
## - `settlement_editor.gd` and `policy_editor.gd` apply it to their full-rect
##   root on startup and on locale change; mirrored columns, rows, panels, and
##   buttons inherit RTL while `apply_ltr_value()` keeps numeric/coordinate
##   fields and bridge data values LTR-readable.
## - `settlement_screen.gd` applies it to its full-rect root on startup and on
##   locale change; mirrored columns, rows, panels, buttons, and the
##   rename/picker/confirm overlays inherit RTL while `apply_ltr_value()` keeps
##   the rename field LTR-readable.
## - `chat_panel.gd` applies it to the standalone chat panel root on startup
##   and on locale change; rows/buttons and the badge anchor mirror while the
##   draft input, counter, badge, and raw transcript stay LTR-readable.
##
## `mirror_anchors()` flips a hand-positioned control across the vertical axis.
## It is a one-shot flip, not an idempotent "set": calling it twice restores the
## original anchors. `set_anchors_mirrored()` is the idempotent LTR/RTL fallback
## for a control that must stay outside an RTL root: it remembers the LTR
## anchor/offset pair in control metadata so switching back restores the exact
## anchors/rect.
##
## `apply_root()` sets `layout_direction` on a Control whose children inherit
## it. `apply_standalone()` applies it to a control directly under a CanvasLayer
## (which has no layout direction), so Godot mirrors the control's own anchors
## and its descendants and restores them on LTR. Layout containers do not need
## either; they mirror themselves. `apply_window()` sets the `Window` layout
## direction used by dialogs/popups and their embedded Controls.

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


## Idempotent LTR/RTL anchor pair for a control parented directly to a
## CanvasLayer or Window. The original anchors/offsets are captured once as
## control metadata; RTL mirrors them horizontally and LTR restores them
## exactly, so repeated locale switches never accumulate drift.
static func set_anchors_mirrored(control: Control, mirrored: bool) -> void:
	if control == null:
		return
	if not control.has_meta("ui_direction_ltr_geometry"):
		control.set_meta("ui_direction_ltr_geometry", [
			control.anchor_left,
			control.anchor_right,
			control.anchor_top,
			control.anchor_bottom,
			control.offset_left,
			control.offset_right,
			control.offset_top,
			control.offset_bottom,
		])
	var base: Array = control.get_meta("ui_direction_ltr_geometry")
	control.anchor_top = float(base[2])
	control.anchor_bottom = float(base[3])
	control.offset_top = float(base[6])
	control.offset_bottom = float(base[7])
	if mirrored:
		control.anchor_left = 1.0 - float(base[1])
		control.anchor_right = 1.0 - float(base[0])
		control.offset_left = -float(base[5])
		control.offset_right = -float(base[4])
	else:
		control.anchor_left = float(base[0])
		control.anchor_right = float(base[1])
		control.offset_left = float(base[4])
		control.offset_right = float(base[5])


## Apply direction to a Control whose parent is a CanvasLayer/Window. Godot
## mirrors that control's own anchors relative to the non-Control parent and
## its descendants inherit the same layout direction, so one root assignment
## is both the mirror and the exact LTR restore.
static func apply_standalone(control: Control, direction: String) -> void:
	apply_root(control, direction)


## Apply direction to a Window (ConfirmationDialog, FileDialog, PopupMenu, ...).
## Window owns the same layout-direction enum values as Control and propagates
## the direction to its embedded dialog controls and popups.
static func apply_window(window: Window, direction: String) -> void:
	if window == null:
		return
	window.set_layout_direction(
		Window.LAYOUT_DIRECTION_RTL if is_rtl(direction) else Window.LAYOUT_DIRECTION_LTR)


## Apply direction to each Window in `windows`.
static func apply_windows(windows: Array, direction: String) -> void:
	for window in windows:
		if window is Window:
			apply_window(window, direction)


## Keep a numeric/coordinate field or bridge data value readable left-to-right
## inside an RTL root. The surrounding container and row still mirror with the
## root; this fixes only the widget's own layout and text base direction so
## digits, ids, names, roles, and allowlist entries are never reversed. Label,
## Button (including OptionButton), and LineEdit expose `text_direction`;
## SpinBox forwards the override to its inner LineEdit.
static func apply_ltr_value(control: Control) -> void:
	if control == null:
		return
	control.layout_direction = Control.LAYOUT_DIRECTION_LTR
	if control is Label:
		(control as Label).text_direction = Control.TEXT_DIRECTION_LTR
	elif control is Button:
		(control as Button).text_direction = Control.TEXT_DIRECTION_LTR
	elif control is LineEdit:
		(control as LineEdit).text_direction = Control.TEXT_DIRECTION_LTR
	elif control is TextEdit:
		(control as TextEdit).text_direction = Control.TEXT_DIRECTION_LTR
	elif control is RichTextLabel:
		(control as RichTextLabel).text_direction = Control.TEXT_DIRECTION_LTR
	elif control is SpinBox:
		var line_edit := (control as SpinBox).get_line_edit()
		if line_edit != null:
			line_edit.text_direction = Control.TEXT_DIRECTION_LTR
