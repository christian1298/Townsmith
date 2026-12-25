extends PanelContainer

## First-settlement objective panel (M0.2, docs/94).
##
## Presentation only: the checklist is the derived `tutorial_state(seed)` from
## the Rust core, so a sandbox save and a campaign save share one source of
## truth. The panel never writes game state; it renders the five tutorial steps
## and a session finale (population >= 10 after the tutorial completes).

const ContentI18n = preload("res://content_i18n.gd")
const CampaignBalance = preload("res://campaign_balance.gd")
const UiMotion = preload("res://ui_motion.gd")
const Design = preload("res://ui_theme.gd")

## A short reveal when the panel comes back after the tutorial is replayed
## (`Shift+K` twice). `UiMotion.duration()` clamps it and makes it instant
## under Reduced motion, so the panel appears in one frame with alpha 1.0.
const OPEN_SECONDS := 0.12
const OPEN_OFFSET := Vector2(0.0, -12.0)

const STEPS := ["lumber_camp", "farm", "well", "house", "school"]
const FOUNDED_POPULATION := CampaignBalance.FOUNDED_POPULATION
const A11Y_DESCRIPTION_LIMIT := 160
const A11Y_NAME_LIMIT := 80
const PANEL_WIDTH := 300.0
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "campaign_objectives.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const ACTION_A11Y_NAME_MAX := 120
const ACTION_A11Y_DESC_MAX := 240
const STATUS_MAX := 160
const LIVE_MAX := 120
const A11Y_LIVE_POLITE := 1

## English fallbacks for the per-step one-line instructions. These mirror
## `core_city::tutorial::TutorialStep::hint()`; the localized table is the
## source at runtime, and this copy keeps the panel readable without i18n.
const STEP_HINTS := {
	"lumber_camp": "Select a job building and press I to add a lumberjack.",
	"farm": "Select a job building and press I to add a farm.",
	"well": "Select a completed job building and press U to add water.",
	"house": "Place a starter home and wait for construction to finish.",
	"school": "Select a completed job building and press K to add a school.",
}

var _i18n
var _title: Label
var _progress: Label
var _rows: Array = []
var _row_marks: Array = []
var _footer: Label
var _step_hint: Label
var _population: Label
var _hint: Label
var _last_state: Dictionary = {}
var _last_tutorial: Dictionary = {}
var _last_population := 0
var _has_model := false
var _last_a11y_text := ""
var _open_tween: Tween = null
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
var _live: Label
var _status_text := ""
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _clipboard_writer: Callable
var _last_clipboard_text := ""

func _init() -> void:
	custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	accessibility_live = 1

	Design.set_style_role(self, "panel", func() -> StyleBox: return Design.compact_panel_style())

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", Design.SPACE_XS)
	add_child(box)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", Design.SPACE_S)
	box.add_child(header)
	_title = Label.new()
	_title.text = "First Settlement"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	Design.set_color_role(_title, "font_color", "text")
	header.add_child(_title)

	_progress = Label.new()
	_progress.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_progress, "font_color", "text_muted")
	_progress.accessibility_name = "Step progress"
	header.add_child(_progress)

	var steps_grid := GridContainer.new()
	steps_grid.name = "CampaignSteps"
	steps_grid.columns = 2
	steps_grid.add_theme_constant_override("h_separation", Design.SPACE_S)
	steps_grid.add_theme_constant_override("v_separation", Design.SPACE_XS)
	box.add_child(steps_grid)
	for step in STEPS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", Design.SPACE_XS)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var mark := Label.new()
		mark.custom_minimum_size = Vector2(12.0, 0.0)
		mark.text = "•"
		row.add_child(mark)
		var text := Label.new()
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(text)
		steps_grid.add_child(row)
		_rows.append(text)
		_row_marks.append(mark)

	_footer = Label.new()
	_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_footer)

	# One-line instruction for the highlighted step: it teaches the actual
	# control (which building to select, which key to press). It is hidden when
	# the tutorial completes; the free-play hint below takes over from there.
	_step_hint = Label.new()
	_step_hint.name = "StepHint"
	_step_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	Design.set_color_role(_step_hint, "font_color", "text_muted")
	_step_hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_step_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_step_hint.focus_mode = Control.FOCUS_NONE
	_step_hint.visible = false
	box.add_child(_step_hint)

	_population = Label.new()
	Design.set_color_role(_population, "font_color", "text_muted")
	box.add_child(_population)

	# Persistent free-play guidance after the tutorial completes. The world
	# scene owns when it shows (hidden for modals and the pause overlay); the
	# panel only renders the localized line.
	_hint = Label.new()
	_hint.name = "FreePlayHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	Design.set_color_role(_hint, "font_color", "info")
	_hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_hint.visible = false
	box.add_child(_hint)

	# Read-only Copy / Export TSV actions. The root panel stays mouse-ignored
	# and non-focusable; only these child controls take focus, and only while
	# the panel is visible with a modeled tutorial state.
	_action_bar = HBoxContainer.new()
	_action_bar.name = "CampaignObjectiveActions"
	_action_bar.add_theme_constant_override("separation", Design.SPACE_S)
	_action_bar.visible = false
	box.add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "CampaignObjectivesCopy", "copy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "CampaignObjectivesExport", "export")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "CampaignObjectiveExportStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_status, "font_color", "text_muted")
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	box.add_child(_status)

	_live = Label.new()
	_live.name = "CampaignObjectiveActionsA11y"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	box.add_child(_live)

	accessibility_name = "First Settlement"


func _ready() -> void:
	if not visibility_changed.is_connected(_on_visibility_changed):
		visibility_changed.connect(_on_visibility_changed)
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_wire_action_focus_ring()
	_sync_actions()


## Re-resolve every recorded semantic role from the active theme mode. The
## panel lives under the HUD CanvasLayer, outside the root theme's reach;
## visual only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


func _on_visibility_changed() -> void:
	if not is_inside_tree():
		return
	_sync_actions()


func configure(i18n) -> void:
	_i18n = i18n
	_title.text = _t("base.ui.campaign.title", "First Settlement")
	accessibility_name = _t("base.ui.campaign.a11y.name", "First Settlement objectives")
	if _step_hint != null:
		_step_hint.accessibility_name = _bounded(
			_t("base.ui.campaign.a11y.step_hint", "Current step instruction"),
			A11Y_NAME_LIMIT
		)
	_refresh_action_labels()
	_refresh_labels()
	_sync_actions()


## Show the panel with a short slide/fade. Reduced motion shows it in the same
## frame (alpha 1.0, no Tween). The panel has no keyboard focus by design, so
## callers never wait for the transition to hand focus back.
func reveal() -> void:
	visible = true
	_sync_actions()
	if UiMotion.is_active(self):
		return
	_open_tween = UiMotion.slide_in(self, OPEN_OFFSET, OPEN_SECONDS)


## Hide immediately and cancel any in-flight reveal. Used by tutorial skip and
## the world teardown paths, which must not leave the panel mid-fade.
func hide_now() -> void:
	if _open_tween != null:
		UiMotion.cancel(_open_tween, self, 1.0)
		_open_tween = null
	visible = false
	_sync_actions()

## Render a `core.tutorial_state(seed)` result plus the current population.
## Returns the derived summary the caller can log or assert on.
func refresh(tutorial: Dictionary, population: int) -> Dictionary:
	_last_tutorial = tutorial.duplicate(true) if tutorial != null else {}
	_last_population = population
	_has_model = true
	_refresh_action_labels()
	_title.text = _t("base.ui.campaign.title", "First Settlement")
	accessibility_name = _t("base.ui.campaign.a11y.name", "First Settlement objectives")
	var ok := bool(tutorial.get("ok", false))
	var completed := int(tutorial.get("completed", 0))
	var total := int(tutorial.get("total", STEPS.size()))
	var current := str(tutorial.get("current", ""))
	var complete := bool(tutorial.get("complete", false))
	var steps: Array = tutorial.get("steps", []) if tutorial.get("steps", []) is Array else []
	var done_ids := {}
	for step in steps:
		if bool(step.get("done", false)):
			done_ids[str(step.get("id", ""))] = true
	var current_id := current
	if current_id == "" and not complete:
		for step in STEPS:
			if not done_ids.has(step):
				current_id = step
				break

	for index in STEPS.size():
		var step_id: String = STEPS[index]
		var done := bool(done_ids.get(step_id, false))
		var is_current := (not complete) and step_id == current_id
		var title := _step_title(step_id)
		_rows[index].text = title
		_row_marks[index].text = "✓" if done else ("→" if is_current else "•")
		var row_role := "success" if done \
			else ("accent" if is_current else "text_muted")
		Design.set_color_role(_rows[index], "font_color", row_role)
		Design.set_color_role(_row_marks[index], "font_color", row_role)
		_rows[index].accessibility_name = _row_state_prefix(done, is_current) + title

	var founded := complete and population >= FOUNDED_POPULATION
	if complete:
		_footer.text = _t("base.ui.campaign.complete", "Settlement founded")
		Design.set_color_role(_footer, "font_color", "success")
	else:
		var next_title := _step_title(current_id) if current_id != "" else ""
		_footer.text = _t("base.ui.campaign.next", "Next: {title}", {"title": next_title})
		Design.set_color_role(_footer, "font_color", "accent")
	_update_step_hint(current_id, complete)
	_population.text = _t("base.ui.campaign.population", "Population {population}", {
		"population": _i18n.format_int(population) if _i18n != null else str(population),
	})

	_progress.text = _t("base.ui.campaign.progress", "{completed}/{total}", {
		"completed": str(completed),
		"total": str(total),
	})
	var summary := {
		"ok": ok,
		"completed": completed,
		"total": total,
		"current": current_id,
		"complete": complete,
		"founded": founded,
		"population": population,
	}
	_last_state = summary
	_update_accessibility(summary)
	_sync_actions()
	return summary

func last_state() -> Dictionary:
	return _last_state.duplicate()

func title_text() -> String:
	return _title.text


func progress_text() -> String:
	return _progress.text

func footer_text() -> String:
	return _footer.text

func population_text() -> String:
	return _population.text


## Current step's one-line instruction, or "" when the panel is complete.
func step_hint_text() -> String:
	return _step_hint.text if _step_hint != null else ""


func step_hint_visible() -> bool:
	return _step_hint != null and _step_hint.visible


func step_hint_a11y_name() -> String:
	return _step_hint.accessibility_name if _step_hint != null else ""


func step_hint_a11y_description() -> String:
	return _step_hint.accessibility_description if _step_hint != null else ""


## The hint is presentation only: no mouse capture and no keyboard focus.
func step_hint_input_ignored() -> bool:
	return (
		_step_hint != null
		and _step_hint.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and _step_hint.focus_mode == Control.FOCUS_NONE
	)


## Toggle the persistent one-line free-play hint. Called by the world scene
## after the tutorial completes and while no modal or pause overlay is open.
func set_free_play_hint(show_hint: bool) -> void:
	if _hint == null:
		return
	var text := _t(
		"base.ui.campaign.free_play_hint",
		"Free play: place roads, homes, and workplaces. Press F1 for the dashboard."
	)
	if _hint.text != text:
		_hint.text = text
		var a11y := _t("base.ui.campaign.a11y.free_play_hint", "Free play guidance")
		if a11y.length() > A11Y_DESCRIPTION_LIMIT:
			a11y = a11y.substr(0, A11Y_DESCRIPTION_LIMIT - 1) + "…"
		_hint.accessibility_name = a11y
	_hint.visible = show_hint


func free_play_hint_text() -> String:
	return _hint.text if _hint != null else ""


func free_play_hint_visible() -> bool:
	return _hint != null and _hint.visible

func row_texts() -> PackedStringArray:
	var out := PackedStringArray()
	for row in _rows:
		out.append(row.text)
	return out

func row_marks() -> PackedStringArray:
	var out := PackedStringArray()
	for mark in _row_marks:
		out.append(mark.text)
	return out


func row_a11y_names() -> PackedStringArray:
	var out := PackedStringArray()
	for row in _rows:
		out.append(row.accessibility_name)
	return out


# --- Read-only objective Copy / Export TSV --------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _actions_wanted() and _action_bar != null and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible


func status_text() -> String:
	return _status_text


func status_visible() -> bool:
	return _status != null and _status.visible


func live_text() -> String:
	return _live.text if _live != null else ""


func live_region() -> Label:
	return _live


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


func announce_count() -> int:
	return _announce_count


func clipboard_recorded_text() -> String:
	return _last_clipboard_text


func has_action_focus() -> bool:
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func has_control_focus() -> bool:
	return has_action_focus()


func focused_action() -> String:
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func focus_copy() -> bool:
	if _copy_button == null or not _copy_button.is_visible_in_tree() \
			or _copy_button.disabled \
			or _copy_button.focus_mode == Control.FOCUS_NONE:
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not _export_button.is_visible_in_tree() \
			or _export_button.disabled \
			or _export_button.focus_mode == Control.FOCUS_NONE:
		return false
	_export_button.grab_focus()
	return _export_button.has_focus()


func action_focus_neighbors_ok() -> bool:
	if _copy_button == null or _export_button == null:
		return false
	for button in [_copy_button, _export_button]:
		if not button.has_theme_stylebox_override("focus"):
			return false
		if button.focus_mode != Control.FOCUS_ALL:
			return false
		if button.focus_neighbor_left.is_empty() \
				or button.focus_neighbor_right.is_empty() \
				or button.focus_neighbor_top.is_empty() \
				or button.focus_neighbor_bottom.is_empty():
			return false
	return true


func release_action_focus() -> void:
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()


func _switch_action(step: int) -> void:
	var actions: Array = [_copy_button, _export_button]
	var index := 0
	for i in actions.size():
		if (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	(actions[next] as Button).grab_focus()


func _activate_action() -> void:
	if _copy_button != null and _copy_button.has_focus():
		copy_campaign_objectives()
	elif _export_button != null and _export_button.has_focus():
		export_campaign_objectives()


func _on_copy_pressed() -> void:
	copy_campaign_objectives()


func _on_export_pressed() -> void:
	export_campaign_objectives()


func _on_action_focus_entered(which: String) -> void:
	var button := _copy_button if which == "copy" else _export_button
	if button != null:
		_announce(_bounded_action_name(str(button.accessibility_name)), "focus")


## Handle keyboard keys while a Copy/Export action owns focus. Ctrl+C copies,
## Enter/Space/A activates the focused action, Left/Right switch the pair, and
## Esc/B release focus. Unfocused keys always fall through unchanged.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not is_visible_in_tree() or not has_action_focus():
		return false
	if ctrl and not shift and code == KEY_C:
		copy_campaign_objectives()
		return true
	if not shift and not ctrl and code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
		_activate_action()
		return true
	if not shift and not ctrl and code == KEY_LEFT:
		_switch_action(-1)
		return true
	if not shift and not ctrl and code == KEY_RIGHT:
		_switch_action(1)
		return true
	if not shift and not ctrl and code in [KEY_ESCAPE, KEY_B]:
		release_action_focus()
		return true
	return false


func handle_pad(action: String) -> bool:
	if not is_visible_in_tree() or not has_action_focus():
		return false
	match action:
		"ui_left":
			_switch_action(-1)
			return true
		"ui_right":
			_switch_action(1)
			return true
		"ui_accept":
			_activate_action()
			return true
		"ui_cancel":
			release_action_focus()
			return true
		"ui_up", "ui_down":
			return true
	return false


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


## Test hook: inject a recorded clipboard writer. Empty callable restores the
## default DisplayServer/headless behavior.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


func clear_clipboard_writer() -> void:
	_clipboard_writer = Callable()


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _export_model_ready() -> bool:
	return _has_model and not _last_tutorial.is_empty()


func _actions_wanted() -> bool:
	return _export_model_ready() and visible and is_inside_tree() and is_visible_in_tree()


func _sync_actions() -> void:
	var wanted := _actions_wanted()
	if _action_bar != null:
		_action_bar.visible = wanted
	if _copy_button != null:
		_copy_button.visible = wanted
		_copy_button.disabled = not wanted
		_copy_button.focus_mode = Control.FOCUS_ALL if wanted else Control.FOCUS_NONE
	if _export_button != null:
		_export_button.visible = wanted
		_export_button.disabled = not wanted
		_export_button.focus_mode = Control.FOCUS_ALL if wanted else Control.FOCUS_NONE
	if not wanted and has_action_focus():
		release_action_focus()
	if is_inside_tree():
		_wire_action_focus_ring()


func _wire_action_focus_ring() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	var copy_path := _copy_button.get_path()
	var export_path := _export_button.get_path()
	_copy_button.focus_neighbor_left = export_path
	_copy_button.focus_neighbor_right = export_path
	_copy_button.focus_neighbor_top = export_path
	_copy_button.focus_neighbor_bottom = export_path
	_export_button.focus_neighbor_left = copy_path
	_export_button.focus_neighbor_right = copy_path
	_export_button.focus_neighbor_top = copy_path
	_export_button.focus_neighbor_bottom = copy_path


func _make_action_button(fallback: String, node_name: String, which: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_NONE
	button.disabled = true
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(28.0, 26.0)
	Design.set_icon_button(
		button, which, fallback, fallback, fallback, Design.ICON_SIZE_BODY
	)
	Design.set_refresh_role(button, "campaign_action", _render_action_button.bind(button))
	_render_action_button(button)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
	button.focus_entered.connect(_on_action_focus_entered.bind(which))
	return button


## Re-resolve one action button preset from the active mode. Split so a replay
## never rewrites the role registry it is iterating.
func _render_action_button(button: Button) -> void:
	var styles := Design.button_styles(Design.BUTTON_SECONDARY)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(Design.BUTTON_SECONDARY)
	for item in colors:
		button.add_theme_color_override(item, colors[item])
	Design.apply_icon_button_colors(button, Design.BUTTON_SECONDARY)
	button.add_theme_constant_override("icon_max_width", Design.ICON_SIZE_BODY)


func _refresh_action_labels() -> void:
	if _copy_button != null:
		var copy_label := _t("base.ui.campaign.copy", "Copy")
		var copy_desc := _t("base.ui.campaign.copy_desc", "Copy all objective rows as TSV.")
		Design.set_icon_button(
			_copy_button, "copy", copy_label, copy_label, copy_desc, Design.ICON_SIZE_BODY
		)
		_copy_button.accessibility_name = _bounded_action_name(copy_label)
		_copy_button.accessibility_description = _bounded_action_desc(copy_desc)
	if _export_button != null:
		var export_label := _t("base.ui.campaign.export", "Export TSV")
		var export_desc := _t("base.ui.campaign.export_desc", "Save all objective rows as a TSV file.")
		Design.set_icon_button(
			_export_button, "export", export_label, export_label, export_desc,
			Design.ICON_SIZE_BODY
		)
		_export_button.accessibility_name = _bounded_action_name(export_label)
		_export_button.accessibility_description = _bounded_action_desc(export_desc)
	if _status != null:
		var status_label := _status_text if not _status_text.is_empty() \
			else _t("base.ui.campaign.status", "Objective status")
		_status.accessibility_name = _bounded_action_name(status_label)
		_status.accessibility_description = _bounded_action_desc(status_label)
	if _live != null:
		var live_name := _t("base.ui.campaign.a11y.live", "Objective action announcements")
		_live.accessibility_name = _bounded_action_name(live_name)
		_live.accessibility_description = _bounded_action_desc(live_name)


func accessibility_snapshot() -> Dictionary:
	var copy_name := _copy_button.accessibility_name if _copy_button != null else ""
	var copy_desc := _copy_button.accessibility_description if _copy_button != null else ""
	var export_name := _export_button.accessibility_name if _export_button != null else ""
	var export_desc := _export_button.accessibility_description if _export_button != null else ""
	var status_name := _status.accessibility_name if _status != null else ""
	var status_desc := _status.accessibility_description if _status != null else ""
	var live_name := _live.accessibility_name if _live != null else ""
	var live_desc := _live.accessibility_description if _live != null else ""
	return {
		"copy": copy_name,
		"copy_desc": copy_desc,
		"export": export_name,
		"export_desc": export_desc,
		"status": _bounded_status(_status_text),
		"status_name": status_name,
		"status_desc": status_desc,
		"live": live_name,
		"live_desc": live_desc,
		"copy_visible": _copy_button != null and _copy_button.visible,
		"copy_enabled": _copy_button != null and not _copy_button.disabled,
		"export_visible": _export_button != null and _export_button.visible,
		"export_enabled": _export_button != null and not _export_button.disabled,
		"status_visible": status_visible(),
		"entries": {
			"copy": {"name": copy_name, "description": copy_desc},
			"export": {"name": export_name, "description": export_desc},
			"status": {"name": status_name, "description": status_desc},
			"live": {"name": live_name, "description": live_desc},
		},
	}


func _export_refusal() -> Dictionary:
	if not _has_model:
		return {"status": "unavailable", "reason": "unavailable"}
	if _last_tutorial.is_empty():
		return {"status": "empty", "reason": "empty"}
	if not visible:
		return {"status": "unavailable", "reason": "closed"}
	if not is_inside_tree() or not is_visible_in_tree():
		return {"status": "unavailable", "reason": "hidden"}
	return {}


func _refusal_message(status: String, reason: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.campaign.copy_empty" if is_copy else "base.ui.campaign.export_empty",
			"No objective data to copy." if is_copy else "No objective data to export."
		)
	if reason == "closed":
		return _t(
			"base.ui.campaign.copy_closed" if is_copy else "base.ui.campaign.export_closed",
			"Objective panel closed; nothing to copy." if is_copy
				else "Objective panel closed; nothing to export."
		)
	if reason == "hidden":
		return _t(
			"base.ui.campaign.copy_hidden" if is_copy else "base.ui.campaign.export_hidden",
			"Objective panel hidden; nothing to copy." if is_copy
				else "Objective panel hidden; nothing to export."
		)
	return _t(
		"base.ui.campaign.copy_unavailable" if is_copy else "base.ui.campaign.export_unavailable",
		"Objective data unavailable; nothing to copy." if is_copy
			else "Objective data unavailable; nothing to export."
	)


func export_columns() -> Array:
	return [
		_t("base.ui.campaign.export.column.order", "Order"),
		_t("base.ui.campaign.export.column.id", "ID"),
		_t("base.ui.campaign.export.column.title", "Title"),
		_t("base.ui.campaign.export.column.state", "State"),
		_t("base.ui.campaign.export.column.current", "Current"),
		_t("base.ui.campaign.export.column.hint", "Hint"),
		_t("base.ui.campaign.export.column.progress", "Progress"),
		_t("base.ui.campaign.export.column.population", "Population"),
		_t("base.ui.campaign.export.column.founded", "Founded"),
		_t("base.ui.campaign.export.column.free_play", "Free play"),
		_t("base.ui.campaign.export.column.finale", "Finale"),
		_t("base.ui.campaign.export.column.missing", "Missing"),
		_t("base.ui.campaign.export.column.reason", "Reason"),
	]


func _as_count(value) -> int:
	if value is bool:
		return -1
	if value is int:
		return int(value) if int(value) >= 0 else -1
	if value is float:
		var number := float(value)
		if not is_finite(number) or number < 0.0 \
				or not is_equal_approx(number, roundf(number)):
			return -1
		return int(roundf(number))
	return -1


func _valid_bool(value) -> int:
	if value is bool:
		return 1 if bool(value) else 0
	return -1


func _fmt_int(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _export_step_title(step_id: String) -> String:
	var fallback := step_id.replace("_", " ").capitalize()
	var locale := "en"
	if _i18n != null:
		locale = _i18n.locale()
	var key := "base.content.tutorial.%s" % step_id
	var text := ContentI18n.display(key, locale)
	if text == key or text.strip_edges().is_empty():
		return fallback
	return text


func _export_hint(step_id: String) -> Dictionary:
	var fallback := str(STEP_HINTS.get(step_id, ""))
	var text := _t("base.ui.campaign.hint.%s" % step_id, fallback)
	if text.begins_with("!"):
		text = fallback
	text = text.strip_edges()
	return {"ok": not text.is_empty(), "value": text if not text.is_empty() else NOT_AVAILABLE}


func _export_progress() -> Dictionary:
	var completed := _as_count(_last_tutorial.get("completed", null))
	var total := _as_count(_last_tutorial.get("total", null))
	if completed < 0 or total <= 0 or completed > total:
		return {"ok": false, "value": NOT_AVAILABLE}
	var text := _t("base.ui.campaign.progress", "{completed}/{total}", {
		"completed": _fmt_int(completed),
		"total": _fmt_int(total),
	})
	return {"ok": true, "value": text}


func _export_population() -> Dictionary:
	if _last_population < 0:
		return {"ok": false, "value": NOT_AVAILABLE}
	return {"ok": true, "value": _fmt_int(_last_population)}


func _push_reason(reasons: PackedStringArray, text: String) -> void:
	if not text.is_empty() and not reasons.has(text):
		reasons.append(text)


## Every modeled objective row in fixed STEPS order, independent of focus,
## visibility, reveal animation, UI width, or completed/replayed state. Absent
## or invalid model fields render `—` with an explicit localized Missing reason.
func export_rows() -> Array:
	var rows: Array = []
	if not _export_model_ready():
		return rows
	var yes_text := _t("base.ui.campaign.export.yes", "Yes")
	var no_text := _t("base.ui.campaign.export.no", "No")
	var done_text := _t("base.ui.campaign.export.state.done", "Done")
	var next_text := _t("base.ui.campaign.export.state.next", "Next")
	var pending_text := _t("base.ui.campaign.export.state.pending", "Pending")
	var complete_state := _valid_bool(_last_tutorial.get("complete", null))
	var current_raw = _last_tutorial.get("current", null)
	var current_is_string := current_raw is String
	var current_id := str(current_raw) if current_is_string else ""
	var current_valid := current_is_string \
		and (complete_state == 1 or not current_id.is_empty())
	var steps_value = _last_tutorial.get("steps", null)
	var steps: Array = steps_value if steps_value is Array else []
	var progress := _export_progress()
	var population := _export_population()

	for index in STEPS.size():
		var step_id: String = STEPS[index]
		var reasons := PackedStringArray()
		var entry: Dictionary = {}
		var found := false
		for raw in steps:
			if raw is Dictionary and str((raw as Dictionary).get("id", "")) == step_id:
				entry = raw
				found = true
				break
		var done_state := _valid_bool(entry.get("done", null)) if found else -1
		var state_ok := done_state >= 0 and complete_state >= 0 and current_valid
		var current_ok := complete_state >= 0 and current_valid
		var title_text := _export_step_title(step_id)
		var title_ok := not title_text.strip_edges().is_empty()
		if not title_ok:
			title_text = NOT_AVAILABLE
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.title", "Step title unavailable."))
		var hint := _export_hint(step_id)
		var hint_text := str(hint.get("value", NOT_AVAILABLE))
		if not bool(hint.get("ok", false)):
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.hint", "Step hint unavailable."))

		var state_text := NOT_AVAILABLE
		if state_ok:
			if done_state == 1:
				state_text = done_text
			elif complete_state == 0 and step_id == current_id:
				state_text = next_text
			else:
				state_text = pending_text
		else:
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.state", "Step state unavailable."))

		var current_text := NOT_AVAILABLE
		if current_ok:
			current_text = yes_text if complete_state == 0 and step_id == current_id else no_text
		else:
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.current", "Current step unavailable."))

		var progress_text := str(progress.get("value", NOT_AVAILABLE))
		if not bool(progress.get("ok", false)):
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.progress", "Progress unavailable."))

		var population_text := str(population.get("value", NOT_AVAILABLE))
		if not bool(population.get("ok", false)):
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.population", "Population unavailable."))

		var founded_text := NOT_AVAILABLE
		if complete_state < 0:
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.complete", "Completion state unavailable."))
		elif not bool(population.get("ok", false)):
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.founded", "Founded state unavailable."))
		else:
			founded_text = yes_text if complete_state == 1 \
				and _last_population >= FOUNDED_POPULATION else no_text

		var free_play_text := NOT_AVAILABLE
		if complete_state < 0:
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.free_play", "Free play state unavailable."))
		else:
			free_play_text = yes_text if complete_state == 1 else no_text

		var finale_text := NOT_AVAILABLE
		if complete_state < 0:
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.finale", "Finale unavailable."))
		elif complete_state == 1:
			finale_text = _t("base.ui.campaign.complete", "Settlement founded")
		elif current_valid and current_id != "":
			finale_text = _t("base.ui.campaign.next", "Next: {title}", {
				"title": _export_step_title(current_id),
			})
		else:
			_push_reason(reasons, _t(
				"base.ui.campaign.missing.finale", "Finale unavailable."))

		var missing_flag := no_text if reasons.is_empty() else yes_text
		var reason_text := " ".join(reasons)
		rows.append([
			str(index + 1),
			step_id,
			title_text,
			state_text,
			current_text,
			hint_text,
			progress_text,
			population_text,
			founded_text,
			free_play_text,
			finale_text,
			missing_flag,
			reason_text,
		])
	return rows


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes using
## standard double-quote escaping so column shape survives round trips.
func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func _summary_single_line(text: String) -> String:
	return text.replace("\t", " ").replace("\r", " ").replace("\n", " ")


func export_text() -> String:
	if not _export_model_ready():
		return ""
	var rows := export_rows()
	var title_text := _summary_single_line(
		_t("base.ui.campaign.title", "First Settlement"))
	var progress := _export_progress()
	var population := _export_population()
	var summary := _t(
		"base.ui.campaign.export.summary",
		"{title} — {steps} steps · {progress} · population {population}",
		{
			"title": title_text,
			"steps": _fmt_int(STEPS.size()),
			"progress": str(progress.get("value", NOT_AVAILABLE)),
			"population": str(population.get("value", NOT_AVAILABLE)),
		}
	)
	var yes_text := _t("base.ui.campaign.export.yes", "Yes")
	var missing_count := 0
	for raw in rows:
		var cells: Array = raw if raw is Array else []
		if cells.size() >= 12 and str(cells[11]) == yes_text:
			missing_count += 1
	var counts := _t(
		"base.ui.campaign.export.counts",
		"Rows: {rows} · Missing: {missing}",
		{
			"rows": _fmt_int(rows.size()),
			"missing": _fmt_int(missing_count),
		}
	)
	var lines: PackedStringArray = PackedStringArray()
	lines.append("# " + _summary_single_line(summary))
	lines.append("# " + _summary_single_line(counts))
	var table := format_tsv(export_columns(), rows)
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _export_model_ready():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
	_last_clipboard_text = text
	if _clipboard_writer.is_valid():
		var result = _clipboard_writer.call(text)
		if result is Dictionary:
			var data: Dictionary = result
			return {
				"clipboard": bool(data.get("clipboard", false)),
				"written": bool(data.get("written", false)),
				"reason": str(data.get("reason", "")),
			}
		if result is bool:
			var written := bool(result)
			return {
				"clipboard": written,
				"written": written,
				"reason": "" if written else "refused",
			}
		return {"clipboard": false, "written": false, "reason": "refused"}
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


## Copy the full modeled objective table as deterministic localized TSV.
## Headless reports the unavailable clipboard honestly and still records text.
func copy_campaign_objectives() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"reason": "",
	}
	var refusal := _export_refusal()
	if not refusal.is_empty():
		var status := str(refusal.get("status", "unavailable"))
		var reason := str(refusal.get("reason", "unavailable"))
		result["status"] = status
		result["reason"] = reason
		_last_copy_result = result.duplicate(true)
		var missing_msg := _refusal_message(status, reason, "copy")
		_set_status(missing_msg)
		_announce(missing_msg, "copy")
		return result
	var text := export_text()
	var rows := export_rows().size()
	result["ok"] = true
	result["rows"] = rows
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	_last_copy_result = result.duplicate(true)
	var msg: String
	if str(result["status"]) == "copied":
		msg = _t(
			"base.ui.campaign.copied",
			"Copied {rows} objective rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.campaign.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} objective rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled objective table as deterministic localized TSV.
## Writes through a `.tmp` sibling plus rename so a partial file never appears
## under the final name. Refusals leave existing files untouched.
func export_campaign_objectives(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	var refusal := _export_refusal()
	if not refusal.is_empty():
		var status := str(refusal.get("status", "unavailable"))
		var reason := str(refusal.get("reason", "unavailable"))
		result["status"] = status
		result["error"] = reason
		_last_export_result = result.duplicate(true)
		var missing_msg := _refusal_message(status, reason, "export")
		_set_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result.duplicate(true)
		var large_msg := _t(
			"base.ui.campaign.export_too_large",
			"Objective data too large to export."
		)
		_set_status(large_msg)
		_announce(large_msg, "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/"):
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
		var failed_msg := _t(
			"base.ui.campaign.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_set_status(failed_msg)
		_announce(failed_msg, "export")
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
	var msg := _t(
		"base.ui.campaign.exported",
		"Exported {rows} objective rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _set_status(text: String) -> void:
	_status_text = _bounded_status(text)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		var label := _status_text if not _status_text.is_empty() \
			else _t("base.ui.campaign.status", "Objective status")
		_status.accessibility_name = _bounded_action_name(label)
		_status.accessibility_description = _bounded_action_desc(label)


func _announce(text: String, kind: String) -> void:
	var message := _bounded_live(text)
	if _live != null:
		_live.accessibility_live = A11Y_LIVE_POLITE
		_live.text = message
		_live.accessibility_name = _bounded_action_name(message)
		_live.accessibility_description = _bounded_action_desc(message)
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _bounded_status(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > STATUS_MAX:
		return trimmed.substr(0, STATUS_MAX).strip_edges()
	return trimmed


func _bounded_live(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > LIVE_MAX:
		return trimmed.substr(0, LIVE_MAX).strip_edges()
	return trimmed


func _bounded_action_name(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > ACTION_A11Y_NAME_MAX:
		return trimmed.substr(0, ACTION_A11Y_NAME_MAX).strip_edges()
	return trimmed


func _bounded_action_desc(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > ACTION_A11Y_DESC_MAX:
		return trimmed.substr(0, ACTION_A11Y_DESC_MAX).strip_edges()
	return trimmed


func _refresh_labels() -> void:
	for index in STEPS.size():
		_rows[index].text = _step_title(STEPS[index])
	if _i18n != null:
		_population.text = _t("base.ui.campaign.population", "Population {population}", {"population": "0"})


## Render the highlighted step's instruction. Presentation only: the text is
## a localized mirror of `TutorialStep::hint()` and never changes game state.
func _update_step_hint(step_id: String, complete: bool) -> void:
	if _step_hint == null:
		return
	var show := (not complete) and step_id != ""
	var text := ""
	if show:
		text = _t("base.ui.campaign.hint.%s" % step_id, str(STEP_HINTS.get(step_id, "")))
		if text.begins_with("!"):
			# Missing table entry: keep the readable English instruction.
			text = str(STEP_HINTS.get(step_id, ""))
	_step_hint.text = text
	_step_hint.visible = show
	if show:
		_step_hint.accessibility_description = _bounded(text, A11Y_DESCRIPTION_LIMIT)
	else:
		_step_hint.accessibility_description = ""


func _bounded(text: String, limit: int) -> String:
	if limit <= 0 or text.length() <= limit:
		return text
	return text.substr(0, limit - 1) + "…"

func _step_title(step_id: String) -> String:
	var fallback := step_id.replace("_", " ").capitalize()
	var locale := "en"
	if _i18n != null:
		locale = _i18n.locale()
	var text := ContentI18n.display("base.content.tutorial.%s" % step_id, locale)
	return fallback if text == "base.content.tutorial.%s" % step_id or text.strip_edges().is_empty() else text


func _row_state_prefix(done: bool, is_current: bool) -> String:
	if done:
		return _t("base.ui.campaign.a11y.done", "Done: ")
	if is_current:
		return _t("base.ui.campaign.a11y.next", "Next: ")
	return _t("base.ui.campaign.a11y.pending", "Pending: ")

func _update_accessibility(summary: Dictionary) -> void:
	var complete: bool = bool(summary["complete"])
	var progress := _t("base.ui.campaign.progress", "{completed}/{total}", {
		"completed": str(summary["completed"]),
		"total": str(summary["total"]),
	})
	var text := _t("base.ui.campaign.title", "First Settlement") + ": " + progress
	if complete:
		text += ". " + _t("base.ui.campaign.complete", "Settlement founded")
	else:
		text += ". " + _t("base.ui.campaign.next", "Next: {title}", {"title": _step_title(str(summary["current"]))})
	text += ". " + _t("base.ui.campaign.population", "Population {population}", {
		"population": _i18n.format_int(int(summary["population"])) if _i18n != null else str(summary["population"]),
	})
	text += ". " + (
		_t("base.ui.campaign.a11y.founded", "Founded")
		if bool(summary["founded"])
		else _t("base.ui.campaign.a11y.not_founded", "Not founded")
	)
	if text.length() > A11Y_DESCRIPTION_LIMIT:
		text = text.substr(0, A11Y_DESCRIPTION_LIMIT - 1) + "…"
	if text == _last_a11y_text:
		return
	_last_a11y_text = text
	accessibility_description = text


func a11y_name_text() -> String:
	return accessibility_name


func a11y_last_text() -> String:
	return _last_a11y_text

func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n != null:
		return _i18n.t(key, values)
	return fallback.format(values)
