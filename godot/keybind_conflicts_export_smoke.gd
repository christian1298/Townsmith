extends Node

## Headless contract for the keybind conflicts Copy / Export TSV actions
## (docs/102 §5).
##
## Drives the real main-menu Settings conflict list over an isolated profile
## and XDG data directory, plus the shared `KeybindConflicts` export model:
##   copy   - focusable Copy action, click/pad and API copy the full modeled
##            conflict table as localized TSV; the injectable seam records the
##            exact text; the honest headless fallback is reported
##   export - focusable Export TSV action and API write a deterministic atomic
##            `user://exports/keybind_conflicts.tsv` (injectable dir);
##            overwrite, directory target, write failure, and default path
##   full   - nine fixed columns and one row per conflict in the catalog's
##            deterministic slot-then-action order, independent of list
##            selection, scroll, search, focus, and locale UI state
##   order  - rows follow `scan()` exactly, dictionary insertion order cannot
##            change the text, and duplicates never appear
##   escape - tabs, quotes, newlines, carriage returns, and backslashes escape;
##            LF endings and a trailing newline
##   missing - an unmodeled action/kind/context renders `—` with a localized
##            Missing reason instead of a fabricated value
##   empty  - a zero-row model returns no text, fails the bounds check, and
##            refuses copy/export without creating the file
##   bounds - 1,024-row / 1 MiB caps plus tightened test hooks refuse safely
##   focus  - the pair joins the Settings ring below the conflict toggle and
##            above Sort with Left/Right switching, and pad accept activates
##            each action
##   pad    - D-pad pair switch/accept routing and Ctrl+C while focused
##   i18n   - EN/DE headers and labels differ, every new key exists in both,
##            and pseudo expansion stays bounded
##   readonly - copy/export never touch bindings, the settings file, or the
##            saved profile directory
##
## Prints:
##   KEYBIND_CONFLICTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const KeybindConflicts = preload("res://keybind_conflicts.gd")
const InputBindings = preload("res://input_bindings.gd")
const Profile = preload("res://profile.gd")
const WorldI18n = preload("res://world_i18n.gd")

const PROFILE := "keybind_conflicts_export_smoke"
const EXPORT_DIR := "user://keybind_conflicts_export_smoke_exports"
const FAILURE_DIR := "user://keybind_conflicts_export_smoke_fail"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const STATUS_LIMIT := 160
const LIVE_LIMIT := 120
const COL_COUNT := 9
const COL_PROFILE := 0
const COL_ACTION := 1
const COL_LABEL := 2
const COL_BINDING := 3
const COL_CONFLICT := 4
const COL_CONFLICT_LABEL := 5
const COL_CONTEXTS := 6
const COL_KIND := 7
const COL_MISSING := 8

const EN_COLUMNS := [
	"Profile", "Action", "Label", "Binding", "Conflicts with",
	"Conflicting action", "Contexts", "Kind", "Missing",
]
const DE_COLUMNS := [
	"Profil", "Aktion", "Bezeichnung", "Belegung", "Konflikt mit",
	"Kollidierende Aktion", "Kontexte", "Art", "Fehlend",
]
const EXPORT_I18N_KEYS := [
	"base.ui.menu.settings.conflicts.export.copy",
	"base.ui.menu.settings.conflicts.export.export",
	"base.ui.menu.settings.conflicts.export.a11y.copy",
	"base.ui.menu.settings.conflicts.export.a11y.export",
	"base.ui.menu.settings.conflicts.export.a11y.live",
	"base.ui.menu.settings.conflicts.export.a11y.live_idle",
	"base.ui.menu.settings.conflicts.export.summary",
	"base.ui.menu.settings.conflicts.export.missing_summary",
	"base.ui.menu.settings.conflicts.export.none",
	"base.ui.menu.settings.conflicts.export.axis",
	"base.ui.menu.settings.conflicts.export.copy_empty",
	"base.ui.menu.settings.conflicts.export.copy_closed",
	"base.ui.menu.settings.conflicts.export.copy_hidden",
	"base.ui.menu.settings.conflicts.export.copy_unavailable",
	"base.ui.menu.settings.conflicts.export.export_empty",
	"base.ui.menu.settings.conflicts.export.export_closed",
	"base.ui.menu.settings.conflicts.export.export_hidden",
	"base.ui.menu.settings.conflicts.export.export_unavailable",
	"base.ui.menu.settings.conflicts.export.copied",
	"base.ui.menu.settings.conflicts.export.copy_clipboard_unavailable",
	"base.ui.menu.settings.conflicts.export.exported",
	"base.ui.menu.settings.conflicts.export.export_failed",
	"base.ui.menu.settings.conflicts.export.too_large",
	"base.ui.menu.settings.conflicts.export.missing.action",
	"base.ui.menu.settings.conflicts.export.missing.label",
	"base.ui.menu.settings.conflicts.export.missing.binding",
	"base.ui.menu.settings.conflicts.export.missing.kind",
	"base.ui.menu.settings.conflicts.export.missing.context",
]
## "Gamepad" is the same word in EN and DE; every other key must differ.
const SHARED_EN_DE_KEYS := [
	"base.ui.menu.settings.conflicts.export.kind.pad",
]
const PSEUDO := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _menu
var _clipboard: Array[String] = []
var _clipboard_accept := true


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _record_clipboard(text: String) -> bool:
	_clipboard.append(text)
	return _clipboard_accept


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func _write_text(path: String, text: String) -> bool:
	var absolute := ProjectSettings.globalize_path(path)
	var dir := absolute.get_base_dir()
	if not dir.is_empty() and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _remove_tree(path: String) -> void:
	if path.is_empty():
		return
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
	var index := 0
	while index < text.length():
		var ch := text.substr(index, 1)
		if ch == "{":
			var end := text.find("}", index)
			if end >= 0:
				body += text.substr(index, end - index + 1)
				index = end + 1
				continue
		body += str(PSEUDO.get(ch, ch))
		index += 1
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _a11y_bounded(snapshot: Dictionary) -> bool:
	if not _menu._a11y_no_leak(snapshot):
		return false
	if not _menu._a11y_descriptions_bounded(snapshot):
		return false
	var settings: Dictionary = snapshot.get("settings", {})
	for key in ["conflicts_export_copy", "conflicts_export_tsv"]:
		var entry: Dictionary = settings.get(key, {})
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty() \
				or str(entry.get("name", "")).length() > A11Y_NAME_LIMIT \
				or str(entry.get("description", "")).length() > A11Y_DESC_LIMIT:
			return false
	var live: Dictionary = snapshot.get("live", {})
	return str(live.get("settings_export_live", "")) == "polite"


func _row_for(rows: Array, action_id: String) -> Array:
	for raw in rows:
		var row: Array = raw
		if row.size() > COL_ACTION and str(row[COL_ACTION]) == action_id:
			return row
	return []


func _expected_text(
	columns: Array, rows: Array, summary: String, missing: String
) -> String:
	var lines: PackedStringArray = PackedStringArray()
	lines.append("# " + summary)
	lines.append("# " + missing)
	lines.append("\t".join(PackedStringArray(columns)))
	for raw in rows:
		lines.append("\t".join(PackedStringArray(raw as Array)))
	return "\n".join(lines) + "\n"


func _write_conflict_fixture(path: String) -> void:
	var config := ConfigFile.new()
	config.set_value("input", "movement_scheme", "wasd")
	for action in InputBindings.ACTION_SET:
		config.set_value(
			"actions", action, int(InputBindings.default_action_key(action))
		)
	config.set_value("actions", "build", KEY_W)
	var dir := path.get_base_dir()
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	config.save(path)


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var order_ok := true
	var escape_ok := true
	var missing_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var en_i18n = WorldI18n.new("en")
	var de_i18n = WorldI18n.new("de")
	InputBindings.reset_defaults()
	_remove_tree(ProjectSettings.globalize_path(EXPORT_DIR))
	_remove_tree(ProjectSettings.globalize_path(FAILURE_DIR))
	var fixture_path := "user://profiles/" + PROFILE + "/input_bindings.cfg"
	_remove_tree(ProjectSettings.globalize_path(fixture_path.get_base_dir()))
	var settings_path := "user://profiles/" + PROFILE + "/settings.cfg"
	var settings_existed := FileAccess.file_exists(settings_path)
	var settings_bytes: PackedByteArray = (
		FileAccess.get_file_as_bytes(settings_path)
		if settings_existed else PackedByteArray()
	)

	var menu = load("res://main_menu.tscn").instantiate()
	add_child(menu)
	_menu = menu
	for _index in 3:
		await get_tree().process_frame

	readonly_ok = _check(
		Profile.active_profile() == PROFILE, "profile"
	) and readonly_ok
	menu.keybind_conflicts_set_export_dir("")
	copy_ok = _check(
		menu.keybind_conflicts_export_filename() == "keybind_conflicts.tsv"
			and menu.keybind_conflicts_export_path()
				== "user://exports/keybind_conflicts.tsv"
			and ProjectSettings.globalize_path(
				menu.keybind_conflicts_export_path()
			).is_absolute_path()
			and menu.keybind_conflicts_export_limits() == {
				"rows": 1024, "bytes": 1048576,
			},
		"default_path_limits"
	) and copy_ok
	focus_ok = _check(
		menu.keybind_conflicts_copy_button() != null
			and menu.keybind_conflicts_export_button() != null
			and menu.keybind_conflicts_copy_button().focus_mode == Control.FOCUS_ALL
			and menu.keybind_conflicts_export_button().focus_mode == Control.FOCUS_ALL
			and menu.keybind_conflicts_export_snapshot()["live_mode"] == "polite",
		"controls_built"
	) and focus_ok

	# --- closed refusal before Settings opens -------------------------------
	var closed_copy: Dictionary = menu.copy_keybind_conflicts_export()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and not bool(closed_copy.get("written", true))
			and str(menu._settings_status.text)
				== en_i18n.t(
					"base.ui.menu.settings.conflicts.export.copy_closed"
				),
		"closed_copy_refused"
	) and empty_ok
	var closed_export: Dictionary = menu.export_keybind_conflicts_tsv()
	empty_ok = _check(
		not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and str(closed_export.get("path", "x")).is_empty()
			and not bool(closed_export.get("written", true))
			and str(menu._settings_status.text)
				== en_i18n.t(
					"base.ui.menu.settings.conflicts.export.export_closed"
				)
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(EXPORT_DIR)
			),
		"closed_export_refused"
	) and empty_ok

	# --- inject one saved duplicate and open the conflict list --------------
	_write_conflict_fixture(fixture_path)
	full_ok = _check(
		InputBindings.load_bindings(fixture_path) == "wasd",
		"fixture_load"
	) and full_ok
	menu._refresh_conflicts()
	menu._open_settings()
	await get_tree().process_frame
	menu._on_conflicts_pressed()
	await get_tree().process_frame
	full_ok = _check(
		menu._settings_overlay.visible
			and menu._conflicts_open
			and menu._settings_conflicts.visible
			and menu._settings_conflicts_export_row.is_visible_in_tree()
			and menu.keybind_conflicts_copy_button().is_visible_in_tree()
			and menu.keybind_conflicts_export_button().is_visible_in_tree()
			and not menu.keybind_conflicts_copy_button().disabled
			and not menu.keybind_conflicts_export_button().disabled
			and menu.keybind_conflicts_copy_button().text == "Copy"
			and menu.keybind_conflicts_export_button().text == "Export TSV"
			and str(menu.keybind_conflicts_copy_button().accessibility_name)
				== "Copy"
			and str(menu.keybind_conflicts_export_button().accessibility_name)
				== "Export TSV"
			and not str(
				menu.keybind_conflicts_copy_button().accessibility_description
			).is_empty()
			and not str(
				menu.keybind_conflicts_export_button().accessibility_description
			).is_empty()
			and _a11y_bounded(menu.accessibility_snapshot()),
		"open_controls"
	) and full_ok

	var conflicts: Array = KeybindConflicts.scan()
	var rows: Array = menu.keybind_conflicts_export_rows()
	var columns: Array = menu.keybind_conflicts_export_columns()
	var text: String = menu.keybind_conflicts_export_text()
	var expected_summary := (
		"Keybind conflicts — %s · %d rows · 0 missing" % [PROFILE, conflicts.size()]
	)
	var pair: Array = []
	if not conflicts.is_empty():
		pair = [
			str((conflicts[0] as Dictionary).get("a", "")),
			str((conflicts[0] as Dictionary).get("b", "")),
		]
	full_ok = _check(
		conflicts.size() == 1
			and pair == ["forward", "build"]
			and columns == EN_COLUMNS
			and rows.size() == 1
			and menu.keybind_conflicts_export_summary() == expected_summary
			and text == _expected_text(
				columns, rows, expected_summary, "Missing values: 0"
			)
			and text.ends_with("\n")
			and not text.contains("\r")
			and text.count("\n") == 4,
		"full_en_table"
	) and full_ok
	var forward_row := _row_for(rows, "forward")
	full_ok = _check(
		forward_row.size() == COL_COUNT
			and str(forward_row[COL_PROFILE]) == PROFILE
			and str(forward_row[COL_LABEL]) == "Forward"
			and str(forward_row[COL_BINDING]) == "W"
			and str(forward_row[COL_CONFLICT]) == "build"
			and str(forward_row[COL_CONFLICT_LABEL]) == "Build"
			and str(forward_row[COL_CONTEXTS]) == "editor, world"
			and str(forward_row[COL_KIND]) == "Key"
			and str(forward_row[COL_MISSING]) == "None",
		"full_forward_row"
	) and full_ok

	# --- order: rows follow scan(), insertion order cannot change it --------
	var multi: Dictionary = KeybindConflicts.default_bindings()
	(multi["movement"] as Dictionary)["forward"] = KEY_R
	(multi["actions"] as Dictionary)["build"] = KEY_R
	(multi["pad_actions"] as Dictionary)["build"] = JOY_BUTTON_X
	var multi_scan: Array = KeybindConflicts.scan(multi)
	var multi_rows: Array = KeybindConflicts.export_rows(multi, en_i18n)
	var multi_text: String = KeybindConflicts.export_build_text(multi, en_i18n)
	var expected_pairs: Array = []
	for raw in multi_scan:
		var item: Dictionary = raw
		expected_pairs.append([
			str(item.get("a", "")), str(item.get("b", "")),
		])
	var actual_pairs: Array = []
	var seen_pairs := {}
	var duplicate_pair := false
	for raw in multi_rows:
		var row: Array = raw
		var row_pair := [str(row[COL_ACTION]), str(row[COL_CONFLICT])]
		actual_pairs.append(row_pair)
		if seen_pairs.has(str(row_pair)):
			duplicate_pair = true
		seen_pairs[str(row_pair)] = true
	var reversed: Dictionary = {}
	var binding_keys: Array = multi.keys()
	binding_keys.reverse()
	for key in binding_keys:
		reversed[key] = multi[key]
	order_ok = _check(
		multi_scan.size() > 1
			and actual_pairs == expected_pairs
			and not duplicate_pair
			and multi_text == KeybindConflicts.export_build_text(
				reversed, en_i18n
			)
			and KeybindConflicts.export_rows(reversed, en_i18n) == multi_rows,
		"order_deterministic"
	) and order_ok

	# --- selection/scroll/search independence -------------------------------
	var before_independence: String = menu.keybind_conflicts_export_text()
	var first_reset: Button = menu._first_conflict_reset()
	if first_reset != null:
		first_reset.grab_focus()
	await get_tree().process_frame
	var scroll: ScrollContainer = menu._settings_overlay.find_child(
		"SettingsScroll", true, false
	) as ScrollContainer
	if scroll != null:
		scroll.scroll_vertical = 240
	await get_tree().process_frame
	menu._settings_search_set_for_smoke("volume")
	await get_tree().process_frame
	var independence_ok := _check(
		not menu._settings_conflicts_export_row.is_visible_in_tree()
			and menu.keybind_conflicts_export_text() == before_independence,
		"selection_scroll_independent"
	)
	order_ok = independence_ok and order_ok
	menu._on_settings_search_clear_pressed()
	await get_tree().process_frame
	if scroll != null:
		scroll.scroll_vertical = 0
	order_ok = _check(
		menu._settings_conflicts_export_row.is_visible_in_tree()
			and menu.keybind_conflicts_export_text() == before_independence,
		"search_clear_restores"
	) and order_ok

	# --- copy: headless fallback + recorded seam ----------------------------
	var clean_text: String = text
	var copy_before: int = menu.keybind_conflicts_copy_requests()
	var headless_copy: Dictionary = menu.copy_keybind_conflicts_export()
	copy_ok = _check(
		menu.keybind_conflicts_copy_requests() == copy_before + 1
			and bool(headless_copy.get("ok", false))
			and str(headless_copy.get("status", "")) == "unavailable"
			and str(headless_copy.get("reason", "")) == "headless"
			and not bool(headless_copy.get("clipboard", true))
			and not bool(headless_copy.get("written", true))
			and int(headless_copy.get("rows", -1)) == rows.size()
			and str(headless_copy.get("text", "")) == clean_text,
		"copy_headless"
	) and copy_ok
	copy_ok = _check(
		str(menu._settings_status.text) == en_i18n.t(
			"base.ui.menu.settings.conflicts.export.copy_clipboard_unavailable",
			{"rows": en_i18n.format_int(rows.size())}
		)
			and menu.keybind_conflicts_export_last_announcement_kind() == "copy"
			and str(menu.keybind_conflicts_export_snapshot()["status"]).length()
				<= STATUS_LIMIT
			and str(menu.keybind_conflicts_export_snapshot()["live"]).length()
				<= LIVE_LIMIT,
		"copy_headless_status"
	) and copy_ok
	_clipboard.clear()
	_clipboard_accept = true
	var seam_copy: Dictionary = menu.copy_keybind_conflicts_export(
		Callable(self, "_record_clipboard")
	)
	copy_ok = _check(
		bool(seam_copy.get("ok", false))
			and str(seam_copy.get("status", "")) == "copied"
			and bool(seam_copy.get("clipboard", false))
			and bool(seam_copy.get("written", false))
			and _clipboard == [clean_text]
			and str(menu._settings_status.text) == en_i18n.t(
				"base.ui.menu.settings.conflicts.export.copied",
				{"rows": en_i18n.format_int(rows.size())}
			),
		"copy_seam"
	) and copy_ok
	_clipboard_accept = false
	var refused_copy: Dictionary = menu.copy_keybind_conflicts_export(
		Callable(self, "_record_clipboard")
	)
	copy_ok = _check(
		bool(refused_copy.get("ok", false))
			and str(refused_copy.get("status", "")) == "unavailable"
			and str(refused_copy.get("reason", "")) == "refused"
			and not bool(refused_copy.get("clipboard", true))
			and _clipboard.size() == 2
			and str(refused_copy.get("text", "")) == clean_text,
		"copy_seam_refused"
	) and copy_ok
	_clipboard_accept = true

	# --- export: atomic, overwrite, directory target ------------------------
	var bindings_before_export := str(InputBindings.snapshot())
	menu.keybind_conflicts_set_export_dir(EXPORT_DIR)
	var export_rel: String = menu.keybind_conflicts_export_path()
	var export_abs := ProjectSettings.globalize_path(export_rel)
	export_ok = _check(
		export_rel == EXPORT_DIR.path_join("keybind_conflicts.tsv")
			and export_abs.is_absolute_path(),
		"export_path"
	) and export_ok
	var export_before: int = menu.keybind_conflicts_export_requests()
	var exported: Dictionary = menu.export_keybind_conflicts_tsv()
	export_ok = _check(
		menu.keybind_conflicts_export_requests() == export_before + 1
			and bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == rows.size()
			and int(exported.get("bytes", -1))
				== clean_text.to_utf8_buffer().size()
			and str(exported.get("path", "")) == export_abs
			and str(exported.get("text", "")) == clean_text
			and FileAccess.file_exists(export_rel)
			and _read_text(export_rel) == clean_text
			and not FileAccess.file_exists(export_abs + ".tmp")
			and str(
				menu.keybind_conflicts_export_snapshot()["last_export_path"]
			) == export_abs
			and str(
				menu.keybind_conflicts_export_snapshot()["last_exported_text"]
			) == clean_text,
		"export_result"
	) and export_ok
	export_ok = _check(
		_write_text(export_rel, "sentinel")
			and _read_text(export_rel) == "sentinel",
		"overwrite_fixture"
	) and export_ok
	var overwritten: Dictionary = menu.export_keybind_conflicts_tsv()
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and _read_text(export_rel) == clean_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export_overwrite"
	) and export_ok
	var dir_target: Dictionary = menu.export_keybind_conflicts_tsv(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")).ends_with("/keybind_conflicts.tsv")
			and _read_text(export_rel) == clean_text,
		"export_directory_target"
	) and export_ok

	# --- IO failure never clobbers ------------------------------------------
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(FAILURE_DIR)
	)
	var blocker := FAILURE_DIR.path_join("blocker")
	_write_text(blocker, "not a directory")
	var io_refused: Dictionary = menu.export_keybind_conflicts_tsv(
		blocker.path_join("keybind_conflicts.tsv")
	)
	export_ok = _check(
		not bool(io_refused.get("ok", true))
			and str(io_refused.get("status", "")) == "failed"
			and not str(io_refused.get("error", "")).is_empty()
			and not bool(io_refused.get("written", true))
			and _read_text(blocker) == "not a directory"
			and _read_text(export_rel) == clean_text,
		"export_io_refused"
	) and export_ok
	readonly_ok = _check(
		bindings_before_export == str(InputBindings.snapshot()),
		"readonly_bindings"
	) and readonly_ok

	# --- bounds -------------------------------------------------------------
	menu.keybind_conflicts_set_export_bounds(1, 1048576)
	bounds_ok = _check(
		menu.keybind_conflicts_export_within_bounds()
			and not KeybindConflicts.export_within_bounds(
				multi, en_i18n, 1, 1048576
			),
		"bounds_row_edge"
	) and bounds_ok
	menu.keybind_conflicts_set_export_bounds(1, 10)
	bounds_ok = _check(
		not menu.keybind_conflicts_export_within_bounds()
			and str(menu.export_keybind_conflicts_tsv().get("status", ""))
				== "too_large"
			and _read_text(export_rel) == clean_text,
		"bounds_byte_refused"
	) and bounds_ok
	menu.keybind_conflicts_set_export_bounds(0, 0)
	bounds_ok = _check(
		menu.keybind_conflicts_export_limits() == {
			"rows": 1024, "bytes": 1048576,
		}
			and menu.keybind_conflicts_export_within_bounds(),
		"bounds_restored"
	) and bounds_ok

	# --- escape -------------------------------------------------------------
	var escaped := KeybindConflicts.tsv_escape("a\tb\nc\rd\\e\"f")
	escape_ok = _check(
		escaped.begins_with("\"")
			and escaped.ends_with("\"")
			and escaped.contains("\t")
			and escaped.contains("\n")
			and escaped.contains("\r")
			and escaped.contains("\\\\")
			and escaped.contains("\"\"")
			and KeybindConflicts.tsv_escape("plain") == "plain",
		"escape_fields"
	) and escape_ok
	var formatted := KeybindConflicts.format_tsv(
		["A", "B"],
		[["x\ty", "line\nbreak"], ["back\\slash", "quote\"here"]]
	)
	escape_ok = _check(
		formatted == (
			"A\tB\n"
			+ "\"x\ty\"\t\"line\nbreak\"\n"
			+ "back\\\\slash\t\"quote\"\"here\"\n"
		),
		"escape_format"
	) and escape_ok

	# --- missing values -----------------------------------------------------
	var synthetic := [{
		"slot": "", "kind": "unknown", "code": 0, "mod": "none",
		"a": "unknown_action", "b": "forward", "contexts": [],
	}]
	var missing_stats: Dictionary = KeybindConflicts.export_stats(
		KeybindConflicts.live_bindings(), en_i18n, synthetic
	)
	var missing_row: Array = missing_stats.get("rows", [[]])[0]
	var missing_text := str(missing_row[COL_MISSING])
	missing_ok = _check(
		(missing_row as Array).size() == COL_COUNT
			and str(missing_row[COL_ACTION]) == "unknown_action"
			and str(missing_row[COL_LABEL]) == "—"
			and str(missing_row[COL_BINDING]) == "—"
			and str(missing_row[COL_CONTEXTS]) == "—"
			and str(missing_row[COL_KIND]) == "—"
			and int(missing_stats.get("missing", 0)) == 1
			and missing_text.contains("No action label")
			and missing_text.contains("No binding")
			and missing_text.contains("Unknown binding kind")
			and missing_text.contains("No shared context"),
		"missing_reasons"
	) and missing_ok

	# --- empty model --------------------------------------------------------
	var empty_target := EXPORT_DIR.path_join("empty.tsv")
	var empty_copy: Dictionary = KeybindConflicts.copy_tsv(
		KeybindConflicts.default_bindings(), en_i18n, Callable()
	)
	var empty_export: Dictionary = KeybindConflicts.export_tsv(
		empty_target, KeybindConflicts.default_bindings(), en_i18n
	)
	empty_ok = _check(
		KeybindConflicts.export_build_text(
			KeybindConflicts.default_bindings(), en_i18n
		).is_empty()
			and KeybindConflicts.export_rows(
				KeybindConflicts.default_bindings(), en_i18n
			).is_empty()
			and not KeybindConflicts.export_within_bounds(
				KeybindConflicts.default_bindings(), en_i18n
			)
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and not bool(empty_copy.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and not FileAccess.file_exists(empty_target),
		"empty_model"
	) and empty_ok
	# A transiently empty panel refuses with the empty status before refresh.
	InputBindings.reset_defaults()
	var transient_copy: Dictionary = menu.copy_keybind_conflicts_export()
	empty_ok = _check(
		str(transient_copy.get("status", "")) == "empty"
			and str(menu._settings_status.text)
				== en_i18n.t(
					"base.ui.menu.settings.conflicts.export.copy_empty"
				),
		"empty_panel_refused"
	) and empty_ok
	menu._refresh_conflicts()
	await get_tree().process_frame
	empty_ok = _check(
		not menu._settings_conflicts.visible
			and not menu._settings_conflicts_export_row.visible
			and not menu._conflicts_open,
		"empty_panel_hidden"
	) and empty_ok

	# --- unavailable + hidden refusals --------------------------------------
	_write_conflict_fixture(fixture_path)
	InputBindings.load_bindings(fixture_path)
	menu._refresh_conflicts()
	menu._on_conflicts_pressed()
	await get_tree().process_frame
	menu.keybind_conflicts_set_export_unavailable_for_smoke(true)
	var unavailable_copy: Dictionary = menu.copy_keybind_conflicts_export()
	var unavailable_export: Dictionary = menu.export_keybind_conflicts_tsv()
	empty_ok = _check(
		str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(menu._settings_status.text) == en_i18n.t(
				"base.ui.menu.settings.conflicts.export.export_unavailable"
			)
			and _read_text(export_rel) == clean_text,
		"unavailable_refused"
	) and empty_ok
	menu.keybind_conflicts_set_export_unavailable_for_smoke(false)
	var menu_was_visible: bool = menu.visible
	menu.visible = false
	var hidden_copy: Dictionary = menu.copy_keybind_conflicts_export()
	menu.visible = menu_was_visible
	empty_ok = _check(
		str(hidden_copy.get("status", "")) == "hidden"
			and _read_text(export_rel) == clean_text,
		"hidden_refused"
	) and empty_ok

	# --- focus/pad routing --------------------------------------------------
	focus_ok = _check(
		menu.keybind_conflicts_copy_button().focus_neighbor_left
			== menu.keybind_conflicts_export_button().get_path()
			and menu.keybind_conflicts_copy_button().focus_neighbor_right
			== menu.keybind_conflicts_export_button().get_path()
			and menu.keybind_conflicts_export_button().focus_neighbor_left
			== menu.keybind_conflicts_copy_button().get_path()
			and menu.keybind_conflicts_export_button().focus_neighbor_right
			== menu.keybind_conflicts_copy_button().get_path()
			and menu.keybind_conflicts_copy_button().focus_neighbor_top
			== menu._settings_conflicts.get_path()
			and menu._settings_conflicts.focus_neighbor_bottom
			== menu.keybind_conflicts_copy_button().get_path()
			and menu.keybind_conflicts_copy_button().focus_neighbor_bottom
			== menu._conflicts_sort.get_path()
			and menu.keybind_conflicts_export_button().focus_neighbor_bottom
			== menu._conflicts_sort.get_path()
			and menu._conflicts_sort.focus_neighbor_top
			== menu.keybind_conflicts_export_button().get_path()
			and menu._conflicts_sort.focus_neighbor_bottom
			== menu._first_conflict_reset().get_path(),
		"focus_wiring"
	) and focus_ok
	menu.keybind_conflicts_copy_button().grab_focus()
	await get_tree().process_frame
	focus_ok = _check(
		menu.keybind_conflicts_copy_button().has_focus()
			and menu._ring_target == menu.keybind_conflicts_copy_button(),
		"focus_copy"
	) and focus_ok
	var pad_copy_before: int = menu.keybind_conflicts_copy_requests()
	pad_ok = _check(
		menu.keybind_conflicts_handle_pad("ui_right")
			and menu.keybind_conflicts_export_button().has_focus()
			and menu._ring_target == menu.keybind_conflicts_export_button()
			and menu.keybind_conflicts_handle_pad("ui_left")
			and menu.keybind_conflicts_copy_button().has_focus(),
		"pad_pair_switch"
	) and pad_ok
	pad_ok = _check(
		menu.keybind_conflicts_handle_pad("ui_accept")
			and menu.keybind_conflicts_copy_requests() == pad_copy_before + 1
			and menu.keybind_conflicts_copy_button().has_focus()
			and str(
				menu.keybind_conflicts_export_snapshot()["last_copied_text"]
			) == clean_text,
		"pad_accept_copy"
	) and pad_ok
	menu.keybind_conflicts_export_button().grab_focus()
	await get_tree().process_frame
	var pad_export_before: int = menu.keybind_conflicts_export_requests()
	pad_ok = _check(
		menu.keybind_conflicts_handle_pad("ui_accept")
			and menu.keybind_conflicts_export_requests() == pad_export_before + 1
			and menu.keybind_conflicts_export_button().has_focus()
			and _read_text(export_rel) == clean_text,
		"pad_accept_export"
	) and pad_ok
	menu.keybind_conflicts_copy_button().grab_focus()
	await get_tree().process_frame
	var ctrl_before: int = menu.keybind_conflicts_copy_requests()
	menu._unhandled_input(_key(KEY_C, true))
	pad_ok = _check(
		menu.keybind_conflicts_copy_requests() == ctrl_before + 1,
		"ctrl_c_copy"
	) and pad_ok

	# --- DE + EN/DE keys + pseudo bounds ------------------------------------
	menu._apply_locale("de")
	await get_tree().process_frame
	var de_text: String = menu.keybind_conflicts_export_text()
	i18n_ok = _check(
		menu.keybind_conflicts_export_columns() == DE_COLUMNS
			and menu.keybind_conflicts_copy_button().text == de_i18n.t(
				"base.ui.menu.settings.conflicts.export.copy"
			)
			and menu.keybind_conflicts_export_button().text == de_i18n.t(
				"base.ui.menu.settings.conflicts.export.export"
			)
			and de_text.begins_with("# Tastenkonflikte — ")
			and not de_text.contains("!base.ui."),
		"i18n_de"
	) and i18n_ok
	menu._apply_locale("en")
	await get_tree().process_frame
	var keys_ok := true
	var pseudo_table := {}
	var all_keys: Array = EXPORT_I18N_KEYS.duplicate()
	for column_id in KeybindConflicts.EXPORT_COLUMN_IDS:
		all_keys.append(
			"base.ui.menu.settings.conflicts.export.column." + str(column_id)
		)
	for raw_key in all_keys:
		var key := str(raw_key)
		var en_text := en_i18n.t(key)
		var de_value := de_i18n.t(key)
		if en_i18n.has_key(key, "en") == false or de_i18n.has_key(key, "de") == false:
			keys_ok = false
		var is_column := key.begins_with(
			"base.ui.menu.settings.conflicts.export.column."
		)
		if en_text.is_empty() or de_value.is_empty() \
				or en_text.begins_with("!") or de_value.begins_with("!") \
				or (
					not is_column
					and not SHARED_EN_DE_KEYS.has(key)
					and en_text == de_value
				):
			keys_ok = false
		var pseudo := _pseudo_text(en_text)
		var limit := 240 if key.contains(".a11y.") else 120
		if pseudo.length() > limit:
			keys_ok = false
		pseudo_table[key] = pseudo
	i18n_ok = _check(keys_ok, "i18n_en_de_keys") and i18n_ok
	menu._i18n.set_override_table(pseudo_table)
	menu._apply_locale("en")
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = menu.accessibility_snapshot()
	i18n_ok = _check(
		menu.keybind_conflicts_copy_button().text.begins_with("«")
			and menu.keybind_conflicts_export_button().text.begins_with("«")
			and menu.keybind_conflicts_copy_button().text.length() <= 120
			and menu.keybind_conflicts_export_button().text.length() <= 120
			and _a11y_bounded(pseudo_snapshot)
			and not menu.keybind_conflicts_export_text().contains("!base.ui.")
			and str(menu.keybind_conflicts_export_snapshot()["status"]).length()
				<= STATUS_LIMIT
			and str(menu.keybind_conflicts_export_snapshot()["live"]).length()
				<= LIVE_LIMIT,
		"i18n_pseudo_bounds"
	) and i18n_ok
	menu._i18n.set_override_table({})
	menu._apply_locale("en")
	await get_tree().process_frame

	# --- readonly cleanup ---------------------------------------------------
	var bindings_after := str(InputBindings.snapshot())
	menu._on_settings_cancel()
	await get_tree().process_frame
	menu.queue_free()
	await get_tree().process_frame
	_remove_tree(ProjectSettings.globalize_path(EXPORT_DIR))
	_remove_tree(ProjectSettings.globalize_path(FAILURE_DIR))
	var settings_after: PackedByteArray = (
		FileAccess.get_file_as_bytes(settings_path)
		if FileAccess.file_exists(settings_path) else PackedByteArray()
	)
	readonly_ok = _check(
		bindings_after == str(InputBindings.snapshot())
			and FileAccess.file_exists(settings_path) == settings_existed
			and settings_after == settings_bytes
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(EXPORT_DIR)
			),
		"readonly_cleanup"
	) and readonly_ok
	InputBindings.reset_defaults()
	_remove_tree(ProjectSettings.globalize_path(fixture_path.get_base_dir()))

	var ok := (
		copy_ok and export_ok and full_ok and order_ok and escape_ok
		and missing_ok and empty_ok and bounds_ok and focus_ok and pad_ok
		and i18n_ok and readonly_ok and _failures.is_empty()
	)
	print(
		(
			"KEYBIND_CONFLICTS_EXPORT status=%s checks=%d copy=1 export=1 "
			+ "full=1 order=1 escape=1 missing=1 empty=1 bounds=1 focus=1 "
			+ "pad=1 i18n=1 readonly=1"
		) % ["ok" if ok else "error", _checks]
	)
	for failure in _failures:
		print("KEYBIND_CONFLICTS_EXPORT_FAIL ", failure)
	get_tree().quit(0 if ok else 1)
