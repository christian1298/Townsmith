extends Control

## Non-modal first-hour guide for a new city (docs/94, docs/100).
##
## A compact card pinned to the top-right. It walks eight real milestones —
## place a road, choose a hut blueprint, commit the hut (placement), let the
## construction finish, reach five residents, connect water and power to a
## home, put a school or clinic within reach of a home, and open the treasury —
## and advances as the live city state satisfies each one. The card never
## pauses the tree and never covers the screen: only its own panel stops
## pointer input, so clicks outside the card still reach the world.
##
## The world owns the state and supplies it through `refresh(state)`. This node
## is presentation plus transition detection: it emits `step_completed` once
## per false -> true edge (never for progress already present at open), and
## `guide_completed` once when the last step lands. The caller localizes the
## toast copy.
##
## Dismissal is permanent per profile (`profile.gd`, docs/102): `default` uses
## `user://first_hour.cfg`; a named profile uses
## `user://profiles/<id>/first_hour.cfg`. `dismissed=true` under `[first_hour]`
## makes `is_dismissed()` true, so a later New City stays quiet. The **Skip
## guide** link and `skip()` write that flag.
##
## Keyboard/gamepad: F11 focuses the card through the world scene; Tab/Shift+Tab
## and the D-pad move between the collapse, Show me, Reset, and Skip controls,
## and Enter/A activates the focused one. Esc/B releases focus without
## dismissing. Every row carries a bounded screen-reader label naming its step,
## control, and state. The reveal fade goes through `UiMotion`, so Reduced
## motion makes it instant (no Tween is created).
##
## Collapsing is session-only; it hides the body but keeps the title, progress,
## residents line, Reset steps, and Skip guide links visible.
##
## Post-build steps (docs/94 §6a, docs/100): the card continues past the first
## building with water/power coverage of a home, a school or clinic that covers
## a home, and opening the treasury/finance surface (the dashboard's treasury
## block; there is no separate monthly-budget panel on this branch). Each row
## can carry a **Show me** link when the live world has a stable target, and a
## **Reset steps** link clears the stored completions for the current slot.
##
## Completion is sticky per profile **and save slot** (`[objectives]
## completed_slot_<slot>`), exactly like the editor objective card's
## `[objectives] completed` list: a `true` snapshot is remembered, a later
## `false` does not erase it, and only Reset clears it (a genuine New City
## clears that slot's list too). A live milestone still counts even before it
## is written. Reset keeps the Skip dismissal.
##
## Next steps (docs/100): after the eight first-hour rows are complete the card
## offers an opt-in second page with five newer tools — the services overlay
## (`Shift+F`), a material upgrade (`Shift+G`), a one-way road (`Q`), terrain
## sculpting (`Shift+T`), and a bus line (`Shift+L`). It keeps the same
## per-slot objective list, Show me signal, Reset, and a11y contract; the
## first-hour rows and their indices are unchanged while that page is active.
##
## Copy / Export TSV (docs/94 §6a) is read-only: every modeled row of both pages
## is emitted in fixed STEPS-then-NEXT_STEPS order regardless of the active
## page, current step, collapse state, or focus. The TSV has a localized header
## and escapes tabs/newlines/quotes/backslashes; a field the model cannot
## render becomes `—` and contributes a localized reason to Missing. Export
## writes `user://exports/first_hour_guide.tsv` atomically (`.tmp` + rename)
## under 1,024-row / 1 MiB caps. Copy uses an injectable clipboard seam so the
## headless smoke can prove the exact text without a display server.

const UiMotion = preload("res://ui_motion.gd")
const Profile = preload("res://profile.gd")
const Design = preload("res://ui_theme.gd")

const CONFIG_FILE := "first_hour.cfg"
const CONFIG_SECTION := "first_hour"
const OBJECTIVES_SECTION := "objectives"
const DISMISSED_KEY := "dismissed"
const PANEL_WIDTH := 344.0
const TOP_MARGIN := 16.0
const OPEN_SECONDS := 0.12
const A11Y_DESCRIPTION_MAX := 160
const RESIDENT_TARGET := 5
const SLOT_COUNT := 3
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "first_hour_guide.tsv"
const EXPORT_MAX_ROWS := 1024
const EXPORT_MAX_BYTES := 1048576
const NOT_AVAILABLE := "—"
const A11Y_NAME_MAX := 120
const STATUS_MAX := 160

## Stable step ids, localized title keys, and the exact control for each row.
const STEPS := [
	{
		"id": "road",
		"title_key": "base.ui.first_hour.step.road",
		"hint_key": "base.ui.first_hour.hint.road",
		"title": "Place a road",
		"hint": "Press G, then click a start cell and an end cell.",
	},
	{
		"id": "hut",
		"title_key": "base.ui.first_hour.step.hut",
		"hint_key": "base.ui.first_hour.hint.hut",
		"title": "Place a hut blueprint",
		"hint": "Press B until the Cottage hut is selected.",
	},
	{
		"id": "commit",
		"title_key": "base.ui.first_hour.step.commit",
		"hint_key": "base.ui.first_hour.hint.commit",
		"title": "Commit the construction",
		"hint": "Click a cell to commit the hut and start construction (pad: A).",
	},
	{
		"id": "finish",
		"title_key": "base.ui.first_hour.step.finish",
		"hint_key": "base.ui.first_hour.hint.finish",
		"title": "Wait for it to finish",
		"hint": "Wait for the crew to finish. Press C if the site is stalled for crew.",
	},
	{
		"id": "residents",
		"title_key": "base.ui.first_hour.step.residents",
		"hint_key": "base.ui.first_hour.hint.residents",
		"title": "Reach 5 residents",
		"hint": "Wait for residents to move in. Place another hut if the first one is full.",
	},
	{
		"id": "water",
		"title_key": "base.ui.first_hour.step.water",
		"hint_key": "base.ui.first_hour.hint.water",
		"title": "Connect water and power to your first home",
		"hint": "Select a completed job building near your homes, then press U twice.",
	},
	{
		"id": "service",
		"title_key": "base.ui.first_hour.step.service",
		"hint_key": "base.ui.first_hour.hint.service",
		"title": "Build a school or clinic near your homes",
		"hint": "Select a completed job building near your homes, then press K.",
	},
	{
		"id": "budget",
		"title_key": "base.ui.first_hour.step.budget",
		"hint_key": "base.ui.first_hour.hint.budget",
		"title": "Check your monthly budget",
		"hint": "Press F1 to open the dashboard's treasury and daily balance.",
	},
]

const PAGE_FIRST := "first_hour"
const PAGE_NEXT := "next_steps"

## Optional second page after the first eight rows. Each row also has a manual
## checkbox fallback; live world state sets the same persisted objective ids.
const NEXT_STEPS := [
	{
		"id": "services",
		"title_key": "base.ui.first_hour.next.step.services",
		"hint_key": "base.ui.first_hour.next.hint.services",
		"title": "Try the services overlay",
		"hint": "Press Shift+F to show water, power, and service coverage.",
	},
	{
		"id": "upgrade",
		"title_key": "base.ui.first_hour.next.step.upgrade",
		"hint_key": "base.ui.first_hour.next.hint.upgrade",
		"title": "Upgrade a building",
		"hint": "Select a completed building and press Shift+G, then confirm the upgrade.",
	},
	{
		"id": "one_way",
		"title_key": "base.ui.first_hour.next.step.one_way",
		"hint_key": "base.ui.first_hour.next.hint.one_way",
		"title": "Draw a one-way road",
		"hint": "Press G, then Q to choose a one-way direction and draw the road.",
	},
	{
		"id": "terraform",
		"title_key": "base.ui.first_hour.next.step.terraform",
		"hint_key": "base.ui.first_hour.next.hint.terraform",
		"title": "Sculpt terrain",
		"hint": "Close the dashboard and press Shift+T to flatten or level the ground.",
	},
	{
		"id": "bus",
		"title_key": "base.ui.first_hour.next.step.bus",
		"hint_key": "base.ui.first_hour.next.hint.bus",
		"title": "Run a bus line",
		"hint": "Press Shift+L, add two or more road stops, then confirm the line.",
	},
]

signal step_completed(id: String, title: String)
signal guide_completed
signal dismissed
signal show_me_requested(id: String)
signal reset_requested

var _i18n
var _open := false
var _collapsed := false
var _primed := false
var _complete_toasted := false
var _active := 0
var _residents := 0
var _advice := ""
var _last_reveal_instant := true
var _slot := 1
var _completed: Dictionary = {}
var _targets: Dictionary = {}
var _page := PAGE_FIRST

var _panel: PanelContainer
var _title: Label
var _progress: Label
var _collapse: Button
var _body: VBoxContainer
var _next_body: VBoxContainer
var _main_rows: Array = []
var _next_rows: Array = []
var _rows: Array = []
var _advice_label: Label
var _residents_label: Label
var _page_button: Button
var _reset: LinkButton
var _skip: LinkButton
var _copy: Button
var _export: Button
var _status: Label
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

var _state := {
	"road": false,
	"hut": false,
	"commit": false,
	"finish": false,
	"residents": false,
	"water": false,
	"service": false,
	"budget": false,
	"services": false,
	"upgrade": false,
	"one_way": false,
	"terraform": false,
	"bus": false,
}


func _ready() -> void:
	if _i18n == null:
		_i18n = load("res://world_i18n.gd").new()
	var root := get_node_or_null("/root/AppState")
	if root != null:
		_slot = clampi(int(root.selected_slot), 1, SLOT_COUNT)
	_build_ui()
	_load_persisted()
	_apply_labels()
	visible = false


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _title != null:
		_apply_labels()
		_apply_state()


# --- persisted dismissal ---------------------------------------------------

## Per-profile path for the guide preference. The default profile keeps the
## legacy root file; a named profile lives beside its settings files.
static func config_path() -> String:
	var id: String = Profile.active_profile()
	if id == Profile.DEFAULT_PROFILE:
		return "user://%s" % CONFIG_FILE
	return "%s/%s/%s" % [Profile.PROFILE_ROOT, id, CONFIG_FILE]


## True once Skip guide wrote `dismissed=true`. A missing or unreadable file
## counts as not dismissed.
static func is_dismissed() -> bool:
	var config := ConfigFile.new()
	if config.load(config_path()) != OK:
		return false
	return bool(config.get_value(CONFIG_SECTION, DISMISSED_KEY, false))


static func mark_dismissed() -> void:
	var path := config_path()
	var dir := path.get_base_dir()
	if dir != "":
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var config := ConfigFile.new()
	config.load(path)
	config.set_value(CONFIG_SECTION, DISMISSED_KEY, true)
	config.save(path)


## Test/replay helper: forget the stored dismissal so a smoke or a debug action
## can open the guide again. The shipped UI never calls this.
static func clear_dismissal() -> void:
	var path := config_path()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


# --- persisted completion (per profile and save slot) -----------------------

## Stable key for one save slot's completion list.
static func completed_key(slot: int) -> String:
	return "completed_slot_%d" % clampi(slot, 1, SLOT_COUNT)


## Completion ids recorded for a slot, in stored order. A missing or unreadable
## file returns an empty list.
static func load_completed(slot: int) -> Array:
	var config := ConfigFile.new()
	if config.load(config_path()) != OK:
		return []
	var stored = config.get_value(OBJECTIVES_SECTION, completed_key(slot), [])
	var ids: Array = []
	if stored is Array:
		for id in stored:
			ids.append(str(id))
	return ids


## Test/replay helper: erase stored completions. `slot = 0` clears every slot;
## a positive slot clears only that one. The dismissal flag is untouched.
static func clear_stored(slot := 0) -> void:
	var config := ConfigFile.new()
	if config.load(config_path()) != OK:
		return
	if not config.has_section(OBJECTIVES_SECTION):
		return
	if slot <= 0:
		config.erase_section(OBJECTIVES_SECTION)
	else:
		config.erase_section_key(OBJECTIVES_SECTION, completed_key(slot))
	config.save(config_path())


## Select the save slot whose completion list this card shows. The world calls
## this after the slot is chosen; a standalone launch keeps slot 1.
func set_slot(slot: int) -> void:
	_slot = clampi(slot, 1, SLOT_COUNT)
	_load_persisted()
	if _title != null:
		_apply_state()


func _load_persisted() -> void:
	_completed.clear()
	# Reset in-memory completion before applying the persisted set so switching
	# slots or reopening after clear_stored never inherits the old slot.
	for key in _state.keys():
		_state[key] = false
	for id in load_completed(_slot):
		if _state.has(id):
			_completed[str(id)] = true
			_state[str(id)] = true


func _save_progress() -> void:
	var ids: Array = []
	for step in STEPS + NEXT_STEPS:
		var id := str(step["id"])
		if _completed.has(id):
			ids.append(id)
	var config := ConfigFile.new()
	config.load(config_path())
	config.set_value(OBJECTIVES_SECTION, completed_key(_slot), ids)
	var dir := config_path().get_base_dir()
	if dir != "":
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	config.save(config_path())


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	name = "FirstHourGuide"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The root is a transparent full-rect pass-through: it must not swallow a
	# click aimed at the terrain. Only the panel itself stops pointer input.
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.anchor_top = 0.0
	_panel.anchor_bottom = 0.0
	_panel.offset_left = -PANEL_WIDTH - TOP_MARGIN
	_panel.offset_right = -TOP_MARGIN
	_panel.offset_top = TOP_MARGIN
	_panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.focus_mode = Control.FOCUS_NONE
	Design.apply_panel(_panel)
	add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_XS)
	_panel.add_child(column)

	var header := HBoxContainer.new()
	header.name = "Header"
	header.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(header)

	_title = Label.new()
	_title.name = "Title"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_title.add_theme_color_override("font_color", Design.TEXT)
	header.add_child(_title)

	_collapse = Button.new()
	_collapse.name = "Collapse"
	_collapse.custom_minimum_size = Vector2(30.0, 26.0)
	_collapse.focus_mode = Control.FOCUS_ALL
	_collapse.pressed.connect(toggle_collapsed)
	_style_button(_collapse, Design.BUTTON_GHOST)
	header.add_child(_collapse)

	_progress = Label.new()
	_progress.name = "Progress"
	_progress.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	Design.section_label(_progress)
	_progress.accessibility_live = 1
	column.add_child(_progress)

	_body = VBoxContainer.new()
	_body.name = "Body"
	_body.add_theme_constant_override("separation", Design.SPACE_XS)
	column.add_child(_body)

	for step in STEPS:
		_main_rows.append(_build_step_row(step, _body, false))

	_next_body = VBoxContainer.new()
	_next_body.name = "NextBody"
	_next_body.add_theme_constant_override("separation", Design.SPACE_XS)
	_next_body.visible = false
	column.add_child(_next_body)
	for step in NEXT_STEPS:
		_next_rows.append(_build_step_row(step, _next_body, true))
	_rows = _main_rows

	_advice_label = Label.new()
	_advice_label.name = "FundsAdvice"
	_advice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_advice_label.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_advice_label.add_theme_color_override("font_color", Design.ACCENT)
	_advice_label.visible = false
	_body.add_child(_advice_label)

	var footer := HBoxContainer.new()
	footer.name = "Footer"
	footer.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(footer)

	_residents_label = Label.new()
	_residents_label.name = "Residents"
	_residents_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Design.section_label(_residents_label)
	footer.add_child(_residents_label)

	_page_button = Button.new()
	_page_button.name = "NextSteps"
	_page_button.focus_mode = Control.FOCUS_ALL
	_page_button.visible = false
	_page_button.pressed.connect(_on_page_button_pressed)
	_style_button(_page_button, Design.BUTTON_SECONDARY)
	footer.add_child(_page_button)

	_reset = LinkButton.new()
	_reset.name = "Reset"
	_reset.focus_mode = Control.FOCUS_ALL
	_reset.pressed.connect(reset)
	_style_link(_reset)
	footer.add_child(_reset)

	_skip = LinkButton.new()
	_skip.name = "Skip"
	_skip.focus_mode = Control.FOCUS_ALL
	_skip.pressed.connect(skip)
	_style_link(_skip)
	footer.add_child(_skip)

	var export_row := HBoxContainer.new()
	export_row.name = "ExportRow"
	export_row.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(export_row)

	_copy = Button.new()
	_copy.name = "Copy"
	_copy.focus_mode = Control.FOCUS_ALL
	_copy.pressed.connect(copy_steps)
	_style_button(_copy, Design.BUTTON_SECONDARY)
	export_row.add_child(_copy)

	_export = Button.new()
	_export.name = "Export"
	_export.focus_mode = Control.FOCUS_ALL
	_export.pressed.connect(export_steps)
	_style_button(_export, Design.BUTTON_SECONDARY)
	export_row.add_child(_export)

	_status = Label.new()
	_status.name = "ExportStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_status.add_theme_color_override("font_color", Design.ACCENT)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.accessibility_live = 1
	_status.visible = false
	column.add_child(_status)

	accessibility_name = "First-hour guide"
	_panel.accessibility_name = "First-hour guide"
	for entry in _main_rows + _next_rows:
		var row: VBoxContainer = entry["row"]
		row.accessibility_name = str(entry["title"])
		row.accessibility_description = str(entry["hint"])


func _build_step_row(step: Dictionary, body: VBoxContainer, with_check: bool) -> Dictionary:
	var row := VBoxContainer.new()
	row.name = "Row_%s" % str(step["id"])
	row.add_theme_constant_override("separation", 0)
	row.focus_mode = Control.FOCUS_NONE
	body.add_child(row)

	var line := HBoxContainer.new()
	line.name = "Line"
	line.add_theme_constant_override("separation", Design.SPACE_XS)
	row.add_child(line)

	var mark := Label.new()
	mark.name = "Mark"
	mark.custom_minimum_size = Vector2(18.0, 0.0)
	mark.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	mark.visible = not with_check
	line.add_child(mark)

	var text := Label.new()
	text.name = "Text"
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	line.add_child(text)

	var check: CheckBox = null
	var step_id := str(step["id"])
	if with_check:
		check = CheckBox.new()
		check.name = "Check"
		check.text = ""
		check.focus_mode = Control.FOCUS_ALL
		check.custom_minimum_size = Vector2(26.0, 24.0)
		check.tooltip_text = ""
		check.add_theme_stylebox_override("focus", Design.focus_ring())
		check.toggled.connect(func(checked: bool) -> void:
			_on_next_check_toggled(step_id, checked))
		line.add_child(check)

	var hint := Label.new()
	hint.name = "Hint"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	hint.add_theme_color_override("font_color", Design.TEXT_MUTED)
	row.add_child(hint)

	var action := LinkButton.new()
	action.name = "ShowMe"
	action.focus_mode = Control.FOCUS_ALL
	action.visible = false
	action.pressed.connect(func() -> void: show_me_requested.emit(step_id))
	_style_link(action, true)
	row.add_child(action)

	return {
		"id": step_id,
		"title_key": str(step["title_key"]),
		"hint_key": str(step["hint_key"]),
		"title": str(step["title"]),
		"hint": str(step["hint"]),
		"row": row,
		"mark": mark,
		"text": text,
		"hint_label": hint,
		"action": action,
		"check": check,
	}


## Apply one design-system button preset (styles, state colours, small type).
## The per-control overrides are explicit so the guide keeps the look even when
## it is hosted outside a Control-rooted scene that inherits the global theme.
func _style_button(button: Button, kind: String) -> void:
	if button == null:
		return
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)


## LinkButton variant: small type, a 2 px focus ring, and a readable link pair.
## `emphasis` is the accent action used by a row's Show me link; footer links
## stay muted until hovered.
func _style_link(link: LinkButton, emphasis := false) -> void:
	if link == null:
		return
	link.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	var normal := Design.ACCENT if emphasis else Design.TEXT_MUTED
	var hover := Design.ACCENT_HOVER if emphasis else Design.TEXT
	link.add_theme_color_override("font_color", normal)
	link.add_theme_color_override("font_hover_color", hover)
	link.add_theme_color_override("font_pressed_color", hover)
	link.add_theme_color_override("font_focus_color", hover)
	link.add_theme_color_override("font_disabled_color", Design.TEXT_FAINT)
	link.add_theme_stylebox_override("focus", Design.focus_ring())


func _apply_labels() -> void:
	if _panel == null:
		return
	var next_page := _page == PAGE_NEXT
	_title.text = _t(
		"base.ui.first_hour.next.title" if next_page else "base.ui.first_hour.title",
		"Next steps" if next_page else "First hour")
	accessibility_name = _t(
		"base.ui.first_hour.next.a11y.title" if next_page else "base.ui.first_hour.a11y.title",
		"Next-steps guide" if next_page else "First-hour guide")
	_panel.accessibility_name = accessibility_name
	accessibility_description = _bounded(_t(
		"base.ui.first_hour.next.a11y.description" if next_page
		else "base.ui.first_hour.a11y.description",
		"Five optional tools: coverage, upgrade, one-way road, terrain, and bus lines. F11 focuses."
		if next_page
		else "Eight steps: build, then water and power, a school, and the budget. F11 focuses."))
	_panel.accessibility_description = accessibility_description
	_title.accessibility_name = accessibility_name
	_title.accessibility_description = accessibility_description

	_collapse.text = "▾" if not _collapsed else "▸"
	_collapse.accessibility_name = _t(
		"base.ui.first_hour.expand" if _collapsed else "base.ui.first_hour.collapse",
		"Expand guide" if _collapsed else "Collapse guide")
	_collapse.accessibility_description = _bounded(_t(
		"base.ui.first_hour.a11y.collapse", "Collapse or expand the guide"))

	_reset.text = _t("base.ui.first_hour.reset", "Reset steps")
	_reset.accessibility_name = _reset.text
	_reset.accessibility_description = _bounded(_t(
		"base.ui.first_hour.a11y.reset", "Clears the recorded steps for this save"))

	_skip.text = _t("base.ui.first_hour.skip", "Skip guide")
	_skip.accessibility_name = _skip.text
	_skip.accessibility_description = _bounded(_t(
		"base.ui.first_hour.a11y.skip", "Ends the first-hour guide for this profile"))

	var copy_text := _t("base.ui.first_hour.copy", "Copy")
	_copy.text = copy_text
	_copy.accessibility_name = _clip(copy_text, A11Y_NAME_MAX)
	_copy.accessibility_description = _bounded(_t(
		"base.ui.first_hour.a11y.copy", "Copy every guide row as TSV text."))

	var export_text := _t("base.ui.first_hour.export", "Export TSV")
	_export.text = export_text
	_export.accessibility_name = _clip(export_text, A11Y_NAME_MAX)
	_export.accessibility_description = _bounded(_t(
		"base.ui.first_hour.a11y.export", "Write every guide row to a TSV file."))

	_status.accessibility_name = _clip(_t(
		"base.ui.first_hour.a11y.status", "Guide export status"), A11Y_NAME_MAX)
	_status.accessibility_description = _bounded(_status_text)

	_page_button.text = _t(
		"base.ui.first_hour.next.back" if next_page else "base.ui.first_hour.next.open",
		"First hour" if next_page else "Next steps")
	_page_button.accessibility_name = _page_button.text
	_page_button.accessibility_description = _bounded(_t(
		"base.ui.first_hour.next.a11y.toggle",
		"Switch between the first-hour steps and the next-steps checklist"))

	_advice_label.accessibility_name = _t(
		"base.ui.first_hour.a11y.advice", "Funds warning")
	for entry in _main_rows + _next_rows:
		var row_entry: Dictionary = entry
		var title := _t(str(row_entry["title_key"]), str(row_entry["title"]))
		var hint := _t(str(row_entry["hint_key"]), str(row_entry["hint"]))
		(row_entry["text"] as Label).text = title
		(row_entry["hint_label"] as Label).text = hint
		var action: LinkButton = row_entry["action"]
		action.text = _t("base.ui.first_hour.show_me", "Show me")
		action.accessibility_name = _bounded(_t(
			"base.ui.first_hour.a11y.show_me", "Show me where: {title}", {"title": title}))
		action.accessibility_description = _bounded(_t(
			"base.ui.first_hour.a11y.show_me.hint", "Selects the target for this step"))
		var check = row_entry.get("check")
		if check is CheckBox:
			var checkbox: CheckBox = check
			checkbox.accessibility_name = _bounded(_t(
				"base.ui.first_hour.next.a11y.check", "Mark done: {title}", {"title": title}))
			checkbox.accessibility_description = _bounded(_t(
				"base.ui.first_hour.next.a11y.check.hint", "Manually tick this step"))
	_apply_state()


func _apply_state() -> void:
	if _title == null:
		return
	var next_page := _page == PAGE_NEXT
	var done := 0
	for index in _rows.size():
		var entry: Dictionary = _rows[index]
		var key := str(entry["id"])
		var checked := bool(_state.get(key, false))
		if checked:
			done += 1
		var active := index == _active
		var title := _t(str(entry["title_key"]), str(entry["title"]))
		var hint := _t(str(entry["hint_key"]), str(entry["hint"]))
		var state_text := _t(
			"base.ui.first_hour.a11y.done" if checked else (
				"base.ui.first_hour.a11y.active" if active else "base.ui.first_hour.a11y.pending"),
			"Done" if checked else ("Current step" if active else "Pending"))
		var mark: Label = entry["mark"]
		var text: Label = entry["text"]
		var hint_label: Label = entry["hint_label"]
		var row: VBoxContainer = entry["row"]
		mark.text = "✓" if checked else ("→" if active else "•")
		mark.add_theme_color_override(
			"font_color",
			Design.SUCCESS if checked else (
				Design.ACCENT if active else Design.TEXT_MUTED))
		text.add_theme_color_override(
			"font_color",
			Design.SUCCESS if checked else (
				Design.ACCENT if active else Design.TEXT_MUTED))
		hint_label.add_theme_color_override(
			"font_color",
			Design.TEXT if active else Design.TEXT_MUTED)
		row.accessibility_name = _bounded(
			_t("base.ui.first_hour.a11y.row", "Step {index} of {total}: {title}. {state}. {hint}",
				{
					"index": str(index + 1),
					"total": str(_rows.size()),
					"title": title,
					"state": state_text,
					"hint": hint,
				}))
		row.accessibility_description = row.accessibility_name
		mark.accessibility_name = state_text
		mark.accessibility_description = row.accessibility_name
		text.accessibility_name = title
		text.accessibility_description = row.accessibility_name
		hint_label.accessibility_name = hint
		hint_label.accessibility_description = row.accessibility_name
		var check = entry.get("check")
		if check is CheckBox:
			var checkbox: CheckBox = check
			checkbox.set_pressed_no_signal(checked)
			checkbox.accessibility_description = row.accessibility_name
		var action: LinkButton = entry["action"]
		var has_target := bool(_targets.get(key, false))
		action.visible = (not checked) and has_target
		if action.visible:
			action.accessibility_name = _bounded(_t(
				"base.ui.first_hour.a11y.show_me", "Show me where: {title}", {"title": title}))

	var total := _rows.size()
	var complete := done >= total
	if complete:
		_progress.text = _t(
			"base.ui.first_hour.progress_complete", "{done} of {total} done · complete",
			{"done": str(done), "total": str(total)})
	else:
		_progress.text = _t(
			"base.ui.first_hour.progress", "{done} of {total} done",
			{"done": str(done), "total": str(total)})
	_progress.accessibility_name = _t(
		"base.ui.first_hour.next.a11y.progress" if next_page
		else "base.ui.first_hour.a11y.progress",
		"Next-steps progress" if next_page else "First-hour progress")
	_progress.accessibility_description = _bounded(_progress.text)

	_body.visible = (not _collapsed) and not next_page
	_next_body.visible = (not _collapsed) and next_page
	_advice_label.text = _advice
	_advice_label.visible = (not _collapsed) and not next_page and _advice != ""
	_advice_label.accessibility_description = _bounded(_advice)

	_page_button.visible = next_page or _main_complete()
	_page_button.disabled = false

	_residents_label.text = _t(
		"base.ui.first_hour.residents", "Residents {current}/{target}",
		{"current": str(_residents), "target": str(RESIDENT_TARGET)})
	_residents_label.accessibility_name = _residents_label.text
	_residents_label.accessibility_description = _bounded(_residents_label.text)


func _main_complete() -> bool:
	for entry in _main_rows:
		if not bool(_state.get(str((entry as Dictionary)["id"]), false)):
			return false
	return not _main_rows.is_empty()


func _recompute_active() -> void:
	_active = _rows.size()
	for index in _rows.size():
		var id := str((_rows[index] as Dictionary)["id"])
		if not bool(_state.get(id, false)):
			_active = index
			break


func _set_page(next: String) -> bool:
	var wanted := PAGE_NEXT if next == PAGE_NEXT else PAGE_FIRST
	if wanted == PAGE_NEXT and not _main_complete():
		return false
	if wanted == _page:
		return false
	_page = wanted
	_rows = _next_rows if wanted == PAGE_NEXT else _main_rows
	_recompute_active()
	if _panel != null:
		_apply_labels()
	return true


func _on_page_button_pressed() -> void:
	if _page == PAGE_NEXT:
		show_first_hour()
	else:
		show_next_steps()


func _on_next_check_toggled(id: String, checked: bool) -> void:
	if not _state.has(id):
		return
	if _page != PAGE_NEXT:
		return
	if not _is_next_id(id):
		return
	set_step_done(id, checked)


func _is_next_id(id: String) -> bool:
	for step in NEXT_STEPS:
		if str(step["id"]) == id:
			return true
	return false


## Manual tick fallback used by the next-steps checkboxes (and smoke tests).
## Returns false for an unknown id or when the value did not change.
func set_step_done(id: String, done: bool) -> bool:
	if not _state.has(id):
		return false
	var was := bool(_state.get(id, false))
	if was == done:
		return false
	var entries: Array = _next_rows if _is_next_id(id) else _main_rows
	_state[id] = done
	if done:
		_completed[id] = true
	else:
		_completed.erase(id)
	_save_progress()
	if done:
		for entry in entries:
			if str((entry as Dictionary)["id"]) == id:
				step_completed.emit(id, _t(
					str((entry as Dictionary)["title_key"]), str((entry as Dictionary)["title"])))
				break
	_recompute_active()
	_apply_state()
	if _main_complete() and not _complete_toasted:
		_complete_toasted = true
		guide_completed.emit()
	return true


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	return str(_i18n.t(key, values))


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESCRIPTION_MAX:
		return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()
	return trimmed


# --- state -----------------------------------------------------------------

## Apply a live world snapshot. Keys: `road`, `hut`, `commit`, `finish`,
## `residents`, `water`, `service`, `budget` (booleans), `population` (int),
## `advice` (localized funds line), and `targets` (per-step Show me
## availability). Absent keys keep their current value. A live `true` is
## recorded in the per-slot objective store; a later `false` never erases it.
func refresh(state: Dictionary) -> void:
	var previous := _state.duplicate()
	for key in _state.keys():
		if state.has(key) and bool(state[key]):
			_state[key] = true
			if not _completed.has(key):
				_completed[key] = true
				_save_progress()
	if state.has("population"):
		_residents = int(state["population"])
	if state.has("advice"):
		_advice = str(state["advice"])
	if state.has("targets"):
		_targets = (state["targets"] as Dictionary).duplicate()
	var was_primed := _primed
	_primed = true
	for index in _rows.size():
		var entry: Dictionary = _rows[index]
		var id := str(entry["id"])
		var checked := bool(_state.get(id, false))
		if was_primed and checked and not bool(previous.get(id, false)):
			step_completed.emit(id, _t(str(entry["title_key"]), str(entry["title"])))
	_recompute_active()
	_apply_state()
	var complete := _main_complete()
	if not was_primed and complete:
		# A guide opened onto an already-finished city must not fire a fake
		# completion toast.
		_complete_toasted = true
	if complete and not _complete_toasted:
		_complete_toasted = true
		guide_completed.emit()


func get_state() -> Dictionary:
	return _state.duplicate()


## Clear the recorded steps for this save slot and re-arm every row. The Skip
## dismissal is intentionally kept. The world also clears its transient budget
## acknowledgement through `reset_requested`, then re-derives live truth.
func reset() -> void:
	_completed.clear()
	for key in _state.keys():
		_state[key] = false
	_targets.clear()
	clear_stored(_slot)
	_primed = true
	_complete_toasted = false
	_page = PAGE_FIRST
	_rows = _main_rows
	_active = 0
	if _panel != null:
		_apply_labels()
	else:
		_apply_state()
	reset_requested.emit()


# --- open/close ------------------------------------------------------------

func is_open() -> bool:
	return _open


## Show the card. The reveal fade is skipped entirely under Reduced motion
## (`UiMotion.duration` returns 0), which is recorded for the smoke.
func open() -> bool:
	if _open:
		return false
	_apply_labels()
	_open = true
	visible = true
	_last_reveal_instant = UiMotion.duration(OPEN_SECONDS) <= 0.0
	if _last_reveal_instant:
		_panel.modulate.a = 1.0
	else:
		UiMotion.fade_in(_panel, OPEN_SECONDS)
	return true


## Hide without writing a dismissal. Used by teardown; a later open still works.
func close() -> bool:
	if not _open:
		return false
	_open = false
	visible = false
	release_focus()
	return true


## Skip guide / permanent dismissal. Writes the per-profile flag before hiding
## and emits `dismissed`. Returns false when the card was already closed.
func skip() -> bool:
	if not _open:
		return false
	mark_dismissed()
	_open = false
	visible = false
	release_focus()
	dismissed.emit()
	return true


# --- focus/input -----------------------------------------------------------

func is_collapsed() -> bool:
	return _collapsed


func toggle_collapsed() -> void:
	_collapsed = not _collapsed
	_apply_labels()


## F11 target. Focuses the collapse button so Tab/D-pad reaches Skip guide next.
func focus_guide() -> bool:
	if not _open or not visible:
		return false
	_collapse.grab_focus()
	return focus_inside()


func focus_inside() -> bool:
	if _collapse != null and _collapse.has_focus():
		return true
	if _skip != null and _skip.has_focus():
		return true
	if _reset != null and _reset.has_focus():
		return true
	if _copy != null and _copy.has_focus():
		return true
	if _export != null and _export.has_focus():
		return true
	if _page_button != null and _page_button.visible and _page_button.has_focus():
		return true
	for entry in _rows:
		var action: LinkButton = entry["action"]
		if action != null and action.visible and action.has_focus():
			return true
		var check = entry.get("check")
		if check is CheckBox and (check as CheckBox).has_focus():
			return true
	return false


## Focus one row's Show me link (smoke/pad helper). Returns false when the row
## has no action or the action is currently hidden.
func focus_action(id: String) -> bool:
	for entry in _rows:
		if str(entry["id"]) != id:
			continue
		var action: LinkButton = entry["action"]
		if action == null or not action.visible or action.focus_mode == Control.FOCUS_NONE:
			return false
		action.grab_focus()
		return action.has_focus()
	return false


## Focus the page switch button (smoke/pad helper). Returns false while hidden.
func focus_page_button() -> bool:
	if _page_button == null or not _page_button.visible \
			or _page_button.focus_mode == Control.FOCUS_NONE:
		return false
	_page_button.grab_focus()
	return _page_button.has_focus()


## Focus one row's manual done checkbox (smoke/pad helper).
func focus_check(id: String) -> bool:
	for entry in _rows:
		if str(entry["id"]) != id:
			continue
		var check = entry.get("check")
		if not (check is CheckBox):
			return false
		var checkbox: CheckBox = check
		if not checkbox.visible or checkbox.focus_mode == Control.FOCUS_NONE:
			return false
		checkbox.grab_focus()
		return checkbox.has_focus()
	return false


func page() -> String:
	return _page


func is_next_steps() -> bool:
	return _page == PAGE_NEXT


## Switch to the opt-in next-steps page. Refused until all eight first-hour
## rows are complete, so the second track cannot skip the first-hour guide.
func show_next_steps() -> bool:
	if not _main_complete():
		return false
	if _page == PAGE_NEXT:
		return true
	return _set_page(PAGE_NEXT)


func show_first_hour() -> bool:
	if _page == PAGE_FIRST:
		return true
	return _set_page(PAGE_FIRST)


## Press the footer page button like a click/A. Returns false while hidden.
func press_page_button() -> bool:
	if _page_button == null or not _page_button.visible:
		return false
	_page_button.pressed.emit()
	return true


func page_button_visible() -> bool:
	return _page_button != null and _page_button.visible


func page_button_text() -> String:
	return _page_button.text if _page_button != null else ""


## Toggle one next-step checkbox like a click. Returns false when the row has
## no manual check or the page is not active.
func toggle_check(index: int) -> bool:
	if index < 0 or index >= _rows.size() or _page != PAGE_NEXT:
		return false
	var check = (_rows[index] as Dictionary).get("check")
	if not (check is CheckBox):
		return false
	var checkbox: CheckBox = check
	checkbox.button_pressed = not checkbox.button_pressed
	return true


## Shared Esc/B path: release focus but never dismiss. Returns true when the
## guide owned focus, so the world hotkey does not also open the pause menu.
func handle_action(action: String) -> bool:
	if not _open:
		return false
	if action == "ui_cancel" and focus_inside():
		# The focus owner is a child button, not this FOCUS_NONE root.
		get_viewport().gui_release_focus()
		return true
	return false


func _input(event: InputEvent) -> void:
	if not _open or not focus_inside():
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().gui_release_focus()
		get_viewport().set_input_as_handled()


# --- copy / export ---------------------------------------------------------
#
# Read-only projection of the guide model. Rows are always STEPS followed by
# NEXT_STEPS; the active page, current step, collapse state, and focus never
# reorder, filter, or hide a row. Nothing here calls `_save_progress()`,
# `mark_dismissed()`, or `set_step_done()`.

## Every modeled step row of both pages in fixed order as export cells. A
## field the active locale cannot render becomes `—` and contributes a
## localized reason to Missing. State is Done, Current step (the first open row
## in export order), or Pending; Show me mirrors the row's live target.
func export_rows() -> Array:
	if _panel == null:
		return []
	var ordered: Array = []
	for step in STEPS:
		ordered.append({"step": step, "page": PAGE_FIRST})
	for step in NEXT_STEPS:
		ordered.append({"step": step, "page": PAGE_NEXT})
	var current_id := ""
	for entry in ordered:
		var id := str((entry["step"] as Dictionary)["id"])
		if not bool(_state.get(id, false)):
			current_id = id
			break
	var rows: Array = []
	for index in ordered.size():
		var entry: Dictionary = ordered[index]
		var step: Dictionary = entry["step"]
		var page := str(entry["page"])
		var id := str(step["id"])
		var done := bool(_state.get(id, false))
		var missing: Array[String] = []
		var page_title := _export_value(
			"base.ui.first_hour.next.title" if page == PAGE_NEXT
			else "base.ui.first_hour.title", missing, "page")
		var title := _export_value(str(step["title_key"]), missing, "title")
		var hint := _export_value(str(step["hint_key"]), missing, "hint")
		var state := _export_value(
			"base.ui.first_hour.a11y.done" if done else (
				"base.ui.first_hour.a11y.active" if id == current_id
				else "base.ui.first_hour.a11y.pending"),
			missing, "state")
		rows.append([
			str(index + 1),
			id,
			page_title if not page_title.is_empty() else NOT_AVAILABLE,
			title if not title.is_empty() else NOT_AVAILABLE,
			hint if not hint.is_empty() else NOT_AVAILABLE,
			state if not state.is_empty() else NOT_AVAILABLE,
			_yes_no(done),
			_yes_no(bool(_targets.get(id, false)) and not done),
			_yes_no(not missing.is_empty()),
			" · ".join(missing) if not missing.is_empty() else "",
		])
	return rows


func export_columns() -> Array:
	return [
		_t("base.ui.first_hour.export.column.order", "Order"),
		_t("base.ui.first_hour.export.column.id", "ID"),
		_t("base.ui.first_hour.export.column.page", "Page"),
		_t("base.ui.first_hour.export.column.title", "Title"),
		_t("base.ui.first_hour.export.column.hint", "Hint"),
		_t("base.ui.first_hour.export.column.state", "State"),
		_t("base.ui.first_hour.export.column.done", "Done"),
		_t("base.ui.first_hour.export.column.show_me", "Show me"),
		_t("base.ui.first_hour.export.column.missing", "Missing"),
		_t("base.ui.first_hour.export.column.reason", "Reason"),
	]


func _export_summary_lines() -> PackedStringArray:
	var lines := PackedStringArray()
	var total := STEPS.size() + NEXT_STEPS.size()
	var done := 0
	for step in STEPS + NEXT_STEPS:
		if bool(_state.get(str(step["id"]), false)):
			done += 1
	var missing_rows := 0
	for row in export_rows():
		if not str((row as Array)[9]).is_empty():
			missing_rows += 1
	lines.append(_summary_line(_t(
		"base.ui.first_hour.export.summary",
		"{title} — {rows} steps · {done}/{total} done",
		{
			"title": _t("base.ui.first_hour.title", "First hour"),
			"rows": str(total),
			"done": str(done),
			"total": str(total),
		})))
	lines.append(_summary_line(_t(
		"base.ui.first_hour.export.summary_rows",
		"Rows: {rows} · Missing: {missing}",
		{"rows": str(total), "missing": str(missing_rows)})))
	return lines


## A comment line never carries a raw tab or newline into the TSV.
func _summary_line(text: String) -> String:
	return text.replace("\t", " ").replace("\r", " ").replace("\n", " ").strip_edges()


## Summary comments plus the localized header and every modeled row, LF
## endings, one trailing newline. An unready guide exports nothing so callers
## refuse instead of writing a header-only file.
func export_text() -> String:
	var rows := export_rows()
	if rows.is_empty():
		return ""
	var lines := PackedStringArray()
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
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(escape_tsv(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(escape_tsv(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


func _export_value(key: String, missing: Array[String], field: String) -> String:
	var value := _t(key, "").strip_edges()
	if value.is_empty() or _is_missing_marker(value):
		missing.append(_missing_reason(field))
		return ""
	return value


## `WorldI18n.t()` returns `!key!` for an absent translation; that marker is
## not modeled text and must never leak into a cell or a Missing reason.
func _is_missing_marker(text: String) -> bool:
	return text.begins_with("!") and text.ends_with("!") and text.contains("base.")


func _missing_reason(field: String) -> String:
	return _t(
		"base.ui.first_hour.export.missing.%s" % field,
		"%s unavailable." % field.capitalize())


func _yes_no(value: bool) -> String:
	return _t(
		"base.ui.first_hour.export.yes" if value else "base.ui.first_hour.export.no",
		"Yes" if value else "No")


func _clip(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > limit:
		return trimmed.substr(0, limit).strip_edges()
	return trimmed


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
## closed guide refuses without touching the clipboard or profile.
func copy_steps() -> Dictionary:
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
		_set_status(_t("base.ui.first_hour.copy_empty", "No guide steps to copy."))
		return result
	if not _open:
		result["status"] = "unavailable"
		result["reason"] = "closed"
		_last_copy_result = result.duplicate(true)
		_set_status(_t(
			"base.ui.first_hour.copy_closed",
			"First-hour guide closed; nothing to copy."))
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
			"base.ui.first_hour.copied", "Copied {rows} guide rows.",
			{"rows": str(rows.size())})
	else:
		message = _t(
			"base.ui.first_hour.copy_unavailable",
			"Clipboard unavailable; {rows} guide rows recorded.",
			{"rows": str(rows.size())})
	_set_status(message)
	return result


## Export every modeled row as deterministic TSV through a `.tmp` sibling plus
## rename. Empty/closed/oversized models refuse before any filesystem write.
## `path` overrides `user://exports/first_hour_guide.tsv`; a directory target
## joins the filename. Never writes guide progress.
func export_steps(path: String = "") -> Dictionary:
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
		_set_status(_t("base.ui.first_hour.export_empty", "No guide steps to export."))
		return result
	if not _open:
		result["status"] = "unavailable"
		result["error"] = "closed"
		_last_export_result = result.duplicate(true)
		_set_status(_t(
			"base.ui.first_hour.export_closed",
			"First-hour guide closed; nothing to export."))
		return result
	var content := export_text()
	if rows.size() > _export_max_rows or content.to_utf8_buffer().size() > _export_max_bytes:
		result["status"] = "too_large"
		result["error"] = "rows_cap" if rows.size() > _export_max_rows else "bytes_cap"
		_last_export_result = result.duplicate(true)
		_set_status(_t(
			"base.ui.first_hour.export_too_large", "Guide data too large to export."))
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
			"base.ui.first_hour.export_failed", "Export failed: {reason}.",
			{"reason": fail_reason}))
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
		"base.ui.first_hour.exported", "Exported {rows} guide rows to {file}.",
		{"rows": str(rows.size()), "file": abs_path.get_file()}))
	return result


func _set_status(text: String) -> void:
	_status_text = _clip(text, STATUS_MAX)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_t(
			"base.ui.first_hour.a11y.status", "Guide export status"), A11Y_NAME_MAX)
		_status.accessibility_description = _bounded(_status_text)


# --- smoke interface -------------------------------------------------------

func step_count() -> int:
	return _rows.size()


func step_id(index: int) -> String:
	if index < 0 or index >= _rows.size():
		return ""
	return str((_rows[index] as Dictionary)["id"])


func step_title(index: int) -> String:
	if index < 0 or index >= _rows.size():
		return ""
	return str(((_rows[index] as Dictionary)["text"] as Label).text)


func step_hint(index: int) -> String:
	if index < 0 or index >= _rows.size():
		return ""
	return str(((_rows[index] as Dictionary)["hint_label"] as Label).text)


func step_done(index: int) -> bool:
	if index < 0 or index >= _rows.size():
		return false
	return bool(_state.get(str((_rows[index] as Dictionary)["id"]), false))


## True when the row currently shows its Show me link.
func step_has_action(index: int) -> bool:
	if index < 0 or index >= _rows.size():
		return false
	var action: LinkButton = (_rows[index] as Dictionary)["action"]
	return action != null and action.visible


## Press a row's Show me link like a click/A. Returns false when hidden.
func press_action(index: int) -> bool:
	if not step_has_action(index):
		return false
	var action: LinkButton = (_rows[index] as Dictionary)["action"]
	action.pressed.emit()
	return true


func reset_text() -> String:
	return _reset.text if _reset != null else ""


func slot() -> int:
	return _slot


func active_index() -> int:
	return _active


func is_complete() -> bool:
	for index in _rows.size():
		if not step_done(index):
			return false
	return true


func progress_text() -> String:
	return _progress.text if _progress != null else ""


func residents_text() -> String:
	return _residents_label.text if _residents_label != null else ""


func advice_text() -> String:
	return _advice_label.text if _advice_label != null else ""


func advice_visible() -> bool:
	return _advice_label != null and _advice_label.visible


func title_text() -> String:
	return _title.text if _title != null else ""


func skip_text() -> String:
	return _skip.text if _skip != null else ""


func collapse_text() -> String:
	return _collapse.text if _collapse != null else ""


func last_reveal_instant() -> bool:
	return _last_reveal_instant


func focus_owner_path() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return "" if owner == null else str(owner.get_path())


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


func focused_action() -> String:
	if _copy != null and _copy.has_focus():
		return "copy"
	if _export != null and _export.has_focus():
		return "export"
	if _collapse != null and _collapse.has_focus():
		return "collapse"
	if _page_button != null and _page_button.has_focus():
		return "page"
	if _reset != null and _reset.has_focus():
		return "reset"
	if _skip != null and _skip.has_focus():
		return "skip"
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


func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	for index in _rows.size():
		var entry: Dictionary = _rows[index]
		var row: VBoxContainer = entry["row"]
		var check = entry.get("check")
		rows.append({
			"index": index + 1,
			"id": str(entry["id"]),
			"title": str((entry["text"] as Label).text),
			"hint": str((entry["hint_label"] as Label).text),
			"done": step_done(index),
			"action": step_has_action(index),
			"check": check is CheckBox and (check as CheckBox).accessibility_name != "",
			"name": row.accessibility_name,
			"description": row.accessibility_description,
		})
	return {
		"locale": _i18n.locale() if _i18n != null else "",
		"page": _page,
		"title": {
			"name": accessibility_name,
			"description": accessibility_description,
		},
		"progress": {
			"name": _progress.accessibility_name,
			"description": _progress.accessibility_description,
			"live": _progress.accessibility_live,
		},
		"advice": {
			"name": _advice_label.accessibility_name,
			"description": _advice_label.accessibility_description,
		},
		"residents": {
			"name": _residents_label.accessibility_name,
			"description": _residents_label.accessibility_description,
		},
		"page_button": {
			"name": _page_button.accessibility_name,
			"description": _page_button.accessibility_description,
			"focus_mode": _page_button.focus_mode,
			"visible": _page_button.visible,
		},
		"skip": {
			"name": _skip.accessibility_name,
			"description": _skip.accessibility_description,
			"focus_mode": _skip.focus_mode,
		},
		"reset": {
			"name": _reset.accessibility_name,
			"description": _reset.accessibility_description,
			"focus_mode": _reset.focus_mode,
		},
		"collapse": {
			"name": _collapse.accessibility_name,
			"description": _collapse.accessibility_description,
			"focus_mode": _collapse.focus_mode,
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
			"live": _status.accessibility_live,
		},
		"rows": rows,
	}
