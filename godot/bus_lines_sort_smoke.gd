extends Node

## Headless contract for the bus lines overview Sort control in
## `godot/bus_lines.gd` (docs/56, docs/102).
##
## Covers Default ascending-id order and bytes, Name (visible name ascending,
## numeric-aware, id tie), Stops (descending, name/id tie), Length (descending,
## unmeasured last, name/id tie), cycle/direct selection, the shared displayed
## row and Copy/Export order, focus/pad/keyboard/click, empty/closed refusals,
## EN/DE/pseudo-bounded a11y, and an unchanged read-only line model.
##
## Run with `--headless`; prints exactly:
##
##   BUS_LINES_SORT status=ok checks=<n> default=1 name=1 stops=1 length=1 tie=1 display=1 export=1 focus=1 pad=1 i18n=1 readonly=1

const BusLines = preload("res://bus_lines.gd")
const WorldI18n = preload("res://world_i18n.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_STATUS_LIMIT := 160
const COL_ID := 0
const MODE_ORDER := ["default", "name", "stops", "length"]
const SORT_KEYS := [
	"base.ui.bus.lines.sort.default",
	"base.ui.bus.lines.sort.name",
	"base.ui.bus.lines.sort.stops",
	"base.ui.bus.lines.sort.length",
	"base.ui.bus.lines.sort.label",
	"base.ui.bus.lines.sort.a11y_name",
	"base.ui.bus.lines.sort.desc",
	"base.ui.bus.lines.sort.announce",
	"base.ui.bus.lines.sort.announce_empty",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _overlay


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _line(id: int, stops: PackedInt32Array, overrides: Dictionary = {}) -> Dictionary:
	var entry := {
		"id": id,
		"name": "Line %d" % id,
		"label": "Line %d" % id,
		"stops": stops,
		"capacity": 40,
		"headway_s": 600,
		"fare": 2.0,
		"service_start_min": -1,
		"service_end_min": -1,
		"service_window_min": 1440,
		"service_window_s": 86400,
		"service_hours": "24h",
		"checksum": "c%03d" % id,
	}
	for key in overrides.keys():
		entry[key] = overrides[key]
	return entry


## Deliberately shuffled payload with ties in every non-Default mode:
##   name   - Alpha twice (id tie) and Zone 2 before Zone 10 (natural digits)
##   stops  - three 2-stop lines tie, broken by name then id
##   length - two 10 m lines tie, broken by name
func _payload() -> Dictionary:
	return {
		"ok": true, "open": true, "seed": SEED, "count": 5,
		"lines": [
			_line(10, PackedInt32Array([0, 0, 3, 0, 3, 4]), {
				"name": "Zone 10", "label": "Zone 10",
			}),
			_line(2, PackedInt32Array([0, 0, 0, 10]), {
				"name": "Alpha", "label": "Alpha",
			}),
			_line(7, PackedInt32Array([0, 0, 2, 0, 2, 2, 0, 2]), {
				"name": "Alpha", "label": "Alpha",
			}),
			_line(5, PackedInt32Array([0, 0, 10, 0]), {
				"name": "", "label": "Line 5",
			}),
			_line(1, PackedInt32Array([0, 0, 1, 0]), {
				"name": "Zone 2", "label": "Zone 2",
			}),
		],
		"checksum": "feedface",
	}


func _empty_payload() -> Dictionary:
	return {
		"ok": true, "open": true, "seed": SEED, "count": 0,
		"lines": [], "checksum": "0000000000000000",
	}


func _expected_order(mode: String) -> Array:
	match mode:
		"name":
			return [2, 7, 5, 1, 10]
		"stops":
			return [7, 10, 2, 5, 1]
		"length":
			return [2, 5, 10, 7, 1]
	return [1, 2, 5, 7, 10]


func _ids_of_rows(rows: Array) -> Array:
	var ids: Array = []
	for row in rows:
		ids.append(int(str((row as Array)[COL_ID])))
	return ids


func _rows_by_id(rows: Array) -> Dictionary:
	var by_id: Dictionary = {}
	for row in rows:
		var cells: Array = row
		by_id[str(cells[COL_ID])] = JSON.stringify(cells)
	return by_id


func _json_map(by_id: Dictionary) -> String:
	var keys: Array = by_id.keys()
	keys.sort()
	var parts := PackedStringArray()
	for key in keys:
		parts.append("%s=%s" % [str(key), str(by_id[key])])
	return "|".join(parts)


## Displayed rows are `Line {id} · ...`; pull the leading id back out.
func _display_ids() -> Array:
	var ids: Array = []
	for text in _overlay.overview_row_texts():
		var head := str(text).split(" · ")[0]
		ids.append(int(head.split(" ")[-1]))
	return ids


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


func _placeholders(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var found: Array = []
	for match in re.search_all(text):
		found.append(match.get_string())
	found.sort()
	return ",".join(found)


func _bounded(value: String) -> bool:
	return value.length() <= A11Y_NAME_LIMIT and not value.contains("!base.ui.")


func _run() -> void:
	var default_ok := true
	var name_ok := true
	var stops_ok := true
	var length_ok := true
	var tie_ok := true
	var display_ok := true
	var export_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = WorldI18n.new("en")
	_overlay = BusLines.new()
	_overlay.name = "BusLinesOverviewSort"
	add_child(_overlay)
	_overlay.configure(null, SEED, i18n)
	await get_tree().process_frame
	var base := OS.get_user_data_dir().path_join("bus_lines_sort_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	_overlay.refresh_committed(_payload())

	# --- Default: historical ascending-id order and bytes -------------------
	default_ok = _check(
		not _overlay.overview_open() and not _overlay.sort_available()
			and _overlay.sort_mode() == "default"
			and _overlay.sort_modes() == MODE_ORDER
			and _overlay.sort_text() == "Sort: Default"
			and not _overlay.cycle_sort(1),
		"default.closed_defaults"
	) and default_ok
	default_ok = _check(
		_overlay.sort_button().focus_mode == Control.FOCUS_ALL,
		"default.focusable"
	) and default_ok
	_overlay.open_overview()
	default_ok = _check(
		_overlay.overview_open()
			and _overlay.overview_action_ids() == ["sort", "copy", "export", "close"]
			and _overlay.overview_focused_id() == "copy"
			and _overlay.sort_available(),
		"default.open_ring"
	) and default_ok
	var baseline_text: String = _overlay.export_text()
	var baseline_rows: Dictionary = _rows_by_id(_overlay.export_rows())
	default_ok = _check(
		_ids_of_rows(_overlay.export_rows()) == _expected_order("default")
			and _display_ids() == _expected_order("default")
			and _overlay.sort_mode() == "default",
		"default.order"
	) and default_ok
	default_ok = _check(
		_overlay.overview_row_count() == 5
			and baseline_text.begins_with("# Bus lines overview — 5 lines · 13 stops · — riders\n"),
		"default.rows_summary"
	) and default_ok

	# --- Name: ascending visible name, numeric-aware, id tie ----------------
	name_ok = _check(_overlay.select_sort("name"), "name.select") and name_ok
	name_ok = _check(
		_overlay.sort_mode() == "name"
			and _overlay.sort_text() == "Sort: Name"
			and _ids_of_rows(_overlay.export_rows()) == _expected_order("name")
			and _display_ids() == _expected_order("name"),
		"name.order"
	) and name_ok
	name_ok = _check(
		_overlay.overview_last_announcement() == "Sorted by Name. 5 lines."
			and _overlay.overview_last_announcement_kind() == "sort"
			and _overlay.overview_last_announcement().length() <= A11Y_NAME_LIMIT,
		"name.announce"
	) and name_ok
	var name_order: Array = _ids_of_rows(_overlay.export_rows())
	tie_ok = _check(
		name_order.find(2) < name_order.find(7),
		"tie.name_id"
	) and tie_ok
	tie_ok = _check(
		name_order.find(1) < name_order.find(10),
		"tie.name_natural_numeric"
	) and tie_ok

	# --- Stops: descending, name then id tie --------------------------------
	stops_ok = _check(_overlay.select_sort("stops"), "stops.select") and stops_ok
	stops_ok = _check(
		_overlay.sort_mode() == "stops"
			and _overlay.sort_text() == "Sort: Stops"
			and _ids_of_rows(_overlay.export_rows()) == _expected_order("stops")
			and _display_ids() == _expected_order("stops"),
		"stops.order"
	) and stops_ok
	stops_ok = _check(
		_overlay.overview_last_announcement() == "Sorted by Stops. 5 lines."
			and int(_overlay.export_rows()[0][COL_ID]) == 7,
		"stops.most_first"
	) and stops_ok
	var stops_order: Array = _ids_of_rows(_overlay.export_rows())
	tie_ok = _check(
		stops_order.find(2) < stops_order.find(5)
			and stops_order.find(5) < stops_order.find(1),
		"tie.stops_name"
	) and tie_ok

	# --- Length: descending, unmeasured last, name tie ----------------------
	length_ok = _check(_overlay.select_sort("length"), "length.select") and length_ok
	length_ok = _check(
		_overlay.sort_mode() == "length"
			and _overlay.sort_text() == "Sort: Length"
			and _ids_of_rows(_overlay.export_rows()) == _expected_order("length")
			and _display_ids() == _expected_order("length"),
		"length.order"
	) and length_ok
	length_ok = _check(
		_overlay.overview_last_announcement() == "Sorted by Length. 5 lines."
			and int(_overlay.export_rows()[0][COL_ID]) == 2
			and int(_overlay.export_rows()[-1][COL_ID]) == 1,
		"length.longest_first"
	) and length_ok
	var length_order: Array = _ids_of_rows(_overlay.export_rows())
	tie_ok = _check(
		length_order.find(2) < length_order.find(5),
		"tie.length_name"
	) and tie_ok

	# --- Cycle, alias, refusal, reset ---------------------------------------
	default_ok = _check(
		_overlay.select_sort("default", false)
			and _overlay.cycle_sort(1) and _overlay.sort_mode() == "name"
			and _overlay.cycle_sort(1) and _overlay.sort_mode() == "stops"
			and _overlay.cycle_sort(1) and _overlay.sort_mode() == "length"
			and _overlay.cycle_sort(1) and _overlay.sort_mode() == "default"
			and _overlay.cycle_sort(-1) and _overlay.sort_mode() == "length",
		"default.cycle_wraps"
	) and default_ok
	default_ok = _check(
		_overlay.select_sort("", false) and _overlay.sort_mode() == "default",
		"default.empty_alias"
	) and default_ok
	default_ok = _check(
		not _overlay.select_sort("bogus", false) and _overlay.sort_mode() == "default",
		"default.unknown_refused"
	) and default_ok
	_overlay.select_sort("name", false)
	_overlay.reset_sort(false)
	default_ok = _check(
		_overlay.sort_mode() == "default" and _overlay.sort_text() == "Sort: Default",
		"default.reset"
	) and default_ok

	# --- Display and Copy/Export share the active order ---------------------
	var captured := {"text": ""}
	_overlay.set_clipboard_writer(func(text: String) -> bool:
		captured["text"] = text
		return true
	)
	for mode in MODE_ORDER:
		_overlay.select_sort(str(mode), false)
		var expected := _expected_order(str(mode))
		var text: String = _overlay.export_text()
		var copy_result: Dictionary = _overlay.copy_bus_lines()
		var export_result: Dictionary = _overlay.export_bus_lines(
			base.path_join("%s.tsv" % str(mode))
		)
		export_ok = _check(
			_ids_of_rows(_overlay.export_rows()) == expected
				and _display_ids() == expected,
			"export.%s_order" % str(mode)
		) and export_ok
		export_ok = _check(
			str(copy_result.get("text", "")) == text
				and str(captured.get("text", "")) == text
				and _overlay.last_copied_text() == text,
			"export.%s_copy" % str(mode)
		) and export_ok
		export_ok = _check(
			bool(export_result.get("ok", false))
				and str(export_result.get("text", "")) == text
				and _overlay.last_exported_text() == text
				and FileAccess.get_file_as_string(
					base.path_join("%s.tsv" % str(mode))) == text,
			"export.%s_file" % str(mode)
		) and export_ok
		export_ok = _check(
			_json_map(_rows_by_id(_overlay.export_rows())) == _json_map(baseline_rows),
			"export.%s_rows" % str(mode)
		) and export_ok
	_overlay.select_sort("default", false)
	export_ok = _check(
		_overlay.export_text() == baseline_text
			and _json_map(_rows_by_id(_overlay.export_rows())) == _json_map(baseline_rows),
		"export.default_restored"
	) and export_ok

	# --- Focus / pad / keyboard / click -------------------------------------
	focus_ok = _check(_overlay.focus_sort(), "focus.sort_grab") and focus_ok
	focus_ok = _check(
		_overlay.has_sort_focus() and _overlay.overview_focused_id() == "sort",
		"focus.sort_state"
	) and focus_ok
	focus_ok = _check(
		_overlay.sort_a11y_name() == "Sort bus lines: Default"
			and _overlay.sort_a11y_description().contains("Left, or Right")
			and _bounded(_overlay.sort_text())
			and _bounded(_overlay.sort_a11y_name())
			and _bounded(_overlay.sort_a11y_description()),
		"focus.sort_a11y"
	) and focus_ok
	focus_ok = _check(
		not _overlay.sort_button().focus_neighbor_left.is_empty()
			and not _overlay.sort_button().focus_neighbor_right.is_empty()
			and not _overlay.sort_button().focus_neighbor_top.is_empty()
			and not _overlay.sort_button().focus_neighbor_bottom.is_empty()
			and _overlay.sort_button().has_theme_stylebox_override("focus"),
		"focus.sort_neighbors"
	) and focus_ok
	pad_ok = _check(
		_overlay.handle_key(KEY_RIGHT) and _overlay.sort_mode() == "name"
			and _overlay.handle_key(KEY_RIGHT) and _overlay.sort_mode() == "stops"
			and _overlay.handle_key(KEY_LEFT) and _overlay.sort_mode() == "name"
			and _overlay.has_sort_focus(),
		"pad.key_left_right"
	) and pad_ok
	pad_ok = _check(
		_overlay.handle_pad("ui_accept") and _overlay.sort_mode() == "stops"
			and _overlay.handle_pad("ui_right") and _overlay.sort_mode() == "length"
			and _overlay.handle_pad("ui_left") and _overlay.sort_mode() == "stops",
		"pad.pad_left_right_accept"
	) and pad_ok
	pad_ok = _check(
		_overlay.handle_key(KEY_ENTER) and _overlay.sort_mode() == "length"
			and _overlay.handle_key(KEY_SPACE) and _overlay.sort_mode() == "default"
			and _overlay.handle_key(KEY_A) and _overlay.sort_mode() == "name",
		"pad.key_activate"
	) and pad_ok
	var copy_before: int = _overlay.copy_requests()
	pad_ok = _check(
		_overlay.handle_key(KEY_C, false, true)
			and _overlay.copy_requests() == copy_before + 1
			and _overlay.has_sort_focus(),
		"pad.ctrl_c_from_sort"
	) and pad_ok
	pad_ok = _check(
		_overlay.handle_key(KEY_DOWN) and _overlay.overview_focused_id() == "copy"
			and _overlay.handle_key(KEY_UP) and _overlay.overview_focused_id() == "sort"
			and _overlay.handle_pad("ui_down") and _overlay.overview_focused_id() == "copy"
			and _overlay.handle_pad("ui_up") and _overlay.overview_focused_id() == "sort",
		"pad.ring_wrap"
	) and pad_ok
	var mode_before_click: String = _overlay.sort_mode()
	_overlay._overview_sort_button.pressed.emit()
	pad_ok = _check(
		_overlay.sort_mode() != mode_before_click and _overlay.has_sort_focus(),
		"pad.click_cycles"
	) and pad_ok

	# --- Empty and closed refusals -----------------------------------------
	_overlay.refresh_committed(_empty_payload())
	focus_ok = _check(
		not _overlay.sort_available() and _overlay.sort_button().disabled
			and not _overlay.cycle_sort(1) and not _overlay.focus_sort()
			and _overlay.overview_action_ids() == ["close"]
			and _overlay.overview_focused_id() == "",
		"focus.empty_refuses"
	) and focus_ok
	_overlay.refresh_committed(_payload())
	focus_ok = _check(
		_overlay.sort_available() and _overlay.cycle_sort(1),
		"focus.reveal_resumes"
	) and focus_ok
	_overlay.reset_sort(false)
	_overlay.close_overview()
	focus_ok = _check(
		not _overlay.sort_available() and not _overlay.cycle_sort(1)
			and not _overlay.focus_sort() and _overlay.overview_action_ids().is_empty(),
		"focus.closed_refuses"
	) and focus_ok
	_overlay.open_overview()
	focus_ok = _check(
		_overlay.sort_mode() == "default"
			and _overlay.overview_focused_id() == "copy",
		"focus.reopen_resets"
	) and focus_ok

	# --- EN/DE/pseudo labels and bounds -------------------------------------
	i18n_ok = _check(
		_overlay.sort_text() == "Sort: Default"
			and _overlay.sort_a11y_name() == "Sort bus lines: Default"
			and _bounded(_overlay.sort_a11y_description()),
		"i18n.en_sort"
	) and i18n_ok
	i18n.set_locale("de")
	_overlay.configure(null, SEED, i18n)
	_overlay.refresh_committed(_payload())
	await get_tree().process_frame
	i18n_ok = _check(
		_overlay.sort_text() == "Sortierung: Standard"
			and _overlay.sort_a11y_name() == "Buslinien sortieren: Standard"
			and _bounded(_overlay.sort_text())
			and _bounded(_overlay.sort_a11y_name())
			and _bounded(_overlay.sort_a11y_description()),
		"i18n.de_sort"
	) and i18n_ok
	_overlay.select_sort("name", false)
	i18n_ok = _check(
		_overlay.sort_text() == "Sortierung: Name", "i18n.de_name"
	) and i18n_ok
	_overlay.cycle_sort(1)
	i18n_ok = _check(
		_overlay.sort_mode() == "stops"
			and _overlay.overview_last_announcement() == "Sortiert nach Haltestellen. 5 Linien."
			and not _overlay.overview_last_announcement().contains("!base.ui."),
		"i18n.de_announce"
	) and i18n_ok
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in SORT_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!")
				and _placeholders(raw_en) == _placeholders(raw_de),
			"i18n.key_%s" % key
		) and i18n_ok
	i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.bus.lines."):
			pseudo_table[str(key)] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	_overlay.configure(null, SEED, i18n)
	_overlay.refresh_committed(_payload())
	await get_tree().process_frame
	_overlay.select_sort("length", true)
	i18n_ok = _check(
		_bounded(_overlay.sort_text())
			and _bounded(_overlay.sort_a11y_name())
			and _bounded(_overlay.sort_a11y_description())
			and _overlay.sort_text().contains("«")
			and _overlay.overview_last_announcement().length() <= A11Y_NAME_LIMIT,
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n.set_override_table({})
	_overlay.configure(null, SEED, i18n)
	_overlay.refresh_committed(_payload())
	await get_tree().process_frame
	_overlay.reset_sort(false)

	# --- Read-only model and deterministic repeats --------------------------
	var lines_before := JSON.stringify(_overlay.lines())
	var state_before := JSON.stringify(_overlay.state())
	var payload_before := JSON.stringify(_overlay._last_committed_payload)
	var last_exported := ""
	for mode in MODE_ORDER:
		_overlay.select_sort(str(mode), false)
		_overlay.copy_bus_lines()
		var result: Dictionary = _overlay.export_bus_lines(base.path_join("readonly.tsv"))
		last_exported = str(result.get("text", ""))
	_overlay.reset_sort(false)
	readonly_ok = _check(
		JSON.stringify(_overlay.lines()) == lines_before
			and JSON.stringify(_overlay.state()) == state_before
			and JSON.stringify(_overlay._last_committed_payload) == payload_before
			and FileAccess.get_file_as_string(base.path_join("readonly.tsv"))
				== last_exported,
		"readonly.model_unchanged"
	) and readonly_ok

	_overlay.queue_free()
	_remove_tree(base)
	_report({
		"default": default_ok, "name": name_ok, "stops": stops_ok,
		"length": length_ok, "tie": tie_ok, "display": display_ok,
		"export": export_ok, "focus": focus_ok, "pad": pad_ok,
		"i18n": i18n_ok, "readonly": readonly_ok,
	})


func _report(flags: Dictionary) -> void:
	if _failures.is_empty():
		print(
			"BUS_LINES_SORT status=ok checks=%d default=%d name=%d stops=%d length=%d tie=%d display=%d export=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["default"]), _flag(flags["name"]), _flag(flags["stops"]),
				_flag(flags["length"]), _flag(flags["tie"]), _flag(flags["display"]),
				_flag(flags["export"]), _flag(flags["focus"]), _flag(flags["pad"]),
				_flag(flags["i18n"]), _flag(flags["readonly"]),
			]
		)
		print("BUS_LINES_SORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("BUS_LINES_SORT_FAIL %s" % failure)
	print(
		"BUS_LINES_SORT status=failed checks=%d default=%d name=%d stops=%d length=%d tie=%d display=%d export=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			_flag(flags["default"]), _flag(flags["name"]), _flag(flags["stops"]),
			_flag(flags["length"]), _flag(flags["tie"]), _flag(flags["display"]),
			_flag(flags["export"]), _flag(flags["focus"]), _flag(flags["pad"]),
			_flag(flags["i18n"]), _flag(flags["readonly"]),
		]
	)
	print("BUS_LINES_SORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0
