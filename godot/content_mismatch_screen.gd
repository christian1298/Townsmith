extends Control

## Fail-closed content-mismatch overlay (client-only; no networking).
##
## Server mode: when the server rejects `hello` with `content_hash.mismatch`, the
## client shows this screen instead of the generic protocol status text. It
## displays the server code/message, the client's 64-hex content hash, and what
## to do next.
##
## Local mode (`set_local_failure`): when a local save is refused because its
## live content pack is missing, mismatched, or malformed, the owner shows this
## same read-only panel with the save error code/reason and the safe next steps
## (install the matching pack, try again, or start a new world). It never loads,
## downloads, substitutes, remaps, or rewrites content or the save file.
##
## In both modes the screen is presentation only: its buttons only emit
## `retry_requested` / `quit_requested`, and the owner decides what those mean.
## Owners must keep retry a no-write reload/return path and close a safe exit.
##
## Run:
##   godot --path godot res://content_mismatch_screen.tscn -- --demo
##   godot --headless --path godot res://content_mismatch_screen.tscn -- --smoke
##
## The synthetic `--smoke` path builds two fresh instances, checks the hidden
## initial state, `set_failure`, both button signals, and prints:
##   CONTENT_MISMATCH_UI status=ok runs=2 code=content_hash.mismatch checksum=<8 hex>
##
## See docs/05 - Multiplayer.md §Content-mismatch client screen and docs/93.

signal retry_requested
signal quit_requested

const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const Design = preload("res://ui_theme.gd")
const DEMO_HASH := "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
## `Control.accessibility_live` values (Godot 4.7 exposes the property, not the
## named enum constants). The error code line is assertive so screen readers
## announce a refused load/session immediately.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_ASSERTIVE := 2
const LOCAL_ERROR_PREFIXES := ["content.", "content_", "save.content", "save.invalid_content"]

var _has_failure := false
var _mode := "server"
var _code := ""
var _message := ""
var _client_hash := ""
var _detail := ""
var _i18n = WorldI18n.new()

var _panel: PanelContainer
var _title_label: Label
var _code_label: Label
var _message_label: Label
var _hash_label: Label
var _instruction_label: Label
var _safety_label: Label
var _retry_button: Button
var _quit_button: Button

# Smoke only: a child instance must build its UI without starting a nested run.
var _suppress_smoke := false

var _smoke_pass := ""
var _smoke_checks := 0
var _smoke_failures := 0
var _smoke_stages: Array = []


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var smoke := args.has("--smoke") and not _suppress_smoke
	if smoke:
		# Pin EN before the UI is built so the button copy and the synthetic
		# checks do not depend on the host locale.
		_i18n = WorldI18n.new(WorldI18n.DEFAULT_LOCALE)
	_build_ui()
	_apply_direction()
	if not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)
	if _suppress_smoke:
		visible = false
		return
	if smoke:
		if not _has_failure:
			visible = false
		_run_smoke()
		return
	if args.has("--demo"):
		set_failure(
			"content_hash.mismatch",
			"client content registry does not match the server pin",
			DEMO_HASH
		)
		return
	if not _has_failure:
		visible = false
	elif _mode == "local":
		call_deferred("focus_default")


## True when a local load/save error code belongs on the read-only mismatch
## panel. Covers bridge D-034 codes (`content_pack_*`, `content_identity_*`,
## `content_read_only`), content loader errors (`content.*`), and server-style
## save content codes (`save.content_*`, `save.invalid_content_identity`).
## Other load failures (corrupt JSON, seed mismatch, missing file) keep their
## existing generic path.
static func is_local_content_error(code: String) -> bool:
	var trimmed := code.strip_edges()
	if trimmed.is_empty():
		return false
	for prefix in LOCAL_ERROR_PREFIXES:
		if trimmed.begins_with(str(prefix)):
			return true
	return false


## Store the rejected hello details and show the overlay. Code, message, and
## hash are rendered verbatim; this screen never changes the client's content.
func set_failure(code: String, message: String, client_hash: String) -> void:
	_build_ui()
	_mode = "server"
	_code = code
	_message = message
	_client_hash = client_hash
	_detail = ""
	_has_failure = true
	visible = true
	_refresh()


## Show the read-only local-save content refusal. `detail` is an optional
## opaque location or pack hint rendered verbatim; nothing is read or written.
func set_local_failure(code: String, message: String, detail: String = "") -> void:
	_build_ui()
	_mode = "local"
	_code = code
	_message = message
	_client_hash = ""
	_detail = detail
	_has_failure = true
	visible = true
	_refresh()
	focus_default()


## Focus the safe primary action (retry) once the panel is in the tree.
func focus_default() -> void:
	if not _has_failure or not visible or _retry_button == null:
		return
	if is_inside_tree() and _retry_button.is_visible_in_tree():
		_retry_button.grab_focus()


## Configure the owner integration before adding the screen to the tree.
## `suppress_smoke` keeps a child instance from starting its own nested
## `--smoke` run when the owner probe is the one under test: it only builds the
## UI and waits for `set_failure()`. The child's standalone `--smoke` path is
## unaffected because it runs on the owner instance. A non-empty `locale`
## selects the display locale; empty keeps the process locale.
func configure(suppress_smoke: bool, locale: String = "") -> void:
	_suppress_smoke = suppress_smoke
	if locale != "":
		_i18n = WorldI18n.new(locale)
		if not _i18n.locale_changed.is_connected(_on_locale_changed):
			_i18n.locale_changed.connect(_on_locale_changed)
		_apply_direction()
		if _panel != null:
			_refresh()


## Active layout direction ("ltr"/"rtl") for overlay mirroring (docs/16 §11c).
func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(_i18n.direction())


## Mirror/unmirror the overlay root for `direction`; the centered panel and
## button row inherit it while raw codes and the client hash stay LTR-readable.
func apply_direction(direction: String) -> void:
	UiDirection.apply_root(self, UiDirection.normalize(direction))
	for control in [_code_label, _message_label, _hash_label]:
		if control is Control:
			(control as Control).text_direction = Control.TEXT_DIRECTION_LTR


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


func _on_locale_changed(_locale: String) -> void:
	_apply_direction()


## Rendered state for headless tests. Intentionally the whole public contract:
## the panel text is derived from these values.
func snapshot() -> Dictionary:
	return {
		"visible": visible,
		"mode": _mode,
		"code": _code,
		"message": _message,
		"client_hash": _client_hash,
		"detail": _detail,
	}


## Read-only screen-reader contract for headless smokes.
func accessibility_snapshot() -> Dictionary:
	return {
		"mode": _mode,
		"locale": _i18n.locale() if _i18n != null else "",
		"visible": visible,
		"title": _a11y_entry(_title_label, "heading"),
		"code": _a11y_entry(_code_label, "status"),
		"message": _a11y_entry(_message_label, "label"),
		"detail": _a11y_entry(_hash_label, "label"),
		"instruction": _a11y_entry(_instruction_label, "label"),
		"safety": _a11y_entry(_safety_label, "label"),
		"retry": _a11y_entry(_retry_button, "button"),
		"close": _a11y_entry(_quit_button, "button"),
	}


func _a11y_entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {
			"name": "",
			"description": "",
			"role": role,
			"live": "off",
			"focus_mode": "none",
		}
	var live := "off"
	if control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		live = "assertive"
	var focus_mode := "none"
	if control.focus_mode == Control.FOCUS_ALL:
		focus_mode = "all"
	elif control.focus_mode == Control.FOCUS_CLICK:
		focus_mode = "click"
	return {
		"name": control.accessibility_name,
		"description": control.accessibility_description,
		"role": role,
		"live": live,
		"focus_mode": focus_mode,
	}


## Map the safe close/cancel and accept actions for keyboard and gamepad. Esc/B
## is cancel; Enter/A accepts the focused button. Other events pass through.
func action_for_event(event: InputEvent) -> String:
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return ""
		var code := int(key.keycode) if key.keycode != 0 else int(key.physical_keycode)
		if code == KEY_ESCAPE:
			return "ui_cancel"
		if code == KEY_ENTER or code == KEY_KP_ENTER:
			return "ui_accept"
	elif event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		if not button.pressed:
			return ""
		if button.button_index == JOY_BUTTON_B:
			return "ui_cancel"
		if button.button_index == JOY_BUTTON_A:
			return "ui_accept"
	if event.is_action_pressed("ui_cancel"):
		return "ui_cancel"
	if event.is_action_pressed("ui_accept"):
		return "ui_accept"
	return ""


func _unhandled_input(event: InputEvent) -> void:
	if not _has_failure or not visible:
		return
	var action := action_for_event(event)
	if action == "ui_cancel":
		if press_quit():
			get_viewport().set_input_as_handled()
	elif action == "ui_accept":
		var owner := get_viewport().gui_get_focus_owner()
		if owner == _retry_button:
			if press_retry():
				get_viewport().set_input_as_handled()
		elif owner == _quit_button:
			if press_quit():
				get_viewport().set_input_as_handled()


## Emit an explicit retry request. Returns false until a failure is showing.
func press_retry() -> bool:
	if not _has_failure or not visible:
		return false
	retry_requested.emit()
	return true


## Emit an explicit quit request. Returns false until a failure is showing.
func press_quit() -> bool:
	if not _has_failure or not visible:
		return false
	quit_requested.emit()
	return true


func _build_ui() -> void:
	if _panel != null:
		return

	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var background := ColorRect.new()
	background.name = "Background"
	background.color = Color(Design.BG, 0.96)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(background)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(760, 0)
	var padding := Vector4(Design.SPACE_XL, Design.SPACE_XL, Design.SPACE_XL, Design.SPACE_XL)
	_panel.add_theme_stylebox_override(
		"panel", Design.box(Design.SURFACE, Design.DANGER, 2, Design.RADIUS_CARD, padding)
	)
	center.add_child(_panel)

	var box := VBoxContainer.new()
	box.name = "Box"
	box.add_theme_constant_override("separation", 14)
	_panel.add_child(box)

	_title_label = _add_label(box, Design.TYPE_DISPLAY)
	_title_label.add_theme_color_override("font_color", Design.DANGER)

	_code_label = _add_label(box, Design.TYPE_TITLE)
	_code_label.add_theme_color_override("font_color", Design.TEXT)
	_message_label = _add_label(box, Design.TYPE_TITLE)
	_message_label.add_theme_color_override("font_color", Design.TEXT)
	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	_hash_label = _add_label(box, Design.TYPE_TITLE)
	_hash_label.add_theme_color_override("font_color", Design.TEXT_MUTED)
	_hash_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	var separator := HSeparator.new()
	var separator_style := StyleBoxLine.new()
	separator_style.color = Design.BORDER
	separator_style.thickness = 1
	separator.add_theme_stylebox_override("separator", separator_style)
	box.add_child(separator)

	_instruction_label = _add_label(box, Design.TYPE_TITLE)
	_instruction_label.add_theme_color_override("font_color", Design.TEXT)
	_instruction_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	_safety_label = _add_label(box, Design.TYPE_BODY)
	_safety_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_safety_label.add_theme_color_override("font_color", Design.TEXT_MUTED)

	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 12)
	box.add_child(buttons)

	_retry_button = _add_button(
		buttons,
		_t("base.ui.content_mismatch.retry", ""),
		func() -> void: press_retry(),
		Design.BUTTON_PRIMARY
	)
	_quit_button = _add_button(
		buttons,
		_t("base.ui.content_mismatch.quit", ""),
		func() -> void: press_quit(),
		Design.BUTTON_GHOST
	)
	_retry_button.focus_neighbor_right = _quit_button.get_path()
	_quit_button.focus_neighbor_left = _retry_button.get_path()
	_retry_button.accessibility_live = A11Y_LIVE_OFF
	_quit_button.accessibility_live = A11Y_LIVE_OFF

	_refresh()


func _add_label(parent: VBoxContainer, font_size: int) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", font_size)
	parent.add_child(label)
	return label


func _add_button(
	parent: HBoxContainer,
	text: String,
	callback: Callable,
	kind: String = Design.BUTTON_SECONDARY
) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(140, 42)
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])
	button.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


func _refresh() -> void:
	if _panel == null:
		return
	var local := _mode == "local"
	_title_label.text = _t(
		"base.ui.content_mismatch.local.title" if local else "base.ui.content_mismatch.title",
		""
	)
	_code_label.text = _t(
		"base.ui.content_mismatch.local.code" if local else "base.ui.content_mismatch.code",
		"",
		{"value": _display(_code)}
	)
	_message_label.text = _t(
		"base.ui.content_mismatch.local.message" if local else "base.ui.content_mismatch.message",
		"",
		{"value": _display(_message)}
	)
	if local:
		_hash_label.text = _t(
			"base.ui.content_mismatch.local.detail", "", {"value": _display(_detail)}
		)
		_instruction_label.text = _t("base.ui.content_mismatch.local.instruction", "")
		_safety_label.text = _t("base.ui.content_mismatch.local.safety", "")
	else:
		_hash_label.text = _t(
			"base.ui.content_mismatch.client_hash", "", {"value": _display(_client_hash)}
		)
		_instruction_label.text = _t("base.ui.content_mismatch.instruction", "")
		_safety_label.text = _t("base.ui.content_mismatch.safety", "")
	_retry_button.text = _t(
		"base.ui.content_mismatch.local.retry" if local else "base.ui.content_mismatch.retry",
		""
	)
	_quit_button.text = _t(
		"base.ui.content_mismatch.local.close" if local else "base.ui.content_mismatch.quit",
		""
	)
	_refresh_accessibility()


func _refresh_accessibility() -> void:
	if _panel == null:
		return
	var local := _mode == "local"
	var description := _safety_label.text
	_panel.accessibility_name = _title_label.text
	_panel.accessibility_description = description
	_title_label.accessibility_name = _title_label.text
	_title_label.accessibility_description = description
	_code_label.accessibility_name = _code_label.text
	_message_label.accessibility_name = _message_label.text
	_hash_label.accessibility_name = _hash_label.text
	_instruction_label.accessibility_name = _instruction_label.text
	_safety_label.accessibility_name = _safety_label.text
	_code_label.accessibility_live = A11Y_LIVE_ASSERTIVE
	if local:
		_title_label.accessibility_description = _t(
			"base.ui.content_mismatch.local.a11y.description", ""
		)
		_retry_button.accessibility_name = _retry_button.text
		_retry_button.accessibility_description = _t(
			"base.ui.content_mismatch.local.a11y.retry", ""
		)
		_quit_button.accessibility_name = _quit_button.text
		_quit_button.accessibility_description = _t(
			"base.ui.content_mismatch.local.a11y.close", ""
		)
	else:
		_retry_button.accessibility_name = _retry_button.text
		_retry_button.accessibility_description = _t(
			"base.ui.content_mismatch.a11y.retry", ""
		)
		_quit_button.accessibility_name = _quit_button.text
		_quit_button.accessibility_description = _t(
			"base.ui.content_mismatch.a11y.quit", ""
		)


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback
	return str(_i18n.t(key, values))


func _display(value: String) -> String:
	return value if value != "" else _t("base.ui.content_mismatch.none", "")


func _render_checksum(target) -> String:
	var snap: Dictionary = target.snapshot()
	return _fnv32("\n".join([
		"visible=" + str(snap.get("visible", false)),
		"code=" + str(snap.get("code", "")),
		"message=" + str(snap.get("message", "")),
		"client_hash=" + str(snap.get("client_hash", "")),
		"title=" + str(target._title_label.text),
		"code_line=" + str(target._code_label.text),
		"message_line=" + str(target._message_label.text),
		"hash_line=" + str(target._hash_label.text),
		"instruction=" + str(target._instruction_label.text),
	]))


func _stage(target, name: String) -> void:
	var checksum := _render_checksum(target)
	_smoke_stages.append("%s.%s=%s" % [_smoke_pass, name, checksum])
	print(
		"CONTENT_MISMATCH_UI_STAGE pass=%s stage=%s checksum=%s"
		% [_smoke_pass, name, checksum]
	)


func _run_smoke() -> void:
	_run_smoke_pass(self, "first")

	var second = (get_script() as GDScript).new()
	second.configure(true, WorldI18n.DEFAULT_LOCALE)
	add_child(second)
	_run_smoke_pass(second, "second")

	var checksum := _fnv32("\n".join(_smoke_stages))
	if _smoke_failures == 0:
		print(
			"CONTENT_MISMATCH_UI status=ok runs=2 code=content_hash.mismatch checksum=%s"
			% checksum
		)
		get_tree().quit(0)
		return
	print(
		(
			"CONTENT_MISMATCH_UI status=fail runs=2 code=content_hash.mismatch"
			+ " checks=%d errors=%d checksum=%s"
		)
		% [_smoke_checks, _smoke_failures, checksum]
	)
	get_tree().quit(1)


func _run_smoke_pass(target, pass_name: String) -> void:
	_smoke_pass = pass_name
	var events: Array = []
	target.connect("retry_requested", func() -> void: events.append("retry"))
	target.connect("quit_requested", func() -> void: events.append("quit"))

	_check(not bool(target.snapshot()["visible"]), "initial.hidden")
	_check(str(target.snapshot()["code"]) == "", "initial.code")
	_check(str(target.snapshot()["message"]) == "", "initial.message")
	_check(str(target.snapshot()["client_hash"]) == "", "initial.hash")
	_stage(target, "initial")

	var message := "client content registry does not match the server pin"
	target.set_failure("content_hash.mismatch", message, DEMO_HASH)
	var snap: Dictionary = target.snapshot()
	_check(bool(snap["visible"]), "failure.visible")
	_check(str(snap["code"]) == "content_hash.mismatch", "failure.code", str(snap["code"]))
	_check(str(snap["message"]) == message, "failure.message", str(snap["message"]))
	_check(str(snap["client_hash"]) == DEMO_HASH, "failure.hash", str(snap["client_hash"]))
	_check(_is_hex64(str(snap["client_hash"])), "failure.hash_shape", str(snap["client_hash"]))
	_check(
		str(target._title_label.text) == _t("base.ui.content_mismatch.title", ""),
		"failure.title",
		str(target._title_label.text)
	)
	_check(
		str(target._code_label.text).contains("content_hash.mismatch"),
		"failure.code_line",
		str(target._code_label.text)
	)
	_check(
		str(target._message_label.text).contains(message),
		"failure.message_line",
		str(target._message_label.text)
	)
	_check(
		str(target._hash_label.text).contains(DEMO_HASH),
		"failure.hash_line",
		str(target._hash_label.text)
	)
	_check(
		str(target._instruction_label.text).contains("exact content pack"),
		"failure.instruction",
		str(target._instruction_label.text)
	)
	_check(
		str(target._instruction_label.text).contains("reconnect"),
		"failure.reconnect",
		str(target._instruction_label.text)
	)
	_check(events.is_empty(), "failure.no_auto_signal", str(events))
	_stage(target, "failure")

	target.set_failure("content_hash.mismatch", "updated server detail", DEMO_HASH)
	_check(
		str(target.snapshot()["message"]) == "updated server detail",
		"replacement.message",
		str(target.snapshot()["message"])
	)
	_check(bool(target.snapshot()["visible"]), "replacement.visible")
	_stage(target, "replacement")

	_check(bool(target.press_retry()), "retry.accepted")
	_check(events.size() == 1 and events[0] == "retry", "retry.signal", str(events))
	_check(bool(target.snapshot()["visible"]), "retry.no_auto_hide")
	_stage(target, "retry")

	_check(bool(target.press_quit()), "quit.accepted")
	_check(events.size() == 2 and events[1] == "quit", "quit.signal", str(events))
	_check(bool(target.snapshot()["visible"]), "quit.no_auto_hide")
	_stage(target, "quit")


func _check(condition: bool, label: String, detail: String = "") -> void:
	_smoke_checks += 1
	if condition:
		return
	_smoke_failures += 1
	print("CONTENT_MISMATCH_UI_FAIL pass=%s %s %s" % [_smoke_pass, label, detail])


func _is_hex64(value: String) -> bool:
	if value.length() != 64:
		return false
	for index in range(value.length()):
		var character := value[index]
		if not (
			(character >= "0" and character <= "9")
			or (character >= "a" and character <= "f")
		):
			return false
	return true


func _fnv32(text: String) -> String:
	var hash := 2166136261
	for byte in text.to_utf8_buffer():
		hash = (hash ^ int(byte)) & 0xffffffff
		hash = (hash * 16777619) & 0xffffffff
	return "%08x" % hash
