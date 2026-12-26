extends Node

## Headless deterministic contract for the standalone read-only content browser
## (`godot/content_browser.tscn`, docs/93, docs/100 B-343).
##
## Uses the real `TownsmithCore` bridge and the committed `content/mods`
## `copper:age` pack: no-live-pack state first, then seeds the live slot,
## checks pack identity, all six kinds + All counts/order/parity, row details
## and single-read parity, cursor paging forward/back without duplicates or
## loss, exact-limit/short pages, whole-kind search/filter paging/cap/matching
## and InputEventKey isolation, Copy/Export TSV bounds/escaping/missing
## markers/atomic write/honest clipboard/IO failures, empty/missing/error
## states, read-only behavior and clear-to-base, EN/DE/pseudo bounds, RTL
## mirror/restore, focus/gamepad/keyboard flow, 200% layout overflow, theme
## replay, and a final clear back to the no-live-pack state.
##
## Prints:
##   CONTENT_BROWSER status=ok checks=<n> pack=copper:age version=0.1.0 kinds=6 all=11 parity=1 paging=1 search=1 copy=1 export=1 missing=1 empty=1 error=1 readonly=1 a11y=1 rtl=1 layout=1 locale=1
##   CONTENT_BROWSER_SMOKE OK

const ContentBrowserScene = preload("res://content_browser.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const Design = preload("res://ui_theme.gd")
const MenuSettings = preload("res://menu_settings.gd")

const PACK_ID := "copper:age"
const PACK_VERSION := "0.1.0"
const KINDS := ["materials", "props", "rooms", "recipes", "buildings", "tech"]
const EXPECTED_COUNTS := {
	"": 11,
	"materials": 3,
	"props": 3,
	"rooms": 2,
	"recipes": 1,
	"buildings": 1,
	"tech": 1,
}
const KEY_PREFIX := "base.ui.content_browser."
const VIEWPORT := Vector2i(1920, 1080)
const PROBE_SCALE := 2.0

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _export_dir_arg := ""

var _flags := {
	"parity": false,
	"paging": false,
	"search": false,
	"copy": false,
	"export": false,
	"missing": false,
	"empty": false,
	"error": false,
	"readonly": false,
	"a11y": false,
	"rtl": false,
	"layout": false,
	"locale": false,
}


func _ready() -> void:
	_parse_args()
	get_window().size = VIEWPORT
	await get_tree().process_frame
	await _run()


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--export-dir" and index + 1 < args.size():
			_export_dir_arg = args[index + 1].strip_edges()
			index += 2
			continue
		index += 1


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _frames(count: int = 2) -> void:
	for _index in count:
		await get_tree().process_frame


func _json(raw, label: String) -> Dictionary:
	var value = JSON.parse_string(str(raw))
	if typeof(value) != TYPE_DICTIONARY:
		_check(false, "json." + label)
		return {}
	return value


func _rect(control) -> Rect2:
	if control == null or not (control is Control) or not is_instance_valid(control):
		return Rect2()
	return (control as Control).get_global_rect()


func _rect_close(a: Rect2, b: Rect2, tolerance := 0.75) -> bool:
	return (
		absf(a.position.x - b.position.x) <= tolerance
		and absf(a.position.y - b.position.y) <= tolerance
		and absf(a.size.x - b.size.x) <= tolerance
		and absf(a.size.y - b.size.y) <= tolerance
	)


func _key_event(keycode: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	return event


func _pseudo_text(raw: String) -> String:
	var body := raw
	var target: int = maxi(raw.length() + 2, int(ceil(float(raw.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _build_pseudo_table() -> Dictionary:
	var raw_i18n = WorldI18n.new("en")
	var table := {}
	for key in raw_i18n.keys("en"):
		var key_text := str(key)
		if key_text.begins_with(KEY_PREFIX):
			table[key_text] = _pseudo_text(raw_i18n.raw(key_text, "en"))
	return table


func _collect_files(root: String, rel: String, out: Array) -> void:
	var dir_path := root if rel.is_empty() else root.path_join(rel)
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		if name != "." and name != "..":
			var child_rel := name if rel.is_empty() else rel.path_join(name)
			if dir.current_is_dir():
				# Godot writes logs/godot.log during headless runs; ignore logs.
				if name != "logs":
					_collect_files(root, child_rel, out)
			else:
				out.append(child_rel)
		name = dir.get_next()
	dir.list_dir_end()


func _file_state(path: String) -> Array:
	var absolute := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(absolute):
		return [false, 0, ""]
	var bytes := FileAccess.get_file_as_bytes(absolute)
	return [true, bytes.size(), bytes.hex_encode().sha256_text()]


func _user_files() -> Array:
	var root := ProjectSettings.globalize_path("user://").simplify_path()
	var out: Array = []
	_collect_files(root, "", out)
	out.sort()
	return out


func _a11y_leaks(text: String) -> bool:
	return text.contains("!base.ui.") or text.begins_with("!")


func _a11y_no_leak(snap: Dictionary) -> bool:
	for group_key in ["entries", "kind_buttons", "rows"]:
		var group = snap.get(group_key, null)
		if group is Dictionary:
			for key in group:
				var entry: Dictionary = group[key]
				for field in ["name", "description"]:
					if _a11y_leaks(str(entry.get(field, ""))):
						return false
		elif group is Array:
			for entry in group:
				for field in ["name", "description"]:
					if _a11y_leaks(str((entry as Dictionary).get(field, ""))):
						return false
	return true


func _a11y_bounded(snap: Dictionary, phase: String) -> bool:
	var counts: Dictionary = snap.get("counts", {})
	var ok := (counts.get("unlabelled", []) as Array).is_empty()
	ok = ok and int(counts.get("max_length", 9999)) <= 120
	for group_key in ["kind_buttons", "rows"]:
		for entry in snap.get(group_key, []):
			var name := str((entry as Dictionary).get("name", "")).strip_edges()
			var desc := str((entry as Dictionary).get("description", "")).strip_edges()
			ok = ok and not name.is_empty() and not desc.is_empty()
			ok = ok and name.length() <= 120 and desc.length() <= 120
	_check(ok, "%s.a11y_bounded" % phase)
	return ok


func _visible_texts_no_leak(panel, phase: String) -> bool:
	var labels := [
		panel._title_label, panel._subtitle_label, panel._pack_title_label,
		panel._pack_label, panel._checksum_label, panel._page_status_label,
		panel._kind_label, panel._list_title, panel._list_state_label,
		panel._error_label, panel._detail_title, panel._detail_meta_label,
		panel._detail_definition_title, panel._detail_definition_label,
		panel._focus_label, panel._hint_label, panel._prev_button,
		panel._next_button, panel._reload_button, panel._search_clear_button,
		panel._copy_button, panel._export_button, panel._action_status_label,
	]
	var ok := true
	for control in labels:
		if control == null:
			continue
		var text := str(control.text) if "text" in control else ""
		if _a11y_leaks(text):
			ok = false
	for row in panel._rows:
		if _a11y_leaks(str(row.text)):
			ok = false
	for kind in panel._kind_buttons:
		var button: Button = panel._kind_buttons[kind]
		if _a11y_leaks(str(button.text)):
			ok = false
	if _a11y_leaks(str(panel._search_edit.placeholder_text)):
		ok = false
	if _a11y_leaks(str(panel._search_edit.tooltip_text)):
		ok = false
	_check(ok, "%s.no_key_leak" % phase)
	return ok


func _validate_canonical(entries: Array, expected_kind: String, label: String) -> bool:
	var last_kind := -1
	var last_id := ""
	var has_last := false
	var seen := {}
	var ok := true
	for value in entries:
		if not (value is Dictionary):
			ok = false
			continue
		var entry: Dictionary = value
		var kind := str(entry.get("kind", ""))
		var id := str(entry.get("id", ""))
		var kind_index := KINDS.find(kind)
		if kind_index < 0 or id.is_empty():
			ok = false
			continue
		if not expected_kind.is_empty() and kind != expected_kind:
			ok = false
		if has_last:
			if kind_index < last_kind:
				ok = false
			if kind_index == last_kind and id <= last_id:
				ok = false
		var key := kind + "/" + id
		if seen.has(key):
			ok = false
		seen[key] = true
		last_kind = kind_index
		last_id = id
		has_last = true
	_check(ok, label)
	return ok


func _single_parity(panel, entry: Dictionary, label: String) -> bool:
	var kind := str(entry.get("kind", ""))
	var id := str(entry.get("id", ""))
	var direct := _json(panel._core.content_definition_json(kind, id), label + ".single")
	var ok := true
	for field in [
		"status", "kind", "id", "found", "name", "source", "pack_id",
		"pack_version",
	]:
		ok = ok and entry.get(field, null) == direct.get(field, null)
	ok = ok and JSON.stringify(entry) == JSON.stringify(direct)
	ok = ok and JSON.stringify(entry.get("definition", null)) == JSON.stringify(
		direct.get("definition", null)
	)
	ok = ok and str(entry.get("status", "")) == "ok"
	ok = ok and bool(entry.get("found", false)) == true
	ok = ok and str(entry.get("source", "")) == "live"
	ok = ok and str(entry.get("pack_id", "")) == PACK_ID
	ok = ok and str(entry.get("pack_version", "")) == PACK_VERSION
	ok = ok and typeof(entry.get("definition", null)) == TYPE_DICTIONARY
	_check(ok, label + ".parity")
	return ok


func _run() -> void:
	var repo := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var mods_dir := repo.path_join("content/mods")
	var pseudo_table := _build_pseudo_table()
	_check(pseudo_table.size() >= 80, "pseudo.table_size=%d" % pseudo_table.size())

	# --- no-live-pack state first -------------------------------------------
	var panel = ContentBrowserScene.instantiate()
	panel.configure({"page_size": 3})
	add_child(panel)
	panel.set_locale("en")
	await _frames(2)
	_check(panel._core != null, "bridge.core")
	_check(panel._core != null and panel._core.has_method("content_definitions_json"), "bridge.batch_method")
	_check(panel._core != null and panel._core.has_method("content_definition_json"), "bridge.single_method")
	if panel._core == null:
		_report()
		return
	var bridge = panel._core
	var base_snap: Dictionary = panel.snapshot()
	_check(base_snap["state"] == "no_pack", "empty.state=%s" % str(base_snap["state"]))
	_check(base_snap["pack_id"] == null, "empty.pack_id_null")
	_check(base_snap["pack_version"] == null, "empty.pack_version_null")
	_check(base_snap["checksum"] == null, "empty.checksum_null")
	_check(int(base_snap["total"]) == 0, "empty.total_zero")
	_check(int(base_snap["count"]) == 0, "empty.count_zero")
	_check(int(base_snap["row_count"]) == 0, "empty.rows_zero")
	_check((base_snap["entries"] as Array).is_empty(), "empty.entries_zero")
	_check(base_snap["prev_disabled"] == true and base_snap["next_disabled"] == true, "empty.paging_disabled")
	_check(str(base_snap["detail"]["state"]) == "none", "empty.detail_none")
	var base_texts := WorldI18n.new("en")
	_check(
		str(base_snap["pack_label"]) == base_texts.t(KEY_PREFIX + "pack.base"),
		"empty.pack_label"
	)
	_check(
		str(base_snap["list_state_label"]) == base_texts.t(KEY_PREFIX + "list.empty_no_pack"),
		"empty.list_state_label"
	)
	var base_batch := _json(bridge.content_definitions_json("", "", "", 0), "empty.batch")
	_check(
		str(base_batch.get("status", "")) == "ok"
		and base_batch.get("pack_id") == null
		and base_batch.get("pack_version") == null
		and base_batch.get("checksum") == null
		and int(base_batch.get("total", -1)) == 0
		and (base_batch.get("entries", []) as Array).is_empty(),
		"empty.bridge_shape"
	)
	# Focus/a11y on the empty state too.
	var base_a11y: Dictionary = panel.accessibility_snapshot()
	_check(_a11y_no_leak(base_a11y), "empty.a11y_no_leak")
	_a11y_bounded(base_a11y, "empty")

	# --- seed the live pack in the smoke only -------------------------------
	var loaded := _json(bridge.load_live_content(mods_dir, PACK_ID), "seed")
	_check(str(loaded.get("status", "")) == "ok", "seed.status")
	_check(str(loaded.get("pack_id", "")) == PACK_ID, "seed.pack_id")
	_check(str(loaded.get("pack_version", "")) == PACK_VERSION, "seed.pack_version")
	_check(int(loaded.get("definitions", -1)) == 11, "seed.definitions")
	var expected_checksum := str(loaded.get("checksum", ""))
	_check(expected_checksum.begins_with("blake3:"), "seed.checksum")
	panel.refresh()
	await _frames(2)
	var seeded: Dictionary = panel.snapshot()
	_check(seeded["state"] == "ok", "seed.state")
	_check(str(seeded["pack_id"]) == PACK_ID, "seed.snap_pack_id")
	_check(str(seeded["pack_version"]) == PACK_VERSION, "seed.snap_pack_version")
	_check(str(seeded["checksum"]) == expected_checksum, "seed.snap_checksum")
	_check(int(seeded["total"]) == 11, "seed.total")
	_check(int(seeded["count"]) == 3, "seed.count")
	_check(int(seeded["total"]) > int(seeded["count"]), "seed.total_gt_entries")
	_check(str(seeded["pack_label"]).contains(PACK_ID), "seed.pack_label_id")
	_check(str(seeded["pack_label"]).contains(PACK_VERSION), "seed.pack_label_version")
	_check(str(seeded["checksum_label"]).contains(expected_checksum), "seed.checksum_label")
	_check(str(seeded["page_label"]).contains("11"), "seed.page_label_total")
	_check(str(seeded["page_label"]).contains("3"), "seed.page_label_count")

	# --- all six kinds + All counts, canonical order, exact parity -----------
	var parity_ok := true
	for kind in [""] + KINDS:
		var page_snap: Dictionary = panel.set_kind(kind)
		var expected := int(EXPECTED_COUNTS[kind])
		var expected_count: int = mini(3, expected)
		var label: String = "filter." + ("all" if kind.is_empty() else str(kind))
		parity_ok = _check(page_snap["state"] == "ok", label + ".state") and parity_ok
		parity_ok = _check(panel.current_kind() == kind, label + ".kind") and parity_ok
		parity_ok = _check(int(page_snap["total"]) == expected, label + ".total") and parity_ok
		parity_ok = _check(int(page_snap["count"]) == expected_count, label + ".count") and parity_ok
		parity_ok = _check(int(page_snap["row_count"]) == expected_count, label + ".rows") and parity_ok
		parity_ok = _check(str(page_snap["pack_id"]) == PACK_ID, label + ".pack_id") and parity_ok
		parity_ok = _check(str(page_snap["pack_version"]) == PACK_VERSION, label + ".pack_version") and parity_ok
		parity_ok = _check(str(page_snap["checksum"]) == expected_checksum, label + ".checksum") and parity_ok
		parity_ok = _check(page_snap["prev_disabled"] == true, label + ".prev_disabled") and parity_ok
		parity_ok = _check(
			page_snap["next_disabled"] == (expected <= expected_count),
			label + ".next_disabled"
		) and parity_ok
		var entries: Array = page_snap["entries"]
		parity_ok = _validate_canonical(entries, kind, label + ".canonical") and parity_ok
		for entry in entries:
			parity_ok = _single_parity(panel, entry, label + "." + str(entry.get("id", ""))) and parity_ok
		for index in entries.size():
			var row: Button = panel._rows[index]
			var entry: Dictionary = entries[index]
			var row_text := str(row.text)
			var row_ok := (
				row_text.contains(str(entry.get("kind", "")))
				and row_text.contains(str(entry.get("id", "")))
				and row_text.contains(str(entry.get("name", "")))
				and row_text.contains("live")
				and row_text.contains(PACK_ID)
				and row_text.contains(PACK_VERSION)
				and row.text_direction == Control.TEXT_DIRECTION_LTR
				and not str(row.tooltip_text).is_empty()
				and not str(row.accessibility_name).is_empty()
				and not str(row.accessibility_description).is_empty()
			)
			parity_ok = _check(row_ok, "%s.row.%d" % [label, index]) and parity_ok
	_flags["parity"] = parity_ok

	# --- selecting rows updates details with batch/single parity ------------
	panel.set_page_size(3)
	panel.set_kind("materials")
	await _frames(1)
	var materials: Dictionary = panel.snapshot()
	var material_entries: Array = materials["entries"]
	_check(material_entries.size() == 3, "detail.materials_count")
	_check(panel.select_row(0), "detail.select_row_0")
	var detail0: Dictionary = panel.detail_snapshot()
	_check(detail0["state"] == "found", "detail.row0_found")
	var entry0: Dictionary = material_entries[0]
	_check(
		str((detail0["payload"] as Dictionary).get("id", "")) == str(entry0.get("id", "")),
		"detail.row0_id"
	)
	_check(
		(detail0["pretty"] as String).contains("\n")
		and (detail0["pretty"] as String).contains("\"category\"")
		and (detail0["pretty"] as String).contains("\"density_kg_m3\""),
		"detail.row0_definition_fields"
	)
	_check(
		(str(detail0["display"]) as String).contains("\"density_kg_m3\""),
		"detail.row0_display"
	)
	_check(
		(str(detail0["tooltip"]) as String).contains("\"density_kg_m3\""),
		"detail.row0_tooltip"
	)
	_check(
		str(detail0["meta"]).contains("materials")
		and str(detail0["meta"]).contains(str(entry0.get("id", "")))
		and str(detail0["meta"]).contains("live")
		and str(detail0["meta"]).contains(PACK_ID)
		and str(detail0["meta"]).contains(PACK_VERSION),
		"detail.row0_meta"
	)
	_check(_single_parity(panel, entry0, "detail.row0"), "detail.row0_parity")
	_check(panel.select_row(1), "detail.select_row_1")
	var detail1: Dictionary = panel.detail_snapshot()
	var entry1: Dictionary = material_entries[1]
	_check(
		str((detail1["payload"] as Dictionary).get("id", "")) == str(entry1.get("id", "")),
		"detail.row1_id"
	)
	_check(
		JSON.stringify((detail1["payload"] as Dictionary).get("definition", null))
		== JSON.stringify(entry1.get("definition", null)),
		"detail.row1_parity"
	)
	_check(
		panel.snapshot()["selected_index"] == 1
		and str(panel.snapshot()["selected_id"]) == str(entry1.get("id", "")),
		"detail.row1_selected"
	)

	# --- bounded cursor paging forward/back, exact-limit, short pages -------
	var paging_ok := true
	panel.set_kind("")
	panel.set_page_size(3)
	await _frames(1)
	var page_entries: Array = []
	var page_snapshots: Array = []
	var collected: Array = []
	var seen := {}
	var page_count := 0
	while true:
		page_count += 1
		paging_ok = _check(page_count <= 20, "paging.bounded") and paging_ok
		if page_count > 20:
			break
		var snap: Dictionary = panel.snapshot()
		page_snapshots.append(snap)
		var entries: Array = (snap["entries"] as Array).duplicate(true)
		page_entries.append(entries.duplicate(true))
		paging_ok = _check(snap["state"] == "ok", "paging.state.%d" % page_count) and paging_ok
		paging_ok = _check(int(snap["page"]) == page_count, "paging.page_index.%d" % page_count) and paging_ok
		paging_ok = _check(int(snap["total"]) == 11, "paging.total.%d" % page_count) and paging_ok
		paging_ok = _check(int(snap["limit"]) == 3, "paging.limit.%d" % page_count) and paging_ok
		paging_ok = _check(
			entries.size() > 0 and entries.size() <= 3 and int(snap["count"]) == entries.size(),
			"paging.page_size.%d" % page_count
		) and paging_ok
		paging_ok = _check(
			snap["prev_disabled"] == (page_count == 1),
			"paging.prev_flag.%d" % page_count
		) and paging_ok
		paging_ok = _validate_canonical(entries, "", "paging.canonical.%d" % page_count) and paging_ok
		for entry in entries:
			var key := str(entry.get("kind", "")) + "/" + str(entry.get("id", ""))
			paging_ok = _check(not seen.has(key), "paging.no_duplicate.%s" % key) and paging_ok
			seen[key] = true
			collected.append(entry)
		if bool(snap["truncated"]):
			paging_ok = _check(snap["next_after"] != null, "paging.next_cursor.%d" % page_count) and paging_ok
			paging_ok = _check(panel.can_next_page(), "paging.can_next.%d" % page_count) and paging_ok
			paging_ok = _check(snap["next_disabled"] == false, "paging.next_enabled.%d" % page_count) and paging_ok
			var moved: bool = panel.next_page()
			paging_ok = _check(moved, "paging.next_ok.%d" % page_count) and paging_ok
		else:
			paging_ok = _check(snap["next_after"] == null, "paging.next_null.%d" % page_count) and paging_ok
			paging_ok = _check(snap["next_disabled"] == true, "paging.next_disabled.%d" % page_count) and paging_ok
			paging_ok = _check(not panel.can_next_page(), "paging.cannot_next.%d" % page_count) and paging_ok
			paging_ok = _check(not panel.next_page(), "paging.next_refused.%d" % page_count) and paging_ok
			break
	paging_ok = _check(page_count == 4, "paging.page_count=%d" % page_count) and paging_ok
	paging_ok = _check(collected.size() == 11, "paging.collected=%d" % collected.size()) and paging_ok
	paging_ok = _check(seen.size() == 11, "paging.unique=%d" % seen.size()) and paging_ok
	_validate_canonical(collected, "", "paging.all_canonical")
	var full_batch := _json(bridge.content_definitions_json("", "", "", 50), "paging.full_batch")
	var full_entries: Array = full_batch.get("entries", [])
	_check(
		JSON.stringify(collected) == JSON.stringify(full_entries),
		"paging.full_continuity"
	)
	# Walk back to page 1 and compare every page.
	var back_index := page_count - 1
	while panel.can_previous_page():
		var moved_ok: bool = panel.previous_page()
		paging_ok = _check(moved_ok, "paging.prev_ok.%d" % back_index) and paging_ok
		back_index -= 1
		var snap: Dictionary = panel.snapshot()
		paging_ok = _check(int(snap["page"]) == back_index + 1, "paging.back_page.%d" % (back_index + 1)) and paging_ok
		paging_ok = _check(
			JSON.stringify(snap["entries"]) == JSON.stringify(page_entries[back_index]),
			"paging.back_entries.%d" % (back_index + 1)
		) and paging_ok
	paging_ok = _check(back_index == 0, "paging.back_to_first") and paging_ok
	paging_ok = _check(panel.snapshot()["prev_disabled"] == true, "paging.first_prev_disabled") and paging_ok
	paging_ok = _check(not panel.previous_page(), "paging.first_prev_refused") and paging_ok

	# Exact-limit page: total == limit must not enable Next; short page disabled.
	panel.set_kind("")
	panel.set_page_size(11)
	await _frames(1)
	var exact: Dictionary = panel.snapshot()
	paging_ok = _check(int(exact["total"]) == 11 and int(exact["count"]) == 11, "exact_limit.count") and paging_ok
	paging_ok = _check(int(exact["limit"]) == 11, "exact_limit.limit") and paging_ok
	paging_ok = _check(exact["truncated"] == false, "exact_limit.truncated") and paging_ok
	paging_ok = _check(exact["next_after"] == null, "exact_limit.next_null") and paging_ok
	paging_ok = _check(exact["next_disabled"] == true and exact["prev_disabled"] == true, "exact_limit.flags") and paging_ok
	paging_ok = _check(
		JSON.stringify(exact["entries"]) == JSON.stringify(full_entries),
		"exact_limit.entries"
	) and paging_ok
	panel.set_kind("tech")
	var short_page: Dictionary = panel.snapshot()
	paging_ok = _check(int(short_page["total"]) == 1 and int(short_page["count"]) == 1, "short_page.count") and paging_ok
	paging_ok = _check(short_page["truncated"] == false and short_page["next_disabled"] == true, "short_page.flags") and paging_ok
	# Exact-limit bridge filter page (4 matching entries, limit 4).
	panel.set_kind("")
	panel.set_namespace_filter("copper:smel")
	panel.set_page_size(4)
	var filter_exact: Dictionary = panel.snapshot()
	paging_ok = _check(int(filter_exact["total"]) == 4 and int(filter_exact["count"]) == 4, "exact_limit.filter_count") and paging_ok
	paging_ok = _check(filter_exact["truncated"] == false and filter_exact["next_disabled"] == true, "exact_limit.filter_flags") and paging_ok
	panel.set_namespace_filter("")
	# Page-size clamp bounds.
	_check(panel.set_page_size(0) == 1, "bounds.min")
	_check(int(panel.snapshot()["limit"]) == 1 and int(panel.snapshot()["count"]) == 1, "bounds.min_applied")
	_check(panel.set_page_size(999) == 200, "bounds.max")
	_check(int(panel.snapshot()["limit"]) == 200, "bounds.max_applied")
	_check(panel.set_page_size(3) == 3, "bounds.restore")
	await _frames(1)
	_flags["paging"] = paging_ok

	# --- search/filter: whole-kind cursor paging, cap, isolation ------------
	var search_ok := true
	var full_entries_copy: Array = full_entries.duplicate(true)
	panel.set_kind("")
	panel.set_namespace_filter("")
	panel.set_page_size(3)
	panel.set_search_scan_bounds(0, 0)
	panel.clear_search()
	await _frames(1)
	search_ok = _check(panel.search_node() != null, "search.node") and search_ok
	search_ok = _check(
		panel.search_node().focus_mode == Control.FOCUS_ALL and panel.search_node().visible,
		"search.focusable"
	) and search_ok
	search_ok = _check(panel.clear_search_button() != null, "search.clear_node") and search_ok
	search_ok = _check(panel.copy_button() != null, "search.copy_node") and search_ok
	search_ok = _check(panel.export_button() != null, "search.export_node") and search_ok
	search_ok = _check(
		panel.search_node().placeholder_text == base_texts.t(KEY_PREFIX + "search.placeholder"),
		"search.placeholder_en"
	) and search_ok
	search_ok = _check(
		not str(panel.search_node().tooltip_text).is_empty()
		and str(panel.search_node().tooltip_text).length() <= 120,
		"search.tooltip_bounded"
	) and search_ok
	search_ok = _check(
		panel.copy_button().text == base_texts.t(KEY_PREFIX + "copy.button")
		and panel.export_button().text == base_texts.t(KEY_PREFIX + "export.button")
		and not str(panel.copy_button().tooltip_text).is_empty()
		and not str(panel.export_button().tooltip_text).is_empty()
		and str(panel.copy_button().tooltip_text).length() <= 120
		and str(panel.export_button().tooltip_text).length() <= 120,
		"search.action_buttons_en"
	) and search_ok
	var search_a11y: Dictionary = panel.accessibility_snapshot()
	for key in ["search", "search_clear", "copy", "export", "action_status"]:
		var a11y_entry: Dictionary = (search_a11y["entries"] as Dictionary).get(key, {})
		search_ok = _check(
			not str(a11y_entry.get("name", "")).is_empty()
			and not str(a11y_entry.get("description", "")).is_empty()
			and str(a11y_entry.get("name", "")).length() <= 120
			and str(a11y_entry.get("description", "")).length() <= 120,
			"search.a11y_%s" % key
		) and search_ok
	search_ok = _check(
		str((search_a11y["entries"]["action_status"] as Dictionary).get("live", "")) == "polite",
		"search.action_status_live"
	) and search_ok
	# Deterministic case-insensitive trimmed matching over every modeled field.
	panel.set_page_size(200)
	var search_queries := [
		"METAL", "  copper_ore  ", "8960", "content.material.copper_ore",
		"live", "0.1.0", "buildings", "zzz_absent",
	]
	for query_index in search_queries.size():
		var query_text: String = str(search_queries[query_index])
		var expected_matches := _filter_reference(full_entries_copy, query_text)
		var qsnap: Dictionary = panel.set_search_text(query_text)
		var qtag := "search.query_%d" % query_index
		search_ok = _check(qsnap["search"] == query_text, qtag + ".raw") and search_ok
		search_ok = _check(
			qsnap["search_query"] == query_text.strip_edges().to_lower(),
			qtag + ".normalized"
		) and search_ok
		search_ok = _check(qsnap["search_active"] == true, qtag + ".active") and search_ok
		search_ok = _check(int(qsnap["search_count"]) == expected_matches.size(), qtag + ".search_count") and search_ok
		search_ok = _check(int(qsnap["total"]) == expected_matches.size(), qtag + ".total") and search_ok
		search_ok = _check(int(qsnap["count"]) == expected_matches.size(), qtag + ".count") and search_ok
		search_ok = _check(int(qsnap["search_scanned"]) == 11, qtag + ".scanned") and search_ok
		search_ok = _check(int(qsnap["search_pages"]) == 1, qtag + ".pages") and search_ok
		search_ok = _check(qsnap["search_truncated"] == false, qtag + ".truncated") and search_ok
		search_ok = _check(
			JSON.stringify(qsnap["entries"]) == JSON.stringify(expected_matches),
			qtag + ".entries"
		) and search_ok
		search_ok = _check(int(qsnap["page"]) == 1, qtag + ".page") and search_ok
		search_ok = _check(
			qsnap["prev_disabled"] == true and qsnap["next_disabled"] == true,
			qtag + ".paging_disabled"
		) and search_ok
		var expected_state := "empty" if expected_matches.is_empty() else "ok"
		search_ok = _check(qsnap["state"] == expected_state, qtag + ".state") and search_ok
		search_ok = _check(
			int(qsnap["row_count"]) == expected_matches.size(),
			qtag + ".rows"
		) and search_ok
		var qa11y: Dictionary = panel.accessibility_snapshot()
		search_ok = _check(
			str((qa11y["entries"]["search"] as Dictionary).get("role", "")) == "text_field"
			and str((qa11y["entries"]["page_status"] as Dictionary).get("live", "")) == "polite",
			qtag + ".a11y_live"
		) and search_ok
		search_ok = _check(
			_a11y_no_leak(qa11y) and _a11y_bounded(qa11y, qtag + ".a11y"),
			qtag + ".a11y_clean"
		) and search_ok
	# Empty search restores the original bridge-paged behavior.
	panel.set_search_text("")
	panel.set_kind("")
	panel.set_page_size(3)
	var restored_plain: Dictionary = panel.snapshot()
	search_ok = _check(
		str(restored_plain["search"]) == ""
		and bool(restored_plain["search_active"]) == false
		and int(restored_plain["search_scanned"]) == 0
		and int(restored_plain["count"]) == 3
		and int(restored_plain["total"]) == 11
		and int(restored_plain["limit"]) == 3
		and bool(restored_plain["truncated"]) == true
		and restored_plain["next_after"] != null
		and JSON.stringify(restored_plain["entries"])
			== JSON.stringify(full_entries_copy.slice(0, 3)),
		"search.empty_restores_paging"
	) and search_ok
	# Whole-kind scan across multiple bridge pages (limit 2 -> 6 pages) and back.
	panel.set_page_size(2)
	panel.set_search_scan_bounds(2, 1024)
	var paged_search: Dictionary = panel.set_search_text("copper")
	search_ok = _check(int(paged_search["search_scanned"]) == 11, "search.scan_scanned") and search_ok
	search_ok = _check(int(paged_search["search_pages"]) == 6, "search.scan_pages") and search_ok
	search_ok = _check(paged_search["search_truncated"] == false, "search.scan_complete") and search_ok
	search_ok = _check(int(paged_search["total"]) == 11, "search.scan_total") and search_ok
	var search_collected: Array = []
	var search_seen_keys := {}
	var search_walk_page := 0
	while true:
		search_walk_page += 1
		if search_walk_page > 20:
			search_ok = _check(false, "search.walk_bounded") and search_ok
			break
		var walk_snap: Dictionary = panel.snapshot()
		var walk_entries: Array = walk_snap["entries"]
		search_ok = _check(int(walk_snap["page"]) == search_walk_page, "search.walk_page.%d" % search_walk_page) and search_ok
		search_ok = _check(int(walk_snap["limit"]) == 2, "search.walk_limit.%d" % search_walk_page) and search_ok
		search_ok = _check(int(walk_snap["total"]) == 11, "search.walk_total.%d" % search_walk_page) and search_ok
		search_ok = _check(
			walk_entries.size() > 0 and walk_entries.size() <= 2
			and int(walk_snap["count"]) == walk_entries.size(),
			"search.walk_size.%d" % search_walk_page
		) and search_ok
		search_ok = _check(
			walk_snap["prev_disabled"] == (search_walk_page == 1),
			"search.walk_prev.%d" % search_walk_page
		) and search_ok
		search_ok = _validate_canonical(walk_entries, "", "search.walk_canonical.%d" % search_walk_page) and search_ok
		for value in walk_entries:
			var walk_entry: Dictionary = value
			var walk_key := str(walk_entry.get("kind", "")) + "/" + str(walk_entry.get("id", ""))
			search_ok = _check(not search_seen_keys.has(walk_key), "search.walk_dup.%s" % walk_key) and search_ok
			search_seen_keys[walk_key] = true
			search_collected.append(walk_entry)
		if panel.can_next_page():
			search_ok = _check(panel.next_page(), "search.walk_next.%d" % search_walk_page) and search_ok
		else:
			search_ok = _check(walk_snap["next_disabled"] == true, "search.walk_end_disabled") and search_ok
			search_ok = _check(not panel.next_page(), "search.walk_end_refused") and search_ok
			break
	search_ok = _check(search_walk_page == 6, "search.walk_page_count=%d" % search_walk_page) and search_ok
	search_ok = _check(
		JSON.stringify(search_collected) == JSON.stringify(full_entries_copy),
		"search.walk_full_continuity"
	) and search_ok
	var search_back_pages := 0
	while panel.can_previous_page() and search_back_pages < 20:
		search_back_pages += 1
		search_ok = _check(panel.previous_page(), "search.walk_prev_ok.%d" % search_back_pages) and search_ok
	search_ok = _check(search_back_pages == 5 and int(panel.snapshot()["page"]) == 1, "search.walk_back_to_one") and search_ok
	# Scan cap: stop at 5 loaded entries, surface truncation honestly.
	panel.set_page_size(2)
	panel.set_search_scan_bounds(2, 5)
	var capped_search: Dictionary = panel.set_search_text("copper")
	search_ok = _check(int(capped_search["search_scanned"]) == 5, "search.cap_scanned") and search_ok
	search_ok = _check(int(capped_search["search_pages"]) == 3, "search.cap_pages") and search_ok
	search_ok = _check(capped_search["search_truncated"] == true, "search.cap_truncated") and search_ok
	search_ok = _check(
		int(capped_search["search_count"]) == 5 and int(capped_search["total"]) == 5,
		"search.cap_count"
	) and search_ok
	# Use the active panel locale (English) for the exact localized status.
	var en_cap_label: String = WorldI18n.new("en").t(
		KEY_PREFIX + "page.status_search_truncated", {
			"page": "1", "count": "2", "total": "5", "scanned": "5", "cap": "5",
		}
	)
	search_ok = _check(
		str(capped_search["search_status_label"]) == en_cap_label,
		"search.cap_status_localized"
	) and search_ok
	var capped_a11y: Dictionary = panel.accessibility_snapshot()
	search_ok = _check(
		str((capped_a11y["entries"]["page_status"] as Dictionary).get("description", "")).contains("5")
		and str((capped_a11y["entries"]["list"] as Dictionary).get("description", "")).contains("cap"),
		"search.cap_a11y_surfaced"
	) and search_ok
	panel.set_search_scan_bounds(0, 0)
	# Changing kind relinks the active query and resets paging.
	panel.set_kind("")
	panel.set_page_size(200)
	panel.set_search_text("metal")
	panel.set_page_size(1)
	panel.set_search_text("metal")
	panel.next_page()
	var relinked: Dictionary = panel.set_kind("materials")
	var expected_materials := _filter_reference(full_entries_copy, "metal", "materials")
	search_ok = _check(relinked["kind"] == "materials", "search.relink_kind") and search_ok
	search_ok = _check(relinked["search"] == "metal" and relinked["search_active"] == true, "search.relink_query") and search_ok
	search_ok = _check(int(relinked["page"]) == 1, "search.relink_reset_page") and search_ok
	search_ok = _check(
		JSON.stringify(relinked["entries"]) == JSON.stringify(expected_materials.slice(0, 1)),
		"search.relink_entries"
	) and search_ok
	var relinked_tech: Dictionary = panel.set_kind("tech")
	var expected_tech := _filter_reference(full_entries_copy, "metal", "tech")
	var expected_tech_state := "empty" if expected_tech.is_empty() else "ok"
	search_ok = _check(relinked_tech["kind"] == "tech", "search.relink_tech_kind") and search_ok
	search_ok = _check(relinked_tech["state"] == expected_tech_state, "search.relink_tech_state") and search_ok
	search_ok = _check(
		JSON.stringify(relinked_tech["entries"]) == JSON.stringify(expected_tech),
		"search.relink_tech_entries"
	) and search_ok
	panel.clear_search()
	var tech_clear: Dictionary = panel.snapshot()
	search_ok = _check(
		tech_clear["search"] == "" and tech_clear["search_active"] == false,
		"search.clear_child"
	) and search_ok
	search_ok = _check(
		str(panel.current_kind()) == "tech" and int(tech_clear["total"]) == 1,
		"search.clear_restores_kind"
	) and search_ok
	# InputEventKey/LineEdit isolation: typing filters but never fires panel keys.
	panel.set_kind("")
	panel.set_page_size(3)
	panel.set_namespace_filter("")
	panel.clear_search()
	await _frames(1)
	panel._set_focus("search")
	await _frames(1)
	search_ok = _check(
		panel._focus == "search"
		and panel.get_viewport().gui_get_focus_owner() == panel._search_edit
		and panel.snapshot()["search_focus"] == true,
		"search.focus_owner"
	) and search_ok
	panel._search_edit.text = "metal"
	panel._search_edit.text_changed.emit("metal")
	var typed_snap: Dictionary = panel.snapshot()
	search_ok = _check(
		str(typed_snap["search"]) == "metal"
		and JSON.stringify(typed_snap["entries"])
			== JSON.stringify(_filter_reference(full_entries_copy, "metal").slice(0, 3)),
		"search.typed_filters"
	) and search_ok
	panel._last_action = ""
	var shortcut_before: Dictionary = panel.snapshot()
	for shortcut_key in [KEY_S, KEY_R, KEY_LEFT, KEY_DOWN, KEY_ESCAPE]:
		panel._unhandled_input(_key_event(shortcut_key))
	var shortcut_after: Dictionary = panel.snapshot()
	search_ok = _check(
		panel._last_action == ""
		and str(shortcut_after["search"]) == str(shortcut_before["search"])
		and JSON.stringify(shortcut_after["entries"]) == JSON.stringify(shortcut_before["entries"])
		and panel._focus == "search"
		and panel._search_edit.has_focus(),
		"search.global_shortcuts_isolated"
	) and search_ok
	panel._on_search_gui_input(_key_event(KEY_ESCAPE))
	search_ok = _check(
		panel.snapshot()["search"] == "" and panel._focus == "search"
		and panel.snapshot()["search_focus"] == true,
		"search.escape_clears"
	) and search_ok
	panel._on_search_gui_input(_key_event(KEY_ESCAPE))
	search_ok = _check(
		panel._focus == "list" and panel.snapshot()["search_focus"] == false
		and panel.get_viewport().gui_get_focus_owner() == panel._rows[0],
		"search.escape_returns_list"
	) and search_ok
	panel._set_focus("search")
	await _frames(1)
	panel._search_edit.text = "metal"
	panel._search_edit.text_changed.emit("metal")
	panel._on_search_gui_input(_key_event(KEY_ENTER))
	search_ok = _check(
		panel._focus == "list" and panel.get_viewport().gui_get_focus_owner() == panel._rows[0],
		"search.enter_submits"
	) and search_ok
	panel.clear_search()
	panel.set_kind("")
	panel.set_page_size(3)
	await _frames(1)
	_flags["search"] = search_ok

	# --- Copy + Export TSV: bounds, escaping, honest clipboard, atomic write --
	var copy_ok := true
	var export_ok := true
	var export_dir := _export_dir_arg
	if export_dir.is_empty():
		export_dir = ProjectSettings.globalize_path("user://content_browser_smoke_exports")
	export_ok = _check(not export_dir.is_empty(), "export.dir_arg") and export_ok
	panel.set_export_dir(export_dir)
	export_ok = _check(panel.export_filename() == "content_browser.tsv", "export.filename") and export_ok
	export_ok = _check(
		panel.export_path() == export_dir.path_join("content_browser.tsv"),
		"export.injected_path"
	) and export_ok
	panel.set_export_dir("")
	export_ok = _check(
		panel.export_path() == "user://exports/content_browser.tsv",
		"export.default_path"
	) and export_ok
	panel.set_export_dir(export_dir)
	export_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
		and panel.export_limits().get("bytes", -1) == 1048576,
		"export.default_limits"
	) and export_ok
	var export_file := export_dir.path_join("content_browser.tsv")
	_remove_path(export_file)
	panel.set_search_scan_bounds(0, 0)
	panel.set_export_bounds(0, 0)
	panel.set_kind("")
	panel.set_namespace_filter("")
	panel.set_search_text("")
	panel.set_page_size(2)
	# Copy current filtered result set (all 11 rows, not just the 2 visible).
	var seam_calls: Array = []
	var seam := func(text: String) -> bool:
		seam_calls.append(text)
		return true
	var copy_before: int = panel.copy_requests()
	var copied_all: Dictionary = panel.copy_filtered_tsv(seam)
	var expected_all_text: String = panel.last_copied_text()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copied_all.get("ok", false))
		and str(copied_all.get("status", "")) == "copied"
		and str(copied_all.get("reason", "")) == ""
		and bool(copied_all.get("clipboard", false))
		and bool(copied_all.get("written", false))
		and int(copied_all.get("rows", -1)) == 11
		and int(copied_all.get("bytes", -1)) == str(copied_all.get("text", "")).to_utf8_buffer().size()
		and seam_calls.size() == 1
		and str(seam_calls[0]) == str(copied_all.get("text", ""))
		and panel.last_copied_text() == str(copied_all.get("text", "")),
		"copy.seam_copied"
	) and copy_ok
	copy_ok = _check(
		panel.snapshot()["last_copy_status"] == "copied"
		and int(panel.snapshot()["copy_requests"]) == copy_before + 1,
		"copy.snapshot_status"
	) and copy_ok
	# TSV shape: fixed columns, canonical (kind,id) order, all rows.
	var tsv_lines: PackedStringArray = expected_all_text.split("\n")
	copy_ok = _check(
		tsv_lines.size() == 13 and tsv_lines[0] == "kind\tid\tname\tsource\tpack_id\tpack_version\tdefinition"
		and str(tsv_lines[12]) == "",
		"copy.tsv_header_rows"
	) and copy_ok
	for row_index in full_entries_copy.size():
		var tsv_cells: PackedStringArray = str(tsv_lines[row_index + 1]).split("\t")
		var src_entry: Dictionary = full_entries_copy[row_index]
		copy_ok = _check(
			tsv_cells.size() == 7
			and str(tsv_cells[0]) == str(src_entry.get("kind", ""))
			and str(tsv_cells[1]) == str(src_entry.get("id", ""))
			and str(tsv_cells[2]) == panel.escape_tsv(str(src_entry.get("name", "")))
			and str(tsv_cells[3]) == panel.escape_tsv(str(src_entry.get("source", "")))
			and str(tsv_cells[4]) == panel.escape_tsv(str(src_entry.get("pack_id", "")))
			and str(tsv_cells[5]) == panel.escape_tsv(str(src_entry.get("pack_version", "")))
			and str(tsv_cells[6]) == panel.escape_tsv(JSON.stringify(src_entry.get("definition", null))),
			"copy.tsv_row_%d" % row_index
		) and copy_ok
	# Kind + search + namespace scopes apply; page size never limits export.
	panel.set_kind("materials")
	panel.set_search_text("metal")
	var copied_scope: Dictionary = panel.copy_filtered_tsv(seam)
	var expected_scope := _filter_reference(full_entries_copy, "metal", "materials")
	copy_ok = _check(
		int(copied_scope.get("rows", -1)) == expected_scope.size()
		and str(copied_scope.get("status", "")) == "copied",
		"copy.scope_kind_search"
	) and copy_ok
	panel.set_kind("")
	panel.set_search_text("")
	panel.set_namespace_filter("copper:smel")
	var copied_ns: Dictionary = panel.copy_filtered_tsv(seam)
	copy_ok = _check(int(copied_ns.get("rows", -1)) == 4, "copy.scope_namespace") and copy_ok
	panel.set_namespace_filter("")
	# Missing markers and escaping helpers (synthetic row + formatted output).
	var synthetic_entry := {
		"kind": "materials", "id": "test:row", "name": null, "source": "",
		"pack_id": null, "pack_version": "1.0",
		"definition": {"text": "a\tb\nc\r\\d"},
	}
	var synthetic_row: Array = panel._entry_export_row(synthetic_entry)
	copy_ok = _check(
		synthetic_row.size() == 7
		and str(synthetic_row[0]) == "materials"
		and str(synthetic_row[1]) == "test:row"
		and str(synthetic_row[2]) == "—"
		and str(synthetic_row[3]) == "—"
		and str(synthetic_row[4]) == "—"
		and str(synthetic_row[5]) == "1.0"
		and not str(synthetic_row[6]).contains("\t")
		and not str(synthetic_row[6]).contains("\n")
		and str(synthetic_row[6]).contains("\\\\"),
		"copy.missing_and_escape_cells"
	) and copy_ok
	var escaped_text: String = panel.format_tsv(panel.export_columns(), [
		["materials", "x", "line\tbreak", "src\\x", "p", "1", "def\nx"],
	])
	copy_ok = _check(
		escaped_text.split("\n").size() == 2
		and escaped_text.contains("line\\tbreak")
		and escaped_text.contains("src\\\\x")
		and escaped_text.contains("def\\nx"),
		"copy.escape_tsv"
	) and copy_ok
	# Honest headless clipboard refusal; seam refusal; null seam accepted.
	var headless_copy: Dictionary = panel.copy_filtered_tsv()
	var headless_name := DisplayServer.get_name() == "headless"
	copy_ok = _check(
		str(headless_copy.get("status", "")) == ("unavailable" if headless_name else str(headless_copy.get("status", "")))
		and not bool(headless_copy.get("clipboard", false))
		and not bool(headless_copy.get("written", false))
		and str(headless_copy.get("reason", "")) == ("headless" if headless_name else str(headless_copy.get("reason", ""))),
		"copy.headless_honest"
	) and copy_ok
	copy_ok = _check(
		not str(headless_copy.get("status", "")).is_empty()
		and not str(panel.last_copied_text()).is_empty(),
		"copy.headless_records_text"
	) and copy_ok
	var refused_copy: Dictionary = panel.copy_filtered_tsv(func(_text: String) -> bool: return false)
	copy_ok = _check(
		str(refused_copy.get("status", "")) == "unavailable"
		and str(refused_copy.get("reason", "")) == "seam_refused"
		and not bool(refused_copy.get("clipboard", false))
		and not bool(refused_copy.get("written", false)),
		"copy.seam_refused_honest"
	) and copy_ok
	# Seam returning null matches resource_packs (accepted).
	var null_copy: Dictionary = panel.copy_filtered_tsv(func(_text: String): return null)
	copy_ok = _check(
		str(null_copy.get("status", "")) == "copied" and bool(null_copy.get("written", false)),
		"copy.seam_null_accepted"
	) and copy_ok
	# Row/byte bounds refuse honestly and never write.
	panel.set_export_bounds(2, 0)
	var row_copy: Dictionary = panel.copy_filtered_tsv(seam)
	copy_ok = _check(
		not bool(row_copy.get("ok", true))
		and str(row_copy.get("status", "")) == "too_large"
		and str(row_copy.get("reason", "")) == "rows_cap"
		and str(row_copy.get("text", "x")) == ""
		and not bool(row_copy.get("clipboard", false))
		and not bool(row_copy.get("written", false)),
		"copy.rows_cap"
	) and copy_ok
	panel.set_export_bounds(0, 16)
	var byte_copy: Dictionary = panel.copy_filtered_tsv(seam)
	copy_ok = _check(
		str(byte_copy.get("status", "")) == "too_large"
		and str(byte_copy.get("reason", "")) == "bytes_cap"
		and not bool(byte_copy.get("clipboard", false)),
		"copy.bytes_cap"
	) and copy_ok
	panel.set_export_bounds(0, 0)
	copy_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
		and panel.export_limits().get("bytes", -1) == 1048576,
		"copy.bounds_restore"
	) and copy_ok
	copy_ok = _check(not FileAccess.file_exists(export_file), "copy.writes_no_file") and copy_ok
	# Export current filtered result set atomically to injected dir.
	panel.set_kind("")
	panel.set_namespace_filter("")
	panel.set_search_text("")
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_filtered_tsv()
	export_ok = _check(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
		and str(exported.get("status", "")) == "exported"
		and str(exported.get("reason", "")) == ""
		and int(exported.get("rows", -1)) == 11
		and int(exported.get("bytes", -1)) == expected_all_text.to_utf8_buffer().size()
		and bool(exported.get("written", false))
		and str(exported.get("path", "")) == ProjectSettings.globalize_path(export_file)
		and str(exported.get("file", "")) == export_file
		and str(exported.get("text", "")) == expected_all_text,
		"export.atomic_result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(export_file)
		and FileAccess.get_file_as_string(export_file) == expected_all_text
		and not FileAccess.file_exists(export_file + ".tmp")
		and panel.last_exported_path() == ProjectSettings.globalize_path(export_file)
		and panel.last_exported_text() == expected_all_text
		and panel.last_export_result().get("status", "") == "exported",
		"export.file_content"
	) and export_ok
	export_ok = _check(
		panel.snapshot()["last_export_status"] == "exported"
		and str(panel.snapshot()["action_status"]).contains("content_browser.tsv")
		and not str(panel.snapshot()["action_status"]).contains(export_dir),
		"export.status_label_no_path_leak"
	) and export_ok
	var export_action_a11y: Dictionary = panel.accessibility_snapshot()
	export_ok = _check(
		str((export_action_a11y["entries"]["action_status"] as Dictionary).get("live", "")) == "polite"
		and str((export_action_a11y["entries"]["action_status"] as Dictionary).get("description", "")).length() <= 120
		and not str(panel.snapshot()["action_status"]).contains("!base.ui."),
		"export.action_status_a11y"
	) and export_ok
	# Overwrite existing file through the same .tmp + rename path.
	_write_text_file(export_file, "OLD\n")
	var overwritten: Dictionary = panel.export_filtered_tsv()
	export_ok = _check(
		bool(overwritten.get("ok", false))
		and FileAccess.get_file_as_string(export_file) == expected_all_text
		and not FileAccess.file_exists(export_file + ".tmp"),
		"export.overwrite"
	) and export_ok
	# Directory target with trailing slash joins the filename.
	var dir_target: Dictionary = panel.export_filtered_tsv(export_dir + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
		and str(dir_target.get("file", "")) == export_file
		and FileAccess.get_file_as_string(export_file) == expected_all_text,
		"export.dir_target"
	) and export_ok
	# Current filters apply to export too.
	panel.set_kind("materials")
	panel.set_search_text("metal")
	var exported_scope: Dictionary = panel.export_filtered_tsv()
	var expected_scope_text: String = panel.format_tsv(
		panel.export_columns(), panel.export_rows_from_entries(expected_scope)
	) + "\n"
	export_ok = _check(
		int(exported_scope.get("rows", -1)) == expected_scope.size()
		and str(exported_scope.get("text", "")) == expected_scope_text,
		"export.scope_filter"
	) and export_ok
	# Restore full baseline export before refusal/failure checks.
	panel.set_kind("")
	panel.set_search_text("")
	var baseline_export: Dictionary = panel.export_filtered_tsv()
	export_ok = _check(
		bool(baseline_export.get("ok", false))
		and FileAccess.get_file_as_string(export_file) == expected_all_text,
		"export.baseline_restore"
	) and export_ok
	# Row/byte cap refusals leave the existing file untouched.
	panel.set_export_bounds(2, 0)
	var row_export: Dictionary = panel.export_filtered_tsv()
	export_ok = _check(
		not bool(row_export.get("ok", true))
		and str(row_export.get("status", "")) == "too_large"
		and str(row_export.get("reason", "")) == "rows_cap"
		and FileAccess.get_file_as_string(export_file) == expected_all_text,
		"export.rows_cap"
	) and export_ok
	panel.set_export_bounds(0, 16)
	var byte_export: Dictionary = panel.export_filtered_tsv()
	export_ok = _check(
		str(byte_export.get("status", "")) == "too_large"
		and str(byte_export.get("reason", "")) == "bytes_cap"
		and FileAccess.get_file_as_string(export_file) == expected_all_text,
		"export.bytes_cap"
	) and export_ok
	panel.set_export_bounds(0, 0)
	# Truncated filter scan refuses too_large rows_cap instead of silent loss.
	panel.set_search_scan_bounds(2, 5)
	panel.set_search_text("copper")
	var scan_cap_export: Dictionary = panel.export_filtered_tsv()
	export_ok = _check(
		str(scan_cap_export.get("status", "")) == "too_large"
		and str(scan_cap_export.get("reason", "")) == "rows_cap"
		and FileAccess.get_file_as_string(export_file) == expected_all_text,
		"export.scan_cap_refused"
	) and export_ok
	panel.set_search_scan_bounds(0, 0)
	panel.set_search_text("")
	# No rows copy/export refusal.
	panel.set_namespace_filter("zzz_absent")
	var no_rows_copy: Dictionary = panel.copy_filtered_tsv(seam)
	var no_rows_export: Dictionary = panel.export_filtered_tsv()
	export_ok = _check(
		str(no_rows_copy.get("status", "")) == "empty"
		and str(no_rows_copy.get("reason", "")) == "no_rows"
		and str(no_rows_export.get("status", "")) == "empty"
		and str(no_rows_export.get("reason", "")) == "no_rows"
		and FileAccess.get_file_as_string(export_file) == expected_all_text,
		"export.no_rows"
	) and export_ok
	panel.set_namespace_filter("")
	# IO failures: mkdir/open/rename, with honest localized reason + no tmp.
	var fail_dir := export_dir.get_base_dir().path_join("content_browser_export_fail")
	_remove_path(fail_dir)
	DirAccess.make_dir_recursive_absolute(fail_dir)
	_write_text_file(fail_dir.path_join("blocker"), "block\n")
	var mkdir_result: Dictionary = panel.export_filtered_tsv(
		fail_dir.path_join("blocker/content_browser.tsv")
	)
	export_ok = _check(
		str(mkdir_result.get("status", "")) == "failed"
		and str(mkdir_result.get("reason", "")) == "mkdir_failed"
		and not bool(mkdir_result.get("written", false))
		and str(mkdir_result.get("path", "x")) == ""
		and FileAccess.get_file_as_string(export_file) == expected_all_text,
		"export.mkdir_failed"
	) and export_ok
	var open_dir := fail_dir.path_join("open_block")
	DirAccess.make_dir_recursive_absolute(open_dir.path_join("content_browser.tsv.tmp"))
	var open_result: Dictionary = panel.export_filtered_tsv(
		open_dir.path_join("content_browser.tsv")
	)
	export_ok = _check(
		str(open_result.get("status", "")) == "failed"
		and str(open_result.get("reason", "")) == "open_failed"
		and not FileAccess.file_exists(open_dir.path_join("content_browser.tsv")),
		"export.open_failed"
	) and export_ok
	var rename_dir := fail_dir.path_join("rename_block")
	var rename_target_dir := rename_dir.path_join("content_browser.tsv")
	DirAccess.make_dir_recursive_absolute(rename_target_dir.path_join("content_browser.tsv"))
	var rename_result: Dictionary = panel.export_filtered_tsv(rename_target_dir)
	export_ok = _check(
		str(rename_result.get("status", "")) == "failed"
		and str(rename_result.get("reason", "")) == "rename_failed"
		and not FileAccess.file_exists(
			rename_target_dir.path_join("content_browser.tsv.tmp")
		),
		"export.rename_failed"
	) and export_ok
	_remove_path(fail_dir)
	# Localized EN/DE status messages stay bounded and key-clean.
	panel.set_locale("de")
	var de_status: String = str(panel.snapshot()["action_status"])
	panel.set_export_bounds(2, 0)
	panel.export_filtered_tsv()
	var de_cap_status: String = str(panel.snapshot()["action_status"])
	panel.set_export_bounds(0, 0)
	panel.set_locale("en")
	var en_status: String = str(panel.snapshot()["action_status"])
	export_ok = _check(
		de_status != en_status
		and not de_status.contains("!base.ui.")
		and not de_cap_status.contains("!base.ui.")
		and de_cap_status.length() <= 120
		and en_status.length() <= 120
		and not en_status.contains("!base.ui."),
		"export.status_localized_bounded"
	) and export_ok
	panel.set_kind("")
	panel.set_namespace_filter("")
	panel.clear_search()
	panel.set_page_size(3)
	panel.set_export_dir(export_dir)
	await _frames(1)
	copy_ok = _check(
		not FileAccess.file_exists(
			ProjectSettings.globalize_path("user://exports/content_browser.tsv")
		),
		"copy.no_user_export"
	) and copy_ok
	_flags["copy"] = copy_ok
	_flags["export"] = export_ok

	# --- empty results with a live pack -------------------------------------
	panel.set_kind("")
	panel.set_namespace_filter("zzz_absent")
	var empty_snap: Dictionary = panel.snapshot()
	var empty_ok := true
	empty_ok = _check(empty_snap["state"] == "empty", "empty_results.state") and empty_ok
	empty_ok = _check(str(empty_snap["pack_id"]) == PACK_ID, "empty_results.pack_id") and empty_ok
	empty_ok = _check(str(empty_snap["checksum"]) == expected_checksum, "empty_results.checksum") and empty_ok
	empty_ok = _check(int(empty_snap["total"]) == 0 and int(empty_snap["count"]) == 0, "empty_results.counts") and empty_ok
	empty_ok = _check(int(empty_snap["row_count"]) == 0, "empty_results.rows_zero") and empty_ok
	empty_ok = _check((empty_snap["entries"] as Array).is_empty(), "empty_results.entries_zero") and empty_ok
	empty_ok = _check(
		str(empty_snap["list_state_label"]) == base_texts.t(KEY_PREFIX + "list.empty_results"),
		"empty_results.label"
	) and empty_ok
	empty_ok = _check(str(empty_snap["error_label"]) == "", "empty_results.no_error") and empty_ok
	empty_ok = _check(empty_snap["prev_disabled"] == true and empty_snap["next_disabled"] == true, "empty_results.paging") and empty_ok
	empty_ok = _check(str(empty_snap["pack_label"]).contains(PACK_ID), "empty_results.pack_header") and empty_ok
	panel.set_namespace_filter("")
	_check(panel.snapshot()["state"] == "ok", "empty_results.restore")
	_flags["empty"] = empty_ok

	# --- missing entry (found:false) without inventing rows -----------------
	panel.set_kind("materials")
	await _frames(1)
	var before_missing: Dictionary = panel.snapshot()
	var before_rows := int(before_missing["row_count"])
	var before_entries := JSON.stringify(before_missing["entries"])
	var missing_detail: Dictionary = panel.inspect_entry("materials", "copper:absent")
	var missing_ok := true
	missing_ok = _check(missing_detail["state"] == "missing", "missing.state") and missing_ok
	missing_ok = _check(
		(missing_detail["payload"] as Dictionary).get("found", true) == false,
		"missing.found_false"
	) and missing_ok
	missing_ok = _check(
		str(missing_detail["meta"]) == base_texts.t(KEY_PREFIX + "detail.missing", {
			"kind": "materials", "id": "copper:absent",
		}),
		"missing.meta"
	) and missing_ok
	missing_ok = _check(str(missing_detail["display"]) == "", "missing.no_definition") and missing_ok
	var missing_single := _json(
		bridge.content_definition_json("materials", "copper:absent"), "missing.bridge_single"
	)
	missing_ok = _check(
		missing_single.get("found", true) == false
		and missing_single.get("name") == null
		and missing_single.get("definition") == null,
		"missing.bridge_shape"
	) and missing_ok
	var after_missing: Dictionary = panel.snapshot()
	missing_ok = _check(int(after_missing["row_count"]) == before_rows, "missing.rows_unchanged") and missing_ok
	missing_ok = _check(
		int(after_missing["row_count"]) == 3
		and JSON.stringify(after_missing["entries"]) == before_entries,
		"missing.no_invented_rows"
	) and missing_ok
	missing_ok = _check(panel.select_row(0), "missing.restore_found") and missing_ok
	missing_ok = _check(panel.detail_snapshot()["state"] == "found", "missing.restore_state") and missing_ok
	_flags["missing"] = missing_ok

	# --- error envelopes, unknown kind, bridge unavailable ------------------
	var error_ok := true
	panel.set_kind("unknown")
	var unknown_snap: Dictionary = panel.snapshot()
	error_ok = _check(unknown_snap["state"] == "error", "error.unknown_kind_state") and error_ok
	error_ok = _check(
		str(unknown_snap["error_code"]) == "content.definition_kind",
		"error.unknown_kind_code"
	) and error_ok
	error_ok = _check(
		str(unknown_snap["error_label"]).contains("content.definition_kind")
		and str(unknown_snap["error_label"]).contains("kind must be materials"),
		"error.unknown_kind_banner"
	) and error_ok
	error_ok = _check(int(unknown_snap["row_count"]) == 0, "error.unknown_kind_no_rows") and error_ok
	error_ok = _check(
		unknown_snap["prev_disabled"] == true and unknown_snap["next_disabled"] == true,
		"error.unknown_kind_paging"
	) and error_ok
	error_ok = _check(
		str(unknown_snap["pack_label"]) == base_texts.t(KEY_PREFIX + "pack.unavailable"),
		"error.unknown_kind_pack_label"
	) and error_ok
	error_ok = _check(
		str(unknown_snap["list_state_label"]) == base_texts.t(KEY_PREFIX + "list.error_state"),
		"error.unknown_kind_list_state"
	) and error_ok
	panel.set_kind("")
	_check(panel.snapshot()["state"] == "ok", "error.unknown_kind_restore")

	var error_a11y_snap_holder := {}
	var injected: Dictionary = panel.apply_error_payload({
		"status": "error",
		"code": "content.test_error",
		"message": "simulated read failure",
	})
	error_ok = _check(injected["state"] == "error", "error.injected_state") and error_ok
	error_ok = _check(str(injected["error_code"]) == "content.test_error", "error.injected_code") and error_ok
	error_ok = _check(
		str(injected["error_label"]).contains("content.test_error")
		and str(injected["error_label"]).contains("simulated read failure"),
		"error.injected_banner"
	) and error_ok
	error_ok = _check(int(injected["row_count"]) == 0, "error.injected_no_rows") and error_ok
	error_ok = _check(
		str(injected["list_state_label"]) == base_texts.t(KEY_PREFIX + "list.error_state"),
		"error.injected_list_state"
	) and error_ok
	error_a11y_snap_holder = panel.accessibility_snapshot()
	error_ok = _check(
		str((error_a11y_snap_holder["entries"]["error"] as Dictionary).get("live", "")) == "assertive",
		"error.a11y_live_assertive"
	) and error_ok
	error_ok = _check(
		not str((error_a11y_snap_holder["entries"]["error"] as Dictionary).get("name", "")).is_empty()
		and not str((error_a11y_snap_holder["entries"]["error"] as Dictionary).get("description", "")).is_empty(),
		"error.a11y_name_desc"
	) and error_ok
	panel.refresh()
	_check(panel.snapshot()["state"] == "ok", "error.injected_restore")

	# Bridge unavailable (no core): clean error state, no crash.
	panel._core = null
	panel.refresh()
	var no_bridge: Dictionary = panel.snapshot()
	error_ok = _check(no_bridge["state"] == "error", "error.no_bridge_state") and error_ok
	error_ok = _check(str(no_bridge["error_code"]) == "bridge_unavailable", "error.no_bridge_code") and error_ok
	error_ok = _check(
		str(no_bridge["error_label"]).contains("bridge_unavailable")
		and str(no_bridge["error_label"]).contains("Content bridge unavailable."),
		"error.no_bridge_banner"
	) and error_ok
	error_ok = _check(int(no_bridge["row_count"]) == 0, "error.no_bridge_no_rows") and error_ok
	panel._core = bridge
	panel.refresh()
	_check(panel.snapshot()["state"] == "ok", "error.no_bridge_restore")
	_flags["error"] = error_ok

	# --- read-only/no-mutation verification ---------------------------------
	var read_batch_before := str(bridge.content_definitions_json("", "", "", 0))
	var read_single_before := str(bridge.content_definition_json("materials", "copper:copper_ingot"))
	var read_live_before := str(bridge.live_content_json())
	var files_before := _user_files()
	var settings_before := _file_state("user://settings.cfg")
	var mods_cfg_before := _file_state("user://mods.cfg")

	panel.set_kind("")
	panel.set_namespace_filter("")
	panel.clear_search()
	panel.set_search_text("copper")
	panel.copy_filtered_tsv()
	panel.export_filtered_tsv()
	panel.clear_search()
	panel.set_kind("props")
	panel.set_page_size(2)
	panel.next_page()
	panel.previous_page()
	panel.select_row(0)
	panel.inspect_entry("materials", "copper:absent")
	panel.set_namespace_filter("zzz_absent")
	panel.set_namespace_filter("")
	panel.apply_error_payload({"status": "error", "code": "content.test_error", "message": "x"})
	panel.refresh()
	panel.set_kind("")
	panel.set_page_size(3)
	panel.set_locale("de")
	panel.set_locale("en")
	panel.apply_direction("rtl")
	panel.apply_direction("ltr")
	panel.accessibility_snapshot()
	panel.gamepad_action("ui_down")
	panel.gamepad_action("ui_up")
	await _frames(2)

	var read_batch_after := str(bridge.content_definitions_json("", "", "", 0))
	var read_single_after := str(bridge.content_definition_json("materials", "copper:copper_ingot"))
	var read_live_after := str(bridge.live_content_json())
	var files_after := _user_files()
	var readonly_ok := true
	readonly_ok = _check(read_batch_before == read_batch_after, "readonly.batch_identical") and readonly_ok
	readonly_ok = _check(read_single_before == read_single_after, "readonly.single_identical") and readonly_ok
	readonly_ok = _check(read_live_before == read_live_after, "readonly.live_identical") and readonly_ok
	readonly_ok = _check(files_before == files_after, "readonly.no_files_written") and readonly_ok
	readonly_ok = _check(_file_state("user://settings.cfg") == settings_before, "readonly.no_settings_change") and readonly_ok
	readonly_ok = _check(_file_state("user://mods.cfg") == mods_cfg_before, "readonly.no_mods_cfg_change") and readonly_ok
	readonly_ok = _check(
		not FileAccess.file_exists(
			ProjectSettings.globalize_path("user://exports/content_browser.tsv")
		),
		"readonly.no_default_export"
	) and readonly_ok
	readonly_ok = _check(
		FileAccess.file_exists(export_file)
		and FileAccess.get_file_as_string(export_file) == expected_all_text,
		"readonly.injected_export_only"
	) and readonly_ok
	_flags["readonly"] = readonly_ok

	# --- locale EN/DE/pseudo + a11y bounds ----------------------------------
	panel.set_kind("")
	panel.set_page_size(3)
	panel.select_row(0)
	await _frames(2)
	var locale_ok := true
	_check(panel.set_locale("en") == "en", "locale.en")
	var en_title := str(panel._title_label.text)
	var en_pack_label := str(panel._pack_label.text)
	_check(en_title == "Content browser", "locale.en_title")
	_check(panel.set_locale("de") == "de", "locale.de")
	await _frames(1)
	locale_ok = _check(str(panel._title_label.text) == "Inhaltsbrowser", "locale.de_title") and locale_ok
	locale_ok = _check(str(panel._title_label.text) != en_title, "locale.de_differs") and locale_ok
	locale_ok = _check(
		str(panel._prev_button.text) == "Zurück" and str(panel._next_button.text) == "Weiter",
		"locale.de_buttons"
	) and locale_ok
	locale_ok = _check(str(panel._kind_buttons["materials"].text) == "Materialien", "locale.de_kind") and locale_ok
	locale_ok = _check(str(panel._page_status_label.text).contains("Seite"), "locale.de_page") and locale_ok
	locale_ok = _check(str(panel._pack_label.text).contains(PACK_ID), "locale.de_pack_id_verbatim") and locale_ok
	locale_ok = _check(str(panel._checksum_label.text).contains(expected_checksum), "locale.de_checksum_verbatim") and locale_ok
	locale_ok = _visible_texts_no_leak(panel, "locale.de") and locale_ok
	var de_a11y: Dictionary = panel.accessibility_snapshot()
	locale_ok = _check(_a11y_no_leak(de_a11y), "locale.de_a11y_no_leak") and locale_ok
	locale_ok = _a11y_bounded(de_a11y, "locale.de") and locale_ok
	panel.set_locale("en")
	await _frames(1)
	locale_ok = _check(str(panel._title_label.text) == en_title, "locale.en_restore") and locale_ok
	_check(str(panel._pack_label.text) == en_pack_label, "locale.en_pack_restore")

	# Pseudo table: all new keys expand and dynamic a11y stays <= 120 chars.
	panel.set_override_table(pseudo_table)
	panel.set_locale("en")
	await _frames(2)
	locale_ok = _visible_texts_no_leak(panel, "locale.pseudo") and locale_ok
	var pseudo_a11y: Dictionary = panel.accessibility_snapshot()
	locale_ok = _check(_a11y_no_leak(pseudo_a11y), "locale.pseudo_a11y_no_leak") and locale_ok
	locale_ok = _a11y_bounded(pseudo_a11y, "locale.pseudo") and locale_ok
	locale_ok = _check(
		not str(panel._title_label.text).is_empty()
		and str(panel._title_label.text).contains("«"),
		"locale.pseudo_applied"
	) and locale_ok
	panel.set_override_table({})
	panel.set_locale("en")
	await _frames(2)
	_check(str(panel._title_label.text) == en_title, "locale.pseudo_restore")
	_flags["locale"] = locale_ok

	# --- accessibility live regions and roles -------------------------------
	panel.set_kind("")
	panel.set_page_size(3)
	panel.select_row(0)
	await _frames(1)
	var a11y_snap: Dictionary = panel.accessibility_snapshot()
	var a11y_ok := true
	a11y_ok = _check(_a11y_no_leak(a11y_snap), "a11y.no_leak") and a11y_ok
	a11y_ok = _a11y_bounded(a11y_snap, "a11y") and a11y_ok
	var a11y_entries: Dictionary = a11y_snap["entries"]
	for required_key in [
		"list", "list_state", "detail_meta", "detail_definition", "page_status",
		"error", "pack", "checksum", "kinds", "focus", "prev", "next", "reload",
		"search", "search_clear", "copy", "export", "action_status",
	]:
		a11y_ok = _check(a11y_entries.has(required_key), "a11y.entry.%s" % required_key) and a11y_ok
		if a11y_entries.has(required_key):
			var entry: Dictionary = a11y_entries[required_key]
			a11y_ok = _check(
				not str(entry.get("name", "")).is_empty()
				and not str(entry.get("description", "")).is_empty(),
				"a11y.labels.%s" % required_key
			) and a11y_ok
	_check(str((a11y_entries["list"] as Dictionary).get("live", "")) == "polite", "a11y.list_live")
	_check(str((a11y_entries["page_status"] as Dictionary).get("live", "")) == "polite", "a11y.page_live")
	_check(str((a11y_entries["action_status"] as Dictionary).get("live", "")) == "polite", "a11y.action_live")
	_check(str((a11y_entries["detail_meta"] as Dictionary).get("live", "")) == "polite", "a11y.detail_live")
	_check(str((a11y_entries["pack"] as Dictionary).get("live", "")) == "polite", "a11y.pack_live")
	_check(
		str((a11y_entries["list"] as Dictionary).get("name", "")) == base_texts.t(KEY_PREFIX + "a11y.list_name"),
		"a11y.list_name"
	)
	_check(_a11y_entry_live_pack(panel), "a11y.pack_desc")
	_flags["a11y"] = a11y_ok

	# --- RTL mirror geometry and exact restore ------------------------------
	panel.set_override_table({})
	panel.set_locale("en")
	panel.set_kind("")
	panel.set_page_size(3)
	panel.select_row(0)
	await _frames(3)
	var width := float(panel.size.x)
	var rtl_controls := {
		"root": panel,
		"columns": panel._columns,
		"list_panel": panel._list_panel,
		"detail_panel": panel._detail_panel,
		"pack_panel": panel._pack_panel,
		"kind_panel": panel._kind_panel,
		"search_panel": panel._search_panel,
		"search_row": panel._search_row,
		"search_edit": panel._search_edit,
		"search_clear": panel._search_clear_button,
		"copy": panel._copy_button,
		"export": panel._export_button,
		"action_status": panel._action_status_label,
		"controls_row": panel._controls_row,
		"prev": panel._prev_button,
		"next": panel._next_button,
		"reload": panel._reload_button,
		"pack_label": panel._pack_label,
		"checksum_label": panel._checksum_label,
		"page_status": panel._page_status_label,
		"detail_meta": panel._detail_meta_label,
		"detail_definition": panel._detail_definition_label,
		"focus_label": panel._focus_label,
		"hint": panel._hint_label,
	}
	var baseline_rects := {}
	for key in rtl_controls:
		baseline_rects[key] = _rect(rtl_controls[key])
	var baseline_pack_text := str(panel._pack_label.text)
	var baseline_checksum_text := str(panel._checksum_label.text)
	var baseline_detail_text := str(panel._detail_definition_label.text)
	var baseline_meta_text := str(panel._detail_meta_label.text)
	var baseline_page_text := str(panel._page_status_label.text)
	var baseline_action_text := str(panel._action_status_label.text)
	var baseline_search_placeholder := str(panel._search_edit.placeholder_text)

	panel.apply_direction("rtl")
	await _frames(3)
	var rtl_ok := true
	rtl_ok = _check(panel.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl.root_layout") and rtl_ok
	rtl_ok = _check(panel.is_layout_rtl(), "rtl.root_effective") and rtl_ok
	rtl_ok = _check(panel.ui_direction() == "rtl", "rtl.ui_direction") and rtl_ok
	for key in [
		"list_panel", "detail_panel", "pack_panel", "kind_panel",
		"search_panel", "search_row", "search_edit", "search_clear", "copy",
		"export", "prev", "next", "reload",
	]:
		rtl_ok = _check((rtl_controls[key] as Control).is_layout_rtl(), "rtl.%s_mirrors" % key) and rtl_ok
	rtl_ok = _check(
		panel._search_edit.text_direction == Control.TEXT_DIRECTION_LTR,
		"rtl.search_edit_text_ltr"
	) and rtl_ok
	rtl_ok = _check(
		_rect(panel._export_button).position.x < _rect(panel._copy_button).position.x
		and _rect(panel._copy_button).position.x < _rect(panel._search_clear_button).position.x
		and _rect(panel._search_clear_button).position.x < _rect(panel._search_edit).position.x,
		"rtl.search_row_mirrored"
	) and rtl_ok
	for kind in panel._kind_buttons:
		var button: Button = panel._kind_buttons[kind]
		rtl_ok = _check(button.is_layout_rtl(), "rtl.kind_%s_mirrors" % str(kind)) and rtl_ok
		rtl_ok = _check(button.text_direction == Control.TEXT_DIRECTION_LTR, "rtl.kind_%s_ltr" % str(kind)) and rtl_ok
	for row in panel._rows:
		rtl_ok = _check(row.is_layout_rtl(), "rtl.row_mirrors") and rtl_ok
		rtl_ok = _check(row.text_direction == Control.TEXT_DIRECTION_LTR, "rtl.row_ltr") and rtl_ok
	for key in [
		"pack_label", "checksum_label", "page_status", "detail_meta",
		"detail_definition", "focus_label", "hint", "action_status",
	]:
		var control: Control = rtl_controls[key]
		rtl_ok = _check(control.layout_direction == Control.LAYOUT_DIRECTION_LTR, "rtl.%s_layout_ltr" % key) and rtl_ok
		if control is Label:
			rtl_ok = _check((control as Label).text_direction == Control.TEXT_DIRECTION_LTR, "rtl.%s_text_ltr" % key) and rtl_ok
	# Mirrored two-column layout: list moves right, detail moves left.
	var en_list: Rect2 = baseline_rects["list_panel"]
	var en_detail: Rect2 = baseline_rects["detail_panel"]
	var rtl_list := _rect(panel._list_panel)
	var rtl_detail := _rect(panel._detail_panel)
	rtl_ok = _check(
		rtl_list.get_center().x > width * 0.5,
		"rtl.list_right"
	) and rtl_ok
	rtl_ok = _check(
		rtl_detail.get_center().x < width * 0.5,
		"rtl.detail_left"
	) and rtl_ok
	rtl_ok = _check(
		absf((rtl_list.position.x + rtl_list.size.x) - (width - en_list.position.x)) <= 1.5
		and absf(rtl_list.size.x - en_list.size.x) <= 1.5,
		"rtl.list_mirrored_x"
	) and rtl_ok
	rtl_ok = _check(
		absf((rtl_detail.position.x + rtl_detail.size.x) - (width - en_detail.position.x)) <= 1.5
		and absf(rtl_detail.size.x - en_detail.size.x) <= 1.5,
		"rtl.detail_mirrored_x"
	) and rtl_ok
	var rtl_prev := _rect(panel._prev_button)
	var rtl_next := _rect(panel._next_button)
	var rtl_reload := _rect(panel._reload_button)
	rtl_ok = _check(
		rtl_prev.position.x > rtl_next.position.x and rtl_next.position.x > rtl_reload.position.x,
		"rtl.controls_mirrored"
	) and rtl_ok
	# Data stays verbatim and LTR-readable.
	rtl_ok = _check(str(panel._pack_label.text) == baseline_pack_text, "rtl.pack_text_verbatim") and rtl_ok
	rtl_ok = _check(str(panel._checksum_label.text) == baseline_checksum_text, "rtl.checksum_verbatim") and rtl_ok
	rtl_ok = _check(str(panel._detail_definition_label.text) == baseline_detail_text, "rtl.detail_verbatim") and rtl_ok
	rtl_ok = _check(str(panel._detail_meta_label.text) == baseline_meta_text, "rtl.meta_verbatim") and rtl_ok
	rtl_ok = _check(str(panel._page_status_label.text) == baseline_page_text, "rtl.page_verbatim") and rtl_ok
	rtl_ok = _check(str(panel._action_status_label.text) == baseline_action_text, "rtl.action_verbatim") and rtl_ok
	rtl_ok = _check(str(panel._search_edit.placeholder_text) == baseline_search_placeholder, "rtl.search_placeholder_verbatim") and rtl_ok
	rtl_ok = _check(str(panel._checksum_label.text).contains(expected_checksum), "rtl.checksum_value") and rtl_ok
	rtl_ok = _check(
		str(panel._detail_definition_label.text).contains("\"density_kg_m3\""),
		"rtl.detail_value"
	) and rtl_ok

	panel.apply_direction("ltr")
	await _frames(3)
	rtl_ok = _check(panel.layout_direction == Control.LAYOUT_DIRECTION_LTR, "rtl.restore_layout") and rtl_ok
	rtl_ok = _check(panel.ui_direction() == "ltr", "rtl.restore_direction") and rtl_ok
	for key in rtl_controls:
		rtl_ok = _check(
			_rect_close(_rect(rtl_controls[key]), baseline_rects[key]),
			"rtl.restore_rect_%s" % key
		) and rtl_ok
	rtl_ok = _check(str(panel._pack_label.text) == baseline_pack_text, "rtl.restore_pack_text") and rtl_ok
	rtl_ok = _check(str(panel._checksum_label.text) == baseline_checksum_text, "rtl.restore_checksum_text") and rtl_ok
	rtl_ok = _check(str(panel._detail_definition_label.text) == baseline_detail_text, "rtl.restore_detail_text") and rtl_ok
	_flags["rtl"] = rtl_ok

	# --- focus / gamepad / keyboard chain -----------------------------------
	var focus_ok := true
	panel.set_kind("")
	panel.set_page_size(3)
	panel.select_row(0)
	await _frames(2)
	panel._set_focus("list")
	await _frames(1)
	focus_ok = _check(panel._focus == "list", "focus.list") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._rows[0], "focus.row_owner") and focus_ok
	var entries_snap: Array = panel.snapshot()["entries"]
	var pad: Dictionary = panel.gamepad_action("ui_down")
	focus_ok = _check(int(pad["selected"]) == 1 and str(pad["selected_id"]) == str((entries_snap[1] as Dictionary).get("id", "")), "focus.pad_down") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._rows[1], "focus.pad_down_owner") and focus_ok
	focus_ok = _check(
		str(panel.detail_snapshot()["payload"].get("id", "")) == str((entries_snap[1] as Dictionary).get("id", "")),
		"focus.pad_down_detail"
	) and focus_ok
	pad = panel.gamepad_action("ui_up")
	focus_ok = _check(int(pad["selected"]) == 0, "focus.pad_up") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._rows[0], "focus.pad_up_owner") and focus_ok
	# Ring movement from list -> next (prev disabled at page 1) -> reload -> kind:all.
	pad = panel.gamepad_action("ui_right")
	focus_ok = _check(str(pad["focus"]) == "next", "focus.right_next") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._next_button, "focus.next_owner") and focus_ok
	pad = panel.gamepad_action("ui_right")
	focus_ok = _check(str(pad["focus"]) == "reload", "focus.right_reload") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._reload_button, "focus.reload_owner") and focus_ok
	pad = panel.gamepad_action("ui_right")
	focus_ok = _check(str(pad["focus"]) == "kind:all", "focus.wrap_kind_all") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._kind_buttons[""], "focus.kind_all_owner") and focus_ok
	pad = panel.gamepad_action("ui_left")
	focus_ok = _check(str(pad["focus"]) == "reload", "focus.left_reload") and focus_ok
	# Ring also reaches Search/Clear/Copy/Export before the list.
	panel._set_focus("list")
	pad = panel.gamepad_action("ui_left")
	focus_ok = _check(str(pad["focus"]) == "export", "focus.left_export") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._export_button, "focus.export_owner") and focus_ok
	pad = panel.gamepad_action("ui_left")
	focus_ok = _check(str(pad["focus"]) == "copy", "focus.left_copy") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._copy_button, "focus.copy_owner") and focus_ok
	pad = panel.gamepad_action("ui_left")
	focus_ok = _check(str(pad["focus"]) == "clear", "focus.left_clear") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._search_clear_button, "focus.clear_owner") and focus_ok
	pad = panel.gamepad_action("ui_left")
	focus_ok = _check(str(pad["focus"]) == "search", "focus.left_search") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._search_edit, "focus.search_owner") and focus_ok
	pad = panel.gamepad_action("ui_right")
	focus_ok = _check(str(pad["focus"]) == "clear", "focus.right_clear") and focus_ok
	pad = panel.gamepad_action("ui_right")
	focus_ok = _check(str(pad["focus"]) == "copy", "focus.right_copy") and focus_ok
	pad = panel.gamepad_action("ui_right")
	focus_ok = _check(str(pad["focus"]) == "export", "focus.right_export") and focus_ok
	pad = panel.gamepad_action("ui_right")
	focus_ok = _check(str(pad["focus"]) == "list", "focus.right_list") and focus_ok
	panel._set_focus("list")
	pad = panel.gamepad_action("ui_cancel")
	focus_ok = _check(str(pad["focus"]) == "list" and pad["active"] == false, "focus.cancel_list") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._rows[0], "focus.cancel_owner") and focus_ok
	# Kind focus selection via Enter/A and Up/Down kind stepping.
	panel._set_focus("kind:props")
	await _frames(1)
	pad = panel.gamepad_action("ui_accept")
	focus_ok = _check(str(pad["kind"]) == "props" and str(pad["focus"]) == "kind:props", "focus.kind_accept") and focus_ok
	focus_ok = _check(panel.current_kind() == "props", "focus.kind_selected") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._kind_buttons["props"], "focus.kind_owner") and focus_ok
	panel._set_focus("kind:props")
	pad = panel.gamepad_action("ui_down")
	focus_ok = _check(str(pad["kind"]) == "rooms" and str(pad["focus"]) == "kind:rooms", "focus.kind_step_down") and focus_ok
	pad = panel.gamepad_action("ui_up")
	focus_ok = _check(str(pad["kind"]) == "props", "focus.kind_step_up") and focus_ok
	# Unknown action ignored and does not change last action.
	var last_before := str(panel.gamepad_snapshot()["last_action"])
	panel.gamepad_action("ui_unknown")
	focus_ok = _check(str(panel.gamepad_snapshot()["last_action"]) == last_before, "focus.unknown_ignored") and focus_ok
	# Keyboard path mirrors the same dispatch.
	panel.set_kind("")
	panel._set_focus("list")
	panel.select_row(0)
	await _frames(1)
	panel._unhandled_input(_key_event(KEY_DOWN))
	focus_ok = _check(panel.snapshot()["selected_index"] == 1, "focus.key_down") and focus_ok
	focus_ok = _check(panel.get_viewport().gui_get_focus_owner() == panel._rows[1], "focus.key_down_owner") and focus_ok
	panel._unhandled_input(_key_event(KEY_UP))
	focus_ok = _check(panel.snapshot()["selected_index"] == 0, "focus.key_up") and focus_ok
	panel._unhandled_input(_key_event(KEY_ESCAPE))
	focus_ok = _check(panel._focus == "list", "focus.key_escape") and focus_ok
	panel._set_focus("kind:materials")
	panel._unhandled_input(_key_event(KEY_ENTER))
	focus_ok = _check(panel.current_kind() == "materials", "focus.key_enter_kind") and focus_ok
	# Mouse/pressed buttons: kind, row, next/prev.
	panel._kind_buttons["props"].pressed.emit()
	focus_ok = _check(panel.current_kind() == "props", "focus.click_kind") and focus_ok
	panel._rows[1].pressed.emit()
	focus_ok = _check(panel.snapshot()["selected_index"] == 1, "focus.click_row") and focus_ok
	panel.set_kind("")
	await _frames(1)
	panel._next_button.pressed.emit()
	focus_ok = _check(int(panel.snapshot()["page"]) == 2, "focus.click_next") and focus_ok
	panel._prev_button.pressed.emit()
	focus_ok = _check(int(panel.snapshot()["page"]) == 1, "focus.click_prev") and focus_ok

	# --- theme token replay (Dark/Light/High contrast) ----------------------
	var ui_theme = get_node_or_null("/root/UiTheme")
	_check(ui_theme != null, "theme.autoload")
	var theme_ok := false
	var dark_title_color := Color.WHITE
	if ui_theme != null:
		ui_theme.apply_mode(Design.MODE_DARK)
		await _frames(2)
		dark_title_color = panel._title_label.get_theme_color("font_color")
		var dark_pack_color: Color = panel._pack_label.get_theme_color("font_color")
		ui_theme.apply_mode(Design.MODE_LIGHT)
		await _frames(2)
		var light_title_color: Color = panel._title_label.get_theme_color("font_color")
		var light_pack_color: Color = panel._pack_label.get_theme_color("font_color")
		var light_page_color: Color = panel._page_status_label.get_theme_color("font_color")
		var light_ok := (
			light_title_color == Design.LIGHT_TEXT
			and light_title_color != dark_title_color
			and light_pack_color == Design.LIGHT_TEXT
			and light_pack_color != dark_pack_color
			and light_page_color == Design.LIGHT_TEXT_MUTED
		)
		ui_theme.apply_mode(Design.MODE_HIGH_CONTRAST)
		await _frames(2)
		var hc_title_color: Color = panel._title_label.get_theme_color("font_color")
		var hc_pack_color: Color = panel._pack_label.get_theme_color("font_color")
		var hc_ok := (
			hc_title_color == Design.HC_TEXT
			and hc_title_color != light_title_color
			and hc_pack_color == Design.HC_TEXT
		)
		ui_theme.apply_mode(Design.MODE_DARK)
		await _frames(2)
		var restored_title: Color = panel._title_label.get_theme_color("font_color")
		_check(light_ok, "theme.light_replay")
		_check(hc_ok, "theme.high_contrast_replay")
		_check(restored_title == dark_title_color, "theme.dark_restore")
		theme_ok = light_ok and hc_ok and restored_title == dark_title_color
	_check(theme_ok, "theme.rows")

	# --- 200% scale layout overflow audit -----------------------------------
	var original_scale := float(get_window().content_scale_factor)
	var original_size := get_window().size
	get_window().size = VIEWPORT
	await _frames(1)
	var applied_scale := MenuSettings.apply_ui_scale(PROBE_SCALE)
	await _frames(3)
	var layout_viewport := get_viewport().get_visible_rect().size
	var layout_ok := true
	layout_ok = _check(
		layout_viewport.is_equal_approx(Vector2(960.0, 540.0)) and is_equal_approx(applied_scale, PROBE_SCALE),
		"layout.scale_applied=%s" % str(layout_viewport)
	) and layout_ok
	panel.set_page_size(3)
	var layout_phases := {
		"en": {},
		"de": {},
		"pseudo": pseudo_table,
	}
	for phase in ["en", "de", "pseudo"]:
		panel.set_override_table(layout_phases[phase])
		panel.set_kind("")
		panel.set_locale("de" if phase == "de" else "en")
		panel.set_kind("")
		panel.set_page_size(3)
		panel.select_row(0)
		await _frames(3)
		var phase_ok := _audit_layout(panel, layout_viewport, phase)
		layout_ok = phase_ok and layout_ok
	panel.set_override_table({})
	panel.set_locale("en")
	await _frames(2)
	MenuSettings.apply_ui_scale(original_scale)
	get_window().size = original_size
	await _frames(3)
	var restored_viewport := get_viewport().get_visible_rect().size
	layout_ok = _check(
		restored_viewport.is_equal_approx(Vector2(VIEWPORT)),
		"layout.viewport_restore=%s" % str(restored_viewport)
	) and layout_ok
	panel.set_kind("")
	panel.set_page_size(3)
	await _frames(2)
	layout_ok = _check(
		_rect_close(_rect(panel._columns), baseline_rects["columns"]),
		"layout.columns_restore"
	) and layout_ok
	_flags["layout"] = layout_ok

	# --- clear live content -> browser returns to no-live-pack state --------
	panel.set_override_table({})
	panel.set_locale("en")
	panel.set_kind("")
	panel.set_page_size(3)
	panel.refresh()
	_check(panel.snapshot()["state"] == "ok", "clear.pre_ok")
	var cleared := _json(bridge.clear_live_content(), "clear")
	_check(str(cleared.get("status", "")) == "ok", "clear.status")
	_check(cleared.has("live") and cleared["live"] == null, "clear.live_null")
	panel.refresh()
	await _frames(2)
	var cleared_snap: Dictionary = panel.snapshot()
	_check(cleared_snap["state"] == "no_pack", "clear.state=%s" % str(cleared_snap["state"]))
	_check(cleared_snap["pack_id"] == null, "clear.pack_id_null")
	_check(cleared_snap["pack_version"] == null, "clear.pack_version_null")
	_check(cleared_snap["checksum"] == null, "clear.checksum_null")
	_check(int(cleared_snap["total"]) == 0 and int(cleared_snap["count"]) == 0, "clear.counts_zero")
	_check(int(cleared_snap["row_count"]) == 0 and (cleared_snap["entries"] as Array).is_empty(), "clear.rows_zero")
	_check(cleared_snap["prev_disabled"] == true and cleared_snap["next_disabled"] == true, "clear.paging_disabled")
	_check(
		str(cleared_snap["pack_label"]) == base_texts.t(KEY_PREFIX + "pack.base"),
		"clear.pack_label"
	)
	_check(
		str(cleared_snap["list_state_label"]) == base_texts.t(KEY_PREFIX + "list.empty_no_pack"),
		"clear.list_state_label"
	)
	_check(str(cleared_snap["detail"]["state"]) == "none", "clear.detail_none")
	var cleared_missing: Dictionary = panel.inspect_entry("materials", "copper:copper_ingot")
	_check(cleared_missing["state"] == "missing", "clear.inspect_missing")
	_check(int(panel.snapshot()["row_count"]) == 0, "clear.no_invented_rows")
	var live_after := _json(bridge.live_content_json(), "clear.live_json")
	_check(live_after.has("live") and live_after["live"] == null, "clear.live_json_null")

	var flags_ok := true
	for key in _flags:
		flags_ok = flags_ok and bool(_flags[key])
	if not _failures.is_empty() or not flags_ok:
		print("CONTENT_BROWSER_FAILURES %s" % " | ".join(_failures))
		print("CONTENT_BROWSER status=fail checks=%d" % _checks)
		panel.queue_free()
		await _frames(1)
		get_tree().quit(1)
		return
	print(
		"CONTENT_BROWSER status=ok checks=%d pack=%s version=%s kinds=6 all=%d parity=1 paging=1 search=1 copy=1 export=1 missing=1 empty=1 error=1 readonly=1 a11y=1 rtl=1 layout=1 locale=1"
		% [_checks, PACK_ID, PACK_VERSION, int(EXPECTED_COUNTS[""])]
	)
	print("CONTENT_BROWSER_SMOKE OK")
	panel.queue_free()
	await _frames(1)
	get_tree().quit(0)


func _a11y_entry_live_pack(panel) -> bool:
	var snap: Dictionary = panel.accessibility_snapshot()
	var entries: Dictionary = snap["entries"]
	var pack_entry: Dictionary = entries.get("pack", {})
	var checksum_entry: Dictionary = entries.get("checksum", {})
	var pack_desc := str(pack_entry.get("description", ""))
	var checksum_desc := str(checksum_entry.get("description", ""))
	return (
		pack_desc.contains(PACK_ID)
		and pack_desc.contains(PACK_VERSION)
		and checksum_desc.contains("Checksum")
		and not str(pack_entry.get("name", "")).is_empty()
	)


func _entry_matches_reference(entry: Dictionary, query: String) -> bool:
	var needle := query.strip_edges().to_lower()
	if needle.is_empty():
		return true
	var parts: Array = []
	for key in ["kind", "id", "name", "pack_id", "pack_version", "source"]:
		var value = entry.get(key, null)
		if value != null:
			parts.append(str(value))
	if entry.get("definition", null) != null:
		parts.append(JSON.stringify(entry.get("definition")))
	return "\n".join(parts).to_lower().contains(needle)


func _filter_reference(entries: Array, query: String, kind: String = "") -> Array:
	var out: Array = []
	for value in entries:
		if not (value is Dictionary):
			continue
		var entry: Dictionary = value
		if not kind.is_empty() and str(entry.get("kind", "")) != kind:
			continue
		if _entry_matches_reference(entry, query):
			out.append(entry.duplicate(true))
	return out


func _write_text_file(path: String, text: String) -> void:
	var absolute := ProjectSettings.globalize_path(path) if path.begins_with("user://") else path
	var parent := absolute.get_base_dir()
	if not DirAccess.dir_exists_absolute(parent):
		DirAccess.make_dir_recursive_absolute(parent)
	var file := FileAccess.open(absolute, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _remove_path(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path) if path.begins_with("user://") else path
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)
		return
	if DirAccess.dir_exists_absolute(absolute):
		var dir := DirAccess.open(absolute)
		if dir != null:
			dir.list_dir_begin()
			var name := dir.get_next()
			while not name.is_empty():
				if name != "." and name != "..":
					_remove_path(absolute.path_join(name))
				name = dir.get_next()
			dir.list_dir_end()
		DirAccess.remove_absolute(absolute)


func _audit_layout(panel, viewport: Vector2, phase: String) -> bool:
	var ok := true
	var root_rect := _rect(panel)
	ok = _check(
		absf(root_rect.size.x - viewport.x) <= 1.0 and absf(root_rect.size.y - viewport.y) <= 1.0,
		"layout.%s.root_size=%s" % [phase, str(root_rect.size)]
	) and ok
	ok = _check(panel._list_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED, "layout.%s.list_no_hscroll" % phase) and ok
	ok = _check(panel._detail_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED, "layout.%s.detail_no_hscroll" % phase) and ok
	ok = _check(_rect(panel._columns).end.y <= viewport.y + 1.0, "layout.%s.columns_height" % phase) and ok
	ok = _check(_rect(panel._footer_row).end.y <= viewport.y + 1.0, "layout.%s.footer_height" % phase) and ok
	ok = _check(_rect(panel._kind_panel).end.y <= viewport.y + 1.0, "layout.%s.kind_height" % phase) and ok
	var controls: Array = [panel]
	controls.append_array(panel.find_children("*", "Control", true, false))
	var overflow := 0
	var tiny_hit := 0
	for control in controls:
		if not (control is Control) or not is_instance_valid(control):
			continue
		var c: Control = control
		if not c.is_visible_in_tree():
			continue
		var class_name_value := str(c.get_class())
		if class_name_value.contains("ScrollBar"):
			continue
		var r := c.get_global_rect()
		if r.size.x <= 0.0 or r.size.y <= 0.0:
			continue
		if r.position.x < -1.0 or r.end.x > viewport.x + 1.0:
			overflow += 1
			if overflow <= 4:
				_check(false, "layout.%s.overflow_%s_x=%.1f..%.1f" % [phase, str(c.name), r.position.x, r.end.x])
		if c.focus_mode == Control.FOCUS_ALL and r.size.y < 18.0:
			tiny_hit += 1
	ok = _check(overflow == 0, "layout.%s.overflow=%d" % [phase, overflow]) and ok
	ok = _check(tiny_hit == 0, "layout.%s.tiny_hit=%d" % [phase, tiny_hit]) and ok
	# Visible kind buttons, rows, and details stay inside the viewport.
	for kind in panel._kind_buttons:
		var button: Button = panel._kind_buttons[kind]
		var r := _rect(button)
		if r.position.x < -1.0 or r.end.x > viewport.x + 1.0 or r.end.y > viewport.y + 1.0:
			ok = _check(false, "layout.%s.kind_%s_inside" % [phase, str(kind)]) and ok
	if not panel._rows.is_empty():
		var row_rect := _rect(panel._rows[0])
		if row_rect.position.x < -1.0 or row_rect.end.x > viewport.x + 1.0:
			ok = _check(false, "layout.%s.row_inside" % phase) and ok
	ok = _check(
		panel._rows.size() > 0 and panel._detail_definition_label.text.length() > 0,
		"layout.%s.content_present" % phase
	) and ok
	return ok


func _report() -> void:
	var flags_ok := true
	for key in _flags:
		flags_ok = flags_ok and bool(_flags[key])
	if not _failures.is_empty() or not flags_ok:
		print("CONTENT_BROWSER_FAILURES %s" % " | ".join(_failures))
		print("CONTENT_BROWSER status=fail checks=%d" % _checks)
		get_tree().quit(1)
		return
	print(
		"CONTENT_BROWSER status=ok checks=%d pack=%s version=%s kinds=6 all=%d parity=1 paging=1 search=1 copy=1 export=1 missing=1 empty=1 error=1 readonly=1 a11y=1 rtl=1 layout=1 locale=1"
		% [_checks, PACK_ID, PACK_VERSION, int(EXPECTED_COUNTS[""])]
	)
	print("CONTENT_BROWSER_SMOKE OK")
	get_tree().quit(0)
