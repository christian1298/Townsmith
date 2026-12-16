extends VBoxContainer

## Read-only "Zone growth" section for the F1 city dashboard.
##
## Consumes one `zone_growth_readiness(seed)` payload from the bridge and only
## formats it: painted candidate total, ready/blocked counts, and the per-reason
## breakdown (no road, no demand, no water, no power). It never mutates a zone,
## road, utility, service, or save store, and every label is non-focusable so
## the existing Demand & capacity / Budget breakdown focus chain is unchanged.
##
## Layout is built once in `_init()`; `refresh()` rewrites text and
## accessibility properties only. Empty or failed payloads show `—` plus the
## localized empty message instead of fabricated zeroes.

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)

var _i18n
var _title: Label
var _summary: Label
var _reasons: Label
var _state: Dictionary = {}
var _empty := true


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 2)

	_title = Label.new()
	_title.name = "ZoneGrowthTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "ZoneGrowthSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	_summary.add_theme_color_override("font_color", TEXT_COLOR)
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_reasons = Label.new()
	_reasons.name = "ZoneGrowthReasons"
	_reasons.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reasons.add_theme_font_size_override("font_size", 12)
	_reasons.add_theme_color_override("font_color", DETAIL_COLOR)
	_reasons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reasons.focus_mode = Control.FOCUS_NONE
	add_child(_reasons)

	_refresh_titles()
	_apply_empty()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if _empty:
		_apply_empty()
	else:
		_apply_values()


## Rewrite the section from one `zone_growth_readiness(seed)` payload.
## Returns the normalized counts for callers and the smoke.
func refresh(data: Dictionary) -> Dictionary:
	_refresh_titles()
	var ok := bool(data.get("ok", false))
	var total := int(data.get("total", 0)) if ok else 0
	var ready := int(data.get("ready", 0)) if ok else 0
	var blocked := int(data.get("blocked", 0)) if ok else 0
	var raw_reasons = data.get("reasons", {})
	var reasons: Dictionary = raw_reasons if raw_reasons is Dictionary else {}
	_state = {
		"ok": ok,
		"total": total,
		"ready": ready,
		"blocked": blocked,
		"truncated": bool(data.get("truncated", false)),
		"no_road": int(reasons.get("no_road", 0)),
		"no_demand": int(reasons.get("no_demand", 0)),
		"no_water": int(reasons.get("no_water", 0)),
		"no_power": int(reasons.get("no_power", 0)),
	}
	_empty = (not ok) or total <= 0
	if _empty:
		_apply_empty()
	else:
		_apply_values()
	return {
		"ok": ok,
		"total": total,
		"ready": ready,
		"blocked": blocked,
		"empty": _empty,
	}


func _refresh_titles() -> void:
	_title.text = _t("base.ui.zone_growth.title", "Zone growth")
	var a11y_title := _t("base.ui.zone_growth.a11y.name", "Zone growth readiness")
	_title.accessibility_name = _clip(a11y_title, A11Y_NAME_LIMIT)


func _apply_empty() -> void:
	var empty_text := _t(
		"base.ui.zone_growth.empty",
		"No painted residential, commercial, or industrial cells."
	)
	_summary.text = "—"
	_reasons.text = empty_text
	_set_a11y(_summary, empty_text)
	_set_a11y(_reasons, empty_text)


func _apply_values() -> void:
	var values := {
		"total": _fmt_int(int(_state.get("total", 0))),
		"ready": _fmt_int(int(_state.get("ready", 0))),
		"blocked": _fmt_int(int(_state.get("blocked", 0))),
		"no_road": _fmt_int(int(_state.get("no_road", 0))),
		"no_demand": _fmt_int(int(_state.get("no_demand", 0))),
		"no_water": _fmt_int(int(_state.get("no_water", 0))),
		"no_power": _fmt_int(int(_state.get("no_power", 0))),
	}
	_summary.text = _t(
		"base.ui.zone_growth.summary",
		"{total} painted cells · {ready} ready · {blocked} blocked",
		{
			"total": values["total"],
			"ready": values["ready"],
			"blocked": values["blocked"],
		}
	)
	_reasons.text = _t(
		"base.ui.zone_growth.reasons",
		"No road {no_road} · No demand {no_demand} · No water {no_water} · No power {no_power}",
		{
			"no_road": values["no_road"],
			"no_demand": values["no_demand"],
			"no_water": values["no_water"],
			"no_power": values["no_power"],
		}
	)
	_set_a11y(_summary, _summary.text)
	_set_a11y(_reasons, _reasons.text)


func _set_a11y(label: Label, text: String) -> void:
	label.accessibility_name = _clip(text, A11Y_NAME_LIMIT)
	label.accessibility_description = _clip(text, A11Y_DESCRIPTION_LIMIT)


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n != null:
		var localized := str(_i18n.t(key, params))
		if not localized.is_empty() and not localized.begins_with("!"):
			return localized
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


func title_text() -> String:
	return _title.text


func summary_text() -> String:
	return _summary.text


func reasons_text() -> String:
	return _reasons.text


func is_empty_state() -> bool:
	return _empty


func state() -> Dictionary:
	return _state.duplicate()


func a11y_names() -> Dictionary:
	return {
		"title": _title.accessibility_name,
		"summary": _summary.accessibility_name,
		"reasons": _reasons.accessibility_name,
	}


func a11y_descriptions() -> Dictionary:
	return {
		"title": _title.accessibility_description,
		"summary": _summary.accessibility_description,
		"reasons": _reasons.accessibility_description,
	}


func focusable_control_count() -> int:
	var count := 0
	if focus_mode != Control.FOCUS_NONE:
		count += 1
	for child in get_children():
		if child is Control:
			var node: Control = child
			if node.focus_mode != Control.FOCUS_NONE:
				count += 1
			if node.get_child_count() > 0:
				for grandchild in node.get_children():
					if grandchild is Control and (grandchild as Control).focus_mode != Control.FOCUS_NONE:
						count += 1
	return count
