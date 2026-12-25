extends RefCounted

## Shared text-input focus helpers for keyboard isolation.
##
## A focused editable text field owns printable keys, caret navigation, and
## editing shortcuts through the engine GUI. World/dashboard hotkeys and
## polled camera movement must short-circuit while any LineEdit or TextEdit
## owns focus, without hiding panel-specific Escape/Tab/Enter conventions.
##
## Scenes preload this script as `const UiFocus = preload("res://ui_focus.gd")`.

## Current GUI focus owner when the tree/viewport is available, else null.
static func focus_owner(node: Node) -> Control:
	if node == null or not node.is_inside_tree():
		return null
	var viewport := node.get_viewport()
	if viewport == null:
		return null
	return viewport.gui_get_focus_owner()


## True when `control` is a LineEdit or TextEdit (including SpinBox's field).
static func is_text_control(control: Object) -> bool:
	return control is LineEdit or control is TextEdit


## True while a visible LineEdit/TextEdit owns GUI focus for `node`'s viewport.
static func has_text_input_focus(node: Node) -> bool:
	var owner := focus_owner(node)
	return owner != null and owner.is_inside_tree() and owner.is_visible_in_tree() \
		and is_text_control(owner)
