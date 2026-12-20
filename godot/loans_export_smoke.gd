extends Node

## Headless contract for the F1 Loans & debt Copy / Export TSV actions
## (docs/57 §5.14, docs/102, docs/100 B-100).
##
## Covers exact EN/DE TSV (fixed summary rows plus one row per active loan in
## ascending index order independent of payload order, focus, modal/confirmation
## state, and UI display caps), TSV escaping, absent/invalid/non-finite/negative
## values rendered `—` with localized Missing reasons, empty/unavailable/closed/
## hidden/photo refusals, atomic `.tmp` overwrite and directory-target/IO
## failures that never touch the final file, 1,024-row / 1 MiB bounds, focusable
## Copy/Export controls (Enter/Space/A/click, Left/Right, Ctrl+C, pad ring),
## bounded EN/DE/pseudo a11y copy and polite live region, and unchanged
## loan/treasury/save/checksum state.
##
## Prints:
##   LOANS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##   LOANS_EXPORT_SMOKE OK ...

const WorldScene = preload("res://world_placement.tscn")
const LoansPanel = preload("res://loans_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const EXPORT_DIR := "user://loans_export_smoke_exports"
const FAILURE_DIR := "user://loans_export_smoke_fail"
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const NEW_KEYS := [
	"base.ui.debt.copy",
	"base.ui.debt.copy_desc",
	"base.ui.debt.export",
	"base.ui.debt.export_desc",
	"base.ui.debt.copied",
	"base.ui.debt.copy_clipboard_unavailable",
	"base.ui.debt.copy_empty",
	"base.ui.debt.copy_unavailable",
	"base.ui.debt.copy_closed",
	"base.ui.debt.exported",
	"base.ui.debt.export_empty",
	"base.ui.debt.export_unavailable",
	"base.ui.debt.export_closed",
	"base.ui.debt.export_too_large",
	"base.ui.debt.export_failed",
	"base.ui.debt.a11y.live",
	"base.ui.debt.export.summary",
	"base.ui.debt.export.row.summary",
	"base.ui.debt.export.row.loan",
	"base.ui.debt.export.loan_name",
	"base.ui.debt.export.column.row",
	"base.ui.debt.export.column.id",
	"base.ui.debt.export.column.name",
	"base.ui.debt.export.column.value",
	"base.ui.debt.export.column.principal",
	"base.ui.debt.export.column.balance",
	"base.ui.debt.export.column.interest",
	"base.ui.debt.export.column.payment",
	"base.ui.debt.export.column.next_payment",
	"base.ui.debt.export.column.term",
	"base.ui.debt.export.column.projected_interest",
	"base.ui.debt.export.column.total",
	"base.ui.debt.export.column.payoff_day",
	"base.ui.debt.export.column.treasury",
	"base.ui.debt.export.column.missing",
	"base.ui.debt.export.metric.active_loans",
	"base.ui.debt.export.metric.remaining_principal",
	"base.ui.debt.export.metric.daily_interest",
	"base.ui.debt.export.metric.daily_payment",
	"base.ui.debt.export.metric.projected_interest",
	"base.ui.debt.export.metric.next_payment",
	"base.ui.debt.export.metric.projected_total",
	"base.ui.debt.export.metric.payoff_day",
	"base.ui.debt.export.metric.treasury_balance",
	"base.ui.debt.export.missing.index",
	"base.ui.debt.export.missing.principal",
	"base.ui.debt.export.missing.balance",
	"base.ui.debt.export.missing.interest",
	"base.ui.debt.export.missing.payment",
	"base.ui.debt.export.missing.next_payment",
	"base.ui.debt.export.missing.term",
	"base.ui.debt.export.missing.projected_interest",
	"base.ui.debt.export.missing.total",
	"base.ui.debt.export.missing.payoff_day",
	"base.ui.debt.export.missing.loan_count",
	"base.ui.debt.export.missing.debt",
	"base.ui.debt.export.missing.treasury",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _world_export_dir := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _loan(
	index, principal, balance, payment, interest, next_payment, days, proj_int,
	total, payoff
) -> Dictionary:
	return {
		"index": index,
		"principal": principal,
		"balance": balance,
		"rate_per_day": 0.0005,
		"payment_per_day": payment,
		"interest_per_day": interest,
		"next_payment": next_payment,
		"remaining_days": days,
		"projected_interest": proj_int,
		"total_remaining": total,
		"payoff_day": payoff,
	}


func _payload() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"balance": 120_000.0,
		"bankrupt": false,
		"can_borrow": true,
		"loan_rate_per_day": 0.0005,
		"loan_term_days": 365.0,
		"max_loan": 250_000.0,
		"max_total_debt": 500_000.0,
		"max_loans": 8,
		"debt": 50_000.0,
		"loan_count": 2,
		"loan_interest_per_day": 25.0,
		"loan_payment_per_day": 300.0,
		"loans": [
			_loan(0, 50_000.0, 40_000.0, 200.0, 20.0, 220.0, 200.0,
				1_234.5, 41_234.5, 200),
			_loan(1, 30_000.0, 10_000.0, 100.0, 5.0, 105.0, 100.0,
				500.0, 10_500.0, 150),
		],
	}


func _summary_cells(label: String, value: String, missing: String = "") -> Array:
	return ["SUMMARY", "", label, value, "", "", "", "", "", "", "", "", "", "", missing]


func _expected_columns(loc: WorldI18n) -> Array:
	return [
		loc.t("base.ui.debt.export.column.row"),
		loc.t("base.ui.debt.export.column.id"),
		loc.t("base.ui.debt.export.column.name"),
		loc.t("base.ui.debt.export.column.value"),
		loc.t("base.ui.debt.export.column.principal"),
		loc.t("base.ui.debt.export.column.balance"),
		loc.t("base.ui.debt.export.column.interest"),
		loc.t("base.ui.debt.export.column.payment"),
		loc.t("base.ui.debt.export.column.next_payment"),
		loc.t("base.ui.debt.export.column.term"),
		loc.t("base.ui.debt.export.column.projected_interest"),
		loc.t("base.ui.debt.export.column.total"),
		loc.t("base.ui.debt.export.column.payoff_day"),
		loc.t("base.ui.debt.export.column.treasury"),
		loc.t("base.ui.debt.export.column.missing"),
	]


func _tsv_join(loc: WorldI18n, cells: Array) -> String:
	var parts := PackedStringArray()
	for cell in cells:
		var text := str(cell)
		if text == "SUMMARY":
			text = loc.t("base.ui.debt.export.row.summary")
		elif text == "LOAN":
			text = loc.t("base.ui.debt.export.row.loan")
		parts.append(_escape(text))
	return "\t".join(parts)


func _escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func _expected_text(loc: WorldI18n) -> String:
	var f2 := func(value: float) -> String: return loc.format_float(value, 2)
	var lines := PackedStringArray()
	lines.append("# %s — %s %s · %s %s" % [
		loc.t("base.ui.debt.title"),
		loc.format_int(2),
		"active loans" if loc.locale() == "en" else "aktive Kredite",
		f2.call(50_000.0),
		"remaining principal" if loc.locale() == "en" else "Restschuld",
	])
	lines.append(_tsv_join(loc, _expected_columns(loc)))
	lines.append(_tsv_join(loc, _summary_cells(
		loc.t("base.ui.debt.export.metric.active_loans"),
		loc.format_int(2))))
	lines.append(_tsv_join(loc, _summary_cells(
		loc.t("base.ui.debt.export.metric.remaining_principal"),
		f2.call(50_000.0))))
	lines.append(_tsv_join(loc, _summary_cells(
		loc.t("base.ui.debt.export.metric.daily_interest"),
		f2.call(25.0))))
	lines.append(_tsv_join(loc, _summary_cells(
		loc.t("base.ui.debt.export.metric.daily_payment"),
		f2.call(300.0))))
	lines.append(_tsv_join(loc, _summary_cells(
		loc.t("base.ui.debt.export.metric.projected_interest"),
		f2.call(1_734.5))))
	lines.append(_tsv_join(loc, _summary_cells(
		loc.t("base.ui.debt.export.metric.next_payment"),
		f2.call(325.0))))
	lines.append(_tsv_join(loc, _summary_cells(
		loc.t("base.ui.debt.export.metric.projected_total"),
		f2.call(51_734.5))))
	lines.append(_tsv_join(loc, _summary_cells(
		loc.t("base.ui.debt.export.metric.payoff_day"),
		loc.format_int(200))))
	lines.append(_tsv_join(loc, _summary_cells(
		loc.t("base.ui.debt.export.metric.treasury_balance"),
		f2.call(120_000.0))))
	lines.append(_tsv_join(loc, [
		"LOAN", loc.format_int(0),
		loc.t("base.ui.debt.export.loan_name", {"index": loc.format_int(0)}),
		"", f2.call(50_000.0), f2.call(40_000.0), f2.call(20.0),
		f2.call(200.0), f2.call(220.0), loc.format_int(200),
		f2.call(1_234.5), f2.call(41_234.5), loc.format_int(200), "", "",
	]))
	lines.append(_tsv_join(loc, [
		"LOAN", loc.format_int(1),
		loc.t("base.ui.debt.export.loan_name", {"index": loc.format_int(1)}),
		"", f2.call(30_000.0), f2.call(10_000.0), f2.call(5.0),
		f2.call(100.0), f2.call(105.0), loc.format_int(100),
		f2.call(500.0), f2.call(10_500.0), loc.format_int(150), "", "",
	]))
	return "\n".join(lines) + "\n"


func _row_for(rows: Array, id_text: String) -> Array:
	for row in rows:
		var cells: Array = row
		if str(cells[1]) == id_text:
			return cells
	return []


func _row_by_name(rows: Array, name: String) -> Array:
	for row in rows:
		var cells: Array = row
		if str(cells[2]) == name:
			return cells
	return []


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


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


func _key(code: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	return event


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


func _world_open_dashboard() -> bool:
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	return _world.dashboard_visible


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

	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	MenuSettings.apply_reduced_motion(true)

	var i18n = WorldI18n.new("en")
	var de := WorldI18n.new("de")
	var panel = LoansPanel.new()
	panel.name = "LoansExportPanel"
	add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	panel.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(panel.export_path())

	# --- defaults before any populated state --------------------------------
	export_ok = _check(
		panel.export_filename() == "loans.tsv"
			and panel.export_path() == EXPORT_DIR.path_join("loans.tsv")
			and export_abs.is_absolute_path()
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"defaults.path_limits"
	) and export_ok
	panel.set_export_dir("")
	export_ok = _check(
		panel.export_path() == "user://exports/loans.tsv", "defaults.user_path"
	) and export_ok
	panel.set_export_dir(EXPORT_DIR)
	focus_ok = _check(
		panel.copy_button().focus_mode == Control.FOCUS_NONE
			and panel.export_button().focus_mode == Control.FOCUS_NONE
			and not panel.actions_visible()
			and not panel.focus_copy() and not panel.focus_export()
			and panel.copy_button().disabled and panel.export_button().disabled,
		"defaults.actions_hidden_not_focusable"
	) and focus_ok

	# Unavailable before any model: refusals write nothing.
	var bare = LoansPanel.new()
	add_child(bare)
	await get_tree().process_frame
	bare.configure(i18n)
	bare.set_export_dir(EXPORT_DIR)
	var bare_copy: Dictionary = bare.copy_loans()
	var bare_copy_status: String = bare.status_text()
	var bare_export: Dictionary = bare.export_loans()
	var bare_export_status: String = bare.status_text()
	empty_ok = _check(
		not bool(bare_copy.get("ok", true))
			and str(bare_copy.get("status", "")) == "unavailable"
			and str(bare_copy.get("reason", "")) == "unavailable"
			and str(bare_copy.get("text", "x")).is_empty()
			and bare_copy_status == "Treasury unavailable; nothing to copy."
			and not bool(bare_export.get("ok", true))
			and str(bare_export.get("status", "")) == "unavailable"
			and str(bare_export.get("error", "")) == "unavailable"
			and not bool(bare_export.get("written", true))
			and bare_export_status == "Treasury unavailable; nothing to export.",
		"empty.bare_refusals"
	) and empty_ok
	bare.free()

	# --- full modeled payload: exact EN rows, order, text --------------------
	var payload := _payload()
	var refreshed: Dictionary = panel.refresh(payload)
	await get_tree().process_frame
	full_ok = _check(
		bool(refreshed.get("available", false))
			and panel.row_count() == 2
			and panel.actions_visible()
			and panel.copy_button().visible and not panel.copy_button().disabled
			and panel.export_button().visible and not panel.export_button().disabled
			and panel.focus_neighbors_ok()
			and panel.action_focus_neighbors_ok(),
		"full.actions_visible"
	) and full_ok
	full_ok = _check(
		panel.export_columns() == _expected_columns(i18n)
			and panel.export_columns() == [
				"Row type", "ID", "Name / metric", "Value", "Original amount",
				"Remaining principal", "Daily interest", "Payment per day",
				"Next payment", "Remaining term (days)", "Projected interest",
				"Projected total", "Projected payoff day", "Treasury balance",
				"Missing",
			],
		"full.en_columns"
	) and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(rows.size() == 11, "full.row_count") and full_ok
	var active_row: Array = _row_by_name(
		rows, i18n.t("base.ui.debt.export.metric.active_loans"))
	full_ok = _check(
		active_row.size() == 15
			and str(active_row[0]) == "Summary"
			and str(active_row[3]) == i18n.format_int(2)
			and str(active_row[14]) == "",
		"full.summary_row"
	) and full_ok
	var loan0: Array = _row_for(rows, i18n.format_int(0))
	var loan1: Array = _row_for(rows, i18n.format_int(1))
	full_ok = _check(
		loan0.size() == 15
			and str(loan0[0]) == "Loan"
			and str(loan0[2]) == i18n.t("base.ui.debt.export.loan_name", {"index": "0"})
			and str(loan0[4]) == i18n.format_float(50_000.0, 2)
			and str(loan0[5]) == i18n.format_float(40_000.0, 2)
			and str(loan0[6]) == i18n.format_float(20.0, 2)
			and str(loan0[7]) == i18n.format_float(200.0, 2)
			and str(loan0[8]) == i18n.format_float(220.0, 2)
			and str(loan0[9]) == i18n.format_int(200)
			and str(loan0[10]) == i18n.format_float(1_234.5, 2)
			and str(loan0[11]) == i18n.format_float(41_234.5, 2)
			and str(loan0[12]) == i18n.format_int(200)
			and str(loan0[14]) == "",
		"full.loan0_row"
	) and full_ok
	full_ok = _check(
		str(loan1[4]) == i18n.format_float(30_000.0, 2)
			and str(loan1[5]) == i18n.format_float(10_000.0, 2)
			and str(loan1[9]) == i18n.format_int(100)
			and str(loan1[12]) == i18n.format_int(150)
			and str(loan1[14]) == "",
		"full.loan1_row"
	) and full_ok
	var text: String = panel.export_text()
	var expected_en := _expected_text(i18n)
	full_ok = _check(text == expected_en, "full.en_exact_tsv") and full_ok
	full_ok = _check(
		text.ends_with("\n") and not text.contains("\r")
			and not text.ends_with("\n\n")
			and text.count("\n") == 1 + 1 + 11,
		"full.lf_trailing_newline"
	) and full_ok

	# Payload order never changes the exported rows/text.
	var reversed := _payload()
	(reversed["loans"] as Array).reverse()
	panel.refresh(reversed)
	full_ok = _check(
		panel.export_text() == text and panel.export_rows() == rows,
		"full.payload_order"
	) and full_ok
	panel.refresh(payload)

	# Focus/confirmation/form state and display caps never change the export.
	full_ok = _check(panel.focus_copy(), "full.focus_copy") and full_ok
	var confirm_text: String = panel.export_text()
	full_ok = _check(
		panel.press_repay_at(0) and panel.confirm_open()
			and panel.export_text() == confirm_text,
		"full.confirm_independent"
	) and full_ok
	panel.cancel_confirm()
	full_ok = _check(
		panel.press_borrow() and panel.borrow_open()
			and panel.export_text() == confirm_text,
		"full.borrow_independent"
	) and full_ok
	panel.cancel_borrow()
	var many_loans: Array = []
	for index in 10:
		many_loans.append(_loan(
			index, 10_000.0 + index, 9_000.0 + index, 100.0, 5.0,
			105.0, 100.0, 500.0, 9_500.0 + index, 100 + index))
	var many_payload := payload.duplicate(true)
	many_payload["loans"] = many_loans
	many_payload["loan_count"] = 10
	panel.refresh(many_payload)
	full_ok = _check(
		panel.export_rows().size() == 19
			and str(_row_for(panel.export_rows(), "9")[1]) == "9",
		"full.display_cap_independent"
	) and full_ok
	panel.refresh(payload)

	# --- copy: headless fallback, exact text, bounded status/live ------------
	var copy_req: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_loans()
	copy_ok = _check(panel.copy_requests() == copy_req + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("clipboard", true))
			and not bool(copy_result.get("written", true))
			and str(copy_result.get("reason", "")) == "headless"
			and int(copy_result.get("rows", -1)) == 11
			and str(copy_result.get("text", "")) == text
			and panel.last_copied_text() == text
			and panel.status_text()
				== "Clipboard unavailable; 11 rows recorded.",
		"copy.headless_exact"
	) and copy_ok
	copy_ok = _check(
		panel.last_announcement_kind() == "copy"
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.live_region().accessibility_live == 1
			and panel.live_region().modulate.a == 0.0
			and not FileAccess.file_exists(export_abs),
		"copy.announce_readonly"
	) and copy_ok
	var click_copy: int = panel.copy_requests()
	panel.copy_button().pressed.emit()
	copy_ok = _check(
		panel.copy_requests() == click_copy + 1, "copy.click") and copy_ok

	# --- export: atomic write, overwrite, dir target, failures ---------------
	var export_req: int = panel.export_requests()
	var exported: Dictionary = panel.export_loans()
	export_ok = _check(
		panel.export_requests() == export_req + 1, "export.requests"
	) and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 11
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == text
			and panel.last_exported_text() == text
			and panel.last_export_path() == export_abs
			and panel.status_text() == "Exported 11 rows to loans.tsv."
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement_kind() == "export"
			and panel.last_announcement() == panel.status_text(),
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(export_abs)
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.file"
	) and export_ok
	_write_text(export_abs, "OLD CONTENT\n")
	var overwrite: Dictionary = panel.export_loans()
	export_ok = _check(
		bool(overwrite.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target: Dictionary = panel.export_loans(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("loans.tsv")
			and FileAccess.get_file_as_string(export_abs) == text,
		"export.dir_target"
	) and export_ok
	var click_export: int = panel.export_requests()
	panel.export_button().pressed.emit()
	export_ok = _check(
		panel.export_requests() == click_export + 1, "export.click"
	) and export_ok
	# Write failures and directory final targets refuse without touching files.
	var failure_abs := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(failure_abs)
	var blocker := failure_abs.path_join("blocker")
	_write_text(blocker, "x")
	var failure_target := blocker.path_join("loans.tsv")
	var failed: Dictionary = panel.export_loans(failure_target)
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp"),
		"export.failure_mkdir"
	) and export_ok
	var invalid_target := blocker.path_join("nested").path_join("loans.tsv")
	var invalid: Dictionary = panel.export_loans(invalid_target)
	export_ok = _check(
		not bool(invalid.get("ok", true))
			and str(invalid.get("status", "")) == "failed"
			and str(invalid.get("error", "")) == "mkdir_failed"
			and not FileAccess.file_exists(invalid_target)
			and not FileAccess.file_exists(invalid_target + ".tmp"),
		"export.invalid_dir"
	) and export_ok
	var dir_final := failure_abs.path_join("loans.tsv")
	DirAccess.make_dir_recursive_absolute(dir_final)
	var dir_dest: Dictionary = panel.export_loans(dir_final)
	export_ok = _check(
		bool(dir_dest.get("ok", false))
			and str(dir_dest.get("file", "")) == dir_final.path_join("loans.tsv")
			and FileAccess.get_file_as_string(dir_final.path_join("loans.tsv")) == text
			and not FileAccess.file_exists(dir_final.path_join("loans.tsv") + ".tmp"),
		"export.existing_directory_destination"
	) and export_ok
	DirAccess.remove_absolute(dir_final.path_join("loans.tsv"))
	DirAccess.remove_absolute(dir_final)
	DirAccess.remove_absolute(blocker)

	# --- TSV escaping and absent/invalid fields ------------------------------
	escape_ok = _check(
		panel.tsv_escape("plain") == "plain"
			and panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("a\rb") == "\"a\rb\""
			and panel.format_tsv(
				["A", "B"],
				[["x\ty", "he said \"hi\""], ["l1\nl2", "z"]]
			) == "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.tsv_contract"
	) and escape_ok
	# Override the loan label with tabs/quotes/newlines and verify table quoting.
	i18n.set_override_table({
		"base.ui.debt.export.loan_name": "Loan \"q\"\tTab\nLine",
	})
	panel.configure(i18n)
	panel.refresh(payload)
	var tricky_text: String = panel.export_text()
	var tricky_cell: String = panel.tsv_escape("Loan \"q\"\tTab\nLine")
	escape_ok = _check(
		tricky_cell.contains("\"\"") and tricky_cell.contains("\t")
			and tricky_text.contains("\t%s\t" % tricky_cell)
			and tricky_text.count("\n") == 1 + 1 + 11 + 1 + 1,
		"escape.export_roundtrip"
	) and escape_ok
	i18n.set_override_table({})
	panel.configure(i18n)
	panel.refresh(payload)

	var bad_payload := {
		"ok": true,
		"open": true,
		"balance": NAN,
		"loan_count": -1,
		"loan_interest_per_day": INF,
		"loan_payment_per_day": "bad",
		"loans": [
			{
				"index": 0,
				"principal": NAN,
				"balance": -5.0,
				"rate_per_day": 0.0005,
				"payment_per_day": INF,
				"interest_per_day": null,
				"next_payment": "bad",
				"remaining_days": NAN,
				"projected_interest": -1.0,
				"total_remaining": null,
				"payoff_day": -2,
			},
			{
				"principal": 12_000.0,
				"balance": 2_000.0,
				"payment_per_day": 100.0,
				"interest_per_day": 1.0,
				"next_payment": 101.0,
				"remaining_days": 20.0,
				"projected_interest": 10.0,
				"total_remaining": 2_010.0,
				"payoff_day": 20,
			},
		],
	}
	panel.refresh(bad_payload)
	var bad_rows: Array = panel.export_rows()
	absent_ok = _check(bad_rows.size() == 11, "absent.row_count") and absent_ok
	var bad_loan0: Array = _row_for(bad_rows, "0")
	absent_ok = _check(
		bad_loan0.size() == 15
			and str(bad_loan0[4]) == "—"
			and str(bad_loan0[5]) == "—"
			and str(bad_loan0[6]) == "—"
			and str(bad_loan0[7]) == "—"
			and str(bad_loan0[8]) == "—"
			and str(bad_loan0[9]) == "—"
			and str(bad_loan0[10]) == "—"
			and str(bad_loan0[11]) == "—"
			and str(bad_loan0[12]) == "—"
			and str(bad_loan0[14]).contains("Original amount unavailable.")
			and str(bad_loan0[14]).contains("Remaining principal unavailable.")
			and str(bad_loan0[14]).contains("Daily interest unavailable.")
			and str(bad_loan0[14]).contains("Daily payment unavailable.")
			and str(bad_loan0[14]).contains("Next payment unavailable.")
			and str(bad_loan0[14]).contains("Remaining term unavailable.")
			and str(bad_loan0[14]).contains("Projected interest unavailable.")
			and str(bad_loan0[14]).contains("Projected total unavailable.")
			and str(bad_loan0[14]).contains("Projected payoff day unavailable."),
		"absent.loan_fields_dash_reasons"
	) and absent_ok
	var bad_loan_missing_id: Array = bad_rows[10]
	absent_ok = _check(
		str(bad_loan_missing_id[1]) == "—"
			and str(bad_loan_missing_id[2]) == "—"
			and str(bad_loan_missing_id[4]) == i18n.format_float(12_000.0, 2)
			and str(bad_loan_missing_id[14]) == "Loan index unavailable.",
		"absent.missing_index_last"
	) and absent_ok
	var bad_active: Array = _row_by_name(
		bad_rows, i18n.t("base.ui.debt.export.metric.active_loans"))
	var bad_debt: Array = _row_by_name(
		bad_rows, i18n.t("base.ui.debt.export.metric.remaining_principal"))
	var bad_interest: Array = _row_by_name(
		bad_rows, i18n.t("base.ui.debt.export.metric.daily_interest"))
	var bad_payment: Array = _row_by_name(
		bad_rows, i18n.t("base.ui.debt.export.metric.daily_payment"))
	var bad_projected: Array = _row_by_name(
		bad_rows, i18n.t("base.ui.debt.export.metric.projected_interest"))
	var bad_treasury: Array = _row_by_name(
		bad_rows, i18n.t("base.ui.debt.export.metric.treasury_balance"))
	absent_ok = _check(
		str(bad_active[3]) == "—"
			and str(bad_active[14]) == "Active loan count unavailable."
			and str(bad_debt[3]) == "—"
			and str(bad_debt[14]) == "Total remaining principal unavailable."
			and str(bad_interest[3]) == "—"
			and str(bad_interest[14]) == "Daily interest unavailable."
			and str(bad_payment[3]) == "—"
			and str(bad_payment[14]) == "Daily payment unavailable."
			and str(bad_projected[3]) == "—"
			and str(bad_projected[14]) == "Projected interest unavailable."
			and str(bad_treasury[3]) == "—"
			and str(bad_treasury[14]) == "Treasury balance unavailable.",
		"absent.summary_rows_dash_reasons"
	) and absent_ok

	# --- empty/unavailable/closed refusals preserve existing export ----------
	panel.refresh(payload)
	panel.export_loans()
	var good_file_before := FileAccess.get_file_as_string(export_abs)
	panel.refresh({"ok": true, "open": true, "loans": []})
	await get_tree().process_frame
	empty_ok = _check(
		not panel.actions_visible()
			and not panel.copy_button().visible and panel.copy_button().disabled
			and not panel.export_button().visible and panel.export_button().disabled,
		"empty.actions_hidden"
	) and empty_ok
	var empty_copy: Dictionary = panel.copy_loans()
	var empty_copy_status: String = panel.status_text()
	var empty_export: Dictionary = panel.export_loans()
	var empty_export_status: String = panel.status_text()
	empty_ok = _check(
		not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and empty_copy_status == "No active loans to copy."
			and not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and empty_export_status == "No active loans to export."
			and FileAccess.get_file_as_string(export_abs) == good_file_before,
		"empty.refusals"
	) and empty_ok
	panel.refresh({"ok": false, "error_code": "boom"})
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled,
		"empty.unavailable_hidden"
	) and empty_ok
	var unavailable_export: Dictionary = panel.export_loans()
	empty_ok = _check(
		not bool(unavailable_export.get("ok", true))
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and FileAccess.get_file_as_string(export_abs) == good_file_before,
		"empty.unavailable_preserves_file"
	) and empty_ok
	panel.refresh(payload)
	await get_tree().process_frame
	panel.visible = false
	empty_ok = _check(
		not panel.actions_visible()
			and not panel.copy_button().visible and not panel.export_button().visible,
		"empty.hidden_actions_hidden"
	) and empty_ok
	var closed_copy: Dictionary = panel.copy_loans()
	var closed_copy_status: String = panel.status_text()
	var closed_export: Dictionary = panel.export_loans()
	var closed_export_status: String = panel.status_text()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and closed_copy_status == "Loans & debt closed; nothing to copy."
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and closed_export_status == "Loans & debt closed; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == good_file_before,
		"empty.closed_refusals"
	) and empty_ok
	panel.visible = true
	await get_tree().process_frame
	empty_ok = _check(
		panel.actions_visible() and panel.copy_button().visible,
		"empty.restored_actions"
	) and empty_ok

	# --- bounds: tightened hooks + default 1,024-row cap ----------------------
	panel.set_export_bounds(5, 0)
	var row_bounded: Dictionary = panel.export_loans()
	bounds_ok = _check(
		not bool(row_bounded.get("ok", true))
			and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and not bool(row_bounded.get("written", true))
			and panel.status_text() == "Loans and debt too large to export."
			and FileAccess.get_file_as_string(export_abs) == good_file_before,
		"bounds.rows_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_loans()
	bounds_ok = _check(
		not bool(byte_bounded.get("ok", true))
			and str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == good_file_before,
		"bounds.bytes_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restored"
	) and bounds_ok
	var many_over: Array = []
	for index in 1025:
		many_over.append(_loan(
			index, 10_000.0, 9_000.0, 100.0, 5.0, 105.0, 100.0,
			500.0, 9_500.0, 100))
	var over_payload := payload.duplicate(true)
	over_payload["loans"] = many_over
	over_payload["loan_count"] = 1025
	var many_panel = LoansPanel.new()
	add_child(many_panel)
	await get_tree().process_frame
	many_panel.configure(i18n)
	many_panel.set_export_dir(FAILURE_DIR)
	many_panel.refresh(over_payload)
	await get_tree().process_frame
	var many_export: Dictionary = many_panel.export_loans()
	bounds_ok = _check(
		not bool(many_export.get("ok", true))
			and str(many_export.get("status", "")) == "too_large"
			and int(many_export.get("rows", -1)) == 1034
			and not FileAccess.file_exists(
				ProjectSettings.globalize_path(many_panel.export_path())),
		"bounds.default_1024_rows"
	) and bounds_ok
	many_panel.queue_free()
	await get_tree().process_frame

	# --- focus / keyboard / pad / Ctrl+C --------------------------------------
	panel.refresh(payload)
	await get_tree().process_frame
	panel.release_focus()
	focus_ok = _check(panel.focus_first() and panel.focused_control_id() == "repay_0",
		"focus.first_is_repay") and focus_ok
	focus_ok = _check(
		panel.focus_last() and panel.focused_control_id() == "export"
			and panel.is_last_control_focused()
			and panel.has_action_focus() and panel.focused_action() == "export",
		"focus.last_is_export"
	) and focus_ok
	focus_ok = _check(
		panel.focus_copy() and panel.focused_control_id() == "copy"
			and panel.focused_action() == "copy" and panel.has_control_focus(),
		"focus.copy"
	) and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export",
		"pad.right_switch"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.left_switch"
	) and pad_ok
	var copy_before: int = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_before + 1,
		"focus.enter_copy"
	) and focus_ok
	focus_ok = _check(panel.focus_export(), "focus.export") and focus_ok
	var export_before: int = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.export_requests() == export_before + 1,
		"focus.space_export"
	) and focus_ok
	export_before = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_A) and panel.export_requests() == export_before + 1,
		"focus.a_export"
	) and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_accept")
			and panel.export_requests() == export_before + 2,
		"pad.accept_export"
	) and pad_ok
	focus_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"focus.left_copy"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export",
		"focus.right_export"
	) and focus_ok
	focus_ok = _check(panel.focus_copy(), "focus.copy_again") and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_control_id() == "borrow",
		"pad.up_to_borrow"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_action() == "copy",
		"pad.down_from_borrow_to_copy"
	) and pad_ok
	focus_ok = _check(
		panel.focus_first() and panel.handle_pad("ui_down")
			and panel.focused_control_id() == "repay_1",
		"focus.repay_ring_preserved"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_control_id() == "borrow",
		"focus.row_down_borrow"
	) and focus_ok
	copy_before = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_before + 1,
		"focus.ctrl_c_copy"
	) and focus_ok
	focus_ok = _check(
		panel.focus_copy() and panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_before + 2,
		"focus.ctrl_c_action"
	) and focus_ok
	# Ctrl+C from an open confirmation still copies the full modeled section.
	focus_ok = _check(panel.press_repay_at(0) and panel.confirm_open(),
		"focus.confirm_open") and focus_ok
	copy_before = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_before + 1
			and panel.confirm_open(),
		"focus.confirm_ctrl_c"
	) and focus_ok
	panel.cancel_confirm()

	# --- EN / DE / pseudo labels, exact DE TSV, a11y bounds -------------------
	panel.configure(i18n)
	panel.refresh(payload)
	var en_status := panel.status_text()
	var en_text: String = panel.export_text()
	i18n_ok = _check(
		panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV"
			and en_text == expected_en
			and FileAccess.get_file_as_string(export_abs) == en_text,
		"i18n.en_labels_text"
	) and i18n_ok
	panel.copy_loans()
	en_status = panel.status_text()
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(payload)
	await get_tree().process_frame
	var de_text: String = panel.export_text()
	var expected_de := _expected_text(de)
	var de_copy: Dictionary = panel.copy_loans()
	var de_copy_status: String = panel.status_text()
	var de_export: Dictionary = panel.export_loans()
	var de_export_status: String = panel.status_text()
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and de_text == expected_de
			and FileAccess.get_file_as_string(export_abs) == de_text
			and de_text.begins_with("# Kredite & Schulden — 2 aktive Kredite · 50.000,00 Restschuld\n")
			and de_text != en_text,
		"i18n.de_exact_tsv"
	) and i18n_ok
	i18n_ok = _check(
		bool(de_copy.get("ok", false)) and bool(de_export.get("ok", false))
			and de_copy_status != en_status
			and de_copy_status.contains("Zeilen")
			and de_export_status.contains("exportiert")
			and de_export_status.contains("loans.tsv"),
		"i18n.de_status"
	) and i18n_ok
	var parity_ok := true
	for key in NEW_KEYS:
		var raw_en: String = str(i18n.raw(str(key), "en"))
		var raw_de: String = str(i18n.raw(str(key), "de"))
		if raw_en.is_empty() or raw_de.is_empty():
			parity_ok = false
		if str(key) != "base.ui.debt.export.column.id" and raw_en == raw_de:
			parity_ok = false
		if _pseudo_text(raw_en).length() > A11Y_NAME_LIMIT:
			parity_ok = false
	i18n_ok = _check(parity_ok, "i18n.keys_parity_pseudo_fit") and i18n_ok
	i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.debt"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(payload)
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_text: String = panel.export_text()
	var pseudo_copy: Dictionary = panel.copy_loans()
	var pseudo_status: String = panel.status_text()
	var pseudo_export: Dictionary = panel.export_loans()
	i18n_ok = _check(
		panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and panel.copy_button().text.length() <= A11Y_NAME_LIMIT
			and panel.export_button().text.length() <= A11Y_NAME_LIMIT
			and pseudo_snapshot.get("copy", "") != ""
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("status_desc", "")).length() <= A11Y_DESC_LIMIT
			and str((pseudo_snapshot.get("live", {}) as Dictionary).get("name", "")).length()
				<= A11Y_NAME_LIMIT
			and not str(pseudo_snapshot.get("copy", "")).contains("!base.ui.")
			and not pseudo_text.contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().text.length() <= A11Y_NAME_LIMIT
			and bool(pseudo_copy.get("ok", false))
			and bool(pseudo_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == pseudo_text,
		"i18n.pseudo_live_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(payload)

	# --- real world wiring: Ctrl+C, pad, Enter, photo, Esc, readonly ---------
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_world._add_road(180, 125, 200, 125)
	var borrowed: Dictionary = _world.core.economy_borrow(SEED, 50_000.0)
	readonly_ok = _check(bool(borrowed.get("ok", false)), "world.borrow") and readonly_ok
	if bool(borrowed.get("ok", false)):
		_world_export_dir = ProjectSettings.globalize_path(FAILURE_DIR).path_join("world")
		DirAccess.make_dir_recursive_absolute(_world_export_dir)
		_world._toggle_dashboard()
		_world._update_dashboard()
		_world.loans_panel.set_export_dir(_world_export_dir)
		await get_tree().process_frame
		var world_panel = _world.loans_panel
		readonly_ok = _check(
			world_panel.actions_visible()
				and world_panel.copy_button().visible
				and world_panel.export_button().visible
				and world_panel.row_count() == 1,
			"world.actions_visible"
		) and readonly_ok
		var save_dir_abs := ProjectSettings.globalize_path(EXPORT_DIR).path_join("save")
		DirAccess.make_dir_recursive_absolute(save_dir_abs)
		var before_save := save_dir_abs.path_join("before.json")
		var saved_before: Dictionary = _world.core.world_save(before_save)
		var before_bytes := FileAccess.get_file_as_string(before_save)
		var checks_before := _checksums(_world.core)
		var row_before: Dictionary = world_panel.row_data(0)
		var economy_before: String = str(_world.core.economy_checksum())
		var state_before: Dictionary = _world.core.economy_state()

		world_panel.focus_first()
		var world_copy_req: int = world_panel.copy_requests()
		_world._unhandled_input(_key(KEY_C, true))
		focus_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == world_panel.export_text()
				and world_panel.last_copied_text().contains("\nLoan\t")
				and world_panel.last_copied_text().contains("Summary"),
			"world.ctrl_c_copy"
		) and focus_ok
		world_panel.focus_copy()
		pad_ok = _check(
			world_panel.focused_action() == "copy"
				and _world._dispatch_gamepad("ui_right")
				and world_panel.focused_action() == "export",
			"world.pad_right_export"
		) and pad_ok
		var world_export_req: int = world_panel.export_requests()
		pad_ok = _check(
			_world._dispatch_gamepad("ui_accept")
				and world_panel.export_requests() == world_export_req + 1
				and FileAccess.file_exists(
					ProjectSettings.globalize_path(world_panel.export_path())),
			"world.pad_accept_export"
		) and pad_ok
		world_panel.focus_copy()
		pad_ok = _check(
			_world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "export",
			"world.pad_left_wrap_export"
		) and pad_ok
		world_export_req = world_panel.export_requests()
		_world._unhandled_input(_key(KEY_ENTER))
		focus_ok = _check(
			world_panel.export_requests() == world_export_req + 1,
			"world.enter_export"
		) and focus_ok
		world_panel.focus_export()
		world_export_req = world_panel.export_requests()
		_world._unhandled_input(_key(KEY_A))
		focus_ok = _check(
			world_panel.export_requests() == world_export_req + 1,
			"world.a_export"
		) and focus_ok
		# Photo mode hides actions and refuses Copy/Export without writes.
		var photo_before: String = FileAccess.get_file_as_string(
			ProjectSettings.globalize_path(world_panel.export_path()))
		_world._toggle_photo_mode()
		await get_tree().process_frame
		pad_ok = _check(
			_world.photo_mode != null and _world.photo_mode.is_active()
				and not world_panel.is_visible_in_tree()
				and not world_panel.actions_visible(),
			"world.photo_hides"
		) and pad_ok
		var photo_copy: Dictionary = world_panel.copy_loans()
		var photo_export: Dictionary = world_panel.export_loans()
		pad_ok = _check(
			not bool(photo_copy.get("ok", true))
				and str(photo_copy.get("status", "")) == "closed"
				and str(photo_copy.get("text", "x")).is_empty()
				and not bool(photo_export.get("ok", true))
				and str(photo_export.get("status", "")) == "closed"
				and FileAccess.get_file_as_string(
					ProjectSettings.globalize_path(world_panel.export_path()))
					== photo_before,
			"world.photo_refuses"
		) and pad_ok
		_world._toggle_photo_mode()
		await get_tree().process_frame
		pad_ok = _check(
			not _world.photo_mode.is_active()
				and world_panel.actions_visible()
				and _world.dashboard_panel.is_visible_in_tree(),
			"world.photo_restores"
		) and pad_ok
		_world._update_dashboard()
		# Existing repay confirmation stays intact alongside the new actions.
		focus_ok = _check(
			world_panel.focus_first() and world_panel.press_repay_at(0)
				and world_panel.confirm_open()
				and world_panel.focused_control_id() == "cancel"
				and world_panel.cancel_repay()
				and world_panel.focused_control_id() == "repay_0",
			"world.repay_preserved"
		) and focus_ok
		# Esc closes the dashboard and then Copy/Export refuse closed.
		world_panel.focus_first()
		_world._unhandled_input(_key(KEY_ESCAPE))
		pad_ok = _check(
			not _world.dashboard_visible
				and not world_panel.actions_visible(),
			"world.esc_closes"
		) and pad_ok
		var closed_world_copy: Dictionary = world_panel.copy_loans()
		var closed_world_export: Dictionary = world_panel.export_loans()
		pad_ok = _check(
			not bool(closed_world_copy.get("ok", true))
				and str(closed_world_copy.get("status", "")) == "closed"
				and not bool(closed_world_export.get("ok", true))
				and str(closed_world_export.get("status", "")) == "closed",
			"world.closed_refuses"
		) and pad_ok

		# Read-only: checksums, loans, treasury, and save bytes unchanged.
		readonly_ok = _check(
			_checksums(_world.core) == checks_before
				and str(_world.core.economy_checksum()) == economy_before
				and world_panel.row_data(0) == row_before
				and _world.core.economy_state() == state_before,
			"readonly.world_state"
		) and readonly_ok
		var after_save := save_dir_abs.path_join("after.json")
		var saved_after: Dictionary = _world.core.world_save(after_save)
		var after_bytes := FileAccess.get_file_as_string(after_save)
		readonly_ok = _check(
			bool(saved_before.get("ok", false))
				and bool(saved_after.get("ok", false))
				and before_bytes == after_bytes,
			"readonly.save_bytes"
		) and readonly_ok
		_world.queue_free()
		await get_tree().process_frame
	else:
		readonly_ok = _check(false, "world.borrow_failed") and readonly_ok

	panel.queue_free()
	await get_tree().process_frame
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)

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
			"LOANS_EXPORT status=ok checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(copy_ok), _flag(export_ok), _flag(full_ok),
				_flag(escape_ok), _flag(absent_ok), _flag(empty_ok),
				_flag(bounds_ok), _flag(focus_ok), _flag(pad_ok),
				_flag(i18n_ok), _flag(readonly_ok),
			]
		)
		print("LOANS_EXPORT_SMOKE OK")
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("LOANS_EXPORT_FAIL %s" % failure)
		print(
			"LOANS_EXPORT status=failed checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(copy_ok), _flag(export_ok), _flag(full_ok),
				_flag(escape_ok), _flag(absent_ok), _flag(empty_ok),
				_flag(bounds_ok), _flag(focus_ok), _flag(pad_ok),
				_flag(i18n_ok), _flag(readonly_ok),
			]
		)
		get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_checksum()),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.services_checksum()),
		str(core.utilities_checksum()),
		str(core.research_checksum()),
	]
