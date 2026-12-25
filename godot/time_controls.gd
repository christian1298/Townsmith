extends PanelContainer

## Visible D-021 time controls.
##
## One compact HUD cluster: the current day/time, Pause / 1× / 2× / 4×, a
## visible paused banner, and an authority hint. It owns presentation and input
## only. The host owns the simulation and the socket:
##
## - single-player (`MODE_LOCAL`): pressing a control emits `pause_requested`
##   or `rate_requested`; the world applies it. There is no auto-resume.
## - multiplayer (`MODE_SERVER`): the server is authoritative. A client without
##   `time.control` sees a read-only rate, and the vote button appears only
##   when the host says a vote is possible. Admin presses emit the same
##   requests, and the host sends the existing `time_control` command.
##
## The cluster never advances simulation time and never changes its own rate
## optimistically: the host feeds the authoritative state back through
## `set_local_state` / `set_server_state`.
##
## Keyboard and pad: every button is focusable. The world scene maps Space and
## the 1/2/4 keys when no text field owns focus, and routes the pad's A/D-pad
## to the focused control. Reduced motion is unaffected because this cluster
## has no tweens or transitions.
##
## Screen-reader semantics: the clock, the paused banner, and the authority hint
## are polite live regions; state changes also update a transparent polite
## announcement proxy. `accessibility_snapshot()` exposes the property state for
## the deterministic smoke.

signal pause_requested(paused: bool)
signal rate_requested(rate: int)
signal vote_requested()

const Design = preload("res://ui_theme.gd")
## Compact button padding: the cluster keeps its fixed 64 px HUD slot while
## the shared preset supplies the surface, border, radius, and focus ring.
const COMPACT_MARGINS := Vector4(Design.SPACE_S, 2, Design.SPACE_S, 2)

const MODE_LOCAL := "local"
const MODE_SERVER := "server"
const RATES := [1, 2, 4]
const DEFAULT_RATE := 1

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants).
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2

var _i18n = null
var _mode := MODE_LOCAL
var _paused := false
var _rate := DEFAULT_RATE
var _pause_reason := ""
var _can_control := true
var _can_vote := false
var _vote_possible := false
var _vote_open := false
var _vote_cooldown := false
var _vote_action := ""
var _day := 0
var _time_text := "00:00"
var _announcement := ""
var _last_change := ""
## Last theme mode the cluster chrome was resolved for. `apply_theme()` is a
## no-op until this changes, so the world HUD refresh can call it every frame.
var _theme_mode := ""

var _box: VBoxContainer
var _top_row: HBoxContainer
var _clock_label: Label
var _paused_banner: Label
var _authority_label: Label
var _button_row: HBoxContainer
var _pause_button: Button
var _rate_buttons: Dictionary = {}
var _vote_button: Button
var _live_label: Label


func _ready() -> void:
	if _box == null:
		_build_ui()
	apply_theme(true)
	_render()


## The world supplies its localization table. A null table falls back to the
## built-in English table shipped in `world_i18n.gd`.
func configure(translations) -> void:
	_i18n = translations
	_render()


func set_mode(mode: String) -> void:
	_mode = MODE_SERVER if mode == MODE_SERVER else MODE_LOCAL
	_render()


func mode() -> String:
	return _mode


func is_paused() -> bool:
	return _paused


func rate() -> int:
	return _rate


func pause_reason() -> String:
	return _pause_reason


## Feed the single-player state. This is the only path that may set the local
## pause and speed; the cluster still emits requests instead of mutating them
## on its own.
func set_local_state(paused: bool, rate: int, reason: String = "") -> void:
	var fair := _normalize_rate(rate)
	_apply_state(paused, fair, reason if paused else "")
	_can_control = true
	_vote_possible = false
	_vote_open = false
	_vote_cooldown = false
	_render()


## Feed the authoritative multiplayer state. `can_control` is `time.control`;
## `can_vote` is `time.vote`. The vote button is visible only when a vote is
## actually possible (permission, no open vote, no cooldown).
func set_server_state(
	paused: bool,
	rate: int,
	can_control: bool,
	can_vote: bool,
	vote_possible: bool,
	vote_open: bool = false,
	vote_cooldown: bool = false,
	reason: String = ""
) -> void:
	var fair := _normalize_rate(rate)
	_apply_state(paused, fair, reason if paused else "")
	_can_control = can_control
	_can_vote = can_vote
	_vote_possible = vote_possible
	_vote_open = vote_open
	_vote_cooldown = vote_cooldown
	_render()


func set_clock(day: int, time_text: String) -> void:
	var next_day := maxi(day, 0)
	var next_time := time_text.strip_edges()
	if next_time.is_empty():
		next_time = "00:00"
	if next_day == _day and next_time == _time_text:
		return
	_day = next_day
	_time_text = next_time
	_render()


func set_vote_action(action: String) -> void:
	_vote_action = action.strip_edges().to_lower()
	_render()


## Press the Pause/Resume control as the player would. A server client without
## `time.control` cannot emit a command.
func press_pause() -> bool:
	if not _can_control:
		return false
	pause_requested.emit(not _paused)
	return true


## Press a speed control. A server client without `time.control` cannot emit a
## command, and a paused local clock resumes explicitly when a rate is chosen.
func press_rate(rate_value: int) -> bool:
	if not _can_control:
		return false
	var fair := _normalize_rate(rate_value)
	if fair == _rate and not _paused:
		return false
	rate_requested.emit(fair)
	return true


## Request the vote affordance. It is a no-op unless the host exposed it.
func press_vote() -> bool:
	if not _vote_visible():
		return false
	vote_requested.emit()
	return true


func has_control_focus() -> bool:
	var owner := get_viewport().gui_get_focus_owner()
	return owner != null and is_ancestor_of(owner)


func focus_first() -> bool:
	if _pause_button == null:
		return false
	_pause_button.grab_focus()
	return true


## Plain data snapshot for the deterministic smoke.
func snapshot() -> Dictionary:
	var labels: Array[String] = []
	for value in RATES:
		var button: Button = _rate_buttons.get(value)
		labels.append(_button_text(button))
	var pause_text := _pause_text()
	return {
		"mode": _mode,
		"paused": _paused,
		"rate": _rate,
		"pause_reason": _pause_reason,
		"can_control": _can_control,
		"can_vote": _can_vote,
		"vote_visible": _vote_visible(),
		"vote_open": _vote_open,
		"vote_cooldown": _vote_cooldown,
		"vote_action": _vote_action,
		"day": _day,
		"time": _time_text,
		"clock_text": _clock_text(),
		"pause_label": pause_text,
		"rate_labels": labels,
		"paused_banner_visible": _paused_banner != null and _paused_banner.visible,
		"paused_banner": _banner_text(),
		"authority_label": _authority_text(),
		"announcement": _announcement,
		"last_change": _last_change,
		"pause_enabled": _button_enabled(_pause_button),
		"rate_enabled": {
			1: _button_enabled(_rate_buttons.get(1)),
			2: _button_enabled(_rate_buttons.get(2)),
			4: _button_enabled(_rate_buttons.get(4)),
		},
		"vote_enabled": _button_enabled(_vote_button),
		"motion": "instant",
	}


## Screen-reader names, descriptions, and live modes.
func accessibility_snapshot() -> Dictionary:
	return {
		"clock": _a11y_entry(_clock_label, "status"),
		"paused": _a11y_entry(_paused_banner, "status"),
		"authority": _a11y_entry(_authority_label, "status"),
		"pause": _a11y_entry(_pause_button, "button"),
		"rate_1": _a11y_entry(_rate_buttons.get(1), "button"),
		"rate_2": _a11y_entry(_rate_buttons.get(2), "button"),
		"rate_4": _a11y_entry(_rate_buttons.get(4), "button"),
		"vote": _a11y_entry(_vote_button, "button"),
		"announcement": _a11y_entry(_live_label, "status"),
		"announcement_text": _announcement,
	}


func _build_ui() -> void:
	custom_minimum_size = Vector2(300.0, 0.0)

	var margin := MarginContainer.new()
	margin.name = "Margin"
	margin.add_theme_constant_override("margin_left", Design.SPACE_S)
	margin.add_theme_constant_override("margin_top", 2)
	margin.add_theme_constant_override("margin_right", Design.SPACE_S)
	margin.add_theme_constant_override("margin_bottom", 2)
	add_child(margin)

	_box = VBoxContainer.new()
	_box.name = "TimeBox"
	_box.add_theme_constant_override("separation", 2)
	margin.add_child(_box)

	_top_row = HBoxContainer.new()
	_top_row.name = "ClockRow"
	_top_row.add_theme_constant_override("separation", Design.SPACE_S)
	_box.add_child(_top_row)
	_clock_label = Label.new()
	_clock_label.name = "Clock"
	_clock_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_top_row.add_child(_clock_label)
	_paused_banner = Label.new()
	_paused_banner.name = "PausedBanner"
	# Warning state: the design system has no separate warning hue, so the
	# paused banner uses the brand accent on a tinted chip instead of an
	# outlined floating label.
	_paused_banner.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_paused_banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_paused_banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_top_row.add_child(_paused_banner)
	_authority_label = Label.new()
	_authority_label.name = "Authority"
	_authority_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_authority_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(_authority_label)

	_button_row = HBoxContainer.new()
	_button_row.name = "Buttons"
	_button_row.add_theme_constant_override("separation", 2)
	_box.add_child(_button_row)
	_pause_button = _add_button("pause", "Pause", func() -> void: press_pause())
	for value in RATES:
		var button := _add_button("speed_%d" % value, "%d×" % value, func() -> void: press_rate(value))
		_rate_buttons[value] = button
	_vote_button = _add_button("vote", "Vote", func() -> void: press_vote())

	_live_label = Label.new()
	_live_label.name = "A11yAnnouncement"
	_live_label.custom_minimum_size = Vector2(1.0, 1.0)
	_live_label.add_theme_font_size_override("font_size", 1)
	_live_label.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live_label.focus_mode = Control.FOCUS_NONE
	_live_label.accessibility_live = A11Y_LIVE_POLITE
	_box.add_child(_live_label)


## Shared toggle button: ghost resting state, accent while the option is
## active (Pause pressed / current speed), and the design system's disabled
## and 2 px focus ring states.
func _add_button(icon_name: String, label: String, callback: Callable) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	Design.set_icon_button(button, icon_name, label, label, label, Design.ICON_SIZE_BODY)
	button.custom_minimum_size = Vector2(28.0, 26.0)
	_style_toggle_button(button)
	button.pressed.connect(callback)
	_button_row.add_child(button)
	return button


## Every focusable toggle in the cluster, in build order.
func _toggle_buttons() -> Array:
	var buttons: Array = [_pause_button, _vote_button]
	for value in RATES:
		buttons.append(_rate_buttons.get(value))
	return buttons


## Re-resolve the cluster's chrome from the active theme mode (docs/13 §7.1).
## The cluster sits under the HUD CanvasLayer, so the root theme never reaches
## it. Idempotent: the world HUD refresh calls it and it is a no-op until the
## mode actually changes. Visual only - no control, text, or focus change.
func apply_theme(force := false) -> void:
	var mode := Design.mode()
	if not force and mode == _theme_mode:
		return
	_theme_mode = mode
	if _box == null:
		return
	add_theme_stylebox_override("panel", Design.compact_panel_style())
	_clock_label.add_theme_color_override("font_color", Design.text())
	_paused_banner.add_theme_color_override("font_color", Design.accent())
	_paused_banner.add_theme_stylebox_override(
		"normal",
		Design.box(
			Color(Design.accent(), 0.14),
			Design.accent(),
			1,
			Design.RADIUS_SMALL,
			Vector4(Design.SPACE_S, 0, Design.SPACE_S, 0)
		)
	)
	_authority_label.add_theme_color_override("font_color", Design.text_muted())
	for button in _toggle_buttons():
		if button != null:
			_style_toggle_button(button)


func _style_toggle_button(button: Button) -> void:
	var styles: Dictionary = Design.button_styles(Design.BUTTON_GHOST)
	styles["pressed"] = Design.box(
		Design.accent(), Color.TRANSPARENT, 0, Design.RADIUS_SMALL, COMPACT_MARGINS
	)
	styles["hover_pressed"] = Design.box(
		Design.accent_hover(), Color.TRANSPARENT, 0, Design.RADIUS_SMALL, COMPACT_MARGINS
	)
	for state in styles:
		var style: StyleBoxFlat = styles[state]
		if state != "focus":
			style.content_margin_left = COMPACT_MARGINS.x
			style.content_margin_top = COMPACT_MARGINS.y
			style.content_margin_right = COMPACT_MARGINS.z
			style.content_margin_bottom = COMPACT_MARGINS.w
		button.add_theme_stylebox_override(state, style)
	var colors: Dictionary = Design.button_colors(Design.BUTTON_GHOST)
	colors["font_pressed_color"] = Design.on_accent()
	colors["font_hover_pressed_color"] = Design.on_accent()
	for item in colors:
		button.add_theme_color_override(item, colors[item])
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.apply_icon_button_colors(button, Design.BUTTON_GHOST)
	button.add_theme_color_override("icon_pressed_color", Design.on_accent())
	button.add_theme_color_override("icon_hover_pressed_color", Design.on_accent())
	button.add_theme_constant_override("icon_max_width", Design.ICON_SIZE_BODY)
	button.add_theme_constant_override("h_separation", 0)


func _apply_state(paused: bool, rate: int, reason: String) -> void:
	var next_reason := reason if paused else ""
	var change := ""
	var was_paused := _paused
	var was_rate := _rate
	_paused = paused
	_rate = rate
	_pause_reason = next_reason
	if _paused != was_paused:
		change = "paused" if _paused else "resumed"
	if _rate != was_rate:
		if change == "paused":
			change = "paused_rate"
		elif change == "resumed":
			change = "resumed_rate"
		else:
			change = "rate"
	_last_change = change


func _render() -> void:
	if _box == null:
		return
	apply_theme()
	_clock_label.text = _clock_text()
	_paused_banner.text = _banner_text()
	_paused_banner.visible = _paused
	_authority_label.text = _authority_text()
	_authority_label.visible = _authority_text() != ""
	var pause_label := _pause_text()
	Design.set_icon_button(
		_pause_button, "play" if _paused else "pause", pause_label, pause_label,
		pause_label, Design.ICON_SIZE_BODY
	)
	_pause_button.toggle_mode = true
	_pause_button.button_pressed = _paused
	_pause_button.disabled = not _can_control
	for value in RATES:
		var button: Button = _rate_buttons.get(value)
		if button == null:
			continue
		var rate_label := _rate_text(value)
		Design.set_icon_button(
			button, "speed_%d" % value, rate_label, rate_label, rate_label,
			Design.ICON_SIZE_BODY
		)
		button.toggle_mode = true
		button.button_pressed = _rate == value and not _paused
		button.disabled = not _can_control
	_vote_button.visible = _vote_visible()
	var vote_label := _vote_text()
	Design.set_icon_button(
		_vote_button, "vote", vote_label, vote_label, vote_label, Design.ICON_SIZE_BODY
	)
	_vote_button.disabled = not _vote_visible()
	_announce_state_change()
	_refresh_accessibility()


func _announce_state_change() -> void:
	match _last_change:
		"paused":
			_announce(_tr("base.ui.time.announce.paused", {"reason": _reason_text()}))
		"resumed":
			_announce(_tr("base.ui.time.announce.resumed", {"rate": _rate}))
		"rate", "paused_rate", "resumed_rate":
			_announce(_tr("base.ui.time.announce.rate", {"rate": _rate}))
	# Keep timeout announcements from re-firing every render: the change tag is
	# consumed once the matching phrase is set.
	if _last_change != "":
		_last_change = ""


func _announce(text: String) -> void:
	_announcement = text
	if _live_label != null:
		_live_label.text = text
		_live_label.accessibility_name = _tr("base.ui.time.a11y.announce_name")
		_live_label.accessibility_description = text


func _refresh_accessibility() -> void:
	if _clock_label != null:
		_clock_label.accessibility_name = _tr("base.ui.time.a11y.clock_name")
		_clock_label.accessibility_description = _clock_text()
		# The clock ticks continuously; a live region would spam the screen
		# reader. Rate and pause changes are announced by the proxy instead.
		_clock_label.accessibility_live = A11Y_LIVE_OFF
	if _paused_banner != null:
		_paused_banner.accessibility_name = _tr("base.ui.time.a11y.paused_name")
		_paused_banner.accessibility_description = _banner_text()
		_paused_banner.accessibility_live = A11Y_LIVE_POLITE
	if _authority_label != null:
		_authority_label.accessibility_name = _tr("base.ui.time.a11y.authority_name")
		_authority_label.accessibility_description = _authority_text()
		_authority_label.accessibility_live = A11Y_LIVE_POLITE
	if _pause_button != null:
		_pause_button.accessibility_name = _pause_text()
		_pause_button.accessibility_description = _tr("base.ui.time.a11y.pause_desc", {
			"state": _tr("base.ui.time.a11y.paused_state") if _paused else _tr("base.ui.time.a11y.running_state"),
		})
	for value in RATES:
		var button: Button = _rate_buttons.get(value)
		if button == null:
			continue
		button.accessibility_name = _tr("base.ui.time.a11y.rate_name", {"rate": value})
		button.accessibility_description = _tr("base.ui.time.a11y.rate_desc", {"rate": value})
	if _vote_button != null:
		_vote_button.accessibility_name = _vote_text()
		_vote_button.accessibility_description = _tr("base.ui.time.a11y.vote_desc")


func _a11y_entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {"name": "", "description": "", "role": role, "live": "off", "visible": false}
	var live := "off"
	if control.accessibility_live == A11Y_LIVE_POLITE:
		live = "polite"
	elif control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		live = "assertive"
	return {
		"name": str(control.accessibility_name),
		"description": str(control.accessibility_description),
		"role": role,
		"live": live,
		"visible": control.is_visible_in_tree(),
	}


func _tr(key: String, params: Dictionary = {}) -> String:
	if _i18n != null and _i18n.has_method("t"):
		return str(_i18n.t(key, params))
	var table := {
		"base.ui.time.clock": "Day {day} · {time}",
		"base.ui.time.pause": "Pause",
		"base.ui.time.resume": "Resume",
		"base.ui.time.rate": "{rate}×",
		"base.ui.time.vote": "Call time vote",
		"base.ui.time.vote_pause": "Vote: pause",
		"base.ui.time.vote_resume": "Vote: resume",
		"base.ui.time.paused.manual": "PAUSED · editing allowed",
		"base.ui.time.paused.focus": "PAUSED — window lost focus · editing allowed",
		"base.ui.time.paused.server": "PAUSED — server · editing allowed",
		"base.ui.time.paused.vote": "PAUSED — vote · editing allowed",
		"base.ui.time.paused.generic": "PAUSED · editing allowed",
		"base.ui.time.reason.manual": "manual",
		"base.ui.time.reason.focus": "window lost focus",
		"base.ui.time.reason.server": "server",
		"base.ui.time.reason.vote": "vote",
		"base.ui.time.reason.other": "paused",
		"base.ui.time.authority.read_only": "Server clock · read-only",
		"base.ui.time.authority.control": "Server clock · time.control",
		"base.ui.time.announce.paused": "Simulation paused ({reason}). Editing remains available.",
		"base.ui.time.announce.rate": "Simulation speed {rate}×.",
		"base.ui.time.announce.resumed": "Simulation resumed at {rate}×.",
		"base.ui.time.a11y.clock_name": "Game clock",
		"base.ui.time.a11y.paused_name": "Pause state",
		"base.ui.time.a11y.authority_name": "Time authority",
		"base.ui.time.a11y.pause_desc": "Current state: {state}. Pausing freezes construction and citizens; editing continues.",
		"base.ui.time.a11y.paused_state": "paused",
		"base.ui.time.a11y.running_state": "running",
		"base.ui.time.a11y.rate_name": "Speed {rate}×",
		"base.ui.time.a11y.rate_desc": "Set the simulation speed to {rate}× and resume if paused.",
		"base.ui.time.a11y.vote_desc": "Ask the server to open a pause or resume vote.",
		"base.ui.time.a11y.announce_name": "Time control",
	}
	var template := str(table.get(key, "!%s!" % key))
	for name in params.keys():
		template = template.replace("{%s}" % str(name), str(params[name]))
	return template


func _clock_text() -> String:
	var day_text: String = str(_day)
	if _i18n != null and _i18n.has_method("format_int"):
		day_text = str(_i18n.format_int(_day))
	return _tr("base.ui.time.clock", {"day": day_text, "time": _time_text})


func _pause_text() -> String:
	return _tr("base.ui.time.resume") if _paused else _tr("base.ui.time.pause")


func _rate_text(value: int) -> String:
	return _tr("base.ui.time.rate", {"rate": value})


func _vote_text() -> String:
	if _vote_action == "resume":
		return _tr("base.ui.time.vote_resume")
	if _vote_action == "pause":
		return _tr("base.ui.time.vote_pause")
	return _tr("base.ui.time.vote")


func _banner_text() -> String:
	if not _paused:
		return ""
	match _pause_reason:
		"focus":
			return _tr("base.ui.time.paused.focus")
		"server":
			return _tr("base.ui.time.paused.server")
		"vote":
			return _tr("base.ui.time.paused.vote")
		"manual":
			return _tr("base.ui.time.paused.manual")
		_:
			return _tr("base.ui.time.paused.generic")


func _reason_text() -> String:
	match _pause_reason:
		"focus":
			return _tr("base.ui.time.reason.focus")
		"server":
			return _tr("base.ui.time.reason.server")
		"vote":
			return _tr("base.ui.time.reason.vote")
		"manual":
			return _tr("base.ui.time.reason.manual")
		_:
			return _tr("base.ui.time.reason.other")


func _authority_text() -> String:
	if _mode != MODE_SERVER:
		return ""
	return _tr("base.ui.time.authority.control") if _can_control \
		else _tr("base.ui.time.authority.read_only")


func _vote_visible() -> bool:
	return _mode == MODE_SERVER and _can_vote and _vote_possible \
		and not _vote_open and not _vote_cooldown


func _button_enabled(button: Button) -> bool:
	return button != null and button.visible and not button.disabled


func _button_text(button: Button) -> String:
	return "" if button == null else Design.button_label(button)


func _normalize_rate(value: int) -> int:
	return value if value in RATES else DEFAULT_RATE
