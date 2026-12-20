extends Node

## Headless contract for the selected-building detail card Copy / Export TSV
## actions (docs/102 Selected-building details).
##
## Prints:
##   BUILDING_DETAIL_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##   BUILDING_DETAIL_EXPORT_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const BuildingDetail = preload("res://building_detail.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const EXPORT_DIR := "user://building_detail_export_smoke"
const FAILURE_DIR := "user://building_detail_export_smoke_fail"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const STATUS_LIMIT := 160
const LIVE_LIMIT := 120
const EN_COLUMNS := "Section\tField\tValue\tUnit/Status\tReason\tMissing"
const DE_COLUMNS := "Sektion\tFeld\tWert\tEinheit/Status\tGrund\tFehlend"
const PSEUDO := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	_remove_tree(EXPORT_DIR)
	_remove_tree(FAILURE_DIR)
	MenuSettings.apply_reduced_motion(true)
	var i18n = WorldI18n.new("en")
	var panel = BuildingDetail.new()
	panel.name = "BuildingDetailExportSmokePanel"
	add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	panel.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(panel.export_path())
	var full_state := _full_state()

	# --- defaults and closed/empty/hidden refusals ---------------------------
	focus_ok = _check(
		panel.copy_button() != null and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and not panel.copy_button().visible and panel.copy_button().disabled
			and panel.export_button() != null and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.export_button().visible and panel.export_button().disabled
			and not panel.actions_visible(),
		"ui.hidden_before_model") and focus_ok
	export_ok = _check(
		panel.export_filename() == "building_detail.tsv"
			and panel.export_path() == EXPORT_DIR.path_join("building_detail.tsv")
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"path.defaults") and export_ok
	var closed_copy: Dictionary = panel.copy_building_detail()
	var closed_copy_status: String = panel.status_text()
	var closed_export: Dictionary = panel.export_building_detail()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "unavailable"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and closed_copy_status == "Building details closed; nothing to copy."
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("error", "")) == "closed"
			and panel.status_text() == "Building details closed; nothing to export."
			and not FileAccess.file_exists(export_abs),
		"empty.closed") and empty_ok

	panel.show_state(full_state)
	await get_tree().process_frame
	focus_ok = _check(
		panel.is_open() and panel.actions_visible()
			and panel.copy_button().visible and not panel.copy_button().disabled
			and panel.export_button().visible and not panel.export_button().disabled,
		"ui.visible_enabled") and focus_ok

	# --- full modeled export, deterministic order and sections --------------
	var rows: Array = panel.export_rows()
	var text: String = panel.export_text()
	var sections_seen: Array = []
	var missing_rows := 0
	for raw in rows:
		var cells: Array = raw
		if cells.size() == 6 and not sections_seen.has(str(cells[0])):
			sections_seen.append(str(cells[0]))
		if str(cells[5]) == "Yes":
			missing_rows += 1
	var expected_sections := [
		"Building", "Construction", "Occupancy", "Services",
		"Operations", "City context", "Repair", "Upgrade",
	]
	full_ok = _check(
		rows.size() == 43 and sections_seen == expected_sections,
		"full.sections_order") and full_ok
	full_ok = _check(
		text.begins_with(
			"# Building details — #7 · Cottage\n"
			+ "# Rows: 43 · Missing: 1 · Sections: 8\n"
			+ EN_COLUMNS + "\n"
		)
		and text.ends_with("\n") and not text.contains("\r")
		and text.count("\n") == 2 + 1 + 43,
		"full.summary_header") and full_ok
	full_ok = _check(
		text.contains("Building\tID\t7\t\t\tNo\n")
			and text.contains("Building\tFootprint\t6.4 × 6.4\tm\t\tNo\n")
			and text.contains("Building\tCondition\t75\t%\t\tNo\n")
			and text.contains("Construction\tPhase\tComplete\t\t\tNo\n")
			and text.contains("Construction\tCrew\tCarpenter · 3 / 4\t\t\tNo\n")
			and text.contains("Construction\tMaterials\t750 / 1,000 L delivered · 250 L outstanding\t\t\tNo\n")
			and text.contains("Occupancy\tOccupancy\tResidents 4/6 · jobs 2/3\t\t\tNo\n")
			and text.contains("Services\tWater\tConnected · Water Tower\tConnected\t\tNo\n")
			and text.contains("Services\tPower\tNot covered\tNot covered\t\tNo\n")
			and text.contains("Services\tWaste\t—\tUntracked\tNo connection state is reported for this service network.\tYes\n")
			and text.contains("Operations\tResidents\t4 / 6 · 2 vacant\t\t\tNo\n")
			and text.contains("City context\tSettlement\tRiverside (#1)\t\t\tNo\n")
			and text.contains("Repair\tRepair available\tYes\t\t\tNo\n")
			and text.contains("Upgrade\tUpgrade available\tYes\t\t\tNo\n"),
		"full.exact_rows") and full_ok
	full_ok = _check(
		rows.size() == 43 and missing_rows == 1 and panel.export_within_bounds(),
		"full.all_present") and full_ok

	# Confirm-open/focus/payload-order independence, copy must not mutate or trigger.
	panel.press_upgrade()
	full_ok = _check(panel.upgrade_confirm_open(), "full.confirm_open") and full_ok
	var confirm_text: String = panel.export_text()
	focus_ok = _check(panel.focus_export() and panel.export_rows() == rows, "full.focus_independent") and focus_ok
	panel.cancel_upgrade()
	var reversed_state = _reverse_value(full_state)
	panel.close()
	panel.show_state(reversed_state)
	await get_tree().process_frame
	full_ok = _check(
		panel.export_rows() == rows and panel.export_text() == confirm_text
			and not panel.upgrade_confirm_open(),
		"full.payload_order_independent") and full_ok
	panel.close()
	panel.show_state(full_state)
	await get_tree().process_frame

	# --- copy: headless fallback, exact text, bounded polite announcements ---
	var copy_before: int = panel.copy_requests()
	var copied: Dictionary = panel.copy_building_detail()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copied.get("ok", false))
			and str(copied.get("status", "")) == "unavailable"
			and not bool(copied.get("clipboard", true))
			and not bool(copied.get("written", true))
			and str(copied.get("reason", "")) == "headless"
			and int(copied.get("rows", -1)) == 43
			and str(copied.get("text", "")) == text
			and panel.last_copied_text() == text
			and not FileAccess.file_exists(export_abs),
		"copy.headless_record") and copy_ok
	copy_ok = _check(
		panel.status_text() == "Clipboard unavailable; 43 building detail rows recorded."
			and panel.status_visible() and panel.status_text().length() <= STATUS_LIMIT
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement().length() <= LIVE_LIMIT
			and panel.live_region().accessibility_live == 1
			and panel.live_region().modulate.a == 0.0
			and not panel.upgrade_confirm_open(),
		"copy.status_live") and copy_ok

	# --- export: atomic overwrite, dir targets, failures, bounds ------------
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_building_detail()
	export_ok = _check(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false)) and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false)) and int(exported.get("rows", -1)) == 43
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == text
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp")
			and panel.status_text() == "Exported 43 building detail rows to building_detail.tsv."
			and panel.last_announcement_kind() == "export"
			and panel.last_exported_text() == text and panel.last_export_path() == export_abs,
		"export.atomic_result") and export_ok
	_write_text(export_abs, "OLD\n")
	var overwritten: Dictionary = panel.export_building_detail()
	export_ok = _check(
		bool(overwritten.get("ok", false)) and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite") and export_ok
	var dir_target: Dictionary = panel.export_building_detail(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("building_detail.tsv")
			and FileAccess.get_file_as_string(export_abs) == text,
		"export.dir_target") and export_ok
	# Existing directory at the final filename is refused without touching it.
	var dir_block := ProjectSettings.globalize_path(FAILURE_DIR).path_join("dir_block")
	DirAccess.make_dir_recursive_absolute(dir_block.path_join("building_detail.tsv"))
	var dir_refused: Dictionary = panel.export_building_detail(dir_block.path_join("building_detail.tsv"))
	export_ok = _check(
		not bool(dir_refused.get("ok", true))
			and str(dir_refused.get("status", "")) == "failed"
			and str(dir_refused.get("error", "")) == "target_is_directory"
			and DirAccess.dir_exists_absolute(dir_block.path_join("building_detail.tsv"))
			and FileAccess.get_file_as_string(export_abs) == text,
		"export.directory_refused") and export_ok
	# Parent file blocks mkdir; final file untouched.
	var fail_root := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(fail_root)
	var blocker := fail_root.path_join("blocker")
	_write_text(blocker, "x")
	var failed: Dictionary = panel.export_building_detail(blocker.path_join("building_detail.tsv"))
	export_ok = _check(
		not bool(failed.get("ok", true)) and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= STATUS_LIMIT
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(blocker.path_join("building_detail.tsv")),
		"export.failure_no_clobber") and export_ok

	panel.set_export_bounds(5, 0)
	var row_bounded: Dictionary = panel.export_building_detail()
	bounds_ok = _check(
		not bool(row_bounded.get("ok", true)) and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and panel.status_text() == "Building detail too large to export."
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.rows") and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_building_detail()
	bounds_ok = _check(
		not bool(byte_bounded.get("ok", true)) and str(byte_bounded.get("error", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.bytes") and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore") and bounds_ok
	var huge_state := full_state.duplicate(true)
	huge_state["name"] = "x".repeat(1100000)
	panel.close()
	panel.show_state(huge_state)
	await get_tree().process_frame
	var huge_export: Dictionary = panel.export_building_detail()
	bounds_ok = _check(
		not bool(huge_export.get("ok", true)) and str(huge_export.get("error", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.default_1mib") and bounds_ok
	panel.close()
	panel.show_state(full_state)
	await get_tree().process_frame

	# --- TSV escaping -------------------------------------------------------
	escape_ok = _check(
		panel.tsv_escape("Quote \"q\"\ttab\nline")
			== "\"Quote \"\"q\"\"\ttab\nline\""
			and panel.format_tsv(["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z"]])
				== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.tsv") and escape_ok
	var special_state := full_state.duplicate(true)
	special_state["name"] = "A\tB \"q\"\nC"
	panel.close()
	panel.show_state(special_state)
	await get_tree().process_frame
	var special_text: String = panel.export_text()
	var escaped := panel.tsv_escape("A\tB \"q\"\nC")
	escape_ok = _check(
		escaped.contains("\"\"") and special_text.contains("\t" + escaped + "\t")
			and special_text.count("\n") == 2 + 1 + 43 + 1
			and not special_text.contains("\r"),
		"escape.export") and escape_ok

	# --- absent/invalid fields: `—` + explicit Missing reason, no fabrication -
	var bad_state := {
		"id": 9,
		"name": 12,
		"blueprint_id": "base:cottage",
		"kind": "residential",
		"footprint": [-2.0, NAN],
		"condition": -0.5,
		"efficiency": NAN,
		"phase": "",
		"progress": NAN,
		"crew": {"trade": "carpenter", "assigned": "three", "required": 4},
		"materials": {"required": 100, "delivered": -1},
		"inspection": {"label": ""},
		"occupancy": {"residents": NAN, "resident_capacity": 6, "workers": 0, "job_slots": 0},
		"service_water": {"tracked": true, "covered": "yes"},
		"can_repair": "yes",
		"repair_cost": -5.0,
		"monthly_income_gain": NAN,
		"upgrade": {"available": "yes", "tier": 0, "tier_name": "", "next_tier": -1,
			"next_tier_name": "", "cost": NAN, "from_max_stories": 1, "to_max_stories": 2,
			"from_max_height_m": 3.0, "to_max_height_m": 6.0},
		"missing": {},
	}
	panel.close()
	panel.show_state(bad_state)
	await get_tree().process_frame
	var bad_rows: Array = panel.export_rows()
	var bad_by_field := {}
	for raw in bad_rows:
		var cells: Array = raw
		bad_by_field[str(cells[1])] = cells
	absent_ok = _check(
		not bad_by_field.is_empty()
			and str(bad_by_field.get("Name", [])[2]) == "—"
			and str(bad_by_field.get("Name", [])[5]) == "Yes"
			and str(bad_by_field.get("Name", [])[4]).contains("missing or invalid")
			and str(bad_by_field.get("Footprint", [])[2]) == "—"
			and str(bad_by_field.get("Condition", [])[2]) == "—"
			and str(bad_by_field.get("Efficiency", [])[2]) == "—"
			and str(bad_by_field.get("Phase", [])[2]) == "—"
			and str(bad_by_field.get("Progress", [])[2]) == "—"
			and str(bad_by_field.get("Build speed", [])[2]) == "—"
			and str(bad_by_field.get("Build speed", [])[4]).contains("build-speed")
			and str(bad_by_field.get("Crew", [])[2]) == "—"
			and str(bad_by_field.get("Materials", [])[2]) == "—"
			and str(bad_by_field.get("Occupancy", [])[2]) == "—"
			and str(bad_by_field.get("Water", [])[2]) == "—"
			and str(bad_by_field.get("Repair available", [])[2]) == "—"
			and str(bad_by_field.get("Repair cost", [])[2]) == "—"
			and str(bad_by_field.get("Upgrade available", [])[2]) == "—"
			and str(bad_by_field.get("Next tier", [])[2]) == "—"
			and not bad_by_field.has("Residents")
			and not bad_by_field.has("Settlement")
			and not panel.export_text().contains("!base.ui."),
		"absent.dash_reasons_no_rows") and absent_ok

	# --- empty/hidden/unavailable states refuse and never clobber -----------
	panel.close()
	panel.show_state({"id": -1})
	await get_tree().process_frame
	empty_ok = _check(
		not panel.actions_visible() and panel.copy_button().disabled
			and panel.export_button().disabled and not panel.focus_copy(),
		"empty.unmodeled_actions_hidden") and empty_ok
	var empty_copy: Dictionary = panel.copy_building_detail()
	var empty_export: Dictionary = panel.export_building_detail()
	empty_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and FileAccess.get_file_as_string(export_abs) == text,
		"empty.unmodeled_refuse") and empty_ok
	panel.close()
	panel.show_state(full_state)
	await get_tree().process_frame
	panel.visible = false
	await get_tree().process_frame
	empty_ok = _check(not panel.actions_visible() and panel.copy_button().disabled,
		"empty.hidden_actions") and empty_ok
	var hidden_copy: Dictionary = panel.copy_building_detail()
	var hidden_copy_status: String = panel.status_text()
	var hidden_export: Dictionary = panel.export_building_detail()
	empty_ok = _check(
		str(hidden_copy.get("status", "")) == "unavailable"
			and str(hidden_copy.get("reason", "")) == "hidden"
			and hidden_copy_status == "Building details are hidden; nothing to copy."
			and str(hidden_export.get("status", "")) == "unavailable"
			and str(hidden_export.get("error", "")) == "hidden"
			and panel.status_text() == "Building details are hidden; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == text,
		"empty.hidden_refuse") and empty_ok
	panel.visible = true
	await get_tree().process_frame
	empty_ok = _check(panel.actions_visible(), "empty.hidden_restore") and empty_ok
	panel.close()
	panel._state = {}
	panel.open()
	await get_tree().process_frame
	var unavailable_copy: Dictionary = panel.copy_building_detail()
	empty_ok = _check(
		str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "unavailable"
			and str(unavailable_copy.get("text", "x")).is_empty(),
		"empty.unavailable_refuse") and empty_ok
	panel.close()
	panel.show_state(full_state)
	await get_tree().process_frame

	# --- focus / keyboard / pad / click without triggering repair/upgrade ----
	focus_ok = _check(
		panel.action_focus_neighbors_ok() and panel._repair_button != null
			and panel._upgrade_button != null,
		"focus.neighbors_style") and focus_ok
	focus_ok = _check(panel.focus_copy() and panel.focused_action() == "copy"
		and panel.focus_owner_path() != "", "focus.copy") and focus_ok
	pad_ok = _check(panel.handle_pad("ui_right") and panel.focused_action() == "export",
		"pad.right_export") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.left_copy") and pad_ok
	var copy_req: int = panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"focus.enter_copy") and focus_ok
	panel.focus_export()
	var export_req: int = panel.export_requests()
	pad_ok = _check(panel.handle_key(KEY_SPACE) and panel.export_requests() == export_req + 1,
		"focus.space_export") and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(panel.handle_key(KEY_A) and panel.export_requests() == export_req + 1,
		"focus.a_export") and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(panel.handle_pad("ui_accept") and panel.export_requests() == export_req + 1,
		"pad.accept_export") and pad_ok
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(panel.copy_requests() == copy_req + 1, "focus.click_copy") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_C, false, true)
		and panel.copy_requests() == copy_req + 1, "focus.ctrl_c") and focus_ok
	focus_ok = _check(
		not panel.upgrade_confirm_open() and not panel.upgrade_button_enabled()
			or not panel.upgrade_confirm_open(),
		"focus.no_upgrade_confirm") and focus_ok
	# Context ring + Close remain reachable and Ctrl+C works from them.
	focus_ok = _check(panel.focus_context_row("land_value") and panel.context_has_row_focus(),
		"focus.context_preserved") and focus_ok
	pad_ok = _check(panel.handle_key(KEY_C, false, true), "focus.context_ctrl_c") and pad_ok
	focus_ok = _check(panel.focus_panel() and panel.focus_inside()
		and panel._close_button.has_focus(), "focus.close_preserved") and focus_ok
	pad_ok = _check(panel.handle_pad("ui_up") and panel.context_focused_row() == "land_value",
		"pad.close_up_context") and pad_ok
	panel.focus_panel()
	pad_ok = _check(panel.handle_pad("ui_left") and panel.focused_action() == "export",
		"pad.close_left_export") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.export_left_copy") and pad_ok
	var snap: Dictionary = panel.accessibility_snapshot()
	focus_ok = _check(
		str(snap.get("copy", "")) == "Copy" and str(snap.get("export", "")) == "Export TSV"
			and not str(snap.get("copy_desc", "")).is_empty()
			and not str(snap.get("export_desc", "")).is_empty()
			and bool(snap.get("copy_visible", false)) and bool(snap.get("export_enabled", false))
			and str(snap.get("status", "")) != "" and bool(snap.get("status_visible", false)),
		"focus.a11y_snapshot") and focus_ok

	# --- EN/DE and pseudo-expanded bounds ------------------------------------
	panel.close()
	panel.configure(i18n)
	panel.show_state(full_state)
	await get_tree().process_frame
	var en_copy_status := ""
	panel.copy_building_detail()
	en_copy_status = panel.status_text()
	var en_export: Dictionary = panel.export_building_detail()
	var en_export_status := panel.status_text()
	var en_text := str(en_export.get("text", ""))
	i18n_ok = _check(
		panel.copy_button().text == "Copy" and panel.export_button().text == "Export TSV"
			and bool(en_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == en_text
			and en_export_status == "Exported 43 building detail rows to building_detail.tsv."
			and en_text == text,
		"i18n.en_export") and i18n_ok
	panel.close()
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.show_state(full_state)
	await get_tree().process_frame
	var de_copy: Dictionary = panel.copy_building_detail()
	var de_copy_status: String = panel.status_text()
	var de_export: Dictionary = panel.export_building_detail()
	var de_export_status: String = panel.status_text()
	var de_text: String = FileAccess.get_file_as_string(export_abs)
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren" and panel.export_button().text == "TSV exportieren"
			and bool(de_copy.get("ok", false)) and bool(de_export.get("ok", false))
			and de_copy_status.contains("Zwischenablage") and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert") and de_export_status != en_export_status
			and de_text == str(de_copy.get("text", ""))
			and de_text.begins_with("# Gebäudedetails — #7 · Cottage\n# Zeilen: 43 · Fehlend: 1 · Abschnitte: 8\n")
			and de_text.contains(DE_COLUMNS + "\n")
			and de_text.contains("Gebäude\tID\t7\t\t\tNein\n")
			and de_text.contains("Versorgung\tWasser\tVerbunden · Water Tower\tVerbunden\t\tNein\n")
			and not de_text.contains("!base.ui."),
		"i18n.de_export") and i18n_ok
	# Pseudo-expanded labels/status/live/a11y stay bounded.
	panel.close()
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.building_detail"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.show_state(full_state)
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_copy: Dictionary = panel.copy_building_detail()
	var pseudo_status: String = panel.status_text()
	var pseudo_export: Dictionary = panel.export_building_detail()
	i18n_ok = _check(
		panel.copy_button().text.contains("«") and panel.export_button().text.contains("«")
			and panel.copy_button().text.length() <= A11Y_NAME_LIMIT
			and panel.export_button().text.length() <= A11Y_NAME_LIMIT
			and pseudo_status.length() <= STATUS_LIMIT
			and panel.last_announcement().length() <= LIVE_LIMIT
			and panel.live_region().text.length() <= LIVE_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snapshot.get("status", "")).length() <= STATUS_LIMIT
			and not panel.status_text().contains("!base.ui.")
			and not str(pseudo_snapshot.get("copy_desc", "")).contains("!base.ui."),
		"i18n.pseudo_bounds") and i18n_ok
	i18n_ok = _check(
		bool(pseudo_copy.get("ok", false)) and bool(pseudo_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == panel.export_text(),
		"i18n.pseudo_export") and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.close()
	panel.queue_free()
	await get_tree().process_frame

	# --- real world: wiring, photo hide/refuse, readonly, no repair/upgrade --
	readonly_ok = await _world_checks(readonly_ok)

	_remove_tree(EXPORT_DIR)
	_remove_tree(FAILURE_DIR)

	var flags := {
		"copy": copy_ok, "export": export_ok, "full": full_ok, "escape": escape_ok,
		"absent": absent_ok, "empty": empty_ok, "bounds": bounds_ok, "focus": focus_ok,
		"pad": pad_ok, "i18n": i18n_ok, "readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print("BUILDING_DETAIL_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1" % _checks)
		print("BUILDING_DETAIL_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("BUILDING_DETAIL_EXPORT_FAIL %s" % failure)
		print("BUILDING_DETAIL_EXPORT status=failed checks=%d" % _checks)
		print("BUILDING_DETAIL_EXPORT_SMOKE status=failed")
		get_tree().quit(1)


func _world_checks(readonly_ok: bool) -> bool:
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var panel = world.building_detail
	var repair_emits := [0]
	var upgrade_emits := [0]
	panel.repair_requested.connect(func(_id): repair_emits[0] += 1)
	panel.upgrade_requested.connect(func(_id, _tier): upgrade_emits[0] += 1)
	readonly_ok = _check(panel != null, "world.panel") and readonly_ok
	var blueprint: Dictionary = world.core.starter_blueprint(SEED, "base:cottage")
	if not _check(bool(blueprint.get("ok", false)), "world.blueprint"):
		world.queue_free()
		return false
	var placed: Dictionary = world.core.world_place_blueprint(
		SEED, str(blueprint.get("path", "")), 169.0, 125.0, 0.0)
	if not _check(bool(placed.get("ok", false)), "world.place"):
		world.queue_free()
		return false
	var id := int((placed.get("placement", {}) as Dictionary).get("id", -1))
	if not _check(world._select_placement(id) and panel.is_open() and panel.actions_visible(),
			"world.open_actions"):
		world.queue_free()
		return false
	panel.configure(world.i18n)
	panel.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(panel.export_path())
	var text_before: String = panel.export_text()
	var before_checks := _world_checksums(world)
	world._update_building_detail()
	var state_before: Dictionary = panel.get_state()
	var selected_before: int = world.selected_id
	var camera_before: Vector3 = world.mayor_camera.target
	var save_path := ProjectSettings.globalize_path(EXPORT_DIR).path_join("world_before.json")
	DirAccess.make_dir_recursive_absolute(save_path.get_base_dir())
	var saved_before: Dictionary = world.core.world_save(save_path)
	var bytes_before := FileAccess.get_file_as_string(save_path)

	# Ctrl+C and action ring while the card owns focus; no mutations/signals.
	panel.focus_copy()
	var copy_req: int = panel.copy_requests()
	world._unhandled_input(_key(KEY_C, true))
	readonly_ok = _check(panel.copy_requests() == copy_req + 1
		and panel.last_copied_text() == text_before and panel.has_action_focus(),
		"world.ctrl_c_copy") and readonly_ok
	world._unhandled_input(_key(KEY_RIGHT))
	readonly_ok = _check(panel.focused_action() == "export", "world.key_right_export") and readonly_ok
	world._unhandled_input(_key(KEY_LEFT))
	readonly_ok = _check(panel.focused_action() == "copy", "world.key_left_copy") and readonly_ok
	panel.focus_export()
	var export_req: int = panel.export_requests()
	world._unhandled_input(_key(KEY_SPACE))
	readonly_ok = _check(panel.export_requests() == export_req + 1
		and FileAccess.get_file_as_string(export_abs) == text_before,
		"world.space_export") and readonly_ok
	panel.focus_copy()
	readonly_ok = _check(world._dispatch_gamepad("ui_right") and panel.focused_action() == "export"
		and world._dispatch_gamepad("ui_left") and panel.focused_action() == "copy",
		"world.pad_switch") and readonly_ok
	export_req = panel.export_requests()
	panel.focus_export()
	readonly_ok = _check(world._dispatch_gamepad("ui_accept")
		and panel.export_requests() == export_req + 1, "world.pad_accept") and readonly_ok
	panel.copy_button().pressed.emit()
	readonly_ok = _check(panel.copy_requests() > copy_req, "world.click_copy") and readonly_ok
	readonly_ok = _check(not panel.upgrade_confirm_open() and repair_emits[0] == 0
		and upgrade_emits[0] == 0, "world.no_repair_upgrade") and readonly_ok

	# Photo mode hides actions and refuses copy/export without writing.
	var photo_path := ProjectSettings.globalize_path(FAILURE_DIR).path_join("photo.tsv")
	readonly_ok = _check(world._enter_photo_mode() and not panel.visible
		and not panel.actions_visible(), "world.photo_hidden") and readonly_ok
	var photo_copy: Dictionary = panel.copy_building_detail()
	var photo_export: Dictionary = panel.export_building_detail(photo_path)
	readonly_ok = _check(
		str(photo_copy.get("status", "")) == "unavailable"
			and str(photo_copy.get("reason", "")) == "hidden"
			and str(photo_copy.get("text", "x")).is_empty()
			and str(photo_export.get("status", "")) == "unavailable"
			and str(photo_export.get("error", "")) == "hidden"
			and not FileAccess.file_exists(photo_path),
		"world.photo_refuses") and readonly_ok
	readonly_ok = _check(world._exit_photo_mode() and panel.visible
		and panel.actions_visible(), "world.photo_restore") and readonly_ok

	# Close via Esc/B and keep selection/focus return; store/save/camera stable.
	world._unhandled_input(_key(KEY_ESCAPE))
	readonly_ok = _check(not panel.is_open() and world.selected_id == selected_before,
		"world.esc_close") and readonly_ok
	world._show_building_detail()
	panel.focus_copy()
	world._unhandled_input(_key(KEY_B))
	readonly_ok = _check(not panel.is_open() and world.selected_id == selected_before,
		"world.b_close") and readonly_ok
	world._show_building_detail()
	readonly_ok = _check(world._dispatch_gamepad("detail") and panel.focus_inside(),
		"world.pad_focus") and readonly_ok
	readonly_ok = _check(world._dispatch_gamepad("ui_cancel") and not panel.is_open(),
		"world.pad_close") and readonly_ok
	var owner: Control = world.get_viewport().gui_get_focus_owner()
	readonly_ok = _check(owner != null and owner == world._build_pad, "world.focus_return") and readonly_ok

	var save_after := ProjectSettings.globalize_path(EXPORT_DIR).path_join("world_after.json")
	var saved_after: Dictionary = world.core.world_save(save_after)
	var bytes_after := FileAccess.get_file_as_string(save_after)
	var after_checks := _world_checksums(world)
	var unchanged: bool = before_checks == after_checks \
		and bool(saved_before.get("ok", false)) and bool(saved_after.get("ok", false)) \
		and bytes_before == bytes_after and not bytes_before.is_empty() \
		and panel.get_state() == state_before and world.selected_id == selected_before \
		and world.mayor_camera.target == camera_before \
		and repair_emits[0] == 0 and upgrade_emits[0] == 0
	readonly_ok = _check(unchanged, "world.readonly") and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	return readonly_ok


func _full_state() -> Dictionary:
	return {
		"id": 7,
		"name": "Cottage",
		"blueprint_id": "base:cottage",
		"kind": "residential",
		"footprint": PackedFloat32Array([6.4, 6.4]),
		"condition": 0.75,
		"efficiency": 0.8,
		"phase": "complete",
		"progress": 1.0,
		"phase_progress": 1.0,
		"build_speed": 0.9,
		"crew": {"trade": "carpenter", "assigned": 3, "required": 4},
		"materials": {"required": 1000, "delivered": 750},
		"inspection": {"status": "in_progress", "progress": 0.5},
		"occupancy": {"residents": 4, "resident_capacity": 6, "workers": 2, "job_slots": 3},
		"service_water": {"tracked": true, "covered": true, "status": "connected",
			"source_count": 1, "source_name": "Water Tower"},
		"service_power": {"tracked": true, "covered": false, "status": "not_covered",
			"source_count": 0, "source_name": ""},
		"service_waste": {"tracked": false, "covered": false, "status": "untracked",
			"source_count": 0, "source_name": ""},
		"service_school": {"tracked": true, "covered": true, "status": "connected",
			"source_count": 2, "source_name": ""},
		"service_clinic": {"tracked": true, "covered": true, "status": "connected",
			"source_count": 1, "source_name": "Clinic"},
		"service_police": {"tracked": true, "covered": false, "status": "not_covered",
			"source_count": 0, "source_name": ""},
		"service_fire": {"tracked": true, "covered": true, "status": "connected",
			"source_count": 1, "source_name": "Fire Hall"},
		"operations": {
			"visible": ["home_occupancy", "home_needs", "home_commute", "workforce",
				"workplace_commute", "production", "service_site", "service_load",
				"utility_site", "utility_load"],
			"rows": {
				"home_occupancy": {"residents": 4, "capacity": 6, "vacant": 2},
				"home_needs": {"food": 0.8, "water": 0.9, "rest": 0.7},
				"home_commute": {"workers": 2, "distance": 120.0, "time": 45.0},
				"workforce": {"workers": 2, "slots": 3, "open": 1},
				"workplace_commute": {"commuters": 2, "distance": 100.0, "time": 30.0},
				"production": {"kind": "lumberjack", "workers": 2, "power": 0.9,
					"stock_wood": 50.0},
				"service_site": {"school": {"radius": 120.0, "capacity": 80.0}},
				"service_load": {"kind": "school", "served": 20.0, "demand": 30.0,
					"supply": 0.8, "coverage": 0.7},
				"utility_site": {"water": {"radius": 90.0, "capacity": 50.0},
					"power": {"radius": 90.0, "capacity": 40.0}},
				"utility_load": {
					"water": {"served": 20.0, "demand": 25.0, "supply": 0.8, "coverage": 0.9},
					"power": {"served": 10.0, "demand": 12.0, "supply": 0.7, "coverage": 0.8},
				},
			},
			"missing": {},
		},
		"context": {
			"rows": {
				"settlement": {"id": 1, "name": "Riverside"},
				"district": {"id": 2, "name": "Old Town"},
				"policy": {"zone_kind": "residential", "zone_rate": 120, "funding_percent": 90,
					"tax_multiplier": 1.5, "construction_allowed": true},
				"land_value": {"value": 420.0, "band": "fair", "monthly_rent": 30.0},
			},
			"missing": {},
		},
		"can_repair": true,
		"repair_cost": 125.5,
		"monthly_income_gain": 12.25,
		"upgrade": {
			"tier": 0, "tier_name": "tent/shed", "next_tier": 1, "next_tier_name": "timber",
			"cost": 250.0, "days": 2.0, "from_max_stories": 1, "to_max_stories": 2,
			"from_max_height_m": 3.0, "to_max_height_m": 6.0, "available": true,
			"code": "", "reason": "",
		},
		"missing": {},
	}


func _reverse_value(value):
	if value is Dictionary:
		var out := {}
		var keys: Array = (value as Dictionary).keys()
		keys.reverse()
		for key in keys:
			out[key] = _reverse_value((value as Dictionary)[key])
		return out
	if value is Array:
		var out: Array = []
		for item in value:
			out.append(_reverse_value(item))
		return out
	return value


func _world_checksums(world) -> Dictionary:
	return {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(world.core.construction_sites().get("checksum", "")),
		"population": str(world.core.population_state().get("checksum", "")),
		"economy": str(world.core.economy_checksum()),
		"industry": str(world.core.industry_checksum()),
		"utilities": str(world.core.utilities_checksum()),
		"services": str(world.core.services_checksum()),
		"waste": str(world.core.waste_state().get("checksum", 0)),
		"settlements": str(world.core.settlement_checksum()),
		"policies": str(world.core.district_policies_state(SEED).get("checksum", "")),
		"land": str(world.core.land_value_state().get("checksum", "")),
	}


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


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
		body += str(PSEUDO.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _remove_tree(path: String) -> void:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	var dir := DirAccess.open(abs_path)
	if dir == null:
		if FileAccess.file_exists(abs_path):
			DirAccess.remove_absolute(abs_path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := abs_path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)
