extends Control

## First-run objective card for the blueprint editor.
##
## A small modal shown once on the first normal editor start after the controls
## onboarding: a title, a progress line, three checklist rows (place a
## blueprint, build it, move a resident in), and a **Dismiss** button.
##
## The card owns no game state. Rows are render-only: the editor supplies a
## `Callable` provider that returns a dictionary with `placed`, `built`, and
## `moved_in` booleans, or the smoke supplies a dictionary through
## `set_state`. A missing key stays unchecked rather than being guessed.
##
## State persists per profile in the same layout as the other settings
## (`profile.gd`, docs/102): `default` keeps `user://onboarding.cfg`; a named
## profile uses `user://profiles/<id>/onboarding.cfg`.
##
## `objective_card_dismissed=true` under `[onboarding]` records a dismissal.
## `[objectives] completed=["placed", ...]` records met targets and
## `minimized=true` records the collapsed/expanded state. `is_dismissed()`,
## `is_minimized()`, and `get_completed()` read the file every time, so a
## reload never drops a completion or reopens an acknowledged card; an explicit
## **Show objectives** request calls `open()` and ignores the dismissal flag.
## `close()` hides without writing, which is what the editor uses when the
## controls overlay takes over. `reset()` deletes the stored state and re-arms
## the card; the editor's controls/settings overlay owns the user-facing
## **Reset objectives** action.
##
## Completion is sticky: a provider that reports `true` persists the row, and a
## later `false` does not erase an already-met target. Only `reset()` clears it.
##
## The card never pauses the tree and owns no volume edit or history batch. The
## editor blocks its own hotkeys while the card is open, exactly like the other
## modals. The open/close fade goes through `UiMotion`, so Reduced motion makes
## it instant.
##
## Mouse: the full-rect root stops clicks from reaching the volume; Dismiss
## takes focus. Keyboard/gamepad: Tab and Left/Right reach Minimise and
## Dismiss, Enter/Space or `ui_accept` activates the focused button, Esc and
## `ui_cancel` dismiss. Rows are exposed as a labeled checklist ("Step 1 of 3
## ... Done."), the progress line is a polite live region, and every
## description is bounded (≤160 chars).

const EditorI18n = preload("res://editor_i18n.gd")
const Profile = preload("res://profile.gd")
const UiMotion = preload("res://ui_motion.gd")
const UiDirection = preload("res://ui_direction.gd")

const CONFIG_SECTION := "onboarding"
const OBJECTIVES_SECTION := "objectives"
const DISMISSED_KEY := "objective_card_dismissed"
const COMPLETED_KEY := "completed"
const MINIMIZED_KEY := "minimized"
const OPEN_SECONDS := 0.12
const CLOSE_SECONDS := 0.10
const A11Y_DESCRIPTION_MAX := 160

## Stable row ids and their localized title keys.
const ROWS := [
	{"id": "placed", "key": "base.editor.objectives.row.place", "fallback": "Place a blueprint"},
	{"id": "built", "key": "base.editor.objectives.row.build", "fallback": "Build it"},
	{"id": "moved_in", "key": "base.editor.objectives.row.move_in", "fallback": "Move a resident in"},
]

signal dismissed

var _i18n
var _open := false

var _panel: PanelContainer
var _title: Label
var _intro: Label
var _progress: Label
var _rows_box: VBoxContainer
var _row_nodes: Array = []
var _minimize: Button
var _dismiss: Button

var _state := {"placed": false, "built": false, "moved_in": false}
var _completed: Dictionary = {}
var _minimized := false
var _provider: Callable
var _tween: Tween = null


func _ready() -> void:
	_i18n = EditorI18n.new() if _i18n == null else _i18n
	_load_persisted()
	_build_ui()
	_apply_labels()
	_apply_direction()
	visible = false


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	_apply_labels()
	_apply_direction()


## Mirror/unmirror the full-rect objective card root (docs/16 §11c).
func apply_direction(direction: String) -> void:
	UiDirection.apply_root(self, direction)


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


# --- state -----------------------------------------------------------------

## Editor-supplied progress source. The callable returns a dictionary with any
## of `placed`, `built`, `moved_in`; absent keys keep the current value. The
## editor passes only counters it actually tracks.
func set_provider(provider: Callable) -> void:
	_provider = provider
	refresh()


## Direct state injection for the smoke and for a host that already has the
## three booleans. A `true` value is remembered in the profile file; a `false`
## value only clears a row that was never completed. Only `reset()` erases a
## recorded completion. Unknown keys are ignored.
func set_state(state: Dictionary) -> void:
	var changed := false
	for key in _state.keys():
		if not state.has(key):
			continue
		var value := bool(state[key])
		if value:
			if not bool(_state[key]):
				changed = true
			_state[key] = true
			if not _completed.has(key):
				_completed[key] = true
				changed = true
		elif not _completed.has(key):
			_state[key] = false
	if changed:
		_save_progress()
	_apply_state()


func get_state() -> Dictionary:
	return _state.duplicate()


## Re-read the provider (when present) and repaint the checklist. Completed
## rows stay completed even if the host's live counters are lower this launch.
func refresh() -> void:
	if _provider.is_valid():
		var supplied = _provider.call()
		if supplied is Dictionary:
			set_state(supplied)
			return
	_apply_state()


# --- persistence -----------------------------------------------------------

func _config_path() -> String:
	return Profile.onboarding_path()


func _read_config() -> ConfigFile:
	var config := ConfigFile.new()
	config.load(_config_path())
	return config


func _write_config(config: ConfigFile) -> void:
	var path := _config_path()
	var dir := path.get_base_dir()
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	config.save(path)


func _load_persisted() -> void:
	var config := _read_config()
	_minimized = bool(config.get_value(OBJECTIVES_SECTION, MINIMIZED_KEY, false))
	var done = config.get_value(OBJECTIVES_SECTION, COMPLETED_KEY, [])
	if done is PackedStringArray or done is Array:
		for key in done:
			var id := str(key)
			if _state.has(id):
				_completed[id] = true
				_state[id] = true


## Persist completed rows and the collapsed/expanded state without touching the
## dismissal flag or unrelated keys.
func _save_progress() -> void:
	var config := _read_config()
	var done: Array = []
	for key in _state.keys():
		if _completed.has(key):
			done.append(str(key))
	config.set_value(OBJECTIVES_SECTION, COMPLETED_KEY, done)
	config.set_value(OBJECTIVES_SECTION, MINIMIZED_KEY, _minimized)
	_write_config(config)


## True once a dismissal wrote `objective_card_dismissed = true`. A missing or
## unreadable file counts as not dismissed.
func is_dismissed() -> bool:
	var config := _read_config()
	return bool(config.get_value(CONFIG_SECTION, DISMISSED_KEY, false))


func mark_dismissed() -> void:
	var config := _read_config()
	config.set_value(CONFIG_SECTION, DISMISSED_KEY, true)
	config.set_value(OBJECTIVES_SECTION, MINIMIZED_KEY, _minimized)
	_write_config(config)


## The rows currently recorded as met, in stable row order.
func get_completed() -> Array:
	var done: Array = []
	for entry in ROWS:
		var id := str(entry["id"])
		if _completed.has(id):
			done.append(id)
	return done


func completed_count() -> int:
	return get_completed().size()


func has_completed() -> bool:
	return not _completed.is_empty()


func is_minimized() -> bool:
	return _minimized


## Collapse or expand the checklist without dismissing the card. The choice
## persists per profile, so a reload opens in the same shape.
func set_minimized(value: bool) -> void:
	if _minimized == value:
		return
	_minimized = value
	_save_progress()
	_apply_minimized()
	_apply_labels()


func toggle_minimized() -> void:
	set_minimized(not _minimized)


## Clear dismissal, completion, and the collapsed state, then re-arm the card.
## The caller decides whether to reopen it (the editor's Reset objectives
## action does).
func reset() -> void:
	var path := ProjectSettings.globalize_path(_config_path())
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	_completed.clear()
	_minimized = false
	for key in _state.keys():
		_state[key] = false
	_apply_minimized()
	_apply_labels()


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	name = "ObjectiveCard"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.5)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(520.0, 0.0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	style.border_color = Color(0.98, 0.78, 0.25, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(20)
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 10)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 24)
	_title.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
	column.add_child(_title)

	_intro = Label.new()
	_intro.name = "Intro"
	_intro.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_intro.add_theme_font_size_override("font_size", 14)
	_intro.add_theme_color_override("font_color", Color(0.78, 0.84, 0.92))
	column.add_child(_intro)

	_progress = Label.new()
	_progress.name = "Progress"
	_progress.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_progress.add_theme_font_size_override("font_size", 14)
	_progress.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	_progress.accessibility_live = 1
	column.add_child(_progress)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "Checklist"
	_rows_box.add_theme_constant_override("separation", 6)
	column.add_child(_rows_box)

	for index in ROWS.size():
		var entry: Dictionary = ROWS[index]
		var row := HBoxContainer.new()
		row.name = "Row_%s" % str(entry["id"])
		row.add_theme_constant_override("separation", 10)
		row.focus_mode = Control.FOCUS_NONE
		_rows_box.add_child(row)

		var mark := Label.new()
		mark.name = "Mark"
		mark.custom_minimum_size = Vector2(34.0, 0.0)
		mark.add_theme_font_size_override("font_size", 15)
		mark.add_theme_color_override("font_color", Color(0.80, 0.86, 0.95))
		row.add_child(mark)

		var text := Label.new()
		text.name = "Text"
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.add_theme_font_size_override("font_size", 15)
		row.add_child(text)

		_row_nodes.append({
			"id": str(entry["id"]),
			"key": str(entry["key"]),
			"fallback": str(entry["fallback"]),
			"row": row,
			"mark": mark,
			"text": text,
		})

	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 8)
	column.add_child(buttons)

	_minimize = Button.new()
	_minimize.name = "Minimize"
	_minimize.focus_mode = Control.FOCUS_ALL
	_minimize.pressed.connect(toggle_minimized)
	buttons.add_child(_minimize)

	_dismiss = Button.new()
	_dismiss.name = "Dismiss"
	_dismiss.focus_mode = Control.FOCUS_ALL
	_dismiss.pressed.connect(dismiss)
	buttons.add_child(_dismiss)

	_minimize.focus_next = _dismiss.get_path()
	_minimize.focus_previous = _dismiss.get_path()
	_minimize.focus_neighbor_right = _dismiss.get_path()
	_minimize.focus_neighbor_left = _dismiss.get_path()
	_dismiss.focus_next = _minimize.get_path()
	_dismiss.focus_previous = _minimize.get_path()
	_dismiss.focus_neighbor_right = _minimize.get_path()
	_dismiss.focus_neighbor_left = _minimize.get_path()


func _apply_labels() -> void:
	if _rows_box == null:
		return
	var title := _t("base.editor.objectives.title", "First steps")
	_title.text = title
	accessibility_name = _t(
		"base.editor.objectives.a11y.title", "First steps objectives")
	accessibility_description = _bounded(_t(
		"base.editor.objectives.a11y.intro",
		"A three-step checklist: place a blueprint, build it, and move a resident in."))
	_title.accessibility_name = accessibility_name
	_title.accessibility_description = accessibility_description

	_intro.text = _t(
		"base.editor.objectives.intro", "Three steps to a living town.")
	_intro.accessibility_name = _t(
		"base.editor.objectives.a11y.title", "First steps objectives")
	_intro.accessibility_description = accessibility_description

	_rows_box.accessibility_name = _t(
		"base.editor.objectives.a11y.list", "Objectives checklist")
	_rows_box.accessibility_description = _bounded(_t(
		"base.editor.objectives.a11y.intro",
		"A three-step checklist: place a blueprint, build it, and move a resident in."))

	var minimize_text := _t(
		"base.editor.objectives.expand" if _minimized else "base.editor.objectives.minimize",
		"Expand" if _minimized else "Minimise")
	_minimize.text = minimize_text
	_minimize.accessibility_name = minimize_text
	_minimize.accessibility_description = _bounded(_t(
		"base.editor.objectives.a11y.minimize" if not _minimized
		else "base.editor.objectives.a11y.expand",
		"Collapse the checklist" if not _minimized else "Show the checklist"))

	var dismiss_text := _t("base.editor.objectives.dismiss", "Dismiss")
	_dismiss.text = dismiss_text
	_dismiss.accessibility_name = dismiss_text
	_dismiss.accessibility_description = _bounded(_t(
		"base.editor.objectives.a11y.dismiss", "Close the objectives card"))

	_apply_minimized()
	_apply_state()


func _apply_minimized() -> void:
	if _intro == null:
		return
	_intro.visible = not _minimized
	_progress.visible = not _minimized
	_rows_box.visible = not _minimized


func _apply_state() -> void:
	if _rows_box == null:
		return
	var done := 0
	var total := _row_nodes.size()
	for index in total:
		var entry: Dictionary = _row_nodes[index]
		var checked := bool(_state.get(str(entry["id"]), false))
		if checked:
			done += 1
		var title_text := _t(str(entry["key"]), str(entry["fallback"]))
		var state_text := _t(
			"base.editor.objectives.done" if checked else "base.editor.objectives.pending",
			"Done" if checked else "Not done")
		var mark: Label = entry["mark"]
		var text: Label = entry["text"]
		var row: HBoxContainer = entry["row"]
		mark.text = "[x]" if checked else "[ ]"
		text.text = title_text
		var row_name := _t(
			"base.editor.objectives.a11y.row",
			"Step {index} of {total}: {title}. {state}.",
			{
				"index": str(index + 1),
				"total": str(total),
				"title": title_text,
				"state": state_text,
			})
		row.accessibility_name = _bounded(row_name)
		row.accessibility_description = _bounded(_t(
			"base.editor.objectives.a11y.row",
			"Step {index} of {total}: {title}. {state}.",
			{
				"index": str(index + 1),
				"total": str(total),
				"title": title_text,
				"state": state_text,
			}))
		mark.accessibility_name = state_text
		mark.accessibility_description = row.accessibility_description
		text.accessibility_name = title_text
		text.accessibility_description = row.accessibility_description
	var progress := _t(
		"base.editor.objectives.progress", "{done} of {total} done",
		{"done": str(done), "total": str(total)})
	_progress.text = progress
	_progress.accessibility_name = progress
	_progress.accessibility_description = _bounded(progress)


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	return str(_i18n.t(key, values))


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESCRIPTION_MAX:
		return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()
	return trimmed


# --- open/close ------------------------------------------------------------

func is_open() -> bool:
	return _open


## Show the card and give Dismiss focus. Returns false when it was already
## open. This never checks the dismissal flag: an explicit Show objectives
## request and the first-run path both call it.
func open() -> bool:
	if _open:
		return false
	_apply_labels()
	refresh()
	_open = true
	visible = true
	_apply_minimized()
	_dismiss.grab_focus()
	UiMotion.cancel(_tween, _panel, 1.0)
	_tween = UiMotion.fade_in(_panel, OPEN_SECONDS)
	return true


## Hide without recording a dismissal. The editor uses this when the controls
## overlay takes over, so the card can return without pretending it was
## acknowledged.
func close() -> bool:
	if not _open:
		return false
	_open = false
	release_focus()
	_hide()
	return true


## Dismiss path for the button, Esc, Enter/Space, ui_cancel, and ui_accept.
## Writes the persistent flag before hiding and emits `dismissed`.
func dismiss() -> bool:
	if not _open:
		return false
	mark_dismissed()
	_open = false
	release_focus()
	_hide()
	dismissed.emit()
	return true


func _hide() -> void:
	UiMotion.cancel(_tween, _panel, 1.0)
	_tween = UiMotion.fade_out(_panel, CLOSE_SECONDS)
	if _tween == null:
		visible = false
	else:
		_tween.finished.connect(_on_hide_finished, CONNECT_ONE_SHOT)


func _on_hide_finished() -> void:
	if not _open:
		visible = false
		_panel.modulate.a = 1.0


## True while the open/close fade is running. Under Reduced motion the
## transition is applied in one frame, so this is always false.
func motion_active() -> bool:
	return UiMotion.is_active(_panel)


# --- input -----------------------------------------------------------------

## Keyboard path shared by `_input` and the smoke. Esc dismisses; Enter,
## KP Enter, and Space activate the focused button (Minimise or Dismiss); Tab
## and Shift+Tab cycle the two buttons.
func handle_key(code: int, shift := false) -> bool:
	if not _open:
		return false
	match code:
		KEY_ESCAPE:
			dismiss()
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_activate_focused()
			return true
		KEY_TAB:
			var next := _dismiss if _minimize.has_focus() else _minimize
			if shift:
				next = _minimize if _dismiss.has_focus() else _dismiss
			next.grab_focus()
			return true
	return false


## Gamepad/action path shared by `_input` and the smoke.
func handle_action(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_cancel":
			dismiss()
			return true
		"ui_accept":
			_activate_focused()
			return true
		"ui_left", "ui_right":
			if _minimize.has_focus():
				_dismiss.grab_focus()
			else:
				_minimize.grab_focus()
			return true
	return false


func _activate_focused() -> void:
	if _minimize != null and _minimize.has_focus():
		toggle_minimized()
	else:
		dismiss()


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if handle_key(code, event.shift_pressed):
			get_viewport().set_input_as_handled()
			return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("ui_accept"):
		handle_action("ui_cancel" if event.is_action_pressed("ui_cancel") else "ui_accept")
		get_viewport().set_input_as_handled()
		return
	# Clicks are swallowed by the full-rect control.


# --- smoke interface -------------------------------------------------------

func row_count() -> int:
	return _row_nodes.size()


func row_checked(row: int) -> bool:
	if row < 0 or row >= _row_nodes.size():
		return false
	return bool(_state.get(str((_row_nodes[row] as Dictionary)["id"]), false))


func row_text(row: int) -> String:
	if row < 0 or row >= _row_nodes.size():
		return ""
	return str(((_row_nodes[row] as Dictionary)["text"] as Label).text)


func row_mark(row: int) -> String:
	if row < 0 or row >= _row_nodes.size():
		return ""
	return str(((_row_nodes[row] as Dictionary)["mark"] as Label).text)


func title_text() -> String:
	return _title.text


func intro_text() -> String:
	return _intro.text


func progress_text() -> String:
	return _progress.text


func dismiss_text() -> String:
	return _dismiss.text


func dismiss_focused() -> bool:
	return _dismiss != null and _dismiss.has_focus()


func dismiss_focus_mode() -> int:
	return _dismiss.focus_mode if _dismiss != null else Control.FOCUS_NONE


func minimize_text() -> String:
	return _minimize.text


func minimize_focused() -> bool:
	return _minimize != null and _minimize.has_focus()


func minimize_focus_mode() -> int:
	return _minimize.focus_mode if _minimize != null else Control.FOCUS_NONE


func focus_owner_path() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return "" if owner == null else str(owner.get_path())


func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	for index in _row_nodes.size():
		var entry: Dictionary = _row_nodes[index]
		var row: HBoxContainer = entry["row"]
		rows.append({
			"index": index + 1,
			"id": str(entry["id"]),
			"text": str((entry["text"] as Label).text),
			"checked": row_checked(index),
			"name": row.accessibility_name,
			"description": row.accessibility_description,
		})
	return {
		"locale": _i18n.locale() if _i18n != null else "",
		"title": {
			"name": accessibility_name,
			"description": accessibility_description,
		},
		"intro": {
			"name": _intro.accessibility_name,
			"description": _intro.accessibility_description,
		},
		"progress": {
			"name": _progress.accessibility_name,
			"description": _progress.accessibility_description,
			"live": _progress.accessibility_live,
		},
		"list": {
			"name": _rows_box.accessibility_name,
			"description": _rows_box.accessibility_description,
		},
		"rows": rows,
		"minimize": {
			"name": _minimize.accessibility_name,
			"description": _minimize.accessibility_description,
			"focus_mode": _minimize.focus_mode,
		},
		"dismiss": {
			"name": _dismiss.accessibility_name,
			"description": _dismiss.accessibility_description,
			"focus_mode": _dismiss.focus_mode,
		},
	}
