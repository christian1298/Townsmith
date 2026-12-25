extends Node

## Headless contract for deleting committed bus lines from the in-game editor
## (docs/02, docs/56, docs/101 follow-up).
##
## Boots the real `world_placement.tscn` and exercises:
##   - Cancel-first Delete control and confirmation; Esc/B/Cancel/pad cancel
##     never mutate or close the modal and restore focus to Delete;
##   - confirmed deletion of a non-last line through the bridge
##     `transit_remove_line`, exact 2500 refund, status/announcement, list and
##     selection refresh, focus on the next row, cache/dirty/overlay refresh;
##   - save JSON and fresh core reload determinism after deletion;
##   - stale id, unknown id, read-only, photo-mode and bridge-error refusals
##     with no extra mutation/refund, no close, and focus retained;
##   - deleting the last line shows the honest empty state and restores Cancel;
##   - keyboard and pad confirmation/cancel, EN/DE parity, bounded a11y and
##     reduced-motion (no tween).
##
## Prints exactly:
##   BUS_LINE_DELETE status=ok checks=<n> cancel=1 confirm=1 refund=1 refresh=1 last=1 refuse=1 focus=1 pad=1 save=1 i18n=1 motion=1
##   BUS_LINE_DELETE_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const Design = preload("res://ui_theme.gd")

const SEED := 2026
const SAVE_PATH := "user://bus_line_delete_smoke.json"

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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_reduced_motion(false)
	_panel = _world.bus_line_editor
	if not _check(_panel != null and _world.bus_edit_button != null, "setup.panel"):
		return _report(false, false, false, false, false, false, false, false, false, false, false)
	if not _check(
		not _panel.is_open()
		and _world.bus_edit_button.focus_mode == Control.FOCUS_ALL
		and _world.bus_edit_button.is_visible_in_tree()
		and not str(_world.bus_edit_button.accessibility_name).is_empty(),
		"setup.button"
	):
		return _report(false, false, false, false, false, false, false, false, false, false, false)

	# --- fixture: road + three committed lines (one named) ------------------
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		return _report(false, false, false, false, false, false, false, false, false, false, false)
	var add_one: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([182.0, 125.0, 198.0, 125.0]), 40, 600, 2.0
	)
	var add_two: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([186.0, 125.0, 194.0, 125.0]), 40, 600, 2.0
	)
	var add_three: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([184.0, 125.0, 196.0, 125.0]), 40, 600, 2.0
	)
	var named: Dictionary = _world.core.transit_update_line(
		SEED, 2, "Riverside Express", 40, 600, 2.0
	)
	if not _check(
		bool(add_one.get("ok", false)) and bool(add_two.get("ok", false))
		and bool(add_three.get("ok", false))
		and int(add_one.get("id", 0)) == 1 and int(add_two.get("id", 0)) == 2
		and int(add_three.get("id", 0)) == 3 and bool(named.get("ok", false)),
		"fixture.lines"
	):
		return _report(false, false, false, false, false, false, false, false, false, false, false)
	var initial_lines: Dictionary = _world.core.transit_lines()
	var initial_balance := float(_world.core.economy_state().get("balance", 0.0))
	var initial_checksum := str(initial_lines.get("checksum", ""))
	var initial_placement_checksum := str(_world.core.world_placement_checksum())
	var initial_game_seconds := float(_world._game_seconds)
	var refund_text: String = _world.i18n.format_float(2500.0, 0)

	# --- open editor, select line 2 ----------------------------------------
	_world.bus_edit_button.grab_focus()
	_world.bus_edit_button.pressed.emit()
	var open_ok := _check(
		_panel.is_open()
		and _panel.line_count() == 3
		and _panel.line_ids() == [1, 2, 3]
		and _panel.focused_id() == "line_1"
		and _panel.delete_button().focus_mode == Control.FOCUS_ALL
		and not str(_panel.delete_button().accessibility_name).is_empty()
		and not str(_panel.delete_button().accessibility_description).is_empty()
		and _panel.delete_text() == _world.i18n.t("base.ui.bus.editor.delete")
		and str(_world.core.transit_lines().get("checksum", "")) == initial_checksum,
		"open.list_delete"
	)
	_key(KEY_DOWN)
	_key(KEY_ENTER)
	check_line2_selected()
	var focus_delete_ok := _check(
		_panel.focus_control("delete") and _panel.focused_id() == "delete",
		"focus.delete_control"
	)

	# --- cancel-first confirmation: Esc / B / Enter / pad cancel ------------
	var cancel_ok := _check(
		_panel.is_open() and not _panel.confirm_visible() and _panel.confirm_line_id() == -1,
		"cancel.idle"
	)
	_key(KEY_ENTER)  # Delete opens confirmation, focus defaults to Cancel.
	cancel_ok = _check(
		_panel.is_open() and _panel.confirm_visible()
		and _panel.confirm_line_id() == 2
		and _panel.focused_id() == "confirm_cancel"
		and _panel.confirm_text().contains("2")
		and _panel.confirm_text().contains("Riverside Express")
		and _panel.confirm_text().contains(refund_text)
		and _panel.confirm_text().contains("50")
		and not _panel.confirm_text().contains("!base.ui.")
		and not _panel.confirm_delete_text().is_empty()
		and not _panel.confirm_cancel_text().is_empty()
		and not _panel.confirm_delete_button().disabled
		and _panel.confirm_delete_button().focus_mode == Control.FOCUS_ALL
		and _panel.confirm_cancel_button().focus_mode == Control.FOCUS_ALL
		and _snapshot_unchanged(initial_checksum, initial_balance),
		"cancel.confirm_defaults_cancel"
	) and cancel_ok
	_key(KEY_ESCAPE)
	var cancel_meta: Dictionary = _panel.last_result()
	cancel_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "delete"
		and bool(cancel_meta.get("cancelled", false))
		and not bool(cancel_meta.get("ok", true))
		and _panel.last_error_code() == ""
		and _panel.status_kind() == "info"
		and _panel.status_text() == _world.i18n.t("base.ui.bus.editor.delete_cancelled")
		and _panel.last_announcement() == _panel.status_text()
		and not _panel.status_text().contains("!base.ui.")
		and _snapshot_unchanged(initial_checksum, initial_balance),
		"cancel.esc_no_mutation_focus"
	) and cancel_ok
	_key(KEY_ENTER)
	_key(KEY_B)
	cancel_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "delete"
		and bool(_panel.last_result().get("cancelled", false))
		and _snapshot_unchanged(initial_checksum, initial_balance),
		"cancel.b_no_mutation_focus"
	) and cancel_ok
	_key(KEY_ENTER)
	_key(KEY_ENTER)  # Default Cancel button activates without deleting.
	cancel_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "delete"
		and _snapshot_unchanged(initial_checksum, initial_balance),
		"cancel.enter_cancel"
	) and cancel_ok

	# --- pad cancel path; ring includes Delete and confirmation buttons -----
	var pad_ok := _check(_panel.focused_id() == "delete", "pad.delete_focus")
	pad_ok = _world._dispatch_gamepad("ui_accept") and pad_ok
	pad_ok = _check(
		_panel.confirm_visible() and _panel.focused_id() == "confirm_cancel",
		"pad.confirm_default_cancel"
	) and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_right") and pad_ok
	pad_ok = _check(_panel.focused_id() == "confirm_delete", "pad.confirm_delete_focus") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_left") and pad_ok
	pad_ok = _check(_panel.focused_id() == "confirm_cancel", "pad.confirm_cancel_focus") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_cancel") and pad_ok
	pad_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "delete"
		and _snapshot_unchanged(initial_checksum, initial_balance),
		"pad.cancel_focus"
	) and pad_ok
	_key(KEY_ENTER)
	pad_ok = _world._dispatch_gamepad("ui_down") and pad_ok
	pad_ok = _check(_panel.focused_id() == "confirm_delete", "pad.confirm_delete_down") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_up") and pad_ok
	pad_ok = _check(_panel.focused_id() == "confirm_cancel", "pad.confirm_cancel_up") and pad_ok
	pad_ok = _world._dispatch_gamepad("ui_accept") and pad_ok
	pad_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "delete"
		and _snapshot_unchanged(initial_checksum, initial_balance),
		"pad.accept_cancel"
	) and pad_ok

	# --- confirm deletes non-last line 2: authoritative refund + refresh ----
	var balance_before := float(_world.core.economy_state().get("balance", 0.0))
	var checksum_before := str(_world.core.transit_lines().get("checksum", ""))
	check_line2_selected()
	_panel.focus_control("delete")
	_key(KEY_ENTER)
	_key(KEY_TAB)
	var confirm_tab_ok := _check(
		_panel.focused_id() == "confirm_delete", "confirm.tab_to_delete"
	)
	_key(KEY_ENTER)
	var after_delete: Dictionary = _world.core.transit_lines()
	var delete_checksum := str(after_delete.get("checksum", ""))
	var balance_after := float(_world.core.economy_state().get("balance", 0.0))
	var delete_result: Dictionary = _panel.last_result()
	var refund_delta := balance_after - balance_before
	var refund_ok := _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.line_count() == 2 and _panel.line_ids() == [1, 3]
		and _panel.selected_line_id() == 3
		and _panel.focused_id() == "line_3"
		and _panel.field_text("name") == ""
		and _panel.field_text("headway") == "600"
		and _panel.field_text("capacity") == "40"
		and absf(float(_panel.field_text("fare")) - 2.0) <= 1e-9
		and _panel.last_error_code() == ""
		and _panel.status_kind() == "ok"
		and _panel.status_text() == _panel.last_announcement()
		and _panel.status_text().contains("2")
		and _panel.status_text().contains("Riverside Express")
		and _panel.status_text().contains(refund_text)
		and not _panel.status_text().contains("!base.ui.")
		and _panel.last_announcement_kind() == "deleted"
		and bool(delete_result.get("ok", false))
		and int(delete_result.get("id", 0)) == 2
		and int(delete_result.get("deleted_id", 0)) == 2
		and absf(float(delete_result.get("refund", 0.0)) - 2500.0) <= 1e-9
		and str(delete_result.get("checksum", "")) == delete_checksum
		and int(delete_result.get("lines", -1)) == 2,
		"confirm.delete_status_focus"
	)
	refund_ok = _check(
		absf(refund_delta - 2500.0) <= 0.01
		and int(after_delete.get("count", 0)) == 2
		and _line_ids(after_delete) == [1, 3]
		and _line_row(after_delete, 2).is_empty()
		and checksum_before != delete_checksum,
		"refund.authoritative_once"
	) and refund_ok
	var refresh_ok := _check(
		str(_world.bus_lines_cache.get("checksum", "")) == delete_checksum
		and _line_ids(_world.bus_lines_cache) == [1, 3]
		and not _world.bus_lines_dirty
		and _world.bus_overlay.lines().size() == 2
		and str(_world.core.world_placement_checksum()) == initial_placement_checksum
		and _world._game_seconds == initial_game_seconds,
		"refresh.cache_overlay_flags"
	)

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
	save_ok = _check(
		bool(save_again.get("ok", false))
		and bool(loaded.get("ok", false))
		and saved_text == saved_text_again
		and not saved_text.contains("Riverside Express")
		and str(fresh_lines.get("checksum", "")) == delete_checksum
		and _line_ids(fresh_lines) == [1, 3]
		and _line_row(fresh_lines, 2).is_empty()
		and absf(float(fresh_economy.get("balance", 0.0)) - balance_after) <= 0.01,
		"save.reload_deterministic"
	) and save_ok

	# --- stale id refusal: external removal is not refunded twice -----------
	var external: Dictionary = _world.core.transit_remove_line(SEED, 3)
	var external_balance := float(_world.core.economy_state().get("balance", 0.0))
	var external_checksum := str(_world.core.transit_lines().get("checksum", ""))
	var refuse_ok := _check(
		bool(external.get("ok", false))
		and absf((external_balance - balance_after) - 2500.0) <= 0.01
		and _panel.line_ids() == [1, 3],
		"refuse.fixture_external_remove"
	)
	_panel.focus_control("delete")
	_key(KEY_ENTER)
	_key(KEY_TAB)
	_key(KEY_ENTER)
	refuse_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.line_count() == 1 and _panel.line_ids() == [1]
		and _panel.selected_line_id() == 1
		and _panel.focused_id() == "line_1"
		and _panel.last_error_code() == "stale_id"
		and _panel.status_kind() == "error"
		and _panel.last_result().get("error_code", "") == "stale_id"
		and _panel.status_text().contains("3")
		and _panel.status_text() == _panel.last_announcement()
		and not _panel.status_text().contains("!base.ui.")
		and str(_world.core.transit_lines().get("checksum", "")) == external_checksum
		and absf(float(_world.core.economy_state().get("balance", 0.0)) - external_balance) <= 0.01
		and str(_world.bus_lines_cache.get("checksum", "")) == external_checksum
		and not _world.bus_lines_dirty,
		"refuse.stale_no_double_refund_refresh_focus"
	) and refuse_ok

	# --- unknown id, read-only and photo refusal ----------------------------
	var before_refuse_checksum := str(_world.core.transit_lines().get("checksum", ""))
	var before_refuse_balance := float(_world.core.economy_state().get("balance", 0.0))
	_world._on_bus_line_editor_delete({"id": 999, "action": "delete"})
	refuse_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.last_error_code() == "unknown_id"
		and _panel.status_kind() == "error"
		and _panel.status_text().contains("unknown_id")
		and _panel.status_text() == _panel.last_announcement()
		and not _panel.status_text().contains("!base.ui.")
		and _panel.line_ids() == [1]
		and _panel.focused_id() == "line_1"
		and str(_world.core.transit_lines().get("checksum", "")) == before_refuse_checksum
		and absf(float(_world.core.economy_state().get("balance", 0.0)) - before_refuse_balance) <= 0.01,
		"refuse.unknown_id"
	) and refuse_ok

	_panel.focus_control("delete")
	_key(KEY_ENTER)
	_world.mode = "architect"
	_key(KEY_RIGHT)
	_key(KEY_ENTER)
	_world.mode = "mayor"
	refuse_ok = _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "delete"
		and _panel.last_error_code() == "read_only"
		and _panel.status_kind() == "error"
		and _panel.status_text() == _world.i18n.t("base.ui.bus.editor.delete_readonly")
		and _panel.last_announcement() == _panel.status_text()
		and not _panel.status_text().contains("!base.ui.")
		and _panel.line_ids() == [1]
		and str(_world.core.transit_lines().get("checksum", "")) == before_refuse_checksum
		and absf(float(_world.core.economy_state().get("balance", 0.0)) - before_refuse_balance) <= 0.01,
		"refuse.read_only_focus"
	) and refuse_ok

	_panel.focus_control("delete")
	_key(KEY_ENTER)
	_world.photo_mode.set("_active", true)
	_key(KEY_RIGHT)
	_key(KEY_ENTER)
	var photo_refused := _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "delete"
		and _panel.last_error_code() == "photo_mode"
		and _panel.status_kind() == "error"
		and _panel.status_text() == _world.i18n.t("base.ui.bus.editor.delete_photo")
		and _panel.last_announcement() == _panel.status_text()
		and not _panel.status_text().contains("!base.ui.")
		and _panel.line_ids() == [1]
		and str(_world.core.transit_lines().get("checksum", "")) == before_refuse_checksum
		and absf(float(_world.core.economy_state().get("balance", 0.0)) - before_refuse_balance) <= 0.01,
		"refuse.photo_mode_focus"
	)
	_world.photo_mode.set("_active", false)
	refuse_ok = photo_refused and refuse_ok

	# --- delete the last line: honest empty state + save --------------------
	var last_balance_before := float(_world.core.economy_state().get("balance", 0.0))
	_panel.focus_control("delete")
	_key(KEY_ENTER)
	_key(KEY_RIGHT)
	_key(KEY_ENTER)
	var after_last: Dictionary = _world.core.transit_lines()
	var last_balance_after := float(_world.core.economy_state().get("balance", 0.0))
	var last_result: Dictionary = _panel.last_result()
	var last_ok := _check(
		_panel.is_open() and not _panel.confirm_visible()
		and _panel.line_count() == 0 and _panel.line_ids().is_empty()
		and _panel.selected_line_id() == -1
		and _panel.empty_visible()
		and _panel.empty_text() == _world.i18n.t("base.ui.bus.editor.empty")
		and not _panel.empty_text().contains("!base.ui.")
		and _panel.field_text("name") == ""
		and _panel.field_text("headway") == ""
		and _panel.field_text("capacity") == ""
		and _panel.field_text("fare") == ""
		and _panel.focused_id() == "cancel"
		and _world.get_viewport().gui_get_focus_owner() == _panel.cancel_button()
		and _panel.last_error_code() == ""
		and _panel.status_kind() == "ok"
		and _panel.status_text() == _panel.last_announcement()
		and _panel.status_text().contains("1")
		and _panel.status_text().contains("Line 1")
		and _panel.status_text().contains(refund_text)
		and not _panel.status_text().contains("!base.ui.")
		and bool(last_result.get("ok", false))
		and int(last_result.get("deleted_id", 0)) == 1
		and absf(float(last_result.get("refund", 0.0)) - 2500.0) <= 1e-9
		and str(last_result.get("checksum", "")) == str(after_last.get("checksum", ""))
		and int(last_result.get("lines", -1)) == 0,
		"last.empty_state_status_focus"
	)
	last_ok = _check(
		absf((last_balance_after - last_balance_before) - 2500.0) <= 0.01
		and int(after_last.get("count", 0)) == 0
		and int(_world.core.transit_state().get("lines", -1)) == 0
		and str(_world.bus_lines_cache.get("checksum", "x")) == str(after_last.get("checksum", ""))
		and _world.bus_overlay.lines().is_empty()
		and not _world.bus_lines_dirty,
		"last.refund_empty_overlay"
	) and last_ok
	var last_save: Dictionary = _world.core.world_save(
		ProjectSettings.globalize_path(SAVE_PATH)
	)
	var fresh_empty = TownsmithCore.new()
	var loaded_empty: Dictionary = fresh_empty.world_load(
		ProjectSettings.globalize_path(SAVE_PATH), SEED
	)
	var fresh_empty_lines: Dictionary = fresh_empty.transit_lines()
	save_ok = _check(
		bool(last_save.get("ok", false)) and bool(loaded_empty.get("ok", false))
		and not bool(fresh_empty_lines.get("open", true))
		and int(fresh_empty_lines.get("count", -1)) == 0
		and _line_ids(fresh_empty_lines).is_empty()
		and str(fresh_empty_lines.get("checksum", "")) == "0000000000000000"
		and absf(float(fresh_empty.economy_state().get("balance", 0.0)) - last_balance_after) <= 0.01,
		"save.last_empty_reload"
	) and save_ok

	# --- bridge failure refusal (foreign-seed treasury) ---------------------
	_key(KEY_ESCAPE)
	var closed_ok := _check(
		not _panel.is_open()
		and _world.get_viewport().gui_get_focus_owner() == _world.bus_edit_button,
		"focus.close_restore"
	)
	var add_four: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([182.0, 125.0, 198.0, 125.0]), 40, 600, 2.0
	)
	var reopened: bool = _world._open_bus_line_editor()
	var bridge_ok := _check(
		bool(add_four.get("ok", false)) and int(add_four.get("id", 0)) == 4
		and reopened and _panel.line_ids() == [4]
		and _panel.selected_line_id() == 4,
		"bridge.fixture_line4"
	)
	var bridge_checksum := str(_world.core.transit_lines().get("checksum", ""))
	var bridge_balance := float(_world.core.economy_state().get("balance", 0.0))
	_world.core.economy_clear()
	var foreign: Dictionary = _world.core.economy_tick(SEED + 1, 0.0)
	if not bool(foreign.get("ok", true)):
		_world.core.economy_clear()
		foreign = _world.core.economy_borrow(SEED + 1, 100.0)
	if not bool(foreign.get("ok", true)):
		_world.core.economy_clear()
		foreign = _world.core.economy_set_taxes(SEED + 1, 9.0, 9.0)
	var foreign_ok := bool(foreign.get("ok", false))
	_panel.focus_control("delete")
	_key(KEY_ENTER)
	_key(KEY_RIGHT)
	_key(KEY_ENTER)
	bridge_ok = _check(
		foreign_ok and _panel.is_open() and not _panel.confirm_visible()
		and _panel.focused_id() == "delete"
		and _panel.line_ids() == [4]
		and _panel.last_error_code() == "seed_mismatch"
		and _panel.status_kind() == "error"
		and _panel.last_result().get("error_code", "") == "seed_mismatch"
		and _panel.status_text() == _panel.last_announcement()
		and _panel.status_text().contains("seed_mismatch")
		and not _panel.status_text().contains("!base.ui.")
		and str(_world.core.transit_lines().get("checksum", "")) == bridge_checksum
		and _line_ids(_world.core.transit_lines()) == [4],
		"refuse.bridge_failure"
	) and bridge_ok
	refuse_ok = refuse_ok and bridge_ok

	# --- EN/DE parity + bounded a11y + reduced motion -----------------------
	var motion_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var motion_ok := _check(
		_panel.open_instant() and not _panel.uses_tween()
		and is_equal_approx(_panel.panel_node().modulate.a, 1.0),
		"motion.instant_no_tween"
	)
	MenuSettings.apply_reduced_motion(motion_before)
	_panel.focus_control("delete")
	_key(KEY_ENTER)
	var en_delete: String = _panel.delete_text()
	var en_confirm_delete: String = _panel.confirm_delete_text()
	var en_confirm_cancel: String = _panel.confirm_cancel_text()
	var en_confirm_text: String = _panel.confirm_text()
	var a11y_en := _check_a11y(_panel, "en")
	var en_pseudo_ok := _check(
		_pseudo_length(en_delete) <= 120
		and _pseudo_length(en_confirm_delete) <= 120
		and _pseudo_length(en_confirm_cancel) <= 120
		and _pseudo_length(en_confirm_text) <= 120
		and en_confirm_text.contains("4") and en_confirm_text.contains("Line 4")
		and en_confirm_text.contains(refund_text)
		and en_confirm_text.contains("50"),
		"i18n.en_confirm"
	)
	_key(KEY_ESCAPE)
	_world.i18n.set_locale("de")
	_world._refresh_bus_edit_button()
	var de_delete: String = _panel.delete_text()
	var de_confirm_delete: String = _panel.confirm_delete_text()
	var de_confirm_cancel: String = _panel.confirm_cancel_text()
	_panel.focus_control("delete")
	_key(KEY_ENTER)
	var de_confirm_text: String = _panel.confirm_text()
	var a11y_de := _check_a11y(_panel, "de")
	var de_refund_text: String = _world.i18n.format_float(2500.0, 0)
	var de_ok := _check(
		de_delete != en_delete
		and de_confirm_delete != en_confirm_delete
		and de_confirm_cancel != en_confirm_cancel
		and de_confirm_text != en_confirm_text
		and not de_delete.contains("!base.ui.")
		and not de_confirm_delete.contains("!base.ui.")
		and not de_confirm_cancel.contains("!base.ui.")
		and not de_confirm_text.contains("!base.ui.")
		and de_confirm_text.contains("4")
		and de_confirm_text.contains(_world.i18n.t("base.ui.bus.editor.line_default", {"id": 4}))
		and de_confirm_text.contains(de_refund_text)
		and _pseudo_length(de_delete) <= 120
		and _pseudo_length(de_confirm_delete) <= 120
		and _pseudo_length(de_confirm_cancel) <= 120
		and _pseudo_length(de_confirm_text) <= 120
		and Design.button_label(_world.bus_edit_button) == _world.i18n.t("base.ui.bus.editor.button")
		and not Design.button_label(_world.bus_edit_button).contains("!base.ui."),
		"i18n.de_labels"
	)
	_key(KEY_ESCAPE)
	var i18n_ok := _check(en_pseudo_ok and de_ok and a11y_en and a11y_de, "i18n.all")
	_world.i18n.set_locale("en")
	_world._refresh_bus_edit_button()
	_key(KEY_ESCAPE)
	var close_focus_ok := _check(
		not _panel.is_open()
		and _world.get_viewport().gui_get_focus_owner() == _world.bus_edit_button,
		"focus.final_close"
	)
	var focus_ok := focus_delete_ok and cancel_ok and closed_ok and close_focus_ok
	_remove(SAVE_PATH)
	_report(
		cancel_ok, confirm_tab_ok and refund_ok, refund_ok, refresh_ok,
		last_ok, refuse_ok, focus_ok, pad_ok, save_ok, i18n_ok, motion_ok
	)


func check_line2_selected() -> void:
	_check(
		_panel.selected_line_id() == 2
		and _panel.selected_name() == "Riverside Express"
		and _panel.field_text("name") == "Riverside Express",
		"select.line2"
	)


func _snapshot_unchanged(checksum: String, balance: float) -> bool:
	return (
		str(_world.core.transit_lines().get("checksum", "")) == checksum
		and absf(float(_world.core.economy_state().get("balance", 0.0)) - balance) <= 0.01
		and _line_ids(_world.core.transit_lines()) == [1, 2, 3]
	)


func _line_ids(payload: Dictionary) -> Array[int]:
	var ids: Array[int] = []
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
	refund_ok: bool,
	refresh_ok: bool,
	last_ok: bool,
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
		"refund": 1 if refund_ok else 0,
		"refresh": 1 if refresh_ok else 0,
		"last": 1 if last_ok else 0,
		"refuse": 1 if refuse_ok else 0,
		"focus": 1 if focus_ok else 0,
		"pad": 1 if pad_ok else 0,
		"save": 1 if save_ok else 0,
		"i18n": 1 if i18n_ok else 0,
		"motion": 1 if motion_ok else 0,
	}
	if _failures.is_empty():
		print(
			"BUS_LINE_DELETE status=ok checks=%d cancel=%d confirm=%d refund=%d refresh=%d last=%d refuse=%d focus=%d pad=%d save=%d i18n=%d motion=%d"
			% [
				_checks,
				flags["cancel"],
				flags["confirm"],
				flags["refund"],
				flags["refresh"],
				flags["last"],
				flags["refuse"],
				flags["focus"],
				flags["pad"],
				flags["save"],
				flags["i18n"],
				flags["motion"],
			]
		)
		print("BUS_LINE_DELETE_SMOKE status=ok")
		get_tree().quit(0)
		return
	push_error("Bus line delete smoke failed: " + ", ".join(_failures))
	print("BUS_LINE_DELETE status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	print("BUS_LINE_DELETE_SMOKE status=error")
	get_tree().quit(1)
