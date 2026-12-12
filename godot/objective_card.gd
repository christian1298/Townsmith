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
## Dismissal persists `objective_card_dismissed=true` in `user://onboarding.cfg`
## under the `onboarding` section. `is_dismissed()` reads it every time, so a
## reload never reopens an acknowledged card; an explicit **Show objectives**
## request calls `open()` and ignores the flag. `close()` hides without writing,
## which is what the editor uses when the controls overlay takes over.
##
## The card never pauses the tree and owns no volume edit or history batch. The
## editor blocks its own hotkeys while the card is open, exactly like the other
## modals.
##
## Mouse: the full-rect root stops clicks from reaching the volume; the Dismiss
## button takes focus. Keyboard/gamepad: Tab reaches Dismiss, Enter/Space or
## the `ui_accept` action activates it, Esc and `ui_cancel` dismiss. Rows are
## exposed as a labeled checklist ("Step 1 of 3 ... Done."), the progress line
## is a polite live region, and every description is bounded (≤160 chars).

const EditorI18n = preload("res://editor_i18n.gd")

const CONFIG_PATH := "user://onboarding.cfg"
const CONFIG_SECTION := "onboarding"
const DISMISSED_KEY := "objective_card_dismissed"
const A11Y_DESCRIPTION_MAX := 160

## Stable row ids and their localized title keys.
const ROWS := [
	{"id": "place", "key": "base.editor.objectives.row.place", "fallback": "Place a blueprint"},
	{"id": "build", "key": "base.editor.objectives.row.build", "fallback": "Build it"},
	{"id": "move_in", "key": "base.editor.objectives.row.move_in", "fallback": "Move a resident in"},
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
var _dismiss: Button

var _state := {"placed": false, "built": false, "moved_in": false}
var _provider: Callable


func _ready() -> void:
	_i18n = EditorI18n.new() if _i18n == null else _i18n
	_build_ui()
	_apply_labels()
	visible = false


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _root != null:
		_apply_labels()


# --- state -----------------------------------------------------------------

## Editor-supplied progress source. The callable returns a dictionary with any
## of `placed`, `built`, `moved_in`; absent keys keep the current value. The
## editor passes only counters it actually tracks.
func set_provider(provider: Callable) -> void:
	_provider = provider
	refresh()


## Direct state injection for the smoke and for a host that already has the
## three booleans. Unknown keys are ignored.
func set_state(state: Dictionary) -> void:
	for key in _state.keys():
		if state.has(key):
			_state[key] = bool(state[key])
	_apply_state()


func get_state() -> Dictionary:
	return _state.duplicate()


## Re-read the provider (when present) and repaint the checklist.
func refresh() -> void:
	if _provider.is_valid():
		var supplied = _provider.call()
		if supplied is Dictionary:
			set_state(supplied)
			return
	_apply_state()


# --- persistence -----------------------------------------------------------

## True once a dismissal wrote `objective_card_dismissed = true`. A missing or
## unreadable file counts as not dismissed.
func is_dismissed() -> bool:
	var config := ConfigFile.new()
	if config.load(CONFIG_PATH) != OK:
		return false
	return bool(config.get_value(CONFIG_SECTION, DISMISSED_KEY, false))


func mark_dismissed() -> void:
	var config := ConfigFile.new()
	config.load(CONFIG_PATH)
	config.set_value(CONFIG_SECTION, DISMISSED_KEY, true)
	config.save(CONFIG_PATH)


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
	column.add_child(buttons)

	_dismiss = Button.new()
	_dismiss.name = "Dismiss"
	_dismiss.focus_mode = Control.FOCUS_ALL
	_dismiss.pressed.connect(dismiss)
	buttons.add_child(_dismiss)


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

	var dismiss_text := _t("base.editor.objectives.dismiss", "Dismiss")
	_dismiss.text = dismiss_text
	_dismiss.accessibility_name = dismiss_text
	_dismiss.accessibility_description = _bounded(_t(
		"base.editor.objectives.a11y.dismiss", "Close the objectives card"))

	_apply_state()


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
	_dismiss.grab_focus()
	return true


## Hide without recording a dismissal. The editor uses this when the controls
## overlay takes over, so the card can return without pretending it was
## acknowledged.
func close() -> bool:
	if not _open:
		return false
	_open = false
	visible = false
	release_focus()
	return true


## Dismiss path for the button, Esc, Enter/Space, ui_cancel, and ui_accept.
## Writes the persistent flag before hiding and emits `dismissed`.
func dismiss() -> bool:
	if not _open:
		return false
	mark_dismissed()
	_open = false
	visible = false
	release_focus()
	dismissed.emit()
	return true


# --- input -----------------------------------------------------------------

## Keyboard path shared by `_input` and the smoke. Esc, Enter, KP Enter, and
## Space all dismiss: the card has one action.
func handle_key(code: int) -> bool:
	if not _open:
		return false
	match code:
		KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			dismiss()
			return true
	return false


## Gamepad/action path shared by `_input` and the smoke.
func handle_action(action: String) -> bool:
	if not _open:
		return false
	if action == "ui_cancel" or action == "ui_accept":
		dismiss()
		return true
	return false


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if handle_key(code):
			get_viewport().set_input_as_handled()
			return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("ui_accept"):
		dismiss()
		get_viewport().set_input_as_handled()
		return
	# Tab is left to the engine so Dismiss is reached by normal focus
	# navigation; clicks are swallowed by the full-rect control.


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
		"dismiss": {
			"name": _dismiss.accessibility_name,
			"description": _dismiss.accessibility_description,
			"focus_mode": _dismiss.focus_mode,
		},
	}
