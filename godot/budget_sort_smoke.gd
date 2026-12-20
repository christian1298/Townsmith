extends Node

## Headless contract for deterministic, focusable F1 Budget breakdown sort
## modes (Default, Name, Amount) layered on the read-only monthly ledger.
##
## Covers exact Default canonical row order/headers, localized Name order
## (case-insensitive, key tie), Amount absolute descending with zero valid and
## unavailable rows last (key tie), refresh preserving mode/re-sorting/focus,
## accordion/contributor preservation, Copy/Export TSV staying full-model
## canonical order independent of sort, standalone + world focus/pad/keyboard
## cycling, dashboard open/close reset, photo-mode hide/refusal, EN/DE/pseudo
## bounded a11y, and unchanged bridge stores/checksums/save bytes.
##
## Prints exactly:
##   BUDGET_SORT status=ok checks=<n> default=1 name=1 amount=1 tie=1 export=1 persist=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const BudgetBreakdown = preload("res://budget_breakdown.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const SEED := 2026
const EXPORT_DIR := "user://budget_sort_smoke_exports"
const SAVE_DIR := "user://budget_sort_smoke_save"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_LIVE_LIMIT := 160

const ALL_KEYS := [
	"resident_tax", "business_tax", "settlement_tax", "refunds",
	"wages", "building_upkeep", "utility_upkeep", "service_funding",
	"loan_service", "construction",
	"zone_residential", "zone_commercial", "zone_industrial",
]
const VISUAL_DEFAULT := [
	"resident_tax", "business_tax", "settlement_tax", "refunds",
	"zone_residential", "zone_commercial", "zone_industrial",
	"wages", "building_upkeep", "utility_upkeep", "service_funding",
	"loan_service", "construction",
]
const AMOUNT_ORDER := [
	"wages", "building_upkeep",
	"business_tax", "resident_tax", "service_funding", "zone_residential",
	"utility_upkeep", "loan_service",
	"settlement_tax", "zone_commercial",
	"construction", "refunds", "zone_industrial",
]
const NAME_EN_ORDER := [
	"building_upkeep", "business_tax", "zone_commercial", "construction",
	"zone_industrial", "loan_service", "refunds", "resident_tax",
	"zone_residential", "service_funding", "settlement_tax",
	"utility_upkeep", "wages",
]
const NAME_DE_ORDER := [
	"construction", "service_funding", "resident_tax", "building_upkeep",
	"business_tax", "zone_commercial", "zone_industrial", "loan_service",
	"wages", "refunds", "settlement_tax", "utility_upkeep",
	"zone_residential",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var default_ok := true
	var name_ok := true
	var amount_ok := true
	var tie_ok := true
	var export_ok := true
	var persist_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	MenuSettings.apply_reduced_motion(true)
	_remove_dir(EXPORT_DIR)
	_remove_dir(SAVE_DIR)

	var i18n = WorldI18n.new("en")
	var host := Control.new()
	host.name = "BudgetSortHost"
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(host)
	var panel = BudgetBreakdown.new()
	panel.name = "BudgetSortPanel"
	panel.size = Vector2(520.0, 900.0)
	host.add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	panel.set_export_dir(EXPORT_DIR)

	# --- Default canonical order/headers and model header/state --------------
	var fixture := _fixture()
	var first: Dictionary = panel.refresh(fixture)
	var baseline_export: String = panel.export_text()
	var baseline_rows_json := JSON.stringify(panel.export_rows())
	var baseline_total: String = panel.total_text()
	var baseline_period: String = panel.period_text()
	default_ok = _check(panel.sort_mode() == "default", "default.mode") and default_ok
	default_ok = _check(panel.rows().size() == 13, "default.row_count") and default_ok
	default_ok = _check(panel.displayed_keys() == ALL_KEYS, "default.canonical_order") and default_ok
	default_ok = _check(_visual_keys(panel) == VISUAL_DEFAULT, "default.visual_order") and default_ok
	default_ok = _check(
		panel._income_header.visible and panel._expense_header.visible,
		"default.headers_visible"
	) and default_ok
	default_ok = _check(panel.sort_text() == "Sort: Default", "default.sort_label") and default_ok
	default_ok = _check(panel.sort_button().focus_mode == Control.FOCUS_ALL, "default.sort_focusable") and default_ok
	default_ok = _check(
		panel.row_text("resident_tax").contains("Resident tax")
			and panel.row_text("resident_tax").contains("+100")
			and panel.row_text("wages").contains("-500"),
		"default.row_texts"
	) and default_ok
	default_ok = _check(
		baseline_total.contains("-815") and baseline_period.contains("day 11 of 30"),
		"default.total_period"
	) and default_ok
	default_ok = _check(panel.row_text("refunds").contains("—"), "default.missing_dash") and default_ok
	default_ok = _check(panel.row_text("zone_industrial").contains("—"), "default.missing_zone_dash") and default_ok
	default_ok = _check(
		panel.row_text("settlement_tax").contains(": 0")
			and not panel.row_text("settlement_tax").contains("—"),
		"default.zero_is_valid"
	) and default_ok
	default_ok = _check(
		panel.row_a11y_name("resident_tax").length() <= A11Y_NAME_LIMIT
			and panel.row_a11y_description("resident_tax").length() <= A11Y_DESC_LIMIT,
		"default.a11y_bounds"
	) and default_ok
	default_ok = _check(
		panel.export_rows().size() == 16
			and panel.contributor_row_count() == 3
			and baseline_export.contains("Contributor\tutility_upkeep")
			and baseline_export.contains("Contributor\tservice_funding"),
		"default.export_fixture"
	) and default_ok
	default_ok = _check(str(first.get("sort", "")) == "default", "default.state_sort") and default_ok
	default_ok = _check(
		panel.focus_style_present() and panel.focus_neighbors_ok()
			and not UiMotion.is_active(panel),
		"default.focus_ring_and_no_tween"
	) and default_ok

	# Expand a row before sorting: expansion/contributors survive every reorder.
	panel.toggle("utility_upkeep")
	var utility_contributors: PackedStringArray = panel.contributor_texts("utility_upkeep")
	default_ok = _check(
		panel.is_expanded("utility_upkeep") and utility_contributors.size() == 2
			and " ".join(utility_contributors).contains("Power #7")
			and " ".join(utility_contributors).contains("Water #3"),
		"default.contributors"
	) and default_ok

	# --- Name: localized ascending, case-insensitive, key tie ---------------
	name_ok = _check(panel.select_sort("name"), "name.select") and name_ok
	name_ok = _check(panel.sort_mode() == "name", "name.mode") and name_ok
	name_ok = _check(panel.displayed_keys() == NAME_EN_ORDER, "name.en_order") and name_ok
	name_ok = _check(_visual_keys(panel) == NAME_EN_ORDER, "name.visual_order") and name_ok
	name_ok = _check(
		not panel._income_header.visible and not panel._expense_header.visible,
		"name.headers_hidden"
	) and name_ok
	name_ok = _check(panel.sort_text() == "Sort: Name", "name.label") and name_ok
	name_ok = _check(
		panel.last_announcement_kind() == "sort"
			and panel.last_announcement() == "Sorted by Name. 13 rows."
			and panel.live_label().accessibility_live == 1
			and panel.live_label().accessibility_description.length() <= A11Y_LIVE_LIMIT,
		"name.announce"
	) and name_ok
	name_ok = _check(
		panel.total_text() == baseline_total and panel.period_text() == baseline_period,
		"name.header_totals_preserved"
	) and name_ok
	name_ok = _check(
		panel.is_expanded("utility_upkeep")
			and panel.contributor_texts("utility_upkeep") == utility_contributors,
		"name.contributors_preserved"
	) and name_ok
	name_ok = _check(panel.export_text() == baseline_export, "name.export_unchanged") and name_ok

	# Ties on identical localized labels fall back to stable row key ascending.
	i18n.set_override_table({
		"base.ui.budget.category.construction": "Same",
		"base.ui.budget.category.refunds": "Same",
		"base.ui.budget.category.wages": "Same",
	})
	panel.configure(i18n)
	name_ok = _check(panel.sort_mode() == "name", "name.configure_preserves") and name_ok
	var tie_order: Array = panel.displayed_keys()
	tie_ok = _check(
		int(tie_order.find("construction")) < int(tie_order.find("refunds"))
			and int(tie_order.find("refunds")) < int(tie_order.find("wages")),
		"tie.name_key_order"
	) and tie_ok
	i18n.set_override_table({})
	panel.configure(i18n)
	name_ok = _check(panel.displayed_keys() == NAME_EN_ORDER, "name.override_restored") and name_ok

	# --- Amount: absolute descending, zero valid, unavailable last ----------
	amount_ok = _check(panel.select_sort("amount"), "amount.select") and amount_ok
	amount_ok = _check(panel.sort_mode() == "amount", "amount.mode") and amount_ok
	amount_ok = _check(panel.displayed_keys() == AMOUNT_ORDER, "amount.order") and amount_ok
	amount_ok = _check(_visual_keys(panel) == AMOUNT_ORDER, "amount.visual_order") and amount_ok
	amount_ok = _check(panel.sort_text() == "Sort: Amount", "amount.label") and amount_ok
	amount_ok = _check(
		panel.last_announcement() == "Sorted by Amount. 13 rows."
			and panel.last_announcement_kind() == "sort",
		"amount.announce"
	) and amount_ok
	amount_ok = _check(
		panel.row_text("settlement_tax").contains(": 0")
			and panel.row_text("refunds").contains("—")
			and panel.row_text("construction").contains("—"),
		"amount.zero_and_missing_rendering"
	) and amount_ok
	amount_ok = _check(
		int(panel.displayed_keys().find("settlement_tax"))
			< int(panel.displayed_keys().find("construction"))
			and int(panel.displayed_keys().find("zone_commercial"))
			< int(panel.displayed_keys().find("zone_industrial")),
		"amount.zero_before_missing"
	) and amount_ok
	amount_ok = _check(
		panel.total_text() == baseline_total and panel.period_text() == baseline_period,
		"amount.header_totals_preserved"
	) and amount_ok
	amount_ok = _check(
		panel.is_expanded("utility_upkeep")
			and panel.contributor_texts("utility_upkeep") == utility_contributors,
		"amount.contributors_preserved"
	) and amount_ok
	amount_ok = _check(panel.export_text() == baseline_export, "amount.export_unchanged") and amount_ok
	# Absolute ties (100 group, 0 group, unavailable group) all key ascending.
	tie_ok = _check(
		int(panel.displayed_keys().find("business_tax"))
				< int(panel.displayed_keys().find("resident_tax"))
			and int(panel.displayed_keys().find("resident_tax"))
				< int(panel.displayed_keys().find("service_funding"))
			and int(panel.displayed_keys().find("service_funding"))
				< int(panel.displayed_keys().find("zone_residential"))
			and int(panel.displayed_keys().find("settlement_tax"))
				< int(panel.displayed_keys().find("zone_commercial"))
			and int(panel.displayed_keys().find("construction"))
				< int(panel.displayed_keys().find("refunds"))
			and int(panel.displayed_keys().find("refunds"))
				< int(panel.displayed_keys().find("zone_industrial")),
		"tie.amount_key_order"
	) and tie_ok

	# --- Export/Copy stay canonical full-model TSV independent of sort ------
	export_ok = _check(panel.export_text() == baseline_export, "export.text_canonical") and export_ok
	export_ok = _check(
		JSON.stringify(panel.export_rows()) == baseline_rows_json
			and panel.contributor_row_count() == 3,
		"export.rows_canonical"
	) and export_ok
	panel.toggle("utility_upkeep")
	export_ok = _check(
		panel.export_text() == baseline_export,
		"export.collapsed_canonical"
	) and export_ok
	panel.toggle("utility_upkeep")
	panel.set_export_dir(EXPORT_DIR)
	var baseline_export_result: Dictionary = panel.export_budget()
	var export_abs := ProjectSettings.globalize_path(panel.export_path())
	export_ok = _check(
		bool(baseline_export_result.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == baseline_export,
		"export.file_canonical"
	) and export_ok
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_budget()
	export_ok = _check(
		panel.copy_requests() == copy_before + 1
			and bool(copy_result.get("ok", false))
			and str(copy_result.get("text", "")) == baseline_export,
		"export.copy_canonical"
	) and export_ok
	for mode in ["default", "name", "amount"]:
		panel.select_sort(mode, false)
		panel.export_budget()
		export_ok = _check(
			panel.export_text() == baseline_export
				and JSON.stringify(panel.export_rows()) == baseline_rows_json
				and FileAccess.get_file_as_string(export_abs) == baseline_export,
			"export.mode_%s_unchanged" % mode
		) and export_ok

	# --- Focus preservation across mode changes and refresh -----------------
	for row in panel.rows():
		row.release_focus()
	panel.select_sort("default", false)
	focus_ok = _check(panel.focus_sort(), "focus.sort_grab") and focus_ok
	focus_ok = _check(
		panel.has_sort_focus() and panel.has_control_focus()
			and not panel.has_row_focus() and not panel.has_action_focus(),
		"focus.sort_state"
	) and focus_ok
	focus_ok = _check(
		panel.sort_a11y_name() == "Sort budget rows: Default"
			and panel.sort_a11y_description().contains("Left, or Right"),
		"focus.sort_a11y"
	) and focus_ok
	focus_ok = _check(panel.focus_first() and panel.focus_key("service_funding"), "focus.row_service") and focus_ok
	focus_ok = _check(
		panel.focused_index() == ALL_KEYS.find("service_funding"),
		"focus.default_index"
	) and focus_ok
	panel.select_sort("name", false)
	focus_ok = _check(
		panel.has_row_focus()
			and panel.focused_index() == NAME_EN_ORDER.find("service_funding"),
		"focus.name_row_preserved"
	) and focus_ok
	panel.select_sort("amount", false)
	focus_ok = _check(
		panel.has_row_focus()
			and panel.focused_index() == AMOUNT_ORDER.find("service_funding"),
		"focus.amount_row_preserved"
	) and focus_ok
	focus_ok = _check(
		panel.is_expanded("utility_upkeep")
			and panel.contributor_texts("utility_upkeep") == utility_contributors,
		"focus.expanded_preserved"
	) and focus_ok

	# Refresh keeps mode, re-sorts updated amounts, and keeps focused key/state.
	var updated := _fixture(true)
	panel.refresh(updated)
	var updated_amount := [
		"building_upkeep",
		"business_tax", "resident_tax", "service_funding", "zone_residential",
		"utility_upkeep", "loan_service", "wages",
		"settlement_tax", "zone_commercial",
		"construction", "refunds", "zone_industrial",
	]
	persist_ok = _check(panel.sort_mode() == "amount", "persist.refresh_mode") and persist_ok
	persist_ok = _check(panel.displayed_keys() == updated_amount, "persist.refresh_resorted") and persist_ok
	persist_ok = _check(
		panel.has_row_focus()
			and panel.focused_index() == updated_amount.find("service_funding"),
		"persist.refresh_focus_preserved"
	) and persist_ok
	persist_ok = _check(
		panel.is_expanded("utility_upkeep")
			and panel.contributor_texts("utility_upkeep") == utility_contributors,
		"persist.refresh_contributors"
	) and persist_ok
	persist_ok = _check(panel.total_text() != baseline_total, "persist.refresh_total_updated") and persist_ok

	# Unknown modes refused; empty aliases Default; Name DE recomputes localized.
	var before_bogus := panel.sort_mode()
	persist_ok = _check(
		not panel.select_sort("bogus") and panel.sort_mode() == before_bogus,
		"persist.unknown_refused"
	) and persist_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(_fixture())
	persist_ok = _check(panel.sort_mode() == "amount", "persist.locale_keeps_mode") and persist_ok
	panel.select_sort("name", false)
	name_ok = _check(panel.displayed_keys() == NAME_DE_ORDER, "name.de_order") and name_ok
	name_ok = _check(
		panel.row_text("resident_tax").contains("Einwohnersteuer")
			and panel.row_text("wages").contains("Löhne"),
		"name.de_localized_rows"
	) and name_ok

	# Empty/closed models reset Default; open empty model sorts missing rows.
	panel.select_sort("name", false)
	panel.refresh({"ok": true, "open": true, "lines": []})
	default_ok = _check(
		panel.sort_mode() == "name" and panel.total_text().contains("—")
			and panel.row_text("resident_tax").contains("—"),
		"default.empty_open_model"
	) and default_ok
	default_ok = _check(panel.select_sort("amount"), "default.empty_select") and default_ok
	amount_ok = _check(
		panel.displayed_keys() == ["building_upkeep", "business_tax", "construction",
			"loan_service", "refunds", "resident_tax", "service_funding",
			"settlement_tax", "utility_upkeep", "wages", "zone_commercial",
			"zone_industrial", "zone_residential"],
		"amount.empty_all_missing_key_order"
	) and amount_ok
	panel.refresh({"ok": true, "open": false})
	default_ok = _check(
		panel.sort_mode() == "default" and panel.period_text().contains("—")
			and panel.total_text().contains("—")
			and panel.row_text("wages").contains("—"),
		"default.closed_resets"
	) and default_ok
	default_ok = _check(not panel.select_sort("name"), "default.closed_refuses_sort") and default_ok
	focus_ok = _check(not panel.handle_pad("ui_right"), "focus.closed_sort_noop") and focus_ok
	panel.refresh(_fixture())
	default_ok = _check(
		panel.sort_mode() == "default" and panel.displayed_keys() == ALL_KEYS,
		"default.reopen_default"
	) and default_ok
	panel.select_sort("", false)
	default_ok = _check(panel.sort_mode() == "default", "default.empty_alias") and default_ok

	# --- Panel keyboard/pad focus ring --------------------------------------
	pad_ok = _check(panel.focus_sort(), "pad.sort_focus") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.sort_mode() == "name"
			and panel.has_sort_focus(),
		"pad.right_name"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.sort_mode() == "amount",
		"pad.right_amount"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.sort_mode() == "name",
		"pad.left_name"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.sort_mode() == "amount"
			and panel.has_sort_focus(),
		"pad.accept_cycles"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.sort_mode() == "name"
			and panel.handle_key(KEY_RIGHT) and panel.sort_mode() == "amount",
		"pad.key_left_right"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.sort_mode() == "default",
		"pad.key_enter_cycles"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.sort_mode() == "name",
		"pad.key_space_cycles"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_A) and panel.sort_mode() == "amount",
		"pad.key_a_cycles"
	) and pad_ok
	var sort_copy_before: int = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == sort_copy_before + 1,
		"pad.ctrl_c_from_sort"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.has_row_focus()
			and panel.focused_index() == panel.rows().size() - 1,
		"pad.sort_up_to_last_row"
	) and pad_ok
	pad_ok = _check(panel.focus_sort(), "pad.sort_refocus") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_action() == "copy",
		"pad.sort_down_to_copy"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.has_sort_focus(),
		"pad.copy_left_to_sort"
	) and pad_ok
	pad_ok = _check(panel.focus_copy(), "pad.copy_focus") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export",
		"pad.copy_right_export"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.export_left_copy"
	) and pad_ok
	pad_ok = _check(panel.focus_export(), "pad.export_focus") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.has_sort_focus(),
		"pad.export_right_sort"
	) and pad_ok
	pad_ok = _check(
		not panel.handle_pad("ui_cancel"),
		"pad.sort_cancel_passthrough"
	) and pad_ok
	panel.select_sort("name", false)
	panel.sort_button().pressed.emit()
	pad_ok = _check(
		panel.sort_mode() == "amount" and panel.has_sort_focus(),
		"pad.mouse_cycles"
	) and pad_ok

	# --- i18n EN/DE and pseudo bounds ---------------------------------------
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(_fixture())
	panel.select_sort("default", false)
	i18n_ok = _check(
		panel.sort_text() == "Sort: Default"
			and panel.sort_a11y_name() == "Sort budget rows: Default"
			and panel.sort_a11y_description().length() <= A11Y_DESC_LIMIT,
		"i18n.en_sort"
	) and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(_fixture())
	i18n_ok = _check(
		panel.sort_text() == "Sortierung: Standard"
			and panel.sort_a11y_name() == "Budgetzeilen sortieren: Standard",
		"i18n.de_sort_default"
	) and i18n_ok
	panel.select_sort("amount", false)
	i18n_ok = _check(
		panel.sort_text() == "Sortierung: Betrag"
			and panel.sort_mode() == "amount",
		"i18n.de_sort_amount"
	) and i18n_ok
	panel.cycle_sort(1)
	i18n_ok = _check(
		panel.sort_mode() == "default"
			and panel.last_announcement() == "Sortiert nach Standard. 13 Zeilen."
			and not panel.last_announcement().contains("!base.ui."),
		"i18n.de_announce"
	) and i18n_ok

	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.budget"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(_fixture())
	panel.select_sort("name", true)
	var pseudo_snap: Dictionary = panel.accessibility_snapshot()
	i18n_ok = _check(
		str(pseudo_snap.get("sort", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snap.get("sort_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snap.get("sort_text", "")).length() <= A11Y_NAME_LIMIT
			and not str(pseudo_snap.get("sort", "")).contains("!base.ui."),
		"i18n.pseudo_sort_bounds"
	) and i18n_ok
	i18n_ok = _check(
		str(pseudo_snap.get("live", "")).length() <= A11Y_LIVE_LIMIT
			and str(pseudo_snap.get("live_name", "")).length() <= A11Y_NAME_LIMIT
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and panel.live_label().text.length() <= A11Y_LIVE_LIMIT
			and str(pseudo_snap.get("copy_desc", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_snap.get("export_desc", "")).length() <= A11Y_DESC_LIMIT,
		"i18n.pseudo_live_bounds"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(_fixture())
	panel.reset_sort(false)
	i18n_ok = _check(
		panel.sort_mode() == "default" and panel.sort_text() == "Sort: Default",
		"i18n.restore_default"
	) and i18n_ok

	# --- real F1 world wiring, pad/key/photo/reset/readonly -----------------
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var road_added: Dictionary = world._add_road(180, 125, 200, 125)
	pad_ok = _check(bool(road_added.get("ok", false)), "world.road_fixture") and pad_ok
	var save_base := ProjectSettings.globalize_path(SAVE_DIR)
	DirAccess.make_dir_recursive_absolute(save_base)
	var checksums_before := _checksums(world)
	var before_save := save_base.path_join("before.json")
	var saved_before: Dictionary = world.core.world_save(before_save)
	pad_ok = _check(bool(saved_before.get("ok", false)), "world.save_before") and pad_ok
	var before_bytes := FileAccess.get_file_as_string(before_save)
	if world.budget_panel != null:
		world.budget_panel.set_export_dir(EXPORT_DIR)
		if not world.dashboard_visible:
			world._toggle_dashboard()
		await get_tree().process_frame
		pad_ok = _check(world.dashboard_visible, "world.dashboard_open") and pad_ok
		world.budget_panel.refresh(_fixture())
		# Dashboard opens reset sort.
		persist_ok = _check(
			world.budget_panel.sort_mode() == "default",
			"persist.world_open_default"
		) and persist_ok
		pad_ok = _check(world.budget_panel.focus_sort(), "world.focus_sort") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_right")
				and world.budget_panel.sort_mode() == "name"
				and world.budget_panel.has_sort_focus(),
			"world.pad_sort_right"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_right")
				and world.budget_panel.sort_mode() == "amount",
			"world.pad_sort_right_amount"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world.budget_panel.sort_mode() == "name",
			"world.pad_sort_left"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world.budget_panel.sort_mode() == "amount",
			"world.pad_sort_accept"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_down")
				and world.budget_panel.focused_action() == "copy",
			"world.pad_sort_down_copy"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world.budget_panel.has_sort_focus(),
			"world.pad_action_left_sort"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world.budget_panel.has_row_focus()
				and world.budget_panel.focused_index()
					== world.budget_panel.rows().size() - 1,
			"world.pad_sort_up_row"
		) and pad_ok
		# Keyboard path from sort focus: Left/Right/Enter/Space/A, Ctrl+C, Up/Down.
		world.budget_panel.reset_sort(false)
		pad_ok = _check(world.budget_panel.focus_sort(), "world.key_focus_sort") and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(
			world.budget_panel.sort_mode() == "name"
				and world.budget_panel.has_sort_focus(),
			"world.key_right_cycle"
		) and pad_ok
		world._unhandled_input(_key(KEY_LEFT))
		pad_ok = _check(
			world.budget_panel.sort_mode() == "default",
			"world.key_left_cycle"
		) and pad_ok
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world.budget_panel.sort_mode() == "name",
			"world.key_space_cycle"
		) and pad_ok
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(
			world.budget_panel.sort_mode() == "amount",
			"world.key_a_cycle"
		) and pad_ok
		var world_copy_before: int = world.budget_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world.budget_panel.copy_requests() == world_copy_before + 1,
			"world.ctrl_c_from_sort"
		) and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(
			world.budget_panel.sort_mode() == "default",
			"world.key_right_default"
		) and pad_ok
		world._unhandled_input(_key(KEY_DOWN))
		pad_ok = _check(
			world.budget_panel.focused_action() == "copy",
			"world.key_down_copy"
		) and pad_ok
		world._unhandled_input(_key(KEY_UP))
		pad_ok = _check(
			world.budget_panel.has_row_focus(),
			"world.key_up_row"
		) and pad_ok
		# Row expansion path remains Enter/A while sorted.
		var sorted_last_key := str(
			(world.budget_panel.rows()[world.budget_panel.rows().size() - 1] as Button)
				.get_meta("budget_key", "")
		)
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world.budget_panel.is_expanded(sorted_last_key),
			"world.row_accept_expand_sorted"
		) and pad_ok
		world._dispatch_gamepad("ui_accept")
		# Photo mode hides the panel and refuses sort input without mutation.
		world.budget_panel.select_sort("amount", false)
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_enter") and pad_ok
		pad_ok = _check(
			not world.budget_panel.is_visible_in_tree(),
			"world.photo_hides_panel"
		) and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(
			world.budget_panel.sort_mode() == "amount"
				and not world._dispatch_gamepad("ui_right"),
			"world.photo_refuses_sort"
		) and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_exit") and pad_ok
		pad_ok = _check(
			world.budget_panel.is_visible_in_tree()
				and world.budget_panel.sort_mode() == "amount",
			"world.photo_restores_panel"
		) and pad_ok
		# Closing/opening the dashboard resets sort to Default (pad cancel from Sort).
		pad_ok = _check(world.budget_panel.focus_sort(), "world.focus_sort_cancel") and pad_ok
		world._dispatch_gamepad("ui_cancel")
		pad_ok = _check(not world.dashboard_visible, "world.pad_sort_cancel_closes") and pad_ok
		persist_ok = _check(
			world.budget_panel.sort_mode() == "default",
			"persist.world_close_resets"
		) and persist_ok
		world._toggle_dashboard()
		await get_tree().process_frame
		persist_ok = _check(
			world.dashboard_visible and world.budget_panel.sort_mode() == "default",
			"persist.world_reopen_default"
		) and persist_ok
		world.budget_panel.refresh(_fixture())
		world.budget_panel.select_sort("name", false)
		world.budget_panel.refresh(_fixture())
		persist_ok = _check(
			world.budget_panel.sort_mode() == "name"
				and world.budget_panel.displayed_keys() == NAME_EN_ORDER,
			"persist.world_refresh_keeps_sort"
		) and persist_ok
		# Restore Default before save comparison.
		world.budget_panel.reset_sort(false)
		pad_ok = _check(
			not UiMotion.is_active(world.budget_panel),
			"world.reduced_motion"
		) and pad_ok
	else:
		pad_ok = _check(false, "world.budget_panel_present") and pad_ok
	var checksums_after := _checksums(world)
	var after_save := save_base.path_join("after.json")
	var saved_after: Dictionary = world.core.world_save(after_save)
	readonly_ok = _check(
		checksums_before == checksums_after
			and bool(saved_after.get("ok", false))
			and before_bytes == FileAccess.get_file_as_string(after_save),
		"readonly.world_unchanged"
	) and readonly_ok
	# Repeated sort/copy/export leaves export bytes and rows deterministic.
	panel.refresh(_fixture())
	var snap_export := panel.export_text()
	var snap_rows := JSON.stringify(panel.export_rows())
	for mode in ["default", "name", "amount", "name", "default"]:
		panel.select_sort(mode, false)
		panel.copy_budget()
		panel.export_budget()
	readonly_ok = _check(
		panel.export_text() == snap_export
			and JSON.stringify(panel.export_rows()) == snap_rows
			and FileAccess.get_file_as_string(export_abs) == snap_export,
		"readonly.panel_deterministic"
	) and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	panel.queue_free()
	host.queue_free()
	_remove_dir(EXPORT_DIR)
	_remove_dir(SAVE_DIR)
	MenuSettings.apply_reduced_motion(false)

	var flags := {
		"default": default_ok,
		"name": name_ok,
		"amount": amount_ok,
		"tie": tie_ok,
		"export": export_ok,
		"persist": persist_ok,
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
			"BUDGET_SORT status=ok checks=%d default=1 name=1 amount=1 tie=1 export=1 persist=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("BUDGET_SORT_FAIL %s" % failure)
		print(
			"BUDGET_SORT status=failed checks=%d default=%d name=%d amount=%d tie=%d export=%d persist=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(default_ok),
				_flag(name_ok),
				_flag(amount_ok),
				_flag(tie_ok),
				_flag(export_ok),
				_flag(persist_ok),
				_flag(focus_ok),
				_flag(pad_ok),
				_flag(i18n_ok),
				_flag(readonly_ok),
			]
		)
		get_tree().quit(1)


func _fixture(updated: bool = false) -> Dictionary:
	var wages_amount := 50.0 if updated else 500.0
	var building_amount := 900.0 if updated else 250.0
	return {
		"ok": true,
		"open": true,
		"complete": false,
		"period": {"month_days": 30, "day_of_month": 11, "days_elapsed": 10.5},
		"lines": [
			{"category": "resident_tax", "kind": "income", "available": true, "amount": 100.0, "contributors": []},
			{"category": "business_tax", "kind": "income", "available": true, "amount": 100.0, "contributors": []},
			{"category": "settlement_tax", "kind": "income", "available": true, "amount": 0.0, "contributors": []},
			{"category": "refunds", "kind": "income", "available": false, "contributors": []},
			{"category": "wages", "kind": "expense", "available": true, "amount": wages_amount, "contributors": []},
			{"category": "building_upkeep", "kind": "expense", "available": true, "amount": building_amount, "contributors": []},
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
				"amount": 100.0,
				"contributors": [
					{"id": 9, "label": "school", "amount": 100.0},
				],
			},
			{"category": "loan_service", "kind": "expense", "available": true, "amount": 75.0, "contributors": []},
			{"category": "construction", "kind": "expense", "available": false, "contributors": []},
		],
		"zones_available": true,
		"zone_residential": 100.0,
		"zone_commercial": 0.0,
		"income_total": 200.0,
		"expense_total": 1015.0,
		"total": -815.0,
	}


func _visual_keys(panel) -> Array:
	var keys: Array = []
	for child in panel._rows_box.get_children():
		if not (child is VBoxContainer):
			continue
		for sub in child.get_children():
			if sub is Button and sub.has_meta("budget_key"):
				keys.append(str(sub.get_meta("budget_key", "")))
				break
	return keys


func _flag(value: bool) -> int:
	return 1 if value else 0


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
