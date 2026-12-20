extends Node

## Headless contract for deterministic Copy / Export TSV actions on the
## read-only Ctrl+V land value panel.
##
## Fixed payloads exercise exact TSV text, TSV escaping (tabs/newlines/CR/
## quotes), deterministic Default row order independent of the presentation
## sort, empty/unavailable and missing/non-finite refusal (`—` + reason),
## injected export dir, atomic `.tmp` + rename and failure cleanup, 1,024-row /
## 1 MiB bounds, keyboard/pad/mouse focus ring and Ctrl+C, EN/DE/pseudo bounded
## a11y, and unchanged model/bridge stores, checksums, and save bytes.
##
## Run with `--headless`; prints exactly:
##   LAND_VALUE_EXPORT status=ok checks=<n> copy=1 export=1 deterministic=1 escape=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const LandValuePanel = preload("res://land_value_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")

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

const EXPORT_KEYS := [
	"base.ui.land_value.copy",
	"base.ui.land_value.copy_desc",
	"base.ui.land_value.export",
	"base.ui.land_value.export_desc",
	"base.ui.land_value.copy_unavailable",
	"base.ui.land_value.copy_empty",
	"base.ui.land_value.copied",
	"base.ui.land_value.copy_clipboard_unavailable",
	"base.ui.land_value.export_unavailable",
	"base.ui.land_value.export_empty",
	"base.ui.land_value.export_too_large",
	"base.ui.land_value.export_failed",
	"base.ui.land_value.exported",
	"base.ui.land_value.export.summary",
	"base.ui.land_value.export.kind.settlement",
	"base.ui.land_value.export.kind.outside",
	"base.ui.land_value.export.kind.city",
	"base.ui.land_value.export.state.available",
	"base.ui.land_value.export.state.unavailable",
	"base.ui.land_value.export.reason.value",
	"base.ui.land_value.export.reason.rent",
	"base.ui.land_value.export.reason.area",
	"base.ui.land_value.export.reason.count",
	"base.ui.land_value.export.reason.band",
	"base.ui.land_value.export.reason.signals",
	"base.ui.land_value.export.reason.contributions",
	"base.ui.land_value.export.reason.signal",
	"base.ui.land_value.export.reason.contribution",
	"base.ui.land_value.export.column.key",
	"base.ui.land_value.export.column.kind",
	"base.ui.land_value.export.column.settlement_id",
	"base.ui.land_value.export.column.name",
	"base.ui.land_value.export.column.buildings",
	"base.ui.land_value.export.column.value",
	"base.ui.land_value.export.column.band",
	"base.ui.land_value.export.column.rent",
	"base.ui.land_value.export.column.area",
	"base.ui.land_value.export.column.state",
	"base.ui.land_value.export.column.reason",
	"base.ui.land_value.export.column.drivers",
	"base.ui.land_value.export.column.contribution",
	"base.ui.land_value.export.column.signal",
	"base.ui.land_value.signal.school_coverage",
	"base.ui.land_value.signal.clinic_coverage",
	"base.ui.land_value.signal.fire_coverage",
	"base.ui.land_value.signal.police_coverage",
	"base.ui.land_value.signal.water_coverage",
	"base.ui.land_value.signal.power_coverage",
	"base.ui.land_value.signal.park_share",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	_run_synthetic_checks()
	await _run_world_checks()
	_report()


func _special_signals() -> Dictionary:
	return {
		"school_coverage": 1.0,
		"clinic_coverage": 0.5,
		"fire_coverage": 0.25,
		"police_coverage": 0.75,
		"water_coverage": 1.0,
		"power_coverage": 1.0,
		"park_share": 0.4,
		"crime_safety": 0.8,
		"industry_proximity": 0.2,
		"road_noise": 0.3,
		"condition": 0.9,
	}


func _special_state() -> Dictionary:
	var signals := _special_signals()
	return {
		"ok": true,
		"open": true,
		"placements": [
			{
				"placement_id": 101, "value": 1.5, "monthly_rent": 300.0,
				"area_m2": 50.0, "signals": signals.duplicate(true),
			},
			{
				"placement_id": 102, "value": 0.7, "monthly_rent": 120.5,
				"area_m2": 40.0, "signals": signals.duplicate(true),
			},
			{
				"placement_id": 103, "value": 2.0, "monthly_rent": 80.0,
				"area_m2": 30.0, "signals": signals.duplicate(true),
			},
		],
	}


func _special_settlements() -> Array:
	return [
		{"id": 1, "name": "Alpha\tTab \"Quote\"\nLine\rEnd"},
		{"id": 2, "name": "Beta"},
	]


func _special_model(reverse_placements: bool = false) -> Dictionary:
	var state := _special_state()
	if reverse_placements:
		(state["placements"] as Array).reverse()
	return LandValuePanel.build_model(
		state,
		{101: 1, 102: 2},
		_special_settlements()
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


func _many_rows_model(row_count: int) -> Dictionary:
	var rows: Array = []
	for index in row_count:
		rows.append({
			"key": "s%d" % index,
			"settlement_id": index,
			"name": "Row %d" % index,
			"count": 1,
			"average": 1.0,
			"band": "fair",
			"rent_total": 1.0,
			"area_m2": 1.0,
			"signals": {},
			"contributions": {},
			"drivers": [],
		})
	return {
		"open": true,
		"count": row_count,
		"average": 1.0,
		"band": "fair",
		"rent_total": float(row_count),
		"rows": rows,
	}


func _remove_dir_recursive(path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		if FileAccess.file_exists(abs_path):
			DirAccess.remove_absolute(abs_path)
		return
	var dir := DirAccess.open(abs_path)
	if dir == null:
		return
	for name in dir.get_files():
		DirAccess.remove_absolute(abs_path.path_join(name))
	for name in dir.get_directories():
		_remove_dir_recursive(abs_path.path_join(name))
	DirAccess.remove_absolute(abs_path)


func _global(path: String) -> String:
	return ProjectSettings.globalize_path(path)


func _run_synthetic_checks() -> void:
	var i18n = WorldI18n.new("en")
	var panel = LandValuePanel.new()
	add_child(panel)
	panel.configure(i18n)

	# --- i18n parity: every new key resolves in EN and DE -------------------
	for locale in ["en", "de"]:
		i18n.set_locale(locale)
		for key in EXPORT_KEYS:
			var value := str(i18n.t(key))
			if value.begins_with("!") or value.ends_with("!") or value.is_empty():
				_check(false, "i18n.key_%s_%s" % [locale, key])
	i18n.set_locale("en")
	panel.configure(i18n)

	var export_dir := "user://land_value_export_test"
	_remove_dir_recursive(export_dir)
	panel.set_export_dir(export_dir)
	var model := _special_model()
	var model_snapshot := model.duplicate(true)
	if not _check(panel.open(model), "setup.open"):
		panel.queue_free()
		return

	# --- action controls visible/enabled only when populated -----------------
	var copy_button: Button = panel.copy_button()
	var export_button: Button = panel.export_button()
	_check(copy_button != null and export_button != null, "actions.buttons")
	_check(copy_button.is_visible_in_tree() and not copy_button.disabled, "actions.copy_enabled")
	_check(export_button.is_visible_in_tree() and not export_button.disabled, "actions.export_enabled")
	_check(panel.action_text("copy") == "Copy", "actions.copy_text")
	_check(panel.action_text("export") == "Export TSV", "actions.export_text")
	_check(panel.focus_ring_style_ok(), "actions.focus_ring")
	_check(
		panel.focusable_action_ids()
			== ["sort:default", "sort:value", "sort:rent", "sort:name",
				"s1", "s2", "outside", "copy", "export", "close"],
		"actions.ring_order"
	)
	_check(panel.export_filename() == "land_value.tsv", "actions.filename")
	_check(panel.export_limits() == {"rows": 1024, "bytes": 1048576}, "actions.default_limits")
	_check(panel.export_path() == export_dir.path_join("land_value.tsv"), "actions.export_path")

	# --- exact deterministic TSV text and escaping ---------------------------
	var baseline_text := panel.export_text()
	var baseline_rows := panel.export_rows()
	var columns := panel.export_columns()
	_check(baseline_rows.size() == 3, "export.row_count")
	_check(columns.size() == 29, "export.column_count")
	_check(
		baseline_text.begins_with("# Land value & rent — 3 buildings · average 1.40 (High) · rent 500.50\n"),
		"export.summary_line"
	)
	_check(
		baseline_text.contains("\n" + "\t".join(PackedStringArray(columns)) + "\n"),
		"export.header_line"
	)
	var escaped_name := "\"Alpha\tTab \"\"Quote\"\"\nLine\rEnd\""
	_check(
		panel.tsv_escape("Alpha\tTab \"Quote\"\nLine\rEnd") == escaped_name,
		"escape.special"
	)
	_check(panel.tsv_escape("plain") == "plain", "escape.plain")
	_check(panel.tsv_escape("tab\there") == "\"tab\there\"", "escape.tab")
	_check(panel.tsv_escape("line\nhere") == "\"line\nhere\"", "escape.newline")
	_check(panel.tsv_escape("cr\rhere") == "\"cr\rhere\"", "escape.cr")
	_check(panel.tsv_escape("quote\"here") == "\"quote\"\"here\"", "escape.quote")
	_check(
		baseline_text.contains("\ns1\tSettlement\t1\t" + escaped_name + "\t1\t1.50\tHigh\t300.00\t50.00\tAvailable\t"),
		"export.first_row_exact"
	)
	_check(
		baseline_text.contains("\ns2\tSettlement\t2\tBeta\t1\t0.70\tLow\t120.50\t40.00\tAvailable\t"),
		"export.second_row"
	)
	_check(
		baseline_text.contains("\noutside\tOutside\t—\tOutside settlements\t1\t2.00\tHigh\t80.00\t30.00\tAvailable\t"),
		"export.outside_row"
	)
	_check(baseline_text.ends_with("\n"), "export.trailing_newline")
	_check(not baseline_text.contains("\r\n"), "export.lf_endings")
	var row_keys: Array = []
	for row in baseline_rows:
		row_keys.append(str((row as Array)[0]))
	_check(row_keys == ["s1", "s2", "outside"], "export.default_order")

	# --- sort/filter/UI cap independence -------------------------------------
	for mode in ["value", "rent", "name", "default"]:
		_check(panel.set_sort_mode(mode, false), "deterministic.set_%s" % mode)
		_check(panel.export_text() == baseline_text, "deterministic.text_%s" % mode)
		_check(panel.export_rows() == baseline_rows, "deterministic.rows_%s" % mode)
	panel.close()
	_check(panel.open(_special_model(true)), "deterministic.reverse_open")
	_check(panel.export_text() == baseline_text, "deterministic.reverse_text")
	_check(panel.export_rows() == baseline_rows, "deterministic.reverse_rows")
	panel.close()
	_check(panel.open(model), "deterministic.reopen")

	# --- copy: headless clipboard fallback status and identical text ---------
	var announce_before := panel.announce_count()
	var copy_result: Dictionary = panel.copy_land_value()
	_check(bool(copy_result.get("ok", false)), "copy.ok")
	_check(str(copy_result.get("status", "")) == "unavailable", "copy.headless_status")
	_check(str(copy_result.get("reason", "")) == "headless", "copy.headless_reason")
	_check(not bool(copy_result.get("clipboard", true)), "copy.clipboard_false")
	_check(not bool(copy_result.get("written", true)), "copy.written_false")
	_check(int(copy_result.get("rows", 0)) == 3, "copy.rows")
	_check(str(copy_result.get("text", "")) == baseline_text, "copy.exact_text")
	_check(panel.last_copied_text() == baseline_text, "copy.last_text")
	_check(panel.copy_requests() == 1, "copy.requests")
	_check(
		panel.status_text() == "Clipboard unavailable; 3 land value rows recorded.",
		"copy.status_text"
	)
	_check(panel.status_visible(), "copy.status_visible")
	_check(panel.last_announcement_kind() == "copy", "copy.announce_kind")
	_check(panel.last_announcement() == panel.status_text(), "copy.announce_text")
	_check(panel.announce_count() == announce_before + 1, "copy.announce_count")
	_check(panel.live_region().accessibility_live == 1, "copy.live_polite")
	_check(not FileAccess.file_exists(panel.export_path()), "copy.no_file")

	# --- export: exact text, atomic write, overwrite, no .tmp ----------------
	var export_result: Dictionary = panel.export_land_value()
	_check(bool(export_result.get("ok", false)), "export.ok")
	_check(str(export_result.get("status", "")) == "exported", "export.status")
	_check(bool(export_result.get("written", false)), "export.written")
	_check(int(export_result.get("rows", 0)) == 3, "export.rows")
	_check(int(export_result.get("bytes", 0)) == baseline_text.to_utf8_buffer().size(), "export.bytes")
	_check(str(export_result.get("text", "")) == baseline_text, "export.exact_text")
	var abs_path := str(export_result.get("path", ""))
	_check(abs_path == _global(panel.export_path()), "export.abs_path")
	_check(str(export_result.get("file", "")) == panel.export_path(), "export.file")
	_check(FileAccess.file_exists(abs_path), "export.file_exists")
	var written_text := FileAccess.get_file_as_string(abs_path)
	_check(written_text == baseline_text, "export.file_exact_text")
	_check(not FileAccess.file_exists(abs_path + ".tmp"), "export.no_tmp")
	_check(panel.last_exported_text() == baseline_text, "export.last_text")
	_check(panel.last_export_path() == abs_path, "export.last_path")
	_check(panel.export_requests() == 1, "export.requests")
	_check(
		panel.status_text() == "Exported 3 land value rows to land_value.tsv.",
		"export.status_text"
	)
	_check(panel.last_announcement_kind() == "export", "export.announce_kind")
	# Re-export replaces atomically and still leaves no .tmp sibling.
	var second_result: Dictionary = panel.export_land_value()
	_check(bool(second_result.get("ok", false)), "export.overwrite_ok")
	_check(FileAccess.get_file_as_string(abs_path) == baseline_text, "export.overwrite_text")
	_check(not FileAccess.file_exists(abs_path + ".tmp"), "export.overwrite_no_tmp")
	# Sorting never changes exported bytes.
	panel.set_sort_mode("name", false)
	var sorted_export: Dictionary = panel.export_land_value()
	_check(str(sorted_export.get("text", "")) == baseline_text, "export.sort_independent")
	_check(FileAccess.get_file_as_string(abs_path) == baseline_text, "export.sort_file_independent")

	# --- bounds: row and byte caps refuse before any write -------------------
	panel.set_export_bounds(2, 1048576)
	FileAccess.open(abs_path, FileAccess.WRITE).store_string("sentinel")
	var row_cap_result: Dictionary = panel.export_land_value()
	_check(not bool(row_cap_result.get("ok", true)), "bounds.row_refused")
	_check(str(row_cap_result.get("status", "")) == "too_large", "bounds.row_status")
	_check(str(row_cap_result.get("error", "")) == "too_large", "bounds.row_error")
	_check(FileAccess.get_file_as_string(abs_path) == "sentinel", "bounds.row_no_overwrite")
	_check(panel.status_text() == "Land value rows too large to export.", "bounds.row_status_text")
	panel.set_export_bounds(3, 10)
	var byte_cap_result: Dictionary = panel.export_land_value()
	_check(not bool(byte_cap_result.get("ok", true)), "bounds.byte_refused")
	_check(str(byte_cap_result.get("status", "")) == "too_large", "bounds.byte_status")
	_check(FileAccess.get_file_as_string(abs_path) == "sentinel", "bounds.byte_no_overwrite")
	panel.set_export_bounds(0, 0)
	_check(panel.export_limits() == {"rows": 1024, "bytes": 1048576}, "bounds.restore")
	var good_again: Dictionary = panel.export_land_value()
	_check(bool(good_again.get("ok", false)), "bounds.restore_export")
	_check(FileAccess.get_file_as_string(abs_path) == baseline_text, "bounds.restore_text")

	# Default 1,024-row cap: 1,024 rows pass, 1,025 refuse.
	panel.close()
	_check(panel.open(_many_rows_model(1024)), "bounds.1024_open")
	_check(panel.export_rows().size() == 1024, "bounds.1024_rows")
	_check(panel.export_within_bounds(), "bounds.1024_within")
	panel.close()
	_check(panel.open(_many_rows_model(1025)), "bounds.1025_open")
	_check(panel.export_rows().size() == 1025, "bounds.1025_rows")
	_check(not panel.export_within_bounds(), "bounds.1025_outside")
	var many_result: Dictionary = panel.export_land_value()
	_check(str(many_result.get("status", "")) == "too_large", "bounds.1025_refused")
	_check(FileAccess.get_file_as_string(abs_path) == baseline_text, "bounds.1025_no_overwrite")
	panel.close()

	# --- missing/non-finite values never fabricate zeros ---------------------
	_check(panel.open(_invalid_model()), "missing.open")
	var missing_rows := panel.export_rows()
	_check(missing_rows.size() == 4, "missing.rows")
	var missing_s10: Array = missing_rows[0]
	_check(str(missing_s10[5]) == "—", "missing.value_dash")
	_check(str(missing_s10[6]) == "—", "missing.band_dash")
	_check(str(missing_s10[9]) == "Unavailable", "missing.state_unavailable")
	_check(
		str(missing_s10[10]).contains("missing or non-finite land value")
			and str(missing_s10[10]).contains("missing or non-finite area")
			and str(missing_s10[10]).contains("contributions unavailable")
			and str(missing_s10[10]).contains("signals unavailable"),
		"missing.reasons"
	)
	_check(str(missing_s10[12]) == "—", "missing.contribution_dash")
	_check(str(missing_s10[18]) == "—", "missing.signal_dash")
	_check(str(missing_rows[1][5]) == "—", "missing.nan_value_dash")
	_check(str(missing_rows[2][5]) == "1.40", "missing.valid_value")
	_check(str(missing_rows[2][7]) == "20.00", "missing.valid_rent")
	_check(str(missing_rows[2][8]) == "—", "missing.area_dash")
	_check(str(missing_rows[2][9]) == "Available", "missing.valid_state")
	_check(
		str(missing_rows[2][10]).contains("missing or non-finite area"),
		"missing.area_reason"
	)
	_check(str(missing_rows[3][7]) == "—", "missing.bad_rent_dash")
	_check(
		str(missing_rows[3][10]).contains("missing or non-finite rent"),
		"missing.rent_reason"
	)

	# --- empty/unavailable/closed refusal ------------------------------------
	panel.close()
	_check(panel.open(_empty_model(true)), "empty.open")
	_check(not copy_button.is_visible_in_tree() and copy_button.disabled, "empty.copy_hidden")
	_check(not export_button.is_visible_in_tree() and export_button.disabled, "empty.export_hidden")
	_check(panel.focusable_action_ids() == ["close"], "empty.ring")
	var empty_copy: Dictionary = panel.copy_land_value()
	_check(str(empty_copy.get("status", "")) == "empty", "empty.copy_status")
	_check(str(empty_copy.get("reason", "")) == "empty", "empty.copy_reason")
	_check(not bool(empty_copy.get("ok", true)), "empty.copy_ok_false")
	_check(panel.status_text() == "No land value rows to copy.", "empty.copy_status_text")
	var empty_export: Dictionary = panel.export_land_value()
	_check(str(empty_export.get("status", "")) == "empty", "empty.export_status")
	_check(str(empty_export.get("error", "")) == "empty", "empty.export_error")
	_check(panel.status_text() == "No land value rows to export.", "empty.export_status_text")
	panel.close()
	_check(panel.open(_empty_model(false)), "unavailable.open")
	var unavailable_copy: Dictionary = panel.copy_land_value()
	_check(str(unavailable_copy.get("status", "")) == "unavailable", "unavailable.copy_status")
	_check(str(unavailable_copy.get("reason", "")) == "unavailable", "unavailable.copy_reason")
	_check(
		panel.status_text() == "Land value data unavailable; nothing to copy.",
		"unavailable.copy_status_text"
	)
	var unavailable_export: Dictionary = panel.export_land_value()
	_check(str(unavailable_export.get("status", "")) == "unavailable", "unavailable.export_status")
	_check(str(unavailable_export.get("error", "")) == "unavailable", "unavailable.export_error")
	panel.close()
	# Closed panel refuses even with the last populated model still cached.
	panel.open(model)
	panel.close()
	var closed_copy: Dictionary = panel.copy_land_value()
	_check(str(closed_copy.get("status", "")) == "unavailable", "closed.copy_status")
	_check(str(closed_copy.get("reason", "")) == "closed", "closed.copy_reason")
	var closed_export: Dictionary = panel.export_land_value()
	_check(str(closed_export.get("status", "")) == "unavailable", "closed.export_status")
	_check(str(closed_export.get("error", "")) == "closed", "closed.export_error")

	# --- invalid dir and failure cleanup -------------------------------------
	panel.open(model)
	var blocker := _global("user://lv_blocker")
	_remove_dir_recursive("user://lv_blocker")
	FileAccess.open(blocker, FileAccess.WRITE).store_string("x")
	panel.set_export_dir("user://lv_blocker/sub")
	var mkdir_result: Dictionary = panel.export_land_value()
	_check(str(mkdir_result.get("status", "")) == "failed", "invalid_dir.status")
	_check(str(mkdir_result.get("error", "")) == "mkdir_failed", "invalid_dir.error")
	_check(not bool(mkdir_result.get("written", true)), "invalid_dir.not_written")
	_check(panel.status_text() == "Export failed: mkdir_failed.", "invalid_dir.status_text")
	_remove_dir_recursive("user://lv_blocker")
	# Rename onto an existing directory fails and removes the .tmp sibling.
	var rename_dir := "user://lv_rename_dir"
	_remove_dir_recursive(rename_dir)
	DirAccess.make_dir_recursive_absolute(_global(rename_dir))
	DirAccess.make_dir_recursive_absolute(_global(rename_dir.path_join("land_value.tsv")))
	panel.set_export_dir(rename_dir)
	var rename_result: Dictionary = panel.export_land_value()
	_check(str(rename_result.get("status", "")) == "failed", "rename_fail.status")
	_check(str(rename_result.get("error", "")) == "rename_failed", "rename_fail.error")
	_check(
		not FileAccess.file_exists(_global(rename_dir.path_join("land_value.tsv.tmp"))),
		"rename_fail.tmp_cleaned"
	)
	_check(
		DirAccess.dir_exists_absolute(_global(rename_dir.path_join("land_value.tsv"))),
		"rename_fail.dir_intact"
	)
	_remove_dir_recursive(rename_dir)
	panel.set_export_dir(export_dir)

	# --- focus/pad/keyboard/mouse and Ctrl+C ---------------------------------
	panel.close()
	panel.open(model)
	_check(panel.focus_action("copy"), "focus.copy")
	_check(panel.focused_action_id() == "copy", "focus.copy_id")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_action_id() == "export", "focus.right_export")
	_check(panel.handle_key(KEY_LEFT) and panel.focused_action_id() == "copy", "focus.left_copy")
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	_check(panel.handle_key(KEY_LEFT) and panel.focused_action_id() == "export", "focus.rtl_left_export")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_action_id() == "copy", "focus.rtl_right_copy")
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	var requests_before := panel.copy_requests()
	_check(panel.handle_key(KEY_ENTER) and panel.copy_requests() == requests_before + 1, "focus.enter_copy")
	_check(panel.focus_action("export"), "focus.export")
	var exports_before := panel.export_requests()
	_check(panel.handle_key(KEY_SPACE) and panel.export_requests() == exports_before + 1, "focus.space_export")
	_check(panel.focus_action("copy"), "focus.copy_again")
	requests_before = panel.copy_requests()
	_check(panel.handle_key(KEY_A) and panel.copy_requests() == requests_before + 1, "focus.a_copy")
	# Ctrl+C from a row focus copies without moving focus.
	_check(panel.focus_action("s1"), "focus.row")
	requests_before = panel.copy_requests()
	_check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == requests_before + 1
			and panel.last_copied_text() == baseline_text,
		"focus.ctrl_c"
	)
	_check(not panel.handle_key(KEY_C, true, true), "focus.ctrl_shift_c_unclaimed")
	_check(panel.focused_action_id() == "s1", "focus.ctrl_c_keeps_focus")
	# Pad moves and accepts.
	_check(panel.focus_action("copy"), "pad.copy")
	_check(panel.handle_pad("ui_right") and panel.focused_action_id() == "export", "pad.right_export")
	_check(panel.handle_pad("ui_left") and panel.focused_action_id() == "copy", "pad.left_copy")
	requests_before = panel.copy_requests()
	_check(panel.handle_pad("ui_accept") and panel.copy_requests() == requests_before + 1, "pad.accept_copy")
	_check(panel.focus_action("export"), "pad.export")
	exports_before = panel.export_requests()
	_check(panel.handle_pad("ui_accept") and panel.export_requests() == exports_before + 1, "pad.accept_export")
	# Mouse press on the buttons triggers the same actions.
	requests_before = panel.copy_requests()
	copy_button.pressed.emit()
	_check(panel.copy_requests() == requests_before + 1, "mouse.copy")
	exports_before = panel.export_requests()
	export_button.pressed.emit()
	_check(panel.export_requests() == exports_before + 1, "mouse.export")
	# Empty panel: Ctrl+C still refuses cleanly and actions stay hidden.
	panel.close()
	panel.open(_empty_model(true))
	requests_before = panel.copy_requests()
	_check(panel.handle_key(KEY_C, false, true), "empty.ctrl_c_claimed")
	_check(panel.copy_requests() == requests_before + 1, "empty.ctrl_c_requests")
	_check(panel.status_text() == "No land value rows to copy.", "empty.ctrl_c_refusal")
	_check(not panel.focus_action("copy") and not panel.focus_action("export"), "empty.actions_unfocusable")

	# --- a11y snapshot, EN/DE, pseudo bounds ---------------------------------
	panel.close()
	panel.open(model)
	var snap_en: Dictionary = panel.accessibility_snapshot()
	var copy_a11y: Dictionary = snap_en.get("copy", {})
	var export_a11y: Dictionary = snap_en.get("export", {})
	_check(
		str(copy_a11y.get("name", "")) == "Copy"
			and not str(copy_a11y.get("description", "")).is_empty()
			and int(copy_a11y.get("focus_mode", 0)) == Control.FOCUS_ALL
			and bool(copy_a11y.get("visible", false))
			and not bool(copy_a11y.get("disabled", true)),
		"a11y.copy_en"
	)
	_check(
		str(export_a11y.get("name", "")) == "Export TSV"
			and not str(export_a11y.get("description", "")).is_empty()
			and int(export_a11y.get("focus_mode", 0)) == Control.FOCUS_ALL,
		"a11y.export_en"
	)
	panel.copy_land_value()
	_check(
		str(panel.accessibility_snapshot().get("status", "")) == panel.status_text(),
		"a11y.status_snapshot"
	)
	var actions_en: Array = snap_en.get("actions", [])
	var has_copy_action := false
	var has_export_action := false
	for action in actions_en:
		if action is Dictionary:
			if str((action as Dictionary).get("id", "")) == "copy":
				has_copy_action = true
			if str((action as Dictionary).get("id", "")) == "export":
				has_export_action = true
	_check(has_copy_action and has_export_action, "a11y.actions_include_export")
	# DE labels, columns, and status.
	i18n.set_locale("de")
	panel.configure(i18n)
	_check(panel.action_text("copy") == "Kopieren", "i18n.de_copy")
	_check(panel.action_text("export") == "TSV exportieren", "i18n.de_export")
	_check(str(panel.export_columns()[0]) == "Schlüssel", "i18n.de_column_key")
	_check(str(panel.export_columns()[5]) == "Wert", "i18n.de_column_value")
	var de_copy: Dictionary = panel.copy_land_value()
	_check(str(de_copy.get("text", "")).begins_with("# Grundstückswert & Miete — 3 Gebäude"), "i18n.de_summary")
	_check(panel.status_text().contains("Zwischenablage nicht verfügbar"), "i18n.de_status")
	_check(panel.status_text().contains("Grundstückswert-Zeilen"), "i18n.de_status_rows")
	_check(panel.last_announcement_kind() == "copy", "i18n.de_announce_kind")
	var snap_de: Dictionary = panel.accessibility_snapshot()
	_check(
		str((snap_de.get("copy", {}) as Dictionary).get("name", "")) == "Kopieren"
			and _a11y_bounded(snap_de),
		"i18n.de_snapshot"
	)
	# Pseudo-expanded strings stay bounded in labels, snapshot, and live region.
	i18n.set_override_table(_pseudo_table())
	panel.configure(i18n)
	var pseudo_snap: Dictionary = panel.accessibility_snapshot()
	_check(_a11y_bounded(pseudo_snap), "i18n.pseudo_bounds")
	var pseudo_copy: Dictionary = pseudo_snap.get("copy", {})
	var pseudo_export: Dictionary = pseudo_snap.get("export", {})
	_check(
		str(pseudo_copy.get("name", "")).length() <= A11Y_LIMIT
			and str(pseudo_copy.get("description", "")).length() <= A11Y_LIMIT
			and str(pseudo_export.get("name", "")).length() <= A11Y_LIMIT
			and str(pseudo_export.get("description", "")).length() <= A11Y_LIMIT
			and str(pseudo_snap.get("status", "")).length() <= A11Y_LIMIT
			and panel.live_region().accessibility_name.length() <= A11Y_LIMIT,
		"i18n.pseudo_export_bounds"
	)
	panel.copy_land_value()
	_check(panel.status_text().length() <= 160, "i18n.pseudo_status_bounded")
	_check(panel.last_announcement().length() <= A11Y_LIMIT, "i18n.pseudo_live_bounded")
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	_check(panel.action_text("copy") == "Copy", "i18n.restore")

	# --- read-only: panel state/model unchanged ------------------------------
	panel.set_export_dir(export_dir)
	panel.copy_land_value()
	panel.export_land_value()
	_check(model == model_snapshot, "readonly.model_unchanged")
	_check(panel.is_open(), "readonly.panel_still_open")
	panel.close()
	panel.queue_free()
	_remove_dir_recursive(export_dir)


func _pseudo_table() -> Dictionary:
	var long_text := "«" + "Long pseudo expanded land value export text ".repeat(8) + "»"
	var table := {}
	for key in EXPORT_KEYS:
		table[str(key)] = long_text
	return table


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in ["title", "description", "summary", "summary_description", "hint", "sort_label", "live", "status"]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	for key in ["copy", "export"]:
		var info: Dictionary = snapshot.get(key, {})
		for field in ["name", "description"]:
			var value := str(info.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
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
	return true


# --- real world read-only checks -------------------------------------------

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
	var export_dir := "user://land_value_export_world_test"
	_remove_dir_recursive(export_dir)
	panel.set_export_dir(export_dir)
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)
	var save_bytes_before := FileAccess.get_file_as_bytes(save_path) if save_existed_before else PackedByteArray()
	_key(KEY_V, true)
	_check(panel.is_open(), "world.open")
	_check(panel.row_count() == 3, "world.row_count")
	var cache_checksum := str(_world.land_value_state_cache.get("checksum", ""))
	_check(not cache_checksum.is_empty(), "world.cache_checksum")
	var checksums_before := _world_checksums()
	var copy_result: Dictionary = panel.copy_land_value()
	_check(bool(copy_result.get("ok", false)), "world.copy_ok")
	_check(int(copy_result.get("rows", 0)) == 3, "world.copy_rows")
	var export_result: Dictionary = panel.export_land_value()
	_check(bool(export_result.get("ok", false)), "world.export_ok")
	_check(int(export_result.get("rows", 0)) == 3, "world.export_rows")
	_check(FileAccess.file_exists(str(export_result.get("path", ""))), "world.export_exists")
	_check(
		FileAccess.get_file_as_string(str(export_result.get("path", "")))
			== panel.export_text(),
		"world.export_exact"
	)
	_check(
		str(_world.land_value_state_cache.get("checksum", "")) == cache_checksum,
		"world.cache_checksum_unchanged"
	)
	_check(_world_checksums() == checksums_before, "world.checksums_unchanged")
	if save_existed_before:
		_check(
			FileAccess.get_file_as_bytes(save_path) == save_bytes_before,
			"world.save_bytes_unchanged"
		)
	else:
		_check(FileAccess.file_exists(save_path) == save_existed_before, "world.no_save")
	_check(panel.is_open(), "world.still_open")
	panel.close()
	_remove_dir_recursive(export_dir)
	_world.queue_free()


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


func _report() -> void:
	if _failures.is_empty():
		print(
			"LAND_VALUE_EXPORT status=ok checks=%d copy=1 export=1 deterministic=1 escape=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Land value export smoke failed: " + ", ".join(_failures))
	print("LAND_VALUE_EXPORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
