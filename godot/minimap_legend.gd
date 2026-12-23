extends Control

const Design = preload("res://ui_theme.gd")

## Compact per-layer key drawn in the dedicated row between the minimap square
## and the footer. Purely presentational: no source reads, no focus stop, and
## no mouse capture (clicks pass through to the panel/world as before). Colors
## arrive already resolved from the active minimap palette and are drawn as
## given, so the key is the rendered symbol palette verbatim.
##
## It also owns the legend key's Copy / Export TSV model
## (`base.ui.minimap.legend_export.*`): every modeled symbol row in model order
## independent of the two-row display cap, scroll, focus, or selection, with a
## localized header, `—` plus a Missing reason for absent fields, standard TSV
## quoting, an injectable clipboard seam, and a bounded atomic
## `user://exports/minimap_legend.tsv` write. Exporting is read-only: it never
## mutates the entries, their status, the minimap view, a store, or a save.

## Micro-key type sizes are a fit-to-width layout budget (a whole layer's key
## in two short rows), not chrome: the row shrinks instead of overflowing.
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

## Chrome from the design tokens; entry swatch colours stay palette data.
## Chrome resolves through the mode-aware accessors at draw time, so the
## legend follows a live Dark/Light switch with the rest of the minimap.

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
	draw_style_box(
		Design.box(Design.surface_alt(), Design.border(), 1, Design.RADIUS_SMALL, Vector4.ZERO),
		Rect2(Vector2.ZERO, size)
	)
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
				Design.text_muted()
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
			Design.text()
		)


# --- legend key Copy / Export TSV ------------------------------------------
#
# The minimap hosts the focusable actions and the clipboard/status surface; this
# control owns the deterministic export model so the drawn key and the exported
# key can never disagree. Nothing here reads a source or mutates an entry.

const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "minimap_legend.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const NOT_AVAILABLE := "—"
const A11Y_MAX := 120

var _export_i18n = null
var _export_layer_id := ""
var _export_layer_label := ""
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}


## Bind the locale and layer identity used by the localized export. Called from
## the minimap on every legend refresh, so a live locale switch re-renders the
## next export without reading any source.
func set_export_context(i18n, layer_id: String, layer_label: String) -> void:
	_export_i18n = i18n
	_export_layer_id = layer_id
	_export_layer_label = layer_label


## True when the drawn key has at least one modeled symbol row to export.
func export_available() -> bool:
	return _status_mode == "ok" and not _entries.is_empty()


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore the defaults.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(EXPORT_FILENAME)


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func export_columns() -> Array:
	return [
		_t("base.ui.minimap.legend_export.column.layer", "Layer"),
		_t("base.ui.minimap.legend_export.column.symbol", "Symbol"),
		_t("base.ui.minimap.legend_export.column.label", "Label"),
		_t("base.ui.minimap.legend_export.column.kind", "Kind"),
		_t("base.ui.minimap.legend_export.column.colors", "Colors"),
		_t("base.ui.minimap.legend_export.column.outline", "Outline"),
		_t("base.ui.minimap.legend_export.column.palette", "Palette keys"),
		_t("base.ui.minimap.legend_export.column.visible", "Visible"),
		_t("base.ui.minimap.legend_export.column.enabled", "Enabled"),
		_t("base.ui.minimap.legend_export.column.missing", "Missing"),
	]


func _missing_reason(code: String) -> String:
	return _t(
		"base.ui.minimap.legend_export.missing.%s" % code,
		"%s unavailable." % code.capitalize()
	)


func _yes_no(value: bool) -> String:
	return _t(
		"base.ui.minimap.legend_export.yes" if value
			else "base.ui.minimap.legend_export.no",
		"Yes" if value else "No"
	)


func _none_text() -> String:
	return _t("base.ui.minimap.export.none", "None")


func _status_label() -> String:
	match _status_mode:
		"ok":
			return _t("base.ui.minimap.export.status.ok", "OK")
		"empty":
			return _t("base.ui.minimap.export.status.empty", "Empty")
	return _t("base.ui.minimap.export.status.unavailable", "Unavailable")


func _color_text(color: Color) -> String:
	return "#" + color.to_html(true)


## Valid colors of one entry: the `colors` array when present, else the single
## `color` field. Invalid items are dropped, never coerced.
func _entry_colors(entry: Dictionary) -> Array:
	var out: Array = []
	var raw = entry.get("colors", null)
	if raw is Array:
		for item in raw:
			if item is Color:
				out.append(item as Color)
	if out.is_empty():
		var single = entry.get("color", null)
		if single is Color:
			out.append(single as Color)
	return out


## Ids of entries that the compact two-row key actually lays out at the current
## width. Used for the Visible column only; it never filters exported rows.
## The drawing layout requires dictionary entries, so a malformed entry reports
## nothing displayed instead of crashing the export.
func _displayed_symbol_ids() -> Dictionary:
	var ids := {}
	for entry in _entries:
		if not (entry is Dictionary):
			return ids
	var layout := layout_state()
	for item in layout.get("entries", []):
		if item is Dictionary:
			ids[str((item as Dictionary).get("id", ""))] = true
	return ids


## Every modeled symbol row in model order, independent of the display cap,
## scroll, focus, or selection. Absent/malformed fields render `—` with a
## localized Missing reason; nothing is fabricated.
func export_rows() -> Array:
	var rows: Array = []
	var displayed := _displayed_symbol_ids()
	for index in _entries.size():
		var raw = _entries[index]
		var missing: Array[String] = []
		var symbol := ""
		var label := ""
		var kind := ""
		var colors: Array = []
		var outline_text := _none_text()
		var palette_text := _none_text()
		if not (raw is Dictionary):
			missing.append(_missing_reason("symbol"))
			missing.append(_missing_reason("label"))
			missing.append(_missing_reason("kind"))
			missing.append(_missing_reason("color"))
		else:
			var entry: Dictionary = raw
			var id_value = entry.get("id", null)
			if typeof(id_value) == TYPE_STRING and not str(id_value).is_empty():
				symbol = str(id_value)
			else:
				missing.append(_missing_reason("symbol"))
			var label_value = entry.get("label", null)
			if typeof(label_value) == TYPE_STRING and not str(label_value).is_empty():
				label = str(label_value)
			else:
				missing.append(_missing_reason("label"))
			var kind_value = entry.get("kind", null)
			if typeof(kind_value) == TYPE_STRING and not str(kind_value).is_empty():
				kind = str(kind_value)
			else:
				missing.append(_missing_reason("kind"))
			colors = _entry_colors(entry)
			if colors.is_empty():
				missing.append(_missing_reason("color"))
			var outline = entry.get("outline", null)
			if outline is Color:
				outline_text = _color_text(outline as Color)
			elif outline != null:
				outline_text = NOT_AVAILABLE
				missing.append(_missing_reason("outline"))
			var palette = entry.get("palette_keys", null)
			if palette is Array:
				var keys: Array[String] = []
				for key in palette:
					if (typeof(key) == TYPE_STRING or typeof(key) == TYPE_STRING_NAME) \
							and not str(key).is_empty():
						keys.append(str(key))
				if not keys.is_empty():
					palette_text = ", ".join(keys)
			elif palette != null:
				palette_text = NOT_AVAILABLE
				missing.append(_missing_reason("palette"))
		var color_texts: Array[String] = []
		for color in colors:
			color_texts.append(_color_text(color as Color))
		rows.append([
			_export_layer_text(),
			symbol if not symbol.is_empty() else NOT_AVAILABLE,
			label if not label.is_empty() else NOT_AVAILABLE,
			kind if not kind.is_empty() else NOT_AVAILABLE,
			", ".join(color_texts) if not color_texts.is_empty() else NOT_AVAILABLE,
			outline_text,
			palette_text,
			_yes_no(not symbol.is_empty() and displayed.has(symbol)),
			_yes_no(_status_mode == "ok" and not colors.is_empty()),
			" · ".join(missing) if not missing.is_empty() else NOT_AVAILABLE,
		])
	return rows


func _export_layer_text() -> String:
	if not _export_layer_label.is_empty():
		return _export_layer_label
	return NOT_AVAILABLE


func export_summary() -> String:
	return _t(
		"base.ui.minimap.legend_export.summary",
		"{layer} legend key — {status} · {entries} symbols · {visible} visible · {rows} rows",
		{
			"layer": _export_layer_text(),
			"status": _status_label(),
			"entries": str(_entries.size()),
			"visible": str(_displayed_symbol_ids().size()),
			"rows": str(_entries.size()),
		}
	)


## Quote a TSV cell when it contains a tab, LF, CR, quote, or backslash: quotes
## double and backslashes become `\\`, so a literal `\t` can never be mistaken
## for a column break. Plain cells stay byte-identical.
static func escape_tsv(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n") or value.contains("\r")
		or value.contains("\"") or value.contains("\\")
	):
		return value
	return "\"" + value.replace("\\", "\\\\").replace("\"", "\"\"") + "\""


static func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(escape_tsv(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(escape_tsv(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


## Summary comment plus header and rows, LF endings, deterministic trailing
## newline. No modeled entries produce an empty string so callers refuse rather
## than writing a header-only file.
func export_text() -> String:
	var rows := export_rows()
	if rows.is_empty():
		return ""
	var summary := export_summary().replace("\t", " ").replace("\r", " ") \
		.replace("\n", " ").strip_edges()
	return "# " + summary + "\n" + format_tsv(export_columns(), rows)


func export_within_bounds() -> bool:
	if not export_available():
		return false
	if export_rows().size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


## Copy the full modeled key as TSV. The exact text is always recorded locally;
## the injectable `clipboard_seam(text) -> bool` is the headless test hook, and
## the real DisplayServer clipboard is used only when available. A headless or
## refused clipboard reports an honest unavailable status.
func copy_export(clipboard_seam := Callable()) -> Dictionary:
	var rows := export_rows()
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"text": "",
		"rows": rows.size(),
		"clipboard": false,
		"written": false,
	}
	if rows.is_empty():
		_last_copy_result = result.duplicate(true)
		return result
	var text := export_text()
	result["ok"] = true
	result["text"] = text
	_last_copied_text = text
	var headless := DisplayServer.get_name() == "headless"
	if clipboard_seam.is_valid():
		var accepted = clipboard_seam.call(text)
		if accepted == null or bool(accepted):
			result["clipboard"] = true
			result["written"] = true
			result["status"] = "copied"
		else:
			result["status"] = "unavailable"
			result["reason"] = "seam_refused"
	elif not headless and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(text)
		result["clipboard"] = true
		result["written"] = true
		result["status"] = "copied"
	else:
		result["status"] = "unavailable"
		result["reason"] = "headless" if headless else "no_clipboard"
	_last_copy_result = result.duplicate(true)
	return result


## Export the full modeled key through a sibling `.tmp` plus rename so a partial
## file never appears under the final name. `path` overrides the configured
## target (a directory or trailing slash joins the filename). Refusal statuses
## are `empty`, `too_large` (`rows_cap` / `bytes_cap`), and `failed`
## (`mkdir_failed` / `open_failed` / `write_failed` / `rename_failed`).
func export_tsv(path: String = "") -> Dictionary:
	var rows := export_rows()
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"path": "",
		"file": "",
		"rows": rows.size(),
		"bytes": 0,
		"written": false,
		"text": "",
	}
	if rows.is_empty():
		_last_export_result = result.duplicate(true)
		return result
	var content := export_text()
	if rows.size() > _export_max_rows:
		result["status"] = "too_large"
		result["reason"] = "rows_cap"
		_last_export_result = result.duplicate(true)
		return result
	if content.to_utf8_buffer().size() > _export_max_bytes:
		result["status"] = "too_large"
		result["reason"] = "bytes_cap"
		_last_export_result = result.duplicate(true)
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(EXPORT_FILENAME)
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
	if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
		fail_reason = "mkdir_failed"
	else:
		var tmp_path := abs_path + ".tmp"
		var file := FileAccess.open(tmp_path, FileAccess.WRITE)
		if file == null:
			fail_reason = "open_failed"
		else:
			file.store_string(content)
			file.flush()
			var write_error := file.get_error()
			file.close()
			if write_error != OK:
				fail_reason = "write_failed"
				DirAccess.remove_absolute(tmp_path)
			elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
				fail_reason = "rename_failed"
				DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["reason"] = fail_reason
		_last_export_result = result.duplicate(true)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["written"] = true
	result["text"] = content
	_last_exported_text = content
	_last_export_path = abs_path
	_last_export_result = result.duplicate(true)
	return result


## Localized, bounded status copy for a Copy result.
func copy_status_text(result: Dictionary) -> String:
	match str(result.get("status", "")):
		"copied":
			return _t(
				"base.ui.minimap.legend_export.copied",
				"Copied minimap legend key ({rows} rows).",
				{"rows": str(int(result.get("rows", 0)))}
			)
		"unavailable":
			return _t(
				"base.ui.minimap.legend_export.copy_clipboard_unavailable",
				"Clipboard unavailable; legend key recorded ({rows} rows).",
				{"rows": str(int(result.get("rows", 0)))}
			)
	return _t(
		"base.ui.minimap.legend_export.copy_empty",
		"No modeled legend key to copy."
	)


## Localized, bounded status copy for an Export result.
func export_status_text(result: Dictionary) -> String:
	match str(result.get("status", "")):
		"exported":
			return _t(
				"base.ui.minimap.legend_export.exported",
				"Exported legend key to {file} ({rows} rows).",
				{
					"file": str(result.get("path", "")).get_file(),
					"rows": str(int(result.get("rows", 0))),
				}
			)
		"too_large":
			return _t(
				"base.ui.minimap.legend_export.export_too_large",
				"Legend key too large to export."
			)
		"failed":
			return _t(
				"base.ui.minimap.legend_export.export_failed",
				"Legend export failed: {reason}.",
				{"reason": str(result.get("reason", ""))}
			)
	return _t(
		"base.ui.minimap.legend_export.export_empty",
		"No modeled legend key to export."
	)


## Bounded a11y name/description for the Copy and Export actions.
func action_a11y() -> Dictionary:
	return {
		"copy": {
			"name": _bounded_a11y(_t(
				"base.ui.minimap.legend_export.copy_a11y",
				"Copy minimap legend key"
			)),
			"description": _bounded_a11y(_t(
				"base.ui.minimap.legend_export.copy_desc",
				"Copy every modeled legend symbol as TSV. Ctrl+C works while focused."
			)),
		},
		"export": {
			"name": _bounded_a11y(_t(
				"base.ui.minimap.legend_export.export_a11y",
				"Export minimap legend key TSV"
			)),
			"description": _bounded_a11y(_t(
				"base.ui.minimap.legend_export.export_desc",
				"Export every modeled legend symbol as minimap_legend.tsv in exports."
			)),
		},
	}


func _bounded_a11y(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_MAX:
		return trimmed.substr(0, A11Y_MAX).strip_edges()
	return trimmed


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _export_i18n == null:
		var text := fallback
		for token in params.keys():
			text = text.replace("{%s}" % str(token), str(params[token]))
		return text
	var value := str(_export_i18n.t(key, params))
	return fallback if value.is_empty() else value
