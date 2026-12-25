extends Node

## Headless contract for committed bus line-name and service editing (docs/02,
## docs/56, docs/101 follow-up).
##
## Boots the real `world_placement.tscn` and exercises:
##   - empty state via Ctrl+L: no lines, Cancel focus, Esc restores focus;
##   - deterministic id-order line list; keyboard selection of line 2;
##   - name + headway + capacity + fare edit through the real Apply path,
##     persisted to the transit store, overlay cache, and save/load;
##   - stable refusals (name control char, name too long, capacity/headway/fare
##     bounds, local parse/no-op) that keep the panel open and never mutate;
##   - Esc cancel discarding pending edits and restoring opener focus;
##   - pad stepping/apply and pad cancel through `_dispatch_gamepad`;
##   - reduced motion, photo mode hide/restore, EN/DE parity/a11y bounds.
##
## Prints exactly:
##   TRANSIT_LINE_EDIT status=ok checks=<n> name=1 headway=1 capacity=1 fare=1 persist=1 refuse=1 pad=1 i18n=1
##   TRANSIT_LINE_EDIT_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const Design = preload("res://ui_theme.gd")

const SEED := 2026
const SAVE_PATH := "user://bus_line_editor_smoke.json"

var _world
var _panel
var _checks := 0
var _failures: PackedStringArray = []
var _refusal_baseline := ""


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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_reduced_motion(false)
	_panel = _world.bus_line_editor
	if not _check(_panel != null and _world.bus_edit_button != null, "setup.panel"):
		return _report(false, false, false, false, false, false, false, false)
	if not _check(
		not _panel.is_open()
		and _world.bus_edit_button.focus_mode == Control.FOCUS_ALL
		and _world.bus_edit_button.is_visible_in_tree()
		and not str(_world.bus_edit_button.accessibility_name).is_empty()
		and not str(_world.bus_edit_button.accessibility_description).is_empty(),
		"setup.button"
	):
		return _report(false, false, false, false, false, false, false, false)

	# --- empty state: Ctrl+L opens, Cancel owns focus, Esc restores ---------
	_world.bus_edit_button.grab_focus()
	var focus_before: Node = _world.get_viewport().gui_get_focus_owner()
	if not _check(focus_before == _world.bus_edit_button, "empty.button_focus"):
		return _report(false, false, false, false, false, false, false, false)
	_key(KEY_L, false, true)
	var empty_ok := _check(
		_panel.is_open()
		and _panel.empty_visible()
		and _panel.line_count() == 0
		and _panel.empty_text() == _world.i18n.t("base.ui.bus.editor.empty")
		and not _panel.empty_text().contains("!base.ui.")
		and _world.get_viewport().gui_get_focus_owner() == _panel.cancel_button()
		and _panel.last_announcement() == _world.i18n.t("base.ui.bus.editor.a11y_empty"),
		"empty.state"
	)
	_key(KEY_ESCAPE)
	_check(
		not _panel.is_open()
		and _world.get_viewport().gui_get_focus_owner() == _world.bus_edit_button,
		"empty.cancel_focus"
	)
	if not empty_ok:
		return _report(false, false, false, false, false, false, false, false)

	# --- fixture road and two committed lines ------------------------------
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		return _report(false, false, false, false, false, false, false, false)
	var add_one: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([182.0, 125.0, 198.0, 125.0]), 40, 600, 2.0
	)
	var add_two: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([186.0, 125.0, 194.0, 125.0]), 40, 600, 2.0
	)
	if not _check(
		bool(add_one.get("ok", false)) and bool(add_two.get("ok", false))
		and int(add_one.get("id", 0)) == 1 and int(add_two.get("id", 0)) == 2,
		"fixture.lines"
	):
		return _report(false, false, false, false, false, false, false, false)
	var initial: Dictionary = _world.core.transit_lines()
	var initial_line1: Dictionary = _line_row(initial, 1)
	var initial_line2: Dictionary = _line_row(initial, 2)
	_check(
		str(initial_line1.get("name", "x")) == ""
		and str(initial_line1.get("label", "")) == "Line 1"
		and str(initial_line2.get("name", "x")) == ""
		and str(initial_line2.get("label", "")) == "Line 2"
		and int(initial_line1.get("service_start_min", 0)) == -1
		and int(initial_line1.get("service_end_min", 0)) == -1
		and str(initial_line1.get("service_hours", "")) == "24h",
		"fixture.bridge_fields"
	)
	var initial_checksum := str(initial.get("checksum", ""))
	var initial_balance := float(_world.core.economy_state().get("balance", 0.0))
	var initial_game_seconds := float(_world._game_seconds)
	var open_checksum := str(_world.core.transit_state().get("checksum", ""))

	# --- button opens; deterministic list; keyboard selects line 2 ----------
	_world.bus_edit_button.grab_focus()
	_world.bus_edit_button.pressed.emit()
	_check(
		_panel.is_open()
		and _panel.line_count() == 2
		and _panel.line_ids() == [1, 2]
		and _panel.line_text(1).contains("Line 1")
		and _panel.line_text(2).contains("Line 2")
		and not _panel.empty_visible()
		and _panel.focused_id() == "line_1",
		"open.list"
	)
	_check(
		str(_world.core.transit_lines().get("checksum", "")) == initial_checksum,
		"open.readonly"
	)
	_key(KEY_DOWN)
	_check(_panel.focused_id() == "line_2", "select.focus_line2")
	_key(KEY_ENTER)
	_check(
		_panel.selected_line_id() == 2
		and _panel.field_text("headway") == "600"
		and _panel.field_text("capacity") == "40"
		and _panel.field_text("fare").is_valid_float()
		and absf(float(_panel.field_text("fare")) - 2.0) <= 1e-9
		and _panel.field_text("service_start") == ""
		and _panel.field_text("service_end") == "",
		"select.line2_fields"
	)

	# --- keyboard edit + Apply ----------------------------------------------
	_panel.set_field_text("name", "  Riverside Express  ")
	_panel.set_field_text("headway", "300")
	_panel.set_field_text("capacity", "60")
	_panel.set_field_text("fare", "2.5")
	_panel.set_field_text("service_start", "360")
	_panel.set_field_text("service_end", "1200")
	_check(_panel.focus_control("apply") and _panel.focused_id() == "apply", "apply.focus")
	_key(KEY_ENTER)
	var after_edit: Dictionary = _world.core.transit_lines()
	var edited_line1: Dictionary = _line_row(after_edit, 1)
	var edited_line2: Dictionary = _line_row(after_edit, 2)
	var name_ok := _check(
		not _panel.is_open()
		and str(edited_line2.get("name", "")) == "Riverside Express"
		and str(edited_line2.get("label", "")) == "Riverside Express"
		and str(edited_line1.get("name", "x")) == ""
		and str(edited_line1.get("label", "")) == "Line 1"
		and str(edited_line1.get("checksum", "")) == str(initial_line1.get("checksum", ""))
		and _world._game_seconds == initial_game_seconds
		and absf(float(_world.core.economy_state().get("balance", 0.0)) - initial_balance) <= 0.001,
		"name.applied"
	)
	var headway_ok := _check(
		int(edited_line2.get("headway_s", 0)) == 300,
		"headway.applied"
	)
	var capacity_ok := _check(
		int(edited_line2.get("capacity", 0)) == 60,
		"capacity.applied"
	)
	var fare_ok := _check(
		absf(float(edited_line2.get("fare", 0.0)) - 2.5) <= 1e-9,
		"fare.applied"
	)
	_check(
		int(edited_line2.get("service_start_min", 0)) == 360
		and int(edited_line2.get("service_end_min", 0)) == 1200
		and int(edited_line2.get("service_window_min", 0)) == 840
		and str(edited_line2.get("service_hours", "")) == "06:00-20:00",
		"schedule.applied"
	)
	var edit_checksum := str(after_edit.get("checksum", ""))
	_check(
		edit_checksum != initial_checksum
		and str(_world.core.transit_state().get("checksum", "")) == edit_checksum
		and _world.get_viewport().gui_get_focus_owner() == _world.bus_edit_button
		and _panel.last_announcement().contains("Riverside Express")
		and not _panel.last_announcement().contains("!base.ui."),
		"apply.close_focus_announce"
	)
	var overlay_lines: Array = _world.bus_overlay.lines()
	_check(
		overlay_lines.size() == 2
		and str((overlay_lines[1] as Dictionary).get("name", "")) == "Riverside Express"
		and str((overlay_lines[1] as Dictionary).get("label", "")) == "Riverside Express",
		"apply.overlay_cache"
	)
	_check(
		int(_world.core.transit_state().get("lines", 0)) == 2
		and bool(_world.core.transit_state().get("ok", false)),
		"apply.state_sane"
	)

	# --- persistence: save JSON and fresh core reload ------------------------
	var save_result: Dictionary = _world.core.world_save(ProjectSettings.globalize_path(SAVE_PATH))
	var saved_ok := _check(bool(save_result.get("ok", false)), "persist.save")
	var saved_text := FileAccess.get_file_as_string(SAVE_PATH)
	_check(
		saved_ok
		and saved_text.contains("\"name\": \"Riverside Express\"")
		and saved_text.contains("\"headway_s\": 300")
		and saved_text.contains("\"vehicle_capacity\": 60")
		and saved_text.contains("\"service_start_min\": 360")
		and saved_text.contains("\"service_end_min\": 1200"),
		"persist.saved_fields"
	)
	var fresh = TownsmithCore.new()
	var loaded: Dictionary = fresh.world_load(ProjectSettings.globalize_path(SAVE_PATH), SEED)
	var fresh_lines: Dictionary = fresh.transit_lines()
	var fresh_line2: Dictionary = _line_row(fresh_lines, 2)
	var persist_ok := _check(
		bool(loaded.get("ok", false))
		and str(fresh_line2.get("name", "")) == "Riverside Express"
		and int(fresh_line2.get("headway_s", 0)) == 300
		and int(fresh_line2.get("capacity", 0)) == 60
		and absf(float(fresh_line2.get("fare", 0.0)) - 2.5) <= 1e-9
		and int(fresh_line2.get("service_start_min", 0)) == 360
		and int(fresh_line2.get("service_end_min", 0)) == 1200
		and str(fresh_line2.get("service_hours", "")) == "06:00-20:00"
		and str(fresh_lines.get("checksum", "")) == edit_checksum,
		"persist.fresh_reload"
	)
	var live_reload: Dictionary = _world.core.world_load(
		ProjectSettings.globalize_path(SAVE_PATH), SEED
	)
	_world._refresh_bus_overlay(true)
	var reloaded_line2: Dictionary = _line_row(_world.core.transit_lines(), 2)
	_check(
		bool(live_reload.get("ok", false))
		and str(reloaded_line2.get("name", "")) == "Riverside Express"
		and int(reloaded_line2.get("headway_s", 0)) == 300
		and int(reloaded_line2.get("capacity", 0)) == 60
		and absf(float(reloaded_line2.get("fare", 0.0)) - 2.5) <= 1e-9
		and int(reloaded_line2.get("service_start_min", 0)) == 360
		and int(reloaded_line2.get("service_end_min", 0)) == 1200,
		"persist.live_reload"
	)

	# --- refusals leave the store untouched and keep the panel open ---------
	_world.bus_edit_button.grab_focus()
	_world._open_bus_line_editor()
	var refusal_baseline := str(_world.core.transit_lines().get("checksum", ""))
	var refusal_world_baseline := str(_world.core.world_placement_checksum())
	_refusal_baseline = refusal_baseline
	var refuse_ok := _check(
		_panel.is_open() and _panel.selected_line_id() == 1,
		"refuse.open_line1"
	)
	refuse_ok = _try_refusal("name", "bad\nname", 600, 40, 2.0, "invalid_name") and refuse_ok
	refuse_ok = _try_refusal(
		"name", "x".repeat(49), 600, 40, 2.0, "name_too_long"
	) and refuse_ok
	refuse_ok = _try_refusal("capacity", "", 600, 0, 2.0, "invalid_capacity") and refuse_ok
	refuse_ok = _try_refusal("headway", "", 1, 40, 2.0, "invalid_headway") and refuse_ok
	refuse_ok = _try_refusal("fare", "", 600, 40, -1.0, "invalid_fare") and refuse_ok
	_panel.set_field_text("name", "")
	_panel.set_field_text("headway", "600")
	_panel.set_field_text("capacity", "40")
	_panel.set_field_text("fare", "2.0")
	_panel.set_field_text("service_start", "600")
	_panel.set_field_text("service_end", "300")
	_panel.focus_control("apply")
	_key(KEY_ENTER)
	refuse_ok = _check(
		_panel.is_open()
		and _panel.last_error_code() == "invalid_service_window"
		and str(_world.core.transit_lines().get("checksum", "")) == refusal_baseline,
		"refuse.invalid_service_window"
	) and refuse_ok
	_panel.set_field_text("service_start", "600")
	_panel.set_field_text("service_end", "")
	_panel.focus_control("apply")
	_key(KEY_ENTER)
	refuse_ok = _check(
		_panel.is_open()
		and _panel.last_error_code() == "incomplete_service_window"
		and str(_world.core.transit_lines().get("checksum", "")) == refusal_baseline,
		"refuse.incomplete_service_window"
	) and refuse_ok
	_panel.set_field_text("service_start", "")
	_panel.set_field_text("service_end", "")
	# Local parse errors and no-op edits never reach the bridge either.
	_panel.set_field_text("name", "")
	_panel.set_field_text("headway", "abc")
	_panel.set_field_text("capacity", "40")
	_panel.set_field_text("fare", "2.0")
	_panel.set_field_text("service_start", "")
	_panel.set_field_text("service_end", "")
	_panel.focus_control("apply")
	_key(KEY_ENTER)
	refuse_ok = _check(
		_panel.is_open() and _panel.last_error_code() == "invalid_headway",
		"refuse.local_parse"
	) and refuse_ok
	_panel.set_field_text("headway", "600")
	_panel.set_field_text("fare", "2.0")
	_panel.focus_control("apply")
	_key(KEY_ENTER)
	refuse_ok = _check(
		_panel.is_open() and _panel.last_error_code() == "no_changes",
		"refuse.no_changes"
	) and refuse_ok
	_check(
		str(_world.core.transit_lines().get("checksum", "")) == refusal_baseline
		and str(_world.core.world_placement_checksum()) == refusal_world_baseline
		and _panel.is_open(),
		"refuse.no_mutation"
	)

	# --- cancel discards pending edits, restores focus ----------------------
	_panel.set_field_text("name", "Discarded Name")
	_panel.set_field_text("headway", "120")
	_panel.set_field_text("service_start", "60")
	_panel.set_field_text("service_end", "180")
	_key(KEY_ESCAPE)
	_check(
		not _panel.is_open()
		and _world.get_viewport().gui_get_focus_owner() == _world.bus_edit_button
		and str(_world.core.transit_lines().get("checksum", "")) == refusal_baseline
		and bool(_panel.last_result().get("cancelled", false))
		and not str(_panel.last_announcement()).contains("!base.ui."),
		"cancel.discard_focus"
	)
	_world._open_bus_line_editor()
	_check(
		_panel.is_open()
		and _panel.field_text("name") == ""
		and _panel.field_text("headway") == "600"
		and _panel.field_text("service_start") == ""
		and _panel.field_text("service_end") == "",
		"cancel.fields_restored"
	)
	_key(KEY_ESCAPE)

	# --- pad path: step service fields, apply, then cancel ------------------
	_world.bus_edit_button.grab_focus()
	_world._open_bus_line_editor()
	var pad_ok := _check(
		_panel.is_open() and _panel.focused_id() == "line_1",
		"pad.open_focus"
	)
	pad_ok = _world._dispatch_gamepad("ui_down") and pad_ok  # line 2
	pad_ok = _world._dispatch_gamepad("ui_down") and pad_ok  # name
	pad_ok = _world._dispatch_gamepad("ui_down") and pad_ok  # headway
	pad_ok = _check(_panel.focused_id() == "headway", "pad.headway_focus") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_right") and pad_ok
	pad_ok = _check(_panel.field_text("headway") == "660", "pad.headway_step") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_down") and pad_ok  # capacity
	pad_ok = _world._dispatch_gamepad("ui_right") and pad_ok
	pad_ok = _check(_panel.field_text("capacity") == "45", "pad.capacity_step") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_down") and pad_ok  # fare
	pad_ok = _world._dispatch_gamepad("ui_right") and pad_ok
	pad_ok = _check(absf(float(_panel.field_text("fare")) - 2.5) <= 1e-9, "pad.fare_step") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_down") and pad_ok  # service_start
	pad_ok = _check(_panel.focused_id() == "service_start", "pad.start_focus") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_right") and pad_ok
	pad_ok = _check(_panel.field_text("service_start") == "30", "pad.start_step") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_down") and pad_ok  # service_end
	pad_ok = _check(_panel.focused_id() == "service_end", "pad.end_focus") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_left") and pad_ok
	pad_ok = _check(_panel.field_text("service_end") == "1410", "pad.end_step") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_down") and pad_ok  # apply
	pad_ok = _check(_panel.focused_id() == "apply", "pad.apply_focus") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_accept") and pad_ok
	var pad_line1: Dictionary = _line_row(_world.core.transit_lines(), 1)
	pad_ok = _check(
		not _panel.is_open()
		and int(pad_line1.get("headway_s", 0)) == 660
		and int(pad_line1.get("capacity", 0)) == 45
		and absf(float(pad_line1.get("fare", 0.0)) - 2.5) <= 1e-9
		and int(pad_line1.get("service_start_min", 0)) == 30
		and int(pad_line1.get("service_end_min", 0)) == 1410
		and int(pad_line1.get("service_window_min", 0)) == 1380
		and _world.get_viewport().gui_get_focus_owner() == _world.bus_edit_button,
		"pad.applied_focus"
	) and pad_ok
	var pad_baseline := str(_world.core.transit_lines().get("checksum", ""))
	_world.bus_edit_button.grab_focus()
	_world._open_bus_line_editor()
	pad_ok = _world._dispatch_gamepad("ui_cancel") and pad_ok
	pad_ok = _check(
		not _panel.is_open()
		and str(_world.core.transit_lines().get("checksum", "")) == pad_baseline
		and _world.get_viewport().gui_get_focus_owner() == _world.bus_edit_button,
		"pad.cancel"
	) and pad_ok

	# --- reduced motion, photo mode, EN/DE, a11y ---------------------------
	var motion_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	_world._open_bus_line_editor()
	var reduced_ok := _check(
		_panel.is_open()
		and _panel.open_instant()
		and not _panel.uses_tween()
		and is_equal_approx(_panel.panel_node().modulate.a, 1.0),
		"reduced.instant"
	)
	_key(KEY_ESCAPE)
	MenuSettings.apply_reduced_motion(motion_before)
	_world.bus_edit_button.grab_focus()
	_world._open_bus_line_editor()
	var entered_photo: bool = _world._enter_photo_mode()
	var photo_ok := _check(
		entered_photo
		and not _panel.is_open()
		and not _world.bus_edit_button.visible,
		"photo.hidden"
	)
	_world._exit_photo_mode()
	photo_ok = _check(
		_world.bus_edit_button.visible and not _panel.is_open(),
		"photo.restored"
	) and photo_ok

	_world.bus_edit_button.grab_focus()
	_world._open_bus_line_editor()
	_check(_panel.is_open() and _panel.selected_line_id() == 1, "i18n.open")
	var en_title: String = _panel.title_text()
	var en_apply: String = _panel.apply_text()
	var en_cancel: String = _panel.cancel_text()
	var en_hint: String = _panel.hint_text()
	var en_empty: String = _panel.empty_text()
	var a11y_en := _check_a11y(_panel, "en")
	_world.i18n.set_locale("de")
	_world._refresh_bus_edit_button()
	var de_ok := _check(
		_panel.title_text() != en_title
		and _panel.apply_text() != en_apply
		and _panel.cancel_text() != en_cancel
		and _panel.hint_text() != en_hint
		and _panel.empty_text() != en_empty
		and not _panel.title_text().contains("!base.ui.")
		and not _panel.apply_text().contains("!base.ui.")
		and not _panel.hint_text().contains("!base.ui.")
		and Design.button_label(_world.bus_edit_button) == _world.i18n.t("base.ui.bus.editor.button")
		and not Design.button_label(_world.bus_edit_button).contains("!base.ui."),
		"i18n.de_labels"
	)
	var a11y_de := _check_a11y(_panel, "de")
	_world.i18n.set_locale("en")
	_world._refresh_bus_edit_button()
	var en_restore := _check(
		_panel.title_text() == en_title and _panel.apply_text() == en_apply,
		"i18n.en_restore"
	)
	_key(KEY_ESCAPE)
	_check(
		_world.get_viewport().gui_get_focus_owner() == _world.bus_edit_button,
		"i18n.close_focus"
	)
	var i18n_ok := _check(
		de_ok and en_restore and a11y_en and a11y_de,
		"i18n.all"
	)
	_remove(SAVE_PATH)
	_check(reduced_ok and photo_ok, "motion.photo_flags")
	_report(
		name_ok, headway_ok, capacity_ok, fare_ok,
		persist_ok, refuse_ok, pad_ok, i18n_ok
	)


func _try_refusal(
	field: String,
	name: String,
	headway_s: int,
	capacity: int,
	fare: float,
	expected_code: String
) -> bool:
	_panel.set_field_text("name", name)
	_panel.set_field_text("headway", str(headway_s))
	_panel.set_field_text("capacity", str(capacity))
	_panel.set_field_text("fare", str(fare))
	_panel.focus_control("apply")
	_key(KEY_ENTER)
	return _check(
		_panel.is_open()
		and _panel.last_error_code() == expected_code
		and _panel.status_kind() == "error"
		and not _panel.status_text().is_empty()
		and _panel.last_announcement() == _panel.status_text()
		and not _panel.status_text().contains("!base.ui.")
		and str(_world.core.transit_lines().get("checksum", "")) == _refusal_baseline
		and _snapshot_ok(),
		"refuse.%s" % expected_code
	)


func _snapshot_ok() -> bool:
	# The refusal path never changes the committed line values.
	var row: Dictionary = _line_row(_world.core.transit_lines(), 1)
	return (
		str(row.get("name", "x")) == ""
		and int(row.get("headway_s", 0)) == 600
		and int(row.get("capacity", 0)) == 40
		and absf(float(row.get("fare", 0.0)) - 2.0) <= 1e-9
		and int(row.get("service_start_min", 0)) == -1
		and int(row.get("service_end_min", 0)) == -1
	)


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
	name_ok: bool,
	headway_ok: bool,
	capacity_ok: bool,
	fare_ok: bool,
	persist_ok: bool,
	refuse_ok: bool,
	pad_ok: bool,
	i18n_ok: bool
) -> void:
	var flags := {
		"name": 1 if name_ok else 0,
		"headway": 1 if headway_ok else 0,
		"capacity": 1 if capacity_ok else 0,
		"fare": 1 if fare_ok else 0,
		"persist": 1 if persist_ok else 0,
		"refuse": 1 if refuse_ok else 0,
		"pad": 1 if pad_ok else 0,
		"i18n": 1 if i18n_ok else 0,
	}
	if _failures.is_empty():
		print(
			"TRANSIT_LINE_EDIT status=ok checks=%d name=%d headway=%d capacity=%d fare=%d persist=%d refuse=%d pad=%d i18n=%d"
			% [
				_checks,
				flags["name"],
				flags["headway"],
				flags["capacity"],
				flags["fare"],
				flags["persist"],
				flags["refuse"],
				flags["pad"],
				flags["i18n"],
			]
		)
		print("TRANSIT_LINE_EDIT_SMOKE status=ok")
		get_tree().quit(0)
		return
	push_error("Bus line editor smoke failed: " + ", ".join(_failures))
	print("TRANSIT_LINE_EDIT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	print("TRANSIT_LINE_EDIT_SMOKE status=error")
	get_tree().quit(1)
