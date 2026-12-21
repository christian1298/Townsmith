extends Control

## Headless contract for F1 Dashboard sections index Copy / Export TSV.
## Covers the visible modeled section rows (index/order/id/label/state/enabled/
## disabled reason/focusable target), deterministic ordering independent of UI
## selection/focus, localized 9-column schema, TSV escaping, absent fields,
## empty/closed/unavailable refusals, atomic overwrite/directory targets,
## injectable row/byte bounds and IO failures, focusable Copy/Export actions,
## focus restore, keyboard Ctrl+C, pad/keyboard activation, world routing and
## focus-chain preservation, EN/DE/pseudo bounded a11y, and read-only state.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const DashboardIndex = preload("res://dashboard_index.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 18
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const EXPECTED_ORDER := [
	"demand", "production", "zone_mix", "district_budget", "policy",
	"budget", "happiness", "zone_growth", "maintenance", "advisor",
	"loans", "season", "service_staffing", "age_roadmap", "events_summary",
	"construction_queue",
]
const EXPORT_KEYS := [
	"base.ui.dashboard.index.copy",
	"base.ui.dashboard.index.copy_desc",
	"base.ui.dashboard.index.export",
	"base.ui.dashboard.index.export_desc",
	"base.ui.dashboard.index.copied",
	"base.ui.dashboard.index.copy_clipboard_unavailable",
	"base.ui.dashboard.index.copy_empty",
	"base.ui.dashboard.index.copy_unavailable",
	"base.ui.dashboard.index.copy_closed",
	"base.ui.dashboard.index.exported",
	"base.ui.dashboard.index.export_empty",
	"base.ui.dashboard.index.export_unavailable",
	"base.ui.dashboard.index.export_closed",
	"base.ui.dashboard.index.export_too_large",
	"base.ui.dashboard.index.export_failed",
	"base.ui.dashboard.index.export.summary",
	"base.ui.dashboard.index.export.column.index",
	"base.ui.dashboard.index.export.column.order",
	"base.ui.dashboard.index.export.column.id",
	"base.ui.dashboard.index.export.column.label",
	"base.ui.dashboard.index.export.column.state",
	"base.ui.dashboard.index.export.column.enabled",
	"base.ui.dashboard.index.export.column.disabled_reason",
	"base.ui.dashboard.index.export.column.target",
	"base.ui.dashboard.index.export.column.missing",
	"base.ui.dashboard.index.export.state.enabled",
	"base.ui.dashboard.index.export.state.disabled",
	"base.ui.dashboard.index.export.value.yes",
	"base.ui.dashboard.index.export.value.no",
	"base.ui.dashboard.index.export.missing.id",
	"base.ui.dashboard.index.export.missing.label",
	"base.ui.dashboard.index.export.missing.disabled_reason",
	"base.ui.dashboard.index.export.missing.disabled_reason_empty",
	"base.ui.dashboard.index.export.missing.target",
	"base.ui.dashboard.index.export.missing.disabled_target",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _blueprint_path := ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _full_entries() -> Array:
	return [
		{
			"id": "alpha", "label": "Alpha", "enabled": true,
			"target": "VBoxContainer/AlphaPanel/AlphaRow",
		},
		{
			"id": "tricky",
			"label": "Tricky \"Tab\"\tLabel\nLine",
			"enabled": false,
			"reason": "Missing \"parts\"\tnow\nlater",
			"target": "ignored",
		},
		{
			"id": "gamma", "label": "Gamma", "enabled": true,
			"target": "VBoxContainer/GammaPanel/GammaRow",
		},
		{
			"id": "delta", "label": "Delta", "enabled": false,
			"reason": "Not ready",
		},
		{
			"id": "gamma", "label": "Duplicate", "enabled": true,
			"target": "VBoxContainer/Duplicate/Dup",
		},
		{"id": "   ", "label": "Blank", "enabled": true, "target": "Blank"},
	]


func _row_by_id(rows: Array, id_text: String) -> Array:
	for raw in rows:
		if raw is Array:
			var cells: Array = raw
			if cells.size() > 2 and str(cells[2]) == id_text:
				return cells
	return []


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

	var i18n = WorldI18n.new("en")
	var index = DashboardIndex.new()
	index.name = "DashboardIndexExportSmoke"
	add_child(index)
	index.configure(i18n)
	var base := OS.get_user_data_dir().path_join(
		"dashboard_index_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	index.set_export_dir(base.path_join("default"))
	await get_tree().process_frame

	# --- UI defaults / empty refusal before any modeled rows ----------------
	full_ok = _check(
		index.copy_button() != null
			and index.copy_button().focus_mode == Control.FOCUS_ALL
			and index.export_button() != null
			and index.export_button().focus_mode == Control.FOCUS_ALL
			and not index.actions_visible(),
		"ui.actions_built"
	) and full_ok
	export_ok = _check(
		index.export_filename() == "dashboard_index.tsv"
			and index.export_path()
				== base.path_join("default").path_join("dashboard_index.tsv")
			and index.export_limits().get("rows", -1) == 1024
			and index.export_limits().get("bytes", -1) == 1048576,
		"export.path_and_default_bounds"
	) and export_ok
	var empty_copy: Dictionary = index.copy_index()
	var empty_export: Dictionary = index.export_index(base.path_join("empty.tsv"))
	empty_ok = _check(
		not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and index.status_text() == "No visible sections to export."
			and not FileAccess.file_exists(base.path_join("empty.tsv")),
		"empty.initial_refusal"
	) and empty_ok

	# --- full modeled fixture: order/schema/escape/selection independence ---
	var entries := _full_entries()
	index.refresh(entries)
	await get_tree().process_frame
	full_ok = _check(
		index.visible_count() == 4
			and index.section_ids() == ["alpha", "tricky", "gamma", "delta"],
		"full.normalized_model"
	) and full_ok
	await get_tree().process_frame
	full_ok = _check(
		index.actions_visible()
			and not index.copy_button().disabled
			and not index.export_button().disabled
			and index.copy_button().text == "Copy"
			and index.export_button().text == "Export TSV",
		"actions.visible_enabled_labels"
	) and full_ok
	var expected_columns := [
		"Index", "Order", "ID", "Label", "State", "Enabled",
		"Disabled reason", "Focusable target", "Missing",
	]
	var columns: Array = index.export_columns()
	full_ok = _check(columns == expected_columns, "schema.columns") and full_ok
	var rows: Array = index.export_rows()
	full_ok = _check(rows.size() == 4, "schema.row_count") and full_ok
	for row in rows:
		var cells: Array = row
		full_ok = _check(cells.size() == 9, "schema.row_width") and full_ok
	var row_alpha := _row_by_id(rows, "alpha")
	var row_tricky := _row_by_id(rows, "tricky")
	var row_gamma := _row_by_id(rows, "gamma")
	var row_delta := _row_by_id(rows, "delta")
	full_ok = _check(
		row_alpha.size() == 9
			and str(row_alpha[0]) == "1"
			and str(row_alpha[1]) == "0"
			and str(row_alpha[3]) == "Alpha"
			and str(row_alpha[4]) == "Ready"
			and str(row_alpha[5]) == "Yes"
			and str(row_alpha[6]) == "—"
			and str(row_alpha[7]) == "VBoxContainer/AlphaPanel/AlphaRow"
			and str(row_alpha[8]) == "Section is enabled.",
		"schema.enabled_row"
	) and full_ok
	full_ok = _check(
		row_gamma.size() == 9
			and str(row_gamma[0]) == "3"
			and str(row_gamma[1]) == "2"
			and str(row_gamma[4]) == "Ready"
			and str(row_gamma[5]) == "Yes"
			and str(row_gamma[7]) == "VBoxContainer/GammaPanel/GammaRow",
		"schema.second_enabled_row"
	) and full_ok
	full_ok = _check(
		row_tricky.size() == 9
			and str(row_tricky[0]) == "2"
			and str(row_tricky[1]) == "1"
			and str(row_tricky[2]) == "tricky"
			and str(row_tricky[3]) == "Tricky \"Tab\"\tLabel\nLine"
			and str(row_tricky[4]) == "Unavailable"
			and str(row_tricky[5]) == "No"
			and str(row_tricky[6]) == "Missing \"parts\"\tnow\nlater"
			and str(row_tricky[7]) == "—"
			and str(row_tricky[8]) == "Section is disabled.",
		"schema.disabled_escaping_row"
	) and full_ok
	full_ok = _check(
		row_delta.size() == 9
			and str(row_delta[0]) == "4"
			and str(row_delta[1]) == "3"
			and str(row_delta[4]) == "Unavailable"
			and str(row_delta[5]) == "No"
			and str(row_delta[6]) == "Not ready"
			and str(row_delta[7]) == "—"
			and str(row_delta[8]) == "Section is disabled.",
		"schema.disabled_missing_target"
	) and full_ok
	escape_ok = _check(
		index.tsv_escape("a\tb") == "\"a\tb\""
			and index.tsv_escape("a\"b") == "\"a\"\"b\""
			and index.tsv_escape("a\nb") == "\"a\nb\""
			and index.tsv_escape("a\rb") == "\"a\rb\""
			and index.tsv_escape("plain") == "plain",
		"escape.helper"
	) and escape_ok
	var text_before: String = index.export_text()
	escape_ok = _check(
		text_before.begins_with(
			"# Sections — 4 sections\n"
			+ "Index\tOrder\tID\tLabel\tState\tEnabled\tDisabled reason\tFocusable target\tMissing\n"
		)
			and text_before.ends_with("\n")
			and not text_before.contains("\r")
			and text_before.contains("\"Tricky \"\"Tab\"\"\tLabel\nLine\"")
			and text_before.contains("\"Missing \"\"parts\"\"\tnow\nlater\""),
		"export.header_and_escaping"
	) and escape_ok
	# Focus/UI selection does not affect rows, order, or text.
	var selection_ok := true
	index.focus_first()
	selection_ok = _check(
		index.export_text() == text_before
			and _row_by_id(index.export_rows(), "alpha") == row_alpha,
		"selection.first_row"
	) and selection_ok
	index.focus_last()
	selection_ok = _check(
		index.export_text() == text_before
			and index.export_rows().size() == rows.size()
			and index.section_ids() == ["alpha", "tricky", "gamma", "delta"],
		"selection.last_row"
	) and selection_ok
	index.focus_copy()
	selection_ok = _check(
		index.export_text() == text_before,
		"selection.action_focus"
	) and selection_ok
	index.focus_export()
	selection_ok = _check(
		index.export_text() == text_before
			and _row_by_id(index.export_rows(), "delta") == row_delta,
		"selection.export_focus"
	) and selection_ok
	full_ok = selection_ok and full_ok
	# Repeated refresh with the same model is byte-identical.
	index.refresh(_full_entries())
	full_ok = _check(
		index.export_text() == text_before
			and index.export_rows() == rows
			and index.section_ids() == ["alpha", "tricky", "gamma", "delta"],
		"full.repeatable_order"
	) and full_ok
	# Identifiers and labels are unused by focus selection; missing id rows skip.
	full_ok = _check(
		index.entry("alpha").get("target", "")
			== "VBoxContainer/AlphaPanel/AlphaRow"
			and index.target_for("delta") == ""
			and index.entry("gamma").get("target", "")
				== "VBoxContainer/GammaPanel/GammaRow",
		"full.targets"
	) and full_ok

	# --- absent fields --------------------------------------------------------
	index.refresh([
		{"id": "absent", "label": "", "enabled": true},
		{"id": "blank_reason", "label": "Blank reason", "enabled": false,
			"reason": "   "},
	])
	var absent_rows: Array = index.export_rows()
	absent_ok = _check(
		absent_rows.size() == 2
			and _row_by_id(absent_rows, "absent").size() == 9
			and str(_row_by_id(absent_rows, "absent")[3]) == "—"
			and str(_row_by_id(absent_rows, "absent")[6]) == "—"
			and str(_row_by_id(absent_rows, "absent")[7]) == "—"
			and str(_row_by_id(absent_rows, "absent")[8]).contains(
				"Section label unavailable.")
			and str(_row_by_id(absent_rows, "absent")[8]).contains(
				"Section is enabled.")
			and str(_row_by_id(absent_rows, "absent")[8]).contains(
				"Focusable target unavailable.")
			and str(_row_by_id(absent_rows, "blank_reason")[6])
				== "Section unavailable.",
		"absent.missing_fields"
	) and absent_ok
	index.refresh(entries)
	full_ok = _check(index.export_text() == text_before, "full.restore_after_absent") and full_ok

	# --- copy: headless clipboard fallback and non-mutation ------------------
	var copy_before: int = index.copy_requests()
	var copy_result: Dictionary = index.copy_index()
	copy_ok = _check(
		index.copy_requests() == copy_before + 1,
		"copy.requests"
	) and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless"
			and int(copy_result.get("rows", -1)) == 4,
		"copy.headless_counts"
	) and copy_ok
	copy_ok = _check(
		str(copy_result.get("text", "")) == text_before
			and index.last_copied_text() == text_before
			and index.status_text()
				== "Clipboard unavailable; 4 section rows recorded."
			and index.status_visible()
			and index.last_announcement() == index.status_text()
			and index.last_announcement_kind() == "copy"
			and index.last_announcement().length() <= A11Y_NAME_LIMIT
			and index.live_region().accessibility_live == 1
			and index.status_text().length() <= A11Y_STATUS_LIMIT,
		"copy.text_status_announce"
	) and copy_ok
	readonly_ok = _check(
		not FileAccess.file_exists(
			ProjectSettings.globalize_path(index.export_path()))
			and index.section_ids() == ["alpha", "tricky", "gamma", "delta"],
		"readonly.copy_no_file_or_model_change"
	) and readonly_ok

	# --- export: atomic write, overwrite, directory target, failure ----------
	var target := base.path_join("out").path_join("dashboard_index.tsv")
	var export_before: int = index.export_requests()
	var exported: Dictionary = index.export_index(target)
	export_ok = _check(
		index.export_requests() == export_before + 1,
		"export.requests"
	) and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 4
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
			and index.last_exported_text() == text_before
			and index.last_export_path() == ProjectSettings.globalize_path(target)
			and index.status_text() == "Exported 4 section rows to dashboard_index.tsv."
			and index.last_announcement_kind() == "export"
			and index.last_announcement().length() <= A11Y_NAME_LIMIT,
		"export.file_status"
	) and export_ok
	var sentinel_file := FileAccess.open(target, FileAccess.WRITE)
	if sentinel_file != null:
		sentinel_file.store_string("SENTINEL\n")
		sentinel_file.close()
	var overwritten: Dictionary = index.export_index(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite_atomic"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = index.export_index(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("dashboard_index.tsv")
			and FileAccess.file_exists(
				dir_target.path_join("dashboard_index.tsv")),
		"export.directory_target"
	) and export_ok

	# --- bounds + IO failure before touching existing files ------------------
	index.set_export_bounds(3, 0)
	var too_many: Dictionary = index.export_index(base.path_join("too_many.tsv"))
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and index.status_text()
				== "Dashboard sections index too large to export."
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows"
	) and bounds_ok
	index.set_export_bounds(0, 20)
	var too_big: Dictionary = index.export_index(base.path_join("too_big.tsv"))
	bounds_ok = _check(
		str(too_big.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("too_big.tsv"))
			and not FileAccess.file_exists(base.path_join("too_big.tsv.tmp")),
		"bounds.bytes"
	) and bounds_ok
	index.set_export_bounds(0, 0)
	bounds_ok = _check(
		index.export_limits().get("rows", -1) == 1024
			and index.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore"
	) and bounds_ok
	var blocked_parent := base.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failure_target := blocked_parent.path_join("dashboard_index.tsv")
	var failed: Dictionary = index.export_index(failure_target)
	bounds_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and index.status_text().begins_with("Export failed:")
			and index.status_text().length() <= A11Y_STATUS_LIMIT
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp"),
		"bounds.io_failure"
	) and bounds_ok

	# --- closed/empty/unavailable refusals preserve existing export ----------
	index.refresh(_full_entries())
	index.visible = false
	var closed_copy: Dictionary = index.copy_index()
	var closed_export: Dictionary = index.export_index(base.path_join("closed.tsv"))
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and index.status_text()
				== "Dashboard sections index closed; nothing to export."
			and not FileAccess.file_exists(base.path_join("closed.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"empty.closed"
	) and empty_ok
	index.visible = true
	await get_tree().process_frame
	index.refresh(_full_entries())
	var unreachable_copy := index.copy_index()
	index.refresh(_full_entries(), false)
	var unavailable_copy: Dictionary = index.copy_index()
	var unavailable_export: Dictionary = index.export_index(
		base.path_join("unavailable.tsv"))
	empty_ok = _check(
		not index.actions_visible()
			and index.copy_button().disabled
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "unavailable"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and index.status_text()
				== "Dashboard sections index unavailable; nothing to export."
			and not FileAccess.file_exists(base.path_join("unavailable.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"empty.unavailable"
	) and empty_ok
	index.refresh([])
	var empty_after_copy: Dictionary = index.copy_index()
	var empty_after_export: Dictionary = index.export_index(base.path_join("empty2.tsv"))
	empty_ok = _check(
		bool(unreachable_copy.get("ok", false))
			and not index.actions_visible()
			and str(empty_after_copy.get("status", "")) == "empty"
			and str(empty_after_export.get("status", "")) == "empty"
			and index.status_text() == "No visible sections to export."
			and not FileAccess.file_exists(base.path_join("empty2.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"empty.after_populated"
	) and empty_ok

	# --- focus / pad / keyboard / Ctrl+C / focus restore ---------------------
	index.refresh(_full_entries())
	await get_tree().process_frame
	index.focus_first()
	pad_ok = _check(
		index.has_row_focus() and index.focused_index() == 0,
		"focus.row_first"
	) and pad_ok
	pad_ok = _check(
		index.handle_pad("ui_up") and index.focused_index() == 3,
		"pad.row_up_wrap"
	) and pad_ok
	pad_ok = _check(
		index.handle_pad("ui_down") and index.focused_index() == 0,
		"pad.row_down_wrap"
	) and pad_ok
	pad_ok = _check(
		index.handle_pad("ui_left") and index.focused_action() == "export"
			and index.has_action_focus() and not index.has_row_focus(),
		"pad.first_row_left_export"
	) and pad_ok
	pad_ok = _check(
		index.handle_pad("ui_up") and index.has_row_focus()
			and index.focused_index() == 3,
		"pad.action_up_last_row"
	) and pad_ok
	pad_ok = _check(
		index.handle_pad("ui_right") and index.focused_action() == "copy",
		"pad.last_row_right_copy"
	) and pad_ok
	pad_ok = _check(
		index.handle_pad("ui_down") and index.has_row_focus()
			and index.focused_index() == 0,
		"pad.action_down_first_row"
	) and pad_ok
	focus_ok = _check(
		index.focus_copy()
			and index.focused_action() == "copy"
			and index.has_action_focus()
			and index.has_control_focus()
			and not index.has_row_focus(),
		"focus.copy_state"
	) and focus_ok
	focus_ok = _check(index.action_focus_neighbors_ok(), "focus.action_neighbors") and focus_ok
	pad_ok = _check(
		index.handle_pad("ui_right") and index.focused_action() == "export"
			and index.handle_pad("ui_left") and index.focused_action() == "copy",
		"pad.action_left_right"
	) and pad_ok
	pad_ok = _check(
		index.handle_key(KEY_RIGHT) and index.focused_action() == "export"
			and index.handle_key(KEY_LEFT) and index.focused_action() == "copy",
		"key.action_left_right"
	) and pad_ok
	var copy_req: int = index.copy_requests()
	pad_ok = _check(
		index.handle_key(KEY_ENTER) and index.copy_requests() == copy_req + 1,
		"key.enter_copy"
	) and pad_ok
	copy_req = index.copy_requests()
	pad_ok = _check(
		index.handle_key(KEY_SPACE) and index.copy_requests() == copy_req + 1,
		"key.space_copy"
	) and pad_ok
	copy_req = index.copy_requests()
	pad_ok = _check(
		index.handle_key(KEY_A) and index.copy_requests() == copy_req + 1,
		"key.a_copy"
	) and pad_ok
	focus_ok = _check(
		index.focus_export() and index.focused_action() == "export",
		"focus.export"
	) and focus_ok
	var export_req: int = index.export_requests()
	pad_ok = _check(
		index.handle_pad("ui_accept") and index.export_requests() == export_req + 1,
		"pad.accept_export"
	) and pad_ok
	export_req = index.export_requests()
	pad_ok = _check(
		index.handle_key(KEY_ENTER) and index.export_requests() == export_req + 1,
		"key.enter_export"
	) and pad_ok
	copy_req = index.copy_requests()
	focus_ok = _check(
		index.handle_key(KEY_C, false, true)
			and index.copy_requests() == copy_req + 1,
		"key.ctrl_c_action_focus"
	) and focus_ok
	index.focus_first()
	copy_req = index.copy_requests()
	focus_ok = _check(
		index.has_row_focus()
			and index.handle_key(KEY_C, false, true)
			and index.copy_requests() == copy_req + 1,
		"key.ctrl_c_row_focus"
	) and focus_ok
	# Action focus survives refresh while populated, releases when empty.
	index.focus_copy()
	index.refresh(_full_entries())
	focus_ok = _check(
		index.has_action_focus() and index.focused_action() == "copy",
		"focus.action_survives_refresh"
	) and focus_ok
	index.refresh([])
	focus_ok = _check(
		not index.has_action_focus() and not index.focus_copy()
			and not index.actions_visible(),
		"focus.action_released_when_empty"
	) and focus_ok
	index.refresh(_full_entries())
	index.focus_section("gamma")
	index.refresh(_full_entries())
	focus_ok = _check(
		index.focused_id() == "gamma",
		"focus.row_restored_by_id"
	) and focus_ok

	# --- EN/DE/pseudo labels, headers, status and bounded a11y ----------------
	var en_snapshot: Dictionary = index.accessibility_snapshot()
	var en_copy_label := index.copy_button().text
	var en_export_label := index.export_button().text
	var en_columns: Array = index.export_columns()
	index.copy_index()
	var en_copy_status := index.status_text()
	index.export_index(target)
	var en_export_status := index.status_text()
	var en_text := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		en_text == text_before
			and en_text.begins_with("# Sections — 4 sections\n")
			and en_copy_status
				== "Clipboard unavailable; 4 section rows recorded."
			and en_export_status
				== "Exported 4 section rows to dashboard_index.tsv.",
		"i18n.en_baseline"
	) and i18n_ok
	i18n.set_locale("de")
	index.configure(i18n)
	index.refresh(_full_entries())
	index.copy_index()
	var de_copy_status := index.status_text()
	var de_copy_text: String = index.last_copied_text()
	index.export_index(target)
	var de_export_status := index.status_text()
	var de_text := FileAccess.get_file_as_string(target)
	var de_snapshot: Dictionary = index.accessibility_snapshot()
	i18n_ok = _check(
		index.copy_button().text == "Kopieren"
			and index.export_button().text == "TSV exportieren"
			and index.copy_button().text != en_copy_label
			and index.export_button().text != en_export_label,
		"i18n.de_labels"
	) and i18n_ok
	i18n_ok = _check(
		index.export_columns() != en_columns
			and index.export_columns()[1] == "Reihenfolge"
			and index.export_columns()[3] == "Bezeichnung"
			and index.export_columns()[4] == "Zustand"
			and index.export_columns()[5] == "Aktiviert"
			and index.export_columns()[6] == "Deaktivierungsgrund"
			and index.export_columns()[7] == "Fokussierbares Ziel"
			and index.export_columns()[8] == "Fehlend",
		"i18n.de_columns"
	) and i18n_ok
	i18n_ok = _check(
		de_text == de_copy_text
			and de_text.begins_with("# Bereiche — 4 Bereiche\n")
			and de_text.contains(
				"Index\tReihenfolge\tID\tBezeichnung\tZustand\tAktiviert\tDeaktivierungsgrund\tFokussierbares Ziel\tFehlend\n")
			and de_text.contains("\tBereit\tJa\t—\tVBoxContainer/AlphaPanel/AlphaRow\t")
			and de_text.contains("\tNicht verfügbar\tNein\tNot ready\t—\t")
			and de_text.contains("Bereich ist aktiviert.")
			and de_text.contains("Bereich ist deaktiviert.")
			and not de_text.contains("!base.ui."),
		"i18n.de_export_text"
	) and i18n_ok
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Bereichszeilen")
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
		if str(key).begins_with("base.ui.dashboard.index."):
			pseudo_table[key] = _pseudo_text(str(en_rows_table[key]))
	i18n.set_override_table(pseudo_table)
	index.configure(i18n)
	index.refresh(_full_entries())
	var pseudo_snapshot: Dictionary = index.accessibility_snapshot()
	var pseudo_live: Dictionary = pseudo_snapshot.get("live", {})
	index.copy_index()
	var pseudo_status := index.status_text()
	index.export_index(target)
	var pseudo_file := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		index.title_text().contains("«")
			and str(pseudo_snapshot.get("copy", "")).contains("«")
			and str(pseudo_snapshot.get("export", "")).contains("«")
			and index.copy_button().text.contains("«")
			and not index.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_STATUS_LIMIT
			and index.last_announcement().length() <= A11Y_NAME_LIMIT
			and index.live_region().text.length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("status_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_live.get("text", "")).length()
				<= A11Y_NAME_LIMIT
			and not pseudo_status.contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_file == index.export_text()
			and pseudo_file == index.last_copied_text(),
		"i18n.pseudo_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	index.configure(i18n)
	index.refresh(_full_entries())

	# --- real world wiring: full visible model, Ctrl+C, keys, pad, readonly ---
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	_blueprint_path = _ensure_blueprint(world)
	full_ok = _check(not _blueprint_path.is_empty(), "world.fixture_blueprint") and full_ok
	if not _blueprint_path.is_empty():
		var spot := _find_spot(world, FIXTURE_X, FIXTURE_Z)
		var placed: Dictionary = world.core.world_place_blueprint(
			SEED, _blueprint_path, spot.x, spot.y, 0
		)
		full_ok = _check(bool(placed.get("ok", false)), "world.fixture_placed") and full_ok
	world._update_dashboard()
	var world_index = world.dashboard_index
	full_ok = _check(world_index != null, "world.index_present") and full_ok
	if world_index != null:
		world_index.set_export_dir(base.path_join("world"))
		var save_path := base.path_join("world_save.json")
		var saved: Dictionary = world.core.world_save(save_path)
		var save_bytes := PackedByteArray()
		if bool(saved.get("ok", false)) and FileAccess.file_exists(save_path):
			save_bytes = FileAccess.get_file_as_bytes(save_path)
		var checksums_before := _checksums(world.core)
		var selected_before: int = world.selected_id
		var paused_before: bool = world.time_paused
		var rate_before: int = world.time_rate
		full_ok = _check(
			not save_bytes.is_empty()
				and world._toggle_dashboard(),
			"world.dashboard_open"
		) and full_ok
		await get_tree().process_frame
		full_ok = _check(
			world.dashboard_visible and world_index.is_visible_in_tree()
				and world_index.section_ids() == EXPECTED_ORDER
				and world_index.visible_count() == EXPECTED_ORDER.size()
				and world_index.actions_visible(),
			"world.full_sections"
		) and full_ok
		var world_rows: Array = world_index.export_rows()
		var world_full_ok := world_rows.size() == EXPECTED_ORDER.size()
		for position in world_rows.size():
			var cells: Array = world_rows[position]
			var section_id := str(cells[2]) if cells.size() > 2 else ""
			var entry: Dictionary = world_index.entry(section_id)
			world_full_ok = world_full_ok and cells.size() == 9 \
				and str(cells[0]) == str(position + 1) \
				and str(cells[1]) == str(position) \
				and section_id == str(EXPECTED_ORDER[position]) \
				and str(cells[3]) == str(entry.get("label", "")) \
				and str(cells[4]) == (
					"Ready" if bool(entry.get("enabled", false))
					else "Unavailable") \
				and str(cells[5]) == (
					"Yes" if bool(entry.get("enabled", false)) else "No")
			if bool(entry.get("enabled", false)):
				world_full_ok = world_full_ok and str(cells[6]) == "—" \
					and not str(cells[7]).is_empty() \
					and str(cells[7]) == world_index.target_for(section_id)
			else:
				world_full_ok = world_full_ok and str(cells[7]) == "—" \
					and not str(cells[6]).is_empty() \
					and str(cells[6]) == world_index.reason_for(section_id)
		full_ok = _check(
			world_full_ok
				and world_index.target_for("demand") != ""
				and world_index.target_for("policy") != ""
				and world_index.target_for("maintenance") == ""
				and world_index.reason_for("maintenance") != "",
			"world.full_rows_schema"
		) and full_ok
		# Existing world focus chain and row wrap are unchanged.
		world._unhandled_input(_key(KEY_HOME))
		pad_ok = _check(
			world_index.has_row_focus()
				and world_index.focused_id() == "demand",
			"world.home_focuses_first"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world_index.focused_id() == "construction_queue",
			"world.pad_up_wrap"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_down")
				and world_index.focused_id() == "demand",
			"world.pad_down_wrap"
		) and pad_ok
		world.demand_panel.focus_first()
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world_index.has_row_focus()
				and world_index.focused_index() == 0,
			"world.demand_up_reaches_index"
		) and pad_ok
		# World routing for Copy/Export actions.
		world_index.focus_copy()
		var world_copy_req: int = world_index.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_index.copy_requests() == world_copy_req + 1
				and world_index.last_copied_text() == world_index.export_text()
				and world_index.has_action_focus()
				and world_index.focused_action() == "copy",
			"world.ctrl_c_copy"
		) and pad_ok
		world_index.focus_export()
		var world_export_req: int = world_index.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world_index.export_requests() == world_export_req + 1
				and FileAccess.file_exists(
					ProjectSettings.globalize_path(
						base.path_join("world").path_join(
							"dashboard_index.tsv")))
				and not world.time_paused,
			"world.space_export_no_pause"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world_index.focused_action() == "copy",
			"world.pad_left_switches_to_copy"
		) and pad_ok
		world_export_req = world_index.export_requests()
		world_index.focus_export()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_index.export_requests() == world_export_req + 1,
			"world.pad_accept_export"
		) and pad_ok
		world_index.focus_copy()
		world_copy_req = world_index.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(
			world_index.copy_requests() == world_copy_req + 1,
			"world.a_copy"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world_index.has_row_focus()
				and world_index.focused_id() == "construction_queue",
			"world.action_up_last_row"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_right")
				and world_index.focused_action() == "copy",
			"world.last_row_right_copy"
		) and pad_ok
		# Esc closes from action focus and refuses direct copy/export.
		world._unhandled_input(_key(KEY_ESCAPE))
		pad_ok = _check(not world.dashboard_visible, "world.esc_close_action") and pad_ok
		var closed_world_copy: Dictionary = world_index.copy_index()
		var closed_world_export: Dictionary = world_index.export_index(
			base.path_join("world_closed.tsv"))
		pad_ok = _check(
			str(closed_world_copy.get("status", "")) == "closed"
				and str(closed_world_export.get("status", "")) == "closed"
				and not world_index.actions_visible()
				and not FileAccess.file_exists(base.path_join("world_closed.tsv")),
			"world.closed_refuses"
		) and pad_ok
		# Photo mode hides the index/actions and refuses copy/export.
		world._toggle_dashboard()
		await get_tree().process_frame
		world_index.focus_copy()
		var photo_ok: bool = world._toggle_photo_mode()
		var photo_copy: Dictionary = world_index.copy_index()
		pad_ok = _check(
			photo_ok and world.photo_mode != null
				and world.photo_mode.is_active()
				and not world_index.is_visible_in_tree()
				and not world_index.actions_visible()
				and str(photo_copy.get("status", "")) == "closed",
			"world.photo_refuses"
		) and pad_ok
		world._toggle_photo_mode()
		await get_tree().process_frame
		pad_ok = _check(
			world_index.is_visible_in_tree() and world_index.actions_visible(),
			"world.photo_restores_actions"
		) and pad_ok
		readonly_ok = _check(
			_checksums(world.core) == checksums_before
				and world.selected_id == selected_before
				and world.time_paused == paused_before
				and world.time_rate == rate_before
				and FileAccess.get_file_as_bytes(save_path) == save_bytes,
			"world.readonly_state"
		) and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)

	# Repeated copy/export remains deterministic and changes no model state
	# (only the live announcement/status presentation updates).
	index.refresh(_full_entries())
	var state_before_loop: Dictionary = index.state()
	var entries_before_loop := JSON.stringify(index.entries())
	var rows_after := JSON.stringify(index.export_rows())
	var text_after := index.export_text()
	for _step in 4:
		index.copy_index()
		index.export_index(target)
	var state_after_loop: Dictionary = index.state()
	readonly_ok = _check(
		int(state_after_loop.get("count", -1))
			== int(state_before_loop.get("count", -2))
			and state_after_loop.get("ids", [])
				== state_before_loop.get("ids", ["mismatch"])
			and str(state_after_loop.get("last_jump_id", "?"))
				== str(state_before_loop.get("last_jump_id", "!"))
			and int(state_after_loop.get("jump_count", -1))
				== int(state_before_loop.get("jump_count", -2))
			and int(state_after_loop.get("refusal_count", -1))
				== int(state_before_loop.get("refusal_count", -2))
			and JSON.stringify(index.entries()) == entries_before_loop
			and JSON.stringify(index.export_rows()) == rows_after
			and index.export_text() == text_after
			and FileAccess.get_file_as_string(target) == text_after
			and index.last_copy_result().get("rows", -1) == 4,
		"readonly.deterministic"
	) and readonly_ok

	index.queue_free()
	_remove_tree(base)

	var flags := {
		"copy": copy_ok,
		"export": export_ok,
		"full": full_ok,
		"escape": escape_ok,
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
			"DASHBOARD_INDEX_EXPORT status=ok checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["copy"]),
				_flag(flags["export"]),
				_flag(flags["full"]),
				_flag(flags["escape"]),
				_flag(flags["absent"]),
				_flag(flags["empty"]),
				_flag(flags["bounds"]),
				_flag(flags["focus"]),
				_flag(flags["pad"]),
				_flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		print("DASHBOARD_INDEX_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("DASHBOARD_INDEX_EXPORT_FAIL %s" % failure)
	print(
		"DASHBOARD_INDEX_EXPORT status=failed checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			_flag(flags["copy"]),
			_flag(flags["export"]),
			_flag(flags["full"]),
			_flag(flags["escape"]),
			_flag(flags["absent"]),
			_flag(flags["empty"]),
			_flag(flags["bounds"]),
			_flag(flags["focus"]),
			_flag(flags["pad"]),
			_flag(flags["i18n"]),
			_flag(flags["readonly"]),
		]
	)
	print("DASHBOARD_INDEX_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_sites().get("checksum", "")),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.road_checksum()),
		str(core.settlement_checksum()),
		str(core.terrain_delta_checksum()),
	]


func _ensure_blueprint(world) -> String:
	var dir := _smoke_dir().path_join("world_fixture")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not world.core.create_editor_volume(0, 0, 0):
		return ""
	if not world.core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = world.core.editor_save_blueprint(
		path, "local:acceptance_house", BUILDING_NAME
	)
	return path if bool(saved.get("ok", false)) else ""


func _find_spot(world, x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var spot := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var result: Dictionary = world.core.world_validate_placement(
					SEED, _blueprint_path, spot.x, spot.y, 0
				)
				if bool(result.get("ok", false)):
					return spot
	return Vector2(x, z)


func _smoke_dir() -> String:
	var root := OS.get_user_data_dir().path_join(
		"dashboard_index_export_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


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
