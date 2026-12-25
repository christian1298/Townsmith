extends VBoxContainer

## Read-only "Construction queue" section for the F1 city dashboard
## (docs/57 §5.14, docs/100 B-136, docs/101).
##
## Consumes the existing bridge `construction_sites()` and `world_placements()`
## payloads. It excludes completed sites, renders at most MAX_ROWS focusable
## rows with an aggregated overflow label and phase counts, and never writes a
## store, save, or checksum. A focusable status filter cycles All -> Active ->
## Stalled (session-only, All default) before the row cap while preserving
## filtered counts, filtered phase counts/overflow, and a localized no-match
## state. A focusable sort selector cycles Default -> ID -> ETA -> Phase
## (session-only, Default default, resets on reveal/open, preserved through
## refresh/configure) AFTER the status filter and BEFORE the 32-row cap:
##   - Default: exact original order, stalled sites first then placement id
##     ascending (input order tie).
##   - ID: placement id ascending (input order tie).
##   - ETA: valid staffed/unstalled finite eta_s ascending, then missing/
##     stalled/invalid ETA last by placement id ascending (the same eligibility
##     as the displayed ETA cell); placement id and input order tie.
##   - Phase: panel PHASE_ORDER survey..inspection ascending, unknown/empty
##     phase last, then placement id ascending within a phase (input order tie).
## Names use the localized starter display table; missing fields render `—`
## with a localized reason on the screen-reader description. Progress carries
## a compact localized ETA when the bridge `eta_s` is present and the site is
## staffed and unstalled; otherwise the ETA cell reads `—` with its reason
## (stalled sites never advertise an active ETA).
##
## Layout is built once in `_init()`; `refresh()` only rewrites text,
## visibility, and accessibility properties, so the dashboard's 0.5 s cadence
## allocates no nodes. Activating a row emits `jump_requested(placement_id)`
## once; the world validates the placement and moves the camera through the
## shared fly-to path without changing selection or pause state. The status
## filter and sort selector sit in the section's focus ring (filter -> sort ->
## rows) and cycle on Enter/Space/A, Left/Right, or click while focused,
## announcing politely. Focusable Copy and Export TSV actions write every
## modeled site in deterministic Default order (stalled first, then placement
## id ascending) as localized TSV, independent of the current filter, sort,
## and 32-row display cap; Ctrl+C copies while the section owns focus.

signal jump_requested(placement_id: int)

const StalledSites = preload("res://stalled_sites.gd")
const ContentI18n = preload("res://content_i18n.gd")

const MAX_ROWS := 32
const FILTER_ALL := "all"
const FILTER_ACTIVE := "active"
const FILTER_STALLED := "stalled"
const FILTER_ORDER := [FILTER_ALL, FILTER_ACTIVE, FILTER_STALLED]
const SORT_DEFAULT := "default"
const SORT_ID := "id"
const SORT_ETA := "eta"
const SORT_PHASE := "phase"
const SORT_ORDER := [SORT_DEFAULT, SORT_ID, SORT_ETA, SORT_PHASE]
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const A11Y_STATUS_LIMIT := 160
const DASH := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "construction_queue.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576

const PHASE_ORDER := [
	"survey", "foundation", "structure", "envelope",
	"utilities", "finish", "inspection",
]
const PHASES := {
	"survey": {"key": "base.ui.building_detail.phase.survey", "fallback": "Survey"},
	"foundation": {"key": "base.ui.building_detail.phase.foundation", "fallback": "Foundation"},
	"structure": {"key": "base.ui.building_detail.phase.structure", "fallback": "Structure"},
	"envelope": {"key": "base.ui.building_detail.phase.envelope", "fallback": "Envelope"},
	"utilities": {"key": "base.ui.building_detail.phase.utilities", "fallback": "Utilities"},
	"finish": {"key": "base.ui.building_detail.phase.finish", "fallback": "Finish"},
	"inspection": {"key": "base.ui.building_detail.phase.inspection", "fallback": "Inspection"},
}
const TRADES := {
	"laborer": {"key": "base.ui.building_detail.trade.laborer", "fallback": "Laborer"},
	"carpenter": {"key": "base.ui.building_detail.trade.carpenter", "fallback": "Carpenter"},
	"mason": {"key": "base.ui.building_detail.trade.mason", "fallback": "Mason"},
	"steelworker": {"key": "base.ui.building_detail.trade.steelworker", "fallback": "Steelworker"},
	"electrician": {"key": "base.ui.building_detail.trade.electrician", "fallback": "Electrician"},
	"engineer": {"key": "base.ui.building_detail.trade.engineer", "fallback": "Engineer"},
}

const Design = preload("res://ui_theme.gd")

var _i18n
var _title: Label
var _summary: Label
var _filter_button: Button
var _filter_mode := FILTER_ALL
var _sort_button: Button
var _sort_mode := SORT_DEFAULT
var _phases: Label
var _reason: Label
var _overflow: Label
var _hint: Label
var _live: Label
var _rows: Array[Button] = []
var _rows_data: Array[Dictionary] = []
var _visible_count := 0
var _state: Dictionary = {}
var _has_data := false
var _last_construction: Dictionary = {}
var _last_placements: Dictionary = {}
var _last_reveal_instant := true
var _announce_count := 0
var _last_announcement := ""
var _last_announcement_kind := ""
var _action_bar: HBoxContainer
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
var _all_entries: Array[Dictionary] = []
var _placements_by_id: Dictionary = {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "ConstructionQueueTitle"
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_title, "font_color", "text")
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "ConstructionQueueSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_summary, "font_color", "text")
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_filter_button = Button.new()
	_filter_button.name = "ConstructionQueueFilter"
	_filter_button.focus_mode = Control.FOCUS_ALL
	_filter_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_filter_button.clip_text = true
	_filter_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_filter_button.custom_minimum_size = Vector2(0.0, 24.0)
	_filter_button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_filter_button, "font_color", "text")
	Design.set_color_role(_filter_button, "font_focus_color", "text")
	Design.set_color_role(_filter_button, "font_hover_color", "text")
	Design.set_color_role(_filter_button, "font_pressed_color", "text")
	Design.set_style_role(_filter_button, "normal", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
	Design.set_style_role(_filter_button, "hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(_filter_button, "pressed", func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED))
	Design.set_style_role(_filter_button, "focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))
	_filter_button.pressed.connect(_on_filter_pressed)
	add_child(_filter_button)

	_sort_button = Button.new()
	_sort_button.name = "ConstructionQueueSort"
	_sort_button.focus_mode = Control.FOCUS_ALL
	_sort_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_sort_button.clip_text = true
	_sort_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_sort_button.custom_minimum_size = Vector2(0.0, 24.0)
	_sort_button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_sort_button, "font_color", "text")
	Design.set_color_role(_sort_button, "font_focus_color", "text")
	Design.set_color_role(_sort_button, "font_hover_color", "text")
	Design.set_color_role(_sort_button, "font_pressed_color", "text")
	Design.set_style_role(_sort_button, "normal", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
	Design.set_style_role(_sort_button, "hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(_sort_button, "pressed", func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED))
	Design.set_style_role(_sort_button, "focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))
	_sort_button.pressed.connect(_on_sort_pressed)
	add_child(_sort_button)

	_phases = Label.new()
	_phases.name = "ConstructionQueuePhases"
	_phases.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_phases.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_phases, "font_color", "text_muted")
	_phases.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_phases.focus_mode = Control.FOCUS_NONE
	add_child(_phases)

	_reason = Label.new()
	_reason.name = "ConstructionQueueReason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reason.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_reason, "font_color", "accent")
	_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reason.focus_mode = Control.FOCUS_NONE
	_reason.visible = false
	add_child(_reason)

	for index in MAX_ROWS:
		var button := Button.new()
		button.name = "ConstructionQueueRow%d" % (index + 1)
		button.focus_mode = Control.FOCUS_ALL
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.clip_text = true
		button.mouse_filter = Control.MOUSE_FILTER_STOP
		button.custom_minimum_size = Vector2(0.0, 24.0)
		button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		Design.set_color_role(button, "font_color", "text")
		Design.set_color_role(button, "font_focus_color", "text")
		Design.set_color_role(button, "font_hover_color", "text")
		Design.set_color_role(button, "font_pressed_color", "text")
		Design.set_style_role(button, "normal", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
		Design.set_style_role(button, "hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
		Design.set_style_role(button, "pressed", func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED))
		Design.set_style_role(button, "focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))
		button.visible = false
		button.pressed.connect(_on_row_pressed.bind(index))
		add_child(button)
		_rows.append(button)

	_overflow = Label.new()
	_overflow.name = "ConstructionQueueOverflow"
	_overflow.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_overflow, "font_color", "text_muted")
	_overflow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overflow.focus_mode = Control.FOCUS_NONE
	_overflow.visible = false
	add_child(_overflow)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "ConstructionQueueActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "ConstructionQueueCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "ConstructionQueueExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "ConstructionQueueStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_status, "font_color", "success")
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_hint = Label.new()
	_hint.name = "ConstructionQueueHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_hint, "font_color", "text_muted")
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.focus_mode = Control.FOCUS_NONE
	add_child(_hint)

	_live = Label.new()
	_live.name = "ConstructionQueueA11y"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	# Data rows/summary/counts/status stay explicitly LTR while the section
	# mirrors as a unit (docs/16 §11c).
	for label in [_summary, _phases, _reason, _overflow, _hint, _status, _live]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for button in _rows:
		button.text_direction = Control.TEXT_DIRECTION_LTR

	_refresh_titles()
	_apply_empty()


func _ready() -> void:
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_wire_focus_ring()


## Re-resolve every recorded semantic role from the active theme mode. The
## dashboard panels live under the HUD CanvasLayer, outside the root theme's
## reach; visual only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


func configure(p_i18n) -> void:
	_i18n = p_i18n
	_refresh_titles()
	if _has_data:
		refresh(_last_construction, _last_placements)


func reveal() -> void:
	modulate.a = 1.0
	_last_reveal_instant = true
	if _sort_mode != SORT_DEFAULT:
		_sort_mode = SORT_DEFAULT
		if _has_data:
			refresh(_last_construction, _last_placements)
	_announce_reveal()
	_wire_focus_ring()


func last_reveal_instant() -> bool:
	return _last_reveal_instant


## Rewrite the queue from the existing bridge payloads. Returns the normalized
## snapshot for the world and the smoke; allocates no nodes after `_init()`.
func refresh(construction_data, placements_data = {}) -> Dictionary:
	var previous_focus_id := -1
	if has_row_focus():
		var old_focus := focused_index()
		if old_focus >= 0 and old_focus < _rows_data.size():
			previous_focus_id = int(_rows_data[old_focus].get("id", -1))
	var previous_action := focused_action() if has_action_focus() else ""
	var source: Dictionary = construction_data if construction_data is Dictionary else {}
	var placement_source: Dictionary = placements_data if placements_data is Dictionary else {}
	_last_construction = source
	_last_placements = placement_source
	_has_data = true

	var ok := construction_data is Dictionary and bool(source.get("ok", false))
	var error_code := str(source.get("error_code", ""))
	if error_code.is_empty():
		error_code = str(source.get("code", ""))
	var sites_value = source.get("sites", [])
	if not (sites_value is Array):
		ok = false
		sites_value = []

	var placements_by_id := {}
	var placements_value = placement_source.get("placements", [])
	if placements_value is Array:
		for raw_placement in placements_value:
			if raw_placement is Dictionary:
				placements_by_id[int((raw_placement as Dictionary).get("id", -1))] = raw_placement

	var all_entries: Array[Dictionary] = []
	if ok:
		var order_index := 0
		for raw_site in sites_value:
			if raw_site is Dictionary:
				var site: Dictionary = raw_site
				if not bool(site.get("complete", false)):
					var id := int(site.get("id", -1))
					var raw_reason := str(site.get("stall_reason", "")).strip_edges()
					if raw_reason.is_empty() and bool(site.get("payment_stalled", false)):
						raw_reason = "payment"
					var stalled := not raw_reason.is_empty()
					var phase_code := str(site.get("phase", "")).strip_edges()
					var entry := {
						"site": site,
						"id": id,
						"stalled": stalled,
						"raw_reason": raw_reason,
						"phase": phase_code,
						"order": order_index,
					}
					entry["eta_valid"] = _valid_eta_seconds(entry, site)
					var phase_rank := PHASE_ORDER.find(phase_code)
					entry["phase_rank"] = phase_rank if phase_rank >= 0 else PHASE_ORDER.size()
					all_entries.append(entry)
			order_index += 1

	_all_entries = all_entries.duplicate()
	_placements_by_id = placements_by_id.duplicate()
	var active_count := all_entries.size()
	var stalled_count := 0
	for entry in all_entries:
		if bool(entry.get("stalled", false)):
			stalled_count += 1

	# Filter before the cap, then apply the selected deterministic sort AFTER
	# the status filter and BEFORE the 32-row cap so counts, phase counts,
	# overflow, and empty/no-match copy stay honest.
	var entries: Array[Dictionary] = []
	var phase_counts: Dictionary = {}
	var matched_active := 0
	var matched_stalled := 0
	for entry in all_entries:
		if not _entry_matches_filter(entry, _filter_mode):
			continue
		entries.append(entry)
		var phase_code := str(entry.get("phase", ""))
		phase_counts[phase_code] = int(phase_counts.get(phase_code, 0)) + 1
		if bool(entry.get("stalled", false)):
			matched_stalled += 1
		else:
			matched_active += 1
	entries.sort_custom(_entry_sort_less)

	var matched_count := entries.size()
	var overflow := maxi(0, matched_count - MAX_ROWS)
	_visible_count = mini(matched_count, MAX_ROWS)
	_rows_data = []
	for index in _visible_count:
		var entry: Dictionary = entries[index]
		_rows_data.append(_build_row(entry, placements_by_id))

	var empty := ok and active_count == 0
	var no_match := ok and active_count > 0 and matched_count == 0
	_state = {
		"ok": ok,
		"available": ok,
		"empty": empty,
		"no_match": no_match,
		"error_code": error_code,
		"filter": _filter_mode,
		"sort": _sort_mode,
		"active": active_count,
		"stalled": stalled_count,
		"total": active_count,
		"matched": matched_count,
		"matched_active": matched_active,
		"matched_stalled": matched_stalled,
		"shown": _visible_count,
		"overflow": overflow,
		"phase_counts": phase_counts.duplicate(true),
		"rows": _rows_data.duplicate(true),
	}
	_render_state(previous_focus_id, previous_action)
	return state()


func state() -> Dictionary:
	return _state.duplicate(true)


func title_text() -> String:
	return _title.text


func summary_text() -> String:
	return _summary.text


func phases_text() -> String:
	return _phases.text if _phases.visible else ""


func reason_text() -> String:
	return _reason.text if _reason.visible else ""


func overflow_text() -> String:
	return _overflow.text if _overflow.visible else ""


func hint_text() -> String:
	return _hint.text


func filter_mode() -> String:
	return _filter_mode


func filter_text() -> String:
	if _filter_button == null or not _filter_button.visible:
		return ""
	return _filter_button.text


func filter_a11y_name() -> String:
	if _filter_button == null:
		return ""
	return str(_filter_button.accessibility_name)


func filter_a11y_description() -> String:
	if _filter_button == null:
		return ""
	return str(_filter_button.accessibility_description)


func sort_mode() -> String:
	return _sort_mode


func sort_text() -> String:
	if _sort_button == null or not _sort_button.visible:
		return ""
	return _sort_button.text


func sort_a11y_name() -> String:
	if _sort_button == null:
		return ""
	return str(_sort_button.accessibility_name)


func sort_a11y_description() -> String:
	if _sort_button == null:
		return ""
	return str(_sort_button.accessibility_description)


func empty_visible() -> bool:
	return bool(_state.get("empty", false))


func visible_count() -> int:
	return _visible_count


func row_text(index: int) -> String:
	if index < 0 or index >= _visible_count:
		return ""
	return _rows[index].text


func row_id(index: int) -> int:
	if index < 0 or index >= _rows_data.size():
		return -1
	return int(_rows_data[index].get("id", -1))


func row_info(index: int) -> Dictionary:
	if index < 0 or index >= _rows_data.size():
		return {}
	return _rows_data[index].duplicate(true)


func row_a11y_name(index: int) -> String:
	if index < 0 or index >= _visible_count:
		return ""
	return str(_rows[index].accessibility_name)


func row_a11y_description(index: int) -> String:
	if index < 0 or index >= _visible_count:
		return ""
	return str(_rows[index].accessibility_description)


func rows() -> Array[Button]:
	var visible: Array[Button] = []
	for index in _visible_count:
		visible.append(_rows[index])
	return visible


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _action_bar != null and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible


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


func last_announcement_kind() -> String:
	return _last_announcement_kind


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


func _release_action_focus() -> void:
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
		copy_queue()
	elif _export_button != null and _export_button.has_focus():
		export_queue()


func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_queue()
		return true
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


func _has_entries() -> bool:
	return bool(_state.get("ok", false)) and int(_state.get("total", 0)) > 0


func _missing_status() -> String:
	if not bool(_state.get("ok", false)):
		return "unavailable"
	if int(_state.get("total", 0)) <= 0:
		return "empty"
	if not is_visible_in_tree():
		return "closed"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.construction_queue.copy_empty" if is_copy
			else "base.ui.construction_queue.export_empty",
			"No active construction sites to copy." if is_copy
			else "No active construction sites to export."
		)
	if status == "closed":
		return _t(
			"base.ui.construction_queue.copy_closed" if is_copy
			else "base.ui.construction_queue.export_closed",
			"Construction queue closed; nothing to copy." if is_copy
			else "Construction queue closed; nothing to export."
		)
	return _t(
		"base.ui.construction_queue.copy_unavailable" if is_copy
		else "base.ui.construction_queue.export_unavailable",
		"Construction queue unavailable; nothing to copy." if is_copy
		else "Construction queue unavailable; nothing to export."
	)


func export_columns() -> Array:
	return [
		_t("base.ui.construction_queue.export.column.id", "ID"),
		_t("base.ui.construction_queue.export.column.name", "Name"),
		_t("base.ui.construction_queue.export.column.status", "Status"),
		_t("base.ui.construction_queue.export.column.phase", "Phase"),
		_t("base.ui.construction_queue.export.column.crew", "Crew"),
		_t("base.ui.construction_queue.export.column.materials", "Materials"),
		_t("base.ui.construction_queue.export.column.eta", "ETA"),
		_t("base.ui.construction_queue.export.column.progress", "Progress"),
		_t("base.ui.construction_queue.export.column.stall_reason", "Stall reason"),
		_t("base.ui.construction_queue.export.column.missing", "Missing"),
	]


## Every modeled construction site in deterministic Default order (stalled
## first, then placement id ascending, input order tie), independent of the
## current status filter, sort mode, and 32-row display cap. Absent or
## non-finite fields stay `—` and a localized reason joins the Missing cell.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_entries():
		return rows
	var ordered: Array = _all_entries.duplicate()
	ordered.sort_custom(_entry_default_less)
	for raw_entry in ordered:
		if not (raw_entry is Dictionary):
			continue
		var entry: Dictionary = raw_entry
		var site: Dictionary = entry.get("site", {})
		var row := _build_row(entry, _placements_by_id)
		var stalled := bool(row.get("stalled", false))
		var id := int(row.get("id", -1))
		var status_value := _t(
			"base.ui.construction_queue.status.active", "In progress"
		)
		var stall_value := DASH
		if stalled:
			status_value = _t(
				"base.ui.construction_queue.status.stalled_short", "Stalled"
			)
			stall_value = _stall_reason_text(str(row.get("raw_reason", "")))
		var missing_values: Array = row.get("missing", [])
		var missing_text := DASH
		if not missing_values.is_empty():
			var reasons := PackedStringArray()
			for reason in missing_values:
				reasons.append(str(reason))
			missing_text = " ".join(reasons)
		rows.append([
			_fmt_int(id) if id >= 0 else DASH,
			str(row.get("name", DASH)),
			status_value,
			str(row.get("phase", DASH)),
			str(row.get("crew", DASH)),
			str(row.get("materials", DASH)),
			str(row.get("eta", DASH)),
			_progress_value_text(site),
			stall_value,
			missing_text,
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


func export_text() -> String:
	if not _has_entries():
		return ""
	var summary := _summary.text
	if summary.is_empty() or summary == DASH:
		summary = _t(
			"base.ui.construction_queue.summary",
			"{active} active · {stalled} stalled",
			{
				"active": _fmt_int(int(_state.get("active", 0))),
				"stalled": _fmt_int(int(_state.get("stalled", 0))),
			}
		)
	var summary_line := _t(
		"base.ui.construction_queue.export.summary",
		"{title} — {summary}",
		{"title": _title.text, "summary": summary}
	)
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	return "# " + summary_line.replace("\n", " ") + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _has_entries():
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


## Record every modeled construction queue row as TSV in the clipboard (headless
## reports the unavailable clipboard instead of pretending it wrote).
## Unavailable, closed, and empty states refuse with explicit status and no text.
func copy_queue() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"filtered": false,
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
			"base.ui.construction_queue.copied",
			"Copied {rows} construction rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.construction_queue.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} construction rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled queue as deterministic TSV. Writes through a `.tmp`
## sibling plus rename so a partial file never appears under the final name.
## Unavailable/closed/empty/oversized panels refuse before any filesystem
## write. `path` overrides `user://exports/construction_queue.tsv`.
func export_queue(path: String = "") -> Dictionary:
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
			"base.ui.construction_queue.export_too_large",
			"Construction queue too large to export."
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
			"base.ui.construction_queue.export_failed",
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
		"base.ui.construction_queue.exported",
		"Exported {rows} construction rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	copy_queue()


func _on_export_pressed() -> void:
	export_queue()


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_STATUS_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "construction_action", _render_action_button.bind(button))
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


func focus_first() -> bool:
	if _visible_count > 0:
		_rows[0].grab_focus()
		return _rows[0].has_focus()
	if bool(_state.get("no_match", false)) and focus_filter():
		return true
	return false


func focus_last() -> bool:
	if _visible_count <= 0:
		return false
	_rows[_visible_count - 1].grab_focus()
	return _rows[_visible_count - 1].has_focus()


func focus_index(index: int) -> bool:
	if index < 0 or index >= _visible_count:
		return false
	_rows[index].grab_focus()
	return _rows[index].has_focus()


func focus_filter() -> bool:
	if _filter_button == null or not _filter_button.visible \
			or _filter_button.disabled or not is_visible_in_tree():
		return false
	_filter_button.grab_focus()
	return _filter_button.has_focus()


func focus_sort() -> bool:
	if _sort_button == null or not _sort_button.visible \
			or _sort_button.disabled or not is_visible_in_tree():
		return false
	_sort_button.grab_focus()
	return _sort_button.has_focus()


func has_row_focus() -> bool:
	for index in _visible_count:
		if is_instance_valid(_rows[index]) and _rows[index].has_focus():
			return true
	return false


func has_filter_focus() -> bool:
	return _filter_button != null and _filter_button.visible \
		and _filter_button.has_focus()


func has_sort_focus() -> bool:
	return _sort_button != null and _sort_button.visible \
		and _sort_button.has_focus()


func has_control_focus() -> bool:
	return has_row_focus() or has_filter_focus() or has_sort_focus() \
		or has_action_focus()


func can_focus_section() -> bool:
	return _visible_count > 0 or (bool(_state.get("no_match", false)) \
		and (focus_filter_available() or focus_sort_available()))


func focus_filter_available() -> bool:
	return _filter_button != null and _filter_button.visible \
		and not _filter_button.disabled


func focus_sort_available() -> bool:
	return _sort_button != null and _sort_button.visible \
		and not _sort_button.disabled


func focused_index() -> int:
	for index in _visible_count:
		if is_instance_valid(_rows[index]) and _rows[index].has_focus():
			return index
	return -1


func _focus_ring() -> Array[Control]:
	var ring: Array[Control] = []
	if focus_filter_available():
		ring.append(_filter_button)
	if focus_sort_available():
		ring.append(_sort_button)
	for index in _visible_count:
		if is_instance_valid(_rows[index]):
			ring.append(_rows[index])
	return ring


func move_focus(step: int) -> int:
	var ring := _focus_ring()
	if ring.is_empty():
		return -1
	var current := -1
	for index in ring.size():
		if ring[index].has_focus():
			current = index
			break
	var next_index := 0 if step >= 0 else ring.size() - 1
	if current >= 0:
		next_index = posmod(current + step, ring.size())
	var target := ring[next_index]
	target.grab_focus()
	var target_button := target as Button
	if target_button == null:
		return -1
	return _rows.find(target_button)


func handle_pad(action: String) -> bool:
	if is_layout_rtl():
		if action == "ui_left":
			action = "ui_right"
		elif action == "ui_right":
			action = "ui_left"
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
				if _visible_count > 0:
					focus_last()
					return true
				return false
			"ui_down":
				if _visible_count > 0:
					return focus_filter() or focus_sort()
				return false
		return false
	if has_filter_focus():
		match action:
			"ui_left":
				return cycle_filter(-1)
			"ui_right", "ui_accept":
				return cycle_filter(1)
			"ui_up":
				move_focus(-1)
				return true
			"ui_down":
				move_focus(1)
				return true
		return false
	if has_sort_focus():
		match action:
			"ui_left":
				return cycle_sort(-1)
			"ui_right", "ui_accept":
				return cycle_sort(1)
			"ui_up":
				move_focus(-1)
				return true
			"ui_down":
				move_focus(1)
				return true
		return false
	match action:
		"ui_up":
			move_focus(-1)
			return true
		"ui_down":
			move_focus(1)
			return true
		"ui_accept":
			return handle_accept()
	return false


func handle_accept() -> bool:
	if has_action_focus():
		_activate_action()
		return true
	if has_filter_focus():
		return cycle_filter(1)
	if has_sort_focus():
		return cycle_sort(1)
	if not has_row_focus():
		return false
	return _activate_row(focused_index())


## Cycle the status filter (All -> Active -> Stalled) deterministically. The
## selected mode is session-only, filters before the row cap, keeps focus on
## the filter, and announces the filtered result politely. Hidden/photo states
## refuse without changing the mode.
func cycle_filter(step: int = 1) -> bool:
	if not is_visible_in_tree() or not bool(_state.get("ok", false)):
		return false
	if not focus_filter_available():
		return false
	var current := maxi(0, FILTER_ORDER.find(_filter_mode))
	var next := posmod(current + step, FILTER_ORDER.size())
	_filter_mode = str(FILTER_ORDER[next])
	refresh(_last_construction, _last_placements)
	_announce_filter_result()
	return true


## Select a known status filter mode directly (used by tests and callers that
## already know the deterministic choice). Visibility rules match cycling.
func select_filter(mode: String) -> bool:
	if not FILTER_ORDER.has(mode):
		return false
	if not is_visible_in_tree() or not bool(_state.get("ok", false)):
		return false
	if not focus_filter_available() or mode == _filter_mode:
		return false
	_filter_mode = mode
	refresh(_last_construction, _last_placements)
	_announce_filter_result()
	return true


func _on_filter_pressed() -> void:
	if not is_visible_in_tree() or not focus_filter_available():
		return
	if not _filter_button.has_focus():
		_filter_button.grab_focus()
	cycle_filter(1)


## Cycle the deterministic sort mode (Default -> ID -> ETA -> Phase). The
## selected mode is session-only, resets to Default on reveal/open, is
## preserved through refresh/configure, applies after the status filter and
## before the row cap, keeps focus on the sort control, and announces politely.
## Hidden/photo/unavailable states refuse without changing the mode.
func cycle_sort(step: int = 1) -> bool:
	if not is_visible_in_tree() or not bool(_state.get("ok", false)):
		return false
	if not focus_sort_available():
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	var next := posmod(current + step, SORT_ORDER.size())
	_sort_mode = str(SORT_ORDER[next])
	refresh(_last_construction, _last_placements)
	_announce_sort_result()
	return true


## Select a known sort mode directly (used by tests and callers that already
## know the deterministic choice). Visibility rules match cycling.
func select_sort(mode: String) -> bool:
	if not SORT_ORDER.has(mode):
		return false
	if not is_visible_in_tree() or not bool(_state.get("ok", false)):
		return false
	if not focus_sort_available() or mode == _sort_mode:
		return false
	_sort_mode = mode
	refresh(_last_construction, _last_placements)
	_announce_sort_result()
	return true


func _on_sort_pressed() -> void:
	if not is_visible_in_tree() or not focus_sort_available():
		return
	if not _sort_button.has_focus():
		_sort_button.grab_focus()
	cycle_sort(1)


func activate_focused() -> bool:
	return handle_accept()


func _activate_row(index: int) -> bool:
	if index < 0 or index >= _visible_count:
		return false
	var id := row_id(index)
	if id < 0:
		return false
	jump_requested.emit(id)
	return true


func _on_row_pressed(index: int) -> void:
	if index < 0 or index >= _visible_count:
		return
	_rows[index].grab_focus()
	_activate_row(index)


## Polite reveal announcement. Called by the world when the F1 dashboard opens.
func _announce_reveal() -> void:
	if not bool(_state.get("ok", false)):
		_announce(_t("base.ui.construction_queue.unavailable", "Construction queue unavailable."))
		return
	var active := int(_state.get("active", 0))
	if active <= 0:
		_announce(_t("base.ui.construction_queue.empty", "No active construction sites"))
		return
	var summary := _t(
		"base.ui.construction_queue.summary",
		"{active} active · {stalled} stalled",
		{
			"active": _fmt_int(active),
			"stalled": _fmt_int(int(_state.get("stalled", 0))),
		}
	)
	_announce(_t(
		"base.ui.construction_queue.live.reveal",
		"Construction queue: {summary}",
		{"summary": summary}
	))


## Polite jump result announcement. The world calls this after validating and
## executing the shared camera fly-to.
func announce_jump(placement_id: int, ok: bool) -> void:
	if not ok:
		_announce(_t(
			"base.ui.construction_queue.live.jump_unavailable",
			"Construction site unavailable."
		))
		return
	var name_text := _row_name_for_id(placement_id)
	if name_text.is_empty():
		name_text = DASH
	_announce(_t(
		"base.ui.construction_queue.live.jump",
		"Focusing {name}",
		{"name": name_text}
	))


func _announce_filter_result() -> void:
	if not bool(_state.get("ok", false)):
		return
	var value := _filter_value_text(_filter_mode)
	if bool(_state.get("no_match", false)):
		_announce(_t(
			"base.ui.construction_queue.live.filter_no_match",
			"Status {value}: no matching construction sites",
			{"value": value}
		))
		return
	_announce(_t(
		"base.ui.construction_queue.live.filter",
		"Status {value}: {count} construction sites",
		{
			"value": value,
			"count": _fmt_int(int(_state.get("matched", 0))),
		}
	))


func _announce_sort_result() -> void:
	if not bool(_state.get("ok", false)):
		return
	var value := _sort_value_text(_sort_mode)
	if bool(_state.get("no_match", false)):
		_announce(_t(
			"base.ui.construction_queue.live.sort_no_match",
			"Sort {value}: no matching construction sites",
			{"value": value}
		))
		return
	_announce(_t(
		"base.ui.construction_queue.live.sort",
		"Sort {value}: {count} construction sites",
		{
			"value": value,
			"count": _fmt_int(int(_state.get("matched", 0))),
		}
	))


func _announce(text: String, kind: String = "summary") -> void:
	var clipped := _clip(text, A11Y_NAME_LIMIT)
	_last_announcement = clipped
	_last_announcement_kind = kind
	_announce_count += 1
	_live.text = clipped
	_live.accessibility_name = _clip(
		_t("base.ui.construction_queue.a11y.live", "Construction queue announcements"),
		A11Y_NAME_LIMIT
	)
	_live.accessibility_description = clipped
	_live.accessibility_live = A11Y_LIVE_POLITE


func announce_count() -> int:
	return _announce_count


func last_announcement() -> String:
	return _last_announcement


func live_region() -> Label:
	return _live


func focus_style_present() -> bool:
	if _rows.is_empty():
		return false
	return _rows[0].has_theme_stylebox_override("focus")


func focus_neighbors_ok() -> bool:
	if _visible_count < 2:
		return _visible_count == 1 \
			and not _rows[0].focus_neighbor_top.is_empty() \
			and not _rows[0].focus_neighbor_bottom.is_empty()
	for index in _visible_count:
		if _rows[index].focus_neighbor_top.is_empty() \
				or _rows[index].focus_neighbor_bottom.is_empty():
			return false
	return true


func a11y_snapshot() -> Dictionary:
	var row_entries: Dictionary = {}
	for index in _visible_count:
		row_entries["row_%d" % index] = {
			"name": str(_rows[index].accessibility_name),
			"description": str(_rows[index].accessibility_description),
		}
	return {
		"copy": str(_copy_button.accessibility_name) if _copy_button != null else "",
		"copy_desc": str(_copy_button.accessibility_description) if _copy_button != null else "",
		"export": str(_export_button.accessibility_name) if _export_button != null else "",
		"export_desc": str(_export_button.accessibility_description) if _export_button != null else "",
		"status": str(_status.accessibility_name) if _status != null else "",
		"title": {
			"name": str(_title.accessibility_name),
			"description": str(_title.accessibility_description),
		},
		"summary": {
			"name": str(_summary.accessibility_name),
			"description": str(_summary.accessibility_description),
		},
		"filter": {
			"name": str(_filter_button.accessibility_name),
			"description": str(_filter_button.accessibility_description),
		},
		"sort": {
			"name": str(_sort_button.accessibility_name),
			"description": str(_sort_button.accessibility_description),
		},
		"rows": row_entries,
		"live": {
			"name": str(_live.accessibility_name),
			"description": str(_live.accessibility_description),
		},
		"live_level": int(_live.accessibility_live),
	}


## Shared alias used by the Copy/Export contract and other dashboard panels.
func accessibility_snapshot() -> Dictionary:
	return a11y_snapshot()


func _render_state(previous_focus_id: int = -1, previous_action: String = "") -> void:
	_refresh_titles()
	var ok := bool(_state.get("ok", false))
	var populated := ok and int(_state.get("total", 0)) > 0
	if _filter_button != null:
		_filter_button.visible = ok
	if _sort_button != null:
		_sort_button.visible = ok
	if _action_bar != null:
		_action_bar.visible = populated
	if _copy_button != null:
		_copy_button.disabled = not populated
	if _export_button != null:
		_export_button.disabled = not populated
	if not populated:
		_release_action_focus()
	if not ok:
		_apply_unavailable(str(_state.get("error_code", "")))
	elif bool(_state.get("empty", false)):
		_apply_empty()
	elif bool(_state.get("no_match", false)):
		_apply_no_match()
	else:
		_apply_populated()
	_render_rows()
	if populated and previous_action != "" and focused_action().is_empty():
		if previous_action == "copy":
			focus_copy()
		else:
			focus_export()
	if previous_focus_id >= 0:
		var current_focus_id := -1
		if has_row_focus():
			var current_focus_index := focused_index()
			if current_focus_index >= 0 and current_focus_index < _rows_data.size():
				current_focus_id = int(
					_rows_data[current_focus_index].get("id", -1))
		if current_focus_id != previous_focus_id:
			var restored := false
			for index in _visible_count:
				if int(_rows_data[index].get("id", -1)) == previous_focus_id:
					_rows[index].grab_focus()
					restored = true
					break
			if not restored and has_row_focus():
				for button in _rows:
					if button.has_focus():
						button.release_focus()
						break
	_wire_focus_ring()


func _refresh_titles() -> void:
	_title.text = _t("base.ui.construction_queue.title", "Construction queue")
	_title.accessibility_name = _clip(
		_t("base.ui.construction_queue.a11y.title", "Construction queue"),
		A11Y_NAME_LIMIT
	)
	_title.accessibility_description = _clip(
		_t(
			"base.ui.construction_queue.a11y.desc",
			"Read-only construction sites. Up/down, Left/Right filter/sort, Enter/A jumps, Esc/B closes."
		),
		A11Y_DESCRIPTION_LIMIT
	)
	_hint.text = _t(
		"base.ui.construction_queue.hint",
		"Up/Down move · Left/Right filter or sort · Enter/A activates · Esc/B closes"
	)
	_hint.accessibility_name = _clip(_hint.text, A11Y_NAME_LIMIT)
	_hint.accessibility_description = _clip(_hint.text, A11Y_DESCRIPTION_LIMIT)
	if _copy_button != null:
		_copy_button.text = _t("base.ui.construction_queue.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(_t(
			"base.ui.construction_queue.copy_desc",
			"Copy all construction sites as TSV."
		), A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t(
			"base.ui.construction_queue.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(_t(
			"base.ui.construction_queue.export_desc",
			"Save all construction sites as a TSV file."
		), A11Y_DESCRIPTION_LIMIT)
	if _status != null and not _status_text.is_empty():
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)
	_live.accessibility_name = _clip(
		_t("base.ui.construction_queue.a11y.live", "Construction queue announcements"),
		A11Y_NAME_LIMIT
	)
	_live.accessibility_live = A11Y_LIVE_POLITE
	_refresh_filter_label()
	_refresh_sort_label()


func _apply_empty() -> void:
	_summary.text = DASH
	_set_a11y(_summary, DASH, _t("base.ui.construction_queue.empty", "No active construction sites"))
	_phases.text = ""
	_set_a11y(_phases, "", "")
	_phases.visible = false
	_reason.visible = true
	_reason.text = _t("base.ui.construction_queue.empty", "No active construction sites")
	_set_a11y(_reason, _reason.text, _reason.text)
	_overflow.visible = false
	_overflow.text = ""
	_set_a11y(_overflow, "", "")


func _apply_unavailable(error_code: String) -> void:
	if _filter_button != null and _filter_button.has_focus():
		_filter_button.release_focus()
	if _sort_button != null and _sort_button.has_focus():
		_sort_button.release_focus()
	_release_action_focus()
	_summary.text = DASH
	var reason: String = _t("base.ui.construction_queue.unavailable", "Construction queue unavailable.")
	if not error_code.is_empty():
		reason = _t(
			"base.ui.construction_queue.unavailable_code",
			"Construction queue unavailable: {code}",
			{"code": error_code}
		)
	_set_a11y(_summary, DASH, reason)
	_phases.text = ""
	_set_a11y(_phases, "", "")
	_phases.visible = false
	_reason.visible = true
	_reason.text = reason
	_set_a11y(_reason, reason, reason)
	_overflow.visible = false
	_overflow.text = ""
	_set_a11y(_overflow, "", "")


func _apply_no_match() -> void:
	_apply_populated()
	var text := _t(
		"base.ui.construction_queue.no_match",
		"No construction sites match this filter"
	)
	_reason.visible = true
	_reason.text = text
	_set_a11y(_reason, text, text)


func _refresh_filter_label() -> void:
	if _filter_button == null:
		return
	var value := _filter_value_text(_filter_mode)
	var count := _fmt_int(int(_state.get("matched", 0)))
	var text := _t(
		"base.ui.construction_queue.filter.label",
		"Status: {value} ({count})",
		{"value": value, "count": count}
	)
	_filter_button.text = text
	_filter_button.accessibility_name = _clip(text, A11Y_NAME_LIMIT)
	_filter_button.accessibility_description = _clip(
		_t(
			"base.ui.construction_queue.filter.a11y",
			"Status filter: {value}, {count} matching construction sites. Activate or Left/Right to cycle.",
			{"value": value, "count": count}
		),
		A11Y_DESCRIPTION_LIMIT
	)


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var value := _sort_value_text(_sort_mode)
	var count := _fmt_int(int(_state.get("matched", 0)))
	var text := _t(
		"base.ui.construction_queue.sort.label",
		"Sort: {value} ({count})",
		{"value": value, "count": count}
	)
	_sort_button.text = text
	_sort_button.accessibility_name = _clip(text, A11Y_NAME_LIMIT)
	_sort_button.accessibility_description = _clip(
		_t(
			"base.ui.construction_queue.sort.a11y",
			"Sort order: {value}, {count} matching construction sites. Activate or Left/Right to cycle.",
			{"value": value, "count": count}
		),
		A11Y_DESCRIPTION_LIMIT
	)


func _filter_value_text(mode: String) -> String:
	match mode:
		FILTER_ACTIVE:
			return _t("base.ui.construction_queue.filter.active", "Active")
		FILTER_STALLED:
			return _t("base.ui.construction_queue.filter.stalled", "Stalled")
	return _t("base.ui.construction_queue.filter.all", "All")


func _sort_value_text(mode: String) -> String:
	match mode:
		SORT_ID:
			return _t("base.ui.construction_queue.sort.id", "ID")
		SORT_ETA:
			return _t("base.ui.construction_queue.sort.eta", "ETA")
		SORT_PHASE:
			return _t("base.ui.construction_queue.sort.phase", "Phase")
	return _t("base.ui.construction_queue.sort.default", "Default")


func _entry_matches_filter(entry: Dictionary, mode: String) -> bool:
	var stalled := bool(entry.get("stalled", false))
	if mode == FILTER_ACTIVE:
		return not stalled
	if mode == FILTER_STALLED:
		return stalled
	return true


func _apply_populated() -> void:
	_reason.visible = false
	_reason.text = ""
	_set_a11y(_reason, "", "")
	var summary := _t(
		"base.ui.construction_queue.summary",
		"{active} active · {stalled} stalled",
		{
			"active": _fmt_int(int(_state.get("active", 0))),
			"stalled": _fmt_int(int(_state.get("stalled", 0))),
		}
	)
	_summary.text = summary
	_set_a11y(_summary, summary, summary)
	var phase_counts: Dictionary = _state.get("phase_counts", {})
	var parts := PackedStringArray()
	for code in PHASE_ORDER:
		if phase_counts.has(code):
			parts.append(_phase_count_text(code, int(phase_counts[code])))
	for raw_key in phase_counts.keys():
		var code := str(raw_key)
		if not PHASE_ORDER.has(code):
			parts.append(_phase_count_text(code, int(phase_counts[raw_key])))
	_phases.visible = not parts.is_empty()
	_phases.text = " · ".join(parts)
	_set_a11y(_phases, _phases.text, _phases.text)
	_overflow.text = ""
	_set_a11y(_overflow, "", "")
	var overflow := int(_state.get("overflow", 0))
	if overflow > 0:
		_overflow.visible = true
		_overflow.text = _t(
			"base.ui.construction_queue.overflow",
			"+{count} more",
			{"count": _fmt_int(overflow)}
		)
		_set_a11y(_overflow, _overflow.text, _overflow.text)
	else:
		_overflow.visible = false


func _render_rows() -> void:
	for index in MAX_ROWS:
		var button: Button = _rows[index]
		if index >= _visible_count:
			if button.has_focus():
				button.release_focus()
			button.visible = false
			button.text = ""
			button.accessibility_name = ""
			button.accessibility_description = ""
			button.set_meta("placement_id", -1)
			continue
		var row: Dictionary = _rows_data[index]
		button.visible = true
		button.text = str(row.get("text", DASH))
		button.accessibility_name = _clip(str(row.get("a11y_name", DASH)), A11Y_NAME_LIMIT)
		button.accessibility_description = _clip(
			str(row.get("a11y_description", "")),
			A11Y_DESCRIPTION_LIMIT
		)
		button.set_meta("placement_id", int(row.get("id", -1)))


func _wire_focus_ring() -> void:
	var ring: Array[Control] = []
	if _filter_button != null and _filter_button.visible:
		ring.append(_filter_button)
	if _sort_button != null and _sort_button.visible:
		ring.append(_sort_button)
	for index in _visible_count:
		if is_instance_valid(_rows[index]):
			ring.append(_rows[index])
	for index in _rows.size():
		if index >= _visible_count:
			_rows[index].focus_neighbor_top = NodePath()
			_rows[index].focus_neighbor_bottom = NodePath()
	if _filter_button != null and not ring.has(_filter_button):
		_filter_button.focus_neighbor_top = NodePath()
		_filter_button.focus_neighbor_bottom = NodePath()
		_filter_button.focus_neighbor_left = NodePath()
		_filter_button.focus_neighbor_right = NodePath()
	if _sort_button != null and not ring.has(_sort_button):
		_sort_button.focus_neighbor_top = NodePath()
		_sort_button.focus_neighbor_bottom = NodePath()
		_sort_button.focus_neighbor_left = NodePath()
		_sort_button.focus_neighbor_right = NodePath()
	_wire_action_neighbors()
	if ring.is_empty():
		return
	for index in ring.size():
		var control: Control = ring[index]
		var previous: Control = ring[posmod(index - 1, ring.size())]
		var next: Control = ring[(index + 1) % ring.size()]
		control.focus_neighbor_top = previous.get_path()
		control.focus_neighbor_bottom = next.get_path()
		if control == _filter_button or control == _sort_button:
			control.focus_neighbor_left = control.get_path()
			control.focus_neighbor_right = control.get_path()

func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	_copy_button.focus_neighbor_left = _export_button.get_path()
	_copy_button.focus_neighbor_right = _export_button.get_path()
	_export_button.focus_neighbor_left = _copy_button.get_path()
	_export_button.focus_neighbor_right = _copy_button.get_path()
	if _visible_count > 0:
		var last_row: Control = _rows[_visible_count - 1]
		var first_row: Control = _rows[0]
		_copy_button.focus_neighbor_top = last_row.get_path()
		_export_button.focus_neighbor_top = last_row.get_path()
		_copy_button.focus_neighbor_bottom = first_row.get_path()
		_export_button.focus_neighbor_bottom = first_row.get_path()
		return
	var top: Control = _copy_button
	if _sort_button != null and _sort_button.visible:
		top = _sort_button
	elif _filter_button != null and _filter_button.visible:
		top = _filter_button
	var bottom: Control = _filter_button \
		if _filter_button != null and _filter_button.visible else top
	_copy_button.focus_neighbor_top = top.get_path()
	_export_button.focus_neighbor_top = top.get_path()
	_copy_button.focus_neighbor_bottom = bottom.get_path()
	_export_button.focus_neighbor_bottom = bottom.get_path()


func _entry_default_less(a: Dictionary, b: Dictionary) -> bool:
	var result := _compare_entry_default(a, b)
	if result != 0:
		return result < 0
	return int(a.get("order", 0)) < int(b.get("order", 0))


func _entry_sort_less(a: Dictionary, b: Dictionary) -> bool:
	var result := 0
	match _sort_mode:
		SORT_ID:
			result = _compare_entry_ids(a, b)
		SORT_ETA:
			result = _compare_entry_eta(a, b)
		SORT_PHASE:
			result = _compare_entry_phase(a, b)
		_:
			result = _compare_entry_default(a, b)
	if result != 0:
		return result < 0
	var a_order := int(a.get("order", 0))
	var b_order := int(b.get("order", 0))
	if a_order != b_order:
		return a_order < b_order
	return false


func _compare_entry_ids(a: Dictionary, b: Dictionary) -> int:
	var a_id := int(a.get("id", -1))
	var b_id := int(b.get("id", -1))
	if a_id < b_id:
		return -1
	if a_id > b_id:
		return 1
	return 0


func _compare_entry_default(a: Dictionary, b: Dictionary) -> int:
	var a_stalled := bool(a.get("stalled", false))
	var b_stalled := bool(b.get("stalled", false))
	if a_stalled != b_stalled:
		return -1 if a_stalled else 1
	return _compare_entry_ids(a, b)


func _compare_entry_eta(a: Dictionary, b: Dictionary) -> int:
	var a_eta = a.get("eta_valid", null)
	var b_eta = b.get("eta_valid", null)
	if (a_eta != null) != (b_eta != null):
		return -1 if a_eta != null else 1
	if a_eta != null:
		var a_value := float(a_eta)
		var b_value := float(b_eta)
		if a_value < b_value:
			return -1
		if a_value > b_value:
			return 1
	return _compare_entry_ids(a, b)


func _compare_entry_phase(a: Dictionary, b: Dictionary) -> int:
	var a_rank := int(a.get("phase_rank", PHASE_ORDER.size()))
	var b_rank := int(b.get("phase_rank", PHASE_ORDER.size()))
	if a_rank < b_rank:
		return -1
	if a_rank > b_rank:
		return 1
	return _compare_entry_ids(a, b)


func _build_row(entry: Dictionary, placements_by_id: Dictionary) -> Dictionary:
	var site: Dictionary = entry.get("site", {})
	var id := int(entry.get("id", -1))
	var placement_value = placements_by_id.get(id, {})
	var placement: Dictionary = placement_value if placement_value is Dictionary else {}
	var missing: Array[String] = []

	var name_text := DASH
	if not placement.is_empty():
		var blueprint_id := str(placement.get("blueprint_id", "")).strip_edges()
		var fallback_name := str(placement.get("name", "")).strip_edges()
		name_text = _starter_display(blueprint_id, fallback_name)
		if name_text.is_empty():
			name_text = DASH
	if name_text == DASH:
		missing.append(_t(
			"base.ui.construction_queue.missing.name",
			"Building name unavailable."
		))

	var phase_code := str(entry.get("phase", ""))
	var phase_text := _phase_label(phase_code)
	if phase_text == DASH:
		missing.append(_t(
			"base.ui.construction_queue.missing.phase",
			"Phase unavailable."
		))

	var eta_text := _eta_text(entry, site)
	var progress_text := _progress_text(site, eta_text)
	if progress_text == DASH:
		missing.append(_t(
			"base.ui.construction_queue.missing.progress",
			"Progress unavailable."
		))
	elif eta_text == DASH:
		missing.append(_t(
			"base.ui.construction_queue.missing.eta",
			"ETA unavailable."
		))

	var trade := str(site.get("trade", "")).strip_edges()
	var trade_name := str(site.get("trade_name", "")).strip_edges()
	var assigned = _number_or_null(site.get("crew_assigned", null))
	var required = _number_or_null(site.get("crew_required", null))
	var crew_text := DASH
	if not trade.is_empty() and assigned != null and required != null:
		crew_text = _t(
			"base.ui.construction_queue.crew",
			"{trade} {assigned}/{required}",
			{
				"trade": _trade_label(trade, trade_name),
				"assigned": _fmt_int(roundi(maxf(float(assigned), 0.0))),
				"required": _fmt_int(roundi(maxf(float(required), 0.0))),
			}
		)
	if crew_text == DASH:
		missing.append(_t(
			"base.ui.construction_queue.missing.crew",
			"Crew or trade unavailable."
		))

	var materials_text := _materials_text(site)
	if materials_text == DASH:
		missing.append(_t(
			"base.ui.construction_queue.missing.materials",
			"Material totals unavailable."
		))

	var raw_reason := str(entry.get("raw_reason", "")).strip_edges()
	var status_text := _t("base.ui.construction_queue.status.active", "In progress")
	if bool(entry.get("stalled", false)):
		status_text = _t(
			"base.ui.construction_queue.status.stalled",
			"Stalled: {reason}",
			{"reason": _stall_reason_text(raw_reason)}
		)

	var row_text := _t(
		"base.ui.construction_queue.row",
		"#{id} {name} · {phase} · {progress} · {crew} · {materials} · {status}",
		{
			"id": _fmt_int(maxi(id, 0)),
			"name": name_text,
			"phase": phase_text,
			"progress": progress_text,
			"crew": crew_text,
			"materials": materials_text,
			"status": status_text,
		}
	)
	var a11y_name := _t(
		"base.ui.construction_queue.a11y.row",
		"{name}, {phase}, {progress}, {crew}, {materials}, {status}",
		{
			"name": name_text,
			"phase": phase_text,
			"progress": progress_text,
			"crew": crew_text,
			"materials": materials_text,
			"status": status_text,
		}
	)
	var description := row_text
	if not missing.is_empty():
		description += " " + " ".join(missing)
	return {
		"id": id,
		"name": name_text,
		"phase": phase_text,
		"progress": progress_text,
		"eta": eta_text,
		"crew": crew_text,
		"materials": materials_text,
		"status": status_text,
		"stalled": bool(entry.get("stalled", false)),
		"raw_reason": raw_reason,
		"text": row_text,
		"a11y_name": a11y_name,
		"a11y_description": description,
		"missing": missing,
	}


func _valid_eta_seconds(entry: Dictionary, site: Dictionary):
	# Stalled sites (or a payload that still carries an eta_s beside a stall)
	# never advertise an active ETA, and neither does a site without its full
	# crew assigned or without a finite non-negative bridge estimate. The ETA
	# sort mode uses this exact eligibility so displayed and sorted ETA agree.
	if bool(entry.get("stalled", false)) \
			or not str(entry.get("raw_reason", "")).strip_edges().is_empty():
		return null
	if bool(site.get("payment_stalled", false)) \
			or not str(site.get("stall_reason", "")).strip_edges().is_empty():
		return null
	var assigned = _number_or_null(site.get("crew_assigned", null))
	var required = _number_or_null(site.get("crew_required", null))
	if assigned == null or required == null:
		return null
	if float(required) <= 0.0 or float(assigned) < float(required):
		return null
	var eta = _number_or_null(site.get("eta_s", null))
	if eta == null or float(eta) < 0.0:
		return null
	return float(eta)


func _eta_text(entry: Dictionary, site: Dictionary) -> String:
	var eta = _valid_eta_seconds(entry, site)
	if eta == null:
		return DASH
	return format_eta_duration(float(eta))


## Compact localized duration used by the ETA cell (`12 s`, `1m 5s`,
## `1h 2m`, `1d 1h`); invalid values render `—`.
func format_eta_duration(seconds: float) -> String:
	if not is_finite(seconds) or seconds < 0.0 or seconds > 9.0e18:
		return DASH
	var total := ceili(seconds)
	if total < 60:
		return _t(
			"base.ui.construction_queue.duration.seconds",
			"{seconds} s",
			{"seconds": _fmt_int(total)}
		)
	if total < 3600:
		return _t(
			"base.ui.construction_queue.duration.minutes_seconds",
			"{minutes}m {seconds}s",
			{
				"minutes": _fmt_int(total / 60),
				"seconds": _fmt_int(total % 60),
			}
		)
	if total < 86400:
		return _t(
			"base.ui.construction_queue.duration.hours_minutes",
			"{hours}h {minutes}m",
			{
				"hours": _fmt_int(total / 3600),
				"minutes": _fmt_int((total % 3600) / 60),
			}
		)
	return _t(
		"base.ui.construction_queue.duration.days_hours",
		"{days}d {hours}h",
		{
			"days": _fmt_int(total / 86400),
			"hours": _fmt_int((total % 86400) / 3600),
		}
	)


func _progress_value_text(site: Dictionary) -> String:
	var overall = _number_or_null(site.get("progress", null))
	if overall == null:
		return DASH
	return _fmt_float(roundi(clampf(float(overall), 0.0, 1.0) * 100.0), 0) + "%"


func _progress_text(site: Dictionary, eta_text: String) -> String:
	var percent := _progress_value_text(site)
	if percent == DASH:
		return DASH
	return _t(
		"base.ui.construction_queue.progress_eta",
		"{progress} · ETA {eta}",
		{
			"progress": percent,
			"eta": eta_text,
		}
	)


func _materials_text(site: Dictionary) -> String:
	var required = _number_or_null(site.get("materials_required", null))
	var delivered = _number_or_null(site.get("materials_delivered", null))
	if required == null or delivered == null or float(required) <= 0.0:
		return DASH
	var required_i := maxi(roundi(float(required)), 1)
	var delivered_i := clampi(roundi(float(delivered)), 0, required_i)
	var outstanding := maxi(required_i - delivered_i, 0)
	if outstanding > 0:
		return _t(
			"base.ui.construction_queue.materials_short",
			"{delivered}/{required} L · {outstanding} L short",
			{
				"delivered": _fmt_int(delivered_i),
				"required": _fmt_int(required_i),
				"outstanding": _fmt_int(outstanding),
			}
		)
	return _t(
		"base.ui.construction_queue.materials",
		"{delivered}/{required} L",
		{
			"delivered": _fmt_int(delivered_i),
			"required": _fmt_int(required_i),
		}
	)


func _phase_count_text(code: String, count: int) -> String:
	return _t(
		"base.ui.construction_queue.phase_count",
		"{phase}: {count}",
		{"phase": _phase_label(code), "count": _fmt_int(count)}
	)


func _phase_label(code: String) -> String:
	if code.is_empty():
		return DASH
	var key := code
	if not PHASES.has(key):
		return code.capitalize()
	var entry: Dictionary = PHASES[key]
	return _t(str(entry["key"]), str(entry["fallback"]))


func _trade_label(trade: String, trade_name: String) -> String:
	if trade.is_empty():
		return DASH
	if TRADES.has(trade):
		var entry: Dictionary = TRADES[trade]
		return _t(str(entry["key"]), str(entry["fallback"]))
	if not trade_name.is_empty():
		return trade_name
	return trade.capitalize()


func _stall_reason_text(raw: String) -> String:
	var code: String = StalledSites.reason_code(raw)
	match code:
		"funds":
			return _t("base.ui.construction_queue.reason.funds", "Funds")
		"trade":
			return _t("base.ui.construction_queue.reason.trade", "Trade crew")
		"materials":
			return _t("base.ui.construction_queue.reason.materials", "Materials")
	return _t("base.ui.construction_queue.reason.other", "Other")


func _starter_display(id: String, fallback: String) -> String:
	if not id.begins_with("base:"):
		return fallback
	var key := "base.content.starter.%s" % id.get_slice(":", 1)
	var locale := "en"
	if _i18n != null and _i18n.has_method("locale"):
		locale = str(_i18n.locale())
	var localized := ContentI18n.display(key, locale)
	return fallback if localized == key else localized


func _row_name_for_id(placement_id: int) -> String:
	for row in _rows_data:
		if int(row.get("id", -1)) == placement_id:
			return str(row.get("name", ""))
	return ""


func _number_or_null(value):
	if value == null:
		return null
	var value_type := typeof(value)
	if value_type != TYPE_INT and value_type != TYPE_FLOAT:
		return null
	var number := float(value)
	if not is_finite(number):
		return null
	return number


func _set_a11y(label: Label, name_text: String, description: String) -> void:
	label.accessibility_name = _clip(name_text, A11Y_NAME_LIMIT)
	label.accessibility_description = _clip(description, A11Y_DESCRIPTION_LIMIT)


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _fmt_float(value: float, decimals: int = 0) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return ("%." + str(decimals) + "f") % value


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n != null:
		var localized := str(_i18n.t(key, params))
		if not localized.is_empty() and not localized.begins_with("!"):
			return localized
	if params.is_empty():
		return fallback
	var text := fallback
	for token in params.keys():
		text = text.replace("{%s}" % str(token), str(params[token]))
	return text


func _clip(text: String, limit: int) -> String:
	var trimmed: String = text.strip_edges()
	if trimmed.length() > limit:
		trimmed = trimmed.substr(0, limit).strip_edges()
	return trimmed
