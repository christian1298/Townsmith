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
##
## Export TSV: a focusable **Export TSV** action beside Copy exports the FULL
## modeled vote as deterministic localized TSV (Section, Field, Value, Missing)
## in fixed field order, independent of focus. Absent fields keep `—` plus a
## localized Missing reason (abstain is not on the wire; voters and the required
## majority are derived only from modeled counts). Export writes atomically
## through a `.tmp` sibling plus rename to `user://exports/time_vote.tsv`
## (injectable directory and bounds, 1,024-row / 1 MiB caps) and is the only
## write: it never emits a vote command or mutates status, permissions, error
## state, or any store/save. Copy and Export share the closed gold focus ring
## (Left/Right switch, Enter/Space/A/click activate, D-pad/A on pad).

signal command_issued(command: Dictionary)

const ACTIONS := ["pause", "resume"]

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const NOT_AVAILABLE := "—"

const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "time_vote.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576

## Fixed export row order: section id, field id. Labels, sections, and Missing
## reasons resolve from `base.ui.time_vote.export_*` keys; field values come
## from the modeled status only (never fabricated).
const EXPORT_FIELDS := [
	["vote", "vote_id"],
	["vote", "kind"],
	["vote", "proposal"],
	["vote", "state"],
	["vote", "status"],
	["vote", "initiator"],
	["vote", "checksum"],
	["tally", "yes"],
	["tally", "no"],
	["tally", "abstain"],
	["tally", "voters"],
	["tally", "online"],
	["tally", "majority"],
	["window", "started_tick"],
	["window", "ends_tick"],
	["window", "remaining"],
	["window", "cooldown_until"],
	["window", "cooldown_remaining"],
	["clock", "paused"],
	["clock", "clock"],
	["permissions", "can_vote"],
	["permissions", "is_admin"],
	["error", "error"],
]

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
var _copy_status_params: Dictionary = {}
var _copy_requests := 0
var _last_copied_text := ""
var _last_copy_result: Dictionary = {}
var _clipboard_writer: Callable

var _export_button: Button
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _export_requests := 0
var _last_exported_text := ""
var _last_export_path := ""
var _last_export_result: Dictionary = {}
var _reduced_motion := false


func _ready() -> void:
	if _box == null:
		_build_ui()
	_wire_action_focus()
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
		"export_available": _status_available(),
		"export_enabled": _export_button != null and not _export_button.disabled,
		"export_requests": _export_requests,
		"export_rows": export_rows().size(),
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
		"export": _a11y_entry(_export_button, "button"),
		"copy_status": _a11y_entry(_copy_status_label, "status"),
		"copy_live": _a11y_entry(_copy_live, "status"),
		"export_status": _a11y_entry(_copy_status_label, "status"),
		"export_live": _a11y_entry(_copy_live, "status"),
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

	_export_button = _add_button(copy_row, func() -> void: _on_export_pressed())
	_export_button.name = "ExportTsvButton"
	_style_copy_button(_export_button)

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


func export_focused() -> bool:
	return _export_button != null and _export_button.visible \
		and not _export_button.disabled and _export_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not _export_button.is_visible_in_tree() \
			or _export_button.disabled:
		return false
	_export_button.grab_focus()
	return _export_button.has_focus()


func focused_action() -> String:
	if copy_focused():
		return "copy"
	if export_focused():
		return "export"
	return ""


func has_action_focus() -> bool:
	return focused_action() != ""


## Closed Copy/Export pair: Left/Up steps back, Right/Down steps forward.
## With no action focused, any direction enters the pair at Copy.
func _focus_action_pair(delta: int) -> bool:
	if export_focused():
		if delta < 0:
			return focus_copy()
		return true
	if copy_focused():
		if delta > 0:
			return focus_export()
		return true
	return focus_copy()


func _wire_action_focus() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	_copy_button.focus_neighbor_left = _export_button.get_path()
	_copy_button.focus_neighbor_right = _export_button.get_path()
	_export_button.focus_neighbor_left = _copy_button.get_path()
	_export_button.focus_neighbor_right = _copy_button.get_path()


func action_focus_neighbors_ok() -> bool:
	if _copy_button == null or _export_button == null:
		return false
	for button in [_copy_button, _export_button]:
		if not button.has_theme_stylebox_override("focus"):
			return false
		if button.focus_mode != Control.FOCUS_ALL:
			return false
		if button.focus_neighbor_left.is_empty() \
				or button.focus_neighbor_right.is_empty():
			return false
	return true


func set_reduced_motion(value: bool) -> void:
	_reduced_motion = value


func reduced_motion() -> bool:
	return _reduced_motion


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


## Quote TSV fields containing tabs, newlines, carriage returns, quotes, or
## backslashes. Backslashes are preserved verbatim inside the quoted field
## (TSV has no backslash escape; only quotes are doubled).
func tsv_escape(value: String) -> String:
	if not (value.contains("\t") or value.contains("\n")
			or value.contains("\r") or value.contains("\"")
			or value.contains("\\")):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for index in columns.size():
			var cell := str(cells[index]) if index < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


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
		lines.append(tsv_escape(label) + "\t" + tsv_escape(value))
	return "\n".join(lines) + "\n"


func status_summary_text() -> String:
	return snapshot_text()


func _copy_status_message(
		kind: String, reason: String = "", params: Dictionary = {}
) -> String:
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
		"exported":
			return _tr("exported", params)
		"export_absent":
			return _tr("export_absent")
		"export_empty":
			return _tr("export_empty")
		"export_too_large":
			return _tr("export_too_large")
		"export_failed":
			return _tr("export_failed", params)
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


func _set_copy_status(
		kind: String, reason: String = "", params: Dictionary = {}
) -> void:
	_copy_status_kind = kind
	_copy_status_reason = reason
	_copy_status_params = params.duplicate(true)
	_apply_copy_status(_copy_status_message(kind, reason, params))


func _refresh_copy_texts() -> void:
	if _copy_button != null:
		var text := _clip(_tr("copy"), A11Y_NAME_LIMIT)
		_copy_button.text = text
		_copy_button.tooltip_text = text
		_copy_button.accessibility_name = _clip(
			_tr("copy_a11y_name"), A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(
			_tr("copy_desc"), A11Y_DESC_LIMIT)
	if _export_button != null:
		var export_text := _clip(_tr("export"), A11Y_NAME_LIMIT)
		_export_button.text = export_text
		_export_button.tooltip_text = export_text
		_export_button.accessibility_name = _clip(
			_tr("export_a11y_name"), A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(
			_tr("export_desc"), A11Y_DESC_LIMIT)
	if _copy_status_label != null:
		_copy_status_label.accessibility_name = _clip(
			_tr("copy_status_a11y_name"), A11Y_NAME_LIMIT)
	if _copy_live != null:
		_copy_live.accessibility_name = _clip(
			_tr("copy_live_name"), A11Y_NAME_LIMIT)
	if not _copy_status_kind.is_empty():
		_apply_copy_status(_copy_status_message(
			_copy_status_kind, _copy_status_reason, _copy_status_params))
	elif _copy_status_label != null:
		_apply_copy_status("")


func _sync_copy_action() -> void:
	var available := _status_available()
	for button in [_copy_button, _export_button]:
		if button == null:
			continue
		button.visible = available
		button.disabled = not available
		button.focus_mode = Control.FOCUS_ALL if available else Control.FOCUS_NONE
		if not available and button.has_focus():
			button.release_focus()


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


# --- Export TSV (read-only presentation action) ---------------------------


func _on_export_pressed() -> void:
	export_tsv()


func export_button() -> Button:
	return _export_button


func export_requests() -> int:
	return _export_requests


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable; a
## non-positive value restores the shipped constant.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func export_columns() -> Array:
	return [
		_tr("export_column_section"),
		_tr("export_column_field"),
		_tr("export_column_value"),
		_tr("export_column_missing"),
	]


func _present(value: String) -> Dictionary:
	return {"value": value, "missing": ""}


func _missing(field: String) -> Dictionary:
	return {
		"value": NOT_AVAILABLE,
		"missing": _tr("export_reason_" + field),
	}


## One modeled export cell. Values come only from the status dictionary plus
## local permissions; derived counts use modeled fields or stay `—`.
func _export_field(field: String) -> Dictionary:
	match field:
		"vote_id":
			if _has_numeric("vote_id"):
				return _present(_fmt_int(_vote_id()))
			return _missing("vote_id")
		"kind":
			return _present(_tr("export_kind_time"))
		"proposal":
			if not _status.has("action"):
				return _missing("proposal")
			var action = _status["action"]
			if action == null:
				return _present(_tr("none"))
			if not (action is String) or str(action).is_empty():
				return _missing("proposal")
			return _present(str(action))
		"state":
			var state = _status.get("state", null)
			if not (state is String) or str(state).is_empty():
				return _missing("state")
			return _present(_state())
		"status":
			return _present(_state_text())
		"initiator":
			if not _status.has("initiator") or not (_status["initiator"] is String):
				return _missing("initiator")
			return _present(_initiator_display())
		"checksum":
			var checksum = _status.get("checksum", null)
			if not (checksum is String) or str(checksum).is_empty():
				return _missing("checksum")
			return _present(str(checksum))
		"yes":
			return _present(_fmt_int(_yes_count())) if _has_numeric("yes") \
				else _missing("yes")
		"no":
			return _present(_fmt_int(_no_count())) if _has_numeric("no") \
				else _missing("no")
		"abstain":
			return _present(_fmt_int(_int_field("abstain"))) \
				if _has_numeric("abstain") else _missing("abstain")
		"voters":
			if _has_numeric("voters"):
				return _present(_fmt_int(_int_field("voters")))
			if _has_numeric("yes") and _has_numeric("no"):
				return _present(_fmt_int(_yes_count() + _no_count()))
			return _missing("voters")
		"online":
			return _present(_fmt_int(_online_count())) \
				if _has_numeric("online") else _missing("online")
		"majority":
			if _has_numeric("required_majority"):
				return _present(_fmt_int(_int_field("required_majority")))
			if _has_numeric("online"):
				return _present(_fmt_int(_online_count() / 2 + 1))
			return _missing("majority")
		"started_tick":
			return _present(_fmt_int(_int_field("started_tick"))) \
				if _has_numeric("started_tick") else _missing("started_tick")
		"ends_tick":
			return _present(_fmt_int(_int_field("ends_tick"))) \
				if _has_numeric("ends_tick") else _missing("ends_tick")
		"remaining":
			if _has_numeric("ends_tick") and _has_numeric("clock"):
				return _present(_fmt_int(
					maxi(_int_field("ends_tick") - _clock(), 0)))
			return _missing("remaining")
		"cooldown_until":
			return _present(_fmt_int(_cooldown_until())) \
				if _has_numeric("cooldown_until") else _missing("cooldown_until")
		"cooldown_remaining":
			if _has_numeric("cooldown_until") and _has_numeric("clock"):
				return _present(_fmt_int(_cooldown_remaining()))
			return _missing("cooldown_remaining")
		"paused":
			if not _status.has("paused") or not (_status["paused"] is bool):
				return _missing("paused")
			return _present(_yes_no(_paused()))
		"clock":
			return _present(_fmt_int(_clock())) if _has_numeric("clock") \
				else _missing("clock")
		"can_vote":
			return _present(_yes_no(_can_vote))
		"is_admin":
			return _present(_yes_no(_is_admin))
		"error":
			return _present(
				_error_text() if _error_code != "" else _tr("a11y_status_idle"))
	return _missing("state")


## One row per modeled field in fixed `EXPORT_FIELDS` order, independent of UI
## focus or status dictionary insertion order. No status/empty status: [].
func export_rows() -> Array:
	var rows: Array = []
	if not _status_available():
		return rows
	for entry in EXPORT_FIELDS:
		var cell := _export_field(str(entry[1]))
		var missing := str(cell["missing"])
		rows.append([
			_tr("export_section_" + str(entry[0])),
			_tr("export_field_" + str(entry[1])),
			str(cell["value"]),
			missing if not missing.is_empty() else _tr("export_none"),
		])
	return rows


func export_within_bounds() -> bool:
	if not _status_available():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func export_text() -> String:
	if not _status_available():
		return ""
	var summary := _tr("export_summary", {
		"title": _tr("title"),
		"state": _state_text() if _status.has("state") else _tr("none"),
	})
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if table.is_empty():
		return ""
	return "# " + summary.replace("\n", " ") + "\n" + table + "\n"


## Export the full modeled vote table atomically (`.tmp` sibling + rename).
## Read-only presentation action: the export file is the only write; it never
## emits `command_issued` or mutates the status/permissions/error model.
func export_tsv(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false, "status": "empty", "reason": "", "path": "", "file": "",
		"rows": 0, "bytes": 0, "written": false, "text": "", "error": "",
		"message": "",
	}
	if not _status_available():
		var empty_reason := "absent" if not _has_status else "empty"
		result["reason"] = empty_reason
		result["error"] = empty_reason
		_last_export_result = result.duplicate(true)
		_set_copy_status(
			"export_absent" if empty_reason == "absent" else "export_empty")
		result["message"] = copy_status_text()
		return result
	var row_count := export_rows().size()
	result["rows"] = row_count
	if not export_within_bounds():
		result["status"] = "too_large"
		result["reason"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result.duplicate(true)
		_set_copy_status("export_too_large")
		result["message"] = copy_status_text()
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
	if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
		fail_reason = "mkdir_failed"
	else:
		var tmp_path := abs_path + ".tmp"
		var file := FileAccess.open(tmp_path, FileAccess.WRITE)
		if file == null:
			fail_reason = "open_failed"
		else:
			file.store_string(content)
			file.flush()
			var write_error := file.get_error()
			file.close()
			if write_error != OK:
				fail_reason = "write_failed"
				DirAccess.remove_absolute(tmp_path)
			elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
				fail_reason = "rename_failed"
				DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["reason"] = fail_reason
		result["error"] = fail_reason
		_last_export_result = result.duplicate(true)
		_set_copy_status("export_failed", fail_reason, {"reason": fail_reason})
		result["message"] = copy_status_text()
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_export_path = abs_path
	_last_exported_text = content
	_last_export_result = result.duplicate(true)
	_set_copy_status("exported", "", {
		"rows": _fmt_int(row_count), "file": abs_path.get_file(),
	})
	result["message"] = copy_status_text()
	return result


## Keyboard contract shared by `_input()` and the headless smoke. Ctrl+C copies
## from anywhere in the panel; Left/Right (and Up/Down) walk the closed
## Copy/Export pair; Enter/Space/A activates the focused action.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if _copy_button == null or _export_button == null:
		return false
	if ctrl and not shift and code == KEY_C:
		copy_status()
		return true
	if shift or ctrl:
		return false
	if code in [KEY_LEFT, KEY_UP]:
		return _focus_action_pair(-1)
	if code in [KEY_RIGHT, KEY_DOWN]:
		return _focus_action_pair(1)
	if code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
		if copy_focused():
			copy_status()
			return true
		if export_focused():
			export_tsv()
			return true
	return false


## Gamepad seam: D-pad enters/walks the Copy/Export pair, A accepts.
func handle_pad(action: String) -> bool:
	if _copy_button == null or _export_button == null:
		return false
	match action:
		"ui_accept":
			if copy_focused():
				copy_status()
				return true
			if export_focused():
				export_tsv()
				return true
			return false
		"ui_left", "ui_up":
			return _focus_action_pair(-1)
		"ui_right", "ui_down":
			return _focus_action_pair(1)
	return false


func handle_joy_button(button: int) -> bool:
	match button:
		JOY_BUTTON_DPAD_UP:
			return handle_pad("ui_up")
		JOY_BUTTON_DPAD_DOWN:
			return handle_pad("ui_down")
		JOY_BUTTON_DPAD_LEFT:
			return handle_pad("ui_left")
		JOY_BUTTON_DPAD_RIGHT:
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
