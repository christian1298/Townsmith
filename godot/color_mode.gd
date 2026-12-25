extends RefCounted

## Colorblind and high-contrast palettes (docs/102 §4, docs/86).
##
## Pure static tables: no scene, node, display, or file dependency. The menu
## owns the persisted choice (`MenuSettings` `[accessibility] color_mode`) and
## the editor reads the applied value once at load; this file only maps a mode
## name to deterministic `Color` values.
##
## `off` keeps the shipped editor/UI tones so the default look does not move.
## `high_contrast` raises the luminance separation between the five semantic
## roles so they stay distinguishable by brightness alone on a dim or washed
## out display. The three CVD modes avoid the red/green/blue confusions of
## their target deficiency: protanopia and deuteranopia lean on the blue-yellow
## axis plus luminance, and tritanopia avoids blue/yellow entirely and uses
## red/green/magenta instead.
##
## `editor_material_color` covers the five editor palette materials
## (1 timber, 2 stone, 3 roof, 4 glass, 5 door). Glass is the blue entry and is
## remapped to green under tritanopia; door stays dark and saturated so it
## never collapses into the timber tone under a CVD mode.

const DEFAULT_MODE := "off"
## Display order is the Settings option order.
const MODES := ["off", "high_contrast", "protanopia", "deuteranopia", "tritanopia"]
const ROLES := ["accent", "error", "success", "warning", "selection"]
const MATERIAL_IDS := [1, 2, 3, 4, 5]

const SEMANTIC := {
	"off": {
		"accent": Color(0.35, 0.90, 1.00),
		"error": Color(0.92, 0.32, 0.30),
		"success": Color(0.35, 0.80, 0.45),
		"warning": Color(1.00, 0.70, 0.20),
		"selection": Color(1.00, 0.88, 0.42),
	},
	"high_contrast": {
		"accent": Color(0.00, 1.00, 1.00),
		"error": Color(1.00, 0.00, 0.00),
		"success": Color(0.00, 1.00, 0.00),
		"warning": Color(1.00, 0.50, 0.00),
		"selection": Color(1.00, 1.00, 1.00),
	},
	"protanopia": {
		"accent": Color(0.34, 0.71, 0.91),
		"error": Color(0.84, 0.37, 0.00),
		"success": Color(0.00, 0.62, 0.45),
		"warning": Color(0.94, 0.89, 0.26),
		"selection": Color(0.80, 0.47, 0.65),
	},
	"deuteranopia": {
		"accent": Color(0.94, 0.89, 0.26),
		"error": Color(0.80, 0.47, 0.65),
		"success": Color(0.00, 0.62, 0.45),
		"warning": Color(0.90, 0.62, 0.00),
		"selection": Color(0.34, 0.71, 0.91),
	},
	"tritanopia": {
		"accent": Color(1.00, 0.85, 0.00),
		"error": Color(0.85, 0.10, 0.10),
		"success": Color(0.00, 0.70, 0.30),
		"warning": Color(0.95, 0.55, 0.00),
		"selection": Color(0.90, 0.30, 0.60),
	},
}

const EDITOR_MATERIALS := {
	"off": {
		1: Color(0.72, 0.62, 0.48),
		2: Color(0.52, 0.50, 0.46),
		3: Color(0.35, 0.30, 0.27),
		4: Color(0.35, 0.62, 0.82),
		5: Color(0.30, 0.18, 0.10),
	},
	"high_contrast": {
		1: Color(0.95, 0.80, 0.55),
		2: Color(0.72, 0.72, 0.72),
		3: Color(0.10, 0.10, 0.10),
		4: Color(0.25, 0.85, 1.00),
		5: Color(0.55, 0.05, 0.30),
	},
	"protanopia": {
		1: Color(0.85, 0.72, 0.30),
		2: Color(0.62, 0.66, 0.72),
		3: Color(0.25, 0.24, 0.30),
		4: Color(0.30, 0.60, 0.95),
		5: Color(0.78, 0.35, 0.55),
	},
	"deuteranopia": {
		1: Color(0.80, 0.65, 0.20),
		2: Color(0.55, 0.60, 0.68),
		3: Color(0.22, 0.24, 0.30),
		4: Color(0.25, 0.55, 0.95),
		5: Color(0.70, 0.30, 0.65),
	},
	"tritanopia": {
		1: Color(0.78, 0.55, 0.20),
		2: Color(0.62, 0.55, 0.48),
		3: Color(0.25, 0.20, 0.22),
		4: Color(0.20, 0.72, 0.40),
		5: Color(0.82, 0.15, 0.15),
	},
}


## One of `MODES`; null, unknown strings, and non-strings are `off`.
static func sanitize(raw) -> String:
	if raw == null:
		return DEFAULT_MODE
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return DEFAULT_MODE
	var value := str(raw).strip_edges().to_lower()
	return value if MODES.has(value) else DEFAULT_MODE


## Display index for an option list: always 0..MODES.size()-1.
static func mode_index(raw) -> int:
	return maxi(0, MODES.find(sanitize(raw)))


## Semantic role color for a mode. Unknown roles fall back to `accent`, which
## keeps a future role from returning an invalid `Color`.
static func semantic(mode, role) -> Color:
	var table: Dictionary = SEMANTIC[sanitize(mode)]
	return table.get(str(role), table["accent"])


## Palette material color for ids 1..5. Unknown ids use the mode's timber tone
## so a future material still renders something legible.
static func editor_material_color(mode, id) -> Color:
	var table: Dictionary = EDITOR_MATERIALS[sanitize(mode)]
	return table.get(int(id), table[1])


## Relative luminance (Rec. 709 weights) for contrast assertions and tooling.
static func luminance(color: Color) -> float:
	return 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b


## Smallest luminance gap between any two semantic roles in a mode. The
## high-contrast table is designed to score higher than `off`.
static func min_semantic_luminance_delta(mode) -> float:
	var gap := 1.0
	for i in ROLES.size():
		for j in range(i + 1, ROLES.size()):
			var delta := absf(
				luminance(semantic(mode, ROLES[i]))
				- luminance(semantic(mode, ROLES[j]))
			)
			gap = minf(gap, delta)
	return gap


## True when every role in a mode is a distinct color. The smoke uses this to
## pin the five tables.
static func distinct_roles(mode) -> bool:
	for i in ROLES.size():
		for j in range(i + 1, ROLES.size()):
			if semantic(mode, ROLES[i]).is_equal_approx(semantic(mode, ROLES[j])):
				return false
	return true


# --- Copy / Export TSV ------------------------------------------------------
#
# The color mode table is a pure data helper, so its export surface is static
# as well: a future UI host and the headless smoke call the same functions.
# Rows cover the complete modeled table in a fixed order (mode display order,
# then section, then fixed role / material / metric order), never a selection,
# focus, or dictionary insertion order. `active_mode` only fills the Active
# column; it never filters or reorders rows. Copy/export is read-only: it never
# writes settings, palette tables, world stores, or save data.

const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "color_mode.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_STATUS_LIMIT := 160
const NOT_AVAILABLE := "—"

## Fixed section order; keys inside a section are fixed too.
const EXPORT_SECTIONS := ["summary", "semantic", "material", "metrics"]


static func export_filename() -> String:
	return EXPORT_FILENAME


static func export_path() -> String:
	return EXPORT_DIR.path_join(EXPORT_FILENAME)


static func _export_t(
	i18n, key: String, fallback: String, params := {}
) -> String:
	if i18n != null and i18n.has_method("t"):
		return str(i18n.t(key, params))
	var text := fallback
	for name in params:
		text = text.replace("{%s}" % str(name), str(params[name]))
	return text


static func _bounded(text: String, limit: int) -> String:
	var one_line := text.replace("\r", " ").replace("\n", " ").replace("\t", " ")
	one_line = one_line.strip_edges()
	if one_line.length() > limit:
		one_line = one_line.substr(0, limit)
	return one_line


static func _yes_no(i18n, value: bool) -> String:
	return _export_t(
		i18n,
		"base.ui.color_mode.export.yes" if value
			else "base.ui.color_mode.export.no",
		"Yes" if value else "No"
	)


static func _section_label(i18n, section: String) -> String:
	return _export_t(
		i18n, "base.ui.color_mode.export.section." + section,
		section.capitalize()
	)


static func _mode_name(i18n, mode: String) -> String:
	return _export_t(
		i18n, "base.ui.menu.settings.color_mode." + mode, mode.capitalize()
	)


static func _mode_description(i18n, mode: String) -> String:
	var fallback := ""
	match mode:
		"off":
			fallback = "Keeps every shipped color unchanged."
		"high_contrast":
			fallback = "Saturated extremes with the widest luminance separation."
		"protanopia":
			fallback = "Red-blind palette: blue, yellow, pink, and luminance."
		"deuteranopia":
			fallback = "Green-blind palette: cyan, amber, violet, and luminance."
		"tritanopia":
			fallback = "Blue-blind palette: red, green, magenta, and neutrals."
	return _export_t(
		i18n, "base.ui.color_mode.export.description." + mode, fallback
	)


static func _role_label(i18n, role: String) -> String:
	return _export_t(
		i18n, "base.ui.color_mode.export.role." + role, role.capitalize()
	)


static func _material_label(i18n, id: int) -> String:
	return _export_t(
		i18n, "base.ui.color_mode.export.material." + str(id),
		"Material %d" % id
	)


static func _color_cells(value) -> Dictionary:
	if not (value is Color):
		return {
			"value": NOT_AVAILABLE,
			"alpha": NOT_AVAILABLE,
			"missing": "color",
		}
	var color: Color = value
	if not (
		is_finite(color.r) and is_finite(color.g)
		and is_finite(color.b) and is_finite(color.a)
	):
		return {
			"value": NOT_AVAILABLE,
			"alpha": NOT_AVAILABLE,
			"missing": "invalid_color",
		}
	return {
		"value": "#" + color.to_html(true).to_upper(),
		"alpha": "%.3f" % color.a,
		"missing": "",
	}


static func _export_row(
	i18n, mode: String, section: String, path: String, label: String,
	value, active: bool
) -> Array:
	var missing := ""
	var value_text := NOT_AVAILABLE
	var alpha_text := NOT_AVAILABLE
	if value is Color:
		var cells := _color_cells(value)
		value_text = str(cells["value"])
		alpha_text = str(cells["alpha"])
		missing = str(cells["missing"])
	elif value is bool:
		value_text = _yes_no(i18n, bool(value))
	elif value is int:
		value_text = str(value)
	elif value is float:
		value_text = String.num(float(value), 4)
	elif value is String or value is StringName:
		value_text = str(value)
	else:
		missing = "value"
	if not missing.is_empty():
		var fallback := "No value"
		if missing == "color":
			fallback = "No color value"
		elif missing == "invalid_color":
			fallback = "Invalid color value"
		missing = _export_t(
			i18n, "base.ui.color_mode.export.missing." + missing, fallback
		)
	else:
		missing = _export_t(
			i18n, "base.ui.color_mode.export.missing.none", "None"
		)
	return [
		mode,
		_section_label(i18n, section),
		section + "." + path,
		label,
		value_text,
		alpha_text,
		_yes_no(i18n, true),
		_yes_no(i18n, active),
		missing,
	]


static func _summary_rows(i18n, mode: String, index: int, active: bool) -> Array:
	var rows: Array = []
	rows.append(_export_row(
		i18n, mode, "summary", "id",
		_export_t(i18n, "base.ui.color_mode.export.label.id", "Mode ID"),
		mode, active
	))
	rows.append(_export_row(
		i18n, mode, "summary", "name",
		_export_t(i18n, "base.ui.color_mode.export.label.name", "Name"),
		_mode_name(i18n, mode), active
	))
	var description := _mode_description(i18n, mode)
	rows.append(_export_row(
		i18n, mode, "summary", "description",
		_export_t(
			i18n, "base.ui.color_mode.export.label.description", "Description"
		),
		description if not description.is_empty() else null, active
	))
	rows.append(_export_row(
		i18n, mode, "summary", "display_order",
		_export_t(
			i18n, "base.ui.color_mode.export.label.display_order",
			"Display order"
		),
		index + 1, active
	))
	return rows


static func _section_rows(
	i18n, mode: String, section: String, active: bool
) -> Array:
	match section:
		"summary":
			return _summary_rows(i18n, mode, MODES.find(mode), active)
		"semantic":
			var semantic_rows: Array = []
			for role in ROLES:
				semantic_rows.append(_export_row(
					i18n, mode, section, role, _role_label(i18n, role),
					semantic(mode, role), active
				))
			return semantic_rows
		"material":
			var material_rows: Array = []
			for id in MATERIAL_IDS:
				material_rows.append(_export_row(
					i18n, mode, section, str(id), _material_label(i18n, id),
					editor_material_color(mode, id), active
				))
			return material_rows
		"metrics":
			return [
				_export_row(
					i18n, mode, section, "min_semantic_luminance_delta",
					_export_t(
						i18n,
						"base.ui.color_mode.export.label.min_delta",
						"Minimum role luminance gap"
					),
					min_semantic_luminance_delta(mode), active
				),
				_export_row(
					i18n, mode, section, "distinct_roles",
					_export_t(
						i18n,
						"base.ui.color_mode.export.label.distinct_roles",
						"Distinct role colors"
					),
					distinct_roles(mode), active
				),
			]
	return []


static func export_columns(i18n = null) -> Array:
	return [
		_export_t(i18n, "base.ui.color_mode.export.column.mode", "Mode"),
		_export_t(i18n, "base.ui.color_mode.export.column.section", "Section"),
		_export_t(i18n, "base.ui.color_mode.export.column.key", "Key"),
		_export_t(i18n, "base.ui.color_mode.export.column.label", "Label"),
		_export_t(i18n, "base.ui.color_mode.export.column.value", "Value"),
		_export_t(i18n, "base.ui.color_mode.export.column.alpha", "Alpha"),
		_export_t(i18n, "base.ui.color_mode.export.column.enabled", "Enabled"),
		_export_t(i18n, "base.ui.color_mode.export.column.active", "Active"),
		_export_t(i18n, "base.ui.color_mode.export.column.missing", "Missing"),
	]


## Every modeled row in deterministic order: mode (display order), section
## (`EXPORT_SECTIONS`), then the fixed role / material / metric order. The
## active mode only marks the Active column; it never filters rows.
static func export_rows(i18n = null, active_mode := DEFAULT_MODE) -> Array:
	var active := sanitize(active_mode)
	var rows: Array = []
	for mode in MODES:
		for section in EXPORT_SECTIONS:
			rows.append_array(_section_rows(i18n, mode, str(section), mode == active))
	return rows


## Quote a TSV cell when it contains a tab, LF, CR, quote, or backslash:
## quotes double and backslashes become `\\`, so a literal `\t` can never be
## mistaken for a column break. Plain cells stay byte-identical.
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
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(escape_tsv(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(escape_tsv(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


## Summary comment plus header and rows, LF endings and a trailing newline.
static func export_text(i18n = null, active_mode := DEFAULT_MODE) -> String:
	var rows := export_rows(i18n, active_mode)
	if rows.is_empty():
		return ""
	var summary := _export_t(
		i18n, "base.ui.color_mode.export.summary",
		"Color modes · {modes} modes · {rows} rows",
		{"modes": str(MODES.size()), "rows": str(rows.size())}
	)
	summary = summary.replace("\t", " ").replace("\r", " ").replace("\n", " ")
	summary = summary.strip_edges()
	return "# " + summary + "\n" + format_tsv(export_columns(i18n), rows) + "\n"


static func export_within_bounds(
	i18n = null,
	active_mode := DEFAULT_MODE,
	max_rows := MAX_EXPORT_ROWS,
	max_bytes := MAX_EXPORT_BYTES
) -> bool:
	var row_cap := max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	var byte_cap := max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES
	var rows := export_rows(i18n, active_mode)
	if rows.is_empty() or rows.size() > row_cap:
		return false
	return export_text(i18n, active_mode).to_utf8_buffer().size() <= byte_cap


## Copy the full color mode TSV. The exact text is always recorded in the
## result; `clipboard_seam(text) -> bool` is the headless test hook, and the
## real DisplayServer clipboard is used only when it exists. A refused or
## headless clipboard reports an honest unavailable status instead of
## pretending.
static func copy_modes(
	i18n = null,
	active_mode := DEFAULT_MODE,
	clipboard_seam := Callable()
) -> Dictionary:
	var rows := export_rows(i18n, active_mode)
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"text": "",
		"rows": rows.size(),
		"clipboard": false,
		"written": false,
		"message": "",
	}
	if rows.is_empty():
		result["message"] = _bounded(_export_t(
			i18n, "base.ui.color_mode.copy_empty",
			"No color mode rows to copy."
		), EXPORT_STATUS_LIMIT)
		return result
	var text := export_text(i18n, active_mode)
	result["text"] = text
	var written := false
	var reason := ""
	if clipboard_seam.is_valid():
		var accepted = clipboard_seam.call(text)
		written = bool(accepted) if accepted is bool else true
		if written:
			result["clipboard"] = true
		else:
			reason = "refused"
	else:
		var headless := DisplayServer.get_name() == "headless"
		var has_clipboard := DisplayServer.has_feature(
			DisplayServer.FEATURE_CLIPBOARD
		)
		if not headless and has_clipboard:
			DisplayServer.clipboard_set(text)
			result["clipboard"] = true
			written = true
		else:
			reason = "headless" if headless else "no_clipboard"
	result["ok"] = true
	result["written"] = written
	result["status"] = "copied" if written else "unavailable"
	result["reason"] = reason
	if written:
		result["message"] = _bounded(_export_t(
			i18n, "base.ui.color_mode.copied",
			"Copied {rows} color mode rows.",
			{"rows": str(rows.size())}
		), EXPORT_STATUS_LIMIT)
	else:
		result["message"] = _bounded(_export_t(
			i18n, "base.ui.color_mode.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} color mode rows recorded.",
			{"rows": str(rows.size())}
		), EXPORT_STATUS_LIMIT)
	return result


## Export the full color mode TSV atomically: write a `.tmp` sibling, then
## rename, so a partial file never appears under the final name. Oversize
## models refuse before any filesystem write. `path` overrides
## `user://exports/color_mode.tsv`; a trailing slash or existing directory
## target gets the filename appended.
static func export_modes(
	path := "",
	i18n = null,
	active_mode := DEFAULT_MODE,
	max_rows := MAX_EXPORT_ROWS,
	max_bytes := MAX_EXPORT_BYTES
) -> Dictionary:
	var result := {
		"ok": false,
		"status": "empty",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
		"message": "",
	}
	var row_cap := max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	var byte_cap := max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES
	var rows := export_rows(i18n, active_mode)
	result["rows"] = rows.size()
	if rows.is_empty():
		result["message"] = _bounded(_export_t(
			i18n, "base.ui.color_mode.export_empty",
			"No color mode rows to export."
		), EXPORT_STATUS_LIMIT)
		return result
	var content := export_text(i18n, active_mode)
	var content_bytes := content.to_utf8_buffer().size()
	if rows.size() > row_cap or content_bytes > byte_cap:
		result["status"] = "too_large"
		result["error"] = "too_large"
		result["message"] = _bounded(_export_t(
			i18n, "base.ui.color_mode.export_too_large",
			"Color mode table too large to export."
		), EXPORT_STATUS_LIMIT)
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = EXPORT_DIR.path_join(EXPORT_FILENAME)
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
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
		result["error"] = fail_reason
		result["message"] = _bounded(_export_t(
			i18n, "base.ui.color_mode.export_failed",
			"Export failed: {reason}.", {"reason": fail_reason}
		), EXPORT_STATUS_LIMIT)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content_bytes
	result["text"] = content
	result["message"] = _bounded(_export_t(
		i18n, "base.ui.color_mode.exported",
		"Exported {rows} color mode rows to {file}.",
		{"rows": str(rows.size()), "file": abs_path.get_file()}
	), EXPORT_STATUS_LIMIT)
	return result
