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
## takes focus. Keyboard/gamepad: Tab and Left/Right reach Minimise, Copy,
## Export TSV, and Dismiss, Enter/Space or `ui_accept` activates the focused
## button, Esc and `ui_cancel` dismiss. Rows are exposed as a labeled checklist
## ("Step 1 of 3 ... Done."), the progress line is a polite live region, and
## every description is bounded (≤160 chars).
##
## Copy / Export TSV (docs/86) is read-only: every modeled row is emitted in
## stable `ROWS` order whether the card is expanded, minimised, or focused
## elsewhere. The TSV has a localized header, escapes tabs/newlines/quotes/
## backslashes, and renders an absent value as `—` plus a localized Missing
## reason. Export writes `user://exports/objective_card.tsv` atomically (`.tmp`
## + rename) under 1,024-row / 1 MiB caps. Copy uses an injectable clipboard
## seam for headless smokes. Neither action writes campaign progress.

const EditorI18n = preload("res://editor_i18n.gd")
const Profile = preload("res://profile.gd")
const UiMotion = preload("res://ui_motion.gd")
const UiDirection = preload("res://ui_direction.gd")
const Design = preload("res://ui_theme.gd")

const CONFIG_SECTION := "onboarding"
const OBJECTIVES_SECTION := "objectives"
const DISMISSED_KEY := "objective_card_dismissed"
const COMPLETED_KEY := "completed"
const MINIMIZED_KEY := "minimized"
const OPEN_SECONDS := 0.12
const CLOSE_SECONDS := 0.10
const A11Y_DESCRIPTION_MAX := 160
const A11Y_NAME_MAX := 120
const STATUS_MAX := 160
const LIVE_MAX := 120
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "objective_card.tsv"
const EXPORT_MAX_ROWS := 1024
const EXPORT_MAX_BYTES := 1048576
const NOT_AVAILABLE := "—"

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
var _copy: Button
var _export: Button
var _dismiss: Button
var _status: Label

var _state := {"placed": false, "built": false, "moved_in": false}
var _completed: Dictionary = {}
var _minimized := false
var _provider: Callable
var _tween: Tween = null

var _status_text := ""
var _clipboard_writer: Callable
var _export_dir := ""
var _export_max_rows := EXPORT_MAX_ROWS
var _export_max_bytes := EXPORT_MAX_BYTES
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _last_announcement := ""
var _last_announcement_kind := ""


func _ready() -> void:
	_i18n = EditorI18n.new() if _i18n == null else _i18n
	_load_persisted()
	_build_ui()
	_apply_labels()
	_apply_direction()
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	visible = false


## Re-resolve every recorded semantic role from the active theme mode. The
## card is hosted under a CanvasLayer, outside the root theme's reach; visual
## only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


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
	Design.set_style_role(_panel, "panel", _panel_style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 10)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 24)
	Design.set_color_role(_title, "font_color", "text")
	column.add_child(_title)

	_intro = Label.new()
	_intro.name = "Intro"
	_intro.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_intro.add_theme_font_size_override("font_size", 14)
	Design.set_color_role(_intro, "font_color", "text_muted")
	column.add_child(_intro)

	_progress = Label.new()
	_progress.name = "Progress"
	_progress.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_progress.add_theme_font_size_override("font_size", 14)
	Design.set_color_role(_progress, "font_color", "accent")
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
		Design.set_color_role(mark, "font_color", "text_muted")
		row.add_child(mark)

		var text := Label.new()
		text.name = "Text"
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.add_theme_font_size_override("font_size", 15)
		Design.set_color_role(text, "font_color", "text")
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
	_style_button(_minimize, Design.BUTTON_SECONDARY)

	_copy = Button.new()
	_copy.name = "Copy"
	_copy.focus_mode = Control.FOCUS_ALL
	_copy.pressed.connect(copy_objectives)
	buttons.add_child(_copy)
	_style_button(_copy, Design.BUTTON_SECONDARY)

	_export = Button.new()
	_export.name = "Export"
	_export.focus_mode = Control.FOCUS_ALL
	_export.pressed.connect(export_objectives)
	buttons.add_child(_export)
	_style_button(_export, Design.BUTTON_SECONDARY)

	_dismiss = Button.new()
	_dismiss.name = "Dismiss"
	_dismiss.focus_mode = Control.FOCUS_ALL
	_dismiss.pressed.connect(dismiss)
	buttons.add_child(_dismiss)
	_style_button(_dismiss, Design.BUTTON_PRIMARY)

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_status, "font_color", "accent")
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.accessibility_live = 1
	_status.visible = false
	column.add_child(_status)

	var ring: Array = [_minimize, _copy, _export, _dismiss]
	for index in ring.size():
		var button: Button = ring[index]
		var previous: Button = ring[(index - 1 + ring.size()) % ring.size()]
		var next: Button = ring[(index + 1) % ring.size()]
		button.focus_next = next.get_path()
		button.focus_previous = previous.get_path()
		button.focus_neighbor_right = next.get_path()
		button.focus_neighbor_left = previous.get_path()


## Modal surface for the objectives card.
func _panel_style() -> StyleBox:
	return Design.box(
		Color(Design.bg(), 0.97),
		Design.accent(),
		1,
		8,
		Vector4(20, 20, 20, 20))


## Apply and record a design-system button preset. The card is hosted under a
## CanvasLayer, so the preset is re-resolved on every theme replay.
func _style_button(button: Button, kind: String) -> void:
	Design.set_refresh_role(button, "objective_card_button", _render_button.bind(button, kind))
	_render_button(button, kind)


func _render_button(button: Button, kind: String) -> void:
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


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

	var copy_text := _t("base.editor.objectives.copy", "Copy")
	_copy.text = copy_text
	_copy.accessibility_name = _clip(copy_text, A11Y_NAME_MAX)
	_copy.accessibility_description = _bounded(_t(
		"base.editor.objectives.a11y.copy_desc",
		"Copy every objective row as TSV text."))

	var export_label := _t("base.editor.objectives.export", "Export TSV")
	_export.text = export_label
	_export.accessibility_name = _clip(export_label, A11Y_NAME_MAX)
	_export.accessibility_description = _bounded(_t(
		"base.editor.objectives.a11y.export_desc",
		"Write every objective row to a TSV file."))

	_status.accessibility_name = _clip(_t(
		"base.editor.objectives.a11y.status", "Objectives export status"), A11Y_NAME_MAX)
	_status.accessibility_description = _bounded(_status_text)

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


func _clip(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > limit:
		return trimmed.substr(0, limit).strip_edges()
	return trimmed


# --- copy / export ---------------------------------------------------------
#
# Read-only projection of the card's model. The rows are always the fixed
# `ROWS` order; open/minimized/focus state never reorders, filters, or hides a
# row. Nothing here calls `_save_progress()` or `mark_dismissed()`.

## Every modeled objective row in stable `ROWS` order. A field the model
## cannot render becomes `—` and contributes a localized reason to Missing.
## Revealed is always Yes: every row is modeled whether or not Minimise is
## hiding the checklist visually, and Current/Target are the row's binary 0/1.
func export_rows() -> Array:
	if _rows_box == null:
		return []
	var rows: Array = []
	for index in ROWS.size():
		var entry: Dictionary = ROWS[index]
		var id := str(entry["id"])
		var missing: Array[String] = []
		var title := _export_value(
			str(entry["key"]), str(entry["fallback"]), missing, "title")
		var checked := bool(_state.get(id, false))
		var state := _export_value(
			"base.editor.objectives.done" if checked else "base.editor.objectives.pending",
			"Done" if checked else "Not done", missing, "state")
		var description := ""
		if not title.is_empty() and not state.is_empty():
			description = _export_template(
				"base.editor.objectives.a11y.row",
				"Step {index} of {total}: {title}. {state}.",
				{
					"index": str(index + 1),
					"total": str(ROWS.size()),
					"title": title,
					"state": state,
				})
		if description.is_empty():
			missing.append(_missing_reason("description"))
		var hint := _export_value(
			"base.editor.objectives.intro", "Three steps to a living town.",
			missing, "hint")
		rows.append([
			str(index + 1),
			id,
			title if not title.is_empty() else NOT_AVAILABLE,
			description if not description.is_empty() else NOT_AVAILABLE,
			state if not state.is_empty() else NOT_AVAILABLE,
			_yes_no(checked),
			_yes_no(true),
			"1" if checked else "0",
			"1",
			hint if not hint.is_empty() else NOT_AVAILABLE,
			_yes_no(not missing.is_empty()),
			" ".join(missing) if not missing.is_empty() else "",
		])
	return rows


func export_columns() -> Array:
	return [
		_t("base.editor.objectives.export.column.order", "Order"),
		_t("base.editor.objectives.export.column.id", "ID"),
		_t("base.editor.objectives.export.column.title", "Title"),
		_t("base.editor.objectives.export.column.description", "Description"),
		_t("base.editor.objectives.export.column.state", "State"),
		_t("base.editor.objectives.export.column.completed", "Completed"),
		_t("base.editor.objectives.export.column.revealed", "Revealed"),
		_t("base.editor.objectives.export.column.current", "Current"),
		_t("base.editor.objectives.export.column.target", "Target"),
		_t("base.editor.objectives.export.column.hint", "Hint"),
		_t("base.editor.objectives.export.column.missing", "Missing"),
		_t("base.editor.objectives.export.column.reason", "Reason"),
	]


func _export_summary_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	var missing_rows := 0
	for row in export_rows():
		if not str((row as Array)[11]).is_empty():
			missing_rows += 1
	lines.append(_summary_line(_t(
		"base.editor.objectives.export.summary",
		"{title} — {rows} objectives · {done}/{total} done",
		{
			"title": _t("base.editor.objectives.title", "First steps"),
			"rows": str(ROWS.size()),
			"done": str(completed_count()),
			"total": str(ROWS.size()),
		})))
	lines.append(_summary_line(_t(
		"base.editor.objectives.export.summary_rows",
		"Rows: {rows} · Missing: {missing}",
		{"rows": str(ROWS.size()), "missing": str(missing_rows)})))
	return lines


## A comment line never carries a raw tab or newline into the TSV.
func _summary_line(text: String) -> String:
	return text.replace("\t", " ").replace("\r", " ").replace("\n", " ").strip_edges()


## Summary comments plus the localized header and every modeled row, LF
## endings, one trailing newline. An unready card exports nothing so callers
## refuse instead of writing a header-only file.
func export_text() -> String:
	var rows := export_rows()
	if rows.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	for line in _export_summary_lines():
		lines.append("# " + line)
	lines.append(format_tsv(export_columns(), rows))
	return "\n".join(lines) + "\n"


## Quote a TSV cell containing a tab, newline, carriage return, quote, or
## backslash. Quotes double and backslashes become `\\`, so a literal `\t`
## can never be mistaken for a column break. Plain cells stay byte-identical.
func escape_tsv(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n") or value.contains("\r")
		or value.contains("\"") or value.contains("\\")
	):
		return value
	return "\"" + value.replace("\\", "\\\\").replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(escape_tsv(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(escape_tsv(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


func _export_value(
	key: String, fallback: String, missing: Array[String], field: String
) -> String:
	var value := _t(key, fallback).strip_edges()
	if value.is_empty() or _is_missing_marker(value):
		missing.append(_missing_reason(field))
		return ""
	return value


func _export_template(key: String, fallback: String, values: Dictionary) -> String:
	var value := _t(key, fallback, values).strip_edges()
	if value.is_empty() or _is_missing_marker(value):
		return ""
	return value


## `EditorI18n.t()` returns `!key!` for an absent translation; that marker is
## not modeled text and must never leak into a cell or a Missing reason.
func _is_missing_marker(text: String) -> bool:
	return text.begins_with("!") and text.ends_with("!") and text.contains("base.")


func _missing_reason(field: String) -> String:
	return _t(
		"base.editor.objectives.export.missing.%s" % field,
		"%s unavailable." % field.capitalize())


func _yes_no(value: bool) -> String:
	return _t(
		"base.editor.objectives.export.yes" if value else "base.editor.objectives.export.no",
		"Yes" if value else "No")


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else EXPORT_MAX_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else EXPORT_MAX_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(EXPORT_FILENAME)


## Test hook for the headless clipboard. The callable receives the exact TSV
## text and returns true (or null) when it accepted the write.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


func clear_clipboard_writer() -> void:
	_clipboard_writer = Callable()


func _write_clipboard(text: String) -> Dictionary:
	if _clipboard_writer.is_valid():
		var accepted = _clipboard_writer.call(text)
		if accepted == null or accepted == true:
			return {"clipboard": true, "written": true, "reason": ""}
		return {"clipboard": false, "written": false, "reason": "seam_refused"}
	var headless := DisplayServer.get_name() == "headless"
	if not headless and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


## Copy every modeled row as TSV. The exact text is always recorded locally;
## a headless or refused clipboard reports an honest unavailable status. A
## closed card refuses without touching the clipboard or profile.
func copy_objectives() -> Dictionary:
	_copy_requests += 1
	var rows := export_rows()
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"text": "",
		"rows": rows.size(),
		"clipboard": false,
		"written": false,
	}
	if rows.is_empty():
		result["reason"] = "empty"
		_last_copy_result = result.duplicate(true)
		_set_status(_t(
			"base.editor.objectives.copy_empty", "No objective data to copy."), "copy")
		return result
	if not _open:
		result["status"] = "unavailable"
		result["reason"] = "closed"
		_last_copy_result = result.duplicate(true)
		_set_status(_t(
			"base.editor.objectives.copy_closed",
			"Objectives card closed; nothing to copy."), "copy")
		return result
	var text := export_text()
	result["ok"] = true
	result["text"] = text
	_last_copied_text = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copy_result = result.duplicate(true)
	var message := ""
	if str(result["status"]) == "copied":
		message = _t(
			"base.editor.objectives.copied", "Copied {rows} objective rows.",
			{"rows": str(rows.size())})
	else:
		message = _t(
			"base.editor.objectives.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} objective rows recorded.",
			{"rows": str(rows.size())})
	_set_status(message, "copy")
	return result


## Export every modeled row as deterministic TSV through a `.tmp` sibling plus
## rename. Empty/closed/oversized models refuse before any filesystem write.
## `path` overrides `user://exports/objective_card.tsv`; a directory target
## joins the filename. Never writes campaign progress.
func export_objectives(path: String = "") -> Dictionary:
	_export_requests += 1
	var rows := export_rows()
	var result := {
		"ok": false,
		"status": "empty",
		"error": "",
		"path": "",
		"file": "",
		"rows": rows.size(),
		"bytes": 0,
		"written": false,
		"text": "",
	}
	if rows.is_empty():
		result["error"] = "empty"
		_last_export_result = result.duplicate(true)
		_set_status(_t(
			"base.editor.objectives.export_empty", "No objective data to export."), "export")
		return result
	if not _open:
		result["status"] = "unavailable"
		result["error"] = "closed"
		_last_export_result = result.duplicate(true)
		_set_status(_t(
			"base.editor.objectives.export_closed",
			"Objectives card closed; nothing to export."), "export")
		return result
	var content := export_text()
	if rows.size() > _export_max_rows or content.to_utf8_buffer().size() > _export_max_bytes:
		result["status"] = "too_large"
		result["error"] = (
			"rows_cap" if rows.size() > _export_max_rows else "bytes_cap")
		_last_export_result = result.duplicate(true)
		_set_status(_t(
			"base.editor.objectives.export_too_large",
			"Objective data too large to export."), "export")
		return result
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
	if DirAccess.dir_exists_absolute(abs_path):
		fail_reason = "target_is_directory"
	else:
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
		result["error"] = fail_reason
		_last_export_result = result.duplicate(true)
		_set_status(_t(
			"base.editor.objectives.export_failed", "Export failed: {reason}.",
			{"reason": fail_reason}), "export")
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
	_set_status(_t(
		"base.editor.objectives.exported", "Exported {rows} objective rows to {file}.",
		{"rows": str(rows.size()), "file": abs_path.get_file()}), "export")
	return result


func _set_status(text: String, kind: String) -> void:
	_status_text = _clip(text, STATUS_MAX)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_t(
			"base.editor.objectives.a11y.status", "Objectives export status"),
			A11Y_NAME_MAX)
		_status.accessibility_description = _bounded(_status_text)
	_last_announcement = _clip(_status_text, LIVE_MAX)
	_last_announcement_kind = kind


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
			_move_action_focus(-1 if shift else 1)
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
			_move_action_focus(-1 if action == "ui_left" else 1)
			return true
	return false


func _focus_ring() -> Array:
	return [_minimize, _copy, _export, _dismiss]


func _focused_action_index() -> int:
	var ring := _focus_ring()
	for index in ring.size():
		var control = ring[index]
		if control != null and (control as Control).has_focus():
			return index
	return -1


## Move focus through the four-button ring (Minimise, Copy, Export TSV,
## Dismiss). With nothing focused, forward starts at Minimise and backward at
## Dismiss, so the ring is always reachable from a fresh open.
func _move_action_focus(step: int) -> void:
	var ring := _focus_ring()
	var index := _focused_action_index()
	if index < 0:
		index = 0 if step > 0 else ring.size() - 1
		(ring[index] as Control).grab_focus()
		return
	(ring[posmod(index + step, ring.size())] as Control).grab_focus()


func _activate_focused() -> void:
	if _minimize != null and _minimize.has_focus():
		toggle_minimized()
	elif _copy != null and _copy.has_focus():
		copy_objectives()
	elif _export != null and _export.has_focus():
		export_objectives()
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


func copy_button() -> Button:
	return _copy


func export_button() -> Button:
	return _export


func status_text() -> String:
	return _status_text


func status_visible() -> bool:
	return _status != null and _status.visible


func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func has_action_focus() -> bool:
	return focused_action() != ""


func focused_action() -> String:
	if _copy != null and _copy.has_focus():
		return "copy"
	if _export != null and _export.has_focus():
		return "export"
	if _minimize != null and _minimize.has_focus():
		return "minimize"
	if _dismiss != null and _dismiss.has_focus():
		return "dismiss"
	return ""


func focus_copy() -> bool:
	if _copy == null or not _copy.is_visible_in_tree():
		return false
	_copy.grab_focus()
	return _copy.has_focus()


func focus_export() -> bool:
	if _export == null or not _export.is_visible_in_tree():
		return false
	_export.grab_focus()
	return _export.has_focus()


func action_focus_ring_ok() -> bool:
	for control in _focus_ring():
		var button: Button = control
		if button.focus_mode != Control.FOCUS_ALL:
			return false
		if button.focus_neighbor_left.is_empty() or button.focus_neighbor_right.is_empty():
			return false
		if button.focus_next.is_empty() or button.focus_previous.is_empty():
			return false
	return true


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
		"copy": {
			"name": _copy.accessibility_name,
			"description": _copy.accessibility_description,
			"focus_mode": _copy.focus_mode,
		},
		"export": {
			"name": _export.accessibility_name,
			"description": _export.accessibility_description,
			"focus_mode": _export.focus_mode,
		},
		"status": {
			"name": _status.accessibility_name,
			"description": _status.accessibility_description,
			"text": _status_text,
			"live": _status.accessibility_live,
		},
	}
