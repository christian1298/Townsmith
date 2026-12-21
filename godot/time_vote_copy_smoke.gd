extends Control

## Headless contract for the time-vote panel **Copy status** action
## (docs/05 - Multiplayer.md §Time-vote client panel).
##
## Covers:
##   - a focusable Copy status button visible/enabled only while a modeled
##     time-vote status dictionary exists (hidden, disabled, non-focusable in
##     the absent/empty refusal states), with the gold focus style and bounded
##     accessibility copy;
##   - deterministic localized two-column TSV summary over the modeled fields
##     in fixed order: state, action, time, initiator, yes, no, online, window,
##     cooldown, paused, permissions, error — including `—` for absent fields,
##     localized values, formatted integers, and the stable error line;
##   - absent/empty copy refusals (no clipboard write, previous recorded text
##     preserved), headless clipboard recording, injectable clipboard success
##     and no-clipboard/error refusals;
##   - click, focused Enter/KP_Enter/Space/A, Ctrl+C, D-pad focus and pad A;
##   - EN/DE parity, placeholder parity, pseudo-expanded 120/240 bounds, and
##     RTL-safe bounded status/live-region/a11y text;
##   - read-only behavior: no `command_issued` payload, no status/permission/
##     error mutation, and an unchanged canonical render checksum.
##
## Prints:
##   TIME_VOTE_COPY status=ok checks=<n> copy=1 full=1 empty=1 focus=1 pad=1 i18n=1 readonly=1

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
const COPY_KEYS := [
	"base.ui.time_vote.copy",
	"base.ui.time_vote.copy_a11y_name",
	"base.ui.time_vote.copy_desc",
	"base.ui.time_vote.copy_status_a11y_name",
	"base.ui.time_vote.copy_live_name",
	"base.ui.time_vote.copied",
	"base.ui.time_vote.copy_clipboard_unavailable",
	"base.ui.time_vote.copy_clipboard_error",
	"base.ui.time_vote.copy_empty",
	"base.ui.time_vote.copy_absent",
	"base.ui.time_vote.copy_field_state",
	"base.ui.time_vote.copy_field_action",
	"base.ui.time_vote.copy_field_time",
	"base.ui.time_vote.copy_field_initiator",
	"base.ui.time_vote.copy_field_yes",
	"base.ui.time_vote.copy_field_no",
	"base.ui.time_vote.copy_field_online",
	"base.ui.time_vote.copy_field_window",
	"base.ui.time_vote.copy_field_cooldown",
	"base.ui.time_vote.copy_field_paused",
	"base.ui.time_vote.copy_field_permissions",
	"base.ui.time_vote.copy_field_error",
	"base.ui.time_vote.copy_value_time",
	"base.ui.time_vote.copy_value_permissions",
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
const FULL_EN_LINES := [
	"State\tVote open",
	"Action\tpause",
	"Time\t10 s",
	"Initiator\talice",
	"Yes\t1",
	"No\t0",
	"Online\t2",
	"Window\tEnds in 60 s (tick 70)",
	"Cooldown\tCooldown ready",
	"Paused\tno",
	"Permissions\tVote: yes; Admin: no",
	"Error\tNo error.",
]
const FULL_DE_LINES := [
	"Status\tAbstimmung offen",
	"Aktion\tpause",
	"Zeit\t10 s",
	"Initiator\talice",
	"Ja\t1",
	"Nein\t0",
	"Online\t2",
	"Zeitfenster\tEndet in 60 s (Tick 70)",
	"Abklingzeit\tAbklingzeit bereit",
	"Pausiert\tnein",
	"Berechtigungen\tAbstimmen: ja; Admin: nein",
	"Fehler\tKein Fehler.",
]
const PARTIAL_STATUS := {"state": "open"}
const PARTIAL_EN_LINES := [
	"State\tVote open",
	"Action\t—",
	"Time\t—",
	"Initiator\t—",
	"Yes\t—",
	"No\t—",
	"Online\t—",
	"Window\t—",
	"Cooldown\t—",
	"Paused\t—",
	"Permissions\tVote: yes; Admin: no",
	"Error\tNo error.",
]

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"copy": true,
	"full": true,
	"empty": true,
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
		printerr("TIME_VOTE_COPY_FAIL " + ", ".join(_failures))
		print("TIME_VOTE_COPY status=failed checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		get_tree().quit(1)
		return
	print((
		"TIME_VOTE_COPY status=ok checks=%d copy=%d full=%d empty=%d"
		+ " focus=%d pad=%d i18n=%d readonly=%d"
	) % [
		_checks,
		int(_groups["copy"]),
		int(_groups["full"]),
		int(_groups["empty"]),
		int(_groups["focus"]),
		int(_groups["pad"]),
		int(_groups["i18n"]),
		int(_groups["readonly"]),
	])
	get_tree().quit(0)


func _expected(lines: Array) -> String:
	return "\n".join(PackedStringArray(lines)) + "\n"


func _on_command(command: Dictionary) -> void:
	_commands.append(command.duplicate(true))


func _run() -> void:
	_i18n = WorldI18n.new("en")
	_panel = PanelScene.instantiate()
	_panel.name = "TimeVoteCopyPanel"
	add_child(_panel)
	_panel.command_issued.connect(_on_command)
	await get_tree().process_frame

	await _run_empty_and_full()
	await _run_focus_and_pad()
	await _run_i18n_and_pseudo()
	await _run_readonly()


func _run_empty_and_full() -> void:
	var button: Button = _panel.copy_button()
	var copy_ok := true
	var full_ok := true
	var empty_ok := true

	# --- absent: no status received yet ----------------------------------
	empty_ok = _check(["empty"], _panel.snapshot_text().is_empty(),
		"empty.initial_text") and empty_ok
	empty_ok = _check(["empty", "focus"], button != null \
		and not button.visible and not button.is_visible_in_tree() \
		and button.disabled and button.focus_mode == Control.FOCUS_NONE \
		and not _panel.focus_copy() and not _panel.copy_focused() \
		and not bool(_panel.snapshot().get("copy_available", true)) \
		and not bool(_panel.snapshot().get("copy_enabled", true)),
		"empty.initial_button") and empty_ok
	var req_before: int = _panel.copy_requests()
	var absent_res: Dictionary = _panel.copy_status()
	empty_ok = _check(["empty", "copy"], not bool(absent_res.get("ok", true)) \
		and str(absent_res.get("status", "")) == "empty" \
		and str(absent_res.get("reason", "")) == "absent" \
		and str(absent_res.get("text", "x")).is_empty() \
		and int(absent_res.get("rows", -1)) == 0 \
		and not bool(absent_res.get("clipboard", true)) \
		and not bool(absent_res.get("written", true)) \
		and str(absent_res.get("message", "")) \
			== "No time vote status received to copy." \
		and _panel.copy_requests() == req_before + 1 \
		and _panel.copy_status_text() \
			== "No time vote status received to copy." \
		and _panel.copy_live_text() == _panel.copy_status_text() \
		and _panel.copy_status_label().visible \
		and _panel.last_copied_text().is_empty() \
		and _injected_calls == 0,
		"empty.absent_refusal") and empty_ok

	# --- empty: status dictionary supplied but empty ---------------------
	_panel.set_status({})
	await get_tree().process_frame
	empty_ok = _check(["empty", "focus"], _panel.snapshot_text().is_empty() \
		and not button.visible and not button.is_visible_in_tree() \
		and button.disabled and button.focus_mode == Control.FOCUS_NONE \
		and not _panel.focus_copy() \
		and not bool(_panel.snapshot().get("copy_available", true)),
		"empty.empty_button_hidden") and empty_ok
	var empty_req: int = _panel.copy_requests()
	var empty_res: Dictionary = _panel.copy_status()
	empty_ok = _check(["empty", "copy"], not bool(empty_res.get("ok", true)) \
		and str(empty_res.get("status", "")) == "empty" \
		and str(empty_res.get("reason", "")) == "empty" \
		and str(empty_res.get("text", "x")).is_empty() \
		and int(empty_res.get("rows", -1)) == 0 \
		and not bool(empty_res.get("clipboard", true)) \
		and not bool(empty_res.get("written", true)) \
		and str(empty_res.get("message", "")) \
			== "No time vote status to copy." \
		and _panel.copy_requests() == empty_req + 1 \
		and _panel.copy_status_text() == "No time vote status to copy." \
		and _panel.copy_live_text() == _panel.copy_status_text() \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and _panel.last_copied_text().is_empty() \
		and _injected_calls == 0,
		"empty.empty_refusal") and empty_ok

	# --- partial model: absent fields render `—`, never fabricated zeros -
	_panel.set_permissions(true, false)
	_panel.clear_error()
	_panel.set_status(PARTIAL_STATUS)
	await get_tree().process_frame
	var partial_text := _expected(PARTIAL_EN_LINES)
	empty_ok = _check(["empty", "full"], _panel.snapshot_text() == partial_text \
		and button.visible and button.is_visible_in_tree() \
		and not button.disabled and button.focus_mode == Control.FOCUS_ALL \
		and _panel.snapshot_text().split("\t").size() == 13 \
		and _panel.snapshot_text().count("—") == 9,
		"empty.partial_absent_dashes") and empty_ok
	var partial_copy: Dictionary = _panel.copy_status()
	empty_ok = _check(["empty", "copy"], bool(partial_copy.get("ok", false)) \
		and str(partial_copy.get("status", "")) == "unavailable" \
		and str(partial_copy.get("text", "")) == partial_text \
		and int(partial_copy.get("rows", -1)) == 12 \
		and _panel.last_copied_text() == partial_text,
		"empty.partial_copy") and empty_ok

	# --- full model: deterministic TSV in fixed field order --------------
	_panel.set_permissions(true, false)
	_panel.clear_error()
	_panel.set_status(FULL_STATUS)
	await get_tree().process_frame
	var full_text := _expected(FULL_EN_LINES)
	full_ok = _check(["full", "copy"], _panel.snapshot_text() == full_text,
		"full.en_text") and full_ok
	full_ok = _check(["full"], _panel.snapshot_text().ends_with("\n") \
		and _panel.snapshot_text().split("\n").size() == 13 \
		and _panel.snapshot_text().split("\t").size() == 13 \
		and _panel.snapshot_text().find("State\t") \
			< _panel.snapshot_text().find("Action\t") \
		and _panel.snapshot_text().find("Action\t") \
			< _panel.snapshot_text().find("Time\t") \
		and _panel.snapshot_text().find("Time\t") \
			< _panel.snapshot_text().find("Initiator\t") \
		and _panel.snapshot_text().find("Initiator\t") \
			< _panel.snapshot_text().find("Yes\t") \
		and _panel.snapshot_text().find("Yes\t") \
			< _panel.snapshot_text().find("No\t") \
		and _panel.snapshot_text().find("No\t") \
			< _panel.snapshot_text().find("Online\t") \
		and _panel.snapshot_text().find("Online\t") \
			< _panel.snapshot_text().find("Window\t") \
		and _panel.snapshot_text().find("Window\t") \
			< _panel.snapshot_text().find("Cooldown\t") \
		and _panel.snapshot_text().find("Cooldown\t") \
			< _panel.snapshot_text().find("Paused\t") \
		and _panel.snapshot_text().find("Paused\t") \
			< _panel.snapshot_text().find("Permissions\t") \
		and _panel.snapshot_text().find("Permissions\t") \
			< _panel.snapshot_text().find("Error\t"),
		"full.order") and full_ok
	full_ok = _check(["full", "copy", "focus"], button.visible \
		and button.is_visible_in_tree() and not button.disabled \
		and button.focus_mode == Control.FOCUS_ALL \
		and button.has_theme_stylebox_override("focus") \
		and button.text == "Copy status" \
		and button.tooltip_text == "Copy status" \
		and str(button.accessibility_name) == "Copy time vote status" \
		and str(button.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(button.accessibility_description).length() <= A11Y_DESC_LIMIT \
		and not str(button.accessibility_name).contains("!"),
		"full.button_state") and full_ok

	# Dictionary insertion order never moves output order.
	var reversed_status := {}
	var keys: Array = FULL_STATUS.keys()
	keys.reverse()
	for key in keys:
		reversed_status[key] = FULL_STATUS[key]
	_panel.set_status(reversed_status)
	await get_tree().process_frame
	full_ok = _check(["full"], _panel.snapshot_text() == full_text,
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
	var passed_text: String = _panel.snapshot_text()
	full_ok = _check(["full"], passed_text.contains("State\tVote passed\n") \
		and passed_text.contains("Action\tresume\n") \
		and passed_text.contains("Time\t130 s\n") \
		and passed_text.contains("Initiator\tbob\n") \
		and passed_text.contains("Yes\t2\n") \
		and passed_text.contains("No\t1\n") \
		and passed_text.contains("Online\t4\n") \
		and passed_text.contains("Window\tWindow closed (tick 160)\n") \
		and passed_text.contains("Cooldown\tCooldown 90 s (until tick 220)\n") \
		and passed_text.contains("Paused\tyes\n") \
		and passed_text.contains("Permissions\tVote: yes; Admin: yes\n") \
		and passed_text.contains(
			"Error\tError: Time votes are cooling down. (vote.cooldown)\n"
		) and not passed_text.contains("server detail ignored") \
		and passed_text.split("\n").size() == 13,
		"full.passed_error") and full_ok

	# Localized integer formatting (EN grouping in the copy summary).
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
	var format_text: String = _panel.snapshot_text()
	full_ok = _check(["full"], format_text.contains("State\tNo vote yet\n") \
		and format_text.contains("Action\tnone\n") \
		and format_text.contains("Time\t1,000 s\n") \
		and format_text.contains("Initiator\tnone\n") \
		and format_text.contains("Yes\t1,234\n") \
		and format_text.contains("No\t12\n") \
		and format_text.contains("Online\t1,234\n") \
		and format_text.contains("Window\tNo active window\n") \
		and format_text.contains("Cooldown\tCooldown ready\n") \
		and format_text.contains("Paused\tno\n"),
		"full.localized_numbers") and full_ok

	# Restore full open status for clipboard/focus stages.
	_panel.set_permissions(true, false)
	_panel.clear_error()
	_panel.set_status(FULL_STATUS)
	await get_tree().process_frame

	# --- headless clipboard recording + injectable seam ------------------
	var req: int = _panel.copy_requests()
	var headless_res: Dictionary = _panel.copy_status()
	copy_ok = _check(["copy", "full"], bool(headless_res.get("ok", false)) \
		and str(headless_res.get("status", "")) == "unavailable" \
		and str(headless_res.get("reason", "")) == "headless" \
		and not bool(headless_res.get("clipboard", true)) \
		and not bool(headless_res.get("written", true)) \
		and str(headless_res.get("text", "")) == full_text \
		and int(headless_res.get("rows", -1)) == 12 \
		and int(headless_res.get("bytes", -1)) \
			== full_text.to_utf8_buffer().size() \
		and _panel.copy_requests() == req + 1 \
		and _panel.last_copied_text() == full_text \
		and str(_panel.last_copy_result().get("text", "")) == full_text \
		and _panel.copy_status_text() \
			== "Clipboard unavailable; time vote status recorded." \
		and _panel.copy_live_text() == _panel.copy_status_text() \
		and _panel.copy_status_text().length() <= A11Y_STATUS_LIMIT \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and _panel.copy_status_label().visible \
		and _injected_calls == 0,
		"copy.headless_record") and copy_ok

	_panel.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	_injected_mode = "ok"
	var seam_res: Dictionary = _panel.copy_status()
	copy_ok = _check(["copy"], bool(seam_res.get("ok", false)) \
		and str(seam_res.get("status", "")) == "copied" \
		and bool(seam_res.get("clipboard", false)) \
		and bool(seam_res.get("written", false)) \
		and str(seam_res.get("reason", "x")).is_empty() \
		and str(seam_res.get("text", "")) == full_text \
		and _injected_calls == 1 and _injected_text == full_text \
		and _panel.copy_status_text() == "Time vote status copied." \
		and _panel.copy_live_text() == "Time vote status copied." \
		and str(_panel.last_copy_result().get("status", "")) == "copied",
		"copy.seam_success") and copy_ok
	_injected_mode = "refuse"
	var refuse_res: Dictionary = _panel.copy_status()
	copy_ok = _check(["copy"], bool(refuse_res.get("ok", false)) \
		and str(refuse_res.get("status", "")) == "unavailable" \
		and str(refuse_res.get("reason", "")) == "no_clipboard" \
		and not bool(refuse_res.get("written", true)) \
		and str(refuse_res.get("text", "")) == full_text \
		and _injected_calls == 2 \
		and _panel.copy_status_text() \
			== "Clipboard unavailable; time vote status recorded.",
		"copy.seam_refusal") and copy_ok
	_injected_mode = "error"
	var error_res: Dictionary = _panel.copy_status()
	copy_ok = _check(["copy"], bool(error_res.get("ok", false)) \
		and str(error_res.get("status", "")) == "unavailable" \
		and str(error_res.get("reason", "")) == "error" \
		and not bool(error_res.get("written", true)) \
		and str(error_res.get("text", "")) == full_text \
		and _injected_calls == 3 \
		and _panel.copy_status_text() \
			== "Clipboard error; time vote status recorded." \
		and _panel.copy_live_text() == _panel.copy_status_text(),
		"copy.seam_error_refusal") and copy_ok
	_injected_mode = "bool_true"
	var bool_res: Dictionary = _panel.copy_status()
	copy_ok = _check(["copy"], bool(bool_res.get("written", false)) \
		and str(bool_res.get("status", "")) == "copied" \
		and _panel.copy_status_text() == "Time vote status copied.",
		"copy.seam_bool_true") and copy_ok
	_injected_mode = "bool_false"
	var false_res: Dictionary = _panel.copy_status()
	copy_ok = _check(["copy"], not bool(false_res.get("written", true)) \
		and str(false_res.get("status", "")) == "unavailable" \
		and str(false_res.get("reason", "")) == "no_clipboard" \
		and _panel.copy_status_text() \
			== "Clipboard unavailable; time vote status recorded.",
		"copy.seam_bool_false") and copy_ok
	_panel.set_clipboard_writer(Callable())

	# Clearing the model refuses and leaves the previous recorded text.
	var last_before: String = _panel.last_copied_text()
	_panel.set_status({})
	await get_tree().process_frame
	var cleared_res: Dictionary = _panel.copy_status()
	empty_ok = _check(["empty"], not bool(cleared_res.get("ok", true)) \
		and str(cleared_res.get("status", "")) == "empty" \
		and str(cleared_res.get("reason", "")) == "empty" \
		and str(cleared_res.get("text", "x")).is_empty() \
		and _panel.copy_status_text() == "No time vote status to copy." \
		and _panel.last_copied_text() == last_before \
		and not last_before.is_empty(),
		"empty.clear_refusal") and empty_ok

	# Restore full model for focus/pad/i18n/readonly stages.
	_panel.set_permissions(true, false)
	_panel.clear_error()
	_panel.set_status(FULL_STATUS)
	await get_tree().process_frame
	_check(["copy"], copy_ok, "copy.stage")
	_check(["full"], full_ok, "full.stage")
	_check(["empty"], empty_ok, "empty.stage")


func _run_focus_and_pad() -> void:
	var button: Button = _panel.copy_button()
	var focus_ok := true
	var pad_ok := true

	focus_ok = _check(["focus"], _panel.focus_copy() and _panel.copy_focused() \
		and button.has_focus(), "focus.grab") and focus_ok
	var req_before: int = _panel.copy_requests()
	button.pressed.emit()
	focus_ok = _check(["focus", "copy"], _panel.copy_requests() == req_before + 1,
		"focus.click_copy") and focus_ok

	for keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
		_panel.focus_copy()
		var before: int = _panel.copy_requests()
		var handled: bool = _panel.handle_key(keycode, false, false)
		focus_ok = _check(["focus", "copy"], handled \
			and _panel.copy_requests() == before + 1 \
			and _panel.copy_focused(), "focus.key%02d_copy" % keycode) \
			and focus_ok
	# Shift modifiers never trigger the focused activation binding.
	_panel.focus_copy()
	var shifted_before: int = _panel.copy_requests()
	focus_ok = _check(["focus"], not _panel.handle_key(KEY_A, true, false) \
		and _panel.copy_requests() == shifted_before,
		"focus.shift_a_not_bound") and focus_ok

	# Ctrl+C copies from button focus or no focus; Ctrl+Shift+C/bare C inert.
	button.release_focus()
	var ctrl_before: int = _panel.copy_requests()
	focus_ok = _check(["focus", "copy"], _panel.handle_key(KEY_C, false, true) \
		and _panel.copy_requests() == ctrl_before + 1,
		"focus.ctrl_c") and focus_ok
	var shift_c_before: int = _panel.copy_requests()
	focus_ok = _check(["focus"], not _panel.handle_key(KEY_C, true, true) \
		and not _panel.handle_key(KEY_C, false, false) \
		and _panel.copy_requests() == shift_c_before,
		"focus.ctrl_shift_c_and_bare_c") and focus_ok
	var input_before: int = _panel.copy_requests()
	_panel._input(_key(KEY_C, true))
	focus_ok = _check(["focus", "copy"], _panel.copy_requests() == input_before + 1,
		"focus.input_ctrl_c") and focus_ok
	# Non-pressed/echo key events stay inert.
	var echo_before: int = _panel.copy_requests()
	var echo := _key(KEY_C, true)
	echo.echo = true
	_panel._input(echo)
	focus_ok = _check(["focus"], _panel.copy_requests() == echo_before,
		"focus.input_echo_inert") and focus_ok

	# Pad D-pad focuses Copy; A accepts; cancel passes through.
	button.release_focus()
	pad_ok = _check(["pad", "focus"], _panel.handle_joy_button(
		JOY_BUTTON_DPAD_DOWN
	) and _panel.copy_focused(), "pad.dpad_focus") and pad_ok
	var pad_before: int = _panel.copy_requests()
	pad_ok = _check(["pad", "copy"], _panel.handle_pad("ui_accept") \
		and _panel.copy_requests() == pad_before + 1,
		"pad.accept_copy") and pad_ok
	pad_ok = _check(["pad", "copy"], _panel.handle_joy_button(JOY_BUTTON_A) \
		and _panel.copy_requests() == pad_before + 2,
		"pad.joy_a_copy") and pad_ok
	button.release_focus()
	pad_ok = _check(["pad", "focus"], _panel.handle_pad("ui_right") \
		and _panel.copy_focused() \
		and _panel.handle_joy_button(JOY_BUTTON_DPAD_LEFT) \
		and _panel.copy_focused(), "pad.dpad_horizontal") and pad_ok
	var cancel_before: int = _panel.copy_requests()
	pad_ok = _check(["pad"], not _panel.handle_pad("ui_cancel") \
		and _panel.copy_requests() == cancel_before \
		and _panel.copy_focused(), "pad.cancel_unclaimed") and pad_ok
	# Joypad event routing through `_input`.
	button.release_focus()
	var joy_event := InputEventJoypadButton.new()
	joy_event.button_index = JOY_BUTTON_DPAD_DOWN
	joy_event.pressed = true
	_panel._input(joy_event)
	pad_ok = _check(["pad", "focus"], _panel.copy_focused(),
		"pad.input_joy_focus") and pad_ok

	# Unavailable state releases Copy focus and refuses pad accept.
	_panel.set_status({})
	await get_tree().process_frame
	pad_ok = _check(["pad", "empty", "focus"], not _panel.copy_focused() \
		and not _panel.handle_pad("ui_down") \
		and not _panel.handle_pad("ui_accept") \
		and not _panel.handle_joy_button(JOY_BUTTON_A),
		"pad.empty_unavailable") and pad_ok
	# Restore status and focus again.
	_panel.set_status(FULL_STATUS)
	await get_tree().process_frame
	pad_ok = _check(["pad", "focus"], _panel.focus_copy() and _panel.copy_focused(),
		"pad.restored_focus") and pad_ok
	_check(["focus"], focus_ok, "focus.stage")
	_check(["pad"], pad_ok, "pad.stage")


func _run_i18n_and_pseudo() -> void:
	var button: Button = _panel.copy_button()
	var i18n_ok := true
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	var de_rows: Dictionary = WorldI18n.TABLES.get("de", {})

	# Key parity, placeholders, and pseudo-length acceptance.
	var parity_ok := true
	for key in COPY_KEYS:
		var raw_en := str(en_rows.get(key, ""))
		var raw_de := str(de_rows.get(key, ""))
		if raw_en.is_empty() or raw_de.is_empty():
			parity_ok = false
		if _placeholders(raw_en) != _placeholders(raw_de):
			parity_ok = false
		if _pseudo_text(raw_en).length() > A11Y_NAME_LIMIT:
			parity_ok = false
		if raw_de.length() > A11Y_DESC_LIMIT:
			parity_ok = false
	i18n_ok = _check(["i18n"], parity_ok, "i18n.parity_pseudo_fit") and i18n_ok
	i18n_ok = _check(["i18n"], _i18n.missing_keys("en", "de").is_empty() \
		and _i18n.missing_keys("de", "en").is_empty(),
		"i18n.world_tables_parity") and i18n_ok

	# Deutsch labels, summary text, and bounded feedback.
	var resolved: String = _panel.set_locale("de")
	await get_tree().process_frame
	var de_text := _expected(FULL_DE_LINES)
	var de_copy: Dictionary = _panel.copy_status()
	i18n_ok = _check(["i18n", "full", "copy"], resolved == "de" \
		and button.text == "Status kopieren" \
		and button.tooltip_text == button.text \
		and str(button.accessibility_name) == "Zeitabstimmungsstatus kopieren" \
		and str(button.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(button.accessibility_description).length() <= A11Y_DESC_LIMIT \
		and _panel.snapshot_text() == de_text \
		and _panel.snapshot_text() != _expected(FULL_EN_LINES) \
		and str(de_copy.get("text", "")) == de_text \
		and bool(de_copy.get("ok", false)) \
		and _panel.copy_status_text() \
			== "Zwischenablage nicht verfügbar; Zeitabstimmungsstatus erfasst." \
		and _panel.copy_live_text() == _panel.copy_status_text() \
		and _panel.copy_status_text().length() <= A11Y_STATUS_LIMIT \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and not _panel.snapshot_text().contains("!base.ui."),
		"i18n.de_snapshot") and i18n_ok

	# German integer grouping in copied values.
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
	var de_format: String = _panel.snapshot_text()
	i18n_ok = _check(["i18n"], de_format.contains("Zeit\t1.000 s\n") \
		and de_format.contains("Ja\t1.234\n") \
		and de_format.contains("Nein\t12\n") \
		and de_format.contains("Online\t1.234\n") \
		and de_format.contains("Status\tKeine Abstimmung\n"),
		"i18n.de_localized_numbers") and i18n_ok
	_panel.set_status(FULL_STATUS)
	await get_tree().process_frame

	# Back to EN.
	_panel.set_locale("en")
	await get_tree().process_frame
	i18n_ok = _check(["i18n"], button.text == "Copy status" \
		and _panel.snapshot_text() == _expected(FULL_EN_LINES),
		"i18n.en_restore") and i18n_ok

	# Pseudo-expanded labels/messages/summary/a11y stay bounded.
	var pseudo_table := {}
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.time_vote"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	_panel._i18n.set_override_table(pseudo_table)
	_panel.set_locale("en")
	await get_tree().process_frame
	var pseudo_copy: Dictionary = _panel.copy_status()
	var pseudo_snap: Dictionary = _panel.accessibility_snapshot()
	var pseudo_text: String = _panel.snapshot_text()
	var expected_pseudo_line := "%s\t%s" % [
		_pseudo_text("State"), _pseudo_text("Vote open"),
	]
	i18n_ok = _check(["i18n", "copy"], button.text.contains("«") \
		and not button.text.contains("!base.ui.") \
		and button.text.length() <= A11Y_NAME_LIMIT \
		and str(button.accessibility_name).contains("«") \
		and str(button.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(button.accessibility_description).contains("«") \
		and str(button.accessibility_description).length() <= A11Y_DESC_LIMIT \
		and _panel.copy_status_text().contains("«") \
		and not _panel.copy_status_text().contains("!base.ui.") \
		and _panel.copy_status_text().length() <= A11Y_STATUS_LIMIT \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and _panel.copy_status_label().accessibility_description.length() \
			<= A11Y_DESC_LIMIT \
		and _panel.live_region().accessibility_description.length() \
			<= A11Y_DESC_LIMIT \
		and str(pseudo_snap["copy"]["name"]).length() <= A11Y_NAME_LIMIT \
		and str(pseudo_snap["copy"]["description"]).length() <= A11Y_DESC_LIMIT \
		and str(pseudo_snap["copy_status"]["name"]).length() <= A11Y_NAME_LIMIT \
		and str(pseudo_snap["copy_status"]["description"]).length() \
			<= A11Y_DESC_LIMIT \
		and str(pseudo_snap["copy_live"]["name"]).length() <= A11Y_NAME_LIMIT \
		and str(pseudo_snap["copy_live"]["live"]) == "polite" \
		and bool(pseudo_copy.get("ok", false)) \
		and str(pseudo_copy.get("text", "")) == pseudo_text \
		and pseudo_text.contains("«") \
		and pseudo_text.contains(expected_pseudo_line) \
		and not pseudo_text.contains("!base.ui.") \
		and pseudo_text.split("\n").size() == 13,
		"i18n.pseudo_bounds") and i18n_ok
	_panel._i18n.set_override_table({})
	_panel.set_locale("en")
	await get_tree().process_frame
	i18n_ok = _check(["i18n", "full"], button.text == "Copy status" \
		and _panel.snapshot_text() == _expected(FULL_EN_LINES),
		"i18n.pseudo_restore") and i18n_ok
	_check(["i18n"], i18n_ok, "i18n.stage")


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
	var text_before: String = _panel.snapshot_text()
	var state_text_before: String = _panel._state_label.text
	var tally_text_before: String = _panel._tally_label.text
	var copy_req: int = _panel.copy_requests()
	_panel.focus_copy()
	var handle_ok: bool = _panel.handle_key(KEY_C, false, true)
	var result: Dictionary = _panel._last_copy_result
	readonly_ok = _check(["readonly", "copy"], handle_ok \
		and _panel.copy_requests() == copy_req + 1 \
		and str(result.get("text", "")) == text_before \
		and _injected_calls > 0 and _injected_text == text_before \
		and _panel._status == status_before \
		and _panel._error_code == error_code_before \
		and _panel._error_detail == error_detail_before \
		and _panel._can_vote == can_vote_before \
		and _panel._is_admin == is_admin_before \
		and _panel._local_voted_vote_id == voted_id_before \
		and _panel._has_status == has_status_before \
		and str(_panel.snapshot()["render"]) == render_before \
		and str(_panel.snapshot()["render_checksum"]) == checksum_before \
		and _panel.snapshot_text() == text_before \
		and _panel._state_label.text == state_text_before \
		and _panel._tally_label.text == tally_text_before \
		and _commands.is_empty(),
		"readonly.model_and_commands") and readonly_ok

	# Pad activation also stays presentation-only.
	var pad_before: int = _panel.copy_requests()
	_panel.focus_copy()
	var pad_ok: bool = _panel.handle_joy_button(JOY_BUTTON_A)
	readonly_ok = _check(["readonly", "pad", "copy"], pad_ok \
		and _panel.copy_requests() == pad_before + 1 \
		and _panel._status == status_before \
		and _panel._can_vote == can_vote_before \
		and _panel._is_admin == is_admin_before \
		and str(_panel.snapshot()["render_checksum"]) == checksum_before \
		and _panel.snapshot_text() == text_before \
		and _commands.is_empty(),
		"readonly.pad_no_side_effects") and readonly_ok

	# Accessibility additions are bounded and do not replace existing slots.
	var snap: Dictionary = _panel.accessibility_snapshot()
	var existing_ok := true
	for key in ["title", "state", "result", "clock", "question", "initiator",
			"tally", "window", "cooldown", "call_pause", "call_resume",
			"yes", "no", "cancel", "status"]:
		if not snap.has(key):
			existing_ok = false
	readonly_ok = _check(["readonly", "i18n"], existing_ok \
		and snap.has("copy") and snap.has("copy_status") \
		and snap.has("copy_live") \
		and str(snap["copy"]["role"]) == "button" \
		and str(snap["copy"]["focus_mode"]) == "all" \
		and bool(snap["copy"]["reachable"]) \
		and str(snap["copy"]["name"]).length() <= A11Y_NAME_LIMIT \
		and str(snap["copy"]["description"]).length() <= A11Y_DESC_LIMIT \
		and str(snap["copy_status"]["role"]) == "status" \
		and str(snap["copy_status"]["name"]).length() <= A11Y_NAME_LIMIT \
		and str(snap["copy_status"]["description"]).length() <= A11Y_DESC_LIMIT \
		and str(snap["copy_live"]["live"]) == "polite" \
		and str(snap["copy_live"]["name"]).length() <= A11Y_NAME_LIMIT,
		"readonly.a11y_slots") and readonly_ok
	_check(["readonly"], readonly_ok, "readonly.stage")


func _inject_clipboard(text: String) -> Variant:
	_injected_calls += 1
	_injected_text = text
	match _injected_mode:
		"refuse":
			return {"clipboard": false, "written": false, "reason": "no_clipboard"}
		"error":
			return {"clipboard": false, "written": false, "reason": "error"}
		"bool_false":
			return false
		"bool_true":
			return true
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
