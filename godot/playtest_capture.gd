extends Control

## Standalone observer form for the Q-101 30-minute playtest.
##
## This scene is deliberately independent of the world scene: it only times the
## route from `docs/66 - Playtest Kit.md`, records the observer's fields, and
## exports a structured JSON report. It does not launch, automate, or score the
## playtest, and it reads no game state or extension APIs.
##
## Run:
##   godot --path godot res://playtest_capture.tscn
##   godot --path godot res://playtest_capture.tscn -- --output /tmp/q101.json
##
## Headless structural smoke (no display, no human input):
##   godot --headless --path godot res://playtest_capture.tscn -- --smoke \
##       --output /tmp/q101_capture.json
##
## Keyboard: F5 start/pause, F6 next stage, F7 export, F8 copy summary,
## F11 mark the current stage stuck and focus its note.
##
## F11 is used for the live friction marker because F8 is not free in the world
## scene (`world_placement.gd` binds F8 to the construction clock) and is the
## copy-summary key here; F11 is unbound in both scenes.
##
## Export policy: a partial report is always writable. An empty tester name or
## zero completed stages adds a validation warning and sets `status` to
## `partial`; it never blocks the write. Only I/O or schema failures fail.

const SUITE := "q101_playtest_capture"
const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const UiFocus = preload("res://ui_focus.gd")
const DEFAULT_LOCALE := "en"
const SCHEMA_VERSION := 1
const ROUTE_ID := "q101"
const ROUTE_TOTAL_MINUTES := 30
const DEFAULT_PROFILE := "q101"
const M0_ROUTE_ID := "m0"
const M0_ROUTE_TOTAL_MINUTES := 40
const DEFAULT_OUTPUT_PREFIX := "user://q101_playtest_"
const ISSUE_ROWS := 3

const STAGES := [
	{"id": "orient", "label": "Orient", "start_min": 0, "end_min": 3},
	{"id": "starter_build", "label": "Starter build", "start_min": 3, "end_min": 8},
	{"id": "house", "label": "House", "start_min": 8, "end_min": 13},
	{"id": "industry", "label": "Industry", "start_min": 13, "end_min": 19},
	{"id": "utility", "label": "Utility", "start_min": 19, "end_min": 22},
	{"id": "service", "label": "Service", "start_min": 22, "end_min": 25},
	{"id": "save_load", "label": "Save/load", "start_min": 25, "end_min": 29},
	{"id": "ratings", "label": "Ratings", "start_min": 29, "end_min": 30},
]

## M0 "First Settlement" route from docs/94 - Vertical Slice M0.md §5 (M0.6).
## It is opt-in with `--profile m0`; the default Q-101 route above is unchanged.
const M0_STAGES := [
	{"id": "orient", "label": "Orient", "start_min": 0, "end_min": 3},
	{"id": "lumber_camp", "label": "Lumber camp", "start_min": 3, "end_min": 8},
	{"id": "farm", "label": "Farm", "start_min": 8, "end_min": 14},
	{"id": "road", "label": "Road", "start_min": 14, "end_min": 18},
	{"id": "house", "label": "House", "start_min": 18, "end_min": 24},
	{"id": "move_in", "label": "Move in", "start_min": 24, "end_min": 30},
	{"id": "free_play", "label": "Free play", "start_min": 30, "end_min": 35},
	{"id": "ratings", "label": "Ratings", "start_min": 35, "end_min": 40},
]

const EXPERIENCE_OPTIONS := [
	{"id": "", "label": "Not recorded"},
	{"id": "none", "label": "None"},
	{"id": "some", "label": "Some (played before)"},
	{"id": "team_member", "label": "Team member"},
]

const AREA_OPTIONS := [
	{"id": "", "label": "Not recorded"},
	{"id": "orient", "label": "Orient"},
	{"id": "starter_build", "label": "Starter build"},
	{"id": "house", "label": "House"},
	{"id": "industry", "label": "Industry"},
	{"id": "utility", "label": "Utility"},
	{"id": "service", "label": "Service"},
	{"id": "save_load", "label": "Save/load"},
	{"id": "ratings", "label": "Ratings"},
	{"id": "other", "label": "Other"},
]

const M0_AREA_OPTIONS := [
	{"id": "", "label": "Not recorded"},
	{"id": "orient", "label": "Orient"},
	{"id": "lumber_camp", "label": "Lumber camp"},
	{"id": "farm", "label": "Farm"},
	{"id": "road", "label": "Road"},
	{"id": "house", "label": "House"},
	{"id": "move_in", "label": "Move in"},
	{"id": "free_play", "label": "Free play"},
	{"id": "ratings", "label": "Ratings"},
	{"id": "other", "label": "Other"},
]

const SEVERITY_OPTIONS := [
	{"id": "low", "label": "Low"},
	{"id": "medium", "label": "Medium"},
	{"id": "high", "label": "High"},
]

## Per-stage friction, one value per route stage and default `ok`. The ids are
## stable report values (`smooth`, `ok`, `stuck`); only the control labels are
## localized (EN/DE), so the exported payload never depends on the UI locale.
const FRICTION_OPTIONS := [
	{"id": "smooth", "en": "Smooth", "de": "Flüssig"},
	{"id": "ok", "en": "OK", "de": "OK"},
	{"id": "stuck", "en": "Stuck", "de": "Festgefahren"},
]
const FRICTION_DEFAULT := "ok"
## A stage note is one line, trimmed, and never longer than this in the report.
const STAGE_NOTE_MAX := 160

## Observer-tallied help use for the help the tester actually needed. The form
## reads no game state, so the observer presses +1 when the tester is shown a
## hint, opens the controls overlay (`?` / F12), or switches save slot. Each
## counter keeps the capture clock time of its first occurrence.
const HELP_COUNTERS := [
	{"id": "hints_shown", "en": "Hints shown", "de": "Hinweise gezeigt"},
	{"id": "help_opened", "en": "Help opened", "de": "Hilfe geöffnet"},
	{"id": "slot_switches", "en": "Slot switches", "de": "Spielstandwechsel"},
]
## The live marker note is a stable report value, not a localized label.
const LIVE_MARKER_NOTE := "live marker"

const REQUIRED_EXPORT_FIELDS := [
	"schema",
	"suite",
	"profile",
	"route_id",
	"status",
	"captured_at",
	"route",
	"tester",
	"timer",
	"stages_completed",
	"stages_total",
	"stages",
	"friction",
	"friction_marks",
	"help_use",
	"time_to_first_placement_s",
	"completion_s",
	"issues",
	"notes",
	"validation",
]

var smoke_mode := false
var output_path := ""
var profile := DEFAULT_PROFILE
var route_id := ROUTE_ID
var route_total_minutes := ROUTE_TOTAL_MINUTES
var _stages: Array = STAGES
var locale := "en"
var _i18n
var _ltr_controls: Array = []
var _mark_button: Button

var _started := false
var _running := false
var _elapsed_s := 0.0
var _current_stage := 0
var _stage_complete: Array[bool] = []
var _stage_completed_at: Array[float] = []
var _friction_value: Array[String] = []
var _friction_at: Array[float] = []
## Append-only live markers: one entry per `F11` / **Mark friction** press, each
## with the same `stage,value,at_s,note` keys as the per-stage `friction` list.
var _friction_marks: Array = []
var _help_count := {}
var _help_first_at := {}

var _stage_checks: Array[CheckBox] = []
var _friction_select: Array[OptionButton] = []
var _stage_note: Array[LineEdit] = []
var _help_labels: Array[Label] = []
var _mark_count_label: Label
var _issue_area: Array[OptionButton] = []
var _issue_severity: Array[OptionButton] = []
var _issue_description: Array[LineEdit] = []
var _issue_repro: Array[CheckBox] = []

var _tester_name: LineEdit
var _experience_select: OptionButton
var _tester_build: LineEdit
var _tester_seed: LineEdit
var _tester_hardware: LineEdit
var _tester_display: LineEdit
var _tester_fps_notes: LineEdit
var _notes: TextEdit

var _timer_label: Label
var _timer_state_label: Label
var _start_button: Button
var _status_label: Label
var _validation_label: Label
var _title_label: Label
var _subtitle_box: VBoxContainer
var _columns: HBoxContainer
var _route_scroll: ScrollContainer
var _capture_scroll: ScrollContainer
var _route_panel: PanelContainer
var _capture_panel: PanelContainer
var _footer_row: HBoxContainer
var _export_button: Button
var _copy_button: Button
var _stage_rows: Array = []
var _issue_panels: Array = []


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	smoke_mode = args.has("--smoke")
	output_path = _arg(args, "--output", "")
	_apply_profile(_arg(args, "--profile", DEFAULT_PROFILE))
	_i18n = WorldI18n.new(DEFAULT_LOCALE)
	_apply_locale(_arg(args, "--locale", ""))

	for _spec in _stages:
		_stage_complete.append(false)
		_stage_completed_at.append(-1.0)
		_friction_value.append(FRICTION_DEFAULT)
		_friction_at.append(-1.0)
	for counter_value in HELP_COUNTERS:
		var help_id := str((counter_value as Dictionary)["id"])
		_help_count[help_id] = 0
		_help_first_at[help_id] = -1.0

	_build_ui()
	_refresh_timer()
	_refresh_validation()
	_apply_direction()
	if not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)

	if smoke_mode:
		set_process(false)
		if profile == "m0":
			_run_smoke_m0()
		else:
			_run_smoke()
		return
	set_process(true)


func _process(delta: float) -> void:
	if smoke_mode or not _running:
		return
	_advance_clock(delta)
	_refresh_timer()


func _input(event: InputEvent) -> void:
	if smoke_mode:
		return
	if UiFocus.has_text_input_focus(self):
		return
	if not event is InputEventKey:
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return
	var code := key_event.keycode
	if code == 0:
		code = key_event.physical_keycode
	match code:
		KEY_F5:
			_on_start_pause()
		KEY_F6:
			_advance_stage()
		KEY_F7:
			_on_export_pressed()
		KEY_F8:
			_on_copy_pressed()
		KEY_F11:
			_mark_friction_live()
		_:
			return
	get_viewport().set_input_as_handled()


func _arg(args: PackedStringArray, name: String, fallback: String) -> String:
	var index := args.find(name)
	if index >= 0 and index + 1 < args.size():
		return args[index + 1]
	return fallback


func _apply_profile(value: String) -> void:
	if value == "m0":
		profile = "m0"
		route_id = M0_ROUTE_ID
		route_total_minutes = M0_ROUTE_TOTAL_MINUTES
		_stages = M0_STAGES
		return
	if value != DEFAULT_PROFILE and not value.is_empty():
		push_error("Unknown playtest capture profile '%s'; using %s." % [value, DEFAULT_PROFILE])
	profile = DEFAULT_PROFILE
	route_id = ROUTE_ID
	route_total_minutes = ROUTE_TOTAL_MINUTES
	_stages = STAGES


## Friction labels, chrome, and direction resolve through `WorldI18n`. The
## report always stores the stable `smooth`/`ok`/`stuck` ids and English data.
func _apply_locale(value: String) -> void:
	var requested := value.strip_edges().to_lower()
	if requested.is_empty():
		requested = OS.get_locale_language()
	if _i18n == null:
		_i18n = WorldI18n.new(DEFAULT_LOCALE)
	_i18n.set_locale(requested)
	locale = _i18n.locale()


func _t(key: String, params = []) -> String:
	if _i18n == null:
		return key
	return _i18n.t(key, params)


## Active layout direction ("ltr"/"rtl") for observer form mirroring (docs/16 §11c).
func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(_i18n.direction())


## Mirror/unmirror the full-rect observer form. Columns, panels, rows,
## checkboxes, dropdowns, buttons, and the footer inherit RTL; inputs, timer
## digits, notes, values, and popups stay LTR-readable.
func apply_direction(direction: String) -> void:
	var normalized := UiDirection.normalize(direction)
	UiDirection.apply_root(self, normalized)
	for select in _all_option_buttons():
		UiDirection.apply_window(select.get_popup(), normalized)
	_apply_value_direction()


func _apply_direction() -> void:
	if _i18n != null:
		apply_direction(ui_direction())


func _on_locale_changed(_locale: String) -> void:
	locale = _i18n.locale() if _i18n != null else DEFAULT_LOCALE
	if _timer_label != null:
		_refresh_locale_ui()
	_apply_direction()


func _apply_value_direction() -> void:
	for control in _ltr_controls:
		if control != null and is_instance_valid(control) and control is Control:
			UiDirection.apply_ltr_value(control as Control)


func _ltr(control):
	if control is Control:
		if not _ltr_controls.has(control):
			_ltr_controls.append(control)
		UiDirection.apply_ltr_value(control as Control)
	return control


func _all_option_buttons() -> Array:
	var selects: Array = []
	for select in _friction_select:
		selects.append(select)
	for select in _issue_area:
		selects.append(select)
	for select in _issue_severity:
		selects.append(select)
	if _experience_select != null:
		selects.append(_experience_select)
	return selects


func _set_i18n(control, key: String, params = [], prop: String = "text"):
	if control == null:
		return control
	control.set_meta("i18n_key", key)
	control.set_meta("i18n_params", params)
	control.set_meta("i18n_prop", prop)
	_refresh_i18n_control(control)
	return control


func _refresh_i18n_control(control) -> void:
	if control == null or not is_instance_valid(control) or not control.has_meta("i18n_key"):
		return
	var key := str(control.get_meta("i18n_key"))
	var params = control.get_meta("i18n_params")
	var text := _t(key, params)
	match str(control.get_meta("i18n_prop", "text")):
		"placeholder_text":
			control.placeholder_text = text
		"tooltip_text":
			control.tooltip_text = text
		"accessibility_name":
			control.accessibility_name = text
		_:
			control.text = text


func _refresh_i18n_tree(node: Node) -> void:
	if node is Control:
		_refresh_i18n_control(node)
	for child in node.get_children():
		_refresh_i18n_tree(child)


func _refresh_locale_ui() -> void:
	_refresh_i18n_tree(self)
	_refresh_option_items()
	for select in _friction_select:
		var tooltip := _friction_tooltip()
		select.tooltip_text = tooltip
		select.accessibility_name = tooltip
	if _mark_button != null:
		_mark_button.accessibility_name = _mark_tooltip()
		_mark_button.tooltip_text = _mark_tooltip()
	_refresh_timer()
	_refresh_mark_label()
	_refresh_validation()
	for counter_value in HELP_COUNTERS:
		_refresh_help_label(str((counter_value as Dictionary)["id"]))


func _friction_label(id: String) -> String:
	if _i18n != null and (locale == _i18n.locale() or _i18n.has_override_table()):
		return _i18n.t("base.ui.playtest_capture.friction_" + id)
	for option_value in FRICTION_OPTIONS:
		var option: Dictionary = option_value
		if str(option["id"]) == id:
			return str(option.get(locale, option.get("en", id)))
	return id


func _friction_ids() -> Array[String]:
	var ids: Array[String] = []
	for option_value in FRICTION_OPTIONS:
		ids.append(str((option_value as Dictionary)["id"]))
	return ids


func _route_title() -> String:
	if profile == "m0":
		return "M0 First Settlement 40-minute route"
	return "Q-101 30-minute vertical-slice route"


func _route_source() -> String:
	if profile == "m0":
		return "docs/94 - Vertical Slice M0.md"
	return "docs/66 - Playtest Kit.md"


func _area_options() -> Array:
	if profile == "m0":
		return M0_AREA_OPTIONS
	return AREA_OPTIONS


func _capture_title() -> String:
	if profile == "m0":
		return "M0 playtest capture"
	return "Q-101 playtest capture"


func _advance_clock(delta: float) -> void:
	if _running:
		_elapsed_s += delta


func _on_start_pause() -> void:
	if _running:
		_running = false
	elif _started:
		_running = true
	else:
		_started = true
		_running = true
	_refresh_timer()


func _on_reset_timer() -> void:
	_started = false
	_running = false
	_elapsed_s = 0.0
	_refresh_timer()


func _refresh_timer() -> void:
	if _timer_label != null:
		_timer_label.text = _format_time(_elapsed_s)
	if _timer_state_label != null:
		if _running:
			_set_i18n(_timer_state_label, "base.ui.playtest_capture.timer_running", [
				_completed_count(),
				_stages.size(),
			])
			_timer_state_label.add_theme_color_override("font_color", Color(0.42, 0.78, 0.96))
		elif _started:
			_set_i18n(_timer_state_label, "base.ui.playtest_capture.timer_paused", [
				_completed_count(),
				_stages.size(),
			])
			_timer_state_label.add_theme_color_override("font_color", Color(0.96, 0.75, 0.30))
		else:
			_set_i18n(_timer_state_label, "base.ui.playtest_capture.timer_not_started")
			_timer_state_label.add_theme_color_override("font_color", Color(0.66, 0.71, 0.78))
	if _start_button != null:
		if _running:
			_set_i18n(_start_button, "base.ui.playtest_capture.pause")
		elif _started:
			_set_i18n(_start_button, "base.ui.playtest_capture.resume")
		else:
			_set_i18n(_start_button, "base.ui.playtest_capture.start")


func _format_time(seconds: float) -> String:
	var total := maxi(int(seconds), 0)
	return "%02d:%02d" % [total / 60, total % 60]


func _completed_count() -> int:
	var count := 0
	for complete in _stage_complete:
		if complete:
			count += 1
	return count


func _friction_count(id: String) -> int:
	var count := 0
	for value in _friction_value:
		if value == id:
			count += 1
	return count


func _stage_ids() -> Array[String]:
	var ids: Array[String] = []
	for spec_value in _stages:
		ids.append(str((spec_value as Dictionary)["id"]))
	return ids


## `hints_shown`, `help_opened`, and `slot_switches` with the capture clock time
## of each counter's first use (null when it never happened).
func _help_payload() -> Dictionary:
	var data := {}
	for counter_value in HELP_COUNTERS:
		var id := str((counter_value as Dictionary)["id"])
		data[id] = int(_help_count.get(id, 0))
		var first := float(_help_first_at.get(id, -1.0))
		data[id + "_first_at_s"] = snappedf(first, 0.001) if first >= 0.0 else null
	return data


func _on_stage_toggled(pressed: bool, index: int) -> void:
	if index < 0 or index >= _stage_complete.size():
		return
	_stage_complete[index] = pressed
	_stage_completed_at[index] = _elapsed_s if pressed else -1.0
	_refresh_timer()
	_refresh_validation()


func _on_friction_selected(selected: int, index: int) -> void:
	if index < 0 or index >= _friction_value.size():
		return
	var select: OptionButton = _friction_select[index]
	if selected < 0 or selected >= select.item_count:
		return
	_friction_value[index] = str(select.get_item_metadata(selected))
	_friction_at[index] = _elapsed_s


func _set_friction(index: int, value: String, at_s: float) -> void:
	if index < 0 or index >= _friction_value.size():
		return
	_friction_value[index] = value
	_friction_at[index] = at_s
	_select_by_metadata(_friction_select[index], value)


func _set_stage_note(index: int, text: String) -> void:
	if index < 0 or index >= _stage_note.size():
		return
	_stage_note[index].text = text.substr(0, STAGE_NOTE_MAX)


## Observer tally for the help the tester needed. `delta` is +1 for a use and
## -1 to correct a misclick; the first-use timestamp is cleared when a counter
## returns to zero so a corrected tally never keeps a stale time.
func _bump_help(id: String, delta: int) -> void:
	if not _help_count.has(id):
		return
	var next := maxi(int(_help_count[id]) + delta, 0)
	_help_count[id] = next
	if next == 0:
		_help_first_at[id] = -1.0
	elif float(_help_first_at[id]) < 0.0:
		_help_first_at[id] = snappedf(_elapsed_s, 0.001)
	_refresh_help_label(id)


func _refresh_help_label(id: String) -> void:
	var label := _help_label_for(id)
	if label == null:
		return
	var first := _t("base.ui.playtest_capture.help_not_yet")
	if float(_help_first_at.get(id, -1.0)) >= 0.0:
		first = _t("base.ui.playtest_capture.help_first", [
			_format_time(float(_help_first_at[id])),
		])
	label.text = _t("base.ui.playtest_capture.help_value", [
		int(_help_count.get(id, 0)),
		first,
	])
	label.add_theme_color_override(
		"font_color",
		Color(0.42, 0.78, 0.96) if int(_help_count.get(id, 0)) > 0 else Color(0.55, 0.60, 0.68)
	)


func _help_label_for(id: String) -> Label:
	for index in range(HELP_COUNTERS.size()):
		if str((HELP_COUNTERS[index] as Dictionary)["id"]) != id:
			continue
		if index < _help_labels.size():
			return _help_labels[index]
	return null


func _refresh_mark_label() -> void:
	if _mark_count_label == null:
		return
	var count := _friction_marks.size()
	_set_i18n(_mark_count_label, "base.ui.playtest_capture.live_marks", [count])
	_mark_count_label.add_theme_color_override(
		"font_color",
		Color(0.96, 0.75, 0.30) if count > 0 else Color(0.55, 0.60, 0.68)
	)


## `F11` / **Mark friction**: append one stuck entry for the stage being timed
## and set that stage's `friction` value too, so the per-stage summary shows the
## same moment without a second edit. The note field, when it is still empty,
## takes focus so the observer can type one line; the entry keeps the stable
## `live marker` note. Timestamps come from the capture clock, never wall time.
func _mark_friction_live() -> void:
	if _stages.is_empty():
		return
	var index := clampi(_current_stage, 0, _stages.size() - 1)
	var at := snappedf(_elapsed_s, 0.001)
	var stage := str((_stages[index] as Dictionary)["id"])
	_friction_marks.append({
		"stage": stage,
		"value": "stuck",
		"at_s": at,
		"note": LIVE_MARKER_NOTE,
	})
	_set_friction(index, "stuck", at)
	if index < _stage_note.size() and _stage_note[index].text.strip_edges().is_empty():
		if DisplayServer.get_name() != "headless":
			_stage_note[index].grab_focus()
	_refresh_mark_label()


## Timestamp of the first of `ids` that is complete, or null. Used for the
## M0 `time_to_first_placement_s` and `completion_s` evidence fields.
func _completed_at_of(ids: Array) -> Variant:
	for index in range(_stages.size()):
		if not ids.has(str((_stages[index] as Dictionary)["id"])):
			continue
		if _stage_complete[index]:
			return snappedf(_stage_completed_at[index], 0.001)
	return null


func _time_to_first_placement() -> Variant:
	return _completed_at_of(["lumber_camp"])


## The free-play stage timestamp when the profile has one and it is complete;
## otherwise the capture end. A Q-101 session has no free-play stage, so it
## always records the capture end.
func _completion_time() -> float:
	var free_play: Variant = _completed_at_of(["free_play"])
	if free_play != null:
		return float(free_play)
	return snappedf(_elapsed_s, 0.001)


func _advance_stage() -> void:
	if _current_stage >= _stages.size():
		return
	var check := _stage_checks[_current_stage]
	if not check.button_pressed:
		check.button_pressed = true
	_current_stage = mini(_current_stage + 1, _stages.size())
	_refresh_timer()
	_refresh_validation()


func _set_stage_complete(index: int, complete: bool) -> void:
	if index < 0 or index >= _stage_checks.size():
		return
	_stage_checks[index].button_pressed = complete
	if _stage_complete[index] != complete:
		_on_stage_toggled(complete, index)


func _on_field_changed(_text: String) -> void:
	_refresh_validation()


func _on_option_changed(_index: int) -> void:
	_refresh_validation()


func _on_notes_changed() -> void:
	_refresh_validation()


func _selected_id(select: OptionButton) -> String:
	if select == null or select.selected < 0:
		return ""
	return str(select.get_item_metadata(select.selected))


func _select_by_metadata(select: OptionButton, id: String) -> void:
	for index in range(select.item_count):
		if str(select.get_item_metadata(index)) == id:
			select.select(index)
			return


func _issue_values(row: int) -> Dictionary:
	return {
		"row": row + 1,
		"area": _selected_id(_issue_area[row]),
		"severity": _selected_id(_issue_severity[row]),
		"description": _issue_description[row].text.strip_edges(),
		"reproducible": _issue_repro[row].button_pressed,
	}


func _collect_issues() -> Array:
	var issues: Array = []
	for row in range(ISSUE_ROWS):
		var issue := _issue_values(row)
		if str(issue["description"]).is_empty():
			continue
		issues.append(issue)
	return issues


func _warnings_for(tester_name: String, completed: int) -> Array[String]:
	var warnings: Array[String] = []
	if tester_name.strip_edges().is_empty():
		warnings.append("tester_name_missing")
	if completed == 0:
		warnings.append("no_completed_stage")
	return warnings


func _join_warnings(warnings: Array[String]) -> String:
	var parts := PackedStringArray()
	for warning in warnings:
		parts.append(warning)
	return ", ".join(parts)


func _refresh_validation() -> void:
	if _validation_label == null or _tester_name == null:
		return
	var warnings := _warnings_for(_tester_name.text, _completed_count())
	if warnings.is_empty():
		_set_i18n(_validation_label, "base.ui.playtest_capture.validation_complete")
		_validation_label.add_theme_color_override("font_color", Color(0.36, 0.86, 0.55))
	else:
		_set_i18n(_validation_label, "base.ui.playtest_capture.validation_partial", [
			_join_warnings(warnings),
		])
		_validation_label.add_theme_color_override("font_color", Color(0.96, 0.75, 0.30))


func _build_payload() -> Dictionary:
	var completed := _completed_count()
	var issues := _collect_issues()
	var warnings := _warnings_for(_tester_name.text, completed)
	var complete := warnings.is_empty()
	var stages: Array = []
	for index in range(_stages.size()):
		var spec: Dictionary = _stages[index]
		stages.append({
			"index": index + 1,
			"id": str(spec["id"]),
			"label": str(spec["label"]),
			"target_start_min": int(spec["start_min"]),
			"target_end_min": int(spec["end_min"]),
			"complete": _stage_complete[index],
			"completed_at_s": snappedf(_stage_completed_at[index], 0.001) if _stage_complete[index] else null,
		})
	var friction: Array = []
	for index in range(_stages.size()):
		var note := ""
		if index < _stage_note.size():
			note = _stage_note[index].text.strip_edges().substr(0, STAGE_NOTE_MAX)
		friction.append({
			"stage": str((_stages[index] as Dictionary)["id"]),
			"value": _friction_value[index],
			"at_s": snappedf(_friction_at[index], 0.001) if _friction_at[index] >= 0.0 else null,
			"note": note,
		})
	return {
		"schema": SCHEMA_VERSION,
		"suite": SUITE,
		"profile": profile,
		"route_id": route_id,
		"generated_by": "playtest_capture",
		"status": "ok" if complete else "partial",
		# The only wall-clock value in the payload. The smoke compares two runs
		# after removing this field; everything else must be deterministic.
		"captured_at": _utc_now(),
		"smoke": smoke_mode,
		"engine_version": str(Engine.get_version_info().get("string", "")),
		"route": {
			"id": route_id,
			"title": _route_title(),
			"source": _route_source(),
			"total_minutes": route_total_minutes,
			"stages_total": _stages.size(),
		},
		"tester": {
			"name": _tester_name.text.strip_edges(),
			"experience": _selected_id(_experience_select),
			"build": _tester_build.text.strip_edges(),
			"seed": _tester_seed.text.strip_edges(),
			"hardware": _tester_hardware.text.strip_edges(),
			"display": _tester_display.text.strip_edges(),
			"fps_notes": _tester_fps_notes.text.strip_edges(),
		},
		"timer": {
			"started": _started,
			"running": _running,
			"elapsed_s": snappedf(_elapsed_s, 0.001),
			"route_minutes": route_total_minutes,
		},
		"stages_completed": completed,
		"stages_total": _stages.size(),
		"stages": stages,
		"friction": friction,
		"friction_marks": _friction_marks.duplicate(true),
		"help_use": _help_payload(),
		"time_to_first_placement_s": _time_to_first_placement(),
		"completion_s": _completion_time(),
		"issues": issues,
		"notes": _notes.text.strip_edges(),
		"validation": {
			"complete": complete,
			"warnings": warnings,
			"policy": "partial reports are written; an empty tester name or zero completed stages warns only",
		},
		"limits": "Observer tool only. It times and records the %s route; it does not automate play, score usability, or replace human findings." % _route_display_name(),
	}


func _route_display_name() -> String:
	if profile == "m0":
		return "M0"
	return "Q-101"


func _utc_now() -> String:
	return Time.get_datetime_string_from_system(true) + "Z"


func _timestamped_output_path() -> String:
	var stamp := Time.get_datetime_string_from_system(true)
	stamp = stamp.replace("-", "").replace(":", "")
	return DEFAULT_OUTPUT_PREFIX + stamp + "Z.json"


func _absolute(path: String) -> String:
	if path.begins_with("user://") or path.begins_with("res://"):
		return ProjectSettings.globalize_path(path)
	return path


func _write_json(path: String, data: Dictionary) -> bool:
	var absolute := _absolute(path)
	var directory_error := DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	if directory_error != OK and directory_error != ERR_ALREADY_EXISTS:
		push_error("Could not create playtest capture directory: " + absolute.get_base_dir())
		return false
	var file := FileAccess.open(absolute, FileAccess.WRITE)
	if file == null:
		push_error("Could not write playtest capture JSON: %s (%s)" % [
			absolute,
			error_string(FileAccess.get_open_error()),
		])
		return false
	file.store_string(JSON.stringify(data, "  "))
	file.close()
	return true


func _validate_export_file(path: String, payload: Dictionary) -> String:
	var text := FileAccess.get_file_as_string(_absolute(path))
	if text.is_empty():
		return "empty"
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return "parse"
	var data: Dictionary = parsed
	for field in REQUIRED_EXPORT_FIELDS:
		if not data.has(field):
			return "missing_" + str(field)
	var captured := str(data.get("captured_at", ""))
	if captured.length() < 20 or not captured.contains("T") or not captured.ends_with("Z"):
		return "captured_at"
	if str(data.get("suite", "")) != SUITE:
		return "suite"
	if int(data.get("schema", -1)) != SCHEMA_VERSION:
		return "schema"
	if str(data.get("profile", "")) != profile:
		return "profile"
	if str(data.get("route_id", "")) != route_id:
		return "route_id"
	if str(data.get("status", "")) != str(payload.get("status", "")):
		return "status"
	if int(data.get("stages_total", -1)) != _stages.size():
		return "stages_total"
	var stages_value: Variant = data.get("stages", [])
	if typeof(stages_value) != TYPE_ARRAY:
		return "stages_type"
	var stages: Array = stages_value
	if stages.size() != _stages.size():
		return "stages_count"
	for index in range(_stages.size()):
		var stage_value: Variant = stages[index]
		if typeof(stage_value) != TYPE_DICTIONARY:
			return "stage_type_%d" % index
		var stage: Dictionary = stage_value
		if str(stage.get("id", "")) != str((_stages[index] as Dictionary)["id"]):
			return "stage_id_%d" % index
		if bool(stage.get("complete", false)) != _stage_complete[index]:
			return "stage_complete_%d" % index
	if int(data.get("stages_completed", -1)) != _completed_count():
		return "stages_completed"
	var friction_value: Variant = data.get("friction", [])
	if typeof(friction_value) != TYPE_ARRAY:
		return "friction_type"
	var friction: Array = friction_value
	if friction.size() != _stages.size():
		return "friction_count"
	var allowed_friction := _friction_ids()
	for index in range(_stages.size()):
		var entry_value: Variant = friction[index]
		if typeof(entry_value) != TYPE_DICTIONARY:
			return "friction_type_%d" % index
		var entry: Dictionary = entry_value
		if str(entry.get("stage", "")) != str((_stages[index] as Dictionary)["id"]):
			return "friction_stage_%d" % index
		if not allowed_friction.has(str(entry.get("value", ""))):
			return "friction_value_%d" % index
		if str(entry.get("note", "")).length() > STAGE_NOTE_MAX:
			return "friction_note_%d" % index
	var marks_value: Variant = data.get("friction_marks", [])
	if typeof(marks_value) != TYPE_ARRAY:
		return "friction_marks_type"
	var marks: Array = marks_value
	if marks.size() != _friction_marks.size():
		return "friction_marks_count"
	var stage_ids := _stage_ids()
	for index in range(marks.size()):
		var mark_value: Variant = marks[index]
		if typeof(mark_value) != TYPE_DICTIONARY:
			return "friction_mark_type_%d" % index
		var mark: Dictionary = mark_value
		if not stage_ids.has(str(mark.get("stage", ""))):
			return "friction_mark_stage_%d" % index
		if not allowed_friction.has(str(mark.get("value", ""))):
			return "friction_mark_value_%d" % index
		if str(mark.get("note", "")).length() > STAGE_NOTE_MAX:
			return "friction_mark_note_%d" % index
	var help_value: Variant = data.get("help_use", {})
	if typeof(help_value) != TYPE_DICTIONARY:
		return "help_use_type"
	var help: Dictionary = help_value
	for counter_value in HELP_COUNTERS:
		var help_id := str((counter_value as Dictionary)["id"])
		if int(help.get(help_id, -1)) != int(_help_count.get(help_id, 0)):
			return "help_" + help_id
		var expected_first: Variant = null
		if float(_help_first_at.get(help_id, -1.0)) >= 0.0:
			expected_first = snappedf(float(_help_first_at[help_id]), 0.001)
		var actual_first: Variant = help.get(help_id + "_first_at_s")
		if expected_first == null:
			if actual_first != null:
				return "help_first_" + help_id
		elif absf(float(actual_first) - float(expected_first)) > 0.001:
			return "help_first_" + help_id
	if data.get("time_to_first_placement_s") != _time_to_first_placement():
		return "time_to_first_placement"
	if absf(float(data.get("completion_s", -1.0)) - _completion_time()) > 0.001:
		return "completion"
	var issues_value: Variant = data.get("issues", [])
	if typeof(issues_value) != TYPE_ARRAY:
		return "issues_type"
	if (issues_value as Array).size() != _collect_issues().size():
		return "issues_count"
	var timer_value: Variant = data.get("timer", {})
	if typeof(timer_value) != TYPE_DICTIONARY:
		return "timer_type"
	var timer: Dictionary = timer_value
	if absf(float(timer.get("elapsed_s", -1.0)) - _elapsed_s) > 0.001:
		return "timer_elapsed"
	var validation_value: Variant = data.get("validation", {})
	if typeof(validation_value) != TYPE_DICTIONARY:
		return "validation_type"
	return ""


func _core_payload(payload: Dictionary) -> Dictionary:
	var core: Dictionary = payload.duplicate(true)
	core.erase("captured_at")
	return core


func _export_to(path: String) -> Dictionary:
	var target := path
	if target.is_empty():
		target = _timestamped_output_path()
	var payload := _build_payload()
	var problem := ""
	if _write_json(target, payload):
		problem = _validate_export_file(target, payload)
		if not problem.is_empty():
			push_error("Playtest capture export failed validation: " + problem)
	else:
		problem = "write"
	var exported := problem.is_empty()
	if _status_label != null:
		if exported:
			_set_i18n(_status_label, "base.ui.playtest_capture.exported", [
				_absolute(target),
				str(payload.get("status", "")),
			])
			_status_label.add_theme_color_override("font_color", Color(0.36, 0.86, 0.55))
		else:
			_set_i18n(_status_label, "base.ui.playtest_capture.export_failed", [problem])
			_status_label.add_theme_color_override("font_color", Color(0.96, 0.42, 0.38))
	return {
		"ok": exported,
		"path": _absolute(target),
		"payload": payload,
		"problem": problem,
	}


func _summary_text() -> String:
	var payload := _build_payload()
	var tester: Dictionary = payload["tester"]
	var timer: Dictionary = payload["timer"]
	var issues_value: Variant = payload["issues"]
	var issues: Array = issues_value if typeof(issues_value) == TYPE_ARRAY else []
	var validation: Dictionary = payload["validation"]
	var name := str(tester.get("name", ""))
	if name.is_empty():
		name = "not recorded"
	var lines: Array[String] = []
	lines.append(_capture_title())
	lines.append("Tester: %s (%s)" % [name, str(tester.get("experience", ""))])
	lines.append("Build: %s  Seed: %s" % [
		str(tester.get("build", "")),
		str(tester.get("seed", "")),
	])
	lines.append("Elapsed: %s  Stages: %d/%d" % [
		_format_time(float(timer.get("elapsed_s", 0.0))),
		int(payload["stages_completed"]),
		int(payload["stages_total"]),
	])
	lines.append("Friction: %d smooth, %d ok, %d stuck" % [
		_friction_count("smooth"),
		_friction_count("ok"),
		_friction_count("stuck"),
	])
	lines.append("Help use: hints_shown=%d help_opened=%d slot_switches=%d; live marks: %d" % [
		int(_help_count.get("hints_shown", 0)),
		int(_help_count.get("help_opened", 0)),
		int(_help_count.get("slot_switches", 0)),
		_friction_marks.size(),
	])
	var first_placement_value: Variant = payload.get("time_to_first_placement_s")
	var first_placement := "not recorded"
	if first_placement_value != null:
		first_placement = _format_time(float(first_placement_value))
	lines.append("First placement: %s  Completion: %s" % [
		first_placement,
		_format_time(float(payload.get("completion_s", 0.0))),
	])
	lines.append("Issues:")
	if issues.is_empty():
		lines.append("  - none recorded")
	for issue_value in issues:
		var issue: Dictionary = issue_value
		lines.append("  %d. [%s] [%s] %s (reproducible: %s)" % [
			int(issue.get("row", 0)),
			str(issue.get("severity", "")),
			str(issue.get("area", "")),
			str(issue.get("description", "")),
			"yes" if bool(issue.get("reproducible", false)) else "no",
		])
	var notes := str(payload.get("notes", ""))
	lines.append("Notes: " + ("-" if notes.is_empty() else notes))
	if not bool(validation.get("complete", false)):
		var warnings_value: Variant = validation.get("warnings", [])
		var warnings: Array = warnings_value if typeof(warnings_value) == TYPE_ARRAY else []
		var parts := PackedStringArray()
		for warning in warnings:
			parts.append(str(warning))
		lines.append("Warnings: " + ", ".join(parts))
	return "\n".join(lines)


func _on_export_pressed() -> void:
	var result := _export_to(output_path)
	_print_marker(
		"ok" if bool(result["ok"]) else "failed",
		str(result["path"]),
		result["payload"] as Dictionary,
		str(result["problem"])
	)


func _on_copy_pressed() -> void:
	var text := _summary_text()
	if DisplayServer.get_name() == "headless":
		if _status_label != null:
			_set_i18n(_status_label, "base.ui.playtest_capture.summary_ready_headless", [text.length()])
		return
	DisplayServer.clipboard_set(text)
	if _status_label != null:
		_set_i18n(_status_label, "base.ui.playtest_capture.summary_copied", [text.length()])


func _print_marker(status: String, path: String, payload: Dictionary, problem: String = "") -> void:
	var stages_total := int(payload.get("stages_total", _stages.size()))
	var completed := int(payload.get("stages_completed", _completed_count()))
	var issues_value: Variant = payload.get("issues", [])
	var issue_count := (issues_value as Array).size() if typeof(issues_value) == TYPE_ARRAY else 0
	var report := str(payload.get("status", "unknown"))
	var prefix := "PLAYTEST_CAPTURE "
	if profile != DEFAULT_PROFILE:
		prefix += "profile=%s " % profile
	var line := prefix + "status=%s stages=%d completed=%d issues=%d report=%s export=%s friction=%d/%d/%d marks=%d help=%d/%d/%d" % [
		status,
		stages_total,
		completed,
		issue_count,
		report,
		path,
		_friction_count("smooth"),
		_friction_count("ok"),
		_friction_count("stuck"),
		_friction_marks.size(),
		int(_help_count.get("hints_shown", 0)),
		int(_help_count.get("help_opened", 0)),
		int(_help_count.get("slot_switches", 0)),
	]
	if not problem.is_empty():
		line += " problem=" + problem
	print(line)


# --- UI -------------------------------------------------------------------

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ltr_controls = []
	_stage_rows = []
	_help_labels = []
	_stage_checks = []
	_friction_select = []
	_stage_note = []
	_issue_area = []
	_issue_severity = []
	_issue_description = []
	_issue_repro = []
	_issue_panels = []

	var background := ColorRect.new()
	background.color = Color(0.055, 0.065, 0.08)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var margin := MarginContainer.new()
	margin.name = "CaptureMargin"
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 34)
	margin.add_theme_constant_override("margin_top", 26)
	margin.add_theme_constant_override("margin_right", 34)
	margin.add_theme_constant_override("margin_bottom", 24)
	add_child(margin)

	var root := VBoxContainer.new()
	root.name = "CaptureContent"
	root.add_theme_constant_override("separation", 12)
	margin.add_child(root)

	_title_label = Label.new()
	_title_label.name = "CaptureTitle"
	_set_i18n(
		_title_label,
		"base.ui.playtest_capture.title_m0" if profile == "m0"
		else "base.ui.playtest_capture.title_q101"
	)
	_title_label.add_theme_font_size_override("font_size", 32)
	root.add_child(_title_label)

	_subtitle_box = VBoxContainer.new()
	_subtitle_box.name = "CaptureSubtitle"
	_subtitle_box.add_theme_constant_override("separation", 2)
	root.add_child(_subtitle_box)

	var subtitle_keys := [
		"base.ui.playtest_capture.subtitle_m0" if profile == "m0"
		else "base.ui.playtest_capture.subtitle_q101",
		"base.ui.playtest_capture.keys_help",
		"base.ui.playtest_capture.observer_note",
	]
	for subtitle_index in range(subtitle_keys.size()):
		var subtitle := Label.new()
		_set_i18n(subtitle, subtitle_keys[subtitle_index])
		subtitle.add_theme_color_override("font_color", Color(0.70, 0.75, 0.82))
		subtitle.add_theme_font_size_override("font_size", 15 if subtitle_index == 0 else 13)
		subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_subtitle_box.add_child(subtitle)

	_columns = HBoxContainer.new()
	_columns.name = "CaptureColumns"
	_columns.add_theme_constant_override("separation", 18)
	_columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_columns)
	_columns.add_child(_build_route_panel())
	_columns.add_child(_build_capture_panel())

	_footer_row = HBoxContainer.new()
	_footer_row.name = "CaptureFooter"
	_footer_row.add_theme_constant_override("separation", 12)
	root.add_child(_footer_row)

	_export_button = Button.new()
	_export_button.name = "ExportButton"
	_set_i18n(_export_button, "base.ui.playtest_capture.export_json")
	_export_button.pressed.connect(_on_export_pressed)
	_footer_row.add_child(_export_button)

	_copy_button = Button.new()
	_copy_button.name = "CopyButton"
	_set_i18n(_copy_button, "base.ui.playtest_capture.copy_summary")
	_copy_button.pressed.connect(_on_copy_pressed)
	_footer_row.add_child(_copy_button)

	_status_label = Label.new()
	_status_label.name = "CaptureStatus"
	_set_i18n(_status_label, "base.ui.playtest_capture.status_ready", [DEFAULT_OUTPUT_PREFIX])
	_status_label.add_theme_color_override("font_color", Color(0.70, 0.75, 0.82))
	_status_label.add_theme_font_size_override("font_size", 14)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ltr(_status_label)
	_footer_row.add_child(_status_label)


func _build_route_panel() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "RouteScroll"
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(520.0, 0.0)
	_route_scroll = scroll

	var panel := PanelContainer.new()
	panel.name = "RoutePanel"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _panel_style())
	scroll.add_child(panel)
	_route_panel = panel

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)

	var timer_row := HBoxContainer.new()
	timer_row.name = "TimerRow"
	timer_row.add_theme_constant_override("separation", 14)
	box.add_child(timer_row)

	_timer_label = Label.new()
	_timer_label.text = "00:00"
	_timer_label.add_theme_font_size_override("font_size", 46)
	_ltr(_timer_label)
	timer_row.add_child(_timer_label)

	var timer_detail := VBoxContainer.new()
	timer_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	timer_detail.add_theme_constant_override("separation", 2)
	timer_row.add_child(timer_detail)

	var timer_caption := Label.new()
	_set_i18n(timer_caption, "base.ui.playtest_capture.timer_caption", [
		"%02d:00" % route_total_minutes,
	])
	timer_caption.add_theme_color_override("font_color", Color(0.66, 0.71, 0.78))
	timer_caption.add_theme_font_size_override("font_size", 13)
	_ltr(timer_caption)
	timer_detail.add_child(timer_caption)

	_timer_state_label = Label.new()
	_timer_state_label.add_theme_font_size_override("font_size", 14)
	_ltr(_timer_state_label)
	timer_detail.add_child(_timer_state_label)

	var controls := HBoxContainer.new()
	controls.name = "TimerControls"
	controls.add_theme_constant_override("separation", 8)
	box.add_child(controls)

	_start_button = Button.new()
	_set_i18n(_start_button, "base.ui.playtest_capture.start")
	_start_button.pressed.connect(_on_start_pause)
	controls.add_child(_start_button)

	var reset_button := Button.new()
	_set_i18n(reset_button, "base.ui.playtest_capture.reset_timer")
	reset_button.pressed.connect(_on_reset_timer)
	controls.add_child(reset_button)

	var next_button := Button.new()
	_set_i18n(next_button, "base.ui.playtest_capture.next_stage")
	next_button.pressed.connect(_advance_stage)
	controls.add_child(next_button)

	var separator := HSeparator.new()
	box.add_child(separator)

	var route_title := Label.new()
	_set_i18n(route_title, "base.ui.playtest_capture.route_title")
	route_title.add_theme_font_size_override("font_size", 20)
	box.add_child(route_title)

	var route_hint := Label.new()
	_set_i18n(route_hint, "base.ui.playtest_capture.route_hint")
	route_hint.add_theme_color_override("font_color", Color(0.66, 0.71, 0.78))
	route_hint.add_theme_font_size_override("font_size", 13)
	route_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(route_hint)

	for index in range(_stages.size()):
		var spec: Dictionary = _stages[index]
		var row := HBoxContainer.new()
		row.name = "StageRow_%d" % (index + 1)
		row.add_theme_constant_override("separation", 8)
		box.add_child(row)
		_stage_rows.append(row)

		var check := CheckBox.new()
		_set_i18n(check, "base.ui.playtest_capture.stage_row", [
			index + 1,
			str(spec["label"]),
			int(spec["start_min"]),
			int(spec["end_min"]),
		])
		check.add_theme_font_size_override("font_size", 16)
		check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		check.toggled.connect(_on_stage_toggled.bind(index))
		_ltr(check)
		row.add_child(check)
		_stage_checks.append(check)

		var friction := OptionButton.new()
		friction.name = "Friction_%d" % (index + 1)
		friction.custom_minimum_size = Vector2(124.0, 0.0)
		friction.tooltip_text = _friction_tooltip()
		friction.accessibility_name = _friction_tooltip()
		_populate_friction(friction)
		friction.item_selected.connect(_on_friction_selected.bind(index))
		row.add_child(friction)
		_friction_select.append(friction)

		var note := LineEdit.new()
		note.name = "StageNote_%d" % (index + 1)
		note.custom_minimum_size = Vector2(150.0, 0.0)
		note.max_length = STAGE_NOTE_MAX
		_set_i18n(note, "base.ui.playtest_capture.stage_note_placeholder", [], "placeholder_text")
		note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		note.text_changed.connect(_on_field_changed)
		_ltr(note)
		row.add_child(note)
		_stage_note.append(note)

	var notes_hint := Label.new()
	_set_i18n(notes_hint, "base.ui.playtest_capture.notes_hint")
	notes_hint.add_theme_color_override("font_color", Color(0.55, 0.60, 0.68))
	notes_hint.add_theme_font_size_override("font_size", 12)
	notes_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(notes_hint)

	var help_separator := HSeparator.new()
	box.add_child(help_separator)

	var help_title := Label.new()
	_set_i18n(help_title, "base.ui.playtest_capture.help_title")
	help_title.add_theme_font_size_override("font_size", 20)
	box.add_child(help_title)

	var help_hint := Label.new()
	_set_i18n(help_hint, "base.ui.playtest_capture.help_hint")
	help_hint.add_theme_color_override("font_color", Color(0.66, 0.71, 0.78))
	help_hint.add_theme_font_size_override("font_size", 13)
	help_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(help_hint)

	for counter_value in HELP_COUNTERS:
		box.add_child(_build_help_row(str((counter_value as Dictionary)["id"])))

	var mark_row := HBoxContainer.new()
	mark_row.name = "MarkRow"
	mark_row.add_theme_constant_override("separation", 8)
	box.add_child(mark_row)

	_mark_button = Button.new()
	_mark_button.name = "MarkFrictionButton"
	_set_i18n(_mark_button, "base.ui.playtest_capture.mark_friction")
	_mark_button.tooltip_text = _mark_tooltip()
	_mark_button.accessibility_name = _mark_tooltip()
	_mark_button.pressed.connect(_mark_friction_live)
	_ltr(_mark_button)
	mark_row.add_child(_mark_button)

	_mark_count_label = Label.new()
	_mark_count_label.add_theme_font_size_override("font_size", 13)
	_ltr(_mark_count_label)
	mark_row.add_child(_mark_count_label)
	_refresh_mark_label()
	return scroll


## One observed help counter: a label, the count with its first-use time, and
## +1/−1 buttons. The ids stay machine-readable in the report.
func _build_help_row(id: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "HelpRow_%s" % id
	row.add_theme_constant_override("separation", 8)
	var help_key := "base.ui.playtest_capture.help_" + id

	var name_label := Label.new()
	_set_i18n(name_label, help_key)
	name_label.add_theme_font_size_override("font_size", 15)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)

	var value_label := Label.new()
	value_label.custom_minimum_size = Vector2(160.0, 0.0)
	value_label.add_theme_font_size_override("font_size", 14)
	_ltr(value_label)
	row.add_child(value_label)
	_help_labels.append(value_label)

	var plus := Button.new()
	plus.text = "+1"
	_set_i18n(plus, help_key, [], "tooltip_text")
	plus.pressed.connect(_bump_help.bind(id, 1))
	_ltr(plus)
	row.add_child(plus)

	var minus := Button.new()
	minus.text = "−1"
	minus.pressed.connect(_bump_help.bind(id, -1))
	_ltr(minus)
	row.add_child(minus)

	_refresh_help_label(id)
	return row


func _help_counter_label(id: String) -> String:
	if _i18n != null:
		var key := "base.ui.playtest_capture.help_" + id
		if _i18n.has_key(key) or _i18n.has_key(key, "en") or _i18n.has_override_table():
			return _t(key)
	for counter_value in HELP_COUNTERS:
		var option: Dictionary = counter_value
		if str(option["id"]) == id:
			return str(option.get(locale, option.get("en", id)))
	return id


func _mark_tooltip() -> String:
	if _i18n != null:
		return _t("base.ui.playtest_capture.mark_tooltip")
	if locale == "de":
		return "Diese Etappe als festgefahren markieren; das Notizfeld erhält den Fokus."
	return "Mark this stage stuck at the current capture time; focuses its note field."


func _build_capture_panel() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "CaptureScroll"
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_capture_scroll = scroll

	var panel := PanelContainer.new()
	panel.name = "CapturePanel"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _panel_style())
	scroll.add_child(panel)
	_capture_panel = panel

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)

	var meta_title := Label.new()
	_set_i18n(meta_title, "base.ui.playtest_capture.tester_title")
	meta_title.add_theme_font_size_override("font_size", 20)
	box.add_child(meta_title)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 6)
	box.add_child(grid)

	_tester_name = _add_field(
		grid,
		"base.ui.playtest_capture.field_tester_name",
		"base.ui.playtest_capture.placeholder_tester_name"
	)
	var experience_label := Label.new()
	_set_i18n(experience_label, "base.ui.playtest_capture.field_experience")
	grid.add_child(experience_label)
	_experience_select = OptionButton.new()
	_populate_options(
		_experience_select,
		EXPERIENCE_OPTIONS,
		"base.ui.playtest_capture.experience_"
	)
	_experience_select.item_selected.connect(_on_option_changed)
	grid.add_child(_experience_select)
	_tester_build = _add_field(
		grid,
		"base.ui.playtest_capture.field_build",
		"base.ui.playtest_capture.placeholder_build"
	)
	_tester_seed = _add_field(
		grid,
		"base.ui.playtest_capture.field_seed",
		"base.ui.playtest_capture.placeholder_seed"
	)
	_tester_hardware = _add_field(
		grid,
		"base.ui.playtest_capture.field_hardware",
		"base.ui.playtest_capture.placeholder_hardware"
	)
	_tester_display = _add_field(
		grid,
		"base.ui.playtest_capture.field_display",
		"base.ui.playtest_capture.placeholder_display"
	)
	_tester_fps_notes = _add_field(
		grid,
		"base.ui.playtest_capture.field_fps_notes",
		"base.ui.playtest_capture.placeholder_fps_notes"
	)

	var separator := HSeparator.new()
	box.add_child(separator)

	var issues_title := Label.new()
	_set_i18n(issues_title, "base.ui.playtest_capture.issues_title")
	issues_title.add_theme_font_size_override("font_size", 20)
	box.add_child(issues_title)

	var issues_hint := Label.new()
	_set_i18n(issues_hint, "base.ui.playtest_capture.issues_hint")
	issues_hint.add_theme_color_override("font_color", Color(0.66, 0.71, 0.78))
	issues_hint.add_theme_font_size_override("font_size", 13)
	issues_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(issues_hint)

	for row in range(ISSUE_ROWS):
		box.add_child(_build_issue_row(row))

	var notes_title := Label.new()
	_set_i18n(notes_title, "base.ui.playtest_capture.notes_title")
	notes_title.add_theme_font_size_override("font_size", 20)
	box.add_child(notes_title)

	_notes = TextEdit.new()
	_notes.name = "FreeNotes"
	_notes.custom_minimum_size = Vector2(0.0, 120.0)
	_set_i18n(_notes, "base.ui.playtest_capture.notes_placeholder", [], "placeholder_text")
	_notes.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_notes.text_changed.connect(_on_notes_changed)
	_ltr(_notes)
	box.add_child(_notes)

	var separator_two := HSeparator.new()
	box.add_child(separator_two)

	_validation_label = Label.new()
	_validation_label.add_theme_font_size_override("font_size", 14)
	_validation_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ltr(_validation_label)
	box.add_child(_validation_label)
	return scroll


func _build_issue_row(row: int) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = "IssueRow_%d" % (row + 1)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.075, 0.088, 0.108)
	style.border_color = Color(0.17, 0.20, 0.25)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.content_margin_left = 10.0
	style.content_margin_top = 8.0
	style.content_margin_right = 10.0
	style.content_margin_bottom = 8.0
	panel.add_theme_stylebox_override("panel", style)
	_issue_panels.append(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	box.add_child(top)

	var rank := Label.new()
	rank.name = "IssueRank_%d" % (row + 1)
	_set_i18n(rank, "base.ui.playtest_capture.issue_rank", [row + 1])
	rank.add_theme_font_size_override("font_size", 16)
	_ltr(rank)
	top.add_child(rank)

	var area := OptionButton.new()
	area.name = "IssueArea_%d" % (row + 1)
	_populate_options(area, _area_options(), "base.ui.playtest_capture.area_")
	area.item_selected.connect(_on_option_changed)
	area.custom_minimum_size = Vector2(150.0, 0.0)
	top.add_child(area)
	_issue_area.append(area)

	var severity := OptionButton.new()
	severity.name = "IssueSeverity_%d" % (row + 1)
	_populate_options(severity, SEVERITY_OPTIONS, "base.ui.playtest_capture.severity_")
	severity.select(SEVERITY_OPTIONS.size() - 1)
	severity.item_selected.connect(_on_option_changed)
	severity.custom_minimum_size = Vector2(96.0, 0.0)
	top.add_child(severity)
	_issue_severity.append(severity)

	var reproducible := CheckBox.new()
	_set_i18n(reproducible, "base.ui.playtest_capture.reproducible")
	reproducible.add_theme_font_size_override("font_size", 13)
	reproducible.toggled.connect(_on_repro_toggled)
	top.add_child(reproducible)
	_issue_repro.append(reproducible)

	var description := LineEdit.new()
	description.name = "IssueDescription_%d" % (row + 1)
	_set_i18n(
		description,
		"base.ui.playtest_capture.issue_description_placeholder",
		[],
		"placeholder_text"
	)
	description.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	description.text_changed.connect(_on_field_changed)
	_ltr(description)
	box.add_child(description)
	_issue_description.append(description)
	return panel


func _on_repro_toggled(_pressed: bool) -> void:
	_refresh_validation()


func _add_field(grid: GridContainer, label_key: String, placeholder_key: String) -> LineEdit:
	var label := Label.new()
	_set_i18n(label, label_key)
	grid.add_child(label)
	var edit := LineEdit.new()
	_set_i18n(edit, placeholder_key, [], "placeholder_text")
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_changed.connect(_on_field_changed)
	_ltr(edit)
	grid.add_child(edit)
	return edit


func _populate_options(select: OptionButton, options: Array, key_prefix: String = "") -> void:
	_fill_options(select, options, key_prefix)


func _fill_options(select: OptionButton, options: Array, key_prefix: String) -> void:
	select.clear()
	for option_value in options:
		var option: Dictionary = option_value
		var option_id := str(option["id"])
		var label := str(option["label"])
		if not key_prefix.is_empty():
			if option_id.is_empty():
				label = _t("base.ui.playtest_capture.option_unset")
			else:
				label = _t(key_prefix + option_id)
		select.add_item(label)
		select.set_item_metadata(select.item_count - 1, option_id)
	select.select(0)


func _populate_friction(select: OptionButton, selected_id: String = FRICTION_DEFAULT) -> void:
	select.clear()
	for option_value in FRICTION_OPTIONS:
		var option: Dictionary = option_value
		select.add_item(_friction_label(str(option["id"])))
		select.set_item_metadata(select.item_count - 1, str(option["id"]))
	_select_by_metadata(select, selected_id)
	if select.selected < 0:
		select.select(_friction_ids().find(FRICTION_DEFAULT))


func _refresh_option_items() -> void:
	if _experience_select != null:
		var keep_experience := _selected_id(_experience_select)
		_fill_options(_experience_select, EXPERIENCE_OPTIONS, "base.ui.playtest_capture.experience_")
		_select_by_metadata(_experience_select, keep_experience)
	for select in _issue_area:
		var keep_area := _selected_id(select)
		_fill_options(select, _area_options(), "base.ui.playtest_capture.area_")
		_select_by_metadata(select, keep_area)
	for select in _issue_severity:
		var keep_severity := _selected_id(select)
		_fill_options(select, SEVERITY_OPTIONS, "base.ui.playtest_capture.severity_")
		_select_by_metadata(select, keep_severity)
	for index in range(_friction_select.size()):
		var select: OptionButton = _friction_select[index]
		var keep := str(_friction_value[index]) if index < _friction_value.size() else FRICTION_DEFAULT
		_populate_friction(select, keep)


func _friction_tooltip() -> String:
	if _i18n != null:
		return _t("base.ui.playtest_capture.friction_tooltip")
	if locale == "de":
		return "Reibung dieser Etappe: flüssig, OK oder festgefahren"
	return "Friction for this stage: smooth, OK, or stuck"


func _stage_note_placeholder() -> String:
	if _i18n != null:
		return _t("base.ui.playtest_capture.stage_note_placeholder")
	if locale == "de":
		return "Notiz (optional, 160 Zeichen)"
	return "Note (optional, 160 chars)"


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.105, 0.125)
	style.border_color = Color(0.20, 0.24, 0.30)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.content_margin_left = 16.0
	style.content_margin_top = 14.0
	style.content_margin_right = 16.0
	style.content_margin_bottom = 14.0
	return style


# --- Headless smoke -------------------------------------------------------

func _run_smoke_m0() -> void:
	var checks := 0
	var status := "ok"
	var stage_ids: Array[String] = []
	for spec_value in _stages:
		stage_ids.append(str((spec_value as Dictionary)["id"]))

	checks += 1
	if _stages.size() != 8 or stage_ids != [
		"orient",
		"lumber_camp",
		"farm",
		"road",
		"house",
		"move_in",
		"free_play",
		"ratings",
	]:
		status = "stage_ids"
	checks += 1
	if _stage_checks.size() != _stages.size():
		status = "stage_controls"

	checks += 1
	if _friction_select.size() != _stages.size():
		status = "friction_controls"
	for value in _friction_value:
		if value != FRICTION_DEFAULT:
			status = "friction_default"
	checks += 1
	var friction_en := _friction_label("stuck")
	locale = "de"
	var friction_de := _friction_label("stuck")
	locale = "en"
	if friction_en != "Stuck" or friction_de != "Festgefahren":
		status = "friction_locale"

	checks += 1
	if status == "ok":
		_on_start_pause()
		if not _running:
			status = "timer_start"
	checks += 1
	if status == "ok":
		_advance_clock(30.0)
		if absf(_elapsed_s - 30.0) > 0.001:
			status = "timer_advance"
	checks += 1
	if status == "ok":
		_on_start_pause()
		if _running:
			status = "timer_pause"

	checks += 1
	if status == "ok":
		_on_start_pause()
		for _step in range(3):
			_advance_stage()
		if not (_stage_complete[0] and _stage_complete[1] and _stage_complete[2]):
			status = "stage_advance"
	checks += 1
	if status == "ok":
		for index in range(3, _stages.size()):
			_set_stage_complete(index, true)
		if _completed_count() != _stages.size():
			status = "stage_complete"

	checks += 1
	if status == "ok":
		_set_issue(0, "lumber_camp", "high", "M0 smoke issue.", true)
		var issues := _collect_issues()
		if issues.size() != 1 or str((issues[0] as Dictionary).get("area", "")) != "lumber_camp":
			status = "issue"

	checks += 1
	if status == "ok":
		_set_friction(1, "stuck", 25.0)
		_set_friction(4, "smooth", 30.0)
		var payload := _build_payload()
		var friction: Array = payload.get("friction", [])
		if friction.size() != 8:
			status = "friction_count"
		elif str((friction[1] as Dictionary).get("value", "")) != "stuck":
			status = "friction_stuck"
		elif absf(float((friction[1] as Dictionary).get("at_s", -1.0)) - 25.0) > 0.001:
			status = "friction_at"
		elif str((friction[4] as Dictionary).get("value", "")) != "smooth":
			status = "friction_smooth"
		elif str((friction[0] as Dictionary).get("value", "")) != "ok" \
				or (friction[0] as Dictionary).get("at_s") != null:
			status = "friction_default_payload"

	checks += 1
	if status == "ok":
		_set_stage_note(1, "x".repeat(200))
		var payload := _build_payload()
		var friction: Array = payload.get("friction", [])
		var note := str((friction[1] as Dictionary).get("note", ""))
		if note.length() != STAGE_NOTE_MAX:
			status = "friction_note"

	checks += 1
	if status == "ok":
		_bump_help("hints_shown", 1)
		_bump_help("help_opened", 2)
		_bump_help("slot_switches", 1)
		var payload := _build_payload()
		var help: Dictionary = payload.get("help_use", {})
		if int(help.get("hints_shown", 0)) != 1 \
				or int(help.get("help_opened", 0)) != 2 \
				or int(help.get("slot_switches", 0)) != 1:
			status = "help_counts"
		elif absf(float(help.get("help_opened_first_at_s", -1.0)) - 30.0) > 0.001:
			status = "help_first_at"

	checks += 1
	if status == "ok":
		_mark_friction_live()
		_mark_friction_live()
		var payload := _build_payload()
		var marks: Array = payload.get("friction_marks", [])
		if marks.size() != 2:
			status = "marks_count"
		elif str((marks[0] as Dictionary).get("stage", "")) == "" \
				or str((marks[1] as Dictionary).get("note", "")) != "live marker":
			status = "marks_shape"

	checks += 1
	if status == "ok":
		var payload := _build_payload()
		if payload.get("time_to_first_placement_s") != 30.0:
			status = "first_placement"
		elif absf(float(payload.get("completion_s", -1.0)) - 30.0) > 0.001:
			status = "completion"

	checks += 1
	if status == "ok":
		var payload := _build_payload()
		if str(payload.get("profile", "")) != "m0":
			status = "profile"
		elif str(payload.get("route_id", "")) != "m0":
			status = "route_id"
		elif int((payload.get("route", {}) as Dictionary).get("total_minutes", 0)) != 40:
			status = "route_minutes"

	checks += 1
	var result := _export_to(output_path)
	var exported_payload: Dictionary = {}
	if status == "ok":
		if not bool(result["ok"]):
			status = "export_" + str(result["problem"])
		else:
			exported_payload = result["payload"] as Dictionary
			if int(exported_payload.get("stages_total", 0)) != 8:
				status = "export_stages"
			elif int(exported_payload.get("stages_completed", 0)) != 8:
				status = "export_completed"

	checks += 1
	if status == "ok":
		if JSON.stringify(_core_payload(exported_payload)) != JSON.stringify(_core_payload(_build_payload())):
			status = "determinism"

	if status != "ok":
		push_error("M0 playtest capture smoke failed: " + status)
	print("PLAYTEST_CAPTURE profile=m0 stages=8 checks=%d status=%s friction=%d/%d/%d marks=%d help=%d/%d/%d" % [
		checks,
		status,
		_friction_count("smooth"),
		_friction_count("ok"),
		_friction_count("stuck"),
		_friction_marks.size(),
		int(_help_count.get("hints_shown", 0)),
		int(_help_count.get("help_opened", 0)),
		int(_help_count.get("slot_switches", 0)),
	])
	get_tree().quit(0 if status == "ok" else 1)


func _run_smoke() -> void:
	var status := "ok"
	var stage_ids: Array[String] = []
	for spec_value in STAGES:
		var spec: Dictionary = spec_value
		stage_ids.append(str(spec["id"]))

	if _stage_checks.size() != STAGES.size():
		_fail_smoke("stage_controls")
		return
	if stage_ids != [
		"orient",
		"starter_build",
		"house",
		"industry",
		"utility",
		"service",
		"save_load",
		"ratings",
	]:
		_fail_smoke("stage_ids")
		return
	if _started or _running or _elapsed_s != 0.0:
		_fail_smoke("timer_initial")
		return

	# Partial-report policy: empty tester name and no completed stage warn, but
	# the payload is still valid and writable.
	var partial := _build_payload()
	var partial_warnings: Array = (partial["validation"] as Dictionary)["warnings"]
	if str(partial.get("status", "")) != "partial":
		status = "partial_status"
	elif not partial_warnings.has("tester_name_missing"):
		status = "partial_name"
	elif not partial_warnings.has("no_completed_stage"):
		status = "partial_stage"

	# Timer transitions: start, advance, pause (frozen), resume, reset.
	if status == "ok":
		_on_start_pause()
		if not _running or not _started:
			status = "timer_start"
	if status == "ok":
		_advance_clock(90.0)
		if absf(_elapsed_s - 90.0) > 0.001:
			status = "timer_advance"
	if status == "ok":
		_on_start_pause()
		if _running:
			status = "timer_pause_state"
	if status == "ok":
		_advance_clock(10.0)
		if absf(_elapsed_s - 90.0) > 0.001:
			status = "timer_pause_elapsed"
	if status == "ok":
		_on_start_pause()
		_advance_clock(30.0)
		if absf(_elapsed_s - 120.0) > 0.001:
			status = "timer_resume"
	if status == "ok":
		_on_reset_timer()
		if _running or _started or _elapsed_s != 0.0:
			status = "timer_reset"

	# Deterministic fixture for the exported report.
	_tester_name.text = "Smoke Tester"
	_select_by_metadata(_experience_select, "some")
	_tester_build.text = "smoke-build-822c509"
	_tester_seed.text = "2026"
	_tester_hardware.text = "headless"
	_tester_display.text = "headless 1280x720"
	_tester_fps_notes.text = "No hitches observed in the smoke run."
	_notes.text = "Deterministic smoke capture; no human findings."

	if status == "ok":
		_on_start_pause()
		_advance_clock(10.0)
		_advance_stage()
		if not _stage_complete[0]:
			status = "stage_advance_0"
	if status == "ok":
		_advance_clock(20.0)
		_advance_stage()
		if not _stage_complete[1]:
			status = "stage_advance_1"
	if status == "ok":
		_advance_clock(90.0)
		for index in range(2, STAGES.size()):
			_set_stage_complete(index, true)
		if _completed_count() != STAGES.size():
			status = "stage_complete_count"

	# Issue validation: the blank row must be ignored; high severity is kept;
	# medium is kept; reproducible yes/no round-trips as a bool.
	_set_issue(0, "starter_build", "high", "", true)
	_set_issue(1, "starter_build", "high", "Placement ghost showed green over an occupied cell.", true)
	_set_issue(2, "save_load", "medium", "Load modal did not say what was restored.", false)
	var issues := _collect_issues()
	if status == "ok" and issues.size() != 2:
		status = "issue_count"
	if status == "ok" and int((issues[0] as Dictionary).get("row", 0)) != 2:
		status = "issue_empty_not_ignored"
	if status == "ok" and str((issues[0] as Dictionary).get("severity", "")) != "high":
		status = "issue_high"
	if status == "ok" and not bool((issues[0] as Dictionary).get("reproducible", false)):
		status = "issue_repro_yes"
	if status == "ok" and str((issues[1] as Dictionary).get("severity", "")) != "medium":
		status = "issue_medium"
	if status == "ok" and bool((issues[1] as Dictionary).get("reproducible", true)):
		status = "issue_repro_no"

	if status == "ok":
		_on_start_pause()
		if _running:
			status = "timer_final_pause"

	var result := _export_to(output_path)
	if status == "ok" and not bool(result["ok"]):
		status = "export_" + str(result["problem"])
	var exported_payload: Dictionary = result["payload"] as Dictionary

	if status == "ok":
		var summary := _summary_text()
		for needle in ["Q-101 playtest capture", "Smoke Tester", "Stages: 8/8", "[high]", "[medium]"]:
			if not summary.contains(needle):
				status = "summary_missing_" + needle
				break
	if status == "ok":
		var core_a := _core_payload(exported_payload)
		var core_b := _core_payload(_build_payload())
		if JSON.stringify(core_a) != JSON.stringify(core_b):
			status = "determinism"
	if status == "ok" and int(exported_payload.get("stages_completed", 0)) != STAGES.size():
		status = "export_completed"

	print("PLAYTEST_CAPTURE_STAGES " + ",".join(PackedStringArray(stage_ids)))
	print("PLAYTEST_CAPTURE_TIMER start=ok pause=ok resume=ok reset=ok elapsed_s=%.3f" % _elapsed_s)
	print("PLAYTEST_CAPTURE_ISSUES empty=ignored high=accepted count=%d" % issues.size())
	_print_marker("ok" if status == "ok" else "failed", str(result["path"]), exported_payload, "" if status == "ok" else status)
	if status != "ok":
		push_error("Playtest capture smoke failed: " + status)
	get_tree().quit(0 if status == "ok" else 1)


func _set_issue(row: int, area: String, severity: String, description: String, reproducible: bool) -> void:
	_select_by_metadata(_issue_area[row], area)
	_select_by_metadata(_issue_severity[row], severity)
	_issue_description[row].text = description
	_issue_repro[row].button_pressed = reproducible


func _fail_smoke(reason: String) -> void:
	print("PLAYTEST_CAPTURE status=failed stages=%d completed=%d issues=%d report=unknown export= reason=%s" % [
		_stage_checks.size(),
		_completed_count(),
		_collect_issues().size() if _issue_description.size() == ISSUE_ROWS else 0,
		reason,
	])
	push_error("Playtest capture smoke failed: " + reason)
	get_tree().quit(1)
