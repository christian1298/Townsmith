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
## X or pad Y dismisses the focused warning for this session/city only. The
## suppression key is the stable advisor code + severity + resolved target
## identity (`kind` plus placement id / budget row / overlay / panel), never
## display text or a localized row index. The key is removed as soon as the
## current report no longer contains it, so a cleared warning can re-trigger
## and appear again. No suppression is persisted, and New City/load calls
## `reset_dismissals()`.

signal action_requested(target: Dictionary)
signal dismissed(key: String, index: int, remaining: int)

const MAX_ADVISOR_MESSAGES := 12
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
var _rows: Array[Button] = []
var _infos: Array[Dictionary] = []
var _visible_count := 0
var _live: Label
var _refresh_serial := 0
var _scan_cache: Dictionary = {}
var _dismissed_keys: Dictionary = {}
var _last_messages: Array = []
var _last_context: Dictionary = {}
var _hidden_count := 0
var _last_dismissal: Dictionary = {}


func _init() -> void:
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
		var button := Button.new()
		button.name = "AdvisorAction%d" % (index + 1)
		button.focus_mode = Control.FOCUS_ALL
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.clip_text = true
		button.mouse_filter = Control.MOUSE_FILTER_STOP
		button.custom_minimum_size = Vector2(0.0, 26.0)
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
		add_child(button)
		_rows.append(button)
		_infos.append({})

	_live = Label.new()
	_live.name = "AdvisorActionsA11y"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = 1
	add_child(_live)

	_refresh_labels()


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_labels()
	if _visible_count > 0:
		_refresh_live_region()


func _refresh_labels() -> void:
	var title: String = _t("base.ui.advisor.title", "Advisor actions")
	_title.text = title
	_title.accessibility_name = _clip(title, A11Y_NAME_LIMIT)
	_title.accessibility_description = _clip(
		_t(
			"base.ui.advisor.a11y.description",
			"Context actions for current advice. Arrows move, Enter activates, X dismisses, Esc closes."
		),
		A11Y_DESCRIPTION_LIMIT
	)
	var hint: String = _t(
		"base.ui.advisor.hint",
		"Up/Down move · Enter/A activates · X/Y dismisses · Esc/B closes"
	)
	_hint.text = hint
	_hint.accessibility_name = _clip(hint, A11Y_NAME_LIMIT)
	_hint.accessibility_description = _clip(hint, A11Y_DESCRIPTION_LIMIT)
	accessibility_name = _clip(title, A11Y_NAME_LIMIT)
	accessibility_description = _title.accessibility_description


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
	_hidden_count = 0
	_visible_count = 0
	var dismiss_label: String = _t("base.ui.advisor.dismiss", "X dismiss")
	var dismiss_a11y: String = _t(
		"base.ui.advisor.a11y.dismiss",
		"Press X or pad Y to dismiss this warning."
	)
	for candidate in candidates:
		if _dismissed_keys.has(str(candidate.get("key", ""))):
			_hidden_count += 1
			continue
		if _visible_count >= MAX_ADVISOR_MESSAGES:
			break
		var index := _visible_count
		var button: Button = _rows[index]
		var code := str(candidate.get("code", ""))
		var severity := str(candidate.get("severity", "info"))
		var title := str(candidate.get("title", ""))
		var detail := str(candidate.get("detail", ""))
		var resolved: Dictionary = candidate.get("resolved", {})
		var action_label: String = NOT_AVAILABLE
		if bool(resolved.get("enabled", false)):
			action_label = _t(str(resolved.get("action_key", "")), str(resolved.get("action_fallback", "")))
		var row_text: String = "%s · %s · %s" % [title, action_label, dismiss_label]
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
			"%s %s %s" % [detail, action_desc, dismiss_a11y],
			A11Y_DESCRIPTION_LIMIT
		)
		button.accessibility_name = a11y_name
		button.accessibility_description = a11y_desc
		_infos[index] = {
			"index": index,
			"key": str(candidate.get("key", "")),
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
			"a11y_name": a11y_name,
			"a11y_description": a11y_desc,
		}
		_visible_count += 1
	for index in range(_visible_count, MAX_ADVISOR_MESSAGES):
		var button: Button = _rows[index]
		button.visible = false
		button.text = ""
		button.accessibility_name = ""
		button.accessibility_description = ""
		_infos[index] = {}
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
		"last_dismissal": _last_dismissal.duplicate(true),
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


func dismiss_hint() -> String:
	return _t("base.ui.advisor.dismiss", "X dismiss")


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


func has_row_focus() -> bool:
	for index in _visible_count:
		if _rows[index].has_focus():
			return true
	return false


func focused_index() -> int:
	for index in _visible_count:
		if _rows[index].has_focus():
			return index
	return -1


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


## Pad actions the section owns while one of its rows has focus. Cancel falls
## through so B closes the dashboard like the other dashboard sections.
func handle_pad(action: String) -> bool:
	match action:
		"ui_up":
			move_focus(-1)
			return true
		"ui_down":
			move_focus(1)
			return true
		"ui_accept":
			if not has_row_focus():
				return false
			activate_focused()
			return true
	return false


func handle_accept() -> bool:
	if not has_row_focus():
		return false
	activate_focused()
	return true


## Activate the focused row. A disabled row is a strict no-op. Returns true
## only when an enabled action was emitted.
func activate_focused() -> bool:
	var index := focused_index()
	if index < 0:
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
	var had_focus := _rows[index].has_focus()
	_dismissed_keys[key] = true
	_last_dismissal = {
		"ok": true,
		"key": key,
		"code": code,
		"title": title,
		"index": index,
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


## Drop every session suppression and re-show rows from the last report.
## Called on New City/load; no save, profile, or bridge state is touched.
func reset_dismissals() -> void:
	_dismissed_keys.clear()
	_last_dismissal = {}
	if _last_messages.is_empty():
		_hidden_count = 0
		_refresh_live_region()
		return
	var had_focus := has_row_focus()
	var focus_index := focused_index()
	refresh(_last_messages, _last_context)
	if had_focus and _visible_count > 0:
		_rows[clampi(focus_index, 0, _visible_count - 1)].grab_focus()


func _release_focus() -> void:
	for row in _rows:
		if row.has_focus():
			row.release_focus()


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
	}
	for index in _visible_count:
		entries["row_%d" % index] = {
			"name": row_a11y_name(index),
			"description": row_a11y_description(index),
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
		summary = _t("base.ui.dashboard.body.no_advice", "No advice available.")
	else:
		var first: Dictionary = _infos[0]
		summary = _t("base.ui.advisor.a11y.summary", "{count} active advice · {first}", {
			"count": _i18n.format_int(_visible_count) if _i18n != null else str(_visible_count),
			"first": str(first.get("title", "")),
		})
	_live.text = _clip(summary, A11Y_LIVE_LIMIT)
	_live.accessibility_name = _clip(
		_t("base.ui.advisor.a11y.title", "Advisor actions"),
		A11Y_NAME_LIMIT
	)
	_live.accessibility_description = _live.text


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
