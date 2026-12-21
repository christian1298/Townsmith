extends Control

## Headless contract for deterministic, focusable Ctrl+E events calendar sort
## modes (Default, Time, Kind, Status, Name) layered on the read-only calendar.
##
## Covers exact Default model order/export bytes, canonical Time/Kind/Status
## orders independent of locale, Name ascending case-insensitive with unnamed
## last, explicit day/start/id/sequence tie-breakers, filter+sort with global
## counts and true-empty vs no-match states, full-set Copy/Export ordering in
## the active sort independent of filter, focus ring/pad/keyboard/RTL/pointer
## cycling and focus retention, EN/DE/pseudo bounded copy, and unchanged
## bridge stores/checksums/save bytes.
##
## Prints:
##   EVENTS_SORT status=ok checks=<n> time=1 kind=1 status=1 name=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1
##   EVENTS_SORT_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const EventsPanel = preload("res://events_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const DEFAULT_ORDER := [4, 3, 8, 10, 1, 5, 2, 6]
const TIME_ORDER := [2, 1, 5, 6, 4, 3, 8, 10]
const KIND_ORDER := [1, 3, 2, 5, 8, 6, 4, 10]
const STATUS_ORDER_IDS := [4, 3, 8, 10, 1, 5, 2, 6]
const NAME_ORDER := [4, 1, 3, 8, 5, 6, 10, 2]
const MARKET_TIME_ORDER := [2, 5, 8]
const MARKET_NAME_ORDER := [8, 5, 2]

var _checks := 0
var _failures: PackedStringArray = []
var _panel
var _i18n


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _event(id: int, kind: String, start_day: int, end_day: int, name: String = "") -> Dictionary:
	var row := {
		"id": id,
		"kind": kind,
		"start_day": start_day,
		"end_day": end_day,
		"cost": 800,
		"happiness_per_day": 0.08,
		"x": 0.0,
		"z": 0.0,
	}
	if not name.is_empty():
		row["name"] = name
	return row


func _payload() -> Dictionary:
	return {
		"ok": true, "open": true, "day": 4, "event_count": 8,
		"completed_events": 0, "kinds": [],
		"upcoming": [
			_event(10, "fair", 6, 9, "Zebra Fair"),
			_event(3, "festival", 4, 7, "Autumn Festival"),
			_event(8, "market", 5, 7, "Beta Market"),
			_event(4, "fair", 4, 6, "alpha Fair"),
		],
		"active": [
			_event(5, "market", 2, 6, "Delta Market"),
			_event(1, "festival", 1, 5, "Autumn Festival"),
		],
		"completed": [
			_event(6, "fair", 3, 5, "Night Fair"),
			_event(2, "market", 1, 3),
		],
	}


func _tie_payload() -> Dictionary:
	return {
		"ok": true, "open": true, "day": 5, "event_count": 4,
		"completed_events": 0, "kinds": [],
		"upcoming": [
			_event(30, "market", 5, 8, "Same"),
			_event(20, "market", 5, 8, "same"),
		],
		"active": [
			_event(25, "festival", 5, 8, "Same"),
		],
		"completed": [
			_event(10, "market", 5, 8, "SAME"),
		],
	}


func _empty_payload() -> Dictionary:
	return {
		"ok": true, "open": true, "day": 0, "event_count": 0,
		"completed_events": 0, "kinds": [],
		"upcoming": [], "active": [], "completed": [],
	}


func _market_only_payload() -> Dictionary:
	return {
		"ok": true, "open": true, "day": 4, "event_count": 2,
		"completed_events": 0, "kinds": [],
		"upcoming": [_event(41, "market", 6, 8, "Beta Market")],
		"active": [_event(40, "market", 2, 5, "Alpha Market")],
		"completed": [],
	}


func _export_ids_ids(rows: Array) -> Array:
	var ids: Array = []
	for row in rows:
		ids.append(int(str((row as Array)[0])))
	return ids


func _run() -> void:
	var time_ok := true
	var kind_ok := true
	var status_ok := true
	var name_ok := true
	var tie_ok := true
	var filter_ok := true
	var export_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	MenuSettings.apply_reduced_motion(true)
	_i18n = WorldI18n.new("en")
	_panel = EventsPanel.new()
	_panel.name = "EventsSortPanel"
	add_child(_panel)
	await get_tree().process_frame
	_panel.configure(_i18n)
	var export_dir := OS.get_user_data_dir().path_join("events_sort_smoke")
	_remove_tree(export_dir)
	DirAccess.make_dir_recursive_absolute(export_dir)
	_panel.set_export_dir(export_dir.path_join("out"))

	# --- Default: exact legacy order, label, export bytes -------------------
	var payload := _payload()
	_panel.open(payload)
	await get_tree().process_frame
	var default_text: String = _panel.export_text()
	var default_rows_json := JSON.stringify(_panel.export_rows())
	var default_export_ids := _export_ids_ids(_panel.export_rows())
	export_ok = _check(
		default_export_ids == DEFAULT_ORDER
			and _panel.row_ids() == DEFAULT_ORDER
			and _panel.sort_mode() == "default"
			and _panel.sort_text() == "Sort: Default"
			and _panel.filter_count("all") == 8
			and _panel.filter_count("festival") == 2
			and _panel.filter_count("market") == 3
			and _panel.filter_count("fair") == 3,
		"default.order_counts"
	) and export_ok
	export_ok = _check(
		default_text.ends_with("\n")
			and default_text.contains("\nID\tKind\tName\tKind label\tStatus\tState\tSchedule\t")
			and _panel.tsv_escape("a\tb") == "\"a\tb\"",
		"default.export_bytes"
	) and export_ok
	export_ok = _check(
		_panel.sort_button().focus_mode == Control.FOCUS_ALL
			and _panel.sort_button().has_theme_stylebox_override("focus")
			and _panel.sort_button().has_theme_stylebox_override("hover")
			and _panel.focus_ring_style_ok(),
		"default.focus_style"
	) and export_ok

	# --- Time: start_day / end_day / id across all statuses ----------------
	time_ok = _check(_panel.select_sort("time"), "time.select") and time_ok
	time_ok = _check(
		_panel.sort_mode() == "time" and _panel.sort_text() == "Sort: Time"
			and _panel.row_ids() == TIME_ORDER
			and _export_ids_ids(_panel.export_rows()) == TIME_ORDER
			and _panel.last_announcement_kind() == "sort"
			and _panel.last_announcement() == "Sorted by Time. 8 events.",
		"time.order"
	) and time_ok
	time_ok = _check(
		_panel.export_text() != default_text
			and _panel.live_region().accessibility_live == 1
			and _panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"time.live_export"
	) and time_ok

	# --- Kind: canonical festival/market/fair tokens, locale-independent ---
	kind_ok = _check(_panel.select_sort("kind"), "kind.select") and kind_ok
	kind_ok = _check(
		_panel.row_ids() == KIND_ORDER
			and _export_ids_ids(_panel.export_rows()) == KIND_ORDER
			and _panel.sort_text() == "Sort: Kind",
		"kind.order"
	) and kind_ok
	var en_kind_order: Array = _panel.row_ids()

	# --- Status: canonical upcoming/active/completed tokens -----------------
	status_ok = _check(_panel.select_sort("status"), "status.select") and status_ok
	var status_tokens: Array = []
	for row in _panel._rows:
		status_tokens.append(str((row as Dictionary).get("status", "")))
	status_ok = _check(
		_panel.row_ids() == STATUS_ORDER_IDS
			and _export_ids_ids(_panel.export_rows()) == STATUS_ORDER_IDS
			and status_tokens == [
				"upcoming", "upcoming", "upcoming", "upcoming",
				"active", "active", "completed", "completed",
			]
			and _panel.sort_text() == "Sort: Status",
		"status.order"
	) and status_ok

	# --- Name: raw name ascending case-insensitive, unnamed last ------------
	name_ok = _check(_panel.select_sort("name"), "name.select") and name_ok
	name_ok = _check(
		_panel.row_ids() == NAME_ORDER
			and _export_ids_ids(_panel.export_rows()) == NAME_ORDER
			and _panel.sort_text() == "Sort: Name",
		"name.order"
	) and name_ok
	# Locale switch never changes canonical kind/status or raw-name ordering.
	_i18n.set_locale("de")
	_panel.configure(_i18n)
	_panel.refresh(payload)
	name_ok = _check(
		_panel.sort_mode() == "name" and _panel.row_ids() == NAME_ORDER
			and _panel.sort_text() == "Sortierung: Name",
		"name.locale_kept"
	) and name_ok
	_panel.select_sort("kind", false)
	kind_ok = _check(
		_panel.row_ids() == en_kind_order and _panel.row_ids() == KIND_ORDER,
		"kind.de_locale_independent"
	) and kind_ok
	_panel.select_sort("status", false)
	status_ok = _check(_panel.row_ids() == STATUS_ORDER_IDS, "status.de_locale_independent") and status_ok
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	_panel.refresh(payload)

	# --- Explicit tie-breakers on equal keys --------------------------------
	_panel.close()
	_panel.open(_tie_payload())
	await get_tree().process_frame
	# Time: identical start/end -> id ascending (20 < 25 < 30 < 10? 10 is
	# completed but time ignores status, so id 10 first).
	_panel.select_sort("time", false)
	tie_ok = _check(_panel.row_ids() == [10, 20, 25, 30], "tie.time_id") and tie_ok
	# Kind canonical festival first then market; market ties time/id.
	_panel.select_sort("kind", false)
	tie_ok = _check(_panel.row_ids() == [25, 10, 20, 30], "tie.kind_canonical_id") and tie_ok
	# Status canonical upcoming(20,30) then active(25) then completed(10).
	_panel.select_sort("status", false)
	tie_ok = _check(_panel.row_ids() == [20, 30, 25, 10], "tie.status_canonical_id") and tie_ok
	# Name case-insensitive tie then time/id: 10,20,25,30 (all "same").
	_panel.select_sort("name", false)
	tie_ok = _check(_panel.row_ids() == [10, 20, 25, 30], "tie.name_case_time_id") and tie_ok
	# Original sequence is the final tie-breaker when even id is equal.
	var duplicate_rows := [
		{"id": 99, "kind": "market", "status": "upcoming", "start_day": 1, "end_day": 2, "text": "first", "raw": {"name": "Same"}},
		{"id": 99, "kind": "market", "status": "upcoming", "start_day": 1, "end_day": 2, "text": "second", "raw": {"name": "Same"}},
	]
	_panel.select_sort("name", false)
	var ordered: Array = _panel._order_rows(duplicate_rows)
	tie_ok = _check(
		ordered.size() == 2
			and str((ordered[0] as Dictionary).get("text", "")) == "first"
			and str((ordered[1] as Dictionary).get("text", "")) == "second",
		"tie.sequence_fallback"
	) and tie_ok
	# Unknown kind/status tokens sort deterministically after canonical ones.
	var unknown_rows := [
		{"id": 2, "kind": "zzz", "status": "zzz", "start_day": 1, "end_day": 2, "text": "u2", "raw": {}},
		{"id": 1, "kind": "aaa", "status": "aaa", "start_day": 1, "end_day": 2, "text": "u1", "raw": {}},
		{"id": 3, "kind": "fair", "status": "completed", "start_day": 1, "end_day": 2, "text": "k3", "raw": {}},
	]
	_panel.select_sort("kind", false)
	var ordered_kind: Array = _panel._order_rows(unknown_rows)
	_panel.select_sort("status", false)
	var ordered_status: Array = _panel._order_rows(unknown_rows)
	tie_ok = _check(
		int((ordered_kind[0] as Dictionary).get("id", -1)) == 3
			and int((ordered_kind[1] as Dictionary).get("id", -1)) == 1
			and int((ordered_kind[2] as Dictionary).get("id", -1)) == 2
			and int((ordered_status[0] as Dictionary).get("id", -1)) == 3
			and int((ordered_status[1] as Dictionary).get("id", -1)) == 1
			and int((ordered_status[2] as Dictionary).get("id", -1)) == 2,
		"tie.unknown_token_order"
	) and tie_ok

	# --- Filter + sort: visible subset, global counts, no-match distinct ----
	_panel.close()
	_panel.open(payload)
	await get_tree().process_frame
	_panel.select_filter("market")
	_panel.select_sort("time", false)
	filter_ok = _check(
		_panel.row_ids() == MARKET_TIME_ORDER
			and _panel.filter_count("all") == 8
			and _panel.filter_count("festival") == 2
			and _panel.filter_count("market") == 3
			and _panel.filter_count("fair") == 3
			and _panel.sort_text() == "Sort: Time",
		"filter.market_time"
	) and filter_ok
	_panel.select_sort("name", false)
	filter_ok = _check(
		_panel.row_ids() == MARKET_NAME_ORDER
			and _panel.filter_count("all") == 8
			and _panel.filter_text("market") == "Market (3)",
		"filter.market_name"
	) and filter_ok
	# Full export ignores the active Market filter and follows Name order.
	export_ok = _check(
		_export_ids_ids(_panel.export_rows()) == NAME_ORDER
			and _panel.row_count() == 3,
		"export.filter_independent_name"
	) and export_ok
	var copy_result: Dictionary = _panel.copy_events()
	export_ok = _check(
		bool(copy_result.get("ok", false))
			and int(copy_result.get("rows", 0)) == 8
			and str(copy_result.get("text", "")) == _panel.export_text()
			and _panel.last_copied_text() == _panel.export_text(),
		"export.copy_full_set"
	) and export_ok
	for mode in ["default", "time", "kind", "status", "name"]:
		_panel.select_sort(mode, false)
		var expected: Array = DEFAULT_ORDER
		match mode:
			"time": expected = TIME_ORDER
			"kind": expected = KIND_ORDER
			"status": expected = STATUS_ORDER_IDS
			"name": expected = NAME_ORDER
		var target := export_dir.path_join("events_%s.tsv" % mode)
		var result: Dictionary = _panel.export_events(target)
		export_ok = _check(
			bool(result.get("ok", false))
				and _export_ids_ids(_panel.export_rows()) == expected
				and FileAccess.get_file_as_string(target) == _panel.export_text()
				and _panel.last_exported_text() == _panel.export_text()
				and _panel.row_ids() == _expected_filtered(expected, "market"),
			"export.mode_%s_full_ordered" % mode
		) and export_ok
	_panel.select_sort("default", false)
	_panel.select_filter("all")
	export_ok = _check(
		_panel.export_text() == default_text
			and JSON.stringify(_panel.export_rows()) == default_rows_json,
		"export.default_restored_exact"
	) and export_ok

	# No-match under a filter stays distinct from true empty.
	_panel.close()
	_panel.open(_market_only_payload())
	await get_tree().process_frame
	_panel.select_filter("fair")
	_panel.select_sort("time", false)
	filter_ok = _check(
		_panel.row_count() == 0 and _panel.empty_visible()
			and _panel.is_no_match() and not _panel.rows_visible()
			and _panel.empty_text() == "No events match this filter."
			and _panel.empty_text() != "No events scheduled."
			and _panel.filter_count("all") == 2
			and _export_ids_ids(_panel.export_rows()) == [40, 41],
		"filter.nomatch_distinct_full_export"
	) and filter_ok
	_panel.select_sort("name")
	filter_ok = _check(
		_panel.row_count() == 0 and _panel.is_no_match()
			and _panel.empty_text() == "No events match this filter."
			and _panel.last_announcement() == "Sorted by Name. No events.",
		"filter.nomatch_sort_kept"
	) and filter_ok

	# True empty stays true empty under every sort mode and announces empty.
	_panel.close()
	_panel.open(_empty_payload())
	await get_tree().process_frame
	filter_ok = _check(
		_panel.row_count() == 0 and _panel.empty_visible()
			and not _panel.is_no_match()
			and _panel.empty_text() == "No events scheduled.",
		"empty.true_empty"
	) and filter_ok
	for mode in ["time", "kind", "status", "name", "default"]:
		_panel.select_sort(mode)
		filter_ok = _check(
			_panel.row_count() == 0 and not _panel.is_no_match()
				and _panel.empty_text() == "No events scheduled."
				and _panel.last_announcement_kind() == "sort"
				and _panel.last_announcement().contains("No events."),
			"empty.sort_%s" % mode
		) and filter_ok

	# --- Focus ring, cycling, refresh retention, picker, reset --------------
	_panel.close()
	_panel.open(payload)
	await get_tree().process_frame
	focus_ok = _check(
		_panel.action_ids().has("sort")
			and _panel.focus_action("sort")
			and _panel.focused_action_id() == "sort"
			and _panel.has_sort_focus()
			and not _panel.has_action_focus()
			and not _panel.focused_action() == "sort"
			and _panel.sort_button().focus_neighbor_top != NodePath("")
			and _panel.sort_button().focus_neighbor_bottom != NodePath("")
			and _panel.sort_button().focus_neighbor_left != NodePath(""),
		"focus.sort_ring"
	) and focus_ok
	focus_ok = _check(
		_panel.action_ids().find("filter:fair") < _panel.action_ids().find("sort")
			and _panel.action_ids().find("sort") < _panel.action_ids().find("row:4"),
		"focus.ring_order"
	) and focus_ok
	_panel.focus_sort()
	focus_ok = _check(_panel.handle_key(KEY_RIGHT) and _panel.sort_mode() == "time",
		"focus.key_right") and focus_ok
	focus_ok = _check(_panel.handle_key(KEY_RIGHT) and _panel.sort_mode() == "kind",
		"focus.key_right_2") and focus_ok
	focus_ok = _check(_panel.handle_key(KEY_LEFT) and _panel.sort_mode() == "time",
		"focus.key_left") and focus_ok
	_panel.focus_sort()
	_panel.select_sort("default", false)
	focus_ok = _check(_panel.handle_key(KEY_LEFT) and _panel.sort_mode() == "name",
		"focus.key_left_wrap") and focus_ok
	focus_ok = _check(_panel.handle_key(KEY_ENTER) and _panel.sort_mode() == "default",
		"focus.key_enter_cycle") and focus_ok
	focus_ok = _check(_panel.handle_key(KEY_SPACE) and _panel.sort_mode() == "time",
		"focus.key_space_cycle") and focus_ok
	focus_ok = _check(_panel.handle_key(KEY_A) and _panel.sort_mode() == "kind",
		"focus.key_a_cycle") and focus_ok
	focus_ok = _check(
		_panel.focused_action_id() == "sort" and _panel.has_sort_focus(),
		"focus.retained_after_cycles"
	) and focus_ok
	# RTL mirrors Left/Right cycling for keyboard and pad.
	_panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await get_tree().process_frame
	_panel.focus_sort()
	_panel.select_sort("default", false)
	focus_ok = _check(_panel.handle_key(KEY_LEFT) and _panel.sort_mode() == "time",
		"focus.rtl_left_next") and focus_ok
	focus_ok = _check(_panel.handle_key(KEY_RIGHT) and _panel.sort_mode() == "default",
		"focus.rtl_right_prev") and focus_ok
	pad_ok = _check(
		_panel.handle_pad("ui_left") and _panel.sort_mode() == "time"
			and _panel.has_sort_focus(),
		"pad.rtl_left_next"
	) and pad_ok
	pad_ok = _check(_panel.handle_pad("ui_right") and _panel.sort_mode() == "default",
		"pad.rtl_right_prev") and pad_ok
	_panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await get_tree().process_frame
	# Pad acceptance/left/right and ring traversal.
	_panel.focus_sort()
	pad_ok = _check(_panel.handle_pad("ui_right") and _panel.sort_mode() == "time",
		"pad.right") and pad_ok
	pad_ok = _check(_panel.handle_pad("ui_left") and _panel.sort_mode() == "default",
		"pad.left") and pad_ok
	pad_ok = _check(_panel.handle_pad("ui_accept") and _panel.sort_mode() == "time",
		"pad.accept") and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_up") and _panel.focused_action_id() == "filter:fair",
		"pad.up_to_filter"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_down") and _panel.focused_action_id() == "sort",
		"pad.down_to_sort"
	) and pad_ok
	# Pointer press cycles and retains Sort focus.
	var before_press: String = _panel.sort_mode()
	_panel.sort_button().pressed.emit()
	pad_ok = _check(
		before_press == "time" and _panel.sort_mode() == "kind"
			and _panel.focused_action_id() == "sort",
		"focus.pointer_press"
	) and pad_ok
	# Refresh keeps sort mode and Sort focus; renamed rows re-sort while focused.
	_panel.select_sort("name", false)
	_panel.focus_sort()
	var renamed := payload.duplicate(true)
	renamed["upcoming"][0]["name"] = "Aardvark Fair"
	_panel.refresh(renamed)
	focus_ok = _check(
		_panel.sort_mode() == "name" and _panel.focused_action_id() == "sort"
			and _panel.row_ids()[0] == 10,
		"focus.refresh_name_resort"
	) and focus_ok
	_panel.refresh(payload)
	# Focused row survives reorder by sort mode.
	_panel.focus_action("row:5")
	focus_ok = _check(_panel.focused_action_id() == "row:5", "focus.row_before_sort") and focus_ok
	_panel.select_sort("time", false)
	focus_ok = _check(
		_panel.focused_action_id() == "row:5" and _panel.row_ids() == TIME_ORDER,
		"focus.row_survives_reorder"
	) and focus_ok
	# Sort focus survives filter changes and empty refresh.
	_panel.focus_sort()
	_panel.select_filter("market")
	focus_ok = _check(
		_panel.focused_action_id() == "sort" and _panel.sort_mode() == "time"
			and _panel.row_ids() == MARKET_TIME_ORDER,
		"focus.filter_keeps_sort"
	) and focus_ok
	_panel.refresh(_empty_payload())
	focus_ok = _check(
		_panel.focused_action_id() == "sort" and _panel.sort_mode() == "time"
			and _panel.row_count() == 0,
		"focus.empty_refresh_keeps_sort"
	) and focus_ok
	_panel.refresh(payload)
	_panel.select_filter("all")
	# Location picker hides modal and restores Pick location while sort stays.
	_panel.select_sort("kind", false)
	_panel.focus_action("pick_location")
	_panel.handle_key(KEY_ENTER)
	focus_ok = _check(
		_panel.is_picking_location() and not _panel._modal.visible
			and _panel.sort_mode() == "kind",
		"focus.picker_keeps_sort"
	) and focus_ok
	_panel.handle_key(KEY_ESCAPE)
	focus_ok = _check(
		not _panel.is_picking_location() and _panel._modal.visible
			and _panel.focused_action_id() == "pick_location"
			and _panel.sort_mode() == "kind",
		"focus.picker_restores"
	) and focus_ok
	# Esc closes; reopen resets session sort to Default and focuses Pick location.
	_panel.focus_sort()
	_panel.handle_key(KEY_ESCAPE)
	focus_ok = _check(
		not _panel.is_open() and not _panel.has_sort_focus()
			and not _panel._modal.visible,
		"focus.esc_closes"
	) and focus_ok
	_panel.open(payload)
	await get_tree().process_frame
	focus_ok = _check(
		_panel.is_open() and _panel.sort_mode() == "default"
			and _panel.sort_text() == "Sort: Default"
			and _panel.focused_action_id() == "pick_location"
			and _panel.filter_mode() == "all",
		"focus.reopen_reset"
	) and focus_ok
	# Keyboard B still closes modal while Sort focused.
	_panel.focus_sort()
	_panel.handle_key(KEY_B)
	focus_ok = _check(not _panel.is_open(), "focus.b_closes") and focus_ok

	# --- EN/DE/pseudo labels, announcements, a11y bounds --------------------
	_panel.open(payload)
	await get_tree().process_frame
	_panel.configure(_i18n)
	var en_labels: Dictionary = _sort_labels()
	var en_name: String = _panel.sort_a11y_name()
	var en_desc: String = _panel.sort_a11y_description()
	var en_snapshot: Dictionary = _panel.accessibility_snapshot()
	_i18n.set_locale("de")
	_panel.configure(_i18n)
	_panel.refresh(payload)
	var de_labels: Dictionary = _sort_labels()
	var de_name: String = _panel.sort_a11y_name()
	var de_desc: String = _panel.sort_a11y_description()
	i18n_ok = _check(
		de_labels["default"] == "Sortierung: Standard"
			and de_labels["time"] == "Sortierung: Zeit"
			and de_labels["kind"] == "Sortierung: Art"
			and de_labels["status"] == "Sortierung: Status"
			and de_labels["name"] == "Sortierung: Name"
			and de_labels != en_labels
			and de_name != en_name and de_desc != en_desc
			and not de_name.contains("!base.ui.") and not de_desc.contains("!base.ui."),
		"i18n.de_labels_a11y"
	) and i18n_ok
	_panel.select_sort("time")
	i18n_ok = _check(
		_panel.last_announcement_kind() == "sort"
			and _panel.last_announcement() == "Sortiert nach Zeit. 8 Veranstaltungen."
			and _panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and _panel.status_text().length() <= A11Y_STATUS_LIMIT
			and not _panel.last_announcement().contains("!base.ui."),
		"i18n.de_announce"
	) and i18n_ok
	i18n_ok = _check(
		de_name.length() <= A11Y_NAME_LIMIT and de_desc.length() <= A11Y_NAME_LIMIT
			and _sort_snapshot_ok(_panel.accessibility_snapshot()),
		"i18n.de_bounds"
	) and i18n_ok
	# Pseudo expansion keeps every sort string within the 120-char bound.
	var pseudo_table := {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.events."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	_i18n.set_override_table(pseudo_table)
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	_panel.refresh(payload)
	_panel.select_sort("name")
	var pseudo_label: String = _panel.sort_text()
	var pseudo_name: String = _panel.sort_a11y_name()
	var pseudo_desc: String = _panel.sort_a11y_description()
	var pseudo_announcement: String = _panel.last_announcement()
	var pseudo_snapshot: Dictionary = _panel.accessibility_snapshot()
	i18n_ok = _check(
		pseudo_label.contains("«") and pseudo_name.contains("«") and pseudo_desc.contains("«")
			and pseudo_snapshot.get("sort_mode", "") == "name"
			and str(pseudo_snapshot.get("sort", "")).contains("«")
			and str(pseudo_snapshot.get("sort_desc", "")).contains("«")
			and not pseudo_label.contains("!base.ui.")
			and pseudo_label.length() <= A11Y_NAME_LIMIT
			and pseudo_name.length() <= A11Y_NAME_LIMIT
			and pseudo_desc.length() <= A11Y_NAME_LIMIT
			and pseudo_announcement.length() <= A11Y_NAME_LIMIT
			and _sort_snapshot_ok(pseudo_snapshot),
		"i18n.pseudo_bounds"
	) and i18n_ok
	_i18n.set_override_table({})
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	_panel.refresh(payload)
	_panel.select_sort("default", false)
	i18n_ok = _check(
		_panel.sort_text() == str(en_labels["default"])
			and _panel.sort_a11y_name() == en_name
			and _panel.sort_a11y_description() == en_desc
			and str(_panel.accessibility_snapshot().get("sort", "")) == str(en_snapshot.get("sort", "")),
		"i18n.en_restored"
	) and i18n_ok
	_panel.close()

	# --- Real world read-only checksums, key/pad routing, photo -------------
	var reduced_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	readonly_ok = _check(world.events_panel != null, "world.panel") and readonly_ok
	if world.events_panel != null:
		var world_panel = world.events_panel
		var road: Dictionary = world._add_road(180.0, 125.0, 200.0, 125.0)
		readonly_ok = _check(bool(road.get("ok", false)), "world.road_fixture") and readonly_ok
		var sched: Dictionary = world.core.event_schedule_at(world.SEED, "market", 0.0, 0.0)
		readonly_ok = _check(bool(sched.get("ok", false)), "world.schedule_fixture") and readonly_ok
		world._refresh_events_state(true)
		var before_checks := _world_checksums(world.core)
		var save_ok: bool = world._save_world(false)
		readonly_ok = _check(save_ok and FileAccess.file_exists(world.save_path),
			"world.save_fixture") and readonly_ok
		var save_before: PackedByteArray = FileAccess.get_file_as_bytes(world.save_path)
		readonly_ok = _check(
			world._open_events_panel() and world_panel.is_open()
				and world_panel.actions_visible(),
			"world.open_calendar"
		) and readonly_ok
		await get_tree().process_frame
		var cache_before := JSON.stringify(world.events_state_cache)
		var panel_state_before := JSON.stringify(world_panel._state)
		pad_ok = _check(
			world_panel.focus_sort() and world_panel.has_sort_focus(),
			"world.focus_sort"
		) and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(
			world_panel.sort_mode() == "time" and world_panel.has_sort_focus(),
			"world.key_right_cycle"
		) and pad_ok
		world._input(_pad_event(JOY_BUTTON_DPAD_RIGHT))
		pad_ok = _check(
			world_panel.sort_mode() == "kind" and world_panel.has_sort_focus(),
			"world.pad_right_cycle"
		) and pad_ok
		world._input(_pad_event(JOY_BUTTON_A))
		pad_ok = _check(
			world_panel.sort_mode() == "status" and world_panel.has_sort_focus(),
			"world.pad_a_cycle"
		) and pad_ok
		var copy_before: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == copy_before + 1
				and world_panel.has_sort_focus(),
			"world.ctrl_c_copy"
		) and pad_ok
		world_panel.select_sort("name", false)
		world_panel.select_filter("market")
		pad_ok = _check(
			world_panel.sort_mode() == "name" and world_panel.filter_mode() == "market",
			"world.filter_sort_state"
		) and pad_ok
		# Photo mode closes/hides and blocks sort input; reopen resets default.
		pad_ok = _check(
			world._enter_photo_mode() and not world_panel.is_open()
				and not world_panel.visible,
			"world.photo_hides"
		) and pad_ok
		pad_ok = _check(
			not world_panel.select_sort("kind")
				and world_panel.sort_mode() == "name",
			"world.photo_refuses_sort"
		) and pad_ok
		pad_ok = _check(
			world._exit_photo_mode() and world_panel.visible
				and not world_panel.is_open(),
			"world.photo_restores"
		) and pad_ok
		readonly_ok = _check(
			panel_state_before == JSON.stringify(world_panel._state)
				and _world_checksums(world.core) == before_checks
				and FileAccess.get_file_as_bytes(world.save_path) == save_before
				and JSON.stringify(world.events_state_cache) == cache_before,
			"world.readonly_state_checksums_save"
		) and readonly_ok
		world.i18n.set_locale("en")
		world_panel.open(world._events_panel_state())
		await get_tree().process_frame
		pad_ok = _check(
			world_panel.sort_mode() == "default"
				and world_panel.filter_mode() == "all"
				and world_panel.focused_action_id() == "pick_location",
			"world.reopen_reset"
		) and pad_ok
		world_panel.handle_key(KEY_ESCAPE)
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)

	_panel.queue_free()
	_remove_tree(export_dir)
	_report(time_ok, kind_ok, status_ok, name_ok, tie_ok, filter_ok,
		export_ok, focus_ok, pad_ok, i18n_ok, readonly_ok)


func _expected_filtered(order: Array, kind: String) -> Array:
	var ids_by_kind := {
		"festival": [1, 3],
		"market": [2, 5, 8],
		"fair": [4, 6, 10],
	}
	var allowed: Array = ids_by_kind.get(kind, [])
	var result: Array = []
	for id in order:
		if allowed.has(id):
			result.append(id)
	return result


func _sort_labels() -> Dictionary:
	var labels := {}
	var original: String = _panel.sort_mode()
	for mode in ["default", "time", "kind", "status", "name"]:
		_panel.select_sort(mode, false)
		labels[mode] = _panel.sort_text()
	_panel.select_sort(original, false)
	return labels


func _sort_snapshot_ok(snapshot: Dictionary) -> bool:
	for field in ["sort", "sort_desc", "sort_text"]:
		var text := str(snapshot.get(field, ""))
		if text.is_empty() or text.length() > A11Y_NAME_LIMIT or text.contains("!base.ui."):
			return false
	for action in snapshot.get("actions", []):
		var entry: Dictionary = action
		for field in ["name", "description"]:
			var text := str(entry.get(field, ""))
			if text.is_empty() or text.length() > A11Y_NAME_LIMIT or text.contains("!base.ui."):
				return false
	for field in ["title", "description", "summary", "summary_description", "hint", "live"]:
		var value = snapshot.get(field, "")
		if value is Dictionary:
			for key in ["name", "description"]:
				var text := str((value as Dictionary).get(key, ""))
				if text.length() > A11Y_NAME_LIMIT or text.contains("!base.ui."):
					return false
		else:
			var text := str(value)
			if text.length() > A11Y_NAME_LIMIT or text.contains("!base.ui."):
				return false
	return true


func _world_checksums(core) -> Dictionary:
	var population: Dictionary = core.population_state()
	var economy: Dictionary = core.economy_state()
	var construction: Dictionary = core.construction_sites()
	var events_state: Dictionary = core.events_state()
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(core.utilities_checksum()),
		"services": str(core.services_checksum()),
		"events": str(events_state.get("checksum", "")),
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


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _pad_event(button: int) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	return event


func _report(time_ok: bool, kind_ok: bool, status_ok: bool, name_ok: bool,
		tie_ok: bool, filter_ok: bool, export_ok: bool, focus_ok: bool,
		pad_ok: bool, i18n_ok: bool, readonly_ok: bool) -> void:
	var flags := {
		"time": time_ok, "kind": kind_ok, "status": status_ok, "name": name_ok,
		"tie": tie_ok, "filter": filter_ok, "export": export_ok,
		"focus": focus_ok, "pad": pad_ok, "i18n": i18n_ok,
		"readonly": readonly_ok,
	}
	if _failures.is_empty():
		print(
			"EVENTS_SORT status=ok checks=%d time=%d kind=%d status=%d name=%d tie=%d filter=%d export=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(time_ok), _flag(kind_ok), _flag(status_ok),
				_flag(name_ok), _flag(tie_ok), _flag(filter_ok),
				_flag(export_ok), _flag(focus_ok), _flag(pad_ok),
				_flag(i18n_ok), _flag(readonly_ok),
			]
		)
		print("EVENTS_SORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("EVENTS_SORT_FAIL %s" % failure)
	print(
		"EVENTS_SORT status=failed checks=%d time=%d kind=%d status=%d name=%d tie=%d filter=%d export=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks, _flag(time_ok), _flag(kind_ok), _flag(status_ok),
			_flag(name_ok), _flag(tie_ok), _flag(filter_ok),
			_flag(export_ok), _flag(focus_ok), _flag(pad_ok),
			_flag(i18n_ok), _flag(readonly_ok),
		]
	)
	print("EVENTS_SORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0
