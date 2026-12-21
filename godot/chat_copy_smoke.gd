extends Node

## Headless contract for the standalone chat panel's **Copy transcript**
## action (docs/05 §Chat panel, docs/102).
##
## Prints:
##   CHAT_COPY status=ok checks=<n> copy=1 full=1 ignore=1 empty=1 focus=1 pad=1 i18n=1 readonly=1

const ChatScene = preload("res://chat_panel.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const STATUS_LIMIT := 160
const MAX_ROWS_LIMIT := 64
const MAX_BYTES_LIMIT := 65_536
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const COPY_KEYS := [
	"base.ui.chat.copy_button",
	"base.ui.chat.copy_button_desc",
	"base.ui.chat.copy_status_name",
	"base.ui.chat.copy_live_name",
	"base.ui.chat.copy.heading",
	"base.ui.chat.copy.summary",
	"base.ui.chat.copy.identity",
	"base.ui.chat.copy.identity_value",
	"base.ui.chat.copy.identity_none",
	"base.ui.chat.copy.ignored_players",
	"base.ui.chat.copy.panel_status",
	"base.ui.chat.copy.entry",
	"base.ui.chat.copy.sequence",
	"base.ui.chat.copy.sender",
	"base.ui.chat.copy.body",
	"base.ui.chat.copy.kind",
	"base.ui.chat.copy.status",
	"base.ui.chat.copy.ignored",
	"base.ui.chat.copy.missing",
	"base.ui.chat.copy.kind_chat",
	"base.ui.chat.copy.kind_system",
	"base.ui.chat.copy.status_visible",
	"base.ui.chat.copy.status_ignored",
	"base.ui.chat.copy.yes",
	"base.ui.chat.copy.no",
	"base.ui.chat.copy.missing_sender",
	"base.ui.chat.copy.missing_tick",
	"base.ui.chat.copy.missing_player_id",
	"base.ui.chat.copy.none",
	"base.ui.chat.copy.copied",
	"base.ui.chat.copy.clipboard_unavailable",
	"base.ui.chat.copy.empty",
	"base.ui.chat.copy.hidden",
	"base.ui.chat.copy.oversize",
]
const FIXTURE := [
	{"seq": 1, "tick": 10, "player_id": 2, "player": "bob", "text": "hello town"},
	{"seq": 2, "tick": 11, "player_id": 7, "player": "alice", "text": "hi bob"},
	{"seq": 3, "player": "carol", "text": "no id"},
	{"seq": 4, "tick": 14, "player_id": 2, "player": "bob", "text": "ignored note"},
	{"seq": 5, "tick": 15, "player_id": 3, "player": "carol", "text": "system notice", "kind": "system"},
]

var _checks := 0
var _failures: PackedStringArray = []
var _flags: Dictionary = {
	"copy": true,
	"full": true,
	"ignore": true,
	"empty": true,
	"focus": true,
	"pad": true,
	"i18n": true,
	"readonly": true,
}
var _panel
var _commands: Array = []


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _group(group: String, condition: bool, label: String) -> bool:
	var ok := _check(condition, label)
	if not ok:
		_flags[group] = false
	return ok


func _frames(count: int = 2) -> void:
	for _index in count:
		await get_tree().process_frame


func _expected_en() -> String:
	var lines := PackedStringArray([
		"Chat transcript",
		"5 messages · last sequence 5 · unread 2",
		"Identity: alice (#7)",
		"Ignored players: 1",
		"Panel status: Signed in as alice (#7)",
		"",
		"#1",
		"Sequence: 1",
		"Sender: bob",
		"Body: hello town",
		"Kind: Chat message",
		"Status: Ignored",
		"Ignored: Yes",
		"Missing: None",
		"",
		"#2",
		"Sequence: 2",
		"Sender: alice",
		"Body: hi bob",
		"Kind: Chat message",
		"Status: Visible",
		"Ignored: No",
		"Missing: None",
		"",
		"#3",
		"Sequence: 3",
		"Sender: carol",
		"Body: no id",
		"Kind: Chat message",
		"Status: Visible",
		"Ignored: No",
		"Missing: tick unavailable, player id unavailable",
		"",
		"#4",
		"Sequence: 4",
		"Sender: bob",
		"Body: ignored note",
		"Kind: Chat message",
		"Status: Ignored",
		"Ignored: Yes",
		"Missing: None",
		"",
		"#5",
		"Sequence: 5",
		"Sender: carol",
		"Body: system notice",
		"Kind: System message",
		"Status: Visible",
		"Ignored: No",
		"Missing: None",
	])
	return "\n".join(lines)


func _seed() -> void:
	_panel.clear_ignores()
	_panel.clear_error()
	_panel.set_identity(7, "alice")
	_panel.set_log(FIXTURE.duplicate(true))
	_panel.set_status("")
	_panel.set_unread(2)
	_panel._draft_edit.text = "keep draft"
	_panel._refresh_counter()
	_panel.ignore_player("bob")
	_panel.focus_target("draft")


func _readonly_snapshot_equal(a: Dictionary, b: Dictionary) -> bool:
	for key in [
		"player_id", "player", "last_seq", "unread", "line_count", "lines",
		"transcript", "status", "status_line", "error_code", "error_line",
		"ignored_count", "ignored", "hidden", "render", "render_checksum",
	]:
		if a.get(key) != b.get(key):
			return false
	return true


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(ch, ch))
	return out


func _on_command(command: Dictionary) -> void:
	_commands.append(command.duplicate(true))


func _run() -> void:
	_panel = ChatScene.instantiate()
	_panel.embed_mode = true
	_panel.name = "ChatCopyPanel"
	add_child(_panel)
	await _frames(3)
	_panel._smoke_mode = true
	_panel.command_issued.connect(_on_command)
	_seed()
	await _frames()

	var expected := _expected_en()
	var baseline_snap: Dictionary = _panel.snapshot()
	var initial_requests := int(_panel.copy_requests())

	# --- Copy action surface + I18N table bounds ---------------------------
	_group("copy", _panel.copy_button() != null, "ui.button_exists")
	_group(
		"copy",
		_panel.copy_button().visible
			and not _panel.copy_button().disabled
			and _panel.copy_button().focus_mode == Control.FOCUS_ALL
			and _panel.copy_button().text == "Copy transcript",
		"ui.button_ready_en"
	)
	_group(
		"copy",
		_panel.copy_button().get_parent().name == "ChatActions"
			and _panel.copy_status_text() == ""
			and not _panel.copy_status_visible()
			and _panel.copy_live_region() != null
			and int(_panel.copy_live_region().accessibility_live) == 1,
		"ui.button_row_live"
	)
	_group(
		"copy",
		_panel.copy_limits().get("rows", -1) == MAX_ROWS_LIMIT
			and _panel.copy_limits().get("bytes", -1) == MAX_BYTES_LIMIT,
		"bounds.defaults"
	)
	_group(
		"copy",
		_panel._bounded_copy_text("x".repeat(300), STATUS_LIMIT).length() <= STATUS_LIMIT
			and _panel._bounded_copy_text("x".repeat(300), A11Y_LIVE_LIMIT).length() <= A11Y_LIVE_LIMIT,
		"bounds.truncate"
	)

	var parity := true
	var pseudo_ok := true
	for key in COPY_KEYS:
		var en_template := str(WorldI18n.TABLES["en"].get(key, ""))
		var de_template := str(WorldI18n.TABLES["de"].get(key, ""))
		if en_template.strip_edges().is_empty() or de_template.strip_edges().is_empty():
			parity = false
		if _pseudo_text(en_template).length() > A11Y_NAME_LIMIT:
			pseudo_ok = false
	_group("i18n", parity, "i18n.key_parity")
	_group("i18n", pseudo_ok, "i18n.pseudo_bounds")

	# --- Exact full deterministic localized transcript/value view ----------
	var full_text: String = _panel.copy_transcript_text()
	_group("full", full_text == expected, "full.exact_en")
	_group("full", not full_text.ends_with("\n") and not full_text.contains("\r"), "full.line_endings")
	_group("full", full_text.count("Sequence: ") == 5, "full.all_sequences")
	_group("full", full_text.contains("Kind: System message"), "full.kind_system")
	_group("full", full_text.contains("Missing: tick unavailable, player id unavailable"), "full.missing_fields")

	var baseline_hidden := int(baseline_snap["hidden"])
	_group("ignore", baseline_hidden == 2, "ignore.hidden_setup")
	_group(
		"ignore",
		not str(baseline_snap["transcript"]).contains("hello town")
			and not str(baseline_snap["transcript"]).contains("ignored note")
			and full_text.contains("Body: hello town")
			and full_text.contains("Body: ignored note"),
		"ignore.copy_includes_hidden"
	)

	# --- Clipboard seam + button/click/keyboard activation -----------------
	_group("copy", initial_requests == 0, "copy.initial_requests")
	_panel.copy_button().pressed.emit()
	_group("copy", int(_panel.copy_requests()) == 1, "copy.click_request")
	var result: Dictionary = _panel.last_copy_result()
	_group(
		"copy",
		bool(result.get("ok", false))
			and str(result.get("status", "")) == "unavailable"
			and str(result.get("reason", "")) == "headless"
			and str(result.get("text", "")) == expected
			and int(result.get("rows", -1)) == 5
			and int(result.get("ignored", -1)) == 2
			and int(result.get("missing", -1)) == 1
			and int(result.get("bytes", -1)) == expected.to_utf8_buffer().size()
			and not bool(result.get("clipboard", true))
			and not bool(result.get("written", true)),
		"copy.headless_result"
	)
	_group("copy", _panel.last_copied_transcript() == expected, "copy.recorded_text")
	_group(
		"copy",
		_panel.copy_status_text() == "Clipboard unavailable; transcript recorded (5 messages)."
			and _panel.copy_status_visible()
			and _panel.copy_status_text().length() <= STATUS_LIMIT
			and _panel.copy_live_text() == _panel.copy_status_text()
			and _panel.last_copy_announcement() == _panel.copy_live_text()
			and int(_panel.copy_announcement_count()) == 1
			and _panel.copy_live_text().length() <= A11Y_LIVE_LIMIT
			and _panel.copy_live_region().text == _panel.copy_live_text(),
		"copy.status_live"
	)

	# --- Focusable action + keyboard shortcuts -----------------------------
	_group("focus", _panel.focus_copy(), "focus.copy_ok")
	_group("focus", str(_panel.focus_snapshot()["focus"]) == "copy", "focus.copy_focus")
	_group("focus", _panel.has_copy_focus(), "focus.copy_has_focus")
	var requests := int(_panel.copy_requests())
	_group(
		"focus",
		_panel.handle_key(KEY_ENTER)
			and int(_panel.copy_requests()) == requests + 1
			and _panel.last_copied_transcript() == expected,
		"focus.enter_copy"
	)
	requests = int(_panel.copy_requests())
	_group(
		"focus",
		_panel.focus_key(KEY_SPACE)
			and int(_panel.copy_requests()) == requests + 1,
		"focus.space_copy"
	)
	requests = int(_panel.copy_requests())
	_group(
		"focus",
		_panel.handle_key(KEY_A)
			and int(_panel.copy_requests()) == requests + 1,
		"focus.a_copy"
	)
	requests = int(_panel.copy_requests())
	_group(
		"focus",
		_panel.handle_key(KEY_C, false, true)
			and int(_panel.copy_requests()) == requests + 1,
		"focus.ctrl_c_copy"
	)
	requests = int(_panel.copy_requests())
	_group(
		"focus",
		_panel.handle_key(KEY_C, true, true)
			and int(_panel.copy_requests()) == requests + 1,
		"focus.ctrl_shift_c_copy"
	)
	_panel.focus_target("draft")
	_panel._draft_edit.text = "text copy"
	_panel._refresh_counter()
	requests = int(_panel.copy_requests())
	_group(
		"focus",
		not _panel.handle_key(KEY_C, false, true)
			and int(_panel.copy_requests()) == requests,
		"focus.draft_ctrl_c_native"
	)
	_group(
		"focus",
		_panel.handle_key(KEY_C, true, true)
			and int(_panel.copy_requests()) == requests + 1,
		"focus.draft_ctrl_shift_c_copy"
	)
	_panel.focus_target("send")
	requests = int(_panel.copy_requests())
	_group(
		"focus",
		_panel.handle_key(KEY_C, false, true)
			and int(_panel.copy_requests()) == requests + 1,
		"focus.non_draft_ctrl_c_copy"
	)
	_group("focus", not _panel.focus_target("badge"), "focus.badge_ignored")
	_group("focus", _panel.focus_target("copy"), "focus.target_copy")

	# --- Pad navigation/activation -----------------------------------------
	_group("pad", _panel.focus_target("status"), "pad.focus_status")
	var pad: Dictionary = _panel.gamepad_action("ui_down")
	_group(
		"pad",
		str(pad["focus"]) == "copy"
			and bool(pad["gamepad_focus"])
			and str(pad["last_action"]) == "ui_down",
		"pad.down_to_copy"
	)
	requests = int(_panel.copy_requests())
	pad = _panel.gamepad_action("ui_accept")
	_group(
		"pad",
		int(_panel.copy_requests()) == requests + 1
			and str(pad["last_action"]) == "ui_accept"
			and str(pad["focus"]) == "copy"
			and _panel.last_copied_transcript() == expected,
		"pad.accept_copy"
	)
	_group("pad", _panel.handle_pad("ui_up"), "pad.handle_pad_up")
	_group("pad", str(_panel.focus_snapshot()["focus"]) == "status", "pad.up_to_status")
	_group("pad", _panel.focus_copy(), "pad.focus_copy")
	requests = int(_panel.copy_requests())
	_group(
		"pad",
		_panel.handle_pad("ui_accept")
			and int(_panel.copy_requests()) == requests + 1,
		"pad.handle_pad_accept"
	)

	# --- Paging + ignore state independence --------------------------------
	_group("ignore", _panel.unignore_player("bob"), "ignore.unignore")
	_group(
		"ignore",
		_panel.copy_transcript_text().count("Status: Visible") == 5
			and not _panel.copy_transcript_text().contains("Status: Ignored")
			and _panel.copy_transcript_text().contains("Body: hello town")
			and _panel.copy_transcript_text().contains("Body: ignored note"),
		"ignore.unignore_copy_visible"
	)
	_panel.ignore_player("bob")
	_group(
		"ignore",
		_panel.copy_transcript_text() == expected,
		"ignore.reignore_copy_expected"
	)
	_group("ignore", _panel.copy_transcript_text() == full_text, "ignore.copy_independent_hidden")

	var paging_entries: Array = []
	for index in range(1, 13):
		paging_entries.append({
			"seq": index,
			"tick": index,
			"player_id": 2 + (index % 2),
			"player": "p%d" % (index % 2),
			"text": "line %d" % index,
		})
	_panel.clear_ignores()
	_panel.set_log(paging_entries)
	_panel.focus_target("transcript")
	var paged: Dictionary = _panel.gamepad_action("ui_page_up")
	var paged_text: String = _panel.copy_transcript_text()
	_group(
		"ignore",
		int(paged["transcript_page"]) == 1
			and paged_text.count("Sequence: ") == 12
			and paged_text.contains("Sequence: 1")
			and paged_text.contains("Sequence: 12"),
		"ignore.paging_independent"
	)
	_seed()
	await _frames()
	var restored_text: String = _panel.copy_transcript_text()
	_group("full", restored_text == expected, "full.restored_fixture")

	# --- Empty / hidden / injected bounds refusals -------------------------
	_group("empty", _panel.focus_copy(), "empty.focus_copy_setup")
	_panel.set_log([])
	_panel.set_unread(0)
	_group(
		"empty",
		_panel.copy_button().disabled
			and not _panel.focus_copy()
			and str(_panel.focus_snapshot()["focus"]) == "draft"
			and _panel.copy_transcript_text() == "",
		"empty.disabled_focus_fallback"
	)
	requests = int(_panel.copy_requests())
	var empty_result: Dictionary = _panel.copy_transcript()
	_group(
		"empty",
		int(_panel.copy_requests()) == requests + 1
			and not bool(empty_result.get("ok", true))
			and str(empty_result.get("status", "")) == "empty"
			and str(empty_result.get("reason", "")) == "empty"
			and str(empty_result.get("text", "x")) == ""
			and _panel.copy_status_text() == "No messages to copy."
			and _panel.copy_status_visible()
			and _panel.last_copied_transcript() == expected,
		"empty.refusal"
	)

	_seed()
	await _frames()
	_panel.hide()
	await _frames()
	var hidden_result: Dictionary = _panel.copy_transcript()
	_group(
		"copy",
		not bool(hidden_result.get("ok", true))
			and str(hidden_result.get("status", "")) == "unavailable"
			and str(hidden_result.get("reason", "")) == "hidden"
			and _panel.copy_status_text() == "Chat hidden; nothing to copy."
			and _panel.last_copied_transcript() == expected,
		"copy.hidden_refusal"
	)
	_panel.show()
	await _frames()
	_group("copy", _panel.focus_copy(), "copy.reshow_focus")

	_panel.set_copy_bounds(2, 0)
	_group(
		"copy",
		_panel.copy_limits().get("rows", -1) == 2
			and _panel.copy_limits().get("bytes", -1) == MAX_BYTES_LIMIT,
		"bounds.rows_injected"
	)
	var rows_result: Dictionary = _panel.copy_transcript()
	_group(
		"copy",
		not bool(rows_result.get("ok", true))
			and str(rows_result.get("status", "")) == "oversize"
			and str(rows_result.get("reason", "")) == "rows"
			and _panel.copy_status_text() == "Transcript too large to copy."
			and _panel.last_copied_transcript() == expected,
		"bounds.rows_refusal"
	)
	_panel.set_copy_bounds(0, 16)
	var bytes_result: Dictionary = _panel.copy_transcript()
	_group(
		"copy",
		not bool(bytes_result.get("ok", true))
			and str(bytes_result.get("status", "")) == "oversize"
			and str(bytes_result.get("reason", "")) == "bytes"
			and _panel.last_copied_transcript() == expected,
		"bounds.bytes_refusal"
	)
	_panel.set_copy_bounds(0, 0)
	_group(
		"copy",
		_panel.copy_limits().get("rows", -1) == MAX_ROWS_LIMIT
			and _panel.copy_limits().get("bytes", -1) == MAX_BYTES_LIMIT,
		"bounds.restored"
	)

	# --- EN/DE localization + accessible copy surface ----------------------
	var a11y: Dictionary = _panel.accessibility_snapshot()
	var copy_a11y: Dictionary = a11y["copy"]
	_group(
		"i18n",
		str(copy_a11y["name"]) == "Copy transcript"
			and not str(copy_a11y["description"]).is_empty()
			and str(copy_a11y["role"]) == "button"
			and str(copy_a11y["name"]).length() <= A11Y_NAME_LIMIT
			and str(copy_a11y["description"]).length() <= A11Y_DESC_LIMIT
			and not str(copy_a11y["description"]).contains("!base.ui."),
		"i18n.en_a11y"
	)
	_group(
		"i18n",
		str(a11y["copy_live"]["live"]) == "polite"
			and str(a11y["copy_status"]["role"]) == "status"
			and str(a11y["copy_live"]["description"]).length() <= A11Y_DESC_LIMIT,
		"i18n.live_a11y"
	)
	_panel.focus_target("copy")
	_group("i18n", _panel.set_locale("de") == "de", "i18n.de_locale")
	_group(
		"i18n",
		_panel.copy_button().text == "Verlauf kopieren"
			and _panel.copy_button().accessibility_name == "Verlauf kopieren"
			and _panel.copy_button().accessibility_description.length() <= A11Y_DESC_LIMIT,
		"i18n.de_button"
	)
	var de_result: Dictionary = _panel.copy_transcript()
	var de_text := str(de_result.get("text", ""))
	_group(
		"i18n",
		de_text != expected
			and de_text.begins_with("Chatverlauf\n")
			and de_text.contains("5 Nachrichten · letzte Sequenz 5 · ungelesen 2")
			and de_text.contains("Absender: bob")
			and de_text.contains("Text: hello town")
			and de_text.contains("Art: Systemnachricht")
			and de_text.contains("Status: Ignoriert")
			and de_text.contains("Ignoriert: Ja")
			and de_text.contains("Fehlt: Tick fehlt, Spieler-ID fehlt")
			and not de_text.contains("Sequence:")
			and not de_text.contains("Sender:")
			and not de_text.contains("Missing:"),
		"i18n.de_transcript"
	)
	_group(
		"i18n",
		_panel.last_copied_transcript() == de_text
			and _panel.copy_status_text() == "Zwischenablage nicht verfügbar; Verlauf erfasst (5 Nachrichten)."
			and _panel.copy_status_text().length() <= STATUS_LIMIT
			and not _panel.copy_status_text().contains("!base.ui."),
		"i18n.de_message"
	)
	_group("i18n", _panel.set_locale("en") == "en", "i18n.en_restore")
	_group(
		"i18n",
		_panel.copy_button().text == "Copy transcript"
			and _panel.copy_transcript_text() == expected,
		"i18n.en_restored"
	)

	# --- Read-only: no commands, no state/render/save mutation -------------
	_panel._draft_edit.text = "keep draft"
	_panel._refresh_counter()
	var final_snap: Dictionary = _panel.snapshot()
	_group("readonly", _commands.is_empty(), "readonly.no_commands")
	_group(
		"readonly",
		_readonly_snapshot_equal(baseline_snap, final_snap),
		"readonly.snapshot_unchanged"
	)
	_group(
		"readonly",
		int(final_snap["last_seq"]) == 5
			and int(final_snap["line_count"]) == 3
			and int(final_snap["hidden"]) == 2
			and _panel.ignored_count() == 1
			and _panel.is_ignored("bob")
			and _panel._draft_edit.text == "keep draft"
			and not _panel.copy_status_text().contains("!base.ui."),
		"readonly.state_unchanged"
	)

	var marker_ok := _failures.is_empty()
	var fields := ""
	for key in ["copy", "full", "ignore", "empty", "focus", "pad", "i18n", "readonly"]:
		var enabled := bool(_flags.get(key, false))
		if not enabled:
			marker_ok = false
		fields += " %s=%d" % [key, 1 if enabled else 0]
	if marker_ok:
		print("CHAT_COPY status=ok checks=%d%s" % [_checks, fields])
		get_tree().quit(0)
		return
	print("CHAT_COPY status=fail checks=%d%s failures=%s" % [
		_checks, fields, ",".join(_failures),
	])
	get_tree().quit(1)
