extends Control

## Headless contract for the read-only server status panel **Copy snapshot**
## action (docs/05 §Server status panel).
##
## Covers:
##   - a focusable Copy snapshot button visible/enabled only while a modeled
##     server status exists, with the gold focus style and bounded a11y copy;
##   - deterministic localized key/value snapshot text over every modeled
##     server status field in fixed row order, including negative balance,
##     locale-formatted integers, paused/running, on/off, checksum, and `—`
##     for absent fields in an injected partial state;
##   - injectable empty/absent states that refuse without a clipboard write;
##   - headless clipboard recording plus injectable writer success/refusal;
##   - focused Enter/Space/A, click, Ctrl+C, and pad D-pad/A activation;
##   - EN/DE labels/messages/snapshot parity and pseudo-expanded 120/240 bounds;
##   - read-only behavior: copying never touches the status model, socket, or
##     any existing SERVER_STATUS_PANEL marker/A11Y check count.
##
## Prints:
##   SERVER_STATUS_COPY status=ok checks=<n> copy=1 full=1 empty=1 focus=1 pad=1 readonly=1

const ServerStatusPanel = preload("res://server_status_panel.gd")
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
	"base.ui.server_status.copy",
	"base.ui.server_status.a11y_name",
	"base.ui.server_status.copy_desc",
	"base.ui.server_status.a11y_status_name",
	"base.ui.server_status.a11y_live_name",
	"base.ui.server_status.copied",
	"base.ui.server_status.copy_clipboard_unavailable",
	"base.ui.server_status.copy_empty",
	"base.ui.server_status.snapshot.line",
	"base.ui.server_status.field.tick",
	"base.ui.server_status.field.population",
	"base.ui.server_status.field.balance",
	"base.ui.server_status.field.roads",
	"base.ui.server_status.field.buildings",
	"base.ui.server_status.field.settlements",
	"base.ui.server_status.field.placements",
	"base.ui.server_status.field.online",
	"base.ui.server_status.field.chat_seq",
	"base.ui.server_status.field.locks",
	"base.ui.server_status.field.lock_lease",
	"base.ui.server_status.field.retain_locks",
	"base.ui.server_status.field.time",
	"base.ui.server_status.field.checksum",
	"base.ui.server_status.value.paused",
	"base.ui.server_status.value.running",
	"base.ui.server_status.value.on",
	"base.ui.server_status.value.off",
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
const FULL_EN_LINES := [
	"Tick: 42",
	"Population: 1,234",
	"Balance: -1,234",
	"Roads: 7",
	"Buildings: 3",
	"Settlements: 1",
	"Placements: 5",
	"Online: 2",
	"Chat sequence: 9",
	"Locks: 4",
	"Lock lease: 600",
	"Retain locks: on",
	"Time: Paused",
	"Checksum: 0123456789abcdef",
]
const FULL_DE_LINES := [
	"Tick: 42",
	"Bevölkerung: 1.234",
	"Kontostand: -1.234",
	"Straßen: 7",
	"Gebäude: 3",
	"Siedlungen: 1",
	"Platzierungen: 5",
	"Online: 2",
	"Chat-Folge: 9",
	"Sperren: 4",
	"Sperrfrist: 600",
	"Sperren behalten: an",
	"Zeit: Pausiert",
	"Prüfsumme: 0123456789abcdef",
]
const PARTIAL_STATE := {
	"tick": 7,
	"checksum": "fedcba9876543210",
}
const PARTIAL_EN_LINES := [
	"Tick: 7",
	"Population: —",
	"Balance: —",
	"Roads: —",
	"Buildings: —",
	"Settlements: —",
	"Placements: —",
	"Online: —",
	"Chat sequence: —",
	"Locks: —",
	"Lock lease: —",
	"Retain locks: —",
	"Time: —",
	"Checksum: fedcba9876543210",
]
const EXISTING_SNAPSHOT_KEYS := [
	"title", "tick", "population", "balance", "roads", "buildings",
	"settlements", "placements", "online", "chat_seq", "locks", "time",
	"checksum", "status",
]

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"copy": true,
	"full": true,
	"empty": true,
	"focus": true,
	"pad": true,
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
		printerr("SERVER_STATUS_COPY_FAIL " + ", ".join(_failures))
		print(
			"SERVER_STATUS_COPY status=failed checks=%d problem=%s"
			% [_checks, _failures[0]]
		)
		get_tree().quit(1)
		return
	print(
		(
			"SERVER_STATUS_COPY status=ok checks=%d copy=%d full=%d"
			+ " empty=%d focus=%d pad=%d readonly=%d"
		)
		% [
			_checks,
			int(_groups["copy"]),
			int(_groups["full"]),
			int(_groups["empty"]),
			int(_groups["focus"]),
			int(_groups["pad"]),
			int(_groups["readonly"]),
		]
	)
	get_tree().quit(0)


func _expected(lines: Array) -> String:
	return "\n".join(lines) + "\n"


func _run() -> void:
	_i18n = WorldI18n.new("en")
	_panel = ServerStatusPanel.new()
	_panel.name = "ServerStatusCopyPanel"
	_panel.set_manual_mode(true)
	_panel.configure(_i18n)
	add_child(_panel)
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

	# --- initial absent/empty state ----------------------------------------
	empty_ok = _check(["empty"], _panel.snapshot_text().is_empty(),
		"empty.initial_text") and empty_ok
	empty_ok = _check(["empty", "focus"], button != null \
		and not button.visible and not button.is_visible_in_tree() \
		and button.disabled and button.focus_mode == Control.FOCUS_NONE \
		and not _panel.focus_copy() and not _panel.copy_focused(),
		"empty.initial_button") and empty_ok
	var empty_req: int = _panel.copy_requests()
	var empty_res: Dictionary = _panel.copy_snapshot()
	empty_ok = _check(["empty", "copy"], not bool(empty_res.get("ok", true)) \
		and str(empty_res.get("status", "")) == "empty" \
		and str(empty_res.get("reason", "")) == "empty" \
		and str(empty_res.get("text", "x")).is_empty() \
		and int(empty_res.get("rows", -1)) == 0 \
		and not bool(empty_res.get("clipboard", true)) \
		and not bool(empty_res.get("written", true)) \
		and str(empty_res.get("message", "")) == "No server status to copy." \
		and _panel.copy_requests() == empty_req + 1 \
		and _panel.copy_status_text() == "No server status to copy." \
		and _panel.copy_live_text() == "No server status to copy." \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and _panel.live_region().accessibility_live == 1 \
		and _panel.last_copied_text().is_empty() \
		and _injected_calls == 0,
		"empty.initial_copy") and empty_ok

	# --- full model ---------------------------------------------------------
	_panel.inject_snapshot_state(FULL_STATE)
	await get_tree().process_frame
	var full_text := _expected(FULL_EN_LINES)
	full_ok = _check(["full", "copy"], _panel.snapshot_text() == full_text,
		"full.en_text") and full_ok
	full_ok = _check(["full"], _panel.snapshot_text().split("\n").size() == 15 \
		and _panel.snapshot_text().ends_with("\n") \
		and _panel.snapshot_text().find("Tick: 42") \
			< _panel.snapshot_text().find("Population: 1,234") \
		and _panel.snapshot_text().find("Lock lease: 600") \
			< _panel.snapshot_text().find("Retain locks: on") \
		and _panel.snapshot_text().find("Time: Paused") \
			< _panel.snapshot_text().find("Checksum: 0123456789abcdef"),
		"full.order") and full_ok
	full_ok = _check(["full", "copy", "focus"], button.visible \
		and button.is_visible_in_tree() and not button.disabled \
		and button.focus_mode == Control.FOCUS_ALL \
		and button.has_theme_stylebox_override("focus") \
		and button.text == "Copy snapshot" \
		and button.tooltip_text == "Copy snapshot" \
		and str(button.accessibility_name) == "Copy server status snapshot" \
		and str(button.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(button.accessibility_description).length() <= A11Y_DESC_LIMIT \
		and str(button.accessibility_description).contains("read-only") \
		and not str(button.accessibility_name).contains("!"),
		"full.button_state") and full_ok

	# Key insertion order must not move output order.
	var reversed_state := {}
	var keys: Array = FULL_STATE.keys()
	keys.reverse()
	for key in keys:
		reversed_state[key] = FULL_STATE[key]
	_panel.inject_snapshot_state(reversed_state)
	full_ok = _check(["full"], _panel.snapshot_text() == full_text,
		"full.deterministic_order") and full_ok

	# Alternate modeled booleans and a zero lease.
	var alternate := FULL_STATE.duplicate(true)
	alternate["paused"] = false
	alternate["retain_locks"] = false
	alternate["lock_lease_ticks"] = 0
	_panel.inject_snapshot_state(alternate)
	var alt_text: String = _panel.snapshot_text()
	full_ok = _check(["full"], alt_text.contains("Lock lease: 0\n") \
		and alt_text.contains("Retain locks: off\n") \
		and alt_text.contains("Time: Running\n")
		and not alt_text.contains("Paused")
		and not alt_text.contains("Retain locks: on"),
		"full.alternate_booleans") and full_ok
	_panel.inject_snapshot_state(FULL_STATE)

	# Headless default records the exact text and reports unavailable honestly.
	var req_before: int = _panel.copy_requests()
	var headless_res: Dictionary = _panel.copy_snapshot()
	copy_ok = _check(["copy", "full"], bool(headless_res.get("ok", false)) \
		and str(headless_res.get("status", "")) == "unavailable" \
		and str(headless_res.get("reason", "")) == "headless" \
		and not bool(headless_res.get("clipboard", true)) \
		and not bool(headless_res.get("written", true)) \
		and str(headless_res.get("text", "")) == full_text \
		and int(headless_res.get("rows", -1)) == 14 \
		and _panel.copy_requests() == req_before + 1 \
		and _panel.last_copied_text() == full_text \
		and str(_panel.last_copy_result().get("text", "")) == full_text \
		and _panel.copy_status_text() == "Clipboard unavailable; snapshot recorded." \
		and _panel.copy_live_text() == _panel.copy_status_text() \
		and _panel.copy_status_text().length() <= A11Y_STATUS_LIMIT \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and _panel.copy_status_label().visible \
		and _injected_calls == 0,
		"copy.headless_record") and copy_ok

	# --- injected clipboard writer: success and refusal --------------------
	_panel.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	_injected_mode = "ok"
	var seam_res: Dictionary = _panel.copy_snapshot()
	copy_ok = _check(["copy"], bool(seam_res.get("ok", false)) \
		and str(seam_res.get("status", "")) == "copied" \
		and bool(seam_res.get("clipboard", false)) \
		and bool(seam_res.get("written", false)) \
		and str(seam_res.get("reason", "x")).is_empty() \
		and str(seam_res.get("text", "")) == full_text \
		and _injected_calls == 1 and _injected_text == full_text \
		and _panel.copy_status_text() == "Snapshot copied." \
		and _panel.copy_live_text() == "Snapshot copied." \
		and str(_panel.last_copy_result().get("status", "")) == "copied",
		"copy.seam_success") and copy_ok
	_injected_mode = "refuse"
	var refuse_res: Dictionary = _panel.copy_snapshot()
	copy_ok = _check(["copy"], bool(refuse_res.get("ok", false)) \
		and str(refuse_res.get("status", "")) == "unavailable" \
		and str(refuse_res.get("reason", "")) == "no_clipboard" \
		and not bool(refuse_res.get("written", true)) \
		and str(refuse_res.get("text", "")) == full_text \
		and _injected_calls == 2 \
		and _panel.copy_status_text() == "Clipboard unavailable; snapshot recorded.",
		"copy.seam_refusal") and copy_ok
	_injected_mode = "bool_true"
	var bool_res: Dictionary = _panel.copy_snapshot()
	copy_ok = _check(["copy"], bool(bool_res.get("written", false)) \
		and str(bool_res.get("status", "")) == "copied" \
		and _panel.copy_status_text() == "Snapshot copied.",
		"copy.seam_bool_true") and copy_ok
	_panel.set_clipboard_writer(Callable())

	# --- empty/absent injection after a prior copy -------------------------
	var last_before: String = _panel.last_copied_text()
	var calls_before: int = _injected_calls
	_panel.inject_snapshot_state(PARTIAL_STATE)
	var partial_text := _expected(PARTIAL_EN_LINES)
	empty_ok = _check(["empty", "full"], _panel.snapshot_text() == partial_text \
		and button.visible and not button.disabled,
		"empty.partial_absent_dashes") and empty_ok
	var partial_copy: Dictionary = _panel.copy_snapshot()
	empty_ok = _check(["empty", "copy"], bool(partial_copy.get("ok", false)) \
		and str(partial_copy.get("text", "")) == partial_text \
		and _panel.last_copied_text() == partial_text \
		and _panel.copy_status_text() == "Clipboard unavailable; snapshot recorded.",
		"empty.partial_copy") and empty_ok
	_panel.inject_snapshot_state({})
	await get_tree().process_frame
	empty_ok = _check(["empty", "focus"], _panel.snapshot_text().is_empty() \
		and not button.visible and button.disabled \
		and button.focus_mode == Control.FOCUS_NONE \
		and not _panel.copy_focused(),
		"empty.clear_absent") and empty_ok
	var cleared_res: Dictionary = _panel.copy_snapshot()
	empty_ok = _check(["empty"], not bool(cleared_res.get("ok", true)) \
		and str(cleared_res.get("status", "")) == "empty" \
		and str(cleared_res.get("text", "x")).is_empty() \
		and _panel.copy_status_text() == "No server status to copy." \
		and _panel.last_copied_text() == partial_text \
		and _injected_calls == calls_before \
		and not last_before.is_empty(),
		"empty.clear_refusal") and empty_ok

	# Restore the full model for focus/i18n/readonly stages.
	_panel.inject_snapshot_state(FULL_STATE)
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
	var req: int = _panel.copy_requests()
	var ann_click: int = _panel.copy_requests()
	button.pressed.emit()
	focus_ok = _check(["focus", "copy"], _panel.copy_requests() == ann_click + 1,
		"focus.click_copy") and focus_ok

	for keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
		_panel.focus_copy()
		var before: int = _panel.copy_requests()
		var handled: bool = _panel.handle_key(keycode, false, false)
		focus_ok = _check(["focus", "copy"], handled \
			and _panel.copy_requests() == before + 1 \
			and _panel.copy_focused(),
			"focus.key%02d_copy" % keycode) and focus_ok
	# Shift modifiers do not trigger the action binding.
	_panel.focus_copy()
	var shifted_before: int = _panel.copy_requests()
	focus_ok = _check(["focus"], not _panel.handle_key(KEY_A, true, false) \
		and _panel.copy_requests() == shifted_before,
		"focus.shift_a_not_bound") and focus_ok

	# Ctrl+C copies from button focus or no focus; Ctrl+Shift+C bare C stay inert.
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
	focus_ok = _check(["focus"], _panel.copy_requests() == req + 7,
		"focus.total_copy_requests") and focus_ok

	# Pad D-pad focuses the action; A accepts; cancel passes through.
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
	# Clearing the model releases Copy focus and refuses pad accept.
	_panel.focus_copy()
	_panel.inject_snapshot_state({})
	pad_ok = _check(["pad", "empty", "focus"], not _panel.copy_focused() \
		and not _panel.handle_pad("ui_down") \
		and not _panel.handle_pad("ui_accept") \
		and not _panel.handle_joy_button(JOY_BUTTON_A),
		"pad.empty_unavailable") and pad_ok
	# Re-focus on the next modeled snapshot.
	_panel.inject_snapshot_state(FULL_STATE)
	await get_tree().process_frame
	pad_ok = _check(["pad", "focus"], _panel.focus_copy() and _panel.copy_focused(),
		"pad.restored_focus") and pad_ok
	_check(["focus"], focus_ok, "focus.stage")
	_check(["pad"], pad_ok, "pad.stage")


func _run_i18n_and_pseudo() -> void:
	var button: Button = _panel.copy_button()
	var copy_ok := true

	# Key parity, placeholders, and global pseudo-length acceptance.
	var parity_ok := true
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	var de_rows: Dictionary = WorldI18n.TABLES.get("de", {})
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
	copy_ok = _check(["copy"], parity_ok, "i18n.parity_pseudo_fit") and copy_ok
	copy_ok = _check(["copy"], _i18n.missing_keys("en", "de").is_empty() \
		and _i18n.missing_keys("de", "en").is_empty(),
		"i18n.world_tables_parity") and copy_ok

	# Deutsch labels, snapshot text, and bounded feedback.
	var resolved: String = _panel.set_locale("de")
	var de_text := _expected(FULL_DE_LINES)
	var de_copy: Dictionary = _panel.copy_snapshot()
	copy_ok = _check(["copy", "full"], resolved == "de" \
		and button.text == "Momentaufnahme kopieren" \
		and button.tooltip_text == button.text \
		and str(button.accessibility_name) == "Serverstatus-Momentaufnahme kopieren" \
		and str(button.accessibility_name).length() <= A11Y_NAME_LIMIT \
		and str(button.accessibility_description).length() <= A11Y_DESC_LIMIT \
		and str(button.accessibility_description).contains("Momentaufnahme") \
		and _panel.snapshot_text() == de_text \
		and _panel.snapshot_text() != _expected(FULL_EN_LINES) \
		and str(de_copy.get("text", "")) == de_text \
		and bool(de_copy.get("ok", false)) \
		and _panel.copy_status_text() \
			== "Zwischenablage nicht verfügbar; Momentaufnahme erfasst." \
		and _panel.copy_live_text() == _panel.copy_status_text() \
		and _panel.copy_status_text().length() <= A11Y_STATUS_LIMIT \
		and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT \
		and not _panel.snapshot_text().contains("!base.ui."),
		"i18n.de_snapshot") and copy_ok

	# Back to EN through configure; locale_changed refresh works too.
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	copy_ok = _check(["copy"], button.text == "Copy snapshot" \
		and _panel.snapshot_text() == _expected(FULL_EN_LINES),
		"i18n.configure_en_restore") and copy_ok

	# Pseudo-expanded labels/status/live/a11y stay bounded.
	var pseudo_table := {}
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.server_status"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	_i18n.set_override_table(pseudo_table)
	_panel.configure(_i18n)
	await get_tree().process_frame
	var pseudo_copy: Dictionary = _panel.copy_snapshot()
	var pseudo_snap: Dictionary = _panel.accessibility_snapshot()
	var pseudo_text: String = _panel.snapshot_text()
	copy_ok = _check(["copy"], button.text.contains("«") \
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
		and str(pseudo_snap.get("copy", "")).length() <= A11Y_NAME_LIMIT \
		and str(pseudo_snap.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT \
		and str(pseudo_snap.get("copy_status", "")).length() <= A11Y_STATUS_LIMIT \
		and str(pseudo_snap.get("copy_live", "")).length() <= A11Y_LIVE_LIMIT \
		and str(pseudo_snap.get("copy_live_name", "")).length() \
			<= A11Y_NAME_LIMIT \
		and bool(pseudo_copy.get("ok", false)) \
		and str(pseudo_copy.get("text", "")) == pseudo_text \
		and pseudo_text.contains("«") \
		and pseudo_text.contains(_pseudo_text("Tick") + ": 42") \
		and not pseudo_text.contains("!base.ui.") \
		and _panel.snapshot_text().split("\n").size() == 15,
		"i18n.pseudo_bounds") and copy_ok
	_i18n.set_override_table({})
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	await get_tree().process_frame
	copy_ok = _check(["copy", "full"], button.text == "Copy snapshot" \
		and _panel.snapshot_text() == _expected(FULL_EN_LINES),
		"i18n.pseudo_restore") and copy_ok
	_check(["copy"], copy_ok, "i18n.stage")


func _run_readonly() -> void:
	var readonly_ok := true
	var status_before: Dictionary = _panel._status.duplicate(true)
	var checksum_before: String = _panel._checksum
	var paused_before: bool = _panel._paused
	var lease_before: int = _panel._lock_lease_ticks
	var retain_before: bool = _panel._retain_locks
	var text_before: String = _panel.snapshot_text()
	var copy_req: int = _panel.copy_requests()
	_panel.focus_copy()
	var handle_ok: bool = _panel.handle_key(KEY_C, false, true)
	var result: Dictionary = _panel._last_copy_result
	readonly_ok = _check(["readonly", "copy"], handle_ok \
		and _panel.copy_requests() == copy_req + 1 \
		and str(result.get("text", "")) == text_before \
		and _panel._status == status_before \
		and _panel._checksum == checksum_before \
		and _panel._paused == paused_before \
		and _panel._lock_lease_ticks == lease_before \
		and _panel._retain_locks == retain_before \
		and _panel.snapshot_text() == text_before \
		and _panel._peer == null \
		and int(_panel._frames_sent) == 0 \
		and int(_panel._frames_received) == 0 \
		and int(_panel._polls_done) == 0,
		"readonly.model_and_socket") and readonly_ok
	var snap: Dictionary = _panel.accessibility_snapshot()
	var existing_keys_ok := true
	for key in EXISTING_SNAPSHOT_KEYS:
		if not snap.has(key):
			existing_keys_ok = false
	readonly_ok = _check(["readonly"], existing_keys_ok \
		and _panel._a11y_check_count() == 44 \
		and ServerStatusPanel.A11Y_KEYS.size() == 14 \
		and not ServerStatusPanel.A11Y_KEYS.has("copy") \
		and snap.has("copy") and snap.has("copy_desc") \
		and bool(snap.get("copy_visible", false)) \
		and bool(snap.get("copy_enabled", false)),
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
