extends Control

## Compact per-layer key drawn in the dedicated row between the minimap square
## and the footer. Purely presentational: no source reads, no focus stop, and
## no mouse capture (clicks pass through to the panel/world as before). Colors
## arrive already resolved from the active minimap palette and are drawn as
## given, so the key is the rendered symbol palette verbatim.

const FONT_SIZE := 8
const MIN_FONT_SIZE := 6
const PAD_X := 3.0
const PAD_Y := 2.0
const ROW_H := 11.0
const MAX_ROWS := 2
const SWATCH := 6.0
const MULTI_W := 3.0
const MULTI_GAP := 1.0
const SWATCH_LABEL_GAP := 2.0
const ENTRY_GAP := 3.0

const PANEL_BG := Color(0.08, 0.10, 0.14, 0.88)
const PANEL_BORDER := Color(0.35, 0.42, 0.50, 0.65)
const TEXT_COLOR := Color(0.82, 0.87, 0.92)
const STATUS_COLOR := Color(0.68, 0.75, 0.82)

var _entries: Array = []
var _status_mode := "ok"
var _status_text := ""


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	clip_contents = true
	set_process(false)


func set_legend(entries: Array, status_mode: String, status_text: String) -> void:
	_entries = entries
	_status_mode = status_mode
	_status_text = status_text
	queue_redraw()


func legend_entries() -> Array:
	return _entries.duplicate(true)


func legend_status_mode() -> String:
	return _status_mode


func legend_status_text() -> String:
	return _status_text


func _swatch_width(entry: Dictionary) -> float:
	var colors: Array = entry.get("colors", [])
	if str(entry.get("kind", "rect")) == "multi" and colors.size() > 1:
		return float(colors.size()) * MULTI_W + float(colors.size() - 1) * MULTI_GAP
	return SWATCH


func _entry_width(entry: Dictionary, font: Font, font_size: int) -> float:
	var label := str(entry.get("label", ""))
	var text_w := font.get_string_size(
		label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size
	).x
	return _swatch_width(entry) + SWATCH_LABEL_GAP + text_w


func _wrap_entries(font: Font, inner_w: float, font_size: int) -> Array:
	var rows: Array = []
	var row: Array = []
	var row_w := 0.0
	for entry in _entries:
		var width := _entry_width(entry, font, font_size)
		var add := width if row.is_empty() else ENTRY_GAP + width
		if not row.is_empty() and row_w + add > inner_w + 0.001:
			rows.append({"items": row, "width": row_w})
			row = []
			row_w = 0.0
			add = width
		row.append({"entry": entry, "width": width})
		row_w += add
	if not row.is_empty():
		rows.append({"items": row, "width": row_w})
	return rows


func _fit_font_size(font: Font, text: String, inner_w: float) -> int:
	var font_size := FONT_SIZE
	while font_size > MIN_FONT_SIZE \
			and font.get_string_size(
				text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size
			).x > inner_w:
		font_size -= 1
	return font_size


## Deterministic layout shared by `_draw()` and the smoke/readback helpers.
## All rects are local to this control.
func layout_state() -> Dictionary:
	var font := ThemeDB.fallback_font
	var inner_w := maxf(1.0, size.x - PAD_X * 2.0)
	var rtl := is_layout_rtl()
	var result := {
		"ok": false,
		"font_size": FONT_SIZE,
		"rtl": rtl,
		"swatches": [],
		"entries": [],
		"rows": 0,
		"status_rect": Rect2(),
	}
	if _status_mode != "ok" or _entries.is_empty():
		var font_size := _fit_font_size(font, _status_text, inner_w)
		var text_w := minf(
			inner_w,
			font.get_string_size(
				_status_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size
			).x
		)
		var text_x := PAD_X + (inner_w - text_w if rtl else 0.0)
		result["font_size"] = font_size
		result["status_rect"] = Rect2(text_x, PAD_Y, text_w, size.y - PAD_Y * 2.0)
		return result

	var font_size := FONT_SIZE
	var rows: Array = []
	while font_size >= MIN_FONT_SIZE:
		rows = _wrap_entries(font, inner_w, font_size)
		var fits_rows: bool = rows.size() <= MAX_ROWS
		var fits_width := true
		for row in rows:
			if float(row["width"]) > inner_w + 0.001:
				fits_width = false
				break
		if fits_rows and fits_width:
			break
		font_size -= 1

	var swatches: Array = []
	var laid_entries: Array = []
	var row_count := mini(rows.size(), MAX_ROWS)
	for row_index in row_count:
		var row: Dictionary = rows[row_index]
		var items: Array = row["items"]
		var row_w := float(row["width"])
		var row_y := PAD_Y + float(row_index) * ROW_H
		var row_left := PAD_X + (inner_w - row_w if rtl else 0.0)
		var cursor_right := PAD_X + inner_w
		var cursor_left := row_left
		for item in items:
			var entry: Dictionary = item["entry"]
			var width := float(item["width"])
			var entry_left: float
			if rtl:
				entry_left = cursor_right - width
				cursor_right = entry_left - ENTRY_GAP
			else:
				entry_left = cursor_left
				cursor_left = entry_left + width + ENTRY_GAP
			var entry_rect := Rect2(entry_left, row_y, width, ROW_H)
			var label := str(entry.get("label", ""))
			var swatch_w := _swatch_width(entry)
			var text_w := maxf(0.0, width - swatch_w - SWATCH_LABEL_GAP)
			var swatch_x: float
			var text_x: float
			if rtl:
				text_x = entry_left
				swatch_x = entry_left + text_w + SWATCH_LABEL_GAP
			else:
				swatch_x = entry_left
				text_x = entry_left + swatch_w + SWATCH_LABEL_GAP
			var swatch_y := row_y + (ROW_H - SWATCH) * 0.5
			var colors: Array = entry.get("colors", [])
			if colors.is_empty():
				colors = [entry.get("color", Color.WHITE)]
			var kind := str(entry.get("kind", "rect"))
			var entry_swatch_rects: Array = []
			if kind == "multi" and colors.size() > 1:
				var step := MULTI_W + MULTI_GAP
				var cluster_w := float(colors.size()) * MULTI_W \
					+ float(colors.size() - 1) * MULTI_GAP
				for color_index in colors.size():
					var rect_x := swatch_x
					if rtl:
						rect_x = swatch_x + cluster_w - MULTI_W \
							- float(color_index) * step
					else:
						rect_x = swatch_x + float(color_index) * step
					var rect := Rect2(rect_x, swatch_y, MULTI_W, SWATCH)
					entry_swatch_rects.append(rect)
					swatches.append({
						"id": str(entry.get("id", "")),
						"label": label,
						"kind": kind,
						"color": colors[color_index] as Color,
						"colors": colors.duplicate(),
						"outline": null,
						"rect": rect,
						"color_index": color_index,
					})
			else:
				var rect := Rect2(swatch_x, swatch_y, SWATCH, SWATCH)
				entry_swatch_rects.append(rect)
				swatches.append({
					"id": str(entry.get("id", "")),
					"label": label,
					"kind": kind,
					"color": colors[0] as Color,
					"colors": colors.duplicate(),
					"outline": entry.get("outline", null),
					"rect": rect,
					"color_index": 0,
				})
			var text_rect := Rect2(text_x, row_y, text_w, ROW_H)
			laid_entries.append({
				"id": str(entry.get("id", "")),
				"label": label,
				"rect": entry_rect,
				"swatch_rects": entry_swatch_rects,
				"text_rect": text_rect,
			})
	result["ok"] = true
	result["font_size"] = font_size
	result["swatches"] = swatches
	result["entries"] = laid_entries
	result["rows"] = row_count
	return result


func swatch_layout() -> Array:
	var layout := layout_state()
	return layout.get("swatches", [])


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), PANEL_BG, true)
	draw_rect(Rect2(Vector2.ZERO, size), PANEL_BORDER, false, 1.0)
	var layout := layout_state()
	var font := ThemeDB.fallback_font
	var font_size := int(layout.get("font_size", FONT_SIZE))
	var rtl := bool(layout.get("rtl", false))
	if not bool(layout.get("ok", false)):
		if not _status_text.is_empty():
			var status_rect: Rect2 = layout.get("status_rect", Rect2())
			var baseline := (
				status_rect.position.y
				+ (status_rect.size.y - font.get_height(font_size)) * 0.5
				+ font.get_ascent(font_size)
			)
			draw_string(
				font,
				Vector2(status_rect.position.x, baseline),
				_status_text,
				HORIZONTAL_ALIGNMENT_RIGHT if rtl else HORIZONTAL_ALIGNMENT_LEFT,
				status_rect.size.x,
				font_size,
				STATUS_COLOR
			)
		return
	for swatch in layout.get("swatches", []):
		var rect: Rect2 = swatch["rect"]
		var color: Color = swatch["color"]
		var kind := str(swatch.get("kind", "rect"))
		var outline = swatch.get("outline", null)
		if kind == "line":
			var middle := rect.position.y + rect.size.y * 0.5
			draw_line(
				Vector2(rect.position.x, middle),
				Vector2(rect.end.x, middle),
				color,
				maxf(2.0, rect.size.y * 0.34),
				true
			)
		elif kind == "ring":
			draw_rect(rect, color, true)
			if outline != null:
				draw_rect(rect, outline as Color, false, 1.5)
		elif kind == "stop":
			var center := rect.position + rect.size * 0.5
			var colors: Array = swatch["colors"]
			var halo: Color = colors[1] as Color if colors.size() > 1 else color
			var casing: Color = colors[2] as Color if colors.size() > 2 \
				else (outline as Color if outline != null else color)
			draw_circle(center, rect.size.x * 0.5, halo, true, -1.0, true)
			draw_arc(center, rect.size.x * 0.5 - 0.5, 0.0, TAU, 16, casing, 1.0, true)
			draw_circle(center, rect.size.x * 0.32, color, true, -1.0, true)
		elif kind == "arrow":
			var middle := rect.position.y + rect.size.y * 0.5
			draw_colored_polygon(PackedVector2Array([
				Vector2(rect.end.x - 0.4, middle),
				Vector2(rect.position.x + 0.4, rect.position.y + 0.7),
				Vector2(rect.position.x + 0.4, rect.end.y - 0.7),
			]), color)
		elif kind == "circle":
			draw_circle(rect.get_center(), minf(rect.size.x, rect.size.y) * 0.5, color)
		elif kind == "diamond":
			var center := rect.get_center()
			var half := minf(rect.size.x, rect.size.y) * 0.5
			draw_polyline(PackedVector2Array([
				center + Vector2(0.0, -half),
				center + Vector2(half, 0.0),
				center + Vector2(0.0, half),
				center + Vector2(-half, 0.0),
				center + Vector2(0.0, -half),
			]), color, 1.5, true)
		else:
			draw_rect(rect, color, true)
	for entry_layout in layout.get("entries", []):
		var text_rect: Rect2 = entry_layout["text_rect"]
		var baseline := (
			text_rect.position.y
			+ (text_rect.size.y - font.get_height(font_size)) * 0.5
			+ font.get_ascent(font_size)
		)
		draw_string(
			font,
			Vector2(text_rect.position.x, baseline),
			str(entry_layout.get("label", "")),
			HORIZONTAL_ALIGNMENT_RIGHT if rtl else HORIZONTAL_ALIGNMENT_LEFT,
			text_rect.size.x,
			font_size,
			TEXT_COLOR
		)
