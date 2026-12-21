extends RefCounted

## Screen-reader data table mode for the world overlays (docs/100 B-52,
## docs/101, docs/102).
##
## A read-only modal that presents the active overlay's current rows as a
## Tree-like focusable table. It reads only the state dictionaries the world
## already exposes to the overlays and dashboard (city summary, utility and
## service payloads, placements, construction sites, traffic graph, zones,
## waste, health, fire); it never calls the bridge and never mutates a store.
##
## Supported tables:
##   - city:    housing / jobs / utilities, plus waste / health / fire when
##              those stores are open;
##   - service: service and utility coverage sites with each site's radius and
##              served-home count, plus the served / unserved / no-coverage
##              summary;
##   - traffic: road graph roads / nodes / edges / components / connected /
##              total length;
##   - zones:   painted zone cells and share per kind.
##
## Filter:
##   - A focusable LineEdit and Clear button above the grid filter the visible
##     rows live (case-insensitive, trim-leading/trailing whitespace) across
##     every displayed cell (including the first-column row header) in the
##     current table model. An empty/whitespace query shows all rows exactly as
##     before; a true empty dataset and a filter no-match are distinct
##     localized states.
##   - Filtering keeps row order, updates the visible cursor/row indices, and
##     applies to every overlay. Copy / Ctrl+C and Export TSV operate on the
##     filtered visible rows with the visible column headers, and report
##     filtered counts while the filter is active. Open resets the filter;
##     Clear restores all rows and falls focus back to the filter field.
##
## Sort:
##   - A focusable Sort button above the grid cycles Default -> each visible
##     column ascending -> descending (Left/Right step one mode, Enter/Space/A
##     or click cycle forward). Columns and headers come from the current
##     table; if an overlay refresh removes the active column the mode falls
##     back to Default. Sort applies after the filter and before the grid,
##     focus/navigation indices, Copy, and Export bounds, so every surface
##     reflects the same deterministic order.
##   - Cells are compared numeric-aware when both trimmed values are plain
##     signed decimal numerals (optional single decimal point, optional trailing
##     `%`), otherwise case-insensitively lexicographically (numeric values
##     before text in ascending order; descending reverses the comparison).
##     Equal values always keep the original model row index ascending in both
##     directions (stable tie-breaker). Sort state is session-only modal
##     presentation state and resets to Default on Open.
##
## Interaction:
##   - Arrows / D-pad move the cell cursor by row and column; Home/End jump to
##     the row edges, Page Up/Down move five rows, Up from the first row (or
##     Down from the filter bar) crosses between the filter bar and the grid,
##     and Tab / Shift+Tab cycle the filter field, Clear, the cell grid, Copy,
##     Export TSV, and Close. While the filter field has focus, editable keys
##     and caret keys (Left/Right/Home/End) stay with the LineEdit and never
##     reach table navigation or world hotkeys.
##   - Enter/Space/A activates Copy, Export TSV, Clear, or Close; Ctrl+C copies
##     the visible (filtered) table as TSV; Esc/B closes. Export writes an
##     atomic deterministic `data_table_<overlay>.tsv` under `user://exports/`
##     (or an injected directory for tests) with RFC-style quoted TSV fields, a
##     header matching the visible table, and a trailing newline. The modal
##     owns every key/pad event while open, so world hotkeys never leak
##     through.
##   - Every focused cell carries its localized row label and column header in
##     its accessibility name and announces the same sentence through a
##     zero-alpha 1x1 polite live region. Open, close, copy, and export announce
##     politely too.
##
## The UI is built once on the host scene and reused; `refresh()` rebuilds
## only the table cells. The headless smoke feeds fixed dictionaries directly
## without a world, a save, or a server.

signal closed

const UiDirection = preload("res://ui_direction.gd")
const A11Y_LIVE_POLITE := 1
## Above photo mode (88) and the photo gallery (89), below pause (90).
const LAYER := 89
const A11Y_DESCRIPTION_MAX := 160
const EXPORT_DIR := "user://exports"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const PANEL_MIN_W := 700.0
const FILTER_MAX_LENGTH := 64
const SCROLL_MIN_H := 180.0
const CELL_MIN_H := 30.0
const CELL_MIN_W_WIDE := 150.0
const CELL_MIN_W_NARROW := 200.0
const EPSILON := 0.000_001
const DASH := "—"
const NETWORK_ORDER: Array[String] = [
	"water", "power", "school", "clinic", "fire", "police",
]
const ZONE_ORDER: Array[String] = [
	"residential", "commercial", "industrial", "park",
]
const OVERLAYS: Array[String] = ["city", "service", "traffic", "zones"]

var _host: Node
var _i18n
var _layer: CanvasLayer
var _root: Control
var _panel: PanelContainer
var _title: Label
var _subtitle: Label
var _filter_bar: HBoxContainer
var _filter_label: Label
var _filter_edit: LineEdit
var _clear_filter_button: Button
var _sort_button: Button
var _filter_status: Label
var _sort_status: Label
var _scroll: ScrollContainer
var _grid: GridContainer
var _empty_label: Label
var _status: Label
var _hint: Label
var _copy_button: Button
var _export_button: Button
var _close_button: Button
var _a11y: Label

var _open := false
var _overlay := "city"
var _last_state: Dictionary = {}
var _columns: Array = []
var _all_rows: Array = []
var _rows: Array = []
var _filter_text := ""
var _filter_updating := false
var _sort_column := -1
var _sort_ascending := true
var _header_labels: Array = []
var _cells: Array = []
var _row := 0
var _col := 0
var _suppress_focus_announce := false
var _copy_requests := 0
var _last_copied_text := ""
var _last_copy_result: Dictionary = {}
var _export_dir := ""
var _export_requests := 0
var _last_exported_text := ""
var _last_export_path := ""
var _last_export_result: Dictionary = {}
var _announce_count := 0
var _last_announcement := ""
var _last_announcement_kind := ""


## Build the modal on the host scene. The host must be inside the tree.
func setup(host: Node, i18n) -> void:
	_host = host
	_i18n = i18n
	_build_ui()
	_apply_labels()
	_apply_direction()


func configure(i18n) -> void:
	if i18n == null:
		return
	_i18n = i18n
	if _root == null:
		return
	_apply_labels()
	_apply_direction()
	if _open:
		refresh(_last_state, _overlay)


## Mirror/unmirror the full-rect modal root (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _root != null and is_instance_valid(_root):
		UiDirection.apply_root(_root, direction)


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


func dispose() -> void:
	if _layer != null and is_instance_valid(_layer):
		_layer.queue_free()
	_layer = null
	_root = null
	_open = false
	_all_rows.clear()
	_rows.clear()
	_filter_text = ""
	_sort_column = -1
	_sort_ascending = true
	_cells.clear()
	_header_labels.clear()


func is_open() -> bool:
	return _open


func overlay_id() -> String:
	return _overlay


func live_region() -> Label:
	return _a11y


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func close_button() -> Button:
	return _close_button


func filter_node() -> LineEdit:
	return _filter_edit


func clear_filter_button() -> Button:
	return _clear_filter_button


func sort_button() -> Button:
	return _sort_button


func sort_column() -> int:
	return _sort_column


func sort_ascending() -> bool:
	return _sort_ascending


func sort_has_focus() -> bool:
	return _sort_button != null and is_instance_valid(_sort_button) \
		and _sort_button.has_focus()


func sort_text() -> String:
	return _sort_button.text if _sort_button != null else ""


func sort_status_text() -> String:
	return _sort_status.text if _sort_status != null else ""


func sort_status_visible() -> bool:
	return _sort_status != null and _sort_status.visible


func filter_text() -> String:
	return _filter_text


func filter_placeholder() -> String:
	return _filter_edit.placeholder_text if _filter_edit != null else ""


func filter_has_focus() -> bool:
	return _filter_edit != null and is_instance_valid(_filter_edit) \
		and _filter_edit.has_focus()


func clear_has_focus() -> bool:
	return _clear_filter_button != null and is_instance_valid(_clear_filter_button) \
		and _clear_filter_button.has_focus()


func filter_status_text() -> String:
	return _filter_status.text if _filter_status != null else ""


func filter_status_visible() -> bool:
	return _filter_status != null and _filter_status.visible


func is_filter_active() -> bool:
	return not _normalized_query().is_empty()


func total_row_count() -> int:
	return _all_rows.size()


func panel_node() -> PanelContainer:
	return _panel


func row_count() -> int:
	return _rows.size()


func column_count() -> int:
	return _columns.size()


func header_names() -> Array:
	return _columns.duplicate()


func row_cells(index: int) -> Array:
	if index < 0 or index >= _rows.size():
		return []
	return (_rows[index] as Array).duplicate()


func focused_row() -> int:
	return _row if not _rows.is_empty() else -1


func focused_column() -> int:
	return _col if not _rows.is_empty() else -1


func focused_cell_text() -> String:
	if _row < 0 or _row >= _rows.size() or _col < 0 or _col >= _columns.size():
		return ""
	var row: Array = _rows[_row]
	return str(row[_col]) if _col < row.size() else ""


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


func last_copied_text() -> String:
	return _last_copied_text


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func export_limits() -> Dictionary:
	return {
		"rows": MAX_EXPORT_ROWS,
		"bytes": MAX_EXPORT_BYTES,
	}


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


func export_filename(overlay: String = "") -> String:
	var id := overlay if OVERLAYS.has(overlay) else _overlay
	if not OVERLAYS.has(id):
		id = "city"
	return "data_table_%s.tsv" % id


func export_path(overlay: String = "") -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename(overlay))


func export_text() -> String:
	if _rows.is_empty() or _columns.is_empty():
		return ""
	return table_tsv() + "\n"


func status_text() -> String:
	return _status.text if _status != null else ""


func title_text() -> String:
	return _title.text if _title != null else ""


func subtitle_text() -> String:
	return _subtitle.text if _subtitle != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func empty_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func grid_visible() -> bool:
	return _grid != null and _grid.visible


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes using
## standard double-quote escaping so row/column shape survives round trips.
func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = []
		if row is Array:
			cells = row
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


func table_tsv() -> String:
	return format_tsv(_columns, _rows)


func export_within_bounds(columns: Array, rows: Array) -> bool:
	if columns.is_empty() or rows.size() > MAX_EXPORT_ROWS:
		return false
	var text := format_tsv(columns, rows)
	return (text + "\n").to_utf8_buffer().size() <= MAX_EXPORT_BYTES


func cell_accessibility_name(r: int, c: int) -> String:
	if r < 0 or r >= _rows.size() or c < 0 or c >= _columns.size():
		return ""
	var row: Array = _rows[r]
	var label := str(row[0]) if not row.is_empty() else ""
	var value := str(row[c]) if c < row.size() else ""
	var header := str(_columns[c])
	if c == 0:
		return _bounded(_t(
			"base.ui.data_table.cell_name_first",
			"{column}: {value}",
			{"column": header, "value": value}
		))
	return _bounded(_t(
		"base.ui.data_table.cell_a11y",
		"{row}, {column}: {value}",
		{"row": label, "column": header, "value": value}
	))


## Build a normalized table from overlay state dictionaries. Pure over the
## supplied dictionaries; no scene, bridge, or profile is touched.
## `overlay` is one of `city`, `service`, `traffic`, `zones`; an empty value is
## inferred from `state.get("overlay", "city")`.
func build_table(state: Dictionary, overlay: String = "") -> Dictionary:
	var resolved := _resolve_overlay(state, overlay)
	var columns: Array = []
	var rows: Array = []
	match resolved:
		"service":
			columns = [
				_t("base.ui.data_table.column.site", "Site"),
				_t("base.ui.data_table.column.kind", "Kind"),
				_t("base.ui.data_table.column.radius", "Radius"),
				_t("base.ui.data_table.column.served", "Served"),
			]
			rows = _build_service_rows(state)
		"traffic":
			columns = [
				_t("base.ui.data_table.column.metric", "Metric"),
				_t("base.ui.data_table.column.value", "Value"),
			]
			rows = _build_traffic_rows(state)
		"zones":
			columns = [
				_t("base.ui.data_table.column.zone", "Zone"),
				_t("base.ui.data_table.column.cells", "Cells"),
				_t("base.ui.data_table.column.share", "Share"),
			]
			rows = _build_zone_rows(state)
		_:
			resolved = "city"
			columns = [
				_t("base.ui.data_table.column.metric", "Metric"),
				_t("base.ui.data_table.column.value", "Value"),
				_t("base.ui.data_table.column.detail", "Detail"),
			]
			rows = _build_city_rows(state)
	return {
		"overlay": resolved,
		"title": _overlay_title(resolved),
		"columns": columns,
		"rows": rows,
		"empty": rows.is_empty(),
	}


## Open the modal on a fresh state snapshot. Returns false only when the UI
## was not set up or the modal is already open. Opening always resets the
## filter so the first view matches the unfiltered table exactly.
func open(state: Dictionary = {}, overlay: String = "") -> bool:
	if _open or _root == null:
		return false
	_open = true
	_filter_text = ""
	_sort_column = -1
	_sort_ascending = true
	_sync_filter_field()
	_last_state = state.duplicate(true)
	_overlay = ""
	refresh(_last_state, overlay)
	_root.visible = true
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	if _rows.is_empty():
		_focus_control(_close_button, false)
	else:
		_focus_cell(0, 0, false)
	if _rows.is_empty():
		_announce(_t(
			"base.ui.data_table.opened_empty",
			"{title}. No rows for this overlay.",
			{"title": _overlay_title(_overlay)}
		), "open")
	else:
		_announce(_t(
			"base.ui.data_table.opened",
			"{title}. {rows} rows.",
			{"title": _overlay_title(_overlay), "rows": _fmt_int(_rows.size())}
		), "open")
	return true


func close() -> bool:
	if not _open:
		return false
	_open = false
	if _root != null:
		var owner := _host.get_viewport().gui_get_focus_owner() if _host != null else null
		if owner != null and _root.is_ancestor_of(owner):
			owner.release_focus()
		_root.visible = false
	_set_status("")
	_announce(_t("base.ui.data_table.closed", "Data table closed."), "close")
	closed.emit()
	return true


## Rebuild the table from new state. Keeps the modal open/closed state and the
## active filter query, resets the cursor to the first cell when the previous
## cursor is out of range, and refocuses without announcing over an open/close
## line. Filter changes go through `_apply_filter_change()` instead.
func refresh(state: Dictionary = {}, overlay: String = "") -> int:
	if _root == null:
		return 0
	var owner: Control = null
	if _root.is_inside_tree():
		owner = _root.get_viewport().gui_get_focus_owner()
	var keep_filter_focus := owner != null and owner == _filter_edit
	var keep_clear_focus := owner != null and owner == _clear_filter_button
	var keep_sort_focus := owner != null and owner == _sort_button
	_last_state = state.duplicate(true)
	if not overlay.is_empty():
		_overlay = _resolve_overlay(_last_state, overlay)
	elif not OVERLAYS.has(_overlay):
		_overlay = "city"
	var table := build_table(_last_state, _overlay)
	_overlay = str(table.get("overlay", "city"))
	_columns = (table.get("columns", []) as Array).duplicate()
	_all_rows = (table.get("rows", []) as Array).duplicate(true)
	if _sort_column >= _columns.size() or _columns.is_empty():
		_sort_column = -1
		_sort_ascending = true
	_compute_visible_rows()
	_row = clampi(_row, 0, maxi(_rows.size() - 1, 0))
	_col = clampi(_col, 0, maxi(_columns.size() - 1, 0))
	_rebuild_grid()
	_apply_labels()
	if _open:
		if keep_filter_focus:
			_focus_control(_filter_edit, false)
		elif keep_clear_focus and _clear_filter_button != null \
				and not _clear_filter_button.disabled:
			_focus_control(_clear_filter_button, false)
		elif keep_sort_focus and _sort_button != null \
				and not _sort_button.disabled:
			_focus_control(_sort_button, false)
		elif _rows.is_empty():
			if _all_rows.is_empty() or _normalized_query().is_empty():
				_focus_control(_close_button, false)
			else:
				_focus_control(_filter_edit, false)
		else:
			_focus_cell(_row, _col, false)
	return _rows.size()


## Normalized trim + case-insensitive filter query.
func _normalized_query() -> String:
	return _filter_text.strip_edges().to_lower()


## A row matches when the query is a substring of any displayed cell in the
## row (including the first-column row header), case-insensitively.
func _row_matches(row: Array, query: String) -> bool:
	if query.is_empty():
		return true
	for column in _columns.size():
		var cell := str(row[column]) if column < row.size() else ""
		if cell.to_lower().contains(query):
			return true
	return false


func _compute_visible_rows() -> void:
	var query := _normalized_query()
	var filtered: Array = []
	var originals: Array = []
	if query.is_empty():
		for index in _all_rows.size():
			var row = _all_rows[index]
			if row is Array:
				filtered.append((row as Array).duplicate(true))
				originals.append(index)
	else:
		for index in _all_rows.size():
			var row = _all_rows[index]
			if row is Array and _row_matches(row, query):
				filtered.append((row as Array).duplicate(true))
				originals.append(index)
	if _sort_column < 0 or _sort_column >= _columns.size():
		_rows = filtered
		return
	var ordered: Array = []
	for index in filtered.size():
		ordered.append({
			"row": filtered[index],
			"index": originals[index],
		})
	ordered.sort_custom(_sorted_entry_less)
	_rows = []
	for item in ordered:
		_rows.append(item["row"])


## Deterministic sort comparator for the active column and direction. Equal
## cells always fall back to the original model row index ascending so the
## result is a strict total order independent of the sort implementation.
func _sorted_entry_less(a: Dictionary, b: Dictionary) -> bool:
	var a_row: Array = a["row"]
	var b_row: Array = b["row"]
	var cmp := _compare_sort_cells(
		_sort_cell(a_row, _sort_column),
		_sort_cell(b_row, _sort_column)
	)
	if not _sort_ascending:
		cmp = -cmp
	if cmp != 0:
		return cmp < 0
	return int(a["index"]) < int(b["index"])


func _sort_cell(row: Array, column: int) -> String:
	if column < 0 or column >= row.size():
		return ""
	return str(row[column])


## Numeric-aware, locale-independent comparison: both cells numeric -> numeric
## value; numeric vs text -> numeric first; otherwise trimmed case-insensitive
## lexicographic order. Equal values return 0 so the original row index breaks
## ties deterministically.
func _compare_sort_cells(a: String, b: String) -> int:
	var a_number := _parse_sort_number(a)
	var b_number := _parse_sort_number(b)
	var a_ok := bool(a_number.get("ok", false))
	var b_ok := bool(b_number.get("ok", false))
	if a_ok and b_ok:
		var a_value := float(a_number.get("value", 0.0))
		var b_value := float(b_number.get("value", 0.0))
		if a_value < b_value:
			return -1
		if a_value > b_value:
			return 1
		return 0
	if a_ok != b_ok:
		return -1 if a_ok else 1
	var a_text := a.strip_edges().to_lower()
	var b_text := b.strip_edges().to_lower()
	if a_text < b_text:
		return -1
	if a_text > b_text:
		return 1
	return 0


## Parse a plain signed decimal numeral (optional single decimal point and
## optional trailing `%`) without locale grouping separators. Anything else is
## treated as text so comparisons stay coherent across EN/DE formatting.
func _parse_sort_number(text: String) -> Dictionary:
	var value := text.strip_edges()
	if value.is_empty():
		return {"ok": false, "value": 0.0}
	if value.ends_with("%"):
		value = value.substr(0, value.length() - 1).strip_edges()
	var body := value
	if body.begins_with("+") or body.begins_with("-"):
		body = body.substr(1)
	if body.is_empty() or (body.begins_with(".") and body.length() == 1):
		return {"ok": false, "value": 0.0}
	var dots := 0
	for index in body.length():
		var ch := body.substr(index, 1)
		if ch == ".":
			dots += 1
			if dots > 1:
				return {"ok": false, "value": 0.0}
		elif ch < "0" or ch > "9":
			return {"ok": false, "value": 0.0}
	if body.ends_with("."):
		return {"ok": false, "value": 0.0}
	var parsed := value.to_float()
	if not is_finite(parsed):
		return {"ok": false, "value": 0.0}
	return {"ok": true, "value": parsed}


func _sync_filter_field() -> void:
	if _filter_edit == null:
		return
	if _filter_edit.text == _filter_text:
		return
	_filter_updating = true
	_filter_edit.text = _filter_text
	_filter_updating = false


func _on_filter_changed(text: String) -> void:
	if _filter_updating or not _open:
		return
	_filter_text = text.substr(0, FILTER_MAX_LENGTH)
	_sync_filter_field()
	_apply_filter_change(true)


func _on_clear_pressed() -> void:
	if not _open:
		return
	clear_filter(true)


## Programmatic filter setter (smoke and tests). Uses the same rebuild,
## focus restore, and announcement path as typing into the field.
func set_filter_text(text: String, announce: bool = true) -> void:
	if _filter_edit == null:
		return
	_filter_text = text.substr(0, FILTER_MAX_LENGTH)
	_sync_filter_field()
	if _open:
		_apply_filter_change(announce)


## Reset the filter field and restore the full table.
func clear_filter(announce: bool = true) -> void:
	if _filter_edit == null:
		return
	_filter_text = ""
	_sync_filter_field()
	if _open:
		_apply_filter_change(announce)


func _apply_filter_change(announce: bool) -> void:
	if _root == null:
		return
	var owner: Control = null
	if _root.is_inside_tree():
		owner = _root.get_viewport().gui_get_focus_owner()
	var owner_filter := owner != null and owner == _filter_edit
	var owner_clear := owner != null and owner == _clear_filter_button
	var owner_sort := owner != null and owner == _sort_button
	var owner_action: Control = null
	if owner != null and (owner == _copy_button or owner == _export_button \
			or owner == _close_button):
		owner_action = owner
	_compute_visible_rows()
	_row = clampi(_row, 0, maxi(_rows.size() - 1, 0))
	_col = clampi(_col, 0, maxi(_columns.size() - 1, 0))
	_rebuild_grid()
	_apply_labels()
	if _scroll != null:
		_scroll.scroll_vertical = 0
	if not _open:
		return
	if owner_filter:
		_focus_control(_filter_edit, false)
	elif owner_clear:
		if _clear_filter_button != null and not _clear_filter_button.disabled:
			_focus_control(_clear_filter_button, false)
		else:
			_focus_control(_filter_edit, false)
	elif owner_sort:
		if _sort_button != null and not _sort_button.disabled:
			_focus_control(_sort_button, false)
		else:
			_focus_control(_filter_edit, false)
	elif owner_action != null and not (owner_action is BaseButton \
			and (owner_action as BaseButton).disabled):
		_focus_control(owner_action, false)
	elif _rows.is_empty():
		if _all_rows.is_empty():
			_focus_control(_close_button, false)
		else:
			_focus_control(_filter_edit, false)
	else:
		_focus_cell(_row, _col, false)
	if announce:
		_announce_filter_result()


func _announce_filter_result() -> void:
	var total := _all_rows.size()
	if _normalized_query().is_empty():
		_announce(_t(
			"base.ui.data_table.filter.announce_all",
			"Showing all {total} rows.",
			{"total": _fmt_int(total)}
		), "filter")
		return
	if _rows.is_empty():
		_announce(_t(
			"base.ui.data_table.filter.announce_empty",
			"No rows match. Showing 0 of {total} rows.",
			{"total": _fmt_int(total)}
		), "filter")
		return
	_announce(_t(
		"base.ui.data_table.filter.announce",
		"Showing {shown} of {total} rows.",
		{"shown": _fmt_int(_rows.size()), "total": _fmt_int(total)}
	), "filter")


## Cycle the deterministic sort mode: Default -> column 0 ascending/descending
## -> column 1 ascending/descending -> ... over the visible columns. Session
## only; resets to Default on Open, applies after the filter, keeps focus on
## the sort control, and announces politely.
func cycle_sort(step: int = 1) -> bool:
	if not _open or _root == null or _sort_button == null \
			or _sort_button.disabled or _columns.is_empty():
		return false
	var total_modes := 1 + _columns.size() * 2
	var current := 0
	if _sort_column >= 0 and _sort_column < _columns.size():
		current = 1 + _sort_column * 2 + (0 if _sort_ascending else 1)
	var next := posmod(current + step, total_modes)
	if next == 0:
		_sort_column = -1
		_sort_ascending = true
	else:
		var zero := next - 1
		_sort_column = zero >> 1
		_sort_ascending = (zero & 1) == 0
	_apply_sort_change(true)
	return true


## Select a visible column directly (column -1 restores Default order).
func set_sort(column: int, ascending: bool = true, announce: bool = true) -> bool:
	if not _open or _root == null or _columns.is_empty() \
			or _sort_button == null or _sort_button.disabled:
		return false
	if column < -1 or column >= _columns.size():
		return false
	if column == _sort_column and (column < 0 or ascending == _sort_ascending):
		return false
	_sort_column = column
	_sort_ascending = true if column < 0 else ascending
	_apply_sort_change(announce)
	return true


func _on_sort_pressed() -> void:
	if not _open or _sort_button == null or _sort_button.disabled:
		return
	if not _sort_button.has_focus():
		_sort_button.grab_focus()
	cycle_sort(1)


func _apply_sort_change(announce: bool) -> void:
	if _root == null:
		return
	var owner: Control = null
	if _root.is_inside_tree():
		owner = _root.get_viewport().gui_get_focus_owner()
	var owner_filter := owner != null and owner == _filter_edit
	var owner_clear := owner != null and owner == _clear_filter_button
	var owner_sort := owner != null and owner == _sort_button
	var owner_action: Control = null
	if owner != null and (owner == _copy_button or owner == _export_button \
			or owner == _close_button):
		owner_action = owner
	_compute_visible_rows()
	_row = clampi(_row, 0, maxi(_rows.size() - 1, 0))
	_col = clampi(_col, 0, maxi(_columns.size() - 1, 0))
	_rebuild_grid()
	_apply_labels()
	if _scroll != null:
		_scroll.scroll_vertical = 0
	if not _open:
		return
	if owner_filter:
		_focus_control(_filter_edit, false)
	elif owner_clear:
		if _clear_filter_button != null and not _clear_filter_button.disabled:
			_focus_control(_clear_filter_button, false)
		else:
			_focus_control(_filter_edit, false)
	elif owner_sort:
		if _sort_button != null and not _sort_button.disabled:
			_focus_control(_sort_button, false)
		else:
			_focus_control(_filter_edit, false)
	elif owner_action != null and not (owner_action is BaseButton \
			and (owner_action as BaseButton).disabled):
		_focus_control(owner_action, false)
	elif _rows.is_empty():
		if _all_rows.is_empty():
			_focus_control(_close_button, false)
		else:
			_focus_control(_filter_edit, false)
	else:
		_focus_cell(_row, _col, false)
	if announce:
		_announce_sort_result()


func _announce_sort_result() -> void:
	var shown := _fmt_int(_rows.size())
	var total := _fmt_int(_all_rows.size())
	if _sort_column < 0 or _sort_column >= _columns.size():
		_announce(_t(
			"base.ui.data_table.sort.announce_default",
			"Default row order. Showing {shown} of {total} rows.",
			{"shown": shown, "total": total}
		), "sort")
		return
	_announce(_t(
		"base.ui.data_table.sort.announce",
		"Sorted by {column} ({direction}). Showing {shown} of {total} rows.",
		{
			"column": str(_columns[_sort_column]),
			"direction": _sort_direction_text(),
			"shown": shown,
			"total": total,
		}
	), "sort")


func _sort_value_text() -> String:
	if _sort_column < 0 or _sort_column >= _columns.size():
		return _t("base.ui.data_table.sort.default", "Default")
	var column := str(_columns[_sort_column])
	if _sort_ascending:
		return _t(
			"base.ui.data_table.sort.ascending",
			"{column} ↑",
			{"column": column}
		)
	return _t(
		"base.ui.data_table.sort.descending",
		"{column} ↓",
		{"column": column}
	)


func _sort_direction_text() -> String:
	if _sort_ascending:
		return _t("base.ui.data_table.sort.ascending_label", "ascending")
	return _t("base.ui.data_table.sort.descending_label", "descending")


## Copy the visible table as TSV (only filtered rows while a filter is
## active, with the visible column headers). A headless display server records
## the value and reports an unavailable clipboard status without pretending
## the OS clipboard was written.
func copy_table() -> Dictionary:
	_copy_requests += 1
	var query_active := is_filter_active()
	var result := {
		"ok": false,
		"status": "empty",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": _rows.size(),
		"total_rows": _all_rows.size(),
		"filtered": query_active,
		"reason": "",
	}
	if _rows.is_empty():
		_last_copy_result = result
		var empty_msg: String
		if query_active and not _all_rows.is_empty():
			empty_msg = _t(
				"base.ui.data_table.copy_no_match",
				"No matching rows to copy."
			)
		else:
			empty_msg = _t("base.ui.data_table.copy_empty", "No rows to copy.")
		_set_status(empty_msg)
		_announce(empty_msg, "copy")
		return result
	var text := table_tsv()
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		result["written"] = true
		result["clipboard"] = true
		result["status"] = "copied"
	else:
		result["clipboard"] = false
		result["written"] = false
		result["status"] = "unavailable"
		result["reason"] = "headless" if headless else "no_clipboard"
	result["ok"] = true
	result["text"] = text
	_last_copied_text = text
	_last_copy_result = result
	var msg: String
	if str(result.get("status", "")) == "copied":
		if query_active:
			msg = _t(
				"base.ui.data_table.copied_filtered",
				"Copied {rows} of {total} rows.",
				{
					"rows": _fmt_int(_rows.size()),
					"total": _fmt_int(_all_rows.size()),
				}
			)
		else:
			msg = _t(
				"base.ui.data_table.copied",
				"Copied {rows} rows.",
				{"rows": _fmt_int(_rows.size())}
			)
	else:
		if query_active:
			msg = _t(
				"base.ui.data_table.copy_unavailable_filtered",
				"Clipboard unavailable; {rows} of {total} rows recorded.",
				{
					"rows": _fmt_int(_rows.size()),
					"total": _fmt_int(_all_rows.size()),
				}
			)
		else:
			msg = _t(
				"base.ui.data_table.copy_unavailable",
				"Clipboard unavailable; {rows} rows recorded.",
				{"rows": _fmt_int(_rows.size())}
			)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the active read-only visible table (filtered rows while a filter is
## active) as deterministic TSV. Writes through a `.tmp` sibling plus rename so
## a partial file never appears under the final name; empty/unavailable/
## oversized tables are refused before any filesystem write. `path` overrides
## the default `user://exports/data_table_<overlay>.tsv`.
func export_table(path: String = "") -> Dictionary:
	_export_requests += 1
	var query_active := is_filter_active()
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"overlay": _overlay,
		"rows": _rows.size(),
		"total_rows": _all_rows.size(),
		"filtered": query_active,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	if _root == null or _columns.is_empty():
		_last_export_result = result
		var unavailable_msg := _t(
			"base.ui.data_table.export_unavailable",
			"Export unavailable."
		)
		_set_status(unavailable_msg)
		_announce(unavailable_msg, "export")
		return result
	if _rows.is_empty():
		result["status"] = "empty"
		_last_export_result = result
		var empty_msg: String
		if query_active and not _all_rows.is_empty():
			empty_msg = _t(
				"base.ui.data_table.export_no_match",
				"No matching rows to export."
			)
		else:
			empty_msg = _t(
				"base.ui.data_table.export_empty",
				"No rows to export."
			)
		_set_status(empty_msg)
		_announce(empty_msg, "export")
		return result
	if not export_within_bounds(_columns, _rows):
		result["status"] = "too_large"
		_last_export_result = result
		var large_msg := _t(
			"base.ui.data_table.export_too_large",
			"Table too large to export."
		)
		_set_status(large_msg)
		_announce(large_msg, "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var failed_status := "failed"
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
		result["status"] = failed_status
		result["error"] = fail_reason
		_last_export_result = result
		var failed_msg := _t(
			"base.ui.data_table.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_set_status(failed_msg)
		_announce(failed_msg, "export")
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_export_path = abs_path
	_last_exported_text = content
	_last_export_result = result
	var msg: String
	if query_active:
		msg = _t(
			"base.ui.data_table.exported_filtered",
			"Exported {rows} of {total} rows to {file}.",
			{
				"rows": _fmt_int(_rows.size()),
				"total": _fmt_int(_all_rows.size()),
				"file": abs_path.get_file(),
			}
		)
	else:
		msg = _t(
			"base.ui.data_table.exported",
			"Exported {rows} rows to {file}.",
			{
				"rows": _fmt_int(_rows.size()),
				"file": abs_path.get_file(),
			}
		)
	_set_status(msg)
	_announce(msg, "export")
	return result


# --- input -----------------------------------------------------------------

func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not _open:
		return false
	if ctrl and code == KEY_C:
		copy_table()
		return true
	match code:
		KEY_ESCAPE:
			close()
			return true
		KEY_TAB:
			_cycle_focus(-1 if shift else 1)
			return true
	# While the filter field owns focus, editable and caret keys belong to the
	# LineEdit and return unhandled (never moving the grid or world hotkeys).
	if filter_has_focus():
		match code:
			KEY_DOWN:
				if not _rows.is_empty():
					_focus_cell(0, 0, true)
				return true
			KEY_UP:
				if not _rows.is_empty():
					_focus_cell(_rows.size() - 1, 0, true)
				return true
			KEY_PAGEDOWN:
				if not _rows.is_empty():
					_focus_cell(mini(5, _rows.size() - 1), 0, true)
				return true
			KEY_PAGEUP:
				if not _rows.is_empty():
					_focus_cell(0, 0, true)
				return true
			KEY_ENTER, KEY_KP_ENTER:
				if not _rows.is_empty():
					_focus_cell(0, 0, true)
				return true
			KEY_LEFT, KEY_RIGHT, KEY_HOME, KEY_END, KEY_SPACE:
				return false
		return false
	if clear_has_focus():
		match code:
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				if _clear_filter_button != null and not _clear_filter_button.disabled:
					clear_filter(true)
				return true
			KEY_LEFT:
				_move_direction(0, -1)
				return true
			KEY_RIGHT:
				_move_direction(0, 1)
				return true
			KEY_UP:
				_move_direction(-1, 0)
				return true
			KEY_DOWN:
				_move_direction(1, 0)
				return true
			KEY_HOME:
				if not _rows.is_empty():
					_focus_cell(0, 0, true)
				return true
			KEY_END:
				if not _rows.is_empty():
					_focus_cell(_rows.size() - 1, 0, true)
				return true
			KEY_PAGEUP:
				if not _rows.is_empty():
					_focus_cell(0, 0, true)
				return true
			KEY_PAGEDOWN:
				if not _rows.is_empty():
					_focus_cell(mini(5, _rows.size() - 1), 0, true)
				return true
		return false
	if sort_has_focus():
		match code:
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				cycle_sort(1)
				return true
			KEY_LEFT:
				cycle_sort(-1)
				return true
			KEY_RIGHT:
				cycle_sort(1)
				return true
			KEY_UP:
				_move_direction(-1, 0)
				return true
			KEY_DOWN:
				_move_direction(1, 0)
				return true
			KEY_HOME:
				if not _rows.is_empty():
					_focus_cell(0, 0, true)
				return true
			KEY_END:
				if not _rows.is_empty():
					_focus_cell(_rows.size() - 1, 0, true)
				return true
			KEY_PAGEUP:
				if not _rows.is_empty():
					_focus_cell(0, 0, true)
				return true
			KEY_PAGEDOWN:
				if not _rows.is_empty():
					_focus_cell(mini(5, _rows.size() - 1), 0, true)
				return true
		return false
	match code:
		KEY_LEFT:
			_move_direction(0, -1)
			return true
		KEY_RIGHT:
			_move_direction(0, 1)
			return true
		KEY_UP:
			_move_direction(-1, 0)
			return true
		KEY_DOWN:
			_move_direction(1, 0)
			return true
		KEY_HOME:
			if not _rows.is_empty():
				_focus_cell(_row, 0, true)
			return true
		KEY_END:
			if not _rows.is_empty():
				_focus_cell(_row, maxi(_columns.size() - 1, 0), true)
			return true
		KEY_PAGEUP:
			if not _rows.is_empty():
				_focus_cell(maxi(_row - 5, 0), _col, true)
			return true
		KEY_PAGEDOWN:
			if not _rows.is_empty():
				_focus_cell(mini(_row + 5, _rows.size() - 1), _col, true)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_activate_focused()
			return true
	return false


func handle_pad(action: String) -> bool:
	if not _open:
		return false
	if filter_has_focus() or clear_has_focus():
		match action:
			"ui_left":
				_cycle_bar_focus(-1)
				return true
			"ui_right":
				_cycle_bar_focus(1)
				return true
			"ui_up":
				_move_direction(-1, 0)
				return true
			"ui_down":
				_move_direction(1, 0)
				return true
			"ui_accept":
				_activate_focused()
				return true
			"ui_cancel":
				close()
				return true
		return false
	if sort_has_focus():
		match action:
			"ui_left":
				cycle_sort(-1)
				return true
			"ui_right", "ui_accept":
				cycle_sort(1)
				return true
			"ui_up":
				_move_direction(-1, 0)
				return true
			"ui_down":
				_move_direction(1, 0)
				return true
			"ui_cancel":
				close()
				return true
		return false
	match action:
		"ui_left":
			_move_direction(0, -1)
			return true
		"ui_right":
			_move_direction(0, 1)
			return true
		"ui_up":
			_move_direction(-1, 0)
			return true
		"ui_down":
			_move_direction(1, 0)
			return true
		"ui_accept":
			_activate_focused()
			return true
		"ui_cancel":
			close()
			return true
	return false


func handle_joy_button(button: int) -> bool:
	match button:
		JOY_BUTTON_DPAD_LEFT:
			return handle_pad("ui_left")
		JOY_BUTTON_DPAD_RIGHT:
			return handle_pad("ui_right")
		JOY_BUTTON_DPAD_UP:
			return handle_pad("ui_up")
		JOY_BUTTON_DPAD_DOWN:
			return handle_pad("ui_down")
		JOY_BUTTON_A:
			return handle_pad("ui_accept")
		JOY_BUTTON_B:
			return handle_pad("ui_cancel")
	return false


func move_focus(dr: int, dc: int) -> bool:
	if not _open:
		return false
	_move_direction(dr, dc)
	return true


func _action_buttons() -> Array:
	var actions: Array = []
	if _copy_button != null and not _copy_button.disabled:
		actions.append(_copy_button)
	if _export_button != null and not _export_button.disabled:
		actions.append(_export_button)
	if _close_button != null:
		actions.append(_close_button)
	return actions


func _first_action_button() -> Button:
	var actions := _action_buttons()
	if actions.is_empty():
		return null
	return actions[0]


func _is_action_focused() -> bool:
	return (_copy_button != null and _copy_button.has_focus()) \
		or (_export_button != null and _export_button.has_focus()) \
		or (_close_button != null and _close_button.has_focus())


func _move_from_bar(dr: int, dc: int) -> void:
	if dr > 0:
		if not _rows.is_empty():
			_focus_cell(0, 0, true)
		else:
			_focus_control(_close_button, true)
		return
	if dr < 0:
		if not _rows.is_empty():
			_focus_cell(_rows.size() - 1, 0, true)
		else:
			_focus_control(_close_button, true)
		return
	if dc != 0:
		_cycle_bar_focus(dc)


func _cycle_bar_focus(step: int) -> void:
	var ring: Array = []
	if _filter_edit != null and is_instance_valid(_filter_edit):
		ring.append(_filter_edit)
	if _clear_filter_button != null and is_instance_valid(_clear_filter_button) \
			and not _clear_filter_button.disabled:
		ring.append(_clear_filter_button)
	if _sort_button != null and is_instance_valid(_sort_button) \
			and not _sort_button.disabled:
		ring.append(_sort_button)
	if ring.is_empty():
		return
	var owner := _root.get_viewport().gui_get_focus_owner() if _root != null else null
	var index := ring.find(owner)
	if index < 0:
		index = 0 if step >= 0 else ring.size() - 1
	else:
		index = posmod(index + step, ring.size())
	_focus_control(ring[index], true)


func _move_direction(dr: int, dc: int) -> void:
	if filter_has_focus() or clear_has_focus() or sort_has_focus():
		_move_from_bar(dr, dc)
		return
	if _rows.is_empty():
		_focus_control(_close_button, true)
		return
	if _is_action_focused():
		var actions := _action_buttons()
		if dc != 0 and not actions.is_empty():
			var owner := _root.get_viewport().gui_get_focus_owner() if _root != null else null
			var index := actions.find(owner)
			if index < 0:
				index = 0
			else:
				index = posmod(index + (1 if dc > 0 else -1), actions.size())
			_focus_control(actions[index], true)
		elif dr < 0:
			_focus_cell(_rows.size() - 1, 0, true)
		elif dr > 0:
			_focus_cell(0, 0, true)
		return
	if dr < 0 and _row == 0:
		_focus_control(_filter_edit, true)
		return
	var nr := clampi(_row + dr, 0, maxi(_rows.size() - 1, 0))
	var nc := clampi(_col + dc, 0, maxi(_columns.size() - 1, 0))
	if dr > 0 and _row >= _rows.size() - 1:
		var first_action := _first_action_button()
		if first_action != null:
			_focus_control(first_action, true)
		return
	if dr < 0 and nr == _row:
		nr = 0
	if dc < 0 and nc == _col:
		nc = 0
	if dc > 0 and nc == _col:
		nc = maxi(_columns.size() - 1, 0)
	_focus_cell(nr, nc, true)


func _activate_focused() -> void:
	if filter_has_focus():
		if not _rows.is_empty():
			_focus_cell(0, 0, true)
		return
	if clear_has_focus():
		if _clear_filter_button != null and not _clear_filter_button.disabled:
			clear_filter(true)
		return
	if sort_has_focus():
		cycle_sort(1)
		return
	if _copy_button != null and _copy_button.has_focus():
		copy_table()
		return
	if _export_button != null and _export_button.has_focus():
		export_table()
		return
	if _close_button != null and _close_button.has_focus():
		close()
		return
	if not _rows.is_empty():
		_announce_cell(_row, _col, true)


func _cycle_focus(step: int) -> void:
	var ring: Array = []
	if _filter_edit != null and is_instance_valid(_filter_edit):
		ring.append(_filter_edit)
	if _clear_filter_button != null and is_instance_valid(_clear_filter_button) \
			and not _clear_filter_button.disabled:
		ring.append(_clear_filter_button)
	if _sort_button != null and is_instance_valid(_sort_button) \
			and not _sort_button.disabled:
		ring.append(_sort_button)
	for row in _cells:
		for button in (row as Array):
			if button != null and is_instance_valid(button):
				ring.append(button)
	if _copy_button != null and not _copy_button.disabled:
		ring.append(_copy_button)
	if _export_button != null and not _export_button.disabled:
		ring.append(_export_button)
	if _close_button != null:
		ring.append(_close_button)
	if ring.is_empty():
		return
	var owner := _root.get_viewport().gui_get_focus_owner() if _root != null else null
	var index := ring.find(owner)
	if index < 0:
		index = 0 if step >= 0 else ring.size() - 1
	else:
		index = posmod(index + step, ring.size())
	var target: Control = ring[index]
	if target == _filter_edit or target == _clear_filter_button \
			or target == _sort_button \
			or target == _copy_button or target == _export_button \
			or target == _close_button:
		_focus_control(target, true)
	else:
		var found := _cell_position(target)
		if found.x >= 0:
			_focus_cell(found.x, found.y, true)


func _cell_position(button: Control) -> Vector2i:
	for r in _cells.size():
		var row: Array = _cells[r]
		for c in row.size():
			if row[c] == button:
				return Vector2i(r, c)
	return Vector2i(-1, -1)


func _focus_cell(r: int, c: int, announce: bool = true) -> void:
	if _rows.is_empty() or _columns.is_empty():
		_focus_control(_close_button, announce)
		return
	_row = clampi(r, 0, _rows.size() - 1)
	_col = clampi(c, 0, _columns.size() - 1)
	if _row >= _cells.size():
		return
	var row_buttons: Array = _cells[_row]
	if _col >= row_buttons.size():
		return
	var button: Button = row_buttons[_col]
	if button == null or not is_instance_valid(button):
		return
	_suppress_focus_announce = true
	button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce_cell(_row, _col, true)


func _focus_control(control: Control, announce: bool = true) -> void:
	if control == null or not is_instance_valid(control):
		return
	_suppress_focus_announce = true
	control.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(str(control.accessibility_name), "focus")


func _on_cell_focus_entered(r: int, c: int) -> void:
	if _suppress_focus_announce:
		_row = r
		_col = c
		return
	_row = r
	_col = c
	_announce_cell(r, c, false)


func _on_cell_pressed(r: int, c: int) -> void:
	if not _open:
		return
	_focus_cell(r, c, true)


func _on_action_focus_entered(_which: String) -> void:
	if _suppress_focus_announce:
		return


func _on_filter_focus_entered() -> void:
	if _suppress_focus_announce:
		return
	_announce(str(_filter_edit.accessibility_name), "focus")


func _on_clear_focus_entered() -> void:
	if _suppress_focus_announce:
		return
	_announce(str(_clear_filter_button.accessibility_name), "focus")


func _on_sort_focus_entered() -> void:
	if _suppress_focus_announce:
		return
	_announce(str(_sort_button.accessibility_name), "focus")


# --- table builders --------------------------------------------------------

func _resolve_overlay(state: Dictionary, overlay: String) -> String:
	var value := str(overlay).strip_edges().to_lower()
	if OVERLAYS.has(value):
		return value
	var hinted := str(state.get("overlay", "city")).strip_edges().to_lower()
	if OVERLAYS.has(hinted):
		return hinted
	return "city"


func _overlay_title(overlay: String) -> String:
	match overlay:
		"service":
			return _t("base.ui.data_table.overlay.service", "Service coverage")
		"traffic":
			return _t("base.ui.data_table.overlay.traffic", "Traffic")
		"zones":
			return _t("base.ui.data_table.overlay.zones", "Zones")
	return _t("base.ui.data_table.overlay.city", "City overview")


func _build_city_rows(state: Dictionary) -> Array:
	var rows: Array = []
	var city := _as_dict(state.get("city", {}))
	var utilities := _as_dict(state.get("utilities", {}))
	if not city.is_empty():
		var population := _int(city, "population")
		var homes := _int(city, "housing_capacity")
		var housing_available := bool(city.get("ok", false)) and (population > 0 or homes > 0)
		if housing_available:
			var housing_state := _classify(float(population), float(homes))
			var gap := population - homes
			var gap_text := _t("base.ui.data_table.gap.short", "{value} short", {
				"value": _fmt_int(absi(gap)),
			}) if gap > 0 else _t("base.ui.data_table.gap.vacant", "{value} vacant", {
				"value": _fmt_int(maxi(-gap, 0)),
			})
			rows.append([
				_t("base.ui.data_table.row.housing", "Housing"),
				_status_text(housing_state),
				_t(
					"base.ui.data_table.housing.detail",
					"{residents} residents / {capacity} homes · {gap}",
					{
						"residents": _fmt_int(population),
						"capacity": _fmt_int(homes),
						"gap": gap_text,
					}
				),
			])
		else:
			rows.append([
				_t("base.ui.data_table.row.housing", "Housing"),
				_status_text("unavailable"),
				DASH,
			])
		var filled := _int(city, "employed")
		var jobs := _int(city, "jobs")
		var unemployed := _int(city, "unemployed")
		var workers := filled + unemployed
		var jobs_available := bool(city.get("ok", false)) and (jobs > 0 or workers > 0)
		if jobs_available:
			var jobs_state := _classify(float(workers), float(jobs))
			rows.append([
				_t("base.ui.data_table.row.jobs", "Jobs"),
				_status_text(jobs_state),
				_t(
					"base.ui.data_table.jobs.detail",
					"{filled} filled / {capacity} jobs · {vacant} vacant · {unemployed} unemployed",
					{
						"filled": _fmt_int(filled),
						"capacity": _fmt_int(jobs),
						"vacant": _fmt_int(maxi(jobs - filled, 0)),
						"unemployed": _fmt_int(unemployed),
					}
				),
			])
		else:
			rows.append([
				_t("base.ui.data_table.row.jobs", "Jobs"),
				_status_text("unavailable"),
				DASH,
			])
	if not utilities.is_empty():
		var open := bool(utilities.get("ok", false)) and bool(utilities.get("open", false))
		var water_demand := _float(utilities, "water_demand")
		var water_capacity := _float(utilities, "water_capacity")
		var power_demand := _float(utilities, "power_demand")
		var power_capacity := _float(utilities, "power_capacity")
		var available := open and (
			water_demand > 0.0 or water_capacity > 0.0
			or power_demand > 0.0 or power_capacity > 0.0
		)
		if available:
			var states: Array[String] = []
			if water_demand > 0.0 or water_capacity > 0.0:
				states.append(_classify(water_demand, water_capacity))
			if power_demand > 0.0 or power_capacity > 0.0:
				states.append(_classify(power_demand, power_capacity))
			var util_state := "over"
			if states.has("short"):
				util_state = "short"
			elif states.has("balanced"):
				util_state = "balanced"
			rows.append([
				_t("base.ui.data_table.row.utilities", "Utilities"),
				_status_text(util_state),
				_t(
					"base.ui.data_table.utilities.detail",
					"Water {water_demand} / {water_capacity} · Power {power_demand} / {power_capacity}",
					{
						"water_demand": _fmt_float(water_demand),
						"water_capacity": _fmt_float(water_capacity),
						"power_demand": _fmt_float(power_demand),
						"power_capacity": _fmt_float(power_capacity),
					}
				),
			])
		else:
			rows.append([
				_t("base.ui.data_table.row.utilities", "Utilities"),
				_status_text("unavailable"),
				DASH,
			])
	var waste := _as_dict(state.get("waste", {}))
	if bool(waste.get("ok", false)) and bool(waste.get("open", false)):
		var percent := clampf(_float(waste, "landfill_fill_percent"), 0.0, 100.0)
		var fill := _float(waste, "landfill_fill")
		var capacity := _float(waste, "landfill_capacity")
		var blocked := _int(waste, "blocked_sites")
		var landfills := _int(waste, "landfill_sites")
		var recycling := _int(waste, "recycling_sites")
		var fill_state := "filling"
		if blocked > 0 or percent >= 99.5:
			fill_state = "full"
		elif fill <= 0.0:
			fill_state = "clear"
		rows.append([
			_t("base.ui.data_table.row.waste_fill", "Waste"),
			_status_text(fill_state),
			_t(
				"base.ui.data_table.waste.fill_detail",
				"{percent}% full · {fill} / {capacity} units · {landfills} landfill · {recycling} recycling",
				{
					"percent": _fmt_float(percent),
					"fill": _fmt_float(fill),
					"capacity": _fmt_float(capacity),
					"landfills": _fmt_int(landfills),
					"recycling": _fmt_int(recycling),
				}
			),
		])
		var hygiene := clampf(_float(waste, "hygiene_average"), 0.0, 1.0)
		var hygiene_state := "clean"
		if hygiene < 0.5:
			hygiene_state = "low"
		elif hygiene < 0.8:
			hygiene_state = "fair"
		rows.append([
			_t("base.ui.data_table.row.waste_hygiene", "Hygiene"),
			_status_text(hygiene_state),
			_t(
				"base.ui.data_table.waste.hygiene_detail",
				"{percent}% average · {low} homes below 50% · {homes} homes",
				{
					"percent": _fmt_float(hygiene * 100.0),
					"low": _fmt_int(_int(waste, "low_hygiene_homes")),
					"homes": _fmt_int(_int(waste, "homes")),
				}
			),
		])
		rows.append([
			_t("base.ui.data_table.row.waste_blocked", "Blocked sites"),
			_status_text("blocked" if blocked > 0 else "clear"),
			_t(
				"base.ui.data_table.waste.blocked_detail",
				"{blocked} blocked · {sites} sites",
				{
					"blocked": _fmt_int(blocked),
					"sites": _fmt_int(_int(waste, "site_count")),
				}
			),
		])
	var health := _as_dict(state.get("health", {}))
	if bool(health.get("ok", false)) and bool(health.get("open", false)):
		var sick := _float(health, "sick")
		var sick_share := _float(health, "sick_share")
		var health_value := _float(health, "health")
		var absent := _int(health, "absent_workers")
		var health_state := "healthy"
		if sick_share > 0.10:
			health_state = "at_risk"
		elif sick_share > 0.0 or sick > 0.0 or absent > 0 or health_value < 1.0:
			health_state = "stable"
		rows.append([
			_t("base.ui.data_table.row.health", "Health"),
			_status_text(health_state),
			_t(
				"base.ui.data_table.health.detail",
				"{sick} sick · {percent}% ill · {health}% health · {absent} absent",
				{
					"sick": _fmt_float(sick),
					"percent": _fmt_float(sick_share * 100.0),
					"health": _fmt_float(health_value * 100.0),
					"absent": _fmt_int(absent),
				}
			),
		])
	var fire := _as_dict(state.get("fire", {}))
	if bool(fire.get("ok", false)) and bool(fire.get("open", false)):
		var active := _int(fire, "active")
		var fire_state := "active" if active > 0 else "safe"
		rows.append([
			_t("base.ui.data_table.row.fire", "Fire"),
			_status_text(fire_state),
			_t(
				"base.ui.data_table.fire.detail",
				"{active} active · {stalled} stalled · {covered} covered · {risk}% risk",
				{
					"active": _fmt_int(active),
					"stalled": _fmt_int(_int(fire, "stalled_homes")),
					"covered": _fmt_int(_int(fire, "covered_homes")),
					"risk": _fmt_float(_float(fire, "risk") * 100.0, 1),
				}
			),
		])
	return rows


func _build_service_rows(state: Dictionary) -> Array:
	var rows: Array = []
	var utilities := _as_dict(state.get("utilities", {}))
	var services := _as_dict(state.get("services", {}))
	var placements := _as_dict(state.get("placements", {}))
	var construction := _as_dict(state.get("construction", {}))
	var sites: Array = []
	for site in utilities.get("sites", []):
		if site is Dictionary:
			var dict: Dictionary = site
			if str(dict.get("kind", "")) in ["water", "power"]:
				sites.append(dict)
	for site in services.get("sites", []):
		if site is Dictionary:
			sites.append(site)
	var operational: Array = []
	for site in sites:
		if _float(site, "build_days_remaining") > 0.0:
			continue
		if not NETWORK_ORDER.has(str(site.get("kind", ""))):
			continue
		operational.append(site)
	var homes: Array = []
	for placement in placements.get("placements", []):
		if not (placement is Dictionary):
			continue
		var home: Dictionary = placement
		if _int(home, "resident_capacity") <= 0:
			continue
		var id := _int(home, "id", -1)
		var site := _as_dict(construction.get(id, {}))
		if not site.is_empty() and not bool(site.get("complete", false)):
			continue
		var center := _center_xz(home)
		if center == Vector2.INF:
			continue
		homes.append({"id": id, "x": center.x, "z": center.y})
	if operational.is_empty() and homes.is_empty():
		return rows
	var has_network := not operational.is_empty()
	var served := 0
	var unserved := 0
	var none := 0
	for home in homes:
		var state_name := "no_coverage"
		if has_network:
			var covered := _any_site_covers(operational, "water", home) \
				and _any_site_covers(operational, "power", home) \
				and (
					_any_site_covers(operational, "school", home)
					or _any_site_covers(operational, "clinic", home)
				)
			state_name = "served" if covered else "unserved"
		match state_name:
			"served":
				served += 1
			"unserved":
				unserved += 1
			_:
				none += 1
	var dash := _dash()
	rows.append([
		_t("base.ui.data_table.service.served", "Served homes"),
		_t("base.ui.data_table.service.homes", "Homes"),
		dash,
		_fmt_int(served),
	])
	rows.append([
		_t("base.ui.data_table.service.unserved", "Unserved homes"),
		_t("base.ui.data_table.service.homes", "Homes"),
		dash,
		_fmt_int(unserved),
	])
	rows.append([
		_t("base.ui.data_table.service.none", "No coverage homes"),
		_t("base.ui.data_table.service.homes", "Homes"),
		dash,
		_fmt_int(none),
	])
	var ordered: Array = operational.duplicate()
	ordered.sort_custom(_site_less)
	for site in ordered:
		var kind := str(site.get("kind", ""))
		var count := 0
		for home in homes:
			if _site_covers(site, home):
				count += 1
		var site_id := _int(site, "placement_id", -1)
		rows.append([
			_t(
				"base.ui.data_table.service.site",
				"{kind} #{id}",
				{"kind": _kind_name(kind), "id": _fmt_int(site_id)}
			),
			_kind_name(kind),
			_t(
				"base.ui.data_table.service.radius_value",
				"{radius} m",
				{"radius": _fmt_float(_float(site, "radius_m"), 1)}
			),
			_fmt_int(count),
		])
	return rows


func _build_traffic_rows(state: Dictionary) -> Array:
	var rows: Array = []
	var traffic := _as_dict(state.get("traffic", {}))
	if not bool(traffic.get("ok", false)) or not bool(traffic.get("open", false)):
		return rows
	var connected := bool(traffic.get("connected", false))
	rows.append([
		_t("base.ui.data_table.row.roads", "Roads"),
		_fmt_int(_int(traffic, "roads")),
	])
	rows.append([
		_t("base.ui.data_table.row.nodes", "Nodes"),
		_fmt_int(_int(traffic, "nodes")),
	])
	rows.append([
		_t("base.ui.data_table.row.edges", "Edges"),
		_fmt_int(_int(traffic, "edges")),
	])
	rows.append([
		_t("base.ui.data_table.row.components", "Components"),
		_fmt_int(_int(traffic, "components")),
	])
	rows.append([
		_t("base.ui.data_table.row.connected", "Connected"),
		_t("base.ui.data_table.yes", "Yes") if connected \
			else _t("base.ui.data_table.no", "No"),
	])
	rows.append([
		_t("base.ui.data_table.row.length", "Total length"),
		_t(
			"base.ui.data_table.length_value",
			"{length} m",
			{"length": _fmt_float(_float(traffic, "total_length_m"), 0)}
		),
	])
	return rows


func _build_zone_rows(state: Dictionary) -> Array:
	var rows: Array = []
	var zones := _as_dict(state.get("zones", {}))
	if not bool(zones.get("ok", false)):
		return rows
	var counts := _as_dict(zones.get("counts", {}))
	var total := _int(counts, "total")
	if total <= 0:
		return rows
	for kind in ZONE_ORDER:
		var count := _int(counts, kind)
		if count <= 0:
			continue
		var share := float(count) / float(total) * 100.0
		rows.append([
			_t("base.ui.world.zone_" + kind, kind.capitalize()),
			_fmt_int(count),
			_fmt_float(share, 1) + "%",
		])
	return rows


func _site_less(a: Dictionary, b: Dictionary) -> bool:
	var ka := NETWORK_ORDER.find(str(a.get("kind", "")))
	var kb := NETWORK_ORDER.find(str(b.get("kind", "")))
	if ka != kb:
		return ka < kb
	return _int(a, "placement_id", -1) < _int(b, "placement_id", -1)


func _kind_name(kind: String) -> String:
	match kind:
		"water":
			return _t("base.ui.data_table.kind.water", "Water")
		"power":
			return _t("base.ui.data_table.kind.power", "Power")
		"school":
			return _t("base.ui.data_table.kind.school", "School")
		"clinic":
			return _t("base.ui.data_table.kind.clinic", "Clinic")
		"fire":
			return _t("base.ui.data_table.kind.fire", "Fire")
		"police":
			return _t("base.ui.data_table.kind.police", "Police")
	return kind.capitalize()


func _any_site_covers(sites: Array, kind: String, home: Dictionary) -> bool:
	for site in sites:
		if str(site.get("kind", "")) != kind:
			continue
		if _site_covers(site, home):
			return true
	return false


func _site_covers(site: Dictionary, home: Dictionary) -> bool:
	var radius := _float(site, "radius_m")
	var dx := _float(site, "center_x") - float(home.get("x", 0.0))
	var dz := _float(site, "center_z") - float(home.get("z", 0.0))
	return dx * dx + dz * dz <= radius * radius


func _center_xz(item: Dictionary) -> Vector2:
	var center = item.get("center", PackedFloat32Array())
	if center is PackedFloat32Array and (center as PackedFloat32Array).size() >= 3:
		return Vector2(float(center[0]), float(center[2]))
	if center is Array and (center as Array).size() >= 3:
		return Vector2(float(center[0]), float(center[2]))
	if item.has("center_x") and item.has("center_z"):
		return Vector2(_float(item, "center_x"), _float(item, "center_z"))
	return Vector2.INF


func _status_text(state: String) -> String:
	match state:
		"short":
			return _t("base.ui.data_table.status.short", "Short")
		"balanced":
			return _t("base.ui.data_table.status.balanced", "Balanced")
		"over":
			return _t("base.ui.data_table.status.over", "Over capacity")
		"full":
			return _t("base.ui.data_table.status.full", "Full")
		"filling":
			return _t("base.ui.data_table.status.filling", "Filling")
		"clear":
			return _t("base.ui.data_table.status.clear", "Clear")
		"low":
			return _t("base.ui.data_table.status.low", "Low")
		"fair":
			return _t("base.ui.data_table.status.fair", "Fair")
		"clean":
			return _t("base.ui.data_table.status.clean", "Clean")
		"blocked":
			return _t("base.ui.data_table.status.blocked", "Blocked")
		"healthy":
			return _t("base.ui.data_table.status.healthy", "Healthy")
		"stable":
			return _t("base.ui.data_table.status.stable", "Stable")
		"at_risk":
			return _t("base.ui.data_table.status.at_risk", "At risk")
		"active":
			return _t("base.ui.data_table.status.active", "Active")
		"safe":
			return _t("base.ui.data_table.status.safe", "Safe")
	return _t("base.ui.data_table.status.unavailable", DASH)


func _classify(demand: float, capacity: float) -> String:
	if absf(demand - capacity) <= EPSILON:
		return "balanced"
	if demand > capacity:
		return "short"
	return "over"


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	_layer = CanvasLayer.new()
	_layer.name = "DataTable"
	_layer.layer = LAYER
	_host.add_child(_layer)

	_root = Control.new()
	_root.name = "DataTableRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.focus_mode = Control.FOCUS_ALL
	_root.visible = false
	_layer.add_child(_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.62)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(PANEL_MIN_W, 0.0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	style.border_color = Color(0.98, 0.78, 0.25, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(20)
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 24)
	_title.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
	column.add_child(_title)

	_subtitle = Label.new()
	_subtitle.name = "Subtitle"
	_subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_subtitle.add_theme_font_size_override("font_size", 13)
	_subtitle.add_theme_color_override("font_color", Color(0.66, 0.72, 0.80))
	column.add_child(_subtitle)

	_build_filter_bar(column)

	_scroll = ScrollContainer.new()
	_scroll.name = "TableScroll"
	_scroll.custom_minimum_size = Vector2(0.0, SCROLL_MIN_H)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.focus_mode = Control.FOCUS_NONE
	column.add_child(_scroll)

	_grid = GridContainer.new()
	_grid.name = "TableGrid"
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 6)
	_grid.add_theme_constant_override("v_separation", 4)
	_scroll.add_child(_grid)

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.custom_minimum_size = Vector2(0.0, 72.0)
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.add_theme_font_size_override("font_size", 16)
	_empty_label.add_theme_color_override("font_color", Color(0.72, 0.78, 0.86))
	_empty_label.visible = false
	column.add_child(_empty_label)

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.98, 0.86, 0.50))
	_status.custom_minimum_size = Vector2(0.0, 18.0)
	column.add_child(_status)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 12)
	_hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76))
	column.add_child(_hint)

	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 12)
	column.add_child(actions)

	_copy_button = Button.new()
	_copy_button.name = "Copy"
	_copy_button.custom_minimum_size = Vector2(130.0, 36.0)
	_copy_button.focus_mode = Control.FOCUS_ALL
	_copy_button.pressed.connect(copy_table)
	actions.add_child(_copy_button)

	_export_button = Button.new()
	_export_button.name = "Export"
	_export_button.custom_minimum_size = Vector2(130.0, 36.0)
	_export_button.focus_mode = Control.FOCUS_ALL
	_export_button.pressed.connect(_on_export_pressed)
	actions.add_child(_export_button)

	_close_button = Button.new()
	_close_button.name = "Close"
	_close_button.custom_minimum_size = Vector2(130.0, 36.0)
	_close_button.focus_mode = Control.FOCUS_ALL
	_close_button.pressed.connect(close)
	actions.add_child(_close_button)

	# Zero-alpha polite live region outside the hidden modal root, so the close
	# announcement still reaches a screen reader after the panel hides.
	_a11y = Label.new()
	_a11y.name = "DataTableA11y"
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_layer.add_child(_a11y)


func _build_filter_bar(column: VBoxContainer) -> void:
	_filter_bar = HBoxContainer.new()
	_filter_bar.name = "FilterBar"
	_filter_bar.add_theme_constant_override("separation", 8)
	column.add_child(_filter_bar)

	_filter_label = Label.new()
	_filter_label.name = "FilterLabel"
	_filter_label.add_theme_font_size_override("font_size", 13)
	_filter_label.add_theme_color_override("font_color", Color(0.98, 0.86, 0.50))
	_filter_bar.add_child(_filter_label)

	_filter_edit = LineEdit.new()
	_filter_edit.name = "Filter"
	_filter_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_filter_edit.custom_minimum_size = Vector2(0.0, 30.0)
	_filter_edit.focus_mode = Control.FOCUS_ALL
	_filter_edit.max_length = FILTER_MAX_LENGTH
	_filter_edit.add_theme_font_size_override("font_size", 13)
	_filter_edit.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
	_filter_edit.add_theme_color_override("font_placeholder_color", Color(0.62, 0.68, 0.76))
	var edit_normal := StyleBoxFlat.new()
	edit_normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
	edit_normal.border_color = Color(0.30, 0.36, 0.44, 0.7)
	edit_normal.set_border_width_all(1)
	edit_normal.set_corner_radius_all(4)
	edit_normal.set_content_margin_all(5)
	_filter_edit.add_theme_stylebox_override("normal", edit_normal)
	_filter_edit.add_theme_stylebox_override("focus", _focus_style())
	_filter_edit.text_changed.connect(_on_filter_changed)
	_filter_edit.focus_entered.connect(_on_filter_focus_entered)
	_filter_bar.add_child(_filter_edit)

	_clear_filter_button = Button.new()
	_clear_filter_button.name = "ClearFilter"
	_clear_filter_button.custom_minimum_size = Vector2(120.0, 30.0)
	_clear_filter_button.focus_mode = Control.FOCUS_ALL
	_clear_filter_button.add_theme_font_size_override("font_size", 12)
	_clear_filter_button.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
	_clear_filter_button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	_clear_filter_button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	_clear_filter_button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	var button_normal := StyleBoxFlat.new()
	button_normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
	button_normal.border_color = Color(0.30, 0.36, 0.44, 0.7)
	button_normal.set_border_width_all(1)
	button_normal.set_corner_radius_all(4)
	button_normal.set_content_margin_all(5)
	_clear_filter_button.add_theme_stylebox_override("normal", button_normal)
	var button_hover := button_normal.duplicate() as StyleBoxFlat
	button_hover.bg_color = Color(0.14, 0.18, 0.23, 0.96)
	_clear_filter_button.add_theme_stylebox_override("hover", button_hover)
	_clear_filter_button.add_theme_stylebox_override("pressed", button_hover)
	var button_disabled := button_normal.duplicate() as StyleBoxFlat
	button_disabled.bg_color = Color(0.07, 0.09, 0.12, 0.92)
	_clear_filter_button.add_theme_stylebox_override("disabled", button_disabled)
	_clear_filter_button.add_theme_stylebox_override("focus", _focus_style())
	_clear_filter_button.disabled = true
	_clear_filter_button.pressed.connect(_on_clear_pressed)
	_clear_filter_button.focus_entered.connect(_on_clear_focus_entered)
	_filter_bar.add_child(_clear_filter_button)

	_sort_button = Button.new()
	_sort_button.name = "Sort"
	_sort_button.custom_minimum_size = Vector2(150.0, 30.0)
	_sort_button.focus_mode = Control.FOCUS_ALL
	_sort_button.clip_text = true
	_sort_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_sort_button.add_theme_font_size_override("font_size", 12)
	_sort_button.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
	_sort_button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	_sort_button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	_sort_button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	_sort_button.add_theme_stylebox_override("normal", button_normal)
	_sort_button.add_theme_stylebox_override("hover", button_hover)
	_sort_button.add_theme_stylebox_override("pressed", button_hover)
	_sort_button.add_theme_stylebox_override("disabled", button_disabled)
	_sort_button.add_theme_stylebox_override("focus", _focus_style())
	_sort_button.disabled = true
	_sort_button.pressed.connect(_on_sort_pressed)
	_sort_button.focus_entered.connect(_on_sort_focus_entered)
	_filter_bar.add_child(_sort_button)

	_filter_status = Label.new()
	_filter_status.name = "FilterStatus"
	_filter_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_filter_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_status.add_theme_font_size_override("font_size", 13)
	_filter_status.add_theme_color_override("font_color", Color(0.98, 0.86, 0.50))
	_filter_status.visible = false
	column.add_child(_filter_status)

	_sort_status = Label.new()
	_sort_status.name = "SortStatus"
	_sort_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sort_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sort_status.add_theme_font_size_override("font_size", 13)
	_sort_status.add_theme_color_override("font_color", Color(0.98, 0.86, 0.50))
	_sort_status.visible = false
	column.add_child(_sort_status)


func _rebuild_grid() -> void:
	if _grid == null:
		return
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.free()
	_header_labels.clear()
	_cells.clear()
	var columns := maxi(_columns.size(), 1)
	_grid.columns = columns
	_grid.visible = not _rows.is_empty()
	_empty_label.visible = _rows.is_empty()
	_copy_button.disabled = _rows.is_empty()
	_export_button.disabled = _rows.is_empty()
	if _sort_button != null:
		_sort_button.disabled = _all_rows.is_empty() or _columns.is_empty()
	if _rows.is_empty():
		return
	var col_width := CELL_MIN_W_WIDE if _columns.size() >= 4 else CELL_MIN_W_NARROW
	for header in _columns:
		var label := Label.new()
		label.name = "Header_%d" % _header_labels.size()
		label.text = str(header)
		label.custom_minimum_size = Vector2(col_width, 26.0)
		label.add_theme_font_size_override("font_size", 13)
		label.add_theme_color_override("font_color", Color(0.98, 0.86, 0.50))
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.focus_mode = Control.FOCUS_NONE
		label.clip_text = true
		label.accessibility_name = str(header)
		label.accessibility_description = _bounded(_t(
			"base.ui.data_table.header_desc",
			"Column header: {column}",
			{"column": str(header)}
		))
		_grid.add_child(label)
		_header_labels.append(label)
	var focus_ring := _focus_style()
	for r in _rows.size():
		var row: Array = _rows[r]
		var row_buttons: Array = []
		for c in _columns.size():
			var value := str(row[c]) if c < row.size() else ""
			var button := Button.new()
			button.name = "Cell_%d_%d" % [r, c]
			button.text = value
			button.tooltip_text = value
			button.focus_mode = Control.FOCUS_ALL
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.clip_text = true
			button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			button.custom_minimum_size = Vector2(col_width, CELL_MIN_H)
			button.add_theme_font_size_override("font_size", 12)
			button.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
			button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
			button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
			button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
			var normal := StyleBoxFlat.new()
			normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
			normal.border_color = Color(0.30, 0.36, 0.44, 0.7)
			normal.set_border_width_all(1)
			normal.set_corner_radius_all(4)
			normal.set_content_margin_all(5)
			button.add_theme_stylebox_override("normal", normal)
			var hover := normal.duplicate() as StyleBoxFlat
			hover.bg_color = Color(0.14, 0.18, 0.23, 0.96)
			button.add_theme_stylebox_override("hover", hover)
			button.add_theme_stylebox_override("pressed", hover)
			button.add_theme_stylebox_override("focus", focus_ring)
			button.pressed.connect(_on_cell_pressed.bind(r, c))
			button.focus_entered.connect(_on_cell_focus_entered.bind(r, c))
			_grid.add_child(button)
			row_buttons.append(button)
		_cells.append(row_buttons)
	_wire_focus_neighbors()
	_apply_cell_labels()


func _focus_style() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.16, 0.20, 0.24, 0.98)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.95)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	ring.set_content_margin_all(4)
	return ring


func _wire_focus_neighbors() -> void:
	if _cells.is_empty():
		return
	var rows := _cells.size()
	var cols := (_cells[0] as Array).size()
	var actions := _action_buttons()
	var first_action: Button = null
	if not actions.is_empty():
		first_action = actions[0]
	for r in rows:
		for c in cols:
			var button: Button = _cells[r][c]
			if c > 0:
				button.focus_neighbor_left = (_cells[r][c - 1] as Button).get_path()
			if c + 1 < cols:
				button.focus_neighbor_right = (_cells[r][c + 1] as Button).get_path()
			if r > 0:
				button.focus_neighbor_top = (_cells[r - 1][c] as Button).get_path()
			elif _filter_edit != null:
				button.focus_neighbor_top = _filter_edit.get_path()
			if r + 1 < rows:
				button.focus_neighbor_bottom = (_cells[r + 1][c] as Button).get_path()
			elif first_action != null:
				button.focus_neighbor_bottom = first_action.get_path()
	for i in actions.size():
		var action: Button = actions[i]
		if i > 0:
			action.focus_neighbor_left = (actions[i - 1] as Button).get_path()
		if i + 1 < actions.size():
			action.focus_neighbor_right = (actions[i + 1] as Button).get_path()
		action.focus_neighbor_top = (_cells[rows - 1][0] as Button).get_path()
	if _filter_edit != null:
		_filter_edit.focus_neighbor_top = (_cells[rows - 1][0] as Button).get_path()
		_filter_edit.focus_neighbor_bottom = (_cells[0][0] as Button).get_path()
		if _clear_filter_button != null and not _clear_filter_button.disabled:
			_filter_edit.focus_neighbor_right = _clear_filter_button.get_path()
		elif _sort_button != null and not _sort_button.disabled:
			_filter_edit.focus_neighbor_right = _sort_button.get_path()
	if _clear_filter_button != null and not _clear_filter_button.disabled:
		_clear_filter_button.focus_neighbor_left = _filter_edit.get_path()
		_clear_filter_button.focus_neighbor_top = (_cells[rows - 1][0] as Button).get_path()
		_clear_filter_button.focus_neighbor_bottom = (_cells[0][0] as Button).get_path()
		if _sort_button != null and not _sort_button.disabled:
			_clear_filter_button.focus_neighbor_right = _sort_button.get_path()
	if _sort_button != null and not _sort_button.disabled:
		if _clear_filter_button != null and not _clear_filter_button.disabled:
			_sort_button.focus_neighbor_left = _clear_filter_button.get_path()
		elif _filter_edit != null:
			_sort_button.focus_neighbor_left = _filter_edit.get_path()
		_sort_button.focus_neighbor_top = (_cells[rows - 1][0] as Button).get_path()
		_sort_button.focus_neighbor_bottom = (_cells[0][0] as Button).get_path()


func _on_export_pressed() -> void:
	export_table()


func _apply_labels() -> void:
	if _root == null:
		return
	var title := _t("base.ui.data_table.title", "Data table")
	_title.text = title
	_title.accessibility_name = title
	_title.accessibility_description = _bounded(_t(
		"base.ui.data_table.a11y.title",
		"Data table title"
	))
	_root.accessibility_name = title
	_root.accessibility_description = _bounded(_t(
		"base.ui.data_table.a11y.desc",
		"Read-only table. Arrows move; Tab: Filter, Sort, Copy, Export, Close; Esc/B closes."
	))
	_panel.accessibility_name = title
	_panel.accessibility_description = _bounded(_t(
		"base.ui.data_table.a11y.desc",
		"Read-only table. Arrows move; Tab: Filter, Sort, Copy, Export, Close; Esc/B closes."
	))
	var overlay_title := _overlay_title(_overlay)
	var query_active := is_filter_active()
	if _all_rows.is_empty():
		_subtitle.text = _t(
			"base.ui.data_table.subtitle_empty",
			"{overlay} · no rows",
			{"overlay": overlay_title}
		)
	elif query_active:
		_subtitle.text = _t(
			"base.ui.data_table.subtitle_filtered",
			"{overlay} · {shown} of {total} rows",
			{
				"overlay": overlay_title,
				"shown": _fmt_int(_rows.size()),
				"total": _fmt_int(_all_rows.size()),
			}
		)
	else:
		_subtitle.text = _t(
			"base.ui.data_table.subtitle",
			"{overlay} · {rows} rows",
			{"overlay": overlay_title, "rows": _fmt_int(_rows.size())}
		)
	_subtitle.accessibility_name = _bounded(_subtitle.text)
	_subtitle.accessibility_description = _bounded(_subtitle.text)
	if _all_rows.is_empty():
		_empty_label.text = _t(
			"base.ui.data_table.empty",
			"No rows for this overlay."
		)
	elif _rows.is_empty():
		_empty_label.text = _t(
			"base.ui.data_table.filter.empty",
			"No rows match the filter. Clear the filter to show all rows."
		)
	else:
		_empty_label.text = _t(
			"base.ui.data_table.empty",
			"No rows for this overlay."
		)
	_empty_label.accessibility_name = _bounded(_empty_label.text)
	_empty_label.accessibility_description = _bounded(_empty_label.text)
	_hint.text = _t(
		"base.ui.data_table.hint",
		"Arrows: move · Tab: filter/sort/Copy/Export/Close · Ctrl+C: copy · Esc/B: close"
	)
	_hint.accessibility_name = _bounded(_t("base.ui.data_table.a11y.hint", "Data table controls"))
	_hint.accessibility_description = _bounded(_hint.text)
	var filter_name := _t(
		"base.ui.data_table.filter.a11y_name",
		"Filter table rows"
	)
	var filter_desc := _t(
		"base.ui.data_table.filter.a11y_desc",
		"Type to filter rows by any cell text."
	)
	if _filter_label != null:
		_filter_label.text = _t("base.ui.data_table.filter.label", "Filter")
		_filter_label.accessibility_name = _bounded(filter_name)
		_filter_label.accessibility_description = _bounded(filter_desc)
	if _filter_edit != null:
		_filter_edit.placeholder_text = _t(
			"base.ui.data_table.filter.placeholder",
			"Filter rows"
		)
		_sync_filter_field()
		_filter_edit.accessibility_name = _bounded(filter_name)
		_filter_edit.accessibility_description = _bounded(filter_desc)
	if _clear_filter_button != null:
		_clear_filter_button.text = _t(
			"base.ui.data_table.filter.clear",
			"Clear filter"
		)
		_clear_filter_button.accessibility_name = _bounded(_t(
			"base.ui.data_table.filter.clear",
			"Clear filter"
		))
		_clear_filter_button.accessibility_description = _bounded(_t(
			"base.ui.data_table.filter.clear_desc",
			"Clear the filter and show every row."
		))
		_clear_filter_button.disabled = _filter_text.is_empty()
	if _sort_button != null:
		var sort_value := _sort_value_text()
		var sort_label := _t(
			"base.ui.data_table.sort.label",
			"Sort: {value}",
			{"value": sort_value}
		)
		_sort_button.text = sort_label
		_sort_button.accessibility_name = _bounded(sort_label)
		_sort_button.accessibility_description = _bounded(_t(
			"base.ui.data_table.sort.a11y",
			"Sort order: {value}. Activate or Left/Right to cycle.",
			{"value": sort_value}
		))
		_sort_button.disabled = _all_rows.is_empty() or _columns.is_empty()
	if _sort_status != null:
		var sort_active := _sort_column >= 0 and _sort_column < _columns.size()
		_sort_status.visible = sort_active
		if sort_active:
			_sort_status.text = _t(
				"base.ui.data_table.sort.status",
				"Sorted by {column} ({direction})",
				{
					"column": str(_columns[_sort_column]),
					"direction": _sort_direction_text(),
				}
			)
		else:
			_sort_status.text = ""
		_sort_status.accessibility_name = _bounded(_sort_status.text)
		_sort_status.accessibility_description = _bounded(_sort_status.text)
	if _filter_status != null:
		_filter_status.visible = query_active
		if query_active:
			_filter_status.text = _t(
				"base.ui.data_table.filter.showing",
				"Showing {shown} of {total} rows",
				{
					"shown": _fmt_int(_rows.size()),
					"total": _fmt_int(_all_rows.size()),
				}
			)
		else:
			_filter_status.text = ""
		_filter_status.accessibility_name = _bounded(_filter_status.text)
		_filter_status.accessibility_description = _bounded(_filter_status.text)
	_copy_button.text = _t("base.ui.data_table.copy", "Copy")
	_copy_button.accessibility_name = _t("base.ui.data_table.copy", "Copy")
	_copy_button.accessibility_description = _bounded(_t(
		"base.ui.data_table.copy_desc",
		"Copy the table rows to the clipboard."
	))
	_export_button.text = _t("base.ui.data_table.export", "Export TSV")
	_export_button.accessibility_name = _t("base.ui.data_table.export", "Export TSV")
	_export_button.accessibility_description = _bounded(_t(
		"base.ui.data_table.export_desc",
		"Save the table rows as a TSV file."
	))
	_close_button.text = _t("base.ui.data_table.close", "Close")
	_close_button.accessibility_name = _t("base.ui.data_table.close", "Close")
	_close_button.accessibility_description = _bounded(_t(
		"base.ui.data_table.close_desc",
		"Close the data table and return to the world."
	))
	_a11y.accessibility_name = _t("base.ui.data_table.a11y.live", "Data table announcements")
	_a11y.accessibility_description = _t(
		"base.ui.data_table.a11y.live_desc",
		"Announcements for the overlay data table."
	)
	_status.accessibility_name = _bounded(_status.text)
	_status.accessibility_description = _bounded(_status.text)
	_apply_cell_labels()


func _filter_placeholder() -> String:
	return _filter_edit.placeholder_text if _filter_edit != null else ""


func _apply_cell_labels() -> void:
	for c in _header_labels.size():
		var label: Label = _header_labels[c]
		if label == null or not is_instance_valid(label):
			continue
		var header := str(_columns[c]) if c < _columns.size() else ""
		label.accessibility_name = header
		label.accessibility_description = _bounded(_t(
			"base.ui.data_table.header_desc",
			"Column header: {column}",
			{"column": header}
		))
	for r in _cells.size():
		var row_buttons: Array = _cells[r]
		for c in row_buttons.size():
			var button: Button = row_buttons[c]
			if button == null or not is_instance_valid(button):
				continue
			var name := cell_accessibility_name(r, c)
			button.accessibility_name = name
			button.accessibility_description = _bounded(_t(
				"base.ui.data_table.cell_desc",
				"Read-only cell. Row {row} of {rows}, column {column}.",
				{
					"row": _fmt_int(r + 1),
					"rows": _fmt_int(_cells.size()),
					"column": str(_columns[c]) if c < _columns.size() else "",
				}
			))


func _announce_cell(r: int, c: int, force: bool = false) -> void:
	var text := cell_accessibility_name(r, c)
	if text.is_empty():
		return
	if not force and text == _last_announcement and _last_announcement_kind == "cell":
		return
	_announce(text, "cell")


func _announce(text: String, kind: String) -> void:
	var message := _bounded(text)
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.text = message
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _set_status(text: String) -> void:
	if _status == null:
		return
	_status.text = text
	_status.accessibility_name = _bounded(text)
	_status.accessibility_description = _bounded(text)


## Accessibility snapshot for the smoke.
func accessibility_snapshot() -> Dictionary:
	var headers: Array = []
	for label in _header_labels:
		headers.append({
			"name": label.accessibility_name,
			"description": label.accessibility_description,
		})
	var cells: Array = []
	for r in _cells.size():
		for c in (_cells[r] as Array).size():
			var button: Button = (_cells[r] as Array)[c]
			cells.append({
				"name": button.accessibility_name,
				"description": button.accessibility_description,
			})
	return {
		"panel": _panel.accessibility_name if _panel != null else "",
		"description": _panel.accessibility_description if _panel != null else "",
		"title": _title.accessibility_name if _title != null else "",
		"subtitle": _subtitle.accessibility_name if _subtitle != null else "",
		"hint": _hint.accessibility_description if _hint != null else "",
		"empty": _empty_label.accessibility_name if _empty_label != null else "",
		"filter_label": _filter_label.accessibility_name if _filter_label != null else "",
		"filter": _filter_edit.accessibility_name if _filter_edit != null else "",
		"filter_desc": _filter_edit.accessibility_description if _filter_edit != null else "",
		"filter_placeholder": _filter_placeholder(),
		"filter_status": _filter_status.accessibility_description if _filter_status != null else "",
		"clear": _clear_filter_button.accessibility_name if _clear_filter_button != null else "",
		"clear_desc": _clear_filter_button.accessibility_description if _clear_filter_button != null else "",
		"sort": _sort_button.accessibility_name if _sort_button != null else "",
		"sort_desc": _sort_button.accessibility_description if _sort_button != null else "",
		"sort_text": _sort_button.text if _sort_button != null else "",
		"sort_status": _sort_status.accessibility_description if _sort_status != null else "",
		"live": _a11y.accessibility_name if _a11y != null else "",
		"live_text": _a11y.text if _a11y != null else "",
		"live_level": _a11y.accessibility_live if _a11y != null else 0,
		"headers": headers,
		"cells": cells,
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": _copy_button.accessibility_description if _copy_button != null else "",
		"export": _export_button.accessibility_name if _export_button != null else "",
		"export_desc": _export_button.accessibility_description if _export_button != null else "",
		"close": _close_button.accessibility_name if _close_button != null else "",
		"close_desc": _close_button.accessibility_description if _close_button != null else "",
	}


func layout_snapshot() -> Dictionary:
	var viewport_size := Vector2.ZERO
	if _root != null and _root.is_inside_tree():
		viewport_size = _root.get_viewport_rect().size
	return {
		"panel_min": _panel.get_combined_minimum_size() if _panel != null else Vector2.ZERO,
		"panel_size": _panel.size if _panel != null else Vector2.ZERO,
		"viewport": viewport_size,
		"columns": _grid.columns if _grid != null else 0,
	}


# --- helpers ---------------------------------------------------------------

func _as_dict(value) -> Dictionary:
	if value is Dictionary:
		return value
	return {}


func _int(source: Dictionary, key: String, fallback: int = 0) -> int:
	var value = source.get(key, fallback)
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(value)
	return fallback


func _float(source: Dictionary, key: String, fallback: float = 0.0) -> float:
	var value = source.get(key, fallback)
	if value is int:
		return float(value)
	if value is float and is_finite(value):
		return value
	return fallback


func _fmt_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _fmt_float(value: float, decimals: int = 2) -> String:
	if _i18n != null:
		return _i18n.format_float(value, decimals)
	return str(snappedf(value, 0.01))


func _dash() -> String:
	if _i18n != null:
		return str(_i18n.NOT_AVAILABLE)
	return DASH


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESCRIPTION_MAX:
		return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()
	return trimmed


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n != null:
		var text := str(_i18n.t(key, params))
		if not text.is_empty() and not text.begins_with("!"):
			return text
	if params.is_empty():
		return fallback
	var result := fallback
	for name in params:
		result = result.replace("{" + str(name) + "}", str(params[name]))
	return result
