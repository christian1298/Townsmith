extends Node

## Headless contract for duplicating committed bus lines from the in-game
## editor (docs/02, docs/56, docs/101 follow-up).
##
## Boots the real `world_placement.tscn` and exercises:
##   - Cancel-first Duplicate action and confirmation; Esc/B/Enter-cancel/pad
##     cancel never mutate, charge, or close the modal and restore focus;
##   - confirmed duplication through `transit_add_line` (charged once at the
##     authoritative 5000 build cost) + rename, copying stops, capacity,
##     headway, fare, and deriving a deterministic unique copy name;
##   - repeated duplicate naming and 48-char truncation, list/selection/focus,
##     overlay/cache/dirty refresh, save JSON + fresh core reload determinism;
##   - refusals for unknown/stale source, forged invalid/too-long names,
##     read-only, photo, max-line cap, insufficient funds, and bridge failure
##     with no partial mutation or double charge;
##   - keyboard/pad confirm and cancel, EN/DE parity, bounded a11y/pseudo, and
##     reduced-motion (no tween).
##
## Prints exactly:
##   BUS_LINE_DUPLICATE status=ok checks=<n> cancel=1 confirm=1 copy=1 name=1 charge=1 refresh=1 refuse=1 focus=1 pad=1 save=1 i18n=1 motion=1
##   BUS_LINE_DUPLICATE_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const Design = preload("res://ui_theme.gd")

const SEED := 2026
const SAVE_PATH := "user://bus_line_duplicate_smoke.json"
const LOW_SAVE_PATH := "user://bus_line_duplicate_low.json"
const CAP_SAVE_PATH := "user://bus_line_duplicate_cap.json"
const COST := 5000.0
const REFUND := 2500.0
const MAX_LINES := 10000

var _world
var _panel
var _checks := 0
var _failures: PackedStringArray = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_remove(SAVE_PATH)
	_remove(LOW_SAVE_PATH)
	_remove(CAP_SAVE_PATH)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_reduced_motion(false)
	_panel = _world.bus_line_editor
	if not _check(_panel != null and _world.bus_edit_button != null, "setup.panel"):
		return _report(false, false, false, false, false, false, false, false, false, false, false, false)
	if not _check(
		not _panel.is_open()
		and _world.bus_edit_button.focus_mode == Control.FOCUS_ALL
		and _world.bus_edit_button.is_visible_in_tree()
		and not str(_world.bus_edit_button.accessibility_name).is_empty(),
		"setup.button"
	):
		return _report(false, false, false, false, false, false, false, false, false, false, false, false)

	# --- fixture: road + two committed lines (line 2 named/customized) ------
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		return _report(false, false, false, false, false, false, false, false, false, false, false, false)
	var add_one: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([182.0, 125.0, 198.0, 125.0]), 40, 600, 2.0
	)
	var add_two: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([182.0, 125.0, 190.0, 125.0, 198.0, 125.0]),
		40, 600, 2.0
	)
	var named: Dictionary = _world.core.transit_update_line_with_schedule(
		SEED, 2, "Riverside Express", 55, 300, 3.25, 360, 1200
	)
	if not _check(
		bool(add_one.get("ok", false)) and bool(add_two.get("ok", false))
		and int(add_one.get("id", 0)) == 1 and int(add_two.get("id", 0)) == 2
		and bool(named.get("ok", false)),
		"fixture.lines"
	):
		return _report(false, false, false, false, false, false, false, false, false, false, false, false)
	var initial_lines: Dictionary = _world.core.transit_lines()
	var initial_balance := _balance()
	var initial_checksum := str(initial_lines.get("checksum", ""))
	var initial_placement_checksum := str(_world.core.world_placement_checksum())
	var initial_game_seconds := float(_world._game_seconds)
	var line2_initial: Dictionary = _line_row(initial_lines, 2)
	var line2_stops_initial: PackedInt32Array = line2_initial.get("stops", PackedInt32Array())

	# --- open editor; select line 2; duplicate control present --------------
	_world.bus_edit_button.grab_focus()
	_world.bus_edit_button.pressed.emit()
	var focus_ok := _check(
		_panel.is_open()
		and _panel.line_count() == 2
		and _panel.line_ids() == [1, 2]
		and _panel.focused_id() == "line_1"
		and _panel.duplicate_button() != null
		and _panel.duplicate_button().focus_mode == Control.FOCUS_ALL
		and not _panel.duplicate_button().disabled
		and not _panel.duplicate_text().is_empty()
		and not str(_panel.duplicate_button().accessibility_name).is_empty()
		and not str(_panel.duplicate_button().accessibility_description).is_empty()
		and _panel.duplicate_text() == _world.i18n.t("base.ui.bus.editor.duplicate")
		and str(_world.core.transit_lines().get("checksum", "")) == initial_checksum,
		"open.list_duplicate"
	)
	_key(KEY_DOWN)
	_key(KEY_ENTER)
	focus_ok = _check(
		_panel.selected_line_id() == 2
		and _panel.selected_name() == "Riverside Express"
		and _panel.field_text("name") == "Riverside Express"
		and _panel.field_text("headway") == "300"
		and _panel.field_text("capacity") == "55"
		and absf(float(_panel.field_text("fare")) - 3.25) <= 1e-9
		and _panel.field_text("service_start") == "360"
		and _panel.field_text("service_end") == "1200"
		and _panel.duplicate_preview_name() == "Riverside Express (copy)",
		"select.line2"
	) and focus_ok
	focus_ok = _check(
		_panel.focus_control("apply") and _panel.focused_id() == "apply",
		"focus.apply"
	) and focus_ok
	_key(KEY_DOWN)
	focus_ok = _check(_panel.focused_id() == "duplicate", "focus.down_to_duplicate") and focus_ok
	_key(KEY_DOWN)
	focus_ok = _check(_panel.focused_id() == "delete", "focus.down_to_delete") and focus_ok
	_key(KEY_DOWN)
	focus_ok = _check(_panel.focused_id() == "cancel", "focus.down_to_cancel") and focus_ok
	focus_ok = _check(_panel.focus_control("duplicate"), "focus.duplicate") and focus_ok

	# --- cancel-first confirmation: Esc / B / Enter cancel / pad cancel -----
	var cost_text: String = _world.i18n.format_float(COST, 0)
	var refund_text: String = _world.i18n.format_float(REFUND, 0)
	var cancel_ok := _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.confirm_line_id() == -1 and _panel.confirm_action() == "",
		"cancel.idle"
	)
	_key(KEY_ENTER)
	cancel_ok = _check(
		_panel.is_open() and _panel.confirm_visible()
		and _panel.confirm_action() == "duplicate"
		and _panel.confirm_line_id() == 2
		and _panel.focused_id() == "confirm_cancel"
		and _panel.confirm_text().contains("2")
		and _panel.confirm_text().contains("Riverside Express")
		and _panel.confirm_text().contains("Riverside Express (copy)")
		and _panel.confirm_detail_text().contains("3")
		and _panel.confirm_detail_text().contains("55")
		and _panel.confirm_detail_text().contains("300")
		and _panel.confirm_detail_text().contains("3.25")
		and _panel.confirm_detail_text().contains(cost_text)
		and _panel.confirm_detail_text().contains(refund_text)
		and _panel.confirm_detail_text().contains("50")
		and not _panel.confirm_text().contains("!base.ui.")
		and not _panel.confirm_detail_text().contains("!base.ui.")
		and not _panel.confirm_duplicate_text().is_empty()
		and not _panel.confirm_cancel_text().is_empty()
		and not _panel.confirm_duplicate_button().disabled
		and _panel.confirm_duplicate_button().focus_mode == Control.FOCUS_ALL
		and _panel.confirm_cancel_button().focus_mode == Control.FOCUS_ALL
		and _snapshot_unchanged(initial_checksum, initial_balance, [1, 2]),
		"cancel.confirm_defaults_cancel"
	) and cancel_ok
	_key(KEY_ESCAPE)
	cancel_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "duplicate"
		and bool(_panel.last_result().get("cancelled", false))
		and str(_panel.last_result().get("action", "")) == "duplicate"
		and not bool(_panel.last_result().get("ok", true))
		and _panel.last_error_code() == ""
		and _panel.status_kind() == "info"
		and _panel.status_text() == _world.i18n.t("base.ui.bus.editor.duplicate_cancelled")
		and _panel.last_announcement() == _panel.status_text()
		and not _panel.status_text().contains("!base.ui.")
		and _snapshot_unchanged(initial_checksum, initial_balance, [1, 2]),
		"cancel.esc_no_mutation_focus"
	) and cancel_ok
	_key(KEY_ENTER)
	_key(KEY_B)
	cancel_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "duplicate"
		and bool(_panel.last_result().get("cancelled", false))
		and _snapshot_unchanged(initial_checksum, initial_balance, [1, 2]),
		"cancel.b_no_mutation_focus"
	) and cancel_ok
	_key(KEY_ENTER)
	_key(KEY_ENTER)  # Default Cancel activates without duplicating.
	cancel_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "duplicate"
		and _snapshot_unchanged(initial_checksum, initial_balance, [1, 2]),
		"cancel.enter_cancel"
	) and cancel_ok

	# --- pad cancel path + confirm ring -------------------------------------
	var pad_ok := _check(_panel.focused_id() == "duplicate", "pad.duplicate_focus")
	pad_ok = _world._dispatch_gamepad("ui_accept") and pad_ok
	pad_ok = _check(
		_panel.confirm_visible() and _panel.focused_id() == "confirm_cancel",
		"pad.confirm_default_cancel"
	) and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_right") and pad_ok
	pad_ok = _check(_panel.focused_id() == "confirm_duplicate", "pad.confirm_duplicate_focus") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_left") and pad_ok
	pad_ok = _check(_panel.focused_id() == "confirm_cancel", "pad.confirm_cancel_focus") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_cancel") and pad_ok
	pad_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "duplicate"
		and _snapshot_unchanged(initial_checksum, initial_balance, [1, 2]),
		"pad.cancel_focus"
	) and pad_ok
	_key(KEY_ENTER)
	pad_ok = _world._dispatch_gamepad("ui_down") and pad_ok
	pad_ok = _check(_panel.focused_id() == "confirm_duplicate", "pad.confirm_duplicate_down") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_up") and pad_ok
	pad_ok = _check(_panel.focused_id() == "confirm_cancel", "pad.confirm_cancel_up") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_accept") and pad_ok
	pad_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "duplicate"
		and _snapshot_unchanged(initial_checksum, initial_balance, [1, 2]),
		"pad.accept_cancel"
	) and pad_ok

	# --- keyboard confirm duplicates line 2 (copy + authoritative charge) ---
	var balance_before := _balance()
	var checksum_before := str(_world.core.transit_lines().get("checksum", ""))
	_panel.focus_control("duplicate")
	_key(KEY_ENTER)
	_key(KEY_TAB)
	var confirm_tab_ok := _check(
		_panel.focused_id() == "confirm_duplicate", "confirm.tab_to_duplicate"
	)
	_key(KEY_ENTER)
	var after_dup: Dictionary = _world.core.transit_lines()
	var dup_checksum := str(after_dup.get("checksum", ""))
	var balance_after := _balance()
	var dup_result: Dictionary = _panel.last_result()
	var dup_row: Dictionary = _line_row(after_dup, 3)
	var dup_stops: PackedInt32Array = dup_row.get("stops", PackedInt32Array())
	var source_after: Dictionary = _line_row(after_dup, 2)
	var confirm_ok := _check(
		confirm_tab_ok and _panel.is_open() and not _panel.confirm_visible()
		and _panel.line_count() == 3 and _panel.line_ids() == [1, 2, 3]
		and _panel.selected_line_id() == 3
		and _panel.selected_name() == "Riverside Express (copy)"
		and _panel.focused_id() == "line_3"
		and _panel.field_text("name") == "Riverside Express (copy)"
		and _panel.field_text("headway") == "300"
		and _panel.field_text("capacity") == "55"
		and absf(float(_panel.field_text("fare")) - 3.25) <= 1e-9
		and _panel.field_text("service_start") == "360"
		and _panel.field_text("service_end") == "1200"
		and _panel.last_error_code() == ""
		and _panel.status_kind() == "ok"
		and _panel.status_text() == _panel.last_announcement()
		and _panel.status_text().contains("3")
		and _panel.status_text().contains("2")
		and _panel.status_text().contains("Riverside Express (copy)")
		and _panel.status_text().contains(cost_text)
		and not _panel.status_text().contains("!base.ui.")
		and _panel.last_announcement_kind() == "duplicated"
		and bool(dup_result.get("ok", false))
		and int(dup_result.get("id", 0)) == 3
		and int(dup_result.get("duplicated_id", 0)) == 3
		and int(dup_result.get("source_id", 0)) == 2
		and str(dup_result.get("name", "")) == "Riverside Express (copy)"
		and str(dup_result.get("checksum", "")) == dup_checksum,
		"confirm.duplicate_status_focus"
	)
	var copy_ok := _check(
		int(after_dup.get("count", 0)) == 3
		and _line_ids(after_dup) == [1, 2, 3]
		and str(dup_row.get("name", "")) == "Riverside Express (copy)"
		and str(dup_row.get("label", "")) == "Riverside Express (copy)"
		and dup_stops == line2_stops_initial
		and int(dup_row.get("capacity", 0)) == 55
		and int(dup_row.get("headway_s", 0)) == 300
		and absf(float(dup_row.get("fare", 0.0)) - 3.25) <= 1e-9
		and int(dup_row.get("service_start_min", 0)) == 360
		and int(dup_row.get("service_end_min", 0)) == 1200
		and str(dup_row.get("service_hours", "")) == "06:00-20:00"
		and str(source_after.get("checksum", "")) == str(line2_initial.get("checksum", "")),
		"copy.fields_stops_source_unchanged"
	)
	var charge_ok := _check(
		absf((balance_after - balance_before) + COST) <= 0.01
		and absf(float(dup_result.get("cost", 0.0)) - COST) <= 1e-9
		and absf(float(dup_result.get("charged", 0.0)) - COST) <= 1e-9
		and absf(float(dup_result.get("balance", 0.0)) - balance_after) <= 0.01
		and absf(_balance() - balance_after) <= 0.01
		and checksum_before != dup_checksum
		and _world._game_seconds == initial_game_seconds,
		"charge.authoritative_once"
	)
	var refresh_ok := _check(
		str(_world.bus_lines_cache.get("checksum", "")) == dup_checksum
		and _line_ids(_world.bus_lines_cache) == [1, 2, 3]
		and not _world.bus_lines_dirty
		and _world.bus_overlay.lines().size() == 3
		and str((_world.bus_overlay.lines()[2] as Dictionary).get("name", "")) == "Riverside Express (copy)"
		and str(_world.core.world_placement_checksum()) == initial_placement_checksum,
		"refresh.cache_overlay_flags"
	)

	# --- repeated duplicate naming via pad (copy 2) -------------------------
	_panel.focus_control("line_2")
	pad_ok = _world._dispatch_gamepad("ui_accept") and pad_ok
	pad_ok = _check(_panel.selected_line_id() == 2, "pad.select_source") and pad_ok
	_panel.focus_control("duplicate")
	pad_ok = _world._dispatch_gamepad("ui_accept") and pad_ok
	pad_ok = _check(
		_panel.confirm_visible() and _panel.confirm_action() == "duplicate"
		and _panel.confirm_text().contains("Riverside Express (copy 2)"),
		"pad.repeat_confirm_preview"
	) and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_right") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_accept") and pad_ok
	var after_repeat: Dictionary = _world.core.transit_lines()
	var repeat_row: Dictionary = _line_row(after_repeat, 4)
	var repeat_balance := _balance()
	var name_ok := _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.line_ids() == [1, 2, 3, 4]
		and _panel.selected_line_id() == 4
		and _panel.focused_id() == "line_4"
		and str(repeat_row.get("name", "")) == "Riverside Express (copy 2)"
		and str(repeat_row.get("label", "")) == "Riverside Express (copy 2)"
		and absf((repeat_balance - balance_after) + COST) <= 0.01
		and str(_panel.last_result().get("name", "")) == "Riverside Express (copy 2)",
		"name.repeat_copy2"
	)
	var all_names_unique := true
	var seen_names := {}
	for raw in after_repeat.get("lines", []):
		var row: Dictionary = raw
		var row_name := str(row.get("name", ""))
		if seen_names.has(row_name):
			all_names_unique = false
		seen_names[row_name] = true
	name_ok = _check(
		all_names_unique
		and str(_line_row(after_repeat, 3).get("name", "")) == "Riverside Express (copy)"
		and str(_line_row(after_repeat, 2).get("name", "")) == "Riverside Express",
		"name.unique"
	) and name_ok

	# --- long source name truncates to 48 chars and stays unique ------------
	var long_source := "A".repeat(48)
	var long_update: Dictionary = _world.core.transit_update_line(
		SEED, 1, long_source, 40, 600, 2.0
	)
	_panel.refresh_from_payload(_world._bus_editor_payload(_world.core.transit_lines()), false)
	_panel.select_line(1, false)
	var long_preview: String = _panel.duplicate_preview_name()
	name_ok = _check(
		bool(long_update.get("ok", false))
		and long_preview.length() <= 48
		and long_preview.length() == 48
		and long_preview.ends_with(" (copy)")
		and long_preview != long_source
		and long_preview.begins_with("A".repeat(41)),
		"name.long_truncated"
	) and name_ok
	var long_balance_before := _balance()
	_panel.focus_control("duplicate")
	_key(KEY_ENTER)
	_key(KEY_TAB)
	_key(KEY_ENTER)
	var after_long: Dictionary = _world.core.transit_lines()
	var long_row: Dictionary = _line_row(after_long, 5)
	var long_balance_after := _balance()
	name_ok = _check(
		_panel.is_open() and _panel.line_ids() == [1, 2, 3, 4, 5]
		and _panel.selected_line_id() == 5
		and _panel.focused_id() == "line_5"
		and str(long_row.get("name", "")) == long_preview
		and long_preview.length() <= 48
		and absf((long_balance_after - long_balance_before) + COST) <= 0.01,
		"name.long_duplicate_charged"
	) and name_ok

	# --- save JSON and fresh core reload determinism ------------------------
	var save_ok := _check(
		bool(_world.core.world_save(ProjectSettings.globalize_path(SAVE_PATH)).get("ok", false)),
		"save.write"
	)
	var saved_text := FileAccess.get_file_as_string(SAVE_PATH)
	var save_again: Dictionary = _world.core.world_save(
		ProjectSettings.globalize_path(SAVE_PATH)
	)
	var saved_text_again := FileAccess.get_file_as_string(SAVE_PATH)
	var fresh = TownsmithCore.new()
	var loaded: Dictionary = fresh.world_load(ProjectSettings.globalize_path(SAVE_PATH), SEED)
	var fresh_lines: Dictionary = fresh.transit_lines()
	var fresh_economy: Dictionary = fresh.economy_state()
	var fresh_line3: Dictionary = _line_row(fresh_lines, 3)
	var fresh_line4: Dictionary = _line_row(fresh_lines, 4)
	var fresh_line5: Dictionary = _line_row(fresh_lines, 5)
	save_ok = _check(
		bool(save_again.get("ok", false))
		and bool(loaded.get("ok", false))
		and saved_text == saved_text_again
		and saved_text.contains("\"Riverside Express (copy)\"")
		and saved_text.contains("\"Riverside Express (copy 2)\"")
		and str(fresh_lines.get("checksum", "")) == str(after_long.get("checksum", ""))
		and _line_ids(fresh_lines) == [1, 2, 3, 4, 5]
		and str(fresh_line3.get("name", "")) == "Riverside Express (copy)"
		and fresh_line3.get("stops", PackedInt32Array()) == line2_stops_initial
		and int(fresh_line3.get("capacity", 0)) == 55
		and int(fresh_line3.get("headway_s", 0)) == 300
		and absf(float(fresh_line3.get("fare", 0.0)) - 3.25) <= 1e-9
		and str(fresh_line4.get("name", "")) == "Riverside Express (copy 2)"
		and str(fresh_line5.get("name", "")) == long_preview
		and absf(float(fresh_economy.get("balance", 0.0)) - long_balance_after) <= 0.01,
		"save.reload_deterministic"
	) and save_ok

	# --- unknown id / forged name refusals leave the store untouched --------
	var before_refuse_checksum := str(_world.core.transit_lines().get("checksum", ""))
	var before_refuse_balance := _balance()
	var refuse_ok := _check(
		_panel.is_open() and _panel.selected_line_id() == 5
		and _panel.focus_control("duplicate"),
		"refuse.open_duplicate"
	)
	_world._on_bus_line_editor_duplicate({"id": 999, "new_name": "Ghost (copy)"})
	refuse_ok = _check(
		_panel.is_open() and _panel.last_error_code() == "unknown_id"
		and _panel.status_kind() == "error"
		and _panel.status_text().contains("unknown_id")
		and _panel.status_text() == _panel.last_announcement()
		and not _panel.status_text().contains("!base.ui.")
		and _snapshot_unchanged(before_refuse_checksum, before_refuse_balance, [1, 2, 3, 4, 5]),
		"refuse.unknown_id"
	) and refuse_ok
	_world._on_bus_line_editor_duplicate({"id": 2, "new_name": "bad\nname"})
	refuse_ok = _check(
		_panel.is_open() and _panel.last_error_code() == "invalid_name"
		and _panel.status_kind() == "error"
		and _panel.status_text().contains("invalid_name")
		and _panel.status_text() == _panel.last_announcement()
		and _snapshot_unchanged(before_refuse_checksum, before_refuse_balance, [1, 2, 3, 4, 5]),
		"refuse.invalid_name"
	) and refuse_ok
	_world._on_bus_line_editor_duplicate({"id": 2, "new_name": "x".repeat(49)})
	refuse_ok = _check(
		_panel.is_open() and _panel.last_error_code() == "name_too_long"
		and _panel.status_kind() == "error"
		and _panel.status_text().contains("name_too_long")
		and _snapshot_unchanged(before_refuse_checksum, before_refuse_balance, [1, 2, 3, 4, 5]),
		"refuse.name_too_long"
	) and refuse_ok
	_world._on_bus_line_editor_duplicate({"id": 2, "new_name": ""})
	refuse_ok = _check(
		_panel.is_open() and _panel.last_error_code() == "invalid_name"
		and _snapshot_unchanged(before_refuse_checksum, before_refuse_balance, [1, 2, 3, 4, 5]),
		"refuse.empty_name"
	) and refuse_ok
	# Stable error feedback for every bridge-side field/limit refusal code.
	for code in ["invalid_capacity", "invalid_headway", "invalid_fare", "invalid_transit"]:
		_panel.show_error(code, _world.i18n.t("base.ui.bus.editor.duplicate_rejected", {
			"code": code,
		}))
		refuse_ok = _check(
			_panel.is_open() and _panel.last_error_code() == code
			and _panel.status_kind() == "error"
			and _panel.status_text().contains(code)
			and _panel.last_announcement() == _panel.status_text()
			and _snapshot_unchanged(before_refuse_checksum, before_refuse_balance, [1, 2, 3, 4, 5]),
			"refuse.code_%s" % code
		) and refuse_ok

	# --- stale source: external removal refreshes list with no charge -------
	_panel.select_line(5, false)
	_panel.focus_control("duplicate")
	_key(KEY_ENTER)
	_check(
		_panel.confirm_visible() and _panel.confirm_line_id() == 5,
		"stale.confirm_open"
	)
	var external: Dictionary = _world.core.transit_remove_line(SEED, 5)
	var external_balance := _balance()
	var external_checksum := str(_world.core.transit_lines().get("checksum", ""))
	refuse_ok = _check(
		bool(external.get("ok", false))
		and absf((external_balance - before_refuse_balance) - REFUND) <= 0.01
		and _panel.line_ids() == [1, 2, 3, 4, 5],
		"refuse.fixture_external_remove"
	) and refuse_ok
	_key(KEY_TAB)
	_key(KEY_ENTER)
	refuse_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.line_count() == 4 and _panel.line_ids() == [1, 2, 3, 4]
		and _panel.selected_line_id() == 4
		and _panel.focused_id() == "line_4"
		and _panel.last_error_code() == "stale_id"
		and _panel.status_kind() == "error"
		and _panel.status_text().contains("5")
		and _panel.status_text() == _panel.last_announcement()
		and not _panel.status_text().contains("!base.ui.")
		and str(_world.core.transit_lines().get("checksum", "")) == external_checksum
		and absf(_balance() - external_balance) <= 0.01
		and str(_world.bus_lines_cache.get("checksum", "")) == external_checksum
		and _line_ids(_world.bus_lines_cache) == [1, 2, 3, 4]
		and not _world.bus_lines_dirty
		and _world.bus_overlay.lines().size() == 4,
		"refuse.stale_no_charge_refresh_focus"
	) and refuse_ok

	# --- read-only and photo-mode refusals ----------------------------------
	_panel.select_line(2, false)
	_panel.focus_control("duplicate")
	_key(KEY_ENTER)
	_world.mode = "architect"
	_key(KEY_RIGHT)
	_key(KEY_ENTER)
	_world.mode = "mayor"
	refuse_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "duplicate"
		and _panel.last_error_code() == "read_only"
		and _panel.status_kind() == "error"
		and _panel.status_text() == _world.i18n.t("base.ui.bus.editor.duplicate_readonly")
		and _panel.last_announcement() == _panel.status_text()
		and not _panel.status_text().contains("!base.ui.")
		and _snapshot_unchanged(external_checksum, external_balance, [1, 2, 3, 4]),
		"refuse.read_only_focus"
	) and refuse_ok
	_panel.focus_control("duplicate")
	_key(KEY_ENTER)
	_world.photo_mode.set("_active", true)
	_key(KEY_RIGHT)
	_key(KEY_ENTER)
	refuse_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "duplicate"
		and _panel.last_error_code() == "photo_mode"
		and _panel.status_kind() == "error"
		and _panel.status_text() == _world.i18n.t("base.ui.bus.editor.duplicate_photo")
		and _panel.last_announcement() == _panel.status_text()
		and not _panel.status_text().contains("!base.ui.")
		and _snapshot_unchanged(external_checksum, external_balance, [1, 2, 3, 4]),
		"refuse.photo_mode_focus"
	) and refuse_ok
	_world.photo_mode.set("_active", false)

	# --- max-line cap refusal (authoritative bridge invalid_transit) --------
	_panel.cancel()
	_world.bus_edit_button.grab_focus()
	var low_save_ok := _write_low_balance_save()
	var cap_save_ok := _write_cap_save()
	var cap_loaded: Dictionary = _world.core.world_load(
		ProjectSettings.globalize_path(CAP_SAVE_PATH), SEED
	)
	_world._refresh_bus_overlay(true)
	var cap_open: bool = _world._open_bus_line_editor()
	var cap_checksum := str(_world.core.transit_lines().get("checksum", ""))
	var cap_balance := _balance()
	refuse_ok = _check(
		low_save_ok and cap_save_ok and bool(cap_loaded.get("ok", false))
		and cap_open and _panel.is_open()
		and _panel.total_line_count() == MAX_LINES
		and _panel.line_count() == 64
		and _panel.select_line(1, false)
		and _panel.focus_control("duplicate"),
		"refuse.cap_fixture"
	) and refuse_ok
	_key(KEY_ENTER)
	_key(KEY_RIGHT)
	_key(KEY_ENTER)
	refuse_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "duplicate"
		and _panel.last_error_code() == "invalid_transit"
		and _panel.status_kind() == "error"
		and _panel.status_text().contains("invalid_transit")
		and _panel.status_text() == _panel.last_announcement()
		and not _panel.status_text().contains("!base.ui.")
		and int(_world.core.transit_lines().get("count", 0)) == MAX_LINES
		and str(_world.core.transit_lines().get("checksum", "")) == cap_checksum
		and absf(_balance() - cap_balance) <= 0.01
		and str(_world.bus_lines_cache.get("checksum", "")) == cap_checksum
		and not _world.bus_lines_dirty,
		"refuse.cap_no_mutation"
	) and refuse_ok

	# --- insufficient funds refusal (rewritten low-balance save) ------------
	_panel.cancel()
	_world.bus_edit_button.grab_focus()
	var low_loaded: Dictionary = _world.core.world_load(
		ProjectSettings.globalize_path(LOW_SAVE_PATH), SEED
	)
	_world._refresh_bus_overlay(true)
	var low_open: bool = _world._open_bus_line_editor()
	var low_checksum := str(_world.core.transit_lines().get("checksum", ""))
	var low_balance := _balance()
	refuse_ok = _check(
		bool(low_loaded.get("ok", false)) and low_open and _panel.is_open()
		and _panel.line_ids() == [1, 2, 3, 4]
		and absf(low_balance - 100.0) <= 0.01
		and _panel.select_line(2, false)
		and _panel.focus_control("duplicate"),
		"refuse.funds_fixture"
	) and refuse_ok
	_key(KEY_ENTER)
	_key(KEY_RIGHT)
	_key(KEY_ENTER)
	refuse_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "duplicate"
		and _panel.last_error_code() == "unaffordable"
		and _panel.status_kind() == "error"
		and _panel.status_text().contains("unaffordable")
		and _panel.status_text() == _panel.last_announcement()
		and not _panel.status_text().contains("!base.ui.")
		and _panel.line_ids() == [1, 2, 3, 4]
		and str(_world.core.transit_lines().get("checksum", "")) == low_checksum
		and absf(_balance() - low_balance) <= 0.01,
		"refuse.unaffordable_no_charge"
	) and refuse_ok

	# --- bridge failure refusal (foreign-seed treasury) ---------------------
	_world.core.economy_clear()
	var foreign: Dictionary = _world.core.economy_tick(SEED + 1, 0.0)
	if not bool(foreign.get("ok", true)):
		_world.core.economy_clear()
		foreign = _world.core.economy_borrow(SEED + 1, 100.0)
	if not bool(foreign.get("ok", true)):
		_world.core.economy_clear()
		foreign = _world.core.economy_set_taxes(SEED + 1, 9.0, 9.0)
	_panel.focus_control("duplicate")
	_key(KEY_ENTER)
	_key(KEY_RIGHT)
	_key(KEY_ENTER)
	refuse_ok = _check(
		bool(foreign.get("ok", false))
		and _panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "duplicate"
		and _panel.line_ids() == [1, 2, 3, 4]
		and _panel.last_error_code() == "seed_mismatch"
		and _panel.status_kind() == "error"
		and _panel.status_text().contains("seed_mismatch")
		and _panel.status_text() == _panel.last_announcement()
		and not _panel.status_text().contains("!base.ui.")
		and str(_world.core.transit_lines().get("checksum", "")) == low_checksum
		and _line_ids(_world.core.transit_lines()) == [1, 2, 3, 4],
		"refuse.bridge_failure"
	) and refuse_ok

	# --- EN/DE parity, confirm copy, bounded a11y/pseudo --------------------
	_panel.select_line(2, false)
	_panel.focus_control("duplicate")
	_key(KEY_ENTER)
	var en_duplicate: String = _panel.duplicate_text()
	var en_confirm_duplicate: String = _panel.confirm_duplicate_text()
	var en_confirm_cancel: String = _panel.confirm_cancel_text()
	var en_confirm_text: String = _panel.confirm_text()
	var en_confirm_detail: String = _panel.confirm_detail_text()
	var a11y_en := _check_a11y(_panel, "en")
	var en_pseudo_ok := _check(
		_pseudo_length(en_duplicate) <= 120
		and _pseudo_length(en_confirm_duplicate) <= 120
		and _pseudo_length(en_confirm_cancel) <= 120
		and _pseudo_length(en_confirm_text) <= 120
		and _pseudo_length(en_confirm_detail) <= 120
		and _pseudo_length(_panel.status_text()) <= 120
		and _pseudo_length(_panel.last_announcement()) <= 120
		and en_confirm_text.contains("2")
		and en_confirm_text.contains("Riverside Express")
		and en_confirm_text.contains("Riverside Express (copy 3)")
		and en_confirm_detail.contains("3")
		and en_confirm_detail.contains("55")
		and en_confirm_detail.contains("300")
		and en_confirm_detail.contains("3.25")
		and en_confirm_detail.contains(cost_text)
		and en_confirm_detail.contains(refund_text)
		and _panel.duplicate_preview_name() == "Riverside Express (copy 3)",
		"i18n.en_confirm"
	)
	_key(KEY_ESCAPE)
	_world.i18n.set_locale("de")
	_world._refresh_bus_edit_button()
	var de_duplicate: String = _panel.duplicate_text()
	var de_confirm_duplicate: String = _panel.confirm_duplicate_text()
	var de_confirm_cancel: String = _panel.confirm_cancel_text()
	var de_confirm_detail: String = _panel.confirm_detail_text()
	_panel.focus_control("duplicate")
	_key(KEY_ENTER)
	var de_confirm_text: String = _panel.confirm_text()
	var de_confirm_detail_now: String = _panel.confirm_detail_text()
	var a11y_de := _check_a11y(_panel, "de")
	var de_cost: String = _world.i18n.format_float(COST, 0)
	var de_refund: String = _world.i18n.format_float(REFUND, 0)
	var de_ok := _check(
		de_duplicate != en_duplicate
		and de_confirm_duplicate != en_confirm_duplicate
		and de_confirm_cancel != en_confirm_cancel
		and de_confirm_text != en_confirm_text
		and de_confirm_detail_now != en_confirm_detail
		and not de_duplicate.contains("!base.ui.")
		and not de_confirm_duplicate.contains("!base.ui.")
		and not de_confirm_cancel.contains("!base.ui.")
		and not de_confirm_text.contains("!base.ui.")
		and not de_confirm_detail_now.contains("!base.ui.")
		and de_confirm_text.contains("Linie 2")
		and de_confirm_text.contains("Riverside Express")
		and de_confirm_text.contains("Riverside Express (Kopie)")
		and de_confirm_detail_now.contains("3")
		and de_confirm_detail_now.contains("55")
		and de_confirm_detail_now.contains("300")
		and de_confirm_detail_now.contains("3,25")
		and de_confirm_detail_now.contains(de_cost)
		and de_confirm_detail_now.contains(de_refund)
		and de_confirm_detail_now.contains("50")
		and _panel.duplicate_preview_name() == "Riverside Express (Kopie)"
		and _pseudo_length(de_duplicate) <= 120
		and _pseudo_length(de_confirm_duplicate) <= 120
		and _pseudo_length(de_confirm_cancel) <= 120
		and _pseudo_length(de_confirm_text) <= 120
		and _pseudo_length(de_confirm_detail_now) <= 120
		and Design.button_label(_world.bus_edit_button) == _world.i18n.t("base.ui.bus.editor.button")
		and not Design.button_label(_world.bus_edit_button).contains("!base.ui."),
		"i18n.de_labels"
	)
	_key(KEY_ESCAPE)
	var i18n_ok := _check(en_pseudo_ok and de_ok and a11y_en and a11y_de, "i18n.all")
	_world.i18n.set_locale("en")
	_world._refresh_bus_edit_button()

	# --- reduced motion: instant, no tween ----------------------------------
	var motion_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var motion_ok := _check(
		_panel.open_instant() and not _panel.uses_tween()
		and is_equal_approx(_panel.panel_node().modulate.a, 1.0),
		"motion.instant_no_tween"
	)
	MenuSettings.apply_reduced_motion(motion_before)
	_key(KEY_ESCAPE)
	focus_ok = _check(
		not _panel.is_open()
		and _world.get_viewport().gui_get_focus_owner() == _world.bus_edit_button,
		"focus.close_restore"
	) and focus_ok
	_remove(SAVE_PATH)
	_remove(LOW_SAVE_PATH)
	_remove(CAP_SAVE_PATH)
	_report(
		cancel_ok, confirm_ok, copy_ok, name_ok, charge_ok, refresh_ok,
		refuse_ok, focus_ok, pad_ok, save_ok, i18n_ok, motion_ok
	)


func _write_low_balance_save() -> bool:
	var save := ProjectSettings.globalize_path(LOW_SAVE_PATH)
	if FileAccess.file_exists(save):
		DirAccess.remove_absolute(save)
	var saved: Dictionary = _world.core.world_save(save)
	if not bool(saved.get("ok", false)):
		return false
	var raw := FileAccess.get_file_as_string(save)
	var economy_at := raw.find('"economy"')
	var balance_at := raw.find('"balance"', economy_at)
	if economy_at < 0 or balance_at < 0:
		return false
	var colon := raw.find(':', balance_at)
	var comma := raw.find(',', colon)
	if colon < 0 or comma < 0:
		return false
	raw = raw.substr(0, colon + 1) + ' %.1f' % 100.0 + raw.substr(comma)
	var file := FileAccess.open(save, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(raw)
	file.close()
	return true


func _write_cap_save() -> bool:
	var save := ProjectSettings.globalize_path(CAP_SAVE_PATH)
	if FileAccess.file_exists(save):
		DirAccess.remove_absolute(save)
	var saved: Dictionary = _world.core.world_save(save)
	if not bool(saved.get("ok", false)):
		return false
	var raw := FileAccess.get_file_as_string(save)
	var key_at := raw.find('"transit"')
	if key_at < 0:
		return false
	var open_brace := raw.find("{", key_at)
	if open_brace < 0:
		return false
	var close_brace := _matching_brace(raw, open_brace)
	if close_brace < 0:
		return false
	var parsed = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return false
	var data: Dictionary = parsed
	var transit = data.get("transit", {})
	if not (transit is Dictionary):
		return false
	var transit_dict: Dictionary = transit
	var source_lines = transit_dict.get("lines", [])
	if not (source_lines is Array) or (source_lines as Array).is_empty():
		return false
	var template: Dictionary = (source_lines[0] as Dictionary).duplicate(true)
	template["id"] = int(template.get("id", 1))
	template["vehicle_capacity"] = int(template.get("vehicle_capacity", 40))
	template["headway_s"] = int(template.get("headway_s", 600))
	template["fare"] = float(template.get("fare", 2.0))
	if template.has("name"):
		template["name"] = str(template["name"])
	var template_stops = template.get("stops", [])
	if template_stops is Array:
		for stop in template_stops:
			if stop is Dictionary:
				var cell = (stop as Dictionary).get("cell", [])
				var int_cell: Array = []
				if cell is Array:
					for value in cell:
						int_cell.append(int(value))
				(stop as Dictionary)["cell"] = int_cell
	var expanded: Array = []
	for index in MAX_LINES:
		var entry := template.duplicate(true)
		entry["id"] = index + 1
		expanded.append(entry)
	transit_dict["format_version"] = int(transit_dict.get("format_version", 1))
	transit_dict["seed"] = int(transit_dict.get("seed", SEED))
	transit_dict["next_id"] = MAX_LINES + 1
	transit_dict["lines"] = expanded
	var transit_text := JSON.stringify(transit_dict)
	raw = raw.substr(0, open_brace) + transit_text + raw.substr(close_brace + 1)
	var file := FileAccess.open(save, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(raw)
	file.close()
	return true


func _matching_brace(text: String, open_index: int) -> int:
	var depth := 0
	var in_string := false
	var escaped := false
	for index in range(open_index, text.length()):
		var ch := text[index]
		if in_string:
			if escaped:
				escaped = false
			elif ch == "\\":
				escaped = true
			elif ch == "\"":
				in_string = false
		else:
			if ch == "\"":
				in_string = true
			elif ch == "{":
				depth += 1
			elif ch == "}":
				depth -= 1
				if depth == 0:
					return index
	return -1


func _snapshot_unchanged(checksum: String, balance: float, ids: Array) -> bool:
	var current: Dictionary = _world.core.transit_lines()
	return (
		str(current.get("checksum", "")) == checksum
		and absf(_balance() - balance) <= 0.01
		and _line_ids(current) == ids
		and _world._game_seconds >= 0.0
	)


func _balance() -> float:
	return float(_world.core.economy_state().get("balance", 0.0))


func _line_ids(payload: Dictionary) -> Array:
	var ids: Array = []
	for raw in payload.get("lines", []):
		if raw is Dictionary:
			ids.append(int((raw as Dictionary).get("id", -1)))
	return ids


func _line_row(payload: Dictionary, id: int) -> Dictionary:
	for raw in payload.get("lines", []):
		if raw is Dictionary and int((raw as Dictionary).get("id", -1)) == id:
			return raw
	return {}


func _key(code: int, shift := false, ctrl := false) -> void:
	_world._smoke_press_key(code, shift, false, ctrl)


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _check_a11y(panel, locale: String) -> bool:
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var entries: Dictionary = snapshot.get("entries", {})
	var ok := true
	for key in entries.keys():
		var entry: Dictionary = entries[key]
		var name_text := str(entry.get("name", ""))
		var desc := str(entry.get("description", ""))
		if name_text.is_empty() or desc.is_empty():
			ok = false
			_failures.append("a11y.%s.%s.empty" % [locale, key])
			continue
		if name_text.contains("!base.ui.") or desc.contains("!base.ui."):
			ok = false
			_failures.append("a11y.%s.%s.leak" % [locale, key])
		if name_text.length() > 120 or desc.length() > 120:
			ok = false
			_failures.append("a11y.%s.%s.length" % [locale, key])
		if _pseudo_length(name_text) > 120 or _pseudo_length(desc) > 120:
			ok = false
			_failures.append("a11y.%s.%s.pseudo" % [locale, key])
	if str(snapshot.get("live", "")) != "polite":
		ok = false
		_failures.append("a11y.%s.live" % locale)
	_checks += 1
	return ok


func _pseudo_length(text: String) -> int:
	var length := text.length()
	return maxi(length + 2, int(ceil(float(length) * 1.3)))


func _report(
	cancel_ok: bool,
	confirm_ok: bool,
	copy_ok: bool,
	name_ok: bool,
	charge_ok: bool,
	refresh_ok: bool,
	refuse_ok: bool,
	focus_ok: bool,
	pad_ok: bool,
	save_ok: bool,
	i18n_ok: bool,
	motion_ok: bool
) -> void:
	var flags := {
		"cancel": 1 if cancel_ok else 0,
		"confirm": 1 if confirm_ok else 0,
		"copy": 1 if copy_ok else 0,
		"name": 1 if name_ok else 0,
		"charge": 1 if charge_ok else 0,
		"refresh": 1 if refresh_ok else 0,
		"refuse": 1 if refuse_ok else 0,
		"focus": 1 if focus_ok else 0,
		"pad": 1 if pad_ok else 0,
		"save": 1 if save_ok else 0,
		"i18n": 1 if i18n_ok else 0,
		"motion": 1 if motion_ok else 0,
	}
	if _failures.is_empty():
		print(
			"BUS_LINE_DUPLICATE status=ok checks=%d cancel=%d confirm=%d copy=%d name=%d charge=%d refresh=%d refuse=%d focus=%d pad=%d save=%d i18n=%d motion=%d"
			% [
				_checks,
				flags["cancel"],
				flags["confirm"],
				flags["copy"],
				flags["name"],
				flags["charge"],
				flags["refresh"],
				flags["refuse"],
				flags["focus"],
				flags["pad"],
				flags["save"],
				flags["i18n"],
				flags["motion"],
			]
		)
		print("BUS_LINE_DUPLICATE_SMOKE status=ok")
		get_tree().quit(0)
		return
	push_error("Bus line duplicate smoke failed: " + ", ".join(_failures))
	print("BUS_LINE_DUPLICATE status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	print("BUS_LINE_DUPLICATE_SMOKE status=error")
	get_tree().quit(1)
