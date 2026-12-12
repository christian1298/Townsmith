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

## A short reveal when the panel comes back after the tutorial is replayed
## (`Shift+K` twice). `UiMotion.duration()` clamps it and makes it instant
## under Reduced motion, so the panel appears in one frame with alpha 1.0.
const OPEN_SECONDS := 0.12
const OPEN_OFFSET := Vector2(0.0, -12.0)

const STEPS := ["lumber_camp", "farm", "well", "house", "school"]
const FOUNDED_POPULATION := CampaignBalance.FOUNDED_POPULATION
const A11Y_DESCRIPTION_LIMIT := 160
const A11Y_NAME_LIMIT := 80
const PANEL_WIDTH := 360.0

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
var _last_a11y_text := ""
var _open_tween: Tween = null

func _init() -> void:
	custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	accessibility_live = 1

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.88)
	style.border_color = Color(0.98, 0.78, 0.25, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(12)
	add_theme_stylebox_override("panel", style)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	add_child(box)

	_title = Label.new()
	_title.text = "First Settlement"
	_title.add_theme_font_size_override("font_size", 18)
	_title.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	box.add_child(_title)

	_progress = Label.new()
	_progress.add_theme_font_size_override("font_size", 13)
	_progress.add_theme_color_override("font_color", Color(0.7, 0.76, 0.85))
	_progress.accessibility_name = "Step progress"
	box.add_child(_progress)

	for step in STEPS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var mark := Label.new()
		mark.custom_minimum_size = Vector2(18.0, 0.0)
		mark.text = "•"
		row.add_child(mark)
		var text := Label.new()
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(text)
		box.add_child(row)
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
	_step_hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
	_step_hint.add_theme_font_size_override("font_size", 13)
	_step_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_step_hint.focus_mode = Control.FOCUS_NONE
	_step_hint.visible = false
	box.add_child(_step_hint)

	_population = Label.new()
	_population.add_theme_color_override("font_color", Color(0.7, 0.76, 0.85))
	box.add_child(_population)

	# Persistent free-play guidance after the tutorial completes. The world
	# scene owns when it shows (hidden for modals and the pause overlay); the
	# panel only renders the localized line.
	_hint = Label.new()
	_hint.name = "FreePlayHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_color_override("font_color", Color(0.7, 0.9, 1.0))
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.visible = false
	box.add_child(_hint)

	accessibility_name = "First Settlement"

func configure(i18n) -> void:
	_i18n = i18n
	_title.text = _t("base.ui.campaign.title", "First Settlement")
	accessibility_name = _t("base.ui.campaign.a11y.name", "First Settlement objectives")
	if _step_hint != null:
		_step_hint.accessibility_name = _bounded(
			_t("base.ui.campaign.a11y.step_hint", "Current step instruction"),
			A11Y_NAME_LIMIT
		)
	_refresh_labels()


## Show the panel with a short slide/fade. Reduced motion shows it in the same
## frame (alpha 1.0, no Tween). The panel has no keyboard focus by design, so
## callers never wait for the transition to hand focus back.
func reveal() -> void:
	visible = true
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

## Render a `core.tutorial_state(seed)` result plus the current population.
## Returns the derived summary the caller can log or assert on.
func refresh(tutorial: Dictionary, population: int) -> Dictionary:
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
		_rows[index].add_theme_color_override(
			"font_color",
			Color(0.6, 0.95, 0.65) if done else (Color(1.0, 0.88, 0.45) if is_current else Color(0.75, 0.8, 0.88))
		)
		_rows[index].accessibility_name = _row_state_prefix(done, is_current) + title

	var founded := complete and population >= FOUNDED_POPULATION
	if complete:
		_footer.text = _t("base.ui.campaign.complete", "Settlement founded")
		_footer.add_theme_color_override("font_color", Color(0.6, 0.95, 0.65))
	else:
		var next_title := _step_title(current_id) if current_id != "" else ""
		_footer.text = _t("base.ui.campaign.next", "Next: {title}", {"title": next_title})
		_footer.add_theme_color_override("font_color", Color(1.0, 0.88, 0.45))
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
