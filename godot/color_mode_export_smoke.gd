extends SceneTree

## Headless contract for the color mode Copy / Export TSV surface.
##
## Covers:
##   - the complete modeled table (all five modes in display order, fixed
##     section order, fixed role / material / metric order) independent of the
##     active mode;
##   - localized EN/DE header, section, role, material and status text with no
##     raw keys;
##   - deterministic `#RRGGBBAA` values and three-decimal alpha matching the
##     color-mode resolvers, plus the readability metrics;
##   - `—` plus a localized Missing reason for absent and invalid values;
##   - TSV quoting and backslash escaping;
##   - the injectable clipboard seam plus the honest headless fallback;
##   - atomic `.tmp` + rename, deterministic overwrite, directory targets,
##     injected row/byte caps, and refusals that preserve the final file;
##   - bounded status text and a read-only color-mode model.
##
## Usage (wrapped by scripts/smoke_color_mode_export.sh):
##   godot --headless --path godot -s res://color_mode_export_smoke.gd

const ColorMode = preload("res://color_mode.gd")
const WorldI18n = preload("res://world_i18n.gd")

const EXPORT_DIR := "user://color_mode_export_smoke"
const NAME_LIMIT := 120
const STATUS_LIMIT := 160
const COL_MODE := 0
const COL_SECTION := 1
const COL_KEY := 2
const COL_LABEL := 3
const COL_VALUE := 4
const COL_ALPHA := 5
const COL_ENABLED := 6
const COL_ACTIVE := 7
const COL_MISSING := 8
const ROWS_PER_MODE := 16
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _clipboard: Array[String] = []
var _clipboard_accept := true


func _initialize() -> void:
	_run()
	if _failures.is_empty():
		print(
			"COLOR_MODE_EXPORT status=ok checks=%d copy=1 export=1 full=1 order=1 escape=1 missing=1 bounds=1 i18n=1 readonly=1"
			% _checks
		)
		quit(0)
		return
	for failure in _failures:
		printerr("COLOR_MODE_EXPORT_FAIL %s" % failure)
	print(
		"COLOR_MODE_EXPORT status=error checks=%d problem=%s"
		% [_checks, _failures[0]]
	)
	quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _record_clipboard(text: String) -> bool:
	_clipboard.append(text)
	return _clipboard_accept


func _pseudo(text: String) -> String:
	var expanded := ""
	for index in text.length():
		var character := text.substr(index, 1)
		expanded += PSEUDO_ACCENTS.get(character, character)
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	while expanded.length() < target:
		expanded += "·"
	return "«" + expanded + "»"


func _model_signature() -> String:
	var parts := PackedStringArray()
	parts.append("default=" + ColorMode.DEFAULT_MODE)
	parts.append("modes=" + str(ColorMode.MODES))
	parts.append("roles=" + str(ColorMode.ROLES))
	parts.append("materials=" + str(ColorMode.MATERIAL_IDS))
	for mode in ColorMode.MODES:
		parts.append("%s=%s" % [mode, str(ColorMode.SEMANTIC[mode])])
		parts.append("%s=%s" % [mode, str(ColorMode.EDITOR_MATERIALS[mode])])
	return "\n".join(parts)


func _expected_keys() -> Array:
	var keys: Array = [
		"summary.id", "summary.name", "summary.description",
		"summary.display_order",
	]
	for role in ColorMode.ROLES:
		keys.append("semantic." + str(role))
	for id in ColorMode.MATERIAL_IDS:
		keys.append("material." + str(id))
	keys.append("metrics.min_semantic_luminance_delta")
	keys.append("metrics.distinct_roles")
	return keys


func _clean_dir() -> void:
	var absolute := ProjectSettings.globalize_path(EXPORT_DIR)
	DirAccess.make_dir_recursive_absolute(absolute)
	for name in [
		"color_mode.tsv", "color_mode.tsv.tmp", "keep.tsv", "keep.tsv.tmp",
		"blocker", "readonly.tsv",
	]:
		DirAccess.remove_absolute(absolute.path_join(name))
	DirAccess.remove_absolute(absolute.path_join("nested"))
	DirAccess.remove_absolute(absolute.path_join("nested/color_mode.tsv"))


func _run() -> void:
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	_clean_dir()

	# --- header ---------------------------------------------------------
	var columns = ColorMode.export_columns(en)
	var columns_de = ColorMode.export_columns(de)
	_check(columns.size() == 9, "columns.count")
	var unique := {}
	for column in columns:
		unique[str(column)] = true
	_check(unique.size() == columns.size(), "columns.unique")
	_check(str(columns[COL_MODE]) == "Mode", "columns.mode")
	_check(str(columns[COL_ACTIVE]) == "Active", "columns.active")
	_check(str(columns[COL_MISSING]) == "Missing", "columns.missing")
	var differs := false
	for index in columns.size():
		if str(columns[index]) != str(columns_de[index]):
			differs = true
	_check(differs, "columns.de_differs")

	# --- complete, deterministic row model ------------------------------
	var rows = ColorMode.export_rows(en, "off")
	var rows_de = ColorMode.export_rows(de, "off")
	_check(not rows.is_empty(), "rows.present")
	_check(rows.size() == ColorMode.MODES.size() * ROWS_PER_MODE, "rows.count")
	_check(rows.size() == rows_de.size(), "rows.de_same_count")
	_check(rows.size() <= ColorMode.MAX_EXPORT_ROWS, "rows.under_cap")
	var expected_keys := _expected_keys()
	var expected_sections: Array[String] = []
	for section in ColorMode.EXPORT_SECTIONS:
		expected_sections.append(str(ColorMode._section_label(en, str(section))))
	var mode_order: Array[String] = []
	var block_keys: Array[String] = []
	var block_sections: Array[String] = []
	var last_mode := ""
	var last_section := ""
	for raw in rows:
		var row: Array = raw
		_check(row.size() == 9, "row.width")
		var mode := str(row[COL_MODE])
		if mode != last_mode:
			if not last_mode.is_empty():
				_check(block_keys == expected_keys, "order.keys:" + last_mode)
				_check(block_sections == expected_sections, "order.sections:" + last_mode)
			mode_order.append(mode)
			last_mode = mode
			block_keys = []
			block_sections = []
			last_section = ""
		var section := str(row[COL_SECTION])
		if section != last_section:
			block_sections.append(section)
			last_section = section
		block_keys.append(str(row[COL_KEY]))
		_check(
			str(row[COL_ENABLED]) == en.t("base.ui.color_mode.export.yes"),
			"enabled.all"
		)
		for column in row.size():
			var cell := str(row[column])
			if cell.contains("\t") or cell.contains("\n") or cell.contains("\r"):
				_check(false, "row.single_line:%s" % str(row[COL_KEY]))
	if not last_mode.is_empty():
		_check(block_keys == expected_keys, "order.keys:" + last_mode)
		_check(block_sections == expected_sections, "order.sections:" + last_mode)
	_check(mode_order == ColorMode.MODES, "order.modes")

	# Active mode only flips its column, never filters or reorders.
	var active_rows = ColorMode.export_rows(en, "protanopia")
	_check(active_rows.size() == rows.size(), "active.same_rows")
	var inactive_signature := ""
	var active_signature := ""
	var active_modes: Array[String] = []
	for index in rows.size():
		var plain: Array = (rows[index] as Array).duplicate()
		var marked: Array = (active_rows[index] as Array).duplicate()
		plain.remove_at(COL_ACTIVE)
		marked.remove_at(COL_ACTIVE)
		inactive_signature += str(plain) + "\n"
		active_signature += str(marked) + "\n"
		if str((active_rows[index] as Array)[COL_ACTIVE]) == en.t(
			"base.ui.color_mode.export.yes"
		):
			active_modes.append(str((active_rows[index] as Array)[COL_MODE]))
	_check(inactive_signature == active_signature, "active.only_column")
	_check(active_modes.size() == ROWS_PER_MODE, "active.one_mode")
	_check(
		active_modes.size() > 0 and active_modes[0] == "protanopia",
		"active.protanopia"
	)
	var off_active := 0
	for raw in rows:
		if str((raw as Array)[COL_ACTIVE]) == en.t(
			"base.ui.color_mode.export.yes"
		):
			off_active += 1
	_check(off_active == ROWS_PER_MODE, "active.off_block")
	_check(
		ColorMode.export_text(en, "off") == ColorMode.export_text(en, "off"),
		"determinism.repeat"
	)
	_check(
		ColorMode.export_text(en, "off") != ColorMode.export_text(en, "protanopia"),
		"determinism.active_changes_text"
	)

	# --- mode metadata --------------------------------------------------
	var index_by_mode := {}
	for index in ColorMode.MODES.size():
		index_by_mode[ColorMode.MODES[index]] = index
	var names_match := true
	var descriptions_present := true
	var descriptions_differ := true
	var order_values := true
	for index in rows.size():
		var row: Array = rows[index]
		var de_row: Array = rows_de[index]
		var mode := str(row[COL_MODE])
		var key := str(row[COL_KEY])
		if key == "summary.name":
			names_match = names_match and str(row[COL_VALUE]) == en.t(
				"base.ui.menu.settings.color_mode." + mode
			)
		elif key == "summary.description":
			descriptions_present = descriptions_present \
				and not str(row[COL_VALUE]).is_empty() \
				and str(row[COL_VALUE]) != "—"
			descriptions_differ = descriptions_differ \
				and str(row[COL_VALUE]) != str(de_row[COL_VALUE])
		elif key == "summary.display_order":
			order_values = order_values \
				and str(row[COL_VALUE]) == str(int(index_by_mode[mode]) + 1)
	_check(names_match, "summary.names")
	_check(descriptions_present, "summary.descriptions")
	_check(descriptions_differ, "summary.descriptions_de")
	_check(order_values, "summary.display_order")

	# --- color cells match the resolvers -------------------------------
	var color_cells := true
	var alpha_cells := true
	var missing_cells := true
	for raw in rows:
		var row: Array = raw
		var value := str(row[COL_VALUE])
		if not value.begins_with("#"):
			continue
		var color := Color.html(value)
		var alpha := float(str(row[COL_ALPHA]))
		color_cells = color_cells and absf(color.a - alpha) <= 0.003
		alpha_cells = alpha_cells and str(row[COL_ALPHA]).length() == 5
		missing_cells = missing_cells and str(row[COL_MISSING]) == en.t(
			"base.ui.color_mode.export.missing.none"
		)
	_check(color_cells, "color.alpha_matches_value")
	_check(alpha_cells, "color.alpha_three_decimals")
	_check(missing_cells, "color.no_missing")

	var sample_ok := true
	var materials_ok := true
	var metrics_ok := true
	for raw in rows:
		var row: Array = raw
		var mode := str(row[COL_MODE])
		var key := str(row[COL_KEY])
		if key.begins_with("semantic."):
			var role := key.substr("semantic.".length())
			sample_ok = sample_ok and str(row[COL_VALUE]) == "#" \
				+ ColorMode.semantic(mode, role).to_html(true).to_upper()
		elif key.begins_with("material."):
			var id := int(key.substr("material.".length()))
			materials_ok = materials_ok and str(row[COL_VALUE]) == "#" \
				+ ColorMode.editor_material_color(mode, id).to_html(true).to_upper()
		elif key == "metrics.min_semantic_luminance_delta":
			metrics_ok = metrics_ok and str(row[COL_VALUE]) == String.num(
				ColorMode.min_semantic_luminance_delta(mode), 4
			)
		elif key == "metrics.distinct_roles":
			metrics_ok = metrics_ok and str(row[COL_VALUE]) == en.t(
				"base.ui.color_mode.export.yes"
				if ColorMode.distinct_roles(mode)
				else "base.ui.color_mode.export.no"
			)
	_check(sample_ok, "color.semantic_resolver")
	_check(materials_ok, "color.material_resolver")
	_check(metrics_ok, "color.metrics_resolver")

	# Non-color and invalid values keep a dash plus an explicit reason.
	var flag_row = ColorMode._export_row(en, "off", "metrics", "flag", "Flag", true, false)
	_check(str(flag_row[COL_VALUE]) != "—", "missing.flag_value")
	_check(str(flag_row[COL_ALPHA]) == "—", "missing.flag_alpha")
	_check(
		str(flag_row[COL_MISSING]) == en.t("base.ui.color_mode.export.missing.none"),
		"missing.flag_reason"
	)
	var absent_row = ColorMode._export_row(en, "off", "semantic", "bad", "Bad", null, false)
	_check(str(absent_row[COL_VALUE]) == "—", "missing.absent_dash")
	_check(
		str(absent_row[COL_MISSING])
			== en.t("base.ui.color_mode.export.missing.value"),
		"missing.absent_reason"
	)
	var invalid_row = ColorMode._export_row(
		en, "off", "semantic", "bad", "Bad", Color(NAN, 0.0, 0.0, 1.0), false
	)
	_check(str(invalid_row[COL_VALUE]) == "—", "missing.invalid_dash")
	_check(
		str(invalid_row[COL_MISSING])
			== en.t("base.ui.color_mode.export.missing.invalid_color"),
		"missing.invalid_reason"
	)

	# --- TSV escaping ---------------------------------------------------
	_check(ColorMode.escape_tsv("plain") == "plain", "escape.plain")
	_check(ColorMode.escape_tsv("a\\b") == "\"a\\\\b\"", "escape.backslash")
	_check(ColorMode.escape_tsv("a\tb") == "\"a\tb\"", "escape.tab")
	_check(ColorMode.escape_tsv("a\nb") == "\"a\nb\"", "escape.newline")
	_check(ColorMode.escape_tsv("a\rb") == "\"a\rb\"", "escape.cr")
	_check(ColorMode.escape_tsv("a\"b") == "\"a\"\"b\"", "escape.quote")
	_check(
		ColorMode.format_tsv(["A", "B"], [["x\ty", "z"]])
			== "A\tB\n\"x\ty\"\tz",
		"escape.format"
	)

	# --- text shape -----------------------------------------------------
	var text = ColorMode.export_text(en, "off")
	_check(text.begins_with("# "), "text.summary")
	_check(text.ends_with("\n"), "text.trailing_newline")
	var lines: PackedStringArray = text.split("\n")
	_check(lines.size() == rows.size() + 3, "text.line_count")
	_check(not text.contains("\r"), "text.lf_only")

	# --- EN/DE localization and pseudo bounds ---------------------------
	var raw_keys := false
	var en_de_differs := false
	var labels_bounded := true
	for index in rows.size():
		var en_row: Array = rows[index]
		var de_row: Array = rows_de[index]
		for column in [
			COL_SECTION, COL_LABEL, COL_VALUE, COL_ENABLED, COL_ACTIVE,
			COL_MISSING,
		]:
			var en_text := str(en_row[column])
			var de_text := str(de_row[column])
			if en_text.begins_with("!") or de_text.begins_with("!"):
				raw_keys = true
			if en_text != de_text:
				en_de_differs = true
			labels_bounded = labels_bounded and en_text.length() <= NAME_LIMIT
			labels_bounded = labels_bounded and de_text.length() <= NAME_LIMIT
			labels_bounded = labels_bounded \
				and _pseudo(en_text).length() <= NAME_LIMIT
			labels_bounded = labels_bounded \
				and _pseudo(de_text).length() <= NAME_LIMIT
	_check(not raw_keys, "i18n.no_raw_keys")
	_check(en_de_differs, "i18n.en_de_differ")
	_check(labels_bounded, "i18n.labels_bounded")

	# --- copy seam ------------------------------------------------------
	var copy = ColorMode.copy_modes(en, "off", Callable(self, "_record_clipboard"))
	_check(bool(copy["ok"]), "copy.ok")
	_check(bool(copy["clipboard"]), "copy.clipboard")
	_check(bool(copy["written"]), "copy.written")
	_check(str(copy["status"]) == "copied", "copy.status")
	_check(str(copy["text"]) == text, "copy.text")
	_check(_clipboard.size() == 1 and _clipboard[0] == text, "copy.recorded")
	_check(str(copy["message"]).length() <= STATUS_LIMIT, "copy.message_bounded")
	_check(
		_pseudo(str(copy["message"])).length() <= STATUS_LIMIT,
		"copy.message_pseudo_bounded"
	)
	_clipboard_accept = false
	var copy_signature := _model_signature()
	var refused = ColorMode.copy_modes(en, "off", Callable(self, "_record_clipboard"))
	_check(not bool(refused["written"]), "copy.refused_written")
	_check(not bool(refused["clipboard"]), "copy.refused_clipboard")
	_check(str(refused["status"]) == "unavailable", "copy.refused_status")
	_check(str(refused["reason"]) == "refused", "copy.refused_reason")
	_check(str(refused["text"]) == text, "copy.refused_text_recorded")
	_check(_clipboard.size() == 2, "copy.refused_recorded")
	_check(_model_signature() == copy_signature, "copy.refused_no_mutation")
	_clipboard_accept = true
	var headless := DisplayServer.get_name() == "headless"
	var plain_copy = ColorMode.copy_modes(en, "off")
	if headless:
		_check(not bool(plain_copy["clipboard"]), "copy.headless_clipboard")
		_check(not bool(plain_copy["written"]), "copy.headless_written")
		_check(str(plain_copy["reason"]) == "headless", "copy.headless_reason")
	else:
		_check(bool(plain_copy["clipboard"]), "copy.clipboard_available")
	_check(str(plain_copy["text"]) == text, "copy.headless_text")

	# --- atomic export, overwrite, directory target, caps, failure ------
	var absolute_dir := ProjectSettings.globalize_path(EXPORT_DIR)
	var target := EXPORT_DIR.path_join("color_mode.tsv")
	var absolute_target := absolute_dir.path_join("color_mode.tsv")
	var exported = ColorMode.export_modes(target, en, "off")
	_check(bool(exported["ok"]), "export.ok")
	_check(str(exported["status"]) == "exported", "export.status")
	_check(bool(exported["written"]), "export.written")
	_check(str(exported["path"]) == absolute_target, "export.path")
	_check(FileAccess.file_exists(target), "export.file_exists")
	_check(FileAccess.get_file_as_string(target) == text, "export.content")
	_check(not FileAccess.file_exists(target + ".tmp"), "export.no_tmp")
	_check(str(exported["message"]).length() <= STATUS_LIMIT, "export.message_bounded")
	var exported_again = ColorMode.export_modes(target, en, "off")
	_check(
		bool(exported_again["ok"])
			and int(exported_again["bytes"]) == int(exported["bytes"]),
		"export.overwrite_deterministic"
	)
	var dir_export = ColorMode.export_modes(EXPORT_DIR + "/", en, "off")
	_check(bool(dir_export["ok"]), "export.dir_ok")
	_check(
		str(dir_export["file"]) == EXPORT_DIR.path_join("color_mode.tsv"),
		"export.dir_target"
	)
	_check(
		ColorMode.export_filename() == "color_mode.tsv"
			and ColorMode.export_path() == "user://exports/color_mode.tsv",
		"export.default_path"
	)
	_check(
		ColorMode.export_within_bounds(en, "off"),
		"bounds.default_ok"
	)
	var keep := EXPORT_DIR.path_join("keep.tsv")
	var keep_export = ColorMode.export_modes(keep, en, "off")
	_check(bool(keep_export["ok"]), "bounds.keep_ok")
	var keep_before := FileAccess.get_file_as_string(keep)
	var row_refusal = ColorMode.export_modes(keep, en, "off", 3, 0)
	_check(not bool(row_refusal["ok"]), "bounds.row_refused")
	_check(str(row_refusal["status"]) == "too_large", "bounds.row_status")
	_check(str(row_refusal["error"]) == "too_large", "bounds.row_error")
	_check(str(row_refusal["message"]).length() <= STATUS_LIMIT, "bounds.row_message")
	_check(FileAccess.get_file_as_string(keep) == keep_before, "bounds.row_preserved")
	var byte_refusal = ColorMode.export_modes(keep, en, "off", 0, 32)
	_check(not bool(byte_refusal["ok"]), "bounds.byte_refused")
	_check(str(byte_refusal["status"]) == "too_large", "bounds.byte_status")
	_check(FileAccess.get_file_as_string(keep) == keep_before, "bounds.byte_preserved")
	var fresh := EXPORT_DIR.path_join("never.tsv")
	var fresh_refusal = ColorMode.export_modes(fresh, en, "off", 3, 0)
	_check(not bool(fresh_refusal["ok"]), "bounds.fresh_refused")
	_check(not FileAccess.file_exists(fresh), "bounds.fresh_no_file")
	var blocker := EXPORT_DIR.path_join("blocker")
	var blocker_file := FileAccess.open(blocker, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.store_string("x")
		blocker_file.close()
	var io_refusal = ColorMode.export_modes(
		blocker.path_join("child.tsv"), en, "off"
	)
	_check(not bool(io_refusal["ok"]), "io.refused")
	_check(str(io_refusal["status"]) == "failed", "io.status")
	_check(
		str(io_refusal["error"]) in ["mkdir_failed", "open_failed"],
		"io.error"
	)
	_check(str(io_refusal["message"]).length() <= STATUS_LIMIT, "io.message")

	# --- read-only ------------------------------------------------------
	var signature := _model_signature()
	var _ignored = ColorMode.copy_modes(
		de, "deuteranopia", Callable(self, "_record_clipboard")
	)
	var _ignored_export = ColorMode.export_modes(
		EXPORT_DIR.path_join("readonly.tsv"), de, "tritanopia"
	)
	_check(_model_signature() == signature, "readonly.model_unchanged")
	_check(ColorMode.DEFAULT_MODE == "off", "readonly.default_mode")

	# --- cleanup --------------------------------------------------------
	for name in [
		"color_mode.tsv", "keep.tsv", "readonly.tsv", "blocker",
	]:
		DirAccess.remove_absolute(absolute_dir.path_join(name))
