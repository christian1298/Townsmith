extends Control

## Headless contract for F1 Maintenance Copy / Export TSV.
## Covers full modeled maintenance preview export (aggregates, refusal,
## availability, skip categories, eligible items), deterministic schema,
## TSV escaping, missing-field `—` reasons, atomic overwrite/dir targets,
## caps/bounds/IO failures, empty/unavailable/closed refusals, focus/pad/
## keyboard/Ctrl+C/world wiring, unaffected Repair all confirmation, EN/DE/
## pseudo bounded a11y and unchanged world/save checksums.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const MaintenancePanel = preload("res://maintenance_panel.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 18
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _signal_count := 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _on_repair_signal() -> void:
	_signal_count += 1


func _available_payload() -> Dictionary:
	return {
		"ok": true,
		"found": true,
		"count": 3,
		"eligible": 3,
		"cost": 365.75,
		"total_cost": 365.75,
		"balance": 1200.5,
		"treasury_open": true,
		"affordable": true,
		"can_repair": true,
		"code": "",
		"monthly_income_gain": 12.25,
		"skips": {"not_complete": 3, "at_full_condition": 4},
		"skipped": 7,
		"items": [
			{
				"id": 2, "name": "Cottage", "condition": 0.6,
				"condition_before": 0.6, "cost": 100.5,
			},
			{
				"id": 5, "name": "Tricky \"Tab\"\tSite\nLine",
				"condition_before": 0.4, "cost": 15.25,
			},
			{
				"id": 1, "name": "Workshop", "condition": 0.25,
				"condition_before": 0.25, "cost": 250.0,
			},
		],
	}


func _refused_payload() -> Dictionary:
	return {
		"ok": true,
		"found": true,
		"count": 1,
		"eligible": 1,
		"cost": 40.0,
		"total_cost": 40.0,
		"balance": 10.0,
		"treasury_open": true,
		"affordable": false,
		"can_repair": false,
		"code": "insufficient_funds",
		"monthly_income_gain": 5.0,
		"skips": {"not_complete": 1, "at_full_condition": 2},
		"skipped": 3,
		"items": [{
			"id": 4, "name": "Clinic", "condition_before": 0.5,
			"cost": 40.0,
		}],
	}


func _missing_payload() -> Dictionary:
	return {
		"ok": true,
		"count": 2,
		"cost": "bad",
		"skips": {"at_full_condition": 1},
		"items": [
			{"id": 7},
			{"name": "Nameless", "cost": "bad", "condition_before": NAN},
		],
	}


func _missing_items_payload() -> Dictionary:
	return {"ok": true, "count": 1}


func _empty_payload() -> Dictionary:
	return {
		"ok": true,
		"found": true,
		"count": 0,
		"eligible": 0,
		"cost": 0.0,
		"total_cost": 0.0,
		"balance": 50.0,
		"treasury_open": true,
		"affordable": true,
		"can_repair": false,
		"code": "at_full_condition",
		"monthly_income_gain": 0.0,
		"skips": {"not_complete": 1, "at_full_condition": 2},
		"skipped": 3,
		"items": [],
	}


func _unavailable_payload() -> Dictionary:
	return {
		"ok": false,
		"error_code": "seed_mismatch",
		"error": "the placement store belongs to a different seed",
	}


func _large_payload(item_count: int) -> Dictionary:
	var items: Array = []
	for index in range(1, item_count + 1):
		items.append({
			"id": index, "name": "Cottage", "condition_before": 0.5,
			"cost": 10.0,
		})
	return {
		"ok": true,
		"found": true,
		"count": item_count,
		"eligible": item_count,
		"cost": float(item_count) * 10.0,
		"balance": 100000.0,
		"treasury_open": true,
		"affordable": true,
		"can_repair": true,
		"code": "",
		"monthly_income_gain": 1.0,
		"skips": {"not_complete": 0, "at_full_condition": 0},
		"skipped": 0,
		"items": items,
	}


func _row(rows: Array, section: String, id_text: String, field: String) -> Array:
	for raw in rows:
		if raw is Array:
			var cells: Array = raw
			if cells.size() >= 5 and str(cells[0]) == section \
					and str(cells[1]) == id_text and str(cells[2]) == field:
				return cells
	return []


func _cell(rows: Array, section: String, id_text: String, field: String,
		column: int) -> String:
	var cells := _row(rows, section, id_text, field)
	if cells.size() <= column:
		return ""
	return str(cells[column])


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var base := OS.get_user_data_dir().path_join("maintenance_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var i18n = WorldI18n.new("en")
	var panel = MaintenancePanel.new()
	panel.name = "MaintenanceExportPanel"
	add_child(panel)
	panel.configure(i18n)
	panel.repair_all_requested.connect(_on_repair_signal)
	panel.set_export_dir(base.path_join("default"))
	await get_tree().process_frame

	# --- schema defaults / bare refusal before any payload -----------------
	full_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.actions_visible(),
		"ui.actions_built") and full_ok
	export_ok = _check(
		panel.export_filename() == "maintenance.tsv"
			and panel.export_path()
				== base.path_join("default").path_join("maintenance.tsv")
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"export.path_defaults") and export_ok
	var bare = MaintenancePanel.new()
	_add_child(bare, i18n, base.path_join("bare"))
	var bare_copy: Dictionary = bare.copy_maintenance()
	var bare_export: Dictionary = bare.export_maintenance()
	empty_ok = _check(
		not bool(bare_copy.get("ok", true))
			and str(bare_copy.get("status", "")) == "unavailable"
			and str(bare_copy.get("reason", "")) == "unavailable"
			and str(bare_copy.get("text", "x")).is_empty()
			and not bool(bare_export.get("ok", true))
			and str(bare_export.get("status", "")) == "unavailable"
			and str(bare_export.get("error", "")) == "unavailable"
			and not bool(bare_export.get("written", true))
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(base.path_join("bare"))),
		"empty.bare_unavailable") and empty_ok
	bare.queue_free()

	# --- full modeled available preview ------------------------------------
	var payload := _available_payload()
	var state_before := JSON.stringify(panel.refresh(payload))
	full_ok = _check(
		panel.actions_visible()
			and not panel.copy_button().disabled
			and not panel.export_button().disabled
			and panel.copy_button().is_visible_in_tree()
			and panel.export_button().is_visible_in_tree(),
		"full.actions_visible_enabled") and full_ok
	var columns: Array = panel.export_columns()
	full_ok = _check(
		columns == ["Section", "ID", "Field", "Value", "Missing"],
		"full.columns") and full_ok
	var rows: Array = panel.export_rows()
	var summary := "Summary"
	var item_section := "Eligible building"
	full_ok = _check(
		rows.size() == 24,
		"full.row_count") and full_ok
	full_ok = _check(
		_cell(rows, summary, "—", "Availability", 3) == "Available"
			and _cell(rows, summary, "—", "Availability", 4).is_empty()
			and _cell(rows, summary, "—", "Preview found", 3) == "Yes"
			and _cell(rows, summary, "—", "Eligible buildings", 3)
				== i18n.format_int(3)
			and _cell(rows, summary, "—", "Total repair cost", 3)
				== i18n.format_float(365.75, 2)
			and _cell(rows, summary, "—", "Repair all available", 3) == "Yes"
			and _cell(rows, summary, "—", "Refusal code", 3) == "—"
			and _cell(rows, summary, "—", "Refusal code", 4) == "No refusal."
			and _cell(rows, summary, "—", "Refusal reason", 3) == "—"
			and _cell(rows, summary, "—", "Refusal reason", 4) == "No refusal.",
		"full.summary_availability_refusal") and full_ok
	full_ok = _check(
		_cell(rows, summary, "—", "Skipped total", 3)
			== i18n.format_int(7)
			and _cell(rows, summary, "—", "Skipped: full condition", 3)
				== i18n.format_int(4)
			and _cell(rows, summary, "—", "Skipped: under construction", 3)
				== i18n.format_int(3)
			and _cell(rows, summary, "—", "Treasury open", 3) == "Yes"
			and _cell(rows, summary, "—", "Affordable", 3) == "Yes"
			and _cell(rows, summary, "—", "Treasury balance", 3)
				== i18n.format_float(1200.5, 2)
			and _cell(rows, summary, "—", "Monthly income gain", 3)
				== i18n.format_float(12.25, 2)
			and _cell(rows, summary, "—", "Eligible item count", 3)
				== i18n.format_int(3),
		"full.summary_skips_treasury") and full_ok
	# Eligible items are sorted ascending by placement id, independent of input
	# order, with localized percent condition and 2-decimal repair cost.
	full_ok = _check(
		_cell(rows, item_section, "1", "Name", 3) == "Workshop"
			and _cell(rows, item_section, "1", "Condition before", 3)
				== i18n.format_int(25) + "%"
			and _cell(rows, item_section, "1", "Repair cost", 3)
				== i18n.format_float(250.0, 2)
			and _cell(rows, item_section, "2", "Name", 3) == "Cottage"
			and _cell(rows, item_section, "2", "Condition before", 3)
				== i18n.format_int(60) + "%"
			and _cell(rows, item_section, "5", "Condition before", 3)
				== i18n.format_int(40) + "%"
			and _cell(rows, item_section, "5", "Repair cost", 3)
				== i18n.format_float(15.25, 2),
		"full.items_order_values") and full_ok
	full_ok = _check(
		str(_row(rows, item_section, "5", "Name")[3])
			== "Tricky \"Tab\"\tSite\nLine",
		"full.item_name_raw") and full_ok
	var text_before: String = panel.export_text()
	var expected_cost := i18n.format_float(365.75, 2)
	full_ok = _check(
		text_before.begins_with(
			"# Maintenance — Eligible buildings: 3 · Repair cost: %s\n"
				% expected_cost)
			and text_before.contains(
				"Section\tID\tField\tValue\tMissing\n")
			and text_before.ends_with("\n")
			and not text_before.contains("\r")
			and text_before.contains(panel.tsv_escape(
				"Tricky \"Tab\"\tSite\nLine")),
		"full.text_header_escape") and full_ok
	var escape_ok := _check(
		panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("a\rb") == "\"a\rb\""
			and panel.tsv_escape("plain") == "plain",
		"full.tsv_escape_helper")
	full_ok = escape_ok and full_ok

	# Refused available state still exports every modeled field and reason.
	panel.refresh(_refused_payload())
	var refused_rows: Array = panel.export_rows()
	var refused_text: String = panel.export_text()
	full_ok = _check(
		panel.actions_visible()
			and refused_rows.size() == 18
			and _cell(refused_rows, summary, "—", "Availability", 3)
				== "Available"
			and _cell(refused_rows, summary, "—", "Repair all available", 3)
				== "No"
			and _cell(refused_rows, summary, "—", "Refusal code", 3)
				== "insufficient_funds"
			and _cell(refused_rows, summary, "—", "Refusal code", 4).is_empty()
			and _cell(refused_rows, summary, "—", "Refusal reason", 3)
				== "Not enough funds."
			and _cell(refused_rows, summary, "—", "Affordable", 3) == "No"
			and _cell(refused_rows, summary, "—", "Skipped: full condition", 3)
				== i18n.format_int(2)
			and _cell(refused_rows, summary, "—", "Skipped: under construction", 3)
				== i18n.format_int(1)
			and _cell(refused_rows, item_section, "4", "Name", 3) == "Clinic"
			and refused_text.contains("Not enough funds.")
			and refused_text.contains("insufficient_funds"),
		"full.refused_state") and full_ok

	# Missing/invalid fields stay `—` with explicit localized reasons.
	panel.refresh(_missing_payload())
	var missing_rows: Array = panel.export_rows()
	absent_ok = _check(
		missing_rows.size() == 22
			and _cell(missing_rows, summary, "—", "Preview found", 3) == "—"
			and _cell(missing_rows, summary, "—", "Preview found", 4)
				== "Preview found state not provided."
			and _cell(missing_rows, summary, "—", "Eligible buildings", 3)
				== i18n.format_int(2)
			and _cell(missing_rows, summary, "—", "Total repair cost", 3) == "—"
			and _cell(missing_rows, summary, "—", "Total repair cost", 4)
				== "Total cost not provided."
			and _cell(missing_rows, summary, "—", "Repair all available", 3) == "—"
			and _cell(missing_rows, summary, "—", "Refusal code", 3) == "—"
			and _cell(missing_rows, summary, "—", "Refusal code", 4)
				== "Refusal code not provided."
			and _cell(missing_rows, summary, "—", "Skipped total", 3) == "—"
			and _cell(missing_rows, summary, "—", "Skipped: full condition", 3)
				== i18n.format_int(1)
			and _cell(missing_rows, summary, "—", "Skipped: under construction", 3)
				== "—"
			and _cell(missing_rows, summary, "—", "Skipped: under construction", 4)
				== "Skip count not provided."
			and _cell(missing_rows, summary, "—", "Treasury balance", 3) == "—"
			and _cell(missing_rows, summary, "—", "Treasury balance", 4)
				== "Treasury balance not provided."
			and _cell(missing_rows, summary, "—", "Eligible item count", 3)
				== i18n.format_int(2),
		"absent.summary_fields") and absent_ok
	absent_ok = _check(
		_cell(missing_rows, item_section, "7", "Name", 3) == "—"
			and _cell(missing_rows, item_section, "7", "Name", 4)
				== "Building name not provided."
			and _cell(missing_rows, item_section, "7", "Condition before", 3) == "—"
			and _cell(missing_rows, item_section, "7", "Condition before", 4)
				== "Condition not provided."
			and _cell(missing_rows, item_section, "7", "Repair cost", 3) == "—"
			and _cell(missing_rows, item_section, "7", "Repair cost", 4)
				== "Item repair cost not provided."
			and _cell(missing_rows, item_section, "—", "Placement ID", 3) == "—"
			and _cell(missing_rows, item_section, "—", "Placement ID", 4)
				== "Placement ID not provided."
			and _cell(missing_rows, item_section, "—", "Name", 3) == "Nameless"
			and _cell(missing_rows, item_section, "—", "Condition before", 3) == "—"
			and _cell(missing_rows, item_section, "—", "Repair cost", 3) == "—"
			and _cell(missing_rows, item_section, "—", "Repair cost", 4)
				== "Item repair cost not provided.",
		"absent.item_fields") and absent_ok
	panel.refresh(_missing_items_payload())
	var no_items_rows: Array = panel.export_rows()
	absent_ok = _check(
		no_items_rows.size() == 15
			and _cell(no_items_rows, summary, "—", "Eligible item count", 3) == "—"
			and _cell(no_items_rows, summary, "—", "Eligible item count", 4)
				== "Eligible items not provided."
			and no_items_rows.size() == 15,
		"absent.items_array") and absent_ok

	# --- empty / unavailable / closed refusals -----------------------------
	panel.refresh(_empty_payload())
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled
			and panel.export_button().disabled
			and panel.export_rows().is_empty()
			and panel.export_text().is_empty(),
		"empty.actions_hidden") and empty_ok
	var empty_copy: Dictionary = panel.copy_maintenance()
	var empty_export: Dictionary = panel.export_maintenance(
		base.path_join("empty.tsv"))
	empty_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and panel.status_text()
				== "No eligible maintenance buildings to export."
			and not FileAccess.file_exists(base.path_join("empty.tsv")),
		"empty.refusals") and empty_ok
	panel.refresh({"ok": true})
	empty_ok = _check(
		not panel.actions_visible()
			and str(panel.copy_maintenance().get("status", "")) == "empty",
		"empty.bare_ok") and empty_ok
	panel.refresh(_unavailable_payload())
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_maintenance().get("status", "") == "unavailable"
			and panel.export_maintenance(
				base.path_join("unavailable.tsv")).get("status", "")
				== "unavailable"
			and panel.status_text()
				== "Maintenance preview unavailable; nothing to export."
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"empty.unavailable") and empty_ok

	# --- copy / export atomic write, overwrite, directory target -----------
	panel.refresh(payload)
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_maintenance()
	copy_ok = _check(
		panel.copy_requests() == copy_before + 1
			and bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless"
			and int(copy_result.get("rows", -1)) == 24
			and not bool(copy_result.get("filtered", true)),
		"copy.headless_status") and copy_ok
	copy_ok = _check(
		str(copy_result.get("text", "")) == text_before
			and panel.last_copied_text() == text_before
			and panel.status_text()
				== "Clipboard unavailable; 24 maintenance rows recorded."
			and panel.status_visible()
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().text == panel.last_announcement()
			and panel.live_region().accessibility_live == 1
			and panel.live_region().accessibility_name
				== "Maintenance announcements",
		"copy.text_status_announce") and copy_ok
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_before
			and not panel.confirm_open()
			and _signal_count == 0,
		"readonly.copy_no_mutation") and readonly_ok

	var target := base.path_join("out").path_join("maintenance.tsv")
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_maintenance(target)
	export_ok = _check(
		panel.export_requests() == export_before + 1
			and bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 24
			and int(exported.get("bytes", -1))
				== text_before.to_utf8_buffer().size()
			and str(exported.get("path", ""))
				== ProjectSettings.globalize_path(target),
		"export.result") and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp")
			and panel.last_exported_text() == text_before
			and panel.last_export_path() == ProjectSettings.globalize_path(target)
			and panel.status_text()
				== "Exported 24 maintenance rows to maintenance.tsv."
			and panel.last_announcement_kind() == "export"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"export.file_status") and export_ok
	var sentinel := FileAccess.open(target, FileAccess.WRITE)
	if sentinel != null:
		sentinel.store_string("SENTINEL\n")
		sentinel.close()
	var overwritten: Dictionary = panel.export_maintenance(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp")
			and not panel.confirm_open(),
		"export.overwrite_atomic") and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_maintenance(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("maintenance.tsv")
			and FileAccess.file_exists(
				dir_target.path_join("maintenance.tsv")),
		"export.directory_target") and export_ok
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_before
			and not panel.confirm_open()
			and _signal_count == 0,
		"readonly.export_no_mutation") and readonly_ok

	# --- caps, bounds, IO failure ------------------------------------------
	panel.set_export_bounds(23, 0)
	var too_many: Dictionary = panel.export_maintenance(base.path_join("too_many.tsv"))
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and panel.status_text()
				== "Maintenance preview too large to export."
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows") and bounds_ok
	panel.set_export_bounds(0, 20)
	var too_big: Dictionary = panel.export_maintenance(base.path_join("too_big.tsv"))
	bounds_ok = _check(
		str(too_big.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("too_big.tsv"))
			and not FileAccess.file_exists(base.path_join("too_big.tsv.tmp")),
		"bounds.bytes") and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore") and bounds_ok
	panel.refresh(_large_payload(400))
	var large_rows: Array = panel.export_rows()
	var large_result: Dictionary = panel.export_maintenance(
		base.path_join("large.tsv"))
	bounds_ok = _check(
		large_rows.size() == 1215
			and not panel.export_within_bounds()
			and str(large_result.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("large.tsv")),
		"bounds.default_row_cap") and bounds_ok
	panel.set_export_bounds(1024, 1)
	bounds_ok = _check(
		str(panel.export_maintenance(base.path_join("byte_cap.tsv")).get("status", ""))
			== "too_large"
			and not FileAccess.file_exists(base.path_join("byte_cap.tsv")),
		"bounds.default_byte_cap") and bounds_ok
	panel.set_export_bounds(0, 0)
	panel.refresh(payload)
	var blocked_parent := base.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failure_target := blocked_parent.path_join("maintenance.tsv")
	var failed: Dictionary = panel.export_maintenance(failure_target)
	bounds_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= 160
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp")
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.io_failure") and bounds_ok

	# Closed panel refuses non-mutating and preserves existing exported file.
	panel.visible = false
	empty_ok = _check(
		not panel.actions_visible()
			and not panel.copy_button().is_visible_in_tree(),
		"empty.closed_hidden") and empty_ok
	var closed_copy: Dictionary = panel.copy_maintenance()
	var closed_export: Dictionary = panel.export_maintenance(
		base.path_join("closed.tsv"))
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text()
				== "Maintenance panel closed; nothing to export."
			and not FileAccess.file_exists(base.path_join("closed.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"empty.closed_refusal") and empty_ok
	panel.visible = true
	panel.refresh(payload)
	await get_tree().process_frame
	empty_ok = _check(
		panel.actions_visible()
			and not panel.copy_button().disabled
			and not panel.export_button().disabled,
		"empty.reopen_restores") and empty_ok

	# --- focus / activation / confirmation independence --------------------
	panel.refresh(payload)
	panel.focus_first()
	focus_ok = _check(
		panel.focused_control_id() == "repair"
			and panel.has_control_focus(),
		"focus.first_repair") and focus_ok
	focus_ok = _check(
		panel.focus_copy() and panel.focused_control_id() == "copy"
			and panel.has_action_focus()
			and panel.action_focus_neighbors_ok(),
		"focus.copy_neighbors") and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export"
			and panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.action_left_right") and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export"
			and panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"pad.key_action_left_right") and pad_ok
	var copy_req: int = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"focus.enter_copy") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.copy_requests() == copy_req + 1,
		"focus.space_copy") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_A) and panel.copy_requests() == copy_req + 1,
		"focus.a_copy") and focus_ok
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(
		panel.copy_requests() == copy_req + 1,
		"focus.click_copy") and focus_ok
	focus_ok = _check(
		panel.focus_export() and panel.focused_control_id() == "export",
		"focus.export") and focus_ok
	var export_req: int = panel.export_requests()
	focus_ok = _check(
		panel.handle_pad("ui_accept") and panel.export_requests() == export_req + 1,
		"focus.pad_accept_export") and focus_ok
	export_req = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.export_requests() == export_req + 1,
		"focus.enter_export") and focus_ok
	export_req = panel.export_requests()
	panel.export_button().pressed.emit()
	focus_ok = _check(
		panel.export_requests() == export_req + 1,
		"focus.click_export") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.focus_copy()
			and panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"focus.ctrl_c_copy") and focus_ok
	focus_ok = _check(
		panel.focus_export() and panel.handle_pad("ui_up")
			and panel.focused_control_id() == "repair",
		"focus.action_up_repair") and focus_ok
	# Repair all confirmation still opens Cancel-default, moves focus with
	# Left/Right, cancels, and is never triggered by copy/export.
	focus_ok = _check(
		panel.focus_first() and panel.press_repair_all()
			and panel.confirm_open()
			and panel.focused_control_id() == "cancel"
			and panel.handle_pad("ui_right")
			and panel.focused_control_id() == "confirm"
			and panel.handle_pad("ui_left")
			and panel.focused_control_id() == "cancel"
			and panel.actions_visible(),
		"focus.confirm_unaffected") and focus_ok
	copy_req = panel.copy_requests()
	export_req = panel.export_requests()
	panel.copy_button().pressed.emit()
	panel.export_button().pressed.emit()
	focus_ok = _check(
		panel.copy_requests() == copy_req + 1
			and panel.export_requests() == export_req + 1
			and panel.confirm_open()
			and panel.focused_control_id() == "cancel"
			and _signal_count == 0,
		"focus.actions_during_confirm") and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_cancel") and not panel.confirm_open()
			and panel.focused_control_id() == "repair"
			and _signal_count == 0,
		"focus.confirm_cancel") and focus_ok
	# Refused preview disables Repair all but keeps Copy/Export focusable.
	panel.refresh(_refused_payload())
	panel.focus_first()
	focus_ok = _check(
		not panel.repair_button_enabled()
			and panel.focused_control_id() == "copy"
			and panel.actions_visible(),
		"focus.refused_actions_fallback") and focus_ok
	panel.refresh(_empty_payload())
	focus_ok = _check(
		not panel.focus_first()
			and not panel.has_control_focus()
			and not panel.actions_visible()
			and not panel.focus_copy(),
		"focus.empty_no_target") and focus_ok

	# --- EN / DE / pseudo labels and bounded a11y --------------------------
	panel.refresh(payload)
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_copy_label := panel.copy_button().text
	var en_export_label := panel.export_button().text
	var en_columns: Array = panel.export_columns()
	panel.copy_maintenance()
	var en_copy_status := panel.status_text()
	panel.export_maintenance(target)
	var en_export_status := panel.status_text()
	i18n_ok = _check(
		en_copy_label == "Copy"
			and en_export_label == "Export TSV"
			and en_columns[0] == "Section"
			and en_columns[4] == "Missing"
			and en_copy_status
				== "Clipboard unavailable; 24 maintenance rows recorded."
			and en_export_status
				== "Exported 24 maintenance rows to maintenance.tsv.",
		"i18n.en_baseline") and i18n_ok
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	var de_table: Dictionary = WorldI18n.TABLES.get("de", {})
	var maintenance_key_count := 0
	var raw_keys_ok := true
	for key in en_table.keys():
		if not str(key).begins_with("base.ui.maintenance."):
			continue
		maintenance_key_count += 1
		var raw_en := str(en_table[key])
		var raw_de := str(de_table.get(key, ""))
		if raw_en.is_empty() or raw_de.is_empty() \
				or raw_en.begins_with("!") or raw_de.begins_with("!"):
			raw_keys_ok = false
			_failures.append("i18n.raw_%s" % str(key))
	i18n_ok = _check(
		raw_keys_ok and maintenance_key_count >= 91,
		"i18n.en_de_key_parity") and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(payload)
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_maintenance()
	var de_copy_status := panel.status_text()
	var de_copy_text: String = panel.last_copied_text()
	panel.export_maintenance(target)
	var de_export_status := panel.status_text()
	var de_text := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.copy_button().text != en_copy_label
			and panel.export_button().text != en_export_label
			and panel.export_columns()[0] == "Abschnitt"
			and panel.export_columns()[4] == "Fehlend"
			and panel.export_columns() != en_columns,
		"i18n.de_labels_columns") and i18n_ok
	i18n_ok = _check(
		de_text == de_copy_text
			and de_text.begins_with(
				"# Instandhaltung — Passende Gebäude: 3 · Reparaturkosten: %s\n"
					% i18n.format_float(365.75, 2))
			and de_text.contains(
				"Abschnitt\tID\tFeld\tWert\tFehlend\n")
			and de_text.contains("\tVerfügbar\t")
			and de_text.contains("\tKeine Ablehnung.")
			and not de_text.contains("!base.ui."),
		"i18n.de_export_text") and i18n_ok
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Instandhaltungszeilen")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and not de_export_status.contains("!base.ui."),
		"i18n.de_status") and i18n_ok
	i18n_ok = _check(
		str(de_snapshot.get("copy", "")) == "Kopieren"
			and str(de_snapshot.get("export", "")) == "TSV exportieren"
			and str(de_snapshot.get("copy_desc", ""))
				!= str(en_snapshot.get("copy_desc", ""))
			and str(de_snapshot.get("export_desc", ""))
				!= str(en_snapshot.get("export_desc", ""))
			and not str(de_snapshot.get("status", "")).contains("!base.ui.")
			and not str(de_snapshot.get("live_name", "")).contains("!base.ui."),
		"i18n.de_a11y") and i18n_ok
	i18n.set_locale("en")
	var pseudo_table := {}
	for key in en_table.keys():
		if str(key).begins_with("base.ui.maintenance."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(payload)
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_maintenance()
	var pseudo_status := panel.status_text()
	panel.export_maintenance(target)
	var pseudo_file := FileAccess.get_file_as_string(target)
	var pseudo_bounds_ok := true
	for key in ["copy", "export", "live_name"]:
		var value := str(pseudo_snapshot.get(key, ""))
		if value.is_empty() or value.contains("!base.ui.") \
				or value.length() > A11Y_NAME_LIMIT:
			pseudo_bounds_ok = false
			_failures.append("i18n.pseudo_name_%s" % key)
	for key in ["copy_desc", "export_desc", "status_desc", "live"]:
		var value := str(pseudo_snapshot.get(key, ""))
		if value.is_empty() or value.contains("!base.ui.") \
				or value.length() > A11Y_DESC_LIMIT:
			pseudo_bounds_ok = false
			_failures.append("i18n.pseudo_desc_%s" % key)
	pseudo_bounds_ok = pseudo_bounds_ok \
		and str(pseudo_snapshot.get("copy", "")).contains("«") \
		and str(pseudo_snapshot.get("export", "")).contains("«") \
		and panel.copy_button().text.contains("«") \
		and not panel.copy_button().text.contains("!base.ui.") \
		and pseudo_status.length() <= 160 \
		and panel.last_announcement().length() <= A11Y_NAME_LIMIT \
		and panel.live_region().text.length() <= A11Y_NAME_LIMIT \
		and str(pseudo_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT \
		and not pseudo_status.contains("!base.ui.") \
		and pseudo_file == panel.export_text() \
		and pseudo_file == panel.last_copied_text()
	i18n_ok = _check(pseudo_bounds_ok, "i18n.pseudo_bounds") and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(payload)
	i18n_ok = _check(
		panel.copy_button().text == en_copy_label
			and panel.export_button().text == en_export_label
			and panel.export_columns() == en_columns,
		"i18n.en_restore") and i18n_ok

	# Repeated copy/export remains deterministic and changes no panel state.
	var state_after := JSON.stringify(panel.state())
	for _index in 3:
		panel.copy_maintenance()
		panel.export_maintenance(target)
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_after
			and panel.export_text() == text_before
			and FileAccess.get_file_as_string(target) == text_before
			and panel.last_copy_result().get("rows", -1) == 24
			and not panel.confirm_open()
			and _signal_count == 0,
		"readonly.deterministic") and readonly_ok

	panel.queue_free()
	await get_tree().process_frame

	# --- real world wiring: pad/keyboard/Ctrl+C/photo/checksums ------------
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	world.reset_notification_history()
	var world_panel = world.maintenance_panel
	pad_ok = _check(world_panel != null, "world.panel") and pad_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		var blueprint_path := _ensure_blueprint(base, world)
		var spot := _find_spot(world, FIXTURE_X, FIXTURE_Z, blueprint_path)
		var placed: Dictionary = world.core.world_place_blueprint(
			SEED, blueprint_path, spot.x, spot.y, 0)
		pad_ok = _check(bool(placed.get("ok", false)), "world.fixture_place") and pad_ok
		var save_path := base.path_join("readonly.json")
		if FileAccess.file_exists(save_path):
			DirAccess.remove_absolute(save_path)
		var saved: Dictionary = world.core.world_save(save_path)
		var save_ok := _check(bool(saved.get("ok", false)), "world.save_before") \
			and pad_ok
		var save_bytes := FileAccess.get_file_as_bytes(save_path) \
			if FileAccess.file_exists(save_path) else PackedByteArray()
		var checks_before := _world_checksums(world.core)
		var before_selected: int = world.selected_id
		var before_paused: bool = world.time_paused
		var before_rate: int = world.time_rate
		var before_calls: int = world._repair_all_calls
		pad_ok = _check(world._toggle_dashboard(), "world.open_dashboard") and pad_ok
		await get_tree().process_frame
		world_panel.refresh(payload)
		world_panel.focus_first()
		pad_ok = _check(
			world_panel.focused_control_id() == "repair"
				and world._dispatch_gamepad("ui_down")
				and world_panel.focused_action() == "copy"
				and world._dispatch_gamepad("ui_right")
				and world_panel.focused_action() == "export",
			"world.pad_down_and_right") and pad_ok
		var world_export_req: int = world_panel.export_requests()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.export_requests() == world_export_req + 1
				and FileAccess.file_exists(
					ProjectSettings.globalize_path(
						base.path_join("world").path_join("maintenance.tsv")))
				and not world_panel.confirm_open()
				and world._repair_all_calls == before_calls
				and not world.time_paused,
			"world.pad_accept_export") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy"
				and world._dispatch_gamepad("ui_up")
				and world_panel.focused_control_id() == "repair",
			"world.pad_left_and_up") and pad_ok
		# Repair all pad confirm still works and cancels safely.
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.confirm_open()
				and world_panel.focused_control_id() == "cancel",
			"world.pad_open_confirm") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_right")
				and world_panel.focused_control_id() == "confirm"
				and world._dispatch_gamepad("ui_left")
				and world_panel.focused_control_id() == "cancel"
				and world._dispatch_gamepad("ui_cancel")
				and not world_panel.confirm_open()
				and world.dashboard_visible
				and world_panel.focused_control_id() == "repair",
			"world.confirm_cancel_flow") and pad_ok
		# Keyboard Ctrl+C, Enter/Space/A and Left/Right through world input.
		world_panel.focus_copy()
		var world_copy_req: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == text_before
				and world_panel.has_action_focus()
				and world_panel.focused_action() == "copy"
				and not world_panel.confirm_open(),
			"world.ctrl_c_copy") and pad_ok
		world_panel.focus_export()
		world_export_req = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and not world.time_paused,
			"world.space_export") and pad_ok
		world_panel.focus_copy()
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1,
			"world.a_copy") and pad_ok
		world_panel.focus_export()
		world_export_req = world_panel.export_requests()
		world._unhandled_input(_key(KEY_ENTER))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1,
			"world.enter_export") and pad_ok
		world._unhandled_input(_key(KEY_LEFT))
		var left_action: String = world_panel.focused_action()
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(
			left_action == "copy"
				and world_panel.focused_action() == "export",
			"world.key_left_right") and pad_ok
		# Closed dashboard refuses copy/export without writing.
		world._toggle_dashboard()
		pad_ok = _check(
			not world.dashboard_visible
				and not world_panel.actions_visible(),
			"world.closed_hidden") and pad_ok
		var closed_world_copy: Dictionary = world_panel.copy_maintenance()
		var closed_world_export: Dictionary = world_panel.export_maintenance(
			base.path_join("world_closed.tsv"))
		pad_ok = _check(
			str(closed_world_copy.get("status", "")) == "closed"
				and str(closed_world_copy.get("text", "x")).is_empty()
				and str(closed_world_export.get("status", "")) == "closed"
				and not FileAccess.file_exists(
					base.path_join("world_closed.tsv")),
			"world.closed_refuses") and pad_ok
		# Photo mode hides the panel and refuses copy/export; restore works.
		world._toggle_dashboard()
		world_panel.refresh(payload)
		var entered_photo: bool = world._toggle_photo_mode()
		pad_ok = _check(
			entered_photo and not world.dashboard_panel.is_visible_in_tree()
				and not world_panel.is_visible_in_tree()
				and not world_panel.actions_visible(),
			"world.photo_hides") and pad_ok
		var photo_copy: Dictionary = world_panel.copy_maintenance()
		var photo_export: Dictionary = world_panel.export_maintenance(
			base.path_join("photo.tsv"))
		pad_ok = _check(
			str(photo_copy.get("status", "")) == "closed"
				and str(photo_export.get("status", "")) == "closed"
				and not FileAccess.file_exists(base.path_join("photo.tsv")),
			"world.photo_refuses") and pad_ok
		world._toggle_photo_mode()
		await get_tree().process_frame
		world_panel.refresh(payload)
		pad_ok = _check(
			not world.photo_mode.is_active()
				and world.dashboard_panel.is_visible_in_tree()
				and world_panel.actions_visible(),
			"world.photo_restores") and pad_ok
		readonly_ok = _check(
			_world_checksums(world.core) == checks_before
				and world.selected_id == before_selected
				and world.time_paused == before_paused
				and world.time_rate == before_rate
				and world._repair_all_calls == before_calls
				and save_ok
				and FileAccess.file_exists(save_path)
				and FileAccess.get_file_as_bytes(save_path) == save_bytes,
			"readonly.world_checksums_save") and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)

	_remove_tree(base)
	var flags := {
		"copy": copy_ok,
		"export": export_ok,
		"full": full_ok,
		"absent": absent_ok,
		"empty": empty_ok,
		"bounds": bounds_ok,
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
			"MAINTENANCE_EXPORT status=ok checks=%d copy=%d export=%d full=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["copy"]),
				_flag(flags["export"]),
				_flag(flags["full"]),
				_flag(flags["absent"]),
				_flag(flags["empty"]),
				_flag(flags["bounds"]),
				_flag(flags["focus"]),
				_flag(flags["pad"]),
				_flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		print("MAINTENANCE_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("MAINTENANCE_EXPORT_FAIL %s" % failure)
	print(
		"MAINTENANCE_EXPORT status=failed checks=%d copy=%d export=%d full=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			_flag(flags["copy"]),
			_flag(flags["export"]),
			_flag(flags["full"]),
			_flag(flags["absent"]),
			_flag(flags["empty"]),
			_flag(flags["bounds"]),
			_flag(flags["focus"]),
			_flag(flags["pad"]),
			_flag(flags["i18n"]),
			_flag(flags["readonly"]),
		]
	)
	print("MAINTENANCE_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _add_child(node, i18n, export_dir: String) -> void:
	add_child(node)
	node.configure(i18n)
	node.set_export_dir(export_dir)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _world_checksums(core) -> Dictionary:
	var population: Dictionary = core.population_state()
	var economy: Dictionary = core.economy_state()
	var construction: Dictionary = core.construction_sites()
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(core.utilities_checksum()),
		"services": str(core.services_checksum()),
	}


func _ensure_blueprint(base: String, world) -> String:
	var path := base.path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var core = world.core if world != null else null
	if core == null:
		return ""
	if not core.create_editor_volume(0, 0, 0):
		return ""
	if not core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = core.editor_save_blueprint(
		path, "local:acceptance_house", BUILDING_NAME)
	return path if bool(saved.get("ok", false)) else ""


func _find_spot(world, x: float, z: float, blueprint_path: String) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var spot := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var result: Dictionary = world.core.world_validate_placement(
					SEED, blueprint_path, spot.x, spot.y, 0)
				if bool(result.get("ok", false)):
					return spot
	return Vector2(x, z)


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(ch, ch))
	return out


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
