extends Control

## Headless contract for the time-vote panel **Copy** / **Export TSV** actions
## (docs/05 - Multiplayer.md §Time-vote client panel).
##
## Covers:
##   - the focusable Export TSV button beside Copy: visible/enabled only while a
##     modeled time-vote status dictionary exists, hidden and non-focusable in
##     the absent/empty states, with the gold focus style, closed Left/Right
##     pair, and bounded accessibility copy;
##   - the full modeled vote table in fixed field order (Section, Field, Value,
##     Missing) over every modeled field, `—` plus explicit reasons for absent
##     fields (abstain is not on the wire; voters and required majority derive
##     only from modeled counts), localized headers/sections/values, and
##     deterministic output independent of status dictionary insertion order;
##   - TSV quoting for tabs, newlines, carriage returns, quotes, and backslashes
##     (backslashes preserved verbatim), plus column padding;
##   - Copy: honest headless recording, injectable clipboard success and
##     no-clipboard/error refusals, Ctrl+C, and absent/empty refusals;
##   - Export: atomic `user://exports/time_vote.tsv` write via `.tmp` + rename,
##     injectable directory, deterministic overwrite, custom/directory targets,
##     and absent/empty/oversize/IO-failure refusals that never clobber the
##     final file;
##   - click, focused Enter/KP_Enter/Space/A, Left/Right pair switching, D-pad
##     focus, pad A, and `_input` key/joy routing;
##   - EN/DE parity and placeholders, pseudo-expanded bounds, Reduced-motion
##     instant status, and read-only behavior (no vote command, no model
##     mutation, unchanged canonical render checksum).
##
## Prints:
##   TIME_VOTE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const PanelScene := preload("res://time_vote_panel.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EXPORT_KEYS := [
	"base.ui.time_vote.export",
	"base.ui.time_vote.export_a11y_name",
	"base.ui.time_vote.export_desc",
	"base.ui.time_vote.exported",
	"base.ui.time_vote.export_empty",
	"base.ui.time_vote.export_absent",
	"base.ui.time_vote.export_too_large",
	"base.ui.time_vote.export_failed",
	"base.ui.time_vote.export_column_section",
	"base.ui.time_vote.export_column_field",
	"base.ui.time_vote.export_column_value",
	"base.ui.time_vote.export_column_missing",
	"base.ui.time_vote.export_none",
	"base.ui.time_vote.export_summary",
	"base.ui.time_vote.export_kind_time",
	"base.ui.time_vote.export_section_vote",
	"base.ui.time_vote.export_section_tally",
	"base.ui.time_vote.export_section_window",
	"base.ui.time_vote.export_section_clock",
	"base.ui.time_vote.export_section_permissions",
	"base.ui.time_vote.export_section_error",
	"base.ui.time_vote.export_field_vote_id",
	"base.ui.time_vote.export_field_kind",
	"base.ui.time_vote.export_field_proposal",
	"base.ui.time_vote.export_field_state",
	"base.ui.time_vote.export_field_status",
	"base.ui.time_vote.export_field_initiator",
	"base.ui.time_vote.export_field_checksum",
	"base.ui.time_vote.export_field_yes",
	"base.ui.time_vote.export_field_no",
	"base.ui.time_vote.export_field_abstain",
	"base.ui.time_vote.export_field_voters",
	"base.ui.time_vote.export_field_online",
	"base.ui.time_vote.export_field_majority",
	"base.ui.time_vote.export_field_started_tick",
	"base.ui.time_vote.export_field_ends_tick",
	"base.ui.time_vote.export_field_remaining",
	"base.ui.time_vote.export_field_cooldown_until",
	"base.ui.time_vote.export_field_cooldown_remaining",
	"base.ui.time_vote.export_field_paused",
	"base.ui.time_vote.export_field_clock",
	"base.ui.time_vote.export_field_can_vote",
	"base.ui.time_vote.export_field_is_admin",
	"base.ui.time_vote.export_field_error",
	"base.ui.time_vote.export_reason_vote_id",
	"base.ui.time_vote.export_reason_proposal",
	"base.ui.time_vote.export_reason_state",
	"base.ui.time_vote.export_reason_initiator",
	"base.ui.time_vote.export_reason_checksum",
	"base.ui.time_vote.export_reason_yes",
	"base.ui.time_vote.export_reason_no",
	"base.ui.time_vote.export_reason_abstain",
	"base.ui.time_vote.export_reason_voters",
	"base.ui.time_vote.export_reason_online",
	"base.ui.time_vote.export_reason_majority",
	"base.ui.time_vote.export_reason_started_tick",
	"base.ui.time_vote.export_reason_ends_tick",
	"base.ui.time_vote.export_reason_remaining",
	"base.ui.time_vote.export_reason_cooldown_until",
	"base.ui.time_vote.export_reason_cooldown_remaining",
	"base.ui.time_vote.export_reason_paused",
	"base.ui.time_vote.export_reason_clock",
]
const FULL_STATUS := {
	"vote_id": 7,
	"state": "open",
	"action": "pause",
	"initiator": "alice",
	"yes": 1,
	"no": 0,
	"online": 2,
	"started_tick": 10,
	"ends_tick": 70,
	"cooldown_until": 0,
	"paused": false,
	"clock": 10,
	"checksum": "1111222233334444",
}
const FULL_ROWS := [
	["Vote", "Vote ID", "7", "None"],
	["Vote", "Kind", "Time control", "None"],
	["Vote", "Proposal", "pause", "None"],
	["Vote", "State", "open", "None"],
	["Vote", "Status", "Vote open", "None"],
	["Vote", "Initiator", "alice", "None"],
	["Vote", "Checksum", "1111222233334444", "None"],
	["Tally", "Yes", "1", "None"],
	["Tally", "No", "0", "None"],
	["Tally", "Abstain", "—", "Abstain count not modeled"],
	["Tally", "Voters", "1", "None"],
	["Tally", "Online", "2", "None"],
	["Tally", "Required majority", "2", "None"],
	["Window", "Started tick", "10", "None"],
	["Window", "Ends tick", "70", "None"],
	["Window", "Remaining time (s)", "60", "None"],
	["Window", "Cooldown until", "0", "None"],
	["Window", "Cooldown remaining (s)", "0", "None"],
	["Clock", "Paused", "no", "None"],
	["Clock", "Clock (s)", "10", "None"],
	["Permissions", "Can vote", "yes", "None"],
	["Permissions", "Admin", "no", "None"],
	["Error", "Error", "No error.", "None"],
]

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"copy": true,
	"export": true,
	"full": true,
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
var _commands: Array = []
var _injected_calls := 0
var _injected_text := ""
var _injected_mode := "ok"
var _base_dir := ""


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
		printerr("TIME_VOTE_EXPORT_FAIL " + ", ".join(_failures))
		print((
			"TIME_VOTE_EXPORT status=failed checks=%d copy=%d export=%d full=%d"
			+ " escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d"
			+ " readonly=%d"
		) % [
			_checks,
			int(_groups["copy"]), int(_groups["export"]), int(_groups["full"]),
			int(_groups["escape"]), int(_groups["absent"]),
			int(_groups["empty"]), int(_groups["bounds"]),
			int(_groups["focus"]), int(_groups["pad"]),
			int(_groups["i18n"]), int(_groups["readonly"]),
		])
		get_tree().quit(1)
		return
	print((
		"TIME_VOTE_EXPORT status=ok checks=%d copy=%d export=%d full=%d"
		+ " escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d"
		+ " readonly=%d"
	) % [
		_checks,
		int(_groups["copy"]), int(_groups["export"]), int(_groups["full"]),
		int(_groups["escape"]), int(_groups["absent"]),
		int(_groups["empty"]), int(_groups["bounds"]),
		int(_groups["focus"]), int(_groups["pad"]),
		int(_groups["i18n"]), int(_groups["readonly"]),
	])
	get_tree().quit(0)


func _on_command(command: Dictionary) -> void:
	_commands.append(command.duplicate(true))


func _run() -> void:
	_i18n = WorldI18n.new("en")
	_panel = PanelScene.instantiate()
	_panel.name = "TimeVoteExportPanel"
	add_child(_panel)
	_panel.command_issued.connect(_on_command)
	await get_tree().process_frame

	_base_dir = OS.get_user_data_dir().path_join("time_vote_export_smoke")
	_remove_tree(_base_dir)
	DirAccess.make_dir_recursive_absolute(_base_dir)
	_panel.set_export_dir(_base_dir.path_join("default"))

	await _run_absent_and_empty()
	await _run_full_and_escape()
	await _run_copy()
	await _run_export()
	await _run_bounds()
	await _run_focus_and_pad()
	await _run_i18n_and_pseudo()
	await _run_readonly()


# --- absent / empty --------------------------------------------------------


func _run_absent_and_empty() -> void:
	var absent_ok := true
	var empty_ok := true
	var button: Button = _panel.export_button()

	# --- absent: no status received yet ----------------------------------
	absent_ok = _check(["absent", "focus"], button != null \
		and not button.visible and not button.is_visible_in_tree() \
		and button.disabled and button.focus_mode == Control.FOCUS_NONE \
		and not _panel.focus_export() and not _panel.export_focused() \
		and str(_panel.focused_action()).is_empty(),
		"absent.initial_button") and absent_ok
	absent_ok = _check(["absent"], _panel.export_text().is_empty() \
		and _panel.export_rows().is_empty() \
		and _panel.export_columns().size() == 4 \
		and _panel.export_filename() == "time_vote.tsv",
		"absent.initial_text") and absent_ok
	var default_file: String = _panel.export_path()
	var absent_req: int = _panel.export_requests()
	var absent_res: Dictionary = _panel.export_tsv()
	absent_ok = _check(["absent", "export"], not bool(absent_res.get("ok", true)) \
		and str(absent_res.get("status", "")) == "empty" \
		and str(absent_res.get("reason", "")) == "absent" \
		and str(absent_res.get("error", "")) == "absent" \
		and str(absent_res.get("text", "x")).is_empty() \
		and int(absent_res.get("rows", -1)) == 0 \
		and int(absent_res.get("bytes", -1)) == 0 \
		and not bool(absent_res.get("written", true)) \
		and str(absent_res.get("message", "")) \
			== "No time vote status received to export." \
		and _panel.export_requests() == absent_req + 1 \
		and _panel.copy_status_text() \
			== "No time vote status received to export." \
		and _panel.copy_live_text() == _panel.copy_status_text() \
		and _panel.last_exported_text().is_empty() \
		and not FileAccess.file_exists(default_file),
		"absent.refusal") and absent_ok

	# --- empty: a status dictionary exists but is empty -------------------
	_panel.set_status({})
	await get_tree().process_frame
	empty_ok = _check(["empty", "focus"], not button.visible \
		and not button.is_visible_in_tree() and button.disabled \
		and button.focus_mode == Control.FOCUS_NONE \
		and not _panel.focus_export() and not _panel.export_focused() \
		and _panel.export_text().is_empty() and _panel.export_rows().is_empty(),
		"empty.empty_button_hidden") and empty_ok
	var empty_req: int = _panel.export_requests()
	var empty_res: Dictionary = _panel.export_tsv()
	empty_ok = _check(["empty", "export"], not bool(empty_res.get("ok", true)) \
		and str(empty_res.get("status", "")) == "empty" \
		and str(empty_res.get("reason", "")) == "empty" \
		and str(empty_res.get("error", "")) == "empty" \
		and str(empty_res.get("text", "x")).is_empty() \
		and not bool(empty_res.get("written", true)) \
		and str(empty_res.get("message", "")) \
			== "No time vote status to export." \
		and _panel.export_requests() == empty_req + 1 \
		and _panel.copy_status_text() == "No time vote status to export." \
		and _panel.copy_live_text() == _panel.copy_status_text() \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and not FileAccess.file_exists(default_file),
		"empty.empty_refusal") and empty_ok

	# --- partial model: absent fields keep `—` plus reasons --------------
	_panel.set_permissions(true, false)
	_panel.clear_error()
	_panel.set_status({"state": "open"})
	await get_tree().process_frame
	var partial_rows: Array = _panel.export_rows()
	var dashes := 0
	for row in partial_rows:
		if str(row[2]) == "—":
			dashes += 1
	empty_ok = _check(["empty", "full"], partial_rows.size() == 23 \
		and dashes == 17 \
		and str(partial_rows[0][2]) == "—" \
		and str(partial_rows[0][3]) == "Vote id not modeled" \
		and str(partial_rows[3][2]) == "open" \
		and str(partial_rows[4][2]) == "Vote open" \
		and str(partial_rows[9][2]) == "—" \
		and str(partial_rows[9][3]) == "Abstain count not modeled" \
		and str(partial_rows[10][3]) == "Voter count not modeled" \
		and str(partial_rows[12][3]) == "Required majority not modeled" \
		and str(partial_rows[20][2]) == "yes" \
		and str(partial_rows[22][2]) == "No error.", \
		"empty.partial_rows") and empty_ok
	var partial_export: Dictionary = _panel.export_tsv()
	empty_ok = _check(["empty", "export"], bool(partial_export.get("ok", false)) \
		and str(partial_export.get("status", "")) == "exported" \
		and int(partial_export.get("rows", -1)) == 23 \
		and FileAccess.file_exists(default_file) \
		and FileAccess.get_file_as_string(default_file) \
			== _panel.export_text(), "empty.partial_export") and empty_ok
	DirAccess.remove_absolute(ProjectSettings.globalize_path(default_file))

	_panel.set_permissions(true, false)
	_panel.clear_error()
	_panel.set_status(FULL_STATUS)
	await get_tree().process_frame
	_check(["absent"], absent_ok, "absent.stage")
	_check(["empty"], empty_ok, "empty.stage")


# --- full model / order / escaping -----------------------------------------


func _run_full_and_escape() -> void:
	var full_ok := true
	var escape_ok := true
	var button: Button = _panel.export_button()

	full_ok = _check(["full", "focus"], button.visible \
		and button.is_visible_in_tree() and not button.disabled \
		and button.focus_mode == Control.FOCUS_ALL \
		and button.has_theme_stylebox_override("focus") \
		and button.text == "Export TSV" \
		and button.tooltip_text == "Export TSV" \
		and str(button.accessibility_name) == "Export time vote TSV" \
		and str(button.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(button.accessibility_description).length() <= A11Y_DESC_LIMIT \
		and not str(button.accessibility_name).contains("!"),
		"full.button_state") and full_ok

	var columns: Array = _panel.export_columns()
	full_ok = _check(["full"], columns.size() == 4 \
		and str(columns[0]) == "Section" and str(columns[1]) == "Field" \
		and str(columns[2]) == "Value" and str(columns[3]) == "Missing",
		"full.columns") and full_ok
	full_ok = _check(["full"], \
		JSON.stringify(_panel.export_rows()) == JSON.stringify(FULL_ROWS),
		"full.rows_exact") and full_ok
	full_ok = _check(["full"], _panel.export_rows().size() == 23 \
		and str(_panel.export_rows()[0][0]) == "Vote" \
		and str(_panel.export_rows()[7][0]) == "Tally" \
		and str(_panel.export_rows()[13][0]) == "Window" \
		and str(_panel.export_rows()[18][0]) == "Clock" \
		and str(_panel.export_rows()[20][0]) == "Permissions" \
		and str(_panel.export_rows()[22][0]) == "Error",
		"full.section_order") and full_ok

	var expected_text := _expected_export_text(FULL_ROWS, "Vote open")
	full_ok = _check(["full"], _panel.export_text() == expected_text \
		and _panel.export_text().ends_with("\n") \
		and _panel.export_text().split("\n").size() == 26,
		"full.text") and full_ok

	# Dictionary insertion order never moves output order.
	var reversed_status := {}
	var keys: Array = FULL_STATUS.keys()
	keys.reverse()
	for key in keys:
		reversed_status[key] = FULL_STATUS[key]
	_panel.set_status(reversed_status)
	await get_tree().process_frame
	full_ok = _check(["full"], _panel.export_text() == expected_text \
		and JSON.stringify(_panel.export_rows()) == JSON.stringify(FULL_ROWS),
		"full.deterministic_order") and full_ok

	# Alternate modeled values: passed/resume/paused/admin/cooldown/error.
	_panel.set_permissions(true, true)
	_panel.set_error("vote.cooldown", "server detail ignored")
	_panel.set_status({
		"vote_id": 8,
		"state": "passed",
		"action": "resume",
		"initiator": "bob",
		"yes": 2,
		"no": 1,
		"online": 4,
		"started_tick": 100,
		"ends_tick": 160,
		"cooldown_until": 220,
		"paused": true,
		"clock": 130,
		"checksum": "5555666677778888",
	})
	await get_tree().process_frame
	var alt_rows: Array = _panel.export_rows()
	full_ok = _check(["full"], str(alt_rows[2][2]) == "resume" \
		and str(alt_rows[3][2]) == "passed" \
		and str(alt_rows[4][2]) == "Vote passed" \
		and str(alt_rows[7][2]) == "2" and str(alt_rows[8][2]) == "1" \
		and str(alt_rows[10][2]) == "3" \
		and str(alt_rows[12][2]) == "3" \
		and str(alt_rows[14][2]) == "160" \
		and str(alt_rows[15][2]) == "30" \
		and str(alt_rows[17][2]) == "90" \
		and str(alt_rows[18][2]) == "yes" \
		and str(alt_rows[21][2]) == "yes" \
		and str(alt_rows[22][2]) \
			== "Error: Time votes are cooling down. (vote.cooldown)" \
		and not _panel.export_text().contains("server detail ignored"),
		"full.passed_error") and full_ok

	# Localized integer grouping in exported values.
	_panel.clear_error()
	_panel.set_permissions(true, false)
	_panel.set_status({
		"vote_id": 9,
		"state": "idle",
		"action": null,
		"initiator": "",
		"yes": 1234,
		"no": 12,
		"online": 1234,
		"started_tick": 0,
		"ends_tick": 0,
		"cooldown_until": 0,
		"paused": false,
		"clock": 1000,
		"checksum": "9999000011112222",
	})
	await get_tree().process_frame
	var format_rows: Array = _panel.export_rows()
	full_ok = _check(["full"], str(format_rows[2][2]) == "none" \
		and str(format_rows[5][2]) == "none" \
		and str(format_rows[7][2]) == "1,234" \
		and str(format_rows[8][2]) == "12" \
		and str(format_rows[11][2]) == "1,234" \
		and str(format_rows[12][2]) == "618" \
		and str(format_rows[19][2]) == "1,000", "full.localized_numbers") \
		and full_ok

	# --- TSV escaping -----------------------------------------------------
	escape_ok = _check(["escape"], _panel.tsv_escape("plain") == "plain" \
		and _panel.tsv_escape("a\tb") == "\"a\tb\"" \
		and _panel.tsv_escape("a\"b") == "\"a\"\"b\"" \
		and _panel.tsv_escape("a\nb") == "\"a\nb\"" \
		and _panel.tsv_escape("a\rb") == "\"a\rb\"" \
		and _panel.tsv_escape("a\\b") == "\"a\\b\"" \
		and _panel.tsv_escape("a\\b\t\"c\"\nd") \
			== "\"a\\b\t\"\"c\"\"\nd\"",
		"escape.direct") and escape_ok
	escape_ok = _check(["escape"], \
		_panel.format_tsv(["A", "B"], [["x"]]) == "A\tB\nx\t\n" \
		and _panel.format_tsv([], []) == "" \
		and _panel.format_tsv(["H\t1"], [["v\n2"]]) \
			== "\"H\t1\"\n\"v\n2\"\n", "escape.format") and escape_ok

	_panel.set_status({
		"vote_id": 7,
		"state": "open",
		"action": "pause",
		"initiator": "a\\b\t\"c\"\nd",
		"yes": 1,
		"no": 0,
		"online": 2,
		"started_tick": 10,
		"ends_tick": 70,
		"cooldown_until": 0,
		"paused": false,
		"clock": 10,
		"checksum": "1111222233334444",
	})
	await get_tree().process_frame
	var escaped_rows: Array = _panel.export_rows()
	var raw_special := "a\\b\t\"c\"\nd"
	var escaped_special := "\"a\\b\t\"\"c\"\"\nd\""
	escape_ok = _check(["escape"], str(escaped_rows[5][2]) == raw_special \
		and _panel.export_text().contains(escaped_special) \
		and str(escaped_rows[5][3]) == "None",
		"escape.row_cell") and escape_ok

	_panel.set_permissions(true, false)
	_panel.clear_error()
	_panel.set_status(FULL_STATUS)
	await get_tree().process_frame
	_check(["full"], full_ok, "full.stage")
	_check(["escape"], escape_ok, "escape.stage")


# --- Copy -----------------------------------------------------------------


func _run_copy() -> void:
	var copy_ok := true
	var full_text: String = _panel.snapshot_text()

	var req: int = _panel.copy_requests()
	var headless_res: Dictionary = _panel.copy_status()
	copy_ok = _check(["copy", "full"], bool(headless_res.get("ok", false)) \
		and str(headless_res.get("status", "")) == "unavailable" \
		and str(headless_res.get("reason", "")) == "headless" \
		and not bool(headless_res.get("clipboard", true)) \
		and not bool(headless_res.get("written", true)) \
		and str(headless_res.get("text", "")) == full_text \
		and int(headless_res.get("rows", -1)) == 12 \
		and _panel.copy_requests() == req + 1 \
		and _panel.last_copied_text() == full_text \
		and _injected_calls == 0, "copy.headless_record") and copy_ok

	_panel.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	_injected_mode = "ok"
	var seam_res: Dictionary = _panel.copy_status()
	copy_ok = _check(["copy"], bool(seam_res.get("ok", false)) \
		and str(seam_res.get("status", "")) == "copied" \
		and bool(seam_res.get("written", false)) \
		and str(seam_res.get("text", "")) == full_text \
		and _injected_calls == 1 and _injected_text == full_text \
		and _panel.copy_status_text() == "Time vote status copied.",
		"copy.seam_success") and copy_ok
	_injected_mode = "refuse"
	var refuse_res: Dictionary = _panel.copy_status()
	copy_ok = _check(["copy"], str(refuse_res.get("status", "")) == "unavailable" \
		and str(refuse_res.get("reason", "")) == "no_clipboard" \
		and not bool(refuse_res.get("written", true)) \
		and _panel.copy_status_text() \
			== "Clipboard unavailable; time vote status recorded.",
		"copy.seam_refusal") and copy_ok
	_injected_mode = "error"
	var error_res: Dictionary = _panel.copy_status()
	copy_ok = _check(["copy"], str(error_res.get("status", "")) == "unavailable" \
		and str(error_res.get("reason", "")) == "error" \
		and _panel.copy_status_text() \
			== "Clipboard error; time vote status recorded.",
		"copy.seam_error_refusal") and copy_ok
	_injected_mode = "ok"
	var ctrl_before: int = _panel.copy_requests()
	copy_ok = _check(["copy", "focus"], _panel.handle_key(KEY_C, false, true) \
		and _panel.copy_requests() == ctrl_before + 1,
		"copy.ctrl_c") and copy_ok
	_panel.set_clipboard_writer(Callable())
	_check(["copy"], copy_ok, "copy.stage")


# --- Export ---------------------------------------------------------------


func _run_export() -> void:
	var export_ok := true
	var button: Button = _panel.export_button()
	var text: String = _panel.export_text()
	var default_file: String = _panel.export_path()

	var first: Dictionary = _panel.export_tsv()
	export_ok = _check(["export"], bool(first.get("ok", false)) \
		and bool(first.get("written", false)) \
		and str(first.get("status", "")) == "exported" \
		and int(first.get("rows", -1)) == 23 \
		and int(first.get("bytes", -1)) == text.to_utf8_buffer().size() \
		and str(first.get("text", "")) == text \
		and str(first.get("path", "")) == ProjectSettings.globalize_path(default_file) \
		and str(first.get("file", "")) == default_file \
		and str(first.get("message", "")) \
			== "Exported 23 vote rows to time_vote.tsv.",
		"export.ok") and export_ok
	export_ok = _check(["export"], FileAccess.file_exists(default_file) \
		and FileAccess.get_file_as_string(default_file) == text \
		and not FileAccess.file_exists(default_file + ".tmp") \
		and _panel.last_exported_text() == text \
		and _panel.last_export_path() \
			== ProjectSettings.globalize_path(default_file) \
		and str(_panel.last_export_result().get("status", "")) == "exported",
		"export.content") and export_ok
	var second: Dictionary = _panel.export_tsv()
	export_ok = _check(["export"], bool(second.get("ok", false)) \
		and FileAccess.get_file_as_string(default_file) == text \
		and not FileAccess.file_exists(default_file + ".tmp"),
		"export.overwrite") and export_ok

	var custom := _base_dir.path_join("out").path_join("custom.tsv")
	var custom_res: Dictionary = _panel.export_tsv(custom)
	export_ok = _check(["export"], bool(custom_res.get("ok", false)) \
		and FileAccess.file_exists(custom) \
		and FileAccess.get_file_as_string(custom) == text,
		"export.custom_path") and export_ok

	var dir_target := _base_dir.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_res: Dictionary = _panel.export_tsv(dir_target)
	export_ok = _check(["export"], bool(dir_res.get("ok", false)) \
		and str(dir_res.get("file", "")) \
			== dir_target.path_join("time_vote.tsv") \
		and FileAccess.file_exists(dir_target.path_join("time_vote.tsv")),
		"export.dir_target") and export_ok
	var slash_res: Dictionary = _panel.export_tsv(dir_target + "/")
	export_ok = _check(["export"], bool(slash_res.get("ok", false)) \
		and FileAccess.file_exists(dir_target.path_join("time_vote.tsv")),
		"export.slash_target") and export_ok

	# Click and focused keyboard/pad activation reach the same action.
	var click_before: int = _panel.export_requests()
	button.pressed.emit()
	export_ok = _check(["export", "focus"], \
		_panel.export_requests() == click_before + 1,
		"export.click") and export_ok
	_panel.focus_export()
	for keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
		_panel.focus_export()
		var before: int = _panel.export_requests()
		export_ok = _check(["export", "focus"], \
			_panel.handle_key(keycode, false, false) \
			and _panel.export_requests() == before + 1 \
			and _panel.export_focused(),
			"export.key%02d" % keycode) and export_ok
	var pad_before: int = _panel.export_requests()
	export_ok = _check(["export", "pad"], _panel.handle_pad("ui_accept") \
		and _panel.export_requests() == pad_before + 1,
		"export.pad_accept") and export_ok

	# Empty model refuses and preserves the recorded export.
	var last_text: String = _panel.last_exported_text()
	_panel.set_status({})
	await get_tree().process_frame
	var empty_export: Dictionary = _panel.export_tsv()
	export_ok = _check(["export", "empty"], \
		not bool(empty_export.get("ok", true)) \
		and str(empty_export.get("reason", "")) == "empty" \
		and _panel.last_exported_text() == last_text \
		and FileAccess.get_file_as_string(default_file) == last_text,
		"export.empty_refusal") and export_ok
	_panel.set_status(FULL_STATUS)
	await get_tree().process_frame
	_check(["export"], export_ok, "export.stage")


# --- bounds / IO ----------------------------------------------------------


func _run_bounds() -> void:
	var bounds_ok := true
	var text: String = _panel.export_text()
	var default_file: String = _panel.export_path()

	_panel.set_export_bounds(5, 0)
	var too_many_path := _base_dir.path_join("too_many.tsv")
	var too_many: Dictionary = _panel.export_tsv(too_many_path)
	bounds_ok = _check(["bounds"], str(too_many.get("status", "")) == "too_large" \
		and str(too_many.get("error", "")) == "too_large" \
		and not bool(too_many.get("written", true)) \
		and _panel.copy_status_text() == "Time vote export is too large." \
		and not FileAccess.file_exists(too_many_path) \
		and not FileAccess.file_exists(too_many_path + ".tmp") \
		and FileAccess.get_file_as_string(default_file) == text,
		"bounds.rows") and bounds_ok

	_panel.set_export_bounds(0, 20)
	var too_big_path := _base_dir.path_join("too_big.tsv")
	var too_big: Dictionary = _panel.export_tsv(too_big_path)
	bounds_ok = _check(["bounds"], \
		str(too_big.get("status", "")) == "too_large" \
		and not FileAccess.file_exists(too_big_path),
		"bounds.bytes") and bounds_ok
	_panel.set_export_bounds(0, 0)
	bounds_ok = _check(["bounds"], \
		int(_panel.export_limits().get("rows", -1)) == 1024 \
		and int(_panel.export_limits().get("bytes", -1)) == 1048576,
		"bounds.restore") and bounds_ok

	var blocked_parent := _base_dir.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failure_target := blocked_parent.path_join("time_vote.tsv")
	var failed: Dictionary = _panel.export_tsv(failure_target)
	bounds_ok = _check(["bounds"], str(failed.get("status", "")) == "failed" \
		and not str(failed.get("error", "")).is_empty() \
		and not bool(failed.get("written", true)) \
		and _panel.copy_status_text().begins_with("Export failed:") \
		and _panel.copy_status_text().length() <= A11Y_STATUS_LIMIT \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and not FileAccess.file_exists(failure_target),
		"bounds.io_failure") and bounds_ok
	_check(["bounds"], bounds_ok, "bounds.stage")


# --- focus ring / pad -----------------------------------------------------


func _run_focus_and_pad() -> void:
	var focus_ok := true
	var pad_ok := true
	var copy_button: Button = _panel.copy_button()
	var export_button: Button = _panel.export_button()

	focus_ok = _check(["focus"], copy_button.get_parent() == export_button.get_parent() \
		and copy_button.get_index() < export_button.get_index() \
		and _panel.focus_copy() and str(_panel.focused_action()) == "copy" \
		and _panel.has_action_focus() and _panel.action_focus_neighbors_ok(),
		"focus.pair_ring") and focus_ok
	focus_ok = _check(["focus"], _panel.handle_key(KEY_RIGHT) \
		and str(_panel.focused_action()) == "export" \
		and _panel.handle_key(KEY_LEFT) \
		and str(_panel.focused_action()) == "copy" \
		and _panel.handle_key(KEY_DOWN) \
		and str(_panel.focused_action()) == "export" \
		and _panel.handle_key(KEY_UP) \
		and str(_panel.focused_action()) == "copy",
		"focus.key_pair_switch") and focus_ok
	var shifted_before: int = _panel.export_requests()
	focus_ok = _check(["focus"], not _panel.handle_key(KEY_A, true, false) \
		and _panel.export_requests() == shifted_before,
		"focus.shift_a_not_bound") and focus_ok

	# No action focused: any pad direction enters the pair at Copy.
	export_button.release_focus()
	copy_button.release_focus()
	pad_ok = _check(["pad", "focus"], _panel.handle_joy_button(
		JOY_BUTTON_DPAD_DOWN) and str(_panel.focused_action()) == "copy",
		"pad.enter_pair") and pad_ok
	pad_ok = _check(["pad", "focus"], _panel.handle_pad("ui_right") \
		and str(_panel.focused_action()) == "export" \
		and _panel.handle_pad("ui_left") \
		and str(_panel.focused_action()) == "copy",
		"pad.pair_switch") and pad_ok
	var pad_before: int = _panel.export_requests()
	pad_ok = _check(["pad", "focus"], _panel.handle_pad("ui_right") \
		and _panel.handle_pad("ui_accept") \
		and _panel.export_requests() == pad_before + 1,
		"pad.accept_export") and pad_ok
	pad_ok = _check(["pad", "focus"], _panel.handle_joy_button(JOY_BUTTON_A) \
		and _panel.export_requests() == pad_before + 2,
		"pad.joy_a_export") and pad_ok
	var cancel_before: int = _panel.export_requests()
	pad_ok = _check(["pad"], not _panel.handle_pad("ui_cancel") \
		and _panel.export_requests() == cancel_before \
		and _panel.export_focused(), "pad.cancel_unclaimed") and pad_ok

	# `_input` routes keys and joypad buttons to the focused action.
	_panel.focus_export()
	var input_before: int = _panel.export_requests()
	_panel._input(_key(KEY_ENTER))
	focus_ok = _check(["focus"], _panel.export_requests() == input_before + 1,
		"focus.input_enter_export") and focus_ok
	_panel.focus_export()
	var joy := InputEventJoypadButton.new()
	joy.button_index = JOY_BUTTON_A
	joy.pressed = true
	_panel._input(joy)
	pad_ok = _check(["pad"], _panel.export_requests() == input_before + 2,
		"pad.input_joy_export") and pad_ok
	var echo := _key(KEY_ENTER)
	echo.echo = true
	var echo_before: int = _panel.export_requests()
	_panel._input(echo)
	focus_ok = _check(["focus"], _panel.export_requests() == echo_before,
		"focus.input_echo_inert") and focus_ok

	# Unavailable state releases focus and refuses activation.
	_panel.set_status({})
	await get_tree().process_frame
	pad_ok = _check(["pad", "empty", "focus"], not _panel.export_focused() \
		and not _panel.handle_pad("ui_down") \
		and not _panel.handle_pad("ui_accept") \
		and not _panel.handle_joy_button(JOY_BUTTON_A),
		"pad.empty_unavailable") and pad_ok
	_panel.set_status(FULL_STATUS)
	await get_tree().process_frame
	focus_ok = _check(["focus"], _panel.focus_export() \
		and _panel.export_focused(), "focus.restore") and focus_ok
	_check(["focus"], focus_ok, "focus.stage")
	_check(["pad"], pad_ok, "pad.stage")


# --- i18n / pseudo / reduced motion ---------------------------------------


func _run_i18n_and_pseudo() -> void:
	var i18n_ok := true
	var button: Button = _panel.export_button()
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
		if _pseudo_text(raw_en).length() > A11Y_NAME_LIMIT:
			parity_ok = false
	i18n_ok = _check(["i18n"], parity_ok, "i18n.parity_pseudo_fit") and i18n_ok
	i18n_ok = _check(["i18n"], _i18n.missing_keys("en", "de").is_empty() \
		and _i18n.missing_keys("de", "en").is_empty(),
		"i18n.world_tables_parity") and i18n_ok

	# Deutsch labels, headers, summary, and status.
	var en_text: String = _panel.export_text()
	var resolved: String = _panel.set_locale("de")
	await get_tree().process_frame
	var de_text: String = _panel.export_text()
	var de_res: Dictionary = _panel.export_tsv()
	i18n_ok = _check(["i18n", "full", "export"], resolved == "de" \
		and button.text == "TSV exportieren" \
		and button.tooltip_text == button.text \
		and str(button.accessibility_name) \
			== "Zeitabstimmungs-TSV exportieren" \
		and str(button.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(button.accessibility_description).length() <= A11Y_DESC_LIMIT \
		and str(_panel.export_columns()[0]) == "Abschnitt" \
		and str(_panel.export_columns()[1]) == "Feld" \
		and str(_panel.export_columns()[2]) == "Wert" \
		and str(_panel.export_columns()[3]) == "Fehlend" \
		and str(_panel.export_rows()[0][1]) == "Abstimmungs-ID" \
		and str(_panel.export_rows()[9][3]) == "Enthaltungen nicht modelliert" \
		and de_text.begins_with("# Zeitabstimmung — Abstimmung offen\n") \
		and de_text != en_text \
		and not de_text.contains("!base.ui.") \
		and str(de_res.get("message", "")) \
			== "23 Abstimmungszeilen nach time_vote.tsv exportiert." \
		and _panel.copy_status_text().contains("Abstimmungszeilen"),
		"i18n.de_export") and i18n_ok

	# German integer grouping in exported values.
	_panel.set_status({
		"vote_id": 9, "state": "idle", "action": null, "initiator": "",
		"yes": 1234, "no": 12, "online": 1234, "started_tick": 0,
		"ends_tick": 0, "cooldown_until": 0, "paused": false, "clock": 1000,
		"checksum": "9999000011112222",
	})
	await get_tree().process_frame
	i18n_ok = _check(["i18n"], \
		str(_panel.export_rows()[7][2]) == "1.234" \
		and str(_panel.export_rows()[8][2]) == "12" \
		and str(_panel.export_rows()[11][2]) == "1.234" \
		and str(_panel.export_rows()[19][2]) == "1.000",
		"i18n.de_localized_numbers") and i18n_ok
	_panel.set_status(FULL_STATUS)
	await get_tree().process_frame

	_panel.set_locale("en")
	await get_tree().process_frame
	i18n_ok = _check(["i18n"], button.text == "Export TSV" \
		and _panel.export_text() == en_text, "i18n.en_restore") and i18n_ok

	# Pseudo-expanded labels/messages/a11y stay bounded.
	var pseudo_table := {}
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.time_vote"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	_panel._i18n.set_override_table(pseudo_table)
	_panel.set_locale("en")
	await get_tree().process_frame
	var pseudo_text: String = _panel.export_text()
	var pseudo_res: Dictionary = _panel.export_tsv(_base_dir.path_join("pseudo.tsv"))
	var pseudo_snap: Dictionary = _panel.accessibility_snapshot()
	i18n_ok = _check(["i18n", "export"], button.text.contains("«") \
		and not button.text.contains("!base.ui.") \
		and button.text.length() <= A11Y_NAME_LIMIT \
		and str(button.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(button.accessibility_description).length() <= A11Y_DESC_LIMIT \
		and _panel.copy_status_text().length() <= A11Y_STATUS_LIMIT \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and _panel.copy_status_label().accessibility_description.length() \
			<= A11Y_DESC_LIMIT \
		and _panel.live_region().accessibility_description.length() \
			<= A11Y_DESC_LIMIT \
		and str(pseudo_snap["export"]["name"]).length() <= A11Y_NAME_LIMIT \
		and str(pseudo_snap["export"]["description"]).length() \
			<= A11Y_NAME_LIMIT \
		and str(pseudo_snap["export_status"]["name"]).length() \
			<= A11Y_NAME_LIMIT \
		and str(pseudo_snap["export_live"]["live"]) == "polite" \
		and bool(pseudo_res.get("ok", false)) \
		and pseudo_text.contains("«") \
		and not pseudo_text.contains("!base.ui.") \
		and _panel.export_rows().size() == 23,
		"i18n.pseudo_bounds") and i18n_ok
	_panel._i18n.set_override_table({})
	_panel.set_locale("en")
	await get_tree().process_frame

	# Reduced motion: status updates are synchronous (no tween or await).
	i18n_ok = _check(["i18n"], not _panel.reduced_motion(),
		"i18n.reduced_motion_default") and i18n_ok
	_panel.set_reduced_motion(true)
	var motion_res: Dictionary = _panel.export_tsv(_base_dir.path_join("motion.tsv"))
	i18n_ok = _check(["i18n", "export"], _panel.reduced_motion() \
		and bool(motion_res.get("ok", false)) \
		and _panel.copy_status_text().contains("Exported 23 vote rows"),
		"i18n.reduced_motion_instant") and i18n_ok
	_panel.set_reduced_motion(false)
	_check(["i18n"], i18n_ok, "i18n.stage")


# --- read-only ------------------------------------------------------------


func _run_readonly() -> void:
	var readonly_ok := true
	_panel.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	_injected_mode = "ok"
	_commands.clear()
	var status_before: Dictionary = _panel._status.duplicate(true)
	var error_code_before: String = _panel._error_code
	var error_detail_before: String = _panel._error_detail
	var can_vote_before: bool = _panel._can_vote
	var is_admin_before: bool = _panel._is_admin
	var voted_id_before: int = _panel._local_voted_vote_id
	var has_status_before: bool = _panel._has_status
	var render_before: String = str(_panel.snapshot()["render"])
	var checksum_before: String = str(_panel.snapshot()["render_checksum"])
	var status_text_before: String = _panel.copy_status_text()
	var snapshot_before: String = _panel.snapshot_text()
	var export_before: String = _panel.export_text()
	var state_label_before: String = _panel._state_label.text
	var tally_label_before: String = _panel._tally_label.text
	var vote_buttons_before := "%d%d%d%d%d" % [
		int(_panel._call_pause.disabled), int(_panel._call_resume.disabled),
		int(_panel._yes.disabled), int(_panel._no.disabled),
		int(_panel._cancel.disabled),
	]

	_panel.focus_export()
	var export_req: int = _panel.export_requests()
	var key_ok: bool = _panel.handle_key(KEY_ENTER)
	var export_res: Dictionary = _panel.last_export_result()
	readonly_ok = _check(["readonly", "export"], key_ok \
		and _panel.export_requests() == export_req + 1 \
		and str(export_res.get("text", "")) == export_before \
		and _panel._status == status_before \
		and _panel._error_code == error_code_before \
		and _panel._error_detail == error_detail_before \
		and _panel._can_vote == can_vote_before \
		and _panel._is_admin == is_admin_before \
		and _panel._local_voted_vote_id == voted_id_before \
		and _panel._has_status == has_status_before \
		and str(_panel.snapshot()["render"]) == render_before \
		and str(_panel.snapshot()["render_checksum"]) == checksum_before \
		and _panel.snapshot_text() == snapshot_before \
		and _panel.export_text() == export_before \
		and _panel._state_label.text == state_label_before \
		and _panel._tally_label.text == tally_label_before \
		and vote_buttons_before == "%d%d%d%d%d" % [
			int(_panel._call_pause.disabled), int(_panel._call_resume.disabled),
			int(_panel._yes.disabled), int(_panel._no.disabled),
			int(_panel._cancel.disabled),
		] and _commands.is_empty(),
		"readonly.model_and_commands") and readonly_ok

	# Copy and pad activation also stay presentation-only.
	var copy_req: int = _panel.copy_requests()
	_panel.handle_key(KEY_C, false, true)
	var pad_req: int = _panel.export_requests()
	_panel.focus_copy()
	_panel.handle_joy_button(JOY_BUTTON_DPAD_RIGHT)
	_panel.handle_joy_button(JOY_BUTTON_A)
	readonly_ok = _check(["readonly", "copy", "pad"], \
		_panel.copy_requests() == copy_req + 1 \
		and _panel.export_requests() == pad_req + 1 \
		and _panel._status == status_before \
		and _panel._can_vote == can_vote_before \
		and _panel._is_admin == is_admin_before \
		and str(_panel.snapshot()["render_checksum"]) == checksum_before \
		and _panel.export_text() == export_before \
		and _commands.is_empty(),
		"readonly.pad_no_side_effects") and readonly_ok

	# Accessibility additions are bounded and keep existing slots.
	var snap: Dictionary = _panel.accessibility_snapshot()
	var existing_ok := true
	for key in ["title", "state", "result", "clock", "question", "initiator",
			"tally", "window", "cooldown", "call_pause", "call_resume",
			"yes", "no", "cancel", "status", "copy", "copy_status", "copy_live"]:
		if not snap.has(key):
			existing_ok = false
	readonly_ok = _check(["readonly", "i18n"], existing_ok \
		and snap.has("export") and snap.has("export_status") \
		and snap.has("export_live") \
		and str(snap["export"]["role"]) == "button" \
		and str(snap["export"]["focus_mode"]) == "all" \
		and bool(snap["export"]["reachable"]) \
		and str(snap["export"]["name"]).length() <= A11Y_NAME_LIMIT \
		and str(snap["export"]["description"]).length() <= A11Y_DESC_LIMIT \
		and str(snap["export_status"]["role"]) == "status" \
		and str(snap["export_status"]["name"]).length() <= A11Y_NAME_LIMIT \
		and str(snap["export_live"]["live"]) == "polite" \
		and str(snap["export_live"]["name"]).length() <= A11Y_NAME_LIMIT,
		"readonly.a11y_slots") and readonly_ok

	# Repeated exports stay byte-identical.
	var stable_file := _base_dir.path_join("stable.tsv")
	for _index in 3:
		_panel.export_tsv(stable_file)
	readonly_ok = _check(["readonly", "export"], \
		FileAccess.get_file_as_string(stable_file) == export_before \
		and _panel.export_text() == export_before \
		and _panel.copy_status_text() != status_text_before,
		"readonly.deterministic") and readonly_ok
	_panel.set_clipboard_writer(Callable())
	_check(["readonly"], readonly_ok, "readonly.stage")


# --- helpers --------------------------------------------------------------


func _expected_export_text(rows: Array, state: String) -> String:
	var lines := PackedStringArray()
	lines.append("# Time vote — " + state)
	var header := PackedStringArray()
	for column in ["Section", "Field", "Value", "Missing"]:
		header.append(column)
	lines.append("\t".join(header))
	for row in rows:
		var cells := PackedStringArray()
		for cell in row:
			cells.append(str(cell))
		lines.append("\t".join(cells))
	return "\n".join(lines) + "\n"


func _inject_clipboard(text: String) -> Variant:
	_injected_calls += 1
	_injected_text = text
	match _injected_mode:
		"refuse":
			return {"clipboard": false, "written": false, "reason": "no_clipboard"}
		"error":
			return {"clipboard": false, "written": false, "reason": "error"}
	return {"clipboard": true, "written": true, "reason": ""}


func _key(keycode: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.keycode = keycode
	event.pressed = true
	event.echo = false
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	return event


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


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
