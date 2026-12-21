extends Node

## Headless contract for the F1 Loans & debt deterministic sort modes
## (docs/57 §5.14, docs/102).
##
## Covers exact Default row order and Copy/Export bytes, Remaining principal /
## Interest-per-day / Payoff day / Original amount ascending numeric order,
## stable loan-index and payload tie-breakers, sorting before the eight-row
## display cap and shared by a11y text plus Copy/Export, focus/pad/keyboard/RTL
## cycling, session-only reset on reveal, empty/unavailable refusals, EN/DE and
## pseudo bounds, photo-mode hiding, and unchanged treasury/save checksums.
##
## Prints:
##   LOANS_SORT status=ok checks=<n> principal=1 interest=1 payoff=1 amount=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1
##   LOANS_SORT_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const LoansPanel = preload("res://loans_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const SORT_MODES := ["default", "balance", "interest", "payoff", "original"]
const NEW_KEYS := [
	"base.ui.debt.sort.default",
	"base.ui.debt.sort.balance",
	"base.ui.debt.sort.interest",
	"base.ui.debt.sort.payoff",
	"base.ui.debt.sort.original",
	"base.ui.debt.sort.label",
	"base.ui.debt.sort.a11y_name",
	"base.ui.debt.sort.desc",
	"base.ui.debt.sort.announce",
	"base.ui.debt.sort.announce_empty",
]

var _checks := 0
var _failures: PackedStringArray = []
var _i18n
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


func _loan(
	index, principal, balance, interest, payoff, payment: float = 100.0
) -> Dictionary:
	return {
		"index": index,
		"principal": principal,
		"balance": balance,
		"rate_per_day": 0.0005,
		"payment_per_day": payment,
		"interest_per_day": interest,
		"next_payment": interest + minf(payment, balance),
		"remaining_days": 100.0,
		"projected_interest": balance * 0.1,
		"total_remaining": balance * 1.1,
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
		"debt": 87_000.0,
		"loan_count": 5,
		"loans": [
			_loan(3, 30_000.0, 7_000.0, 2.5, 120),
			_loan(0, 50_000.0, 40_000.0, 20.0, 200),
			_loan(4, 10_000.0, 25_000.0, 1.0, 400),
			_loan(1, 20_000.0, 5_000.0, 12.5, 80),
			_loan(2, 60_000.0, 10_000.0, 5.0, 150),
		],
	}


func _tie_payload() -> Dictionary:
	var payload := _payload()
	payload["loans"] = [
		_loan(7, 10_000.0, 100.0, 1.0, 10),
		_loan(5, 10_000.0, 100.0, 1.0, 0),
		_loan(6, 10_000.0, 100.0, 1.0, 30),
	]
	payload["loan_count"] = 3
	payload["debt"] = 300.0
	return payload


func _cap_payload() -> Dictionary:
	var loans: Array = []
	var debt := 0.0
	for index in 10:
		var balance := 10_000.0 - float(index) * 100.0
		debt += balance
		loans.append(_loan(
			index, 10_000.0, balance, float(index) + 1.0, 100 + index))
	var payload := _payload()
	payload["loans"] = loans
	payload["loan_count"] = 10
	payload["debt"] = debt
	return payload


func _display_ids(panel) -> Array:
	var ids: Array = []
	for index in panel.row_count():
		ids.append(int(panel.row_data(index).get("index", -1)))
	return ids


func _export_ids(panel) -> Array:
	var ids: Array = []
	var loan_row := str(_i18n.t("base.ui.debt.export.row.loan"))
	for row in panel.export_rows():
		var cells: Array = row
		if str(cells[0]) == loan_row:
			ids.append(int(str(cells[1])))
	return ids


func _sort_labels(panel) -> Dictionary:
	var labels := {}
	var original: String = panel.sort_mode()
	for mode in SORT_MODES:
		panel.select_sort(str(mode), false)
		labels[mode] = panel.sort_text()
	panel.select_sort(original, false)
	return labels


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


func _run() -> void:
	var principal_ok := true
	var interest_ok := true
	var payoff_ok := true
	var amount_ok := true
	var tie_ok := true
	var default_ok := true
	var export_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var export_path := ProjectSettings.globalize_path(
		"user://loans_sort_smoke.tsv")
	var save_before_path := ProjectSettings.globalize_path(
		"user://loans_sort_smoke_before.json")
	var save_after_path := ProjectSettings.globalize_path(
		"user://loans_sort_smoke_after.json")
	for path in [export_path, save_before_path, save_after_path]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)

	MenuSettings.apply_reduced_motion(true)
	_i18n = WorldI18n.new("en")
	var panel = LoansPanel.new()
	panel.name = "LoansSortPanel"
	add_child(panel)
	await get_tree().process_frame
	panel.configure(_i18n)

	# --- Default: exact legacy row order and Copy/Export bytes --------------
	var payload := _payload()
	panel.refresh(payload)
	await get_tree().process_frame
	var default_ids := _display_ids(panel)
	var default_export: String = panel.export_text()
	var default_rows_json := JSON.stringify(panel.export_rows())
	default_ok = _check(
		panel.sort_mode() == "default"
			and default_ids == [3, 0, 4, 1, 2]
			and _export_ids(panel) == [0, 1, 2, 3, 4]
			and panel.sort_text() == "Sort: Default"
			and panel.sort_available()
			and panel.sort_button().focus_mode == Control.FOCUS_ALL
			and panel.sort_button().has_theme_stylebox_override("focus")
			and panel.focus_neighbors_ok(),
		"default.order_bytes_focus_style"
	) and default_ok

	# --- Remaining principal: numeric ascending, shared by export ----------
	principal_ok = _check(panel.select_sort("balance"), "principal.select") \
		and principal_ok
	principal_ok = _check(
		panel.sort_mode() == "balance"
			and _display_ids(panel) == [1, 3, 2, 4, 0]
			and _export_ids(panel) == [1, 3, 2, 4, 0]
			and panel.sort_text() == "Sort: Remaining principal"
			and panel.export_text() != default_export,
		"principal.order_export"
	) and principal_ok
	principal_ok = _check(
		panel.last_announcement_kind() == "sort"
			and panel.last_announcement()
				== "Sorted by Remaining principal. 5 loans."
			and panel.live_region().accessibility_live == 1
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"principal.live"
	) and principal_ok

	# --- Interest/day ------------------------------------------------------
	interest_ok = _check(panel.select_sort("interest"), "interest.select") \
		and interest_ok
	interest_ok = _check(
		panel.sort_mode() == "interest"
			and _display_ids(panel) == [4, 3, 2, 1, 0]
			and _export_ids(panel) == [4, 3, 2, 1, 0]
			and panel.sort_text() == "Sort: Interest/day",
		"interest.order_export"
	) and interest_ok

	# --- Payoff day --------------------------------------------------------
	payoff_ok = _check(panel.select_sort("payoff"), "payoff.select") \
		and payoff_ok
	payoff_ok = _check(
		panel.sort_mode() == "payoff"
			and _display_ids(panel) == [1, 3, 2, 0, 4]
			and _export_ids(panel) == [1, 3, 2, 0, 4]
			and panel.sort_text() == "Sort: Payoff day",
		"payoff.order_export"
	) and payoff_ok

	# --- Original amount ---------------------------------------------------
	amount_ok = _check(panel.select_sort("original"), "amount.select") \
		and amount_ok
	amount_ok = _check(
		panel.sort_mode() == "original"
			and _display_ids(panel) == [4, 1, 3, 0, 2]
			and _export_ids(panel) == [4, 1, 3, 0, 2]
			and panel.sort_text() == "Sort: Original amount",
		"amount.order_export"
	) and amount_ok

	# --- Default restore is byte-identical --------------------------------
	panel.select_sort("default", false)
	default_ok = _check(
		_display_ids(panel) == [3, 0, 4, 1, 2]
			and panel.export_text() == default_export
			and JSON.stringify(panel.export_rows()) == default_rows_json,
		"default.restored_exact"
	) and default_ok

	# --- Stable index tie-breakers and missing values last -----------------
	panel.refresh(_tie_payload())
	panel.select_sort("balance", false)
	tie_ok = _check(_display_ids(panel) == [5, 6, 7], "tie.balance_index") \
		and tie_ok
	panel.select_sort("interest", false)
	tie_ok = _check(_display_ids(panel) == [5, 6, 7], "tie.interest_index") \
		and tie_ok
	panel.select_sort("original", false)
	tie_ok = _check(_display_ids(panel) == [5, 6, 7], "tie.amount_index") \
		and tie_ok
	panel.select_sort("payoff", false)
	tie_ok = _check(
		_display_ids(panel) == [7, 6, 5] and _export_ids(panel) == [7, 6, 5],
		"tie.payoff_missing_last"
	) and tie_ok

	# --- Sort runs before the eight-row display cap ------------------------
	panel.refresh(_cap_payload())
	panel.select_sort("balance", false)
	principal_ok = _check(
		panel.row_count() == 10
			and int(panel.row_data(0).get("index", -1)) == 9
			and int(panel.row_data(9).get("index", -1)) == 0
			and panel.row_text(0).contains(
				_i18n.format_float(9_100.0, 2))
			and _export_ids(panel).size() == 10
			and int(_export_ids(panel)[0]) == 9,
		"principal.cap_after_sort"
	) and principal_ok

	# --- Focus ring, keyboard, pad, RTL, pointer ---------------------------
	panel.refresh(payload)
	await get_tree().process_frame
	focus_ok = _check(
		panel.focus_sort() and panel.has_sort_focus()
			and panel.focused_control_id() == "sort"
			and panel.has_action_focus()
			and panel.focused_action() == "sort",
		"focus.sort"
	) and focus_ok
	panel.select_sort("default", false)
	focus_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.sort_mode() == "balance",
		"focus.key_right"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.sort_mode() == "default",
		"focus.key_left"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.sort_mode() == "balance",
		"focus.key_enter"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.sort_mode() == "interest",
		"focus.key_space"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_A) and panel.sort_mode() == "payoff"
			and panel.has_sort_focus(),
		"focus.key_a_retained"
	) and focus_ok
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await get_tree().process_frame
	panel.focus_sort()
	panel.select_sort("default", false)
	focus_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.sort_mode() == "balance",
		"focus.rtl_left_next"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.sort_mode() == "default",
		"focus.rtl_right_prev"
	) and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.sort_mode() == "balance",
		"pad.rtl_left_next"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.sort_mode() == "default",
		"pad.rtl_right_prev"
	) and pad_ok
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await get_tree().process_frame
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.sort_mode() == "balance",
		"pad.accept"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_control_id() == "export",
		"pad.up_to_export"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_control_id() == "sort",
		"pad.export_right_sort"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_control_id() == "copy",
		"pad.down_to_copy"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_control_id() == "borrow",
		"pad.copy_up_borrow_preserved"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_control_id() == "copy",
		"pad.borrow_down_copy_preserved"
	) and pad_ok
	var before_press: String = panel.sort_mode()
	panel.sort_button().pressed.emit()
	pad_ok = _check(
		before_press == "balance" and panel.sort_mode() == "interest"
			and panel.has_sort_focus(),
		"focus.pointer_press"
	) and pad_ok

	# --- Export follows the active sort; invisible states refuse ----------
	panel.refresh(payload)
	panel.select_sort("balance", false)
	var copy_result: Dictionary = panel.copy_loans()
	export_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("text", "")) == panel.export_text()
			and panel.last_copied_text() == panel.export_text()
			and _export_ids(panel) == [1, 3, 2, 4, 0],
		"export.copy_sorted"
	) and export_ok
	var exported: Dictionary = panel.export_loans(export_path)
	export_ok = _check(
		bool(exported.get("ok", false))
			and FileAccess.get_file_as_string(export_path) == panel.export_text()
			and panel.last_exported_text() == panel.export_text(),
		"export.file_sorted"
	) and export_ok
	panel.select_sort("default", false)
	export_ok = _check(
		panel.export_text() == default_export
			and JSON.stringify(panel.export_rows()) == default_rows_json,
		"export.default_restored"
	) and export_ok

	panel.refresh({
		"ok": true, "open": true, "loan_count": 0, "debt": 0.0, "loans": [],
	})
	await get_tree().process_frame
	focus_ok = _check(panel.focus_sort() and panel.has_sort_focus(),
		"focus.empty_sort") and focus_ok
	focus_ok = _check(
		panel.select_sort("balance")
			and panel.last_announcement()
				== "Sorted by Remaining principal. No loans.",
		"focus.empty_announce"
	) and focus_ok
	var empty_copy: Dictionary = panel.copy_loans()
	export_ok = _check(
		not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and panel.status_text() == "No active loans to copy.",
		"export.empty_refusal"
	) and export_ok
	panel.refresh({"ok": false, "error_code": "boom"})
	await get_tree().process_frame
	focus_ok = _check(
		not panel.focus_sort()
			and not panel.select_sort("interest")
			and not panel.cycle_sort()
			and panel.sort_mode() == "default",
		"focus.unavailable_refusal"
	) and focus_ok

	# --- Reveal resets the session mode and stays instant ------------------
	panel.refresh(payload)
	panel.select_sort("payoff", false)
	panel.reveal()
	focus_ok = _check(
		panel.sort_mode() == "default"
			and panel.sort_text() == "Sort: Default"
			and panel.last_reveal_instant(),
		"focus.reveal_reset_instant"
	) and focus_ok

	# --- EN/DE labels, announcements, pseudo bounds ------------------------
	panel.refresh(payload)
	panel.configure(_i18n)
	var en_labels := _sort_labels(panel)
	var en_name: String = panel.sort_a11y_name()
	var en_desc: String = panel.sort_a11y_description()
	_i18n.set_locale("de")
	panel.configure(_i18n)
	panel.refresh(payload)
	var de_labels := _sort_labels(panel)
	var de_name: String = panel.sort_a11y_name()
	var de_desc: String = panel.sort_a11y_description()
	i18n_ok = _check(
		de_labels["default"] == "Sortierung: Standard"
			and de_labels["balance"] == "Sortierung: Restschuld"
			and de_labels["interest"] == "Sortierung: Zins/Tag"
			and de_labels["payoff"] == "Sortierung: Tilgungstag"
			and de_labels["original"] == "Sortierung: Ursprungsbetrag"
			and de_labels != en_labels
			and de_name != en_name and de_desc != en_desc
			and not de_name.contains("!base.ui.")
			and not de_desc.contains("!base.ui."),
		"i18n.de_labels"
	) and i18n_ok
	panel.select_sort("balance")
	i18n_ok = _check(
		panel.last_announcement_kind() == "sort"
			and panel.last_announcement()
				== "Sortiert nach Restschuld. 5 Kredite."
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"i18n.de_announce"
	) and i18n_ok
	var parity_ok := true
	for key in NEW_KEYS:
		var raw_en: String = str(_i18n.raw(str(key), "en"))
		var raw_de: String = str(_i18n.raw(str(key), "de"))
		if raw_en.is_empty() or raw_de.is_empty() or raw_en == raw_de:
			parity_ok = false
		if _pseudo_text(raw_en).length() > A11Y_NAME_LIMIT:
			parity_ok = false
	i18n_ok = _check(parity_ok, "i18n.keys_parity_pseudo_fit") and i18n_ok
	_i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.debt.sort."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	_i18n.set_override_table(pseudo_table)
	panel.configure(_i18n)
	panel.refresh(payload)
	panel.select_sort("payoff")
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_sort: Dictionary = pseudo_snapshot.get("sort", {})
	i18n_ok = _check(
		panel.sort_text().contains("«")
			and panel.sort_a11y_name().contains("«")
			and panel.sort_a11y_description().contains("«")
			and panel.last_announcement().contains("«")
			and str(pseudo_sort.get("mode", "")) == "payoff"
			and str(pseudo_sort.get("text", "")).contains("«")
			and str(pseudo_sort.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_sort.get("description", "")).length() <= A11Y_DESC_LIMIT
			and panel.sort_text().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_description().length() <= A11Y_DESC_LIMIT
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and not panel.sort_text().contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	_i18n.set_override_table({})
	_i18n.set_locale("en")
	panel.configure(_i18n)
	panel.refresh(payload)

	# --- Real world: photo hiding, reveal reset, readonly checksums --------
	var reduced_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world._add_road(180, 125, 200, 125)
	var borrowed: Dictionary = _world.core.economy_borrow(SEED, 50_000.0)
	readonly_ok = _check(bool(borrowed.get("ok", false)), "world.borrow") \
		and readonly_ok
	if bool(borrowed.get("ok", false)):
		_world._toggle_dashboard()
		_world._update_dashboard()
		await get_tree().process_frame
		var world_panel = _world.loans_panel
		var checks_before := _checksums(_world.core)
		var economy_before := str(_world.core.economy_checksum())
		var state_before: Dictionary = _world.core.economy_state()
		var saved: Dictionary = _world.core.world_save(save_before_path)
		var bytes_before := FileAccess.get_file_as_bytes(save_before_path)
		readonly_ok = _check(
			bool(saved.get("ok", false))
				and FileAccess.file_exists(save_before_path)
				and world_panel.sort_mode() == "default",
			"world.save_fixture"
		) and readonly_ok
		world_panel.focus_sort()
		readonly_ok = _check(
			world_panel.has_sort_focus()
				and world_panel.handle_pad("ui_right")
				and world_panel.sort_mode() == "balance",
			"world.pad_sort"
		) and readonly_ok
		_world._toggle_photo_mode()
		await get_tree().process_frame
		readonly_ok = _check(
			not world_panel.is_visible_in_tree()
				and not world_panel.select_sort("interest")
				and world_panel.sort_mode() == "balance",
			"world.photo_hides_refuses"
		) and readonly_ok
		_world._toggle_photo_mode()
		await get_tree().process_frame
		_world._update_dashboard()
		readonly_ok = _check(
			world_panel.sort_mode() == "balance",
			"world.refresh_keeps_sort"
		) and readonly_ok
		_world._toggle_dashboard()
		_world._toggle_dashboard()
		await get_tree().process_frame
		readonly_ok = _check(
			world_panel.sort_mode() == "default",
			"world.reveal_resets_sort"
		) and readonly_ok
		readonly_ok = _check(
			_checksums(_world.core) == checks_before
				and str(_world.core.economy_checksum()) == economy_before
				and _world.core.economy_state() == state_before,
			"readonly.world_state"
		) and readonly_ok
		var saved_after: Dictionary = _world.core.world_save(save_after_path)
		readonly_ok = _check(
			bool(saved_after.get("ok", false))
				and FileAccess.get_file_as_bytes(save_after_path) == bytes_before,
			"readonly.save_bytes"
		) and readonly_ok
	_world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)

	panel.queue_free()
	await get_tree().process_frame
	for path in [export_path, save_before_path, save_after_path]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	_report(
		principal_ok, interest_ok, payoff_ok, amount_ok, tie_ok, default_ok,
		export_ok, focus_ok, pad_ok, i18n_ok, readonly_ok)


func _report(
	principal_ok: bool, interest_ok: bool, payoff_ok: bool, amount_ok: bool,
	tie_ok: bool, default_ok: bool, export_ok: bool, focus_ok: bool,
	pad_ok: bool, i18n_ok: bool, readonly_ok: bool
) -> void:
	var flags := {
		"principal": principal_ok, "interest": interest_ok,
		"payoff": payoff_ok, "amount": amount_ok, "tie": tie_ok,
		"default": default_ok, "export": export_ok, "focus": focus_ok,
		"pad": pad_ok, "i18n": i18n_ok, "readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"LOANS_SORT status=ok checks=%d principal=%d interest=%d payoff=%d amount=%d tie=%d default=%d export=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(principal_ok), _flag(interest_ok),
				_flag(payoff_ok), _flag(amount_ok), _flag(tie_ok),
				_flag(default_ok), _flag(export_ok), _flag(focus_ok),
				_flag(pad_ok), _flag(i18n_ok), _flag(readonly_ok),
			]
		)
		print("LOANS_SORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("LOANS_SORT_FAIL %s" % failure)
	print(
		"LOANS_SORT status=failed checks=%d principal=%d interest=%d payoff=%d amount=%d tie=%d default=%d export=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks, _flag(principal_ok), _flag(interest_ok),
			_flag(payoff_ok), _flag(amount_ok), _flag(tie_ok),
			_flag(default_ok), _flag(export_ok), _flag(focus_ok),
			_flag(pad_ok), _flag(i18n_ok), _flag(readonly_ok),
		]
	)
	print("LOANS_SORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0
