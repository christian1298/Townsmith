extends Node

## Headless contract for the standalone chat panel's **Export TSV** action
## (docs/05 §Chat panel).
##
## Prints:
##   CHAT_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##
## Uses a deterministic fixture with shuffled insertion order, missing
## sender/tick/player-id fields, a system entry, a raw tab/newline/quote/
## backslash message, an ignored sender, and an injected paging/selection state.
## Covers exact localized header/rows, order independent of paging/selection/
## ignore, TSV quoting, atomic export/overwrite/directory/default targets,
## row/byte bounds, hidden/empty/IO refusals, the shared clipboard seam,
## Copy/Export focus + keyboard/pad activation, EN/DE labels and bounded a11y,
## and unchanged panel state/wire commands.

const ChatScene = preload("res://chat_panel.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const STATUS_LIMIT := 160
const MAX_ROWS_LIMIT := 1024
const MAX_BYTES_LIMIT := 1_048_576
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EXPORT_KEYS := [
	"base.ui.chat.export_button",
	"base.ui.chat.export_button_desc",
	"base.ui.chat.export.column.index",
	"base.ui.chat.export.column.time",
	"base.ui.chat.export.column.kind",
	"base.ui.chat.export.column.sender",
	"base.ui.chat.export.column.message",
	"base.ui.chat.export.column.missing",
	"base.ui.chat.export.exported",
	"base.ui.chat.export.empty",
	"base.ui.chat.export.hidden",
	"base.ui.chat.export.oversize",
	"base.ui.chat.export.failed",
]
const RAW_SENDER := "dave\t\"q\"\\p"
const RAW_MESSAGE := "line\tbreak\nnext\\end"
const FIXTURE := [
	{"seq": 3, "tick": 30, "player_id": 3, "player": "carol", "text": "third"},
	{"seq": 1, "tick": 10, "player_id": 2, "player": "bob", "text": "hello town"},
	{"seq": 5, "tick": 50, "player_id": 3, "player": "carol", "text": "system notice", "kind": "system"},
	{"seq": 4, "player": RAW_SENDER, "text": RAW_MESSAGE},
	{"seq": 2, "player": "", "text": "no sender"},
]

var _checks := 0
var _failures: PackedStringArray = []
var _flags: Dictionary = {
	"copy": true,
	"export": true,
	"full": true,
	"order": true,
	"escape": true,
	"empty": true,
	"bounds": true,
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
	var passed := _check(condition, label)
	if not passed:
		_flags[group] = false
	return passed


func _frames(count: int = 2) -> void:
	for _index in count:
		await get_tree().process_frame


func _expected_en() -> String:
	var escaped_sender := "\"dave\t\"\"q\"\"\\p\""
	var escaped_message := "\"line\tbreak\nnext\\end\""
	var rows := PackedStringArray([
		"1\t10\tChat message\tbob\thello town\tNone",
		"2\t—\tChat message\t—\tno sender\tsender unavailable, tick unavailable, player id unavailable",
		"3\t30\tChat message\tcarol\tthird\tNone",
		"4\t—\tChat message\t%s\t%s\ttick unavailable, player id unavailable" % [
			escaped_sender, escaped_message,
		],
		"5\t50\tSystem message\tcarol\tsystem notice\tNone",
	])
	return "Index\tTime\tKind\tSender\tMessage\tMissing\n" + "\n".join(rows) + "\n"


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
	_panel.name = "ChatExportPanel"
	add_child(_panel)
	await _frames(3)
	_panel._smoke_mode = true
	_panel.command_issued.connect(_on_command)
	var base := OS.get_user_data_dir().path_join("chat_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	_panel.set_export_dir(base.path_join("default"))
	_seed()
	await _frames()

	var expected := _expected_en()
	var baseline_snap: Dictionary = _panel.snapshot()
	var initial_requests := int(_panel.export_requests())

	# --- Action surface, defaults, and shared status/live line -------------
	_group("export", _panel.export_button() != null, "ui.button_exists")
	_group(
		"export",
		_panel.export_button().visible
			and not _panel.export_button().disabled
			and _panel.export_button().focus_mode == Control.FOCUS_ALL
			and _panel.export_button().text == "Export TSV",
		"ui.button_ready_en"
	)
	_group(
		"export",
		_panel.export_button().get_parent().name == "ChatActions"
			and _panel.export_status_text() == ""
			and _panel.export_live_text() == "",
		"ui.button_row_status"
	)
	_group(
		"export",
		_panel.export_limits().get("rows", -1) == MAX_ROWS_LIMIT
			and _panel.export_limits().get("bytes", -1) == MAX_BYTES_LIMIT
			and _panel.export_filename() == "chat.tsv"
			and _panel.export_path() == base.path_join("default").path_join("chat.tsv"),
		"bounds.defaults"
	)

	# --- Exact header + full row model in ascending sequence order ---------
	var text: String = _panel.export_text()
	var rows: Array = _panel.export_rows()
	_group("full", rows.size() == 5, "full.row_count")
	_group("full", text == expected, "full.exact_en")
	_group("full", text.ends_with("\n") and not text.contains("\r"), "full.line_endings")
	_group(
		"full",
		text.begins_with("Index\tTime\tKind\tSender\tMessage\tMissing\n")
			and text.ends_with("\n"),
		"full.header_shape"
	)
	_group("full", str(rows[1][1]) == "—" and str(rows[1][3]) == "—", "full.missing_values")
	_group(
		"full",
		str(rows[1][5]) == "sender unavailable, tick unavailable, player id unavailable"
			and str(rows[3][5]) == "tick unavailable, player id unavailable"
			and str(rows[0][5]) == "None",
		"full.missing_reasons"
	)
	_group("full", str(rows[4][2]) == "System message", "full.kind_system")

	# --- Order is the modeled sequence order, not insertion order ---------
	var order_ok := true
	for index in rows.size():
		order_ok = str(rows[index][0]) == str(index + 1) and order_ok
	_group("order", order_ok, "order.ascending_seq")
	_group(
		"order",
		str(rows[0][4]) == "hello town"
			and str(rows[2][4]) == "third"
			and str(rows[4][4]) == "system notice",
		"order.rows_match_seq"
	)

	# --- TSV quoting for tabs, newlines, CR, quotes, backslashes -----------
	_group("escape", _panel.tsv_escape("plain") == "plain", "escape.plain")
	_group("escape", _panel.tsv_escape("a\tb") == "\"a\tb\"", "escape.tab")
	_group("escape", _panel.tsv_escape("a\nb") == "\"a\nb\"", "escape.newline")
	_group("escape", _panel.tsv_escape("a\rb") == "\"a\rb\"", "escape.cr")
	_group("escape", _panel.tsv_escape("a\"b") == "\"a\"\"b\"", "escape.quote")
	_group("escape", _panel.tsv_escape("a\\b") == "\"a\\b\"", "escape.backslash")
	_group(
		"escape",
		_panel.tsv_escape("a\\b\t\"c\"\nd") == "\"a\\b\t\"\"c\"\"\nd\"",
		"escape.mixed"
	)
	_group(
		"escape",
		_panel.format_tsv(["A", "B"], [["x"]]) == "A\tB\nx\t\n"
			and _panel.format_tsv(["H\t1"], [["v\n2"]]) == "\"H\t1\"\n\"v\n2\"\n",
		"escape.format"
	)
	_group(
		"escape",
		text.contains("\"dave\t\"\"q\"\"\\p\"")
			and text.contains("\"line\tbreak\nnext\\end\""),
		"escape.exported_cells"
	)

	# --- Copy still uses the shared clipboard seam and is not clobbered ----
	var copy_text: String = _panel.copy_transcript_text()
	var copied: Dictionary = _panel.copy_transcript()
	_group(
		"copy",
		bool(copied.get("ok", false))
			and str(copied.get("status", "")) == "unavailable"
			and str(copied.get("reason", "")) == "headless"
			and str(copied.get("text", "")) == copy_text
			and int(copied.get("rows", -1)) == 5
			and not bool(copied.get("clipboard", true))
			and not bool(copied.get("written", true))
			and _panel.last_copied_transcript() == copy_text,
		"copy.headless_result"
	)
	var copied_before: String = _panel.last_copied_transcript()

	# --- Atomic export, deterministic overwrite, directory/default target --
	var target := base.path_join("out").path_join("chat.tsv")
	var exported: Dictionary = _panel.export_tsv(target)
	_group(
		"export",
		bool(exported.get("ok", false))
			and bool(exported.get("written", false))
			and str(exported.get("status", "")) == "exported"
			and int(exported.get("rows", -1)) == 5
			and int(exported.get("bytes", -1)) == expected.to_utf8_buffer().size(),
		"export.ok"
	)
	_group(
		"export",
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == expected
			and not FileAccess.file_exists(target + ".tmp"),
		"export.content"
	)
	_group(
		"export",
		_panel.last_exported_text() == expected
			and _panel.last_export_path() == ProjectSettings.globalize_path(target)
			and _panel.last_copied_transcript() == copied_before
			and _panel.export_status_text() == _panel.export_live_text()
			and not _panel.export_status_text().is_empty()
			and _panel.export_status_text().length() <= STATUS_LIMIT
			and _panel.export_live_text().length() <= A11Y_LIVE_LIMIT,
		"export.accessors_status"
	)
	var second: Dictionary = _panel.export_tsv(target)
	_group(
		"export",
		bool(second.get("ok", false))
			and FileAccess.get_file_as_string(target) == expected,
		"export.overwrite"
	)
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = _panel.export_tsv(dir_target)
	_group(
		"export",
		bool(dir_result.get("ok", false))
			and FileAccess.file_exists(dir_target.path_join("chat.tsv")),
		"export.dir_target"
	)
	var default_result: Dictionary = _panel.export_tsv()
	_group(
		"export",
		bool(default_result.get("ok", false))
			and FileAccess.get_file_as_string(
				base.path_join("default").path_join("chat.tsv")) == expected,
		"export.default_target"
	)
	_group(
		"export",
		int(_panel.export_requests()) == initial_requests + 4,
		"export.request_count"
	)

	# --- Row/byte caps and refusal paths leave final files untouched ------
	_panel.set_export_bounds(2, 0)
	var too_many_path := base.path_join("too_many.tsv")
	var too_many: Dictionary = _panel.export_tsv(too_many_path)
	_group(
		"bounds",
		str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("reason", "")) == "rows"
			and not bool(too_many.get("written", true))
			and not FileAccess.file_exists(too_many_path)
			and not FileAccess.file_exists(too_many_path + ".tmp"),
		"bounds.rows_refusal"
	)
	_panel.set_export_bounds(0, 8)
	var too_big_path := base.path_join("too_big.tsv")
	var too_big: Dictionary = _panel.export_tsv(too_big_path)
	_group(
		"bounds",
		str(too_big.get("status", "")) == "too_large"
			and str(too_big.get("reason", "")) == "bytes"
			and not FileAccess.file_exists(too_big_path),
		"bounds.bytes_refusal"
	)
	_panel.set_export_bounds(0, 0)
	_group(
		"bounds",
		_panel.export_limits().get("rows", -1) == MAX_ROWS_LIMIT
			and _panel.export_limits().get("bytes", -1) == MAX_BYTES_LIMIT,
		"bounds.restored"
	)

	_panel.hide()
	await _frames()
	var hidden_path := base.path_join("hidden.tsv")
	var hidden_result: Dictionary = _panel.export_tsv(hidden_path)
	_group(
		"empty",
		str(hidden_result.get("status", "")) == "unavailable"
			and str(hidden_result.get("reason", "")) == "hidden"
			and not FileAccess.file_exists(hidden_path)
			and _panel.last_exported_text() == expected,
		"empty.hidden_refusal"
	)
	_panel.show()
	await _frames()
	_panel.set_log([])
	var empty_path := base.path_join("empty.tsv")
	var empty_result: Dictionary = _panel.export_tsv(empty_path)
	_group(
		"empty",
		str(empty_result.get("status", "")) == "empty"
			and str(empty_result.get("reason", "")) == "empty"
			and not FileAccess.file_exists(empty_path)
			and _panel.export_text() == "",
		"empty.empty_refusal"
	)
	_seed()
	await _frames()
	var blocked_parent := base.path_join("blocked_parent")
	var block := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if block != null:
		block.store_string("not a directory")
		block.close()
	var failed: Dictionary = _panel.export_tsv(blocked_parent.path_join("x.tsv"))
	_group(
		"empty",
		str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true)),
		"empty.io_failure"
	)

	# --- Paging, selection, and ignore state never change the export ------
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
	var paged_text: String = _panel.export_text()
	_group(
		"order",
		int(paged["transcript_page"]) == 1
			and paged_text.count("line ") == 12
			and paged_text.contains("\tline 1\t")
			and paged_text.contains("\tline 12\t"),
		"order.paging_independent"
	)
	if _panel._transcript != null and _panel._transcript.has_method("select_all"):
		_panel._transcript.select_all()
	_group("order", _panel.export_text() == paged_text, "order.selection_independent")
	_seed()
	await _frames()
	_group("order", _panel.export_text() == expected, "order.ignore_independent")

	# --- Focus pair, keyboard, and pad activation --------------------------
	_group("focus", _panel.focus_export(), "focus.export_ok")
	_group(
		"focus",
		str(_panel.focus_snapshot()["focus"]) == "export"
			and bool(_panel.focus_snapshot()["export_focusable"])
			and _panel.has_export_focus(),
		"focus.export_focus"
	)
	_group("focus", _panel.handle_key(KEY_LEFT), "focus.left_handled")
	_group(
		"focus",
		str(_panel.focus_snapshot()["focus"]) == "copy",
		"focus.left_copy"
	)
	_group("focus", _panel.handle_key(KEY_RIGHT), "focus.right_handled")
	_group(
		"focus",
		str(_panel.focus_snapshot()["focus"]) == "export",
		"focus.right_export"
	)
	var requests := int(_panel.export_requests())
	_group(
		"focus",
		_panel.handle_key(KEY_ENTER) and int(_panel.export_requests()) == requests + 1,
		"focus.enter_export"
	)
	requests = int(_panel.export_requests())
	_group(
		"focus",
		_panel.handle_key(KEY_SPACE) and int(_panel.export_requests()) == requests + 1,
		"focus.space_export"
	)
	requests = int(_panel.export_requests())
	_group(
		"focus",
		_panel.handle_key(KEY_A) and int(_panel.export_requests()) == requests + 1,
		"focus.a_export"
	)

	var pad: Dictionary = _panel.gamepad_action("ui_left")
	_group(
		"pad",
		str(pad["focus"]) == "copy"
			and bool(pad["gamepad_focus"])
			and str(pad["last_action"]) == "ui_left",
		"pad.left_copy"
	)
	pad = _panel.gamepad_action("ui_right")
	_group("pad", str(pad["focus"]) == "export", "pad.right_export")
	requests = int(_panel.export_requests())
	pad = _panel.gamepad_action("ui_accept")
	_group(
		"pad",
		int(_panel.export_requests()) == requests + 1
			and str(pad["last_action"]) == "ui_accept"
			and str(pad["focus"]) == "export",
		"pad.accept_export"
	)
	_group("pad", str(_panel.gamepad_action("ui_down")["focus"]) == "draft", "pad.down_draft")

	_panel.set_log([])
	_group(
		"focus",
		_panel.export_button().disabled
			and not _panel.focus_export()
			and str(_panel.focus_snapshot()["focus"]) == "draft",
		"focus.empty_disabled_fallback"
	)
	_seed()
	await _frames()

	# --- EN/DE localization + bounded accessible surface ------------------
	var parity := true
	var pseudo_ok := true
	for key in EXPORT_KEYS:
		var en_template := str(WorldI18n.TABLES["en"].get(key, ""))
		var de_template := str(WorldI18n.TABLES["de"].get(key, ""))
		if en_template.strip_edges().is_empty() or de_template.strip_edges().is_empty():
			parity = false
		if _pseudo_text(en_template).length() > A11Y_NAME_LIMIT:
			pseudo_ok = false
	_group("i18n", parity, "i18n.key_parity")
	_group("i18n", pseudo_ok, "i18n.pseudo_bounds")

	var a11y: Dictionary = _panel.accessibility_snapshot()
	var export_a11y: Dictionary = a11y["export"]
	_group(
		"i18n",
		str(export_a11y["name"]) == "Export TSV"
			and not str(export_a11y["description"]).is_empty()
			and str(export_a11y["role"]) == "button"
			and str(export_a11y["name"]).length() <= A11Y_NAME_LIMIT
			and str(export_a11y["description"]).length() <= A11Y_DESC_LIMIT
			and not str(export_a11y["description"]).contains("!base.ui."),
		"i18n.en_a11y"
	)
	_group(
		"i18n",
		str(a11y["export_status"]["role"]) == "status"
			and str(a11y["export_live"]["live"]) == "polite"
			and str(a11y["export_live"]["description"]).length() <= A11Y_DESC_LIMIT,
		"i18n.live_a11y"
	)
	var en_text: String = _panel.export_text()
	_group("i18n", _panel.set_locale("de") == "de", "i18n.de_locale")
	_group(
		"i18n",
		_panel.export_button().text == "TSV exportieren"
			and _panel.export_button().accessibility_name == "TSV exportieren"
			and _panel.export_button().accessibility_description.length() <= A11Y_DESC_LIMIT,
		"i18n.de_button"
	)
	var de_text: String = _panel.export_text()
	_group(
		"i18n",
		de_text != en_text
			and de_text.begins_with("Index\tZeit\tArt\tAbsender\tNachricht\tFehlt\n")
			and de_text.contains("Chat-Nachricht")
			and de_text.contains("Systemnachricht")
			and de_text.contains("Absender fehlt")
			and de_text.contains("Tick fehlt")
			and de_text.contains("Spieler-ID fehlt")
			and de_text.contains("Keine")
			and not de_text.contains("!base.ui."),
		"i18n.de_export"
	)
	var de_result: Dictionary = _panel.export_tsv()
	_group(
		"i18n",
		bool(de_result.get("ok", false))
			and _panel.export_status_text().contains("chat.tsv")
			and _panel.export_status_text().length() <= STATUS_LIMIT
			and not _panel.export_status_text().contains("!base.ui."),
		"i18n.de_status"
	)
	_group("i18n", _panel.set_locale("en") == "en", "i18n.en_restore")
	_group(
		"i18n",
		_panel.export_button().text == "Export TSV"
			and _panel.export_text() == expected,
		"i18n.en_restored"
	)

	# --- Read-only: no commands, no state/render/save mutation ------------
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
			and int(final_snap["line_count"]) == 4
			and int(final_snap["hidden"]) == 1
			and _panel.ignored_count() == 1
			and _panel.is_ignored("bob")
			and _panel._draft_edit.text == "keep draft"
			and not _panel.export_status_text().contains("!base.ui."),
		"readonly.state_unchanged"
	)

	_remove_tree(base)
	_report()


func _report() -> void:
	var marker_ok := _failures.is_empty()
	var fields := ""
	for key in [
		"copy", "export", "full", "order", "escape", "empty", "bounds",
		"focus", "pad", "i18n", "readonly",
	]:
		var enabled := bool(_flags.get(key, false))
		if not enabled:
			marker_ok = false
		fields += " %s=%d" % [key, 1 if enabled else 0]
	if marker_ok:
		print("CHAT_EXPORT status=ok checks=%d%s" % [_checks, fields])
		print("CHAT_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	print("CHAT_EXPORT status=fail checks=%d%s failures=%s" % [
		_checks, fields, ",".join(_failures),
	])
	get_tree().quit(1)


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
