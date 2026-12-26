extends Node

## Headless contract for the presentation-only pack filter in the mod manager
## (`godot/mod_manager.tscn`; docs/06).
##
## Drives the real panel with the four-pack filter fixture and an isolated
## `mods.cfg`, then checks:
##
## - filtering by id, name, version, requirement text, case, and multi-token
##   AND matching preserves the resolved load order;
## - zero matches show the no-match state and keep Search/Clear reachable;
## - Clear restores all rows; Escape clears a non-empty query first;
## - selection/focus falls back to the first visible row, never changing flags;
## - focus ring and pad/keyboard navigation work with the filter bar;
## - toggling a filtered row, requirement closure/refusal, Save selection,
##   Reset to all, persistence, and world refusal are unchanged by filtering;
## - filter-only actions never write `mods.cfg`.
##
## Prints exactly one marker:
##   MOD_MANAGER_FILTER status=ok checks=<n> filter=1 nomatch=1 clear=1 escape=1 \
##     selection=1 persist=1 focus=1 pad=1 readonly=1

const ModManagerScene = preload("res://mod_manager.tscn")

const DEFAULT_CONFIG := "user://mod_manager_filter_smoke/mods.cfg"
const DEFAULT_FIXTURE := "res://tests/mod_manager/packs_filter.json"
const ALL_IDS := ["alpha:core", "bravo:lib", "charlie:app", "delta:base_ok"]

var _cfg := DEFAULT_CONFIG
var _fixture := DEFAULT_FIXTURE
var _checks := 0
var _failures: PackedStringArray = PackedStringArray()

var _filter_ok := false
var _nomatch_ok := false
var _clear_ok := false
var _escape_ok := false
var _selection_ok := false
var _persist_ok := false
var _focus_ok := false
var _pad_ok := false
var _readonly_ok := false


func _ready() -> void:
	_parse_args()
	_clean_config()
	_run()


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--mods-cfg" and index + 1 < args.size():
			index += 1
			_cfg = args[index]
		elif arg == "--mods-json" and index + 1 < args.size():
			index += 1
			_fixture = args[index]
		index += 1


func _cfg_abs() -> String:
	return ProjectSettings.globalize_path(_cfg)


func _clean_config() -> void:
	var absolute := _cfg_abs()
	for name in ["mods.cfg", "world.json"]:
		var path := absolute.get_base_dir().path_join(name)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	var parent := absolute.get_base_dir()
	if not DirAccess.dir_exists_absolute(parent):
		DirAccess.make_dir_recursive_absolute(parent)


func _make_panel():
	var panel = ModManagerScene.instantiate()
	panel.configure(true, _cfg)
	add_child(panel)
	return panel


func _free_panel(panel) -> void:
	if panel != null and is_instance_valid(panel):
		panel.free()


func _config_exists() -> bool:
	return FileAccess.file_exists(_cfg_abs())


func _stored_value() -> String:
	var config := ConfigFile.new()
	if config.load(_cfg_abs()) != OK:
		return ""
	return str(config.get_value("packs", "enabled", ""))


func _key_event(keycode: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	return event


func _run() -> void:
	var panel = _make_panel()
	_check(panel._rows.size() == 4, "setup.rows")
	_check(panel._order == ALL_IDS, "setup.order")
	_check(panel.search_node() != null, "setup.search_node")
	_check(panel.clear_button() != null, "setup.clear_node")
	_check(panel.search_node().focus_mode == Control.FOCUS_ALL, "setup.search_focus")
	_check(panel.clear_button().focus_mode == Control.FOCUS_ALL, "setup.clear_focus")
	_check(panel.filter_status_text().contains("Showing 4 of 4"), "setup.showing")
	_check(not panel.no_match_visible(), "setup.no_match_hidden")
	_check(panel.enabled_ids() == ALL_IDS, "setup.enabled")
	_check(panel.applied_order() == ALL_IDS, "setup.applied")
	_check(not _config_exists(), "setup.no_cfg")

	# --- filter=1: id/name/version/requirement/case/token, order preserved -----
	var filter_ok := true
	filter_ok = _expect_filter(panel, "ALPHA", ["alpha:core", "bravo:lib"], "id_case_requires") and filter_ok
	filter_ok = _expect_filter(
		panel, "  bravo  ", ["bravo:lib", "charlie:app"], "trim_requires"
	) and filter_ok
	filter_ok = _expect_filter(panel, "charlie   app", ["charlie:app"], "tokens_and") and filter_ok
	filter_ok = _expect_filter(panel, "bravo library", ["bravo:lib"], "name") and filter_ok
	filter_ok = _expect_filter(panel, "1.2.0", ["bravo:lib", "charlie:app"], "version_requires") and filter_ok
	filter_ok = _expect_filter(panel, "core@1.0", ["bravo:lib"], "requirement") and filter_ok
	filter_ok = _expect_filter(panel, "", ALL_IDS, "empty_all") and filter_ok
	filter_ok = filter_ok and panel.filter_query() == "" and not panel.filter_active()
	# Selected/highlighted row filtered out falls back to first visible row.
	panel._select_index(2)
	_check(panel._selected_index == 2, "filter.pre_select")
	panel.set_filter_text("alpha")
	_check(panel._selected_index == 0, "filter.select_first_visible")
	_check(panel.visible_pack_ids() == ["alpha:core", "bravo:lib"], "filter.visible_alpha")
	panel.set_filter_text("bravo")
	_check(panel._selected_index == 1, "filter.select_first_visible_shifted")
	_check(panel.visible_pack_ids() == ["bravo:lib", "charlie:app"], "filter.visible_bravo")
	filter_ok = filter_ok and panel._selected_index == 1
	# Row nodes are hidden/not focusable while filtered out.
	_check(not panel._rows[0].visible and panel._rows[1].visible, "filter.row_visibility")
	_check(panel._rows[0].focus_mode == Control.FOCUS_NONE, "filter.row_hidden_focus_mode")
	_check(panel._rows[1].focus_mode == Control.FOCUS_ALL, "filter.row_visible_focus_mode")
	_filter_ok = filter_ok

	# readonly=1: filter/clear/escape/no-match changed no selection or file.
	_check(panel.enabled_ids() == ALL_IDS, "readonly.enabled_unchanged")
	_check(panel.applied_order() == ALL_IDS, "readonly.applied_unchanged")
	_check(not _config_exists(), "readonly.no_cfg")
	_check(panel._pending_disable.is_empty(), "readonly.no_pending")
	_check(panel._world_refusal.is_empty(), "readonly.no_refusal")

	# --- nomatch=1: zero matches, hidden rows, reachable Search/Clear ----------
	panel.clear_filter()
	panel._set_focus("list")
	panel.set_filter_text("zzz-no-such-pack")
	var nomatch_ok: bool = panel.visible_count() == 0
	nomatch_ok = nomatch_ok and panel.no_match_visible()
	nomatch_ok = nomatch_ok and panel.filter_status_text().contains("Showing 0 of 4")
	nomatch_ok = nomatch_ok and panel._no_match_label.text.contains("No packs match")
	nomatch_ok = nomatch_ok and panel._detail_title.text == "No matching packs"
	nomatch_ok = nomatch_ok and panel.search_node().visible and panel.clear_button().visible
	nomatch_ok = nomatch_ok and not panel.clear_button().disabled
	nomatch_ok = nomatch_ok and panel._focus == "search"
	nomatch_ok = nomatch_ok and panel.get_viewport().gui_get_focus_owner() == panel.search_node()
	for row in panel._rows:
		nomatch_ok = nomatch_ok and not row.visible
		nomatch_ok = nomatch_ok and row.focus_mode == Control.FOCUS_NONE
	nomatch_ok = nomatch_ok and panel.enabled_ids() == ALL_IDS
	nomatch_ok = nomatch_ok and panel.applied_order() == ALL_IDS
	nomatch_ok = nomatch_ok and not _config_exists()
	# Pressing accept in the search/no-match state does not toggle anything.
	var before_accept: Array = panel.enabled_ids()
	panel.gamepad_action("ui_accept")
	nomatch_ok = nomatch_ok and panel.enabled_ids() == before_accept
	_check(nomatch_ok, "nomatch.contract")
	_nomatch_ok = nomatch_ok

	# --- clear=1: Clear restores every row and stays readonly ------------------
	panel.clear_button().pressed.emit()
	var clear_ok: bool = panel.filter_text() == "" and panel.search_node().text == ""
	clear_ok = clear_ok and not panel.filter_active() and not panel.no_match_visible()
	clear_ok = clear_ok and panel.visible_pack_ids() == ALL_IDS
	clear_ok = clear_ok and panel.filter_status_text().contains("Showing 4 of 4")
	clear_ok = clear_ok and panel.enabled_ids() == ALL_IDS
	clear_ok = clear_ok and panel.applied_order() == ALL_IDS
	clear_ok = clear_ok and not _config_exists()
	for row in panel._rows:
		clear_ok = clear_ok and row.visible and row.focus_mode == Control.FOCUS_ALL
	_check(clear_ok, "clear.contract")
	_clear_ok = clear_ok

	# --- escape=1: first Esc clears query, second Esc returns to list ----------
	panel.set_filter_text("bravo")
	panel._set_focus("search")
	var esc_first: Dictionary = panel.gamepad_action("ui_cancel")
	var escape_ok: bool = panel.filter_text() == "" and panel.search_node().text == ""
	escape_ok = escape_ok and not panel.filter_active()
	escape_ok = escape_ok and panel.visible_pack_ids() == ALL_IDS
	escape_ok = escape_ok and panel._focus == "search"
	escape_ok = escape_ok and str(esc_first.get("focus", "")) == "search"
	var esc_second: Dictionary = panel.gamepad_action("ui_cancel")
	escape_ok = escape_ok and panel._focus == "list"
	escape_ok = escape_ok and str(esc_second.get("focus", "")) == "list"
	escape_ok = escape_ok and panel.get_viewport().gui_get_focus_owner() == panel._rows[panel._selected_index]
	# Typed characters/keys in the search field never trigger S/R panel actions.
	panel._set_focus("search")
	var message_before: String = panel._message_label.text
	panel._last_action = ""
	panel._unhandled_input(_key_event(KEY_S))
	panel._unhandled_input(_key_event(KEY_R))
	escape_ok = escape_ok and panel._last_action == ""
	escape_ok = escape_ok and panel._message_label.text == message_before
	escape_ok = escape_ok and not _config_exists()
	escape_ok = escape_ok and panel.enabled_ids() == ALL_IDS
	_check(escape_ok, "escape.contract")
	_escape_ok = escape_ok

	# --- readonly=1 (full): filter-only actions never wrote mods.cfg -----------
	_readonly_ok = (
		not _config_exists()
		and panel.enabled_ids() == ALL_IDS
		and panel.applied_order() == ALL_IDS
		and panel._pending_disable.is_empty()
		and panel._world_refusal.is_empty()
	)

	# --- selection=1: toggling filtered row preserves other flags; closure -----
	panel.set_filter_text("charlie")
	_check(panel.visible_pack_ids() == ["charlie:app"], "selection.visible_charlie")
	panel._set_focus("list")
	var toggled_snap: Dictionary = panel.gamepad_action("ui_accept")
	_check(str(toggled_snap.get("selected_id", "")) == "charlie:app", "selection.pad_toggle_row")
	var after_off: Array = panel.enabled_ids()
	var selection_ok := after_off == ["alpha:core", "bravo:lib", "delta:base_ok"]
	selection_ok = selection_ok and panel.applied_order() == after_off
	selection_ok = selection_ok and not panel._rows[2].button_pressed
	selection_ok = selection_ok and panel.filter_active()
	selection_ok = selection_ok and panel.visible_pack_ids() == ["charlie:app"]
	selection_ok = selection_ok and not _config_exists()
	# Required pack refusal still pauses for confirmation while filtered.
	panel.set_filter_text("alpha")
	panel._set_focus("list")
	var refused_snap: Dictionary = panel.gamepad_action("ui_accept")
	var refusal: Dictionary = panel.pending_disable()
	selection_ok = selection_ok and not refusal.is_empty()
	selection_ok = selection_ok and str(refusal.get("id", "")) == "alpha:core"
	selection_ok = selection_ok and panel.enabled_ids() == after_off
	selection_ok = selection_ok and bool(panel._rows[0].button_pressed)
	selection_ok = selection_ok and str(refused_snap.get("enabled", "")).contains("alpha:core")
	_check(panel.cancel_disable(), "selection.cancel_disable")
	selection_ok = selection_ok and panel.pending_disable().is_empty()
	selection_ok = selection_ok and panel.enabled_ids() == after_off
	_check(selection_ok, "selection.contract")
	_selection_ok = selection_ok

	# --- persist=1: Save writes full selection even while filtered -------------
	panel.set_filter_text("alpha:api")
	var save_ok: bool = panel.save_selection()
	var expected_saved := "alpha:core,bravo:lib,delta:base_ok"
	var persist_ok := save_ok and _config_exists() and _stored_value() == expected_saved
	persist_ok = persist_ok and panel._message_label.text.contains("Saved selection")
	persist_ok = persist_ok and panel.filter_active()
	# Reloading a fresh panel reads the same selection; filter starts empty.
	var reloaded = _make_panel()
	persist_ok = persist_ok and reloaded.enabled_ids() == after_off
	persist_ok = persist_ok and reloaded.applied_order() == after_off
	persist_ok = persist_ok and reloaded.visible_pack_ids() == ALL_IDS
	_free_panel(reloaded)
	# World refusal uses the enabled selection, not the filter view.
	var world_path := _write_world("charlie:app")
	var refusal_result: Dictionary = panel.check_world_save(world_path)
	persist_ok = persist_ok and not bool(refusal_result.get("match", true))
	persist_ok = persist_ok and str(refusal_result.get("code", "")) == "content_pack_missing"
	persist_ok = persist_ok and refusal_result.get("missing", []) == ["charlie:app"]
	persist_ok = persist_ok and panel.get_node_or_null("ContentMismatch") != null
	persist_ok = persist_ok and panel.filter_active()
	persist_ok = persist_ok and panel.visible_pack_ids() == ["alpha:core"]
	# Reset to all re-enables every pack and writes the full selection while
	# the active filter remains presentation-only.
	panel._reset_button.pressed.emit()
	persist_ok = persist_ok and panel.enabled_ids() == ALL_IDS
	persist_ok = persist_ok and panel.applied_order() == ALL_IDS
	persist_ok = persist_ok and _stored_value() == ",".join(ALL_IDS)
	persist_ok = persist_ok and panel.filter_active()
	persist_ok = persist_ok and panel.visible_pack_ids() == ["alpha:core"]
	_check(persist_ok, "persist.contract")
	_persist_ok = persist_ok

	# --- focus=1 + pad=1: ring, keyboard, pad navigation/toggle ----------------
	panel.clear_filter()
	panel._set_focus("search")
	var focus_ok := true
	focus_ok = _focus_step(focus_ok, panel._focus == "search", "focus.start")
	focus_ok = _focus_step(focus_ok,
		panel.get_viewport().gui_get_focus_owner() == panel.search_node(), "focus.start_owner")
	focus_ok = _focus_step(focus_ok,
		panel._focus_label.text == "Focus: Search packs", "focus.search_label")
	var ring: Dictionary = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "clear", "focus.right_clear")
	focus_ok = _focus_step(focus_ok,
		panel.get_viewport().gui_get_focus_owner() == panel.clear_button(), "focus.clear_owner")
	focus_ok = _focus_step(focus_ok,
		panel._focus_label.text == "Focus: Clear filter", "focus.clear_label")
	ring = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "list", "focus.right_list")
	focus_ok = _focus_step(focus_ok,
		panel.get_viewport().gui_get_focus_owner() == panel._rows[panel._selected_index],
		"focus.list_owner")
	# Detail action ring entries (copy, export) sit between list and errors.
	panel.gamepad_action("ui_right")
	panel.gamepad_action("ui_right")
	ring = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "errors", "focus.right_errors")
	ring = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "copy_selection", "focus.right_copy_selection")
	ring = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "export_selection", "focus.right_export_selection")
	ring = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "reload", "focus.right_reload")
	ring = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "live_pack", "focus.right_live_pack")
	ring = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "live_apply", "focus.right_live_apply")
	ring = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "live_cancel", "focus.right_live_cancel")
	ring = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "open_browser", "focus.right_open_browser")
	focus_ok = _focus_step(focus_ok,
		panel.get_viewport().gui_get_focus_owner() == panel.open_browser_button(),
		"focus.open_browser_owner")
	focus_ok = _focus_step(focus_ok,
		panel._focus_label.text == "Focus: Content browser", "focus.open_browser_label")
	ring = panel.gamepad_action("ui_right")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "search", "focus.wrap_search")
	ring = panel.gamepad_action("ui_left")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "open_browser", "focus.left_open_browser")
	ring = panel.gamepad_action("ui_left")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "live_cancel", "focus.left_live_cancel")
	ring = panel.gamepad_action("ui_left")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "live_apply", "focus.left_live_apply")
	panel._set_focus("clear")
	ring = panel.gamepad_action("ui_left")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "search", "focus.left_search")
	ring = panel.gamepad_action("ui_left")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "open_browser", "focus.left_search_open_browser")
	ring = panel.gamepad_action("ui_left")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "live_cancel", "focus.left_live_cancel_wrap")
	panel._set_focus("search")
	ring = panel.gamepad_action("ui_down")
	focus_ok = _focus_step(focus_ok, str(ring.get("focus", "")) == "list", "focus.down_list")
	focus_ok = _focus_step(focus_ok, int(ring.get("selected", -1)) == 1, "focus.down_selected")
	_check(focus_ok, "focus.contract")
	_focus_ok = focus_ok

	var pad_ok := true
	panel.set_filter_text("bravo")
	panel._set_focus("list")
	# Visible rows are bravo:lib (1) and charlie:app (2), selected falls to 1.
	var nav: Dictionary = panel.gamepad_action("ui_down")
	pad_ok = _focus_step(pad_ok, int(nav.get("selected", -1)) == 2, "pad.down_charlie")
	pad_ok = _focus_step(pad_ok, str(nav.get("selected_id", "")) == "charlie:app", "pad.down_id")
	pad_ok = _focus_step(pad_ok,
		panel.get_viewport().gui_get_focus_owner() == panel._rows[2], "pad.down_owner")
	nav = panel.gamepad_action("ui_down")
	pad_ok = _focus_step(pad_ok, int(nav.get("selected", -1)) == 1, "pad.wrap_bravo")
	nav = panel.gamepad_action("ui_up")
	pad_ok = _focus_step(pad_ok, int(nav.get("selected", -1)) == 2, "pad.up_charlie")
	# Up/Down from the search field enters the visible rows.
	panel.set_filter_text("bravo")
	panel._set_focus("search")
	var from_search: Dictionary = panel.gamepad_action("ui_up")
	pad_ok = _focus_step(pad_ok, str(from_search.get("focus", "")) == "list", "pad.search_up_list")
	pad_ok = _focus_step(pad_ok, int(from_search.get("selected", -1)) in [1, 2], "pad.search_up_sel")
	# No-match state moves a list-focused ring to Search safely.
	panel._set_focus("list")
	panel.set_filter_text("zzz-no-such-pack")
	pad_ok = _focus_step(pad_ok, panel._focus == "search", "pad.nomatch_focus")
	pad_ok = _focus_step(pad_ok, panel.no_match_visible(), "pad.nomatch_visible")
	# Enter submits search and focuses the first visible row after clearing.
	panel.clear_filter()
	panel.set_filter_text("alpha:api")
	panel._set_focus("search")
	var submit: Dictionary = panel.gamepad_action("ui_accept")
	pad_ok = _focus_step(pad_ok, str(submit.get("focus", "")) == "list", "pad.submit_list")
	pad_ok = _focus_step(pad_ok, int(submit.get("selected", -1)) == 0, "pad.submit_selected")
	pad_ok = _focus_step(pad_ok,
		panel.get_viewport().gui_get_focus_owner() == panel._rows[0], "pad.submit_owner")
	_check(pad_ok, "pad.contract")
	_pad_ok = pad_ok

	_free_panel(panel)

	var status := "ok" if _failures.is_empty() else "failed"
	var marker := (
		"MOD_MANAGER_FILTER status=%s checks=%d filter=%d nomatch=%d clear=%d escape=%d "
		+ "selection=%d persist=%d focus=%d pad=%d readonly=%d"
	) % [
		status,
		_checks,
		int(_filter_ok),
		int(_nomatch_ok),
		int(_clear_ok),
		int(_escape_ok),
		int(_selection_ok),
		int(_persist_ok),
		int(_focus_ok),
		int(_pad_ok),
		int(_readonly_ok),
	]
	print(marker)
	if not _failures.is_empty():
		push_error("mod manager filter smoke failed: " + ",".join(_failures))
		get_tree().quit(1)
		return
	get_tree().quit(0)


func _focus_step(aggregate: bool, condition: bool, label: String) -> bool:
	_check(condition, label)
	return aggregate and condition


func _expect_filter(panel, query: String, expected_ids: Array, label: String) -> bool:
	panel.set_filter_text(query)
	var ok: bool = panel.visible_pack_ids() == expected_ids
	ok = ok and panel.filter_status_text().contains(
		"Showing %d of 4" % expected_ids.size()
	)
	ok = ok and panel.enabled_ids() == ALL_IDS
	ok = ok and panel.applied_order() == ALL_IDS
	ok = ok and not _config_exists()
	_check(ok, "filter." + label)
	return ok


func _write_world(pack_id: String) -> String:
	var world_path := _cfg_abs().get_base_dir().path_join("world.json")
	var save := {
		"format_version": 2,
		"seed": 2026,
		"next_id": 1,
		"placements": [],
		"content": {
			"format_version": 1,
			"pack_id": pack_id,
			"pack_checksum": "ad4c645869a411ed",
			"registry_checksum": "330a538d07805b50",
		},
	}
	var file := FileAccess.open(world_path, FileAccess.WRITE)
	if file == null:
		return world_path
	file.store_string(JSON.stringify(save))
	file.close()
	return world_path


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if condition:
		return
	_failures.append(label)
	print("MOD_MANAGER_FILTER_FAIL %s" % label)
