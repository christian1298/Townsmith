extends SceneTree

## Headless contract for the overlay palette Copy / Export TSV surface.
##
## Covers:
##   - the complete modeled palette (all five modes, fixed category order,
##     sorted entry keys / ramp indexes) independent of the active mode;
##   - localized EN/DE header, category, entry and status text with no raw keys;
##   - deterministic `#RRGGBBAA` values and three-decimal alpha matching the
##     palette resolvers;
##   - `—` plus a localized Missing reason for absent and invalid values;
##   - TSV quoting and backslash escaping;
##   - the injectable clipboard seam plus the honest headless fallback;
##   - atomic `.tmp` + rename, deterministic overwrite, directory targets,
##     injectable row/byte caps, and refusals that preserve the final file;
##   - bounded status text and a read-only palette model.
##
## Usage (wrapped by scripts/smoke_overlay_palette_export.sh):
##   godot --headless --path godot -s res://overlay_palette_export_smoke.gd

const OverlayPalette = preload("res://overlay_palette.gd")
const WorldI18n = preload("res://world_i18n.gd")

const EXPORT_DIR := "user://overlay_palette_export_smoke"
const NAME_LIMIT := 120
const STATUS_LIMIT := 160
const COL_MODE := 0
const COL_CATEGORY := 1
const COL_KEY := 2
const COL_LABEL := 3
const COL_VALUE := 4
const COL_ALPHA := 5
const COL_ACTIVE := 6
const COL_MISSING := 7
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
			"OVERLAY_PALETTE_EXPORT status=ok checks=%d copy=1 export=1 full=1 order=1 escape=1 missing=1 bounds=1 i18n=1 readonly=1"
			% _checks
		)
		quit(0)
		return
	for failure in _failures:
		printerr("OVERLAY_PALETTE_EXPORT_FAIL %s" % failure)
	print(
		"OVERLAY_PALETTE_EXPORT status=error checks=%d problem=%s"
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


func _palette_signature() -> String:
	var parts := PackedStringArray()
	for mode in ["off", "high_contrast", "protanopia", "deuteranopia", "tritanopia"]:
		parts.append("%s=%s" % [mode, str(OverlayPalette.zone_colors(mode))])
		parts.append("%s=%s" % [mode, str(OverlayPalette.minimap(mode))])
		parts.append("%s=%s" % [mode, str(OverlayPalette.service_networks(mode))])
	return "\n".join(parts)


func _clean_dir() -> void:
	var absolute := ProjectSettings.globalize_path(EXPORT_DIR)
	DirAccess.make_dir_recursive_absolute(absolute)
	for name in [
		"overlay_palette.tsv", "overlay_palette.tsv.tmp", "keep.tsv",
		"keep.tsv.tmp", "blocker",
	]:
		DirAccess.remove_absolute(absolute.path_join(name))
	DirAccess.remove_absolute(absolute.path_join("nested"))
	DirAccess.remove_absolute(absolute.path_join("nested/overlay_palette.tsv"))


func _run() -> void:
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	_clean_dir()

	# --- header ---------------------------------------------------------
	var columns = OverlayPalette.export_columns(en)
	var columns_de = OverlayPalette.export_columns(de)
	_check(columns.size() == 8, "columns.count")
	var unique := {}
	for column in columns:
		unique[str(column)] = true
	_check(unique.size() == columns.size(), "columns.unique")
	_check(str(columns[COL_MODE]) == "Mode", "columns.mode")
	var differs := false
	for index in columns.size():
		if str(columns[index]) != str(columns_de[index]):
			differs = true
	_check(differs, "columns.de_differs")

	# --- complete, deterministic row model ------------------------------
	var rows = OverlayPalette.export_rows(en, "off")
	var rows_de = OverlayPalette.export_rows(de, "off")
	_check(not rows.is_empty(), "rows.present")
	_check(rows.size() == rows_de.size(), "rows.de_same_count")
	_check(rows.size() <= OverlayPalette.MAX_EXPORT_ROWS, "rows.under_cap")
	_check(rows.size() > 100, "rows.model_size")
	var per_mode := {}
	var category_order: Array[String] = []
	for category in OverlayPalette.EXPORT_CATEGORIES:
		category_order.append(OverlayPalette._category_label(en, str(category)))
	var mode_order: Array[String] = []
	var seen_categories: Array[String] = []
	var last_mode := ""
	var last_category := ""
	var last_key := ""
	for raw in rows:
		var row: Array = raw
		_check(row.size() == 8, "row.width")
		var mode := str(row[COL_MODE])
		var category := str(row[COL_CATEGORY])
		var key := str(row[COL_KEY])
		if mode != last_mode:
			mode_order.append(mode)
			last_mode = mode
			seen_categories = []
			last_category = ""
			last_key = ""
		if seen_categories.is_empty() or seen_categories[seen_categories.size() - 1] != category:
			seen_categories.append(category)
		if category != last_category:
			last_category = category
			last_key = ""
		if key == last_key and not key.is_empty():
			_check(false, "order.duplicate_key")
		if not key.is_empty() and key < last_key:
			_check(false, "order.key_ascending:%s>%s" % [last_key, key])
		last_key = key
		per_mode[mode] = int(per_mode.get(mode, 0)) + 1
	_check(
		mode_order
			== ["off", "high_contrast", "protanopia", "deuteranopia", "tritanopia"],
		"order.modes"
	)
	_check(seen_categories == category_order, "order.categories")
	var first_count := int(per_mode.get("off", 0))
	var same_count := true
	for mode in per_mode.keys():
		same_count = same_count and int(per_mode[mode]) == first_count
	_check(same_count, "order.mode_blocks_equal")

	# Active mode only flips its column, never filters or reorders.
	var active_rows = OverlayPalette.export_rows(en, "protanopia")
	_check(active_rows.size() == rows.size(), "active.same_rows")
	var inactive_signature := ""
	var active_signature := ""
	for index in rows.size():
		var plain: Array = (rows[index] as Array).duplicate()
		var marked: Array = (active_rows[index] as Array).duplicate()
		plain.remove_at(COL_ACTIVE)
		marked.remove_at(COL_ACTIVE)
		inactive_signature += str(plain) + "\n"
		active_signature += str(marked) + "\n"
	_check(inactive_signature == active_signature, "active.only_column")
	_check(
		str((active_rows[0] as Array)[COL_ACTIVE])
			== en.t("base.ui.overlay_palette.export.no"),
		"active.off_inactive"
	)
	var first_active := ""
	for raw in active_rows:
		if str((raw as Array)[COL_MODE]) == "protanopia":
			first_active = str((raw as Array)[COL_ACTIVE])
			break
	_check(first_active == en.t("base.ui.overlay_palette.export.yes"), "active.protanopia_yes")
	_check(
		OverlayPalette.export_text(en, "off") == OverlayPalette.export_text(en, "off"),
		"determinism.repeat"
	)
	_check(
		OverlayPalette.export_text(en, "off") != OverlayPalette.export_text(en, "protanopia"),
		"determinism.active_changes_text"
	)

	# --- color cells match the resolvers -------------------------------
	var sample := Color(0.24, 0.60, 1.0, 0.30)
	var sample_hex := "#" + sample.to_html(true).to_upper()
	var found_sample := false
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
			"base.ui.overlay_palette.export.missing.none"
		)
		if str(row[COL_KEY]) == "service_networks.water" and str(row[COL_MODE]) == "off":
			found_sample = value == sample_hex
	_check(color_cells, "color.alpha_matches_value")
	_check(alpha_cells, "color.alpha_three_decimals")
	_check(missing_cells, "color.no_missing")
	_check(found_sample, "color.resolver_sample")

	# Non-color and invalid values keep a dash plus an explicit reason.
	var flag_row = OverlayPalette._export_row(en, "off", "minimap", "off", true, "off")
	_check(str(flag_row[COL_VALUE]) != "—", "missing.flag_value")
	_check(str(flag_row[COL_ALPHA]) == "—", "missing.flag_alpha")
	_check(
		str(flag_row[COL_MISSING]) == en.t("base.ui.overlay_palette.export.missing.none"),
		"missing.flag_reason"
	)
	var absent_row = OverlayPalette._export_row(en, "off", "zone", "bad", null, "off")
	_check(str(absent_row[COL_VALUE]) == "—", "missing.absent_dash")
	_check(
		str(absent_row[COL_MISSING])
			== en.t("base.ui.overlay_palette.export.missing.color"),
		"missing.absent_reason"
	)
	var invalid_row = OverlayPalette._export_row(
		en, "off", "zone", "bad", Color(NAN, 0.0, 0.0, 1.0), "off"
	)
	_check(str(invalid_row[COL_VALUE]) == "—", "missing.invalid_dash")
	_check(
		str(invalid_row[COL_MISSING])
			== en.t("base.ui.overlay_palette.export.missing.invalid_color"),
		"missing.invalid_reason"
	)

	# --- TSV escaping ---------------------------------------------------
	_check(OverlayPalette.escape_tsv("plain") == "plain", "escape.plain")
	_check(OverlayPalette.escape_tsv("a\\b") == "\"a\\\\b\"", "escape.backslash")
	_check(OverlayPalette.escape_tsv("a\tb") == "\"a\tb\"", "escape.tab")
	_check(OverlayPalette.escape_tsv("a\nb") == "\"a\nb\"", "escape.newline")
	_check(OverlayPalette.escape_tsv("a\rb") == "\"a\rb\"", "escape.cr")
	_check(OverlayPalette.escape_tsv("a\"b") == "\"a\"\"b\"", "escape.quote")
	_check(
		OverlayPalette.format_tsv(["A", "B"], [["x\ty", "z"]])
			== "A\tB\n\"x\ty\"\tz",
		"escape.format"
	)

	# --- text shape -----------------------------------------------------
	var text = OverlayPalette.export_text(en, "off")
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
		for column in [COL_CATEGORY, COL_LABEL, COL_ACTIVE, COL_MISSING]:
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
	var copy = OverlayPalette.copy_palette(en, "off", Callable(self, "_record_clipboard"))
	_check(bool(copy["ok"]), "copy.ok")
	_check(bool(copy["clipboard"]), "copy.clipboard")
	_check(bool(copy["written"]), "copy.written")
	_check(str(copy["status"]) == "copied", "copy.status")
	_check(str(copy["text"]) == text, "copy.text")
	_check(_clipboard.size() == 1 and _clipboard[0] == text, "copy.recorded")
	_check(str(copy["message"]).length() <= STATUS_LIMIT, "copy.message_bounded")
	_check(_pseudo(str(copy["message"])).length() <= STATUS_LIMIT, "copy.message_pseudo_bounded")
	_clipboard_accept = false
	var copy_signature := _palette_signature()
	var refused = OverlayPalette.copy_palette(en, "off", Callable(self, "_record_clipboard"))
	_check(not bool(refused["written"]), "copy.refused_written")
	_check(not bool(refused["clipboard"]), "copy.refused_clipboard")
	_check(str(refused["status"]) == "unavailable", "copy.refused_status")
	_check(str(refused["reason"]) == "refused", "copy.refused_reason")
	_check(str(refused["text"]) == text, "copy.refused_text_recorded")
	_check(_clipboard.size() == 2, "copy.refused_recorded")
	_check(_palette_signature() == copy_signature, "copy.refused_no_mutation")
	_clipboard_accept = true
	var headless := DisplayServer.get_name() == "headless"
	var plain_copy = OverlayPalette.copy_palette(en, "off")
	if headless:
		_check(not bool(plain_copy["clipboard"]), "copy.headless_clipboard")
		_check(not bool(plain_copy["written"]), "copy.headless_written")
		_check(str(plain_copy["reason"]) == "headless", "copy.headless_reason")
	else:
		_check(bool(plain_copy["clipboard"]), "copy.clipboard_available")
	_check(str(plain_copy["text"]) == text, "copy.headless_text")

	# --- atomic export, overwrite, directory target, caps, failure ------
	var absolute_dir := ProjectSettings.globalize_path(EXPORT_DIR)
	var target := EXPORT_DIR.path_join("overlay_palette.tsv")
	var absolute_target := absolute_dir.path_join("overlay_palette.tsv")
	var exported = OverlayPalette.export_palette(target, en, "off")
	_check(bool(exported["ok"]), "export.ok")
	_check(str(exported["status"]) == "exported", "export.status")
	_check(bool(exported["written"]), "export.written")
	_check(str(exported["path"]) == absolute_target, "export.path")
	_check(FileAccess.file_exists(target), "export.file_exists")
	_check(FileAccess.get_file_as_string(target) == text, "export.content")
	_check(not FileAccess.file_exists(target + ".tmp"), "export.no_tmp")
	_check(str(exported["message"]).length() <= STATUS_LIMIT, "export.message_bounded")
	var exported_again = OverlayPalette.export_palette(target, en, "off")
	_check(
		bool(exported_again["ok"])
			and int(exported_again["bytes"]) == int(exported["bytes"]),
		"export.overwrite_deterministic"
	)
	var dir_export = OverlayPalette.export_palette(EXPORT_DIR + "/", en, "off")
	_check(bool(dir_export["ok"]), "export.dir_ok")
	_check(
		str(dir_export["file"]) == EXPORT_DIR.path_join("overlay_palette.tsv"),
		"export.dir_target"
	)
	_check(
		OverlayPalette.export_filename() == "overlay_palette.tsv"
			and OverlayPalette.export_path() == "user://exports/overlay_palette.tsv",
		"export.default_path"
	)
	_check(
		OverlayPalette.export_within_bounds(en, "off"),
		"bounds.default_ok"
	)
	var keep := EXPORT_DIR.path_join("keep.tsv")
	var keep_export = OverlayPalette.export_palette(keep, en, "off")
	_check(bool(keep_export["ok"]), "bounds.keep_ok")
	var keep_before := FileAccess.get_file_as_string(keep)
	var row_refusal = OverlayPalette.export_palette(keep, en, "off", 3, 0)
	_check(not bool(row_refusal["ok"]), "bounds.row_refused")
	_check(str(row_refusal["status"]) == "too_large", "bounds.row_status")
	_check(str(row_refusal["error"]) == "too_large", "bounds.row_error")
	_check(str(row_refusal["message"]).length() <= STATUS_LIMIT, "bounds.row_message")
	_check(FileAccess.get_file_as_string(keep) == keep_before, "bounds.row_preserved")
	var byte_refusal = OverlayPalette.export_palette(keep, en, "off", 0, 32)
	_check(not bool(byte_refusal["ok"]), "bounds.byte_refused")
	_check(str(byte_refusal["status"]) == "too_large", "bounds.byte_status")
	_check(FileAccess.get_file_as_string(keep) == keep_before, "bounds.byte_preserved")
	var fresh := EXPORT_DIR.path_join("never.tsv")
	var fresh_refusal = OverlayPalette.export_palette(fresh, en, "off", 3, 0)
	_check(not bool(fresh_refusal["ok"]), "bounds.fresh_refused")
	_check(not FileAccess.file_exists(fresh), "bounds.fresh_no_file")
	var blocker := EXPORT_DIR.path_join("blocker")
	var blocker_file := FileAccess.open(blocker, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.store_string("x")
		blocker_file.close()
	var io_refusal = OverlayPalette.export_palette(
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
	var signature := _palette_signature()
	var _ignored = OverlayPalette.copy_palette(en, "deuteranopia", Callable(self, "_record_clipboard"))
	var _ignored_export = OverlayPalette.export_palette(
		EXPORT_DIR.path_join("readonly.tsv"), de, "tritanopia"
	)
	_check(_palette_signature() == signature, "readonly.model_unchanged")

	# --- cleanup --------------------------------------------------------
	for name in ["overlay_palette.tsv", "keep.tsv", "readonly.tsv", "blocker"]:
		DirAccess.remove_absolute(absolute_dir.path_join(name))
