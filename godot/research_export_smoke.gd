extends Node

## Headless contract for the Research tree Copy / Export TSV actions
## (docs/61, docs/100, docs/101).
##
## Drives the real ResearchPanel, world scene, and bridge:
##   copy    - focusable Copy button, Ctrl+C, and API copy the full modeled
##             research tree as localized TSV; headless clipboard fallback
##             records the text and announces bounded polite status
##   export  - focusable Export TSV button and API write atomic deterministic
##             `research.tsv` under an injected dir; overwrite, directory
##             target, failure cleanup, no partials; copy == export text
##   rows    - every modeled node exports in stable age/cost/id order
##             independent of search, status filter, or scroll visibility;
##             genuinely present fields only; absent fields render `—` + reason
##   escape  - tabs, quotes, newlines escape with standard TSV quoting
##   empty   - closed/unavailable and open-but-empty trees refuse Copy/Export
##             without writing or clobbering files; buttons hide/disable
##   bounds  - 1024-row / 1 MiB caps refuse oversized exports before writes
##   focus   - Copy/Export are focusable with Enter/Space/A, Left/Right ring,
##             Ctrl+C, a11y snapshot fields, and existing row/close ring
##   pad     - D-pad moves action focus, accepts, and never breaks the modal
##   filter  - filtered/visible row set never changes exported rows/text
##   i18n    - EN/DE labels/status/header differ with no raw keys; pseudo
##             expanded labels/status/live stay bounded
##   readonly- copy/export/refresh never touch bridge checksums, stores, or
##             save files
##
## Prints:
##   RESEARCH_EXPORT status=ok checks=<n> copy=1 export=1 rows=1 escape=1 empty=1 bounds=1 focus=1 pad=1 filter=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const ResearchPanel = preload("res://research_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const EXPORT_DIR := "user://research_export_smoke_exports"
const FAILURE_DIR := "user://research_export_smoke_fail"
const A11Y_LIMIT := 120
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const TSV_COLUMNS := [
	"Node ID", "Name", "Age", "Status", "Status code", "Cost (points)",
	"Prerequisites", "Unlocks", "Available", "Unlocked", "Age locked",
	"Prerequisites met", "Affordable", "Reason",
]
const DE_TSV_COLUMNS := [
	"Knoten-ID", "Name", "Zeitalter", "Status", "Statuscode",
	"Kosten (Punkte)", "Voraussetzungen", "Freischaltungen", "Verfügbar",
	"Freigeschaltet", "Zeitalter gesperrt", "Voraussetzungen erfüllt",
	"Bezahlbar", "Grund",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world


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
	var rows_ok := true
	var escape_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var filter_ok := true
	var i18n_ok := true
	var readonly_ok := true

	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	MenuSettings.apply_reduced_motion(true)

	var i18n = WorldI18n.new("en")
	var panel = ResearchPanel.new()
	panel.name = "ResearchExportPanel"
	add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	panel.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(panel.export_path())

	# --- UI defaults before any populated state ------------------------------
	focus_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and not panel.copy_button().visible
			and panel.copy_button().disabled,
		"ui.copy_hidden_empty"
	) and focus_ok
	focus_ok = _check(
		panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.export_button().visible
			and panel.export_button().disabled,
		"ui.export_hidden_empty"
	) and focus_ok
	export_ok = _check(
		panel.export_filename() == "research.tsv"
			and panel.export_path() == EXPORT_DIR.path_join("research.tsv")
			and export_abs.is_absolute_path(),
		"path.isolated"
	) and export_ok
	export_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.defaults"
	) and export_ok

	# --- closed/unavailable/empty refusals before any model ------------------
	var bare = ResearchPanel.new()
	add_child(bare)
	await get_tree().process_frame
	bare.configure(i18n)
	bare.set_export_dir(EXPORT_DIR)
	var bare_copy: Dictionary = bare.copy_research()
	empty_ok = _check(
		not bool(bare_copy.get("ok", true))
			and str(bare_copy.get("status", "")) == "unavailable"
			and str(bare_copy.get("reason", "")) == "closed"
			and int(bare_copy.get("rows", -1)) == 0
			and str(bare_copy.get("text", "x")).is_empty()
			and bare.status_text() == "Research unavailable; nothing to copy.",
		"empty.closed_copy"
	) and empty_ok
	var bare_export: Dictionary = bare.export_research()
	empty_ok = _check(
		not bool(bare_export.get("ok", true))
			and str(bare_export.get("status", "")) == "unavailable"
			and str(bare_export.get("error", "")) == "closed"
			and not bool(bare_export.get("written", true))
			and str(bare_export.get("path", "x")).is_empty()
			and bare.status_text() == "Research unavailable; nothing to export."
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(EXPORT_DIR)
			),
		"empty.closed_export"
	) and empty_ok
	bare.free()

	# --- fixture from the real bridge research state -------------------------
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_world._add_road(180, 125, 200, 125)
	var state0: Dictionary = _world.core.research_state(SEED)
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)
	var placement_before := str(_world.core.world_placement_checksum())
	var construction_before := str(_world.core.construction_checksum())
	var population_before := str(_world.core.population_checksum())
	var economy_before := str(_world.core.economy_checksum())
	var services_before := str(_world.core.services_checksum())
	var utilities_before := str(_world.core.utilities_checksum())
	var research_before := str(_world.core.research_checksum())
	rows_ok = _check(
		bool(state0.get("ok", false))
			and int(state0.get("node_count", 0)) == 14
			and state0.get("nodes", []) is Array
			and (state0.get("nodes", []) as Array).size() == 14,
		"rows.fixture_14"
	) and rows_ok

	# Open the standalone panel with the real state.
	panel.open(state0.duplicate(true))
	await get_tree().process_frame
	focus_ok = _check(
		panel.copy_button().visible and not panel.copy_button().disabled
			and panel.export_button().visible and not panel.export_button().disabled,
		"ui.actions_visible_populated"
	) and focus_ok
	focus_ok = _check(panel.focus_ring_style_ok(), "ui.focus_ring_style") and focus_ok

	var rows: Array = panel.export_rows()
	rows_ok = _check(rows.size() == 14, "rows.export_count") and rows_ok
	var ids: Array = panel.row_ids()
	var export_ids: Array = []
	for row in rows:
		export_ids.append(str((row as Array)[0]))
	rows_ok = _check(export_ids == ids, "rows.deterministic_order") and rows_ok
	rows_ok = _check(
		export_ids[0] == "construction.timber_frame"
			and export_ids[13] == "construction.composite",
		"rows.order_edges"
	) and rows_ok
	var timber_row := _row_for(rows, "construction.timber_frame")
	rows_ok = _check(
		str(timber_row.get("name", "")) == "Timber framing"
			and str(timber_row.get("age", "")) == "Wood"
			and str(timber_row.get("status", "")) == "Available"
			and str(timber_row.get("status_code", "")) == "available"
			and str(timber_row.get("cost", "")) == "20"
			and str(timber_row.get("prerequisites", "")) == "None"
			and str(timber_row.get("unlocks", "")) == "Timber frame"
			and str(timber_row.get("available", "")) == "Yes"
			and str(timber_row.get("unlocked", "")) == "No"
			and str(timber_row.get("age_locked", "")) == "No"
			and str(timber_row.get("prerequisites_met", "")) == "Yes"
			and str(timber_row.get("affordable", "")) == "Yes"
			and str(timber_row.get("reason", "")) == "",
		"rows.genuine_fields"
	) and rows_ok
	var masonry_row := _row_for(rows, "construction.masonry")
	rows_ok = _check(
		str(masonry_row.get("age", "")) == "Masonry"
			and str(masonry_row.get("status", "")) == "Age locked"
			and str(masonry_row.get("status_code", "")) == "age_locked"
			and str(masonry_row.get("cost", "")) == "100"
			and str(masonry_row.get("prerequisites", ""))
				== "Timber framing"
			and str(masonry_row.get("unlocks", ""))
				== "Load-bearing stone, Half-timbering, Load-bearing brick"
			and str(masonry_row.get("age_locked", "")) == "Yes"
			and str(masonry_row.get("prerequisites_met", "")) == "No"
			and str(masonry_row.get("available", "")) == "No",
		"rows.locked_fields"
	) and rows_ok
	var no_fabricated_zero := true
	for row in rows:
		var cells: Array = row
		if str(cells[4]) == "available" and str(cells[5]) == "0":
			no_fabricated_zero = false
	rows_ok = _check(no_fabricated_zero, "rows.no_fabricated_values") and rows_ok

	var text: String = panel.export_text()
	var summary_head := (
		"# Research tree — Age Wood · 50 points · +"
		+ panel._fmt_float(float(state0.get("rate_per_day", 0.0)), 1)
		+ "/day · 0 of 14 completed\n"
		+ "# Statuses: 3 available · 0 completed · 11 locked\n"
		+ "\t".join(TSV_COLUMNS) + "\n"
	)
	rows_ok = _check(text.begins_with(summary_head), "rows.summary_header") and rows_ok
	rows_ok = _check(
		text.ends_with("\n") and not text.contains("\r")
			and text.count("\n") == 2 + 1 + 14,
		"rows.lines"
	) and rows_ok
	rows_ok = _check(
		text.contains(
			"construction.timber_frame\tTimber framing\tWood\tAvailable\tavailable\t20\tNone\tTimber frame\tYes\tNo\tNo\tYes\tYes\t\n"
		),
		"rows.timber_line"
	) and rows_ok

	# --- filter independence: search/status never change the export ----------
	var filter_text: String = text
	var filter_rows: Array = rows.duplicate(true)
	panel.set_search_text("timber")
	panel.set_status_filter("available")
	filter_ok = _check(
		panel.row_count() < 14
			and panel.export_rows() == filter_rows
			and panel.export_text() == filter_text,
		"filter.rows_independent"
	) and filter_ok
	var filtered_copy: Dictionary = panel.copy_research()
	filter_ok = _check(
		bool(filtered_copy.get("ok", false))
			and str(filtered_copy.get("text", "")) == filter_text
			and int(filtered_copy.get("rows", -1)) == 14
			and not bool(filtered_copy.get("filtered", true)),
		"filter.copy_full_tree"
	) and filter_ok
	panel.clear_search(false)
	panel.set_status_filter("all", false)
	filter_ok = _check(
		panel.row_count() == 14 and panel.export_text() == filter_text,
		"filter.restored"
	) and filter_ok

	# --- copy: headless fallback, exact export text, bounded live ------------
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_research()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(bool(copy_result.get("ok", false)), "copy.ok") and copy_ok
	copy_ok = _check(
		str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless",
		"copy.headless_fallback"
	) and copy_ok
	copy_ok = _check(
		int(copy_result.get("rows", -1)) == 14
			and not bool(copy_result.get("filtered", true))
			and str(copy_result.get("text", "")) == text
			and panel.last_copied_text() == text
			and panel.status_text() == "Clipboard unavailable; 14 research nodes recorded."
			and panel.status_text().length() <= A11Y_LIMIT
			and panel.status_visible(),
		"copy.text_status"
	) and copy_ok
	copy_ok = _check(
		panel.last_announcement_kind() == "copy"
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement().length() <= A11Y_LIMIT
			and panel.live_region().accessibility_live == 1
			and panel.live_region().modulate.a == 0.0
			and not FileAccess.file_exists(export_abs),
		"copy.announce"
	) and copy_ok

	# --- export: atomic write, deterministic overwrite, directory target -----
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_research()
	export_ok = _check(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 14
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == text,
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(export_abs)
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.file"
	) and export_ok
	export_ok = _check(
		panel.status_text() == "Exported 14 research nodes to research.tsv."
			and panel.status_text().length() <= A11Y_LIMIT
			and panel.last_announcement_kind() == "export"
			and panel.last_exported_text() == text
			and panel.last_export_path() == export_abs,
		"export.status"
	) and export_ok
	_write_text(export_abs, "OLD CONTENT\n")
	var overwritten: Dictionary = panel.export_research()
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target: Dictionary = panel.export_research(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("research.tsv")
			and FileAccess.get_file_as_string(export_abs) == text,
		"export.dir_target"
	) and export_ok
	# Failure path cleans up and never creates a partial file.
	var failure_abs := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(failure_abs)
	var blocker := failure_abs.path_join("blocker")
	_write_text(blocker, "x")
	var failure_target := blocker.path_join("research.tsv")
	var failed: Dictionary = panel.export_research(failure_target)
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= A11Y_LIMIT
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp"),
		"export.failure_cleanup"
	) and export_ok
	var invalid_target := blocker.path_join("nested").path_join("research.tsv")
	var invalid: Dictionary = panel.export_research(invalid_target)
	export_ok = _check(
		not bool(invalid.get("ok", true))
			and str(invalid.get("status", "")) == "failed"
			and str(invalid.get("error", "")) == "mkdir_failed"
			and not FileAccess.file_exists(invalid_target)
			and not FileAccess.file_exists(invalid_target + ".tmp"),
		"export.invalid_dir"
	) and export_ok
	DirAccess.remove_absolute(blocker)

	# --- TSV escaping and absent values (`—` + reason) -----------------------
	escape_ok = _check(
		panel.tsv_escape("Quote \"q\"\ttab\nline")
			== "\"Quote \"\"q\"\"\ttab\nline\"",
		"escape.tsv_field"
	) and escape_ok
	escape_ok = _check(
		panel.format_tsv(
			["A", "B"],
			[["x\ty", "he said \"hi\""], ["l1\nl2", "z"]]
		) == "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.tsv_table"
	) and escape_ok
	var special_state: Dictionary = state0.duplicate(true)
	var special_nodes: Array = special_state.get("nodes", [])
	for raw in special_nodes:
		if raw is Dictionary and str((raw as Dictionary).get("id", "")) == "industry.farming":
			(raw as Dictionary)["id"] = "test.special"
			(raw as Dictionary)["name"] = "A\tB \"q\"\nC"
			break
	panel.close()
	panel.open(special_state)
	await get_tree().process_frame
	var special_text: String = panel.export_text()
	var escaped_name: String = panel.tsv_escape("A\tB \"q\"\nC")
	escape_ok = _check(
		escaped_name.contains("\"\"") and escaped_name.contains("\t")
			and special_text.contains("\t%s\t" % escaped_name)
			and special_text.count("\n") == 2 + 1 + 14 + 1,
		"escape.export_roundtrip"
	) and escape_ok
	panel.refresh(state0)

	# Absent fields never fabricate values.
	var missing_state := {
		"ok": true,
		"age": "wood",
		"points": 50.0,
		"rate_per_day": 0.0,
		"completed_count": 0,
		"node_count": 1,
		"nodes": [{
			"id": "test.missing",
			"name": "Missing Fields",
			"unlocked": false,
			"age_locked": true,
			"prerequisites_met": true,
			"affordable": true,
			"available": false,
		}],
	}
	panel.close()
	panel.open(missing_state)
	await get_tree().process_frame
	var missing_rows: Array = panel.export_rows()
	rows_ok = _check(
		missing_rows.size() == 1, "missing.row_count"
	) and rows_ok
	var missing_row: Array = missing_rows[0]
	rows_ok = _check(
		str(missing_row[2]) == "—"
			and str(missing_row[4]) == "—"
			and str(missing_row[5]) == "—"
			and str(missing_row[6]) == "—"
			and str(missing_row[7]) == "—"
			and str(missing_row[13]).contains("age unavailable")
			and str(missing_row[13]).contains("cost unavailable")
			and str(missing_row[13]).contains("prerequisites unavailable")
			and str(missing_row[13]).contains("unlocks unavailable"),
		"missing.rows_dash_reason"
	) and rows_ok
	rows_ok = _check(
		not panel.export_text().contains("\t0\t") or
			panel.export_text().contains("—"),
		"missing.no_fabrication"
	) and rows_ok

	# --- empty/unavailable open states refuse and never clobber --------------
	panel.close()
	panel.open(state0.duplicate(true))
	await get_tree().process_frame
	panel.export_research()
	panel.close()
	panel.open({"ok": false, "error_code": "boom"})
	await get_tree().process_frame
	empty_ok = _check(
		not panel.copy_button().visible and panel.copy_button().disabled
			and not panel.export_button().visible and panel.export_button().disabled,
		"empty.buttons_hidden_unavailable"
	) and empty_ok
	var unavailable_copy: Dictionary = panel.copy_research()
	empty_ok = _check(
		not bool(unavailable_copy.get("ok", true))
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "boom"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and panel.status_text() == "Research unavailable; nothing to copy.",
		"empty.unavailable_copy"
	) and empty_ok
	var unavailable_export: Dictionary = panel.export_research()
	empty_ok = _check(
		not bool(unavailable_export.get("ok", true))
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "boom"
			and not bool(unavailable_export.get("written", true))
			and panel.status_text() == "Research unavailable; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == text,
		"empty.unavailable_export"
	) and empty_ok
	panel.close()
	panel.open({"ok": true, "nodes": []})
	await get_tree().process_frame
	empty_ok = _check(
		not panel.copy_button().visible and panel.copy_button().disabled
			and not panel.export_button().visible and panel.export_button().disabled,
		"empty.buttons_hidden_no_nodes"
	) and empty_ok
	var empty_copy: Dictionary = panel.copy_research()
	empty_ok = _check(
		not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and panel.status_text() == "No research nodes to copy.",
		"empty.open_copy"
	) and empty_ok
	var empty_export: Dictionary = panel.export_research()
	empty_ok = _check(
		not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and panel.status_text() == "No research nodes to export."
			and FileAccess.get_file_as_string(export_abs) == text,
		"empty.open_export"
	) and empty_ok

	# --- bounds: tightened test hook plus real 1024-row / 1 MiB defaults -----
	panel.close()
	panel.open(state0.duplicate(true))
	await get_tree().process_frame
	panel.set_export_bounds(5, 0)
	var row_bounded: Dictionary = panel.export_research()
	bounds_ok = _check(
		not bool(row_bounded.get("ok", true))
			and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and not bool(row_bounded.get("written", true))
			and panel.status_text() == "Research tree too large to export."
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.rows_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_research()
	bounds_ok = _check(
		not bool(byte_bounded.get("ok", true))
			and str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == text,
		"bounds.bytes_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore"
	) and bounds_ok
	var many_nodes: Array = []
	for index in 1025:
		many_nodes.append({
			"id": "n.%04d" % index,
			"name": "Node %d" % index,
			"age": "wood",
			"cost": 10.0,
			"prerequisites": [],
			"unlocks": [],
			"unlocked": false,
			"age_locked": false,
			"prerequisites_met": true,
			"affordable": true,
			"available": true,
		})
	var many_state := {
		"ok": true, "age": "wood", "points": 50.0, "rate_per_day": 0.0,
		"completed_count": 0, "node_count": 1025, "nodes": many_nodes,
	}
	var many_panel = ResearchPanel.new()
	add_child(many_panel)
	await get_tree().process_frame
	many_panel.configure(i18n)
	many_panel.set_export_dir(FAILURE_DIR)
	many_panel.open(many_state)
	await get_tree().process_frame
	var many_export: Dictionary = many_panel.export_research()
	bounds_ok = _check(
		not bool(many_export.get("ok", true))
			and str(many_export.get("status", "")) == "too_large"
			and int(many_export.get("rows", -1)) == 1025
			and not FileAccess.file_exists(
				ProjectSettings.globalize_path(many_panel.export_path())
			),
		"bounds.default_1024_rows"
	) and bounds_ok
	many_panel.close()
	var huge_state := {
		"ok": true, "age": "wood", "points": 50.0, "rate_per_day": 0.0,
		"completed_count": 0, "node_count": 1,
		"nodes": [{
			"id": "big.node", "name": "x".repeat(1100000), "age": "wood",
			"cost": 10.0, "prerequisites": [], "unlocks": [],
			"unlocked": false, "age_locked": false,
			"prerequisites_met": true, "affordable": true, "available": true,
		}],
	}
	many_panel.open(huge_state)
	await get_tree().process_frame
	var huge_export: Dictionary = many_panel.export_research()
	bounds_ok = _check(
		not bool(huge_export.get("ok", true))
			and str(huge_export.get("status", "")) == "too_large"
			and not FileAccess.file_exists(
				ProjectSettings.globalize_path(many_panel.export_path())
			),
		"bounds.default_1mib"
	) and bounds_ok
	many_panel.queue_free()
	await get_tree().process_frame

	# --- focus / keyboard / pad ----------------------------------------------
	panel.close()
	panel.open(state0.duplicate(true))
	await get_tree().process_frame
	panel.copy_button().release_focus()
	panel.export_button().release_focus()
	focus_ok = _check(panel.focus_copy(), "focus.copy") and focus_ok
	focus_ok = _check(
		panel.focused_kind() == "copy"
			and panel.focused_action() == "copy"
			and panel.has_action_focus()
			and panel.focus_owner_path() != "",
		"focus.copy_state"
	) and focus_ok
	var snap: Dictionary = panel.accessibility_snapshot()
	focus_ok = _check(
		str(snap.get("copy", "")) == "Copy"
			and str(snap.get("export", "")) == "Export TSV"
			and not str(snap.get("copy_desc", "")).is_empty()
			and not str(snap.get("export_desc", "")).is_empty()
			and bool(snap.get("copy_visible", false))
			and bool(snap.get("export_visible", false))
			and bool(snap.get("copy_enabled", false))
			and bool(snap.get("export_enabled", false))
			and str(snap.get("copy", "")).length() <= A11Y_LIMIT
			and str(snap.get("export", "")).length() <= A11Y_LIMIT,
		"focus.a11y_snapshot"
	) and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export",
		"pad.action_right"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.action_left"
	) and pad_ok
	var copy_req: int = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"focus.enter_copies"
	) and focus_ok
	focus_ok = _check(panel.focus_export(), "focus.export") and focus_ok
	var export_req: int = panel.export_requests()
	pad_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.export_requests() == export_req + 1,
		"focus.space_exports"
	) and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_key(KEY_A) and panel.export_requests() == export_req + 1,
		"focus.a_exports"
	) and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept")
			and panel.export_requests() == export_req + 1,
		"pad.action_accept"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"focus.left_action"
	) and pad_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true) and panel.copy_requests() == copy_req + 1,
		"focus.ctrl_c_copy"
	) and focus_ok
	# From Close, Left/Right reaches Copy/Export without changing Tab ring.
	panel.release_focus()
	panel.close()
	panel.open(state0.duplicate(true))
	await get_tree().process_frame
	_check(panel.handle_key(KEY_END), "focus.end_handled")
	focus_ok = _check(panel.handle_key(KEY_TAB), "focus.tab_handled") and focus_ok
	focus_ok = _check(panel.focused_kind() == "close", "focus.tab_to_close") and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.focused_action() == "export",
		"focus.close_left_export"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"focus.export_left_copy"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export",
		"focus.copy_right_export"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_kind() == "close",
		"focus.export_right_close"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_left") and panel.focused_action() == "export",
		"pad.close_left_export"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_kind() == "row"
			and panel.focused_id() == "construction.composite",
		"focus.action_up_last_row"
	) and focus_ok
	focus_ok = _check(
		panel._focus_export(false) and panel.handle_pad("ui_down")
			and panel.focused_kind() == "close",
		"focus.action_down_close"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_TAB) and panel.focused_kind() == "row"
			and panel.focused_id() == "construction.timber_frame",
		"focus.close_tab_row"
	) and focus_ok
	# Row focus Ctrl+C copies without affecting row activation.
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true) and panel.copy_requests() == copy_req + 1
			and panel.focused_kind() == "row",
		"focus.row_ctrl_c"
	) and focus_ok
	# Hidden actions (no tree) are not focusable.
	panel.close()
	panel.open({"ok": false, "error_code": "boom"})
	await get_tree().process_frame
	focus_ok = _check(
		not panel.focus_copy() and not panel.focus_export(),
		"focus.hidden_unavailable_not_focusable"
	) and focus_ok

	# --- EN/DE and pseudo-expanded bounds ------------------------------------
	panel.close()
	panel.configure(i18n)
	panel.open(state0.duplicate(true))
	await get_tree().process_frame
	var en_copy_status := ""
	var en_export_status := ""
	var en_export_text := ""
	panel.copy_research()
	en_copy_status = panel.status_text()
	var en_export: Dictionary = panel.export_research()
	en_export_status = panel.status_text()
	en_export_text = str(en_export.get("text", ""))
	i18n_ok = _check(
		panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV"
			and bool(en_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == en_export_text
			and en_export_text.begins_with(
				"# Research tree — Age Wood · 50 points"
			),
		"i18n.en_export"
	) and i18n_ok
	panel.close()
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.open(state0.duplicate(true))
	await get_tree().process_frame
	var de_copy: Dictionary = panel.copy_research()
	var de_copy_status: String = panel.status_text()
	var de_export: Dictionary = panel.export_research()
	var de_export_status: String = panel.status_text()
	var de_text: String = FileAccess.get_file_as_string(export_abs)
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and not str(panel.accessibility_snapshot().get("copy", "")).is_empty(),
		"i18n.de_labels"
	) and i18n_ok
	i18n_ok = _check(
		bool(de_copy.get("ok", false)) and bool(de_export.get("ok", false))
			and de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Forschungsknoten")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and de_text == str(de_copy.get("text", ""))
			and de_text.begins_with(
				"# Forschungsbaum — Zeitalter Holz · 50 Punkte"
			)
			and de_text.contains("\t".join(DE_TSV_COLUMNS) + "\n")
			and not de_text.contains("!base.ui."),
		"i18n.de_export"
	) and i18n_ok
	# Restore EN, then exercise pseudo-expanded labels/status/live bounds.
	panel.close()
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.research"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.open(state0.duplicate(true))
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_copy: Dictionary = panel.copy_research()
	var pseudo_status: String = panel.status_text()
	var pseudo_export: Dictionary = panel.export_research()
	i18n_ok = _check(
		panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and panel.copy_button().text.length() <= A11Y_LIMIT
			and panel.export_button().text.length() <= A11Y_LIMIT
			and not panel.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_LIMIT
			and panel.last_announcement().length() <= A11Y_LIMIT
			and panel.live_region().text.length() <= A11Y_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length() <= A11Y_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length() <= A11Y_LIMIT
			and not panel.status_text().contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		bool(pseudo_copy.get("ok", false)) and bool(pseudo_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == panel.export_text(),
		"i18n.pseudo_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.close()

	# --- real world wiring: visible actions, Ctrl+C, checksums, save --------
	var world_panel = _world.research_panel
	export_ok = _check(
		world_panel != null, "world.panel"
	) and export_ok
	if world_panel != null:
		world_panel.set_export_dir(EXPORT_DIR)
		_world._build_pad.grab_focus()
		_smoke_key(KEY_R, true)
		await get_tree().process_frame
		focus_ok = _check(
			world_panel.is_open()
				and world_panel.copy_button().visible
				and not world_panel.copy_button().disabled
				and world_panel.export_button().visible
				and not world_panel.export_button().disabled,
			"world.open_actions_visible"
		) and focus_ok
		var world_copy_req: int = world_panel.copy_requests()
		_smoke_key(KEY_C, true)
		focus_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == world_panel.export_text()
				and world_panel.last_copied_text().contains(
					"construction.timber_frame\tTimber framing"
				),
			"world.ctrl_c_copy"
		) and focus_ok
		focus_ok = _check(world_panel.focus_export(), "world.focus_export") and focus_ok
		var world_export_req: int = world_panel.export_requests()
		_smoke_key(KEY_ENTER)
		focus_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and FileAccess.get_file_as_string(
					ProjectSettings.globalize_path(EXPORT_DIR.path_join("research.tsv"))
				) == world_panel.export_text(),
			"world.enter_export"
		) and focus_ok
		focus_ok = _check(
			_world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy",
			"world.pad_action_switch"
		) and focus_ok
		world_panel.focus_copy()
		world_copy_req = world_panel.copy_requests()
		focus_ok = _check(
			_world._dispatch_gamepad("ui_accept")
				and world_panel.copy_requests() == world_copy_req + 1,
			"world.pad_action_accept"
		) and focus_ok
		focus_ok = _check(
			world_panel.handle_key(KEY_ESCAPE) and not world_panel.is_open()
				and not world_panel.copy_button().is_visible_in_tree(),
			"world.close_hides_actions"
		) and focus_ok

	# Read-only: all checksums and save bytes stay identical.
	var save_dir_abs := ProjectSettings.globalize_path(EXPORT_DIR).path_join("save")
	DirAccess.make_dir_recursive_absolute(save_dir_abs)
	var before_save := save_dir_abs.path_join("before.json")
	var saved_before: Dictionary = _world.core.world_save(before_save)
	readonly_ok = _check(bool(saved_before.get("ok", false)), "readonly.save_before") and readonly_ok
	var before_bytes := FileAccess.get_file_as_string(before_save)
	var after_save := save_dir_abs.path_join("after.json")
	var saved_after: Dictionary = _world.core.world_save(after_save)
	readonly_ok = _check(
		str(_world.core.world_placement_checksum()) == placement_before
			and str(_world.core.construction_checksum()) == construction_before
			and str(_world.core.population_checksum()) == population_before
			and str(_world.core.economy_checksum()) == economy_before
			and str(_world.core.services_checksum()) == services_before
			and str(_world.core.utilities_checksum()) == utilities_before
			and str(_world.core.research_checksum()) == research_before,
		"readonly.checksums"
	) and readonly_ok
	readonly_ok = _check(
		bool(saved_after.get("ok", false))
			and before_bytes == FileAccess.get_file_as_string(after_save)
			and FileAccess.file_exists(save_path) == save_existed_before,
		"readonly.save_unchanged"
	) and readonly_ok
	panel.open(state0.duplicate(true))
	await get_tree().process_frame
	var snap_before := JSON.stringify(panel.export_rows())
	var deterministic_text := panel.export_text()
	for _index in 5:
		panel.copy_research()
		panel.export_research()
	readonly_ok = _check(
		JSON.stringify(panel.export_rows()) == snap_before
			and panel.export_text() == deterministic_text
			and FileAccess.get_file_as_string(export_abs) == deterministic_text,
		"readonly.deterministic"
	) and readonly_ok

	# --- report --------------------------------------------------------------
	panel.queue_free()
	_world.queue_free()
	await get_tree().process_frame
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)

	var flags := {
		"copy": copy_ok,
		"export": export_ok,
		"rows": rows_ok,
		"escape": escape_ok,
		"empty": empty_ok,
		"bounds": bounds_ok,
		"focus": focus_ok,
		"pad": pad_ok,
		"filter": filter_ok,
		"i18n": i18n_ok,
		"readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"RESEARCH_EXPORT status=ok checks=%d copy=%d export=%d rows=%d escape=%d empty=%d bounds=%d focus=%d pad=%d filter=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(flags["copy"]), _flag(flags["export"]),
				_flag(flags["rows"]), _flag(flags["escape"]), _flag(flags["empty"]),
				_flag(flags["bounds"]), _flag(flags["focus"]), _flag(flags["pad"]),
				_flag(flags["filter"]), _flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("RESEARCH_EXPORT_FAIL %s" % failure)
		print(
			"RESEARCH_EXPORT status=failed checks=%d copy=%d export=%d rows=%d escape=%d empty=%d bounds=%d focus=%d pad=%d filter=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(flags["copy"]), _flag(flags["export"]),
				_flag(flags["rows"]), _flag(flags["escape"]), _flag(flags["empty"]),
				_flag(flags["bounds"]), _flag(flags["focus"]), _flag(flags["pad"]),
				_flag(flags["filter"]), _flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _row_for(rows: Array, id: String) -> Dictionary:
	for row in rows:
		var cells: Array = row
		if cells.size() >= 14 and str(cells[0]) == id:
			return {
				"id": str(cells[0]), "name": str(cells[1]),
				"age": str(cells[2]), "status": str(cells[3]),
				"status_code": str(cells[4]), "cost": str(cells[5]),
				"prerequisites": str(cells[6]), "unlocks": str(cells[7]),
				"available": str(cells[8]), "unlocked": str(cells[9]),
				"age_locked": str(cells[10]),
				"prerequisites_met": str(cells[11]),
				"affordable": str(cells[12]), "reason": str(cells[13]),
			}
	return {}


func _smoke_key(code: int, ctrl: bool = false, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	_world._unhandled_input(event)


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
		body += str(PSEUDO_ACCENTS.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _remove_dir(path: String) -> void:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		dir.list_dir_begin()
		var name := dir.get_next()
		while not name.is_empty():
			if name != "." and name != "..":
				var child := abs_path.path_join(name)
				if dir.current_is_dir():
					_remove_dir(child)
				else:
					DirAccess.remove_absolute(child)
			name = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)
