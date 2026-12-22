extends RefCounted

## Stalled-construction tracker (docs/100 B-35).
##
## Presentation only. `observe()` is fed the authoritative site list and the
## shared simulated clock; it returns the sites that just crossed the stall
## threshold. The world turns each notice into one campaign toast, so a site
## that stays stalled is named once and never repeats until it resumes,
## completes, or leaves the store (bulldoze). Nothing here writes to the
## bridge, so the placement, construction, and world checksums cannot move.
##
## A resumed site forgets everything: a later stall is a new episode with a
## fresh threshold and its own single notice.

## Game seconds a site must stay stalled before it is worth a notification.
const DEFAULT_THRESHOLD_SECONDS := 20.0

## Copy / Export TSV (docs/45, docs/100): the tracker owns the deterministic
## row model, TSV formatting, clipboard seam, and atomic file write; the HUD
## chip owns the two focusable buttons and their bounded status. Every stalled
## site is exported in ascending site id order, independent of the cycle cursor,
## focus, or locale UI state.
const DASH := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "stalled_sites.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_COLUMNS := [
	["id", "base.ui.stalled.export.column.id", "ID"],
	["building", "base.ui.stalled.export.column.building", "Building"],
	["blueprint", "base.ui.stalled.export.column.blueprint", "Blueprint"],
	["district", "base.ui.stalled.export.column.district", "District"],
	["phase", "base.ui.stalled.export.column.phase", "Phase"],
	["progress", "base.ui.stalled.export.column.progress", "Progress"],
	["stalled", "base.ui.stalled.export.column.stalled", "Stalled"],
	["reason", "base.ui.stalled.export.column.reason", "Stall reason"],
	["missing", "base.ui.stalled.export.column.missing", "Missing"],
]

## At or below this many stalled sites the chip keeps the original naming copy
## (`Stalled sites: N`). Above it the chip switches to the compact grouped
## summary (`N stalled`) with locale digit grouping and an overflow summary.
const GROUP_THRESHOLD := 99

## Counts above this cap render as `<cap>+` in the grouped summary so a
## pathological stalled roster can never grow the chip/button copy without
## bound. The exact total still drives the index/total cursor.
const GROUP_OVERFLOW_CAP := 9999

## Raw bridge `stall_reason` -> the short code the toast and docs name. The
## bridge reports `payment` for a treasury failure, `crew` for a missing trade
## or crew slot, and `materials` for a short stockpile.
const REASON_CODES := {
	"payment": "funds",
	"crew": "trade",
	"materials": "materials",
}

var threshold_seconds := DEFAULT_THRESHOLD_SECONDS

## site id -> game second the current stall episode was first observed.
var _since: Dictionary = {}
## site id -> raw bridge stall reason for the current episode.
var _reason: Dictionary = {}
## site id -> true once this episode has emitted its one notice.
var _notified: Dictionary = {}
## site id -> last observed bridge site payload (read-only export model).
var _sites: Dictionary = {}

var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _clipboard_writer: Callable
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}


## Observe the site list at `now` game-seconds. Returns one notice per site
## that crossed the threshold on this call:
## `{ id, reason, code, seconds }`. `reason` is the raw bridge string, `code`
## is the localized reason family, and `seconds` is the stalled time.
func observe(now: float, sites: Array) -> Array:
	var notices: Array = []
	var live := {}
	if is_finite(now):
		for site in sites:
			if not (site is Dictionary):
				continue
			var record: Dictionary = site
			var id := int(record.get("id", -1))
			if id < 0 or bool(record.get("complete", false)):
				continue
			var raw := str(record.get("stall_reason", ""))
			if raw.is_empty():
				continue
			live[id] = raw
			_sites[id] = record
			if not _since.has(id):
				_since[id] = now
				_reason[id] = raw
			if _notified.has(id):
				continue
			var elapsed := now - float(_since[id])
			if elapsed < threshold_seconds:
				continue
			_notified[id] = true
			notices.append({
				"id": id,
				"reason": raw,
				"code": reason_code(raw),
				"seconds": elapsed,
			})
	# Resume, completion, and bulldoze all land here: a site that is no longer
	# stalled (or no longer exists) is forgotten, so its next stall is new.
	for id in _since.keys().duplicate():
		if live.has(id):
			continue
		_since.erase(id)
		_reason.erase(id)
		_notified.erase(id)
		_sites.erase(id)
	return notices


## Reason family for a raw bridge stall reason.
static func reason_code(raw: String) -> String:
	var code := str(REASON_CODES.get(raw, ""))
	return code if code != "" else "other"


## True when the stalled count should use the compact grouped display.
static func is_grouped(count: int) -> bool:
	return count > GROUP_THRESHOLD


## True when the grouped count display should show its bounded overflow
## summary instead of the exact count.
static func is_overflow(count: int) -> bool:
	return count > GROUP_OVERFLOW_CAP


## Clamp a cycling cursor into a stalled id list after the count changes.
## Returns -1 when there is nothing to cycle.
static func clamp_cursor(cursor: int, total: int) -> int:
	if total <= 0:
		return -1
	return clampi(cursor, 0, total - 1)


## Number of sites currently stalled, whether or not they were announced yet.
func count() -> int:
	return _since.size()


## Ids currently stalled, in the order they were first observed.
func stalled_ids() -> Array:
	return _since.keys()


## Ids currently stalled, sorted ascending by site/placement id. The actionable
## HUD chip cycles through this stable order so repeated activations wrap
## deterministically regardless of observation order.
func ordered_ids() -> Array:
	var ids := _since.keys()
	ids.sort()
	return ids


## True once this site's current episode has emitted its notice.
func is_notified(id: int) -> bool:
	return _notified.has(id)


## Reason family for a stalled site, or "" when it is not stalled.
func reason_for(id: int) -> String:
	if not _reason.has(id):
		return ""
	return reason_code(str(_reason[id]))


## Stalled seconds for a site at `now`, or 0.0 when it is not stalled.
func stalled_seconds(id: int, now: float) -> float:
	if not _since.has(id) or not is_finite(now):
		return 0.0
	return maxf(0.0, now - float(_since[id]))


## The last observed bridge payload for one stalled site ({} when unknown).
func site_for(id: int) -> Dictionary:
	var value = _sites.get(id, {})
	return value if value is Dictionary else {}


## Forget every episode. Called when the city identity changes (load, New City)
## so a reloaded still-stalled site earns a fresh threshold instead of acting
## like an old announcement.
func reset() -> void:
	_since.clear()
	_reason.clear()
	_notified.clear()
	_sites.clear()


# --- Copy / Export TSV ------------------------------------------------------
#
# `context` carries the read-only data the tracker does not own:
#   placements     - { site id: world placement record }
#   district_names - { site id: named district } ("" outside every district)
#   now            - game seconds for the stalled duration
# Rows always follow `ordered_ids()` (ascending site id), never the cycle
# cursor, focus, selection, or dictionary insertion order.


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable; a
## non-positive value restores the shipped constant.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


## Test hook: inject a recorded clipboard writer. Empty restores the default
## DisplayServer/headless behavior.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


func clear_clipboard_writer() -> void:
	_clipboard_writer = Callable()


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


## Localized header row in the fixed `EXPORT_COLUMNS` order.
func export_columns(i18n = null) -> Array:
	var columns: Array = []
	for column in EXPORT_COLUMNS:
		columns.append(_t(i18n, str(column[1]), str(column[2])))
	return columns


## Every stalled site as one export row, in ascending site id order. Absent or
## non-finite values stay `—` and their localized reason joins the Missing cell.
func export_rows(context: Dictionary = {}, i18n = null) -> Array:
	var rows: Array = []
	var placements_value = context.get("placements", {})
	var placements: Dictionary = placements_value if placements_value is Dictionary else {}
	var districts_value = context.get("district_names", {})
	var districts: Dictionary = districts_value if districts_value is Dictionary else {}
	var now := float(context.get("now", 0.0))
	for raw_id in ordered_ids():
		var id := int(raw_id)
		var site := site_for(id)
		var placement: Dictionary = {}
		var placement_value = placements.get(id, {})
		if placement_value is Dictionary:
			placement = placement_value
		var missing: Array = []

		var building := str(placement.get("name", "")).strip_edges()
		if building.is_empty():
			building = DASH
			missing.append(_t(
				i18n, "base.ui.stalled.export.missing.name",
				"Building name unavailable."
			))

		var blueprint := str(placement.get("blueprint_id", "")).strip_edges()
		if blueprint.is_empty():
			blueprint = DASH
			missing.append(_t(
				i18n, "base.ui.stalled.export.missing.blueprint",
				"Blueprint unavailable."
			))

		var district := str(districts.get(id, "")).strip_edges()
		if district.is_empty():
			district = DASH
			missing.append(_t(
				i18n, "base.ui.stalled.export.missing.district",
				"District unavailable."
			))

		var phase_code := str(site.get("phase", "")).strip_edges()
		var phase := DASH
		if not phase_code.is_empty():
			phase = _t(
				i18n, "base.ui.building_detail.phase.%s" % phase_code,
				str(site.get("phase_label", phase_code.capitalize()))
			)
		else:
			missing.append(_t(
				i18n, "base.ui.stalled.export.missing.phase",
				"Phase unavailable."
			))

		var progress = _number_or_null(site.get("progress"))
		var progress_text := DASH
		if progress == null:
			missing.append(_t(
				i18n, "base.ui.stalled.export.missing.progress",
				"Progress unavailable."
			))
		else:
			var percent := roundi(clampf(float(progress), 0.0, 1.0) * 100.0)
			progress_text = _fmt_int(i18n, percent) + "%"

		var seconds := stalled_seconds(id, now)
		var stalled_text := DASH
		if is_finite(now) and is_finite(seconds):
			stalled_text = _t(
				i18n, "base.ui.stalled.export.seconds", "{seconds} s",
				{"seconds": _fmt_float(i18n, seconds, 0)}
			)
		else:
			missing.append(_t(
				i18n, "base.ui.stalled.export.missing.seconds",
				"Stalled time unavailable."
			))

		var code := reason_for(id)
		if code.is_empty():
			code = "other"
		var reason := _t(
			i18n, "base.ui.construction_queue.reason.%s" % code,
			_reason_fallback(code)
		)

		var shortfalls: Array = []
		if code == "funds" or bool(site.get("payment_stalled", false)):
			shortfalls.append(_t(
				i18n, "base.ui.stalled.export.missing.funds", "Funds"
			))
		elif code == "trade":
			var required = _number_or_null(site.get("crew_required"))
			var assigned = _number_or_null(site.get("crew_assigned"))
			if required != null and assigned != null and float(required) > float(assigned):
				shortfalls.append(_t(
					i18n, "base.ui.stalled.export.missing.workers",
					"{count} workers",
					{"count": _fmt_int(i18n, maxi(roundi(float(required) - float(assigned)), 0))}
				))
			else:
				shortfalls.append(_t(
					i18n, "base.ui.stalled.export.missing.workers_unknown",
					"Workers"
				))
		elif code == "materials":
			var material_required = _number_or_null(site.get("materials_required"))
			var material_delivered = _number_or_null(site.get("materials_delivered"))
			if material_required != null and material_delivered != null \
					and float(material_required) > float(material_delivered):
				shortfalls.append(_t(
					i18n, "base.ui.stalled.export.missing.material",
					"{amount} L",
					{"amount": _fmt_int(i18n, maxi(roundi(
						float(material_required) - float(material_delivered)), 0))}
				))
			else:
				shortfalls.append(_t(
					i18n, "base.ui.stalled.export.missing.materials_unknown",
					"Materials"
				))
		var missing_cells: Array = []
		missing_cells.append_array(shortfalls)
		missing_cells.append_array(missing)
		var missing_text := ""
		if missing_cells.is_empty():
			missing_text = _t(
				i18n, "base.ui.stalled.export.missing.unknown",
				"Stall detail unavailable."
			)
		else:
			var parts := PackedStringArray()
			for cell_reason in missing_cells:
				parts.append(str(cell_reason))
			missing_text = " · ".join(parts)

		rows.append([
			_fmt_int(i18n, id),
			building,
			blueprint,
			district,
			phase,
			progress_text,
			stalled_text,
			reason,
			missing_text,
		])
	return rows


## Escape backslashes, tabs, carriage returns, and newlines so one row always
## stays on one line with its column shape intact.
func tsv_escape(value: String) -> String:
	var escaped := value.replace("\\", "\\\\")
	escaped = escaped.replace("\t", "\\t")
	escaped = escaped.replace("\r", "\\r")
	escaped = escaped.replace("\n", "\\n")
	return escaped


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for index in columns.size():
			var cell := str(cells[index]) if index < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


## Localized summary comment plus the TSV table, or "" when nothing is stalled.
func export_text(context: Dictionary = {}, i18n = null) -> String:
	if count() <= 0:
		return ""
	var rows := export_rows(context, i18n)
	if rows.is_empty():
		return ""
	var missing := 0
	for row in rows:
		var cells: Array = row
		for cell in cells:
			if str(cell) == DASH:
				missing += 1
				break
	var summary := _t(
		i18n, "base.ui.stalled.export.summary",
		"Stalled construction sites — {count} stalled · {missing} missing",
		{"count": _fmt_int(i18n, rows.size()), "missing": _fmt_int(i18n, missing)}
	)
	summary = summary.replace("\t", " ").replace("\r", " ").replace("\n", " ") \
		.strip_edges()
	var table := format_tsv(export_columns(i18n), rows)
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if table.is_empty():
		return ""
	return "# " + summary + "\n" + table + "\n"


func export_within_bounds(context: Dictionary = {}, i18n = null) -> bool:
	if count() <= 0:
		return false
	var rows := export_rows(context, i18n)
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text(context, i18n).to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
	if _clipboard_writer.is_valid():
		var injected = _clipboard_writer.call(text)
		if injected is Dictionary:
			var data: Dictionary = injected
			var written := bool(data.get("written", data.get("clipboard", false)))
			return {
				"clipboard": bool(data.get("clipboard", written)),
				"written": written,
				"reason": str(data.get("reason", "" if written else "refused")),
			}
		if injected is bool:
			return {
				"clipboard": injected,
				"written": injected,
				"reason": "" if injected else "refused",
			}
		if injected == null:
			return {"clipboard": true, "written": true, "reason": ""}
		return {"clipboard": false, "written": false, "reason": "refused"}
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


## Copy every stalled site as deterministic localized TSV. The exact text is
## recorded even when the clipboard is unavailable; tracker state is untouched.
func copy_export(context: Dictionary = {}, i18n = null) -> Dictionary:
	var result := {
		"ok": false,
		"status": "empty",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"reason": "empty",
		"message": "",
	}
	if count() <= 0:
		result["message"] = _t(
			i18n, "base.ui.stalled.copy_empty",
			"No stalled construction sites to copy."
		)
		_last_copy_result = result.duplicate(true)
		return result
	var text := export_text(context, i18n)
	var rows := export_rows(context, i18n).size()
	result["ok"] = true
	result["rows"] = rows
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	if str(result["status"]) == "copied":
		result["message"] = _t(
			i18n, "base.ui.stalled.copied", "Copied {rows} stalled rows.",
			{"rows": _fmt_int(i18n, rows)}
		)
	else:
		result["message"] = _t(
			i18n, "base.ui.stalled.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} stalled rows recorded.",
			{"rows": _fmt_int(i18n, rows)}
		)
	_last_copy_result = result.duplicate(true)
	return result


## Export every stalled site as deterministic localized TSV through a `.tmp`
## sibling plus rename, so a partial file never appears under the final name.
## Empty and oversized models refuse before any filesystem write.
func write_export(context: Dictionary = {}, i18n = null, path: String = "") -> Dictionary:
	var result := {
		"ok": false,
		"status": "empty",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "empty",
		"message": "",
	}
	if count() <= 0:
		result["message"] = _t(
			i18n, "base.ui.stalled.export_empty",
			"No stalled construction sites to export."
		)
		_last_export_result = result.duplicate(true)
		return result
	var rows := export_rows(context, i18n)
	result["rows"] = rows.size()
	if rows.is_empty() or rows.size() > _export_max_rows:
		result["status"] = "too_large"
		result["error"] = "rows_cap"
		result["message"] = _t(
			i18n, "base.ui.stalled.export_too_large",
			"Stalled sites too large to export."
		)
		_last_export_result = result.duplicate(true)
		return result
	var content := export_text(context, i18n)
	if content.to_utf8_buffer().size() > _export_max_bytes:
		result["status"] = "too_large"
		result["error"] = "bytes_cap"
		result["message"] = _t(
			i18n, "base.ui.stalled.export_too_large",
			"Stalled sites too large to export."
		)
		_last_export_result = result.duplicate(true)
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	if DirAccess.dir_exists_absolute(abs_path):
		fail_reason = "target_is_directory"
	else:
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
		result["error"] = fail_reason
		result["message"] = _t(
			i18n, "base.ui.stalled.export_failed", "Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_last_export_result = result.duplicate(true)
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
	result["message"] = _t(
		i18n, "base.ui.stalled.exported", "Exported {rows} stalled rows to {file}.",
		{"rows": _fmt_int(i18n, rows.size()), "file": target.get_file()}
	)
	_last_export_result = result.duplicate(true)
	return result


func _reason_fallback(code: String) -> String:
	match code:
		"funds":
			return "Funds"
		"trade":
			return "Trade crew"
		"materials":
			return "Materials"
	return "Other"


func _number_or_null(value):
	if value == null:
		return null
	var value_type := typeof(value)
	if value_type != TYPE_INT and value_type != TYPE_FLOAT:
		return null
	var number := float(value)
	if not is_finite(number):
		return null
	return number


func _fmt_int(i18n, value: int) -> String:
	if i18n != null and i18n.has_method("format_int"):
		return str(i18n.format_int(value))
	return str(value)


func _fmt_float(i18n, value: float, decimals: int = 0) -> String:
	if i18n != null and i18n.has_method("format_float"):
		return str(i18n.format_float(value, decimals))
	return ("%." + str(decimals) + "f") % value


func _t(i18n, key: String, fallback: String, params: Dictionary = {}) -> String:
	if i18n != null:
		var localized := str(i18n.t(key, params))
		if not localized.is_empty() and not localized.begins_with("!"):
			return localized
	if params.is_empty():
		return fallback
	var text := fallback
	for token in params.keys():
		text = text.replace("{%s}" % str(token), str(params[token]))
	return text
