extends Control

## Achievements panel (docs/100 B-58, docs/101).
##
## A modal list of the 12 achievements the bridge reports through
## `achievements_state()`. Rows are grouped into earned/claimed and locked,
## show the localized name and `progress / target`, and earned-unclaimed rows
## carry a **Claim** button. The world owns persistence: this panel only emits
## `claim_requested` / `claim_all_requested`, and the world answers with
## `refresh(state)` plus `report_claim(result)` / `report_claim_all(count)`.
##
## Interaction:
##   - A focusable status filter row (All / Earned / Claimed / Locked) shows
##     deterministic counts derived from the current state rows. Tab focuses
##     each chip, Left/Right selects and cycles status chips, Enter/Space/A
##     activates the focused chip, Up/Down crosses between the filter row and
##     the visible rows, and the filter is session-only (open resets to All).
##   - A focusable sort row after the status filter offers Default / Name /
##     Progress / Status. Filtering runs first, then sorting, before rows are
##     rendered; stable row id ascending breaks ties (source order is the
##     final identical-id fallback). Default preserves the legacy earned-
##     before-locked grouped order. Name sorts the localized name
##     case-insensitively ascending. Progress sorts clamped completion percent
##     (progress / target; target <= 0 is 0%) descending, then raw progress
##     descending. Status sorts claimed before earned before locked. Non-default
##     sorts render a single flat list (no group headers) across the filtered
##     rows. Sort is session-only and resets to Default on open; refresh
##     preserves it. Left/Right cycles sort modes while a sort chip owns focus.
##   - Up/Down or D-pad move between rows, Left/Right move between a row and
##     its Claim button, Tab/Shift+Tab cycle the focus ring, Home/End jump to
##     the ends, Enter/Space/A activates the focused control (row, Claim,
##     filter chip, sort chip, or action), and Esc/B closes.
##   - Filtering preserves stable row ids and distinguishes a true empty
##     achievement list from a filter no-match state. Claim all still claims
##     every earned-unclaimed row regardless of the visible filter or sort
##     (claimed rows update consistently).
##   - Every focused control announces its localized name through a
##     zero-alpha 1x1 polite live region. Open, close, filter, sort, claim, and
##     refusal announce politely too.
##   - Accessibility names and descriptions are bounded to 120 characters.
##
## Copy / Export TSV:
##   - Focusable **Copy** and **Export TSV** actions appear and enable only
##     while the modal is open with modeled achievement data. They sit before
##     Claim all/Close, join the focus ring after rows/Claim buttons, switch
##     with Left/Right, activate on Enter/Space/A or click, and Ctrl+C copies
##     while the modal owns focus.
##   - Both export the FULL modeled achievement list independent of the active
##     filter, sort mode, focus, or payload input order. Rows use the stable
##     bridge model order for the 12 known ids and ascending id for unknown
##     ids, one row per unique id. Columns are ID, Name, Description, Category,
##     Status, Earned, Claimed, Progress, Target, Progress %, Reward, Missing.
##     Absent, invalid, non-finite, or negative fields render `—` with an
##     explicit localized Missing reason, never fabricated zeros or rows.
##   - TSV quoting handles tabs/newlines/carriage returns/quotes with doubled
##     quotes, LF line endings, and a deterministic trailing newline.
##   - Copy uses DisplayServer.clipboard_set when a non-headless clipboard
##     exists; headless/no-clipboard records the exact text and reports the
##     unavailable clipboard honestly.
##   - Export writes atomically via a `.tmp` sibling plus rename to
##     `user://exports/achievements.tsv` (injectable directory and bounds for
##     tests), caps at 1,024 rows / 1 MiB, overwrites deterministically, and
##     refuses closed/hidden/empty/unavailable/oversized/failed writes without
##     touching the final file.
##   - Localized status stays within 160 characters and polite live
##     announcements within 120; action a11y names stay within 120 and
##     descriptions within 240 after pseudo expansion. No store, save, or
##     checksum changes.
##
## The UI is built once on the host UI layer and reused; `refresh()` rebuilds
## only the achievement rows while preserving focus. The headless smoke drives
## the real world panel.

signal closed
signal claim_requested(id: String)
signal claim_all_requested

const Design = preload("res://ui_theme.gd")
## Compact padding for the modal's chips and actions: the shared presets supply
## the surface, border, radius, and focus ring while these keep the dense rows.
const COMPACT_MARGINS := Vector4(Design.SPACE_S, Design.SPACE_XS, Design.SPACE_S, Design.SPACE_XS)

const A11Y_LIVE_POLITE := 1
const A11Y_MAX := 120
const A11Y_DESC_MAX := 240
const STATUS_MAX := 160
const PANEL_MIN_W := 720.0
const SCROLL_MIN_H := 300.0
const ROW_MIN_H := 30.0
const ACTION_MIN_W := 92.0
const EPSILON := 0.000_001
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "achievements.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_MODEL_ORDER: Array[String] = [
	"first_road", "first_home", "first_job", "population_100",
	"population_1000", "budget_positive", "transit_rider", "fire_rescued",
	"school_grad", "park_built", "landmark_built", "clean_city",
]

const GROUP_EARNED := "earned"
const GROUP_LOCKED := "locked"

const FILTER_ALL := "all"
const FILTER_EARNED := "earned"
const FILTER_CLAIMED := "claimed"
const FILTER_LOCKED := "locked"
const FILTER_ORDER := [FILTER_ALL, FILTER_EARNED, FILTER_CLAIMED, FILTER_LOCKED]

const SORT_DEFAULT := "default"
const SORT_NAME := "name"
const SORT_PROGRESS := "progress"
const SORT_STATUS := "status"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_NAME, SORT_PROGRESS, SORT_STATUS,
]

const NAME_FALLBACKS := {
	"first_road": "First road",
	"first_home": "First home",
	"first_job": "First job",
	"population_100": "100 residents",
	"population_1000": "1,000 residents",
	"budget_positive": "Positive budget",
	"transit_rider": "Transit rider",
	"fire_rescued": "Fire rescued",
	"school_grad": "School graduates",
	"park_built": "First park",
	"landmark_built": "First landmark",
	"clean_city": "Clean city",
}

var _i18n
var _open := false
var _content: Control
var _panel: PanelContainer
var _title: Label
var _subtitle: Label
var _filter_bar: HBoxContainer
var _filter_group: ButtonGroup
var _filter_buttons: Dictionary = {}
var _sort_bar: VBoxContainer
var _sort_label: Label
var _sort_group: ButtonGroup
var _sort_chips_row: HBoxContainer
var _sort_buttons: Dictionary = {}
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _empty_label: Label
var _status: Label
var _hint: Label
var _claim_all_button: Button
var _close_button: Button
var _copy_button: Button
var _export_button: Button
var _a11y: Label

var _state: Dictionary = {}
var _rows_by_id: Dictionary = {}
var _row_order: Array[String] = []
var _all_row_order: Array[String] = []
var _filter_mode := FILTER_ALL
var _filter_counts: Dictionary = {}
var _sort_mode := SORT_DEFAULT
var _no_match := false
var _group_nodes: Array = []
var _row_widgets: Dictionary = {}
var _row_controls: Dictionary = {}
var _focused_kind := ""
var _focused_id := ""
var _suppress_focus_announce := false
var _claim_requests := 0
var _claim_all_requests := 0
var _last_claim_result: Dictionary = {}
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


func _ready() -> void:
	if _i18n == null:
		_i18n = preload("res://world_i18n.gd").new()
	_build_ui()
	_apply_labels()


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _panel == null:
		return
	_apply_labels()
	if _open:
		refresh(_state)


func dispose() -> void:
	if _panel != null and is_instance_valid(_panel):
		_content.visible = false
	_open = false
	_sync_export_controls()


func is_open() -> bool:
	return _open


func live_region() -> Label:
	return _a11y


func panel_node() -> PanelContainer:
	return _panel


func title_text() -> String:
	return _title.text if _title != null else ""


func subtitle_text() -> String:
	return _subtitle.text if _subtitle != null else ""


func status_text() -> String:
	return _status.text if _status != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func empty_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func is_no_match() -> bool:
	return _no_match


func filter_mode() -> String:
	return _filter_mode


func filter_button(mode: String) -> Button:
	if not _filter_buttons.has(mode):
		return null
	var button = _filter_buttons[mode]
	if button != null and is_instance_valid(button):
		return button
	return null


func filter_text(mode: String) -> String:
	var button := filter_button(mode)
	return button.text if button != null else ""


func filter_count(mode: String) -> int:
	return int(_filter_counts.get(mode, 0))


func filter_description_text(mode: String) -> String:
	var button := filter_button(mode)
	return button.accessibility_description if button != null else ""


func has_filter_focus() -> bool:
	return _open and _focused_kind == "filter"


func sort_mode() -> String:
	return _sort_mode


func sort_button(code: String) -> Button:
	if not _sort_buttons.has(code):
		return null
	var button = _sort_buttons[code]
	if button != null and is_instance_valid(button):
		return button
	return null


func sort_chip_text(code: String) -> String:
	var button := sort_button(code)
	return button.text if button != null else ""


func sort_description_text(code: String) -> String:
	var button := sort_button(code)
	return button.accessibility_description if button != null else ""


func sort_label_text() -> String:
	return _sort_label.text if _sort_label != null else ""


func has_sort_focus() -> bool:
	return _open and _focused_kind == "sort"


func focused_sort_code() -> String:
	return _focused_id if _open and _focused_kind == "sort" else ""


func rows_visible() -> bool:
	return _scroll != null and _scroll.visible


func claim_all_button() -> Button:
	return _claim_all_button


func close_button() -> Button:
	return _close_button


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func focused_action() -> String:
	if _open and _focused_kind == "copy":
		return "copy"
	if _open and _focused_kind == "export":
		return "export"
	return ""


func has_action_focus() -> bool:
	return not focused_action().is_empty()


func focus_copy() -> bool:
	if not _copy_enabled():
		return false
	return _focus_target("copy", "", false)


func focus_export() -> bool:
	if not _export_enabled():
		return false
	return _focus_target("export", "", false)


func row_count() -> int:
	return _row_order.size()


func row_ids() -> Array:
	return _row_order.duplicate()


func row_group(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	var row: Dictionary = _rows_by_id[id]
	return GROUP_EARNED if bool(row.get("earned", false)) else GROUP_LOCKED


func group_labels() -> Array:
	var labels: Array = []
	for entry in _group_nodes:
		var dict: Dictionary = entry
		var label = dict.get("label", null)
		if label != null and is_instance_valid(label):
			labels.append((label as Label).text)
	return labels


func row_name(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _localized_name(_rows_by_id[id])


func row_progress_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _progress_text(_rows_by_id[id])


func row_status(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _status_text(_rows_by_id[id])


func row_value(id: String, field: String):
	if not _rows_by_id.has(id):
		return null
	return _rows_by_id[id].get(field, null)


func has_claim_button(id: String) -> bool:
	var button = claim_button(id)
	return button != null and is_instance_valid(button) and button.visible


func claim_button(id: String) -> Button:
	if not _row_widgets.has(id):
		return null
	var widget: Dictionary = _row_widgets[id]
	var button = widget.get("claim", null)
	if button != null and is_instance_valid(button):
		return button
	return null


func claim_button_text(id: String) -> String:
	var button := claim_button(id)
	return button.text if button != null else ""


func row_button(id: String) -> Button:
	if not _row_widgets.has(id):
		return null
	var widget: Dictionary = _row_widgets[id]
	var button = widget.get("row", null)
	if button != null and is_instance_valid(button):
		return button
	return null


func focused_kind() -> String:
	return _focused_kind if _open else ""


func focused_id() -> String:
	return _focused_id if _open else ""


func focus_owner_path() -> String:
	if not is_inside_tree() or get_viewport() == null:
		return ""
	var owner := get_viewport().gui_get_focus_owner()
	return str(owner.get_path()) if owner != null else ""


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func claim_requests() -> int:
	return _claim_requests


func claim_all_requests() -> int:
	return _claim_all_requests


func last_claim_result() -> Dictionary:
	return _last_claim_result.duplicate(true)


func focus_ring_style_ok() -> bool:
	for mode in FILTER_ORDER:
		var chip := filter_button(mode)
		if chip == null or not chip.has_theme_stylebox_override("focus"):
			return false
	for code in SORT_ORDER:
		var sort_chip := sort_button(code)
		if sort_chip == null or not sort_chip.has_theme_stylebox_override("focus"):
			return false
	for key in ["close", "claim_all"]:
		var button: Button = _close_button if key == "close" else _claim_all_button
		if button != null and not button.has_theme_stylebox_override("focus"):
			return false
	for button in [_copy_button, _export_button]:
		if button == null or not button.has_theme_stylebox_override("focus"):
			return false
		if button.focus_mode != Control.FOCUS_ALL:
			return false
	if _claim_all_button != null and not _claimable_ids().is_empty():
		if not _claim_all_button.has_theme_stylebox_override("focus"):
			return false
	for id in _row_order:
		var row_button_node := row_button(id)
		if row_button_node == null or not row_button_node.has_theme_stylebox_override("focus"):
			return false
		var claim_node := claim_button(id)
		if claim_node != null and not claim_node.has_theme_stylebox_override("focus"):
			return false
	return true


## Open the modal with a fresh state snapshot. Returns false when the UI was
## not built or the modal is already open.
func open(state: Dictionary = {}) -> bool:
	if _panel == null or _open:
		return false
	_open = true
	_content.visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_state = state.duplicate(true)
	_last_claim_result = {}
	_focused_kind = ""
	_focused_id = ""
	_filter_mode = FILTER_ALL
	_sort_mode = SORT_DEFAULT
	_no_match = false
	_set_status("")
	_rebuild_rows()
	_apply_labels()
	_focus_initial(false)
	_announce_open()
	return true


func close() -> bool:
	if not _open:
		return false
	_open = false
	_content.visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sync_export_controls()
	if is_inside_tree() and get_viewport() != null:
		var owner := get_viewport().gui_get_focus_owner()
		if owner != null and is_ancestor_of(owner):
			owner.release_focus()
	_set_status("")
	_announce(_t("base.ui.achievements.closed", "Achievements closed."), "close")
	closed.emit()
	return true


## Rebuild the rows from new state. Keeps the modal open/closed state and
## refocuses the same row/action without announcing over an open/claim line.
func refresh(state: Dictionary = {}) -> int:
	if _panel == null:
		return 0
	_state = state.duplicate(true)
	_rebuild_rows()
	_apply_labels()
	if _open:
		_restore_focus()
	return _row_order.size()


## Ask to claim one row. Locked and already-claimed rows refuse locally and
## announce the reason; an eligible row emits `claim_requested` for the world.
func request_claim(id: String) -> bool:
	var profile := _row_profile(id)
	if profile.is_empty():
		report_claim({"ok": false, "error_code": "unknown_id"})
		return false
	if not bool(profile.get("earned", false)):
		report_claim({"ok": false, "error_code": "not_earned"})
		return false
	if bool(profile.get("claimed", false)):
		report_claim({"ok": false, "error_code": "already_claimed"})
		return false
	_claim_requests += 1
	claim_requested.emit(id)
	return true


func request_claim_all() -> bool:
	if _claimable_ids().is_empty():
		report_claim({"ok": false, "error_code": "none_to_claim"})
		return false
	_claim_all_requests += 1
	claim_all_requested.emit()
	return true


## Announce the world's answer to a claim and record it for the smoke.
func report_claim(result: Dictionary) -> void:
	_last_claim_result = result.duplicate(true)
	if bool(result.get("ok", false)):
		var name_text := _result_name(result)
		var msg := _t(
			"base.ui.achievements.claimed",
			"Claimed: {name}",
			{"name": name_text}
		)
		_set_status(msg)
		_announce(msg, "claim")
		return
	var code := str(result.get("error_code", result.get("error", "unknown_id")))
	if code.is_empty():
		code = "unknown_id"
	var msg := _refusal_text(code)
	_set_status(msg)
	_announce(msg, "refused")


func report_claim_all(count: int) -> void:
	if count <= 0:
		report_claim({"ok": false, "error_code": "none_to_claim"})
		return
	var msg := _t(
		"base.ui.achievements.claimed_all",
		"Claimed {count} achievements.",
		{"count": _fmt_int(count)}
	)
	_set_status(msg)
	_announce(msg, "claim_all")


# --- input -----------------------------------------------------------------

func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not _open:
		return false
	if ctrl and not shift and code == KEY_C:
		copy_achievements()
		return true
	match code:
		KEY_ESCAPE:
			close()
			return true
		KEY_B:
			close()
			return true
		KEY_TAB:
			_cycle_focus(-1 if shift else 1)
			return true
		KEY_UP:
			_move_rows(-1)
			return true
		KEY_DOWN:
			_move_rows(1)
			return true
		KEY_LEFT:
			_move_horizontal(-1)
			return true
		KEY_RIGHT:
			_move_horizontal(1)
			return true
		KEY_HOME:
			_focus_edge(true)
			return true
		KEY_END:
			_focus_edge(false)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
			_activate_focused()
			return true
	return false


func handle_pad(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_up":
			_move_rows(-1)
			return true
		"ui_down":
			_move_rows(1)
			return true
		"ui_left":
			_move_horizontal(-1)
			return true
		"ui_right":
			_move_horizontal(1)
			return true
		"ui_accept":
			_activate_focused()
			return true
		"ui_cancel":
			close()
			return true
	return false


func handle_joy_button(button: int) -> bool:
	match button:
		JOY_BUTTON_DPAD_LEFT:
			return handle_pad("ui_left")
		JOY_BUTTON_DPAD_RIGHT:
			return handle_pad("ui_right")
		JOY_BUTTON_DPAD_UP:
			return handle_pad("ui_up")
		JOY_BUTTON_DPAD_DOWN:
			return handle_pad("ui_down")
		JOY_BUTTON_A:
			return handle_pad("ui_accept")
		JOY_BUTTON_B:
			return handle_pad("ui_cancel")
	return false


func _claimable_ids() -> Array[String]:
	var result: Array[String] = []
	for id in _all_row_order:
		if not _rows_by_id.has(id):
			continue
		var row: Dictionary = _rows_by_id[id]
		if bool(row.get("earned", false)) and not bool(row.get("claimed", false)):
			result.append(id)
	return result


func _filter_label(mode: String) -> String:
	match mode:
		FILTER_EARNED:
			return _t("base.ui.achievements.filter.label.earned", "Earned")
		FILTER_CLAIMED:
			return _t("base.ui.achievements.filter.label.claimed", "Claimed")
		FILTER_LOCKED:
			return _t("base.ui.achievements.filter.label.locked", "Locked")
	return _t("base.ui.achievements.filter.label.all", "All")


func _filter_chip_text(mode: String) -> String:
	var label := _filter_label(mode)
	var count := _fmt_int(int(_filter_counts.get(mode, 0)))
	return _t(
		"base.ui.achievements.filter_chip",
		"{label} ({count})",
		{"label": label, "count": count}
	)


func _filter_a11y_name(mode: String) -> String:
	var label := _filter_label(mode)
	var count := _fmt_int(int(_filter_counts.get(mode, 0)))
	return _bounded(_t(
		"base.ui.achievements.filter_a11y",
		"{label}: {count} achievements",
		{"label": label, "count": count}
	))


func _filter_a11y_description(mode: String) -> String:
	match mode:
		FILTER_EARNED:
			return _bounded(_t(
				"base.ui.achievements.filter_desc.earned",
				"Show earned and claimed achievements."
			))
		FILTER_CLAIMED:
			return _bounded(_t(
				"base.ui.achievements.filter_desc.claimed",
				"Show claimed achievements."
			))
		FILTER_LOCKED:
			return _bounded(_t(
				"base.ui.achievements.filter_desc.locked",
				"Show locked achievements."
			))
	return _bounded(_t(
		"base.ui.achievements.filter_desc.all",
		"Show all achievements."
	))


func _sort_mode_text(mode: String) -> String:
	match mode:
		SORT_NAME:
			return _t("base.ui.achievements.sort.name", "Name")
		SORT_PROGRESS:
			return _t("base.ui.achievements.sort.progress", "Progress")
		SORT_STATUS:
			return _t("base.ui.achievements.sort.status", "Status")
	return _t("base.ui.achievements.sort.default", "Default")


func _sort_a11y_name(mode: String) -> String:
	return _bounded(_t(
		"base.ui.achievements.sort.chip",
		"Sort: {mode}",
		{"mode": _sort_mode_text(mode)}
	))


func _sort_a11y_description(_mode: String) -> String:
	return _bounded(_t(
		"base.ui.achievements.sort.chip_desc",
		"Press Enter, Space, or A to sort rows."
	))


func _row_profile(id: String) -> Dictionary:
	return _rows_by_id.get(id, {})


func _focus_initial(announce: bool) -> void:
	var first_claim := _first_visible_claimable_id()
	if not first_claim.is_empty() and claim_button(first_claim) != null:
		_focus_target("claim", first_claim, announce)
		return
	if not _row_order.is_empty() and row_button(_row_order[0]) != null:
		_focus_target("row", _row_order[0], announce)
		return
	_focus_target("close", "", announce)


func _first_visible_claimable_id() -> String:
	for id in _row_order:
		if not _rows_by_id.has(id):
			continue
		var row: Dictionary = _rows_by_id[id]
		if bool(row.get("earned", false)) and not bool(row.get("claimed", false)):
			return id
	return ""


func _restore_focus() -> void:
	var target := _resolve_focus_target(_focused_kind, _focused_id)
	if target.is_empty():
		_focus_initial(false)
		return
	_focus_target(str(target.get("kind", "close")), str(target.get("id", "")), false)


func _resolve_focus_target(kind: String, id: String) -> Dictionary:
	if kind == "claim":
		if claim_button(id) != null:
			return {"kind": "claim", "id": id}
		if row_button(id) != null:
			return {"kind": "row", "id": id}
	elif kind == "row":
		if row_button(id) != null:
			return {"kind": "row", "id": id}
	elif kind == "filter":
		if filter_button(id) != null:
			return {"kind": "filter", "id": id}
	elif kind == "sort":
		if sort_button(id) != null:
			return {"kind": "sort", "id": id}
	elif kind == "claim_all":
		if _claim_all_button != null and not _claim_all_button.disabled:
			return {"kind": "claim_all", "id": ""}
		if _close_button != null:
			return {"kind": "close", "id": ""}
	elif kind == "copy":
		if _copy_enabled():
			return {"kind": "copy", "id": ""}
	elif kind == "export":
		if _export_enabled():
			return {"kind": "export", "id": ""}
	elif kind == "close":
		if _close_button != null:
			return {"kind": "close", "id": ""}
	if not _row_order.is_empty():
		var first := _first_visible_claimable_id()
		if not first.is_empty() and claim_button(first) != null:
			return {"kind": "claim", "id": first}
		return {"kind": "row", "id": _row_order[0]}
	if sort_button(_sort_mode) != null:
		return {"kind": "sort", "id": _sort_mode}
	if filter_button(_filter_mode) != null:
		return {"kind": "filter", "id": _filter_mode}
	if _close_button != null:
		return {"kind": "close", "id": ""}
	return {}


func _focus_target(kind: String, id: String, announce: bool = true) -> bool:
	var button := _button_for(kind, id)
	if button == null or not is_instance_valid(button) or button.disabled:
		return false
	if button.focus_mode == Control.FOCUS_NONE:
		return false
	_focused_kind = kind
	_focused_id = id
	_suppress_focus_announce = true
	button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(button.accessibility_name), "focus")
	return true


func _button_for(kind: String, id: String) -> Button:
	match kind:
		"filter":
			return filter_button(id)
		"sort":
			return sort_button(id)
		"claim":
			return claim_button(id)
		"row":
			return row_button(id)
		"copy":
			return _copy_button
		"export":
			return _export_button
		"claim_all":
			return _claim_all_button
		"close":
			return _close_button
	return null


func _flat_targets() -> Array:
	var targets: Array = []
	for mode in FILTER_ORDER:
		if filter_button(mode) != null:
			targets.append({"kind": "filter", "id": mode})
	for code in SORT_ORDER:
		if sort_button(code) != null:
			targets.append({"kind": "sort", "id": code})
	for id in _row_order:
		if row_button(id) != null:
			targets.append({"kind": "row", "id": id})
		if claim_button(id) != null:
			targets.append({"kind": "claim", "id": id})
	if _copy_enabled():
		targets.append({"kind": "copy", "id": ""})
	if _export_enabled():
		targets.append({"kind": "export", "id": ""})
	if _claim_all_button != null and not _claim_all_button.disabled:
		targets.append({"kind": "claim_all", "id": ""})
	if _close_button != null:
		targets.append({"kind": "close", "id": ""})
	return targets


func _cycle_focus(step: int) -> void:
	var targets := _flat_targets()
	if targets.is_empty():
		return
	var index := -1
	for i in targets.size():
		var entry: Dictionary = targets[i]
		if str(entry.get("kind", "")) == _focused_kind \
				and str(entry.get("id", "")) == _focused_id:
			index = i
			break
	if index < 0:
		index = 0 if step >= 0 else targets.size() - 1
	else:
		index = posmod(index + step, targets.size())
	var target: Dictionary = targets[index]
	_focus_target(str(target.get("kind", "row")), str(target.get("id", "")), true)


func _move_rows(step: int) -> void:
	if _focused_kind == "filter":
		if step > 0:
			if sort_button(_sort_mode) != null:
				_focus_target("sort", _sort_mode, true)
			elif not _row_order.is_empty():
				_focus_target("row", _row_order[0], true)
			elif _claim_all_button != null and not _claim_all_button.disabled:
				_focus_target("claim_all", "", true)
			else:
				_focus_target("close", "", true)
		else:
			if not _row_order.is_empty():
				_focus_target("row", _row_order[_row_order.size() - 1], true)
			elif _claim_all_button != null and not _claim_all_button.disabled:
				_focus_target("claim_all", "", true)
			else:
				_focus_target("close", "", true)
		return
	if _focused_kind == "sort":
		if step > 0:
			if not _row_order.is_empty():
				_focus_target("row", _row_order[0], true)
			elif _claim_all_button != null and not _claim_all_button.disabled:
				_focus_target("claim_all", "", true)
			else:
				_focus_target("close", "", true)
		else:
			if filter_button(_filter_mode) != null:
				_focus_target("filter", _filter_mode, true)
			elif _close_button != null:
				_focus_target("close", "", true)
		return
	if _row_order.is_empty():
		if _focused_kind == "claim_all" and step > 0:
			_focus_target("close", "", true)
		elif step < 0:
			if _focused_kind == "close" and _claim_all_button != null \
					and not _claim_all_button.disabled:
				_focus_target("claim_all", "", true)
			elif sort_button(_sort_mode) != null:
				_focus_target("sort", _sort_mode, true)
			elif filter_button(_filter_mode) != null:
				_focus_target("filter", _filter_mode, true)
			else:
				_focus_target("close", "", true)
		return
	if _focused_kind == "claim_all" or _focused_kind == "close":
		if step < 0:
			_focus_target("row", _row_order[_row_order.size() - 1], true)
		elif _focused_kind == "claim_all":
			_focus_target("close", "", true)
		return
	if _focused_kind == "copy" or _focused_kind == "export":
		if step < 0:
			if not _row_order.is_empty():
				_focus_target("row", _row_order[_row_order.size() - 1], true)
			elif sort_button(_sort_mode) != null:
				_focus_target("sort", _sort_mode, true)
			elif filter_button(_filter_mode) != null:
				_focus_target("filter", _filter_mode, true)
			else:
				_focus_target("close", "", true)
		elif _focused_kind == "copy" and _export_enabled():
			_focus_target("export", "", true)
		elif _claim_all_button != null and not _claim_all_button.disabled:
			_focus_target("claim_all", "", true)
		else:
			_focus_target("close", "", true)
		return
	var index := _row_order.find(_focused_id)
	if index < 0:
		index = 0
	var next := clampi(index + step, 0, _row_order.size() - 1)
	if step < 0 and next == index and index == 0:
		if sort_button(_sort_mode) != null:
			_focus_target("sort", _sort_mode, true)
		elif filter_button(_filter_mode) != null:
			_focus_target("filter", _filter_mode, true)
		return
	if step > 0 and next == index and index == _row_order.size() - 1:
		if _copy_enabled():
			_focus_target("copy", "", true)
		elif _claim_all_button != null and not _claim_all_button.disabled:
			_focus_target("claim_all", "", true)
		else:
			_focus_target("close", "", true)
		return
	_focus_target("row", _row_order[next], true)


func _move_horizontal(step: int) -> void:
	var effective := -step if is_layout_rtl() else step
	match _focused_kind:
		"filter":
			_cycle_filter_focus(effective)
		"sort":
			_cycle_sort_focus(effective)
		"row":
			if step > 0 and claim_button(_focused_id) != null:
				_focus_target("claim", _focused_id, true)
		"claim":
			if step < 0:
				_focus_target("row", _focused_id, true)
		"copy":
			if effective > 0 and _export_enabled():
				_focus_target("export", "", true)
		"export":
			if effective < 0 and _copy_enabled():
				_focus_target("copy", "", true)
		"claim_all":
			if step > 0:
				_focus_target("close", "", true)
			elif step < 0 and not _row_order.is_empty():
				_focus_target("row", _row_order[_row_order.size() - 1], true)
			elif step < 0 and sort_button(_sort_mode) != null:
				_focus_target("sort", _sort_mode, true)
			elif step < 0 and filter_button(_filter_mode) != null:
				_focus_target("filter", _filter_mode, true)
		"close":
			if step < 0:
				if _claim_all_button != null and not _claim_all_button.disabled:
					_focus_target("claim_all", "", true)
				elif not _row_order.is_empty():
					_focus_target("row", _row_order[_row_order.size() - 1], true)
				elif sort_button(_sort_mode) != null:
					_focus_target("sort", _sort_mode, true)
				elif filter_button(_filter_mode) != null:
					_focus_target("filter", _filter_mode, true)


func _focus_edge(first: bool) -> void:
	if first:
		if not _row_order.is_empty():
			_focus_target("row", _row_order[0], true)
		elif filter_button(_filter_mode) != null:
			_focus_target("filter", _filter_mode, true)
		else:
			_focus_target("close", "", true)
	else:
		if _close_button != null:
			_focus_target("close", "", true)
		elif not _row_order.is_empty():
			_focus_target("row", _row_order[_row_order.size() - 1], true)
		elif filter_button(_filter_mode) != null:
			_focus_target("filter", _filter_mode, true)


func _activate_focused() -> void:
	match _focused_kind:
		"filter":
			select_filter(_focused_id)
		"sort":
			select_sort(_focused_id)
		"claim":
			request_claim(_focused_id)
		"claim_all":
			request_claim_all()
		"copy":
			copy_achievements()
		"export":
			export_achievements()
		"close":
			close()
		"row":
			var profile := _row_profile(_focused_id)
			if profile.is_empty():
				return
			if bool(profile.get("earned", false)) and not bool(profile.get("claimed", false)):
				request_claim(_focused_id)
			else:
				_announce_row(_focused_id, true)


func _on_row_button_pressed(id: String) -> void:
	if not _open:
		return
	_focus_target("row", id, false)
	var profile := _row_profile(id)
	if bool(profile.get("earned", false)) and not bool(profile.get("claimed", false)):
		request_claim(id)
	else:
		_announce_row(id, true)


func _on_claim_button_pressed(id: String) -> void:
	if not _open:
		return
	_focus_target("claim", id, false)
	request_claim(id)


func _on_claim_all_pressed() -> void:
	if not _open:
		return
	request_claim_all()


func _on_copy_pressed() -> void:
	if not _open:
		return
	copy_achievements()


func _on_export_pressed() -> void:
	if not _open:
		return
	export_achievements()


func _on_button_focus_entered(kind: String, id: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = kind
	_focused_id = id
	var button := _button_for(kind, id)
	if button != null:
		_announce(_bounded(button.accessibility_name), "focus")


func _on_action_focus_entered(kind: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = kind
	_focused_id = ""
	var button := _button_for(kind, "")
	if button != null:
		_announce(_bounded(button.accessibility_name), "focus")


func _on_filter_focus_entered(mode: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "filter"
	_focused_id = mode
	var button := filter_button(mode)
	if button != null:
		_announce(_bounded(button.accessibility_name), "focus")


func _on_filter_pressed(mode: String) -> void:
	if not _open or not FILTER_ORDER.has(mode):
		return
	_focused_kind = "filter"
	_focused_id = mode
	select_filter(mode)


func _on_sort_focus_entered(code: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "sort"
	_focused_id = code
	var button := sort_button(code)
	if button != null:
		_announce(_bounded(button.accessibility_name), "focus")


func _on_sort_pressed(code: String) -> void:
	if not _open or not SORT_ORDER.has(code):
		return
	_focused_kind = "sort"
	_focused_id = code
	select_sort(code)


## Cycle the status filter by step (All -> Earned -> Claimed -> Locked). The
## choice is session-only, stays on the selected chip, and announces the
## filtered result politely. Returns false when closed or the mode is unknown.
func select_filter(mode: String) -> bool:
	if not _open or not FILTER_ORDER.has(mode):
		return false
	var keep_filter_focus := _focused_kind == "filter"
	_filter_mode = mode
	_rebuild_rows()
	_apply_filter_controls()
	if keep_filter_focus:
		if filter_button(_filter_mode) != null:
			_focus_target("filter", _filter_mode, false)
	else:
		var target := _resolve_focus_target(_focused_kind, _focused_id)
		if not target.is_empty():
			_focus_target(
				str(target.get("kind", "close")),
				str(target.get("id", "")),
				false
			)
	_announce_filter_result()
	return true


func _cycle_filter_focus(step: int) -> void:
	var current := maxi(0, FILTER_ORDER.find(_filter_mode))
	var next := str(FILTER_ORDER[posmod(current + step, FILTER_ORDER.size())])
	select_filter(next)


func _announce_filter_result() -> void:
	var label := _filter_label(_filter_mode)
	if _all_row_order.is_empty():
		_announce(_empty_text(), "filter")
		return
	if _row_order.is_empty():
		_announce(_t(
			"base.ui.achievements.filtered_none",
			"Filter {label}: no matching achievements.",
			{"label": label}
		), "filter")
		return
	_announce(_t(
		"base.ui.achievements.filtered",
		"Filter {label}: {count} achievements.",
		{"label": label, "count": _fmt_int(_row_order.size())}
	), "filter")


## Select the deterministic row sort mode. Session-only; open resets to
## Default. Unknown codes are ignored. Never touches the bridge or a store.
func select_sort(mode: String) -> bool:
	if not _open:
		return false
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = SORT_DEFAULT
	if not SORT_ORDER.has(normalized):
		return false
	var keep_sort_focus := _focused_kind == "sort"
	_sort_mode = normalized
	_rebuild_rows()
	if keep_sort_focus:
		if sort_button(_sort_mode) != null:
			_focus_target("sort", _sort_mode, false)
	else:
		var target := _resolve_focus_target(_focused_kind, _focused_id)
		if not target.is_empty():
			_focus_target(
				str(target.get("kind", "close")),
				str(target.get("id", "")),
				false
			)
	_announce_sort_result()
	return true


func _cycle_sort_focus(step: int) -> void:
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	var next := str(SORT_ORDER[posmod(current + step, SORT_ORDER.size())])
	select_sort(next)


func _announce_sort_result() -> void:
	var mode_text := _sort_mode_text(_sort_mode)
	if _row_order.is_empty():
		_announce(_t(
			"base.ui.achievements.sort.announce_empty",
			"Sorted by {mode}. No achievements shown.",
			{"mode": mode_text}
		), "sort")
		return
	_announce(_t(
		"base.ui.achievements.sort.announce",
		"Sorted by {mode}. {count} achievements.",
		{"mode": mode_text, "count": _fmt_int(_row_order.size())}
	), "sort")


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	name = "Achievements"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	visible = true

	_content = Control.new()
	_content.name = "Content"
	_content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_content.mouse_filter = Control.MOUSE_FILTER_STOP
	_content.focus_mode = Control.FOCUS_NONE
	_content.visible = false
	add_child(_content)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.62)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_content.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(PANEL_MIN_W, 0.0)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.focus_mode = Control.FOCUS_NONE
	_panel.add_theme_stylebox_override("panel", Design.box(
		Design.SURFACE,
		Design.BORDER,
		1,
		Design.RADIUS_MODAL,
		Vector4(Design.SPACE_XL, Design.SPACE_L, Design.SPACE_XL, Design.SPACE_L)
	))
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_S)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	_title.add_theme_color_override("font_color", Design.TEXT)
	column.add_child(_title)

	_subtitle = Label.new()
	_subtitle.name = "Subtitle"
	_subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_subtitle.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_subtitle.add_theme_color_override("font_color", Design.TEXT_MUTED)
	column.add_child(_subtitle)

	_filter_bar = HBoxContainer.new()
	_filter_bar.name = "FilterBar"
	_filter_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	_filter_bar.add_theme_constant_override("separation", Design.SPACE_S)
	_filter_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_filter_bar)
	_filter_group = ButtonGroup.new()
	for mode in FILTER_ORDER:
		var chip := Button.new()
		chip.name = "Filter_%s" % mode
		chip.toggle_mode = true
		chip.button_group = _filter_group
		chip.focus_mode = Control.FOCUS_ALL
		chip.mouse_filter = Control.MOUSE_FILTER_STOP
		chip.custom_minimum_size = Vector2(84.0, 30.0)
		_style_button(chip, mode == _filter_mode)
		chip.pressed.connect(_on_filter_pressed.bind(mode))
		chip.focus_entered.connect(_on_filter_focus_entered.bind(mode))
		_filter_bar.add_child(chip)
		_filter_buttons[mode] = chip

	_sort_bar = VBoxContainer.new()
	_sort_bar.name = "SortBar"
	_sort_bar.add_theme_constant_override("separation", Design.SPACE_XS)
	_sort_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_sort_bar)
	_sort_label = Label.new()
	_sort_label.name = "SortLabel"
	_sort_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sort_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_sort_label.add_theme_color_override("font_color", Design.TEXT_MUTED)
	_sort_bar.add_child(_sort_label)
	_sort_chips_row = HBoxContainer.new()
	_sort_chips_row.name = "SortChipsRow"
	_sort_chips_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_sort_chips_row.add_theme_constant_override("separation", Design.SPACE_S)
	_sort_chips_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sort_bar.add_child(_sort_chips_row)
	_sort_group = ButtonGroup.new()
	for code in SORT_ORDER:
		var sort_chip := Button.new()
		sort_chip.name = "Sort_%s" % code
		sort_chip.toggle_mode = true
		sort_chip.button_group = _sort_group
		sort_chip.focus_mode = Control.FOCUS_ALL
		sort_chip.mouse_filter = Control.MOUSE_FILTER_STOP
		sort_chip.custom_minimum_size = Vector2(84.0, 30.0)
		_style_button(sort_chip, code == _sort_mode)
		sort_chip.pressed.connect(_on_sort_pressed.bind(code))
		sort_chip.focus_entered.connect(_on_sort_focus_entered.bind(code))
		_sort_chips_row.add_child(sort_chip)
		_sort_buttons[code] = sort_chip

	_scroll = ScrollContainer.new()
	_scroll.name = "RowsScroll"
	_scroll.custom_minimum_size = Vector2(0.0, SCROLL_MIN_H)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.focus_mode = Control.FOCUS_NONE
	column.add_child(_scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "Rows"
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", Design.SPACE_XS)
	_scroll.add_child(_rows_box)

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.custom_minimum_size = Vector2(0.0, 72.0)
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_empty_label.add_theme_color_override("font_color", Design.TEXT_MUTED)
	_empty_label.visible = false
	column.add_child(_empty_label)

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_status.add_theme_color_override("font_color", Design.ACCENT)
	_status.custom_minimum_size = Vector2(0.0, 18.0)
	column.add_child(_status)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_hint.add_theme_color_override("font_color", Design.TEXT_MUTED)
	column.add_child(_hint)

	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(actions)

	_copy_button = Button.new()
	_copy_button.name = "Copy"
	_copy_button.custom_minimum_size = Vector2(140.0, 36.0)
	_copy_button.focus_mode = Control.FOCUS_ALL
	_copy_button.visible = false
	_copy_button.disabled = true
	_style_button(_copy_button, false)
	_copy_button.pressed.connect(_on_copy_pressed)
	_copy_button.focus_entered.connect(_on_action_focus_entered.bind("copy"))
	actions.add_child(_copy_button)

	_export_button = Button.new()
	_export_button.name = "ExportTSV"
	_export_button.custom_minimum_size = Vector2(140.0, 36.0)
	_export_button.focus_mode = Control.FOCUS_ALL
	_export_button.visible = false
	_export_button.disabled = true
	_style_button(_export_button, false)
	_export_button.pressed.connect(_on_export_pressed)
	_export_button.focus_entered.connect(_on_action_focus_entered.bind("export"))
	actions.add_child(_export_button)

	_claim_all_button = Button.new()
	_claim_all_button.name = "ClaimAll"
	_claim_all_button.custom_minimum_size = Vector2(140.0, 36.0)
	_claim_all_button.focus_mode = Control.FOCUS_ALL
	_style_button(_claim_all_button, true)
	_claim_all_button.pressed.connect(_on_claim_all_pressed)
	_claim_all_button.focus_entered.connect(_on_action_focus_entered.bind("claim_all"))
	actions.add_child(_claim_all_button)

	_close_button = Button.new()
	_close_button.name = "Close"
	_close_button.custom_minimum_size = Vector2(140.0, 36.0)
	_close_button.focus_mode = Control.FOCUS_ALL
	_style_button(_close_button, false)
	_close_button.pressed.connect(close)
	_close_button.focus_entered.connect(_on_action_focus_entered.bind("close"))
	actions.add_child(_close_button)

	# Zero-alpha polite live region on the always-visible root, so the close
	# announcement still reaches a screen reader after the content hides.
	_a11y = Label.new()
	_a11y.name = "AchievementsA11y"
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_a11y)


## Chip/action button. The shared secondary preset supplies every state,
## including the 2 px focus ring; `accent` swaps the resting surface for the
## selected-row treatment used by the active filter/sort chip and Claim.
## Callers that sync selection afterwards still override `font_color`.
func _style_button(button: Button, accent: bool) -> void:
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	var styles := Design.button_styles(Design.BUTTON_SECONDARY)
	if accent:
		styles["normal"] = Design.row_style(Design.ROW_SELECTED)
		styles["hover"] = Design.box(
			Color(Design.ACCENT, 0.24),
			Design.ACCENT_HOVER,
			1,
			Design.RADIUS_SMALL,
			COMPACT_MARGINS
		)
		styles["pressed"] = Design.row_style(Design.ROW_SELECTED)
	for state in styles:
		var style: StyleBoxFlat = styles[state]
		if state != "focus":
			style.content_margin_left = COMPACT_MARGINS.x
			style.content_margin_top = COMPACT_MARGINS.y
			style.content_margin_right = COMPACT_MARGINS.z
			style.content_margin_bottom = COMPACT_MARGINS.w
		button.add_theme_stylebox_override(state, style)
	var colors := Design.button_colors(Design.BUTTON_SECONDARY)
	if accent:
		colors["font_color"] = Design.ACCENT
		colors["font_hover_color"] = Design.ACCENT_HOVER
		colors["font_pressed_color"] = Design.ACCENT
		colors["font_focus_color"] = Design.ACCENT
	for item in colors:
		button.add_theme_color_override(item, colors[item])


## List row: transparent resting surface, raised hover, selected press, and the
## design system's focus row (tinted fill + 2 px focus border).
func _style_row_button(button: Button) -> void:
	button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	button.add_theme_stylebox_override("normal", Design.row_style(Design.ROW_NORMAL))
	button.add_theme_stylebox_override("hover", Design.row_style(Design.ROW_HOVER))
	button.add_theme_stylebox_override("pressed", Design.row_style(Design.ROW_SELECTED))
	button.add_theme_stylebox_override("focus", Design.row_style(Design.ROW_FOCUS))
	var colors := Design.button_colors(Design.BUTTON_SECONDARY)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


func _rebuild_rows() -> void:
	if _rows_box == null:
		return
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.queue_free()
	_rows_by_id.clear()
	_row_order.clear()
	_all_row_order.clear()
	_group_nodes.clear()
	_row_widgets.clear()
	_row_controls.clear()
	var all_rows := _normalized_rows()
	for row in all_rows:
		_all_row_order.append(str(row.get("id", "")))
	_filter_counts = _compute_filter_counts(all_rows)
	var rows := _sorted_rows(_filtered_rows(all_rows))
	_no_match = not all_rows.is_empty() and rows.is_empty()
	_scroll.visible = not rows.is_empty()
	_empty_label.visible = rows.is_empty()
	_apply_empty_text()
	_apply_filter_controls()
	_apply_sort_controls()
	if rows.is_empty():
		if _claim_all_button != null:
			var has_claimable_empty := not _claimable_ids().is_empty()
			_claim_all_button.disabled = not has_claimable_empty
			_claim_all_button.focus_mode = (
				Control.FOCUS_ALL if has_claimable_empty else Control.FOCUS_NONE
			)
		return
	if _sort_mode == SORT_DEFAULT:
		var earned_rows: Array = []
		var locked_rows: Array = []
		for row in rows:
			if bool(row.get("earned", false)):
				earned_rows.append(row)
			else:
				locked_rows.append(row)
		if not earned_rows.is_empty():
			_add_group_header(GROUP_EARNED, earned_rows.size())
			for row in earned_rows:
				_add_row(row)
		if not locked_rows.is_empty():
			_add_group_header(GROUP_LOCKED, locked_rows.size())
			for row in locked_rows:
				_add_row(row)
	else:
		for row in rows:
			_add_row(row)
	if _claim_all_button != null:
		var has_claimable := not _claimable_ids().is_empty()
		_claim_all_button.disabled = not has_claimable
		_claim_all_button.focus_mode = Control.FOCUS_ALL if has_claimable else Control.FOCUS_NONE
	_apply_row_labels()


func _sorted_rows(rows: Array) -> Array:
	if _sort_mode == SORT_DEFAULT:
		return rows
	var result: Array = rows.duplicate()
	match _sort_mode:
		SORT_NAME:
			result.sort_custom(_sort_less_name)
		SORT_PROGRESS:
			result.sort_custom(_sort_less_progress)
		SORT_STATUS:
			result.sort_custom(_sort_less_status)
	return result


func _sort_tie_less(a: Dictionary, b: Dictionary) -> bool:
	var id_a := str(a.get("id", ""))
	var id_b := str(b.get("id", ""))
	if id_a != id_b:
		return id_a < id_b
	return int(a.get("source_index", 0)) < int(b.get("source_index", 0))


func _sort_less_name(a: Dictionary, b: Dictionary) -> bool:
	var name_a := _localized_name(a).strip_edges().to_lower()
	var name_b := _localized_name(b).strip_edges().to_lower()
	if name_a != name_b:
		return name_a < name_b
	return _sort_tie_less(a, b)


func _progress_percent(row: Dictionary) -> float:
	var target := _int(row, "target")
	if target <= 0:
		return 0.0
	var progress := maxi(_int(row, "progress"), 0)
	return clampf(float(progress) / float(target), 0.0, 1.0)


func _sort_less_progress(a: Dictionary, b: Dictionary) -> bool:
	var percent_a := _progress_percent(a)
	var percent_b := _progress_percent(b)
	if percent_a != percent_b:
		return percent_a > percent_b
	var progress_a := maxi(_int(a, "progress"), 0)
	var progress_b := maxi(_int(b, "progress"), 0)
	if progress_a != progress_b:
		return progress_a > progress_b
	return _sort_tie_less(a, b)


func _status_rank(row: Dictionary) -> int:
	if bool(row.get("claimed", false)):
		return 0
	if bool(row.get("earned", false)):
		return 1
	return 2


func _sort_less_status(a: Dictionary, b: Dictionary) -> bool:
	var rank_a := _status_rank(a)
	var rank_b := _status_rank(b)
	if rank_a != rank_b:
		return rank_a < rank_b
	return _sort_tie_less(a, b)


func _compute_filter_counts(rows: Array) -> Dictionary:
	var counts := {
		FILTER_ALL: 0,
		FILTER_EARNED: 0,
		FILTER_CLAIMED: 0,
		FILTER_LOCKED: 0,
	}
	for row in rows:
		var entry: Dictionary = row
		var earned := bool(entry.get("earned", false))
		var claimed := bool(entry.get("claimed", false))
		counts[FILTER_ALL] = int(counts[FILTER_ALL]) + 1
		if earned:
			counts[FILTER_EARNED] = int(counts[FILTER_EARNED]) + 1
		if claimed:
			counts[FILTER_CLAIMED] = int(counts[FILTER_CLAIMED]) + 1
		if not earned:
			counts[FILTER_LOCKED] = int(counts[FILTER_LOCKED]) + 1
	return counts


func _row_matches_filter(row: Dictionary, mode: String) -> bool:
	match mode:
		FILTER_EARNED:
			return bool(row.get("earned", false))
		FILTER_CLAIMED:
			return bool(row.get("claimed", false))
		FILTER_LOCKED:
			return not bool(row.get("earned", false))
	return true


func _filtered_rows(all_rows: Array) -> Array:
	var result: Array = []
	for row in all_rows:
		var entry: Dictionary = row
		if _row_matches_filter(entry, _filter_mode):
			result.append(entry)
	return result


func _apply_empty_text() -> void:
	if _empty_label == null:
		return
	_empty_label.text = _empty_text()
	_empty_label.accessibility_name = _bounded(_empty_label.text)
	_empty_label.accessibility_description = _bounded(_empty_label.text)


func _empty_text() -> String:
	if _all_row_order.is_empty():
		return _t("base.ui.achievements.empty", "No achievements available.")
	return _t(
		"base.ui.achievements.no_match",
		"No achievements match this filter."
	)


func _apply_filter_controls() -> void:
	for mode in FILTER_ORDER:
		var chip := filter_button(mode)
		if chip == null:
			continue
		chip.text = _filter_chip_text(mode)
		chip.accessibility_name = _filter_a11y_name(mode)
		chip.accessibility_description = _filter_a11y_description(mode)
		chip.tooltip_text = chip.text
	_sync_filter_buttons()


func _sync_filter_buttons() -> void:
	for mode in FILTER_ORDER:
		var chip := filter_button(mode)
		if chip == null:
			continue
		chip.set_pressed_no_signal(mode == _filter_mode)
		_style_button(chip, mode == _filter_mode)
		chip.add_theme_color_override(
			"font_color",
			Design.ACCENT if mode == _filter_mode else Design.TEXT
		)


func _apply_sort_controls() -> void:
	for code in SORT_ORDER:
		var chip := sort_button(code)
		if chip == null:
			continue
		chip.text = _bounded(_sort_mode_text(code))
		chip.accessibility_name = _sort_a11y_name(code)
		chip.accessibility_description = _sort_a11y_description(code)
		chip.tooltip_text = chip.text
	_sync_sort_buttons()


func _sync_sort_buttons() -> void:
	for code in SORT_ORDER:
		var chip := sort_button(code)
		if chip == null:
			continue
		chip.set_pressed_no_signal(code == _sort_mode)
		_style_button(chip, code == _sort_mode)
		chip.add_theme_color_override(
			"font_color",
			Design.ACCENT if code == _sort_mode else Design.TEXT
		)


func _normalized_rows() -> Array:
	var result: Array = []
	var raw = _state.get("rows", [])
	if not (raw is Array):
		return result
	for entry in raw:
		if not (entry is Dictionary):
			continue
		var source: Dictionary = entry
		var name_value = source.get("name", null)
		var description_value = source.get("description", null)
		var category_value = source.get("category", null)
		var reward_value = source.get("reward", null)
		var earned_value = source.get("earned", null)
		var claimed_value = source.get("claimed", null)
		var progress_value = source.get("progress", null)
		var target_value = source.get("target", null)
		var row := {
			"id": str(source.get("id", "")),
			"name": str(source.get("name", "")),
			"earned": bool(source.get("earned", false)),
			"claimed": bool(source.get("claimed", false)),
			"progress": _int(source, "progress"),
			"target": _int(source, "target"),
			"source_index": result.size(),
			"export": {
				"name_ok": name_value is String \
					and not str(name_value).strip_edges().is_empty(),
				"name": str(name_value) if name_value is String else "",
				"description_ok": description_value is String \
					and not str(description_value).strip_edges().is_empty(),
				"description": str(description_value) \
					if description_value is String else "",
				"category_ok": category_value is String \
					and not str(category_value).strip_edges().is_empty(),
				"category": str(category_value) \
					if category_value is String else "",
				"earned_ok": earned_value is bool,
				"claimed_ok": claimed_value is bool,
				"earned": bool(earned_value) if earned_value is bool else false,
				"claimed": bool(claimed_value) if claimed_value is bool else false,
				"progress_ok": _nonneg_number(progress_value),
				"progress": progress_value,
				"target_ok": _nonneg_number(target_value),
				"target": target_value,
				"reward_ok": _valid_reward(reward_value),
				"reward": reward_value,
			},
		}
		if str(row["id"]).is_empty():
			continue
		if bool(row["claimed"]):
			row["earned"] = true
		result.append(row)
		_rows_by_id[str(row["id"])] = row
	return result


func _add_group_header(group: String, count: int) -> void:
	var label := Label.new()
	label.name = "Group_%s" % group
	label.text = _group_text(group, count)
	label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	label.add_theme_color_override(
		"font_color",
		Design.ACCENT if group == GROUP_EARNED else Design.TEXT_MUTED
	)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.focus_mode = Control.FOCUS_NONE
	label.accessibility_name = _bounded(label.text)
	label.accessibility_description = _bounded(label.text)
	_rows_box.add_child(label)
	_group_nodes.append({"group": group, "label": label})


func _add_row(row: Dictionary) -> void:
	var id := str(row.get("id", ""))
	if not _row_order.has(id):
		_row_order.append(id)
	var container := HBoxContainer.new()
	container.name = "Row_%s" % id
	container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.add_theme_constant_override("separation", 8)
	container.focus_mode = Control.FOCUS_NONE
	_rows_box.add_child(container)

	var row_button_node := Button.new()
	row_button_node.name = "RowButton_%s" % id
	row_button_node.text = _localized_name(row)
	row_button_node.tooltip_text = row_button_node.text
	row_button_node.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row_button_node.clip_text = true
	row_button_node.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row_button_node.focus_mode = Control.FOCUS_ALL
	row_button_node.custom_minimum_size = Vector2(0.0, ROW_MIN_H)
	row_button_node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_row_button(row_button_node)
	row_button_node.pressed.connect(_on_row_button_pressed.bind(id))
	row_button_node.focus_entered.connect(_on_button_focus_entered.bind("row", id))
	container.add_child(row_button_node)

	var progress := Label.new()
	progress.name = "Progress_%s" % id
	progress.text = _progress_text(row)
	progress.custom_minimum_size = Vector2(96.0, 0.0)
	progress.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	progress.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	progress.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	progress.add_theme_color_override("font_color", Design.TEXT_MUTED)
	progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	progress.focus_mode = Control.FOCUS_NONE
	container.add_child(progress)

	var claim_node: Button = null
	var state_label: Label = null
	if bool(row.get("earned", false)) and not bool(row.get("claimed", false)):
		claim_node = Button.new()
		claim_node.name = "Claim_%s" % id
		claim_node.text = _t("base.ui.achievements.claim", "Claim")
		claim_node.focus_mode = Control.FOCUS_ALL
		claim_node.custom_minimum_size = Vector2(ACTION_MIN_W, ROW_MIN_H)
		_style_button(claim_node, true)
		claim_node.pressed.connect(_on_claim_button_pressed.bind(id))
		claim_node.focus_entered.connect(_on_button_focus_entered.bind("claim", id))
		container.add_child(claim_node)
	else:
		state_label = Label.new()
		state_label.name = "Status_%s" % id
		state_label.text = _status_text(row)
		state_label.custom_minimum_size = Vector2(ACTION_MIN_W, 0.0)
		state_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		state_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		state_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		state_label.add_theme_color_override(
			"font_color",
			Design.SUCCESS if bool(row.get("claimed", false)) \
				else Design.TEXT_MUTED
		)
		state_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		state_label.focus_mode = Control.FOCUS_NONE
		container.add_child(state_label)

	_row_widgets[id] = {
		"container": container,
		"row": row_button_node,
		"progress": progress,
		"claim": claim_node,
		"state": state_label,
	}
	_row_controls[id] = row_button_node


func _apply_labels() -> void:
	if _panel == null:
		return
	var title := _t("base.ui.achievements.title", "Achievements")
	_title.text = title
	_title.accessibility_name = _bounded(title)
	_title.accessibility_description = _bounded(_t(
		"base.ui.achievements.a11y.title",
		"Achievements title"
	))
	accessibility_name = _bounded(title)
	accessibility_description = _bounded(_t(
		"base.ui.achievements.a11y.desc",
		"Achievement list. Arrows/Tab move, Left/Right filter/sort, Enter claims, Esc closes."
	))
	_panel.accessibility_name = _bounded(title)
	_panel.accessibility_description = _bounded(_t(
		"base.ui.achievements.a11y.desc",
		"Achievement list. Arrows/Tab move, Left/Right filter/sort, Enter claims, Esc closes."
	))
	_subtitle.text = _subtitle_text()
	_subtitle.accessibility_name = _bounded(_subtitle.text)
	_subtitle.accessibility_description = _bounded(_subtitle.text)
	_apply_empty_text()
	var sort_label_text := _t("base.ui.achievements.sort.label", "Sort")
	var sort_group_desc := _t(
		"base.ui.achievements.sort.a11y_group",
		"Sort achievement rows"
	)
	_sort_label.text = _bounded(sort_label_text)
	_sort_label.accessibility_name = _bounded(sort_label_text)
	_sort_label.accessibility_description = _bounded(sort_group_desc)
	_apply_filter_controls()
	_apply_sort_controls()
	_hint.text = _t(
		"base.ui.achievements.hint",
		"Arrows/Tab move · Left/Right filter/sort · Enter/A claims · Esc/B closes"
	)
	_hint.accessibility_name = _bounded(_t(
		"base.ui.achievements.a11y.hint",
		"Achievement controls"
	))
	_hint.accessibility_description = _bounded(_hint.text)
	_claim_all_button.text = _t("base.ui.achievements.claim_all", "Claim all")
	_claim_all_button.accessibility_name = _bounded(
		_t("base.ui.achievements.claim_all", "Claim all")
	)
	_claim_all_button.accessibility_description = _bounded(_t(
		"base.ui.achievements.claim_all_desc",
		"Claim every earned achievement."
	))
	_close_button.text = _t("base.ui.achievements.close", "Close")
	_close_button.accessibility_name = _bounded(
		_t("base.ui.achievements.close", "Close")
	)
	_close_button.accessibility_description = _bounded_desc(_t(
		"base.ui.achievements.close_desc",
		"Close achievements and return to the world."
	))
	if _copy_button != null:
		var copy_text := _t("base.ui.achievements.copy_button", "Copy")
		_copy_button.text = _bounded(copy_text)
		_copy_button.accessibility_name = _bounded(copy_text)
		_copy_button.accessibility_description = _bounded_desc(_t(
			"base.ui.achievements.copy_desc",
			"Copy the full achievements list as TSV."
		))
		_copy_button.tooltip_text = _copy_button.text
	if _export_button != null:
		var export_text := _t("base.ui.achievements.export_button", "Export TSV")
		_export_button.text = _bounded(export_text)
		_export_button.accessibility_name = _bounded(export_text)
		_export_button.accessibility_description = _bounded_desc(_t(
			"base.ui.achievements.export_desc",
			"Export the full achievements list as a TSV file."
		))
		_export_button.tooltip_text = _export_button.text
	_a11y.accessibility_name = _bounded(_t(
		"base.ui.achievements.a11y.live",
		"Achievement announcements"
	))
	_a11y.accessibility_description = _bounded_desc(_t(
		"base.ui.achievements.a11y.live_desc",
		"Announcements for the achievements panel."
	))
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_sync_export_controls()
	_set_status(_status.text)


func _apply_row_labels() -> void:
	for group_entry in _group_nodes:
		var entry: Dictionary = group_entry
		var label = entry.get("label", null)
		if label == null or not is_instance_valid(label):
			continue
		var group := str(entry.get("group", ""))
		var count := 0
		for id in _row_order:
			if row_group(id) == group:
				count += 1
		var label_node: Label = label
		label_node.text = _group_text(group, count)
		label_node.accessibility_name = _bounded(label_node.text)
		label_node.accessibility_description = _bounded(label_node.text)
	for id in _row_order:
		var row: Dictionary = _rows_by_id[id]
		var widget: Dictionary = _row_widgets.get(id, {})
		if widget.is_empty():
			continue
		var row_button_node: Button = widget.get("row")
		if row_button_node != null and is_instance_valid(row_button_node):
			row_button_node.text = _localized_name(row)
			row_button_node.tooltip_text = row_button_node.text
			row_button_node.accessibility_name = _row_a11y_name(row)
			row_button_node.accessibility_description = _row_a11y_description(row)
		var progress: Label = widget.get("progress")
		if progress != null and is_instance_valid(progress):
			progress.text = _progress_text(row)
			progress.accessibility_name = _bounded(progress.text)
			progress.accessibility_description = _bounded(progress.text)
		var claim_node: Button = widget.get("claim")
		if claim_node != null and is_instance_valid(claim_node):
			claim_node.text = _t("base.ui.achievements.claim", "Claim")
			claim_node.accessibility_name = _bounded(_t(
				"base.ui.achievements.claim_a11y",
				"Claim {name}",
				{"name": _localized_name(row)}
			))
			claim_node.accessibility_description = _bounded(_t(
				"base.ui.achievements.claim_desc",
				"Claim this earned achievement."
			))
		var state_label: Label = widget.get("state")
		if state_label != null and is_instance_valid(state_label):
			state_label.text = _status_text(row)
			state_label.accessibility_name = _bounded(state_label.text)
			state_label.accessibility_description = _bounded(state_label.text)


func _subtitle_text() -> String:
	var earned := _int(_state, "earned")
	var claimed := _int(_state, "claimed")
	var total := _int(_state, "total", maxi(_row_order.size(), 12))
	return _t(
		"base.ui.achievements.subtitle",
		"{earned} / {total} earned · {claimed} claimed",
		{
			"earned": _fmt_int(earned),
			"total": _fmt_int(total),
			"claimed": _fmt_int(claimed),
		}
	)


func _group_text(group: String, count: int) -> String:
	if group == GROUP_LOCKED:
		return _t(
			"base.ui.achievements.group.locked",
			"Locked ({count})",
			{"count": _fmt_int(count)}
		)
	return _t(
		"base.ui.achievements.group.earned",
		"Earned & claimed ({count})",
		{"count": _fmt_int(count)}
	)


func _localized_name(row: Dictionary) -> String:
	var id := str(row.get("id", ""))
	var key := str(row.get("name", ""))
	var fallback := str(NAME_FALLBACKS.get(id, id.capitalize()))
	if key.is_empty():
		key = "base.ui.achievement.%s" % id
	return _t(key, fallback)


func _result_name(result: Dictionary) -> String:
	var name_key := str(result.get("name", ""))
	var id := str(result.get("id", ""))
	var row := _row_profile(id)
	if not row.is_empty():
		return _localized_name(row)
	var fallback := str(NAME_FALLBACKS.get(id, id.capitalize()))
	if name_key.is_empty():
		return fallback
	return _t(name_key, fallback)


func _progress_text(row: Dictionary) -> String:
	return _t(
		"base.ui.achievements.progress",
		"{progress} / {target}",
		{
			"progress": _fmt_int(_int(row, "progress")),
			"target": _fmt_int(_int(row, "target")),
		}
	)


func _status_text(row: Dictionary) -> String:
	if bool(row.get("claimed", false)):
		return _t("base.ui.achievements.status.claimed", "Claimed")
	if bool(row.get("earned", false)):
		return _t("base.ui.achievements.status.earned", "Earned")
	return _t("base.ui.achievements.status.locked", "Locked")


func _row_a11y_name(row: Dictionary) -> String:
	return _bounded(_t(
		"base.ui.achievements.row_a11y",
		"{name}, {status}, {progress} / {target}",
		{
			"name": _localized_name(row),
			"status": _status_text(row),
			"progress": _fmt_int(_int(row, "progress")),
			"target": _fmt_int(_int(row, "target")),
		}
	))


func _row_a11y_description(row: Dictionary) -> String:
	if bool(row.get("earned", false)) and not bool(row.get("claimed", false)):
		return _bounded(_t(
			"base.ui.achievements.row_desc_claim",
			"Earned. Press Enter or A to claim."
		))
	if bool(row.get("claimed", false)):
		return _bounded(_t(
			"base.ui.achievements.row_desc_claimed",
			"Already claimed."
		))
	return _bounded(_t(
		"base.ui.achievements.row_desc_locked",
		"Locked. Keep playing to earn it."
	))


func _refusal_text(code: String) -> String:
	match code:
		"not_earned":
			return _t("base.ui.achievements.refused.not_earned", "Not earned yet.")
		"already_claimed":
			return _t(
				"base.ui.achievements.refused.already_claimed",
				"Already claimed."
			)
		"none_to_claim":
			return _t("base.ui.achievements.refused.none", "Nothing to claim.")
	return _t(
		"base.ui.achievements.refused.unknown",
		"Unknown achievement."
	)


func _announce_open() -> void:
	var earned := _int(_state, "earned")
	var total := _int(_state, "total", maxi(_row_order.size(), 12))
	_announce(_t(
		"base.ui.achievements.opened",
		"Achievements. {earned} of {total} earned.",
		{"earned": _fmt_int(earned), "total": _fmt_int(total)}
	), "open")


func _announce_row(id: String, force: bool) -> void:
	var row := _row_profile(id)
	if row.is_empty():
		return
	var text := _row_a11y_name(row)
	if not force and text == _last_announcement and _last_announcement_kind == "row":
		return
	_announce(text, "row")


func _announce(text: String, kind: String) -> void:
	var message := _bounded(text)
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.text = message
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _set_status(text: String) -> void:
	if _status == null:
		return
	var bounded := _bounded_status(text)
	_status.text = bounded
	_status.accessibility_name = _bounded(bounded)
	_status.accessibility_description = _bounded_desc(bounded)


## Accessibility snapshot for the smoke.
func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	for id in _row_order:
		var row: Dictionary = _rows_by_id[id]
		var widget: Dictionary = _row_widgets.get(id, {})
		var row_button_node: Button = widget.get("row")
		var claim_node: Button = widget.get("claim")
		rows.append({
			"id": id,
			"group": row_group(id),
			"name": _localized_name(row),
			"progress": _progress_text(row),
			"status": _status_text(row),
			"row_name": row_button_node.accessibility_name if row_button_node != null else "",
			"row_description": row_button_node.accessibility_description \
				if row_button_node != null else "",
			"claim_name": claim_node.accessibility_name if claim_node != null else "",
			"claim_description": claim_node.accessibility_description \
				if claim_node != null else "",
		})
	return {
		"panel": _panel.accessibility_name if _panel != null else "",
		"description": _panel.accessibility_description if _panel != null else "",
		"title": _title.accessibility_name if _title != null else "",
		"subtitle": _subtitle.accessibility_name if _subtitle != null else "",
		"hint": _hint.accessibility_name if _hint != null else "",
		"empty": _empty_label.accessibility_name if _empty_label != null else "",
		"live": _a11y.accessibility_name if _a11y != null else "",
		"live_text": _a11y.text if _a11y != null else "",
		"live_level": _a11y.accessibility_live if _a11y != null else 0,
		"rows": rows,
		"claim_all": _claim_all_button.accessibility_name if _claim_all_button != null else "",
		"close": _close_button.accessibility_name if _close_button != null else "",
		"copy": _bounded(_copy_button.accessibility_name) if _copy_button != null else "",
		"copy_desc": _bounded_desc(_copy_button.accessibility_description) \
			if _copy_button != null else "",
		"export": _bounded(_export_button.accessibility_name) if _export_button != null else "",
		"export_desc": _bounded_desc(_export_button.accessibility_description) \
			if _export_button != null else "",
		"copy_visible": _copy_button != null and _copy_button.visible,
		"export_visible": _export_button != null and _export_button.visible,
		"copy_enabled": _copy_button != null and not _copy_button.disabled,
		"export_enabled": _export_button != null and not _export_button.disabled,
		"filter_mode": _filter_mode,
		"no_match": _no_match,
		"filters": _filter_snapshot(),
		"sort_mode": _sort_mode,
		"sort_label": _bounded(_sort_label.accessibility_name)
			if _sort_label != null else "",
		"sort_label_description": _bounded(_sort_label.accessibility_description)
			if _sort_label != null else "",
		"sort_chips": _sort_snapshot(),
	}


func _filter_snapshot() -> Array:
	var result: Array = []
	for mode in FILTER_ORDER:
		var chip := filter_button(mode)
		result.append({
			"mode": mode,
			"text": chip.text if chip != null else "",
			"name": chip.accessibility_name if chip != null else "",
			"description": chip.accessibility_description if chip != null else "",
			"count": filter_count(mode),
			"selected": mode == _filter_mode,
		})
	return result


func _sort_snapshot() -> Array:
	var result: Array = []
	for code in SORT_ORDER:
		var chip := sort_button(code)
		result.append({
			"code": code,
			"text": _bounded(chip.text) if chip != null else "",
			"name": _bounded(chip.accessibility_name) if chip != null else "",
			"description": _bounded(chip.accessibility_description)
				if chip != null else "",
			"selected": chip.button_pressed if chip != null else false,
			"focusable": chip != null and chip.focus_mode == Control.FOCUS_ALL,
		})
	return result


func layout_snapshot() -> Dictionary:
	var viewport_size := Vector2.ZERO
	if is_inside_tree():
		viewport_size = get_viewport_rect().size
	return {
		"panel_min": _panel.get_combined_minimum_size() if _panel != null else Vector2.ZERO,
		"panel_size": _panel.size if _panel != null else Vector2.ZERO,
		"viewport": viewport_size,
		"rows": _row_order.size(),
	}


# --- helpers ---------------------------------------------------------------

func _as_dict(value) -> Dictionary:
	if value is Dictionary:
		return value
	return {}


func _int(source: Dictionary, key: String, fallback: int = 0) -> int:
	var value = source.get(key, fallback)
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(value)
	return fallback


func _fmt_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_MAX:
		return trimmed.substr(0, A11Y_MAX).strip_edges()
	return trimmed


func _bounded_desc(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESC_MAX:
		return trimmed.substr(0, A11Y_DESC_MAX).strip_edges()
	return trimmed


func _bounded_status(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > STATUS_MAX:
		return trimmed.substr(0, STATUS_MAX).strip_edges()
	return trimmed


func _fmt_float(value: float, decimals: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return str(snappedf(value, pow(10.0, -decimals)))


func _nonneg_number(value) -> bool:
	if value is int:
		return value >= 0
	if value is float:
		return is_finite(value) and value >= 0.0
	return false


func _valid_reward(value) -> bool:
	if value is String:
		return not value.strip_edges().is_empty()
	return _nonneg_number(value)


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n != null:
		var text := str(_i18n.t(key, params))
		if not text.is_empty() and not text.begins_with("!"):
			return text
	if params.is_empty():
		return fallback
	var result := fallback
	for name in params:
		result = result.replace("{" + str(name) + "}", str(params[name]))
	return result


# --- copy / export ---------------------------------------------------------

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


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {
		"rows": _export_max_rows,
		"bytes": _export_max_bytes,
	}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _has_export_model() -> bool:
	return bool(_state.get("ok", false)) and not _rows_by_id.is_empty()


func _actions_available() -> bool:
	if not _open or not _has_export_model():
		return false
	if is_inside_tree() and not is_visible_in_tree():
		return false
	return true


func _sync_export_controls() -> void:
	var available := _actions_available()
	for button in [_copy_button, _export_button]:
		if button == null or not is_instance_valid(button):
			continue
		button.visible = available
		button.disabled = not available
		if not available and button.has_focus():
			button.release_focus()


func _copy_enabled() -> bool:
	return _actions_available() and _copy_button != null \
		and is_instance_valid(_copy_button) and _copy_button.visible \
		and not _copy_button.disabled


func _export_enabled() -> bool:
	return _actions_available() and _export_button != null \
		and is_instance_valid(_export_button) and _export_button.visible \
		and not _export_button.disabled


func _export_refusal_status() -> String:
	if not _open:
		return "unavailable"
	if is_inside_tree() and not is_visible_in_tree():
		return "unavailable"
	if not bool(_state.get("ok", false)):
		return "unavailable"
	if _rows_by_id.is_empty():
		return "empty"
	return ""


func _export_refusal_reason(status: String) -> String:
	if status == "unavailable":
		if not _open:
			return "closed"
		if is_inside_tree() and not is_visible_in_tree():
			return "hidden"
		var code := str(_state.get("error_code", _state.get("error", "")))
		return code if not code.is_empty() else "unavailable"
	return "empty"


func _refusal_message(status: String, reason: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.achievements.copy_empty" if is_copy
			else "base.ui.achievements.export_empty",
			"No achievements to copy." if is_copy
			else "No achievements to export."
		)
	if reason == "closed":
		return _t(
			"base.ui.achievements.copy_closed" if is_copy
			else "base.ui.achievements.export_closed",
			"Achievements closed; nothing to copy." if is_copy
			else "Achievements closed; nothing to export."
		)
	if reason == "hidden":
		return _t(
			"base.ui.achievements.copy_hidden" if is_copy
			else "base.ui.achievements.export_hidden",
			"Achievements hidden; nothing to copy." if is_copy
			else "Achievements hidden; nothing to export."
		)
	return _t(
		"base.ui.achievements.copy_unavailable" if is_copy
		else "base.ui.achievements.export_unavailable",
		"Achievements unavailable; nothing to copy." if is_copy
		else "Achievements unavailable; nothing to export."
	)


func _export_id_less(a: String, b: String) -> bool:
	var rank_a := EXPORT_MODEL_ORDER.find(a)
	var rank_b := EXPORT_MODEL_ORDER.find(b)
	if rank_a < 0:
		rank_a = EXPORT_MODEL_ORDER.size()
	if rank_b < 0:
		rank_b = EXPORT_MODEL_ORDER.size()
	if rank_a != rank_b:
		return rank_a < rank_b
	return a < b


func _export_sorted_ids() -> Array[String]:
	var ids: Array[String] = []
	for key in _rows_by_id.keys():
		var id := str(key)
		if not id.is_empty():
			ids.append(id)
	ids.sort_custom(_export_id_less)
	return ids


func export_columns() -> Array:
	return [
		_t("base.ui.achievements.export.column.id", "ID"),
		_t("base.ui.achievements.export.column.name", "Name"),
		_t("base.ui.achievements.export.column.description", "Description"),
		_t("base.ui.achievements.export.column.category", "Category"),
		_t("base.ui.achievements.export.column.status", "Status"),
		_t("base.ui.achievements.export.column.earned", "Earned"),
		_t("base.ui.achievements.export.column.claimed", "Claimed"),
		_t("base.ui.achievements.export.column.progress", "Progress"),
		_t("base.ui.achievements.export.column.target", "Target"),
		_t("base.ui.achievements.export.column.progress_percent", "Progress %"),
		_t("base.ui.achievements.export.column.reward", "Reward"),
		_t("base.ui.achievements.export.column.missing", "Missing"),
	]


## Every modeled achievement in deterministic model/id order, independent of
## the active status filter, sort mode, UI focus, or payload input order.
## Absent, invalid, non-finite, or negative fields stay `—` with explicit
## localized reasons; nothing is fabricated.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_export_model():
		return rows
	for raw_id in _export_sorted_ids():
		var id := str(raw_id)
		if not _rows_by_id.has(id):
			continue
		rows.append(_export_row(id, _rows_by_id[id]))
	return rows


func _export_row(id: String, row: Dictionary) -> Array:
	var exp: Dictionary = row.get("export", {})
	var missing: PackedStringArray = PackedStringArray()
	var cells: Array = []
	cells.append(id)
	if bool(exp.get("name_ok", false)):
		cells.append(_localized_name(row))
	else:
		cells.append(NOT_AVAILABLE)
		missing.append(_t(
			"base.ui.achievements.export.reason.name", "name unavailable"
		))
	if bool(exp.get("description_ok", false)):
		cells.append(_export_localized_text(str(exp.get("description", ""))))
	else:
		cells.append(NOT_AVAILABLE)
		missing.append(_t(
			"base.ui.achievements.export.reason.description",
			"description unavailable"
		))
	if bool(exp.get("category_ok", false)):
		cells.append(_export_localized_text(str(exp.get("category", ""))))
	else:
		cells.append(NOT_AVAILABLE)
		missing.append(_t(
			"base.ui.achievements.export.reason.category",
			"category unavailable"
		))
	var earned_ok := bool(exp.get("earned_ok", false))
	var claimed_ok := bool(exp.get("claimed_ok", false))
	var earned_val := bool(exp.get("earned", false))
	var claimed_val := bool(exp.get("claimed", false))
	var effective_earned := earned_val or claimed_val
	var status_cell := NOT_AVAILABLE
	if claimed_ok and claimed_val:
		status_cell = _t("base.ui.achievements.status.claimed", "Claimed")
	elif earned_ok and earned_val:
		status_cell = _t("base.ui.achievements.status.earned", "Earned")
	elif earned_ok and not earned_val and claimed_ok and not claimed_val:
		status_cell = _t("base.ui.achievements.status.locked", "Locked")
	else:
		missing.append(_t(
			"base.ui.achievements.export.reason.status", "status unavailable"
		))
	cells.append(status_cell)
	if earned_ok or (claimed_ok and claimed_val):
		cells.append(_export_yes_no(effective_earned))
	else:
		cells.append(NOT_AVAILABLE)
		missing.append(_t(
			"base.ui.achievements.export.reason.earned",
			"earned state unavailable"
		))
	if claimed_ok:
		cells.append(_export_yes_no(claimed_val))
	else:
		cells.append(NOT_AVAILABLE)
		missing.append(_t(
			"base.ui.achievements.export.reason.claimed",
			"claimed state unavailable"
		))
	var progress_ok := bool(exp.get("progress_ok", false))
	var target_ok := bool(exp.get("target_ok", false))
	var progress_value = exp.get("progress", 0)
	var target_value = exp.get("target", 0)
	if progress_ok:
		cells.append(_fmt_int(_export_int_value(progress_value)))
	else:
		cells.append(NOT_AVAILABLE)
		missing.append(_t(
			"base.ui.achievements.export.reason.progress", "progress unavailable"
		))
	if target_ok:
		cells.append(_fmt_int(_export_int_value(target_value)))
	else:
		cells.append(NOT_AVAILABLE)
		missing.append(_t(
			"base.ui.achievements.export.reason.target", "target unavailable"
		))
	if progress_ok and target_ok and float(target_value) > 0.0:
		var pct := clampf(
			float(progress_value) / float(target_value), 0.0, 1.0
		)
		cells.append(_t(
			"base.ui.achievements.export.percent",
			"{value}%",
			{"value": _fmt_int(roundi(pct * 100.0))}
		))
	else:
		cells.append(NOT_AVAILABLE)
		missing.append(_t(
			"base.ui.achievements.export.reason.percent",
			"progress percent unavailable"
		))
	if bool(exp.get("reward_ok", false)):
		var reward_value = exp.get("reward", null)
		if reward_value is String:
			cells.append(_export_localized_text(str(reward_value)))
		else:
			cells.append(_format_export_number(reward_value))
	else:
		cells.append(NOT_AVAILABLE)
		missing.append(_t(
			"base.ui.achievements.export.reason.reward", "reward unavailable"
		))
	cells.append(" · ".join(missing))
	return cells


func _export_int_value(value) -> int:
	if value is int:
		return value
	if value is float:
		return int(value)
	return 0


func _format_export_number(value) -> String:
	if value is int:
		return _fmt_int(value)
	if value is float:
		if is_equal_approx(value, roundf(value)):
			return _fmt_int(roundi(value))
		return _fmt_float(value, 2)
	return str(value)


func _export_yes_no(flag: bool) -> String:
	if flag:
		return _t("base.ui.achievements.export.yes", "Yes")
	return _t("base.ui.achievements.export.no", "No")


func _export_localized_text(value: String) -> String:
	return _t(value, value)


func _export_counts() -> Dictionary:
	var counts := {
		"total": 0,
		"earned": 0,
		"earned_only": 0,
		"claimed": 0,
		"locked": 0,
		"unavailable": 0,
	}
	for raw_id in _export_sorted_ids():
		var id := str(raw_id)
		if not _rows_by_id.has(id):
			continue
		var row: Dictionary = _rows_by_id[id]
		var exp: Dictionary = row.get("export", {})
		counts["total"] = int(counts["total"]) + 1
		var earned_ok := bool(exp.get("earned_ok", false))
		var claimed_ok := bool(exp.get("claimed_ok", false))
		var earned_val := bool(exp.get("earned", false))
		var claimed_val := bool(exp.get("claimed", false))
		if claimed_ok and claimed_val:
			counts["claimed"] = int(counts["claimed"]) + 1
			counts["earned"] = int(counts["earned"]) + 1
		elif earned_ok and earned_val:
			counts["earned"] = int(counts["earned"]) + 1
			counts["earned_only"] = int(counts["earned_only"]) + 1
		elif earned_ok and not earned_val and claimed_ok and not claimed_val:
			counts["locked"] = int(counts["locked"]) + 1
		else:
			counts["unavailable"] = int(counts["unavailable"]) + 1
	return counts


func _export_summary_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	var counts := _export_counts()
	lines.append(_t(
		"base.ui.achievements.export.summary",
		"Achievements — {total} achievements · {earned} earned · {claimed} claimed",
		{
			"total": _fmt_int(int(counts.get("total", 0))),
			"earned": _fmt_int(int(counts.get("earned", 0))),
			"claimed": _fmt_int(int(counts.get("claimed", 0))),
		}
	))
	lines.append(_t(
		"base.ui.achievements.export.counts",
		"Statuses: {claimed} claimed · {earned} earned · {locked} locked · {unavailable} unavailable",
		{
			"claimed": _fmt_int(int(counts.get("claimed", 0))),
			"earned": _fmt_int(int(counts.get("earned_only", 0))),
			"locked": _fmt_int(int(counts.get("locked", 0))),
			"unavailable": _fmt_int(int(counts.get("unavailable", 0))),
		}
	))
	return lines


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes
## using standard double-quote escaping.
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
	if not _has_export_model():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	for line in _export_summary_lines():
		lines.append("# " + line.replace("\n", " "))
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _has_export_model():
		return false
	var rows := export_rows()
	if rows.size() > _export_max_rows:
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


## Record the full modeled achievements list as TSV in the clipboard
## (headless reports the unavailable clipboard honestly instead of pretending).
func copy_achievements() -> Dictionary:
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
	var refusal := _export_refusal_status()
	if not refusal.is_empty():
		var reason := _export_refusal_reason(refusal)
		result["status"] = refusal
		result["reason"] = reason
		_last_copy_result = result
		var missing_msg := _refusal_message(refusal, reason, "copy")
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
			"base.ui.achievements.copied",
			"Copied {rows} achievements.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.achievements.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} achievements recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled achievements list as deterministic TSV. Writes
## through a `.tmp` sibling plus rename so a partial file never appears under
## the final name. Refuses closed/hidden/empty/unavailable/oversized/failed
## writes before touching the final file.
func export_achievements(path: String = "") -> Dictionary:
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
	var refusal := _export_refusal_status()
	if not refusal.is_empty():
		var reason := _export_refusal_reason(refusal)
		result["status"] = refusal
		result["error"] = reason
		_last_export_result = result
		var missing_msg := _refusal_message(refusal, reason, "export")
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
			"base.ui.achievements.export_too_large",
			"Achievements too large to export."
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
			"base.ui.achievements.export_failed",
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
		"base.ui.achievements.exported",
		"Exported {rows} achievements to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result
