extends Control

## Headless contract for the read-only server status panel **Copy TSV** /
## **Export TSV** actions (docs/05 §Server status panel).
##
## Covers:
##   - a focusable Copy TSV / Export TSV pair beside Copy snapshot, visible and
##     enabled only while a modeled server status exists;
##   - exact localized EN/DE header and rows over every modeled field in fixed
##     order, independent of injected dictionary order, selection, or scroll;
##   - `—` plus a localized Missing reason for absent fields, `None` otherwise;
##   - TSV escaping of tabs, newlines, carriage returns, and backslashes;
##   - the shared clipboard seam (headless recording, injected success/refusal);
##   - atomic `.tmp` + rename export, overwrite, directory/custom/default
##     targets, row/byte caps, and IO/empty refusals that touch no final file;
##   - focus/pad ring activation and EN/DE/pseudo bounded labels/status/a11y;
##   - read-only behavior: no status model, socket, or A11Y contract change.
##
## Prints:
##   SERVER_STATUS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const ServerStatusPanel = preload("res://server_status_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const EXPORT_TEST_DIR := "user://server_status_export_smoke"
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EXPORT_KEYS := [
	"base.ui.server_status.copy_tsv",
	"base.ui.server_status.copy_tsv_a11y_name",
	"base.ui.server_status.copy_tsv_desc",
	"base.ui.server_status.export_tsv",
	"base.ui.server_status.export_a11y_name",
	"base.ui.server_status.export_desc",
	"base.ui.server_status.export.column.field",
	"base.ui.server_status.export.column.value",
	"base.ui.server_status.export.column.missing",
	"base.ui.server_status.export.none",
	"base.ui.server_status.export.missing",
	"base.ui.server_status.tsv_copied",
	"base.ui.server_status.tsv_clipboard_unavailable",
	"base.ui.server_status.exported",
	"base.ui.server_status.export_hidden",
	"base.ui.server_status.export_oversize",
	"base.ui.server_status.export_failed",
]
const FULL_STATE := {
	"tick": 42,
	"population": 1234,
	"balance": -1234,
	"roads": 7,
	"buildings": 3,
	"settlements": 1,
	"placements": 5,
	"online": 2,
	"chat_seq": 9,
	"locks": 4,
	"lock_lease_ticks": 600,
	"retain_locks": true,
	"paused": true,
	"checksum": "0123456789abcdef",
}
const FULL_EN_ROWS := [
	"Tick\t42\tNone",
	"Population\t1,234\tNone",
	"Balance\t-1,234\tNone",
	"Roads\t7\tNone",
	"Buildings\t3\tNone",
	"Settlements\t1\tNone",
	"Placements\t5\tNone",
	"Online\t2\tNone",
	"Chat sequence\t9\tNone",
	"Locks\t4\tNone",
	"Lock lease\t600\tNone",
	"Retain locks\ton\tNone",
	"Time\tPaused\tNone",
	"Checksum\t0123456789abcdef\tNone",
]
const FULL_DE_ROWS := [
	"Tick\t42\tKeine",
	"Bevölkerung\t1.234\tKeine",
	"Kontostand\t-1.234\tKeine",
	"Straßen\t7\tKeine",
	"Gebäude\t3\tKeine",
	"Siedlungen\t1\tKeine",
	"Platzierungen\t5\tKeine",
	"Online\t2\tKeine",
	"Chat-Folge\t9\tKeine",
	"Sperren\t4\tKeine",
	"Sperrfrist\t600\tKeine",
	"Sperren behalten\tan\tKeine",
	"Zeit\tPausiert\tKeine",
	"Prüfsumme\t0123456789abcdef\tKeine",
]
const PARTIAL_STATE := {
	"tick": 7,
	"checksum": "fedcba9876543210",
}
const PARTIAL_EN_ROWS := [
	"Tick\t7\tNone",
	"Population\t—\tPopulation unavailable",
	"Balance\t—\tBalance unavailable",
	"Roads\t—\tRoads unavailable",
	"Buildings\t—\tBuildings unavailable",
	"Settlements\t—\tSettlements unavailable",
	"Placements\t—\tPlacements unavailable",
	"Online\t—\tOnline unavailable",
	"Chat sequence\t—\tChat sequence unavailable",
	"Locks\t—\tLocks unavailable",
	"Lock lease\t—\tLock lease unavailable",
	"Retain locks\t—\tRetain locks unavailable",
	"Time\t—\tTime unavailable",
	"Checksum\tfedcba9876543210\tNone",
]

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"copy": true,
	"export": true,
	"full": true,
	"order": true,
	"escape": true,
	"absent": true,
	"empty": true,
	"bounds": true,
	"focus": true,
	"pad": true,
	"i18n": true,
	"readonly": true,
}
var _panel
var _i18n
var _injected_calls := 0
var _injected_text := ""
var _injected_mode := "ok"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()
	_report()


func _check(group, condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
		if group is Array:
			for item in group:
				_groups[str(item)] = false
		else:
			_groups[str(group)] = false
	return condition


func _report() -> void:
	if not _failures.is_empty():
		printerr("SERVER_STATUS_EXPORT_FAIL " + ", ".join(_failures))
		print(
			"SERVER_STATUS_EXPORT status=failed checks=%d problem=%s"
			% [_checks, _failures[0]]
		)
		get_tree().quit(1)
		return
	print(
		(
			"SERVER_STATUS_EXPORT status=ok checks=%d copy=%d export=%d"
			+ " full=%d order=%d escape=%d absent=%d empty=%d bounds=%d"
			+ " focus=%d pad=%d i18n=%d readonly=%d"
		)
		% [
			_checks,
			int(_groups["copy"]),
			int(_groups["export"]),
			int(_groups["full"]),
			int(_groups["order"]),
			int(_groups["escape"]),
			int(_groups["absent"]),
			int(_groups["empty"]),
			int(_groups["bounds"]),
			int(_groups["focus"]),
			int(_groups["pad"]),
			int(_groups["i18n"]),
			int(_groups["readonly"]),
		]
	)
	print("SERVER_STATUS_EXPORT_SMOKE OK")
	get_tree().quit(0)


func _expected(header: String, rows: Array) -> String:
	return header + "\n" + "\n".join(PackedStringArray(rows)) + "\n"


func _run() -> void:
	_clean_export_dir()
	_i18n = WorldI18n.new("en")
	_panel = ServerStatusPanel.new()
	_panel.name = "ServerStatusExportPanel"
	_panel.set_manual_mode(true)
	_panel.configure(_i18n)
	add_child(_panel)
	_panel.set_export_dir(EXPORT_TEST_DIR)
	await get_tree().process_frame

	await _run_empty_and_full()
	await _run_copy_seam()
	await _run_export_paths()
	await _run_bounds_and_refusals()
	await _run_focus_and_pad()
	await _run_i18n_and_pseudo()
	await _run_readonly()
	_panel.set_export_dir("")
	_clean_export_dir()


func _clean_export_dir() -> void:
	for path in [EXPORT_TEST_DIR, "user://exports"]:
		var abs := ProjectSettings.globalize_path(path)
		if not DirAccess.dir_exists_absolute(abs):
			continue
		var dir := DirAccess.open(abs)
		if dir == null:
			continue
		for file in dir.get_files():
			dir.remove(file)
		for sub in dir.get_directories():
			var subdir := DirAccess.open(abs.path_join(sub))
			if subdir != null:
				for file in subdir.get_files():
					subdir.remove(file)
			DirAccess.remove_absolute(abs.path_join(sub))


func _run_empty_and_full() -> void:
	var empty_ok := true
	var full_ok := true
	var order_ok := true

	# --- initial absent state ---------------------------------------------
	empty_ok = _check(["empty"], _panel.export_text().is_empty(),
		"empty.initial_text") and empty_ok
	empty_ok = _check(["empty", "focus"],
		_panel.copy_tsv_button() != null and _panel.export_button() != null \
		and not _panel.copy_tsv_button().visible \
		and not _panel.export_button().visible \
		and _panel.copy_tsv_button().disabled \
		and _panel.export_button().disabled \
		and _panel.copy_tsv_button().focus_mode == Control.FOCUS_NONE \
		and _panel.export_button().focus_mode == Control.FOCUS_NONE \
		and not _panel.focus_copy_tsv() and not _panel.focus_export(),
		"empty.initial_buttons") and empty_ok
	var copy_req: int = _panel.copy_tsv_requests()
	var export_req: int = _panel.export_requests()
	var empty_copy: Dictionary = _panel.copy_tsv()
	empty_ok = _check(["empty", "copy"], not bool(empty_copy.get("ok", true)) \
		and str(empty_copy.get("status", "")) == "empty" \
		and str(empty_copy.get("reason", "")) == "empty" \
		and str(empty_copy.get("text", "x")).is_empty() \
		and int(empty_copy.get("rows", -1)) == 0 \
		and not bool(empty_copy.get("clipboard", true)) \
		and not bool(empty_copy.get("written", true)) \
		and _panel.copy_tsv_requests() == copy_req + 1 \
		and _injected_calls == 0,
		"empty.initial_copy") and empty_ok
	var empty_export: Dictionary = _panel.export_tsv()
	empty_ok = _check(["empty", "export"],
		not bool(empty_export.get("ok", true)) \
		and str(empty_export.get("status", "")) == "empty" \
		and str(empty_export.get("reason", "")) == "empty" \
		and not bool(empty_export.get("written", true)) \
		and _panel.export_requests() == export_req + 1 \
		and not FileAccess.file_exists(EXPORT_TEST_DIR + "/server_status.tsv"),
		"empty.initial_export") and empty_ok

	# --- full model --------------------------------------------------------
	_panel.inject_snapshot_state(FULL_STATE)
	await get_tree().process_frame
	var full_text := _expected("Field\tValue\tMissing", FULL_EN_ROWS)
	full_ok = _check(["full"], _panel.export_text() == full_text,
		"full.en_text") and full_ok
	full_ok = _check(["full"], _panel.export_rows().size() == 14 \
		and _panel.export_columns().size() == 3 \
		and _panel.export_text().ends_with("\n") \
		and _panel.export_text().split("\n").size() == 16 \
		and _panel.export_text().find("Tick\t42") \
			< _panel.export_text().find("Population\t1,234") \
		and _panel.export_text().find("Retain locks\ton") \
			< _panel.export_text().find("Time\tPaused") \
		and _panel.export_text().find("Time\tPaused") \
			< _panel.export_text().find("Checksum\t0123456789abcdef"),
		"full.order") and full_ok
	full_ok = _check(["full", "focus"],
		_panel.copy_tsv_button().visible \
		and _panel.export_button().visible \
		and not _panel.copy_tsv_button().disabled \
		and not _panel.export_button().disabled \
		and _panel.copy_tsv_button().focus_mode == Control.FOCUS_ALL \
		and _panel.export_button().focus_mode == Control.FOCUS_ALL \
		and _panel.copy_tsv_button().text == "Copy TSV" \
		and _panel.export_button().text == "Export TSV" \
		and _panel.copy_tsv_button().tooltip_text == "Copy TSV" \
		and _panel.export_button().tooltip_text == "Export TSV" \
		and str(_panel.copy_tsv_button().accessibility_name) \
			== "Copy server status TSV" \
		and str(_panel.export_button().accessibility_name) \
			== "Export server status TSV" \
		and str(_panel.copy_tsv_button().accessibility_name).length() \
			<= A11Y_NAME_LIMIT \
		and str(_panel.export_button().accessibility_name).length() \
			<= A11Y_NAME_LIMIT \
		and str(_panel.copy_tsv_button().accessibility_description).length() \
			<= A11Y_DESC_LIMIT \
		and str(_panel.export_button().accessibility_description).length() \
			<= A11Y_DESC_LIMIT \
		and str(_panel.export_button().accessibility_description) \
			.contains("read-only"),
		"full.button_state") and full_ok

	# Key insertion order must not move output order.
	var reversed := {}
	var keys: Array = FULL_STATE.keys()
	keys.reverse()
	for key in keys:
		reversed[key] = FULL_STATE[key]
	_panel.inject_snapshot_state(reversed)
	order_ok = _check(["order"], _panel.export_text() == full_text,
		"order.reversed_payload") and order_ok
	order_ok = _check(["order"], _panel.export_rows()[0][1] == "42" \
		and _panel.export_rows()[13][1] == "0123456789abcdef",
		"order.first_last") and order_ok

	# Alternate modeled booleans and a zero lease keep the same row order.
	var alternate := FULL_STATE.duplicate(true)
	alternate["paused"] = false
	alternate["retain_locks"] = false
	alternate["lock_lease_ticks"] = 0
	_panel.inject_snapshot_state(alternate)
	var alt_text: String = _panel.export_text()
	order_ok = _check(["order"],
		alt_text.contains("Lock lease\t0\tNone\n") \
		and alt_text.contains("Retain locks\toff\tNone\n") \
		and alt_text.contains("Time\tRunning\tNone\n") \
		and not alt_text.contains("Paused"),
		"order.alternate_booleans") and order_ok
	_panel.inject_snapshot_state(FULL_STATE)

	# --- absent fields render `—` plus a localized reason -------------------
	_panel.inject_snapshot_state(PARTIAL_STATE)
	var partial_text := _expected("Field\tValue\tMissing", PARTIAL_EN_ROWS)
	var absent_ok := true
	absent_ok = _check(["absent"], _panel.export_text() == partial_text,
		"absent.partial_text") and absent_ok
	absent_ok = _check(["absent"], _panel.export_text().count("—") == 12 \
		and _panel.export_text().count("unavailable") == 12 \
		and _panel.export_text().count("None") == 2,
		"absent.dash_and_reason") and absent_ok
	var zero := FULL_STATE.duplicate(true)
	zero["tick"] = 0
	zero["lock_lease_ticks"] = 0
	_panel.inject_snapshot_state(zero)
	absent_ok = _check(["absent"],
		_panel.export_text().contains("Tick\t0\tNone") \
		and _panel.export_text().contains("Lock lease\t0\tNone") \
		and not _panel.export_text().contains("Tick\t—"),
		"absent.zero_is_a_value") and absent_ok
	_panel.inject_snapshot_state(FULL_STATE)

	# --- TSV escaping ------------------------------------------------------
	var tricky := "Quote \"q\"\ttab\nline\rret\\end"
	var escaped: String = _panel.tsv_escape(tricky)
	var escape_ok := _check(["escape"],
		escaped == "Quote \"q\"\\ttab\\nline\\rret\\\\end",
		"escape.exact")
	escape_ok = _check(["escape"], _panel.tsv_escape("plain") == "plain" \
		and _panel.tsv_escape("a\\b") == "a\\\\b" \
		and _panel.tsv_escape("a\tb") == "a\\tb" \
		and _panel.tsv_escape("a\nb") == "a\\nb" \
		and _panel.tsv_escape("a\rb") == "a\\rb",
		"escape.cases") and escape_ok
	var formatted: String = _panel.format_tsv(["A", "B"], [[tricky, "x"], ["y"]])
	escape_ok = _check(["escape"],
		formatted == "A\tB\n" + escaped + "\tx\ny\t\n",
		"escape.format_tsv") and escape_ok

	_check(["empty"], empty_ok, "empty.stage")
	_check(["full"], full_ok, "full.stage")
	_check(["order"], order_ok, "order.stage")
	_check(["absent"], absent_ok, "absent.stage")
	_check(["escape"], escape_ok, "escape.stage")


func _run_copy_seam() -> void:
	var copy_ok := true
	var full_text: String = _panel.export_text()

	# Headless default records the exact TSV and reports unavailable honestly.
	var req_before: int = _panel.copy_tsv_requests()
	var headless: Dictionary = _panel.copy_tsv()
	copy_ok = _check(["copy"], bool(headless.get("ok", false)) \
		and str(headless.get("status", "")) == "unavailable" \
		and str(headless.get("reason", "")) == "headless" \
		and not bool(headless.get("clipboard", true)) \
		and not bool(headless.get("written", true)) \
		and str(headless.get("text", "")) == full_text \
		and int(headless.get("rows", -1)) == 14 \
		and _panel.copy_tsv_requests() == req_before + 1 \
		and _panel.last_copied_tsv_text() == full_text \
		and str(_panel.last_copy_tsv_result().get("text", "")) == full_text \
		and _panel.copy_status_text() \
			== "Clipboard unavailable; TSV recorded." \
		and _panel.copy_live_text() == _panel.copy_status_text() \
		and _panel.copy_status_text().length() <= A11Y_STATUS_LIMIT \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and _injected_calls == 0,
		"copy.headless_record") and copy_ok

	# Injected writer: success, dictionary refusal, and a bare bool.
	_panel.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	_injected_mode = "ok"
	var seam: Dictionary = _panel.copy_tsv()
	copy_ok = _check(["copy"], bool(seam.get("ok", false)) \
		and str(seam.get("status", "")) == "copied" \
		and bool(seam.get("clipboard", false)) \
		and bool(seam.get("written", false)) \
		and str(seam.get("reason", "x")).is_empty() \
		and str(seam.get("text", "")) == full_text \
		and _injected_calls == 1 and _injected_text == full_text \
		and _panel.copy_status_text() == "TSV copied." \
		and _panel.copy_live_text() == "TSV copied.",
		"copy.seam_success") and copy_ok
	_injected_mode = "refuse"
	var refuse: Dictionary = _panel.copy_tsv()
	copy_ok = _check(["copy"], bool(refuse.get("ok", false)) \
		and str(refuse.get("status", "")) == "unavailable" \
		and str(refuse.get("reason", "")) == "no_clipboard" \
		and not bool(refuse.get("written", true)) \
		and _injected_calls == 2 \
		and _panel.copy_status_text() \
			== "Clipboard unavailable; TSV recorded.",
		"copy.seam_refusal") and copy_ok
	_injected_mode = "bool_true"
	var bool_true: Dictionary = _panel.copy_tsv()
	copy_ok = _check(["copy"], bool(bool_true.get("written", false)) \
		and str(bool_true.get("status", "")) == "copied" \
		and _panel.copy_status_text() == "TSV copied.",
		"copy.seam_bool_true") and copy_ok
	_injected_mode = "bool_false"
	var bool_false: Dictionary = _panel.copy_tsv()
	copy_ok = _check(["copy"], not bool(bool_false.get("written", true)) \
		and str(bool_false.get("status", "")) == "unavailable" \
		and str(bool_false.get("reason", "")) == "no_clipboard",
		"copy.seam_bool_false") and copy_ok
	_panel.set_clipboard_writer(Callable())
	_check(["copy"], copy_ok, "copy.stage")


func _run_export_paths() -> void:
	var export_ok := true
	var full_text: String = _panel.export_text()
	var byte_count := full_text.to_utf8_buffer().size()
	var target: String = EXPORT_TEST_DIR + "/server_status.tsv"

	# Atomic default write inside the injected directory.
	var first: Dictionary = _panel.export_tsv()
	export_ok = _check(["export"], bool(first.get("ok", false)) \
		and str(first.get("status", "")) == "exported" \
		and bool(first.get("written", false)) \
		and str(first.get("reason", "x")).is_empty() \
		and int(first.get("rows", -1)) == 14 \
		and int(first.get("bytes", -1)) == byte_count \
		and str(first.get("text", "")) == full_text \
		and str(first.get("path", "")) \
			== ProjectSettings.globalize_path(target) \
		and _panel.last_exported_text() == full_text \
		and _panel.last_export_path() == str(first.get("path", "")) \
		and FileAccess.file_exists(target) \
		and not FileAccess.file_exists(target + ".tmp") \
		and FileAccess.get_file_as_string(target) == full_text \
		and _panel.export_status_text() \
			== "Exported 14 rows to server_status.tsv.",
		"export.default_write") and export_ok

	# Deterministic overwrite of the same path.
	var second: Dictionary = _panel.export_tsv()
	var overwritten: Dictionary = _panel.export_tsv(target)
	export_ok = _check(["export"], bool(second.get("ok", false)) \
		and bool(overwritten.get("ok", false)) \
		and FileAccess.get_file_as_string(target) == full_text \
		and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite") and export_ok

	# Directory target joins the export filename.
	var dir_target := EXPORT_TEST_DIR + "/nested/"
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(dir_target)
	)
	var dir_result: Dictionary = _panel.export_tsv(dir_target)
	export_ok = _check(["export"], bool(dir_result.get("ok", false)) \
		and FileAccess.file_exists(dir_target + "server_status.tsv") \
		and FileAccess.get_file_as_string(dir_target + "server_status.tsv") \
			== full_text,
		"export.directory_target") and export_ok

	# A custom absolute path is honored verbatim.
	var custom := EXPORT_TEST_DIR + "/custom.tsv"
	var custom_result: Dictionary = _panel.export_tsv(custom)
	export_ok = _check(["export"], bool(custom_result.get("ok", false)) \
		and str(custom_result.get("path", "")) \
			== ProjectSettings.globalize_path(custom) \
		and FileAccess.get_file_as_string(custom) == full_text,
		"export.custom_target") and export_ok

	# Default shipped path under user://exports (isolated XDG in the script).
	_panel.set_export_dir("")
	var shipped: Dictionary = _panel.export_tsv()
	var shipped_path := "user://exports/server_status.tsv"
	export_ok = _check(["export"], bool(shipped.get("ok", false)) \
		and _panel.export_path() == shipped_path \
		and _panel.export_filename() == "server_status.tsv" \
		and FileAccess.file_exists(shipped_path) \
		and FileAccess.get_file_as_string(shipped_path) == full_text,
		"export.shipped_path") and export_ok
	_panel.set_export_dir(EXPORT_TEST_DIR)
	_check(["export"], export_ok, "export.stage")


func _run_bounds_and_refusals() -> void:
	var bounds_ok := true
	var full_text: String = _panel.export_text()
	var target: String = EXPORT_TEST_DIR + "/server_status.tsv"

	# Row cap refusal: the final file keeps its previous content.
	var before := FileAccess.get_file_as_string(target)
	_panel.set_export_bounds(5, 1_048_576)
	var rows_copy: Dictionary = _panel.copy_tsv()
	var rows_export: Dictionary = _panel.export_tsv()
	bounds_ok = _check(["bounds"], _panel.export_limits() \
		== {"rows": 5, "bytes": 1_048_576} \
		and not bool(rows_copy.get("ok", true)) \
		and str(rows_copy.get("status", "")) == "too_large" \
		and str(rows_copy.get("reason", "")) == "rows" \
		and not bool(rows_export.get("ok", true)) \
		and str(rows_export.get("status", "")) == "too_large" \
		and str(rows_export.get("reason", "")) == "rows" \
		and FileAccess.get_file_as_string(target) == before \
		and _panel.copy_status_text() == "TSV exceeds the export limit.",
		"bounds.rows") and bounds_ok

	# Byte cap refusal.
	_panel.set_export_bounds(1024, 10)
	var bytes_export: Dictionary = _panel.export_tsv()
	bounds_ok = _check(["bounds"], not bool(bytes_export.get("ok", true)) \
		and str(bytes_export.get("reason", "")) == "bytes" \
		and FileAccess.get_file_as_string(target) == before,
		"bounds.bytes") and bounds_ok
	_panel.set_export_bounds(0, 0)
	bounds_ok = _check(["bounds"], _panel.export_limits() \
		== {"rows": 1024, "bytes": 1_048_576},
		"bounds.reset") and bounds_ok

	# IO refusal: a directory squatting on the `.tmp` sibling.
	var tmp_dir := target + ".tmp"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(tmp_dir))
	var io_export: Dictionary = _panel.export_tsv()
	bounds_ok = _check(["bounds"], not bool(io_export.get("ok", true)) \
		and str(io_export.get("status", "")) == "failed" \
		and str(io_export.get("reason", "")) == "open_failed" \
		and FileAccess.get_file_as_string(target) == before,
		"bounds.io_failure") and bounds_ok
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_dir))

	# Empty model refuses both actions and writes nothing.
	_panel.inject_snapshot_state({})
	var empty_export: Dictionary = _panel.export_tsv()
	var empty_copy: Dictionary = _panel.copy_tsv()
	bounds_ok = _check(["bounds", "empty"],
		str(empty_export.get("status", "")) == "empty" \
		and str(empty_copy.get("status", "")) == "empty" \
		and FileAccess.get_file_as_string(target) == before,
		"bounds.empty_refusal") and bounds_ok
	_panel.inject_snapshot_state(FULL_STATE)
	_check(["bounds"], bounds_ok, "bounds.stage")


func _run_focus_and_pad() -> void:
	var focus_ok := true
	var pad_ok := true

	focus_ok = _check(["focus"], _panel.focus_copy() and _panel.copy_focused() \
		and _panel.handle_pad("ui_right") and _panel.copy_tsv_focused() \
		and _panel.handle_pad("ui_right") and _panel.export_focused() \
		and _panel.handle_pad("ui_right") and _panel.export_focused() \
		and _panel.handle_pad("ui_left") and _panel.copy_tsv_focused() \
		and _panel.handle_pad("ui_left") and _panel.copy_focused() \
		and _panel.handle_pad("ui_left") and _panel.copy_focused(),
		"focus.ring_clamp") and focus_ok

	# Keyboard activation of the focused actions.
	_panel.focus_copy_tsv()
	var copy_before: int = _panel.copy_tsv_requests()
	for keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
		focus_ok = _check(["focus", "copy"],
			_panel.handle_key(keycode, false, false) \
			and _panel.copy_tsv_requests() == copy_before + 1 \
			and _panel.copy_tsv_focused(),
			"focus.key%02d_copy_tsv" % keycode) and focus_ok
		copy_before = _panel.copy_tsv_requests()
	_panel.focus_export()
	var export_before: int = _panel.export_requests()
	for keycode in [KEY_ENTER, KEY_SPACE, KEY_A]:
		focus_ok = _check(["focus", "export"],
			_panel.handle_key(keycode, false, false) \
			and _panel.export_requests() == export_before + 1 \
			and _panel.export_focused(),
			"focus.key%02d_export" % keycode) and focus_ok
		export_before = _panel.export_requests()
	focus_ok = _check(["focus"], not _panel.handle_key(KEY_A, true, false) \
		and not _panel.handle_key(KEY_C, true, true),
		"focus.modifiers_inert") and focus_ok

	# Pad accept activates the focused action; cancel is unclaimed.
	_panel.focus_export()
	pad_ok = _check(["pad", "export"], _panel.handle_pad("ui_accept") \
		and _panel.export_requests() == export_before + 1,
		"pad.accept_export") and pad_ok
	_panel.focus_copy_tsv()
	pad_ok = _check(["pad", "copy"], _panel.handle_joy_button(JOY_BUTTON_A) \
		and _panel.copy_tsv_requests() == copy_before + 1,
		"pad.joy_a_copy_tsv") and pad_ok
	var cancel_before: int = _panel.export_requests()
	pad_ok = _check(["pad"], not _panel.handle_pad("ui_cancel") \
		and _panel.export_requests() == cancel_before,
		"pad.cancel_unclaimed") and pad_ok

	# Empty model releases action focus and refuses pad activation.
	_panel.focus_export()
	_panel.inject_snapshot_state({})
	pad_ok = _check(["pad", "empty", "focus"],
		not _panel.export_focused() and not _panel.copy_tsv_focused() \
		and not _panel.handle_pad("ui_down") \
		and not _panel.handle_pad("ui_accept") \
		and not _panel.handle_joy_button(JOY_BUTTON_A),
		"pad.empty_unavailable") and pad_ok
	_panel.inject_snapshot_state(FULL_STATE)
	await get_tree().process_frame
	pad_ok = _check(["pad", "focus"], _panel.focus_export() \
		and _panel.export_focused(),
		"pad.restored_focus") and pad_ok
	_check(["focus"], focus_ok, "focus.stage")
	_check(["pad"], pad_ok, "pad.stage")


func _run_i18n_and_pseudo() -> void:
	var i18n_ok := true
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	var de_rows: Dictionary = WorldI18n.TABLES.get("de", {})
	var parity_ok := true
	for key in EXPORT_KEYS:
		var raw_en := str(en_rows.get(key, ""))
		var raw_de := str(de_rows.get(key, ""))
		if raw_en.is_empty() or raw_de.is_empty():
			parity_ok = false
		if _placeholders(raw_en) != _placeholders(raw_de):
			parity_ok = false
		if _pseudo_text(raw_en).length() > A11Y_DESC_LIMIT:
			parity_ok = false
	i18n_ok = _check(["i18n"], parity_ok, "i18n.parity_pseudo_fit") and i18n_ok
	i18n_ok = _check(["i18n"], _i18n.missing_keys("en", "de").is_empty() \
		and _i18n.missing_keys("de", "en").is_empty(),
		"i18n.world_tables_parity") and i18n_ok

	var resolved: String = _panel.set_locale("de")
	var de_text := _expected("Feld\tWert\tFehlt", FULL_DE_ROWS)
	var de_export: Dictionary = _panel.export_tsv()
	i18n_ok = _check(["i18n", "export"], resolved == "de" \
		and _panel.copy_tsv_button().text == "TSV kopieren" \
		and _panel.export_button().text == "TSV exportieren" \
		and str(_panel.copy_tsv_button().accessibility_name) \
			== "Serverstatus-TSV kopieren" \
		and str(_panel.export_button().accessibility_name) \
			== "Serverstatus-TSV exportieren" \
		and _panel.export_text() == de_text \
		and _panel.export_text() != _expected("Field\tValue\tMissing", FULL_EN_ROWS) \
		and str(de_export.get("text", "")) == de_text \
		and bool(de_export.get("ok", false)) \
		and _panel.export_status_text() \
			== "14 Zeilen nach server_status.tsv exportiert." \
		and _panel.copy_live_text() == _panel.export_status_text() \
		and _panel.export_status_text().length() <= A11Y_STATUS_LIMIT \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and not _panel.export_text().contains("!base.ui."),
		"i18n.de_export") and i18n_ok
	_panel.inject_snapshot_state(PARTIAL_STATE)
	i18n_ok = _check(["i18n", "absent"],
		_panel.export_text().contains("Bevölkerung\t—\tBevölkerung nicht verfügbar"),
		"i18n.de_missing_reason") and i18n_ok
	_panel.inject_snapshot_state(FULL_STATE)

	# Back to EN through configure.
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	i18n_ok = _check(["i18n"], _panel.export_text() \
		== _expected("Field\tValue\tMissing", FULL_EN_ROWS),
		"i18n.configure_en_restore") and i18n_ok

	# Pseudo-expanded strings stay bounded and leak no key.
	var pseudo_table := {}
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.server_status"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	_i18n.set_override_table(pseudo_table)
	_panel.configure(_i18n)
	await get_tree().process_frame
	var pseudo_snap: Dictionary = _panel.accessibility_snapshot()
	var pseudo_copy: Dictionary = _panel.copy_tsv()
	i18n_ok = _check(["i18n", "copy"],
		_panel.copy_tsv_button().text.contains("«") \
		and not _panel.copy_tsv_button().text.contains("!base.ui.") \
		and _panel.copy_tsv_button().text.length() <= A11Y_NAME_LIMIT \
		and str(_panel.copy_tsv_button().accessibility_name).contains("«") \
		and str(_panel.copy_tsv_button().accessibility_name).length() \
			<= A11Y_NAME_LIMIT \
		and str(_panel.export_button().accessibility_name).contains("«") \
		and str(_panel.export_button().accessibility_name).length() \
			<= A11Y_NAME_LIMIT \
		and str(_panel.copy_tsv_button().accessibility_description).contains("«") \
		and str(_panel.copy_tsv_button().accessibility_description).length() \
			<= A11Y_DESC_LIMIT \
		and _panel.copy_status_text().contains("«") \
		and not _panel.copy_status_text().contains("!base.ui.") \
		and _panel.copy_status_text().length() <= A11Y_STATUS_LIMIT \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and str(pseudo_snap.get("copy_tsv", "")).length() <= A11Y_NAME_LIMIT \
		and str(pseudo_snap.get("copy_tsv_desc", "")).length() \
			<= A11Y_DESC_LIMIT \
		and str(pseudo_snap.get("export", "")).length() <= A11Y_NAME_LIMIT \
		and str(pseudo_snap.get("export_desc", "")).length() \
			<= A11Y_DESC_LIMIT \
		and bool(pseudo_copy.get("ok", false)) \
		and _panel.export_text().contains("«") \
		and not _panel.export_text().contains("!base.ui."),
		"i18n.pseudo_bounds") and i18n_ok
	_i18n.set_override_table({})
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	await get_tree().process_frame
	i18n_ok = _check(["i18n"], _panel.export_text() \
		== _expected("Field\tValue\tMissing", FULL_EN_ROWS),
		"i18n.pseudo_restore") and i18n_ok
	_check(["i18n"], i18n_ok, "i18n.stage")


func _run_readonly() -> void:
	var readonly_ok := true
	var status_before: Dictionary = _panel._status.duplicate(true)
	var checksum_before: String = _panel._checksum
	var paused_before: bool = _panel._paused
	var lease_before: int = _panel._lock_lease_ticks
	var retain_before: bool = _panel._retain_locks
	var text_before: String = _panel.export_text()
	var copy_before: int = _panel.copy_requests()
	var export_before: int = _panel.export_requests()
	_panel.focus_export()
	var exported: Dictionary = _panel.export_tsv()
	_panel.focus_copy_tsv()
	var copied: Dictionary = _panel.copy_tsv()
	var ctrl_copied: bool = _panel.handle_key(KEY_C, false, true)
	readonly_ok = _check(["readonly", "export", "copy"],
		bool(exported.get("ok", false)) \
		and bool(copied.get("ok", false)) \
		and ctrl_copied \
		and _panel.export_requests() == export_before + 1 \
		and _panel.copy_requests() == copy_before + 1 \
		and _panel._status == status_before \
		and _panel._checksum == checksum_before \
		and _panel._paused == paused_before \
		and _panel._lock_lease_ticks == lease_before \
		and _panel._retain_locks == retain_before \
		and _panel.export_text() == text_before \
		and _panel._peer == null \
		and int(_panel._frames_sent) == 0 \
		and int(_panel._frames_received) == 0 \
		and int(_panel._polls_done) == 0,
		"readonly.model_and_socket") and readonly_ok
	var snap: Dictionary = _panel.accessibility_snapshot()
	readonly_ok = _check(["readonly"],
		_panel._a11y_check_count() == 44 \
		and ServerStatusPanel.A11Y_KEYS.size() == 14 \
		and not ServerStatusPanel.A11Y_KEYS.has("copy_tsv") \
		and not ServerStatusPanel.A11Y_KEYS.has("export") \
		and snap.has("copy_tsv") and snap.has("export") \
		and bool(snap.get("copy_tsv_visible", false)) \
		and bool(snap.get("export_enabled", false)),
		"readonly.existing_a11y_contract") and readonly_ok
	_check(["readonly"], readonly_ok, "readonly.stage")


func _inject_clipboard(text: String) -> Variant:
	_injected_calls += 1
	_injected_text = text
	match _injected_mode:
		"refuse":
			return {"clipboard": false, "written": false, "reason": "no_clipboard"}
		"bool_false":
			return false
		"bool_true":
			return true
	return {"clipboard": true, "written": true, "reason": ""}


func _pseudo_text(text: String) -> String:
	var body := ""
	var index := 0
	while index < text.length():
		var ch := text.substr(index, 1)
		if ch == "{":
			var end := text.find("}", index)
			if end >= 0:
				body += text.substr(index, end - index + 1)
				index = end + 1
				continue
		body += str(PSEUDO_ACCENTS.get(ch, ch))
		index += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _placeholders(template: String) -> Array:
	var found: Array = []
	var cursor := 0
	while true:
		var start := template.find("{", cursor)
		if start < 0:
			break
		var end := template.find("}", start)
		if end < 0:
			break
		found.append(template.substr(start + 1, end - start - 1))
		cursor = end + 1
	found.sort()
	return found
