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

const UiMotion = preload("res://ui_motion.gd")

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

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const GOOD_COLOR := Color(0.62, 0.86, 0.66)
const NEUTRAL_COLOR := Color(0.82, 0.86, 0.92)
const WARN_COLOR := Color(0.94, 0.78, 0.58)
const BAD_COLOR := Color(0.96, 0.55, 0.52)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

var _i18n
var _title: Label
var _overall: Label
var _counts: Label
var _top_driver: Label
var _empty: Label
var _hint: Label
var _live: Label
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


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = _make_label("HappinessBreakdownTitle", 15, TEXT_COLOR)
	add_child(_title)

	_overall = _make_label("HappinessOverall", 14, TEXT_COLOR)
	add_child(_overall)

	_counts = _make_label("HappinessCounts", 12, DETAIL_COLOR)
	add_child(_counts)

	_top_driver = _make_label("HappinessTopDriver", 12, TEXT_COLOR)
	_top_driver.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_top_driver)

	_empty = _make_label("HappinessEmpty", 12, DETAIL_COLOR)
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.visible = false
	add_child(_empty)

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
		button.add_theme_font_size_override("font_size", 12)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("focus", _make_focus_ring())
		button.set_meta("happiness_factor_id", key)
		button.pressed.connect(_on_row_pressed.bind(key))
		block.add_child(button)

		var detail := Label.new()
		detail.name = "%sDetail" % _pascal(key)
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", 11)
		detail.add_theme_color_override("font_color", DETAIL_COLOR)
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		detail.visible = false
		block.add_child(detail)

		add_child(block)
		_rows.append(button)
		_row_blocks[key] = {"block": block, "button": button, "detail": detail}
		_expanded[key] = false
		_a11y_names[key] = ""
		_a11y_descriptions[key] = ""

	_hint = _make_label("HappinessHint", 11, DETAIL_COLOR)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_hint)

	# Zero-alpha 1x1 polite live region for expansion and state changes.
	_live = Label.new()
	_live.name = "HappinessLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	_refresh_titles()


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if not _state.is_empty():
		_render_state()


## Rewrite the section from one `happiness_breakdown(seed)` payload. Returns
## the normalized state for callers and the smoke.
func refresh(data: Dictionary) -> Dictionary:
	_refresh_titles()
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
				"exact": false,
				"label_key": "base.ui.happiness.factor.%s" % key,
				"label": key.capitalize().replace("_", " "),
				"unit": "",
				"value": null,
				"weight": 0.0,
				"contribution": null,
				"status": "unavailable",
				"available": false,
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
	}
	_render_state()
	_announce_state_if_changed()
	_has_rendered = true
	return _state.duplicate(true)


func reveal() -> void:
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


# --- rendering -------------------------------------------------------------

func _refresh_titles() -> void:
	_title.text = _t("base.ui.happiness.title", "Happiness breakdown")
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
	if _state.is_empty():
		_counts.text = ""
		_empty.text = ""
		_empty.visible = false


func _render_state() -> void:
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

	for key in FACTOR_IDS:
		_refresh_row(key)
	_refresh_hint()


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
	var marker := "▾" if expanded else "▸"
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
		button.add_theme_color_override("font_color", _status_color(status))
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
		button.add_theme_color_override("font_color", DETAIL_COLOR)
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
	return {
		"id": str(item.get("id", "")),
		"group": str(item.get("group", "")),
		"exact": bool(item.get("exact", false)),
		"label_key": str(item.get("label_key", "")),
		"label": str(item.get("label", "")),
		"unit": str(item.get("unit", "")),
		"value": _number_or_null(item.get("value", null)),
		"weight": float(item.get("weight", 0.0)) if _number_or_null(item.get("weight", null)) != null else 0.0,
		"contribution": _number_or_null(item.get("contribution", null)),
		"status": str(item.get("status", "unavailable")) if available else "unavailable",
		"available": available,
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


func _status_color(status: String) -> Color:
	match status:
		"good":
			return GOOD_COLOR
		"warn":
			return WARN_COLOR
		"bad":
			return BAD_COLOR
		"neutral":
			return NEUTRAL_COLOR
		_:
			return DETAIL_COLOR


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


func _make_label(node_name: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.name = node_name
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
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


func _make_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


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
