extends SceneTree

## Headless contract for the bug-report bundle Copy / Export TSV surface
## (docs/103).
##
## Model contract over `bug_bundle.gd`:
##   full    - every modeled artifact is one row in the fixed order
##   order   - fixed artifact order, independent of plan, focus, or locale
##   escape  - tab, newline, CR, quote, and backslash quoting; LF endings
##   missing - `—` plus a localized Missing reason
##   bounds  - 1,024-row / 1 MiB caps with refusal before any write
##   copy    - exact text recorded, clipboard seam, honest headless fallback
##   export  - atomic `.tmp` + rename, overwrite, dir target, IO refusal
##   i18n    - EN/DE header and cells, no raw keys, bounded pseudo text
##   readonly- copy/export never mutate the plan, the save, or a bundle
##
## Dialog contract over the real pause menu:
##   focus   - Copy/Export join the report ring and are focusable
##   pad     - focused A activates the action and focus never changes the text
##
## Usage (wrapped by scripts/smoke_bug_bundle_export.sh):
##   godot --headless --path godot -s res://bug_bundle_export_smoke.gd

const BugBundle = preload("res://bug_bundle.gd")
const PauseMenuScene = preload("res://pause_menu.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const STAMP := "2026-12-12T10:00:00Z"
const OVERSIZE_BYTES := 65 * 1024 * 1024
const NAME_LIMIT := 120
const STATUS_LIMIT := 160
const A11Y_LIMIT := 160
const COL_FILE := 0
const COL_KIND := 1
const COL_BYTES := 2
const COL_STATE := 3
const COL_REASON := 4
const COL_MISSING := 5
const PSEUDO := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EXPORT_KEYS := [
	"base.ui.pause.report.copy",
	"base.ui.pause.report.export",
	"base.ui.pause.report.export.a11y.copy",
	"base.ui.pause.report.export.a11y.copy_desc",
	"base.ui.pause.report.export.a11y.export",
	"base.ui.pause.report.export.a11y.export_desc",
	"base.ui.pause.report.export.copied",
	"base.ui.pause.report.export.copy_unavailable",
	"base.ui.pause.report.export.copy_empty",
	"base.ui.pause.report.export.exported",
	"base.ui.pause.report.export.empty",
	"base.ui.pause.report.export.too_large",
	"base.ui.pause.report.export.failed",
	"base.ui.pause.report.export.summary",
	"base.ui.pause.report.export.column.file",
	"base.ui.pause.report.export.column.kind",
	"base.ui.pause.report.export.column.bytes",
	"base.ui.pause.report.export.column.state",
	"base.ui.pause.report.export.column.reason",
	"base.ui.pause.report.export.column.missing",
	"base.ui.pause.report.export.kind.manifest",
	"base.ui.pause.report.export.kind.save",
	"base.ui.pause.report.export.kind.log",
	"base.ui.pause.report.export.kind.screenshot",
	"base.ui.pause.report.export.state.included",
	"base.ui.pause.report.export.state.skipped",
	"base.ui.pause.report.export.reason.always",
	"base.ui.pause.report.export.reason.included",
	"base.ui.pause.report.export.reason.selected",
	"base.ui.pause.report.export.reason.not_selected",
	"base.ui.pause.report.export.reason.consent_off",
	"base.ui.pause.report.export.reason.consent_declined",
	"base.ui.pause.report.export.reason.unsaved",
	"base.ui.pause.report.export.reason.too_large",
	"base.ui.pause.report.export.reason.unavailable",
	"base.ui.pause.report.export.reason.unreadable",
	"base.ui.pause.report.export.missing.file",
	"base.ui.pause.report.export.missing.bytes",
	"base.ui.pause.report.export.missing.none",
]

var _checks := 0
var _failures: PackedStringArray = []
var _completed := false
var _root_dir := ""
var _fixtures := ""
var _export_dir := ""
var _save_path := ""
var _oversize_path := ""
var _log_path := ""
var _settings_always := ""
var _settings_ask := ""
var _settings_off := ""
var _clipboard: Array[String] = []
var _clipboard_accept := true


func _initialize() -> void:
	await _run()
	if not _completed and _failures.is_empty():
		_failures.append("run_incomplete")
	if _failures.is_empty():
		print(
			(
				"BUG_BUNDLE_EXPORT status=ok checks=%d copy=1 export=1 full=1 "
				+ "order=1 escape=1 missing=1 bounds=1 i18n=1 focus=1 pad=1 "
				+ "readonly=1"
			) % _checks
		)
		quit(0)
	else:
		printerr("BUG_BUNDLE_EXPORT_FAIL " + ", ".join(_failures))
		print("BUG_BUNDLE_EXPORT status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	_setup_fixtures()
	if not _failures.is_empty():
		return
	var ok := true
	ok = _model_contract() and ok
	ok = _missing_contract() and ok
	ok = _escape_contract() and ok
	ok = _copy_contract() and ok
	ok = _export_contract() and ok
	ok = _i18n_contract() and ok
	ok = _readonly_contract() and ok
	ok = (await _dialog_contract()) and ok
	_completed = ok
	if ok:
		# Keep artifacts on failure for triage; a passing run leaves no 65 MiB
		# fixture behind in the developer's user directory.
		_remove_tree(_root_dir)


func _setup_fixtures() -> void:
	_root_dir = OS.get_user_data_dir().path_join("bug_bundle_export_smoke")
	_remove_tree(_root_dir)
	DirAccess.make_dir_recursive_absolute(_root_dir)
	_fixtures = _root_dir.path_join("fixtures")
	DirAccess.make_dir_recursive_absolute(_fixtures)
	_export_dir = _root_dir.path_join("exports")
	DirAccess.make_dir_recursive_absolute(_export_dir)
	# Deterministic build identity, regardless of the checkout state.
	OS.set_environment("TOWNSMITH_VERSION", "9.9.9")
	OS.set_environment("TOWNSMITH_COMMIT", "deadbee")

	_save_path = _fixtures.path_join("city.json")
	_write_text(_save_path, JSON.stringify({
		"format_version": 1,
		"city": "Riverton",
		"placements": [1, 2, 3],
	}) + "\n")

	_oversize_path = _fixtures.path_join("oversize.json")
	var big := FileAccess.open(_oversize_path, FileAccess.WRITE)
	if big != null:
		big.seek(OVERSIZE_BYTES - 1)
		big.store_8(0)
		big.close()

	_log_path = _fixtures.path_join("godot.log")
	_write_text(_log_path, "\n".join([
		"first line",
		"second line",
		"last line before the report",
	]) + "\n")

	var base_settings := "\n".join([
		"[settings]",
		"version=1",
		"",
		"[privacy]",
		"crash_reports=\"%s\"",
		"",
	])
	_settings_always = _fixtures.path_join("settings_always.cfg")
	_settings_ask = _fixtures.path_join("settings_ask.cfg")
	_settings_off = _fixtures.path_join("settings_off.cfg")
	_write_text(_settings_always, base_settings % "always")
	_write_text(_settings_ask, base_settings % "ask")
	_write_text(_settings_off, base_settings % "off")
	_check(FileAccess.file_exists(_save_path), "fixture_save")
	_check(FileAccess.file_exists(_log_path), "fixture_log")


func _context(save_path: String, log_path := "") -> Dictionary:
	return {
		"tick": 4321,
		"day": 12,
		"save_path": save_path,
		"settings_path": _settings_always,
		"profile": "sandbox",
		"locale": "en",
		"log_path": log_path if not log_path.is_empty() else _log_path,
	}


func _plan(
	save_path: String,
	mode := "ask",
	include := false,
	screenshot := false,
	log_path := ""
) -> Dictionary:
	return BugBundle.plan({
		"context": _context(save_path, log_path),
		"mode": mode,
		"include_save_logs": include,
		"screenshot": screenshot,
	})


func _row(rows: Array, index: int, column: int) -> String:
	return str((rows[index] as Array)[column])


## Every modeled artifact is one row in the fixed order, and the cells match
## the plan and the writer's manifest for the same options.
func _model_contract() -> bool:
	var en := WorldI18n.new("en")
	var full := _plan(_save_path, "always", true, true)
	var rows := BugBundle.export_rows(en, full)
	_check(rows.size() == BugBundle.EXPORT_KINDS.size() and rows.size() == 4, "rows.count")
	var files: Array = []
	var kinds: Array = []
	var states: Array = []
	var width_ok := true
	for raw in rows:
		var row: Array = raw
		width_ok = width_ok and row.size() == 6
		files.append(str(row[COL_FILE]))
		kinds.append(str(row[COL_KIND]))
		states.append(str(row[COL_STATE]))
	_check(width_ok, "rows.width")
	_check(files == ["manifest.json", "save.json", "log.txt", "screenshot.png"], "rows.files")
	_check(kinds == [
		en.t("base.ui.pause.report.export.kind.manifest"),
		en.t("base.ui.pause.report.export.kind.save"),
		en.t("base.ui.pause.report.export.kind.log"),
		en.t("base.ui.pause.report.export.kind.screenshot"),
	], "rows.kinds")
	var included := en.t("base.ui.pause.report.export.state.included")
	_check(states == [included, included, included, included], "rows.states")
	_check(_row(rows, 0, COL_REASON) == en.t("base.ui.pause.report.export.reason.always"), "rows.reason_always")
	_check(_row(rows, 3, COL_REASON) == en.t("base.ui.pause.report.export.reason.selected"), "rows.reason_selected")
	_check(_row(rows, 1, COL_BYTES) == str(_file_size(_save_path)), "rows.save_bytes")

	# The plan mirrors what write() records in the manifest contents.
	var writer := BugBundle.new()
	writer.reports_root = _root_dir.path_join("plan_bundle")
	var image := Image.create(4, 3, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.1, 0.2, 0.3, 1.0))
	var written: Dictionary = writer.write({
		"context": _context(_save_path),
		"mode": "always",
		"include_save_logs": true,
		"screenshot": image,
		"timestamp": STAMP,
	})
	_check(bool(written.get("ok", false)), "plan.write_ok")
	var contents: Dictionary = (written.get("manifest", {}) as Dictionary).get("contents", {})
	var save_manifest: Dictionary = contents.get("save", {})
	_check(str(full["save"]["file"]) == str(save_manifest.get("file", "")), "plan.save_file")
	_check(int(full["save"]["bytes"]) == int(save_manifest.get("bytes", -1)), "plan.save_bytes")
	var log_manifest: Dictionary = contents.get("log", {})
	var shot_manifest: Dictionary = contents.get("screenshot", {})
	_check(bool(log_manifest.get("included", false)) == bool(full["log"]["included"]), "plan.log")
	_check(bool(shot_manifest.get("included", false)) == bool(full["screenshot"]["included"]), "plan.screenshot")

	# Order is fixed: a different plan keeps the same kind sequence and count.
	var off := _plan(_save_path, "off", true, false)
	var off_rows := BugBundle.export_rows(en, off)
	_check(off_rows.size() == rows.size(), "order.same_count")
	var same_order := true
	for index in off_rows.size():
		same_order = same_order and _row(off_rows, index, COL_KIND) == _row(rows, index, COL_KIND)
	_check(same_order, "order.same_kinds")
	var de := WorldI18n.new("de")
	var de_rows := BugBundle.export_rows(de, full)
	_check(de_rows.size() == rows.size(), "order.de_same_count")
	same_order = true
	for index in de_rows.size():
		same_order = same_order and _row(de_rows, index, COL_FILE) == _row(rows, index, COL_FILE)
	_check(same_order, "order.de_same_order")
	var text := BugBundle.export_text(en, full)
	_check(BugBundle.export_text(en, full) == text, "order.repeat")
	_check(BugBundle.export_text(en, off) != text, "order.state_changes_text")

	# Consent matrix.
	var skipped := en.t("base.ui.pause.report.export.state.skipped")
	_check(_row(off_rows, 1, COL_STATE) == skipped, "consent.off_save_skipped")
	_check(_row(off_rows, 2, COL_STATE) == skipped, "consent.off_log_skipped")
	_check(_row(off_rows, 1, COL_REASON) == en.t("base.ui.pause.report.export.reason.consent_off"), "consent.off_save_reason")
	_check(_row(off_rows, 2, COL_REASON) == en.t("base.ui.pause.report.export.reason.consent_off"), "consent.off_log_reason")
	var ask_no := _plan(_save_path, "ask", false, false)
	var ask_no_rows := BugBundle.export_rows(en, ask_no)
	_check(_row(ask_no_rows, 1, COL_REASON) == en.t("base.ui.pause.report.export.reason.consent_declined"), "consent.ask_declined")
	var ask_yes := BugBundle.export_rows(en, _plan(_save_path, "ask", true, false))
	_check(_row(ask_yes, 1, COL_STATE) == included, "consent.ask_yes_save")
	_check(_row(ask_yes, 2, COL_STATE) == included, "consent.ask_yes_log")

	# Unsaved, oversized, absent log, and unselected screenshot.
	var unsaved := _plan("", "always", true, false)
	_check(bool(unsaved["save"]["included"]), "save_note.included")
	_check(str(unsaved["save"]["file"]) == "save-note.txt", "save_note.file")
	_check(str(unsaved["save"]["reason"]) == "unsaved", "save_note.reason")
	_check(int(unsaved["save"]["bytes"]) == BugBundle.SAVE_NOTE_TEXT.to_utf8_buffer().size(), "save_note.bytes")
	var big := _plan(_oversize_path, "always", true, false)
	_check(not bool(big["save"]["included"]), "oversize.skipped")
	_check(str(big["save"]["reason"]) == "too_large", "oversize.reason")
	_check(int(big["save"]["bytes"]) == OVERSIZE_BYTES, "oversize.bytes")
	_check(int(big["save"]["limit_bytes"]) == BugBundle.MAX_SAVE_BYTES, "oversize.limit")
	var no_log := _plan(_save_path, "always", true, false, _fixtures.path_join("absent.log"))
	_check(str(no_log["log"]["reason"]) == "unavailable", "log.unavailable_reason")
	_check(not bool(no_log["log"]["included"]), "log.unavailable_skipped")
	var shot_off := BugBundle.export_rows(en, _plan(_save_path, "always", true, false))
	_check(_row(shot_off, 3, COL_REASON) == en.t("base.ui.pause.report.export.reason.not_selected"), "screenshot.not_selected")
	return true


## Absent values are `—` plus a localized Missing reason, never an empty cell.
func _missing_contract() -> bool:
	var en := WorldI18n.new("en")
	var rows := BugBundle.export_rows(en, _plan(_save_path, "always", true, true))
	var none := en.t("base.ui.pause.report.export.missing.none")
	_check(_row(rows, 0, COL_BYTES) == BugBundle.NOT_AVAILABLE, "missing.manifest_dash")
	_check(_row(rows, 0, COL_MISSING) == en.t("base.ui.pause.report.export.missing.bytes"), "missing.manifest_reason")
	_check(_row(rows, 1, COL_MISSING) == none, "missing.save_none")
	_check(_row(rows, 2, COL_BYTES) == BugBundle.NOT_AVAILABLE, "missing.log_dash")
	var off_rows := BugBundle.export_rows(en, _plan(_save_path, "off", false, false))
	_check(_row(off_rows, 1, COL_FILE) == BugBundle.NOT_AVAILABLE, "missing.skipped_file_dash")
	_check(_row(off_rows, 1, COL_MISSING).contains(en.t("base.ui.pause.report.export.missing.file")), "missing.skipped_file_reason")
	_check(_row(off_rows, 3, COL_MISSING).contains(en.t("base.ui.pause.report.export.missing.bytes")), "missing.skipped_bytes_reason")
	var partial: Array = BugBundle._export_row(en, "save", {})
	_check(str(partial[COL_FILE]) == BugBundle.NOT_AVAILABLE, "missing.partial_file")
	_check(str(partial[COL_BYTES]) == BugBundle.NOT_AVAILABLE, "missing.partial_bytes")
	_check(
		str(partial[COL_MISSING]).contains(en.t("base.ui.pause.report.export.missing.file"))
			and str(partial[COL_MISSING]).contains(en.t("base.ui.pause.report.export.missing.bytes")),
		"missing.partial_both"
	)
	return true


func _escape_contract() -> bool:
	_check(BugBundle.escape_tsv("plain") == "plain", "escape.plain")
	_check(BugBundle.escape_tsv("a\\b") == "\"a\\\\b\"", "escape.backslash")
	_check(BugBundle.escape_tsv("a\tb") == "\"a\tb\"", "escape.tab")
	_check(BugBundle.escape_tsv("a\nb") == "\"a\nb\"", "escape.newline")
	_check(BugBundle.escape_tsv("a\rb") == "\"a\rb\"", "escape.cr")
	_check(BugBundle.escape_tsv("a\"b") == "\"a\"\"b\"", "escape.quote")
	_check(
		BugBundle.format_tsv(["A", "B"], [["x\ty", "z"]]) == "A\tB\n\"x\ty\"\tz",
		"escape.format"
	)
	var en := WorldI18n.new("en")
	var text := BugBundle.export_text(en, _plan(_save_path, "always", true, true))
	var lines := text.split("\n")
	var clean := true
	for index in range(2, lines.size() - 1):
		clean = clean and lines[index].split("\t").size() == 6
	_check(clean, "escape.every_row_six_columns")
	return true


func _copy_contract() -> bool:
	var en := WorldI18n.new("en")
	var plan := _plan(_save_path, "always", true, true)
	var text := BugBundle.export_text(en, plan)
	var plan_before := JSON.stringify(plan, "", true)
	var copy: Dictionary = BugBundle.copy_bundle(en, plan, Callable(self, "_record_clipboard"))
	_check(bool(copy["ok"]), "copy.ok")
	_check(bool(copy["clipboard"]), "copy.clipboard")
	_check(bool(copy["written"]), "copy.written")
	_check(str(copy["status"]) == "copied", "copy.status")
	_check(str(copy["text"]) == text, "copy.text")
	_check(_clipboard.size() == 1 and _clipboard[0] == text, "copy.recorded")
	_check(str(copy["message"]).length() <= STATUS_LIMIT, "copy.message_bounded")
	_check(_pseudo(str(copy["message"])).length() <= STATUS_LIMIT, "copy.message_pseudo")
	_clipboard_accept = false
	var refused: Dictionary = BugBundle.copy_bundle(en, plan, Callable(self, "_record_clipboard"))
	_check(not bool(refused["written"]), "copy.refused_written")
	_check(not bool(refused["clipboard"]), "copy.refused_clipboard")
	_check(str(refused["status"]) == "unavailable", "copy.refused_status")
	_check(str(refused["reason"]) == "refused", "copy.refused_reason")
	_check(str(refused["text"]) == text, "copy.refused_text")
	_check(_clipboard.size() == 2, "copy.refused_recorded")
	_check(JSON.stringify(plan, "", true) == plan_before, "copy.refused_no_mutation")
	_clipboard_accept = true
	var plain: Dictionary = BugBundle.copy_bundle(en, plan)
	if DisplayServer.get_name() == "headless":
		_check(not bool(plain["clipboard"]), "copy.headless_clipboard")
		_check(not bool(plain["written"]), "copy.headless_written")
		_check(str(plain["reason"]) == "headless", "copy.headless_reason")
	else:
		_check(bool(plain["clipboard"]), "copy.clipboard_available")
	_check(str(plain["text"]) == text, "copy.fallback_text")
	var empty: Dictionary = BugBundle.copy_bundle(en, {})
	_check(str(empty["status"]) == "empty", "copy.empty_status")
	_check(str(empty["text"]).is_empty(), "copy.empty_text")
	return true


func _export_contract() -> bool:
	var en := WorldI18n.new("en")
	var plan := _plan(_save_path, "always", true, true)
	var text := BugBundle.export_text(en, plan)
	_check(BugBundle.export_filename() == "bug_bundle.tsv", "export.filename")
	_check(BugBundle.export_path() == "user://exports/bug_bundle.tsv", "export.default_path")
	_check(BugBundle.export_within_bounds(en, plan), "bounds.default_ok")
	_check(not BugBundle.export_within_bounds(en, {}), "bounds.empty_refused")

	var target := _export_dir.path_join("bug_bundle.tsv")
	var exported: Dictionary = BugBundle.export_bundle(target, en, plan)
	_check(bool(exported["ok"]), "export.ok")
	_check(str(exported["status"]) == "exported", "export.status")
	_check(bool(exported["written"]), "export.written")
	_check(str(exported["path"]) == ProjectSettings.globalize_path(target), "export.path")
	_check(FileAccess.file_exists(target), "export.file_exists")
	_check(FileAccess.get_file_as_string(target) == text, "export.content")
	_check(not FileAccess.file_exists(target + ".tmp"), "export.no_tmp")
	_check(str(exported["message"]).length() <= STATUS_LIMIT, "export.message_bounded")
	var again: Dictionary = BugBundle.export_bundle(target, en, plan)
	_check(bool(again["ok"]) and int(again["bytes"]) == int(exported["bytes"]), "export.overwrite")

	var dir_export: Dictionary = BugBundle.export_bundle(_export_dir + "/", en, plan)
	_check(bool(dir_export["ok"]), "export.dir_ok")
	_check(str(dir_export["file"]) == _export_dir.path_join("bug_bundle.tsv"), "export.dir_target")

	var keep := _export_dir.path_join("keep.tsv")
	_check(bool(BugBundle.export_bundle(keep, en, plan)["ok"]), "bounds.keep_ok")
	var keep_before := FileAccess.get_file_as_string(keep)
	var row_refusal: Dictionary = BugBundle.export_bundle(keep, en, plan, 1, 0)
	_check(not bool(row_refusal["ok"]), "bounds.row_refused")
	_check(str(row_refusal["status"]) == "too_large", "bounds.row_status")
	_check(str(row_refusal["error"]) == "too_large", "bounds.row_error")
	_check(str(row_refusal["message"]).length() <= STATUS_LIMIT, "bounds.row_message")
	_check(FileAccess.get_file_as_string(keep) == keep_before, "bounds.row_preserved")
	var byte_refusal: Dictionary = BugBundle.export_bundle(keep, en, plan, 0, 32)
	_check(not bool(byte_refusal["ok"]), "bounds.byte_refused")
	_check(str(byte_refusal["status"]) == "too_large", "bounds.byte_status")
	_check(FileAccess.get_file_as_string(keep) == keep_before, "bounds.byte_preserved")
	var fresh := _export_dir.path_join("never.tsv")
	var fresh_refusal: Dictionary = BugBundle.export_bundle(fresh, en, plan, 1, 0)
	_check(not bool(fresh_refusal["ok"]), "bounds.fresh_refused")
	_check(not FileAccess.file_exists(fresh), "bounds.fresh_no_file")

	var blocker := _export_dir.path_join("blocker")
	_write_text(blocker, "x")
	var io_refusal: Dictionary = BugBundle.export_bundle(blocker.path_join("child.tsv"), en, plan)
	_check(not bool(io_refusal["ok"]), "io.refused")
	_check(str(io_refusal["status"]) == "failed", "io.status")
	_check(str(io_refusal["error"]) in ["mkdir_failed", "open_failed"], "io.error")
	_check(str(io_refusal["message"]).length() <= STATUS_LIMIT, "io.message")
	var empty_export: Dictionary = BugBundle.export_bundle(
		_export_dir.path_join("empty.tsv"), en, {}
	)
	_check(str(empty_export["status"]) == "empty", "export.empty_status")
	_check(not FileAccess.file_exists(_export_dir.path_join("empty.tsv")), "export.empty_no_file")
	return true


func _i18n_contract() -> bool:
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	var keys_ok := true
	for key in EXPORT_KEYS:
		var en_text := en.t(str(key))
		var de_text := de.t(str(key))
		keys_ok = keys_ok and not en_text.is_empty() and not de_text.is_empty()
		keys_ok = keys_ok and not en_text.begins_with("!") and not de_text.begins_with("!")
	_check(keys_ok, "i18n.keys")
	var columns := BugBundle.export_columns(en)
	var columns_de := BugBundle.export_columns(de)
	_check(columns.size() == 6, "i18n.columns_count")
	var unique := {}
	for column in columns:
		unique[str(column)] = true
	_check(unique.size() == columns.size(), "i18n.columns_unique")
	var differs := false
	for index in columns.size():
		differs = differs or str(columns[index]) != str(columns_de[index])
	_check(differs, "i18n.de_differs")

	var plan := _plan(_save_path, "always", true, true)
	var rows := BugBundle.export_rows(en, plan)
	var rows_de := BugBundle.export_rows(de, plan)
	var no_raw := true
	var bounded := true
	var cell_differs := false
	for index in rows.size():
		for column in 6:
			var en_text := _row(rows, index, column)
			var de_text := _row(rows_de, index, column)
			no_raw = no_raw and not en_text.begins_with("!") and not de_text.begins_with("!")
			bounded = bounded and _pseudo(en_text).length() <= NAME_LIMIT
			bounded = bounded and _pseudo(de_text).length() <= NAME_LIMIT
			cell_differs = cell_differs or en_text != de_text
	_check(no_raw, "i18n.no_raw_keys")
	_check(bounded, "i18n.cells_bounded")
	_check(cell_differs, "i18n.cells_de_differ")
	for message in [
		en.t("base.ui.pause.report.export.summary", {"rows": "4", "included": "4", "skipped": "0"}),
		en.t("base.ui.pause.report.export.copied", {"rows": "4"}),
		en.t("base.ui.pause.report.export.exported", {"rows": "4", "file": "bug_bundle.tsv"}),
	]:
		_check(_pseudo(str(message)).length() <= STATUS_LIMIT, "i18n.status_bounded")
	# Without an i18n object the model falls back to English, never raw keys.
	var fallback_rows := BugBundle.export_rows(null, plan)
	_check(_row(fallback_rows, 0, COL_FILE) == "manifest.json", "i18n.fallback")
	return true


func _readonly_contract() -> bool:
	var en := WorldI18n.new("en")
	var plan := _plan(_save_path, "always", true, true)
	var plan_before := JSON.stringify(plan, "", true)
	var save_before := FileAccess.get_file_as_string(_save_path)
	var writer := BugBundle.new()
	writer.reports_root = _root_dir.path_join("readonly_bundle")
	var written: Dictionary = writer.write({
		"context": _context(_save_path),
		"mode": "always",
		"include_save_logs": true,
		"timestamp": STAMP,
	})
	var bundle_dir := str(written.get("path", ""))
	var manifest_before := FileAccess.get_file_as_string(bundle_dir.path_join("manifest.json"))
	var _ignored_copy = BugBundle.copy_bundle(en, plan, Callable(self, "_record_clipboard"))
	var _ignored_export = BugBundle.export_bundle(
		_export_dir.path_join("readonly.tsv"), en, plan
	)
	_check(JSON.stringify(plan, "", true) == plan_before, "readonly.plan_unchanged")
	_check(FileAccess.get_file_as_string(_save_path) == save_before, "readonly.save_unchanged")
	_check(
		FileAccess.get_file_as_string(bundle_dir.path_join("manifest.json")) == manifest_before,
		"readonly.bundle_unchanged"
	)
	return true


## The real pause modal: Copy/Export join the ring, the pad activates Copy,
## focus never changes the modeled text, and a toggle does.
func _dialog_contract() -> bool:
	var i18n := WorldI18n.new()
	i18n.set_locale("en")
	var menu = PauseMenuScene.instantiate()
	root.add_child(menu)
	await process_frame
	await process_frame
	menu.configure(
		i18n,
		Callable(),
		"res://main_menu.tscn",
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		null,
		Callable(),
		Callable(self, "_ui_report_context")
	)
	var ui_root := _root_dir.path_join("ui")
	menu.set_settings_path(_settings_ask)
	menu.set_reports_root(ui_root)
	menu.set_clipboard_writer(Callable(self, "_record_clipboard"))
	menu.open()
	var reached := false
	for _step in 40:
		if menu.focused_id() == "report":
			reached = true
			break
		menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	_check(reached, "dialog.report_row")
	_check(menu.handle_joy_button(JOY_BUTTON_A) and menu.report_open(), "dialog.open")
	_check(menu.report_focus_order() == [
		"report_screenshot", "report_consent", "report_copy", "report_export",
		"report_write", "report_cancel",
	], "dialog.ring")
	_check(menu.focused_id() == "report_cancel", "dialog.default_cancel")

	# Pad: Up → Write, Up → Export, Up → Copy; A copies; Down changes focus only.
	menu.handle_joy_button(JOY_BUTTON_DPAD_UP)
	menu.handle_joy_button(JOY_BUTTON_DPAD_UP)
	_check(menu.focused_id() == "report_export", "dialog.export_focus")
	menu.handle_joy_button(JOY_BUTTON_DPAD_UP)
	_check(menu.focused_id() == "report_copy", "dialog.copy_focus")
	var before: Dictionary = menu.report_export_snapshot()
	_check(menu.handle_joy_button(JOY_BUTTON_A), "dialog.copy_press")
	var after: Dictionary = menu.report_export_snapshot()
	_check(str(after["copy"].get("text", "")) == str(before["text"]), "dialog.copy_text")
	_check(
		not _clipboard.is_empty() and _clipboard[_clipboard.size() - 1] == str(before["text"]),
		"dialog.copy_recorded"
	)
	menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	_check(
		str(menu.report_export_snapshot()["text"]) == str(before["text"]),
		"dialog.focus_independent"
	)

	var ui_target := _export_dir.path_join("ui.tsv")
	var ui_export: Dictionary = menu.export_report_tsv(ui_target)
	_check(bool(ui_export.get("ok", false)), "dialog.export_ok")
	_check(FileAccess.file_exists(ui_target), "dialog.export_file")
	_check(
		FileAccess.get_file_as_string(ui_target) == str(before["text"]),
		"dialog.export_content"
	)
	menu.set_report_option("report_screenshot", true)
	_check(
		str(menu.report_export_snapshot()["text"]) != str(before["text"]),
		"dialog.toggle_changes_text"
	)
	menu.set_report_option("report_screenshot", false)

	var a11y: Dictionary = menu.report_a11y()
	for key in ["copy", "export"]:
		var entry: Dictionary = a11y.get(key, {})
		var name_text := str(entry.get("name", ""))
		var desc_text := str(entry.get("description", ""))
		_check(not name_text.is_empty(), "dialog.a11y_name_" + key)
		_check(
			not desc_text.is_empty() and desc_text.length() <= A11Y_LIMIT,
			"dialog.a11y_desc_" + key
		)

	# EN → DE relabels the Copy/Export buttons.
	var en_copy := str(a11y.get("copy", {}).get("name", ""))
	menu.open_report()
	i18n.set_locale("de")
	menu.configure(
		i18n,
		Callable(),
		"res://main_menu.tscn",
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		null,
		Callable(),
		Callable(self, "_ui_report_context")
	)
	var de_a11y: Dictionary = menu.report_a11y()
	var de_copy_entry: Dictionary = de_a11y.get("copy", {})
	var de_copy := str(de_copy_entry.get("name", ""))
	_check(not de_copy.is_empty() and de_copy != en_copy, "dialog.locale_relabel")
	i18n.set_locale("en")

	# Off hides the consent row but keeps Copy/Export.
	menu.set_settings_path(_settings_off)
	menu.configure(
		i18n,
		Callable(),
		"res://main_menu.tscn",
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		null,
		Callable(),
		Callable(self, "_ui_report_context")
	)
	_check(menu.report_focus_order() == [
		"report_screenshot", "report_copy", "report_export",
		"report_write", "report_cancel",
	], "dialog.off_ring")
	menu.handle_key(KEY_ESCAPE)
	_check(not menu.report_open(), "dialog.close")
	menu.resume()
	menu.queue_free()
	await process_frame

	_remove_tree(ui_root)
	return true


func _ui_report_context() -> Dictionary:
	return {
		"tick": 11,
		"day": 2,
		"save_path": _save_path,
		"profile": "sandbox",
		"log_path": _log_path,
	}


# --- helpers ---------------------------------------------------------------

func _record_clipboard(text: String) -> bool:
	_clipboard.append(text)
	return _clipboard_accept


func _pseudo(text: String) -> String:
	var expanded := ""
	for index in text.length():
		var character := text.substr(index, 1)
		expanded += PSEUDO.get(character, character)
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	while expanded.length() < target:
		expanded += "·"
	return "«" + expanded + "»"


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_failures.append("write_fixture:" + path)
		return
	file.store_string(text)
	file.close()


func _file_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	var size := file.get_length()
	file.close()
	return size


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for name in dir.get_files():
		DirAccess.remove_absolute(path.path_join(name))
	for name in dir.get_directories():
		_remove_tree(path.path_join(name))
	DirAccess.remove_absolute(path)
