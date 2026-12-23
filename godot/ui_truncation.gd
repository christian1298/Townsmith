extends RefCounted

## Shared overflow measurement for list rows whose text can be clipped.
##
## A row counts as truncated when its widest rendered line is wider than the
## control's content box. Callers then expose the exact full text as the hover
## tooltip and as a bounded screen-reader description, and clear both again
## when the row fits so short labels never carry redundant tooltip text.
## Presentation only: nothing here touches a store, save, or checksum.

const A11Y_DESCRIPTION_MAX := 240


## Width available to the control's text after the normal stylebox margins.
static func content_width(control: Control) -> float:
	if control == null:
		return 0.0
	var width := control.size.x
	var style := control.get_theme_stylebox("normal")
	if style != null:
		width -= style.get_margin(SIDE_LEFT) + style.get_margin(SIDE_RIGHT)
	return width


## True when `text` does not fit the control's content box on one line.
## Controls are measured as single-line rows; a newline-bearing label counts by
## its widest line.
static func is_truncated(control: Control, text: String) -> bool:
	if control == null or text.is_empty():
		return false
	var available := content_width(control)
	if available <= 0.0:
		return false
	var font := control.get_theme_font("font")
	if font == null:
		return false
	var font_size := control.get_theme_font_size("font_size")
	var widest := 0.0
	for line in text.split("\n"):
		widest = maxf(
			widest,
			font.get_string_size(
				line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		)
	return widest > available + 0.5


## Bounded copy for the screen-reader description of a clipped row.
static func bounded(text: String, limit: int = A11Y_DESCRIPTION_MAX) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped
