extends PanelContainer

## Developer time-vote panel (client-only; no networking).
##
## Renders one protocol `TimeVoteStatus` dictionary and composes the exact D-021
## time-vote wire commands. The owning client owns the socket: feed `set_status`,
## `set_permissions`, `set_error`, and send every dictionary received on
## `command_issued`. This scene never connects, sends, or applies a vote itself.
##
## Run:
##   godot --path godot res://time_vote_panel.tscn
##   godot --headless --path godot res://time_vote_panel_smoke.tscn
##
## See docs/05 - Multiplayer.md §Time-vote client panel (developer).
##
## Labels resolve through `WorldI18n` (`base.ui.time_vote.*`) EN/DE tables and
## loaded language packs (`set_locale`); the surrounding `mp_client.gd` remains
## raw English. Error lines are keyed by the stable protocol code rather than the
## server message, so the same code always renders the same line.
##
## RTL (docs/16 §11c): the root mirrors through `UiDirection.apply_root()` on
## startup and `WorldI18n.locale_changed`, so rows, buttons, status/error/help
## controls mirror while numeric/data labels (vote ids, ticks, counts, target,
## initiator, clock, codes) keep explicit LTR text flow. EN/DE/neutral restore
## exact LTR geometry.
##
## Screen-reader semantics: every label and button carries an
## `accessibility_name`/`accessibility_description`; the state and tally lines
## are polite live regions so vote transitions are announced, and the error
## line is assertive so a rejection interrupts. `accessibility_snapshot()`
## exposes the property state for the headless smoke.
##
## Copy status: a focusable **Copy status** action appears and enables only
## while a modeled status dictionary exists. It copies a deterministic,
## localized two-column TSV summary (state, action, time, initiator, yes, no,
## online, window, cooldown, paused, permissions, error) in fixed row order.
## The action is presentation-only: it never emits `command_issued`, changes
## no panel state/permissions, and touches no socket, protocol, save, or
## checksum. Headless/no-clipboard runs record the exact text and report the
## unavailable outcome honestly through the clipboard seam.

signal command_issued(command: Dictionary)

const ACTIONS := ["pause", "resume"]

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const NOT_AVAILABLE := "—"

## Fixed order of copied status rows: field id, label key suffix, fallback.
const COPY_FIELDS := [
	["state", "copy_field_state", "State"],
	["action", "copy_field_action", "Action"],
	["time", "copy_field_time", "Time"],
	["initiator", "copy_field_initiator", "Initiator"],
	["yes", "copy_field_yes", "Yes"],
	["no", "copy_field_no", "No"],
	["online", "copy_field_online", "Online"],
	["window", "copy_field_window", "Window"],
	["cooldown", "copy_field_cooldown", "Cooldown"],
	["paused", "copy_field_paused", "Paused"],
	["permissions", "copy_field_permissions", "Permissions"],
	["error", "copy_field_error", "Error"],
]

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). State/tally are polite; the error line is assertive.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2

const ERROR_CODES := [
	"vote.open",
	"vote.cooldown",
	"vote.min_online",
	"vote.unknown_player",
	"vote.duplicate",
	"vote.closed",
	"vote.unavailable",
	"vote.action_unsupported",
	"vote.action_required",
	"role.forbidden",
]

const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")

const KEY_PREFIX := "base.ui.time_vote."

var _i18n = WorldI18n.new("en")
var locale := "en"

var _can_vote := false
var _is_admin := false
var _status: Dictionary = {}
var _has_status := false
var _error_code := ""
var _error_detail := ""
var _local_voted_vote_id := -1

var _box: VBoxContainer
var _title: Label
var _state_label: Label
var _target_label: Label
var _initiator_label: Label
var _tally_label: Label
var _window_label: Label
var _cooldown_label: Label
var _clock_label: Label
var _error_label: Label
var _call_pause: Button
var _call_resume: Button
var _yes: Button
var _no: Button
var _cancel: Button
var _copy_button: Button
var _copy_status_label: Label
var _copy_live: Label
var _copy_status_kind := ""
var _copy_status_reason := ""
var _copy_requests := 0
var _last_copied_text := ""
var _last_copy_result: Dictionary = {}
var _clipboard_writer: Callable


func _ready() -> void:
	if _box == null:
		_build_ui()
	_apply_direction()
	if not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)
	_refresh()


## Active layout direction ("ltr"/"rtl") for panel mirroring (docs/16 §11c).
func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(_i18n.direction())


## Mirror/unmirror the panel root for `direction`. The vertical box and button
## rows inherit `layout_direction` and mirror as a unit; data/status lines keep
## explicit LTR text flow so vote ids, ticks, counts, names, and codes read
## verbatim.
func apply_direction(direction: String) -> void:
	UiDirection.apply_root(self, UiDirection.normalize(direction))
	_apply_value_direction()


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


func _on_locale_changed(_resolved: String) -> void:
	if _i18n != null:
		locale = _i18n.locale()
	_apply_direction()
	_refresh()


func _apply_value_direction() -> void:
	for control in [
		_state_label, _target_label, _initiator_label, _tally_label,
		_window_label, _cooldown_label, _clock_label, _error_label,
		_copy_status_label, _copy_live,
	]:
		if control is Control:
			(control as Control).text_direction = Control.TEXT_DIRECTION_LTR


## Set the local role flags. Calls and ballots require `can_vote`; cancel
## requires `is_admin`.
func set_permissions(can_vote: bool, is_admin: bool) -> void:
	_can_vote = can_vote
	_is_admin = is_admin
	_refresh()


## Replace the rendered status with one protocol `TimeVoteStatus` dictionary.
## Unknown keys are ignored; a new `vote_id` naturally unlocks a fresh ballot.
func set_status(status: Dictionary) -> void:
	_status = status.duplicate(true)
	_has_status = true
	_refresh()


## Override only the authoritative pause flag, preserving every other status
## field. The owning client feeds this from the same `snapshot.paused` value it
## renders, so the panel cannot show a stale or locally guessed time state.
## This method never emits a vote command.
func set_paused(value: bool) -> void:
	_status["paused"] = value
	if _has_status:
		_refresh()


## Show a stable, code-keyed error line. The server message is only a fallback
## for a code the panel does not know.
func set_error(code: String, message: String) -> void:
	_error_code = code
	_error_detail = message
	_refresh()


func clear_error() -> void:
	_error_code = ""
	_error_detail = ""
	_refresh()


## Switch the display locale. `en` / `de` are built-in and loaded language
## packs resolve by code (including their layout direction); anything else
## falls back to English. Returns the resolved locale.
func set_locale(code: String) -> String:
	var normalized := code.strip_edges().to_lower().replace("-", "_")
	if normalized.is_empty():
		normalized = "en"
	var resolved: String = _i18n.set_locale(normalized)
	locale = resolved
	_apply_direction()
	_refresh()
	return resolved


## Emit a call for `pause` or `resume`. Returns whether a command was emitted.
func press_call(target: String) -> bool:
	var normalized := target.strip_edges().to_lower()
	if normalized not in ACTIONS:
		return false
	if not _call_allowed():
		return false
	command_issued.emit({"type": "time_vote", "action": "call", "time": normalized})
	return true


func press_yes() -> bool:
	if not _ballot_allowed():
		return false
	_local_voted_vote_id = _vote_id()
	_refresh()
	command_issued.emit(_ballot_command("yes"))
	return true


func press_no() -> bool:
	if not _ballot_allowed():
		return false
	_local_voted_vote_id = _vote_id()
	_refresh()
	command_issued.emit(_ballot_command("no"))
	return true


func press_cancel() -> bool:
	if not _cancel_allowed():
		return false
	command_issued.emit({"type": "time_vote", "action": "cancel", "time": null})
	return true


## Rendered fields plus actual button states, for headless tests.
func snapshot() -> Dictionary:
	var render := _canonical_render()
	return {
		"locale": locale,
		"title": _tr("title"),
		"state": _state(),
		"state_label": _state_text(),
		"vote_id": _vote_id(),
		"target": _target(),
		"target_label": _target_display(),
		"initiator": _initiator(),
		"initiator_label": _initiator_display(),
		"yes": _yes_count(),
		"no": _no_count(),
		"online": _online_count(),
		"ticks_to_end": _ticks_to_end(),
		"cooldown_remaining": _cooldown_remaining(),
		"paused": _paused(),
		"clock": _clock(),
		"server_checksum": str(_status.get("checksum", "")),
		"can_vote": _can_vote,
		"is_admin": _is_admin,
		"voted": _voted(),
		"call_pause_enabled": _button_enabled(_call_pause, _call_allowed()),
		"call_resume_enabled": _button_enabled(_call_resume, _call_allowed()),
		"yes_enabled": _button_enabled(_yes, _ballot_allowed()),
		"no_enabled": _button_enabled(_no, _ballot_allowed()),
		"cancel_enabled": _button_enabled(_cancel, _cancel_allowed()),
		"call_pause_label": _tr("call_pause"),
		"call_resume_label": _tr("call_resume"),
		"yes_label": _tr("vote_yes"),
		"no_label": _tr("vote_no"),
		"cancel_label": _tr("cancel"),
		"error_code": _error_code,
		"error_line": _error_text(),
		"render": render,
		"render_checksum": _fnv32(render),
		"copy_available": _status_available(),
		"copy_enabled": _copy_button != null and not _copy_button.disabled,
		"snapshot_text": snapshot_text(),
		"copy_status": copy_status_text(),
	}


## Screen-reader semantics for the deterministic smoke. Names and descriptions
## resolve through the panel's EN/DE table; live modes are stable strings and
## the role is derived from each control's job in this panel. `result` is the
## same state line viewed as the final outcome announcement, so pass/fail/
## cancel transitions are announced by the polite state region.
func accessibility_snapshot() -> Dictionary:
	return {
		"locale": locale,
		"title": _a11y_entry(_title, "heading"),
		"state": _a11y_entry(_state_label, "status"),
		"result": _a11y_entry(_state_label, "status"),
		"clock": _a11y_entry(_clock_label, "status"),
		"question": _a11y_entry(_target_label, "label"),
		"initiator": _a11y_entry(_initiator_label, "label"),
		"tally": _a11y_entry(_tally_label, "status"),
		"window": _a11y_entry(_window_label, "label"),
		"cooldown": _a11y_entry(_cooldown_label, "label"),
		"call_pause": _a11y_entry(_call_pause, "button"),
		"call_resume": _a11y_entry(_call_resume, "button"),
		"yes": _a11y_entry(_yes, "button"),
		"no": _a11y_entry(_no, "button"),
		"cancel": _a11y_entry(_cancel, "button"),
		"status": _a11y_entry(_error_label, "status"),
		"copy": _a11y_entry(_copy_button, "button"),
		"copy_status": _a11y_entry(_copy_status_label, "status"),
		"copy_live": _a11y_entry(_copy_live, "status"),
	}


func _build_ui() -> void:
	custom_minimum_size = Vector2(360, 0)

	var margin := MarginContainer.new()
	margin.name = "Margin"
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_bottom", 10)
	add_child(margin)

	_box = VBoxContainer.new()
	_box.name = "Box"
	_box.add_theme_constant_override("separation", 4)
	margin.add_child(_box)

	_title = _add_label(18)
	_state_label = _add_label(0)
	_target_label = _add_label(0)
	_initiator_label = _add_label(0)
	_tally_label = _add_label(0)
	_window_label = _add_label(0)
	_cooldown_label = _add_label(0)
	_clock_label = _add_label(0)

	_error_label = _add_label(0)
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.add_theme_color_override("font_color", Color(0.96, 0.42, 0.38))

	_box.add_child(HSeparator.new())

	var call_row := HBoxContainer.new()
	_box.add_child(call_row)
	_call_pause = _add_button(call_row, func() -> void: press_call("pause"))
	_call_resume = _add_button(call_row, func() -> void: press_call("resume"))

	var ballot_row := HBoxContainer.new()
	_box.add_child(ballot_row)
	_yes = _add_button(ballot_row, func() -> void: press_yes())
	_no = _add_button(ballot_row, func() -> void: press_no())
	_cancel = _add_button(ballot_row, func() -> void: press_cancel())

	_build_copy_ui()


func _build_copy_ui() -> void:
	var copy_row := HBoxContainer.new()
	copy_row.name = "CopyRow"
	_box.add_child(copy_row)

	_copy_button = _add_button(copy_row, func() -> void: _on_copy_pressed())
	_copy_button.name = "CopyStatusButton"
	_style_copy_button(_copy_button)

	_copy_status_label = _add_label(0)
	_copy_status_label.name = "CopyStatus"
	_copy_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_copy_status_label.add_theme_font_size_override("font_size", 11)
	_copy_status_label.add_theme_color_override("font_color", Color(0.98, 0.86, 0.50))
	_copy_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_copy_status_label.visible = false

	_copy_live = Label.new()
	_copy_live.name = "CopyLive"
	_copy_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_copy_live.custom_minimum_size = Vector2(1.0, 1.0)
	_copy_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_copy_live.focus_mode = Control.FOCUS_NONE
	_copy_live.accessibility_live = A11Y_LIVE_POLITE
	_box.add_child(_copy_live)

	_refresh_copy_texts()
	_sync_copy_action()


func _style_copy_button(button: Button) -> void:
	button.add_theme_font_size_override("font_size", 12)
	button.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
	normal.border_color = Color(0.30, 0.36, 0.44, 0.7)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(4)
	normal.set_content_margin_all(5)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.14, 0.18, 0.23, 0.96)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.85)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = Color(0.08, 0.10, 0.13, 0.70)
	disabled.border_color = Color(0.24, 0.28, 0.34, 0.5)
	button.add_theme_stylebox_override("disabled", disabled)
	var focus := StyleBoxFlat.new()
	focus.bg_color = Color(0.16, 0.20, 0.24, 0.98)
	focus.border_color = Color(0.98, 0.78, 0.25, 0.95)
	focus.set_border_width_all(2)
	focus.set_corner_radius_all(5)
	focus.set_content_margin_all(4)
	button.add_theme_stylebox_override("focus", focus)


func _add_label(font_size: int) -> Label:
	var label := Label.new()
	if font_size > 0:
		label.add_theme_font_size_override("font_size", font_size)
	_box.add_child(label)
	return label


func _add_button(parent: Control, callback: Callable) -> Button:
	var button := Button.new()
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


func _refresh() -> void:
	if _box == null:
		return

	_title.text = _tr("title")
	_state_label.text = _tr("label_state", {"state": _state_text()})
	_target_label.text = _tr("label_target", {"target": _target_display()})
	_initiator_label.text = _tr("label_initiator", {"initiator": _initiator_display()})
	_tally_label.text = _tr("label_tally", {
		"yes": _yes_count(), "no": _no_count(), "online": _online_count(),
	})
	_window_label.text = _window_text()
	_cooldown_label.text = _cooldown_text()
	_clock_label.text = _clock_text()
	_error_label.text = _error_text()
	_error_label.visible = _error_code != ""

	_call_pause.text = _tr("call_pause")
	_call_resume.text = _tr("call_resume")
	_yes.text = _tr("vote_yes")
	_no.text = _tr("vote_no")
	_cancel.text = _tr("cancel")

	_call_pause.disabled = not _call_allowed()
	_call_resume.disabled = not _call_allowed()
	_yes.disabled = not _ballot_allowed()
	_no.disabled = not _ballot_allowed()
	_cancel.disabled = not _cancel_allowed()

	_refresh_accessibility()
	_refresh_copy_texts()
	_sync_copy_action()


## Localized screen-reader names and descriptions for every visible part. The
## state and tally lines are polite live regions; the error line is assertive.
## `result` in `accessibility_snapshot()` aliases the state line.
func _refresh_accessibility() -> void:
	if _title != null:
		_title.accessibility_name = _tr("title")
		_title.accessibility_description = _tr("a11y_title_desc")
	if _state_label != null:
		_state_label.accessibility_name = _tr("a11y_state_name")
		_state_label.accessibility_description = _state_text()
		_state_label.accessibility_live = A11Y_LIVE_POLITE
	if _clock_label != null:
		_clock_label.accessibility_name = _tr("a11y_clock_name")
		_clock_label.accessibility_description = _clock_text()
	if _target_label != null:
		_target_label.accessibility_name = _tr("a11y_question_name")
		_target_label.accessibility_description = (
			_tr("a11y_question_desc", {"target": _target_display()})
		)
	if _initiator_label != null:
		_initiator_label.accessibility_name = _tr("a11y_initiator_name")
		_initiator_label.accessibility_description = _initiator_display()
	if _tally_label != null:
		_tally_label.accessibility_name = _tr("a11y_tally_name")
		_tally_label.accessibility_description = _tr("label_tally", {
			"yes": _yes_count(), "no": _no_count(), "online": _online_count(),
		})
		_tally_label.accessibility_live = A11Y_LIVE_POLITE
	if _window_label != null:
		_window_label.accessibility_name = _tr("a11y_window_name")
		_window_label.accessibility_description = _window_text()
	if _cooldown_label != null:
		_cooldown_label.accessibility_name = _tr("a11y_cooldown_name")
		_cooldown_label.accessibility_description = _cooldown_text()
	if _call_pause != null:
		_call_pause.accessibility_name = _tr("call_pause")
		_call_pause.accessibility_description = _tr("a11y_call_pause_desc")
	if _call_resume != null:
		_call_resume.accessibility_name = _tr("call_resume")
		_call_resume.accessibility_description = _tr("a11y_call_resume_desc")
	if _yes != null:
		_yes.accessibility_name = _tr("vote_yes")
		_yes.accessibility_description = _tr("a11y_yes_desc")
	if _no != null:
		_no.accessibility_name = _tr("vote_no")
		_no.accessibility_description = _tr("a11y_no_desc")
	if _cancel != null:
		_cancel.accessibility_name = _tr("cancel")
		_cancel.accessibility_description = _tr("a11y_cancel_desc")
	if _error_label != null:
		_error_label.accessibility_name = _tr("a11y_status_name")
		_error_label.accessibility_description = (
			_error_text() if _error_code != "" else _tr("a11y_status_idle")
		)
		_error_label.accessibility_live = A11Y_LIVE_ASSERTIVE


func _call_allowed() -> bool:
	return _has_status and _can_vote and not _is_open() and _clock() >= _cooldown_until()


func _ballot_allowed() -> bool:
	return _has_status and _can_vote and _is_open() and not _voted()


func _cancel_allowed() -> bool:
	return _has_status and _is_admin and _is_open()


func _voted() -> bool:
	return _has_status and _local_voted_vote_id >= 0 and _local_voted_vote_id == _vote_id()


func _ballot_command(action: String) -> Dictionary:
	return {"type": "time_vote", "action": action, "time": null}


# --- Copy status (read-only presentation action) ---------------------------


func copy_button() -> Button:
	return _copy_button


func copy_status_label() -> Label:
	return _copy_status_label


func live_region() -> Label:
	return _copy_live


func copy_status_text() -> String:
	return _copy_status_label.text if _copy_status_label != null else ""


func copy_live_text() -> String:
	return _copy_live.text if _copy_live != null else ""


func copy_requests() -> int:
	return _copy_requests


func last_copied_text() -> String:
	return _last_copied_text


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


func copy_focused() -> bool:
	return _copy_button != null and _copy_button.visible \
		and not _copy_button.disabled and _copy_button.has_focus()


func focus_copy() -> bool:
	if _copy_button == null or not _copy_button.is_visible_in_tree() \
			or _copy_button.disabled:
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func _status_available() -> bool:
	return _has_status and not _status.is_empty()


func _has_numeric(key: String) -> bool:
	if not _status.has(key):
		return false
	var value = _status[key]
	if value is int:
		return true
	if value is float:
		return is_finite(float(value))
	return false


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _clip(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit).strip_edges()
	return clipped


func _tsv_field(value: String) -> String:
	if value.contains("\t") or value.contains("\n") \
			or value.contains("\r") or value.contains("\""):
		return "\"" + value.replace("\"", "\"\"") + "\""
	return value


func _copy_field_value(field: String) -> String:
	match field:
		"state":
			if not _status.has("state") or not (_status["state"] is String):
				return NOT_AVAILABLE
			return _state_text()
		"action":
			if not _status.has("action"):
				return NOT_AVAILABLE
			var action = _status["action"]
			if action != null and not (action is String):
				return NOT_AVAILABLE
			return _target_display()
		"time":
			if not _has_numeric("clock"):
				return NOT_AVAILABLE
			return _tr("copy_value_time", {"seconds": _fmt_int(_clock())})
		"initiator":
			if not _status.has("initiator") \
					or not (_status["initiator"] is String):
				return NOT_AVAILABLE
			return _initiator_display()
		"yes":
			return _fmt_int(_yes_count()) if _has_numeric("yes") else NOT_AVAILABLE
		"no":
			return _fmt_int(_no_count()) if _has_numeric("no") else NOT_AVAILABLE
		"online":
			return _fmt_int(_online_count()) if _has_numeric("online") \
				else NOT_AVAILABLE
		"window":
			if not _status.has("state") or not _has_numeric("ends_tick"):
				return NOT_AVAILABLE
			return _window_text()
		"cooldown":
			if not _has_numeric("cooldown_until") or not _has_numeric("clock"):
				return NOT_AVAILABLE
			return _cooldown_text()
		"paused":
			if not _status.has("paused") or not (_status["paused"] is bool):
				return NOT_AVAILABLE
			return _yes_no(_paused())
		"permissions":
			return _tr("copy_value_permissions", {
				"vote": _yes_no(_can_vote),
				"admin": _yes_no(_is_admin),
			})
		"error":
			return _error_text() if _error_code != "" \
				else _tr("a11y_status_idle")
	return NOT_AVAILABLE


## Deterministic localized two-column TSV summary of the modeled time-vote
## status fields in fixed COPY_FIELDS order, with LF endings and a trailing
## newline. Absent fields render `—`; no status/empty status returns "".
func snapshot_text() -> String:
	if not _status_available():
		return ""
	var lines := PackedStringArray()
	for row in COPY_FIELDS:
		var label := _tr(str(row[1]))
		var value := _copy_field_value(str(row[0]))
		lines.append(_tsv_field(label) + "\t" + _tsv_field(value))
	return "\n".join(lines) + "\n"


func status_summary_text() -> String:
	return snapshot_text()


func _copy_status_message(kind: String, reason: String = "") -> String:
	match kind:
		"copied":
			return _tr("copied")
		"unavailable":
			if reason == "error":
				return _tr("copy_clipboard_error")
			return _tr("copy_clipboard_unavailable")
		"empty":
			if reason == "absent":
				return _tr("copy_absent")
			return _tr("copy_empty")
	return ""


func _apply_copy_status(message: String) -> void:
	var status_message := _clip(message, A11Y_STATUS_LIMIT)
	var live_message := _clip(message, A11Y_LIVE_LIMIT)
	if _copy_status_label != null:
		_copy_status_label.visible = not status_message.is_empty()
		_copy_status_label.text = status_message
		_copy_status_label.accessibility_description = _clip(
			message if not message.is_empty() else _tr("copy_status_a11y_name"),
			A11Y_DESC_LIMIT
		)
	if _copy_live != null:
		_copy_live.text = live_message
		_copy_live.accessibility_description = _clip(
			message if not message.is_empty() else _tr("copy_live_name"),
			A11Y_DESC_LIMIT
		)


func _set_copy_status(kind: String, reason: String = "") -> void:
	_copy_status_kind = kind
	_copy_status_reason = reason
	_apply_copy_status(_copy_status_message(kind, reason))


func _refresh_copy_texts() -> void:
	if _copy_button != null:
		var text := _clip(_tr("copy"), A11Y_NAME_LIMIT)
		_copy_button.text = text
		_copy_button.tooltip_text = text
		_copy_button.accessibility_name = _clip(
			_tr("copy_a11y_name"), A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(
			_tr("copy_desc"), A11Y_DESC_LIMIT)
	if _copy_status_label != null:
		_copy_status_label.accessibility_name = _clip(
			_tr("copy_status_a11y_name"), A11Y_NAME_LIMIT)
	if _copy_live != null:
		_copy_live.accessibility_name = _clip(
			_tr("copy_live_name"), A11Y_NAME_LIMIT)
	if not _copy_status_kind.is_empty():
		_apply_copy_status(_copy_status_message(
			_copy_status_kind, _copy_status_reason))
	elif _copy_status_label != null:
		_apply_copy_status("")


func _sync_copy_action() -> void:
	if _copy_button == null:
		return
	var available := _status_available()
	_copy_button.visible = available
	_copy_button.disabled = not available
	_copy_button.focus_mode = Control.FOCUS_ALL if available else Control.FOCUS_NONE
	if not available and _copy_button.has_focus():
		_copy_button.release_focus()


## Headless/injectable clipboard seam: normal display servers write through
## `DisplayServer.clipboard_set`; headless (or no-clipboard/error) runs report
## the unavailable outcome while the caller still records the exact text.
func _write_clipboard(text: String) -> Dictionary:
	if _clipboard_writer.is_valid():
		var injected = _clipboard_writer.call(text)
		if injected is Dictionary:
			var injected_dict: Dictionary = injected
			var written := bool(injected_dict.get(
				"written", injected_dict.get("clipboard", false)
			))
			return {
				"clipboard": bool(injected_dict.get("clipboard", written)),
				"written": written,
				"reason": str(injected_dict.get(
					"reason", "" if written else "no_clipboard"
				)),
			}
		var accepted := bool(injected)
		return {
			"clipboard": accepted,
			"written": accepted,
			"reason": "" if accepted else "no_clipboard",
		}
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


## Copy the deterministic localized TSV status summary to the clipboard.
## Read-only presentation action: never emits `command_issued` or mutates the
## status/permissions/error model. Absent/empty states refuse without a
## clipboard write; headless/no-clipboard runs record the exact text honestly.
func copy_status() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "empty",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"bytes": 0,
		"message": "",
	}
	if not _status_available():
		var reason := "absent" if not _has_status else "empty"
		result["reason"] = reason
		_last_copy_result = result.duplicate(true)
		_set_copy_status("empty", reason)
		result["message"] = copy_status_text()
		return result
	var text := snapshot_text()
	if text.strip_edges().is_empty():
		result["reason"] = "empty"
		_last_copy_result = result.duplicate(true)
		_set_copy_status("empty", "empty")
		result["message"] = copy_status_text()
		return result
	result["ok"] = true
	result["rows"] = COPY_FIELDS.size()
	result["text"] = text
	result["bytes"] = text.to_utf8_buffer().size()
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["reason"] = str(clip.get("reason", ""))
	result["status"] = "copied" if bool(result["written"]) else "unavailable"
	_last_copied_text = text
	_last_copy_result = result.duplicate(true)
	_set_copy_status(str(result["status"]), str(result["reason"]))
	result["message"] = copy_status_text()
	return result


func copy_snapshot() -> Dictionary:
	return copy_status()


func _on_copy_pressed() -> void:
	copy_status()


## Keyboard contract shared by `_input()` and the headless smoke. Ctrl+C copies
## from anywhere in the panel; Enter/Space/A activates a focused Copy status.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if _copy_button == null:
		return false
	if ctrl and not shift and code == KEY_C:
		copy_status()
		return true
	if copy_focused() and not shift and not ctrl \
			and code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
		copy_status()
		return true
	return false


## Gamepad seam: D-pad focuses Copy status, A accepts it.
func handle_pad(action: String) -> bool:
	if _copy_button == null:
		return false
	match action:
		"ui_accept":
			if copy_focused():
				copy_status()
				return true
			return false
		"ui_left", "ui_right", "ui_up", "ui_down":
			return focus_copy()
	return false


func handle_joy_button(button: int) -> bool:
	match button:
		JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN:
			return handle_pad("ui_down")
		JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT:
			return handle_pad("ui_right")
		JOY_BUTTON_A:
			return handle_pad("ui_accept")
	return false


func _input(event: InputEvent) -> void:
	if _copy_button == null or not is_visible_in_tree():
		return
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if not key_event.pressed or key_event.echo:
			return
		if handle_key(
			key_event.keycode, key_event.shift_pressed, key_event.ctrl_pressed
		):
			get_viewport().set_input_as_handled()
	elif event is InputEventJoypadButton:
		var joy_event := event as InputEventJoypadButton
		if joy_event.pressed and handle_joy_button(joy_event.button_index):
			get_viewport().set_input_as_handled()


func _state() -> String:
	return str(_status.get("state", "")).to_lower()


func _is_open() -> bool:
	return _state() == "open"


func _state_text() -> String:
	if not _has_status:
		return _tr("state_waiting")
	match _state():
		"idle":
			return _tr("state_idle")
		"open":
			return _tr("state_open")
		"passed":
			return _tr("state_passed")
		"failed":
			return _tr("state_failed")
		"cancelled":
			return _tr("state_cancelled")
		_:
			return _tr("state_unknown", {"state": _state()})


func _target() -> String:
	var action = _status.get("action", null)
	return "" if action == null else str(action)


func _target_display() -> String:
	var target := _target()
	return target if target != "" else _tr("none")


func _initiator() -> String:
	return str(_status.get("initiator", ""))


func _initiator_display() -> String:
	var initiator := _initiator()
	return initiator if initiator != "" else _tr("none")


func _window_text() -> String:
	if not _has_status:
		return _tr("label_window_idle")
	if _is_open():
		return _tr("label_window_open", {
			"seconds": _ticks_to_end(), "tick": _int_field("ends_tick"),
		})
	if _state() in ["passed", "failed", "cancelled"]:
		return _tr("label_window_closed", {"tick": _int_field("ends_tick")})
	return _tr("label_window_idle")


func _cooldown_text() -> String:
	var remaining := _cooldown_remaining()
	if remaining > 0:
		return _tr("label_cooldown_wait", {
			"seconds": remaining, "tick": _cooldown_until(),
		})
	return _tr("label_cooldown_ready")


func _clock_text() -> String:
	return _tr("label_clock", {
		"clock": _clock(), "paused": _yes_no(_paused()),
	})


func _yes_no(value: bool) -> String:
	return _tr("yes") if value else _tr("no")


func _ticks_to_end() -> int:
	if not _is_open():
		return 0
	return maxi(_int_field("ends_tick") - _clock(), 0)


func _cooldown_remaining() -> int:
	if not _has_status:
		return 0
	return maxi(_cooldown_until() - _clock(), 0)


func _cooldown_until() -> int:
	return _int_field("cooldown_until")


func _clock() -> int:
	return _int_field("clock")


func _vote_id() -> int:
	return _int_field("vote_id")


func _yes_count() -> int:
	return _int_field("yes")


func _no_count() -> int:
	return _int_field("no")


func _online_count() -> int:
	return _int_field("online")


func _paused() -> bool:
	var value = _status.get("paused", false)
	return bool(value) if value != null else false


func _int_field(key: String) -> int:
	var value = _status.get(key, 0)
	return 0 if value == null else int(value)


func _error_text() -> String:
	if _error_code == "":
		return ""
	var key := "err_" + _error_code.replace(".", "_")
	var probe := _i18n.t(KEY_PREFIX + key)
	var body: String
	if probe != "" and not (probe.begins_with("!") and probe.ends_with("!")):
		body = probe
	elif _error_detail != "":
		body = _error_detail
	else:
		body = _tr("err_unknown")
	return _tr("error_format", {"message": body, "code": _error_code})


func _tr(key: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return key
	var value := _i18n.t(KEY_PREFIX + key, params)
	if value.begins_with("!") and value.ends_with("!"):
		return key
	return value


func _button_enabled(button: Button, allowed: bool) -> bool:
	if button == null:
		return allowed
	return not button.disabled


func _canonical_render() -> String:
	var buttons := "%d%d%d%d%d" % [
		int(_button_enabled(_call_pause, _call_allowed())),
		int(_button_enabled(_call_resume, _call_allowed())),
		int(_button_enabled(_yes, _ballot_allowed())),
		int(_button_enabled(_no, _ballot_allowed())),
		int(_button_enabled(_cancel, _cancel_allowed())),
	]
	return "\n".join([
		"locale=" + locale,
		"title=" + _tr("title"),
		"state=" + _state(),
		"state_label=" + _state_text(),
		"target=" + _target(),
		"target_label=" + _target_display(),
		"initiator=" + _initiator(),
		"tally=%d/%d/%d" % [_yes_count(), _no_count(), _online_count()],
		"window=" + _window_text(),
		"cooldown=" + _cooldown_text(),
		"clock=" + _clock_text(),
		"error=" + _error_text(),
		"buttons=" + buttons,
	])


func _a11y_entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {
			"name": "",
			"description": "",
			"role": role,
			"class": "",
			"live": "off",
			"visible": false,
			"focus_mode": "none",
			"enabled": false,
			"reachable": false,
		}
	var live := "off"
	if control.accessibility_live == A11Y_LIVE_POLITE:
		live = "polite"
	elif control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		live = "assertive"
	var focus_mode := "none"
	if control.focus_mode == Control.FOCUS_ALL:
		focus_mode = "all"
	elif control.focus_mode == Control.FOCUS_CLICK:
		focus_mode = "click"
	var enabled := true
	if control is BaseButton:
		enabled = not (control as BaseButton).disabled
	return {
		"name": control.accessibility_name,
		"description": control.accessibility_description,
		"role": role,
		"class": control.get_class(),
		"live": live,
		"visible": control.visible,
		"focus_mode": focus_mode,
		"enabled": enabled,
		"reachable": (
			control.is_inside_tree()
			and control.visible
			and control.focus_mode == Control.FOCUS_ALL
		),
	}


func _fnv32(text: String) -> String:
	var hash := 2166136261
	for byte in text.to_utf8_buffer():
		hash = (hash ^ int(byte)) & 0xffffffff
		hash = (hash * 16777619) & 0xffffffff
	return "%08x" % hash
