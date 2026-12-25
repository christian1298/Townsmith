extends VBoxContainer

## Read-only "Zone mix" section for the F1 city dashboard.
##
## Consumes the deterministic `zone_mix_state(seed)` payload from the bridge:
## city-wide painted-zone counts plus per-settlement counts attributed by each
## 4 m cell's world centre (nearest containing settlement, lower id on an exact
## tie; cells outside every settlement stay in the city-wide total only). When
## a settlement is selected the section shows that settlement's mix and labels
## the attribution rule; otherwise it shows the city-wide total. With no
## painted cells the rows read `—` and a named empty state appears. The section
## never runs simulation and never writes a store or a save. Focusable Copy and
## Export TSV actions cover the full modeled city plus every settlement row in
## deterministic ascending id order, independent of the selected scope and
## payload order, through an atomic UTF-8 TSV file.

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_LIMIT := 160
const A11Y_STATUS_LIMIT := 160
const DASH := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "zone_mix.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const ZONE_ORDER: Array[String] = [
	"residential", "commercial", "industrial", "park",
]

const Design = preload("res://ui_theme.gd")
const TEXT_ROLE := "text"
const DETAIL_ROLE := "text_muted"

var _i18n
var _title: Label
var _scope: Label
var _rows: Array[Button] = []
var _row_by_key: Dictionary = {}
var _empty: Label
var _total: Label
var _mix: Label
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _scope_a11y := ""
var _state: Dictionary = {}
var _model: Dictionary = {}
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
var _live: Label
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


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "ZoneMixTitle"
	_title.add_theme_font_size_override("font_size", 15)
	Design.set_color_role(_title, &"font_color", TEXT_ROLE)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_scope = Label.new()
	_scope.name = "ZoneMixScope"
	_scope.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_scope.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_scope, &"font_color", DETAIL_ROLE)
	_scope.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scope.focus_mode = Control.FOCUS_NONE
	add_child(_scope)

	for key in ZONE_ORDER:
		var button := Button.new()
		button.name = "%sRow" % key.capitalize()
		button.focus_mode = Control.FOCUS_ALL
		button.flat = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.custom_minimum_size = Vector2(0.0, 22.0)
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.add_theme_font_size_override("font_size", 13)
		Design.set_color_role(button, &"font_color", TEXT_ROLE)
		Design.set_color_role(button, &"font_focus_color", TEXT_ROLE)
		Design.set_color_role(button, &"font_hover_color", TEXT_ROLE)
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		Design.set_style_role(button, &"focus", func() -> StyleBox: return _make_focus_ring())
		button.set_meta("zone_mix_key", key)
		button.pressed.connect(_on_row_pressed.bind(key))
		add_child(button)
		_rows.append(button)
		_row_by_key[key] = button
		_a11y_names[key] = ""
		_a11y_descriptions[key] = ""

	_total = Label.new()
	_total.name = "ZoneMixTotal"
	_total.add_theme_font_size_override("font_size", 13)
	Design.set_color_role(_total, &"font_color", TEXT_ROLE)
	_total.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_total.focus_mode = Control.FOCUS_NONE
	add_child(_total)

	_mix = Label.new()
	_mix.name = "ZoneMixContext"
	_mix.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mix.add_theme_font_size_override("font_size", 11)
	Design.set_color_role(_mix, &"font_color", DETAIL_ROLE)
	_mix.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mix.focus_mode = Control.FOCUS_NONE
	add_child(_mix)

	_empty = Label.new()
	_empty.name = "ZoneMixEmpty"
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_empty, &"font_color", DETAIL_ROLE)
	_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty.focus_mode = Control.FOCUS_NONE
	_empty.visible = false
	add_child(_empty)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "ZoneMixActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "ZoneMixCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "ZoneMixExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "ZoneMixStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 11)
	Design.set_color_role(_status, &"font_color", DETAIL_ROLE)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "ZoneMixLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	# Numeric zone rows/mix/total and status lines stay explicitly LTR while
	# the section mirrors as a unit (docs/16 §11c).
	for label in [_scope, _total, _mix, _status, _live]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for button in _rows:
		button.text_direction = Control.TEXT_DIRECTION_LTR

	_refresh_titles()


func _ready() -> void:
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_wire_focus_ring()


## Re-resolve every recorded semantic role from the active theme mode. The
## dashboard panels live under the HUD CanvasLayer, outside the root theme's
## reach; visual only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if not _state.is_empty():
		_render_state(_state)


## Rewrite the section from one `zone_mix_state(seed)` payload. A negative
## `selected_settlement_id` shows the city-wide total; otherwise the matching
## settlement record's counts are shown and labelled with the attribution rule.
## Returns the parsed state for the caller and the smoke.
func refresh(data: Dictionary, selected_settlement_id: int = -1) -> Dictionary:
	_refresh_titles()
	_model = _build_export_model(data)
	var ok := bool(data.get("ok", false))
	var scope := "city"
	var settlement_name := ""
	var available := false
	var counts := _parse_counts({})
	var mix_source = {}
	if selected_settlement_id >= 0:
		scope = "settlement"
		var entries_value = data.get("settlements", [])
		var entries: Array = entries_value if entries_value is Array else []
		var entry: Dictionary = {}
		for item in entries:
			if item is Dictionary and int(item.get("id", -1)) == selected_settlement_id:
				entry = item
				break
		if not entry.is_empty():
			available = ok
			settlement_name = str(entry.get("name", ""))
			counts = _parse_counts(entry.get("counts", {}))
			var entry_mix = entry.get("mix", {})
			if entry_mix is Dictionary:
				mix_source = entry_mix
	else:
		available = ok
		counts = _parse_counts(data.get("counts", {}))
		var data_mix = data.get("mix", {})
		if data_mix is Dictionary:
			mix_source = data_mix
	var total := int(counts.get("total", 0))
	var mix_info := _mix_from_counts(counts, mix_source)
	var state := {
		"ok": available,
		"scope": scope,
		"settlement_id": selected_settlement_id,
		"settlement_name": settlement_name,
		"available": available,
		"empty": available and total == 0,
		"total": total,
		"counts": counts,
		"home_cells": mix_info["home_cells"],
		"work_cells": mix_info["work_cells"],
		"home_share": mix_info["home_share"],
		"work_share": mix_info["work_share"],
	}
	_render_state(state)
	return _state.duplicate(true)


func state() -> Dictionary:
	return _state.duplicate(true)


func title_text() -> String:
	return _title.text


func scope_text() -> String:
	return _scope.text


func row_text(key: String) -> String:
	var button = _row_by_key.get(key, null)
	return str(button.text) if button != null else ""


func row_a11y_name(key: String) -> String:
	return str(_a11y_names.get(key, ""))


func row_a11y_description(key: String) -> String:
	return str(_a11y_descriptions.get(key, ""))


func total_text() -> String:
	return _total.text


func mix_text() -> String:
	return _mix.text


func empty_text() -> String:
	return _empty.text


func empty_visible() -> bool:
	return _empty.visible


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


## Handle the pad actions the section owns. Rows are read-only, so Accept only
## reports focus; focused Copy/Export actions switch with Left/Right, activate
## on Accept, and Up returns to the last row. The host closes the dashboard on
## `ui_cancel`.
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
				if _rows.is_empty():
					return false
				_rows[_rows.size() - 1].grab_focus()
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
			return has_row_focus()
	return false


## Keyboard path for focused Copy/Export controls and Ctrl+C. Row navigation
## stays on the existing focus-ring path; unknown keys fall through.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_zone_mix()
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


func _render_state(state: Dictionary) -> void:
	_title.text = _t("base.ui.zone_mix.title", "Zone mix")
	_title.accessibility_name = _clip(
		_t("base.ui.zone_mix.a11y.title", "Zone mix"),
		A11Y_NAME_LIMIT
	)

	var available := bool(state.get("available", false))
	var empty := bool(state.get("empty", false))
	var total := int(state.get("total", 0))
	var scope := str(state.get("scope", "city"))
	var settlement_name := str(state.get("settlement_name", ""))
	var scope_key := "base.ui.zone_mix.scope_city"
	var scope_fallback := "Total city · all painted cells"
	var scope_a11y_key := "base.ui.zone_mix.a11y.scope_city"
	var scope_a11y_fallback := "Zone mix, total city, all painted cells"
	var scope_params := {}
	if not available:
		scope_key = "base.ui.zone_mix.scope_unavailable"
		scope_fallback = "Zone mix unavailable"
	elif scope == "settlement":
		scope_key = "base.ui.zone_mix.scope_settlement"
		scope_fallback = "Settlement: {name} · cells attributed by centre"
		scope_a11y_key = "base.ui.zone_mix.a11y.scope_settlement"
		scope_a11y_fallback = "Zone mix for {name}, cells attributed by centre"
		if settlement_name.is_empty():
			settlement_name = "#%d" % int(state.get("settlement_id", 0))
		scope_params = {"name": settlement_name}
	_scope.text = _t(scope_key, scope_fallback, scope_params)
	var scope_a11y_text := _t(scope_a11y_key, scope_a11y_fallback, scope_params) \
		if available else _scope.text
	_scope.accessibility_name = _clip(scope_a11y_text, A11Y_NAME_LIMIT)
	_scope_a11y = _clip(scope_a11y_text, A11Y_DESCRIPTION_LIMIT)

	var counts: Dictionary = state.get("counts", {})
	var has_rows := available and total > 0
	for index in ZONE_ORDER.size():
		var key := ZONE_ORDER[index]
		var row_name := _t("base.ui.world.zone_%s" % key, key.capitalize())
		var row_text_value := ""
		var a11y_name_text := ""
		if has_rows:
			var count := int(counts.get(key, 0))
			var percent := _fmt_float(float(count) * 100.0 / float(total), 0)
			row_text_value = _t("base.ui.zone_mix.row", "{name}: {count} cells · {percent}%", {
				"name": row_name,
				"count": _fmt_int(count),
				"percent": percent,
			})
			a11y_name_text = _t("base.ui.zone_mix.a11y.row", "{name}: {count} cells, {percent}%", {
				"name": row_name,
				"count": _fmt_int(count),
				"percent": percent,
			})
		else:
			row_text_value = _t("base.ui.zone_mix.row_unavailable", "{name}: {value}", {
				"name": row_name,
				"value": DASH,
			})
			a11y_name_text = _t("base.ui.zone_mix.a11y.row_unavailable", "{name}: not available", {
				"name": row_name,
			})
		var button: Button = _rows[index]
		button.text = row_text_value
		Design.set_color_role(button, &"font_color", TEXT_ROLE if has_rows else DETAIL_ROLE)
		_a11y_names[key] = _clip(a11y_name_text, A11Y_NAME_LIMIT)
		_a11y_descriptions[key] = _scope_a11y
		button.accessibility_name = _a11y_names[key]
		button.accessibility_description = _a11y_descriptions[key]

	if has_rows:
		var count_text := _fmt_int(total)
		_total.text = _t("base.ui.zone_mix.total", "Total zoned cells: {count}", {"count": count_text})
		_total.accessibility_name = _clip(
			_t("base.ui.zone_mix.a11y.total", "Total zoned cells: {count}", {"count": count_text}),
			A11Y_NAME_LIMIT
		)
	else:
		_total.text = _t("base.ui.zone_mix.total_unavailable", "Total zoned cells: {value}", {"value": DASH})
		_total.accessibility_name = _clip(
			_t("base.ui.zone_mix.a11y.total_unavailable", "Total zoned cells: not available"),
			A11Y_NAME_LIMIT
		)

	var home_cells := int(state.get("home_cells", 0))
	var work_cells := int(state.get("work_cells", 0))
	if has_rows and home_cells + work_cells > 0:
		var home_pct := _fmt_float(clampf(float(state.get("home_share", 0.0)), 0.0, 1.0) * 100.0, 0)
		var work_pct := _fmt_float(clampf(float(state.get("work_share", 0.0)), 0.0, 1.0) * 100.0, 0)
		_mix.text = _t("base.ui.zone_mix.mix", "Home {home}% · Work {work}% · park neutral", {
			"home": home_pct,
			"work": work_pct,
		})
		_mix.accessibility_name = _clip(
			_t("base.ui.zone_mix.a11y.mix", "Home {home} percent, work {work} percent, park neutral", {
				"home": home_pct,
				"work": work_pct,
			}),
			A11Y_NAME_LIMIT
		)
	else:
		_mix.text = _t("base.ui.zone_mix.mix_unavailable", "Home/work mix: {value}", {"value": DASH})
		_mix.accessibility_name = _clip(
			_t("base.ui.zone_mix.a11y.mix_unavailable", "Home and work mix: not available"),
			A11Y_NAME_LIMIT
		)

	_empty.visible = empty
	if empty:
		_empty.text = _t("base.ui.zone_mix.empty", "No zoned cells yet")
		_empty.accessibility_name = _clip(
			_t("base.ui.zone_mix.a11y.empty", "No zoned cells yet"),
			A11Y_NAME_LIMIT
		)
	else:
		_empty.text = ""
		_empty.accessibility_name = ""

	var populated := _has_entries()
	if _action_bar != null:
		_action_bar.visible = populated
	if _copy_button != null:
		_copy_button.visible = populated
		_copy_button.disabled = not populated
	if _export_button != null:
		_export_button.visible = populated
		_export_button.disabled = not populated
	if not populated and has_action_focus():
		_release_action_focus()
	_wire_action_neighbors()

	_state = state


func _refresh_titles() -> void:
	_title.text = _t("base.ui.zone_mix.title", "Zone mix")
	_title.accessibility_name = _clip(
		_t("base.ui.zone_mix.a11y.title", "Zone mix"),
		A11Y_NAME_LIMIT
	)
	if _scope.text.is_empty():
		_scope.text = _t("base.ui.zone_mix.scope_city", "Total city · all painted cells")
	if _copy_button != null:
		_copy_button.text = _t("base.ui.zone_mix.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(_t(
			"base.ui.zone_mix.copy_desc",
			"Copy the full zone mix as TSV."), A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t("base.ui.zone_mix.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(_t(
			"base.ui.zone_mix.export_desc",
			"Save the full zone mix as a TSV file."), A11Y_DESCRIPTION_LIMIT)
	if _live != null:
		_live.accessibility_name = _clip(_t(
			"base.ui.zone_mix.a11y.live", "Zone mix announcements"),
			A11Y_NAME_LIMIT)
		if _last_announcement.is_empty():
			_live.accessibility_description = _live.accessibility_name


func _on_row_pressed(key: String) -> void:
	var button = _row_by_key.get(key, null)
	if button != null:
		button.grab_focus()


func _wire_focus_ring() -> void:
	if not is_inside_tree():
		return
	for index in _rows.size():
		var previous := _rows[(index - 1 + _rows.size()) % _rows.size()]
		var next := _rows[(index + 1) % _rows.size()]
		_rows[index].focus_neighbor_top = previous.get_path()
		_rows[index].focus_neighbor_bottom = next.get_path()
	_wire_action_neighbors()


func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	_copy_button.focus_neighbor_left = _export_button.get_path()
	_copy_button.focus_neighbor_right = _export_button.get_path()
	_export_button.focus_neighbor_left = _copy_button.get_path()
	_export_button.focus_neighbor_right = _copy_button.get_path()
	if _rows.is_empty():
		_copy_button.focus_neighbor_top = _copy_button.get_path()
		_export_button.focus_neighbor_top = _export_button.get_path()
		_copy_button.focus_neighbor_bottom = _copy_button.get_path()
		_export_button.focus_neighbor_bottom = _export_button.get_path()
		return
	var last_row: Button = _rows[_rows.size() - 1]
	var first_row: Button = _rows[0]
	_copy_button.focus_neighbor_top = last_row.get_path()
	_export_button.focus_neighbor_top = last_row.get_path()
	_copy_button.focus_neighbor_bottom = first_row.get_path()
	_export_button.focus_neighbor_bottom = first_row.get_path()


func _make_focus_ring() -> StyleBoxFlat:
	return Design.box(Color(Design.accent(), 0.14), Design.focus(), 2, 5, Vector4.ZERO)


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return is_visible_in_tree() and _action_bar != null \
		and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible \
		and _has_entries()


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


func announce_count() -> int:
	return _announce_count


func live_region() -> Label:
	return _live


func live_text() -> String:
	return _live.text if _live != null else ""


func has_action_focus() -> bool:
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func has_control_focus() -> bool:
	return has_row_focus() or has_action_focus()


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


func accessibility_snapshot() -> Dictionary:
	var row_entries: Array = []
	for key in ZONE_ORDER:
		row_entries.append({
			"key": key,
			"name": row_a11y_name(key),
			"description": row_a11y_description(key),
		})
	return {
		"title": {
			"name": _title.accessibility_name if _title != null else "",
			"description": _title.accessibility_description if _title != null else "",
		},
		"scope": {
			"name": _scope.accessibility_name if _scope != null else "",
			"description": _scope.accessibility_description if _scope != null else "",
		},
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": _copy_button.accessibility_description if _copy_button != null else "",
		"export": _export_button.accessibility_name if _export_button != null else "",
		"export_desc": _export_button.accessibility_description if _export_button != null else "",
		"status": _status.accessibility_name if _status != null else "",
		"status_desc": _status.accessibility_description if _status != null else "",
		"live": _live.accessibility_description if _live != null else "",
		"live_name": _live.accessibility_name if _live != null else "",
		"live_level": int(_live.accessibility_live) if _live != null else 0,
		"rows": row_entries,
	}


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
		copy_zone_mix()
	elif _export_button != null and _export_button.has_focus():
		export_zone_mix()


func _release_action_focus() -> void:
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()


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


func export_columns() -> Array:
	return [
		_t("base.ui.zone_mix.export.column.scope", "Scope"),
		_t("base.ui.zone_mix.export.column.settlement_id", "Settlement ID"),
		_t("base.ui.zone_mix.export.column.name", "Name"),
		_t("base.ui.zone_mix.export.column.residential", "Residential cells"),
		_t("base.ui.zone_mix.export.column.commercial", "Commercial cells"),
		_t("base.ui.zone_mix.export.column.industrial", "Industrial cells"),
		_t("base.ui.zone_mix.export.column.park", "Park cells"),
		_t("base.ui.zone_mix.export.column.total", "Total zoned cells"),
		_t("base.ui.zone_mix.export.column.residential_percent", "Residential %"),
		_t("base.ui.zone_mix.export.column.commercial_percent", "Commercial %"),
		_t("base.ui.zone_mix.export.column.industrial_percent", "Industrial %"),
		_t("base.ui.zone_mix.export.column.park_percent", "Park %"),
		_t("base.ui.zone_mix.export.column.home_cells", "Home cells"),
		_t("base.ui.zone_mix.export.column.work_cells", "Work cells"),
		_t("base.ui.zone_mix.export.column.home_percent", "Home %"),
		_t("base.ui.zone_mix.export.column.work_percent", "Work %"),
		_t("base.ui.zone_mix.export.column.state", "State"),
		_t("base.ui.zone_mix.export.column.reason", "Reason"),
	]


func _build_export_model(data: Dictionary) -> Dictionary:
	var ok := bool(data.get("ok", false))
	var city := _normalize_export_row(
		null, "", data.get("counts", null), data.get("mix", null), true, 0
	)
	var settlements: Array = []
	if ok:
		var raw_value = data.get("settlements", null)
		if raw_value is Array:
			var raw_list: Array = raw_value
			for index in raw_list.size():
				var item = raw_list[index]
				if not (item is Dictionary):
					continue
				var row: Dictionary = item
				var id_value = _nonneg_int_or_null(row.get("id", null))
				var name_raw := ""
				var raw_name = row.get("name", null)
				if raw_name is String or raw_name is StringName:
					name_raw = str(raw_name)
				settlements.append(_normalize_export_row(
					id_value, name_raw, row.get("counts", null),
					row.get("mix", null), false, index
				))
			settlements.sort_custom(_settlement_row_less)
	return {
		"available": ok,
		"city": city,
		"settlements": settlements,
	}


func _normalize_export_row(
	id_value, name_raw: String, counts_source, mix_source,
	is_city: bool, index: int
) -> Dictionary:
	return {
		"id": id_value,
		"name": name_raw,
		"counts": _parse_export_counts(counts_source),
		"mix_source": mix_source if mix_source is Dictionary else {},
		"is_city": is_city,
		"index": index,
	}


func _parse_export_counts(source) -> Dictionary:
	var present := source is Dictionary
	var source_dict: Dictionary = source if present else {}
	var values: Dictionary = {}
	var all_valid := true
	var total := 0
	for key in ZONE_ORDER:
		var value = null
		if present:
			value = _nonneg_int_or_null(source_dict.get(key, null))
		values[key] = value
		if value == null:
			all_valid = false
		else:
			total += int(value)
	var valid := present and all_valid
	return {
		"present": present,
		"values": values,
		"valid": valid,
		"total": total if valid else null,
	}


func _nonneg_int_or_null(value) -> Variant:
	if value is int:
		return value if int(value) >= 0 else null
	if value is float and is_finite(float(value)):
		var as_int := int(value)
		if float(as_int) == float(value) and as_int >= 0:
			return as_int
		return null
	if value is String and str(value).is_valid_int():
		var parsed := int(str(value))
		return parsed if parsed >= 0 else null
	return null


func _settlement_row_less(a: Dictionary, b: Dictionary) -> bool:
	var a_id = a.get("id", null)
	var b_id = b.get("id", null)
	var a_has := a_id != null
	var b_has := b_id != null
	if a_has != b_has:
		return a_has
	if a_has and int(a_id) != int(b_id):
		return int(a_id) < int(b_id)
	var a_name := str(a.get("name", ""))
	var b_name := str(b.get("name", ""))
	if a_name != b_name:
		return a_name < b_name
	return int(a.get("index", 0)) < int(b.get("index", 0))


func _has_entries() -> bool:
	if not bool(_model.get("available", false)):
		return false
	var city: Dictionary = _model.get("city", {})
	var city_counts: Dictionary = city.get("counts", {})
	if bool(city_counts.get("valid", false)) \
			and int(city_counts.get("total", 0)) > 0:
		return true
	for raw in _model.get("settlements", []):
		if not (raw is Dictionary):
			continue
		var counts: Dictionary = (raw as Dictionary).get("counts", {})
		if bool(counts.get("valid", false)) \
				and int(counts.get("total", 0)) > 0:
			return true
	return false


func _missing_status() -> String:
	if not bool(_model.get("available", false)):
		return "unavailable"
	if not is_visible_in_tree():
		return "closed"
	if not _has_entries():
		return "empty"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.zone_mix.copy_empty" if is_copy
			else "base.ui.zone_mix.export_empty",
			"No zoned cells to copy." if is_copy
			else "No zoned cells to export."
		)
	if status == "closed":
		return _t(
			"base.ui.zone_mix.copy_closed" if is_copy
			else "base.ui.zone_mix.export_closed",
			"Zone mix panel closed; nothing to copy." if is_copy
			else "Zone mix panel closed; nothing to export."
		)
	return _t(
		"base.ui.zone_mix.copy_unavailable" if is_copy
		else "base.ui.zone_mix.export_unavailable",
		"Zone mix unavailable; nothing to copy." if is_copy
		else "Zone mix unavailable; nothing to export."
	)


func _add_export_reason(reasons: Array, text: String) -> void:
	if text.is_empty() or reasons.has(text):
		return
	reasons.append(text)


func _export_row(row: Dictionary, is_city: bool) -> Array:
	var reasons: Array = []
	var scope_text := _t(
		"base.ui.zone_mix.export.scope.city" if is_city
		else "base.ui.zone_mix.export.scope.settlement",
		"City" if is_city else "Settlement"
	)
	var id_text := DASH
	if not is_city:
		var id_value = row.get("id", null)
		if id_value != null:
			id_text = _fmt_int(int(id_value))
		else:
			_add_export_reason(reasons, _t(
				"base.ui.zone_mix.export.reason.id",
				"Settlement ID unavailable"
			))
	var name_text := DASH
	if is_city:
		name_text = _t("base.ui.zone_mix.export.city", "City-wide")
	else:
		var raw_name := str(row.get("name", "")).strip_edges()
		if not raw_name.is_empty():
			name_text = raw_name
		elif row.get("id", null) != null:
			name_text = "#%d" % int(row.get("id"))
		else:
			_add_export_reason(reasons, _t(
				"base.ui.zone_mix.export.reason.name",
				"Settlement name unavailable"
			))
	var counts: Dictionary = row.get("counts", {})
	var values: Dictionary = counts.get("values", {})
	var cells: Array = []
	var percents: Array = []
	var total_text := DASH
	var home_cells_text := DASH
	var work_cells_text := DASH
	var home_percent_text := DASH
	var work_percent_text := DASH
	var counts_valid := bool(counts.get("valid", false))
	var counts_total := 0
	if counts_valid:
		counts_total = int(counts.get("total", 0))
	var state_code := "unavailable"
	if not counts_valid:
		for key in ZONE_ORDER:
			var value = values.get(key, null)
			if value == null:
				cells.append(DASH)
				var zone_name := _t(
					"base.ui.world.zone_%s" % key, key.capitalize())
				_add_export_reason(reasons, _t(
					"base.ui.zone_mix.export.reason.count",
					"Cell count unavailable: {name}",
					{"name": zone_name}
				))
			else:
				cells.append(_fmt_int(int(value)))
		for _key in ZONE_ORDER:
			percents.append(DASH)
		_add_export_reason(reasons, _t(
			"base.ui.zone_mix.export.reason.mix",
			"Home/work mix unavailable"
		))
	elif counts_total == 0:
		for _key in ZONE_ORDER:
			cells.append(DASH)
			percents.append(DASH)
		_add_export_reason(reasons, _t(
			"base.ui.zone_mix.export.reason.empty",
			"No zoned cells yet"
		))
		state_code = "empty"
	else:
		var counts_dict: Dictionary = {}
		for key in ZONE_ORDER:
			var value := int(values.get(key, 0))
			cells.append(_fmt_int(value))
			counts_dict[key] = value
		counts_dict["total"] = counts_total
		var percentages: Dictionary = largest_remainder_percentages(counts_dict)
		for key in ZONE_ORDER:
			percents.append(_fmt_int(int(percentages.get(key, 0))) + "%")
		var mix_info: Dictionary = _mix_from_counts(
			counts_dict, row.get("mix_source", {}))
		total_text = _fmt_int(counts_total)
		home_cells_text = _fmt_int(int(mix_info.get("home_cells", 0)))
		work_cells_text = _fmt_int(int(mix_info.get("work_cells", 0)))
		home_percent_text = _fmt_float(
			clampf(float(mix_info.get("home_share", 0.0)), 0.0, 1.0) * 100.0, 0
		) + "%"
		work_percent_text = _fmt_float(
			clampf(float(mix_info.get("work_share", 0.0)), 0.0, 1.0) * 100.0, 0
		) + "%"
		state_code = "available"
	var state_text := _t(
		"base.ui.zone_mix.export.state.%s" % state_code,
		state_code.capitalize()
	)
	var reason_text := ""
	if not reasons.is_empty():
		var parts: PackedStringArray = PackedStringArray()
		for reason in reasons:
			parts.append(str(reason))
		reason_text = " · ".join(parts)
	return [
		scope_text,
		id_text,
		name_text,
		cells[0],
		cells[1],
		cells[2],
		cells[3],
		total_text,
		percents[0],
		percents[1],
		percents[2],
		percents[3],
		home_cells_text,
		work_cells_text,
		home_percent_text,
		work_percent_text,
		state_text,
		reason_text,
	]


## All modeled rows: one city-wide row followed by every settlement in
## deterministic ascending id order (ties by name and payload index),
## independent of the selected scope, UI rows, and payload order. Rows absent
## from the model are never fabricated; partial or zero rows stay `—` with an
## explicit localized reason.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_entries():
		return rows
	rows.append(_export_row(_model.get("city", {}), true))
	for raw in _model.get("settlements", []):
		if raw is Dictionary:
			rows.append(_export_row(raw, false))
	return rows


func _summary_total_text() -> String:
	var city: Dictionary = _model.get("city", {})
	var counts: Dictionary = city.get("counts", {})
	if bool(counts.get("valid", false)):
		return _fmt_int(int(counts.get("total", 0)))
	return DASH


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
	var settlements: Array = _model.get("settlements", [])
	var summary_line := _t(
		"base.ui.zone_mix.export.summary",
		"{title} — {total} zoned cells · {settlements} settlements",
		{
			"title": _title.text,
			"total": _summary_total_text(),
			"settlements": _fmt_int(settlements.size()),
		}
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


## Record the full modeled zone mix as TSV in the clipboard (headless reports
## the unavailable clipboard instead of pretending it wrote). Empty, closed,
## and unavailable states refuse with explicit status and no text.
func copy_zone_mix() -> Dictionary:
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
			"base.ui.zone_mix.copied",
			"Copied {rows} zone mix rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.zone_mix.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} zone mix rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled zone mix as deterministic TSV. Writes through a
## `.tmp` sibling plus rename so a partial file never appears under the final
## name. Empty/closed/unavailable/oversized panels refuse before any filesystem
## write. `path` overrides `user://exports/zone_mix.tsv`.
func export_zone_mix(path: String = "") -> Dictionary:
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
			"base.ui.zone_mix.export_too_large",
			"Zone mix too large to export."
		)
		_set_status(large_msg)
		_announce(large_msg, "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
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
			"base.ui.zone_mix.export_failed",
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
		"base.ui.zone_mix.exported",
		"Exported {rows} zone mix rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	copy_zone_mix()


func _on_export_pressed() -> void:
	export_zone_mix()


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_STATUS_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)


func _announce(text: String, kind: String) -> void:
	var message := _clip(text, A11Y_LIVE_LIMIT)
	if _live != null:
		_live.accessibility_live = A11Y_LIVE_POLITE
		_live.text = message
		_live.accessibility_name = _clip(_t(
			"base.ui.zone_mix.a11y.live", "Zone mix announcements"),
			A11Y_NAME_LIMIT)
		_live.accessibility_description = _clip(message, A11Y_DESCRIPTION_LIMIT)
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", 12)
	Design.set_refresh_role(button, "panel_action", _render_action_button.bind(button))
	_render_action_button(button)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
	return button


func _render_action_button(button: Button) -> void:
	var normal := Design.box(
		Color(Design.surface_alt(), 0.72),
		Color(Design.border_strong(), 0.8),
		1, 4, Vector4(4, 4, 4, 4)
	)
	button.add_theme_stylebox_override("normal", normal)
	var hover := Design.box(
		Color(Design.surface_raised(), 0.85),
		Color(Design.accent(), 0.7),
		1, 4, Vector4(4, 4, 4, 4)
	)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _make_focus_ring())
	for item in ["font_color", "font_focus_color", "font_hover_color", "font_pressed_color"]:
		button.add_theme_color_override(item, Design.text())


func _parse_counts(source) -> Dictionary:
	return parse_zone_counts(source)


## Shared read-only count parser for the dashboard and standalone district
## overview. Non-negative integer counts only; `total` is recomputed from the
## four kinds so a malformed payload can never make percentages disagree.
static func parse_zone_counts(source) -> Dictionary:
	var counts: Dictionary = {}
	var total := 0
	for key in ZONE_ORDER:
		var value := 0
		if source is Dictionary:
			value = maxi(_int_or_zero(source.get(key, 0)), 0)
		counts[key] = value
		total += value
	counts["total"] = total
	return counts


## Deterministic integer percentages for the four kinds.
##
## Uses largest remainder (Hamilton) in stable `ZONE_ORDER`: each kind gets
## floor(count * 100 / total), then the leftover points go to the largest
## remainders, ties broken by `ZONE_ORDER`. For any positive total the four
## values sum to exactly 100; for total <= 0 every value is 0 (callers render
## a dash/empty state instead of a fabricated percentage).
static func largest_remainder_percentages(counts: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	var total := 0
	for key in ZONE_ORDER:
		var count := maxi(_int_or_zero(counts.get(key, 0)), 0)
		result[key] = 0
		total += count
	if total <= 0:
		return result
	var remainders: Dictionary = {}
	var assigned := 0
	for key in ZONE_ORDER:
		var scaled := maxi(_int_or_zero(counts.get(key, 0)), 0) * 100
		var base := scaled / total
		result[key] = base
		assigned += base
		remainders[key] = scaled % total
	var remaining := 100 - assigned
	while remaining > 0:
		var best := ""
		for key in ZONE_ORDER:
			if int(remainders[key]) <= 0:
				continue
			if best.is_empty() or int(remainders[key]) > int(remainders[best]):
				best = key
		if best.is_empty():
			break
		result[best] = int(result[best]) + 1
		remainders[best] = 0
		remaining -= 1
	return result


func _mix_from_counts(counts: Dictionary, source) -> Dictionary:
	var home_cells := int(counts.get("residential", 0))
	var work_cells := int(counts.get("commercial", 0)) + int(counts.get("industrial", 0))
	var home_share := 0.0
	var work_share := 0.0
	var denominator := home_cells + work_cells
	if denominator > 0:
		home_share = float(home_cells) / float(denominator)
		work_share = float(work_cells) / float(denominator)
	if source is Dictionary and int(source.get("total", 0)) == int(counts.get("total", 0)):
		if source.has("home_cells") or source.has("work_cells"):
			home_cells = maxi(_int_or_zero(source.get("home_cells", home_cells)), 0)
			work_cells = maxi(_int_or_zero(source.get("work_cells", work_cells)), 0)
		denominator = home_cells + work_cells
		if denominator > 0:
			var home_value = source.get("home_share", null)
			var work_value = source.get("work_share", null)
			if home_value is float and is_finite(float(home_value)):
				home_share = clampf(float(home_value), 0.0, 1.0)
			if work_value is float and is_finite(float(work_value)):
				work_share = clampf(float(work_value), 0.0, 1.0)
	return {
		"home_cells": home_cells,
		"work_cells": work_cells,
		"home_share": home_share,
		"work_share": work_share,
	}


static func _int_or_zero(value) -> int:
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(value)
	if value is String and value.is_valid_int():
		return int(value)
	return 0


func _fmt_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _fmt_float(value: float, decimals: int = 0) -> String:
	if _i18n != null:
		return _i18n.format_float(value, decimals)
	return ("%." + str(decimals) + "f") % value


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
