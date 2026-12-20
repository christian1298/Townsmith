extends VBoxContainer

## Actionable F1 advisor rows (docs/57, docs/101).
##
## The panel mirrors the advisor report `city_advisor(seed)` already returns
## into a bounded list of focusable rows. Each message code family maps to one
## deterministic context action: focus the nearest relevant site or placement
## (lower placement id breaks an exact distance tie), focus an F1 dashboard
## row, open the related read-only overlay, or open the land-value panel. When
## a message has no concrete target, the row stays focusable but its action is
## visibly disabled with `—` and activation is a strict no-op.
##
## The panel is presentation only: it never calls the bridge and emits only
## `action_requested` with a plain target dictionary. The world validates and
## executes the target as camera/panel/overlay view state; photo mode blocks
## execution there. Layout is built once with MAX_ADVISOR_MESSAGES fixed rows
## so the dashboard's 0.5 s cadence allocates no nodes.
##
## X or pad Y dismisses the focused warning for this session/city only. A or
## pad X (and the focusable per-row acknowledge control) records an explicit
## persisted acknowledgement for the active profile. M or pad MISC5 (the
## bindable `delete`/`bulldoze` pad action) and the per-row Mute control
## persist a per-warning mute that hides the warning from the active list
## until Unmute/Unmute all/Clear history. All use the same stable suppression
## key (advisor code + severity + resolved target identity, never display text
## or a localized row index). Session dismissal is never persisted as
## suppression; acknowledgements and mutes are stored separately in the bounded
## per-profile `advisor_history.cfg`. Acknowledgements are pruned as soon as the
## warning leaves the report so they re-arm; mutes survive report refreshes and
## absence until explicitly cleared. A visible Muted warnings block lists
## bounded muted entries with per-row Unmute and Unmute all (which preserves
## acknowledgements/history). Clear history and New City reset both acks/history
## and mutes.

signal action_requested(target: Dictionary)
signal dismissed(key: String, index: int, remaining: int)
signal acknowledged(key: String, index: int, remaining: int)
signal muted(key: String, index: int, remaining: int)
signal history_changed

const AdvisorHistory = preload("res://advisor_history.gd")
const Profile = preload("res://profile.gd")
const MAX_ADVISOR_MESSAGES := 12
const MAX_HISTORY_ROWS := 4
const MAX_MUTED_ROWS := 4
const A11Y_NAME_LIMIT := 80
const A11Y_DESCRIPTION_LIMIT := 160
const A11Y_LIVE_LIMIT := 80
const NOT_AVAILABLE := "—"

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const CRITICAL_COLOR := Color(1.0, 0.42, 0.42)
const WARNING_COLOR := Color(1.0, 0.71, 0.33)
const INFO_COLOR := Color(0.62, 0.90, 0.63)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.95)
const FOCUS_FILL := Color(0.08, 0.10, 0.14, 0.92)

const PLACEMENT_CODES := [
	"city.unemployment",
	"city.vacant_homes",
	"city.no_residents",
	"city.construction_stalled",
	"city.construction_active",
]

var _i18n
var _title: Label
var _hint: Label
var _row_boxes: Array[HBoxContainer] = []
var _rows: Array[Button] = []
var _ack_buttons: Array[Button] = []
var _mute_buttons: Array[Button] = []
var _infos: Array[Dictionary] = []
var _visible_count := 0
var _empty_label: Label
var _history_title: Label
var _history_summary: Label
var _history_empty: Label
var _history_buttons: Array[Button] = []
var _history_infos: Array[Dictionary] = []
var _history_visible_count := 0
var _clear_button: Button
var _muted_title: Label
var _muted_summary: Label
var _muted_empty: Label
var _muted_buttons: Array[Button] = []
var _muted_infos: Array[Dictionary] = []
var _muted_visible_count := 0
var _unmute_all_button: Button
var _live: Label
var _refresh_serial := 0
var _scan_cache: Dictionary = {}
var _dismissed_keys: Dictionary = {}
var _acknowledged_keys: Dictionary = {}
var _muted_keys: Dictionary = {}
var _history_entries: Array = []
var _history_path := ""
var _history_load_status := "missing"
var _history_persist_status := ""
var _last_persist: Dictionary = {}
var _last_messages: Array = []
var _last_context: Dictionary = {}
var _hidden_count := 0
var _muted_active_count := 0
var _muted_empty_state := false
var _last_dismissal: Dictionary = {}
var _last_acknowledgement: Dictionary = {}
var _last_mute: Dictionary = {}
var _last_unmute_all: Dictionary = {}


func _init() -> void:
	_load_history_state()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "AdvisorActionsTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_hint = Label.new()
	_hint.name = "AdvisorActionsHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.add_theme_color_override("font_color", DETAIL_COLOR)
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	add_child(_hint)

	for index in MAX_ADVISOR_MESSAGES:
		var row_box := HBoxContainer.new()
		row_box.name = "AdvisorActionRow%d" % (index + 1)
		row_box.add_theme_constant_override("separation", 4)
		row_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row_box.focus_mode = Control.FOCUS_NONE
		var button := Button.new()
		button.name = "AdvisorAction%d" % (index + 1)
		button.focus_mode = Control.FOCUS_ALL
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.clip_text = true
		button.mouse_filter = Control.MOUSE_FILTER_STOP
		button.custom_minimum_size = Vector2(0.0, 26.0)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 12)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
		button.add_theme_stylebox_override("normal", _row_style(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), 1))
		button.add_theme_stylebox_override("hover", _row_style(Color(0.12, 0.15, 0.19, 0.65), Color(0.35, 0.42, 0.5, 0.9), 1))
		button.add_theme_stylebox_override("pressed", _row_style(Color(0.08, 0.1, 0.14, 0.82), FOCUS_BORDER, 1))
		button.add_theme_stylebox_override("focus", _row_style(FOCUS_FILL, FOCUS_BORDER, 2))
		button.visible = false
		button.pressed.connect(_on_row_pressed.bind(index))
		var ack := Button.new()
		ack.name = "AdvisorAck%d" % (index + 1)
		ack.focus_mode = Control.FOCUS_ALL
		ack.alignment = HORIZONTAL_ALIGNMENT_CENTER
		ack.clip_text = true
		ack.mouse_filter = Control.MOUSE_FILTER_STOP
		ack.custom_minimum_size = Vector2(92.0, 26.0)
		ack.add_theme_font_size_override("font_size", 11)
		ack.add_theme_color_override("font_color", TEXT_COLOR)
		ack.add_theme_color_override("font_focus_color", TEXT_COLOR)
		ack.add_theme_color_override("font_hover_color", TEXT_COLOR)
		ack.add_theme_color_override("font_pressed_color", TEXT_COLOR)
		ack.add_theme_stylebox_override("normal", _row_style(Color(0.0, 0.0, 0.0, 0.0), Color(0.35, 0.42, 0.5, 0.7), 1))
		ack.add_theme_stylebox_override("hover", _row_style(Color(0.12, 0.15, 0.19, 0.65), Color(0.35, 0.42, 0.5, 0.9), 1))
		ack.add_theme_stylebox_override("pressed", _row_style(Color(0.08, 0.1, 0.14, 0.82), FOCUS_BORDER, 1))
		ack.add_theme_stylebox_override("focus", _row_style(FOCUS_FILL, FOCUS_BORDER, 2))
		ack.visible = false
		ack.pressed.connect(_on_ack_pressed.bind(index))
		var mute_button := Button.new()
		mute_button.name = "AdvisorMute%d" % (index + 1)
		mute_button.focus_mode = Control.FOCUS_ALL
		mute_button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		mute_button.clip_text = true
		mute_button.mouse_filter = Control.MOUSE_FILTER_STOP
		mute_button.custom_minimum_size = Vector2(82.0, 26.0)
		mute_button.add_theme_font_size_override("font_size", 11)
		mute_button.add_theme_color_override("font_color", TEXT_COLOR)
		mute_button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		mute_button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		mute_button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
		mute_button.add_theme_stylebox_override("normal", _row_style(Color(0.0, 0.0, 0.0, 0.0), Color(0.35, 0.42, 0.5, 0.7), 1))
		mute_button.add_theme_stylebox_override("hover", _row_style(Color(0.12, 0.15, 0.19, 0.65), Color(0.35, 0.42, 0.5, 0.9), 1))
		mute_button.add_theme_stylebox_override("pressed", _row_style(Color(0.08, 0.1, 0.14, 0.82), FOCUS_BORDER, 1))
		mute_button.add_theme_stylebox_override("focus", _row_style(FOCUS_FILL, FOCUS_BORDER, 2))
		mute_button.visible = false
		mute_button.pressed.connect(_on_mute_pressed.bind(index))
		row_box.add_child(button)
		row_box.add_child(ack)
		row_box.add_child(mute_button)
		add_child(row_box)
		_row_boxes.append(row_box)
		_rows.append(button)
		_ack_buttons.append(ack)
		_mute_buttons.append(mute_button)
		_infos.append({})

	_empty_label = Label.new()
	_empty_label.name = "AdvisorEmpty"
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.add_theme_font_size_override("font_size", 11)
	_empty_label.add_theme_color_override("font_color", DETAIL_COLOR)
	_empty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty_label.focus_mode = Control.FOCUS_NONE
	add_child(_empty_label)

	_history_title = Label.new()
	_history_title.name = "AdvisorHistoryTitle"
	_history_title.add_theme_font_size_override("font_size", 13)
	_history_title.add_theme_color_override("font_color", TEXT_COLOR)
	_history_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_history_title.focus_mode = Control.FOCUS_NONE
	add_child(_history_title)

	_history_summary = Label.new()
	_history_summary.name = "AdvisorHistorySummary"
	_history_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_history_summary.add_theme_font_size_override("font_size", 11)
	_history_summary.add_theme_color_override("font_color", DETAIL_COLOR)
	_history_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_history_summary.focus_mode = Control.FOCUS_NONE
	add_child(_history_summary)

	for index in MAX_HISTORY_ROWS:
		var entry_button := Button.new()
		entry_button.name = "AdvisorHistoryRow%d" % (index + 1)
		entry_button.focus_mode = Control.FOCUS_ALL
		entry_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		entry_button.clip_text = true
		entry_button.mouse_filter = Control.MOUSE_FILTER_STOP
		entry_button.custom_minimum_size = Vector2(0.0, 24.0)
		entry_button.add_theme_font_size_override("font_size", 11)
		entry_button.add_theme_color_override("font_color", DETAIL_COLOR)
		entry_button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		entry_button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		entry_button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
		entry_button.add_theme_stylebox_override("normal", _row_style(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), 1))
		entry_button.add_theme_stylebox_override("hover", _row_style(Color(0.12, 0.15, 0.19, 0.5), Color(0.35, 0.42, 0.5, 0.8), 1))
		entry_button.add_theme_stylebox_override("pressed", _row_style(Color(0.08, 0.1, 0.14, 0.82), FOCUS_BORDER, 1))
		entry_button.add_theme_stylebox_override("focus", _row_style(FOCUS_FILL, FOCUS_BORDER, 2))
		entry_button.visible = false
		entry_button.pressed.connect(_on_history_row_pressed.bind(index))
		add_child(entry_button)
		_history_buttons.append(entry_button)
		_history_infos.append({})

	_history_empty = Label.new()
	_history_empty.name = "AdvisorHistoryEmpty"
	_history_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_history_empty.add_theme_font_size_override("font_size", 11)
	_history_empty.add_theme_color_override("font_color", DETAIL_COLOR)
	_history_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_history_empty.focus_mode = Control.FOCUS_NONE
	add_child(_history_empty)

	_clear_button = Button.new()
	_clear_button.name = "AdvisorHistoryClear"
	_clear_button.focus_mode = Control.FOCUS_ALL
	_clear_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_clear_button.clip_text = true
	_clear_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_clear_button.custom_minimum_size = Vector2(0.0, 26.0)
	_clear_button.add_theme_font_size_override("font_size", 11)
	_clear_button.add_theme_color_override("font_color", TEXT_COLOR)
	_clear_button.add_theme_color_override("font_focus_color", TEXT_COLOR)
	_clear_button.add_theme_color_override("font_hover_color", TEXT_COLOR)
	_clear_button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
	_clear_button.add_theme_stylebox_override("normal", _row_style(Color(0.0, 0.0, 0.0, 0.0), Color(0.35, 0.42, 0.5, 0.7), 1))
	_clear_button.add_theme_stylebox_override("hover", _row_style(Color(0.12, 0.15, 0.19, 0.65), Color(0.35, 0.42, 0.5, 0.9), 1))
	_clear_button.add_theme_stylebox_override("pressed", _row_style(Color(0.08, 0.1, 0.14, 0.82), FOCUS_BORDER, 1))
	_clear_button.add_theme_stylebox_override("focus", _row_style(FOCUS_FILL, FOCUS_BORDER, 2))
	_clear_button.pressed.connect(_on_clear_pressed)
	add_child(_clear_button)

	_muted_title = Label.new()
	_muted_title.name = "AdvisorMutedTitle"
	_muted_title.add_theme_font_size_override("font_size", 13)
	_muted_title.add_theme_color_override("font_color", TEXT_COLOR)
	_muted_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_muted_title.focus_mode = Control.FOCUS_NONE
	add_child(_muted_title)

	_muted_summary = Label.new()
	_muted_summary.name = "AdvisorMutedSummary"
	_muted_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_muted_summary.add_theme_font_size_override("font_size", 11)
	_muted_summary.add_theme_color_override("font_color", DETAIL_COLOR)
	_muted_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_muted_summary.focus_mode = Control.FOCUS_NONE
	add_child(_muted_summary)

	for index in MAX_MUTED_ROWS:
		var muted_button := Button.new()
		muted_button.name = "AdvisorMutedRow%d" % (index + 1)
		muted_button.focus_mode = Control.FOCUS_ALL
		muted_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		muted_button.clip_text = true
		muted_button.mouse_filter = Control.MOUSE_FILTER_STOP
		muted_button.custom_minimum_size = Vector2(0.0, 24.0)
		muted_button.add_theme_font_size_override("font_size", 11)
		muted_button.add_theme_color_override("font_color", TEXT_COLOR)
		muted_button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		muted_button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		muted_button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
		muted_button.add_theme_stylebox_override("normal", _row_style(Color(0.0, 0.0, 0.0, 0.0), Color(0.35, 0.42, 0.5, 0.55), 1))
		muted_button.add_theme_stylebox_override("hover", _row_style(Color(0.12, 0.15, 0.19, 0.5), Color(0.35, 0.42, 0.5, 0.8), 1))
		muted_button.add_theme_stylebox_override("pressed", _row_style(Color(0.08, 0.1, 0.14, 0.82), FOCUS_BORDER, 1))
		muted_button.add_theme_stylebox_override("focus", _row_style(FOCUS_FILL, FOCUS_BORDER, 2))
		muted_button.visible = false
		muted_button.pressed.connect(_on_muted_row_pressed.bind(index))
		add_child(muted_button)
		_muted_buttons.append(muted_button)
		_muted_infos.append({})

	_muted_empty = Label.new()
	_muted_empty.name = "AdvisorMutedEmpty"
	_muted_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_muted_empty.add_theme_font_size_override("font_size", 11)
	_muted_empty.add_theme_color_override("font_color", DETAIL_COLOR)
	_muted_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_muted_empty.focus_mode = Control.FOCUS_NONE
	add_child(_muted_empty)

	_unmute_all_button = Button.new()
	_unmute_all_button.name = "AdvisorMutedUnmuteAll"
	_unmute_all_button.focus_mode = Control.FOCUS_ALL
	_unmute_all_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_unmute_all_button.clip_text = true
	_unmute_all_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_unmute_all_button.custom_minimum_size = Vector2(0.0, 26.0)
	_unmute_all_button.add_theme_font_size_override("font_size", 11)
	_unmute_all_button.add_theme_color_override("font_color", TEXT_COLOR)
	_unmute_all_button.add_theme_color_override("font_focus_color", TEXT_COLOR)
	_unmute_all_button.add_theme_color_override("font_hover_color", TEXT_COLOR)
	_unmute_all_button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
	_unmute_all_button.add_theme_stylebox_override("normal", _row_style(Color(0.0, 0.0, 0.0, 0.0), Color(0.35, 0.42, 0.5, 0.7), 1))
	_unmute_all_button.add_theme_stylebox_override("hover", _row_style(Color(0.12, 0.15, 0.19, 0.65), Color(0.35, 0.42, 0.5, 0.9), 1))
	_unmute_all_button.add_theme_stylebox_override("pressed", _row_style(Color(0.08, 0.1, 0.14, 0.82), FOCUS_BORDER, 1))
	_unmute_all_button.add_theme_stylebox_override("focus", _row_style(FOCUS_FILL, FOCUS_BORDER, 2))
	_unmute_all_button.pressed.connect(_on_unmute_all_pressed)
	add_child(_unmute_all_button)

	_live = Label.new()
	_live.name = "AdvisorActionsA11y"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = 1
	add_child(_live)

	_refresh_labels()
	_refresh_history_ui()


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_labels()
	_refresh_history_ui()
	if _visible_count > 0:
		_refresh_live_region()


func _refresh_labels() -> void:
	var title: String = _t("base.ui.advisor.title", "Advisor actions")
	_title.text = title
	_title.accessibility_name = _clip(title, A11Y_NAME_LIMIT)
	_title.accessibility_description = _clip(
		_t(
			"base.ui.advisor.a11y.description",
			"Advisor actions. Arrows move, Enter acts, A acks, X dismisses, M mutes, Esc closes."
		),
		A11Y_DESCRIPTION_LIMIT
	)
	var hint: String = _t(
		"base.ui.advisor.hint",
		"Up/Down · Enter acts · A/pad X ack(saved) · X/Y dismiss(session) · M/pad MISC5 mute(saved) · Esc/B"
	)
	_hint.text = hint
	_hint.accessibility_name = _clip(hint, A11Y_NAME_LIMIT)
	_hint.accessibility_description = _clip(hint, A11Y_DESCRIPTION_LIMIT)
	accessibility_name = _clip(title, A11Y_NAME_LIMIT)
	accessibility_description = _title.accessibility_description
	_refresh_history_labels()
	_refresh_muted_labels()
	_refresh_empty_state()


func _refresh_history_labels() -> void:
	if _history_title == null:
		return
	var history_title: String = _t("base.ui.advisor.history.title", "Acknowledged history")
	_history_title.text = history_title
	_history_title.accessibility_name = _clip(history_title, A11Y_NAME_LIMIT)
	_history_title.accessibility_description = _clip(
		_t(
			"base.ui.advisor.history.a11y.description",
			"Recent saved acknowledgements and session-only dismissals for this profile."
		),
		A11Y_DESCRIPTION_LIMIT
	)
	_clear_button.text = _t("base.ui.advisor.history.clear", "Clear history")
	_clear_button.accessibility_name = _clip(_clear_button.text, A11Y_NAME_LIMIT)
	_clear_button.accessibility_description = _clip(
		_t(
			"base.ui.advisor.history.a11y.clear",
			"Clear saved acknowledgements, muted warnings, history, and session dismissals."
		),
		A11Y_DESCRIPTION_LIMIT
	)
	_history_empty.text = _t("base.ui.advisor.history.empty", "No advisor history yet.")
	_history_empty.accessibility_name = _clip(_history_empty.text, A11Y_NAME_LIMIT)
	_history_empty.accessibility_description = _clip(_history_empty.text, A11Y_DESCRIPTION_LIMIT)


func _refresh_muted_labels() -> void:
	if _muted_title == null:
		return
	var muted_title: String = _t("base.ui.advisor.muted.title", "Muted warnings")
	_muted_title.text = muted_title
	_muted_title.accessibility_name = _clip(muted_title, A11Y_NAME_LIMIT)
	_muted_title.accessibility_description = _clip(
		_t(
			"base.ui.advisor.muted.a11y.description",
			"Persisted muted advisor warnings for this profile. Activate a row to unmute it."
		),
		A11Y_DESCRIPTION_LIMIT
	)
	_muted_empty.text = _t("base.ui.advisor.muted.empty", "No muted warnings.")
	_muted_empty.accessibility_name = _clip(_muted_empty.text, A11Y_NAME_LIMIT)
	_muted_empty.accessibility_description = _clip(_muted_empty.text, A11Y_DESCRIPTION_LIMIT)
	_unmute_all_button.text = _t("base.ui.advisor.muted.unmute_all", "Unmute all")
	_unmute_all_button.accessibility_name = _clip(_unmute_all_button.text, A11Y_NAME_LIMIT)
	_unmute_all_button.accessibility_description = _clip(
		_t(
			"base.ui.advisor.muted.a11y.unmute_all",
			"Unmute all warnings without clearing saved acknowledgements or history."
		),
		A11Y_DESCRIPTION_LIMIT
	)


func _refresh_empty_state() -> void:
	if _empty_label == null:
		return
	_empty_label.visible = _visible_count == 0
	var text := ""
	if _muted_empty_state:
		text = _t("base.ui.advisor.mute_all_empty", "All active advice is muted. Unmute a warning below.")
	else:
		text = _t("base.ui.dashboard.body.no_advice", "No advice available.")
	_empty_label.text = text
	_empty_label.accessibility_name = _clip(text, A11Y_NAME_LIMIT)
	_empty_label.accessibility_description = _clip(text, A11Y_DESCRIPTION_LIMIT)


## Rewrite every row from one `city_advisor` message list and the read-only
## context the world gathered for this rebuild. Returns a snapshot for the
## smoke and does not allocate nodes after `_init()`.
func refresh(messages: Array, context: Dictionary = {}) -> Dictionary:
	_refresh_labels()
	_refresh_serial += 1
	_scan_cache = {"serial": _refresh_serial, "ready": false}
	_last_messages = messages.duplicate()
	_last_context = context
	var count := mini(messages.size(), MAX_ADVISOR_MESSAGES)
	var candidates: Array = []
	var active_keys: Dictionary = {}
	for index in count:
		var raw = messages[index]
		if not (raw is Dictionary):
			continue
		var message: Dictionary = raw
		var code := str(message.get("code", ""))
		var severity := str(message.get("severity", "info"))
		var fallback_title := _t("base.ui.dashboard.body.advisor_fallback", "Advisor")
		var title: String = str(_i18n.advisor_title(code, str(message.get("title", fallback_title)))) \
			if _i18n != null else str(message.get("title", fallback_title))
		var params = message.get("params", {})
		if not (params is Dictionary):
			params = {}
		var detail: String = str(_i18n.advisor_detail(code, str(message.get("detail", "")), params)) \
			if _i18n != null else str(message.get("detail", ""))
		var resolved := _resolve_target(code, context)
		var key := _warning_key(code, severity, resolved)
		active_keys[key] = true
		candidates.append({
			"code": code,
			"severity": severity,
			"title": title,
			"detail": detail,
			"resolved": resolved,
			"key": key,
		})
	# Re-arm any warning that is no longer present in the current report.
	for stale_key in _dismissed_keys.keys():
		if not active_keys.has(stale_key):
			_dismissed_keys.erase(stale_key)
	var acknowledged_pruned := false
	for stale_key in _acknowledged_keys.keys():
		if not active_keys.has(stale_key):
			_acknowledged_keys.erase(stale_key)
			acknowledged_pruned = true
	if acknowledged_pruned:
		_persist_history()
	_hidden_count = 0
	_visible_count = 0
	_muted_active_count = 0
	var dismiss_label: String = _t("base.ui.advisor.dismiss", "X dismiss")
	var dismiss_a11y: String = _t(
		"base.ui.advisor.a11y.dismiss",
		"Press X or pad Y to dismiss this warning for this session only."
	)
	var ack_label: String = _t("base.ui.advisor.ack", "A acknowledge")
	var ack_a11y: String = _t(
		"base.ui.advisor.a11y.ack",
		"Press A or pad X to acknowledge this warning for this profile."
	)
	var mute_label: String = _t("base.ui.advisor.mute", "M mute")
	var mute_a11y: String = _t(
		"base.ui.advisor.a11y.mute",
		"Press M or pad MISC5 to mute this warning for this profile."
	)
	for candidate in candidates:
		var candidate_key := str(candidate.get("key", ""))
		var is_muted := _muted_keys.has(candidate_key)
		if is_muted:
			_muted_active_count += 1
		if _dismissed_keys.has(candidate_key) or _acknowledged_keys.has(candidate_key) or is_muted:
			_hidden_count += 1
			continue
		if _visible_count >= MAX_ADVISOR_MESSAGES:
			break
		var index := _visible_count
		var button: Button = _rows[index]
		var ack_button: Button = _ack_buttons[index]
		var mute_button: Button = _mute_buttons[index]
		var code := str(candidate.get("code", ""))
		var severity := str(candidate.get("severity", "info"))
		var title := str(candidate.get("title", ""))
		var detail := str(candidate.get("detail", ""))
		var resolved: Dictionary = candidate.get("resolved", {})
		var action_label: String = NOT_AVAILABLE
		if bool(resolved.get("enabled", false)):
			action_label = _t(str(resolved.get("action_key", "")), str(resolved.get("action_fallback", "")))
		var row_text: String = "%s · %s · %s · %s · %s" % [title, action_label, ack_label, dismiss_label, mute_label]
		button.visible = true
		button.text = row_text
		button.add_theme_color_override(
			"font_color",
			_severity_color(severity) if bool(resolved.get("enabled", false)) else DETAIL_COLOR
		)
		button.add_theme_color_override(
			"font_focus_color",
			_severity_color(severity) if bool(resolved.get("enabled", false)) else DETAIL_COLOR
		)
		var a11y_name: String = _clip(
			_t("base.ui.advisor.a11y.row", "{title}: {action}", {
				"title": title,
				"action": action_label,
			}),
			A11Y_NAME_LIMIT
		)
		var action_desc: String = action_label if bool(resolved.get("enabled", false)) else NOT_AVAILABLE
		var a11y_desc: String = _clip(
			"%s %s %s %s %s" % [detail, action_desc, ack_a11y, dismiss_a11y, mute_a11y],
			A11Y_DESCRIPTION_LIMIT
		)
		button.accessibility_name = a11y_name
		button.accessibility_description = a11y_desc
		ack_button.visible = true
		ack_button.text = ack_label
		var ack_name: String = _clip(
			_t("base.ui.advisor.a11y.ack_row", "{title}: {ack}", {
				"title": title,
				"ack": ack_label,
			}),
			A11Y_NAME_LIMIT
		)
		ack_button.accessibility_name = ack_name
		ack_button.accessibility_description = _clip(ack_a11y, A11Y_DESCRIPTION_LIMIT)
		mute_button.visible = true
		mute_button.text = mute_label
		var mute_name: String = _clip(
			_t("base.ui.advisor.a11y.mute_row", "{title}: {mute}", {
				"title": title,
				"mute": mute_label,
			}),
			A11Y_NAME_LIMIT
		)
		mute_button.accessibility_name = mute_name
		mute_button.accessibility_description = _clip(mute_a11y, A11Y_DESCRIPTION_LIMIT)
		_infos[index] = {
			"index": index,
			"key": candidate_key,
			"code": code,
			"severity": severity,
			"title": title,
			"detail": detail,
			"family": str(resolved.get("family", "unknown")),
			"enabled": bool(resolved.get("enabled", false)),
			"action_label": action_label,
			"disabled_reason": NOT_AVAILABLE if not bool(resolved.get("enabled", false)) else "",
			"target": resolved.get("target", {}),
			"dismissible": true,
			"dismiss_label": dismiss_label,
			"dismiss_a11y": dismiss_a11y,
			"acknowledgeable": true,
			"ack_label": ack_label,
			"ack_a11y": ack_a11y,
			"ack_a11y_name": ack_name,
			"mutable": true,
			"mute_label": mute_label,
			"mute_a11y": mute_a11y,
			"mute_a11y_name": mute_name,
			"a11y_name": a11y_name,
			"a11y_description": a11y_desc,
		}
		_visible_count += 1
	for index in range(_visible_count, MAX_ADVISOR_MESSAGES):
		var button: Button = _rows[index]
		var ack_button: Button = _ack_buttons[index]
		var mute_button: Button = _mute_buttons[index]
		button.visible = false
		button.text = ""
		button.accessibility_name = ""
		button.accessibility_description = ""
		ack_button.visible = false
		ack_button.text = ""
		ack_button.accessibility_name = ""
		ack_button.accessibility_description = ""
		mute_button.visible = false
		mute_button.text = ""
		mute_button.accessibility_name = ""
		mute_button.accessibility_description = ""
		_infos[index] = {}
	_muted_empty_state = _visible_count == 0 and not candidates.is_empty() \
		and _muted_active_count == candidates.size()
	_refresh_empty_state()
	_refresh_history_ui()
	_refresh_live_region()
	return state()

func state() -> Dictionary:
	var rows: Array = []
	for index in _visible_count:
		rows.append((_infos[index] as Dictionary).duplicate(true))
	return {
		"count": _visible_count,
		"rows": rows,
		"hidden_count": _hidden_count,
		"dismissed_count": _dismissed_keys.size(),
		"dismissed_keys": dismissed_keys(),
		"acknowledged_count": _acknowledged_keys.size(),
		"acknowledged_keys": acknowledged_keys(),
		"muted_count": _muted_keys.size(),
		"muted_keys": muted_keys(),
		"muted_visible_count": _muted_visible_count,
		"muted_empty": _muted_empty_state,
		"history_count": _history_entries.size(),
		"history_visible_count": _history_visible_count,
		"history_path": _history_path,
		"history_load_status": _history_load_status,
		"history_persist_status": _history_persist_status,
		"last_dismissal": _last_dismissal.duplicate(true),
		"last_acknowledgement": _last_acknowledgement.duplicate(true),
		"last_mute": _last_mute.duplicate(true),
		"last_unmute_all": _last_unmute_all.duplicate(true),
	}


func count() -> int:
	return _visible_count


func title_text() -> String:
	return _title.text if _title != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func rows() -> Array[Button]:
	var visible: Array[Button] = []
	for index in _visible_count:
		visible.append(_rows[index])
	return visible


func row_button(index: int) -> Button:
	if index < 0 or index >= _visible_count:
		return null
	return _rows[index]


func ack_button(index: int) -> Button:
	if index < 0 or index >= _visible_count:
		return null
	return _ack_buttons[index]


func mute_button(index: int) -> Button:
	if index < 0 or index >= _visible_count:
		return null
	return _mute_buttons[index]


func row_info(index: int) -> Dictionary:
	if index < 0 or index >= _visible_count:
		return {}
	return (_infos[index] as Dictionary).duplicate(true)


func row_text(index: int) -> String:
	var button := row_button(index)
	return button.text if button != null else ""


func row_action_label(index: int) -> String:
	return str(row_info(index).get("action_label", ""))


func row_target(index: int) -> Dictionary:
	return row_info(index).get("target", {})


func row_enabled(index: int) -> bool:
	return bool(row_info(index).get("enabled", false))


func row_disabled_reason(index: int) -> String:
	return str(row_info(index).get("disabled_reason", ""))


func row_a11y_name(index: int) -> String:
	return str(row_info(index).get("a11y_name", ""))


func row_a11y_description(index: int) -> String:
	return str(row_info(index).get("a11y_description", ""))


func row_warning_key(index: int) -> String:
	return str(row_info(index).get("key", ""))


func row_dismissible(index: int) -> bool:
	return bool(row_info(index).get("dismissible", false))


func row_mutable(index: int) -> bool:
	return bool(row_info(index).get("mutable", false))


func dismiss_hint() -> String:
	return _t("base.ui.advisor.dismiss", "X dismiss")


func ack_hint() -> String:
	return _t("base.ui.advisor.ack", "A acknowledge")


func ack_label() -> String:
	return _t("base.ui.advisor.ack", "A acknowledge")


func mute_hint() -> String:
	return _t("base.ui.advisor.mute", "M mute")


func mute_label() -> String:
	return _t("base.ui.advisor.mute", "M mute")


func dismissed_count() -> int:
	return _dismissed_keys.size()


func hidden_count() -> int:
	return _hidden_count


func dismissed_keys() -> Array[String]:
	var keys: Array[String] = []
	for key in _dismissed_keys.keys():
		keys.append(str(key))
	keys.sort()
	return keys


func is_dismissed_key(key: String) -> bool:
	return _dismissed_keys.has(key)


func last_dismissal() -> Dictionary:
	return _last_dismissal.duplicate(true)


func acknowledged_count() -> int:
	return _acknowledged_keys.size()


func acknowledged_keys() -> Array[String]:
	var keys: Array[String] = []
	for key in _acknowledged_keys.keys():
		keys.append(str(key))
	keys.sort()
	return keys


func is_acknowledged_key(key: String) -> bool:
	return _acknowledged_keys.has(key)


func last_acknowledgement() -> Dictionary:
	return _last_acknowledgement.duplicate(true)


func muted_count() -> int:
	return _muted_keys.size()


func muted_keys() -> Array[String]:
	var keys: Array[String] = []
	for key in _muted_keys.keys():
		keys.append(str(key))
	keys.sort()
	return keys


func is_muted_key(key: String) -> bool:
	return _muted_keys.has(key)


func is_muted_empty_state() -> bool:
	return _muted_empty_state


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func empty_label_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func muted_title_text() -> String:
	return _muted_title.text if _muted_title != null else ""


func muted_summary_text() -> String:
	return _muted_summary.text if _muted_summary != null else ""


func muted_empty_text() -> String:
	return _muted_empty.text if _muted_empty != null else ""


func muted_visible_count() -> int:
	return _muted_visible_count


func muted_row_button(index: int) -> Button:
	if index < 0 or index >= _muted_visible_count:
		return null
	return _muted_buttons[index]


func muted_row_text(index: int) -> String:
	var button := muted_row_button(index)
	return button.text if button != null else ""


func muted_row_key(index: int) -> String:
	if index < 0 or index >= _muted_visible_count:
		return ""
	return str((_muted_infos[index] as Dictionary).get("key", ""))


func muted_row_a11y_name(index: int) -> String:
	if index < 0 or index >= _muted_visible_count:
		return ""
	return str((_muted_infos[index] as Dictionary).get("a11y_name", ""))


func muted_row_a11y_description(index: int) -> String:
	if index < 0 or index >= _muted_visible_count:
		return ""
	return str((_muted_infos[index] as Dictionary).get("a11y_description", ""))


func unmute_all_button() -> Button:
	return _unmute_all_button


func unmute_all_button_text() -> String:
	return _unmute_all_button.text if _unmute_all_button != null else ""


func last_mute() -> Dictionary:
	return _last_mute.duplicate(true)


func last_unmute_all() -> Dictionary:
	return _last_unmute_all.duplicate(true)


func history_path() -> String:
	return _history_path


func history_load_status() -> String:
	return _history_load_status


func history_persist_status() -> String:
	return _history_persist_status


func history_entries() -> Array:
	return _history_entries.duplicate(true)


func history_count() -> int:
	return _history_entries.size()


func history_visible_count() -> int:
	return _history_visible_count


func history_title_text() -> String:
	return _history_title.text if _history_title != null else ""


func history_summary_text() -> String:
	return _history_summary.text if _history_summary != null else ""


func history_empty_text() -> String:
	return _history_empty.text if _history_empty != null else ""


func clear_button() -> Button:
	return _clear_button


func clear_button_text() -> String:
	return _clear_button.text if _clear_button != null else ""


func history_row_button(index: int) -> Button:
	if index < 0 or index >= _history_visible_count:
		return null
	return _history_buttons[index]


func history_row_text(index: int) -> String:
	var button := history_row_button(index)
	return button.text if button != null else ""


func history_row_a11y_name(index: int) -> String:
	if index < 0 or index >= _history_visible_count:
		return ""
	return str((_history_infos[index] as Dictionary).get("a11y_name", ""))


func history_row_a11y_description(index: int) -> String:
	if index < 0 or index >= _history_visible_count:
		return ""
	return str((_history_infos[index] as Dictionary).get("a11y_description", ""))


func live_text() -> String:
	return _live.text if _live != null else ""


func focus_first() -> bool:
	if _visible_count <= 0:
		return false
	_rows[0].grab_focus()
	return _rows[0].has_focus()


func focus_last() -> bool:
	if _visible_count <= 0:
		return false
	var row: Button = _rows[_visible_count - 1]
	row.grab_focus()
	return row.has_focus()


func focus_index(index: int) -> bool:
	if index < 0 or index >= _visible_count:
		return false
	_rows[index].grab_focus()
	return _rows[index].has_focus()


func focus_ack_index(index: int) -> bool:
	if index < 0 or index >= _visible_count:
		return false
	_ack_buttons[index].grab_focus()
	return _ack_buttons[index].has_focus()


func focus_mute_index(index: int) -> bool:
	if index < 0 or index >= _visible_count:
		return false
	_mute_buttons[index].grab_focus()
	return _mute_buttons[index].has_focus()


func has_row_focus() -> bool:
	for index in _visible_count:
		if _rows[index].has_focus() or _ack_buttons[index].has_focus() \
				or _mute_buttons[index].has_focus():
			return true
	return false


func has_ack_focus() -> bool:
	for index in _visible_count:
		if _ack_buttons[index].has_focus():
			return true
	return false


func has_mute_focus() -> bool:
	for index in _visible_count:
		if _mute_buttons[index].has_focus():
			return true
	return false


func focused_index() -> int:
	for index in _visible_count:
		if _rows[index].has_focus() or _ack_buttons[index].has_focus() \
				or _mute_buttons[index].has_focus():
			return index
	return -1


func focused_ack_index() -> int:
	for index in _visible_count:
		if _ack_buttons[index].has_focus():
			return index
	return -1


func focused_mute_index() -> int:
	for index in _visible_count:
		if _mute_buttons[index].has_focus():
			return index
	return -1


func focus_history_position(position: int) -> bool:
	if position < 0 or position > _history_visible_count:
		return false
	var target: Button = _clear_button if position == _history_visible_count \
		else _history_buttons[position]
	if target == null or not target.visible:
		return false
	target.grab_focus()
	return target.has_focus()


func focus_history_first() -> bool:
	return focus_history_position(0)


func focus_clear() -> bool:
	return focus_history_position(_history_visible_count)


func has_clear_focus() -> bool:
	return _clear_button != null and _clear_button.has_focus()


func has_history_row_focus() -> bool:
	for index in _history_visible_count:
		if _history_buttons[index].has_focus():
			return true
	return false


func history_control_position() -> int:
	for index in _history_visible_count:
		if _history_buttons[index].has_focus():
			return index
	if has_clear_focus():
		return _history_visible_count
	return -1


func has_history_control_focus() -> bool:
	return history_control_position() >= 0


func focus_muted_position(position: int) -> bool:
	if position < 0 or position > _muted_visible_count:
		return false
	var target: Button = _unmute_all_button if position == _muted_visible_count \
		else _muted_buttons[position]
	if target == null or not target.visible:
		return false
	target.grab_focus()
	return target.has_focus()


func focus_muted_first() -> bool:
	return focus_muted_position(0)


func focus_unmute_all() -> bool:
	return focus_muted_position(_muted_visible_count)


func has_unmute_all_focus() -> bool:
	return _unmute_all_button != null and _unmute_all_button.has_focus()


func has_muted_row_focus() -> bool:
	for index in _muted_visible_count:
		if _muted_buttons[index].has_focus():
			return true
	return false


func muted_control_position() -> int:
	for index in _muted_visible_count:
		if _muted_buttons[index].has_focus():
			return index
	if has_unmute_all_focus():
		return _muted_visible_count
	return -1


func has_muted_control_focus() -> bool:
	return muted_control_position() >= 0


func has_any_control_focus() -> bool:
	return has_row_focus() or has_history_control_focus() \
		or has_muted_control_focus()


func move_focus(step: int) -> int:
	if _visible_count <= 0:
		return -1
	var index := focused_index()
	if index < 0:
		index = 0 if step >= 0 else _visible_count - 1
	else:
		index = posmod(index + step, _visible_count)
	_rows[index].grab_focus()
	return index


func _move_focus_column(step: int, column: String = "row") -> int:
	if _visible_count <= 0:
		return -1
	var index := focused_index()
	if index < 0:
		index = 0 if step >= 0 else _visible_count - 1
	else:
		index = posmod(index + step, _visible_count)
	if column == "ack":
		_ack_buttons[index].grab_focus()
	elif column == "mute":
		_mute_buttons[index].grab_focus()
	else:
		_rows[index].grab_focus()
	return index


func _move_history_focus(step: int) -> int:
	var count := _history_visible_count + 1
	var position := history_control_position()
	if position < 0:
		position = 0 if step >= 0 else count - 1
	else:
		position = posmod(position + step, count)
	focus_history_position(position)
	return position


func _move_muted_focus(step: int) -> int:
	var count := _muted_visible_count + 1
	var position := muted_control_position()
	if position < 0:
		position = 0 if step >= 0 else count - 1
	else:
		position = posmod(position + step, count)
	focus_muted_position(position)
	return position


## Pad actions the section owns while one of its rows or history/clear controls
## has focus. Cancel falls through so B closes the dashboard like other panels.
func handle_pad(action: String) -> bool:
	if has_history_control_focus():
		match action:
			"ui_up":
				_move_history_focus(-1)
				return true
			"ui_down":
				_move_history_focus(1)
				return true
			"ui_accept":
				return handle_history_accept()
			"ui_left", "ui_right":
				return true
		return false
	if has_muted_control_focus():
		match action:
			"ui_up":
				_move_muted_focus(-1)
				return true
			"ui_down":
				_move_muted_focus(1)
				return true
			"ui_accept":
				return handle_muted_accept()
			"ui_left", "ui_right":
				return true
		return false
	if not has_row_focus():
		return false
	match action:
		"ui_up":
			_move_focus_column(-1, "ack" if has_ack_focus() else ("mute" if has_mute_focus() else "row"))
			return true
		"ui_down":
			_move_focus_column(1, "ack" if has_ack_focus() else ("mute" if has_mute_focus() else "row"))
			return true
		"ui_left":
			var index := focused_index()
			if index < 0:
				return true
			if has_mute_focus():
				_ack_buttons[index].grab_focus()
			elif has_ack_focus():
				_rows[index].grab_focus()
			else:
				_mute_buttons[index].grab_focus()
			return true
		"ui_right":
			var index := focused_index()
			if index < 0:
				return true
			if has_ack_focus():
				_mute_buttons[index].grab_focus()
			elif has_mute_focus():
				_rows[index].grab_focus()
			else:
				_ack_buttons[index].grab_focus()
			return true
		"ui_accept":
			return handle_accept()
	return false


func handle_accept() -> bool:
	if has_history_control_focus():
		return handle_history_accept()
	if has_muted_control_focus():
		return handle_muted_accept()
	if has_ack_focus():
		return acknowledge_focused()
	if has_mute_focus():
		return mute_focused()
	if not has_row_focus():
		return false
	activate_focused()
	return true


func handle_history_accept() -> bool:
	if has_clear_focus():
		return clear_history()
	if has_history_row_focus():
		# Read-only history rows swallow activation without mutating anything.
		return true
	return false


func handle_muted_accept() -> bool:
	if has_unmute_all_focus():
		return unmute_all()
	if has_muted_row_focus():
		return unmute_index(muted_control_position())
	return false


## Activate the focused main row. A disabled row is a strict no-op. Returns
## true only when an enabled action was emitted.
func activate_focused() -> bool:
	var index := focused_index()
	if index < 0 or has_ack_focus():
		return false
	return _activate_row(index)


func _activate_row(index: int) -> bool:
	if index < 0 or index >= _visible_count:
		return false
	var info: Dictionary = _infos[index]
	if not bool(info.get("enabled", false)):
		return false
	var target: Dictionary = info.get("target", {})
	if target.is_empty():
		return false
	action_requested.emit(target.duplicate(true))
	return true


## Suppress the focused warning for this session/city. Returns true only when
## a visible row was removed; the row list is rebuilt from the cached report so
## focus can land on the replacement row immediately.
func dismiss_focused() -> bool:
	if not has_row_focus():
		return false
	var index := focused_index()
	if index < 0:
		return false
	return dismiss_index(index)


func dismiss_index(index: int) -> bool:
	if index < 0 or index >= _visible_count:
		return false
	var info: Dictionary = _infos[index]
	var key := str(info.get("key", ""))
	if key.is_empty():
		return false
	var title := str(info.get("title", ""))
	var code := str(info.get("code", ""))
	var had_focus := _rows[index].has_focus() or _ack_buttons[index].has_focus() \
		or _mute_buttons[index].has_focus()
	_dismissed_keys[key] = true
	_record_history("dismiss", key)
	_persist_history()
	_last_dismissal = {
		"ok": true,
		"key": key,
		"code": code,
		"title": title,
		"index": index,
		"persisted": false,
		"session_only": true,
	}
	refresh(_last_messages, _last_context)
	_last_dismissal["remaining"] = _visible_count
	_last_dismissal["hidden_count"] = _hidden_count
	if had_focus:
		if _visible_count > 0:
			var next_index := mini(index, _visible_count - 1)
			_rows[next_index].grab_focus()
		else:
			_release_focus()
	_announce_dismissal(title)
	dismissed.emit(key, index, _visible_count)
	return true


func handle_dismiss() -> bool:
	return dismiss_focused()


func acknowledge_focused() -> bool:
	if not has_row_focus():
		return false
	var index := focused_index()
	if index < 0:
		return false
	return acknowledge_index(index)


## Persist the focused warning's stable key for this profile and hide it until
## the warning leaves the report. Photo-mode refusal lives in the world guard.
func acknowledge_index(index: int) -> bool:
	if index < 0 or index >= _visible_count:
		return false
	var info: Dictionary = _infos[index]
	var key := str(info.get("key", ""))
	if key.is_empty():
		return false
	var clean_key := AdvisorHistory.sanitize_key(key)
	if clean_key.is_empty() or not AdvisorHistory.is_known_key(clean_key):
		return false
	var title := str(info.get("title", ""))
	var code := str(info.get("code", ""))
	var had_focus := _rows[index].has_focus() or _ack_buttons[index].has_focus() \
		or _mute_buttons[index].has_focus()
	var previous_ack: Dictionary = _acknowledged_keys.duplicate()
	var previous_history: Array = _history_entries.duplicate(true)
	_acknowledged_keys[clean_key] = true
	_record_history("ack", clean_key)
	_last_acknowledgement = {
		"ok": true,
		"persisted": false,
		"key": clean_key,
		"code": code,
		"title": title,
		"index": index,
	}
	if not _persist_history():
		_acknowledged_keys = previous_ack
		_history_entries = previous_history
		_last_acknowledgement = {
			"ok": false, "persisted": false, "key": clean_key,
			"code": code, "title": title, "index": index,
			"error": str(_last_persist.get("status", "")),
		}
		return false
	_last_acknowledgement["persisted"] = true
	_last_acknowledgement["path"] = _history_path
	refresh(_last_messages, _last_context)
	_last_acknowledgement["remaining"] = _visible_count
	_last_acknowledgement["hidden_count"] = _hidden_count
	if had_focus:
		if _visible_count > 0:
			var next_index := mini(index, _visible_count - 1)
			_rows[next_index].grab_focus()
		else:
			_release_focus()
	_announce_acknowledgement(title)
	acknowledged.emit(clean_key, index, _visible_count)
	history_changed.emit()
	return true


func handle_acknowledge() -> bool:
	return acknowledge_focused()


func handle_mute() -> bool:
	return mute_focused()


func mute_focused() -> bool:
	if not has_row_focus():
		return false
	var index := focused_index()
	if index < 0:
		return false
	return mute_index(index)


## Persist the focused warning's stable key as muted for this profile and hide
## it from the active list until Unmute/Unmute all/Clear history. Independent of
## acknowledgements, session dismissals, and recent history. Photo-mode refusal
## lives in the world guard.
func mute_index(index: int) -> bool:
	if index < 0 or index >= _visible_count:
		return false
	var info: Dictionary = _infos[index]
	var key := str(info.get("key", ""))
	if key.is_empty():
		return false
	var clean_key := AdvisorHistory.sanitize_key(key)
	if clean_key.is_empty() or not AdvisorHistory.is_known_key(clean_key):
		return false
	var title := str(info.get("title", ""))
	var code := str(info.get("code", ""))
	if not _muted_keys.has(clean_key) \
			and _muted_keys.size() >= AdvisorHistory.MAX_MUTED:
		_last_mute = {
			"ok": false, "persisted": false, "key": clean_key,
			"code": code, "title": title, "index": index,
			"error": "mute_limit",
		}
		return false
	var had_focus := _rows[index].has_focus() or _ack_buttons[index].has_focus() \
		or _mute_buttons[index].has_focus()
	var previous_muted: Dictionary = _muted_keys.duplicate()
	_muted_keys[clean_key] = true
	_last_mute = {
		"ok": true, "persisted": false, "key": clean_key,
		"code": code, "title": title, "index": index,
	}
	if not _persist_history():
		_muted_keys = previous_muted
		_last_mute = {
			"ok": false, "persisted": false, "key": clean_key,
			"code": code, "title": title, "index": index,
			"error": str(_last_persist.get("status", "")),
		}
		return false
	_last_mute["persisted"] = true
	_last_mute["path"] = _history_path
	refresh(_last_messages, _last_context)
	_last_mute["remaining"] = _visible_count
	_last_mute["hidden_count"] = _hidden_count
	if had_focus:
		if _visible_count > 0:
			var next_index := mini(index, _visible_count - 1)
			_rows[next_index].grab_focus()
		elif _muted_visible_count > 0:
			focus_muted_first()
		else:
			_release_focus()
	_announce_mute(title)
	muted.emit(clean_key, index, _visible_count)
	history_changed.emit()
	return true


## Remove one persisted mute by its position in the visible muted list.
func unmute_index(index: int) -> bool:
	if index < 0 or index >= _muted_visible_count:
		return false
	var info: Dictionary = _muted_infos[index]
	var key := str(info.get("key", ""))
	if key.is_empty() or not _muted_keys.has(key):
		return false
	var title := str(info.get("title", ""))
	var had_focus := _muted_buttons[index].has_focus()
	var previous_muted: Dictionary = _muted_keys.duplicate()
	_muted_keys.erase(key)
	if not _persist_history():
		_muted_keys = previous_muted
		return false
	if _last_messages.is_empty():
		_hidden_count = 0
		_muted_active_count = 0
		_muted_empty_state = false
		_refresh_history_ui()
		_refresh_empty_state()
	else:
		refresh(_last_messages, _last_context)
	if had_focus:
		if _muted_visible_count > 0:
			focus_muted_position(mini(index, _muted_visible_count - 1))
		elif not focus_unmute_all():
			_release_focus()
	_announce_unmuted(title)
	history_changed.emit()
	return true


## Clear every persisted mute for the profile without touching acknowledgements,
## recent history, or session dismissals.
func unmute_all() -> bool:
	if _muted_keys.is_empty():
		return false
	var had_focus := has_muted_control_focus()
	var previous_muted: Dictionary = _muted_keys.duplicate()
	var previous_count := _muted_keys.size()
	_muted_keys.clear()
	_last_unmute_all = {"ok": false, "persisted": false, "count": previous_count}
	if not _persist_history():
		_muted_keys = previous_muted
		_last_unmute_all = {
			"ok": false, "persisted": false, "count": previous_count,
			"error": str(_last_persist.get("status", "")),
		}
		return false
	_last_unmute_all = {
		"ok": true, "persisted": true, "count": previous_count,
		"path": _history_path,
	}
	if _last_messages.is_empty():
		_hidden_count = 0
		_muted_active_count = 0
		_muted_empty_state = false
		_refresh_history_ui()
		_refresh_empty_state()
		_refresh_live_region()
	else:
		refresh(_last_messages, _last_context)
	_last_unmute_all["remaining"] = _visible_count
	if had_focus:
		if not focus_unmute_all():
			_release_focus()
	_announce_unmuted_all()
	history_changed.emit()
	return true


## Drop every session suppression and re-show rows from the last report.
## Session-only; persisted acknowledgements and history are untouched.
func reset_dismissals() -> void:
	_dismissed_keys.clear()
	_last_dismissal = {}
	if _last_messages.is_empty():
		_hidden_count = 0
		_muted_active_count = 0
		_muted_empty_state = false
		_refresh_empty_state()
		_refresh_live_region()
		return
	var had_focus := has_row_focus()
	var focus_index := focused_index()
	refresh(_last_messages, _last_context)
	if had_focus and _visible_count > 0:
		_rows[clampi(focus_index, 0, _visible_count - 1)].grab_focus()


## Explicit clear path: remove the per-profile file and drop persisted
## acknowledgements, recent history, and session dismissals, re-showing rows.
func clear_history() -> bool:
	var had_clear := has_clear_focus()
	var had_history := has_history_row_focus()
	var had_muted := has_muted_control_focus()
	var had_row := has_row_focus()
	var focus_index := focused_index()
	_dismissed_keys.clear()
	_acknowledged_keys.clear()
	_muted_keys.clear()
	_history_entries.clear()
	_last_dismissal = {}
	_last_acknowledgement = {}
	_last_mute = {}
	_last_unmute_all = {}
	var cleared := AdvisorHistory.clear(_history_path)
	_last_persist = cleared.duplicate(true)
	_history_load_status = "missing"
	_history_persist_status = "cleared"
	if not bool(cleared.get("ok", false)):
		_history_persist_status = "clear_error"
	if _last_messages.is_empty():
		_hidden_count = 0
		_muted_active_count = 0
		_muted_empty_state = false
		_refresh_history_ui()
		_refresh_empty_state()
		_refresh_live_region()
	else:
		refresh(_last_messages, _last_context)
	if had_clear:
		_clear_button.grab_focus()
	elif had_history or had_muted or had_row:
		if _visible_count > 0:
			_rows[clampi(maxi(focus_index, 0), 0, _visible_count - 1)].grab_focus()
		else:
			_clear_button.grab_focus()
	_announce_history_cleared()
	history_changed.emit()
	return bool(cleared.get("ok", false))


## New City isolation: forget session and persisted history for this profile
## without writing a new file. Session-only name kept separate from clear's UI
## announcement/focus path.
func reset_history_for_new_city() -> void:
	_dismissed_keys.clear()
	_acknowledged_keys.clear()
	_muted_keys.clear()
	_history_entries.clear()
	_last_dismissal = {}
	_last_acknowledgement = {}
	_last_mute = {}
	_last_unmute_all = {}
	_last_persist = AdvisorHistory.clear(_history_path)
	_history_load_status = "missing"
	_history_persist_status = "cleared"
	if _last_messages.is_empty():
		_hidden_count = 0
		_muted_active_count = 0
		_muted_empty_state = false
		_refresh_history_ui()
		_refresh_empty_state()
		_refresh_live_region()
	else:
		refresh(_last_messages, _last_context)


## Reload the active profile's file from disk (new world/panel uses this at
## construction; exposed for deterministic reload/isolation coverage).
func reload_history() -> Dictionary:
	_load_history_state()
	if _last_messages.is_empty():
		_hidden_count = 0
		_muted_active_count = 0
		_muted_empty_state = false
		_refresh_history_ui()
		_refresh_empty_state()
		_refresh_live_region()
	else:
		refresh(_last_messages, _last_context)
	return state()


func _load_history_state() -> void:
	_history_path = Profile.advisor_history_path()
	var loaded: Dictionary = AdvisorHistory.load_state(_history_path)
	_history_load_status = str(loaded.get("status", "missing"))
	_acknowledged_keys.clear()
	for raw_key in loaded.get("acknowledged", []):
		var key := str(raw_key)
		if not key.is_empty():
			_acknowledged_keys[key] = true
	_muted_keys.clear()
	for raw_key in loaded.get("muted", []):
		var key := str(raw_key)
		if not key.is_empty():
			_muted_keys[key] = true
	_history_entries.clear()
	for raw_entry in loaded.get("history", []):
		if raw_entry is Dictionary:
			_history_entries.append((raw_entry as Dictionary).duplicate(true))


func _persist_history() -> bool:
	var result: Dictionary = AdvisorHistory.save_state(
		acknowledged_keys(), _history_entries, _history_path, muted_keys()
	)
	_last_persist = result.duplicate(true)
	_history_persist_status = str(result.get("status", ""))
	return bool(result.get("ok", false))


func _record_history(action: String, key: String) -> void:
	var entry: Dictionary = AdvisorHistory.entry_for(action, key)
	if entry.is_empty():
		return
	var next: Array = [entry]
	for raw in _history_entries:
		if not (raw is Dictionary):
			continue
		var existing: Dictionary = raw
		if str(existing.get("action", "")) == action \
				and str(existing.get("key", "")) == key:
			continue
		next.append(existing)
		if next.size() >= AdvisorHistory.MAX_HISTORY:
			break
	_history_entries = next


func _history_action_label(action: String) -> String:
	if action == "ack":
		return _t("base.ui.advisor.history.action.ack", "Acknowledged (saved)")
	if action == "dismiss":
		return _t("base.ui.advisor.history.action.dismiss", "Dismissed (session)")
	return action


func _history_title_for_code(code: String) -> String:
	if _i18n != null:
		var title: String = str(_i18n.advisor_title(code, ""))
		if not title.is_empty():
			return title
	return code


func _severity_label(severity: String) -> String:
	match severity:
		"critical":
			return _t("base.ui.advisor.severity.critical", "Critical")
		"warning":
			return _t("base.ui.advisor.severity.warning", "Warning")
		"info":
			return _t("base.ui.advisor.severity.info", "Info")
	return severity


func _refresh_history_ui() -> void:
	if _history_title == null:
		return
	var persisted_count := _acknowledged_keys.size()
	var event_count := _history_entries.size()
	var summary_text: String = _t(
		"base.ui.advisor.history.summary",
		"Saved acknowledgements: {persisted} · History: {events}/{cap}",
		{
			"persisted": _i18n.format_int(persisted_count) if _i18n != null else str(persisted_count),
			"events": _i18n.format_int(event_count) if _i18n != null else str(event_count),
			"cap": str(AdvisorHistory.MAX_HISTORY),
		}
	)
	_history_summary.text = summary_text
	_history_summary.accessibility_name = _clip(summary_text, A11Y_NAME_LIMIT)
	_history_summary.accessibility_description = _clip(summary_text, A11Y_DESCRIPTION_LIMIT)
	_history_empty.visible = event_count == 0
	_history_visible_count = mini(event_count, MAX_HISTORY_ROWS)
	for index in MAX_HISTORY_ROWS:
		var button: Button = _history_buttons[index]
		if index < _history_visible_count:
			var raw_entry = _history_entries[index]
			if not (raw_entry is Dictionary):
				button.visible = false
				_history_infos[index] = {}
				continue
			var entry: Dictionary = raw_entry
			var action := str(entry.get("action", ""))
			var code := str(entry.get("code", AdvisorHistory.key_code(str(entry.get("key", "")))))
			var severity := str(entry.get(
				"severity", AdvisorHistory.key_severity(str(entry.get("key", "")))
			))
			var title := _history_title_for_code(code)
			var action_label := _history_action_label(action)
			var severity_label := _severity_label(severity)
			var row_text: String = _t(
				"base.ui.advisor.history.row",
				"{action} · {title} · {severity}",
				{"action": action_label, "title": title, "severity": severity_label}
			)
			button.visible = true
			button.text = row_text
			var a11y_name: String = _clip(
				_t("base.ui.advisor.history.a11y.row", "{action}: {title}, {severity}", {
					"action": action_label,
					"title": title,
					"severity": severity_label,
				}),
				A11Y_NAME_LIMIT
			)
			var a11y_desc: String = _clip(
				_t(
					"base.ui.advisor.history.a11y.row_desc",
					"Read-only history entry for {key}.",
					{"key": str(entry.get("key", ""))}
				),
				A11Y_DESCRIPTION_LIMIT
			)
			button.accessibility_name = a11y_name
			button.accessibility_description = a11y_desc
			_history_infos[index] = {
				"action": action,
				"key": str(entry.get("key", "")),
				"code": code,
				"severity": severity,
				"title": title,
				"action_label": action_label,
				"severity_label": severity_label,
				"a11y_name": a11y_name,
				"a11y_description": a11y_desc,
			}
		else:
			button.visible = false
			button.text = ""
			button.accessibility_name = ""
			button.accessibility_description = ""
			_history_infos[index] = {}
	if _clear_button != null:
		_clear_button.visible = true
	_refresh_history_labels()
	_refresh_muted_ui()


func _refresh_muted_ui() -> void:
	if _muted_title == null:
		return
	var keys := muted_keys()
	var count := keys.size()
	var summary_text: String = _t(
		"base.ui.advisor.muted.summary",
		"Muted warnings: {muted}/{cap}",
		{
			"muted": _i18n.format_int(count) if _i18n != null else str(count),
			"cap": str(AdvisorHistory.MAX_MUTED),
		}
	)
	_muted_summary.text = summary_text
	_muted_summary.accessibility_name = _clip(summary_text, A11Y_NAME_LIMIT)
	_muted_summary.accessibility_description = _clip(summary_text, A11Y_DESCRIPTION_LIMIT)
	_muted_empty.visible = count == 0
	_muted_visible_count = mini(count, MAX_MUTED_ROWS)
	for index in MAX_MUTED_ROWS:
		var button: Button = _muted_buttons[index]
		if index < _muted_visible_count:
			var key := keys[index]
			var code := AdvisorHistory.key_code(key)
			var severity := AdvisorHistory.key_severity(key)
			var title := _history_title_for_code(code)
			var action_label: String = _t("base.ui.advisor.muted.unmute", "Unmute")
			var severity_label := _severity_label(severity)
			var row_text: String = _t(
				"base.ui.advisor.muted.row",
				"Unmute · {title} · {severity}",
				{"title": title, "severity": severity_label}
			)
			button.visible = true
			button.text = row_text
			var a11y_name: String = _clip(
				_t("base.ui.advisor.muted.a11y.row", "Unmute warning: {title}, {severity}", {
					"title": title,
					"severity": severity_label,
				}),
				A11Y_NAME_LIMIT
			)
			var a11y_desc: String = _clip(
				_t(
					"base.ui.advisor.muted.a11y.row_desc",
					"Unmute {key} for this profile.",
					{"key": key}
				),
				A11Y_DESCRIPTION_LIMIT
			)
			button.accessibility_name = a11y_name
			button.accessibility_description = a11y_desc
			_muted_infos[index] = {
				"index": index,
				"key": key,
				"code": code,
				"severity": severity,
				"title": title,
				"action_label": action_label,
				"severity_label": severity_label,
				"a11y_name": a11y_name,
				"a11y_description": a11y_desc,
			}
		else:
			button.visible = false
			button.text = ""
			button.accessibility_name = ""
			button.accessibility_description = ""
			_muted_infos[index] = {}
	if _unmute_all_button != null:
		_unmute_all_button.visible = true
	_refresh_muted_labels()


func _release_focus() -> void:
	for row in _rows:
		if row.has_focus():
			row.release_focus()
	for ack in _ack_buttons:
		if ack.has_focus():
			ack.release_focus()
	for mute_button in _mute_buttons:
		if mute_button.has_focus():
			mute_button.release_focus()
	for history_button in _history_buttons:
		if history_button.has_focus():
			history_button.release_focus()
	for muted_button in _muted_buttons:
		if muted_button.has_focus():
			muted_button.release_focus()
	if _clear_button != null and _clear_button.has_focus():
		_clear_button.release_focus()
	if _unmute_all_button != null and _unmute_all_button.has_focus():
		_unmute_all_button.release_focus()


func _announce_dismissal(title: String) -> void:
	if _live == null:
		return
	var text := ""
	if _visible_count > 0:
		var first: Dictionary = _infos[0]
		text = _t(
			"base.ui.advisor.dismissed",
			"Dismissed {title}. {count} active advice · {first}",
			{
				"title": title,
				"count": _i18n.format_int(_visible_count) if _i18n != null else str(_visible_count),
				"first": str(first.get("title", "")),
			}
		)
	else:
		text = _t(
			"base.ui.advisor.dismissed_empty",
			"Dismissed {title}. No active advice.",
			{"title": title}
		)
	_set_live_announcement(text)


func _announce_acknowledgement(title: String) -> void:
	if _live == null:
		return
	var text := ""
	if _visible_count > 0:
		var first: Dictionary = _infos[0]
		text = _t(
			"base.ui.advisor.acknowledged",
			"Acknowledged {title} (saved). {count} active advice · {first}",
			{
				"title": title,
				"count": _i18n.format_int(_visible_count) if _i18n != null else str(_visible_count),
				"first": str(first.get("title", "")),
			}
		)
	else:
		text = _t(
			"base.ui.advisor.acknowledged_empty",
			"Acknowledged {title} (saved). No active advice.",
			{"title": title}
		)
	_set_live_announcement(text)


func _announce_mute(title: String) -> void:
	if _live == null:
		return
	var text := ""
	if _visible_count > 0:
		var first: Dictionary = _infos[0]
		text = _t(
			"base.ui.advisor.muted_live",
			"Muted {title} (saved). {count} active · {first}",
			{
				"title": title,
				"count": _i18n.format_int(_visible_count) if _i18n != null else str(_visible_count),
				"first": str(first.get("title", "")),
			}
		)
	elif _muted_empty_state:
		text = _t(
			"base.ui.advisor.muted_live_all",
			"Muted {title} (saved). All active advice is muted.",
			{"title": title}
		)
	else:
		text = _t(
			"base.ui.advisor.muted_live_empty",
			"Muted {title} (saved). No active advice.",
			{"title": title}
		)
	_set_live_announcement(text)


func _announce_unmuted(title: String) -> void:
	if _live == null:
		return
	var text := ""
	if _visible_count > 0:
		var first: Dictionary = _infos[0]
		text = _t(
			"base.ui.advisor.unmuted",
			"Unmuted {title}. {count} active · {first}",
			{
				"title": title,
				"count": _i18n.format_int(_visible_count) if _i18n != null else str(_visible_count),
				"first": str(first.get("title", "")),
			}
		)
	else:
		text = _t("base.ui.advisor.unmuted_empty", "Unmuted {title}.", {"title": title})
	_set_live_announcement(text)


func _announce_unmuted_all() -> void:
	if _live == null:
		return
	_set_live_announcement(
		_t("base.ui.advisor.muted.unmuted_all", "All advisor warnings unmuted.")
	)


func _announce_history_cleared() -> void:
	if _live == null:
		return
	_set_live_announcement(_t("base.ui.advisor.history.cleared", "Advisor history cleared."))


func _set_live_announcement(text: String) -> void:
	if _live == null:
		return
	_live.text = _clip(text, A11Y_LIVE_LIMIT)
	_live.accessibility_name = _clip(
		_t("base.ui.advisor.a11y.title", "Advisor actions"),
		A11Y_NAME_LIMIT
	)
	_live.accessibility_description = _live.text


func _on_row_pressed(index: int) -> void:
	if index < 0 or index >= _visible_count:
		return
	_rows[index].grab_focus()
	_activate_row(index)


func _on_ack_pressed(index: int) -> void:
	if index < 0 or index >= _visible_count:
		return
	_ack_buttons[index].grab_focus()
	acknowledge_index(index)


func _on_mute_pressed(index: int) -> void:
	if index < 0 or index >= _visible_count:
		return
	_mute_buttons[index].grab_focus()
	mute_index(index)


func _on_history_row_pressed(index: int) -> void:
	if index < 0 or index >= _history_visible_count:
		return
	_history_buttons[index].grab_focus()


func _on_clear_pressed() -> void:
	_clear_button.grab_focus()
	clear_history()


func _on_muted_row_pressed(index: int) -> void:
	if index < 0 or index >= _muted_visible_count:
		return
	_muted_buttons[index].grab_focus()
	unmute_index(index)


func _on_unmute_all_pressed() -> void:
	_unmute_all_button.grab_focus()
	unmute_all()


func focus_style_present() -> bool:
	if _rows.is_empty():
		return false
	return _rows[0].has_theme_stylebox_override("focus")


func focus_neighbors_ok() -> bool:
	if _rows.size() < 2:
		return false
	for row in _rows:
		if row.focus_neighbor_top.is_empty() or row.focus_neighbor_bottom.is_empty():
			return false
	return true


func live_region() -> Label:
	return _live


func accessibility_snapshot() -> Dictionary:
	var entries: Dictionary = {
		"title": {
			"name": _title.accessibility_name,
			"description": _title.accessibility_description,
		},
		"live": {
			"name": _live.accessibility_name,
			"description": _live.accessibility_description,
		},
		"history_title": {
			"name": _history_title.accessibility_name,
			"description": _history_title.accessibility_description,
		},
		"history_summary": {
			"name": _history_summary.accessibility_name,
			"description": _history_summary.accessibility_description,
		},
		"clear": {
			"name": _clear_button.accessibility_name,
			"description": _clear_button.accessibility_description,
		},
		"empty": {
			"name": _empty_label.accessibility_name,
			"description": _empty_label.accessibility_description,
		},
		"muted_title": {
			"name": _muted_title.accessibility_name,
			"description": _muted_title.accessibility_description,
		},
		"muted_summary": {
			"name": _muted_summary.accessibility_name,
			"description": _muted_summary.accessibility_description,
		},
		"unmute_all": {
			"name": _unmute_all_button.accessibility_name,
			"description": _unmute_all_button.accessibility_description,
		},
	}
	for index in _visible_count:
		entries["row_%d" % index] = {
			"name": row_a11y_name(index),
			"description": row_a11y_description(index),
		}
		entries["ack_%d" % index] = {
			"name": str(_infos[index].get("ack_a11y_name", "")),
			"description": str(_infos[index].get("ack_a11y", "")),
		}
		entries["mute_%d" % index] = {
			"name": str(_infos[index].get("mute_a11y_name", "")),
			"description": str(_infos[index].get("mute_a11y", "")),
		}
	for index in _history_visible_count:
		entries["history_row_%d" % index] = {
			"name": history_row_a11y_name(index),
			"description": history_row_a11y_description(index),
		}
	for index in _muted_visible_count:
		entries["muted_row_%d" % index] = {
			"name": muted_row_a11y_name(index),
			"description": muted_row_a11y_description(index),
		}
	return {
		"entries": entries,
		"live": "polite" if _live.accessibility_live == 1 else "off",
		"accessible": true,
	}


func _refresh_live_region() -> void:
	if _live == null:
		return
	var summary := ""
	if _visible_count <= 0:
		if _muted_empty_state:
			summary = _t("base.ui.advisor.muted.all_live", "All active advice is muted.")
		else:
			summary = _t("base.ui.dashboard.body.no_advice", "No advice available.")
	else:
		var first: Dictionary = _infos[0]
		summary = _t("base.ui.advisor.a11y.summary", "{count} active advice · {first}", {
			"count": _i18n.format_int(_visible_count) if _i18n != null else str(_visible_count),
			"first": str(first.get("title", "")),
		})
	_set_live_announcement(summary)


func _severity_color(severity: String) -> Color:
	if severity == "critical":
		return CRITICAL_COLOR
	if severity == "warning":
		return WARNING_COLOR
	return INFO_COLOR


func _row_style(bg: Color, border: Color, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(5)
	style.content_margin_left = 8.0
	style.content_margin_right = 8.0
	style.content_margin_top = 3.0
	style.content_margin_bottom = 3.0
	return style


func _wire_focus_ring() -> void:
	for index in _rows.size():
		var previous := _rows[(index - 1 + _rows.size()) % _rows.size()]
		var next := _rows[(index + 1) % _rows.size()]
		_rows[index].focus_neighbor_top = previous.get_path()
		_rows[index].focus_neighbor_bottom = next.get_path()
		_rows[index].focus_neighbor_left = _mute_buttons[index].get_path()
		_rows[index].focus_neighbor_right = _ack_buttons[index].get_path()
		var ack_previous := _ack_buttons[(index - 1 + _ack_buttons.size()) % _ack_buttons.size()]
		var ack_next := _ack_buttons[(index + 1) % _ack_buttons.size()]
		_ack_buttons[index].focus_neighbor_top = ack_previous.get_path()
		_ack_buttons[index].focus_neighbor_bottom = ack_next.get_path()
		_ack_buttons[index].focus_neighbor_left = _rows[index].get_path()
		_ack_buttons[index].focus_neighbor_right = _mute_buttons[index].get_path()
		var mute_previous := _mute_buttons[(index - 1 + _mute_buttons.size()) % _mute_buttons.size()]
		var mute_next := _mute_buttons[(index + 1) % _mute_buttons.size()]
		_mute_buttons[index].focus_neighbor_top = mute_previous.get_path()
		_mute_buttons[index].focus_neighbor_bottom = mute_next.get_path()
		_mute_buttons[index].focus_neighbor_left = _ack_buttons[index].get_path()
		_mute_buttons[index].focus_neighbor_right = _rows[index].get_path()
	var history_controls: Array[Button] = []
	for button in _history_buttons:
		history_controls.append(button)
	history_controls.append(_clear_button)
	for index in history_controls.size():
		var previous := history_controls[(index - 1 + history_controls.size()) % history_controls.size()]
		var next := history_controls[(index + 1) % history_controls.size()]
		history_controls[index].focus_neighbor_top = previous.get_path()
		history_controls[index].focus_neighbor_bottom = next.get_path()
	var muted_controls: Array[Button] = []
	for button in _muted_buttons:
		muted_controls.append(button)
	muted_controls.append(_unmute_all_button)
	for index in muted_controls.size():
		var previous := muted_controls[(index - 1 + muted_controls.size()) % muted_controls.size()]
		var next := muted_controls[(index + 1) % muted_controls.size()]
		muted_controls[index].focus_neighbor_top = previous.get_path()
		muted_controls[index].focus_neighbor_bottom = next.get_path()


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		var text := fallback
		for token in params.keys():
			text = text.replace("{%s}" % str(token), str(params[token]))
		return text
	var value: String = str(_i18n.t(key, params))
	return fallback if value.is_empty() else value


func _clip(text: String, limit: int) -> String:
	var trimmed: String = text.strip_edges()
	if trimmed.length() > limit:
		trimmed = trimmed.substr(0, limit).strip_edges()
	return trimmed


# --- deterministic mapping and target resolution ---------------------------

## Stable session suppression key: advisor code + severity + resolved target
## identity. Never uses localized text or row position.
func _warning_key(code: String, severity: String, resolved: Dictionary) -> String:
	var target = resolved.get("target", {})
	var token := "none"
	if target is Dictionary and not (target as Dictionary).is_empty():
		var target_dict: Dictionary = target
		match str(target_dict.get("kind", "")):
			"focus_placement":
				token = "focus_placement:%d" % int(target_dict.get("placement_id", -1))
			"budget_row":
				token = "budget_row:%s" % str(target_dict.get("row", ""))
			"overlay":
				token = "overlay:%s" % str(target_dict.get("overlay", ""))
			"panel":
				token = "panel:%s" % str(target_dict.get("panel", ""))
			_:
				token = str(target_dict.get("kind", "target"))
	return "%s|%s|%s" % [code, severity, token]


func _resolve_target(code: String, context: Dictionary) -> Dictionary:
	match code:
		"city.bankrupt":
			return _budget_target("budget", "loan_service", code)
		"city.budget_deficit":
			return _budget_target("deficit", "resident_tax", code)
		"city.debt":
			return _budget_target("debt", "loan_service", code)
		"city.food_shortage":
			return _site_shortage_target(
				context, "industry_sites", ["farm", "hunt"], "food",
				"base.ui.advisor.action.food_site", "Focus food site",
				code, ""
			)
		"city.water_shortage":
			return _site_shortage_target(
				context, "utility_sites", ["water"], "water",
				"base.ui.advisor.action.water_site", "Focus water site",
				code, "utility_lines"
			)
		"city.power_shortage":
			return _site_shortage_target(
				context, "utility_sites", ["power"], "power",
				"base.ui.advisor.action.power_site", "Focus power site",
				code, "utility_lines"
			)
		"city.school_shortage":
			return _site_shortage_target(
				context, "service_sites", ["school"], "school",
				"base.ui.advisor.action.school_site", "Focus school",
				code, "service_overlay"
			)
		"city.clinic_shortage":
			return _site_shortage_target(
				context, "service_sites", ["clinic"], "clinic",
				"base.ui.advisor.action.clinic_site", "Focus clinic",
				code, "service_overlay"
			)
		"city.fire_shortage":
			return _site_shortage_target(
				context, "service_sites", ["fire"], "fire",
				"base.ui.advisor.action.fire_site", "Focus fire station",
				code, "service_overlay"
			)
		"city.police_shortage":
			return _site_shortage_target(
				context, "service_sites", ["police"], "police",
				"base.ui.advisor.action.police_site", "Focus police station",
				code, "service_overlay"
			)
		"city.unemployment":
			var job := _nearest_placement(context, "nearest_job")
			if not job.is_empty():
				return _focus_target(
					"unemployment", int(job.get("id", -1)), code,
					"base.ui.advisor.action.workplace", "Focus workplace"
				)
			return _overlay_target("unemployment", "demand_hints", code)
		"city.vacant_homes":
			var home := _nearest_placement(context, "nearest_home")
			if not home.is_empty():
				return _focus_target(
					"vacancy", int(home.get("id", -1)), code,
					"base.ui.advisor.action.home", "Focus home"
				)
			return _overlay_target("vacancy", "demand_hints", code)
		"city.no_residents":
			return _resolve_no_residents(context, code)
		"city.unhappy":
			return {
				"family": "happiness",
				"enabled": true,
				"action_key": "base.ui.advisor.action.land_value",
				"action_fallback": "Open land values",
				"target": {"kind": "panel", "panel": "land_value", "code": code},
			}
		"city.long_commutes":
			return _overlay_target("commute", "traffic_overlay", code)
		"city.traffic_disconnected":
			return _overlay_target("traffic", "traffic_overlay", code)
		"city.no_roads":
			return _overlay_target("roads", "demand_hints", code)
		"city.construction_stalled":
			var stalled := _nearest_construction(context, "nearest_stalled")
			if not stalled.is_empty():
				return _focus_target(
					"construction_stalled", int(stalled.get("id", -1)), code,
					"base.ui.advisor.action.stalled_site", "Focus stalled site"
				)
			return _missing_target("construction_stalled", code)
		"city.construction_active":
			var active := _nearest_construction(context, "nearest_active")
			if not active.is_empty():
				return _focus_target(
					"construction_active", int(active.get("id", -1)), code,
					"base.ui.advisor.action.active_site", "Focus construction site"
				)
			return _missing_target("construction_active", code)
	return _missing_target("none", code)


func _resolve_no_residents(context: Dictionary, code: String) -> Dictionary:
	var home := _nearest_placement(context, "nearest_home")
	if not home.is_empty():
		return _focus_target(
			"no_residents", int(home.get("id", -1)), code,
			"base.ui.advisor.action.home", "Focus home"
		)
	return _missing_target("no_residents", code)


func _focus_target(family: String, placement_id: int, code: String, action_key: String, fallback: String) -> Dictionary:
	if placement_id < 0:
		return _missing_target(family, code)
	return {
		"family": family,
		"enabled": true,
		"action_key": action_key,
		"action_fallback": fallback,
		"target": {
			"kind": "focus_placement",
			"placement_id": placement_id,
			"code": code,
		},
	}


func _budget_target(family: String, row: String, code: String) -> Dictionary:
	return {
		"family": family,
		"enabled": true,
		"action_key": "base.ui.advisor.action.budget",
		"action_fallback": "Show budget",
		"target": {
			"kind": "budget_row",
			"row": row,
			"code": code,
		},
	}


func _overlay_target(family: String, overlay: String, code: String) -> Dictionary:
	var action_key := ""
	var fallback := ""
	match overlay:
		"utility_lines":
			action_key = "base.ui.advisor.action.utility_lines"
			fallback = "Show utility lines"
		"service_overlay":
			action_key = "base.ui.advisor.action.service_overlay"
			fallback = "Show service coverage"
		"traffic_overlay":
			action_key = "base.ui.advisor.action.traffic_overlay"
			fallback = "Show traffic overlay"
		_:
			action_key = "base.ui.advisor.action.demand_hints"
			fallback = "Show demand hints"
	return {
		"family": family,
		"enabled": true,
		"action_key": action_key,
		"action_fallback": fallback,
		"target": {
			"kind": "overlay",
			"overlay": overlay,
			"code": code,
		},
	}


func _missing_target(family: String, code: String) -> Dictionary:
	return {
		"family": family,
		"enabled": false,
		"action_key": "",
		"action_fallback": NOT_AVAILABLE,
		"target": {},
		"code": code,
	}


func _site_shortage_target(
	context: Dictionary,
	sites_key: String,
	kinds: Array,
	family: String,
	action_key: String,
	fallback: String,
	code: String,
	fallback_overlay: String
) -> Dictionary:
	var site := _nearest_site(context.get(sites_key, []), kinds, context)
	if not site.is_empty():
		var id := int(site.get("placement_id", -1))
		if id >= 0:
			return _focus_target(family, id, code, action_key, fallback)
	if not fallback_overlay.is_empty():
		return _overlay_target(family, fallback_overlay, code)
	return _missing_target(family, code)


func _focus_point(context: Dictionary) -> Vector2:
	var focus = context.get("focus", null)
	if focus is Vector2:
		return focus
	if focus is Dictionary:
		var point: Dictionary = focus
		return Vector2(float(point.get("x", 0.0)), float(point.get("z", 0.0)))
	if focus is Array or focus is PackedFloat32Array:
		if focus.size() >= 2:
			return Vector2(float(focus[0]), float(focus[1]))
	return Vector2.ZERO


func _nearest_site(sites: Array, kinds: Array, context: Dictionary) -> Dictionary:
	var focus: Vector2 = _focus_point(context)
	var best: Dictionary = {}
	var best_dist := INF
	var best_id := 0
	for raw in sites:
		if not (raw is Dictionary):
			continue
		var site: Dictionary = raw
		if not kinds.is_empty() and not kinds.has(str(site.get("kind", ""))):
			continue
		var id: int = int(site.get("placement_id", -1))
		if id < 0:
			continue
		var x: float = float(site.get("center_x", NAN))
		var z: float = float(site.get("center_z", NAN))
		if not is_finite(x) or not is_finite(z):
			continue
		var dx: float = x - focus.x
		var dz: float = z - focus.y
		var dist: float = dx * dx + dz * dz
		if _is_better(dist, id, best_dist, best_id):
			best = site
			best_dist = dist
			best_id = id
	return best


func _ensure_placement_scan(context: Dictionary) -> void:
	if bool(_scan_cache.get("ready", false)):
		return
	_scan_cache = {
		"serial": _refresh_serial,
		"ready": true,
		"nearest_job": {},
		"nearest_home": {},
		"nearest_stalled": {},
		"nearest_active": {},
	}
	var focus: Vector2 = _focus_point(context)
	var stalled_ids := {}
	var active_ids := {}
	for raw in context.get("construction_sites", []):
		if not (raw is Dictionary):
			continue
		var site: Dictionary = raw
		if bool(site.get("complete", false)):
			continue
		var id := int(site.get("id", -1))
		if id < 0:
			continue
		if not str(site.get("stall_reason", "")).is_empty():
			stalled_ids[id] = true
		else:
			active_ids[id] = true
	var best_job := {}
	var best_job_dist := INF
	var best_job_id := 0
	var best_home := {}
	var best_home_dist := INF
	var best_home_id := 0
	var best_stalled := {}
	var best_stalled_dist := INF
	var best_stalled_id := 0
	var best_active := {}
	var best_active_dist := INF
	var best_active_id := 0
	for raw in context.get("placements", []):
		if not (raw is Dictionary):
			continue
		var placement: Dictionary = raw
		var id: int = int(placement.get("id", -1))
		if id < 0:
			continue
		var raw_center = placement.get("center", null)
		if not (raw_center is PackedFloat32Array or raw_center is Array) \
				or raw_center.size() != 3:
			continue
		var x: float = float(raw_center[0])
		var z: float = float(raw_center[2])
		if not is_finite(x) or not is_finite(z):
			continue
		var dx: float = x - focus.x
		var dz: float = z - focus.y
		var dist: float = dx * dx + dz * dz
		if int(placement.get("job_slots", 0)) > 0 \
				and _is_better(dist, id, best_job_dist, best_job_id):
			best_job = placement
			best_job_dist = dist
			best_job_id = id
		if int(placement.get("resident_capacity", 0)) > 0 \
				and _is_better(dist, id, best_home_dist, best_home_id):
			best_home = placement
			best_home_dist = dist
			best_home_id = id
		if stalled_ids.has(id) \
				and _is_better(dist, id, best_stalled_dist, best_stalled_id):
			best_stalled = placement
			best_stalled_dist = dist
			best_stalled_id = id
		if active_ids.has(id) \
				and _is_better(dist, id, best_active_dist, best_active_id):
			best_active = placement
			best_active_dist = dist
			best_active_id = id
	_scan_cache["nearest_job"] = best_job
	_scan_cache["nearest_home"] = best_home
	_scan_cache["nearest_stalled"] = best_stalled
	_scan_cache["nearest_active"] = best_active


func _nearest_placement(context: Dictionary, key: String) -> Dictionary:
	_ensure_placement_scan(context)
	var value = _scan_cache.get(key, {})
	return value if value is Dictionary else {}


func _nearest_construction(context: Dictionary, key: String) -> Dictionary:
	_ensure_placement_scan(context)
	var value = _scan_cache.get(key, {})
	return value if value is Dictionary else {}


static func _is_better(dist: float, id: int, best_dist: float, best_id: int) -> bool:
	if is_inf(best_dist):
		return true
	if dist < best_dist - 0.000001:
		return true
	return absf(dist - best_dist) <= 0.000001 and id < best_id
