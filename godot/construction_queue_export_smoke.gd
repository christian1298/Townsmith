extends Control

## Headless contract for F1 Construction queue Copy / Export TSV.
## Covers full-model deterministic Default-order export independent of the
## status filter, sort mode, and 32-row display cap; localized schema columns;
## TSV escaping; absent/non-finite values with localized reasons; atomic
## export/overwrite/directory target; empty/closed/unavailable refusals;
## row/byte bounds and IO failure; focusable Copy/Export actions, focus
## restore, keyboard Ctrl+C, pad Enter/Space/A/Left/Right and world routing;
## EN/DE/pseudo labels and bounded a11y; and read-only panel/world state.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const ConstructionQueuePanel = preload("res://construction_queue_panel.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EXPORT_KEYS := [
	"base.ui.construction_queue.copy",
	"base.ui.construction_queue.copy_desc",
	"base.ui.construction_queue.export",
	"base.ui.construction_queue.export_desc",
	"base.ui.construction_queue.copied",
	"base.ui.construction_queue.copy_clipboard_unavailable",
	"base.ui.construction_queue.copy_empty",
	"base.ui.construction_queue.copy_unavailable",
	"base.ui.construction_queue.copy_closed",
	"base.ui.construction_queue.exported",
	"base.ui.construction_queue.export_empty",
	"base.ui.construction_queue.export_unavailable",
	"base.ui.construction_queue.export_closed",
	"base.ui.construction_queue.export_too_large",
	"base.ui.construction_queue.export_failed",
	"base.ui.construction_queue.export.summary",
	"base.ui.construction_queue.export.column.id",
	"base.ui.construction_queue.export.column.name",
	"base.ui.construction_queue.export.column.status",
	"base.ui.construction_queue.export.column.phase",
	"base.ui.construction_queue.export.column.crew",
	"base.ui.construction_queue.export.column.materials",
	"base.ui.construction_queue.export.column.eta",
	"base.ui.construction_queue.export.column.progress",
	"base.ui.construction_queue.export.column.stall_reason",
	"base.ui.construction_queue.export.column.missing",
	"base.ui.construction_queue.status.stalled_short",
]

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _placements() -> Array:
	return [
		{"id": 2, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 4, "blueprint_id": "base:workshop", "name": "Workshop"},
		{"id": 5, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 6, "blueprint_id": "base:cottage", "name": "Cottage"},
		{
			"id": 9, "blueprint_id": "mod:tricky",
			"name": "Tricky \"Tab\"\tSite\nLine",
		},
	]


func _sites(reversed: bool = false, extra_stalled: bool = false) -> Array:
	var sites: Array = [
		{
			"id": 6, "phase": "survey", "phase_progress": INF,
			"progress": INF, "complete": false, "eta_s": NAN,
			"materials_required": INF, "materials_delivered": NAN,
			"crew_required": NAN, "crew_assigned": INF, "trade": "laborer",
		},
		{
			"id": 4, "phase": "structure", "phase_progress": 0.75,
			"progress": 0.75, "complete": false,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 4, "crew_assigned": 4, "trade": "carpenter",
		},
		{
			"id": 9, "phase": "envelope", "phase_progress": 0.1,
			"progress": 0.1, "complete": false, "stall_reason": "materials",
			"eta_s": 99.0, "materials_required": 200, "materials_delivered": 0,
			"crew_required": 3, "crew_assigned": 0, "trade": "carpenter",
		},
		{
			"id": 2, "phase": "survey", "phase_progress": 0.5,
			"progress": 0.5, "complete": false, "eta_s": 65.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		},
		{
			"id": 5, "phase": "foundation", "phase_progress": 0.25,
			"progress": 0.25, "complete": false, "stall_reason": "payment",
			"payment_stalled": true, "materials_required": 100,
			"materials_delivered": 20, "crew_required": 3,
			"crew_assigned": 2, "trade": "mason",
		},
		{"id": 30, "complete": false},
	]
	if extra_stalled:
		sites.append({
			"id": 1, "phase": "survey", "phase_progress": 0.0,
			"progress": 0.0, "complete": false, "stall_reason": "payment",
			"payment_stalled": true, "materials_required": 100,
			"materials_delivered": 0, "crew_required": 1,
			"crew_assigned": 0, "trade": "laborer",
		})
	if reversed:
		sites.reverse()
	return sites


func _payload(reversed: bool = false, extra_stalled: bool = false) -> Array:
	var sites := _sites(reversed, extra_stalled)
	var placements: Array = _placements()
	if extra_stalled:
		placements.append({
			"id": 1, "blueprint_id": "base:cottage", "name": "Cottage",
		})
	return [
		{"ok": true, "count": sites.size(), "sites": sites},
		{"ok": true, "placements": placements},
	]


func _cap_payload(reversed: bool = false) -> Array:
	var sites: Array = []
	for id in range(1, 40):
		sites.append({
			"id": id, "phase": "survey", "phase_progress": 0.5,
			"progress": 0.5, "complete": false, "eta_s": 30.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		})
	sites.append({
		"id": 40, "phase": "survey", "phase_progress": 0.5,
		"progress": 0.5, "complete": false, "stall_reason": "crew",
		"materials_required": 100, "materials_delivered": 0,
		"crew_required": 1, "crew_assigned": 0, "trade": "laborer",
	})
	if reversed:
		sites.reverse()
	var placements: Array = []
	for id in range(1, 41):
		placements.append({
			"id": id, "blueprint_id": "base:cottage", "name": "Cottage",
		})
	return [
		{"ok": true, "count": sites.size(), "sites": sites},
		{"ok": true, "placements": placements},
	]


func _row_ids(rows: Array) -> Array:
	var ids: Array = []
	for row in rows:
		ids.append(str((row as Array)[0]))
	return ids


func _row_for_id(rows: Array, id: String) -> Array:
	for row in rows:
		var cells: Array = row
		if cells.size() > 0 and str(cells[0]) == id:
			return cells
	return []


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var schema_ok := true
	var filter_ok := true
	var escape_ok := true
	var absent_ok := true
	var refuse_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = WorldI18n.new("en")
	var panel = ConstructionQueuePanel.new()
	panel.name = "ConstructionQueueExportPanel"
	add_child(panel)
	panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join(
		"construction_queue_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	panel.set_export_dir(base.path_join("default"))
	await get_tree().process_frame

	# --- UI defaults / bare refusal before any payload ----------------------
	schema_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.actions_visible(),
		"ui.actions_built"
	) and schema_ok
	export_ok = _check(
		panel.export_filename() == "construction_queue.tsv"
			and panel.export_path()
				== base.path_join("default").path_join("construction_queue.tsv")
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"export.path_and_default_bounds"
	) and export_ok
	var bare = ConstructionQueuePanel.new()
	bare.configure(i18n)
	bare.set_export_dir(base.path_join("bare"))
	var bare_copy: Dictionary = bare.copy_queue()
	var bare_export: Dictionary = bare.export_queue()
	refuse_ok = _check(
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
		"refuse.bare_unavailable"
	) and refuse_ok
	bare.free()

	# --- full modeled fixture: schema, order, escaping, absent fields --------
	var payload := _payload()
	var state_before := JSON.stringify(panel.refresh(payload[0], payload[1]))
	schema_ok = _check(panel.actions_visible(), "actions.visible") and schema_ok
	schema_ok = _check(
		not panel.copy_button().disabled
			and not panel.export_button().disabled
			and panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV",
		"actions.enabled_labels"
	) and schema_ok
	var expected_columns := [
		"ID", "Name", "Status", "Phase", "Crew", "Materials",
		"ETA", "Progress", "Stall reason", "Missing",
	]
	var columns: Array = panel.export_columns()
	schema_ok = _check(columns == expected_columns, "schema.columns") and schema_ok
	var rows: Array = panel.export_rows()
	schema_ok = _check(
		rows.size() == 6
			and _row_ids(rows) == ["5", "9", "2", "4", "6", "30"],
		"schema.default_order"
	) and schema_ok
	var row5 := _row_for_id(rows, "5")
	var row9 := _row_for_id(rows, "9")
	var row2 := _row_for_id(rows, "2")
	var row4 := _row_for_id(rows, "4")
	var row6 := _row_for_id(rows, "6")
	var row30 := _row_for_id(rows, "30")
	schema_ok = _check(
		row5.size() == 10
			and str(row5[1]) == "Cottage"
			and str(row5[2]) == "Stalled"
			and str(row5[3]) == "Foundation"
			and str(row5[4]) == "Mason 2/3"
			and str(row5[5]) == "20/100 L · 80 L short"
			and str(row5[6]) == "—"
			and str(row5[7]) == "25%"
			and str(row5[8]) == "Funds"
			and str(row5[9]) == "ETA unavailable.",
		"schema.stalled_funds"
	) and schema_ok
	schema_ok = _check(
		str(row2[2]) == "In progress"
			and str(row2[3]) == "Survey"
			and str(row2[4]) == "Laborer 1/1"
			and str(row2[5]) == "100/100 L"
			and str(row2[6]) == "1m 5s"
			and str(row2[7]) == "50%"
			and str(row2[8]) == "—"
			and str(row2[9]) == "—",
		"schema.active_staffed"
	) and schema_ok
	schema_ok = _check(
		str(row4[2]) == "In progress"
			and str(row4[6]) == "—"
			and str(row4[7]) == "75%"
			and str(row4[9]) == "ETA unavailable.",
		"schema.active_no_eta"
	) and schema_ok
	escape_ok = _check(
		str(row9[1]) == "Tricky \"Tab\"\tSite\nLine"
			and str(row9[8]) == "Materials"
			and panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("plain") == "plain",
		"escape.cells_and_helper"
	) and escape_ok
	var text_before: String = panel.export_text()
	export_ok = _check(
		text_before.begins_with(
			"# Construction queue — 6 active · 2 stalled\n"
			+ "ID\tName\tStatus\tPhase\tCrew\tMaterials\tETA\tProgress\tStall reason\tMissing\n"
		)
			and text_before.ends_with("\n")
			and not text_before.contains("\r")
			and text_before.contains("\"Tricky \"\"Tab\"\"\tSite\nLine\""),
		"export.header_and_escaping"
	) and export_ok
	absent_ok = _check(
		row6.size() == 10
			and str(row6[4]) == "—"
			and str(row6[5]) == "—"
			and str(row6[6]) == "—"
			and str(row6[7]) == "—"
			and not str(row6[7]).contains("0")
			and str(row6[9]).contains("Progress unavailable.")
			and str(row6[9]).contains("Crew or trade unavailable.")
			and str(row6[9]).contains("Material totals unavailable."),
		"absent.nonfinite_fields"
	) and absent_ok
	absent_ok = _check(
		str(row30[1]) == "—"
			and str(row30[3]) == "—"
			and str(row30[4]) == "—"
			and str(row30[5]) == "—"
			and str(row30[6]) == "—"
			and str(row30[7]) == "—"
			and str(row30[8]) == "—"
			and str(row30[9]).contains("Building name unavailable.")
			and str(row30[9]).contains("Phase unavailable.")
			and str(row30[9]).contains("Progress unavailable."),
		"absent.missing_fields"
	) and absent_ok
	for row in rows:
		var cells: Array = row
		absent_ok = _check(cells.size() == 10, "schema.row_width") and absent_ok

	# --- filter/sort/cap independence ---------------------------------------
	panel.select_filter("stalled")
	var stalled_state_before := JSON.stringify(panel.state())
	filter_ok = _check(
		panel.visible_count() == 2
			and panel.row_id(0) == 5 and panel.row_id(1) == 9
			and panel.export_text() == text_before
			and _row_ids(panel.export_rows()) == ["5", "9", "2", "4", "6", "30"],
		"filter.stalled_export_all"
	) and filter_ok
	panel.select_sort("phase")
	filter_ok = _check(
		panel.sort_mode() == "phase"
			and panel.export_text() == text_before
			and _row_ids(panel.export_rows()) == ["5", "9", "2", "4", "6", "30"],
		"filter.sort_phase_export_all"
	) and filter_ok
	panel.select_sort("id")
	filter_ok = _check(
		panel.sort_mode() == "id" and panel.export_text() == text_before,
		"filter.sort_id_export_all"
	) and filter_ok
	panel.select_sort("eta")
	filter_ok = _check(
		panel.sort_mode() == "eta" and panel.export_text() == text_before,
		"filter.sort_eta_export_all"
	) and filter_ok
	panel.refresh(payload[0], payload[1])
	panel.select_filter("all")
	panel.select_sort("default")
	var reversed_payload := _payload(true)
	panel.refresh(reversed_payload[0], reversed_payload[1])
	filter_ok = _check(
		panel.export_text() == text_before
			and _row_ids(panel.export_rows()) == ["5", "9", "2", "4", "6", "30"],
		"filter.input_order_independent"
	) and filter_ok
	# No-match filter still exports every modeled entry.
	panel.refresh(
		{"ok": true, "sites": [{
			"id": 40, "phase": "survey", "phase_progress": 0.5,
			"progress": 0.5, "complete": false, "eta_s": 30.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		}]},
		{"ok": true, "placements": [{
			"id": 40, "blueprint_id": "base:cottage", "name": "Cottage",
		}]}
	)
	panel.select_filter("stalled")
	filter_ok = _check(
		bool(panel.state().get("no_match", false))
			and panel.visible_count() == 0
			and panel.actions_visible()
			and not panel.copy_button().disabled
			and _row_ids(panel.export_rows()) == ["40"]
			and panel.export_text().contains("\n40\tCottage\tIn progress\t"),
		"filter.no_match_export_all"
	) and filter_ok
	var cap_payload := _cap_payload(false)
	panel.refresh(cap_payload[0], cap_payload[1])
	panel.select_filter("all")
	panel.select_sort("default")
	var cap_rows: Array = panel.export_rows()
	var cap_ids := _row_ids(cap_rows)
	var cap_text: String = panel.export_text()
	filter_ok = _check(
		panel.visible_count() == 32
			and panel.overflow_text() == "+8 more"
			and cap_rows.size() == 40
			and int(cap_ids[0]) == 40
			and int(cap_ids[1]) == 1
			and int(cap_ids[39]) == 39,
		"cap.export_beyond_display"
	) and filter_ok
	panel.select_filter("active")
	panel.select_sort("phase")
	var cap_reversed := _cap_payload(true)
	panel.refresh(cap_reversed[0], cap_reversed[1])
	filter_ok = _check(
		panel.visible_count() == 32
			and panel.sort_mode() == "phase"
			and panel.filter_mode() == "active"
			and panel.export_text() == cap_text
			and _row_ids(panel.export_rows()) == cap_ids,
		"cap.filter_sort_independent"
	) and filter_ok
	# Restore full fixture for copy/export/focus checks.
	panel.refresh(payload[0], payload[1])
	panel.select_filter("all")
	panel.select_sort("default")

	# --- copy: headless clipboard fallback and non-mutation ------------------
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_queue()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless"
			and int(copy_result.get("rows", -1)) == 6
			and not bool(copy_result.get("filtered", true)),
		"copy.headless_counts"
	) and copy_ok
	copy_ok = _check(
		str(copy_result.get("text", "")) == text_before
			and panel.last_copied_text() == text_before
			and panel.status_text()
				== "Clipboard unavailable; 6 construction rows recorded."
			and panel.status_visible()
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1
			and JSON.stringify(panel.state()) == JSON.stringify(panel.state()),
		"copy.text_status_announce"
	) and copy_ok
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_before
			and not FileAccess.file_exists(
				ProjectSettings.globalize_path(panel.export_path())),
		"readonly.copy_no_mutation"
	) and readonly_ok

	# --- export: atomic write, overwrite, directory target, failure ----------
	var target := base.path_join("out").path_join("construction_queue.tsv")
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_queue(target)
	export_ok = _check(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 6
			and int(exported.get("bytes", -1))
				== text_before.to_utf8_buffer().size()
			and str(exported.get("path", ""))
				== ProjectSettings.globalize_path(target),
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp")
			and panel.last_exported_text() == text_before
			and panel.last_export_path() == ProjectSettings.globalize_path(target)
			and panel.status_text().ends_with("to construction_queue.tsv.")
			and panel.status_text().begins_with("Exported 6 construction rows")
			and panel.last_announcement_kind() == "export"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"export.file_status"
	) and export_ok
	var sentinel_file := FileAccess.open(target, FileAccess.WRITE)
	if sentinel_file != null:
		sentinel_file.store_string("SENTINEL\n")
		sentinel_file.close()
	var overwritten: Dictionary = panel.export_queue(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite_atomic"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_queue(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("construction_queue.tsv")
			and FileAccess.file_exists(
				dir_target.path_join("construction_queue.tsv")),
		"export.directory_target"
	) and export_ok

	# --- bounds + IO failure before touching existing files ------------------
	panel.set_export_bounds(5, 0)
	var too_many: Dictionary = panel.export_queue(base.path_join("too_many.tsv"))
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and panel.status_text()
				== "Construction queue too large to export."
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var too_big: Dictionary = panel.export_queue(base.path_join("too_big.tsv"))
	bounds_ok = _check(
		str(too_big.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("too_big.tsv"))
			and not FileAccess.file_exists(base.path_join("too_big.tsv.tmp")),
		"bounds.bytes"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore"
	) and bounds_ok
	var blocked_parent := base.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failure_target := blocked_parent.path_join("construction_queue.tsv")
	var failed: Dictionary = panel.export_queue(failure_target)
	bounds_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp"),
		"bounds.io_failure"
	) and bounds_ok

	# --- closed/empty/unavailable refusals preserve existing export ----------
	panel.refresh(payload[0], payload[1])
	panel.visible = false
	var closed_copy: Dictionary = panel.copy_queue()
	var closed_export: Dictionary = panel.export_queue(base.path_join("closed.tsv"))
	refuse_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text()
				== "Construction queue closed; nothing to export."
			and not FileAccess.file_exists(base.path_join("closed.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.closed"
	) and refuse_ok
	panel.visible = true
	panel.refresh(payload[0], payload[1])
	panel.export_queue(target)
	panel.refresh(
		{"ok": true, "sites": [{"id": 1, "phase": "complete", "complete": true}]},
		{"ok": true, "placements": [{
			"id": 1, "blueprint_id": "base:cottage", "name": "Cottage",
		}]}
	)
	var empty_copy: Dictionary = panel.copy_queue()
	var empty_export: Dictionary = panel.export_queue(base.path_join("empty.tsv"))
	refuse_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and panel.status_text()
				== "No active construction sites to export."
			and not FileAccess.file_exists(base.path_join("empty.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.empty"
	) and refuse_ok
	panel.refresh({"ok": false, "error_code": "seed_mismatch"})
	var unavailable_copy: Dictionary = panel.copy_queue()
	var unavailable_export: Dictionary = panel.export_queue(
		base.path_join("unavailable.tsv"))
	refuse_ok = _check(
		not panel.actions_visible()
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and not bool(unavailable_export.get("written", true))
			and panel.status_text()
				== "Construction queue unavailable; nothing to export."
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"refuse.unavailable"
	) and refuse_ok

	# --- focus / pad / keyboard / Ctrl+C / focus restore ---------------------
	panel.refresh(payload[0], payload[1])
	await get_tree().process_frame
	panel.focus_first()
	panel.focus_copy()
	focus_ok = _check(
		panel.focused_action() == "copy"
			and panel.has_action_focus()
			and panel.has_control_focus()
			and not panel.has_row_focus(),
		"focus.copy_state"
	) and focus_ok
	focus_ok = _check(panel.action_focus_neighbors_ok(), "focus.action_neighbors") and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export"
			and panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.action_left_right"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export"
			and panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"key.action_left_right"
	) and pad_ok
	var copy_req: int = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"key.enter_copy"
	) and pad_ok
	copy_req = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.copy_requests() == copy_req + 1,
		"key.space_copy"
	) and pad_ok
	copy_req = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_A) and panel.copy_requests() == copy_req + 1,
		"key.a_copy"
	) and pad_ok
	focus_ok = _check(
		panel.focus_export() and panel.focused_action() == "export",
		"focus.export"
	) and focus_ok
	var export_req: int = panel.export_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.export_requests() == export_req + 1,
		"pad.accept_export"
	) and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.export_requests() == export_req + 1,
		"key.enter_export"
	) and pad_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_action_focus"
	) and focus_ok
	panel.focus_first()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.has_row_focus()
			and panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_row_focus"
	) and focus_ok
	# Action up returns to the last row; down from action wraps to the filter
	# ring without changing the existing row/filter ring.
	panel.focus_copy()
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.has_row_focus()
			and panel.focused_index() == panel.visible_count() - 1,
		"pad.up_to_last_row"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.has_filter_focus(),
		"pad.row_wrap_filter"
	) and pad_ok
	# Row focus is restored by placement id across refresh reorder.
	panel.refresh(payload[0], payload[1])
	panel.focus_index(0)
	var focused_id_before := panel.row_id(0)
	var shifted_payload := _payload(false, true)
	panel.refresh(shifted_payload[0], shifted_payload[1])
	focus_ok = _check(
		focused_id_before == 5
			and panel.row_id(panel.focused_index()) == 5
			and panel.focused_index() == 1,
		"focus.row_restored_by_id"
	) and focus_ok
	# Action focus survives a refresh while populated, then releases when the
	# queue becomes empty/unavailable.
	panel.focus_copy()
	panel.refresh(payload[0], payload[1])
	focus_ok = _check(
		panel.has_action_focus() and panel.focused_action() == "copy",
		"focus.action_survives_refresh"
	) and focus_ok
	panel.refresh(
		{"ok": true, "sites": [{"id": 1, "phase": "complete", "complete": true}]},
		{"ok": true, "placements": []}
	)
	focus_ok = _check(
		not panel.has_action_focus() and not panel.focus_copy()
			and not panel.actions_visible(),
		"focus.action_released_when_empty"
	) and focus_ok
	panel.refresh(payload[0], payload[1])

	# --- EN/DE/pseudo labels, headers, status and bounded a11y ---------------
	panel.refresh(payload[0], payload[1])
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_copy_label := panel.copy_button().text
	var en_export_label := panel.export_button().text
	var en_columns: Array = panel.export_columns()
	panel.copy_queue()
	var en_copy_status := panel.status_text()
	panel.export_queue(target)
	var en_export_status := panel.status_text()
	var en_text := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		en_text == text_before and en_text.begins_with(
			"# Construction queue — 6 active · 2 stalled\n")
			and en_copy_status
				== "Clipboard unavailable; 6 construction rows recorded."
			and en_export_status
				== "Exported 6 construction rows to construction_queue.tsv.",
		"i18n.en_baseline"
	) and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(payload[0], payload[1])
	panel.copy_queue()
	var de_copy_status := panel.status_text()
	var de_copy_text: String = panel.last_copied_text()
	panel.export_queue(target)
	var de_export_status := panel.status_text()
	var de_text := FileAccess.get_file_as_string(target)
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.copy_button().text != en_copy_label
			and panel.export_button().text != en_export_label,
		"i18n.de_labels"
	) and i18n_ok
	i18n_ok = _check(
		panel.export_columns() != en_columns
			and panel.export_columns()[4] == "Bautrupp"
			and panel.export_columns()[7] == "Fortschritt"
			and panel.export_columns()[8] == "Stockgrund"
			and panel.export_columns()[9] == "Fehlend",
		"i18n.de_columns"
	) and i18n_ok
	i18n_ok = _check(
		de_text == de_copy_text
			and de_text.begins_with(
				"# Bauwarteschlange — 6 aktiv · 2 stockend\n")
			and de_text.contains(
				"ID\tName\tStatus\tPhase\tBautrupp\tMaterial\tETA\tFortschritt\tStockgrund\tFehlend\n")
			and de_text.contains("\tStockt\tFundament\tMaurer 2/3\t")
			and de_text.contains("\tStaatskasse\t")
			and de_text.contains("\tMaterial\t")
			and de_text.contains("Gebäudename nicht verfügbar.")
			and de_text.contains("Bautrupp oder Gewerk nicht verfügbar.")
			and not de_text.contains("!base.ui."),
		"i18n.de_export_text"
	) and i18n_ok
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Baustellenzeilen")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and not de_export_status.contains("!base.ui."),
		"i18n.de_status"
	) and i18n_ok
	i18n_ok = _check(
		str(de_snapshot.get("copy", "")) == "Kopieren"
			and str(de_snapshot.get("export", "")) == "TSV exportieren"
			and str(de_snapshot.get("copy_desc", ""))
				!= str(en_snapshot.get("copy_desc", ""))
			and str(de_snapshot.get("export_desc", ""))
				!= str(en_snapshot.get("export_desc", ""))
			and not str(de_snapshot.get("status", "")).is_empty()
			and not str(de_snapshot.get("status", "")).contains("!base.ui."),
		"i18n.de_a11y"
	) and i18n_ok
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in EXPORT_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!"),
			"i18n.key_%s" % key
		) and i18n_ok
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows_table.keys():
		if str(key).begins_with("base.ui.construction_queue."):
			pseudo_table[key] = _pseudo_text(str(en_rows_table[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(payload[0], payload[1])
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_queue()
	var pseudo_status := panel.status_text()
	panel.export_queue(target)
	var pseudo_file := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		str(pseudo_snapshot.get("copy", "")).contains("«")
			and str(pseudo_snapshot.get("export", "")).contains("«")
			and panel.copy_button().text.contains("«")
			and not panel.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().text.length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT
			and not pseudo_status.contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_file == panel.export_text()
			and pseudo_file == panel.last_copied_text(),
		"i18n.pseudo_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(payload[0], payload[1])

	# --- real world wiring: Ctrl+C, keyboard actions, pad, readonly ----------
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var world_panel = world.construction_queue_panel
	readonly_ok = _check(world_panel != null, "world.panel") and readonly_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		var before_checks := _world_checksums(world.core)
		var before_selected: int = world.selected_id
		var before_paused: bool = world.time_paused
		var before_rate: int = world.time_rate
		pad_ok = _check(world._toggle_dashboard(), "world.open_dashboard") and pad_ok
		await get_tree().process_frame
		world_panel.refresh(payload[0], payload[1])
		world_panel.focus_copy()
		var world_copy_req: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == text_before
				and world_panel.has_action_focus()
				and world_panel.focused_action() == "copy",
			"world.ctrl_c_copy"
		) and pad_ok
		world_panel.focus_export()
		var world_export_req: int = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and FileAccess.file_exists(
					ProjectSettings.globalize_path(
						base.path_join("world").path_join(
							"construction_queue.tsv")))
				and not world.time_paused,
			"world.space_export"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy",
			"world.pad_left_action"
		) and pad_ok
		world_export_req = world_panel.export_requests()
		world_panel.focus_export()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.export_requests() == world_export_req + 1,
			"world.pad_accept_export"
		) and pad_ok
		world_panel.focus_copy()
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1,
			"world.a_copy"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world_panel.has_row_focus()
				and world_panel.focused_index()
					== world_panel.visible_count() - 1,
			"world.action_up_to_row"
		) and pad_ok
		# Closed dashboard refuses copy/export through direct API too.
		world._unhandled_input(_key(KEY_ESCAPE))
		pad_ok = _check(not world.dashboard_visible, "world.esc_close") and pad_ok
		var closed_world_copy: Dictionary = world_panel.copy_queue()
		pad_ok = _check(
			str(closed_world_copy.get("status", "")) == "closed"
				and str(closed_world_copy.get("text", "x")).is_empty(),
			"world.closed_refuses_copy"
		) and pad_ok
		readonly_ok = _check(
			_world_checksums(world.core) == before_checks
				and world.selected_id == before_selected
				and world.time_paused == before_paused
				and world.time_rate == before_rate,
			"world.readonly_checksums"
		) and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)

	# Repeated copy/export remains deterministic and changes no model state.
	panel.refresh(payload[0], payload[1])
	var state_after := JSON.stringify(panel.state())
	for _index in 4:
		panel.copy_queue()
		panel.export_queue(target)
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_after
			and panel.export_text() == text_before
			and FileAccess.get_file_as_string(target) == text_before
			and panel.last_copy_result().get("rows", -1) == 6,
		"readonly.deterministic"
	) and readonly_ok

	panel.queue_free()
	_remove_tree(base)

	var flags := {
		"copy": copy_ok,
		"export": export_ok,
		"schema": schema_ok,
		"filter": filter_ok,
		"escape": escape_ok,
		"absent": absent_ok,
		"refuse": refuse_ok,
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
			"CONSTRUCTION_QUEUE_EXPORT status=ok checks=%d copy=%d export=%d schema=%d filter=%d escape=%d absent=%d refuse=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["copy"]),
				_flag(flags["export"]),
				_flag(flags["schema"]),
				_flag(flags["filter"]),
				_flag(flags["escape"]),
				_flag(flags["absent"]),
				_flag(flags["refuse"]),
				_flag(flags["bounds"]),
				_flag(flags["focus"]),
				_flag(flags["pad"]),
				_flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		print("CONSTRUCTION_QUEUE_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("CONSTRUCTION_QUEUE_EXPORT_FAIL %s" % failure)
	print(
		"CONSTRUCTION_QUEUE_EXPORT status=failed checks=%d copy=%d export=%d schema=%d filter=%d escape=%d absent=%d refuse=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			_flag(flags["copy"]),
			_flag(flags["export"]),
			_flag(flags["schema"]),
			_flag(flags["filter"]),
			_flag(flags["escape"]),
			_flag(flags["absent"]),
			_flag(flags["refuse"]),
			_flag(flags["bounds"]),
			_flag(flags["focus"]),
			_flag(flags["pad"]),
			_flag(flags["i18n"]),
			_flag(flags["readonly"]),
		]
	)
	print("CONSTRUCTION_QUEUE_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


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
