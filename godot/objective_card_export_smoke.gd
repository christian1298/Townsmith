extends Node

## Headless contract for the first-steps objective card Copy / Export TSV
## actions (docs/86).
##
## Prints:
##   OBJECTIVE_CARD_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##   OBJECTIVE_CARD_EXPORT_SMOKE status=ok

const ObjectiveCardScene = preload("res://objective_card.tscn")
const EditorI18n = preload("res://editor_i18n.gd")

const EXPORT_DIR := "user://objective_card_export_smoke"
const FAILURE_DIR := "user://objective_card_export_smoke_fail"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 160
const STATUS_LIMIT := 160
const LIVE_LIMIT := 120

const COL_ORDER := 0
const COL_ID := 1
const COL_TITLE := 2
const COL_DESCRIPTION := 3
const COL_STATE := 4
const COL_COMPLETED := 5
const COL_REVEALED := 6
const COL_CURRENT := 7
const COL_TARGET := 8
const COL_HINT := 9
const COL_MISSING := 10
const COL_REASON := 11
const COL_COUNT := 12

const EN_COLUMNS := "Order\tID\tTitle\tDescription\tState\tCompleted\tRevealed\tCurrent\tTarget\tHint\tMissing\tReason"
const DE_COLUMNS := "Reihenfolge\tID\tTitel\tBeschreibung\tStatus\tAbgeschlossen\tAngezeigt\tAktuell\tZiel\tHinweis\tFehlend\tGrund"
const PSEUDO := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _clipboard_capture: Array = []


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _record_clipboard(text: String) -> bool:
	_clipboard_capture.append(text)
	return true


func _refuse_clipboard(_text: String) -> bool:
	return false


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _remove_tree(path: String) -> void:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	var dir := DirAccess.open(abs_path)
	if dir == null:
		if FileAccess.file_exists(abs_path):
			DirAccess.remove_absolute(abs_path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := abs_path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _pseudo_text(text: String) -> String:
	var body := ""
	var i := 0
	while i < text.length():
		var ch := text.substr(i, 1)
		if ch == "{":
			var end := text.find("}", i)
			if end >= 0:
				body += text.substr(i, end - i + 1)
				i = end + 1
				continue
		body += str(PSEUDO.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _en_expected_zero() -> String:
	return "\n".join(PackedStringArray([
		"# First steps — 3 objectives · 0/3 done",
		"# Rows: 3 · Missing: 0",
		EN_COLUMNS,
		"1\tplaced\tPlace a blueprint\tStep 1 of 3: Place a blueprint. Not done.\tNot done\tNo\tYes\t0\t1\tThree steps to a living town.\tNo\t",
		"2\tbuilt\tBuild it\tStep 2 of 3: Build it. Not done.\tNot done\tNo\tYes\t0\t1\tThree steps to a living town.\tNo\t",
		"3\tmoved_in\tMove a resident in\tStep 3 of 3: Move a resident in. Not done.\tNot done\tNo\tYes\t0\t1\tThree steps to a living town.\tNo\t",
	])) + "\n"


func _en_expected_two_done() -> String:
	return "\n".join(PackedStringArray([
		"# First steps — 3 objectives · 2/3 done",
		"# Rows: 3 · Missing: 0",
		EN_COLUMNS,
		"1\tplaced\tPlace a blueprint\tStep 1 of 3: Place a blueprint. Done.\tDone\tYes\tYes\t1\t1\tThree steps to a living town.\tNo\t",
		"2\tbuilt\tBuild it\tStep 2 of 3: Build it. Done.\tDone\tYes\tYes\t1\t1\tThree steps to a living town.\tNo\t",
		"3\tmoved_in\tMove a resident in\tStep 3 of 3: Move a resident in. Not done.\tNot done\tNo\tYes\t0\t1\tThree steps to a living town.\tNo\t",
	])) + "\n"


func _de_expected_one_done() -> String:
	return "\n".join(PackedStringArray([
		"# Erste Schritte — 3 Ziele · 1/3 erledigt",
		"# Zeilen: 3 · Fehlend: 0",
		DE_COLUMNS,
		"1\tplaced\tEinen Bauplan platzieren\tSchritt 1 von 3: Einen Bauplan platzieren. Erledigt.\tErledigt\tJa\tJa\t1\t1\tDrei Schritte zu einer lebendigen Stadt.\tNein\t",
		"2\tbuilt\tBauen\tSchritt 2 von 3: Bauen. Offen.\tOffen\tNein\tJa\t0\t1\tDrei Schritte zu einer lebendigen Stadt.\tNein\t",
		"3\tmoved_in\tEinen Bewohner einziehen lassen\tSchritt 3 von 3: Einen Bewohner einziehen lassen. Offen.\tOffen\tNein\tJa\t0\t1\tDrei Schritte zu einer lebendigen Stadt.\tNein\t",
	])) + "\n"


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = EditorI18n.new("en")
	_remove_tree(EXPORT_DIR)
	_remove_tree(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(EXPORT_DIR))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(FAILURE_DIR))

	var host := Control.new()
	host.name = "ObjectiveCardHost"
	add_child(host)
	var card = ObjectiveCardScene.instantiate()
	card.name = "ObjectiveCardExportSmoke"
	host.add_child(card)
	await get_tree().process_frame
	card.reset()
	card.configure(i18n)
	card.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(card.export_path())

	# --- defaults and bare/closed refusals -----------------------------------
	export_ok = _check(
		card.export_filename() == "objective_card.tsv"
			and card.export_path() == EXPORT_DIR.path_join("objective_card.tsv")
			and card.export_limits().get("rows", -1) == 1024
			and card.export_limits().get("bytes", -1) == 1048576
			and card.export_columns().size() == COL_COUNT
			and card.copy_button() != null and card.export_button() != null
			and card.copy_button().focus_mode == Control.FOCUS_ALL
			and card.export_button().focus_mode == Control.FOCUS_ALL
			and not card.status_visible(),
		"path.defaults") and export_ok
	var empty_card = ObjectiveCardScene.instantiate()
	var empty_copy: Dictionary = empty_card.copy_objectives()
	var empty_export: Dictionary = empty_card.export_objectives()
	empty_ok = _check(
		empty_card.export_rows().is_empty() and empty_card.export_text().is_empty()
			and not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and not FileAccess.file_exists(export_abs),
		"empty.unready") and empty_ok
	empty_card.free()
	var closed_copy: Dictionary = card.copy_objectives()
	var closed_copy_status: String = card.status_text()
	var closed_export: Dictionary = card.export_objectives()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "unavailable"
			and str(closed_copy.get("reason", "")) == "closed"
			and closed_copy_status == "Objectives card closed; nothing to copy."
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "unavailable"
			and str(closed_export.get("error", "")) == "closed"
			and card.status_text() == "Objectives card closed; nothing to export."
			and not FileAccess.file_exists(export_abs),
		"empty.closed_refusal") and empty_ok

	# --- open, full modeled rows, deterministic order -------------------------
	focus_ok = _check(card.open() and card.is_open() and card.dismiss_focused(),
		"ui.open") and focus_ok
	await get_tree().process_frame
	full_ok = _check(card.export_text() == _en_expected_zero(),
		"full.exact_zero_en") and full_ok
	var rows: Array = card.export_rows()
	full_ok = _check(rows.size() == 3, "full.rows") and full_ok
	for raw in rows:
		full_ok = _check((raw as Array).size() == COL_COUNT, "full.row_width") and full_ok
	full_ok = _check(
		str((rows[0] as Array)[COL_ORDER]) == "1"
			and str((rows[2] as Array)[COL_ORDER]) == "3"
			and str((rows[0] as Array)[COL_ID]) == "placed"
			and str((rows[1] as Array)[COL_ID]) == "built"
			and str((rows[2] as Array)[COL_ID]) == "moved_in"
			and str((rows[0] as Array)[COL_REVEALED]) == "Yes"
			and str((rows[0] as Array)[COL_TARGET]) == "1"
			and str((rows[0] as Array)[COL_CURRENT]) == "0",
		"full.ids_order") and full_ok
	card.set_state({"placed": true, "built": true})
	full_ok = _check(card.export_text() == _en_expected_two_done(),
		"full.exact_two_done_en") and full_ok
	# Insertion order never changes the row order.
	var ordered_a = ObjectiveCardScene.instantiate()
	host.add_child(ordered_a)
	await get_tree().process_frame
	ordered_a.configure(i18n)
	ordered_a.reset()
	ordered_a.set_state({"placed": true, "moved_in": true})
	var text_a: String = ordered_a.export_text()
	ordered_a.reset()
	ordered_a.set_state({"moved_in": true, "placed": true})
	full_ok = _check(
		ordered_a.export_text() == text_a
			and str((ordered_a.export_rows()[0] as Array)[COL_ID]) == "placed",
		"full.state_order") and full_ok
	ordered_a.queue_free()
	await get_tree().process_frame
	# Reveal/minimise state never changes the exported model.
	var stable_text: String = card.export_text()
	card.set_minimized(true)
	full_ok = _check(
		card.export_rows().size() == 3 and card.export_text() == stable_text,
		"full.minimized_rows") and full_ok
	card.set_minimized(false)

	# --- TSV escaping --------------------------------------------------------
	escape_ok = _check(
		card.escape_tsv("plain") == "plain"
			and card.escape_tsv("a\tb") == "\"a\tb\""
			and card.escape_tsv("q\"r") == "\"q\"\"r\""
			and card.escape_tsv("back\\slash") == "\"back\\\\slash\""
			and card.format_tsv(
				["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z"]])
				== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz",
		"escape.tsv") and escape_ok
	var tricky_title := "Tricky \"Tab\"\tTitle\nLine\rEnd\\Slash"
	i18n.set_override_table({"base.editor.objectives.row.place": tricky_title})
	escape_ok = _check(
		str((card.export_rows()[0] as Array)[COL_TITLE]) == tricky_title
			and card.export_text().contains(
				"\t" + card.escape_tsv(tricky_title) + "\t")
			and card.export_text().contains("\"Tricky \"\"Tab\"\"\tTitle\nLine\rEnd\\\\Slash\"")
			and card.export_rows().size() == 3,
		"escape.exported_field") and escape_ok
	i18n.set_override_table({})

	# --- absent fields: `—` + explicit Missing reasons ------------------------
	i18n.set_override_table({
		"base.editor.objectives.row.place": "",
		"base.editor.objectives.intro": "",
	})
	var missing_rows: Array = card.export_rows()
	absent_ok = _check(
		missing_rows.size() == 3
			and str((missing_rows[0] as Array)[COL_TITLE]) == "—"
			and str((missing_rows[0] as Array)[COL_DESCRIPTION]) == "—"
			and str((missing_rows[0] as Array)[COL_HINT]) == "—"
			and str((missing_rows[0] as Array)[COL_MISSING]) == "Yes"
			and str((missing_rows[0] as Array)[COL_REASON]).contains("Title unavailable.")
			and str((missing_rows[0] as Array)[COL_REASON]).contains("Description unavailable.")
			and str((missing_rows[0] as Array)[COL_REASON]).contains("Hint unavailable.")
			and not card.export_text().contains("!base.editor."),
		"absent.reasons") and absent_ok
	i18n.set_override_table({})

	# --- copy: headless fallback + injected clipboard seam --------------------
	var clean_text: String = card.export_text()
	var copied: Dictionary = card.copy_objectives()
	copy_ok = _check(
		bool(copied.get("ok", false))
			and str(copied.get("status", "")) == "unavailable"
			and str(copied.get("reason", "")) == "headless"
			and not bool(copied.get("clipboard", true))
			and not bool(copied.get("written", true))
			and int(copied.get("rows", -1)) == 3
			and str(copied.get("text", "")) == clean_text
			and card.last_copied_text() == clean_text
			and card.last_copy_result() == copied
			and card.status_text() == "Clipboard unavailable; 3 objective rows recorded."
			and card.status_visible()
			and card.status_text().length() <= STATUS_LIMIT
			and card.last_announcement_kind() == "copy"
			and card.last_announcement() == card.status_text()
			and card.last_announcement().length() <= LIVE_LIMIT
			and not FileAccess.file_exists(export_abs),
		"copy.headless_record") and copy_ok
	_clipboard_capture.clear()
	card.set_clipboard_writer(Callable(self, "_record_clipboard"))
	var seam_copy: Dictionary = card.copy_objectives()
	copy_ok = _check(
		bool(seam_copy.get("ok", false))
			and str(seam_copy.get("status", "")) == "copied"
			and bool(seam_copy.get("clipboard", false))
			and bool(seam_copy.get("written", false))
			and _clipboard_capture.size() == 1
			and str(_clipboard_capture[0]) == clean_text
			and card.status_text() == "Copied 3 objective rows."
			and card.last_announcement_kind() == "copy"
			and not FileAccess.file_exists(export_abs),
		"copy.injected_clipboard") and copy_ok
	card.set_clipboard_writer(Callable(self, "_refuse_clipboard"))
	var refused_copy: Dictionary = card.copy_objectives()
	copy_ok = _check(
		str(refused_copy.get("status", "")) == "unavailable"
			and str(refused_copy.get("reason", "")) == "seam_refused",
		"copy.seam_refused") and copy_ok
	card.clear_clipboard_writer()

	# --- export: atomic overwrite, refusals, bounds ---------------------------
	var exported: Dictionary = card.export_objectives()
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 3
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == clean_text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == clean_text
			and card.last_export_path() == export_abs
			and card.last_exported_text() == clean_text
			and card.last_export_result() == exported
			and card.status_text() == "Exported 3 objective rows to objective_card.tsv."
			and card.last_announcement_kind() == "export",
		"export.result") and export_ok
	export_ok = _check(
		FileAccess.file_exists(export_abs)
			and FileAccess.get_file_as_string(export_abs) == clean_text
			and not FileAccess.file_exists(export_abs + ".tmp")
			and clean_text.ends_with("\n")
			and not clean_text.ends_with("\n\n")
			and clean_text.begins_with("# "),
		"export.file_atomic") and export_ok
	_write_text(export_abs, "OLD\n")
	var overwritten: Dictionary = card.export_objectives()
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == clean_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite") and export_ok
	var dir_target: Dictionary = card.export_objectives(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("objective_card.tsv")
			and FileAccess.get_file_as_string(export_abs) == clean_text,
		"export.dir_target") and export_ok
	var dir_block := ProjectSettings.globalize_path(FAILURE_DIR).path_join("dir_block")
	DirAccess.make_dir_recursive_absolute(dir_block.path_join("objective_card.tsv").path_join("objective_card.tsv"))
	var dir_refused: Dictionary = card.export_objectives(
		dir_block.path_join("objective_card.tsv"))
	export_ok = _check(
		not bool(dir_refused.get("ok", true))
			and str(dir_refused.get("status", "")) == "failed"
			and str(dir_refused.get("error", "")) == "target_is_directory"
			and DirAccess.dir_exists_absolute(
				dir_block.path_join("objective_card.tsv").path_join("objective_card.tsv"))
			and FileAccess.get_file_as_string(export_abs) == clean_text,
		"export.directory_refused") and export_ok
	var blocker := ProjectSettings.globalize_path(FAILURE_DIR).path_join("blocker")
	_write_text(blocker, "sentinel")
	var blocked: Dictionary = card.export_objectives(
		blocker.path_join("objective_card.tsv"))
	export_ok = _check(
		not bool(blocked.get("ok", true))
			and str(blocked.get("status", "")) == "failed"
			and str(blocked.get("error", "")) in ["mkdir_failed", "open_failed"]
			and card.status_text().begins_with("Export failed:")
			and card.status_text().length() <= STATUS_LIMIT
			and FileAccess.get_file_as_string(blocker) == "sentinel"
			and not FileAccess.file_exists(blocker.path_join("objective_card.tsv"))
			and FileAccess.get_file_as_string(export_abs) == clean_text,
		"export.failure_no_clobber") and export_ok
	var file_before_bounds := FileAccess.get_file_as_string(export_abs)
	card.set_export_bounds(1, 0)
	var row_bounded: Dictionary = card.export_objectives()
	card.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = card.export_objectives()
	card.set_export_bounds(0, 0)
	bounds_ok = _check(
		not bool(row_bounded.get("ok", true))
			and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "rows_cap"
			and card.status_text() == "Objective data too large to export."
			and not bool(byte_bounded.get("ok", true))
			and str(byte_bounded.get("status", "")) == "too_large"
			and str(byte_bounded.get("error", "")) == "bytes_cap"
			and card.export_limits().get("rows", -1) == 1024
			and card.export_limits().get("bytes", -1) == 1048576
			and FileAccess.get_file_as_string(export_abs) == file_before_bounds,
		"bounds.refusal_untouched") and bounds_ok
	card.set_export_dir("")
	var default_export: Dictionary = card.export_objectives()
	var default_abs := ProjectSettings.globalize_path("user://exports/objective_card.tsv")
	export_ok = _check(
		bool(default_export.get("ok", false))
			and str(default_export.get("path", "")) == default_abs
			and FileAccess.get_file_as_string(default_abs) == clean_text,
		"export.default_path") and export_ok
	if FileAccess.file_exists(default_abs):
		DirAccess.remove_absolute(default_abs)
	card.set_export_dir(EXPORT_DIR)

	# --- focus / keyboard / pad / click --------------------------------------
	focus_ok = _check(card.action_focus_ring_ok(), "focus.ring") and focus_ok
	focus_ok = _check(card.dismiss_focused(), "focus.open_dismiss") and focus_ok
	pad_ok = _check(card.handle_action("ui_right") and card.minimize_focused(),
		"pad.right_minimize") and pad_ok
	pad_ok = _check(card.handle_action("ui_right") and card.focused_action() == "copy",
		"pad.right_copy") and pad_ok
	pad_ok = _check(card.handle_action("ui_right") and card.focused_action() == "export",
		"pad.right_export") and pad_ok
	pad_ok = _check(card.handle_action("ui_right") and card.focused_action() == "dismiss",
		"pad.right_wrap") and pad_ok
	pad_ok = _check(card.handle_action("ui_left") and card.focused_action() == "export",
		"pad.left_export") and pad_ok
	focus_ok = _check(card.handle_key(KEY_TAB, true) and card.focused_action() == "copy",
		"focus.shift_tab") and focus_ok
	focus_ok = _check(card.handle_key(KEY_TAB) and card.focused_action() == "export",
		"focus.tab_forward") and focus_ok
	focus_ok = _check(card.handle_key(KEY_TAB) and card.focused_action() == "dismiss",
		"focus.tab_dismiss") and focus_ok
	focus_ok = _check(card.handle_key(KEY_TAB) and card.focused_action() == "minimize",
		"focus.tab_wrap") and focus_ok
	focus_ok = _check(card.focus_copy() and card.focused_action() == "copy",
		"focus.copy") and focus_ok
	var copy_before: int = card.copy_requests()
	focus_ok = _check(card.handle_key(KEY_ENTER) and card.copy_requests() == copy_before + 1,
		"focus.enter_copy") and focus_ok
	card.focus_export()
	var export_before: int = card.export_requests()
	pad_ok = _check(card.handle_key(KEY_SPACE) and card.export_requests() == export_before + 1,
		"focus.space_export") and pad_ok
	export_before = card.export_requests()
	pad_ok = _check(card.handle_action("ui_accept") and card.export_requests() == export_before + 1,
		"pad.accept_export") and pad_ok
	copy_before = card.copy_requests()
	card.copy_button().pressed.emit()
	focus_ok = _check(card.copy_requests() == copy_before + 1,
		"focus.click_copy") and focus_ok
	var snap: Dictionary = card.accessibility_snapshot()
	focus_ok = _check(
		str(snap.get("copy", "")).is_empty() == false
			and str(snap.get("export", "")).is_empty() == false
			and str((snap.get("copy", {}) as Dictionary).get("name", "")) == "Copy"
			and str((snap.get("export", {}) as Dictionary).get("name", "")) == "Export TSV"
			and str((snap.get("copy", {}) as Dictionary).get("description", "")).length() <= A11Y_DESC_LIMIT
			and str((snap.get("export", {}) as Dictionary).get("description", "")).length() <= A11Y_DESC_LIMIT
			and str((snap.get("status", {}) as Dictionary).get("name", "")).length() <= A11Y_NAME_LIMIT
			and int((snap.get("status", {}) as Dictionary).get("live", 0)) == 1,
		"focus.a11y_snapshot") and focus_ok

	# --- EN / DE and pseudo-expanded bounds ----------------------------------
	var de_card = ObjectiveCardScene.instantiate()
	host.add_child(de_card)
	await get_tree().process_frame
	de_card.configure(i18n)
	de_card.reset()
	de_card.set_state({"placed": true})
	de_card.open()
	i18n.set_locale("de")
	de_card.configure(i18n)
	i18n_ok = _check(
		de_card.copy_button().text == "Kopieren"
			and de_card.export_button().text == "TSV exportieren"
			and de_card.export_text() == _de_expected_one_done()
			and de_card.export_columns()[0] == "Reihenfolge",
		"i18n.de_export") and i18n_ok
	var de_copy: Dictionary = de_card.copy_objectives()
	i18n_ok = _check(
		str(de_copy.get("status", "")) == "unavailable"
			and de_card.status_text() == "Zwischenablage nicht verfügbar; 3 Zielzeilen gespeichert."
			and de_card.status_text().length() <= STATUS_LIMIT
			and de_card.last_announcement().length() <= LIVE_LIMIT
			and not de_card.status_text().contains("!base.editor."),
		"i18n.de_status") and i18n_ok
	i18n.set_locale("en")
	de_card.configure(i18n)

	var pseudo_table := {}
	var en_rows: Dictionary = EditorI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.editor.objectives"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	card.configure(i18n)
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = card.accessibility_snapshot()
	var pseudo_copy: Dictionary = card.copy_objectives()
	var pseudo_status: String = card.status_text()
	var pseudo_export: Dictionary = card.export_objectives()
	i18n_ok = _check(
		card.copy_button().text.contains("«") and card.export_button().text.contains("«")
			and card.copy_button().text.length() <= A11Y_NAME_LIMIT
			and card.export_button().text.length() <= A11Y_NAME_LIMIT
			and pseudo_status.length() <= STATUS_LIMIT
			and card.last_announcement().length() <= LIVE_LIMIT
			and str((pseudo_snapshot.get("copy", {}) as Dictionary).get("name", "")).length() <= A11Y_NAME_LIMIT
			and str((pseudo_snapshot.get("copy", {}) as Dictionary).get("description", "")).length() <= A11Y_DESC_LIMIT
			and str((pseudo_snapshot.get("export", {}) as Dictionary).get("name", "")).length() <= A11Y_NAME_LIMIT
			and str((pseudo_snapshot.get("export", {}) as Dictionary).get("description", "")).length() <= A11Y_DESC_LIMIT
			and str((pseudo_snapshot.get("status", {}) as Dictionary).get("name", "")).length() <= A11Y_NAME_LIMIT
			and str((pseudo_snapshot.get("status", {}) as Dictionary).get("description", "")).length() <= A11Y_DESC_LIMIT
			and not pseudo_status.contains("!base.editor."),
		"i18n.pseudo_bounds") and i18n_ok
	i18n_ok = _check(
		bool(pseudo_copy.get("ok", false)) and bool(pseudo_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == card.export_text(),
		"i18n.pseudo_export") and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	card.configure(i18n)
	de_card.configure(i18n)
	await get_tree().process_frame

	# --- read-only: copy/export never mutate progress or the profile file ----
	var config_abs := ProjectSettings.globalize_path(card._config_path())
	var config_before := (
		FileAccess.get_file_as_string(config_abs)
		if FileAccess.file_exists(config_abs) else "")
	var state_before: Dictionary = card.get_state()
	var completed_before: Array = card.get_completed()
	var copied_readonly: Dictionary = card.copy_objectives()
	var exported_readonly: Dictionary = card.export_objectives()
	var config_after := (
		FileAccess.get_file_as_string(config_abs)
		if FileAccess.file_exists(config_abs) else "")
	readonly_ok = _check(
		bool(copied_readonly.get("ok", false))
			and bool(exported_readonly.get("ok", false))
			and config_before == config_after
			and card.get_state() == state_before
			and card.get_completed() == completed_before
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"readonly.model_and_profile") and readonly_ok

	card.queue_free()
	de_card.queue_free()
	host.queue_free()
	await get_tree().process_frame
	_remove_tree(EXPORT_DIR)
	_remove_tree(FAILURE_DIR)
	if FileAccess.file_exists(default_abs):
		DirAccess.remove_absolute(default_abs)

	var all_ok := _failures.is_empty() and copy_ok and export_ok and full_ok \
		and escape_ok and absent_ok and empty_ok and bounds_ok and focus_ok \
		and pad_ok and i18n_ok and readonly_ok
	if all_ok:
		print(
			"OBJECTIVE_CARD_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		print("OBJECTIVE_CARD_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	_report()


func _report() -> void:
	for failure in _failures:
		printerr("OBJECTIVE_CARD_EXPORT_FAIL %s" % failure)
	push_error("Objective card export smoke failed: " + ", ".join(_failures))
	print("OBJECTIVE_CARD_EXPORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	print("OBJECTIVE_CARD_EXPORT_SMOKE status=error")
	get_tree().quit(1)
