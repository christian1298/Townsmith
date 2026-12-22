extends Control

## Headless contract for the advisor history panel's Copy / Export TSV
## actions (docs/57 §5.14, docs/102).
##
## Drives the real `advisor_panel.gd` history block and the
## `advisor_history.gd` export model:
##   copy    - injectable clipboard seam records the exact TSV; the headless
##             and seam-refused paths report an honest unavailable status
##   export  - atomic `advisor_history.tsv` write under an injected directory,
##             deterministic overwrite, directory target, IO refusal
##   full    - every modeled entry in displayed newest-first order, including
##             rows outside the four-row visible slice, independent of focus
##   escape  - tabs, newlines, quotes, and backslashes round-trip through TSV
##   absent  - malformed/missing key, code, severity, title, detail, day, time,
##             and action render `—` with a localized Missing reason
##   empty   - an empty history refuses Copy/Export and creates no file
##   bounds  - 1,024-row / 1 MiB caps, tightened through the test hook, refuse
##             with honest `rows_cap` / `bytes_cap` reasons
##   focus   - Copy/Export join the history block's focus ring
##   pad     - D-pad moves/switches the ring and A/Enter/Space/click activate
##   i18n    - EN/DE headers and status differ with no raw keys; the pseudo
##             expansion stays within the 120-character a11y bound
##   readonly- copy/export never mutate the entries, panel state, or profile
##             history file
##
## Prints:
##   ADVISOR_HISTORY_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const WorldI18n = preload("res://world_i18n.gd")
const AdvisorPanel = preload("res://advisor_panel.gd")
const AdvisorHistory = preload("res://advisor_history.gd")
const MenuSettings = preload("res://menu_settings.gd")

const A11Y_LIMIT := 120
const COL_INDEX := 0
const COL_KEY := 1
const COL_CODE := 2
const COL_SEVERITY := 3
const COL_TITLE := 4
const COL_DETAIL := 5
const COL_DAY := 6
const COL_TIME := 7
const COL_ACTION := 8
const COL_ACKNOWLEDGED := 9
const COL_MUTED := 10
const COL_DISMISSED := 11
const COL_MISSING := 12
const COL_COUNT := 13

var _checks := 0
var _failures: PackedStringArray = []
var _panel
var _i18n
var _base := ""
var _clipboard_text := ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _pseudo_length(text: String) -> int:
	var length := text.length()
	return maxi(length + 2, int(ceil(float(length) * 1.3)))


func _msg(code: String, severity: String) -> Dictionary:
	return {
		"code": code,
		"severity": severity,
		"title": code,
		"detail": "detail " + code,
		"params": {},
	}


func _remove_tree(path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		if FileAccess.file_exists(abs_path):
			DirAccess.remove_absolute(abs_path)
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		for file_name in dir.get_files():
			DirAccess.remove_absolute(abs_path.path_join(file_name))
		for child in dir.get_directories():
			_remove_tree(abs_path.path_join(child))
	DirAccess.remove_absolute(abs_path)


func _accept_clipboard(text: String) -> bool:
	_clipboard_text = text
	return true


func _refuse_clipboard(_text: String) -> bool:
	return false


func _tween_count() -> int:
	return get_tree().get_processed_tweens().size()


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

	MenuSettings.apply_reduced_motion(true)
	_i18n = WorldI18n.new("en")
	_base = OS.get_user_data_dir().path_join("advisor_history_export_smoke")
	_remove_tree(_base)
	DirAccess.make_dir_recursive_absolute(_base)

	# --- deterministic simulated clock -------------------------------------
	_check(
		int(AdvisorHistory.clock_at(0.0).get("day", 0)) == 1
			and str(AdvisorHistory.clock_at(0.0).get("time", "")) == "00:00",
		"clock.day_one"
	)
	_check(
		int(AdvisorHistory.clock_at(125.0).get("day", 0)) == 3
			and str(AdvisorHistory.clock_at(125.0).get("time", "")) == "02:00",
		"clock.simulated"
	)
	var stamped := AdvisorHistory.entry_for("ack", "city.healthy|info|none", 3, "02:00")
	_check(
		int(stamped.get("day", -1)) == 3
			and str(stamped.get("time", "")) == "02:00"
			and not AdvisorHistory.entry_for("ack", "city.healthy|info|none", -1, "99:99").has("time"),
		"clock.entry_validation"
	)

	# --- standalone history block -----------------------------------------
	_panel = AdvisorPanel.new()
	_panel.name = "AdvisorHistoryPanel"
	add_child(_panel)
	await get_tree().process_frame
	_panel.configure(_i18n)
	_panel.clear_history()
	_panel.reload_history()
	_panel.set_history_export_dir(_base.path_join("exports"))
	_panel.refresh([], {})

	# --- empty refusals ----------------------------------------------------
	var empty_target := _base.path_join("empty").path_join("advisor_history.tsv")
	var empty_copy: Dictionary = _panel.copy_advisor_history()
	var empty_export: Dictionary = _panel.export_advisor_history(empty_target)
	empty_ok = _check(
		_panel.history_count() == 0
			and not _panel.history_export_available()
			and _panel.history_copy_button().disabled
			and _panel.history_export_button().disabled
			and _panel.history_copy_button().focus_mode == Control.FOCUS_NONE
			and _panel.history_export_button().focus_mode == Control.FOCUS_NONE
			and not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and not FileAccess.file_exists(empty_target)
			and not _panel.history_status_text().contains("!base."),
		"empty.refusal"
	) and empty_ok

	# --- panel time capture (simulated day/time persisted with the entry) --
	var capture_msg := _msg("city.healthy", "info")
	_panel.refresh([capture_msg], {"now_seconds": 125.0})
	_panel.focus_first()
	var captured: bool = _panel.acknowledge_index(0)
	var captured_entry: Dictionary = (_panel.history_entries()[0] as Dictionary) \
		if _panel.history_count() > 0 else {}
	_check(
		captured
			and int(captured_entry.get("day", -1)) == 3
			and str(captured_entry.get("time", "")) == "02:00",
		"clock.captured_on_record"
	)
	_panel.clear_history()
	_panel.reload_history()
	_panel.refresh([], {})

	# --- seed a full history beyond the visible slice ----------------------
	var seeded: Array = [
		{"action": "dismiss", "key": "city.healthy|info|none", "day": 4, "time": "09:30"},
		{"action": "ack", "key": "city.vacant_homes|warning|focus_placement:3"},
		{"action": "dismiss", "key": "city.power_shortage|warning|utility_lines"},
		{"action": "ack", "key": "city.budget_deficit|warning|budget_row:resident_tax", "day": 2, "time": "23:59"},
		{"action": "ack", "key": "city.no_roads|warning|overlay:demand_hints", "day": 1, "time": "00:05"},
		{"action": "dismiss", "key": "city.unhappy|warning|panel:land_value", "day": 7, "time": "12:00"},
	]
	var seeded_mutes: Array = ["city.no_roads|warning|overlay:demand_hints"]
	var seed_saved: Dictionary = AdvisorHistory.save_state(
		[], seeded, _panel.history_path(), seeded_mutes
	)
	_panel.reload_history()
	_panel.refresh([], {})
	full_ok = _check(
		bool(seed_saved.get("ok", false))
			and _panel.history_count() == 6
			and _panel.history_visible_count() == 4
			and _panel.muted_count() == 1
			and _panel.history_export_available()
			and not _panel.history_copy_button().disabled
			and not _panel.history_export_button().disabled
			and _panel.history_copy_button().focus_mode == Control.FOCUS_ALL
			and _panel.history_export_button().focus_mode == Control.FOCUS_ALL,
		"full.available_beyond_cap"
	) and full_ok

	var rows: Array = _panel.history_export_rows()
	full_ok = _check(rows.size() == 6, "full.row_count") and full_ok
	var widths_ok := true
	for row in rows:
		widths_ok = widths_ok and row is Array and (row as Array).size() == COL_COUNT
	full_ok = _check(widths_ok, "full.row_width") and full_ok
	var first_row: Array = rows[0]
	full_ok = _check(
		str(first_row[COL_KEY]) == str(seeded[0].get("key", ""))
			and str(first_row[COL_DAY]) == "4"
			and str(first_row[COL_TIME]) == "09:30"
			and str(first_row[COL_ACTION]) == str(_i18n.t("base.ui.advisor.history.action.dismiss"))
			and str(first_row[COL_DISMISSED]) == _i18n.t("base.ui.advisor.history.export.yes")
			and str(first_row[COL_ACKNOWLEDGED]) == _i18n.t("base.ui.advisor.history.export.no")
			and str(first_row[COL_MUTED]) == _i18n.t("base.ui.advisor.history.export.no")
			and str(first_row[COL_TITLE]) == str(_i18n.advisor_title("city.healthy", ""))
			and not str(first_row[COL_TITLE]).is_empty()
			and str(first_row[COL_DETAIL]) != AdvisorHistory.NOT_AVAILABLE
			and str(first_row[COL_MISSING]) == AdvisorHistory.NOT_AVAILABLE,
		"full.first_row"
	) and full_ok
	var second_row: Array = rows[1]
	full_ok = _check(
		str(second_row[COL_DAY]) == AdvisorHistory.NOT_AVAILABLE
			and str(second_row[COL_TIME]) == AdvisorHistory.NOT_AVAILABLE
			and str(second_row[COL_MISSING]).contains(
				str(_i18n.t("base.ui.advisor.history.export.missing.day")))
			and str(second_row[COL_MISSING]).contains(
				str(_i18n.t("base.ui.advisor.history.export.missing.time")))
			and str(second_row[COL_ACKNOWLEDGED]) == _i18n.t("base.ui.advisor.history.export.yes"),
		"full.absent_day_time"
	) and full_ok
	var power_row: Array = []
	var muted_row: Array = []
	for row in rows:
		var cells: Array = row
		if str(cells[COL_CODE]) == "city.power_shortage":
			power_row = cells
		if str(cells[COL_KEY]) == str(seeded_mutes[0]):
			muted_row = cells
	full_ok = _check(
		not power_row.is_empty()
			and str(power_row[COL_DETAIL]) == AdvisorHistory.NOT_AVAILABLE
			and str(power_row[COL_MISSING]).contains(
				str(_i18n.t("base.ui.advisor.history.export.missing.detail"))),
		"full.unresolved_detail_absent"
	) and full_ok
	full_ok = _check(
		not muted_row.is_empty()
			and str(muted_row[COL_MUTED]) == _i18n.t("base.ui.advisor.history.export.yes"),
		"full.muted_state"
	) and full_ok
	# Focus and selection never change the exported set or its order.
	_panel.focus_history_first()
	var text_row_focus: String = _panel.history_export_text()
	_panel.focus_history_position(_panel.history_ring_size() - 1)
	var text_action_focus: String = _panel.history_export_text()
	full_ok = _check(
		text_row_focus == text_action_focus
			and text_row_focus == _panel.history_export_text()
			and text_row_focus.begins_with("# ")
			and text_row_focus.ends_with("\n")
			and not text_row_focus.ends_with("\n\n"),
		"full.focus_independence"
	) and full_ok

	# --- escaping ----------------------------------------------------------
	escape_ok = _check(
		AdvisorHistory.escape_tsv("plain") == "plain"
			and AdvisorHistory.escape_tsv("a\tb") == "\"a\tb\""
			and AdvisorHistory.escape_tsv("a\nb") == "\"a\nb\""
			and AdvisorHistory.escape_tsv("a\rb") == "\"a\rb\""
			and AdvisorHistory.escape_tsv("a\"b") == "\"a\"\"b\""
			and AdvisorHistory.escape_tsv("a\\b") == "\"a\\\\b\"",
		"escape.helper"
	) and escape_ok
	escape_ok = _check(
		AdvisorHistory.format_tsv(["H"], [["A\tB\nC\"D\\E"]])
			== "H\n\"A\tB\nC\"\"D\\\\E\"",
		"escape.round_trip"
	) and escape_ok

	# --- absent fields through the model -----------------------------------
	var absent_model = AdvisorHistory.new()
	absent_model.configure([], _i18n)
	var absent_row: Array = absent_model.export_row(0, {
		"action": "bogus", "key": "not a key", "day": NAN, "time": "99:99",
	})
	absent_ok = _check(
		str(absent_row[COL_KEY]) == AdvisorHistory.NOT_AVAILABLE
			and str(absent_row[COL_CODE]) == AdvisorHistory.NOT_AVAILABLE
			and str(absent_row[COL_SEVERITY]) == AdvisorHistory.NOT_AVAILABLE
			and str(absent_row[COL_TITLE]) == AdvisorHistory.NOT_AVAILABLE
			and str(absent_row[COL_DETAIL]) == AdvisorHistory.NOT_AVAILABLE
			and str(absent_row[COL_DAY]) == AdvisorHistory.NOT_AVAILABLE
			and str(absent_row[COL_TIME]) == AdvisorHistory.NOT_AVAILABLE
			and str(absent_row[COL_ACTION]) == AdvisorHistory.NOT_AVAILABLE
			and str(absent_row[COL_MISSING]).contains("Key unavailable.")
			and str(absent_row[COL_MISSING]).contains("Code unavailable.")
			and str(absent_row[COL_MISSING]).contains("Severity unavailable.")
			and str(absent_row[COL_MISSING]).contains("Title unavailable.")
			and str(absent_row[COL_MISSING]).contains("Detail unavailable.")
			and str(absent_row[COL_MISSING]).contains("Day unavailable.")
			and str(absent_row[COL_MISSING]).contains("Time unavailable.")
			and str(absent_row[COL_MISSING]).contains("Action unavailable."),
		"absent.all_fields"
	) and absent_ok

	var readonly_state := JSON.stringify(_panel.state())
	var readonly_file := FileAccess.get_file_as_string(_panel.history_path()) \
		if FileAccess.file_exists(_panel.history_path()) else ""
	var readonly_entries := JSON.stringify(_panel.history_entries())

	# --- copy (clipboard seam) ---------------------------------------------
	var copy_before: int = _panel.history_copy_requests()
	var headless_copy: Dictionary = _panel.copy_advisor_history()
	copy_ok = _check(
		_panel.history_copy_requests() == copy_before + 1
			and bool(headless_copy.get("ok", false))
			and str(headless_copy.get("status", "")) == "unavailable"
			and str(headless_copy.get("reason", "")) == "headless"
			and not bool(headless_copy.get("clipboard", true))
			and not bool(headless_copy.get("written", true))
			and int(headless_copy.get("rows", -1)) == rows.size()
			and str(headless_copy.get("text", "")) == _panel.history_export_text(),
		"copy.headless"
	) and copy_ok
	copy_ok = _check(
		_panel.history_status_visible()
			and not _panel.history_status_text().is_empty()
			and _panel.history_status_text().length() <= 160
			and not _panel.history_status_text().contains("!base.")
			and not _panel.live_text().is_empty()
			and _panel.live_text().length() <= 80,
		"copy.status_live"
	) and copy_ok
	var seam_copy: Dictionary = _panel.copy_advisor_history(_accept_clipboard)
	copy_ok = _check(
		str(seam_copy.get("status", "")) == "copied"
			and bool(seam_copy.get("written", false))
			and _clipboard_text == _panel.history_export_text(),
		"copy.seam"
	) and copy_ok
	var refused_copy: Dictionary = _panel.copy_advisor_history(_refuse_clipboard)
	copy_ok = _check(
		str(refused_copy.get("status", "")) == "unavailable"
			and str(refused_copy.get("reason", "")) == "seam_refused",
		"copy.seam_refused"
	) and copy_ok

	# --- export: atomic, overwrite, directory, IO, bounds ------------------
	var target := _base.path_join("out").path_join("advisor_history.tsv")
	var export_before: int = _panel.history_export_requests()
	var exported: Dictionary = _panel.export_advisor_history(target)
	var expected_text: String = _panel.history_export_text()
	export_ok = _check(
		_panel.history_export_requests() == export_before + 1
			and bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and str(exported.get("path", "")) == ProjectSettings.globalize_path(target)
			and int(exported.get("rows", -1)) == rows.size()
			and int(exported.get("bytes", -1)) == expected_text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == expected_text,
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == expected_text
			and not FileAccess.file_exists(target + ".tmp"),
		"export.atomic_file"
	) and export_ok
	var sentinel := FileAccess.open(target, FileAccess.WRITE)
	if sentinel != null:
		sentinel.store_string("sentinel")
		sentinel.close()
	var overwritten: Dictionary = _panel.export_advisor_history(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == expected_text
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite"
	) and export_ok
	var file_before_bounds := FileAccess.get_file_as_string(target)
	_panel.set_history_export_bounds(1, 0)
	var rows_cap: Dictionary = _panel.export_advisor_history(target)
	_panel.set_history_export_bounds(0, 20)
	var bytes_cap: Dictionary = _panel.export_advisor_history(target)
	_panel.set_history_export_bounds(0, 0)
	bounds_ok = _check(
		not bool(rows_cap.get("ok", true))
			and str(rows_cap.get("status", "")) == "too_large"
			and str(rows_cap.get("reason", "")) == "rows_cap"
			and not bool(bytes_cap.get("ok", true))
			and str(bytes_cap.get("status", "")) == "too_large"
			and str(bytes_cap.get("reason", "")) == "bytes_cap"
			and int(_panel.history_export_limits().get("rows", -1)) == 1024
			and int(_panel.history_export_limits().get("bytes", -1)) == 1048576
			and FileAccess.get_file_as_string(target) == file_before_bounds,
		"bounds.refusal_untouched"
	) and bounds_ok
	var dir_target := _base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_target))
	var dir_result: Dictionary = _panel.export_advisor_history(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and FileAccess.file_exists(dir_target.path_join("advisor_history.tsv")),
		"export.directory_target"
	) and export_ok
	var blocker := _base.path_join("blocker")
	var blocker_file := FileAccess.open(blocker, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.store_string("sentinel")
		blocker_file.close()
	var blocked_target := blocker.path_join("advisor_history.tsv")
	var blocked_result: Dictionary = _panel.export_advisor_history(blocked_target)
	export_ok = _check(
		not bool(blocked_result.get("ok", true))
			and str(blocked_result.get("status", "")) == "failed"
			and str(blocked_result.get("reason", "")) in ["mkdir_failed", "open_failed"]
			and FileAccess.get_file_as_string(blocker) == "sentinel"
			and not FileAccess.file_exists(blocked_target),
		"export.io_refusal"
	) and export_ok

	# --- closed / unavailable refusals -------------------------------------
	_panel.visible = false
	var closed_copy: Dictionary = _panel.copy_advisor_history()
	var closed_export: Dictionary = _panel.export_advisor_history(target)
	_panel.visible = true
	_panel.set_available(false)
	var unavailable_copy: Dictionary = _panel.copy_advisor_history()
	var unavailable_export: Dictionary = _panel.export_advisor_history(target)
	_panel.set_available(true)
	empty_ok = _check(
		str(closed_copy.get("status", "")) == "closed"
			and str(closed_export.get("status", "")) == "closed"
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and not bool(closed_export.get("written", true))
			and not bool(unavailable_export.get("written", true)),
		"empty.closed_unavailable"
	) and empty_ok

	# --- focus / pad / click ------------------------------------------------
	focus_ok = _check(
		_panel.history_ring_size() == 8
			and _panel.focus_history_position(6)
			and _panel.history_control_position() == 6
			and _panel.history_action_focus() == "copy"
			and _panel.has_history_action_focus(),
		"focus.copy_joins_ring"
	) and focus_ok
	focus_ok = _check(
		not _panel.history_copy_button().focus_neighbor_left.is_empty()
			and not _panel.history_copy_button().focus_neighbor_right.is_empty()
			and not _panel.history_copy_button().focus_neighbor_top.is_empty()
			and not _panel.history_copy_button().focus_neighbor_bottom.is_empty()
			and _panel.history_copy_button().has_theme_stylebox_override("focus"),
		"focus.neighbors_and_ring"
	) and focus_ok
	_panel.handle_pad("ui_right")
	focus_ok = _check(
		_panel.history_action_focus() == "export", "focus.right_export"
	) and focus_ok
	_panel.handle_pad("ui_left")
	focus_ok = _check(
		_panel.history_action_focus() == "copy", "focus.left_copy"
	) and focus_ok

	var pad_copy_before: int = _panel.history_copy_requests()
	_panel.handle_pad("ui_accept")
	pad_ok = _check(
		_panel.history_copy_requests() == pad_copy_before + 1, "pad.a_copy"
	) and pad_ok
	_panel.handle_pad("ui_right")
	var pad_export_before: int = _panel.history_export_requests()
	_panel.handle_pad("ui_accept")
	pad_ok = _check(
		_panel.history_export_requests() == pad_export_before + 1, "pad.a_export"
	) and pad_ok
	_panel.focus_history_position(6)
	var accept_before: int = _panel.history_copy_requests()
	_panel.handle_accept()
	pad_ok = _check(
		_panel.history_copy_requests() == accept_before + 1, "pad.enter_copy"
	) and pad_ok
	var click_before: int = _panel.history_export_requests()
	_panel.history_export_button().pressed.emit()
	pad_ok = _check(
		_panel.history_export_requests() == click_before + 1, "pad.click_export"
	) and pad_ok
	_panel.focus_history_position(0)
	_panel.handle_pad("ui_down")
	pad_ok = _check(
		_panel.history_control_position() == 1, "pad.down_row"
	) and pad_ok
	_panel.focus_history_position(_panel.history_ring_size() - 1)
	_panel.handle_pad("ui_down")
	pad_ok = _check(
		_panel.history_control_position() == 0, "pad.wrap"
	) and pad_ok
	_panel.focus_history_position(_panel.history_ring_size() - 1)
	_panel.handle_pad("ui_up")
	pad_ok = _check(
		_panel.history_control_position() == _panel.history_ring_size() - 2,
		"pad.up_export_to_copy"
	) and pad_ok

	# --- a11y / EN-DE / reduced motion --------------------------------------
	var snapshot: Dictionary = _panel.accessibility_snapshot()
	for key in ["history_sort", "history_copy", "history_export", "history_status"]:
		var entry: Dictionary = snapshot.get("entries", {}).get(key, {})
		var name_text := str(entry.get("name", ""))
		var desc_text := str(entry.get("description", ""))
		i18n_ok = _check(
			not name_text.is_empty()
				and not name_text.contains("!base.")
				and _pseudo_length(name_text) <= A11Y_LIMIT
				and not desc_text.is_empty()
				and not desc_text.contains("!base.")
				and _pseudo_length(desc_text) <= A11Y_LIMIT,
			"i18n.a11y_%s" % key
		) and i18n_ok
	i18n_ok = _check(
		_panel.live_region().accessibility_live == 1,
		"i18n.live_polite"
	) and i18n_ok
	var en_status: String = _panel.history_status_text()
	var en_columns: Array = _panel.history_export_columns()
	_i18n.set_locale("de")
	_panel.configure(_i18n)
	var de_columns: Array = _panel.history_export_columns()
	i18n_ok = _check(
		str(en_columns[COL_INDEX]) == "Index"
			and str(de_columns[COL_INDEX]) == "Index"
			and str(en_columns[COL_SEVERITY]) == "Severity"
			and str(de_columns[COL_SEVERITY]) == "Schweregrad"
			and str(en_columns[COL_MISSING]) == "Missing"
			and str(de_columns[COL_MISSING]) == "Fehlend",
		"i18n.de_columns"
	) and i18n_ok
	_panel.copy_advisor_history()
	i18n_ok = _check(
		not _panel.history_status_text().is_empty()
			and _panel.history_status_text() != en_status
			and not _panel.history_status_text().contains("!base.")
			and _panel.history_status_text().length() <= 160,
		"i18n.de_status"
	) and i18n_ok
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	i18n_ok = _check(
		str(_panel.history_export_columns()[COL_SEVERITY]) == "Severity",
		"i18n.en_restore"
	) and i18n_ok

	var tweens_before := _tween_count()
	MenuSettings.apply_reduced_motion(false)
	_panel.focus_history_position(6)
	_panel.handle_pad("ui_accept")
	var status_normal: String = _panel.history_status_text()
	MenuSettings.apply_reduced_motion(true)
	_panel.handle_pad("ui_accept")
	var status_reduced: String = _panel.history_status_text()
	i18n_ok = _check(
		not status_normal.is_empty()
			and not status_reduced.is_empty()
			and _tween_count() == tweens_before,
		"i18n.reduced_motion_instant"
	) and i18n_ok

	# --- readonly ----------------------------------------------------------
	readonly_ok = _check(
		JSON.stringify(_panel.state()) == readonly_state, "readonly.panel_state"
	) and readonly_ok
	readonly_ok = _check(
		JSON.stringify(_panel.history_entries()) == readonly_entries,
		"readonly.entries"
	) and readonly_ok
	readonly_ok = _check(
		(FileAccess.get_file_as_string(_panel.history_path())
			if FileAccess.file_exists(_panel.history_path()) else "") == readonly_file,
		"readonly.profile_file"
	) and readonly_ok
	readonly_ok = _check(
		_panel.history_count() == 6
			and _panel.acknowledged_count() == 0
			and _panel.muted_count() == 1
			and _panel.dismissed_count() == 0,
		"readonly.no_suppression"
	) and readonly_ok

	_remove_tree(_base)
	var all_flags := _check(
		copy_ok and export_ok and full_ok and escape_ok and absent_ok
			and empty_ok and bounds_ok and focus_ok and pad_ok and i18n_ok
			and readonly_ok,
		"flags"
	)
	if all_flags and _failures.is_empty():
		print(
			"ADVISOR_HISTORY_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	_report()


func _report() -> void:
	push_error("Advisor history export smoke failed: " + ", ".join(_failures))
	print("ADVISOR_HISTORY_EXPORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
