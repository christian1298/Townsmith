extends Control

## Headless contract for the F1 Demand & capacity Sort control
## (docs/57 §5.12).
##
## Covers exact Default row order/export bytes, localized Name ascending with
## natural numeric comparison and canonical-key ties, attention-first Status
## ranks, primary-value descending with unavailable rows last, deterministic
## ties, displayed rows/a11y/Copy/Export agreement, focus survival across
## reorders, pad/keyboard cycling, EN/DE/pseudo bounded a11y, open/closed reset,
## and presentation-only (no model mutation) determinism.
##
## Prints exactly:
##   DEMAND_SORT status=ok checks=<n> default=1 name=1 status=1 value=1 tie=1 export=1 focus=1 pad=1 i18n=1 readonly=1

const WorldI18n = preload("res://world_i18n.gd")
const DemandPanel = preload("res://demand_panel.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const CANONICAL := [
	"housing", "jobs", "utilities", "education", "health", "safety",
	"waste_fill", "waste_hygiene", "waste_blocked", "tourism", "hints",
]
const NAME_EN := [
	"waste_blocked", "hints", "education", "health", "housing",
	"waste_hygiene", "jobs", "safety", "tourism", "utilities", "waste_fill",
]
const STATUS_EN := [
	"housing", "health", "waste_fill", "hints", "tourism", "safety",
	"jobs", "utilities", "education", "waste_hygiene", "waste_blocked",
]
const VALUE_EN := [
	"utilities", "housing", "jobs", "waste_hygiene", "education",
	"waste_fill", "tourism", "hints", "health", "safety", "waste_blocked",
]
const SECTION_OF := {
	"housing": "Housing",
	"jobs": "Jobs",
	"utilities": "Utilities",
	"education": "Education",
	"health": "Health",
	"safety": "Safety",
	"waste_fill": "Waste",
	"waste_hygiene": "Waste",
	"waste_blocked": "Waste",
	"tourism": "Tourism",
	"hints": "Demand hints",
}
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _panel


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _city() -> Dictionary:
	return {
		"ok": true, "population": 120, "housing_capacity": 100,
		"jobs": 100, "employed": 100, "unemployed": 0,
		"school_covered": 40.0, "school_capacity": 60.0,
		"qualified_share": 0.75,
	}


func _utilities() -> Dictionary:
	return {
		"ok": true, "open": true,
		"water_demand": 300.0, "water_capacity": 300.0,
		"water_served": 300.0,
		"power_demand": 45.0, "power_capacity": 300.0,
		"power_served": 45.0,
	}


func _health() -> Dictionary:
	return {
		"ok": true, "open": true, "sick": 2.0, "sick_share": 0.05,
		"health": 0.9, "absent_workers": 1,
	}


func _crime() -> Dictionary:
	return {
		"ok": true, "open": true, "rate": 0.02, "safety": 0.95,
		"tax_penalty": 0.98,
	}


func _waste() -> Dictionary:
	return {
		"ok": true, "open": true, "landfill_fill_percent": 40.0,
		"landfill_fill": 40.0, "landfill_capacity": 100.0,
		"hygiene_average": 0.9, "blocked_sites": 0,
		"landfill_sites": 1, "recycling_sites": 0, "site_count": 1,
		"homes": 50, "low_hygiene_homes": 0,
	}


func _tourism() -> Dictionary:
	return {
		"ok": true, "open": true, "attractions": 2,
		"visitors": 30.0, "overnight": 12.0, "capacity": 20.0,
		"spend_per_day": 500.0,
	}


func _hints() -> Dictionary:
	return {
		"ok": true, "enabled": true, "available": true,
		"housing_gap": 20, "jobs_gap": 0, "housing_over": 0, "jobs_over": 0,
		"housing_cells": 12, "jobs_cells": 0, "largest": "housing",
		"state": "ok",
	}


## Feed every modeled source and refresh the panel in one deterministic step.
func _feed(i18n) -> void:
	_panel.configure(i18n)
	_panel.set_waste_state(_waste())
	_panel.set_hints_state(_hints())
	_panel.set_tourism_state(_tourism())
	_panel.refresh(
		_city(), _utilities(), _health(), _crime(), _tourism())


func _rows_match_order() -> bool:
	if _panel.rows().size() != _panel.display_order().size():
		return false
	for index in _panel.display_order().size():
		var key: String = _panel.row_key(index)
		if _panel.rows()[index] != _panel._row_headers.get(key):
			return false
	return true


func _section_sequence(rows: Array) -> Array:
	var out: Array = []
	for raw in rows:
		var section := str((raw as Array)[0])
		if not out.has(section):
			out.append(section)
	return out


func _expected_sections(order: Array) -> Array:
	var out: Array = []
	for key in order:
		var section := str(SECTION_OF.get(str(key), ""))
		if not section.is_empty() and not out.has(section):
			out.append(section)
	return out


func _rows_multiset(rows: Array) -> Array:
	var out: Array = []
	for row in rows:
		out.append(JSON.stringify(row))
	out.sort()
	return out


func _row_snapshot() -> Dictionary:
	var out: Dictionary = {}
	for key in CANONICAL:
		var text: String = _panel.hints_text() if key == "hints" \
			else _panel.row_text(key)
		out[key] = text + "|" + _panel.row_detail_text(key)
	return out


func _run() -> void:
	var default_ok := true
	var name_ok := true
	var status_ok := true
	var value_ok := true
	var tie_ok := true
	var export_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = WorldI18n.new("en")
	var host := Control.new()
	host.name = "DemandSortHost"
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(host)
	_panel = DemandPanel.new()
	_panel.name = "DemandSortPanel"
	_panel.size = Vector2(520.0, 900.0)
	host.add_child(_panel)
	await get_tree().process_frame

	# No model yet: the sort action is absent/disabled and refuses.
	default_ok = _check(not _panel.sort_available(), "default.no_model") and default_ok
	default_ok = _check(
		_panel.sort_button().disabled
			and _panel.sort_button().focus_mode == Control.FOCUS_NONE
			and not _panel.cycle_sort(1),
		"default.no_model_refuses"
	) and default_ok

	_feed(i18n)
	var baseline_export: String = _panel.export_text()
	var baseline_rows: Array = _rows_multiset(_panel.export_rows())

	# --- Default: exact legacy order, rows, and export bytes ----------------
	default_ok = _check(_panel.sort_mode() == "default", "default.mode") and default_ok
	default_ok = _check(_panel.display_order() == CANONICAL, "default.order") and default_ok
	default_ok = _check(_rows_match_order(), "default.rows_match_order") and default_ok
	default_ok = _check(_panel.rows().size() == 11, "default.row_count") and default_ok
	default_ok = _check(_panel.sort_text() == "Sort: Default", "default.label") and default_ok
	default_ok = _check(
		_panel.sort_button().focus_mode == Control.FOCUS_ALL
			and _panel.sort_available()
			and _panel.action_focus_neighbors_ok(),
		"default.focusable"
	) and default_ok
	default_ok = _check(_panel.export_rows().size() == 41, "default.export_rows") and default_ok
	default_ok = _check(_panel.export_text() == baseline_export, "default.export_bytes") and default_ok

	# --- Name: localized ascending, natural numeric, canonical-key tie -----
	name_ok = _check(_panel.cycle_sort(1), "name.cycle") and name_ok
	name_ok = _check(_panel.sort_mode() == "name", "name.mode") and name_ok
	name_ok = _check(_panel.display_order() == NAME_EN, "name.en_order") and name_ok
	name_ok = _check(_panel.sort_text() == "Sort: Name", "name.label") and name_ok
	name_ok = _check(
		_panel.last_announcement() == "Sorted by Name. 11 rows."
			and _panel.last_announcement_kind() == "sort"
			and _panel.live_region().accessibility_live == 1
			and _panel.last_announcement().length() <= A11Y_LIVE_LIMIT,
		"name.announce"
	) and name_ok
	name_ok = _check(_rows_match_order(), "name.rows_match_order") and name_ok
	i18n.set_override_table({
		"base.ui.demand.row.housing": "Zone 10",
		"base.ui.demand.row.jobs": "Zone 2",
		"base.ui.demand.row.utilities": "Zone 2",
	})
	_feed(i18n)
	var natural: Array = _panel.display_order()
	tie_ok = _check(
		int(natural.find("jobs")) < int(natural.find("utilities")),
		"tie.name_id"
	) and tie_ok
	tie_ok = _check(
		int(natural.find("jobs")) < int(natural.find("housing")),
		"tie.natural_numeric"
	) and tie_ok
	i18n.set_override_table({
		"base.ui.demand.row.housing": "Zone",
		"base.ui.demand.row.jobs": "Zone",
	})
	_feed(i18n)
	var equal_names: Array = _panel.display_order()
	tie_ok = _check(
		int(equal_names.find("housing")) < int(equal_names.find("jobs")),
		"tie.equal_names_key"
	) and tie_ok
	i18n.set_override_table({})
	_feed(i18n)
	name_ok = _check(_panel.display_order() == NAME_EN, "name.override_restored") and name_ok

	# --- Status: attention-first ranks, canonical-key tie ------------------
	status_ok = _check(_panel.select_sort("status", false), "status.select") and status_ok
	status_ok = _check(_panel.display_order() == STATUS_EN, "status.order") and status_ok
	status_ok = _check(_panel.sort_text() == "Sort: Status", "status.label") and status_ok
	status_ok = _check(
		int(_panel.display_order().find("hints"))
				< int(_panel.display_order().find("tourism"))
			and int(_panel.display_order().find("jobs"))
				< int(_panel.display_order().find("utilities"))
			and _panel.display_order().find("waste_blocked") == 10,
		"status.tie_and_last"
	) and status_ok
	status_ok = _check(_rows_match_order(), "status.rows_match_order") and status_ok

	# --- Value: primary modeled value descending, unavailable last --------
	value_ok = _check(_panel.select_sort("value", false), "value.select") and value_ok
	value_ok = _check(_panel.display_order() == VALUE_EN, "value.order") and value_ok
	value_ok = _check(_panel.sort_text() == "Sort: Value", "value.label") and value_ok
	value_ok = _check(
		int(_panel.display_order().find("education"))
			< int(_panel.display_order().find("waste_fill")),
		"value.tie_key"
	) and value_ok
	value_ok = _check(_rows_match_order(), "value.rows_match_order") and value_ok
	_panel.set_crime_state({})
	value_ok = _check(
		_panel.display_order().find("safety") == 10,
		"value.unavailable_last"
	) and value_ok
	_panel.set_crime_state(_crime())

	# --- Display/export/copy share the active order -------------------------
	_panel.select_sort("default", false)
	export_ok = _check(_panel.export_text() == baseline_export, "export.default_bytes") and export_ok
	for mode in _panel.sort_modes():
		_panel.select_sort(str(mode), false)
		var rows: Array = _panel.export_rows()
		export_ok = _check(rows.size() == 41, "export.%s_rows" % str(mode)) and export_ok
		export_ok = _check(
			_section_sequence(rows) == _expected_sections(_panel.display_order()),
			"export.%s_order" % str(mode)
		) and export_ok
		export_ok = _check(
			_rows_multiset(rows) == baseline_rows,
			"export.%s_rows_unchanged" % str(mode)
		) and export_ok
	_panel.select_sort("name", false)
	var copied: Dictionary = _panel.copy_demand()
	export_ok = _check(
		str(copied.get("text", "")) == _panel.export_text()
			and _panel.last_copied_text() == _panel.export_text(),
		"export.copy_agrees"
	) and export_ok
	_panel.select_sort("default", false)
	export_ok = _check(
		_panel.export_text() == baseline_export, "export.default_restored"
	) and export_ok

	# --- Focus survives a reorder by row key -------------------------------
	_panel.focus_first()
	focus_ok = _check(_panel.focused_index() == 0, "focus.first") and focus_ok
	_panel.select_sort("value", false)
	focus_ok = _check(
		_panel.focused_index() == VALUE_EN.find("housing"),
		"focus.row_preserved"
	) and focus_ok
	focus_ok = _check(_panel.focus_sort(), "focus.sort_grab") and focus_ok
	focus_ok = _check(
		_panel.has_sort_focus() and _panel.has_control_focus()
			and not _panel.has_row_focus()
			and _panel.focused_action() == "sort",
		"focus.sort_state"
	) and focus_ok
	focus_ok = _check(
		_panel.sort_a11y_name() == "Sort demand rows: Value"
			and _panel.sort_a11y_description().contains("Left")
			and _panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and _panel.sort_a11y_description().length() <= A11Y_DESCRIPTION_LIMIT,
		"focus.sort_a11y"
	) and focus_ok

	# --- Pad/keyboard on the Sort action -----------------------------------
	pad_ok = _check(
		_panel.handle_pad("ui_right") and _panel.sort_mode() == "default",
		"pad.right_wrap_default"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_right") and _panel.sort_mode() == "name",
		"pad.right_name"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_left") and _panel.sort_mode() == "default",
		"pad.left_default"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_accept") and _panel.sort_mode() == "name",
		"pad.accept_cycles"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_key(KEY_RIGHT) and _panel.sort_mode() == "status"
			and _panel.handle_key(KEY_LEFT) and _panel.sort_mode() == "name",
		"pad.key_left_right"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_key(KEY_ENTER) and _panel.sort_mode() == "status",
		"pad.key_enter"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_key(KEY_SPACE) and _panel.sort_mode() == "value",
		"pad.key_space"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_key(KEY_A) and _panel.sort_mode() == "default",
		"pad.key_a"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_up") and _panel.has_row_focus()
			and _panel.focused_index() == _panel.rows().size() - 1,
		"pad.up_last_row"
	) and pad_ok
	pad_ok = _check(
		_panel.focus_sort() and _panel.handle_pad("ui_down")
			and _panel.focused_index() == 0,
		"pad.down_first_row"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_left") and _panel.focused_action() == "export"
			and _panel.handle_pad("ui_left") and _panel.focused_action() == "copy"
			and _panel.handle_pad("ui_left") and _panel.focused_action() == "sort",
		"pad.action_ring"
	) and pad_ok
	pad_ok = _check(not _panel.handle_pad("ui_cancel"), "pad.cancel_passthrough") and pad_ok

	# --- Closed model refuses and resets; reopen starts at Default ---------
	_panel.select_sort("name", false)
	_panel.set_waste_state({})
	_panel.set_hints_state({})
	_panel.set_tourism_state({})
	_panel.set_crime_state({})
	_panel.refresh({}, {})
	pad_ok = _check(
		_panel.sort_mode() == "default" and not _panel.sort_available()
			and _panel.sort_button().disabled and not _panel.cycle_sort(1),
		"pad.closed_refuses_resets"
	) and pad_ok
	_feed(i18n)
	pad_ok = _check(
		_panel.sort_available() and _panel.sort_mode() == "default",
		"pad.reopen_default"
	) and pad_ok

	# --- EN/DE and pseudo bounds -------------------------------------------
	i18n.set_locale("en")
	_feed(i18n)
	_panel.reset_sort(false)
	i18n_ok = _check(
		_panel.sort_text() == "Sort: Default"
			and _panel.sort_a11y_name() == "Sort demand rows: Default",
		"i18n.en_sort"
	) and i18n_ok
	i18n.set_locale("de")
	_feed(i18n)
	i18n_ok = _check(
		_panel.sort_text() == "Sortierung: Standard"
			and _panel.sort_a11y_name() == "Nachfragezeilen sortieren: Standard"
			and not _panel.sort_text().contains("!base.ui."),
		"i18n.de_sort"
	) and i18n_ok
	_panel.select_sort("name", false)
	i18n_ok = _check(_panel.sort_text() == "Sortierung: Name", "i18n.de_name") and i18n_ok
	i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.demand."):
			pseudo_table[str(key)] = _pseudo_text(str(en_table[key]))
	i18n.set_override_table(pseudo_table)
	_feed(i18n)
	_panel.select_sort("status", true)
	var pseudo_snapshot: Dictionary = _panel.accessibility_snapshot()
	i18n_ok = _check(
		str(pseudo_snapshot.get("sort", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("sort_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("sort_text", "")).length()
				<= A11Y_NAME_LIMIT
			and not str(pseudo_snapshot.get("sort", "")).contains("!base.ui."),
		"i18n.pseudo_sort_bounds"
	) and i18n_ok
	i18n_ok = _check(
		_panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and _panel.live_text().length() <= A11Y_LIVE_LIMIT,
		"i18n.pseudo_live_bounds"
	) and i18n_ok
	i18n.set_override_table({})
	_feed(i18n)
	_panel.reset_sort(false)

	# --- Sort is presentation-only and deterministic -----------------------
	var snapshot: Dictionary = _row_snapshot()
	var rows_snapshot: String = JSON.stringify(_panel.export_rows())
	for mode in ["name", "status", "value", "default"]:
		_panel.select_sort(str(mode), false)
		_panel.copy_demand()
	readonly_ok = _check(
		_row_snapshot() == snapshot, "readonly.row_text_unchanged"
	) and readonly_ok
	readonly_ok = _check(
		JSON.stringify(_panel.export_rows()) == rows_snapshot,
		"readonly.export_restored"
	) and readonly_ok
	readonly_ok = _check(
		_panel.display_order() == CANONICAL, "readonly.display_restored"
	) and readonly_ok
	_panel.queue_free()
	host.queue_free()

	var flags := {
		"default": default_ok,
		"name": name_ok,
		"status": status_ok,
		"value": value_ok,
		"tie": tie_ok,
		"export": export_ok,
		"focus": focus_ok,
		"pad": pad_ok,
		"i18n": i18n_ok,
		"readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"DEMAND_SORT status=ok checks=%d default=1 name=1 status=1 value=1 tie=1 export=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("DEMAND_SORT_FAIL %s" % failure)
		print(
			"DEMAND_SORT status=failed checks=%d default=%d name=%d status=%d value=%d tie=%d export=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(default_ok), _flag(name_ok), _flag(status_ok),
				_flag(value_ok), _flag(tie_ok), _flag(export_ok),
				_flag(focus_ok), _flag(pad_ok), _flag(i18n_ok),
				_flag(readonly_ok),
			]
		)
		get_tree().quit(1)


func _pseudo_text(text: String) -> String:
	var body := ""
	var i := 0
	while i < text.length():
		var ch := text.substr(i, 1)
		if ch == "{":
			var end := text.find("}", i)
			if end >= 0:
				body += text.substr(i, end - i + 1)
				i = end + 1
				continue
		body += str(PSEUDO_ACCENTS.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _flag(value: bool) -> int:
	return 1 if value else 0
