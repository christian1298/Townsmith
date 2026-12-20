extends Node

## Headless contract for deterministic sort modes in the Ctrl+A achievements
## modal, layered after the existing status filter (docs/100 B-58, docs/102).
##
## Fixed model payloads exercise:
##   - Default: exact legacy earned-before-locked grouped order (2 headers);
##   - Name: localized display name ascending case-insensitively, tie-break
##     stable id ascending;
##   - Progress: clamped completion percent (progress / target; target <= 0
##     is 0%) descending, then raw progress descending, then id ascending;
##   - Status: claimed, earned-unclaimed, locked, then id ascending;
##   - filter first then sort (cross-group flat list hides group headers while
##     filter counts and Claim all semantics stay unchanged);
##   - refresh preserves sort/filter and recomputes sorted rows, open resets
##     to Default/All, focus restore survives row rebuilds;
##   - Tab/arrow/D-pad focus ring including filter -> sort -> rows wrap,
##     Left/Right sort cycling, Enter/Space/A activation, mouse press, RTL
##     mirroring, Home/End, Esc/B close;
##   - EN/DE keys and pseudo-expanded ≤120-character a11y/live bounds;
##   - empty/no-match behavior, photo-mode hide/refusal, and unchanged bridge,
##     store checksums, and saved world bytes.
##
## Run with `--headless`; prints exactly:
##   ACHIEVEMENTS_SORT status=ok checks=<n> default=1 name=1 progress=1 status=1 filter=1 tie=1 persist=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const AchievementsPanel = preload("res://achievements_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")

const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const A11Y_LIMIT := 120
const FILTER_ORDER := ["all", "earned", "claimed", "locked"]
const SORT_ORDER := ["default", "name", "progress", "status"]
const SORT_KEYS := [
	"base.ui.achievements.sort.label",
	"base.ui.achievements.sort.a11y_group",
	"base.ui.achievements.sort.default",
	"base.ui.achievements.sort.name",
	"base.ui.achievements.sort.progress",
	"base.ui.achievements.sort.status",
	"base.ui.achievements.sort.chip",
	"base.ui.achievements.sort.chip_desc",
	"base.ui.achievements.sort.announce",
	"base.ui.achievements.sort.announce_empty",
]
const SYNTHETIC_NAME_KEYS := {
	"base.ui.achievements.test.beta": "Beta",
	"base.ui.achievements.test.zeta": "Zeta",
	"base.ui.achievements.test.alpha": "alpha",
	"base.ui.achievements.test.gamma": "gamma",
	"base.ui.achievements.test.same1": "Same",
	"base.ui.achievements.test.same2": "same",
	"base.ui.achievements.test.zero": "Zero",
}
const EXPECTED_DEFAULT := [
	"earned_z", "claimed_c", "earned_a", "earned_b",
	"locked_b", "locked_a", "locked_zero",
]
const EXPECTED_NAME := [
	"locked_a", "locked_b", "claimed_c", "earned_a", "earned_b",
	"locked_zero", "earned_z",
]
const EXPECTED_PROGRESS := [
	"claimed_c", "earned_a", "locked_b", "earned_z", "earned_b",
	"locked_a", "locked_zero",
]
const EXPECTED_STATUS := [
	"claimed_c", "earned_a", "earned_b", "earned_z",
	"locked_a", "locked_b", "locked_zero",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _panel
var _claim_all_emitted := 0


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	_synthetic_checks()
	await _world_checks()
	_report()


func _on_claim_all_emitted() -> void:
	_claim_all_emitted += 1


# --- synthetic model checks -------------------------------------------------

func _synthetic_checks() -> void:
	var i18n = WorldI18n.new("en")
	i18n.set_override_table(SYNTHETIC_NAME_KEYS.duplicate())
	var panel = AchievementsPanel.new()
	add_child(panel)
	panel.configure(i18n)
	var state := _synthetic_state()
	if not _check(panel.open(state), "default.open"):
		panel.queue_free()
		return

	# --- Default: exact legacy earned-before-locked grouped order -----------
	_check(panel.sort_mode() == "default", "default.mode")
	_check(panel.row_ids() == EXPECTED_DEFAULT, "default.order")
	_check(panel.row_count() == 7, "default.count")
	_check(panel.focus_ring_style_ok(), "default.focus_ring")
	_check(panel.focused_kind() == "claim" and panel.focused_id() == "earned_z",
		"default.initial_focus")
	_check(panel.sort_label_text() == "Sort", "default.label")
	_check(
		panel.sort_chip_text("default") == "Default"
			and panel.sort_chip_text("name") == "Name"
			and panel.sort_chip_text("progress") == "Progress"
			and panel.sort_chip_text("status") == "Status",
		"default.chips"
	)
	_check(_chip_selected(panel, "default") and not _chip_selected(panel, "name"),
		"default.selected")
	for code in SORT_ORDER:
		var chip: Button = panel.sort_button(str(code))
		_check(chip != null and chip.focus_mode == Control.FOCUS_ALL,
			"default.chip_focus_%s" % str(code))
	_check(panel.group_labels().size() == 2, "default.groups_two")
	_check(str(panel.group_labels()[0]) == "Earned & claimed (4)", "default.group_earned")
	_check(str(panel.group_labels()[1]) == "Locked (3)", "default.group_locked")
	_check(panel.filter_mode() == "all", "default.filter_all")
	_check_counts(panel, {"all": 7, "earned": 4, "claimed": 1, "locked": 3}, "default")
	var snap: Dictionary = panel.accessibility_snapshot()
	_check(
		str(snap.get("sort_label", "")) == "Sort"
			and (snap.get("sort_chips", []) as Array).size() == 4
			and bool(((snap.get("sort_chips", []) as Array)[0] as Dictionary).get("selected", false)),
		"default.a11y_snapshot"
	)
	_check(_a11y_bounded(panel, snap), "default.a11y_bounds")
	_check(
		panel.live_region().accessibility_live == 1
			and panel.live_region().modulate.a == 0.0,
		"default.live_polite"
	)
	_check(not panel.select_sort("bogus"), "default.reject_unknown")
	_check(panel.sort_mode() == "default", "default.unknown_unchanged")

	# --- Name: localized case-insensitive ascending, id tie-break -----------
	_check(panel.select_sort("name"), "name.set")
	_check(panel.sort_mode() == "name", "name.mode")
	_check(panel.row_ids() == EXPECTED_NAME, "name.order")
	_check(panel.group_labels().is_empty(), "name.flat_no_groups")
	_check(_chip_selected(panel, "name") and not _chip_selected(panel, "default"),
		"name.selected")
	_check(panel.last_announcement_kind() == "sort", "name.announce_kind")
	_check(panel.last_announcement() == "Sorted by Name. 7 achievements.",
		"name.announce_text")
	_check_counts(panel, {"all": 7, "earned": 4, "claimed": 1, "locked": 3}, "name")
	_check(
		panel.row_ids().find("earned_a") < panel.row_ids().find("earned_b"),
		"name.case_tie_id_asc"
	)
	_check(panel.row_ids().find("locked_a") == 0, "name.cross_group_locked_first")
	_check(_a11y_bounded(panel, panel.accessibility_snapshot()), "name.a11y_bounds")
	_check(not panel.select_sort("bogus"), "name.reject_unknown")
	_check(panel.sort_mode() == "name", "name.unknown_unchanged")

	# --- Progress: percent desc, raw progress desc, id asc ties ------------
	_check(panel.select_sort("progress"), "progress.set")
	_check(panel.sort_mode() == "progress", "progress.mode")
	_check(panel.row_ids() == EXPECTED_PROGRESS, "progress.order")
	_check(panel.last_announcement() == "Sorted by Progress. 7 achievements.",
		"progress.announce_text")
	_check_counts(panel, {"all": 7, "earned": 4, "claimed": 1, "locked": 3}, "progress")
	_check(panel.row_ids()[0] == "claimed_c", "progress.top_complete")
	_check(
		panel.row_ids().find("locked_b") < panel.row_ids().find("earned_z")
			and panel.row_ids().find("earned_z") < panel.row_ids().find("earned_b"),
		"progress.percent_tie_raw_desc"
	)
	_check(
		panel.row_ids().find("locked_a") < panel.row_ids().find("locked_zero"),
		"progress.zero_tie_id_asc"
	)
	_check(_a11y_bounded(panel, panel.accessibility_snapshot()), "progress.a11y_bounds")

	# --- Status: claimed, earned-unclaimed, locked, id asc tie --------------
	_check(panel.select_sort("status"), "status.set")
	_check(panel.sort_mode() == "status", "status.mode")
	_check(panel.row_ids() == EXPECTED_STATUS, "status.order")
	_check(panel.last_announcement() == "Sorted by Status. 7 achievements.",
		"status.announce_text")
	_check_counts(panel, {"all": 7, "earned": 4, "claimed": 1, "locked": 3}, "status")

	# --- empty-string alias resets to Default ------------------------------
	_check(panel.select_sort(""), "default.empty_alias")
	_check(panel.sort_mode() == "default" and panel.row_ids() == EXPECTED_DEFAULT,
		"default.empty_alias_order")

	# --- Filter first, then sort; counts and Claim all unchanged ------------
	_check(panel.select_filter("locked"), "filter.locked_set")
	_check(panel.select_sort("name"), "filter.name_set")
	_check(panel.filter_mode() == "locked" and panel.sort_mode() == "name",
		"filter.modes")
	_check(panel.row_ids() == ["locked_a", "locked_b", "locked_zero"],
		"filter.locked_name_order")
	_check(panel.group_labels().is_empty(), "filter.sorted_flat")
	_check_counts(panel, {"all": 7, "earned": 4, "claimed": 1, "locked": 3},
		"filter.locked_counts")
	_check(panel.select_filter("earned"), "filter.earned_set")
	_check(panel.sort_mode() == "name", "filter.sort_kept")
	_check(panel.row_ids() == [
		"claimed_c", "earned_a", "earned_b", "earned_z",
	], "filter.earned_name_order")
	_check(panel.select_sort("status"), "filter.status_set")
	_check(panel.row_ids() == [
		"claimed_c", "earned_a", "earned_b", "earned_z",
	], "filter.earned_status_order")
	_check(panel.select_filter("claimed"), "filter.claimed_set")
	_check(panel.select_sort("progress"), "filter.progress_set")
	_check(panel.row_ids() == ["claimed_c"], "filter.claimed_progress_order")
	_check(panel.select_filter("all"), "filter.all_restore")
	_check(panel.row_ids() == EXPECTED_PROGRESS, "filter.all_keeps_progress")
	_check(panel.select_sort("name"), "filter.name_again")

	# Claim all stays global under a sorted Locked filter (all earned-unclaimed).
	_check(panel.select_filter("locked"), "claimall.locked_filter")
	_check(panel.sort_mode() == "name", "claimall.sort_kept")
	_check(not panel.claim_all_button().disabled, "claimall.enabled")
	_claim_all_emitted = 0
	panel.claim_all_requested.connect(_on_claim_all_emitted)
	var requests_before: int = panel.claim_all_requests()
	_check(panel.request_claim_all(), "claimall.request_true")
	_check(panel.claim_all_requests() == requests_before + 1, "claimall.request_count")
	_check(_claim_all_emitted == 1, "claimall.signal_emitted")
	_check(panel.filter_mode() == "locked" and panel.sort_mode() == "name",
		"claimall.modes_unchanged")
	_check(panel.row_ids() == ["locked_a", "locked_b", "locked_zero"],
		"claimall.rows_unchanged")
	_check_counts(panel, {"all": 7, "earned": 4, "claimed": 1, "locked": 3},
		"claimall.counts")
	panel.claim_all_requested.disconnect(_on_claim_all_emitted)

	# --- Focus, Tab/arrow/D-pad wrap, activation, mouse, RTL ----------------
	_check(panel.close(), "focus.reset_close")
	_check(panel.open(state), "focus.reset_open")
	_check(panel.sort_mode() == "default" and panel.filter_mode() == "all",
		"focus.reset_modes")
	_check(panel.group_labels().size() == 2, "focus.default_groups_back")
	_check(panel.focused_kind() == "claim" and panel.focused_id() == "earned_z",
		"focus.initial_claim")
	panel.sort_button("default").grab_focus()
	_check(panel.focused_kind() == "sort" and panel.focused_id() == "default",
		"focus.sort_chip_focus")
	_check(panel.has_sort_focus() and panel.sort_mode() == "default",
		"focus.chip_focus_no_select")
	_check(panel.focus_owner_path() == str(panel.sort_button("default").get_path()),
		"focus.sort_owner_path")
	# Keyboard Left/Right cycles modes while sort owns focus (selected chip).
	_smoke_key_panel(panel, KEY_RIGHT)
	_check(panel.sort_mode() == "name" and panel.focused_sort_code() == "name",
		"focus.right_name")
	_check(panel.last_announcement_kind() == "sort"
		and panel.last_announcement().contains("Sorted by Name"),
		"focus.right_announce")
	_smoke_key_panel(panel, KEY_RIGHT)
	_check(panel.sort_mode() == "progress" and panel.focused_sort_code() == "progress",
		"focus.right_progress")
	_smoke_key_panel(panel, KEY_RIGHT)
	_check(panel.sort_mode() == "status", "focus.right_status")
	_smoke_key_panel(panel, KEY_RIGHT)
	_check(panel.sort_mode() == "default" and panel.focused_sort_code() == "default",
		"focus.right_wrap")
	_smoke_key_panel(panel, KEY_LEFT)
	_check(panel.sort_mode() == "status" and panel.focused_sort_code() == "status",
		"focus.left_wrap")

	# Focus via Tab/click does not activate; Enter/Space do; mouse press does.
	_check(panel.select_sort("default"), "focus.reset_before_focus_only")
	panel.sort_button("name").grab_focus()
	_check(panel.focused_sort_code() == "name" and panel.sort_mode() == "default",
		"focus.name_focus_only")
	_smoke_key_panel(panel, KEY_ENTER)
	_check(panel.sort_mode() == "name" and panel.focused_sort_code() == "name",
		"focus.enter_name")
	_check(panel.last_announcement_kind() == "sort", "focus.enter_announce")
	panel.sort_button("progress").grab_focus()
	_smoke_key_panel(panel, KEY_SPACE)
	_check(panel.sort_mode() == "progress" and panel.focused_sort_code() == "progress",
		"focus.space_progress")
	panel.sort_button("status").pressed.emit()
	_check(panel.sort_mode() == "status" and panel.focused_sort_code() == "status",
		"focus.mouse_status")

	# Tab traverses filters -> sort chips -> rows without changing modes.
	_check(panel.select_filter("all"), "tab.filter_all")
	_check(panel.select_sort("default"), "tab.sort_default")
	panel.filter_button("all").grab_focus()
	_smoke_key_panel(panel, KEY_TAB)
	_check(panel.focused_kind() == "filter" and panel.focused_id() == "earned", "tab.earned")
	_smoke_key_panel(panel, KEY_TAB)
	_check(panel.focused_id() == "claimed", "tab.claimed")
	_smoke_key_panel(panel, KEY_TAB)
	_check(panel.focused_id() == "locked", "tab.locked")
	_smoke_key_panel(panel, KEY_TAB)
	_check(panel.focused_kind() == "sort" and panel.focused_id() == "default", "tab.sort_default")
	_check(panel.sort_mode() == "default", "tab.sort_mode_kept")
	_smoke_key_panel(panel, KEY_TAB)
	_check(panel.focused_id() == "name", "tab.sort_name")
	_smoke_key_panel(panel, KEY_TAB)
	_check(panel.focused_id() == "progress", "tab.sort_progress")
	_smoke_key_panel(panel, KEY_TAB)
	_check(panel.focused_id() == "status", "tab.sort_status")
	_smoke_key_panel(panel, KEY_TAB)
	_check(panel.focused_kind() == "row" and panel.focused_id() == "earned_z", "tab.row")
	_smoke_key_panel(panel, KEY_TAB, false, true)
	_check(panel.focused_kind() == "sort" and panel.focused_id() == "status", "tab.shift_back")
	for _back in 4:
		_smoke_key_panel(panel, KEY_TAB, false, true)
	_check(panel.focused_kind() == "filter" and panel.focused_id() == "locked",
		"tab.shift_back_filter")
	# Ring wraps from Close back to the first filter chip and backwards to Close.
	panel.close_button().grab_focus()
	_smoke_key_panel(panel, KEY_TAB)
	_check(panel.focused_kind() == "filter" and panel.focused_id() == "all", "tab.wrap_to_filter")
	_smoke_key_panel(panel, KEY_TAB, false, true)
	_check(panel.focused_kind() == "close", "tab.wrap_back_close")

	# Up/Down cross filter <-> sort <-> rows without changing selected modes.
	panel.filter_button("all").grab_focus()
	_smoke_key_panel(panel, KEY_DOWN)
	_check(panel.focused_kind() == "sort" and panel.focused_id() == "default", "move.down_sort")
	_smoke_key_panel(panel, KEY_DOWN)
	_check(panel.focused_kind() == "row" and panel.focused_id() == "earned_z", "move.down_row")
	_smoke_key_panel(panel, KEY_UP)
	_check(panel.focused_kind() == "sort" and panel.focused_id() == "default", "move.up_sort")
	_smoke_key_panel(panel, KEY_UP)
	_check(panel.focused_kind() == "filter" and panel.focused_id() == "all", "move.up_filter")
	_smoke_key_panel(panel, KEY_UP)
	_check(panel.focused_kind() == "row", "move.up_wrap_last_row")
	_check(panel.filter_mode() == "all" and panel.sort_mode() == "default",
		"move.crossing_keeps_modes")
	_smoke_key_panel(panel, KEY_HOME)
	_check(panel.focused_kind() == "row" and panel.focused_id() == "earned_z", "move.home")
	_smoke_key_panel(panel, KEY_END)
	_check(panel.focused_kind() == "close", "move.end")

	# Pad actions mirror keyboard.
	panel.sort_button("default").grab_focus()
	_check(panel.handle_pad("ui_right") and panel.sort_mode() == "name", "pad.right_name")
	_check(panel.handle_pad("ui_accept") and panel.sort_mode() == "name"
		and panel.focused_sort_code() == "name", "pad.accept_name")
	_check(panel.handle_pad("ui_left") and panel.sort_mode() == "default", "pad.left_default")
	_check(panel.handle_pad("ui_down") and panel.focused_kind() == "row", "pad.down_row")
	_check(panel.handle_pad("ui_up") and panel.focused_kind() == "sort", "pad.up_sort")
	_check(panel.handle_pad("ui_accept") and panel.sort_mode() == "default",
		"pad.accept_default")

	# RTL mirrors Left/Right sort cycling.
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	_check(panel.is_layout_rtl(), "rtl.root")
	panel.sort_button("default").grab_focus()
	_smoke_key_panel(panel, KEY_LEFT)
	_check(panel.sort_mode() == "name" and panel.focused_sort_code() == "name",
		"rtl.left_to_name")
	_smoke_key_panel(panel, KEY_RIGHT)
	_check(panel.sort_mode() == "default", "rtl.right_to_default")
	_check(panel.handle_pad("ui_left") and panel.sort_mode() == "name", "rtl.pad_left_name")
	_check(panel.handle_pad("ui_right") and panel.sort_mode() == "default", "rtl.pad_right")
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	_check(not panel.is_layout_rtl(), "rtl.restore")
	_check(_a11y_bounded(panel, panel.accessibility_snapshot()), "rtl.a11y_bounds")

	# --- Refresh preserves sort/filter + focus and recomputes order ---------
	_check(panel.select_sort("progress"), "refresh.progress_set")
	panel.sort_button("progress").grab_focus()
	_check(panel.focused_sort_code() == "progress", "refresh.sort_focused")
	panel.refresh(state)
	_check(panel.sort_mode() == "progress", "refresh.sort_kept")
	_check(panel.focused_sort_code() == "progress", "refresh.sort_focus_kept")
	_check(panel.focus_owner_path() == str(panel.sort_button("progress").get_path()),
		"refresh.sort_owner_path")
	panel.row_button("earned_z").grab_focus()
	_check(panel.focused_kind() == "row" and panel.focused_id() == "earned_z",
		"refresh.row_focused")
	panel.refresh(state)
	_check(panel.focused_kind() == "row" and panel.focused_id() == "earned_z",
		"refresh.row_focus_kept")
	panel.select_filter("locked")
	panel.select_sort("progress")
	panel.refresh(_synthetic_state(true))
	_check(panel.filter_mode() == "locked" and panel.sort_mode() == "progress",
		"refresh.modes_kept")
	_check(panel.row_ids() == ["locked_a", "locked_b", "locked_zero"],
		"refresh.progress_recomputed")
	_check(panel.select_filter("all"), "refresh.filter_all")
	_check(panel.row_ids() == ["claimed_c", "locked_a", "earned_a", "locked_b",
		"earned_z", "earned_b", "locked_zero"], "refresh.full_recomputed")

	# --- Reset on open: session-only sort and filter ------------------------
	panel.select_filter("locked")
	panel.select_sort("status")
	_check(panel.close(), "reset.close")
	_check(not panel.is_open(), "reset.closed")
	_check(panel.open(state), "reset.reopen")
	_check(panel.sort_mode() == "default" and panel.filter_mode() == "all",
		"reset.modes")
	_check(panel.row_ids() == EXPECTED_DEFAULT, "reset.order")
	_check(panel.group_labels().size() == 2, "reset.groups")
	_check(panel.focused_kind() == "claim" and panel.focused_id() == "earned_z",
		"reset.initial_focus")

	# --- EN/DE keys, locale switch, pseudo-expanded bounds ------------------
	var en_i18n := WorldI18n.new("en")
	var de_i18n := WorldI18n.new("de")
	var keys_ok := true
	for key in SORT_KEYS:
		var en_value: String = en_i18n.t(key)
		var de_value: String = de_i18n.t(key)
		if en_value.is_empty() or de_value.is_empty():
			keys_ok = false
		if en_value.begins_with("!") or de_value.begins_with("!"):
			keys_ok = false
		if en_value.length() > A11Y_LIMIT or de_value.length() > A11Y_LIMIT:
			keys_ok = false
	_check(keys_ok, "i18n.keys_bounded")
	_check(de_i18n.t("base.ui.achievements.sort.label") == "Sortierung"
		and de_i18n.t("base.ui.achievements.sort.label")
			!= en_i18n.t("base.ui.achievements.sort.label"), "i18n.de_label")
	_check(de_i18n.t("base.ui.achievements.sort.announce")
		!= en_i18n.t("base.ui.achievements.sort.announce"), "i18n.de_announce_differs")
	_check(de_i18n.t("base.ui.achievements.sort.chip_desc")
		!= en_i18n.t("base.ui.achievements.sort.chip_desc"), "i18n.de_desc_differs")

	panel.select_sort("name")
	panel.select_filter("earned")
	i18n.set_locale("de")
	panel.configure(i18n)
	_check(panel.sort_mode() == "name" and panel.filter_mode() == "earned",
		"i18n.de_modes_kept")
	_check(panel.sort_label_text() == "Sortierung", "i18n.de_label_ui")
	_check(
		panel.sort_chip_text("default") == "Standard"
			and panel.sort_chip_text("name") == "Name"
			and panel.sort_chip_text("progress") == "Fortschritt"
			and panel.sort_chip_text("status") == "Status",
		"i18n.de_chips"
	)
	_check(panel.sort_button("name").accessibility_name == "Sortierung: Name",
		"i18n.de_chip_a11y")
	_check(panel.select_sort("status"), "i18n.de_select_status")
	_check(panel.last_announcement() == "Sortiert nach Status. 4 Erfolge.",
		"i18n.de_announce")
	_check(not panel.last_announcement().contains("!base."), "i18n.de_no_raw")
	_check(_a11y_bounded(panel, panel.accessibility_snapshot()), "i18n.de_a11y_bounds")
	i18n.set_locale("en")
	panel.configure(i18n)
	_check(panel.sort_mode() == "status" and panel.filter_mode() == "earned",
		"i18n.en_modes_kept")

	var pseudo_table := SYNTHETIC_NAME_KEYS.duplicate()
	var long_text := "«" + "Long pseudo expanded achievement sort text ".repeat(8) + "»"
	for key in SORT_KEYS:
		pseudo_table[str(key)] = long_text
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	_check(panel.select_sort("progress"), "i18n.pseudo_select")
	_check(_a11y_bounded(panel, panel.accessibility_snapshot()), "i18n.pseudo_a11y_bounds")
	_check(panel.sort_label_text().length() <= A11Y_LIMIT, "i18n.pseudo_label_len")
	var pseudo_chip: Button = panel.sort_button("progress")
	_check(
		pseudo_chip != null
			and pseudo_chip.accessibility_name.length() <= A11Y_LIMIT
			and pseudo_chip.accessibility_description.length() <= A11Y_LIMIT
			and panel.live_region().text.length() <= A11Y_LIMIT
			and panel.last_announcement().length() <= A11Y_LIMIT,
		"i18n.pseudo_chip_live_bounds"
	)
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	_check(panel.sort_mode() == "progress" and panel.sort_label_text() == "Sort",
		"i18n.restore")
	panel.close()

	# --- Empty and no-match states remain deterministic ---------------------
	_check(panel.open({}), "empty.open")
	_check(panel.row_count() == 0 and panel.empty_visible(), "empty.state")
	_check(panel.sort_mode() == "default", "empty.default")
	_check(_a11y_bounded(panel, panel.accessibility_snapshot()), "empty.a11y_bounds")
	_check(panel.select_sort("name"), "empty.select_name")
	_check(panel.sort_mode() == "name" and panel.row_count() == 0, "empty.name_kept")
	_check(panel.last_announcement_kind() == "sort"
		and panel.last_announcement() == "Sorted by Name. No achievements shown.",
		"empty.announce")
	panel.close()
	var only_locked := {
		"ok": true,
		"earned": 0,
		"claimed": 0,
		"total": 1,
		"rows": [{
			"id": "solo_locked",
			"name": "base.ui.achievements.test.alpha",
			"earned": false,
			"claimed": false,
			"progress": 0,
			"target": 1,
		}],
	}
	_check(panel.open(only_locked), "nomatch.open")
	_check(panel.select_filter("earned"), "nomatch.filter")
	_check(panel.is_no_match() and panel.empty_visible(), "nomatch.state")
	_check(panel.select_sort("name"), "nomatch.sort")
	_check(panel.is_no_match() and panel.row_count() == 0, "nomatch.sort_preserved")
	_check(panel.last_announcement_kind() == "sort"
		and panel.last_announcement() == "Sorted by Name. No achievements shown.",
		"nomatch.announce")
	_check(panel.sort_mode() == "name" and panel.filter_mode() == "earned",
		"nomatch.modes")
	panel.close()
	remove_child(panel)
	panel.queue_free()


func _synthetic_state(updated: bool = false) -> Dictionary:
	var locked_a_progress := 5 if updated else 0
	var locked_a_target := 5 if updated else 5
	return {
		"ok": true,
		"earned": 4,
		"claimed": 1,
		"total": 7,
		"rows": [
			{
				"id": "locked_b", "name": "base.ui.achievements.test.beta",
				"earned": false, "claimed": false, "progress": 5, "target": 10,
			},
			{
				"id": "earned_z", "name": "base.ui.achievements.test.zeta",
				"earned": true, "claimed": false, "progress": 2, "target": 4,
			},
			{
				"id": "locked_a", "name": "base.ui.achievements.test.alpha",
				"earned": false, "claimed": false,
				"progress": locked_a_progress, "target": locked_a_target,
			},
			{
				"id": "claimed_c", "name": "base.ui.achievements.test.gamma",
				"earned": true, "claimed": true, "progress": 10, "target": 10,
			},
			{
				"id": "earned_a", "name": "base.ui.achievements.test.same1",
				"earned": true, "claimed": false, "progress": 3, "target": 4,
			},
			{
				"id": "earned_b", "name": "base.ui.achievements.test.same2",
				"earned": true, "claimed": false, "progress": 1, "target": 2,
			},
			{
				"id": "locked_zero", "name": "base.ui.achievements.test.zero",
				"earned": false, "claimed": false, "progress": 0, "target": 0,
			},
		],
	}


# --- real world checks ------------------------------------------------------

func _world_checks() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_world.reset_notification_history()
	_world._refresh_achievements()
	if not _check(_world.achievements_panel != null, "world.panel"):
		return
	_panel = _world.achievements_panel
	if not _check(not _panel.is_open(), "world.closed"):
		return
	if not _ensure_city():
		return
	var state: Dictionary = _world._refresh_achievements()
	var rows: Array = state.get("rows", []) as Array
	var expected := _expected_counts(rows)
	if not _check(int(state.get("total", 0)) == 12 and int(expected["earned"]) >= 2,
		"world.city_earned"):
		return

	# Save + state checkpoint before any presentation-only sorting.
	_check(_world._save_world(false), "readonly.save")
	var saved_before := FileAccess.get_file_as_string(_world.save_path)
	var snapshot_before := _state_snapshot()
	var state_json := JSON.stringify(state)

	# --- Real 12-row state through every sort mode --------------------------
	_smoke_key(KEY_A, true, false)
	_check(_panel.is_open(), "world.open")
	_check(_panel.sort_mode() == "default" and _panel.filter_mode() == "all",
		"world.open_defaults")
	_check(_panel.row_count() == 12 and _panel.row_ids() == _expected_ids(rows, "default"),
		"world.default_order")
	_check(_panel.group_labels().size() == 2, "world.default_groups")
	_check(_panel.sort_label_text() == "Sort", "world.sort_label")
	_check(_panel.sort_chip_text("default") == "Default"
		and _panel.sort_chip_text("name") == "Name"
		and _panel.sort_chip_text("progress") == "Progress"
		and _panel.sort_chip_text("status") == "Status", "world.sort_chips")
	_check(_panel.focus_ring_style_ok(), "world.focus_ring")
	_check(_a11y_bounded(_panel, _panel.accessibility_snapshot()), "world.a11y_bounds")
	for mode in ["name", "progress", "status", "default"]:
		_check(_panel.select_sort(str(mode)), "world.sort_%s" % str(mode))
		_check(_panel.row_ids() == _expected_ids(rows, str(mode)),
			"world.order_%s" % str(mode))
		_check(_panel.last_announcement_kind() == "sort",
			"world.announce_%s" % str(mode))
		_check_counts(_panel, expected, "world_%s" % str(mode))
		_check(_panel.row_count() == 12, "world.rows_%s" % str(mode))
		if str(mode) != "default":
			_check(_panel.group_labels().is_empty(), "world.flat_%s" % str(mode))
	# Filter+sort on real rows preserves counts and group state rules.
	_check(_panel.select_filter("earned"), "world.filter_earned")
	_check(_panel.select_sort("name"), "world.filter_sort_name")
	_check(_panel.row_ids() == _expected_ids(rows, "earned_name"),
		"world.earned_name_order")
	_check_counts(_panel, expected, "world_filter_sort")
	_check(_panel.select_filter("locked"), "world.filter_locked")
	_check(_panel.row_ids() == _expected_ids(rows, "locked_name"),
		"world.locked_name_order")
	_check(_panel.select_filter("all"), "world.filter_all_restore")
	_check(_panel.select_sort("default"), "world.sort_default_restore")
	_check(_panel.row_ids() == _expected_ids(rows, "default"), "world.order_restored")

	# --- Focus/pad/keyboard through the real world routing ------------------
	_panel.sort_button("default").grab_focus()
	_check(_panel.focused_kind() == "sort" and _panel.focused_id() == "default",
		"world.sort_focus")
	_smoke_key(KEY_RIGHT)
	_check(_panel.sort_mode() == "name" and _panel.last_announcement_kind() == "sort",
		"world.key_right_name")
	_smoke_key(KEY_RIGHT)
	_check(_panel.sort_mode() == "progress", "world.key_right_progress")
	_smoke_key(KEY_LEFT)
	_check(_panel.sort_mode() == "name", "world.key_left_name")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.sort_mode() == "progress", "world.pad_right_progress")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(_panel.sort_mode() == "name", "world.pad_left_name")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(_panel.focused_kind() == "row", "world.pad_down_row")
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_check(_panel.focused_kind() == "sort" and _panel.focused_sort_code() == "name",
		"world.pad_up_sort")
	_pad(_world, JOY_BUTTON_A)
	_check(_panel.sort_mode() == "name" and _panel.last_announcement_kind() == "sort",
		"world.pad_a_activate")
	# World hotkeys stay consumed while sort owns focus in the modal.
	var dashboard_before: bool = _world.dashboard_visible
	var photo_before: bool = _world.photo_mode.is_active()
	_smoke_key(KEY_F1)
	_smoke_key(KEY_P)
	_smoke_key(KEY_R)
	_check(_world.dashboard_visible == dashboard_before, "world.swallow_f1")
	_check(_world.photo_mode.is_active() == photo_before, "world.swallow_p")
	_check(_panel.is_open() and _panel.sort_mode() == "name", "world.modal_open_after_keys")

	# 1 Hz refresh preserves active sort/filter and focuses.
	_panel.select_filter("earned")
	_panel.refresh(_world.core.achievements_state())
	_check(_panel.sort_mode() == "name" and _panel.filter_mode() == "earned",
		"world.refresh_modes")
	_check(_panel.row_ids() == _expected_ids(rows, "earned_name"),
		"world.refresh_order")
	_world._refresh_achievements()
	_check(_panel.sort_mode() == "name" and _panel.filter_mode() == "earned",
		"world.tick_refresh_modes")

	# --- Close: reset on reopen, pad B focus return, unchanged store/save ---
	_smoke_key(KEY_ESCAPE)
	_check(not _panel.is_open(), "world.esc_close")
	_check(JSON.stringify(_world.core.achievements_state()) == state_json,
		"readonly.state_unchanged")
	_check(FileAccess.get_file_as_string(_world.save_path) == saved_before,
		"readonly.save_unchanged")
	_check(_state_matches(snapshot_before), "readonly.stores_unchanged")

	_smoke_key(KEY_A, true, false)
	_check(_panel.is_open() and _panel.sort_mode() == "default"
		and _panel.filter_mode() == "all", "world.reopen_reset")
	_check(_panel.row_ids() == _expected_ids(rows, "default"), "world.reopen_order")
	_panel.sort_button("status").grab_focus()
	_check(_panel.has_sort_focus(), "world.before_pad_b")
	_pad(_world, JOY_BUTTON_B)
	_check(not _panel.is_open(), "world.pad_b_close")
	var owner: Control = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "world.pad_b_focus_return")

	# --- Photo mode hides/closes and refuses reopening ----------------------
	_smoke_key(KEY_A, true, false)
	_check(_panel.is_open(), "photo.open")
	_check(_panel.select_sort("status"), "photo.select_status")
	_check(_panel.select_filter("locked"), "photo.select_locked")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not _panel.is_open() and not _panel.visible, "photo.hidden")
	_smoke_key(KEY_A, true, false)
	_check(not _panel.is_open(), "photo.open_blocked")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(_panel.visible and not _panel.is_open(), "photo.restored_closed")
	_smoke_key(KEY_A, true, false)
	_check(_panel.is_open() and _panel.sort_mode() == "default"
		and _panel.filter_mode() == "all", "photo.reopen_reset")
	_check(_panel.row_ids() == _expected_ids(rows, "default"), "photo.reopen_order")
	_smoke_key(KEY_B)
	_check(not _panel.is_open(), "world.b_close")

	# Readonly after the whole focus/photo sweep too.
	_check(JSON.stringify(_world.core.achievements_state()) == state_json,
		"readonly.final_state_unchanged")
	_check(FileAccess.get_file_as_string(_world.save_path) == saved_before,
		"readonly.final_save_unchanged")
	_check(_state_matches(snapshot_before), "readonly.final_stores_unchanged")


func _ensure_city() -> bool:
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "city.road"):
		return false
	if not _check(_world._refresh_starter_order(), "city.starter_order"):
		return false
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if not _check(
		cottage_index >= 0 and _world._select_starter(cottage_index, false),
		"city.cottage_select"
	):
		return false
	_world.target_x = FIXTURE_X
	_world.target_z = FIXTURE_Z
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "city.place"):
		return false
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)
	return true


# --- helpers ----------------------------------------------------------------

func _expected_counts(rows: Array) -> Dictionary:
	var counts := {"all": 0, "earned": 0, "claimed": 0, "locked": 0}
	for row in rows:
		if not (row is Dictionary):
			continue
		var entry: Dictionary = row
		if str(entry.get("id", "")).is_empty():
			continue
		var claimed := bool(entry.get("claimed", false))
		var earned := bool(entry.get("earned", false)) or claimed
		counts["all"] = int(counts["all"]) + 1
		if earned:
			counts["earned"] = int(counts["earned"]) + 1
		if claimed:
			counts["claimed"] = int(counts["claimed"]) + 1
		if not earned:
			counts["locked"] = int(counts["locked"]) + 1
	return counts


func _expected_ids(rows: Array, mode: String) -> Array:
	var normalized: Array = []
	for row in rows:
		if not (row is Dictionary):
			continue
		var entry: Dictionary = row
		var id := str(entry.get("id", ""))
		if id.is_empty():
			continue
		normalized.append({
			"id": id,
			"claimed": bool(entry.get("claimed", false)),
			"earned": bool(entry.get("earned", false)) or bool(entry.get("claimed", false)),
			"progress": int(entry.get("progress", 0)),
			"target": int(entry.get("target", 0)),
		})
	match mode:
		"default":
			var earned_ids: Array = []
			var locked_ids: Array = []
			for entry in normalized:
				if bool((entry as Dictionary).get("earned", false)):
					earned_ids.append(str((entry as Dictionary)["id"]))
				else:
					locked_ids.append(str((entry as Dictionary)["id"]))
			return earned_ids + locked_ids
		"name", "name_filtered", "earned_name", "locked_name":
			var filtered := _filter_expected(normalized, mode)
			filtered.sort_custom(func(a, b):
				var name_a := _expected_name(a).to_lower()
				var name_b := _expected_name(b).to_lower()
				if name_a != name_b:
					return name_a < name_b
				return str(a.get("id", "")) < str(b.get("id", "")))
			return _ids_of(filtered)
		"progress":
			var result := normalized.duplicate()
			result.sort_custom(func(a, b):
				var percent_a := _expected_percent(a)
				var percent_b := _expected_percent(b)
				if percent_a != percent_b:
					return percent_a > percent_b
				var progress_a := maxi(int(a.get("progress", 0)), 0)
				var progress_b := maxi(int(b.get("progress", 0)), 0)
				if progress_a != progress_b:
					return progress_a > progress_b
				return str(a.get("id", "")) < str(b.get("id", "")))
			return _ids_of(result)
		"status":
			var result_status := normalized.duplicate()
			result_status.sort_custom(func(a, b):
				var rank_a := _expected_status_rank(a)
				var rank_b := _expected_status_rank(b)
				if rank_a != rank_b:
					return rank_a < rank_b
				return str(a.get("id", "")) < str(b.get("id", "")))
			return _ids_of(result_status)
	return _ids_of(normalized)


func _filter_expected(rows: Array, mode: String) -> Array:
	match mode:
		"earned_name", "earned":
			var earned: Array = []
			for row in rows:
				if bool((row as Dictionary).get("earned", false)):
					earned.append(row)
			return earned
		"locked_name", "locked":
			var locked: Array = []
			for row in rows:
				if not bool((row as Dictionary).get("earned", false)):
					locked.append(row)
			return locked
	return rows.duplicate()


func _expected_name(row: Dictionary) -> String:
	var id := str(row.get("id", ""))
	match id:
		"first_road":
			return _t_expected("base.ui.achievement.first_road", "First road")
		"first_home":
			return _t_expected("base.ui.achievement.first_home", "First home")
		"first_job":
			return _t_expected("base.ui.achievement.first_job", "First job")
		"population_100":
			return _t_expected("base.ui.achievement.population_100", "100 residents")
		"population_1000":
			return _t_expected("base.ui.achievement.population_1000", "1,000 residents")
		"budget_positive":
			return _t_expected("base.ui.achievement.budget_positive", "Positive budget")
		"transit_rider":
			return _t_expected("base.ui.achievement.transit_rider", "Transit rider")
		"fire_rescued":
			return _t_expected("base.ui.achievement.fire_rescued", "Fire rescued")
		"school_grad":
			return _t_expected("base.ui.achievement.school_grad", "School graduates")
		"park_built":
			return _t_expected("base.ui.achievement.park_built", "First park")
		"landmark_built":
			return _t_expected("base.ui.achievement.landmark_built", "First landmark")
		"clean_city":
			return _t_expected("base.ui.achievement.clean_city", "Clean city")
	return str(id.capitalize())


func _t_expected(key: String, fallback: String) -> String:
	var text := str(_world.i18n.t(key))
	if text.is_empty() or text.begins_with("!"):
		return fallback
	return text


func _expected_percent(row: Dictionary) -> float:
	var target := int(row.get("target", 0))
	if target <= 0:
		return 0.0
	return clampf(float(maxi(int(row.get("progress", 0)), 0)) / float(target), 0.0, 1.0)


func _expected_status_rank(row: Dictionary) -> int:
	if bool(row.get("claimed", false)):
		return 0
	if bool(row.get("earned", false)):
		return 1
	return 2


func _ids_of(rows: Array) -> Array:
	var result: Array = []
	for row in rows:
		result.append(str((row as Dictionary).get("id", "")))
	return result


func _check_counts(panel, expected: Dictionary, label: String) -> void:
	for mode in FILTER_ORDER:
		_check(panel.filter_count(str(mode)) == int(expected[mode]),
			"%s.count_%s" % [label, str(mode)])


func _chip_selected(panel, code: String) -> bool:
	var chip: Button = panel.sort_button(code)
	return chip != null and chip.button_pressed


func _a11y_bounded(panel, snapshot: Dictionary) -> bool:
	for field in [
		"panel", "description", "title", "subtitle", "hint", "empty",
		"live", "claim_all", "close", "sort_label", "sort_label_description",
	]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	if str(snapshot.get("panel", "")).is_empty() \
			or str(snapshot.get("description", "")).is_empty() \
			or str(snapshot.get("sort_label", "")).is_empty() \
			or str(snapshot.get("sort_label_description", "")).is_empty():
		return false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		for field in [
			"name", "progress", "status", "row_name", "row_description",
			"claim_name", "claim_description",
		]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
	for filter_entry in snapshot.get("filters", []):
		var entry: Dictionary = filter_entry
		for field in ["text", "name", "description"]:
			var value := str(entry.get(field, ""))
			if value.is_empty() or value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
	for sort_entry in snapshot.get("sort_chips", []):
		var entry: Dictionary = sort_entry
		for field in ["text", "name", "description"]:
			var value := str(entry.get(field, ""))
			if value.is_empty() or value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
	return true


func _state_snapshot() -> Dictionary:
	return {
		"world": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"signature": str(_world.core.world_state_signature()),
	}


func _state_matches(before: Dictionary) -> bool:
	var after := _state_snapshot()
	for key in before.keys():
		if str(before[key]) != str(after.get(key, "")):
			return false
	return true


func _smoke_key(code: int, ctrl: bool = false, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	_world._unhandled_input(event)


func _smoke_key_panel(panel, code: int, ctrl: bool = false, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	panel.handle_key(code, shift, ctrl)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _report() -> void:
	if _failures.is_empty():
		print(
			"ACHIEVEMENTS_SORT status=ok checks=%d default=1 name=1 progress=1 status=1 filter=1 tie=1 persist=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Achievements sort smoke failed: " + ", ".join(_failures))
	print("ACHIEVEMENTS_SORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
