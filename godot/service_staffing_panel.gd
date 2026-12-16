extends VBoxContainer

## Read-only "Service staffing" section for the F1 city dashboard.
##
## Consumes one `service_staffing_state(seed)` payload from the bridge and only
## formats it: per-kind required/assigned staff, staffing status, service
## supply and uncovered buildings, plus one indented line per site in stable
## kind/placement-id order. The four kind rows reuse the shared gold focus
## ring and can be stepped with the keyboard or D-pad; Accept is read-only.
##
## A closed service store or missing workers state renders `—` with a localized
## reason instead of fabricated zeroes. Layout is built once in `_init()`;
## `refresh()` only rewrites text and accessibility properties.

const UiMotion = preload("res://ui_motion.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const DASH := "—"
const KIND_ORDER: Array[String] = ["school", "clinic", "fire", "police"]
const REVEAL_SECONDS := 0.10
const MAX_SITE_LINES_PER_KIND := 16

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const STAFFED_COLOR := Color(0.58, 0.82, 0.62)
const SHORT_COLOR := Color(0.96, 0.78, 0.45)
const EMPTY_COLOR := Color(0.95, 0.52, 0.46)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

var _i18n
var _title: Label
var _summary: Label
var _reason: Label
var _rows: Array[Button] = []
var _details: Array[Label] = []
var _row_by_kind: Dictionary = {}
var _detail_by_kind: Dictionary = {}
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _state: Dictionary = {}
var _last_reveal_instant := true
var _reveal_tween = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "ServiceStaffingTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "ServiceStaffingSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	_summary.add_theme_color_override("font_color", TEXT_COLOR)
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_reason = Label.new()
	_reason.name = "ServiceStaffingReason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reason.add_theme_font_size_override("font_size", 12)
	_reason.add_theme_color_override("font_color", DETAIL_COLOR)
	_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reason.focus_mode = Control.FOCUS_NONE
	add_child(_reason)

	for kind in KIND_ORDER:
		var row := VBoxContainer.new()
		row.name = "%sSection" % kind.capitalize()
		row.add_theme_constant_override("separation", 0)
		add_child(row)

		var button := Button.new()
		button.name = "%sRow" % kind.capitalize()
		button.focus_mode = Control.FOCUS_ALL
		button.flat = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.custom_minimum_size = Vector2(0.0, 22.0)
		button.add_theme_font_size_override("font_size", 13)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("focus", _make_focus_ring())
		button.set_meta("service_staffing_kind", kind)
		button.pressed.connect(_on_row_pressed.bind(kind))
		row.add_child(button)

		var detail := Label.new()
		detail.name = "%sSites" % kind.capitalize()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", 11)
		detail.add_theme_color_override("font_color", DETAIL_COLOR)
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		row.add_child(detail)

		_rows.append(button)
		_details.append(detail)
		_row_by_kind[kind] = button
		_detail_by_kind[kind] = detail
		_a11y_names[kind] = ""
		_a11y_descriptions[kind] = ""

	_refresh_titles()
	_render_state(_empty_state())


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if _state.is_empty():
		_render_state(_empty_state())
	else:
		_render_state(_state)


## Rewrite the section from one `service_staffing_state(seed)` payload.
func refresh(data: Dictionary) -> Dictionary:
	_refresh_titles()
	var state := _normalize(data)
	_render_state(state)
	return _state.duplicate(true)


func reveal() -> void:
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0


func last_reveal_instant() -> bool:
	return _last_reveal_instant


func title_text() -> String:
	return _title.text


func summary_text() -> String:
	return _summary.text


func reason_text() -> String:
	return _reason.text


func row_text(kind: String) -> String:
	var button = _row_by_kind.get(kind, null)
	return str(button.text) if button != null else ""


func row_detail_text(kind: String) -> String:
	var detail = _detail_by_kind.get(kind, null)
	return str(detail.text) if detail != null else ""


func row_a11y_name(kind: String) -> String:
	return str(_a11y_names.get(kind, ""))


func row_a11y_description(kind: String) -> String:
	return str(_a11y_descriptions.get(kind, ""))


func a11y_names() -> Dictionary:
	return {
		"title": _title.accessibility_name,
		"summary": _summary.accessibility_name,
		"reason": _reason.accessibility_name,
		"school": _a11y_names.get("school", ""),
		"clinic": _a11y_names.get("clinic", ""),
		"fire": _a11y_names.get("fire", ""),
		"police": _a11y_names.get("police", ""),
	}


func a11y_descriptions() -> Dictionary:
	return {
		"title": _title.accessibility_description,
		"summary": _summary.accessibility_description,
		"reason": _reason.accessibility_description,
		"school": _a11y_descriptions.get("school", ""),
		"clinic": _a11y_descriptions.get("clinic", ""),
		"fire": _a11y_descriptions.get("fire", ""),
		"police": _a11y_descriptions.get("police", ""),
	}


func state() -> Dictionary:
	return _state.duplicate(true)


func is_available() -> bool:
	return bool(_state.get("available", false))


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


func handle_pad(action: String) -> bool:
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


func _empty_state() -> Dictionary:
	return {
		"ok": false,
		"open": false,
		"available": false,
		"workers_available": false,
		"reason": "no_service_store",
		"counts": {},
		"kinds": {},
		"sites": {},
	}


func _normalize(data: Dictionary) -> Dictionary:
	var ok := bool(data.get("ok", false))
	var open := ok and bool(data.get("open", false))
	var available := ok and bool(data.get("available", false))
	var workers_available := ok and bool(data.get("workers_available", false))
	var reason := str(data.get("reason", ""))
	if not ok and reason.is_empty():
		reason = str(data.get("error_code", data.get("code", "unavailable")))
	var counts_source = data.get("counts", {})
	var counts: Dictionary = {}
	if counts_source is Dictionary:
		for key in ["sites", "operational", "incomplete", "required_staff", "assigned_staff",
				"staffed_kinds", "short_kinds", "empty_kinds", "uncovered_buildings"]:
			counts[key] = _int_or_zero(counts_source.get(key, 0))
		var shortage = counts_source.get("shortage_kinds", [])
		counts["shortage_kinds"] = shortage.duplicate() if shortage is Array else []
	var kinds: Dictionary = {}
	var raw_kinds = data.get("kinds", [])
	if raw_kinds is Array:
		for item in raw_kinds:
			if not (item is Dictionary):
				continue
			var kind := str(item.get("kind", ""))
			if not KIND_ORDER.has(kind):
				continue
			kinds[kind] = _normalize_kind(item)
	var sites: Dictionary = {}
	for kind in KIND_ORDER:
		sites[kind] = []
	var raw_sites = data.get("sites", [])
	if raw_sites is Array:
		for item in raw_sites:
			if not (item is Dictionary):
				continue
			var site_kind := str(item.get("kind", ""))
			if not KIND_ORDER.has(site_kind):
				continue
			(sites[site_kind] as Array).append(item.duplicate(true))
	return {
		"ok": ok,
		"open": open,
		"available": available,
		"workers_available": workers_available,
		"reason": reason,
		"counts": counts,
		"kinds": kinds,
		"sites": sites,
	}


func _normalize_kind(item: Dictionary) -> Dictionary:
	return {
		"kind": str(item.get("kind", "")),
		"available": bool(item.get("available", false)),
		"sites": _int_or_zero(item.get("sites", 0)),
		"operational": _int_or_zero(item.get("operational", 0)),
		"incomplete": _int_or_zero(item.get("incomplete", 0)),
		"required_staff": _int_or_zero(item.get("required_staff", 0)),
		"assigned_staff": _int_or_zero(item.get("assigned_staff", 0)),
		"ratio": _float_or_zero(item.get("ratio", 0.0)),
		"status": str(item.get("status", "unavailable")),
		"reason": str(item.get("reason", "")),
		"supply": _float_or_zero(item.get("supply", 0.0)),
		"coverage": _float_or_zero(item.get("coverage", 0.0)),
		"demand": _float_or_zero(item.get("demand", 0.0)),
		"capacity": _float_or_zero(item.get("capacity", 0.0)),
		"covered_buildings": _int_or_zero(item.get("covered_buildings", 0)),
		"uncovered_buildings": _int_or_zero(item.get("uncovered_buildings", 0)),
	}


func _render_state(state: Dictionary) -> void:
	_title.text = _t("base.ui.service_staffing.title", "Service staffing")
	_title.accessibility_name = _clip(
		_t("base.ui.service_staffing.a11y.title", "Civic service staffing"),
		A11Y_NAME_LIMIT
	)
	_title.accessibility_description = _clip(_title.text, A11Y_DESCRIPTION_LIMIT)

	var available := bool(state.get("available", false))
	var reason_code := str(state.get("reason", ""))
	if not available:
		var reason_text := _reason_label_text(reason_code)
		_summary.text = _t(
			"base.ui.service_staffing.summary_unavailable",
			"Service staffing unavailable"
		)
		_summary.accessibility_name = _clip(_summary.text, A11Y_NAME_LIMIT)
		_summary.accessibility_description = _clip(_summary.text, A11Y_DESCRIPTION_LIMIT)
		_reason.text = reason_text
		_reason.accessibility_name = _clip(
			_t("base.ui.service_staffing.a11y.unavailable", "Service staffing unavailable: {reason}", {
				"reason": reason_text,
			}),
			A11Y_NAME_LIMIT
		)
		_reason.accessibility_description = _clip(_reason.text, A11Y_DESCRIPTION_LIMIT)
		for kind in KIND_ORDER:
			var name := _kind_label(kind)
			var status_label := _status_label("unavailable")
			var header := _t("base.ui.service_staffing.row_unavailable", "{name}: — · {reason}", {
				"name": name,
				"reason": reason_text,
			})
			var row_name := _t(
				"base.ui.service_staffing.a11y.row_unavailable",
				"{name}: not available, {reason}",
				{"name": name, "reason": reason_text}
			)
			_set_row(kind, header, reason_text, "unavailable", row_name, reason_text, reason_code)
		_state = state
		return

	var counts: Dictionary = state.get("counts", {})
	var sites: Dictionary = state.get("sites", {})
	var kinds: Dictionary = state.get("kinds", {})
	var operational := _fmt_int(int(counts.get("operational", 0)))
	var incomplete := _fmt_int(int(counts.get("incomplete", 0)))
	var short_count := _fmt_int(int(counts.get("short_kinds", 0)))
	var empty_count := _fmt_int(int(counts.get("empty_kinds", 0)))
	_summary.text = _t(
		"base.ui.service_staffing.summary",
		"{operational} operational · {incomplete} building · {short} short · {empty} empty",
		{
			"operational": operational,
			"incomplete": incomplete,
			"short": short_count,
			"empty": empty_count,
		}
	)
	_summary.accessibility_name = _clip(
		_t(
			"base.ui.service_staffing.a11y.summary",
			"Civic service staffing: {operational} operational, {incomplete} building, {short} short, {empty} empty",
			{
				"operational": operational,
				"incomplete": incomplete,
				"short": short_count,
				"empty": empty_count,
			}
		),
		A11Y_NAME_LIMIT
	)
	_summary.accessibility_description = _clip(_summary.text, A11Y_DESCRIPTION_LIMIT)

	var total_sites := int(counts.get("sites", 0))
	if total_sites == 0:
		_reason.text = _reason_label_text("no_sites")
	else:
		_reason.text = ""
	var reason_a11y := _reason.text
	if reason_a11y.is_empty():
		reason_a11y = _t("base.ui.service_staffing.a11y.title", "Civic service staffing")
	_reason.accessibility_name = _clip(reason_a11y, A11Y_NAME_LIMIT)
	_reason.accessibility_description = _clip(reason_a11y, A11Y_DESCRIPTION_LIMIT)

	for kind in KIND_ORDER:
		var row: Dictionary = kinds.get(kind, _normalize_kind({"kind": kind}))
		var kind_sites: Array = sites.get(kind, [])
		var name := _kind_label(kind)
		var status := str(row.get("status", "unavailable"))
		var site_count := int(row.get("sites", 0))
		var operational_count := int(row.get("operational", 0))
		var incomplete_count := int(row.get("incomplete", 0))
		var required := _fmt_int(int(row.get("required_staff", 0)))
		var assigned := _fmt_int(int(row.get("assigned_staff", 0)))
		var supply := _fmt_float(clampf(float(row.get("supply", 0.0)), 0.0, 1.0) * 100.0, 0)
		var uncovered := _fmt_int(int(row.get("uncovered_buildings", 0)))
		var shown_status := status
		if site_count == 0:
			shown_status = "none"
		var status_label := _status_label(shown_status)
		var header := ""
		var row_name := ""
		var row_reason := str(row.get("reason", ""))
		if site_count == 0:
			header = _t("base.ui.service_staffing.row_none", "{name}: {status}", {
				"name": name,
				"status": status_label,
			})
			row_name = _t("base.ui.service_staffing.a11y.row_none", "{name}: no sites", {
				"name": name,
			})
		elif operational_count == 0 and incomplete_count > 0:
			header = _t(
				"base.ui.service_staffing.row_building",
				"{name}: {status} · {incomplete} building",
				{
					"name": name,
					"status": status_label,
					"incomplete": _fmt_int(incomplete_count),
				}
			)
			row_name = _t(
				"base.ui.service_staffing.a11y.row_building",
				"{name}: {status}, {incomplete} building",
				{
					"name": name,
					"status": status_label,
					"incomplete": _fmt_int(incomplete_count),
				}
			)
		else:
			header = _t(
				"base.ui.service_staffing.row",
				"{name}: {status} · {assigned}/{required} staff · supply {supply}% · uncovered {uncovered}",
				{
					"name": name,
					"status": status_label,
					"assigned": assigned,
					"required": required,
					"supply": supply,
					"uncovered": uncovered,
				}
			)
			row_name = _t(
				"base.ui.service_staffing.a11y.row",
				"{name}: {status}, {assigned} of {required} staff, supply {supply} percent",
				{
					"name": name,
					"status": status_label,
					"assigned": assigned,
					"required": required,
					"supply": supply,
				}
			)
		var detail := _site_lines(kind, kind_sites, bool(state.get("workers_available", false)))
		_set_row(kind, header, detail, shown_status, row_name, detail if not detail.is_empty() else header, row_reason)
	_state = state


func _set_row(
	kind: String,
	header: String,
	detail: String,
	status: String,
	a11y_name: String,
	a11y_description: String,
	reason: String = ""
) -> void:
	var button: Button = _row_by_kind[kind]
	var label: Label = _detail_by_kind[kind]
	button.text = header
	label.text = detail
	label.visible = not detail.is_empty()
	var color := DETAIL_COLOR
	match status:
		"staffed":
			color = STAFFED_COLOR
		"short":
			color = SHORT_COLOR
		"empty":
			color = EMPTY_COLOR
		"incomplete":
			color = SHORT_COLOR
		_:
			color = DETAIL_COLOR
	button.add_theme_color_override("font_color", color)
	_a11y_names[kind] = _clip(a11y_name, A11Y_NAME_LIMIT)
	var description := a11y_description
	if not reason.is_empty() and status != "staffed" and status != "unavailable":
		description = _reason_label_text(reason) + " · " + description
	_a11y_descriptions[kind] = _clip(description, A11Y_DESCRIPTION_LIMIT)
	button.accessibility_name = _a11y_names[kind]
	button.accessibility_description = _a11y_descriptions[kind]


func _site_lines(kind: String, sites: Array, workers_available: bool) -> String:
	if sites.is_empty():
		return ""
	var lines: Array[String] = []
	var limit := mini(sites.size(), MAX_SITE_LINES_PER_KIND)
	for index in limit:
		var site: Dictionary = sites[index]
		var name := _kind_label(kind)
		var site_id := _fmt_int(_int_or_zero(site.get("placement_id", 0)))
		var tier := _tier_label(str(site.get("tier", "basic")))
		var status := str(site.get("status", "unavailable"))
		var status_label := _status_label(status)
		var required := _fmt_int(_int_or_zero(site.get("required_staff", 0)))
		var assigned := _fmt_int(_int_or_zero(site.get("assigned_staff", 0)))
		var line := ""
		if not bool(site.get("operational", true)):
			var days := _fmt_float(_float_or_zero(site.get("build_days_remaining", 0.0)), 1)
			line = _t(
				"base.ui.service_staffing.site_building",
				"{name} #{id} · {tier} · building {days} d",
				{"name": name, "id": site_id, "tier": tier, "days": days}
			)
		elif not workers_available or status == "unavailable":
			var reason_text := _reason_label_text(str(site.get("reason", "unavailable")))
			line = _t(
				"base.ui.service_staffing.site_unavailable",
				"{name} #{id} · {tier} · — · {reason}",
				{"name": name, "id": site_id, "tier": tier, "reason": reason_text}
			)
		else:
			line = _t(
				"base.ui.service_staffing.site",
				"{name} #{id} · {tier} · {assigned}/{required} staff · {status}",
				{
					"name": name,
					"id": site_id,
					"tier": tier,
					"assigned": assigned,
					"required": required,
					"status": status_label,
				}
			)
		lines.append(line)
	if sites.size() > limit:
		lines.append(_t("base.ui.service_staffing.more", "+{count} more sites", {
			"count": _fmt_int(sites.size() - limit),
		}))
	return "\n".join(lines)


func _reason_label_text(code: String) -> String:
	if code.is_empty():
		return DASH
	return _t(
		"base.ui.service_staffing.reason.%s" % code,
		_missing_reason_fallback(code)
	)


func _missing_reason_fallback(code: String) -> String:
	match code:
		"no_service_store":
			return "No civic service store is open."
		"no_workers_state":
			return "No household workers state is available."
		"no_sites":
			return "No civic service sites yet."
		"site_building":
			return "Site is still under construction."
		"understaffed":
			return "Below required staffing."
		"no_workers":
			return "No workers assigned."
		_:
			return code


func _kind_label(kind: String) -> String:
	return _t("base.ui.service_staffing.kind.%s" % kind, kind.capitalize())


func _tier_label(tier: String) -> String:
	return _t("base.ui.service_staffing.tier.%s" % tier, tier.capitalize())


func _status_label(status: String) -> String:
	return _t("base.ui.service_staffing.status.%s" % status, status.capitalize())


func _refresh_titles() -> void:
	_title.text = _t("base.ui.service_staffing.title", "Service staffing")
	_title.accessibility_name = _clip(
		_t("base.ui.service_staffing.a11y.title", "Civic service staffing"),
		A11Y_NAME_LIMIT
	)


func _on_row_pressed(kind: String) -> void:
	var button = _row_by_kind.get(kind, null)
	if button != null:
		button.grab_focus()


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


func _int_or_zero(value) -> int:
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(value)
	if value is String and value.is_valid_int():
		return int(value)
	return 0


func _float_or_zero(value) -> float:
	if value is float and is_finite(value):
		return value
	if value is int:
		return float(value)
	if value is String and value.is_valid_float():
		return float(value)
	return 0.0


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _fmt_float(value: float, decimals: int = 0) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return ("%." + str(decimals) + "f") % value


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n != null and _i18n.has_method("t"):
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
