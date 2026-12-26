extends Node

## Headless contract for the save-slot picker Copy / Export TSV actions
## (docs/86 §4.1, docs/102 §4).
##
## Runs against an isolated `user://save_slots_export_smoke/` campaign root:
##   slot 1: readable save + name/info metadata + valid thumbnail
##   slot 2: corrupt save + escaped name metadata + valid thumbnail (hidden)
##   slot 3: empty
##
## Proves the full modeled three-row table is exported in deterministic slot
## order independent of search, sort, selection, and focus; exact EN/DE TSV;
## TSV escaping; `—` plus localized Missing reasons for absent/corrupt fields;
## closed/hidden/empty/unavailable/oversize/IO refusals; 1,024-row/1 MiB caps;
## headless clipboard recording; focus/pad/Ctrl+C routing; bounded EN/DE/pseudo
## a11y; and unchanged save/sidecar/thumbnail bytes.
##
## Prints exactly:
##   SAVE_SLOTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const SaveSlots = preload("res://save_slots.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MainMenuScene = preload("res://main_menu.tscn")

const ROOT_NAME := "save_slots_export_smoke"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const STATUS_LIMIT := 100
const COL_SLOT := 0
const COL_ID := 1
const COL_STATE := 2
const COL_NAME := 3
const COL_CITY := 4
const COL_POPULATION := 5
const COL_DAY := 6
const COL_AGE := 7
const COL_TIER := 8
const COL_BUILDINGS := 9
const COL_PLACEMENTS := 10
const COL_SIZE := 11
const COL_READABLE := 12
const COL_CORRUPT := 13
const COL_THUMBNAIL := 14
const COL_METADATA := 15
const COL_PACK := 16
const COL_MISSING := 17
const COL_COUNT := 18

const EN_COLUMNS := [
	"Slot", "ID", "State", "Name", "City", "Population", "Day", "Age",
	"Tier", "Buildings", "Placements", "Size (bytes)", "Readable", "Corrupt",
	"Thumbnail", "Metadata", "Pack", "Missing",
]
const DE_COLUMNS := [
	"Slot", "ID", "Status", "Name", "Stadt", "Bevölkerung", "Tag",
	"Zeitalter", "Stufe", "Gebäude", "Platzierungen", "Größe (Bytes)",
	"Lesbar", "Beschädigt", "Vorschaubild", "Metadaten", "Paket", "Fehlend",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EXPORT_KEYS := [
	"base.ui.menu.slots.copy_button",
	"base.ui.menu.slots.export_button",
	"base.ui.menu.slots.a11y.copy",
	"base.ui.menu.slots.a11y.copy_hint",
	"base.ui.menu.slots.a11y.export",
	"base.ui.menu.slots.a11y.export_hint",
	"base.ui.menu.slots.copy_empty",
	"base.ui.menu.slots.export_empty",
	"base.ui.menu.slots.copy_closed",
	"base.ui.menu.slots.export_closed",
	"base.ui.menu.slots.copy_hidden",
	"base.ui.menu.slots.export_hidden",
	"base.ui.menu.slots.copy_unavailable",
	"base.ui.menu.slots.export_unavailable",
	"base.ui.menu.slots.copied",
	"base.ui.menu.slots.copy_clipboard_unavailable",
	"base.ui.menu.slots.exported",
	"base.ui.menu.slots.export_failed",
	"base.ui.menu.slots.export_too_large",
	"base.ui.menu.slots.export.summary",
	"base.ui.menu.slots.export.state.readable",
	"base.ui.menu.slots.export.yes",
	"base.ui.menu.slots.export.no",
	"base.ui.menu.slots.export.available",
	"base.ui.menu.slots.export.missing",
	"base.ui.menu.slots.export.column.slot",
	"base.ui.menu.slots.export.column.id",
	"base.ui.menu.slots.export.column.state",
	"base.ui.menu.slots.export.column.name",
	"base.ui.menu.slots.export.column.city",
	"base.ui.menu.slots.export.column.population",
	"base.ui.menu.slots.export.column.day",
	"base.ui.menu.slots.export.column.age",
	"base.ui.menu.slots.export.column.tier",
	"base.ui.menu.slots.export.column.buildings",
	"base.ui.menu.slots.export.column.placements",
	"base.ui.menu.slots.export.column.size",
	"base.ui.menu.slots.export.column.readable",
	"base.ui.menu.slots.export.column.corrupt",
	"base.ui.menu.slots.export.column.thumbnail",
	"base.ui.menu.slots.export.column.metadata",
	"base.ui.menu.slots.export.column.pack",
	"base.ui.menu.slots.export.column.missing",
	"base.ui.menu.slots.export.missing.slot",
	"base.ui.menu.slots.export.missing.name",
	"base.ui.menu.slots.export.missing.city",
	"base.ui.menu.slots.export.missing.population",
	"base.ui.menu.slots.export.missing.day",
	"base.ui.menu.slots.export.missing.age",
	"base.ui.menu.slots.export.missing.tier",
	"base.ui.menu.slots.export.missing.buildings",
	"base.ui.menu.slots.export.missing.placements",
	"base.ui.menu.slots.export.missing.size",
	"base.ui.menu.slots.export.missing.save",
	"base.ui.menu.slots.export.missing.present",
	"base.ui.menu.slots.export.missing.readable",
	"base.ui.menu.slots.export.missing.corrupt",
	"base.ui.menu.slots.export.missing.empty",
	"base.ui.menu.slots.export.missing.corrupt_save",
	"base.ui.menu.slots.export.missing.metadata",
	"base.ui.menu.slots.export.missing.pack",
	"base.ui.menu.slots.pack_badge",
	"base.ui.menu.slots.pack_badge_no_version",
]

var _checks := 0
var _failures: PackedStringArray = []
var _injected_clipboard_text := ""
var _injected_clipboard_ok := true


func _inject_clipboard(text: String) -> Dictionary:
	_injected_clipboard_text = text
	if _injected_clipboard_ok:
		return {"clipboard": true, "written": true, "reason": ""}
	return {"clipboard": false, "written": false, "reason": "refused"}


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _key(code: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	return event


func _write_text(path: String, text: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _bytes(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _slot_snapshot(root: String) -> Dictionary:
	var out := {}
	for slot in range(1, SaveSlots.SLOT_COUNT + 1):
		for path in SaveSlots.slot_artifact_paths(root, slot):
			out[path] = SaveSlots._sha256(path) if FileAccess.file_exists(path) else "<missing>"
	return out


func _slots_dir_listing(root: String) -> PackedStringArray:
	var out := PackedStringArray()
	var dir_path := root.path_join(SaveSlots.SLOT_DIR)
	if not DirAccess.dir_exists_absolute(dir_path):
		return out
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		if name != "." and name != ".." and not dir.current_is_dir():
			out.append(name)
		name = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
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
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		var start := match.get_start()
		var raw := text.substr(cursor, start - cursor)
		for ch in raw:
			body += str(PSEUDO_ACCENTS.get(ch, ch))
		body += match.get_string()
		cursor = match.get_end()
	var tail := text.substr(cursor)
	for ch in tail:
		body += str(PSEUDO_ACCENTS.get(ch, ch))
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


func _a11y_bounded(control: Control) -> bool:
	if control == null:
		return false
	var name_text := str(control.accessibility_name)
	var desc_text := str(control.accessibility_description)
	return (
		not name_text.is_empty()
		and not desc_text.is_empty()
		and name_text.length() <= A11Y_NAME_LIMIT
		and desc_text.length() <= A11Y_DESC_LIMIT
		and not name_text.contains("!base.")
		and not desc_text.contains("!base.")
	)


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var search_ok := true
	var sort_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var root := OS.get_user_data_dir().path_join(ROOT_NAME)
	_remove_tree(root)
	var slots_dir := root.path_join(SaveSlots.SLOT_DIR)
	DirAccess.make_dir_recursive_absolute(slots_dir)

	# --- deterministic fixture: readable, corrupt+escaped, empty -----------
	var save1 := "{\"format_version\":2,\"content\":{\"format_version\":1,\"pack_id\":\"copper:age\",\"pack_checksum\":\"ad4c645869a411ed\",\"registry_checksum\":\"330a538d07805b50\"},\"fixture\":\"full\"}"
	var save2 := "{not json"
	var weird_name := "A\tB \"q\"\nC"
	var save1_size := save1.to_utf8_buffer().size()
	var save2_size := save2.to_utf8_buffer().size()
	_check(_write_text(SaveSlots.slot_path(root, 1), save1), "fixture.save1")
	_check(_write_text(SaveSlots.meta_path(root, 1), JSON.stringify({"name": "Harbor"})), "fixture.meta1")
	_check(_write_text(
		SaveSlots.info_path(root, 1),
		JSON.stringify({
			"version": 1,
			"population": 1234,
			"age_days": 12,
			"city_age": "industrial",
			"city_tier": 3,
			"completed_buildings": 42,
			"placement_count": 45,
			"content_pack_id": "copper:age",
			"content_pack_version": "0.1.0",
			"content_pack_checksum": "ad4c645869a411ed",
		})
	), "fixture.info1")
	var thumb := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	thumb.fill(Color(0.2, 0.6, 0.9))
	_check(thumb.save_png(SaveSlots.thumb_path(root, 1)) == OK, "fixture.thumb1")
	_check(_write_text(SaveSlots.slot_path(root, 2), save2), "fixture.save2")
	_check(_write_text(
		SaveSlots.meta_path(root, 2), JSON.stringify({"name": weird_name})
	), "fixture.meta2")
	# A valid preview beside a corrupt save is still unavailable in the picker.
	_check(thumb.save_png(SaveSlots.thumb_path(root, 2)) == OK, "fixture.thumb2")
	var snapshot_before := _slot_snapshot(root)
	var listing_before := _slots_dir_listing(root)

	var menu = MainMenuScene.instantiate()
	menu._slot_root = root
	menu._settings_path = root.path_join("settings.cfg")
	add_child(menu)
	await get_tree().process_frame
	menu._i18n.set_locale("en")
	menu._refresh_slots_locale()
	menu._open_slot_picker()
	await get_tree().process_frame

	full_ok = _check(
		menu._slots_copy != null
			and menu._slots_export != null
			and menu._slots_copy.focus_mode == Control.FOCUS_ALL
			and menu._slots_export.focus_mode == Control.FOCUS_ALL
			and menu._slots_copy.is_visible_in_tree()
			and menu._slots_export.is_visible_in_tree(),
		"full.actions_visible_focusable"
	) and full_ok
	full_ok = _check(
		menu.slot_export_filename() == "save_slots.tsv"
			and menu.slot_export_limits() == {"rows": 1024, "bytes": 1048576},
		"full.export_defaults"
	) and full_ok
	var default_export_dir := root.path_join("exports")
	menu.set_slot_export_dir(default_export_dir)
	full_ok = _check(
		menu.slot_export_path() == default_export_dir.path_join("save_slots.tsv"),
		"full.export_path_injected"
	) and full_ok
	menu.set_slot_export_dir("")
	full_ok = _check(
		menu.slot_export_path() == "user://exports/save_slots.tsv",
		"full.export_path_default"
	) and full_ok
	menu.set_slot_export_dir(default_export_dir)

	full_ok = _check(menu.export_columns() == EN_COLUMNS, "full.en_columns") and full_ok
	var rows: Array = menu.export_rows()
	full_ok = _check(rows.size() == 3 and rows[0].size() == COL_COUNT, "full.row_count") and full_ok
	var escaped_weird := "\"A\tB \"\"q\"\"\nC\""
	var en_expected := "\n".join([
		"# Save slots — 3 slots · 1 readable · 1 corrupt · 1 empty",
		"Slot\tID\tState\tName\tCity\tPopulation\tDay\tAge\tTier\tBuildings\tPlacements\tSize (bytes)\tReadable\tCorrupt\tThumbnail\tMetadata\tPack\tMissing",
		"1\tslot-1\tReadable\tHarbor\tHarbor\t1,234\t12\tIndustrial\t3\t42\t45\t%d\tYes\tNo\tYes\tAvailable\tPack copper:age 0.1.0\t" % save1_size,
		"2\tslot-2\tCorrupt save\t%s\t%s\t—\t—\t—\t—\t—\t—\t%d\tNo\tYes\tNo\tAvailable\t—\tcorrupt save · population unavailable · day unavailable · age unavailable · tier unavailable · buildings unavailable · placements unavailable · pack unavailable" % [escaped_weird, escaped_weird, save2_size],
		"3\tslot-3\tEmpty\t—\t—\t—\t—\t—\t—\t—\t—\t—\tNo\tNo\tNo\tMissing\t—\tslot empty · name unavailable · city unavailable · population unavailable · day unavailable · age unavailable · tier unavailable · buildings unavailable · placements unavailable · save missing · pack unavailable · metadata missing",
	]) + "\n"
	var text_en: String = menu.export_text()
	full_ok = _check(text_en == en_expected, "full.exact_en_tsv") and full_ok
	full_ok = _check(
		text_en.ends_with("\n")
			and not text_en.ends_with("\n\n")
			and not text_en.contains("\r")
			and text_en.count("\n") == en_expected.count("\n"),
		"full.lines_lf"
	) and full_ok
	var row1: Array = rows[0]
	full_ok = _check(
		str(row1[COL_SLOT]) == "1"
			and str(row1[COL_ID]) == "slot-1"
			and str(row1[COL_STATE]) == "Readable"
			and str(row1[COL_NAME]) == "Harbor"
			and str(row1[COL_CITY]) == "Harbor"
			and str(row1[COL_POPULATION]) == "1,234"
			and str(row1[COL_DAY]) == "12"
			and str(row1[COL_AGE]) == "Industrial"
			and str(row1[COL_TIER]) == "3"
			and str(row1[COL_BUILDINGS]) == "42"
			and str(row1[COL_PLACEMENTS]) == "45"
			and str(row1[COL_SIZE]) == str(save1_size)
			and str(row1[COL_READABLE]) == "Yes"
			and str(row1[COL_CORRUPT]) == "No"
			and str(row1[COL_THUMBNAIL]) == "Yes"
			and str(row1[COL_METADATA]) == "Available"
			and str(row1[COL_PACK]) == "Pack copper:age 0.1.0"
			and str(row1[COL_MISSING]).is_empty(),
		"full.row1_values"
	) and full_ok
	var row2: Array = rows[1]
	full_ok = _check(
		str(row2[COL_STATE]) == "Corrupt save"
			and str(row2[COL_NAME]) == weird_name
			and str(row2[COL_CITY]) == weird_name
			and str(row2[COL_POPULATION]) == "—"
			and str(row2[COL_READABLE]) == "No"
			and str(row2[COL_CORRUPT]) == "Yes"
			and str(row2[COL_THUMBNAIL]) == "No"
			and str(row2[COL_METADATA]) == "Available"
			and str(row2[COL_PACK]) == "—"
			and str(row2[COL_MISSING]).contains("corrupt save")
			and str(row2[COL_MISSING]).contains("population unavailable")
			and str(row2[COL_MISSING]).contains("pack unavailable"),
		"full.row2_corrupt"
	) and full_ok
	var row3: Array = rows[2]
	full_ok = _check(
		str(row3[COL_STATE]) == "Empty"
			and str(row3[COL_NAME]) == "—"
			and str(row3[COL_CITY]) == "—"
			and str(row3[COL_POPULATION]) == "—"
			and str(row3[COL_SIZE]) == "—"
			and str(row3[COL_READABLE]) == "No"
			and str(row3[COL_CORRUPT]) == "No"
			and str(row3[COL_THUMBNAIL]) == "No"
			and str(row3[COL_METADATA]) == "Missing"
			and str(row3[COL_PACK]) == "—"
			and str(row3[COL_MISSING]).contains("slot empty")
			and str(row3[COL_MISSING]).contains("save missing")
			and str(row3[COL_MISSING]).contains("pack unavailable")
			and str(row3[COL_MISSING]).contains("metadata missing"),
		"full.row3_empty"
	) and full_ok
	full_ok = _check(
		menu.export_text() == text_en and menu.export_rows() == rows,
		"full.deterministic_repeat"
	) and full_ok

	# --- copy: exact text recorded, headless clipboard honest --------------
	var copy_req: int = menu.copy_requests()
	var copy_result: Dictionary = menu._copy_save_slots()
	copy_ok = _check(menu.copy_requests() == copy_req + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and int(copy_result.get("rows", -1)) == 3
			and str(copy_result.get("text", "")) == text_en
			and not bool(copy_result.get("filtered", true))
			and menu.last_copied_text() == text_en
			and str(menu.last_copy_result().get("text", "")) == text_en,
		"copy.exact"
	) and copy_ok
	copy_ok = _check(
		str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless",
		"copy.headless"
	) and copy_ok
	copy_ok = _check(
		str(menu._slots_status_label.text).length() <= STATUS_LIMIT
			and str(menu._slots_status_label.text) == menu._i18n.t(
				"base.ui.menu.slots.copy_clipboard_unavailable",
				{"rows": menu._i18n.format_int(3)}
			)
			and menu.last_slot_announcement_kind() == "copy"
			and menu.last_slot_announcement() == menu._slots_status_label.text
			and menu._slots_status_label.accessibility_live == 1
			and _a11y_bounded(menu._slots_status_label)
			and not FileAccess.file_exists(default_export_dir.path_join("save_slots.tsv")),
		"copy.status_live_no_write"
	) and copy_ok
	# Injectable clipboard seam covers success and explicit refusal without a
	# display server; the headless path above records text honestly.
	_injected_clipboard_text = ""
	_injected_clipboard_ok = true
	menu.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var injected_ok_copy: Dictionary = menu.copy_save_slots()
	copy_ok = _check(
		bool(injected_ok_copy.get("ok", false))
			and str(injected_ok_copy.get("status", "")) == "copied"
			and bool(injected_ok_copy.get("clipboard", false))
			and bool(injected_ok_copy.get("written", false))
			and _injected_clipboard_text == text_en
			and menu.last_copied_text() == text_en
			and str(menu._slots_status_label.text) == menu._i18n.t(
				"base.ui.menu.slots.copied",
				{"rows": menu._i18n.format_int(3)}
			),
		"copy.injected_success"
	) and copy_ok
	_injected_clipboard_ok = false
	var injected_refused_copy: Dictionary = menu.copy_save_slots()
	copy_ok = _check(
		str(injected_refused_copy.get("status", "")) == "unavailable"
			and str(injected_refused_copy.get("reason", "")) == "refused"
			and not bool(injected_refused_copy.get("written", true))
			and str(injected_refused_copy.get("text", "")) == text_en
			and _injected_clipboard_text == text_en,
		"copy.injected_refusal"
	) and copy_ok
	menu.set_clipboard_writer(Callable())
	_injected_clipboard_ok = true

	# --- export: atomic write, overwrite, directory targets, IO refusals ---
	var target := root.path_join("out").path_join("save_slots.tsv")
	var export_req: int = menu.export_requests()
	var exported: Dictionary = menu._export_save_slots(target)
	export_ok = _check(menu.export_requests() == export_req + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 3
			and int(exported.get("bytes", -1)) == text_en.to_utf8_buffer().size()
			and str(exported.get("path", "")) == ProjectSettings.globalize_path(target)
			and str(exported.get("text", "")) == text_en
			and menu.last_exported_text() == text_en
			and menu.last_export_path() == ProjectSettings.globalize_path(target)
			and str(menu.last_export_result().get("text", "")) == text_en,
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_en
			and not FileAccess.file_exists(target + ".tmp")
			and str(menu._slots_status_label.text) == menu._i18n.t(
				"base.ui.menu.slots.exported",
				{"rows": menu._i18n.format_int(3), "file": "save_slots.tsv"}
			)
			and str(menu._slots_status_label.text).length() <= STATUS_LIMIT
			and menu.last_slot_announcement_kind() == "export"
			and menu.last_slot_announcement() == menu._slots_status_label.text
			and _a11y_bounded(menu._slots_status_label),
		"export.file_status"
	) and export_ok
	_write_text(target, "OLD CONTENT\n")
	var overwritten: Dictionary = menu._export_save_slots(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_en
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target := root.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = menu._export_save_slots(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", "")) == dir_target.path_join("save_slots.tsv")
			and FileAccess.get_file_as_string(dir_target.path_join("save_slots.tsv")) == text_en,
		"export.dir_target"
	) and export_ok
	var slash_result: Dictionary = menu._export_save_slots(dir_target + "/")
	export_ok = _check(
		bool(slash_result.get("ok", false))
			and str(slash_result.get("file", "")) == dir_target.path_join("save_slots.tsv"),
		"export.dir_slash"
	) and export_ok
	var default_result: Dictionary = menu._export_save_slots()
	export_ok = _check(
		bool(default_result.get("ok", false))
			and FileAccess.file_exists(default_export_dir.path_join("save_slots.tsv"))
			and FileAccess.get_file_as_string(
				default_export_dir.path_join("save_slots.tsv")
			) == text_en
			and str(default_result.get("file", ""))
				== default_export_dir.path_join("save_slots.tsv"),
		"export.default_path"
	) and export_ok
	var blocker := root.path_join("blocker")
	_write_text(blocker, "x")
	var fail_target := blocker.path_join("save_slots.tsv")
	var failed: Dictionary = menu._export_save_slots(fail_target)
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and str(menu._slots_status_label.text).begins_with("Export failed:")
			and str(menu._slots_status_label.text).length() <= STATUS_LIMIT
			and not FileAccess.file_exists(fail_target)
			and not FileAccess.file_exists(fail_target + ".tmp")
			and FileAccess.get_file_as_string(target) == text_en,
		"export.failure_cleanup"
	) and export_ok
	var invalid_target := blocker.path_join("nested").path_join("save_slots.tsv")
	var invalid: Dictionary = menu._export_save_slots(invalid_target)
	export_ok = _check(
		str(invalid.get("status", "")) == "failed"
			and str(invalid.get("error", "")) == "mkdir_failed"
			and not FileAccess.file_exists(invalid_target)
			and not FileAccess.file_exists(invalid_target + ".tmp"),
		"export.invalid_dir"
	) and export_ok

	# --- search independence + search-field Ctrl+C isolation ---------------
	menu._on_slot_search_changed("harbor")
	search_ok = _check(
		menu._slot_entries.size() == 1
			and int(menu._slot_entries[0]["slot"]) == 1
			and menu._slot_all_entries.size() == 3,
		"search.filters_rows"
	) and search_ok
	search_ok = _check(
		menu.export_rows() == rows and menu.export_text() == text_en,
		"search.export_full"
	) and search_ok
	var search_copy: Dictionary = menu._copy_save_slots()
	search_ok = _check(
		bool(search_copy.get("ok", false))
			and int(search_copy.get("rows", -1)) == 3
			and str(search_copy.get("text", "")) == text_en
			and not bool(search_copy.get("filtered", true)),
		"search.copy_full"
	) and search_ok
	menu._slots_search.grab_focus()
	await get_tree().process_frame
	var search_req: int = menu.copy_requests()
	menu._on_slot_search_gui_input(_key(KEY_C, true))
	search_ok = _check(
		menu.copy_requests() == search_req + 1
			and menu.last_copied_text() == text_en,
		"search.ctrl_c_copies"
	) and search_ok
	search_ok = _check(
		menu._on_slot_search_gui_input(_key(KEY_C)) == null
			and menu.copy_requests() == search_req + 1,
		"search.typed_c_ignored"
	) and search_ok
	# Esc clears the query first, then a second Esc closes the picker.
	menu._unhandled_input(_key(KEY_ESCAPE))
	escape_ok = _check(
		menu._slots_overlay.visible and menu._slot_search_query.is_empty(),
		"escape.clears_search"
	) and escape_ok
	menu._on_slot_search_changed("")

	# --- sort independence: display order moves, export stays slot order ---
	var info2_path := SaveSlots.info_path(root, 2)
	_write_text(info2_path, JSON.stringify({"population": 9999, "age_days": 1}))
	menu._refresh_slot_rows()
	var rows_before_sort: Array = menu.export_rows()
	var text_before_sort: String = menu.export_text()
	menu._on_slot_sort_selected(1)
	sort_ok = _check(
		menu._slot_sort == "population"
			and menu._slot_order(menu._slot_entries) == [2, 1, 3]
			and menu._slot_order(menu._slot_all_entries) == [2, 1, 3],
		"sort.display_changed"
	) and sort_ok
	sort_ok = _check(
		menu.export_rows() == rows_before_sort
			and menu.export_text() == text_before_sort
			and int((menu.export_rows()[0] as Array)[COL_SLOT]) == 1
			and int((menu.export_rows()[1] as Array)[COL_SLOT]) == 2,
		"sort.export_independent"
	) and sort_ok
	menu._on_slot_sort_selected(0)
	DirAccess.remove_absolute(info2_path)
	menu._refresh_slot_rows()
	sort_ok = _check(
		menu._slot_sort == "name"
			and menu._slot_order(menu._slot_entries) == [1, 2, 3]
			and menu.export_text() == text_en,
		"sort.restored"
	) and sort_ok

	# --- escaping: pure helpers and escaped fixture row --------------------
	escape_ok = _check(
		menu.tsv_escape("plain") == "plain"
			and menu.tsv_escape("Quote \"q\"\ttab\nline")
				== "\"Quote \"\"q\"\"\ttab\nline\""
			and menu.tsv_escape("a\rb") == "\"a\rb\"",
		"escape.fields"
	) and escape_ok
	escape_ok = _check(
		menu.format_tsv(["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z"]])
			== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.table"
	) and escape_ok
	escape_ok = _check(
		text_en.contains("\t%s\t" % escaped_weird)
			and escaped_weird.contains("\"\"")
			and escaped_weird.contains("\t")
			and escaped_weird.contains("\n"),
		"escape.fixture_roundtrip"
	) and escape_ok

	# --- absent / wrong-type / negative fields never fabricate zero --------
	var absent_states := [
		{
			"slot": 2, "present": true, "corrupt": false, "readable": true,
			"name": 123, "city": "   ", "population": -5, "age_days": "old",
			"city_age": "lava", "city_tier": 1.5,
			"completed_buildings": -1, "placement_count": true,
			"size": -1, "path": "",
		},
		{"slot": 1},
		{"name": "No Slot"},
		{
			"slot": 3, "present": true, "corrupt": false, "readable": true,
			"name": "Zero", "city": "Zero", "population": 0, "age_days": 0,
			"city_age": "wood", "city_tier": 1, "completed_buildings": 0,
			"placement_count": 0, "size": 0, "path": "",
			"content_pack_id": "copper:age",
			"content_pack_version": "0.1.0",
		},
	]
	menu.set_slot_export_model_override({"states": absent_states})
	var absent_rows: Array = menu.export_rows()
	absent_ok = _check(
		absent_rows.size() == 4
			and str((absent_rows[0] as Array)[COL_SLOT]) == "1"
			and str((absent_rows[1] as Array)[COL_SLOT]) == "2"
			and str((absent_rows[2] as Array)[COL_SLOT]) == "3"
			and str((absent_rows[3] as Array)[COL_SLOT]) == "—"
			and str((absent_rows[3] as Array)[COL_ID]) == "—",
		"absent.sorted_and_slot_dash"
	) and absent_ok
	if absent_rows.size() == 4:
		var missing_row: Array = absent_rows[0]
		absent_ok = _check(
			str(missing_row[COL_STATE]) == "—"
				and str(missing_row[COL_NAME]) == "—"
				and str(missing_row[COL_CITY]) == "—"
				and str(missing_row[COL_POPULATION]) == "—"
				and str(missing_row[COL_DAY]) == "—"
				and str(missing_row[COL_AGE]) == "—"
				and str(missing_row[COL_TIER]) == "—"
				and str(missing_row[COL_BUILDINGS]) == "—"
				and str(missing_row[COL_PLACEMENTS]) == "—"
				and str(missing_row[COL_SIZE]) == "—"
				and str(missing_row[COL_READABLE]) == "—"
				and str(missing_row[COL_CORRUPT]) == "—"
				and str(missing_row[COL_THUMBNAIL]) == "No"
				and str(missing_row[COL_METADATA]) == "Missing"
				and str(missing_row[COL_PACK]) == "—"
				and str(missing_row[COL_MISSING]).contains("present state unavailable")
				and str(missing_row[COL_MISSING]).contains("corrupt state unavailable")
				and str(missing_row[COL_MISSING]).contains("readable state unavailable")
				and str(missing_row[COL_MISSING]).contains("name unavailable")
				and str(missing_row[COL_MISSING]).contains("population unavailable")
				and str(missing_row[COL_MISSING]).contains("size unavailable")
				and str(missing_row[COL_MISSING]).contains("pack unavailable")
				and str(missing_row[COL_MISSING]).contains("metadata missing"),
			"absent.all_dash_reasons"
		) and absent_ok
		var bad_row: Array = absent_rows[1]
		absent_ok = _check(
			str(bad_row[COL_STATE]) == "Readable"
				and str(bad_row[COL_NAME]) == "—"
				and str(bad_row[COL_CITY]) == "—"
				and str(bad_row[COL_POPULATION]) == "—"
				and str(bad_row[COL_DAY]) == "—"
				and str(bad_row[COL_AGE]) == "—"
				and str(bad_row[COL_TIER]) == "—"
				and str(bad_row[COL_BUILDINGS]) == "—"
				and str(bad_row[COL_PLACEMENTS]) == "—"
				and str(bad_row[COL_SIZE]) == "—"
				and str(bad_row[COL_READABLE]) == "Yes"
				and str(bad_row[COL_CORRUPT]) == "No"
				and str(bad_row[COL_THUMBNAIL]) == "No"
				and str(bad_row[COL_METADATA]) == "Missing"
				and str(bad_row[COL_PACK]) == "—"
				and str(bad_row[COL_MISSING]).contains("population unavailable")
				and str(bad_row[COL_MISSING]).contains("age unavailable")
				and str(bad_row[COL_MISSING]).contains("tier unavailable")
				and str(bad_row[COL_MISSING]).contains("placements unavailable")
				and str(bad_row[COL_MISSING]).contains("size unavailable")
				and str(bad_row[COL_MISSING]).contains("pack unavailable")
				and not str(bad_row).contains("\t0\t"),
			"absent.wrong_type_negative"
		) and absent_ok
		var zero_row: Array = absent_rows[2]
		absent_ok = _check(
			str(zero_row[COL_NAME]) == "Zero"
				and str(zero_row[COL_CITY]) == "Zero"
				and str(zero_row[COL_POPULATION]) == "0"
				and str(zero_row[COL_DAY]) == "0"
				and str(zero_row[COL_AGE]) == "Wood"
				and str(zero_row[COL_TIER]) == "1"
				and str(zero_row[COL_BUILDINGS]) == "0"
				and str(zero_row[COL_PLACEMENTS]) == "0"
				and str(zero_row[COL_SIZE]) == "0"
				and str(zero_row[COL_READABLE]) == "Yes"
				and str(zero_row[COL_CORRUPT]) == "No"
				and str(zero_row[COL_THUMBNAIL]) == "No"
				and str(zero_row[COL_METADATA]) == "Available"
				and str(zero_row[COL_PACK]) == "Pack copper:age 0.1.0"
				and str(zero_row[COL_MISSING]).is_empty(),
			"absent.genuine_zero_kept"
		) and absent_ok
		var slotless_row: Array = absent_rows[3]
		absent_ok = _check(
			str(slotless_row[COL_SLOT]) == "—"
				and str(slotless_row[COL_ID]) == "—"
				and str(slotless_row[COL_MISSING]).contains("slot unavailable")
				and str(slotless_row[COL_NAME]) == "No Slot",
			"absent.slotless_reason"
		) and absent_ok
	menu.set_slot_export_model_override(null)
	absent_ok = _check(
		menu.export_rows() == rows and menu.export_text() == text_en,
		"absent.restored"
	) and absent_ok

	# --- empty / unavailable / hidden / closed refusals --------------------
	menu._close_slot_picker()
	await get_tree().process_frame
	var closed_copy: Dictionary = menu._copy_save_slots()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty(),
		"empty.closed_copy"
	) and empty_ok
	var closed_export: Dictionary = menu._export_save_slots(
		root.path_join("closed.tsv"))
	empty_ok = _check(
		str(closed_export.get("status", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and not FileAccess.file_exists(root.path_join("closed.tsv")),
		"empty.closed_export"
	) and empty_ok
	menu._open_slot_picker()
	await get_tree().process_frame

	menu.set_slot_export_model_override({"unavailable": "slots_unavailable"})
	var unavailable_copy: Dictionary = menu._copy_save_slots()
	empty_ok = _check(
		str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "slots_unavailable"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and menu.export_rows().is_empty()
			and menu.export_text().is_empty(),
		"empty.unavailable_copy"
	) and empty_ok
	var unavailable_export: Dictionary = menu._export_save_slots(
		root.path_join("unavailable.tsv"))
	empty_ok = _check(
		str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "slots_unavailable"
			and not FileAccess.file_exists(root.path_join("unavailable.tsv")),
		"empty.unavailable_export"
	) and empty_ok
	menu.set_slot_export_model_override({"states": []})
	var empty_copy: Dictionary = menu._copy_save_slots()
	var empty_export: Dictionary = menu._export_save_slots(
		root.path_join("empty.tsv"))
	empty_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and not FileAccess.file_exists(root.path_join("empty.tsv")),
		"empty.model_empty"
	) and empty_ok
	menu.set_slot_export_model_override(null)
	menu.visible = false
	var hidden_copy: Dictionary = menu._copy_save_slots()
	var hidden_export: Dictionary = menu._export_save_slots(
		root.path_join("hidden.tsv"))
	empty_ok = _check(
		str(hidden_copy.get("status", "")) == "hidden"
			and str(hidden_copy.get("text", "x")).is_empty()
			and str(hidden_export.get("status", "")) == "hidden"
			and not FileAccess.file_exists(root.path_join("hidden.tsv")),
		"empty.hidden_refusal"
	) and empty_ok
	menu.visible = true
	await get_tree().process_frame

	# --- bounds: injectable and default 1,024-row / 1 MiB caps -------------
	menu.set_slot_export_bounds(2, 0)
	var row_bounded: Dictionary = menu._export_save_slots(target)
	bounds_ok = _check(
		str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and int(row_bounded.get("rows", -1)) == 3
			and not bool(row_bounded.get("written", true))
			and str(menu._slots_status_label.text)
				== menu._i18n.t("base.ui.menu.slots.export_too_large")
			and FileAccess.get_file_as_string(target) == text_en,
		"bounds.rows_hook"
	) and bounds_ok
	menu.set_slot_export_bounds(0, 20)
	var byte_bounded: Dictionary = menu._export_save_slots(target)
	bounds_ok = _check(
		str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(target) == text_en,
		"bounds.bytes_hook"
	) and bounds_ok
	menu.set_slot_export_bounds(0, 0)
	bounds_ok = _check(
		menu.slot_export_limits() == {"rows": 1024, "bytes": 1048576}
			and menu.export_within_bounds(),
		"bounds.restore"
	) and bounds_ok
	var many_states: Array = []
	for index in 1025:
		many_states.append({
			"slot": index + 1,
			"present": false,
			"corrupt": false,
			"readable": false,
		})
	menu.set_slot_export_model_override({"states": many_states})
	var many_export: Dictionary = menu._export_save_slots(
		root.path_join("many.tsv"))
	bounds_ok = _check(
		str(many_export.get("status", "")) == "too_large"
			and int(many_export.get("rows", -1)) == 1025
			and not FileAccess.file_exists(root.path_join("many.tsv")),
		"bounds.default_1024_rows"
	) and bounds_ok
	menu.set_slot_export_model_override({"states": [{
		"slot": 1, "present": true, "corrupt": false, "readable": true,
		"name": "x".repeat(1100000), "city": "Big", "size": 1, "path": "",
	}]})
	var huge_export: Dictionary = menu._export_save_slots(
		root.path_join("huge.tsv"))
	bounds_ok = _check(
		str(huge_export.get("status", "")) == "too_large"
			and not FileAccess.file_exists(root.path_join("huge.tsv")),
		"bounds.default_1mib"
	) and bounds_ok
	menu.set_slot_export_model_override(null)

	# --- focus / click / Ctrl+C / preserved existing ring ------------------
	focus_ok = _check(
		_a11y_bounded(menu._slots_copy)
			and _a11y_bounded(menu._slots_export)
			and str(menu._slots_copy.accessibility_name)
				== menu._i18n.t("base.ui.menu.slots.a11y.copy")
			and str(menu._slots_export.accessibility_name)
				== menu._i18n.t("base.ui.menu.slots.a11y.export")
			and str(menu._slots_copy.text) == "Copy"
			and str(menu._slots_export.text) == "Export TSV",
		"focus.a11y_snapshot"
	) and focus_ok
	menu._slots_copy.grab_focus()
	await get_tree().process_frame
	focus_ok = _check(
		get_viewport().gui_get_focus_owner() == menu._slots_copy
			and menu._ring_target == menu._slots_copy,
		"focus.copy"
	) and focus_ok
	menu._slots_export.grab_focus()
	await get_tree().process_frame
	focus_ok = _check(
		get_viewport().gui_get_focus_owner() == menu._slots_export
			and menu._ring_target == menu._slots_export,
		"focus.export"
	) and focus_ok
	var click_copy_req: int = menu.copy_requests()
	menu._slots_copy.pressed.emit()
	focus_ok = _check(
		menu.copy_requests() == click_copy_req + 1
			and menu.last_copied_text() == text_en,
		"focus.click_copy"
	) and focus_ok
	var click_export_req: int = menu.export_requests()
	menu._slots_export.pressed.emit()
	focus_ok = _check(
		menu.export_requests() == click_export_req + 1
			and FileAccess.get_file_as_string(
				default_export_dir.path_join("save_slots.tsv")
			) == text_en,
		"focus.click_export"
	) and focus_ok
	var ctrl_req: int = menu.copy_requests()
	menu._unhandled_input(_key(KEY_C, true))
	focus_ok = _check(
		menu.copy_requests() == ctrl_req + 1
			and menu.last_copied_text() == text_en,
		"focus.ctrl_c_copy"
	) and focus_ok
	var first_row: Button = menu._slot_buttons[int(menu._slot_all_entries[0]["slot"])]
	focus_ok = _check(
		menu._slots_search.focus_neighbor_top == menu._slots_cancel.get_path()
			and menu._slots_cancel.focus_neighbor_bottom == menu._slots_search.get_path()
			and menu._slots_sort.focus_neighbor_top == menu._slots_search.get_path()
			and menu._slots_sort.focus_neighbor_bottom == first_row.get_path()
			and first_row.focus_neighbor_top == menu._slots_sort.get_path(),
		"focus.existing_ring_preserved"
	) and focus_ok

	pad_ok = _check(
		menu._slots_repair.focus_neighbor_right == menu._slots_copy.get_path()
			and menu._slots_copy.focus_neighbor_left == menu._slots_repair.get_path()
			and menu._slots_copy.focus_neighbor_right == menu._slots_export.get_path()
			and menu._slots_export.focus_neighbor_left == menu._slots_copy.get_path()
			and menu._slots_export.focus_neighbor_right == menu._slots_cancel.get_path()
			and menu._slots_cancel.focus_neighbor_left == menu._slots_export.get_path()
			and not menu._slots_copy.focus_neighbor_top.is_empty()
			and not menu._slots_copy.focus_neighbor_bottom.is_empty()
			and not menu._slots_export.focus_neighbor_top.is_empty()
			and not menu._slots_export.focus_neighbor_bottom.is_empty(),
		"pad.footer_ring"
	) and pad_ok

	# --- EN/DE exact output, status, labels, a11y, keys ---------------------
	var en_copy_status := str(menu._slots_status_label.text)
	menu._i18n.set_locale("de")
	menu._refresh_slots_locale()
	await get_tree().process_frame
	var de_columns: Array = menu.export_columns()
	var de_expected := "\n".join([
		"# Spielstände — 3 Slots · 1 lesbar · 1 beschädigt · 1 leer",
		"Slot\tID\tStatus\tName\tStadt\tBevölkerung\tTag\tZeitalter\tStufe\tGebäude\tPlatzierungen\tGröße (Bytes)\tLesbar\tBeschädigt\tVorschaubild\tMetadaten\tPaket\tFehlend",
		"1\tslot-1\tLesbar\tHarbor\tHarbor\t1.234\t12\tIndustrie\t3\t42\t45\t%d\tJa\tNein\tJa\tVerfügbar\tPaket copper:age 0.1.0\t" % save1_size,
		"2\tslot-2\tBeschädigter Spielstand\t%s\t%s\t—\t—\t—\t—\t—\t—\t%d\tNein\tJa\tNein\tVerfügbar\t—\tbeschädigter Spielstand · Bevölkerung nicht verfügbar · Tag nicht verfügbar · Zeitalter nicht verfügbar · Stufe nicht verfügbar · Gebäude nicht verfügbar · Platzierungen nicht verfügbar · Paket nicht verfügbar" % [escaped_weird, escaped_weird, save2_size],
		"3\tslot-3\tLeer\t—\t—\t—\t—\t—\t—\t—\t—\t—\tNein\tNein\tNein\tFehlend\t—\tSlot leer · Name nicht verfügbar · Stadt nicht verfügbar · Bevölkerung nicht verfügbar · Tag nicht verfügbar · Zeitalter nicht verfügbar · Stufe nicht verfügbar · Gebäude nicht verfügbar · Platzierungen nicht verfügbar · Spielstand fehlt · Paket nicht verfügbar · Metadaten fehlen",
	]) + "\n"
	var text_de: String = menu.export_text()
	i18n_ok = _check(
		str(menu._slots_copy.text) == "Kopieren"
			and str(menu._slots_export.text) == "TSV exportieren"
			and de_columns == DE_COLUMNS
			and de_columns != EN_COLUMNS
			and text_de == de_expected
			and text_de.contains("Spielstände — 3 Slots · 1 lesbar · 1 beschädigt · 1 leer")
			and text_de.contains("Bevölkerung nicht verfügbar")
			and not text_de.contains("!base."),
		"i18n.de_exact_tsv"
	) and i18n_ok
	menu._copy_save_slots()
	var de_copy_status := str(menu._slots_status_label.text)
	menu._export_save_slots(target)
	var de_export_status := str(menu._slots_status_label.text)
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Spielstände")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_copy_status
			and not de_export_status.contains("!base.")
			and de_copy_status.length() <= STATUS_LIMIT
			and de_export_status.length() <= STATUS_LIMIT,
		"i18n.de_status"
	) and i18n_ok
	i18n_ok = _check(
		_a11y_bounded(menu._slots_copy)
			and _a11y_bounded(menu._slots_export)
			and str(menu._slots_copy.accessibility_name) != "Copy"
			and str(menu._slots_export.accessibility_name) != "Export TSV"
			and _a11y_bounded(menu._slots_status_label),
		"i18n.de_a11y"
	) and i18n_ok
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in EXPORT_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!")
				and _placeholders(raw_en) == _placeholders(raw_de),
			"i18n.key_%s" % key
		) and i18n_ok
	for key in [
		"base.ui.menu.slots.copy_button",
		"base.ui.menu.slots.export_button",
		"base.ui.menu.slots.export.summary",
		"base.ui.menu.slots.export.column.city",
		"base.ui.menu.slots.export.column.pack",
		"base.ui.menu.slots.pack_badge",
		"base.ui.menu.slots.export.missing.pack",
		"base.ui.menu.slots.copy_clipboard_unavailable",
		"base.ui.menu.slots.exported",
	]:
		i18n_ok = _check(
			str(en_table.raw(key, "en")) != str(de_table.raw(key, "de")),
			"i18n.differs_%s" % key
		) and i18n_ok

	# Pseudo-expanded labels/status/a11y/export stay bounded.
	menu._i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.menu.slots."):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	menu._i18n.set_override_table(pseudo_table)
	menu._refresh_slots_locale()
	await get_tree().process_frame
	menu._copy_save_slots()
	var pseudo_status := str(menu._slots_status_label.text)
	var pseudo_text: String = menu.export_text()
	i18n_ok = _check(
		str(menu._slots_copy.text).contains("«")
			and str(menu._slots_export.text).contains("«")
			and not str(menu._slots_copy.text).contains("!base.")
			and not str(menu._slots_export.text).contains("!base."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		_a11y_bounded(menu._slots_copy)
			and _a11y_bounded(menu._slots_export)
			and pseudo_status.length() <= STATUS_LIMIT
			and menu.last_slot_announcement().length() <= STATUS_LIMIT
			and _a11y_bounded(menu._slots_status_label)
			and not pseudo_status.contains("!base.")
			and not pseudo_text.contains("!base.")
			and pseudo_text.contains("«"),
		"i18n.pseudo_bounds"
	) and i18n_ok
	menu._export_save_slots(target)
	i18n_ok = _check(
		FileAccess.get_file_as_string(target) == pseudo_text
			and menu.last_copied_text() == pseudo_text,
		"i18n.pseudo_export"
	) and i18n_ok
	menu._i18n.set_override_table({})
	menu._i18n.set_locale("en")
	menu._refresh_slots_locale()
	await get_tree().process_frame

	# --- closed picker refuses and hides the actions ------------------------
	menu._close_slot_picker()
	await get_tree().process_frame
	empty_ok = _check(
		not menu._slots_overlay.visible
			and not menu._slots_copy.is_visible_in_tree()
			and not menu._slots_export.is_visible_in_tree(),
		"empty.closed_hidden_buttons"
	) and empty_ok
	var final_closed: Dictionary = menu._export_save_slots(
		root.path_join("final_closed.tsv"))
	empty_ok = _check(
		str(final_closed.get("status", "")) == "closed"
			and not FileAccess.file_exists(root.path_join("final_closed.tsv")),
		"empty.closed_after_close"
	) and empty_ok

	# --- readonly: every save/sidecar/thumbnail byte and file listing -------
	var snapshot_after := _slot_snapshot(root)
	var listing_after := _slots_dir_listing(root)
	readonly_ok = _check(
		snapshot_after == snapshot_before
			and listing_after == listing_before
			and not FileAccess.file_exists(SaveSlots.slot_path(root, 3)),
		"readonly.files_unchanged"
	) and readonly_ok

	menu.queue_free()
	await get_tree().process_frame
	_remove_tree(root)

	_report({
		"copy": copy_ok, "export": export_ok, "full": full_ok,
		"search": search_ok, "sort": sort_ok, "escape": escape_ok,
		"absent": absent_ok, "empty": empty_ok, "bounds": bounds_ok,
		"focus": focus_ok, "pad": pad_ok, "i18n": i18n_ok,
		"readonly": readonly_ok,
	})


func _report(flags: Dictionary) -> void:
	if _failures.is_empty():
		var all_ok := true
		for key in flags.keys():
			if not bool(flags[key]):
				all_ok = false
		if all_ok:
			print(
				"SAVE_SLOTS_EXPORT status=ok checks=%d copy=1 export=1 full=1 search=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
				% _checks
			)
			get_tree().quit(0)
			return
		_failures.append("flag_false")
	for failure in _failures:
		printerr("SAVE_SLOTS_EXPORT_FAIL %s" % failure)
	print("SAVE_SLOTS_EXPORT status=failed checks=%d" % _checks)
	get_tree().quit(1)
