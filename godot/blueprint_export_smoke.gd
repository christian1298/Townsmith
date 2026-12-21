extends Control

## Headless contract for the standalone read-only blueprint browser's
## **Export TSV** action.
##
## Drives a real `blueprint_browser.gd` instance (`test_mode`) over a temp
## content-addressed library with a clean thumbnail package, a clean package
## without a thumbnail, and a package declaring present/missing dependencies.
## Covers:
##   - focusable Export TSV beside Copy hash / Copy details, visible/enabled
##     only while the catalog models packages, hidden/disabled with refusal on
##     empty, error, relative, and unloaded roots;
##   - full-catalog TSV independent of filter, sort, gallery/list, selection,
##     visible row cap, and payload order; deterministic ascending hash order;
##     exact EN and DE text with localized summary/columns/markers/reasons;
##   - standard TSV quoting for tabs/newlines/carriage returns/quotes, LF only,
##     trailing newline, explicit `—` plus localized Missing reasons for
##     absent/invalid/wrong-type/non-finite fields, never fabricated rows/zeros;
##   - atomic `.tmp` sibling + rename under an injected dir, deterministic
##     overwrite, directory targets, write/mkdir failures without touching the
##     final file, 1,024-row / 1 MiB caps and refusal before any write;
##   - click, focused Enter/Space/A, preserved Y/Ctrl+C hash and
##     Ctrl+Shift+C details shortcuts, list Enter read-only, filter focus text
##     ownership, D-pad ring including RTL mirroring;
##   - EN/DE key parity, pseudo-expanded a11y/status bounds, RTL mirroring, and
##     unchanged library/thumbnail files and checksums.
##
## Success marker:
##   BLUEPRINT_EXPORT status=ok checks=<n> export=1 full=1 filter=1 sort=1
##     gallery=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1
##     readonly=1

const BlueprintBrowser = preload("res://blueprint_browser.gd")
const MpPlacementUi = preload("res://mp_placement_ui.gd")
const WorldI18n = preload("res://world_i18n.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const EXPORT_DIR := "user://blueprint_export_smoke_exports"
const FAIL_DIR := "user://blueprint_export_smoke_fail"
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EN_COLUMNS := [
	"Hash", "Short hash", "Name", "Id", "Bytes", "Footprint", "Bounds",
	"Dependencies", "Activation ready", "Activation blockers",
	"Definitions added", "Preview", "Modified", "Missing",
]
const DE_COLUMNS := [
	"Hash", "Kurz-Hash", "Name", "Kennung", "Bytes", "Grundfläche",
	"Ausdehnung", "Abhängigkeiten", "Aktivierung bereit",
	"Aktivierungsblocker", "Hinzugefügte Definitionen", "Vorschau", "Geändert",
	"Fehlend",
]

var _checks := 0
var _failures: PackedStringArray = []
var _browser


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var base := OS.get_user_data_dir().path_join("blueprint_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var library_root := base.path_join("library")
	var empty_root := base.path_join("empty")
	var missing_root := base.path_join("missing")
	DirAccess.make_dir_recursive_absolute(library_root)
	DirAccess.make_dir_recursive_absolute(empty_root)
	_remove_tree(EXPORT_DIR)
	_remove_tree(FAIL_DIR)

	# --- unloaded/closed browser refuses without a write --------------------
	var bare = BlueprintBrowser.new()
	bare.test_mode = true
	bare.name = "BareBrowser"
	add_child(bare)
	await get_tree().process_frame
	bare.set_export_dir(EXPORT_DIR)
	var bare_abs := ProjectSettings.globalize_path(bare.export_path())
	_check(
		bare.export_filename() == "blueprint_browser.tsv"
			and bare.export_path() == EXPORT_DIR.path_join("blueprint_browser.tsv")
			and bare_abs.is_absolute_path(),
		"ui.export_path"
	)
	_check(
		bare.export_limits().get("rows", -1) == 1024
			and bare.export_limits().get("bytes", -1) == 1048576,
		"ui.export_defaults"
	)
	_check(
		bare._export_button != null
			and not bare._export_button.visible
			and bare._export_button.disabled
			and bare._export_button.focus_mode == Control.FOCUS_NONE
			and bare._export_button.text == "Export TSV",
		"empty_closed.hidden_disabled"
	)
	_check(
		bare._export_button.get_parent().get_class() == "HBoxContainer"
			and bare._export_button.get_parent() == bare._copy_button.get_parent()
			and bare._export_button.get_parent() == bare._copy_details_button.get_parent(),
		"empty_closed.action_row"
	)
	var closed_result: Dictionary = bare.export_library()
	_check(
		not bool(closed_result.get("ok", true))
			and str(closed_result.get("status", "")) == "unavailable"
			and str(closed_result.get("error", "")) == "closed"
			and str(closed_result.get("path", "x")).is_empty()
			and not bool(closed_result.get("written", true))
			and str(closed_result.get("text", "x")).is_empty()
			and not FileAccess.file_exists(bare_abs),
		"empty_closed.refusal"
	)
	_check(
		bare._message_label.text == "Library unavailable; nothing to export."
			and bare._message_label.accessibility_live == bare.A11Y_LIVE_POLITE
			and bare._message_label.text.length() <= A11Y_STATUS_LIMIT,
		"empty_closed.status"
	)
	bare.queue_free()
	await get_tree().process_frame

	# --- fixture library -----------------------------------------------------
	_browser = BlueprintBrowser.new()
	_browser.test_mode = true
	_browser.name = "BlueprintBrowser"
	add_child(_browser)
	await get_tree().process_frame
	_browser.set_export_dir(EXPORT_DIR)

	var core = _browser._core
	_check(core != null and core.create_editor_volume(5, 3, 5), "fixture.volume")
	var alpha_path := base.path_join("alpha.tsbp")
	var beta_path := base.path_join("beta.tsbp")
	var deps_path := base.path_join("deps.tsbp")
	_check(_save_package(core, alpha_path, "local:exp_alpha", "Export Alpha", 9, 2, 1), "fixture.alpha_save")
	_check(_save_package(core, beta_path, "local:exp_beta", "Export Beta", 12, 3, 2), "fixture.beta_save")
	var alpha_insert: Dictionary = core.blueprint_library_insert(library_root, alpha_path)
	var beta_insert: Dictionary = core.blueprint_library_insert(library_root, beta_path)
	_check(bool(alpha_insert.get("ok", false)), "fixture.alpha_insert")
	_check(bool(beta_insert.get("ok", false)), "fixture.beta_insert")
	var mods := PackedStringArray(["local:exp_alpha", "mymod", "zzz_missing"])
	_check(
		_save_package(core, deps_path, "local:exp_deps", "Export Deps", 15, 4, 3),
		"fixture.deps_save"
	)
	var save_deps: Dictionary = core.editor_save_blueprint_with_dependencies(
		deps_path, "local:exp_deps", "Export Deps", mods, PackedStringArray()
	)
	_check(bool(save_deps.get("ok", false)), "fixture.deps_resave")
	var deps_insert: Dictionary = core.blueprint_library_insert_with_dependencies(
		library_root, deps_path, mods
	)
	_check(bool(deps_insert.get("ok", false)), "fixture.deps_insert")

	_browser._root_edit.text = library_root
	_browser._refresh()
	var alpha_hash := ""
	var beta_hash := ""
	var deps_hash := ""
	for entry in _browser._entries:
		match str(entry.get("name", "")):
			"Export Alpha":
				alpha_hash = str(entry.get("hash", ""))
			"Export Beta":
				beta_hash = str(entry.get("hash", ""))
			"Export Deps":
				deps_hash = str(entry.get("hash", ""))
	_check(
		not alpha_hash.is_empty() and not beta_hash.is_empty() and not deps_hash.is_empty(),
		"fixture.hashes"
	)
	_check(
		_browser._entries.size() == 3,
		"fixture.entries"
	)

	# One fixture thumbnail for alpha only; beta/deps exercise the explicit
	# no-preview state.
	var thumb_dir := base.path_join("thumbnails")
	DirAccess.make_dir_recursive_absolute(thumb_dir)
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.8, 0.35, 0.2))
	var alpha_thumb := thumb_dir.path_join(
		alpha_hash.trim_prefix(MpPlacementUi.BLUEPRINT_HASH_PREFIX) + ".png"
	)
	_check(image.save_png(alpha_thumb) == OK, "fixture.thumbnail")
	_browser._refresh()
	var fixed_mtime := {
		alpha_hash: 1767225600,
		beta_hash: 1767229200,
		deps_hash: 1767232800,
	}
	for hash in fixed_mtime:
		_browser._mtime_by_hash[hash] = int(fixed_mtime[hash])
	_browser._select_hash(alpha_hash)
	await get_tree().process_frame
	var entries_real: Array = _browser._entries.duplicate(true)
	var tree_before := _tree_state(base)
	var summary_before: Dictionary = core.blueprint_library_summary(library_root)

	# --- UI + exact full-catalog EN TSV -------------------------------------
	_check(
		_browser._export_button.visible
			and not _browser._export_button.disabled
			and _browser._export_button.focus_mode == Control.FOCUS_ALL
			and _browser._export_button.text == "Export TSV",
		"ui.export_visible_enabled"
	)
	_check(
		_browser._export_button.get_parent() == _browser._copy_button.get_parent()
			and _browser._export_button.get_parent() == _browser._copy_details_button.get_parent(),
		"ui.export_action_row"
	)
	var expected_en := _expected_tsv(
		"en", str(_browser._checksum), entries_real, fixed_mtime, alpha_hash
	)
	var base_text: String = _browser.export_text()
	var base_rows: Array = _browser.export_rows()
	_check(base_rows.size() == 3, "full.rows")
	_check(_browser.export_text() == expected_en, "full.exact_en")
	_check(
		expected_en.begins_with("# Blueprint library — 3 blueprints · ")
			and expected_en.contains("checksum " + str(_browser._checksum))
			and expected_en.contains("# Full catalog export: 3 rows · independent of filter, sort, gallery, and selection"),
		"full.summary_en"
	)
	_check(
		expected_en.split("\n")[2] == "\t".join(EN_COLUMNS),
		"full.columns_en"
	)
	_check(
		expected_en.ends_with("\n")
			and not expected_en.contains("\r")
			and not expected_en.contains("\n\n"),
		"full.line_endings"
	)
	_check(
		not expected_en.contains(base)
			and not expected_en.contains("res://")
			and not expected_en.contains("user://"),
		"full.no_paths"
	)
	var export_hashes: Array = []
	for row in base_rows:
		export_hashes.append(str((row as Array)[0]))
	var sorted_hashes: Array = [alpha_hash, beta_hash, deps_hash]
	sorted_hashes.sort()
	_check(export_hashes == sorted_hashes, "full.order_hash")
	_check(
		expected_en.contains("local:exp_alpha · present")
			and expected_en.contains("mymod · missing")
			and expected_en.contains("zzz_missing · missing")
			and expected_en.contains("mymod · deps.missing; zzz_missing · deps.missing")
			and expected_en.contains("blueprint: local:exp_deps"),
		"full.deps_blockers_adds"
	)
	_check(
		expected_en.contains("Thumbnail loaded.")
			and expected_en.contains("No preview available.")
			and expected_en.contains("Ready")
			and expected_en.contains("Blocked"),
		"full.preview_ready"
	)
	# Every data row has the same column count.
	var table_lines: PackedStringArray = expected_en.split("\n")
	var shape_ok := table_lines.size() == 7
	if shape_ok:
		for index in range(2, 6):
			if table_lines[index].split("\t").size() != EN_COLUMNS.size():
				shape_ok = false
	_check(shape_ok, "full.column_shape")

	# --- filter / sort / gallery / selection / cap / payload order ----------
	_browser._set_filter("alpha")
	_check(_browser._visible_entries().size() == 1, "filter.visible")
	_check(_browser.export_text() == base_text and _browser.export_rows() == base_rows, "filter.independent")
	_check(_browser._export_button.visible and not _browser._export_button.disabled, "filter.export_visible")
	_browser._set_filter("no-such-package")
	_check(_browser._visible_entries().is_empty() and _browser._list.item_count == 0, "filter.zero_visible")
	_check(_browser.export_text() == base_text and _browser.export_rows().size() == 3, "filter.zero_independent")
	_check(_browser._export_button.visible and not _browser._export_button.disabled, "filter.zero_export_visible")
	_browser._set_filter("")
	for index in range(1, 5):
		_browser._on_sort_selected(index)
		_check(
			_browser.export_text() == base_text and _browser.export_rows() == base_rows,
			"sort.independent_%d" % index
		)
	_browser._on_sort_selected(0)
	_check(_browser._sort_mode == "hash", "sort.restore")
	_browser._focus_list()
	_check(_browser._handle_key_event(_key(KEY_G)), "gallery.key")
	_check(
		_browser._view_mode == _browser.VIEW_GALLERY
			and not _browser._list.visible
			and _browser._gallery_scroll.visible
			and _browser._gallery_cards.size() == 3,
		"gallery.mode"
	)
	_check(_browser.export_text() == base_text and _browser.export_rows() == base_rows, "gallery.independent")
	_browser._select_hash(beta_hash)
	_check(_browser.export_text() == base_text, "selection.independent_beta")
	_browser._select_hash(deps_hash)
	_check(_browser.export_text() == base_text, "selection.independent_deps")
	_browser._handle_key_event(_key(KEY_G))
	_check(_browser._view_mode == _browser.VIEW_LIST and _browser._list.visible, "gallery.restore")
	_browser._entries.reverse()
	_check(_browser.export_text() == base_text and _browser.export_rows()[0] == base_rows[0], "full.payload_order_independent")
	_browser._entries = entries_real.duplicate(true)
	_check(_browser.export_text() == base_text, "full.entries_restore")

	# --- TSV escaping --------------------------------------------------------
	_check(
		_browser.tsv_escape("Quote \"q\"\ttab\nline\rret")
			== "\"Quote \"\"q\"\"\ttab\nline\rret\"",
		"escape.field"
	)
	_check(_browser.tsv_escape("plain") == "plain", "escape.plain")
	_check(
		_browser.format_tsv(
			["A", "B"],
			[["x\ty", "he said \"hi\""], ["l1\nl2", "z"]]
		) == "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.table"
	)
	var esc_hash := "blake3:" + "a".repeat(64)
	var esc_entry := {
		"hash": esc_hash,
		"name": "Tab\tName\nLine \"Q\"\rEnd",
		"id": "id\t\"x\"",
		"bytes": 12,
		"footprint_m": [1.5, 2.0],
		"bounds_m": [1.0, 2.0, 3.0],
		"dependencies": [],
		"preview_would_load": true,
		"preview_blockers": [],
		"preview_adds": [{"kind": "blueprint", "id": "local:esc"}],
	}
	_browser._entries.append(esc_entry)
	_browser._mtime_by_hash[esc_hash] = 1767236400
	var escaped_text: String = _browser.export_text()
	_check(
		escaped_text.contains("\"Tab\tName\nLine \"\"Q\"\"\rEnd\"")
			and escaped_text.contains("\"id\t\"\"x\"\"\"")
			and escaped_text.ends_with("\n"),
		"escape.export_row"
	)
	_browser._entries = entries_real.duplicate(true)
	_browser._mtime_by_hash.erase(esc_hash)

	# --- absent / invalid / wrong-type / non-finite fields ------------------
	var absent_hash := "blake3:" + "1".repeat(64)
	_browser._entries.append({"hash": absent_hash})
	var wrong_hash := "blake3:" + "2".repeat(64)
	_browser._entries.append({
		"hash": wrong_hash,
		"name": 42,
		"id": "   ",
		"bytes": INF,
		"footprint_m": [1.0, INF],
		"bounds_m": [1.0, -2.0, 3.0],
		"dependencies": [{"id": "x", "present": "yes"}],
		"preview_would_load": "yes",
		"preview_blockers": [42],
		"preview_adds": [{"kind": "blueprint"}],
	})
	_browser._entries.append({"hash": "not-a-hash", "name": "Bad Hash", "id": "local:bad"})
	var rows_absent: Array = _browser.export_rows()
	_check(rows_absent.size() == 6, "absent.row_count")
	var absent_row := _find_row(rows_absent, absent_hash)
	var wrong_row := _find_row(rows_absent, wrong_hash)
	_check(not absent_row.is_empty() and not wrong_row.is_empty(), "absent.rows_present")
	var dash_ok = absent_row.size() == 14 and wrong_row.size() == 14
	if dash_ok:
		for index in range(2, 11):
			if str(absent_row[index]) != "—" or str(wrong_row[index]) != "—":
				dash_ok = false
		if str(absent_row[11]) != "No preview available.":
			dash_ok = false
		if str(absent_row[12]) != "—" or str(wrong_row[12]) != "—":
			dash_ok = false
	_check(dash_ok, "absent.dash_cells")
	var absent_missing := str(absent_row[13]) if absent_row.size() == 14 else ""
	var wrong_missing := str(wrong_row[13]) if wrong_row.size() == 14 else ""
	_check(
		absent_missing == "name unavailable; id unavailable; bytes unavailable; footprint unavailable; bounds unavailable; dependencies unavailable; readiness unavailable; blockers unavailable; definitions unavailable; modified time unavailable",
		"absent.reasons_order"
	)
	_check(
		wrong_missing == "name unavailable; id unavailable; bytes unavailable; footprint unavailable; bounds unavailable; dependency entry invalid; readiness unavailable; blocker entry invalid; definition entry invalid; modified time unavailable",
		"absent.wrong_type_reasons"
	)
	var bad_row := _find_row(rows_absent, "—")
	_check(
		bad_row.size() == 14
			and str(bad_row[0]) == "—"
			and str(bad_row[1]) == "—"
			and str(bad_row[2]) == "Bad Hash"
			and str(bad_row[3]) == "local:bad"
			and str(bad_row[11]) == "—"
			and str(bad_row[12]) == "—"
			and str(bad_row[13]) == "hash unavailable; short hash unavailable; bytes unavailable; footprint unavailable; bounds unavailable; dependencies unavailable; readiness unavailable; blockers unavailable; definitions unavailable; preview unavailable; modified time unavailable",
		"absent.invalid_hash_reasons"
	)
	_check(
		not str(absent_row[4]).contains("0") if absent_row.size() == 14 else false,
		"absent.no_fabricated_zero"
	)
	_browser._entries = entries_real.duplicate(true)
	_browser._mtime_by_hash = fixed_mtime.duplicate(true)
	_browser._select_hash(alpha_hash)
	_check(_browser.export_text() == base_text, "absent.restore")

	# --- export: click writes atomic default file, deterministic overwrite ---
	var export_abs := ProjectSettings.globalize_path(_browser.export_path())
	_check(not FileAccess.file_exists(export_abs), "export.starts_absent")
	var click_req := int(_browser._export_requests)
	var click_copy := int(_browser._copy_requests)
	var click_details := int(_browser._copy_details_requests)
	_browser._export_button.pressed.emit()
	_check(
		_browser._export_requests == click_req + 1
			and _browser._copy_requests == click_copy
			and _browser._copy_details_requests == click_details,
		"export.click_requests"
	)
	var exported: Dictionary = _browser._last_export_result
	_check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 3
			and str(exported.get("path", "")) == export_abs
			and str(exported.get("file", "")) == _browser.export_path()
			and int(exported.get("bytes", -1)) == base_text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == base_text,
		"export.result"
	)
	_check(
		FileAccess.file_exists(export_abs)
			and FileAccess.get_file_as_string(export_abs) == base_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.atomic_file"
	)
	_check(
		_browser._last_exported_text == base_text
			and _browser._last_export_path == export_abs
			and _browser._message_label.text == "Exported 3 blueprints to blueprint_browser.tsv."
			and _browser._message_label.accessibility_live == _browser.A11Y_LIVE_POLITE
			and _browser._message_label.text.length() <= A11Y_STATUS_LIMIT,
		"export.status_live"
	)

	# --- focus / keyboard: Export activation preserves hash/details --------
	_browser._export_button.grab_focus()
	await get_tree().process_frame
	_check(_browser._export_button.has_focus(), "focus.export_focused")
	_check(_browser._focus_region == _browser.FOCUS_LIST, "focus.export_region")
	for key in [KEY_ENTER, KEY_SPACE, KEY_A]:
		var req := int(_browser._export_requests)
		var copies := int(_browser._copy_requests)
		var details := int(_browser._copy_details_requests)
		_check(
			_browser._handle_key_event(_key(key))
				and _browser._export_requests == req + 1
				and _browser._copy_requests == copies
				and _browser._copy_details_requests == details
				and FileAccess.get_file_as_string(export_abs) == base_text,
			"focus.export_key_%d" % key
		)
	# Y and Ctrl+C copy the hash; Ctrl+Shift+C copies details.
	var copy_req := int(_browser._copy_requests)
	_browser._last_copied_hash = ""
	_check(
		_browser._handle_key_event(_key(KEY_Y))
			and _browser._copy_requests == copy_req + 1
			and _browser._last_copied_hash == alpha_hash
			and _browser._export_requests == click_req + 4,
		"focus.export_y_hash"
	)
	copy_req = int(_browser._copy_requests)
	_browser._last_copied_hash = ""
	_check(
		_browser._handle_key_event(_key(KEY_C, true))
			and _browser._copy_requests == copy_req + 1
			and _browser._last_copied_hash == alpha_hash,
		"focus.export_ctrl_c_hash"
	)
	var details_req := int(_browser._copy_details_requests)
	_check(
		_browser._handle_key_event(_key(KEY_C, true, true))
			and _browser._copy_details_requests == details_req + 1
			and _browser._last_copied_details == _browser.details_summary_text()
			and _browser._export_requests == click_req + 4,
		"focus.export_ctrl_shift_c_details"
	)
	# List Enter stays read-only; filter focus keeps typed keys.
	_browser._focus_list()
	await get_tree().process_frame
	var enter_req := int(_browser._export_requests)
	_check(
		_browser._handle_key_event(_key(KEY_ENTER))
			and _browser._message_label.text == _browser._t("message_readonly")
			and _browser._export_requests == enter_req,
		"focus.list_enter_readonly"
	)
	_browser._focus_filter()
	await get_tree().process_frame
	var filter_req := int(_browser._export_requests)
	var filter_copies := int(_browser._copy_requests)
	var filter_details := int(_browser._copy_details_requests)
	_check(
		not _browser._handle_key_event(_key(KEY_E))
			and not _browser._handle_key_event(_key(KEY_A))
			and not _browser._handle_key_event(_key(KEY_Y))
			and not _browser._handle_key_event(_key(KEY_C, true, true))
			and not _browser._handle_key_event(_key(KEY_ENTER))
			and _browser._export_requests == filter_req
			and _browser._copy_requests == filter_copies
			and _browser._copy_details_requests == filter_details,
		"focus.filter_no_hijack"
	)
	_browser._set_filter("")

	# --- pad ring: hash -> details -> export, A activates focused -----------
	_browser._select_hash(alpha_hash)
	_browser._export_button.grab_focus()
	await get_tree().process_frame
	_check(
		_browser._export_button.has_focus(),
		"pad.export_focused"
	)
	_check(_browser.handle_pad("ui_left") and _browser._copy_details_button.has_focus(), "pad.left_details")
	_check(_browser.handle_pad("ui_left") and _browser._copy_button.has_focus(), "pad.left_hash")
	_check(_browser.handle_pad("ui_right") and _browser._copy_details_button.has_focus(), "pad.right_details")
	_check(_browser.handle_pad("ui_right") and _browser._export_button.has_focus(), "pad.right_export")
	var pad_req := int(_browser._export_requests)
	var pad_copies := int(_browser._copy_requests)
	_check(
		_browser.handle_pad("ui_accept")
			and _browser._export_requests == pad_req + 1
			and _browser._copy_requests == pad_copies,
		"pad.accept_export"
	)
	_check(not _browser.handle_pad("ui_cancel"), "pad.cancel_passthrough")
	_browser._focus_list()
	_check(not _browser.handle_pad("ui_accept"), "pad.list_passthrough")

	# --- export preserves Filter, Sort, Gallery, selection ------------------
	_browser._select_hash(alpha_hash)
	_browser._set_filter("alpha")
	_browser._on_sort_selected(1)
	_browser._focus_list()
	_check(_browser._handle_key_event(_key(KEY_G)), "state.gallery")
	await get_tree().process_frame
	_browser._select_hash(alpha_hash)
	var state_req := int(_browser._export_requests)
	_browser._export_button.pressed.emit()
	_check(
		_browser._export_requests == state_req + 1
			and _browser._filter_text == "alpha"
			and _browser._sort_mode == "name"
			and _browser._view_mode == _browser.VIEW_GALLERY
			and not _browser._list.visible
			and _browser._gallery_scroll.visible
			and _browser._selected_hash == alpha_hash
			and FileAccess.get_file_as_string(export_abs) == base_text,
		"state.preserved_and_full"
	)
	_browser._set_filter("")
	_browser._on_sort_selected(0)
	_browser._focus_list()
	_browser._handle_key_event(_key(KEY_G))
	_check(_browser._view_mode == _browser.VIEW_LIST and _browser._list.visible, "state.restore")

	# --- overwrite / directory target / failure cleanup ---------------------
	_write_text(export_abs, "OLD CONTENT\n")
	var overwritten: Dictionary = _browser.export_library()
	_check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == base_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite"
	)
	var dir_result: Dictionary = _browser.export_library(EXPORT_DIR + "/")
	_check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", "")) == EXPORT_DIR.path_join("blueprint_browser.tsv")
			and FileAccess.get_file_as_string(export_abs) == base_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.dir_target"
	)
	var dir_bare: Dictionary = _browser.export_library(EXPORT_DIR)
	_check(
		bool(dir_bare.get("ok", false))
			and str(dir_bare.get("file", "")) == EXPORT_DIR.path_join("blueprint_browser.tsv")
			and FileAccess.get_file_as_string(export_abs) == base_text,
		"export.dir_bare_target"
	)
	var fail_abs_dir := ProjectSettings.globalize_path(FAIL_DIR)
	DirAccess.make_dir_recursive_absolute(fail_abs_dir)
	var keep_abs := fail_abs_dir.path_join("keep.tsv")
	_write_text(keep_abs, "KEEP\n")
	var tmp_block := keep_abs + ".tmp"
	DirAccess.make_dir_recursive_absolute(tmp_block)
	var open_failed: Dictionary = _browser.export_library(keep_abs)
	_check(
		not bool(open_failed.get("ok", true))
			and str(open_failed.get("status", "")) == "failed"
			and str(open_failed.get("error", "")) == "open_failed"
			and not bool(open_failed.get("written", true))
			and FileAccess.get_file_as_string(keep_abs) == "KEEP\n"
			and _browser._message_label.text == "Export failed: open_failed."
			and _browser._message_label.accessibility_live == _browser.A11Y_LIVE_POLITE,
		"export.write_failure_keeps_final"
	)
	_remove_tree(tmp_block)
	var blocker := fail_abs_dir.path_join("blocker")
	_write_text(blocker, "x")
	var blocked_target := blocker.path_join("nested").path_join("blueprint_browser.tsv")
	var mkdir_failed: Dictionary = _browser.export_library(blocked_target)
	_check(
		not bool(mkdir_failed.get("ok", true))
			and str(mkdir_failed.get("status", "")) == "failed"
			and str(mkdir_failed.get("error", "")) == "mkdir_failed"
			and not bool(mkdir_failed.get("written", true))
			and not FileAccess.file_exists(blocked_target)
			and not FileAccess.file_exists(blocked_target + ".tmp")
			and _browser._message_label.text == "Export failed: mkdir_failed.",
		"export.mkdir_failure_cleanup"
	)

	# --- bounds: hooks + real 1,024-row / 1 MiB caps ------------------------
	_browser.set_export_bounds(2, 0)
	var row_bounded: Dictionary = _browser.export_library()
	_check(
		not bool(row_bounded.get("ok", true))
			and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and not bool(row_bounded.get("written", true))
			and _browser._message_label.text == "Library too large to export."
			and FileAccess.get_file_as_string(export_abs) == base_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"bounds.rows_hook"
	)
	_browser.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = _browser.export_library()
	_check(
		not bool(byte_bounded.get("ok", true))
			and str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == base_text,
		"bounds.bytes_hook"
	)
	_browser.set_export_bounds(0, 0)
	_check(
		_browser.export_limits().get("rows", -1) == 1024
			and _browser.export_limits().get("bytes", -1) == 1048576,
		"bounds.defaults_restore"
	)
	var cap_entries: Array = _browser._entries.duplicate(true)
	for index in range(1022):
		cap_entries.append({
			"hash": "blake3:" + (str(index) + ":export-cap").sha256_text(),
		})
	_browser._entries = cap_entries
	var real_row_cap: Dictionary = _browser.export_library()
	_check(
		not bool(real_row_cap.get("ok", true))
			and str(real_row_cap.get("status", "")) == "too_large"
			and str(real_row_cap.get("error", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == base_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"bounds.real_row_cap"
	)
	var big_hash := "blake3:" + "f".repeat(64)
	_browser._entries = entries_real.duplicate(true)
	_browser._entries.append({"hash": big_hash, "name": "x".repeat(1100000)})
	var real_byte_cap: Dictionary = _browser.export_library()
	_check(
		not bool(real_byte_cap.get("ok", true))
			and str(real_byte_cap.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == base_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"bounds.real_byte_cap"
	)
	_browser._entries = entries_real.duplicate(true)
	_browser._mtime_by_hash = fixed_mtime.duplicate(true)
	_check(_browser.export_text() == base_text, "bounds.restore_text")

	# --- empty / error / relative roots refuse and never touch final --------
	_browser._export_button.grab_focus()
	await get_tree().process_frame
	_check(_browser._export_button.has_focus(), "empty.focused_before")
	_browser._root_edit.text = empty_root
	_browser._refresh()
	await get_tree().process_frame
	_check(
		_browser._entries.is_empty()
			and not _browser._export_button.visible
			and _browser._export_button.disabled
			and _browser._export_button.focus_mode == Control.FOCUS_NONE
			and not _browser._export_button.has_focus(),
		"empty.button_hidden_disabled"
	)
	_check(_browser.export_text().is_empty() and _browser.export_rows().is_empty(), "empty.no_tsv")
	var empty_result: Dictionary = _browser.export_library()
	_check(
		not bool(empty_result.get("ok", true))
			and str(empty_result.get("status", "")) == "empty"
			and str(empty_result.get("error", "")) == "empty"
			and not bool(empty_result.get("written", true))
			and _browser._message_label.text == "No blueprints to export."
			and _browser._message_label.accessibility_live == _browser.A11Y_LIVE_POLITE
			and FileAccess.get_file_as_string(export_abs) == base_text,
		"empty.refusal"
	)
	_browser._root_edit.text = missing_root
	_browser._refresh()
	await get_tree().process_frame
	_check(
		not _browser._ok
			and not _browser._export_button.visible
			and _browser._export_button.disabled
			and _browser._export_button.focus_mode == Control.FOCUS_NONE,
		"error.button_hidden_disabled"
	)
	var error_code := str(_browser._error)
	var error_result: Dictionary = _browser.export_library()
	_check(
		not error_code.is_empty()
			and not bool(error_result.get("ok", true))
			and str(error_result.get("status", "")) == "unavailable"
			and str(error_result.get("error", "")) == error_code
			and not bool(error_result.get("written", true))
			and _browser._message_label.text == "Library unavailable; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == base_text,
		"error.refusal"
	)
	_browser._root_edit.text = "relative/library"
	_browser._refresh()
	var relative_result: Dictionary = _browser.export_library()
	_check(
		str(_browser._error) == "root_not_absolute"
			and not bool(relative_result.get("ok", true))
			and str(relative_result.get("status", "")) == "unavailable"
			and str(relative_result.get("error", "")) == "root_not_absolute"
			and FileAccess.get_file_as_string(export_abs) == base_text,
		"error.relative_refusal"
	)

	# --- locale, RTL, pseudo/a11y bounds ------------------------------------
	_browser._root_edit.text = library_root
	_browser._set_filter("")
	_browser._refresh()
	for hash in fixed_mtime:
		_browser._mtime_by_hash[hash] = int(fixed_mtime[hash])
	_browser._select_hash(alpha_hash)
	await get_tree().process_frame
	_check(
		_browser._export_button.visible
			and not _browser._export_button.disabled
			and _browser.export_text() == base_text,
		"restore.after_roots"
	)
	var en_name: String = _browser._export_button.text
	_browser._set_locale("de")
	for hash in fixed_mtime:
		_browser._mtime_by_hash[hash] = int(fixed_mtime[hash])
	_browser._set_filter("")
	_browser._select_hash(alpha_hash)
	await get_tree().process_frame
	_check(
		_browser._export_button.text == "TSV exportieren"
			and _browser._export_button.text != en_name
			and _browser._export_button.accessibility_name == "TSV exportieren",
		"i18n.de_button"
	)
	var expected_de := _expected_tsv(
		"de", str(_browser._checksum), entries_real, fixed_mtime, alpha_hash
	)
	_check(_browser.export_text() == expected_de, "i18n.de_exact")
	_check(
		expected_de.split("\n")[2] == "\t".join(DE_COLUMNS)
			and expected_de.contains("local:exp_alpha · vorhanden")
			and expected_de.contains("mymod · fehlt")
			and expected_de.contains("Bereit")
			and expected_de.contains("Blockiert")
			and expected_de.contains("Miniatur geladen.")
			and expected_de.contains("Keine Vorschau verfügbar."),
		"i18n.de_markers"
	)
	var de_result: Dictionary = _browser.export_library()
	_check(
		bool(de_result.get("ok", false))
			and _browser._message_label.text == "3 Baupläne nach blueprint_browser.tsv exportiert."
			and FileAccess.get_file_as_string(export_abs) == expected_de,
		"i18n.de_export"
	)
	_check(
		_browser._t("message_export_empty") == "Keine Baupläne zum Exportieren."
			and _browser._t("message_export_unavailable") == "Bibliothek nicht verfügbar; nichts zum Exportieren."
			and _browser._t("message_export_too_large") == "Bibliothek zu groß für den Export."
			and _browser._t("message_export_failed", {"reason": "mkdir_failed"}) == "Export fehlgeschlagen: mkdir_failed.",
		"i18n.de_messages"
	)
	# DE refusal message + absent reasons.
	_browser._root_edit.text = empty_root
	_browser._refresh()
	var de_empty: Dictionary = _browser.export_library()
	_check(
		str(de_empty.get("status", "")) == "empty"
			and _browser._message_label.text == "Keine Baupläne zum Exportieren.",
		"i18n.de_empty_refusal"
	)
	var absent_row_de: Array = _browser._export_row_for_entry({"hash": absent_hash})
	_check(
		absent_row_de.size() == 14
			and str(absent_row_de[13]).begins_with("Name nicht verfügbar; Kennung nicht verfügbar;"),
		"i18n.de_absent_reasons"
	)
	_browser._root_edit.text = library_root
	_browser._set_locale("en")
	for hash in fixed_mtime:
		_browser._mtime_by_hash[hash] = int(fixed_mtime[hash])
	_browser._set_filter("")
	_browser._select_hash(alpha_hash)
	await get_tree().process_frame
	_check(
		_browser._export_button.text == "Export TSV"
			and _browser.export_text() == base_text,
		"i18n.en_restore"
	)

	# EN/DE key parity and pseudo-expanded bounds.
	var en_keys: Array = _browser.STRINGS["en"].keys()
	var de_keys: Array = _browser.STRINGS["de"].keys()
	var parity := en_keys.size() == de_keys.size()
	for key in en_keys:
		if not _browser.STRINGS["de"].has(key):
			parity = false
		if str(_browser.STRINGS["en"][key]).strip_edges().is_empty():
			parity = false
		if str(_browser.STRINGS["de"].get(key, "")).strip_edges().is_empty():
			parity = false
	_check(parity, "i18n.key_parity")
	var pseudo_ok := true
	for key in ["export_tsv", "a11y_export_name", "a11y_message_name"]:
		for locale in ["en", "de"]:
			if _pseudo_text(str(_browser.STRINGS[locale][key])).length() > A11Y_NAME_LIMIT:
				pseudo_ok = false
	for key in ["a11y_export_desc", "a11y_message_desc"]:
		for locale in ["en", "de"]:
			if _pseudo_text(str(_browser.STRINGS[locale][key])).length() > A11Y_DESC_LIMIT:
				pseudo_ok = false
	for key in [
		"message_exported", "message_export_empty",
		"message_export_unavailable", "message_export_too_large",
		"message_export_failed",
	]:
		for locale in ["en", "de"]:
			if _pseudo_text(str(_browser.STRINGS[locale][key])).length() > A11Y_NAME_LIMIT:
				pseudo_ok = false
	var long_pseudo := "«" + _pseudo_text("Long expanded pseudo export status ").repeat(8) + "»"
	if _browser._bounded_name(long_pseudo).length() > A11Y_NAME_LIMIT:
		pseudo_ok = false
	if _browser._bounded(long_pseudo).length() > A11Y_DESC_LIMIT:
		pseudo_ok = false
	if _browser._bounded_status(long_pseudo).length() > A11Y_STATUS_LIMIT:
		pseudo_ok = false
	_check(pseudo_ok, "i18n.pseudo_bounds")
	_browser._set_message(long_pseudo, false)
	_check(
		_browser._message_label.text.length() <= A11Y_STATUS_LIMIT
			and _browser._message_label.accessibility_live == _browser.A11Y_LIVE_POLITE,
		"i18n.status_bound_live"
	)
	_browser._set_message(_browser._t("message_exported", {
		"rows": _browser._i18n.format_int(3),
		"file": "blueprint_browser.tsv",
	}), false)
	var controls: Array = [
		_browser._export_button, _browser._copy_button,
		_browser._copy_details_button, _browser._message_label,
		_browser._title_label, _browser._list,
	]
	var controls_ok := true
	for control in controls:
		var c: Control = control
		if c.accessibility_name.strip_edges().is_empty():
			controls_ok = false
		if c.accessibility_description.strip_edges().is_empty():
			controls_ok = false
		if c.accessibility_name.length() > A11Y_NAME_LIMIT:
			controls_ok = false
		if c.accessibility_description.length() > A11Y_DESC_LIMIT:
			controls_ok = false
	_check(controls_ok, "i18n.a11y_bounds")
	_browser._export_button.grab_focus()
	await get_tree().process_frame
	_check(
		str(_browser._copy_button.focus_neighbor_right).contains("CopyDetails")
			and str(_browser._copy_button.focus_neighbor_left).contains("ExportTsv")
			and str(_browser._export_button.focus_neighbor_left).contains("CopyDetails")
			and str(_browser._export_button.focus_neighbor_right).contains("CopyHash"),
		"i18n.ring_ltr"
	)
	_browser.apply_direction("rtl")
	_check(
		_browser.layout_direction == Control.LAYOUT_DIRECTION_RTL
			and _browser.is_layout_rtl()
			and _browser._export_button.get_parent().is_layout_rtl()
			and str(_browser._copy_button.focus_neighbor_right).contains("ExportTsv")
			and str(_browser._copy_button.focus_neighbor_left).contains("CopyDetails"),
		"i18n.rtl_mirror"
	)
	_browser._export_button.grab_focus()
	await get_tree().process_frame
	_check(
		_browser.handle_pad("ui_right") and _browser._copy_details_button.has_focus(),
		"i18n.rtl_pad_mirror"
	)
	_browser.apply_direction("ltr")
	_check(
		_browser.layout_direction == Control.LAYOUT_DIRECTION_LTR
			and not _browser.is_layout_rtl()
			and str(_browser._copy_button.focus_neighbor_right).contains("CopyDetails"),
		"i18n.rtl_restore"
	)

	# --- read-only: library/thumbnail files and checksums unchanged ---------
	_browser._select_hash(alpha_hash)
	_browser._focus_list()
	await get_tree().process_frame
	_browser.export_library()
	_check(
		FileAccess.get_file_as_string(export_abs) == base_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"readonly.final_export"
	)
	var summary_after: Dictionary = core.blueprint_library_summary(library_root)
	var tree_after := _tree_state(base)
	_check(tree_before == tree_after, "readonly.files_unchanged")
	_check(
		str(summary_after.get("checksum", "")) == str(summary_before.get("checksum", ""))
			and int(summary_after.get("count", -1)) == int(summary_before.get("count", -1))
			and int(summary_after.get("total_bytes", -1)) == int(summary_before.get("total_bytes", -1)),
		"readonly.library_checksum"
	)
	_check(
		_browser._checksum == str(summary_after.get("checksum", ""))
			and not FileAccess.file_exists(ProjectSettings.globalize_path(
				"user://blueprints/library"
			)),
		"readonly.browser_state"
	)

	_remove_tree(base)
	_remove_tree(EXPORT_DIR)
	_remove_tree(FAIL_DIR)
	if _failures.is_empty():
		print(
			"BLUEPRINT_EXPORT status=ok checks=%d export=1 full=1 filter=1 sort=1 gallery=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	print(
		"BLUEPRINT_EXPORT status=failed checks=%d failures=%s"
		% [_checks, ",".join(_failures)]
	)
	push_error("Blueprint export smoke failed: " + ",".join(_failures))
	get_tree().quit(1)


func _expected_tsv(
	locale: String,
	checksum: String,
	entries: Array,
	mtime_by_hash: Dictionary,
	thumb_hash: String
) -> String:
	var i18n = WorldI18n.new()
	i18n.set_locale(locale)
	var de := locale == "de"
	var ordered: Array = entries.duplicate()
	ordered.sort_custom(func(left, right):
		return str(left.get("hash", "")) < str(right.get("hash", ""))
	)
	var total_bytes := 0
	for raw in ordered:
		total_bytes += int((raw as Dictionary).get("bytes", 0))
	var lines := PackedStringArray()
	lines.append(
		("# " + (
			"Bauplanbibliothek — %s Baupläne · %s B · Prüfsumme %s"
			if de else
			"Blueprint library — %s blueprints · %s B · checksum %s"
		)) % [
			i18n.format_int(ordered.size()),
			i18n.format_int(total_bytes),
			checksum,
		]
	)
	lines.append(
		("# " + (
			"Vollständiger Katalogexport: %s Zeilen · unabhängig von Filter, Sortierung, Galerie und Auswahl"
			if de else
			"Full catalog export: %s rows · independent of filter, sort, gallery, and selection"
		)) % i18n.format_int(ordered.size())
	)
	lines.append("\t".join(DE_COLUMNS if de else EN_COLUMNS))
	for raw in ordered:
		var entry: Dictionary = raw
		var hash := str(entry.get("hash", ""))
		var short_hash := hash.left(19)
		var footprint: Array = entry.get("footprint_m", [0.0, 0.0])
		var bounds: Array = entry.get("bounds_m", [0.0, 0.0, 0.0])
		var dependencies: Array = entry.get("dependencies", [])
		var deps_cell := "keine" if de else "none"
		if not dependencies.is_empty():
			var parts := PackedStringArray()
			for dep_raw in dependencies:
				var dependency: Dictionary = dep_raw
				var dep_id := str(dependency.get("id", ""))
				if str(dependency.get("kind", "mod")) == "resource_pack":
					dep_id = "pack:" + dep_id
				var template := "{id} · vorhanden" if de else "{id} · present"
				if not bool(dependency.get("present", false)):
					template = "{id} · fehlt" if de else "{id} · missing"
				parts.append(template.replace("{id}", dep_id))
			deps_cell = "; ".join(parts)
		var ready_cell := "Bereit" if de else "Ready"
		if not bool(entry.get("preview_would_load", false)):
			ready_cell = "Blockiert" if de else "Blocked"
		var blockers: Array = entry.get("preview_blockers", [])
		var blockers_cell := "keine" if de else "none"
		if not blockers.is_empty():
			var parts := PackedStringArray()
			for blocker_raw in blockers:
				var blocker: Dictionary = blocker_raw
				parts.append("%s · %s" % [
					str(blocker.get("id", "")),
					str(blocker.get("code", "")),
				])
			blockers_cell = "; ".join(parts)
		var adds: Array = entry.get("preview_adds", [])
		var adds_cell := "keine" if de else "none"
		if not adds.is_empty():
			var parts := PackedStringArray()
			for add_raw in adds:
				var add: Dictionary = add_raw
				parts.append("%s: %s" % [
					str(add.get("kind", "")),
					str(add.get("id", "")),
				])
			adds_cell = "; ".join(parts)
		var preview_cell := "No preview available."
		if hash == thumb_hash:
			preview_cell = "Miniatur geladen." if de else "Thumbnail loaded."
		elif de:
			preview_cell = "Keine Vorschau verfügbar."
		var modified := Time.get_datetime_string_from_unix_time(
			int(mtime_by_hash.get(hash, 0)), false
		)
		lines.append("\t".join([
			hash,
			short_hash,
			str(entry.get("name", "")),
			str(entry.get("id", "")),
			i18n.format_int(int(entry.get("bytes", 0))),
			"%s × %s m" % [
				i18n.format_float(float(footprint[0]), 1),
				i18n.format_float(float(footprint[1]), 1),
			],
			"%s × %s × %s m" % [
				i18n.format_float(float(bounds[0]), 1),
				i18n.format_float(float(bounds[1]), 1),
				i18n.format_float(float(bounds[2]), 1),
			],
			deps_cell,
			ready_cell,
			blockers_cell,
			adds_cell,
			preview_cell,
			modified,
			"",
		]))
	return "\n".join(lines) + "\n"


func _find_row(rows: Array, hash_cell: String) -> Array:
	for raw in rows:
		var row: Array = raw
		if row.size() > 0 and str(row[0]) == hash_cell:
			return row
	return []


func _save_package(
	core, path: String, id: String, name: String, size: int, height: int, material: int
) -> bool:
	if not core.editor_clear():
		return false
	if not core.editor_fill_box(0, 0, 0, size, height, size, material):
		return false
	var saved: Dictionary = core.editor_save_blueprint(path, id, name)
	return bool(saved.get("ok", false))


func _write_text(path: String, text: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _key(code: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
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


func _tree_state(path: String) -> String:
	var lines: PackedStringArray = PackedStringArray()
	_collect_tree(path, path, lines)
	lines.sort()
	return "\n".join(lines)


func _collect_tree(root: String, path: String, lines: PackedStringArray) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_collect_tree(root, child, lines)
			else:
				var relative := child.trim_prefix(root).trim_prefix("/")
				lines.append("%s\t%d\t%s" % [
					relative,
					FileAccess.get_file_as_bytes(child).size(),
					FileAccess.get_sha256(child),
				])
		name = dir.get_next()
	dir.list_dir_end()


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
