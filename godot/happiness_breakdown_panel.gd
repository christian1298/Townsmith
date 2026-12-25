extends VBoxContainer

## Read-only "Happiness breakdown" section for the F1 city dashboard.
##
## Consumes one `happiness_breakdown(seed)` payload from the bridge: overall
## resident-weighted happiness, a top-driver summary, and the fixed factor list
## (five exact formula contributors plus diagnostic-only store readings). The
## section never runs simulation and never writes a store or a save.
##
## Exact factors show their resident-weighted value, status, signed percentage-
## point contribution, and formula weight. Diagnostic factors show their raw
## value and status with a "diagnostic" impact marker; they never claim a
## happiness contribution. Closed or absent stores (and the no-resident empty
## state) read `—` with the payload's localized reason instead of a fabricated
## zero.
##
## Layout is built once in `_init()`. `refresh()` only rewrites text, colour,
## visibility, and accessibility properties, so the dashboard's 0.5 s cadence
## allocates no nodes. Each factor row is a focusable button that reuses the
## gold focus ring; Enter/A expands one row (accordion) to its formula/diagnostic
## detail, remediation, and linked advisor title. Expansion and top-driver
## changes announce politely through a zero-alpha live region. `reveal()` uses
## `UiMotion`, so Reduced motion is instant.
##
## Focusable Copy and Export TSV actions write every modeled city happiness
## factor (all 18 fixed rows) in the active display sort order as localized
## TSV, independent of accordion expansion, the active row ring, and payload
## order; Default keeps the deterministic model order. Ctrl+C copies while the
## section owns focus.
##
## The focusable Sort control cycles Default -> Contribution -> Weight -> Name
## -> Status over the existing row blocks (stable factor-id tie-breakers) and
## is session-only: it resets on open, never writes a store or save, and the
## top-driver summary always keeps its absolute-contribution meaning.

const UiMotion = preload("res://ui_motion.gd")
const Design = preload("res://ui_theme.gd")

const FACTOR_IDS: Array[String] = [
	"budget", "clinic", "commute", "condition", "employment", "fire", "food",
	"health", "housing", "land_value", "police", "power_service", "rest",
	"safety", "school", "taxes", "water", "water_service",
]

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const A11Y_LIVE_POLITE := 1
const REVEAL_SECONDS := 0.10
const A11Y_STATUS_LIMIT := 160
const DASH := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "happiness_breakdown.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const SORT_DEFAULT := "default"
const SORT_CONTRIBUTION := "contribution"
const SORT_WEIGHT := "weight"
const SORT_NAME := "name"
const SORT_STATUS := "status"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_CONTRIBUTION, SORT_WEIGHT, SORT_NAME, SORT_STATUS,
]
const SORT_KEYS := {
	"default": ["base.ui.happiness.sort.default", "Default"],
	"contribution": ["base.ui.happiness.sort.contribution", "Contribution"],
	"weight": ["base.ui.happiness.sort.weight", "Weight"],
	"name": ["base.ui.happiness.sort.name", "Name"],
	"status": ["base.ui.happiness.sort.status", "Status"],
}
## Attention-first status order for the Status sort; unknown codes rank last.
const STATUS_SORT_RANK := {
	"bad": 0,
	"warn": 1,
	"neutral": 2,
	"good": 3,
	"unavailable": 4,
}

var _i18n
var _title: Label
var _overall: Label
var _counts: Label
var _top_driver: Label
var _empty: Label
var _hint: Label
var _live: Label
var _rows_box: VBoxContainer
var _rows: Array[Button] = []
var _row_blocks: Dictionary = {}
var _factors: Dictionary = {}
var _expanded: Dictionary = {}
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _state: Dictionary = {}
var _state_signature := ""
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _last_reveal_instant := true
var _reveal_tween = null
var _has_rendered := false
var _action_bar: HBoxContainer
var _sort_button: Button
var _sort_mode := SORT_DEFAULT
var _model_open := false
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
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


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = _make_label("HappinessBreakdownTitle", Design.TYPE_TITLE, "text")
	add_child(_title)

	_overall = _make_label("HappinessOverall", Design.TYPE_BODY, "text")
	add_child(_overall)

	_counts = _make_label("HappinessCounts", Design.TYPE_SMALL, "text_muted")
	add_child(_counts)

	_top_driver = _make_label("HappinessTopDriver", Design.TYPE_SMALL, "text")
	_top_driver.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_top_driver)

	_empty = _make_label("HappinessEmpty", Design.TYPE_SMALL, "text_muted")
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.visible = false
	add_child(_empty)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "HappinessRows"
	_rows_box.add_theme_constant_override("separation", 3)
	add_child(_rows_box)

	for key in FACTOR_IDS:
		var block := VBoxContainer.new()
		block.name = "%sBlock" % _pascal(key)
		block.add_theme_constant_override("separation", 1)

		var button := Button.new()
		button.name = "%sRow" % _pascal(key)
		button.focus_mode = Control.FOCUS_ALL
		button.flat = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.custom_minimum_size = Vector2(0.0, 21.0)
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		Design.set_color_role(button, "font_color", "text")
		Design.set_color_role(button, "font_focus_color", "text")
		Design.set_color_role(button, "font_hover_color", "text")
		_apply_row_chrome(button)
		button.set_meta("happiness_factor_id", key)
		button.pressed.connect(_on_row_pressed.bind(key))
		block.add_child(button)

		var detail := Label.new()
		detail.name = "%sDetail" % _pascal(key)
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
		Design.set_color_role(detail, "font_color", "text_muted")
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		detail.visible = false
		block.add_child(detail)

		_rows_box.add_child(block)
		_rows.append(button)
		_row_blocks[key] = {"block": block, "button": button, "detail": detail}
		_expanded[key] = false
		_a11y_names[key] = ""
		_a11y_descriptions[key] = ""

	_sort_button = _make_action_button("Sort: Default", "HappinessSort")
	_sort_button.pressed.connect(_on_sort_pressed)
	add_child(_sort_button)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "HappinessActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "HappinessCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "HappinessExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = _make_label("HappinessExportStatus", Design.TYPE_CAPTION, "text_muted")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.visible = false
	add_child(_status)

	_hint = _make_label("HappinessHint", Design.TYPE_CAPTION, "text_muted")
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_hint)

	# Zero-alpha 1x1 polite live region for expansion and state changes.
	_live = Label.new()
	_live.name = "HappinessLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	# Numeric summary/rows/details and status lines stay explicitly LTR while
	# the section mirrors as a unit (docs/16 §11c).
	for label in [_overall, _counts, _top_driver, _status, _live]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for button in _rows:
		(button as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for key in FACTOR_IDS:
		var detail: Label = _row_blocks[key]["detail"]
		detail.text_direction = Control.TEXT_DIRECTION_LTR

	_refresh_titles()


func _ready() -> void:
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_wire_focus_ring()
	_apply_action_availability()


## Re-resolve every recorded semantic role from the active theme mode. The
## dashboard panels live under the HUD CanvasLayer, outside the root theme's
## reach; visual only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _action_bar != null:
		var previous_action := focused_action() if has_action_focus() else ""
		var previous_sort := has_sort_focus()
		_apply_action_availability(previous_action)
		if previous_sort and is_visible_in_tree() and sort_available():
			_sort_button.grab_focus()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if not _state.is_empty():
		_render_state()


## Rewrite the section from one `happiness_breakdown(seed)` payload. Returns
## the normalized state for callers and the smoke.
func refresh(data: Dictionary) -> Dictionary:
	_refresh_titles()
	var was_model_open := _model_open
	var previous_action := focused_action() if has_action_focus() else ""
	var ok := bool(data.get("ok", false))
	var available := ok and bool(data.get("available", false))
	var empty := ok and bool(data.get("empty", not available))
	var overall = _number_or_null(data.get("happiness", null)) if available else null
	var raw_factors = data.get("factors", [])
	_factors = {}
	if ok and raw_factors is Array:
		for item in raw_factors:
			if not (item is Dictionary):
				continue
			var id := str(item.get("id", ""))
			if not FACTOR_IDS.has(id):
				continue
			_factors[id] = _parse_factor(item)
	# Any factor missing from a malformed or partial payload is shown as
	# explicitly unavailable, never as a fabricated zero.
	for key in FACTOR_IDS:
		if not _factors.has(key):
			_factors[key] = {
				"id": key,
				"group": "",
				"group_present": false,
				"exact": false,
				"exact_present": false,
				"label_key": "base.ui.happiness.factor.%s" % key,
				"label": key.capitalize().replace("_", " "),
				"unit": "",
				"unit_present": false,
				"value": null,
				"weight": 0.0,
				"weight_present": false,
				"contribution": null,
				"status": "unavailable",
				"status_present": false,
				"available": false,
				"available_present": true,
				"reason": "unavailable",
				"reason_key": "base.ui.happiness.reason.unavailable",
				"reason_label": "Unavailable.",
				"remediation_key": "",
				"remediation": "",
				"advisor_code": "",
			}
	var top_raw = data.get("top_driver", {})
	var top: Dictionary = _parse_factor(top_raw) if top_raw is Dictionary else {}
	if not available:
		top = {}
	var exact_count := int(data.get("exact_count", 5)) if ok else 0
	var diagnostic_count := int(data.get("diagnostic_count", 13)) if ok else 0
	var factor_count := int(data.get("factor_count", FACTOR_IDS.size())) if ok else 0
	var empty_reason := str(data.get("empty_reason", "")) if ok else "unavailable"
	var empty_reason_key := str(data.get("reason_key", "base.ui.happiness.reason.unavailable")) if ok else "base.ui.happiness.reason.unavailable"
	var empty_reason_label := str(data.get("reason_label", "Unavailable.")) if ok else "Unavailable."
	_state = {
		"ok": ok,
		"available": available,
		"empty": empty,
		"overall": overall,
		"top_driver": top,
		"factor_count": factor_count,
		"exact_count": exact_count,
		"diagnostic_count": diagnostic_count,
		"empty_reason": empty_reason,
		"empty_reason_key": empty_reason_key,
		"empty_reason_label": empty_reason_label,
		"population": _int_or_null(data.get("population", null)) if ok else null,
		"households": _int_or_null(data.get("households", null)) if ok else null,
		"contribution_sum": _number_or_null(data.get("contribution_sum", null)) if ok else null,
		"reconcile_delta": _number_or_null(data.get("reconcile_delta", null)) if ok else null,
		"reconcile_tolerance": _number_or_null(data.get("reconcile_tolerance", null)) if ok else null,
		"reconcile": _bool_or_null(data.get("reconcile", null)) if ok else null,
		"top_driver_id": str(data.get("top_driver_id", "")) if ok else "",
	}
	# Session-only sort: an unavailable/empty section or a fresh model always
	# starts at Default, so a reopened dashboard never inherits a stale order.
	_model_open = _has_model()
	if not _model_open or not was_model_open:
		_sort_mode = SORT_DEFAULT
		_refresh_sort_label()
	_render_state(previous_action)
	_announce_state_if_changed()
	_has_rendered = true
	return _state.duplicate(true)


func reveal() -> void:
	reset_sort(false)
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0


func last_reveal_instant() -> bool:
	return _last_reveal_instant


# --- smoke / integration interface -----------------------------------------

func title_text() -> String:
	return _title.text


func overall_text() -> String:
	return _overall.text


func counts_text() -> String:
	return _counts.text


func top_driver_text() -> String:
	return _top_driver.text


func empty_text() -> String:
	return _empty.text


func empty_visible() -> bool:
	return _empty.visible


func factor_ids() -> Array:
	return FACTOR_IDS.duplicate()


func factor_count() -> int:
	return FACTOR_IDS.size()


func row_text(key: String) -> String:
	var block: Dictionary = _row_blocks.get(key, {})
	if block.is_empty():
		return ""
	return str((block["button"] as Button).text)


func detail_text(key: String) -> String:
	var block: Dictionary = _row_blocks.get(key, {})
	if block.is_empty() or not bool(_expanded.get(key, false)):
		return ""
	return str((block["detail"] as Label).text)


func row_a11y_name(key: String) -> String:
	return str(_a11y_names.get(key, ""))


func row_a11y_description(key: String) -> String:
	return str(_a11y_descriptions.get(key, ""))


func is_expanded(key: String) -> bool:
	return bool(_expanded.get(key, false))


func toggle(key: String) -> bool:
	if not _row_blocks.has(key):
		return false
	var expanding := not bool(_expanded[key])
	if expanding:
		# Accordion: at most one row has details visible, keeping the
		# dashboard panel inside its height budget.
		for other in FACTOR_IDS:
			if other != key and bool(_expanded[other]):
				_expanded[other] = false
				_refresh_row(other)
	_expanded[key] = expanding
	_refresh_row(key)
	_refresh_hint()
	var name := _factor_name(key, str((_factors.get(key, {}) as Dictionary).get("label", key)))
	if expanding:
		var detail := detail_text(key)
		_announce(
			_t("base.ui.happiness.announce.expanded", "{name}: {detail}", {"name": name, "detail": detail}),
			"expand"
		)
	else:
		_announce(
			_t("base.ui.happiness.announce.collapsed", "{name}: details hidden", {"name": name}),
			"collapse"
		)
	return expanding


func live_region() -> Label:
	return _live


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func state() -> Dictionary:
	return _state.duplicate(true)


func rows() -> Array[Button]:
	return _rows.duplicate()


func focus_first() -> bool:
	if _rows.is_empty():
		return false
	_rows[0].grab_focus()
	return has_row_focus()


func focus_last() -> bool:
	if _rows.is_empty():
		return false
	_rows[_rows.size() - 1].grab_focus()
	return has_row_focus()


func has_row_focus() -> bool:
	for row in _rows:
		if row.has_focus():
			return true
	return false


func focused_index() -> int:
	for index in _rows.size():
		if _rows[index].has_focus():
			return index
	return -1


func move_focus(step: int) -> int:
	if _rows.is_empty():
		return -1
	var index := focused_index()
	if index < 0:
		index = 0 if step >= 0 else _rows.size() - 1
	else:
		index = posmod(index + step, _rows.size())
	_rows[index].grab_focus()
	return index


## Handle the pad actions this section owns. `ui_cancel` returns false so the
## host closes the dashboard exactly like the other F1 panels.
func handle_pad(action: String) -> bool:
	if is_layout_rtl():
		if action == "ui_left":
			action = "ui_right"
		elif action == "ui_right":
			action = "ui_left"
	if has_sort_focus():
		match action:
			"ui_left":
				return cycle_sort(-1)
			"ui_right":
				return cycle_sort(1)
			"ui_accept":
				return cycle_sort(1)
			"ui_up":
				return focus_last()
			"ui_down":
				return focus_copy()
		return false
	if has_action_focus():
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
			"ui_up":
				if _rows.is_empty():
					return false
				_rows[_rows.size() - 1].grab_focus()
				return has_row_focus()
			"ui_down":
				if _rows.is_empty():
					return false
				_rows[0].grab_focus()
				return has_row_focus()
		return false
	match action:
		"ui_up":
			move_focus(-1)
			return true
		"ui_down":
			move_focus(1)
			return true
		"ui_accept":
			var index := focused_index()
			if index < 0:
				return false
			toggle(str(_rows[index].get_meta("happiness_factor_id")))
			return true
	return false


## Keyboard path for focused Copy/Export controls and Ctrl+C. Row expansion
## keeps its existing focus/Enter behavior; unknown keys fall through.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_happiness()
		return true
	if has_sort_focus():
		if not shift and not ctrl:
			if code == KEY_LEFT:
				cycle_sort(-1)
				return true
			if code == KEY_RIGHT or code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
				cycle_sort(1)
				return true
		return false
	if has_action_focus():
		if not shift and code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
			_activate_action()
			return true
		if not shift and not ctrl and code == KEY_LEFT:
			_switch_action(-1)
			return true
		if not shift and not ctrl and code == KEY_RIGHT:
			_switch_action(1)
			return true
	return false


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


# --- sort ------------------------------------------------------------------

func sort_modes() -> Array:
	return SORT_ORDER.duplicate()


func sort_mode() -> String:
	return _sort_mode


func sort_button() -> Button:
	return _sort_button


func sort_text() -> String:
	return _sort_button.text if _sort_button != null else ""


func sort_a11y_name() -> String:
	return str(_sort_button.accessibility_name) if _sort_button != null else ""


func sort_a11y_description() -> String:
	return str(_sort_button.accessibility_description) if _sort_button != null else ""


func has_sort_focus() -> bool:
	return _sort_button != null and _sort_button.has_focus()


## True while sorting can change something: modeled data, panel open/visible,
## and the Sort control enabled.
func sort_available() -> bool:
	return _sort_button != null and not _sort_button.disabled \
		and _has_model() and is_visible_in_tree()


func focus_sort() -> bool:
	if not sort_available():
		return false
	_sort_button.grab_focus()
	return _sort_button.has_focus()


## Cycle the session-only display sort (Default -> Contribution -> Weight ->
## Name -> Status). Keeps focus on the Sort control, preserves row focus and
## expansion by stable factor id, and announces politely. Refuses when the
## section has no modeled data or is closed/hidden.
func cycle_sort(step: int = 1) -> bool:
	if not sort_available():
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	var next := posmod(current + step, SORT_ORDER.size())
	_sort_mode = str(SORT_ORDER[next])
	_after_sort_change(true)
	return true


## Select a known deterministic sort mode directly. Unknown codes are refused;
## empty aliases Default. Session-only: never touches a store, save, or export.
func select_sort(mode: String, announce_change: bool = true) -> bool:
	if not sort_available():
		return false
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = SORT_DEFAULT
	if not SORT_ORDER.has(normalized):
		return false
	_sort_mode = normalized
	_after_sort_change(announce_change)
	return true


func set_sort_mode(mode: String, announce_change: bool = true) -> bool:
	return select_sort(mode, announce_change)


## Reset to Default without touching focus unless the reorder moves a focused
## row (which stays focused by factor id). Used on open and dashboard toggle.
func reset_sort(announce_change: bool = false) -> void:
	_sort_mode = SORT_DEFAULT
	_apply_display_order()
	_refresh_sort_label()
	if announce_change and _has_model() and is_visible_in_tree():
		_announce(_sort_announcement(), "sort")


## Factor ids in current display order (Default is the fixed model order).
func displayed_factor_ids() -> Array:
	var ids: Array = []
	for row in _rows:
		ids.append(str(row.get_meta("happiness_factor_id", "")))
	return ids


func _on_sort_pressed() -> void:
	if _sort_button != null and not _sort_button.has_focus():
		_sort_button.grab_focus()
	cycle_sort(1)


func _after_sort_change(announce_change: bool) -> void:
	_apply_display_order()
	_refresh_sort_label()
	if announce_change:
		_announce(_sort_announcement(), "sort")


func _ordered_factor_ids() -> Array:
	if _sort_mode == SORT_DEFAULT:
		return FACTOR_IDS.duplicate()
	var ids: Array = FACTOR_IDS.duplicate()
	ids.sort_custom(_sort_factor_less)
	return ids


## Deterministic non-Default ordering; the factor id is always the final
## tie-breaker so equal keys never depend on payload or dictionary order:
##   Contribution - absolute contribution descending (the top driver leads);
##                  rows without a finite contribution last.
##   Weight       - formula weight descending; rows without a weight last.
##   Name         - localized factor name ascending, case-insensitive and
##                  numeric-aware ("Zone 2" before "Zone 10"), id tie.
##   Status       - attention-first bad -> warn -> neutral -> good ->
##                  unavailable (unknown codes last), id tie.
func _sort_factor_less(left, right) -> bool:
	var left_id := str(left)
	var right_id := str(right)
	var left_factor: Dictionary = _factors.get(left_id, {})
	var right_factor: Dictionary = _factors.get(right_id, {})
	if _sort_mode == SORT_CONTRIBUTION:
		var left_contribution = _finite_or_null(left_factor.get("contribution", null))
		var right_contribution = _finite_or_null(right_factor.get("contribution", null))
		if left_contribution != null and right_contribution != null:
			var left_abs := absf(float(left_contribution))
			var right_abs := absf(float(right_contribution))
			if not is_equal_approx(left_abs, right_abs):
				return left_abs > right_abs
		elif left_contribution != null or right_contribution != null:
			return left_contribution != null
	elif _sort_mode == SORT_WEIGHT:
		var left_weight = _finite_or_null(left_factor.get("weight", null)) \
			if bool(left_factor.get("weight_present", false)) else null
		var right_weight = _finite_or_null(right_factor.get("weight", null)) \
			if bool(right_factor.get("weight_present", false)) else null
		if left_weight != null and right_weight != null:
			if not is_equal_approx(float(left_weight), float(right_weight)):
				return float(left_weight) > float(right_weight)
		elif left_weight != null or right_weight != null:
			return left_weight != null
	elif _sort_mode == SORT_NAME:
		var left_name := _factor_name(
			left_id, str(left_factor.get("label", ""))
		).strip_edges().to_lower()
		var right_name := _factor_name(
			right_id, str(right_factor.get("label", ""))
		).strip_edges().to_lower()
		if left_name != right_name:
			return _natural_less(left_name, right_name)
	elif _sort_mode == SORT_STATUS:
		var left_rank := _status_sort_rank(str(left_factor.get("status", "unavailable")))
		var right_rank := _status_sort_rank(str(right_factor.get("status", "unavailable")))
		if left_rank != right_rank:
			return left_rank < right_rank
	return left_id < right_id


func _status_sort_rank(status: String) -> int:
	return int(STATUS_SORT_RANK.get(status, STATUS_SORT_RANK.size()))


## Compare two lowercase strings chunk by chunk so digit runs compare as
## numbers (leading zeros ignored, no integer overflow) and text compares
## lexicographically. Falls back to the raw string when chunks tie.
func _natural_less(left: String, right: String) -> bool:
	var i := 0
	var j := 0
	while i < left.length() and j < right.length():
		var left_digit := _is_digit(left.substr(i, 1))
		var right_digit := _is_digit(right.substr(j, 1))
		if left_digit and right_digit:
			var left_start := i
			while i < left.length() and _is_digit(left.substr(i, 1)):
				i += 1
			var right_start := j
			while j < right.length() and _is_digit(right.substr(j, 1)):
				j += 1
			var left_run := left.substr(left_start, i - left_start).lstrip("0")
			var right_run := right.substr(right_start, j - right_start).lstrip("0")
			if left_run.length() != right_run.length():
				return left_run.length() < right_run.length()
			if left_run != right_run:
				return left_run < right_run
		else:
			var left_char := left.substr(i, 1)
			var right_char := right.substr(j, 1)
			if left_char != right_char:
				return left_char < right_char
			i += 1
			j += 1
	if i >= left.length() and j >= right.length():
		return left < right
	return i >= left.length()


func _is_digit(text: String) -> bool:
	return text.length() == 1 and text >= "0" and text <= "9"


func _sort_mode_text(mode: String) -> String:
	var spec: Array = SORT_KEYS.get(mode, [])
	if spec.size() == 2:
		return _t(str(spec[0]), str(spec[1]))
	return _t("base.ui.happiness.sort.default", "Default")


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var mode_text := _sort_mode_text(_sort_mode)
	_sort_button.text = _clip(
		_t("base.ui.happiness.sort.label", "Sort: {mode}", {"mode": mode_text}),
		A11Y_NAME_LIMIT
	)
	_sort_button.accessibility_name = _clip(
		_t(
			"base.ui.happiness.sort.a11y_name",
			"Sort happiness factors: {mode}",
			{"mode": mode_text}
		),
		A11Y_NAME_LIMIT
	)
	_sort_button.accessibility_description = _clip(
		_t(
			"base.ui.happiness.sort.desc",
			"Press Enter, Space, A, Left, or Right to change the row sort order."
		),
		A11Y_DESCRIPTION_LIMIT
	)


func _sort_announcement() -> String:
	var mode_text := _sort_mode_text(_sort_mode)
	if _rows.is_empty():
		return _t(
			"base.ui.happiness.sort.announce_empty",
			"Sorted by {mode}. No factors.",
			{"mode": mode_text}
		)
	return _t(
		"base.ui.happiness.sort.announce",
		"Sorted by {mode}. {count} factors.",
		{"mode": mode_text, "count": _fmt_int(_rows.size())}
	)


## Reorder the existing row blocks and the focus-ring list to the active sort.
## No nodes are allocated and a focused/expanded row keeps its factor id.
func _apply_display_order() -> void:
	if _rows_box == null:
		return
	var focused_key := _focused_row_key()
	var ordered := _ordered_factor_ids()
	for index in ordered.size():
		_rows_box.move_child(_row_blocks[ordered[index]]["block"], index)
	_rows.clear()
	for key in ordered:
		_rows.append(_row_blocks[key]["button"] as Button)
	if is_inside_tree():
		_wire_focus_ring()
	if not focused_key.is_empty() and _row_blocks.has(focused_key):
		(_row_blocks[focused_key]["button"] as Button).grab_focus()


func _focused_row_key() -> String:
	for row in _rows:
		if row.has_focus():
			return str(row.get_meta("happiness_factor_id", ""))
	return ""


func _finite_or_null(value) -> Variant:
	if value == null:
		return null
	if value is int:
		return float(value)
	if value is float and is_finite(value):
		return value
	return null


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _action_bar != null and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible \
		and _has_model() and is_visible_in_tree()


func actions_enabled() -> bool:
	return actions_visible() and not _copy_button.disabled \
		and not _export_button.disabled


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


func has_action_focus() -> bool:
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func focused_action() -> String:
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


## Any happiness control owns focus (a factor row or Sort/Copy/Export).
func has_control_focus() -> bool:
	return has_row_focus() or has_sort_focus() or has_action_focus()


func focus_copy() -> bool:
	if _copy_button == null or not _copy_button.is_visible_in_tree() \
			or _copy_button.disabled:
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not _export_button.is_visible_in_tree() \
			or _export_button.disabled:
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


func live_label() -> Label:
	return _live


func accessibility_snapshot() -> Dictionary:
	return {
		"title": {
			"name": _title.accessibility_name,
			"description": _title.accessibility_description,
		},
		"overall": {
			"name": _overall.accessibility_name,
			"description": _overall.accessibility_description,
		},
		"counts": {
			"name": _counts.accessibility_name,
			"description": _counts.accessibility_description,
		},
		"top_driver": {
			"name": _top_driver.accessibility_name,
			"description": _top_driver.accessibility_description,
		},
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": _copy_button.accessibility_description if _copy_button != null else "",
		"export": _export_button.accessibility_name if _export_button != null else "",
		"export_desc": _export_button.accessibility_description if _export_button != null else "",
		"sort": _sort_button.accessibility_name if _sort_button != null else "",
		"sort_desc": _sort_button.accessibility_description if _sort_button != null else "",
		"sort_text": sort_text(),
		"sort_mode": _sort_mode,
		"status": _status.accessibility_name if _status != null else "",
		"live": {
			"name": _live.accessibility_name,
			"description": _live.accessibility_description,
			"text": _live.text,
			"level": int(_live.accessibility_live),
		},
	}


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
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


func _has_model() -> bool:
	return bool(_state.get("ok", false)) \
		and bool(_state.get("available", false)) \
		and not bool(_state.get("empty", false)) \
		and not _factors.is_empty()


func _missing_status() -> String:
	if not bool(_state.get("ok", false)):
		return "unavailable"
	if not is_visible_in_tree():
		return "closed"
	if bool(_state.get("empty", false)):
		return "empty"
	if not bool(_state.get("available", false)):
		return "unavailable"
	if _factors.is_empty():
		return "empty"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.happiness.copy_empty" if is_copy
			else "base.ui.happiness.export_empty",
			"No happiness factors to copy." if is_copy
			else "No happiness factors to export."
		)
	if status == "closed":
		return _t(
			"base.ui.happiness.copy_closed" if is_copy
			else "base.ui.happiness.export_closed",
			"Happiness breakdown closed; nothing to copy." if is_copy
			else "Happiness breakdown closed; nothing to export."
		)
	return _t(
		"base.ui.happiness.copy_unavailable" if is_copy
		else "base.ui.happiness.export_unavailable",
		"Happiness breakdown unavailable; nothing to copy." if is_copy
		else "Happiness breakdown unavailable; nothing to export."
	)


func export_columns() -> Array:
	return [
		_t("base.ui.happiness.export.column.scope", "Scope"),
		_t("base.ui.happiness.export.column.id", "ID"),
		_t("base.ui.happiness.export.column.group", "Group"),
		_t("base.ui.happiness.export.column.name", "Name"),
		_t("base.ui.happiness.export.column.type", "Type"),
		_t("base.ui.happiness.export.column.unit", "Unit"),
		_t("base.ui.happiness.export.column.value", "Value"),
		_t("base.ui.happiness.export.column.weight", "Weight (pts)"),
		_t("base.ui.happiness.export.column.contribution", "Contribution (pts)"),
		_t("base.ui.happiness.export.column.status", "Status"),
		_t("base.ui.happiness.export.column.available", "Available"),
		_t("base.ui.happiness.export.column.reason", "Reason"),
		_t("base.ui.happiness.export.column.remediation", "Remediation"),
		_t("base.ui.happiness.export.column.advisor_code", "Advisor code"),
		_t("base.ui.happiness.export.column.advisor", "Advisor"),
		_t("base.ui.happiness.export.column.missing", "Missing"),
	]


func _group_label(code: String) -> String:
	if code.is_empty():
		return DASH
	return _t("base.ui.happiness.group.%s" % code, code.capitalize())


func _export_type_label(factor: Dictionary) -> String:
	if not bool(factor.get("exact_present", false)):
		return DASH
	if bool(factor.get("exact", false)):
		return _t("base.ui.happiness.export.type.exact", "Exact")
	return _t("base.ui.happiness.export.type.diagnostic", "Diagnostic")


func _export_available_label(factor: Dictionary) -> String:
	if not bool(factor.get("available_present", false)):
		return DASH
	if bool(factor.get("available", false)):
		return _t("base.ui.happiness.export.yes", "Yes")
	return _t("base.ui.happiness.export.no", "No")


func _missing_label(key: String, fallback: String) -> String:
	return _t("base.ui.happiness.missing.%s" % key, fallback)


## Every modeled city happiness factor (all 18 fixed rows) in the active
## display sort order, independent of accordion expansion, row focus, and
## payload order. Default is the deterministic model order (unchanged bytes);
## the other modes follow the same order as the displayed rows. Absent/
## non-finite fields stay `—` with a localized reason in Missing.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_model():
		return rows
	for key in _ordered_factor_ids():
		var factor: Dictionary = _factors.get(key, {})
		rows.append(_build_export_row(key, factor))
	return rows


func _build_export_row(key: String, factor: Dictionary) -> Array:
	var missing: PackedStringArray = PackedStringArray()
	var available := bool(factor.get("available", false))
	var group_code := str(factor.get("group", "")).strip_edges()
	var group_text := DASH
	if bool(factor.get("group_present", false)) and not group_code.is_empty():
		group_text = _group_label(group_code)
	else:
		missing.append(_missing_label("group", "Factor group unavailable."))
	var name_text := _factor_name(key, str(factor.get("label", "")))
	var type_text := _export_type_label(factor)
	if type_text == DASH:
		missing.append(_missing_label("type", "Factor type unavailable."))
	var unit_text := DASH
	if bool(factor.get("unit_present", false)):
		unit_text = str(factor.get("unit", ""))
	else:
		missing.append(_missing_label("unit", "Unit unavailable."))
	var value_number = factor.get("value", null)
	var value_text := DASH
	if value_number != null and (value_number is int or value_number is float) \
			and is_finite(float(value_number)):
		value_text = _format_value(factor)
	else:
		missing.append(_missing_label("value", "Value unavailable."))
	var weight_number = factor.get("weight", null)
	var weight_text := DASH
	if bool(factor.get("weight_present", false)) and weight_number != null \
			and (weight_number is int or weight_number is float) \
			and is_finite(float(weight_number)):
		weight_text = _fmt_float(float(weight_number) * 100.0, 1)
	else:
		missing.append(_missing_label("weight", "Weight unavailable."))
	var contribution_number = factor.get("contribution", null)
	var contribution_text := DASH
	if contribution_number != null \
			and (contribution_number is int or contribution_number is float) \
			and is_finite(float(contribution_number)):
		contribution_text = _fmt_signed(float(contribution_number) * 100.0, 1)
	else:
		missing.append(_missing_label("contribution", "Contribution unavailable."))
	var status_text := DASH
	if bool(factor.get("status_present", false)):
		status_text = _status_name(str(factor.get("status", "unavailable")))
	else:
		missing.append(_missing_label("status", "Status unavailable."))
	var available_text := _export_available_label(factor)
	if available_text == DASH:
		missing.append(_missing_label("available", "Availability unavailable."))
	var reason_text := DASH
	var reason_key := str(factor.get("reason_key", ""))
	var reason_label := str(factor.get("reason_label", ""))
	var reason_code := str(factor.get("reason", ""))
	if not reason_key.is_empty() or not reason_label.is_empty():
		reason_text = _localize_reason(reason_key, reason_label)
	elif not reason_code.is_empty():
		reason_text = reason_code
	elif not available:
		missing.append(_missing_label("reason", "Reason unavailable."))
	var remediation_text := DASH
	var remediation_key := str(factor.get("remediation_key", ""))
	var remediation_raw := str(factor.get("remediation", ""))
	if not remediation_key.is_empty():
		remediation_text = _t(
			remediation_key,
			remediation_raw if not remediation_raw.is_empty() else "Unavailable."
		)
	elif not remediation_raw.is_empty():
		remediation_text = remediation_raw
	var advisor_code := str(factor.get("advisor_code", ""))
	var advisor_code_text := advisor_code if not advisor_code.is_empty() else DASH
	var advisor_text := DASH
	if not advisor_code.is_empty():
		var advisor_title := _advisor_title(advisor_code)
		advisor_text = advisor_title if not advisor_title.is_empty() else advisor_code
	return [
		_t("base.ui.happiness.export.scope.city", "City"),
		key,
		group_text,
		name_text,
		type_text,
		unit_text,
		value_text,
		weight_text,
		contribution_text,
		status_text,
		available_text,
		reason_text,
		remediation_text,
		advisor_code_text,
		advisor_text,
		DASH if missing.is_empty() else " ".join(missing),
	]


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


func _fmt_count_or_dash(value) -> String:
	if value == null:
		return DASH
	return _fmt_int(int(value))


func _impact_or_dash(value) -> String:
	if value == null:
		return DASH
	return _impact_text(value)


func _tolerance_or_dash(value) -> String:
	if value == null:
		return DASH
	if not (value is int or value is float):
		return DASH
	var number := float(value)
	if not is_finite(number):
		return DASH
	return _t(
		"base.ui.happiness.impact.points",
		"{points} pts",
		{"points": _fmt_float(number * 100.0, 2)}
	)


func _reconcile_status_text() -> String:
	var reconcile_value = _state.get("reconcile", null)
	if reconcile_value == null:
		return DASH
	if bool(reconcile_value):
		return _t("base.ui.happiness.export.reconciled", "reconciled")
	return _t("base.ui.happiness.export.not_reconciled", "not reconciled")


func export_text() -> String:
	if not _has_model():
		return ""
	var summary_line := _t(
		"base.ui.happiness.export.summary",
		"{title} — {overall} · {counts}",
		{"title": _title.text, "overall": _overall.text, "counts": _counts.text}
	)
	var detail_line := _t(
		"base.ui.happiness.export.detail",
		"{top_driver} · {population} residents · {households} households",
		{
			"top_driver": _top_driver.text,
			"population": _fmt_count_or_dash(_state.get("population", null)),
			"households": _fmt_count_or_dash(_state.get("households", null)),
		}
	)
	var reconcile_line := _t(
		"base.ui.happiness.export.reconcile",
		"Contribution sum {sum} · delta {delta} · tolerance {tolerance} · {status}",
		{
			"sum": _impact_or_dash(_state.get("contribution_sum", null)),
			"delta": _impact_or_dash(_state.get("reconcile_delta", null)),
			"tolerance": _tolerance_or_dash(_state.get("reconcile_tolerance", null)),
			"status": _reconcile_status_text(),
		}
	)
	var lines: PackedStringArray = PackedStringArray()
	lines.append("# " + summary_line.replace("\n", " "))
	lines.append("# " + detail_line.replace("\n", " "))
	lines.append("# " + reconcile_line.replace("\n", " "))
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	return "\n".join(lines) + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _has_model():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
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


## Record every modeled city happiness factor as TSV in the clipboard
## (headless reports the unavailable clipboard instead of pretending it wrote).
## Empty/unavailable/closed states refuse with explicit status and no text.
func copy_happiness() -> Dictionary:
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
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = missing_status
		_last_copy_result = result
		var missing_msg := _missing_message(missing_status, "copy")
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
	_last_copy_result = result
	var msg: String
	if result["status"] == "copied":
		msg = _t(
			"base.ui.happiness.copied",
			"Copied {rows} happiness factor rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.happiness.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} happiness factor rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


func copy_happiness_breakdown() -> Dictionary:
	return copy_happiness()


## Export the full modeled city happiness breakdown as deterministic TSV.
## Writes through a `.tmp` sibling plus rename so a partial file never appears
## under the final name. Empty/unavailable/closed/oversized panels refuse
## before any filesystem write. `path` overrides
## `user://exports/happiness_breakdown.tsv`.
func export_happiness(path: String = "") -> Dictionary:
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
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = missing_status
		_last_export_result = result
		var missing_msg := _missing_message(missing_status, "export")
		_set_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		var large_msg := _t(
			"base.ui.happiness.export_too_large",
			"Happiness breakdown too large to export."
		)
		_set_status(large_msg)
		_announce(large_msg, "export")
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
		result["error"] = fail_reason
		_last_export_result = result
		var failed_msg := _t(
			"base.ui.happiness.export_failed",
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
	_last_export_result = result
	var msg := _t(
		"base.ui.happiness.exported",
		"Exported {rows} happiness factor rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func export_happiness_breakdown(path: String = "") -> Dictionary:
	return export_happiness(path)


func _on_copy_pressed() -> void:
	copy_happiness()


func _on_export_pressed() -> void:
	export_happiness()


func _release_action_focus() -> void:
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()
	if _sort_button != null and _sort_button.has_focus():
		_sort_button.release_focus()


func _switch_action(step: int) -> void:
	var actions: Array = [_copy_button, _export_button, _sort_button]
	var index := 0
	for i in actions.size():
		if (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	(actions[next] as Button).grab_focus()


func _activate_action() -> void:
	if _copy_button != null and _copy_button.has_focus():
		copy_happiness()
	elif _export_button != null and _export_button.has_focus():
		export_happiness()


func _apply_action_availability(previous_action: String = "") -> void:
	var shown := _has_model() and is_visible_in_tree()
	if _action_bar != null:
		_action_bar.visible = shown
	if _copy_button != null:
		_copy_button.disabled = not shown
	if _export_button != null:
		_export_button.disabled = not shown
	if _sort_button != null:
		_sort_button.disabled = not shown
	if not shown:
		_release_action_focus()
	elif previous_action != "" and focused_action().is_empty():
		if previous_action == "copy":
			focus_copy()
		else:
			focus_export()


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_STATUS_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT
		)


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "happiness_action", _render_action_button.bind(button))
	_render_action_button(button)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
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


# --- rendering -------------------------------------------------------------

func _refresh_titles() -> void:
	_title.text = _t("base.ui.happiness.title", "Happiness breakdown")
	_refresh_sort_label()
	var a11y_title := _t("base.ui.happiness.a11y.title", "Happiness breakdown")
	_title.accessibility_name = _clip(a11y_title, A11Y_NAME_LIMIT)
	_title.accessibility_description = _clip(a11y_title, A11Y_DESCRIPTION_LIMIT)
	_live.accessibility_name = _clip(
		_t("base.ui.happiness.a11y.live", "Happiness announcements"),
		A11Y_NAME_LIMIT
	)
	_live.accessibility_description = _clip(
		_t("base.ui.happiness.a11y.live_desc", "Happiness factor announcements."),
		A11Y_DESCRIPTION_LIMIT
	)
	if _copy_button != null:
		_copy_button.text = _t("base.ui.happiness.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT
		)
		_copy_button.accessibility_description = _clip(
			_t(
				"base.ui.happiness.copy_desc",
				"Copy all happiness factor rows as TSV."
			),
			A11Y_DESCRIPTION_LIMIT
		)
	if _export_button != null:
		_export_button.text = _t("base.ui.happiness.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT
		)
		_export_button.accessibility_description = _clip(
			_t(
				"base.ui.happiness.export_desc",
				"Save all happiness factor rows as a TSV file."
			),
			A11Y_DESCRIPTION_LIMIT
		)
	if _status != null and not _status_text.is_empty():
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT
		)
	if _state.is_empty():
		_counts.text = ""
		_empty.text = ""
		_empty.visible = false


func _render_state(previous_action: String = "") -> void:
	if _i18n == null and _state.is_empty():
		return
	var available := bool(_state.get("available", false))
	var ok := bool(_state.get("ok", false))
	var overall = _state.get("overall", null)
	if available and overall != null:
		var percent := roundi(clampf(float(overall), 0.0, 1.0) * 100.0)
		_overall.text = _t(
			"base.ui.happiness.overall",
			"Happiness: {value}%",
			{"value": _fmt_int(percent)}
		)
	else:
		_overall.text = _t("base.ui.happiness.overall_unavailable", "Happiness: —")
	_overall.accessibility_name = _clip(_overall.text, A11Y_NAME_LIMIT)
	_overall.accessibility_description = _clip(_overall.text, A11Y_DESCRIPTION_LIMIT)

	if ok:
		_counts.text = _t(
			"base.ui.happiness.counts",
			"{total} factors · {scored} scored · {diagnostic} diagnostic",
			{
				"total": _fmt_int(int(_state.get("factor_count", 0))),
				"scored": _fmt_int(int(_state.get("exact_count", 0))),
				"diagnostic": _fmt_int(int(_state.get("diagnostic_count", 0))),
			}
		)
	else:
		_counts.text = _t("base.ui.happiness.counts_unavailable", "Factors: —")
	_counts.accessibility_name = _clip(_counts.text, A11Y_NAME_LIMIT)
	_counts.accessibility_description = _clip(_counts.text, A11Y_DESCRIPTION_LIMIT)

	var top: Dictionary = _state.get("top_driver", {})
	if available and not top.is_empty():
		var top_id := str(top.get("id", ""))
		var top_name := _factor_name(top_id, str(top.get("label", top_id)))
		_top_driver.text = _t(
			"base.ui.happiness.top_driver",
			"Top driver: {name} {impact}",
			{
				"name": top_name,
				"impact": _impact_text(top.get("contribution", null)),
			}
		)
	else:
		_top_driver.text = _t("base.ui.happiness.top_driver_unavailable", "Top driver: —")
	_top_driver.accessibility_name = _clip(_top_driver.text, A11Y_NAME_LIMIT)
	_top_driver.accessibility_description = _clip(_top_driver.text, A11Y_DESCRIPTION_LIMIT)

	var empty := not available
	_empty.visible = empty
	if empty:
		var reason := _localize_reason(
			str(_state.get("empty_reason_key", "")),
			str(_state.get("empty_reason_label", "Unavailable."))
		)
		_empty.text = _t(
			"base.ui.happiness.empty_reason",
			"Unavailable: {reason}",
			{"reason": reason}
		)
		_empty.accessibility_name = _clip(_empty.text, A11Y_NAME_LIMIT)
		_empty.accessibility_description = _clip(_empty.text, A11Y_DESCRIPTION_LIMIT)
	else:
		_empty.text = ""

	_apply_display_order()
	for key in _ordered_factor_ids():
		_refresh_row(key)
	_refresh_hint()
	_apply_action_availability(previous_action)


func _refresh_hint() -> void:
	var any_expanded := false
	for key in FACTOR_IDS:
		if bool(_expanded.get(key, false)):
			any_expanded = true
	_hint.text = _t(
		"base.ui.happiness.collapse_hint" if any_expanded else "base.ui.happiness.expand_hint",
		"Enter: hide factor detail" if any_expanded else "Enter: show factor detail"
	)
	_hint.accessibility_name = _clip(_hint.text, A11Y_NAME_LIMIT)


func _refresh_row(key: String) -> void:
	var block: Dictionary = _row_blocks[key]
	var button: Button = block["button"]
	var label: Label = block["detail"]
	var factor: Dictionary = _factors.get(key, {})
	var fallback_label := str(factor.get("label", key.capitalize().replace("_", " ")))
	var name := _factor_name(key, fallback_label)
	var available := bool(factor.get("available", false))
	var status := str(factor.get("status", "unavailable")) if available else "unavailable"
	var expanded := bool(_expanded.get(key, false))
	var marker := "▾" if expanded else ("◂" if is_layout_rtl() else "▸")
	var status_label := _status_name(status)
	var detail_text_value := ""
	var name_text := ""

	if available:
		var value_text := _format_value(factor)
		var impact_text := (
			_impact_text(factor.get("contribution", null))
			if bool(factor.get("exact", false))
			else _t("base.ui.happiness.impact.diagnostic", "diagnostic")
		)
		button.text = "%s %s" % [
			marker,
			_t(
				"base.ui.happiness.row",
				"{name}: {value} · {status} · {impact}",
				{
					"name": name,
					"value": value_text,
					"status": status_label,
					"impact": impact_text,
				}
			),
		]
		Design.set_color_role(button, "font_color", _status_role(status))
		detail_text_value = _available_detail(factor)
		name_text = _t(
			"base.ui.happiness.a11y.row",
			"{name}: {value}, {status}, {impact}",
			{
				"name": name,
				"value": value_text,
				"status": status_label,
				"impact": impact_text,
			}
		)
	else:
		var reason := _localize_reason(
			str(factor.get("reason_key", "")),
			str(factor.get("reason_label", "Unavailable."))
		)
		button.text = "%s %s" % [
			marker,
			_t(
				"base.ui.happiness.row_unavailable",
				"{name}: {value} · {reason}",
				{"name": name, "value": "—", "reason": reason}
			),
		]
		Design.set_color_role(button, "font_color", "text_muted")
		detail_text_value = _t(
			"base.ui.happiness.detail.unavailable",
			"Reason: {reason}",
			{"reason": reason}
		)
		name_text = _t(
			"base.ui.happiness.a11y.row_unavailable",
			"{name}: not available, {reason}",
			{"name": name, "reason": reason}
		)

	label.visible = expanded
	label.text = detail_text_value if expanded else ""
	_a11y_names[key] = _clip(name_text, A11Y_NAME_LIMIT)
	var description := detail_text_value if expanded else _t(
		"base.ui.happiness.a11y.collapsed",
		"Enter to show factor detail."
	)
	_a11y_descriptions[key] = _clip(description, A11Y_DESCRIPTION_LIMIT)
	button.accessibility_name = _a11y_names[key]
	button.accessibility_description = _a11y_descriptions[key]


func _available_detail(factor: Dictionary) -> String:
	var parts: PackedStringArray = []
	if bool(factor.get("exact", false)):
		var weight := float(factor.get("weight", 0.0))
		parts.append(_t(
			"base.ui.happiness.detail.exact",
			"Weight {weight} pts · impact {impact}",
			{
				"weight": _fmt_float(weight * 100.0, 1),
				"impact": _impact_text(factor.get("contribution", null)),
			}
		))
	else:
		parts.append(_t(
			"base.ui.happiness.detail.diagnostic",
			"Diagnostic only · not in the formula"
		))
	var remediation_key := str(factor.get("remediation_key", ""))
	if not remediation_key.is_empty():
		var action := _t(
			remediation_key,
			str(factor.get("remediation", "Unavailable."))
		)
		parts.append(_t(
			"base.ui.happiness.detail.action",
			"Suggested: {action}",
			{"action": action}
		))
	var advisor_code := str(factor.get("advisor_code", ""))
	if not advisor_code.is_empty():
		var title := _advisor_title(advisor_code)
		if not title.is_empty():
			parts.append(_t(
				"base.ui.happiness.detail.advisor",
				"Advisor: {title}",
				{"title": title}
			))
	return " · ".join(parts)


func _announce_state_if_changed() -> void:
	var top: Dictionary = _state.get("top_driver", {})
	var statuses := PackedStringArray()
	for key in FACTOR_IDS:
		var factor: Dictionary = _factors.get(key, {})
		statuses.append("%s:%s" % [
			key,
			str(factor.get("status", "unavailable")) + ":" + str(factor.get("available", false)),
		])
	var signature := "%s|%s|%s|%s|%s|%s|%s" % [
		str(_state.get("ok", false)),
		str(_state.get("available", false)),
		str(_state.get("overall", "")),
		str(top.get("id", "")),
		str(top.get("contribution", "")),
		str(_state.get("empty_reason", "")),
		",".join(statuses),
	]
	if _has_rendered and signature == _state_signature:
		return
	_state_signature = signature
	if not bool(_state.get("ok", false)):
		_announce(_t("base.ui.happiness.announce.unavailable", "Happiness unavailable: {reason}", {
			"reason": _localize_reason("", "Unavailable."),
		}), "state")
		return
	if not bool(_state.get("available", false)):
		var reason := _localize_reason(
			str(_state.get("empty_reason_key", "")),
			str(_state.get("empty_reason_label", "Unavailable."))
		)
		_announce(_t("base.ui.happiness.announce.unavailable", "Happiness unavailable: {reason}", {
			"reason": reason,
		}), "state")
		return
	var overall = _state.get("overall", null)
	var percent := roundi(clampf(float(overall), 0.0, 1.0) * 100.0) if overall != null else 0
	var top_name := ""
	var top_impact := "—"
	if not top.is_empty():
		top_name = _factor_name(str(top.get("id", "")), str(top.get("label", "")))
		top_impact = _impact_text(top.get("contribution", null))
	_announce(_t(
		"base.ui.happiness.announce.state",
		"Happiness {value}%: top driver {name} {impact}",
		{
			"value": _fmt_int(percent),
			"name": top_name,
			"impact": top_impact,
		}
	), "state")


func _announce(text: String, kind: String) -> void:
	var message := _clip(text, A11Y_LIVE_LIMIT)
	if message.is_empty():
		return
	_live.text = message
	_live.accessibility_name = _clip(
		_t("base.ui.happiness.a11y.live", "Happiness announcements"),
		A11Y_NAME_LIMIT
	)
	_live.accessibility_description = message
	_live.accessibility_live = A11Y_LIVE_POLITE
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


# --- formatting helpers ----------------------------------------------------

func _parse_factor(item: Dictionary) -> Dictionary:
	var available := bool(item.get("available", false))
	var weight_value = _number_or_null(item.get("weight", null))
	var group_text := str(item.get("group", "")).strip_edges()
	var unit_text := str(item.get("unit", "")).strip_edges()
	var status_text := str(item.get("status", "")).strip_edges()
	return {
		"id": str(item.get("id", "")),
		"group": str(item.get("group", "")),
		"group_present": not group_text.is_empty(),
		"exact": bool(item.get("exact", false)),
		"exact_present": item.has("exact"),
		"label_key": str(item.get("label_key", "")),
		"label": str(item.get("label", "")),
		"unit": str(item.get("unit", "")),
		"unit_present": not unit_text.is_empty(),
		"value": _number_or_null(item.get("value", null)),
		"weight": float(weight_value) if weight_value != null else 0.0,
		"weight_present": weight_value != null,
		"contribution": _number_or_null(item.get("contribution", null)),
		"status": (status_text if not status_text.is_empty() else "unavailable") if available else "unavailable",
		"status_present": not status_text.is_empty(),
		"available": available,
		"available_present": item.has("available"),
		"reason": str(item.get("reason", "")),
		"reason_key": str(item.get("reason_key", "")),
		"reason_label": str(item.get("reason_label", "")),
		"remediation_key": str(item.get("remediation_key", "")),
		"remediation": str(item.get("remediation", "")),
		"advisor_code": str(item.get("advisor_code", "")),
	}


func _format_value(factor: Dictionary) -> String:
	var value = factor.get("value", null)
	if value == null or not (value is int or value is float) or not is_finite(float(value)):
		return "—"
	var number := float(value)
	match str(factor.get("unit", "")):
		"share":
			return _fmt_float(clampf(number, 0.0, 1.0) * 100.0, 0) + "%"
		"m":
			return _fmt_float(maxf(number, 0.0), 0) + " " + _t("base.ui.happiness.unit.m", "m")
		"multiplier":
			return _fmt_float(number, 2) + "×"
		"currency_per_day":
			return _t(
				"base.ui.happiness.unit.currency_per_day",
				"{amount}/day",
				{"amount": _fmt_signed(number, 0)}
			)
		_:
			return _fmt_float(number, 1)


func _impact_text(contribution) -> String:
	if contribution == null or not (contribution is int or contribution is float):
		return "—"
	var value := float(contribution)
	if not is_finite(value):
		return "—"
	return _t(
		"base.ui.happiness.impact.points",
		"{points} pts",
		{"points": _fmt_signed(value * 100.0, 1)}
	)


func _fmt_signed(value: float, decimals: int) -> String:
	if not is_finite(value):
		return "—"
	var threshold := 0.5 / pow(10.0, float(decimals))
	var shown := 0.0 if absf(value) < threshold else value
	var text := _fmt_float(shown, decimals)
	if shown > 0.0 and not text.begins_with("+"):
		return "+" + text
	return text


func _fmt_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _fmt_float(value: float, decimals: int) -> String:
	if not is_finite(value):
		return "—"
	if _i18n != null:
		return _i18n.format_float(value, decimals)
	return (("%." + str(decimals) + "f") % value)


func _factor_name(key: String, fallback: String) -> String:
	var fb := fallback if not fallback.is_empty() else key.capitalize().replace("_", " ")
	return _t("base.ui.happiness.factor.%s" % key, fb)


func _status_name(status: String) -> String:
	return _t(
		"base.ui.happiness.status.%s" % status,
		status.capitalize()
	)


func _status_role(status: String) -> String:
	match status:
		"good":
			return "success"
		"warn":
			return "accent"
		"bad":
			return "danger"
		"neutral":
			return "text"
		_:
			return "text_muted"


func _localize_reason(key: String, fallback: String) -> String:
	var use_key := key if not key.is_empty() else "base.ui.happiness.reason.unavailable"
	var use_fallback := fallback if not fallback.is_empty() else "Unavailable."
	return _t(use_key, use_fallback)


func _advisor_title(code: String) -> String:
	if _i18n != null and _i18n.has_method("advisor_title"):
		var title := str(_i18n.advisor_title(code, ""))
		if not title.is_empty() and not title.begins_with("!"):
			return title
	return ""


func _make_label(node_name: String, font_size: int, role: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.add_theme_font_size_override("font_size", font_size)
	Design.set_color_role(label, "font_color", role)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.focus_mode = Control.FOCUS_NONE
	return label


func _pascal(key: String) -> String:
	return key.to_pascal_case()


func _on_row_pressed(key: String) -> void:
	var block: Dictionary = _row_blocks.get(key, {})
	if block.is_empty():
		return
	(block["button"] as Button).grab_focus()
	toggle(key)


func _wire_focus_ring() -> void:
	for index in _rows.size():
		var previous := _rows[(index - 1 + _rows.size()) % _rows.size()]
		var next := _rows[(index + 1) % _rows.size()]
		_rows[index].focus_neighbor_top = previous.get_path()
		_rows[index].focus_neighbor_bottom = next.get_path()
	if _copy_button != null and _export_button != null and not _rows.is_empty():
		_copy_button.focus_neighbor_left = _export_button.get_path()
		_copy_button.focus_neighbor_right = _export_button.get_path()
		_export_button.focus_neighbor_left = _copy_button.get_path()
		_export_button.focus_neighbor_right = _copy_button.get_path()
		_copy_button.focus_neighbor_top = _rows[_rows.size() - 1].get_path()
		_export_button.focus_neighbor_top = _rows[_rows.size() - 1].get_path()
		_copy_button.focus_neighbor_bottom = _rows[0].get_path()
		_export_button.focus_neighbor_bottom = _rows[0].get_path()
	if _sort_button != null and _copy_button != null and not _rows.is_empty():
		_sort_button.focus_neighbor_top = _rows[_rows.size() - 1].get_path()
		_sort_button.focus_neighbor_bottom = _copy_button.get_path()
		_sort_button.focus_neighbor_left = _sort_button.get_path()
		_sort_button.focus_neighbor_right = _sort_button.get_path()


## Shared chrome for the flat factor rows: transparent resting row, hover and
## selected tints, and the 2 px focus ring.
func _apply_row_chrome(button: Button) -> void:
	Design.set_style_role(button, "normal", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
	Design.set_style_role(button, "hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(button, "pressed", func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED))
	Design.set_style_role(button, "focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))


func _int_or_null(value) -> Variant:
	if value == null:
		return null
	if value is int:
		return int(value)
	if value is float and is_finite(value) and value == floor(value):
		return int(value)
	if value is String and value.is_valid_int():
		return int(value)
	return null


func _bool_or_null(value) -> Variant:
	if value is bool:
		return bool(value)
	return null


func _number_or_null(value) -> Variant:
	if value == null:
		return null
	if value is int:
		return float(value)
	if value is float and is_finite(value):
		return value
	if value is String and value.is_valid_float():
		var parsed := float(value)
		return parsed if is_finite(parsed) else null
	return null


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n != null:
		return _i18n.t(key, params)
	if params.is_empty():
		return fallback
	var text := fallback
	for name in params:
		text = text.replace("{%s}" % name, str(params[name]))
	return text


func _clip(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped
