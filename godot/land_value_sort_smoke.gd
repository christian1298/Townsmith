extends Node

## Headless contract for deterministic Land value and rent row sort modes
## layered on the read-only Ctrl+V panel.
##
## Fixed payloads exercise Default (exact existing order including the outside
## row and the city grouping), Value (average descending, missing/invalid last,
## id/name tie-break), Rent (rent descending, missing/invalid last), and Name
## (localized settlement name ascending case-insensitively, id tie-break). It
## also covers refresh preserving sort, empty/unavailable states, EN/DE and
## pseudo bounds, keyboard/pad/mouse focus ring, RTL direction mirroring,
## reduced motion, photo-mode hide/refusal, and unchanged bridge/save state.
##
## Run with `--headless`; prints exactly:
##   LAND_VALUE_SORT status=ok checks=<n> default=1 value=1 rent=1 name=1 tie=1 missing=1 empty=1 refresh=1 focus=1 pad=1 i18n=1 rtl=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const LandValuePanel = preload("res://land_value_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_LIMIT := 200

const GOOD_NAME := "Good Hamlet"
const BAD_NAME := "Bad Hollow"
const GOOD_HOME := Vector2(169.0, 125.0)
const GOOD_WORK_A := Vector2(32.0, 100.0)
const GOOD_WORK_B := Vector2(32.0, 140.0)
const BAD_HOME := Vector2(509.0, 125.0)
const BAD_WORK := Vector2(519.0, 139.0)
const PARK_X_MIN := 39
const PARK_X_MAX := 45
const PARK_Z_MIN := 29
const PARK_Z_MAX := 33

const SORT_ACTION_IDS := [
	"sort:default", "sort:value", "sort:rent", "sort:name",
]
const LAND_VALUE_KEYS := [
	"base.ui.land_value.title",
	"base.ui.land_value.close",
	"base.ui.land_value.close_desc",
	"base.ui.land_value.hint",
	"base.ui.land_value.sort.label",
	"base.ui.land_value.sort.a11y_group",
	"base.ui.land_value.sort.default",
	"base.ui.land_value.sort.value",
	"base.ui.land_value.sort.rent",
	"base.ui.land_value.sort.name",
	"base.ui.land_value.sort.chip",
	"base.ui.land_value.sort.chip_desc",
	"base.ui.land_value.sort.announce",
	"base.ui.land_value.sort.announce_empty",
	"base.ui.land_value.summary",
	"base.ui.land_value.summary_empty",
	"base.ui.land_value.empty",
	"base.ui.land_value.row",
	"base.ui.land_value.row_detail",
	"base.ui.land_value.row_drivers",
	"base.ui.land_value.drivers_none",
	"base.ui.land_value.band.low",
	"base.ui.land_value.band.fair",
	"base.ui.land_value.band.high",
	"base.ui.land_value.city",
	"base.ui.land_value.outside",
	"base.ui.land_value.settlement_fallback",
	"base.ui.land_value.signal.coverage",
	"base.ui.land_value.signal.parks",
	"base.ui.land_value.signal.crime_safety",
	"base.ui.land_value.signal.industry_proximity",
	"base.ui.land_value.signal.road_noise",
	"base.ui.land_value.signal.condition",
	"base.ui.land_value.a11y.title",
	"base.ui.land_value.a11y.description",
	"base.ui.land_value.a11y.live",
	"base.ui.land_value.a11y.row",
	"base.ui.land_value.a11y.row_desc",
	"base.ui.land_value.opened",
	"base.ui.land_value.closed",
	"base.ui.land_value.toast_drop",
	"base.ui.land_value.hud",
	"base.ui.land_value.hud_empty",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _saved_good_work_a_id := -1
var _saved_good_work_b_id := -1


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(true)
	_run_synthetic_checks()
	await _run_world_checks()
	MenuSettings.apply_reduced_motion(false)
	_report()


# --- synthetic fixed payload checks ----------------------------------------

func _run_synthetic_checks() -> void:
	var i18n = WorldI18n.new("en")
	var panel = LandValuePanel.new()
	add_child(panel)
	panel.configure(i18n)
	var model := _main_model()
	var expected_default := ["s1", "s2", "s3", "s4", "s5", "outside"]
	var expected_value := ["s5", "s4", "outside", "s1", "s2", "s3"]
	var expected_rent := ["s1", "s2", "outside", "s3", "s4", "s5"]
	var expected_name_en := ["s1", "s2", "outside", "s3", "s4", "s5"]
	var expected_name_de := ["outside", "s1", "s2", "s3", "s4", "s5"]

	# --- Default: exact existing order, grouping, and reduced-motion state --
	if not _check(panel.open(model), "default.open"):
		panel.queue_free()
		return
	_check(panel.sort_mode() == "default", "default.mode")
	_check(_row_keys(panel) == expected_default, "default.order")
	_check(panel.row_count() == 6, "default.count")
	_check(panel.focused_action_id() == "s1", "default.focus_first_row")
	_check(panel.sort_label_text() == "Sort", "default.label")
	_check(
		panel.sort_chip_text("default") == "Default"
			and panel.sort_chip_text("value") == "Value"
			and panel.sort_chip_text("rent") == "Rent"
			and panel.sort_chip_text("name") == "Name",
		"default.chips"
	)
	_check(_chip_selected(panel, "default") and not _chip_selected(panel, "value"), "default.selected")
	_check(panel.sort_bar_visible(), "default.bar")
	_check(panel.sort_chip_node("default").focus_mode == Control.FOCUS_ALL, "default.chip_focusable")
	_check(panel.focus_ring_style_ok(), "default.focus_ring")
	_check(
		panel.last_reveal_instant()
			and is_equal_approx(panel.panel_node().modulate.a, 1.0),
		"default.reduced_motion"
	)
	var baseline := _rows_snapshot(panel)
	var summary_baseline := panel.summary_text()
	_check(summary_baseline.contains("6 buildings"), "default.summary")
	_check(
		panel.focusable_action_ids()
			== SORT_ACTION_IDS + expected_default + ["copy", "export", "close"],
		"default.focus_ring_order"
	)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "default.a11y_bounded")
	var snap_en: Dictionary = panel.accessibility_snapshot()
	_check(
		str(snap_en.get("sort_label", "")) == "Sort"
			and (snap_en.get("sort_chips", []) as Array).size() == 4
			and bool(((snap_en.get("sort_chips", []) as Array)[0] as Dictionary).get("selected", false)),
		"default.a11y_sort_snapshot"
	)
	_check(not panel.set_sort_mode("bogus"), "default.reject_unknown")
	_check(panel.sort_mode() == "default", "default.reject_unchanged")
	_check(panel.set_sort_mode("", false), "default.empty_alias")
	_check(panel.sort_mode() == "default", "default.empty_alias_mode")

	# --- Value: average descending, tie by stable settlement id/name --------
	_check(panel.set_sort_mode("value"), "value.set")
	_check(panel.sort_mode() == "value", "value.mode")
	_check(_row_keys(panel) == expected_value, "value.order")
	_check(_chip_selected(panel, "value") and not _chip_selected(panel, "default"), "value.selected")
	_check(panel.last_announcement_kind() == "sort", "value.announce_kind")
	_check(
		panel.last_announcement().contains("Sorted by Value")
			and panel.last_announcement().contains("6 rows"),
		"value.announce"
	)
	_check(_rows_preserved(panel, baseline), "value.preserve")
	_check(panel.summary_text() == summary_baseline, "value.summary_preserve")
	var value_row: Dictionary = panel.row_info(0)
	var value_last: Dictionary = panel.row_info(panel.row_count() - 1)
	_check(str(value_row.get("key", "")) == "s5" and float(value_row.get("average", 0.0)) == 2.0, "value.top")
	_check(str(value_last.get("key", "")) == "s3", "value.tie_id_last")

	# --- Rent: total monthly rent descending, tie by stable id/name ---------
	_check(panel.set_sort_mode("rent"), "rent.set")
	_check(panel.sort_mode() == "rent", "rent.mode")
	_check(_row_keys(panel) == expected_rent, "rent.order")
	_check(panel.last_announcement().contains("Sorted by Rent"), "rent.announce")
	_check(_rows_preserved(panel, baseline), "rent.preserve")
	_check(panel.summary_text() == summary_baseline, "rent.summary_preserve")
	_check(
		str(panel.row_info(0).get("key", "")) == "s1"
			and float(panel.row_info(0).get("rent_total", 0.0)) == 500.0,
		"rent.top"
	)
	_check(
		str(panel.row_info(2).get("key", "")) == "outside"
			and float(panel.row_info(2).get("rent_total", 0.0)) == 300.0,
		"rent.tie_outside_id_asc"
	)

	# --- Name: localized display name, case-insensitive, id tie ------------
	_check(panel.set_sort_mode("name"), "name.set")
	_check(panel.sort_mode() == "name", "name.mode")
	_check(_row_keys(panel) == expected_name_en, "name.en_order")
	_check(panel.last_announcement().contains("Sorted by Name"), "name.announce")
	_check(_rows_preserved(panel, baseline), "name.preserve")
	_check(panel.summary_text() == summary_baseline, "name.summary_preserve")

	# DE localizes the outside row so the Name order changes.
	i18n.set_locale("de")
	panel.configure(i18n)
	_check(panel.sort_mode() == "name", "name.de_preserves_sort")
	_check(_row_keys(panel) == expected_name_de, "name.de_localized_order")
	_check(panel.sort_label_text() == "Sortierung", "i18n.de_sort_label")
	_check(
		panel.sort_chip_text("default") == "Standard"
			and panel.sort_chip_text("value") == "Wert"
			and panel.sort_chip_text("rent") == "Miete"
			and panel.sort_chip_text("name") == "Name",
		"i18n.de_sort_chips"
	)
	_check(panel.set_sort_mode("rent"), "i18n.de_set_rent")
	_check(
		panel.last_announcement().contains("Sortiert nach Miete")
			and not panel.last_announcement().contains("!base."),
		"i18n.de_sort_announce"
	)
	_check(panel.sort_chip_node("rent").accessibility_name == "Sortierung: Miete", "i18n.de_chip_a11y")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.de_a11y_bounded")

	# Pseudo-expanded strings stay bounded in the snapshot/live region.
	i18n.set_override_table(_pseudo_table())
	panel.configure(i18n)
	_check(panel.set_sort_mode("default", true), "i18n.pseudo_set_default")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.pseudo_bounds")
	var pseudo_chip := panel.sort_chip_node("default")
	_check(
		pseudo_chip != null
			and pseudo_chip.accessibility_name.length() <= A11Y_LIMIT
			and pseudo_chip.accessibility_description.length() <= A11Y_LIMIT
			and panel.live_region().accessibility_name.length() <= A11Y_LIMIT,
		"i18n.pseudo_chip_live_bounds"
	)
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	_check(panel.sort_mode() == "default" and panel.sort_label_text() == "Sort", "i18n.restore")

	# --- Refresh preserves sort and re-sorts updated values ------------------
	_check(panel.set_sort_mode("name", false), "refresh.name_set")
	_check(panel.focus_action("sort:name"), "refresh.focus_setup")
	panel.refresh(model)
	_check(panel.sort_mode() == "name", "refresh.name_preserved")
	_check(_row_keys(panel) == expected_name_en, "refresh.name_order")
	_check(panel.focused_sort_code() == "name", "refresh.focus_preserved")
	_check(panel.set_sort_mode("value", false), "refresh.value_set")
	_check(panel.focus_action("sort:value"), "refresh.value_focus_setup")
	var updated := _main_model(true)
	panel.refresh(updated)
	_check(panel.sort_mode() == "value", "refresh.value_preserved")
	_check(
		_row_keys(panel) == ["s4", "outside", "s1", "s2", "s3", "s5"],
		"refresh.value_recomputed"
	)
	_check(panel.focused_sort_code() == "value", "refresh.value_focus_preserved")

	# --- Missing/invalid values sort last and tie deterministically ----------
	panel.close()
	if not _check(panel.open(_invalid_model()), "missing.open"):
		panel.queue_free()
		return
	_check(panel.sort_mode() == "default", "missing.reset_default")
	_check(_row_keys(panel) == ["s10", "s11", "s12", "s13"], "missing.default")
	_check(panel.set_sort_mode("value", false), "missing.value_set")
	_check(_row_keys(panel) == ["s12", "s13", "s10", "s11"], "missing.value_order")
	_check(
		bool(panel.row_info(0).get("value_valid", false))
			and bool(panel.row_info(1).get("value_valid", false))
			and not bool(panel.row_info(2).get("value_valid", true))
			and not bool(panel.row_info(3).get("value_valid", true)),
		"missing.value_flags"
	)
	_check(panel.set_sort_mode("rent", false), "missing.rent_set")
	_check(_row_keys(panel) == ["s10", "s11", "s12", "s13"], "missing.rent_order")
	_check(
		bool(panel.row_info(0).get("rent_valid", false))
			and bool(panel.row_info(1).get("rent_valid", false))
			and bool(panel.row_info(2).get("rent_valid", false))
			and not bool(panel.row_info(3).get("rent_valid", true)),
		"missing.rent_flags"
	)
	_check(panel.set_sort_mode("name", false), "missing.name_set")
	_check(_row_keys(panel) == ["s13", "s10", "s11", "s12"], "missing.name_order")

	# --- Empty and unavailable states preserve behavior ----------------------
	panel.close()
	_check(panel.open(_empty_model(true)), "empty.open")
	_check(panel.sort_mode() == "default", "empty.default_mode")
	_check(panel.row_count() == 0 and panel.empty_visible(), "empty.state")
	_check(
		panel.empty_text() == "No completed buildings. Complete a building to assess its land value.",
		"empty.text"
	)
	_check(not panel.sort_bar_visible(), "empty.bar_hidden")
	_check(panel.sort_chip_node("value").disabled, "empty.chips_disabled")
	_check(panel.focusable_action_ids() == ["close"], "empty.focus_ring")
	_check(panel.focused_action_id() == "close", "empty.focus_close")
	_check(panel.set_sort_mode("name"), "empty.sort_allowed")
	_check(panel.sort_mode() == "name" and panel.row_count() == 0, "empty.sort_no_rows")
	_check(panel.last_announcement().contains("Sorted by Name. No rows."), "empty.announce")
	panel.refresh(_empty_model(true))
	_check(panel.sort_mode() == "name" and panel.row_count() == 0, "empty.refresh_preserves")
	panel.close()
	_check(panel.open(_empty_model(false)), "unavailable.open")
	_check(panel.sort_mode() == "default" and panel.row_count() == 0, "unavailable.state")
	_check(panel.empty_visible() and not panel.sort_bar_visible(), "unavailable.empty_bar")
	_check(panel.focused_action_id() == "close", "unavailable.focus_close")

	# --- City grouping when no settlement layer exists -----------------------
	var city_model: Dictionary = LandValuePanel.build_model(_main_state(), {}, [])
	var city_rows: Array = city_model.get("rows", [])
	_check(
		city_rows.size() == 1
			and str((city_rows[0] as Dictionary).get("key", "")) == "city"
			and int((city_rows[0] as Dictionary).get("settlement_id", 0)) == -1
			and str((city_rows[0] as Dictionary).get("name_key", "")) == "base.ui.land_value.city",
		"city.grouping"
	)
	panel.close()
	_check(panel.open(city_model), "city.open")
	_check(panel.row_count() == 1 and _row_keys(panel) == ["city"], "city.default")
	_check(str(panel.row_info(0).get("name", "")) == "City", "city.name_en")
	_check(panel.set_sort_mode("name", false), "city.name_set")
	_check(_row_keys(panel) == ["city"], "city.name_order")
	i18n.set_locale("de")
	panel.configure(i18n)
	_check(str(panel.row_info(0).get("name", "")) == "Stadt", "city.name_de")
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.close()

	# --- Keyboard/pad/mouse focus ring and activation ------------------------
	_check(panel.open(model), "focus.open")
	_check(panel.focused_action_id() == "s1", "focus.open_first_row")
	_check(
		panel.focusable_action_ids()
			== SORT_ACTION_IDS + expected_default + ["copy", "export", "close"],
		"focus.ring_order"
	)
	_check(panel.focus_action("sort:default"), "focus.focus_default")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_sort_code() == "value", "focus.right_value")
	_check(
		panel.handle_key(KEY_ENTER) and panel.sort_mode() == "value"
			and panel.focused_sort_code() == "value",
		"focus.enter_value"
	)
	_check(
		panel.last_announcement_kind() == "sort"
			and panel.last_announcement().contains("Sorted by Value"),
		"focus.enter_announce"
	)
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_sort_code() == "rent", "focus.right_rent")
	_check(
		panel.handle_key(KEY_SPACE) and panel.sort_mode() == "rent"
			and panel.focused_sort_code() == "rent",
		"focus.space_rent"
	)
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_sort_code() == "name", "focus.right_name")
	_check(
		panel.handle_key(KEY_A) and panel.sort_mode() == "name"
			and panel.focused_sort_code() == "name",
		"focus.a_name"
	)
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_action_id() == "s1", "focus.right_row")
	_check(panel.handle_key(KEY_DOWN) and panel.focused_action_id() == "s2", "focus.down_row")
	_check(panel.handle_key(KEY_HOME) and panel.focused_action_id() == "s1", "focus.home_first_row")
	_check(panel.handle_key(KEY_END) and panel.focused_action_id() == "close", "focus.end_close")
	_check(panel.handle_key(KEY_TAB) and panel.focused_sort_code() == "default", "focus.tab_wrap")
	_check(panel.handle_key(KEY_TAB, true) and panel.focused_action_id() == "close", "focus.shift_tab_wrap")

	# Pad focus ring through chips, rows, and Close.
	_check(panel.focus_action("sort:value"), "pad.focus_value")
	_check(panel.handle_pad("ui_accept") and panel.sort_mode() == "value", "pad.accept_value")
	_check(panel.handle_pad("ui_right") and panel.focused_sort_code() == "rent", "pad.right_rent")
	_check(panel.handle_pad("ui_accept") and panel.sort_mode() == "rent", "pad.accept_rent")
	_check(panel.handle_pad("ui_down") and panel.focused_sort_code() == "name", "pad.down_name")
	_check(
		panel.handle_pad("ui_accept") and panel.sort_mode() == "name"
			and panel.focused_sort_code() == "name",
		"pad.accept_name"
	)
	_check(panel.handle_pad("ui_up") and panel.focused_sort_code() == "rent", "pad.up_rent")
	_check(panel.handle_pad("ui_left") and panel.focused_sort_code() == "value", "pad.left_value")
	_check(panel.handle_pad("ui_down") and panel.focused_sort_code() == "rent", "pad.down_rent")
	_check(panel.handle_pad("ui_right") and panel.focused_sort_code() == "name", "pad.right_name")
	_check(panel.handle_pad("ui_right") and panel.focused_action_id() == _row_keys(panel)[0], "pad.to_row")
	_check(panel.handle_pad("ui_up") and panel.focused_sort_code() == "name", "pad.back_to_sort")

	# Mouse press on a chip focuses and selects it.
	panel.sort_chip_node("rent").pressed.emit()
	_check(
		panel.sort_mode() == "rent" and panel.focused_sort_code() == "rent",
		"mouse.chip_rent"
	)

	# RTL mirrors Left/Right focus movement and pad actions.
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	_check(panel.is_layout_rtl(), "rtl.root")
	_check(panel.focus_action("sort:default"), "rtl.focus_default")
	_check(panel.handle_key(KEY_LEFT) and panel.focused_sort_code() == "value", "rtl.left_mirrors")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_sort_code() == "default", "rtl.right_mirrors")
	_check(panel.handle_pad("ui_left") and panel.focused_sort_code() == "value", "rtl.pad_left_mirrors")
	_check(panel.handle_pad("ui_right") and panel.focused_sort_code() == "default", "rtl.pad_right_mirrors")
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	_check(not panel.is_layout_rtl(), "rtl.restore")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "rtl.a11y_bounded")

	# Typed-input isolation: no text field and unrelated keys stay unclaimed.
	_check(panel.find_children("*", "LineEdit", true, false).is_empty(), "typed.no_line_edit")
	_check(panel.find_children("*", "TextEdit", true, false).is_empty(), "typed.no_text_edit")
	var mode_before_x: String = panel.sort_mode()
	_check(not panel.handle_key(KEY_X), "typed.x_unclaimed")
	_check(panel.sort_mode() == mode_before_x, "typed.mode_unchanged")

	panel.close()
	panel.queue_free()


static func _sort_tie_less(a: Dictionary, b: Dictionary) -> bool:
	var id_a := int(a.get("settlement_id", -1))
	var id_b := int(b.get("settlement_id", -1))
	if id_a != id_b:
		return id_a < id_b
	var name_a := str(a.get("name", "")).strip_edges().to_lower()
	var name_b := str(b.get("name", "")).strip_edges().to_lower()
	if name_a != name_b:
		return name_a < name_b
	return str(a.get("key", "")) < str(b.get("key", ""))


func _main_state(updated: bool = false) -> Dictionary:
	var values := [1.2, 1.2, 1.2, 1.5, 2.0, 1.35]
	var rents := [500.0, 500.0, 300.0, 300.0, 100.0, 300.0]
	if updated:
		values = [1.2, 1.2, 1.2, 3.0, 0.5, 1.35]
	var signals := {
		"school_coverage": 1.0,
		"park_share": 0.5,
		"condition": 1.0,
	}
	var placements: Array = []
	for index in 6:
		placements.append({
			"placement_id": 101 + index,
			"value": float(values[index]),
			"monthly_rent": float(rents[index]),
			"area_m2": 100.0 - float(index) * 8.0,
			"signals": signals.duplicate(true),
		})
	return {
		"ok": true,
		"open": true,
		"placements": placements,
	}


func _main_groups() -> Dictionary:
	return {101: 1, 102: 2, 103: 3, 104: 4, 105: 5}


func _main_settlements() -> Array:
	return [
		{"id": 5, "name": "Zeta"},
		{"id": 2, "name": "beta"},
		{"id": 1, "name": "Bavaria"},
		{"id": 4, "name": "same"},
		{"id": 3, "name": "Same"},
	]


func _main_model(updated: bool = false) -> Dictionary:
	return LandValuePanel.build_model(
		_main_state(updated), _main_groups(), _main_settlements()
	)


func _invalid_model() -> Dictionary:
	var empty_signals := {}
	var empty_contrib := {}
	var empty_drivers: Array = []
	return {
		"open": true,
		"count": 4,
		"average": 1.2,
		"band": "fair",
		"rent_total": 120.0,
		"rows": [
			{
				"key": "s10", "settlement_id": 10, "name": "Missing",
				"count": 1, "band": "fair", "rent_total": 50.0,
				"signals": empty_signals, "contributions": empty_contrib,
				"drivers": empty_drivers,
			},
			{
				"key": "s11", "settlement_id": 11, "name": "NaN",
				"count": 1, "average": NAN, "band": "fair", "rent_total": 50.0,
				"signals": empty_signals, "contributions": empty_contrib,
				"drivers": empty_drivers,
			},
			{
				"key": "s12", "settlement_id": 12, "name": "Valid",
				"count": 1, "average": 1.4, "band": "high", "rent_total": 20.0,
				"signals": empty_signals, "contributions": empty_contrib,
				"drivers": empty_drivers,
			},
			{
				"key": "s13", "settlement_id": 13, "name": "BadRent",
				"count": 1, "average": 1.1, "band": "fair", "rent_total": "oops",
				"signals": empty_signals, "contributions": empty_contrib,
				"drivers": empty_drivers,
			},
		],
	}


func _empty_model(open_store: bool) -> Dictionary:
	return {
		"open": open_store,
		"count": 0,
		"average": 0.0,
		"band": "fair",
		"rent_total": 0.0,
		"rows": [],
	}


func _row_keys(panel) -> Array:
	var keys: Array = []
	for index in panel.row_count():
		keys.append(str((panel.row_info(index) as Dictionary).get("key", "")))
	return keys


func _chip_selected(panel, code: String) -> bool:
	var chip: Button = panel.sort_chip_node(code)
	return chip != null and chip.button_pressed


func _rows_snapshot(panel) -> Dictionary:
	var result := {}
	for index in panel.row_count():
		var info: Dictionary = panel.row_info(index)
		var key := str(info.get("key", ""))
		result[key] = info.duplicate(true)
	return result


func _rows_preserved(panel, baseline: Dictionary) -> bool:
	if panel.row_count() != baseline.size():
		return false
	for index in panel.row_count():
		var info: Dictionary = panel.row_info(index)
		var key := str(info.get("key", ""))
		if not baseline.has(key):
			return false
		var original: Dictionary = baseline[key]
		for field in [
			"settlement_id", "name", "count", "average", "band", "band_text",
			"rent_total", "rent_text", "count_text", "drivers", "drivers_text",
			"text", "a11y_name", "a11y_description", "value_valid", "rent_valid",
		]:
			if info.get(field) != original.get(field):
				return false
	return true


func _pseudo_table() -> Dictionary:
	var long_text := "«" + "Long pseudo expanded land value sort text ".repeat(8) + "»"
	var table := {}
	for key in LAND_VALUE_KEYS:
		table[str(key)] = long_text
	return table


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in ["title", "description", "summary", "summary_description", "hint", "sort_label", "live"]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	if str(snapshot.get("title", "")).is_empty() \
			or str(snapshot.get("description", "")).is_empty() \
			or str(snapshot.get("summary", "")).is_empty() \
			or str(snapshot.get("hint", "")).is_empty() \
			or str(snapshot.get("sort_label", "")).is_empty():
		return false
	var close_info: Dictionary = snapshot.get("close", {})
	if str(close_info.get("name", "")).is_empty() \
			or str(close_info.get("description", "")).is_empty() \
			or str(close_info.get("name", "")).length() > A11Y_LIMIT \
			or str(close_info.get("description", "")).length() > A11Y_LIMIT:
		return false
	for action in snapshot.get("actions", []):
		if not (action is Dictionary):
			return false
		var name := str((action as Dictionary).get("name", ""))
		var description := str((action as Dictionary).get("description", ""))
		if name.is_empty() or name.length() > A11Y_LIMIT or name.contains("!base."):
			return false
		if description.is_empty() or description.length() > A11Y_LIMIT or description.contains("!base."):
			return false
	var chips: Array = snapshot.get("sort_chips", [])
	if chips.size() != 4:
		return false
	for raw_chip in chips:
		if not (raw_chip is Dictionary):
			return false
		var chip: Dictionary = raw_chip
		for field in ["text", "name", "description"]:
			var value := str(chip.get(field, ""))
			if value.is_empty() or value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
	for row in snapshot.get("rows", []):
		if not (row is Dictionary):
			return false
		for field in ["name", "description"]:
			var value := str((row as Dictionary).get(field, ""))
			if value.is_empty() or value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
	return true


# --- real world read-only / photo / pad checks -----------------------------

func _run_world_checks() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	if not _check(_world.land_value_panel != null, "world.panel"):
		return
	if not _ensure_fixture():
		return
	var panel = _world.land_value_panel
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)
	_key(KEY_V, true)
	_check(panel.is_open(), "world.open")
	_check(panel.sort_mode() == "default", "world.default_mode")
	_check(panel.row_count() == 3, "world.row_count")
	var model_default: Dictionary = _world._land_value_panel_model()
	var default_keys := _keys_of_model_rows(model_default)
	_check(_row_keys(panel) == default_keys, "world.default_exact_order")
	var cache_checksum := str(_world.land_value_state_cache.get("checksum", ""))
	_check(not cache_checksum.is_empty(), "world.cache_checksum")
	var baseline := _rows_snapshot(panel)
	var checksums_before := _world_checksums()

	for mode in ["value", "rent", "name", "default"]:
		_check(panel.set_sort_mode(mode, true), "world.sort_%s" % mode)
		_check(panel.sort_mode() == mode, "world.mode_%s" % mode)
		_check(panel.row_count() == 3, "world.count_%s" % mode)
		_check(_rows_preserved(panel, baseline), "world.preserve_%s" % mode)
		if mode == "default":
			_check(_row_keys(panel) == default_keys, "world.default_order_again")
		else:
			_check(_rows_sorted_for_mode(panel, mode), "world.sorted_%s" % mode)

	# Keyboard/pad focus ring and activation through the real world route.
	_key(KEY_HOME)
	_check(
		panel.focused_action_id() == str(panel.row_info(0).get("key", "")),
		"world.home_first_row"
	)
	_key(KEY_UP)
	_check(panel.focused_sort_code() == "name", "world.keyboard_up_sort_name")
	_key(KEY_ENTER)
	_check(panel.sort_mode() == "name" and panel.focused_sort_code() == "name", "world.keyboard_enter_name")
	_key(KEY_DOWN)
	_check(panel.focused_sort_code() == "", "world.keyboard_down_row")
	_check(panel.focus_action("sort:default"), "world.focus_sort_default")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(panel.focused_sort_code() == "value", "world.pad_right_value")
	_pad(_world, JOY_BUTTON_A)
	_check(panel.sort_mode() == "value" and panel.focused_sort_code() == "value", "world.pad_a_value")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(panel.focused_sort_code() == "default", "world.pad_left_default")
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_check(panel.focused_action_id() == "close", "world.pad_up_close")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_action_id() == "sort:default", "world.pad_down_wrap_sort")

	# Refresh preserves sort and does not call a mutating bridge path.
	_check(panel.set_sort_mode("rent", true), "world.refresh_set_rent")
	_world._refresh_land_value_state(false)
	_check(panel.sort_mode() == "rent", "world.refresh_preserves_sort")
	_check(_rows_sorted_for_mode(panel, "rent"), "world.refresh_sorted_rent")

	# Sort state is not persisted: closing and reopening resets to Default.
	_key(KEY_ESCAPE)
	_check(not panel.is_open(), "world.esc_close")
	_key(KEY_V, true)
	_check(panel.is_open() and panel.sort_mode() == "default", "world.reopen_resets_default")
	_check(panel.set_sort_mode("name", false), "world.photo_pre_sort")
	_key(KEY_ESCAPE)

	# Photo mode hides the panel and refuses opening while active.
	_key(KEY_ESCAPE)
	_check(not panel.is_open(), "world.photo_closed_before")
	_check(_world._enter_photo_mode(), "world.photo_enter")
	_check(not panel.visible, "world.photo_hidden")
	_check(not _world._open_land_value_panel(), "world.photo_refuses_open")
	_key(KEY_V, true)
	_check(not panel.is_open(), "world.photo_key_refused")
	_check(_world._exit_photo_mode(), "world.photo_exit")
	_check(panel.visible and not panel.is_open(), "world.photo_exit_state")
	_check(_world._open_land_value_panel(false), "world.photo_exit_open")
	_check(panel.sort_mode() == "default", "world.reopen_after_photo_default")
	_key(KEY_ESCAPE)

	# Sorting never mutates bridge stores, saves, or checksums.
	_check(
		str(_world.land_value_state_cache.get("checksum", "")) == cache_checksum,
		"readonly.cache_checksum"
	)
	_check(_world_checksums() == checksums_before, "readonly.checksums")
	_check(FileAccess.file_exists(save_path) == save_existed_before, "readonly.no_save")
	_world.queue_free()


func _keys_of_model_rows(model: Dictionary) -> Array:
	var keys: Array = []
	var rows = model.get("rows", [])
	if rows is Array:
		for raw in rows:
			if raw is Dictionary:
				keys.append(str((raw as Dictionary).get("key", "")))
	return keys


func _rows_sorted_for_mode(panel, mode: String) -> bool:
	var rows: Array = []
	for index in panel.row_count():
		rows.append(panel.row_info(index))
	for index in range(rows.size() - 1):
		if _smoke_less(rows[index + 1], rows[index], mode):
			return false
	return true


func _smoke_less(a: Dictionary, b: Dictionary, mode: String) -> bool:
	if mode == "value" or mode == "rent":
		var valid_key := "value_valid" if mode == "value" else "rent_valid"
		var value_key := "average" if mode == "value" else "rent_total"
		var valid_a := bool(a.get(valid_key, true))
		var valid_b := bool(b.get(valid_key, true))
		if valid_a != valid_b:
			return valid_a
		if valid_a:
			var value_a := float(a.get(value_key, 0.0))
			var value_b := float(b.get(value_key, 0.0))
			if value_a != value_b:
				return value_a > value_b
		return _sort_tie_less(a, b)
	if mode == "name":
		var name_a := str(a.get("name", "")).strip_edges().to_lower()
		var name_b := str(b.get("name", "")).strip_edges().to_lower()
		if name_a != name_b:
			return name_a < name_b
		return _sort_tie_less(a, b)
	return false


func _world_checksums() -> Dictionary:
	return {
		"placements": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"roads": str(_world.core.road_checksum()),
	}


func _ensure_fixture() -> bool:
	if not _check(bool(_world._add_road(480, 125, 520, 125).get("ok", false)), "fixture.bad_road"):
		return false
	if not _check(_world._refresh_starter_order(), "fixture.starter_order"):
		return false
	var home_index: int = _world.starter_ids.find("base:cottage")
	var work_index: int = _world.starter_ids.find("base:workshop")
	if not _check(home_index >= 0 and work_index >= 0, "fixture.starter_ids"):
		return false
	if not _check(_place(home_index, GOOD_HOME), "fixture.good_home"):
		return false
	if not _check(_place(work_index, GOOD_WORK_A), "fixture.good_work_a"):
		return false
	if not _check(_place(work_index, GOOD_WORK_B), "fixture.good_work_b"):
		return false
	if not _check(_place(home_index, BAD_HOME), "fixture.bad_home"):
		return false
	if not _check(_place(work_index, BAD_WORK), "fixture.bad_work"):
		return false
	for _step in 9:
		_world._advance_construction(1000.0)
	_world._refresh_first_hour_guide()
	if not _check(int(_world.core.city_summary().get("population", 0)) > 0, "fixture.population"):
		return false
	var good_home_id := _placement_id_at(GOOD_HOME)
	var good_work_a_id := _placement_id_at(GOOD_WORK_A)
	var good_work_b_id := _placement_id_at(GOOD_WORK_B)
	var bad_home_id := _placement_id_at(BAD_HOME)
	var bad_work_id := _placement_id_at(BAD_WORK)
	_check(
		good_home_id >= 0 and good_work_a_id >= 0 and good_work_b_id >= 0
			and bad_home_id >= 0 and bad_work_id >= 0,
		"fixture.ids"
	)
	if good_home_id < 0 or good_work_a_id < 0 or good_work_b_id < 0:
		return false
	_saved_good_work_a_id = good_work_a_id
	_saved_good_work_b_id = good_work_b_id
	if not _check(bool(_world.core.settlement_found(SEED, GOOD_NAME, "player", 169, 125, 40).get("ok", false)), "fixture.good_settlement"):
		return false
	if not _check(bool(_world.core.settlement_found(SEED, BAD_NAME, "player", 509, 125, 40).get("ok", false)), "fixture.bad_settlement"):
		return false
	if not _check(bool(_world.core.service_add_site(SEED, good_work_a_id, "school").get("ok", false)), "fixture.school"):
		return false
	if not _check(bool(_world.core.service_add_site(SEED, good_work_b_id, "police").get("ok", false)), "fixture.police"):
		return false
	if not _check(bool(_world.core.zone_paint(SEED, _park_cells(), "park").get("ok", false)), "fixture.park"):
		return false
	_world.core.services_refresh(SEED)
	return true


func _place(index: int, cell: Vector2) -> bool:
	_world._select_starter(index, false)
	_world.target_x = cell.x
	_world.target_z = cell.y
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	return _world.preview_valid and _world._place_at_target()


func _placement_id_at(cell: Vector2) -> int:
	var state: Dictionary = _world.core.world_placements()
	for item in state.get("placements", []):
		if not (item is Dictionary):
			continue
		var center = (item as Dictionary).get("center", PackedFloat32Array())
		if not (center is PackedFloat32Array) or (center as PackedFloat32Array).size() < 3:
			continue
		if absf(float(center[0]) - cell.x) <= 2.0 \
				and absf(float(center[2]) - cell.y) <= 2.0:
			return int((item as Dictionary).get("id", -1))
	return -1


func _park_cells() -> PackedInt32Array:
	var cells := PackedInt32Array()
	for x in range(PARK_X_MIN, PARK_X_MAX + 1):
		for z in range(PARK_Z_MIN, PARK_Z_MAX + 1):
			cells.append(x)
			cells.append(z)
	return cells


func _key(code: int, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	_world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _report() -> void:
	if _failures.is_empty():
		print(
			"LAND_VALUE_SORT status=ok checks=%d default=1 value=1 rent=1 name=1 tie=1 missing=1 empty=1 refresh=1 focus=1 pad=1 i18n=1 rtl=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Land value sort smoke failed: " + ", ".join(_failures))
	print("LAND_VALUE_SORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
