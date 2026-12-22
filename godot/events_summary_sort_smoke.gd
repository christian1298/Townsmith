extends Control

## Headless contract for the F1 City events summary sort modes
## (docs/57 §5.14, docs/100 B-130).
##
## Drives the real `events_summary_panel.gd` with deterministic synthetic
## `events_state` payloads and covers:
##   default  - exact legacy active-then-upcoming order, label, and export bytes
##   time     - start_day / end_day / id across active and upcoming rows
##   kind     - canonical festival / market / fair tokens, locale-independent
##   status   - canonical active / upcoming tokens
##   tie      - explicit id and original-sequence tie-breakers, unknown tokens
##   export   - Copy/Export keep the full modeled set in the active order, with
##              the six-row display cap and overflow count unchanged
##   focus    - Sort joins the focus ring, cycles with keys/pad, keeps mode on
##              refresh, and resets to Default on reveal
##   pad      - Up/Down move between Sort, rows, and Copy; empty/unavailable
##              states hide and refuse sorting
##   i18n     - EN/DE labels, announcements, and pseudo-bounded a11y text
##   readonly - sorting leaves the raw payload and session state alone
##
## Prints:
##   EVENTS_SUMMARY_SORT status=ok checks=<n> default=1 time=1 kind=1 status=1 tie=1 export=1 focus=1 pad=1 i18n=1 readonly=1
##   EVENTS_SUMMARY_SORT_SMOKE status=ok

const WorldI18n = preload("res://world_i18n.gd")
const EventsSummaryPanel = preload("res://events_summary_panel.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const DEFAULT_ORDER := [3, 4, 10, 1, 2, 20, 21]
const TIME_ORDER := [10, 3, 4, 1, 2, 20, 21]
const KIND_ORDER := [10, 1, 21, 3, 2, 4, 20]
const STATUS_ORDER := [10, 3, 4, 1, 2, 20, 21]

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


func _event(id: int, kind: String, start_day: int, end_day: int, extra: Dictionary = {}) -> Dictionary:
	var row := {
		"id": id,
		"kind": kind,
		"start_day": start_day,
		"end_day": end_day,
		"duration_days": end_day - start_day,
		"cost": 800,
		"happiness_per_day": 0.08,
	}
	for key in extra:
		row[key] = extra[key]
	return row


func _payload() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"day": 4,
		"active": [
			_event(10, "festival", 1, 9),
			_event(3, "market", 2, 5),
			_event(4, "fair", 2, 5),
		],
		"upcoming": [
			_event(20, "fair", 9, 13),
			_event(2, "market", 6, 9),
			_event(1, "festival", 6, 8),
			_event(21, "festival", 10, 13),
		],
	}


func _tie_payload() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"day": 5,
		"active": [_event(30, "market", 5, 8)],
		"upcoming": [_event(10, "market", 5, 8)],
	}


func _row_ids() -> Array:
	var ids: Array = []
	for index in _panel.row_count():
		ids.append(_panel.row_event_id(index))
	return ids


func _export_ids() -> Array:
	var ids: Array = []
	for row in _panel.export_rows():
		ids.append(int(str((row as Array)[2])))
	return ids


func _run() -> void:
	var default_ok := true
	var time_ok := true
	var kind_ok := true
	var status_ok := true
	var tie_ok := true
	var export_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	_i18n = WorldI18n.new("en")
	_panel = EventsSummaryPanel.new()
	_panel.name = "EventsSummarySortPanel"
	add_child(_panel)
	await get_tree().process_frame
	_panel.configure(_i18n)
	var export_dir := OS.get_user_data_dir().path_join("events_summary_sort_smoke")
	_remove_tree(export_dir)
	DirAccess.make_dir_recursive_absolute(export_dir)
	_panel.set_export_dir(export_dir.path_join("out"))
	var payload := _payload()
	_panel.refresh(payload)
	await get_tree().process_frame

	# --- Default: exact legacy order, label, cap, export bytes -------------
	var default_text: String = _panel.export_text()
	var default_rows_json := JSON.stringify(_panel.export_rows())
	default_ok = _check(
		_panel.sort_mode() == "default"
			and _panel.sort_text() == "Sort: Default"
			and _panel.sort_active() == false
			and _row_ids() == DEFAULT_ORDER.slice(0, 6)
			and _export_ids() == DEFAULT_ORDER
			and _panel.row_count() == 6
			and _panel.overflow_text().contains("+1 more events"),
		"default.order_cap"
	) and default_ok
	default_ok = _check(
		_panel.sort_button().focus_mode == Control.FOCUS_ALL
			and _panel.sort_button().has_theme_stylebox_override("focus")
			and _panel.sort_button().has_theme_stylebox_override("hover")
			and _panel.sort_button().disabled == false,
		"default.focus_style"
	) and default_ok

	# --- Time: start_day / end_day / id across statuses --------------------
	time_ok = _check(_panel.select_sort("time"), "time.select") and time_ok
	time_ok = _check(
		_panel.sort_mode() == "time"
			and _panel.sort_active()
			and _panel.sort_text() == "Sort: Time"
			and _row_ids() == TIME_ORDER.slice(0, 6)
			and _export_ids() == TIME_ORDER
			and _panel.last_announcement_kind() == "sort"
			and _panel.last_announcement() == "Sorted by Time. 7 events."
			and _panel.export_text() != default_text,
		"time.order_announce"
	) and time_ok

	# --- Kind: canonical festival/market/fair, locale-independent ---------
	kind_ok = _check(_panel.select_sort("kind"), "kind.select") and kind_ok
	kind_ok = _check(
		_panel.sort_text() == "Sort: Kind"
			and _row_ids() == KIND_ORDER.slice(0, 6)
			and _export_ids() == KIND_ORDER,
		"kind.order"
	) and kind_ok
	var en_kind_order: Array = _row_ids()

	# --- Status: canonical active/upcoming --------------------------------
	status_ok = _check(_panel.select_sort("status"), "status.select") and status_ok
	status_ok = _check(
		_panel.sort_text() == "Sort: Status"
			and _row_ids() == STATUS_ORDER.slice(0, 6)
			and _export_ids() == STATUS_ORDER,
		"status.order"
	) and status_ok

	# Locale switch never changes canonical kind/status ordering.
	_i18n.set_locale("de")
	_panel.configure(_i18n)
	_panel.refresh(payload)
	_panel.select_sort("kind", false)
	kind_ok = _check(
		_row_ids() == en_kind_order and _row_ids() == KIND_ORDER.slice(0, 6)
			and _panel.sort_text() == "Sortierung: Art",
		"kind.de_locale_independent"
	) and kind_ok
	_panel.select_sort("status", false)
	status_ok = _check(
		_row_ids() == STATUS_ORDER.slice(0, 6), "status.de_locale_independent"
	) and status_ok
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	_panel.refresh(payload)

	# --- Explicit tie-breakers on equal keys -------------------------------
	_panel.refresh(_tie_payload())
	await get_tree().process_frame
	_panel.select_sort("time", false)
	tie_ok = _check(_row_ids() == [10, 30], "tie.time_id") and tie_ok
	_panel.select_sort("status", false)
	tie_ok = _check(_row_ids() == [30, 10], "tie.status_rank") and tie_ok
	_panel.select_sort("kind", false)
	tie_ok = _check(_row_ids() == [10, 30], "tie.kind_time_id") and tie_ok
	var duplicate_rows := [
		{"id": 99, "kind": "market", "status": "upcoming", "start_day": 1, "end_day": 2, "text": "first"},
		{"id": 99, "kind": "market", "status": "upcoming", "start_day": 1, "end_day": 2, "text": "second"},
	]
	_panel.select_sort("time", false)
	var ordered: Array = _panel._order_rows(duplicate_rows)
	tie_ok = _check(
		ordered.size() == 2
			and str((ordered[0] as Dictionary).get("text", "")) == "first"
			and str((ordered[1] as Dictionary).get("text", "")) == "second",
		"tie.sequence_fallback"
	) and tie_ok
	var unknown_rows := [
		{"id": 2, "kind": "zzz", "status": "zzz", "start_day": 1, "end_day": 2},
		{"id": 1, "kind": "aaa", "status": "aaa", "start_day": 1, "end_day": 2},
		{"id": 3, "kind": "fair", "status": "upcoming", "start_day": 1, "end_day": 2},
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

	# --- Copy/Export keep the full modeled set in the active order ---------
	_panel.refresh(payload)
	await get_tree().process_frame
	var expected_by_mode := {
		"default": DEFAULT_ORDER,
		"time": TIME_ORDER,
		"kind": KIND_ORDER,
		"status": STATUS_ORDER,
	}
	for mode in ["default", "time", "kind", "status"]:
		_panel.select_sort(str(mode), false)
		var expected: Array = expected_by_mode[mode]
		var target := export_dir.path_join("summary_%s.tsv" % mode)
		var result: Dictionary = _panel.export_events(target)
		export_ok = _check(
			bool(result.get("ok", false))
				and _export_ids() == expected
				and FileAccess.get_file_as_string(target) == _panel.export_text()
				and _panel.last_exported_text() == _panel.export_text(),
			"export.mode_%s" % mode
		) and export_ok
		var copy_result: Dictionary = _panel.copy_events()
		export_ok = _check(
			bool(copy_result.get("ok", false))
				and int(copy_result.get("rows", 0)) == 7
				and str(copy_result.get("text", "")) == _panel.export_text()
				and _panel.last_copied_text() == _panel.export_text(),
			"export.copy_%s" % mode
		) and export_ok
	_panel.select_sort("default", false)
	export_ok = _check(
		JSON.stringify(_panel.export_rows()) == default_rows_json
			and _panel.export_text() == default_text,
		"export.default_restored_exact"
	) and export_ok

	# --- Focus ring, key/pad cycling, refresh retention, reveal reset ------
	focus_ok = _check(
		_panel.focus_sort() and _panel.has_sort_focus()
			and _panel.has_action_focus()
			and _panel.focused_action() == "sort",
		"focus.sort"
	) and focus_ok
	focus_ok = _check(
		_panel.handle_key(KEY_RIGHT) and _panel.sort_mode() == "time",
		"focus.key_right"
	) and focus_ok
	focus_ok = _check(
		_panel.handle_key(KEY_LEFT) and _panel.sort_mode() == "default",
		"focus.key_left"
	) and focus_ok
	focus_ok = _check(
		_panel.handle_key(KEY_ENTER) and _panel.sort_mode() == "time",
		"focus.key_enter"
	) and focus_ok
	focus_ok = _check(
		_panel.handle_key(KEY_SPACE) and _panel.sort_mode() == "kind",
		"focus.key_space"
	) and focus_ok
	focus_ok = _check(
		_panel.handle_key(KEY_A) and _panel.sort_mode() == "status",
		"focus.key_a"
	) and focus_ok
	focus_ok = _check(
		_panel.handle_key(KEY_LEFT) and _panel.sort_mode() == "kind",
		"focus.key_left_wrap"
	) and focus_ok
	pad_ok = _check(
		_panel.handle_pad("ui_right") and _panel.sort_mode() == "status",
		"pad.right"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_accept") and _panel.sort_mode() == "default",
		"pad.accept_wrap"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_up") and _panel.focused_index() == _panel.row_count() - 1,
		"pad.up_to_last_row"
	) and pad_ok
	pad_ok = _check(_panel.focus_sort(), "pad.refocus") and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_down") and _panel.focused_action() == "copy",
		"pad.down_to_copy"
	) and pad_ok
	pad_ok = _check(
		_panel.handle_pad("ui_left") and _panel.focused_action() == "sort",
		"pad.left_from_copy"
	) and pad_ok
	_panel.select_sort("kind", false)
	_panel.focus_sort()
	_panel.refresh(payload)
	focus_ok = _check(
		_panel.sort_mode() == "kind" and _panel.has_sort_focus()
			and _row_ids() == KIND_ORDER.slice(0, 6),
		"focus.refresh_keeps_mode_focus"
	) and focus_ok
	_panel.reveal()
	focus_ok = _check(
		_panel.sort_mode() == "default" and _row_ids() == DEFAULT_ORDER.slice(0, 6),
		"focus.reveal_resets"
	) and focus_ok

	# Empty and unavailable models hide and refuse the Sort control.
	_panel.refresh({"ok": true, "day": 0, "active": [], "upcoming": []})
	pad_ok = _check(
		not _panel.sort_button().is_visible_in_tree()
			and not _panel.select_sort("time")
			and not _panel.cycle_sort(),
		"pad.empty_refuses"
	) and pad_ok
	_panel.refresh({"ok": false})
	pad_ok = _check(
		not _panel.sort_button().is_visible_in_tree()
			and not _panel.select_sort("time"),
		"pad.unavailable_refuses"
	) and pad_ok
	_panel.refresh(payload)
	pad_ok = _check(
		_panel.sort_button().is_visible_in_tree()
			and _panel.sort_mode() == "default",
		"pad.restore"
	) and pad_ok

	# --- EN/DE labels, announcements, pseudo-bounded a11y -----------------
	var en_labels: Dictionary = _sort_labels()
	var en_name: String = _panel.sort_a11y_name()
	var en_desc: String = _panel.sort_a11y_description()
	_i18n.set_locale("de")
	_panel.configure(_i18n)
	_panel.refresh(payload)
	var de_labels: Dictionary = _sort_labels()
	i18n_ok = _check(
		de_labels["default"] == "Sortierung: Standard"
			and de_labels["time"] == "Sortierung: Zeit"
			and de_labels["kind"] == "Sortierung: Art"
			and de_labels["status"] == "Sortierung: Status"
			and de_labels != en_labels
			and _panel.sort_a11y_name() != en_name
			and _panel.sort_a11y_description() != en_desc
			and not _panel.sort_a11y_name().contains("!base.ui.")
			and not _panel.sort_a11y_description().contains("!base.ui."),
		"i18n.de_labels"
	) and i18n_ok
	_panel.select_sort("time")
	i18n_ok = _check(
		_panel.last_announcement_kind() == "sort"
			and _panel.last_announcement() == "Sortiert nach Zeit. 7 Veranstaltungen."
			and _panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and _panel.status_text().length() <= A11Y_STATUS_LIMIT
			and not _panel.last_announcement().contains("!base.ui."),
		"i18n.de_announce"
	) and i18n_ok
	var pseudo_table := {}
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table.keys():
		if str(key).begins_with("base.ui.events_summary."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	_i18n.set_override_table(pseudo_table)
	_i18n.set_locale("en")
	_panel.configure(_i18n)
	_panel.refresh(payload)
	_panel.select_sort("status")
	var pseudo_text: String = _panel.sort_text()
	var pseudo_name: String = _panel.sort_a11y_name()
	var pseudo_desc: String = _panel.sort_a11y_description()
	var pseudo_announcement: String = _panel.last_announcement()
	var pseudo_snapshot: Dictionary = _panel.accessibility_snapshot()
	i18n_ok = _check(
		pseudo_text.contains("«") and pseudo_name.contains("«") and pseudo_desc.contains("«")
			and str(pseudo_snapshot.get("sort", "")).contains("«")
			and str(pseudo_snapshot.get("sort_text", "")).contains("«")
			and str(pseudo_snapshot.get("sort_mode", "")) == "status"
			and pseudo_text.length() <= A11Y_NAME_LIMIT
			and pseudo_name.length() <= A11Y_NAME_LIMIT
			and pseudo_desc.length() <= A11Y_DESCRIPTION_LIMIT
			and pseudo_announcement.length() <= A11Y_NAME_LIMIT
			and not pseudo_text.contains("!base.ui.")
			and not pseudo_name.contains("!base.ui.")
			and not pseudo_desc.contains("!base.ui.")
			and not pseudo_announcement.contains("!base.ui."),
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
			and _panel.sort_a11y_description() == en_desc,
		"i18n.en_restored"
	) and i18n_ok

	# --- Session-only: no payload, state, or file mutation -----------------
	var raw_before := JSON.stringify(_panel._raw_state)
	var session_dir := export_dir.path_join("session_only")
	DirAccess.make_dir_recursive_absolute(session_dir)
	for mode in ["time", "kind", "status", "default"]:
		_panel.select_sort(str(mode), false)
	readonly_ok = _check(
		JSON.stringify(_panel._raw_state) == raw_before
			and not _panel.state().has("sort")
			and not _panel.state().has("sort_mode")
			and _panel.sort_mode() == "default"
			and _dir_entries(session_dir).is_empty(),
		"readonly.session_only"
	) and readonly_ok

	_panel.queue_free()
	_remove_tree(export_dir)
	_report(default_ok, time_ok, kind_ok, status_ok, tie_ok, export_ok,
		focus_ok, pad_ok, i18n_ok, readonly_ok)


func _sort_labels() -> Dictionary:
	var labels := {}
	var original: String = _panel.sort_mode()
	for mode in ["default", "time", "kind", "status"]:
		_panel.select_sort(mode, false)
		labels[mode] = _panel.sort_text()
	_panel.select_sort(original, false)
	return labels


func _dir_entries(path: String) -> Array:
	var entries: Array = []
	var dir := DirAccess.open(path)
	if dir == null:
		return entries
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			entries.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	return entries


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


func _report(
	default_ok: bool,
	time_ok: bool,
	kind_ok: bool,
	status_ok: bool,
	tie_ok: bool,
	export_ok: bool,
	focus_ok: bool,
	pad_ok: bool,
	i18n_ok: bool,
	readonly_ok: bool
) -> void:
	var flags := [
		default_ok, time_ok, kind_ok, status_ok, tie_ok,
		export_ok, focus_ok, pad_ok, i18n_ok, readonly_ok,
	]
	if _failures.is_empty() and flags.all(func(value): return value):
		print(
			"EVENTS_SUMMARY_SORT status=ok checks=%d default=1 time=1 kind=1 "
			% _checks
			+ "status=1 tie=1 export=1 focus=1 pad=1 i18n=1 readonly=1"
		)
		print("EVENTS_SUMMARY_SORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("EVENTS_SUMMARY_SORT_FAIL %s" % failure)
	print(
		"EVENTS_SUMMARY_SORT status=failed checks=%d default=%d time=%d kind=%d "
		% [_checks, _flag(default_ok), _flag(time_ok), _flag(kind_ok)]
		+ "status=%d tie=%d export=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_flag(status_ok), _flag(tie_ok), _flag(export_ok), _flag(focus_ok),
			_flag(pad_ok), _flag(i18n_ok), _flag(readonly_ok),
		]
	)
	print("EVENTS_SUMMARY_SORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0
