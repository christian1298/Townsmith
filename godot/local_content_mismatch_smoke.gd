extends Node

## Headless contract for the local-save content-mismatch presentation (D-035,
## Q-129 follow-up). Drives the real `content_mismatch_screen.tscn` in its
## local read-only mode with missing, mismatched, malformed, and non-content
## (valid generic load error) states, checks copy/actions/keyboard/pad/a11y,
## EN/DE strings, and the safe hidden/close behavior. No display, bridge,
## network, save files, or profiles are used.
##
## Prints one deterministic marker:
##   LOCAL_CONTENT_MISMATCH status=ok checks=<n> missing=1 mismatch=1 malformed=1 valid=1 a11y=1 input=1 checksum=<8 hex>

const ContentMismatchScene = preload("res://content_mismatch_screen.tscn")
const ContentMismatchScreen = preload("res://content_mismatch_screen.gd")
const WorldI18n = preload("res://world_i18n.gd")

const MISSING_CODE := "save.content_missing"
const MISSING_MESSAGE := "save requires content pack copper:age, but it is not installed"
const MISMATCH_CODE := "save.content_mismatch"
const MISMATCH_MESSAGE := "recorded pack version 0.1.0 differs from active pack 0.2.0"
const MALFORMED_CODE := "content_identity_invalid"
const MALFORMED_MESSAGE := "the content identity is not a JSON object"
const SERVER_HASH := "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

var _i18n_en = WorldI18n.new(WorldI18n.DEFAULT_LOCALE)
var _checks := 0
var _failures: PackedStringArray = []
var _stages: Array = []


func _ready() -> void:
	_run()
	if _failures.is_empty():
		print(
			"LOCAL_CONTENT_MISMATCH status=ok checks=%d missing=1 mismatch=1 malformed=1 valid=1 a11y=1 input=1 checksum=%s"
			% [_checks, _fnv32("\n".join(_stages))]
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		print("LOCAL_CONTENT_MISMATCH_FAIL %s" % failure)
	print(
		"LOCAL_CONTENT_MISMATCH status=fail checks=%d errors=%d missing=0 mismatch=0 malformed=0 valid=0 a11y=0 input=0 checksum=%s"
		% [_checks, _failures.size(), _fnv32("\n".join(_stages))]
	)
	get_tree().quit(1)


func _run() -> void:
	_classify_states()
	_drive_component()


func _classify_states() -> void:
	# Missing pack codes (server-style and bridge D-034).
	_check(ContentMismatchScreen.is_local_content_error(MISSING_CODE), "classify.missing.server")
	_check(
		ContentMismatchScreen.is_local_content_error("content_pack_missing"),
		"classify.missing.bridge"
	)
	_check(
		ContentMismatchScreen.is_local_content_error("content.live_pack_missing"),
		"classify.missing.content_prefix"
	)
	# Mismatch codes.
	_check(
		ContentMismatchScreen.is_local_content_error(MISMATCH_CODE),
		"classify.mismatch.server"
	)
	_check(
		ContentMismatchScreen.is_local_content_error("content_pack_mismatch"),
		"classify.mismatch.bridge"
	)
	_check(
		ContentMismatchScreen.is_local_content_error("content_identity_unsupported"),
		"classify.mismatch.identity"
	)
	# Malformed identity / content codes.
	_check(
		ContentMismatchScreen.is_local_content_error(MALFORMED_CODE),
		"classify.malformed.identity"
	)
	_check(
		ContentMismatchScreen.is_local_content_error("save.invalid_content_identity"),
		"classify.malformed.save"
	)
	_check(
		ContentMismatchScreen.is_local_content_error("content_invalid_content"),
		"classify.malformed.content"
	)
	_check(
		ContentMismatchScreen.is_local_content_error("content_read_only"),
		"classify.read_only"
	)
	# Valid non-content load errors keep the generic path.
	_check(
		not ContentMismatchScreen.is_local_content_error("corrupt_save"),
		"classify.valid.corrupt"
	)
	_check(
		not ContentMismatchScreen.is_local_content_error("seed_mismatch"),
		"classify.valid.seed"
	)
	_check(
		not ContentMismatchScreen.is_local_content_error(""),
		"classify.valid.empty"
	)
	_stage("classify")


func _drive_component() -> void:
	var screen = ContentMismatchScene.instantiate()
	screen.name = "ContentMismatch"
	screen.configure(true, WorldI18n.DEFAULT_LOCALE)
	add_child(screen)
	var events: Array = []
	screen.retry_requested.connect(func() -> void: events.append("retry"))
	screen.quit_requested.connect(func() -> void: events.append("quit"))

	# Hidden initial state rejects actions safely.
	_check(not bool(screen.snapshot()["visible"]), "initial.hidden")
	_check(str(screen.snapshot()["mode"]) == "server", "initial.mode")
	_check(not screen.press_retry(), "initial.retry_disabled")
	_check(not screen.press_quit(), "initial.quit_disabled")

	# Missing pack state.
	screen.set_local_failure(MISSING_CODE, MISSING_MESSAGE, "slot-1.json")
	_check_local_state(
		screen, events, "missing", MISSING_CODE, MISSING_MESSAGE, "slot-1.json", true
	)

	# Mismatched pack state replaces the previous failure in place.
	screen.set_local_failure(MISMATCH_CODE, MISMATCH_MESSAGE, "copper:age")
	_check_local_state(
		screen, events, "mismatch", MISMATCH_CODE, MISMATCH_MESSAGE, "copper:age", false
	)

	# Malformed identity state stays explicit and read-only.
	screen.set_local_failure(MALFORMED_CODE, MALFORMED_MESSAGE, "slot-2.json")
	_check_local_state(
		screen, events, "malformed", MALFORMED_CODE, MALFORMED_MESSAGE, "slot-2.json", false
	)

	# Valid/server mode still works and clears local detail (compatibility).
	screen.set_failure("content_hash.mismatch", "server pin changed", SERVER_HASH)
	_check(bool(screen.snapshot()["visible"]), "server.visible")
	_check(str(screen.snapshot()["mode"]) == "server", "server.mode")
	_check(str(screen.snapshot()["code"]) == "content_hash.mismatch", "server.code")
	_check(str(screen.snapshot()["detail"]) == "", "server.detail_cleared")
	_check(
		str(screen._instruction_label.text)
			== _i18n_en.t("base.ui.content_mismatch.instruction"),
		"server.instruction"
	)
	_check(str(screen._hash_label.text).contains(SERVER_HASH), "server.hash_line")
	_stage("server")

	# Back to local mode for locale, a11y, and input coverage.
	screen.set_local_failure(MISSING_CODE, MISSING_MESSAGE, "slot-1.json")
	_check_de_locale(screen)
	_check_input_and_buttons(screen, events)

	# Hidden panel rejects button presses without emitting signals.
	var quiet = ContentMismatchScene.instantiate()
	quiet.configure(true, WorldI18n.DEFAULT_LOCALE)
	add_child(quiet)
	_check(not bool(quiet.snapshot()["visible"]), "quiet.hidden")
	screen.visible = false
	_check(not screen.press_retry(), "hidden.retry_disabled")
	_check(not screen.press_quit(), "hidden.quit_disabled")
	screen.visible = true
	_check(bool(screen.snapshot()["visible"]), "shown.again")
	quiet.free()
	screen.free()


func _check_local_state(
	screen,
	events: Array,
	stage: String,
	code: String,
	message: String,
	detail: String,
	first: bool
) -> void:
	var snap: Dictionary = screen.snapshot()
	_check(bool(snap["visible"]), stage + ".visible")
	_check(str(snap["mode"]) == "local", stage + ".mode")
	_check(str(snap["code"]) == code, stage + ".code", str(snap["code"]))
	_check(str(snap["message"]) == message, stage + ".message", str(snap["message"]))
	_check(str(snap["detail"]) == detail, stage + ".detail", str(snap["detail"]))
	_check(str(snap["client_hash"]) == "", stage + ".no_server_hash")
	_check(
		str(screen._title_label.text)
			== _i18n_en.t("base.ui.content_mismatch.local.title"),
		stage + ".title"
	)
	_check(
		str(screen._code_label.text).contains(code),
		stage + ".code_line",
		str(screen._code_label.text)
	)
	_check(
		str(screen._message_label.text).contains(message),
		stage + ".message_line",
		str(screen._message_label.text)
	)
	_check(
		str(screen._hash_label.text).contains(detail),
		stage + ".detail_line",
		str(screen._hash_label.text)
	)
	_check(
		str(screen._instruction_label.text).contains("matching content pack")
			and str(screen._instruction_label.text).contains("new world"),
		stage + ".instruction",
		str(screen._instruction_label.text)
	)
	_check(
		str(screen._safety_label.text).contains("Read-only")
			and str(screen._safety_label.text).contains("untouched"),
		stage + ".safety",
		str(screen._safety_label.text)
	)
	_check(str(screen._retry_button.text) == "Try again", stage + ".retry_label")
	_check(str(screen._quit_button.text) == "Back", stage + ".close_label")
	_check(events.is_empty(), stage + ".no_auto_signal", str(events))
	_check_a11y(screen, stage)
	if first:
		_check(
			screen._retry_button.focus_mode == Control.FOCUS_ALL
				and screen._quit_button.focus_mode == Control.FOCUS_ALL
				and screen._retry_button.has_focus(),
			stage + ".focus_retry"
		)
	# Render signature is part of the deterministic stage list.
	_stage(stage)


func _check_a11y(screen, stage: String) -> void:
	var a11y: Dictionary = screen.accessibility_snapshot()
	var entries_ok := true
	for part in ["title", "code", "message", "detail", "instruction", "safety", "retry", "close"]:
		var entry: Dictionary = a11y.get(part, {})
		var name := str(entry.get("name", ""))
		var description := str(entry.get("description", ""))
		if name.strip_edges().is_empty() or name.contains("!base.ui."):
			entries_ok = false
		if part in ["retry", "close"]:
			if description.strip_edges().is_empty() or description.contains("!base.ui."):
				entries_ok = false
	_check(entries_ok, stage + ".a11y_entries")
	_check(str(a11y["code"]["live"]) == "assertive", stage + ".a11y_live")
	_check(str(a11y["retry"]["role"]) == "button", stage + ".a11y_retry_role")
	_check(
		str(a11y["retry"]["description"]) == str(screen._retry_button.accessibility_description)
			and str(a11y["close"]["description"]) == str(screen._quit_button.accessibility_description),
		stage + ".a11y_descriptions"
	)


func _check_de_locale(screen) -> void:
	screen.configure(true, "de")
	var de_i18n = WorldI18n.new("de")
	_check(bool(screen.snapshot()["visible"]), "de.visible")
	_check(
		str(screen._title_label.text)
			== de_i18n.t("base.ui.content_mismatch.local.title"),
		"de.title"
	)
	_check(screen._title_label.text != _i18n_en.t("base.ui.content_mismatch.local.title"), "de.changed")
	_check(str(screen._retry_button.text) == de_i18n.t("base.ui.content_mismatch.local.retry"), "de.retry_label")
	_check(str(screen._quit_button.text) == de_i18n.t("base.ui.content_mismatch.local.close"), "de.close_label")
	_check(str(screen._instruction_label.text).contains("Inhalts-Paket"), "de.instruction")
	var a11y: Dictionary = screen.accessibility_snapshot()
	var de_ok := str(a11y["locale"]) == "de"
	for part in ["title", "code", "message", "detail", "instruction", "safety", "retry", "close"]:
		var entry: Dictionary = a11y.get(part, {})
		if str(entry.get("name", "")).contains("!base.ui.") \
				or str(entry.get("name", "")).strip_edges().is_empty():
			de_ok = false
	_check(de_ok, "de.a11y")
	screen.configure(true, WorldI18n.DEFAULT_LOCALE)
	_check(str(screen._retry_button.text) == "Try again", "en.restored")
	_stage("locale")


func _check_input_and_buttons(screen, events: Array) -> void:
	screen.set_local_failure(MISSING_CODE, MISSING_MESSAGE, "slot-1.json")
	events.clear()

	# Focused Retry button accepts keyboard and pad accept via the safe path.
	screen.focus_default()
	_check(screen._retry_button.has_focus(), "input.retry_focus")
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.physical_keycode = KEY_ENTER
	enter.pressed = true
	screen._unhandled_input(enter)
	_check(events == ["retry"], "input.enter_retry", str(events))
	_check(bool(screen.snapshot()["visible"]), "input.retry_keeps_panel")

	events.clear()
	var pad_a := InputEventJoypadButton.new()
	pad_a.button_index = JOY_BUTTON_A
	pad_a.pressed = true
	screen._unhandled_input(pad_a)
	_check(events == ["retry"], "input.pad_a_retry", str(events))

	# Esc and pad B request a safe close without auto-hiding or mutating.
	events.clear()
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.physical_keycode = KEY_ESCAPE
	escape.pressed = true
	screen._unhandled_input(escape)
	_check(events == ["quit"], "input.esc_close", str(events))
	_check(bool(screen.snapshot()["visible"]), "input.close_keeps_panel")

	events.clear()
	var pad_b := InputEventJoypadButton.new()
	pad_b.button_index = JOY_BUTTON_B
	pad_b.pressed = true
	screen._unhandled_input(pad_b)
	_check(events == ["quit"], "input.pad_b_close", str(events))

	# Real button press paths emit their owner signals.
	events.clear()
	screen._retry_button.pressed.emit()
	_check(events == ["retry"], "button.retry", str(events))
	events.clear()
	screen._quit_button.pressed.emit()
	_check(events == ["quit"], "button.close", str(events))

	# Non-cancel events pass through untouched.
	events.clear()
	var other := InputEventKey.new()
	other.keycode = KEY_F1
	other.pressed = true
	_check(screen.action_for_event(other) == "", "input.other_passthrough")
	screen._unhandled_input(other)
	_check(events.is_empty(), "input.other_no_signal", str(events))
	_stage("input")


func _stage(name: String) -> void:
	if name == "classify":
		_stages.append("classify=true")
		return
	var screen = get_node_or_null("ContentMismatch")
	if screen == null:
		_stages.append("%s=none" % name)
		return
	var snap: Dictionary = screen.snapshot()
	var a11y: Dictionary = screen.accessibility_snapshot()
	_stages.append("%s=%s" % [name, _fnv32("\n".join([
		str(snap.get("visible", false)),
		str(snap.get("mode", "")),
		str(snap.get("code", "")),
		str(snap.get("message", "")),
		str(snap.get("client_hash", "")),
		str(snap.get("detail", "")),
		str(screen._title_label.text),
		str(screen._code_label.text),
		str(screen._message_label.text),
		str(screen._hash_label.text),
		str(screen._instruction_label.text),
		str(screen._safety_label.text),
		str(screen._retry_button.text),
		str(screen._quit_button.text),
		str(a11y["title"]["name"]),
		str(a11y["retry"]["description"]),
	]))])


func _check(condition: bool, label: String, detail: String = "") -> void:
	_checks += 1
	if condition:
		return
	_failures.append(label if detail.is_empty() else "%s (%s)" % [label, detail])


func _fnv32(text: String) -> String:
	var hash := 2166136261
	for byte in text.to_utf8_buffer():
		hash = (hash ^ int(byte)) & 0xffffffff
		hash = (hash * 16777619) & 0xffffffff
	return "%08x" % hash
