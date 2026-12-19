extends Control

## Headless contract for the F1 Monthly budget breakdown Copy and Export
## actions. Covers:
##   copy         - focusable Copy button, Ctrl+C, and API copy the full
##                  modeled breakdown (category, zone, contributor rows) as
##                  localized TSV with deterministic summary and headless
##                  clipboard fallback status/announcement
##   export       - focusable Export button and API write atomic deterministic
##                  `budget_breakdown.tsv` under an injected dir; overwrite,
##                  directory target, failure, no partials
##   rows         - every modeled category + zone row and all contributors
##                  export even while rows are collapsed; unavailable rows stay
##                  `—` with explicit reasons, never fabricated zero
##   empty        - closed/unavailable and open-but-empty models refuse Copy and
##                  Export without writing or clobbering files
##   bounds       - 1024-row / 1 MiB default bounds, oversize refusal, TSV
##                  quote/tab/newline escaping, trailing newline
##   focus/pad    - Copy/Export are focus stops with Enter/Space/A activation,
##                  Left/Right switching, Ctrl+C, existing row ring/expansion
##                  untouched, world dashboard keyboard/pad/photo/reduced motion
##   i18n         - EN/DE labels/headers/status differ with no raw keys; pseudo
##                  expanded labels/status/live stay bounded; RTL stays usable
##   readonly     - repeated copy/export/refresh never touch treasury, stores,
##                  saves, or bridge payload state
##
## Prints:
##   BUDGET_EXPORT status=ok checks=<n> copy=1 export=1 rows=1 contributors=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const BudgetBreakdown = preload("res://budget_breakdown.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const SEED := 2026
const EXPORT_DIR := "user://budget_export_smoke_exports"
const FAILURE_DIR := "user://budget_export_smoke_fail"
const A11Y_LIVE_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _expect(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var rows_ok := true
	var contributors_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	MenuSettings.apply_reduced_motion(true)
	var i18n = WorldI18n.new("en")
	var panel = BudgetBreakdown.new()
	panel.name = "BudgetExportPanel"
	panel.custom_minimum_size = Vector2(520.0, 900.0)
	panel.size = Vector2(520.0, 900.0)
	add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	panel.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(panel.export_path())

	# --- UI basics / defaults ------------------------------------------------
	var copy_btn: Button = panel.copy_button()
	var export_btn: Button = panel.export_button()
	focus_ok = _expect(
		copy_btn != null and copy_btn.focus_mode == Control.FOCUS_ALL
			and not copy_btn.disabled and copy_btn.text == "Copy",
		"ui.copy_button"
	) and focus_ok
	focus_ok = _expect(
		export_btn != null and export_btn.focus_mode == Control.FOCUS_ALL
			and not export_btn.disabled and export_btn.text == "Export TSV",
		"ui.export_button"
	) and focus_ok
	focus_ok = _expect(panel.action_focus_neighbors_ok(), "ui.action_neighbors") and focus_ok
	export_ok = _expect(panel.export_filename() == "budget_breakdown.tsv", "path.filename") and export_ok
	export_ok = _expect(
		panel.export_path() == EXPORT_DIR.path_join("budget_breakdown.tsv"),
		"path.isolated"
	) and export_ok
	export_ok = _expect(export_abs.is_absolute_path(), "path.isolated_abs") and export_ok
	export_ok = _expect(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.defaults"
	) and export_ok

	# --- unavailable / empty refusals before any model -----------------------
	var bare = BudgetBreakdown.new()
	bare.configure(i18n)
	bare.set_export_dir(EXPORT_DIR)
	var bare_copy: Dictionary = bare.copy_budget()
	empty_ok = _expect(
		not bool(bare_copy.get("ok", true))
			and str(bare_copy.get("status", "")) == "unavailable"
			and int(bare_copy.get("rows", -1)) == 0
			and str(bare_copy.get("text", "x")).is_empty()
			and str(bare_copy.get("reason", "")) == "closed",
		"empty.bare_copy"
	) and empty_ok
	empty_ok = _expect(
		bare.status_text() == "Budget unavailable; nothing to copy.",
		"empty.bare_copy_status"
	) and empty_ok
	empty_ok = _expect(bare.last_announcement_kind() == "copy", "empty.bare_copy_announce") and empty_ok
	var bare_export: Dictionary = bare.export_budget()
	empty_ok = _expect(
		not bool(bare_export.get("ok", true))
			and str(bare_export.get("status", "")) == "unavailable"
			and not bool(bare_export.get("written", true))
			and str(bare_export.get("path", "x")).is_empty()
			and str(bare_export.get("error", "")) == "closed",
		"empty.bare_export"
	) and empty_ok
	empty_ok = _expect(
		bare.status_text() == "Budget unavailable; nothing to export.",
		"empty.bare_export_status"
	) and empty_ok
	empty_ok = _expect(
		not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(EXPORT_DIR)),
		"empty.no_export_dir"
	) and empty_ok
	bare.free()

	# --- full modeled fixture (zones absent) ---------------------------------
	var fixture := _fixture()
	var state_before := JSON.stringify(panel.refresh(fixture))
	rows_ok = _expect(panel.rows().size() == 13, "rows.category_count") and rows_ok
	var rows: Array = panel.export_rows()
	rows_ok = _expect(rows.size() == 19, "rows.export_count") and rows_ok
	contributors_ok = _expect(panel.contributor_row_count() == 6, "contributors.count") and contributors_ok
	# Unavailable rows keep the explicit dash + reason, never a fabricated 0.
	rows_ok = _expect(
		_row_for(rows, "refunds").get("amount", "") == "—"
			and _row_for(rows, "refunds").get("state", "") == "Unavailable"
			and _row_for(rows, "refunds").get("reason", "") == "no monthly ledger window",
		"rows.refunds_unavailable"
	) and rows_ok
	rows_ok = _expect(
		_row_for(rows, "construction").get("amount", "") == "—"
			and _row_for(rows, "construction").get("reason", "") == "no monthly ledger window",
		"rows.construction_unavailable"
	) and rows_ok
	rows_ok = _expect(
		_row_for(rows, "zone_residential").get("amount", "") == "—"
			and _row_for(rows, "zone_residential").get("reason", "") == "no painted zone mix",
		"rows.zone_unavailable"
	) and rows_ok
	rows_ok = _expect(
		_row_for(rows, "wages").get("amount", "") == "-6,000"
			and _row_for(rows, "resident_tax").get("amount", "") == "+4,800",
		"rows.signed_amounts"
	) and rows_ok
	var no_zero_unavailable := true
	for row in rows:
		var cells: Array = row
		if str(cells[4]) == "Unavailable" and str(cells[3]) == "0":
			no_zero_unavailable = false
	rows_ok = _expect(no_zero_unavailable, "rows.no_fabricated_zero") and rows_ok

	var export_text: String = panel.export_text()
	var summary_head := (
		"# Budget breakdown — This month · day 11 of 30\n"
		+ "# Total: -930\n"
		+ "# Income: +6,300 · Expenses: -7,230\n"
		+ "# Income categories: Resident tax · Business tax · Settlement tax · Refunds\n"
		+ "# Expense categories: Wages · Building upkeep · Utility upkeep · Service funding · Loan service · Construction\n"
		+ "# Unavailable: Refunds — no monthly ledger window · Residential zone — no painted zone mix · Commercial zone — no painted zone mix · Industrial zone — no painted zone mix · Construction — no monthly ledger window\n"
		+ "Section\tKey\tKind\tAmount\tState\tReason\tContributor ID\tContributor\n"
	)
	rows_ok = _expect(export_text.begins_with(summary_head), "rows.summary_header") and rows_ok
	rows_ok = _expect(
		export_text.ends_with("\n") and not export_text.contains("\r")
			and export_text.count("\n") == 6 + 1 + 19,
		"rows.lines"
	) and rows_ok
	rows_ok = _expect(
		export_text.contains("Contributor\tutility_upkeep\tExpense\t-30\tAvailable\t\t7\tPower\n")
			and export_text.contains("Contributor\tutility_upkeep\tExpense\t-60\tAvailable\t\t3\tWater\n")
			and export_text.contains("Contributor\tloan_service\tExpense\t-400\tAvailable\t\t1\tLoan\n"),
		"contributors.rows"
	) and rows_ok
	rows_ok = _expect(
		export_text.contains("Category\twages\tExpense\t-6,000\tAvailable\t\t\tWages\n"),
		"rows.wages_line"
	) and rows_ok

	# Expanded state does not change the exported report: contributions are
	# always present in the model even while rows stay collapsed.
	panel.toggle("utility_upkeep")
	var expanded_text: String = panel.export_text()
	rows_ok = _expect(
		expanded_text == export_text and panel.contributor_texts("utility_upkeep").size() == 2,
		"contributors.expanded_same"
	) and rows_ok
	panel.toggle("utility_upkeep")

	# --- copy: headless fallback records full TSV + bounded announcements ----
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_budget()
	copy_ok = _expect(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _expect(bool(copy_result.get("ok", false)), "copy.ok") and copy_ok
	copy_ok = _expect(
		str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless",
		"copy.headless_fallback"
	) and copy_ok
	copy_ok = _expect(
		int(copy_result.get("rows", -1)) == 19
			and int(copy_result.get("contributors", -1)) == 6
			and not bool(copy_result.get("filtered", true)),
		"copy.counts"
	) and copy_ok
	copy_ok = _expect(
		str(copy_result.get("text", "")) == export_text
			and panel.last_copied_text() == export_text
			and panel.status_text() == "Clipboard unavailable; 19 budget rows recorded."
			and panel.status_visible(),
		"copy.text_status"
	) and copy_ok
	copy_ok = _expect(
		panel.last_announcement_kind() == "copy"
			and panel.announce_count() == 1
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and panel.live_label().accessibility_live == 1
			and panel.live_label().text.length() <= A11Y_LIVE_LIMIT,
		"copy.announce"
	) and copy_ok
	# Copy is read-only over the model text/state and does not create files.
	copy_ok = _expect(
		JSON.stringify(panel.refresh(fixture)) == state_before
			and not FileAccess.file_exists(export_abs),
		"copy.readonly_no_file"
	) and copy_ok

	# --- export: atomic write, deterministic overwrite, directory target -----
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_budget()
	export_ok = _expect(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _expect(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 19
			and int(exported.get("contributors", -1)) == 6
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == export_text.to_utf8_buffer().size(),
		"export.result"
	) and export_ok
	export_ok = _expect(
		FileAccess.file_exists(export_abs)
			and FileAccess.get_file_as_string(export_abs) == export_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.file"
	) and export_ok
	export_ok = _expect(
		panel.status_text() == "Exported 19 budget rows to budget_breakdown.tsv."
			and panel.last_announcement_kind() == "export"
			and panel.last_exported_text() == export_text
			and panel.last_export_path() == export_abs
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT,
		"export.status"
	) and export_ok
	# Overwrite a sentinel with the deterministic export; no `.tmp` survives.
	_write_text(export_abs, "OLD CONTENT\n")
	var overwritten: Dictionary = panel.export_budget()
	export_ok = _expect(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == export_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target: Dictionary = panel.export_budget(EXPORT_DIR + "/")
	export_ok = _expect(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("budget_breakdown.tsv")
			and FileAccess.get_file_as_string(export_abs) == export_text,
		"export.dir_target"
	) and export_ok

	# --- zones split adds optional rows/header without changing total --------
	var zone_panel = BudgetBreakdown.new()
	zone_panel.configure(i18n)
	zone_panel.set_export_dir(EXPORT_DIR)
	add_child(zone_panel)
	await get_tree().process_frame
	zone_panel.refresh(_zone_fixture())
	var zone_text: String = zone_panel.export_text()
	rows_ok = _expect(
		zone_text.contains("# Zones: Residential zone +4,800 · Commercial zone +800 · Industrial zone +400\n")
			and zone_text.contains("Zone\tzone_commercial\tZone\t+800\tAvailable\t\t\tCommercial zone\n")
			and zone_text.contains("# Total: -930\n")
			and not zone_text.contains("Residential zone — no painted zone mix"),
		"rows.zones_split"
	) and rows_ok
	rows_ok = _expect(
		zone_panel.copy_budget().get("text", "") == zone_text,
		"rows.zones_copy_matches"
	) and rows_ok

	# --- TSV escaping: quotes, tabs, newlines ---------------------------------
	var escaped: String = panel.tsv_escape("Quote \"q\"\ttab\nline")
	rows_ok = _expect(
		escaped == "\"Quote \"\"q\"\"\ttab\nline\"",
		"rows.tsv_escape"
	) and rows_ok
	var table: String = panel.format_tsv(["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z"]])
	rows_ok = _expect(
		table == "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"rows.tsv_table_escape"
	) and rows_ok
	var special_fixture := _fixture()
	var special_line: Dictionary = (special_fixture["lines"] as Array)[7]
	special_line["contributors"] = [{
		"id": 9,
		"label": "quote \"q\"\ttab",
		"amount": 120.0,
	}]
	zone_panel.refresh(special_fixture)
	var special_text: String = zone_panel.export_text()
	var expected_special_label := zone_panel.tsv_escape(
		zone_panel._contributor_name("quote \"q\"\ttab"))
	rows_ok = _expect(
		expected_special_label.contains("\"\"")
			and expected_special_label.contains("\t")
			and special_text.contains("\t9\t%s\n" % expected_special_label),
		"rows.export_escape"
	) and rows_ok
	zone_panel.queue_free()
	await get_tree().process_frame

	# --- empty/open-empty refusals never clobber the existing export ---------
	panel.refresh(fixture)
	panel.export_budget()
	panel.refresh({"ok": true, "open": false})
	var closed_copy: Dictionary = panel.copy_budget()
	empty_ok = _expect(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "unavailable"
			and str(closed_copy.get("text", "x")).is_empty()
			and panel.status_text() == "Budget unavailable; nothing to copy.",
		"empty.closed_copy"
	) and empty_ok
	var closed_export: Dictionary = panel.export_budget()
	empty_ok = _expect(
		not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "unavailable"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text() == "Budget unavailable; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == export_text,
		"empty.closed_export"
	) and empty_ok
	panel.refresh({"ok": true, "open": true, "lines": []})
	var empty_copy: Dictionary = panel.copy_budget()
	empty_ok = _expect(
		not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and panel.status_text() == "No budget rows to copy.",
		"empty.open_copy"
	) and empty_ok
	var empty_export: Dictionary = panel.export_budget()
	empty_ok = _expect(
		not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and panel.status_text() == "No budget rows to export."
			and FileAccess.get_file_as_string(export_abs) == export_text,
		"empty.open_export"
	) and empty_ok

	# --- bounds + failure refusal --------------------------------------------
	panel.refresh(fixture)
	panel.set_export_bounds(5, 0)
	var row_bounded: Dictionary = panel.export_budget()
	bounds_ok = _expect(
		not bool(row_bounded.get("ok", true))
			and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and not bool(row_bounded.get("written", true))
			and panel.status_text() == "Budget breakdown too large to export."
			and FileAccess.get_file_as_string(export_abs) == export_text,
		"bounds.rows"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_budget()
	bounds_ok = _expect(
		not bool(byte_bounded.get("ok", true))
			and str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == export_text,
		"bounds.bytes"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _expect(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore"
	) and bounds_ok
	var failure_abs := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(failure_abs)
	var blocker := failure_abs.path_join("blocker")
	_write_text(blocker, "x")
	var failure_target := blocker.path_join("budget_breakdown.tsv")
	var failed: Dictionary = panel.export_budget(failure_target)
	bounds_ok = _expect(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= A11Y_LIVE_LIMIT
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp"),
		"bounds.failure"
	) and bounds_ok

	# --- focus / keyboard / pad ----------------------------------------------
	var children_before := panel.get_child_count()
	panel.refresh(fixture)
	for row in panel.rows():
		row.release_focus()
	panel.copy_button().release_focus()
	panel.export_button().release_focus()
	focus_ok = _expect(panel.focus_copy(), "focus.copy") and focus_ok
	focus_ok = _expect(
		panel.focused_action() == "copy"
			and panel.has_action_focus() and panel.has_control_focus()
			and not panel.has_row_focus() and panel.focused_index() == -1,
		"focus.copy_state"
	) and focus_ok
	pad_ok = _expect(
		panel.handle_pad("ui_right") and panel.focused_action() == "export",
		"pad.action_right"
	) and pad_ok
	pad_ok = _expect(
		panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.action_left"
	) and pad_ok
	var copy_req: int = panel.copy_requests()
	pad_ok = _expect(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"focus.enter_copies"
	) and pad_ok
	pad_ok = _expect(panel.focus_export(), "focus.export") and pad_ok
	var export_req: int = panel.export_requests()
	pad_ok = _expect(
		panel.handle_key(KEY_SPACE) and panel.export_requests() == export_req + 1,
		"focus.space_exports"
	) and pad_ok
	export_req = panel.export_requests()
	pad_ok = _expect(
		panel.handle_key(KEY_A) and panel.export_requests() == export_req + 1,
		"focus.a_exports"
	) and pad_ok
	export_req = panel.export_requests()
	pad_ok = _expect(
		panel.handle_pad("ui_accept") and panel.export_requests() == export_req + 1,
		"pad.action_accept"
	) and pad_ok
	panel.focus_copy()
	copy_req = panel.copy_requests()
	focus_ok = _expect(
		panel.handle_key(KEY_C, false, true) and panel.copy_requests() == copy_req + 1,
		"focus.ctrl_c_copy"
	) and focus_ok
	pad_ok = _expect(not panel.handle_pad("ui_cancel"), "pad.action_cancel_pass") and pad_ok
	# Row ring + expansion behavior stays exactly as before.
	focus_ok = _expect(panel.focus_first() and panel.focused_index() == 0, "focus.row_first") and focus_ok
	pad_ok = _expect(
		panel.handle_pad("ui_down") and panel.focused_index() == 1,
		"pad.row_down"
	) and pad_ok
	pad_ok = _expect(
		panel.handle_pad("ui_up") and panel.focused_index() == 0,
		"pad.row_up"
	) and pad_ok
	pad_ok = _expect(
		panel.handle_pad("ui_up") and panel.focused_index() == panel.rows().size() - 1,
		"pad.row_up_wrap"
	) and pad_ok
	pad_ok = _expect(
		panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"pad.row_down_wrap"
	) and pad_ok
	pad_ok = _expect(
		not panel.handle_pad("ui_left") and not panel.handle_pad("ui_right")
			and not panel.is_expanded("resident_tax"),
		"pad.row_left_right_unaffected"
	) and pad_ok
	pad_ok = _expect(
		panel.handle_pad("ui_accept") and panel.is_expanded("resident_tax")
			and panel.handle_pad("ui_accept") and not panel.is_expanded("resident_tax"),
		"pad.row_accept_expand"
	) and pad_ok
	copy_req = panel.copy_requests()
	focus_ok = _expect(
		panel.handle_key(KEY_C, false, true) and panel.copy_requests() == copy_req + 1,
		"focus.row_ctrl_c_copy"
	) and focus_ok
	focus_ok = _expect(
		panel.focus_style_present() and panel.focus_neighbors_ok(),
		"focus.row_ring"
	) and focus_ok
	for _index in 20:
		panel.refresh(fixture)
	focus_ok = _expect(
		panel.get_child_count() == children_before,
		"focus.no_new_nodes"
	) and focus_ok

	# --- RTL keeps the action bar bounded and operable ------------------------
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await get_tree().process_frame
	var panel_rect := panel.get_global_rect()
	var copy_rect := copy_btn.get_global_rect()
	var export_rect := export_btn.get_global_rect()
	var rtl_ok: bool = (
		panel.layout_direction == Control.LAYOUT_DIRECTION_RTL
			and copy_rect.size.x > 0.0 and export_rect.size.x > 0.0
			and copy_rect.position.x >= panel_rect.position.x - 1.0
			and copy_rect.end.x <= panel_rect.end.x + 1.0
			and export_rect.position.x >= panel_rect.position.x - 1.0
			and export_rect.end.x <= panel_rect.end.x + 1.0
	)
	var rtl_copy: Dictionary = panel.copy_budget()
	var rtl_export: Dictionary = panel.export_budget()
	focus_ok = _expect(
		rtl_ok and bool(rtl_copy.get("ok", false)) and bool(rtl_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == str(rtl_copy.get("text", "")),
		"focus.rtl_actions"
	) and focus_ok
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	focus_ok = _expect(
		not UiMotion.is_active(panel) and is_equal_approx(panel.modulate.a, 1.0),
		"focus.reduced_motion"
	) and focus_ok

	# --- EN / DE / pseudo -----------------------------------------------------
	panel.configure(i18n)
	panel.refresh(fixture)
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_budget()
	var en_copy_status: String = panel.status_text()
	var en_export: Dictionary = panel.export_budget()
	var en_export_status: String = panel.status_text()
	var en_text: String = str(en_export.get("text", ""))
	i18n_ok = _expect(
		bool(en_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == en_text
			and en_text.begins_with("# Budget breakdown — This month · day 11 of 30\n"),
		"i18n.en_export"
	) and i18n_ok

	_check_expect_locale(i18n, "de", panel, fixture)
	var de_copy: Dictionary = panel.copy_budget()
	var de_copy_status: String = panel.status_text()
	var de_export: Dictionary = panel.export_budget()
	var de_export_status: String = panel.status_text()
	var de_text: String = FileAccess.get_file_as_string(export_abs)
	i18n_ok = _expect(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.copy_button().text != str(en_snapshot.get("copy", "")),
		"i18n.de_labels"
	) and i18n_ok
	i18n_ok = _expect(
		bool(de_copy.get("ok", false)) and bool(de_export.get("ok", false))
			and de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Budgetzeilen")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and de_text == str(de_copy.get("text", ""))
			and de_text.begins_with("# Budgetaufschlüsselung — Dieser Monat · Tag 11 von 30\n")
			and de_text.contains("Abschnitt\tSchlüssel\tArt\tBetrag\tStatus\tGrund\tBeitrag-ID\tBeitrag\n")
			and not de_text.contains("!base.ui."),
		"i18n.de_export"
	) and i18n_ok
	i18n_ok = _expect(
		panel.accessibility_snapshot().get("copy_desc", "") != str(en_snapshot.get("copy_desc", ""))
			and panel.accessibility_snapshot().get("export_desc", "") != str(en_snapshot.get("export_desc", ""))
			and not panel.status_text().contains("!base.ui."),
		"i18n.de_a11y"
	) and i18n_ok

	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.budget"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(fixture)
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_copy: Dictionary = panel.copy_budget()
	var pseudo_status: String = panel.status_text()
	var pseudo_export: Dictionary = panel.export_budget()
	var pseudo_file: String = FileAccess.get_file_as_string(export_abs)
	i18n_ok = _expect(
		str(pseudo_snapshot.get("copy", "")).contains("«")
			and str(pseudo_snapshot.get("export", "")).contains("«")
			and panel.copy_button().text.contains("«")
			and not panel.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _expect(
		pseudo_status.length() <= A11Y_LIVE_LIMIT
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and panel.live_label().text.length() <= A11Y_LIVE_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= 120
			and str(pseudo_snapshot.get("copy_desc", "")).length() <= 240
			and str(pseudo_snapshot.get("export", "")).length() <= 120
			and str(pseudo_snapshot.get("export_desc", "")).length() <= 240
			and not panel.status_text().contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _expect(
		bool(pseudo_copy.get("ok", false)) and bool(pseudo_export.get("ok", false))
			and pseudo_file == str(pseudo_copy.get("text", ""))
			and pseudo_file == panel.export_text(),
		"i18n.pseudo_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(fixture)
	panel.copy_budget()
	panel.export_budget()

	# --- real F1 dashboard wiring: pad, keyboard, photo, readonly ------------
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var road_added: Dictionary = world._add_road(180, 125, 200, 125)
	pad_ok = _expect(bool(road_added.get("ok", false)), "world.road_fixture") and pad_ok
	var save_base := ProjectSettings.globalize_path(EXPORT_DIR).path_join("save")
	DirAccess.make_dir_recursive_absolute(save_base)
	var before_checks := _checksums(world)
	var before_save := save_base.path_join("before.json")
	var saved_before: Dictionary = world.core.world_save(before_save)
	pad_ok = _expect(bool(saved_before.get("ok", false)), "world.save_before") and pad_ok
	var before_bytes := FileAccess.get_file_as_string(before_save)
	pad_ok = _expect(
		world.budget_panel != null and world.budget_panel == world.budget_panel,
		"world.budget_panel"
	) and pad_ok
	if world.budget_panel != null:
		world.budget_panel.set_export_dir(EXPORT_DIR)
		if not world.dashboard_visible:
			world._toggle_dashboard()
		await get_tree().process_frame
		pad_ok = _expect(world.dashboard_visible, "world.dashboard_open") and pad_ok
		world.budget_panel.refresh(fixture)
		pad_ok = _expect(world.budget_panel.focus_first(), "world.focus_row") and pad_ok
		var world_copy_req: int = world.budget_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _expect(
			world.budget_panel.copy_requests() == world_copy_req + 1
				and world.budget_panel.last_copied_text().contains("Contributor\tutility_upkeep"),
			"world.ctrl_c_copy"
		) and pad_ok
		pad_ok = _expect(world.budget_panel.focus_copy(), "world.focus_copy") and pad_ok
		world_copy_req = world.budget_panel.copy_requests()
		world._unhandled_input(_key(KEY_ENTER))
		pad_ok = _expect(
			world.budget_panel.copy_requests() == world_copy_req + 1,
			"world.enter_copy"
		) and pad_ok
		pad_ok = _expect(world.budget_panel.focus_export(), "world.focus_export") and pad_ok
		var world_export_req: int = world.budget_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _expect(
			world.budget_panel.export_requests() == world_export_req + 1,
			"world.space_export"
		) and pad_ok
		pad_ok = _expect(
			world._dispatch_gamepad("ui_left")
				and world.budget_panel.focused_action() == "copy",
			"world.pad_action_switch"
		) and pad_ok
		world_export_req = world.budget_panel.export_requests()
		world.budget_panel.focus_export()
		pad_ok = _expect(
			world._dispatch_gamepad("ui_accept")
				and world.budget_panel.export_requests() == world_export_req + 1,
			"world.pad_action_accept"
		) and pad_ok
		pad_ok = _expect(world.budget_panel.focus_copy(), "world.focus_copy_again") and pad_ok
		world_copy_req = world.budget_panel.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _expect(
			world.budget_panel.copy_requests() == world_copy_req + 1,
			"world.a_copy"
		) and pad_ok
		pad_ok = _expect(
			world._dispatch_gamepad("ui_up")
				and world.budget_panel.has_row_focus()
				and world.budget_panel.focused_index() == world.budget_panel.rows().size() - 1,
			"world.action_up_to_row"
		) and pad_ok
		# Existing row pad chain still reaches the next section in one step.
		pad_ok = _expect(world.budget_panel.focus_last(), "world.focus_last_row") and pad_ok
		world._dispatch_gamepad("ui_down")
		pad_ok = _expect(
			world.happiness_panel != null and world.happiness_panel.focused_index() == 0,
			"world.row_down_to_happiness"
		) and pad_ok
		world._dispatch_gamepad("ui_up")
		pad_ok = _expect(
			world.budget_panel.has_row_focus()
				and world.budget_panel.focused_index() == world.budget_panel.rows().size() - 1,
			"world.happiness_up_to_budget"
		) and pad_ok
		# Row expansion via focused row pad still works after Copy/Export.
		pad_ok = _expect(
			world._dispatch_gamepad("ui_accept")
				and world.budget_panel.is_expanded("zone_industrial"),
			"world.row_accept_expand"
		) and pad_ok
		world._dispatch_gamepad("ui_accept")
		world._dispatch_gamepad("ui_cancel")
		pad_ok = _expect(not world.dashboard_visible, "world.pad_cancel_closes") and pad_ok
		world._toggle_dashboard()
		await get_tree().process_frame
		pad_ok = _expect(world.dashboard_visible, "world.reopen") and pad_ok
		pad_ok = _expect(world._toggle_photo_mode(), "world.photo_enter") and pad_ok
		pad_ok = _expect(
			not world.budget_panel.is_visible_in_tree(),
			"world.photo_hides_budget"
		) and pad_ok
		pad_ok = _expect(world._toggle_photo_mode(), "world.photo_exit") and pad_ok
		pad_ok = _expect(
			world.budget_panel.is_visible_in_tree(),
			"world.photo_restores_budget"
		) and pad_ok
		pad_ok = _expect(not UiMotion.is_active(world.budget_panel), "world.reduced_motion") and pad_ok
	var after_checks := _checksums(world)
	var after_save := save_base.path_join("after.json")
	var saved_after: Dictionary = world.core.world_save(after_save)
	readonly_ok = _expect(
		before_checks == after_checks
			and bool(saved_after.get("ok", false))
			and before_bytes == FileAccess.get_file_as_string(after_save),
		"readonly.world_unchanged"
	) and readonly_ok
	# Panel-only copy/export repeat leaves the model/export bytes deterministic.
	panel.refresh(fixture)
	var snap_before := JSON.stringify(panel.export_rows())
	for _index in 5:
		panel.copy_budget()
		panel.export_budget()
	readonly_ok = _expect(
		JSON.stringify(panel.export_rows()) == snap_before
			and FileAccess.get_file_as_string(export_abs) == panel.export_text(),
		"readonly.deterministic"
	) and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	panel.queue_free()
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)

	var flags := {
		"copy": copy_ok,
		"export": export_ok,
		"rows": rows_ok,
		"contributors": contributors_ok,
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
			"BUDGET_EXPORT status=ok checks=%d copy=%d export=%d rows=%d contributors=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["copy"]),
				_flag(flags["export"]),
				_flag(flags["rows"]),
				_flag(flags["contributors"]),
				_flag(flags["empty"]),
				_flag(flags["bounds"]),
				_flag(flags["focus"]),
				_flag(flags["pad"]),
				_flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("BUDGET_EXPORT_FAIL %s" % failure)
		print(
			"BUDGET_EXPORT status=failed checks=%d copy=%d export=%d rows=%d contributors=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["copy"]),
				_flag(flags["export"]),
				_flag(flags["rows"]),
				_flag(flags["contributors"]),
				_flag(flags["empty"]),
				_flag(flags["bounds"]),
				_flag(flags["focus"]),
				_flag(flags["pad"]),
				_flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		get_tree().quit(1)


func _check_expect_locale(i18n, locale: String, panel, fixture: Dictionary) -> void:
	if not _expect(i18n.set_locale(locale) == locale, "i18n.%s_set" % locale):
		return
	panel.configure(i18n)
	panel.refresh(fixture)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _row_for(rows: Array, key: String) -> Dictionary:
	for row in rows:
		var cells: Array = row
		if cells.size() > 1 and str(cells[1]) == key and str(cells[0]) != "Contributor":
			return {
				"section": str(cells[0]),
				"key": str(cells[1]),
				"kind": str(cells[2]),
				"amount": str(cells[3]),
				"state": str(cells[4]),
				"reason": str(cells[5]),
				"id": str(cells[6]),
				"label": str(cells[7]),
			}
	return {}


func _fixture() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"complete": false,
		"period": {"month_days": 30, "day_of_month": 11, "days_elapsed": 10.5},
		"lines": [
			{"category": "resident_tax", "kind": "income", "available": true, "amount": 4800.0, "contributors": []},
			{"category": "business_tax", "kind": "income", "available": true, "amount": 1200.0, "contributors": []},
			{"category": "settlement_tax", "kind": "income", "available": true, "amount": 300.0, "contributors": []},
			{"category": "refunds", "kind": "income", "available": false, "contributors": []},
			{"category": "wages", "kind": "expense", "available": true, "amount": 6000.0, "contributors": []},
			{"category": "building_upkeep", "kind": "expense", "available": true, "amount": 500.0, "contributors": []},
			{
				"category": "utility_upkeep",
				"kind": "expense",
				"available": true,
				"amount": 90.0,
				"contributors": [
					{"id": 7, "label": "power", "amount": 30.0},
					{"id": 3, "label": "water", "amount": 60.0},
				],
			},
			{
				"category": "service_funding",
				"kind": "expense",
				"available": true,
				"amount": 240.0,
				"contributors": [
					{"id": 9, "label": "school", "amount": 120.0},
					{"id": 10, "label": "fire", "amount": 60.0},
					{"id": 11, "label": "clinic", "amount": 60.0},
				],
			},
			{
				"category": "loan_service",
				"kind": "expense",
				"available": true,
				"amount": 400.0,
				"contributors": [{"id": 1, "label": "loan", "amount": 400.0}],
			},
			{"category": "construction", "kind": "expense", "available": false, "contributors": []},
		],
		"income_total": 6300.0,
		"expense_total": 7230.0,
		"total": -930.0,
	}


func _zone_fixture() -> Dictionary:
	var data := _fixture()
	data["zones_available"] = true
	data["zone_residential"] = 4800.0
	data["zone_commercial"] = 800.0
	data["zone_industrial"] = 400.0
	return data


func _key(code: Key, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _checksums(world) -> Dictionary:
	var population: Dictionary = world.core.population_state()
	var economy: Dictionary = world.core.economy_state()
	var construction: Dictionary = world.core.construction_sites()
	var health: Dictionary = world.core.health_state()
	var crime: Dictionary = world.core.crime_state()
	var land: Dictionary = world.core.land_value_state()
	return {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(world.core.utilities_checksum()),
		"services": str(world.core.services_checksum()),
		"health": str(health.get("checksum", "")),
		"crime": str(crime.get("checksum", "")),
		"land": str(land.get("checksum", "")),
	}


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
