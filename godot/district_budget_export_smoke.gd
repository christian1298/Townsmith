extends Control

## Headless contract for District budgets Copy / Export TSV (Wave 93 Task 12).
## Drives the real panel with a deterministic synthetic payload to cover
## ordering, escaping, unavailable/empty values, atomic export/overwrite,
## bounds and IO refusals, clipboard-headless behavior, focus/pad/keyboard,
## EN/DE labels and bounded a11y while leaving panel state untouched.

const WorldI18n = preload("res://world_i18n.gd")
const DistrictBudgetPanel = preload("res://district_budget_panel.gd")

var _checks := 0
var _failures: PackedStringArray = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _payload() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"month_days": 30,
		"day_of_month": 5,
		"rows": [
			{
				"ok": true,
				"kind": "outside",
				"id": 0,
				"name": "Outside districts",
				"placement_count": 1,
				"completed_buildings": 1,
				"population": 2,
				"employed": 1,
				"cells": {},
				"utility_sites": 0,
				"service_sites": 0,
				"service_funding_percent": 0,
				"resident_tax": 10,
				"business_tax": 0,
				"settlement_tax": 0,
				"wages": 3,
				"building_upkeep": 2,
				"utility_upkeep": 0,
				"service_funding": 0,
				"income_total": 10,
				"expense_total": 5,
				"net_contribution": 5,
			},
			{
				"ok": true,
				"kind": "settlement",
				"id": 2,
				"name": "Zeta \"East\"\tAnnex",
				"placement_count": 3,
				"completed_buildings": 2,
				"population": 20,
				"employed": 9,
				"cells": {"residential": 4, "commercial": 2, "industrial": 1, "park": 1},
				"utility_sites": 1,
				"service_sites": 2,
				"service_funding_percent": 75,
				"resident_tax": 50,
				"business_tax": 25,
				"settlement_tax": 10,
				"wages": 30,
				"building_upkeep": 10,
				"utility_upkeep": 5,
				"service_funding": 20,
				"income_total": 85,
				"expense_total": 65,
				"net_contribution": 20,
			},
			{
				"ok": true,
				"kind": "district",
				"id": 1,
				"name": "Alpha District",
				"placement_count": 5,
				"completed_buildings": 4,
				"population": 40,
				"employed": 18,
				"cells": {"residential": 8, "commercial": 3, "industrial": 2, "park": 2},
				"utility_sites": 2,
				"service_sites": 3,
				"service_funding_percent": 125,
				"resident_tax": 100,
				"business_tax": 50,
				"settlement_tax": 0,
				"wages": 60,
				"building_upkeep": 20,
				"utility_upkeep": 10,
				"service_funding": 30,
				"income_total": 150,
				"expense_total": 120,
				"net_contribution": -12.5,
			},
			{
				"ok": true,
				"kind": "district",
				"id": 3,
				"name": "Closed Treasury District",
				"placement_count": 1,
				"completed_buildings": 0,
				"population": 0,
				"employed": 0,
				"cells": {},
				"utility_sites": 0,
				"service_sites": 0,
				"net_contribution": null,
			},
		],
	}


func _run() -> void:
	var ok := true
	var stats_ok := true
	var export_ok := true
	var focus_ok := true
	var i18n_ok := true
	var i18n = WorldI18n.new("en")
	var panel = DistrictBudgetPanel.new()
	panel.name = "DistrictBudgetExportPanel"
	add_child(panel)
	panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join("district_budget_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	panel.set_export_dir(base.path_join("default"))
	var payload := _payload()
	panel.refresh(payload)
	await get_tree().process_frame

	ok = _check(panel.actions_visible(), "actions.visible") and ok
	ok = _check(panel.copy_button().focus_mode == Control.FOCUS_ALL
		and panel.export_button().focus_mode == Control.FOCUS_ALL, "actions.focus_mode") and ok
	ok = _check(not panel.copy_button().disabled and not panel.export_button().disabled,
		"actions.enabled") and ok

	var state_before := JSON.stringify(panel.state())
	var text_before := panel.export_text()
	var rows := panel.export_rows()
	ok = _check(rows.size() == 4, "rows.count") and ok
	ok = _check(str(rows[0][1]) == "1" and str(rows[1][1]) == "3"
		and str(rows[2][1]) == "2" and str(rows[3][1]) == "0", "rows.order") and ok
	ok = _check(text_before.contains("\t"), "text.tsv_tabs") and ok
	ok = _check(text_before.contains("\"Zeta \"\"East\"\"\tAnnex\""), "text.escape") and ok
	ok = _check(text_before.contains("-12.5") or text_before.contains("-13"), "text.signed_net") and ok
	ok = _check(text_before.contains(panel._t(
		"base.ui.district_budget.export.state.unavailable", "Unavailable"))
		and text_before.contains(panel._t(
		"base.ui.district_budget.export.reason.unavailable", "amount unavailable")),
		"text.unavailable_reason") and ok
	ok = _check(text_before.ends_with("\n") and not text_before.contains("\n\n"),
		"text.trailing_newline") and ok

	# Copy uses the exact export text and never mutates the panel state.
	panel.focus_copy()
	var copy_result: Dictionary = panel.copy_budget()
	ok = _check(bool(copy_result.get("ok", false)), "copy.ok") and ok
	ok = _check(str(copy_result.get("text", "")) == text_before
		and panel.last_copied_text() == text_before, "copy.exact_text") and ok
	ok = _check(panel.last_announcement() == panel.status_text()
		and not panel.status_text().contains("!base.ui."), "copy.status") and ok
	ok = _check(str(copy_result.get("status", "")) in ["copied", "unavailable"],
		"copy.status_code") and ok
	ok = _check(panel.copy_requests() == 1, "copy.requests") and ok
	ok = _check(JSON.stringify(panel.state()) == state_before, "copy.state_unchanged") and ok

	# Export writes atomically, overwrites deterministically, and targets dirs.
	panel.set_export_bounds(0, 0)
	var target := base.path_join("out").path_join("district_budget.tsv")
	var export_result: Dictionary = panel.export_budget(target)
	export_ok = _check(bool(export_result.get("ok", false))
		and bool(export_result.get("written", false)), "export.ok") and export_ok
	export_ok = _check(FileAccess.file_exists(target), "export.file_exists") and export_ok
	export_ok = _check(FileAccess.get_file_as_string(target) == text_before,
		"export.content_exact") and export_ok
	export_ok = _check(not FileAccess.file_exists(target + ".tmp"),
		"export.no_tmp") and export_ok
	export_ok = _check(panel.last_exported_text() == text_before
		and panel.last_export_path() == ProjectSettings.globalize_path(target),
		"export.accessors") and export_ok
	var second: Dictionary = panel.export_budget(target)
	export_ok = _check(bool(second.get("ok", false))
		and FileAccess.get_file_as_string(target) == text_before,
		"export.overwrite_deterministic") and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_budget(dir_target)
	export_ok = _check(bool(dir_result.get("ok", false))
		and FileAccess.file_exists(dir_target.path_join("district_budget.tsv")),
		"export.dir_target") and export_ok
	export_ok = _check(JSON.stringify(panel.state()) == state_before
		and panel.export_requests() == 3, "export.state_and_requests") and export_ok

	# Row and byte caps refuse before writing; invalid parent fails cleanly.
	panel.set_export_bounds(2, 1_048_576)
	var too_many_path := base.path_join("too_many.tsv")
	var too_many: Dictionary = panel.export_budget(too_many_path)
	export_ok = _check(str(too_many.get("status", "")) == "too_large"
		and not bool(too_many.get("written", true))
		and not FileAccess.file_exists(too_many_path)
		and not FileAccess.file_exists(too_many_path + ".tmp"),
		"export.rows_cap") and export_ok
	panel.set_export_bounds(0, 8)
	var too_big: Dictionary = panel.export_budget(base.path_join("too_big.tsv"))
	export_ok = _check(str(too_big.get("status", "")) == "too_large",
		"export.bytes_cap") and export_ok
	panel.set_export_bounds(0, 0)
	var blocked_parent := base.path_join("blocked_parent")
	DirAccess.make_dir_recursive_absolute(base)
	var block := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if block != null:
		block.store_string("not a directory")
		block.close()
	var failed: Dictionary = panel.export_budget(blocked_parent.path_join("x.tsv"))
	export_ok = _check(str(failed.get("status", "")) == "failed"
		and not str(failed.get("error", "")).is_empty()
		and not bool(failed.get("written", true)), "export.io_failure") and export_ok
	export_ok = _check(not panel.status_text().contains("!base.ui."),
		"export.failure_status_localized") and export_ok

	# Empty and unavailable panels hide actions and refuse without writing.
	panel.refresh({"ok": true, "open": true, "rows": []})
	stats_ok = _check(not panel.actions_visible(), "empty.actions_hidden") and stats_ok
	var empty_copy: Dictionary = panel.copy_budget()
	var empty_export: Dictionary = panel.export_budget(base.path_join("empty.tsv"))
	stats_ok = _check(str(empty_copy.get("status", "")) == "empty"
		and str(empty_export.get("status", "")) == "empty"
		and not bool(empty_export.get("written", true))
		and not FileAccess.file_exists(base.path_join("empty.tsv")),
		"empty.refusal") and stats_ok
	panel.refresh({"ok": false, "error_code": "seed_mismatch"})
	stats_ok = _check(not panel.actions_visible(), "unavailable.actions_hidden") and stats_ok
	var unavailable_export: Dictionary = panel.export_budget(base.path_join("unavailable.tsv"))
	stats_ok = _check(str(unavailable_export.get("status", "")) == "unavailable"
		and not bool(unavailable_export.get("written", true)), "unavailable.refusal") and stats_ok

	# Focus, keyboard and pad switch/activate the action pair.
	panel.refresh(payload)
	await get_tree().process_frame
	focus_ok = _check(panel.focus_copy() and panel.focused_action() == "copy",
		"focus.copy") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export",
		"key.right_export") and focus_ok
	focus_ok = _check(panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.left_copy") and focus_ok
	focus_ok = _check(panel.action_focus_neighbors_ok(), "focus.neighbors") and focus_ok
	var before_copy_requests := panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_ENTER)
		and panel.copy_requests() == before_copy_requests + 1, "key.enter_copy") and focus_ok
	focus_ok = _check(panel.focus_export() and panel.focused_action() == "export",
		"focus.export") and focus_ok

	# EN/DE labels and bounded accessibility copy.
	var en_copy := panel.copy_button().text
	var en_export := panel.export_button().text
	var en_desc := str(panel.accessibility_snapshot().get("export_desc", ""))
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(payload)
	await get_tree().process_frame
	i18n_ok = _check(panel.copy_button().text != en_copy
		and panel.export_button().text != en_export
		and not panel.copy_button().text.contains("!base.ui.")
		and not panel.export_button().text.contains("!base.ui."),
		"i18n.de_labels") and i18n_ok
	i18n_ok = _check(not panel.export_text().contains("!base.ui.")
		and not panel.status_text().contains("!base.ui."), "i18n.de_export") and i18n_ok
	var snap: Dictionary = panel.accessibility_snapshot()
	var a11y_ok := true
	for key in snap.keys():
		var value := str(snap[key])
		if value.is_empty() or value.contains("!base.ui."):
			a11y_ok = false
			_failures.append("a11y.%s" % key)
	i18n_ok = _check(a11y_ok and panel.export_text() != text_before, "i18n.de_a11y") and i18n_ok
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(payload)
	await get_tree().process_frame
	i18n_ok = _check(panel.copy_button().text == en_copy
		and panel.export_button().text == en_export
		and str(panel.accessibility_snapshot().get("export_desc", "")) == en_desc,
		"i18n.en_restore") and i18n_ok

	_remove_tree(base)
	_report(stats_ok, export_ok, focus_ok, i18n_ok)


func _report(stats_ok: bool, export_ok: bool, focus_ok: bool, i18n_ok: bool) -> void:
	var flags := {
		"copy": 1 if stats_ok else 0,
		"export": 1 if export_ok else 0,
		"focus": 1 if focus_ok else 0,
		"i18n": 1 if i18n_ok else 0,
	}
	if _failures.is_empty():
		print(
			"DISTRICT_BUDGET_EXPORT status=ok checks=%d copy=%d export=%d focus=%d i18n=%d"
			% [_checks, flags["copy"], flags["export"], flags["focus"], flags["i18n"]]
		)
		print("DISTRICT_BUDGET_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("DISTRICT_BUDGET_EXPORT_FAIL %s" % failure)
	print("DISTRICT_BUDGET_EXPORT status=failed checks=%d" % _checks)
	print("DISTRICT_BUDGET_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
