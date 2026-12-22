extends Control

## Headless contract for the advisor history Sort control (docs/57 §5.14,
## docs/102).
##
## Drives the real `advisor_panel.gd` history block and the
## `advisor_history.gd` sort model:
##   default - stored newest-first order and byte-identical Copy/Export
##   newest  - simulated day/time descending, unstamped last, sequence tie
##   oldest  - simulated day/time ascending, unstamped last, sequence tie
##   severity- critical -> warning -> info -> unknown, newest-first tie
##   advisor - advisor code ascending, newest-first tie
##   name    - localized title, then code, then newest-first
##   tie     - equal stamps/titles keep the stored sequence, never hash order
##   display - the four-row visible slice follows the active order
##   export  - Copy/Export keep the full modeled set in the active order
##   focus   - Sort joins the history ring (rows -> Clear -> Sort -> Copy ->
##             Export), stays focusable, and refuses while empty/hidden
##   pad     - D-pad Left/Right/Accept and Enter/Space/A/Left/Right
##   i18n    - EN/DE labels differ with no raw keys; pseudo a11y/live bounded
##   readonly- sorting never mutates entries, panel state, or the profile file
##
## Prints:
##   ADVISOR_HISTORY_SORT status=ok checks=<n> default=1 newest=1 oldest=1 severity=1 advisor=1 name=1 tie=1 display=1 export=1 focus=1 pad=1 i18n=1 readonly=1

const WorldI18n = preload("res://world_i18n.gd")
const AdvisorPanel = preload("res://advisor_panel.gd")
const AdvisorHistory = preload("res://advisor_history.gd")
const MenuSettings = preload("res://menu_settings.gd")

const COL_KEY := 1
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 160
const A11Y_LIVE_LIMIT := 80
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

## Seeded stored order (index = newest-first sequence). Deliberate ties:
## 1/5 share a critical rank and simulated stamp, 2/1 share the title "Alpha".
const SEEDED_KEYS := [
	"city.water_shortage|warning|utility_lines",
	"city.power_shortage|critical|utility_lines",
	"city.no_roads|info|overlay:demand_hints",
	"city.unhappy|warning|panel:land_value",
	"city.vacant_homes|warning|focus_placement:3",
	"city.budget_deficit|critical|budget_row:resident_tax",
	"city.healthy|info|none",
]
const SEEDED_META := [
	["ack", 5, "10:00"],
	["dismiss", 5, "09:00"],
	["ack", 4, "23:59"],
	["dismiss", -1, ""],
	["ack", 3, "08:00"],
	["ack", 5, "09:00"],
	["dismiss", 1, "00:05"],
]
const DEFAULT_ORDER := [0, 1, 2, 3, 4, 5, 6]
const NEWEST_ORDER := [0, 1, 5, 2, 4, 6, 3]
const OLDEST_ORDER := [6, 4, 2, 1, 5, 0, 3]
const SEVERITY_ORDER := [1, 5, 0, 4, 3, 2, 6]
const ADVISOR_ORDER := [5, 6, 2, 1, 3, 4, 0]
const NAME_ORDER := [2, 1, 4, 5, 6, 3, 0]
const NAME_OVERRIDES := {
	"base.advisor.city.water_shortage.title": "Zulu",
	"base.advisor.city.power_shortage.title": "Alpha",
	"base.advisor.city.no_roads.title": "Alpha",
	"base.advisor.city.unhappy.title": "Mike",
	"base.advisor.city.vacant_homes.title": "Bravo",
	"base.advisor.city.budget_deficit.title": "Charlie",
	"base.advisor.city.healthy.title": "Delta",
}

var _checks := 0
var _failures: PackedStringArray = []
var _panel
var _i18n
var _seeded: Array = []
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


func _accept_clipboard(text: String) -> bool:
	_clipboard_text = text
	return true


func _seed_key(index: int) -> String:
	return str((_seeded[int(index)] as Dictionary).get("key", ""))


func _ordered_keys(order: Array) -> Array:
	var keys: Array = []
	for index in order:
		keys.append(_seed_key(int(index)))
	return keys


func _export_keys() -> Array:
	var keys: Array = []
	for row in _panel.history_export_rows():
		keys.append(str((row as Array)[COL_KEY]))
	return keys


func _model_keys() -> Array:
	var keys: Array = []
	for entry in _panel.history_export_model().ordered_entries():
		keys.append(str((entry as Dictionary).get("key", "")))
	return keys


func _displayed_keys() -> Array:
	var keys: Array = []
	for index in _panel.history_visible_count():
		keys.append(_panel.history_row_key(index))
	return keys


func _seed_history() -> void:
	_seeded = []
	for index in SEEDED_KEYS.size():
		var meta: Array = SEEDED_META[index]
		_seeded.append(AdvisorHistory.entry_for(
			str(meta[0]), str(SEEDED_KEYS[index]), int(meta[1]), str(meta[2])
		))
	var saved: Dictionary = AdvisorHistory.save_state(
		[], _seeded, _panel.history_path(), []
	)
	_panel.reload_history()
	_panel.refresh([], {})
	_check(
		bool(saved.get("ok", false))
			and _panel.history_count() == SEEDED_KEYS.size(),
		"seed.saved"
	)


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


func _run() -> void:
	var default_ok := true
	var newest_ok := true
	var oldest_ok := true
	var severity_ok := true
	var advisor_ok := true
	var name_ok := true
	var tie_ok := true
	var display_ok := true
	var export_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	MenuSettings.apply_reduced_motion(true)
	_i18n = WorldI18n.new("en")
	_panel = AdvisorPanel.new()
	_panel.name = "AdvisorHistorySortPanel"
	add_child(_panel)
	await get_tree().process_frame
	_panel.configure(_i18n)
	_panel.clear_history()
	_panel.reload_history()
	_panel.refresh([], {})
	default_ok = _check(
		_panel.history_count() == 0
			and _panel.history_ring_size() == 1
			and not _panel.history_sort_available()
			and _panel.history_sort_button().disabled
			and _panel.history_sort_button().focus_mode == Control.FOCUS_NONE
			and not _panel.focus_history_sort()
			and not _panel.cycle_history_sort(1)
			and _panel.history_sort_mode() == "default",
		"default.empty_refuses"
	) and default_ok
	_seed_history()

	# --- Default: stored order, label, and byte-identical export -----------
	var baseline_export: String = _panel.history_export_text()
	default_ok = _check(_panel.history_sort_mode() == "default", "default.mode") and default_ok
	default_ok = _check(_export_keys() == _ordered_keys(DEFAULT_ORDER), "default.order") and default_ok
	default_ok = _check(_model_keys() == _ordered_keys(DEFAULT_ORDER), "default.model_order") and default_ok
	default_ok = _check(_panel.history_sort_text() == "Sort: Default", "default.label") and default_ok
	default_ok = _check(
		_panel.history_sort_button().focus_mode == Control.FOCUS_ALL
			and _panel.history_sort_button().visible,
		"default.focusable"
	) and default_ok
	default_ok = _check(
		_panel.history_export_text() == baseline_export
			and _panel.history_export_rows().size() == SEEDED_KEYS.size(),
		"default.export_bytes"
	) and default_ok
	_check(_panel.select_history_sort("bogus") == false, "default.unknown_refused")

	# --- Newest / Oldest: stamps first, unstamped last, sequence tie -------
	newest_ok = _check(_panel.select_history_sort("newest", true), "newest.select") and newest_ok
	newest_ok = _check(_export_keys() == _ordered_keys(NEWEST_ORDER), "newest.order") and newest_ok
	newest_ok = _check(_panel.history_sort_text() == "Sort: Newest first", "newest.label") and newest_ok
	newest_ok = _check(
		_panel.live_text() == "Sorted by Newest first. 7 history rows."
			and _panel.live_text().length() <= A11Y_LIVE_LIMIT,
		"newest.announce"
	) and newest_ok
	oldest_ok = _check(_panel.select_history_sort("oldest", true), "oldest.select") and oldest_ok
	oldest_ok = _check(_export_keys() == _ordered_keys(OLDEST_ORDER), "oldest.order") and oldest_ok
	oldest_ok = _check(_panel.history_sort_text() == "Sort: Oldest first", "oldest.label") and oldest_ok
	oldest_ok = _check(
		_panel.live_text() == "Sorted by Oldest first. 7 history rows.",
		"oldest.announce"
	) and oldest_ok

	# --- Severity: attention-first ranks, newest-first tie -----------------
	severity_ok = _check(_panel.select_history_sort("severity"), "severity.select") and severity_ok
	severity_ok = _check(_export_keys() == _ordered_keys(SEVERITY_ORDER), "severity.order") and severity_ok
	severity_ok = _check(_panel.history_sort_text() == "Sort: Severity", "severity.label") and severity_ok
	severity_ok = _check(
		_export_keys()[0] == _seed_key(1), "severity.critical_first"
	) and severity_ok

	# --- Advisor: code ascending ------------------------------------------
	advisor_ok = _check(_panel.select_history_sort("advisor"), "advisor.select") and advisor_ok
	advisor_ok = _check(_export_keys() == _ordered_keys(ADVISOR_ORDER), "advisor.order") and advisor_ok
	advisor_ok = _check(_panel.history_sort_text() == "Sort: Advisor", "advisor.label") and advisor_ok
	advisor_ok = _check(
		_export_keys()[0] == _seed_key(5), "advisor.code_first"
	) and advisor_ok

	# --- Name: localized title, then code ----------------------------------
	_i18n.set_override_table(NAME_OVERRIDES)
	_panel.configure(_i18n)
	name_ok = _check(_panel.select_history_sort("name"), "name.select") and name_ok
	name_ok = _check(_export_keys() == _ordered_keys(NAME_ORDER), "name.order") and name_ok
	name_ok = _check(_panel.history_sort_text() == "Sort: Name", "name.label") and name_ok
	name_ok = _check(
		_export_keys().find(_seed_key(2)) < _export_keys().find(_seed_key(1)),
		"name.code_tie"
	) and name_ok
	_i18n.set_override_table({})
	_panel.configure(_i18n)
	name_ok = _check(
		_panel.history_sort_mode() == "name", "name.configure_preserves"
	) and name_ok

	# --- Tie determinism: repeated selection never reshuffles --------------
	tie_ok = _check(
		_panel.select_history_sort("newest", false)
			and _export_keys() == _ordered_keys(NEWEST_ORDER)
			and _export_keys().find(_seed_key(1)) < _export_keys().find(_seed_key(5))
			and _export_keys()[_export_keys().size() - 1] == _seed_key(3),
		"tie.newest_stamp_sequence"
	) and tie_ok
	tie_ok = _check(
		_panel.select_history_sort("oldest", false)
			and _export_keys() == _ordered_keys(OLDEST_ORDER)
			and _export_keys().find(_seed_key(1)) < _export_keys().find(_seed_key(5)),
		"tie.oldest_stamp_sequence"
	) and tie_ok
	var first_newest: Array = _export_keys() if _panel.select_history_sort("newest", false) else []
	var second_newest: Array = []
	_panel.select_history_sort("oldest", false)
	_panel.select_history_sort("newest", false)
	second_newest = _export_keys()
	tie_ok = _check(first_newest == second_newest, "tie.repeat_stable") and tie_ok

	# --- Display slice and Copy/Export share the active order --------------
	for mode in _panel.history_sort_modes():
		var mode_text := str(mode)
		_panel.select_history_sort(mode_text, false)
		export_ok = _check(
			_export_keys() == _model_keys(), "export.%s_model_agrees" % mode_text
		) and export_ok
		var row_keys: Array = _export_keys()
		display_ok = _check(
			_panel.history_visible_count() == 4
				and _displayed_keys() == row_keys.slice(0, 4)
				and _panel.history_count() == SEEDED_KEYS.size(),
			"display.%s_slice" % mode_text
		) and display_ok
	var sorted_keys: Array = _export_keys()
	sorted_keys.sort()
	var seed_keys: Array = SEEDED_KEYS.duplicate()
	seed_keys.sort()
	export_ok = _check(sorted_keys == seed_keys, "export.full_set_complete") and export_ok
	_panel.select_history_sort("newest", false)
	var copied: Dictionary = _panel.copy_advisor_history(_accept_clipboard)
	export_ok = _check(
		bool(copied.get("ok", false))
			and str(copied.get("text", "")) == _panel.history_export_text()
			and _clipboard_text == _panel.history_export_text(),
		"export.copy_agrees"
	) and export_ok
	var target := "user://advisor_history_sort_smoke/advisor_history.tsv"
	var exported: Dictionary = _panel.export_advisor_history(target)
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("text", "")) == _panel.history_export_text()
			and FileAccess.get_file_as_string(target) == _panel.history_export_text(),
		"export.file_agrees"
	) and export_ok
	_panel.select_history_sort("default", false)
	export_ok = _check(
		_panel.history_export_text() == baseline_export, "export.default_restored"
	) and export_ok

	# --- Focus ring: rows -> Clear -> Sort -> Copy -> Export ---------------
	focus_ok = _check(
		_panel.history_ring_size() == 8, "focus.ring_size"
	) and focus_ok
	focus_ok = _check(
		_panel.focus_history_position(5)
			and _panel.history_control_position() == 5
			and _panel.has_history_sort_focus()
			and _panel.has_history_control_focus()
			and _panel.history_sort_available(),
		"focus.sort_joins_ring"
	) and focus_ok
	focus_ok = _check(
		not _panel.history_sort_button().focus_neighbor_top.is_empty()
			and not _panel.history_sort_button().focus_neighbor_bottom.is_empty()
			and not _panel.history_sort_button().focus_neighbor_left.is_empty()
			and not _panel.history_sort_button().focus_neighbor_right.is_empty()
			and _panel.history_sort_button().has_theme_stylebox_override("focus"),
		"focus.sort_neighbors"
	) and focus_ok
	focus_ok = _check(
		_panel.focus_history_sort()
			and _panel.select_history_sort("newest", false)
			and _panel.has_history_sort_focus()
			and _panel.history_sort_mode() == "newest",
		"focus.select_keeps_focus"
	) and focus_ok
	focus_ok = _check(
		_panel.focus_history_position(4) and _panel.has_clear_focus()
			and _panel.handle_pad("ui_down") and _panel.has_history_sort_focus(),
		"focus.clear_down_sort"
	) and focus_ok
	focus_ok = _check(
		_panel.handle_pad("ui_down") and _panel.history_action_focus() == "copy"
			and _panel.handle_pad("ui_down") and _panel.history_action_focus() == "export"
			and _panel.handle_pad("ui_down") and _panel.history_control_position() == 0,
		"focus.ring_wrap"
	) and focus_ok
	focus_ok = _check(
		_panel.focus_history_position(7) and _panel.handle_pad("ui_up")
			and _panel.history_action_focus() == "copy",
		"focus.up_from_export"
	) and focus_ok

	# --- Pad / keyboard ----------------------------------------------------
	_panel.focus_history_sort()
	_panel.select_history_sort("default", false)
	pad_ok = _check(
		_panel.handle_pad("ui_right") and _panel.history_sort_mode() == "newest"
			and _panel.has_history_sort_focus(),
		"pad.right_newest"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_left") and _panel.history_sort_mode() == "default",
		"pad.left_default"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_accept") and _panel.history_sort_mode() == "newest",
		"pad.accept_cycles"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_key(KEY_RIGHT) and _panel.history_sort_mode() == "oldest"
			and _panel.handle_key(KEY_LEFT) and _panel.history_sort_mode() == "newest",
		"pad.key_left_right"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_key(KEY_ENTER) and _panel.history_sort_mode() == "oldest",
		"pad.key_enter"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_key(KEY_SPACE) and _panel.history_sort_mode() == "severity",
		"pad.key_space"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_key(KEY_A) and _panel.history_sort_mode() == "advisor",
		"pad.key_a"
	) and pad_ok
	var copy_before: int = _panel.history_copy_requests()
	pad_ok = _check(
		_panel.handle_key(KEY_C, false, true)
			and _panel.history_copy_requests() == copy_before + 1,
		"pad.ctrl_c_from_sort"
	) and pad_ok
	pad_ok = _check(
		not _panel.handle_pad("ui_cancel"), "pad.cancel_passthrough"
	) and pad_ok

	# --- Hidden refusal (no mutation) --------------------------------------
	var hidden_mode: String = _panel.history_sort_mode()
	_panel.visible = false
	var hidden_refused: bool = not _panel.cycle_history_sort(1)
	var hidden_same: bool = _panel.history_sort_mode() == hidden_mode
	_panel.visible = true
	_check(hidden_refused and hidden_same, "focus.hidden_refuses")

	# --- EN/DE and pseudo bounds -------------------------------------------
	_panel.select_history_sort("default", false)
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	i18n_ok = _check(
		_panel.history_sort_text() == "Sort: Default"
			and str(_panel.history_sort_a11y().get("name", ""))
				== "Sort advisor history: Default"
			and str(_panel.history_sort_a11y().get("description", "")).contains(
				"Left, or Right"),
		"i18n.en_sort"
	) and i18n_ok
	_i18n.set_locale("de")
	_panel.configure(_i18n)
	i18n_ok = _check(
		_panel.history_sort_text() == "Sortierung: Standard"
			and str(_panel.history_sort_a11y().get("name", ""))
				== "Beraterverlauf sortieren: Standard"
			and not _panel.history_sort_text().contains("!base."),
		"i18n.de_sort"
	) and i18n_ok
	_panel.select_history_sort("newest", true)
	i18n_ok = _check(
		_panel.history_sort_text() == "Sortierung: Neueste zuerst"
			and _panel.live_text().contains("Neueste zuerst")
			and not _panel.live_text().contains("!base."),
		"i18n.de_announce"
	) and i18n_ok
	_i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.advisor.history."):
			pseudo_table[str(key)] = _pseudo_text(str(en_table[key]))
	_i18n.set_override_table(pseudo_table)
	_panel.configure(_i18n)
	_panel.select_history_sort("severity", true)
	var snapshot: Dictionary = _panel.accessibility_snapshot()
	var sort_entry: Dictionary = snapshot.get("entries", {}).get("history_sort", {})
	var sort_name := str(sort_entry.get("name", ""))
	var sort_desc := str(sort_entry.get("description", ""))
	i18n_ok = _check(
		not sort_name.is_empty()
			and _pseudo_length(sort_name) <= A11Y_NAME_LIMIT
			and sort_desc.length() <= A11Y_DESCRIPTION_LIMIT
			and _pseudo_length(_panel.history_sort_text()) <= A11Y_NAME_LIMIT
			and not sort_name.contains("!base.")
			and not _panel.history_sort_text().contains("!base."),
		"i18n.pseudo_sort_bounds"
	) and i18n_ok
	i18n_ok = _check(
		not _panel.live_text().is_empty()
			and _panel.live_text().length() <= A11Y_LIVE_LIMIT
			and not _panel.live_text().contains("!base."),
		"i18n.pseudo_live_bounds"
	) and i18n_ok
	_i18n.set_override_table({})
	_i18n.set_locale("en")
	_panel.configure(_i18n)

	# --- Readonly: sorting/copy/export never mutate entries, state, file ---
	_panel.select_history_sort("default", false)
	var entries_snapshot := JSON.stringify(_panel.history_entries())
	var state_snapshot := JSON.stringify(_panel.state())
	var file_snapshot := FileAccess.get_file_as_string(_panel.history_path())
	for mode in _panel.history_sort_modes():
		_panel.select_history_sort(str(mode), false)
		_panel.copy_advisor_history(_accept_clipboard)
		_panel.export_advisor_history(target)
	readonly_ok = _check(
		JSON.stringify(_panel.history_entries()) == entries_snapshot,
		"readonly.entries"
	) and readonly_ok
	readonly_ok = _check(
		JSON.stringify(_panel.state()) == state_snapshot, "readonly.panel_state"
	) and readonly_ok
	readonly_ok = _check(
		FileAccess.get_file_as_string(_panel.history_path()) == file_snapshot,
		"readonly.profile_file"
	) and readonly_ok
	readonly_ok = _check(
		_panel.acknowledged_count() == 0
			and _panel.muted_count() == 0
			and _panel.dismissed_count() == 0,
		"readonly.no_suppression"
	) and readonly_ok
	_panel.reload_history()
	readonly_ok = _check(
		_panel.history_sort_mode() == "default", "readonly.reload_resets_session_sort"
	) and readonly_ok

	MenuSettings.apply_reduced_motion(false)
	var flags := {
		"default": default_ok,
		"newest": newest_ok,
		"oldest": oldest_ok,
		"severity": severity_ok,
		"advisor": advisor_ok,
		"name": name_ok,
		"tie": tie_ok,
		"display": display_ok,
		"export": export_ok,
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
			"ADVISOR_HISTORY_SORT status=ok checks=%d default=1 newest=1 oldest=1 severity=1 advisor=1 name=1 tie=1 display=1 export=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	_report()


func _report() -> void:
	push_error("Advisor history sort smoke failed: " + ", ".join(_failures))
	print(
		"ADVISOR_HISTORY_SORT status=error checks=%d failures=%s"
		% [_checks, ",".join(_failures)]
	)
	get_tree().quit(1)
