extends Node

## Headless contract for the blueprint editor Library popup's **Copy hash**
## action (docs/98 §22e).
##
## Boots the real `editor.tscn` against an isolated `--library-root` and drives
## the real popup button/input/gamepad seams:
##   - focusable Copy hash in the popup action row, visible only while open and
##     disabled with a valid focus fallback on empty/missing/closed selection;
##   - exact full hash copy (no name/path/extra text) for the highlighted row,
##     click and focused Enter/Space/A plus Ctrl+C, and gamepad A;
##   - headless clipboard recording plus honest localized unavailable status;
##   - polite bounded live/status announcements, EN/DE parity and pseudo a11y
##     bounds;
##   - unchanged library files, thumbnails, volume, selection, history, and
##     config (copying is read-only).
##
## Prints:
##   EDITOR_LIBRARY_COPY_HASH status=ok checks=<n> copy=1 hash=1 empty=1
##     focus=1 pad=1 i18n=1 readonly=1

const EditorScene = preload("res://editor.tscn")
const EditorI18n = preload("res://editor_i18n.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const COPY_KEYS := [
	"base.editor.library.copy_hash",
	"base.editor.library.copy_hash_tooltip",
	"base.editor.library.copy_hash_a11y",
	"base.editor.library.copy_hash_copied",
	"base.editor.library.copy_hash_recorded",
	"base.editor.library.copy_hash_empty",
	"base.editor.library.copy_hash_none",
	"base.editor.library.status_a11y",
]

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _editor


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _frames(count: int = 1) -> void:
	for _index in count:
		await get_tree().process_frame


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _key(code: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	event.pressed = true
	return event


func _accent(text: String) -> String:
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(ch, ch))
	return out


func _pseudo(text: String) -> String:
	var body := ""
	var last := 0
	var regex := RegEx.new()
	regex.compile("\\{[A-Za-z0-9_]+\\}")
	for match in regex.search_all(text):
		body += _accent(text.substr(last, match.get_start() - last))
		body += match.get_string()
		last = match.get_end()
	body += _accent(text.substr(last))
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _tree_state(root: String) -> Dictionary:
	var state := {}
	if not DirAccess.dir_exists_absolute(root):
		return state
	var stack: Array[String] = [root]
	while not stack.is_empty():
		var current: String = stack.pop_back()
		var directory := DirAccess.open(current)
		if directory == null:
			continue
		for name in directory.get_directories():
			stack.append(current.path_join(name))
		for name in directory.get_files():
			var path := current.path_join(name)
			state[path] = FileAccess.get_file_as_bytes(path)
	return state


func _run() -> void:
	_editor = EditorScene.instantiate()
	add_child(_editor)
	await _frames(2)
	if _editor._onboarding != null and _editor._onboarding.is_open():
		_editor._onboarding.close()
		await _frames(1)
	if _editor._objectives != null and _editor._objectives.is_open():
		_editor._objectives.close()
		await _frames(1)
	_editor._i18n.set_override_table({})
	_editor._i18n.set_direction_override("")
	_editor._i18n.set_locale("en")
	_editor._apply_locale(false)
	await _frames(1)

	var i18n := EditorI18n.new()
	_check(i18n.missing_keys("en", "de").is_empty()
		and i18n.missing_keys("de", "en").is_empty(), "i18n.parity")
	for key in COPY_KEYS:
		_check(i18n.has_key(str(key), "en") and i18n.has_key(str(key), "de"),
			"i18n.key_" + str(key))

	var copy_button: Button = _editor._library_copy_button
	var popup: PanelContainer = _editor._library_popup
	_check(copy_button != null and copy_button == popup.get_meta("copy"),
		"ui.copy_button_exists")
	if copy_button == null:
		_report("setup")
		return
	var export_button := popup.get_meta("export") as Button
	var repair_button := popup.get_meta("repair") as Button
	var delete_button := popup.get_meta("delete") as Button
	var refresh_button := popup.get_meta("refresh") as Button
	var close_button := popup.get_meta("close") as Button
	_check(copy_button.get_parent() is HBoxContainer
		and copy_button.get_parent() == export_button.get_parent()
		and copy_button.get_parent() == repair_button.get_parent(),
		"ui.action_row")
	_check(copy_button.get_index() > repair_button.get_index()
		and copy_button.get_index() < export_button.get_index(),
		"ui.action_order")
	_check(not copy_button.focus_neighbor_left.is_empty()
		and not copy_button.focus_neighbor_right.is_empty()
		and copy_button.focus_mode == Control.FOCUS_ALL,
		"ui.focus_neighbors")

	var root := str(_editor._library_root)
	var base_dir := OS.get_user_data_dir()
	var empty_root := base_dir.path_join("editor_library_copy_hash_empty")
	DirAccess.make_dir_recursive_absolute(empty_root)

	# --- empty library: visible while open, disabled, valid fallback --------
	_check(not copy_button.visible and copy_button.disabled, "empty.closed_initial")
	_editor._open_library_popup()
	await _frames(1)
	_check(_editor._library_popup_open and popup.visible, "empty.popup_open")
	_check(_editor._library_popup_list.get_child_count() == 0, "empty.rows")
	_check(copy_button.visible and copy_button.disabled, "empty.visible_disabled")
	_check(copy_button.focus_mode == Control.FOCUS_ALL, "empty.focus_mode")
	var empty_fallback: Control = _editor._library_focus_fallback()
	_check(empty_fallback != null and empty_fallback.is_inside_tree()
		and empty_fallback.visible, "empty.focus_fallback")
	var requests_before: int = int(_editor._copy_requests)
	var empty_result: Dictionary = _editor.copy_library_hash()
	_check(int(_editor._copy_requests) == requests_before + 1, "empty.click_recorded")
	_check(str(empty_result.get("status", "")) == "empty"
		and not bool(empty_result.get("ok", true))
		and str(empty_result.get("text", "x")).is_empty()
		and str(empty_result.get("reason", "")) == "empty"
		and _editor._last_copied_hash == "",
		"empty.result")
	_check(_editor._library_popup_status.text
			== _editor._i18n.t("base.editor.library.copy_hash_empty")
		and _editor._library_popup_status.accessibility_live
			== _editor.A11Y_LIVE_POLITE
		and _editor._library_popup_status.accessibility_description.length()
			<= A11Y_STATUS_LIMIT,
		"empty.status_live")
	_editor._close_library_popup()
	await _frames(1)
	_check(not copy_button.visible and copy_button.disabled, "empty.closed")
	requests_before = int(_editor._copy_requests)
	var closed_result: Dictionary = _editor.copy_library_hash()
	_check(int(_editor._copy_requests) == requests_before + 1
		and str(closed_result.get("status", "")) == "closed"
		and not bool(closed_result.get("ok", true))
		and _editor._last_copied_hash == "",
		"empty.closed_result")

	# --- seed two packages through the normal save + library path -----------
	_editor._library_enabled = true
	var source := ProjectSettings.globalize_path(
		"user://editor_library_copy_hash_source")
	DirAccess.make_dir_recursive_absolute(source)
	for old in DirAccess.get_files_at(source):
		if old.ends_with(".tsbp"):
			DirAccess.remove_absolute(source.path_join(old))
	_editor._core.editor_clear()
	_editor._core.editor_fill_box(0, 0, 0, 5, 1, 5, 1)
	_editor._blueprint_name.text = "Copy One"
	_check(_editor._save_blueprint(source.path_join("one.tsbp")), "seed.save_one")
	_editor._core.editor_set_voxel(7, 1, 7, 2)
	_editor._blueprint_name.text = "Copy Two"
	_check(_editor._save_blueprint(source.path_join("two.tsbp")), "seed.save_two")
	_editor._open_library_popup()
	await _frames(1)
	_check(_editor._library_popup_list.get_child_count() == 2, "seed.rows")
	var visible: Array = _editor._library_visible_hashes()
	var first_hash := str(visible[0]) if visible.size() > 0 else ""
	var second_hash := str(visible[1]) if visible.size() > 1 else ""
	_check(first_hash.begins_with("blake3:") and first_hash.length() == 71
		and second_hash.begins_with("blake3:") and second_hash != first_hash,
		"seed.hashes")
	var first_row: Button = _editor._library_popup_list.get_child(0)
	_check(first_row != null and str(first_row.get_meta("hash", "")) == first_hash,
		"seed.row_meta")

	# Snapshot everything copying must not touch.
	var tree_before: Dictionary = _tree_state(base_dir)
	var stats_before: Dictionary = _editor._core.editor_volume_stats()
	var history_before: int = _editor._history.size()
	var redo_before: int = _editor._redo.size()
	var name_before: String = _editor._blueprint_name.text
	var author_before: String = _editor._blueprint_author.text
	var tags_before: String = _editor._blueprint_tags.text
	var root_before: String = _editor._library_root
	var enabled_before: bool = _editor._library_enabled

	# --- highlighted row: visible/enabled, exact full-hash copy -------------
	_editor._select_library_row(first_hash)
	await _frames(1)
	_check(copy_button.visible and not copy_button.disabled, "copy.visible_enabled")
	_check(copy_button.text == "Copy hash", "copy.label_en")
	_check(not copy_button.tooltip_text.is_empty(), "copy.tooltip")
	_check(not copy_button.accessibility_name.is_empty()
		and copy_button.accessibility_name.length() <= A11Y_NAME_LIMIT
		and not copy_button.accessibility_description.is_empty()
		and copy_button.accessibility_description.length() <= A11Y_DESC_LIMIT
		and _pseudo(copy_button.accessibility_name).length() <= A11Y_NAME_LIMIT
		and _pseudo(copy_button.accessibility_description).length()
			<= A11Y_DESC_LIMIT,
		"copy.a11y_bounds_en")
	var sel_before: int = _editor._library_selection
	var selected_before: String = str(_editor._library_selected_hash)
	var marked_before: Array = _editor._library_marked.duplicate()
	requests_before = int(_editor._copy_requests)
	copy_button.pressed.emit()
	_check(int(_editor._copy_requests) == requests_before + 1, "copy.click_requests")
	var result: Dictionary = _editor._last_copy_result
	_check(_editor._last_copied_hash == first_hash, "copy.click_exact")
	_check(bool(result.get("ok", false))
		and str(result.get("status", "")) == "unavailable"
		and str(result.get("reason", "")) == "headless"
		and str(result.get("hash", "")) == first_hash
		and str(result.get("text", "")) == first_hash
		and not bool(result.get("written", true))
		and not bool(result.get("clipboard", true)),
		"copy.headless_result")
	_check(str(result.get("text", "")).length() == first_hash.length()
		and not str(result.get("text", "")).contains("Copy")
		and not str(result.get("text", "")).contains("/")
		and not str(result.get("text", "")).contains(OS.get_user_data_dir()),
		"copy.no_extra_text")
	_check(_editor._library_popup_status.text
			== _editor._i18n.t("base.editor.library.copy_hash_recorded")
		and _editor._library_popup_status.accessibility_live
			== _editor.A11Y_LIVE_POLITE
		and not _editor._library_popup_status.accessibility_name.is_empty()
		and _editor._library_popup_status.accessibility_name.length()
			<= A11Y_NAME_LIMIT
		and _editor._library_popup_status.accessibility_description.length()
			<= A11Y_STATUS_LIMIT,
		"copy.status_live")
	_check(_editor._library_selection == sel_before
		and _editor._library_selected_hash == selected_before
		and _editor._library_marked == marked_before,
		"copy.selection_unchanged")

	# Highlighted second row copies its own exact full hash.
	_editor._select_library_row(second_hash)
	await _frames(1)
	_check(_editor._library_copy_target_hash() == second_hash, "copy.second_target")
	requests_before = int(_editor._copy_requests)
	copy_button.pressed.emit()
	_check(int(_editor._copy_requests) == requests_before + 1
		and _editor._last_copied_hash == second_hash
		and str(_editor._last_copy_result.get("text", "")) == second_hash,
		"copy.second_exact")

	# --- focus + keyboard activation ----------------------------------------
	_editor._select_library_row(first_hash)
	await _frames(1)
	copy_button.grab_focus()
	await _frames(1)
	_check(copy_button.has_focus(), "focus.copy_focused")
	requests_before = int(_editor._copy_requests)
	_editor._unhandled_input(_key(KEY_ENTER))
	_check(int(_editor._copy_requests) == requests_before + 1
		and _editor._last_copied_hash == first_hash, "focus.enter")
	requests_before = int(_editor._copy_requests)
	_editor._unhandled_input(_key(KEY_SPACE))
	_check(int(_editor._copy_requests) == requests_before + 1
		and _editor._last_copied_hash == first_hash, "focus.space")
	requests_before = int(_editor._copy_requests)
	_editor._unhandled_input(_key(KEY_A))
	_check(int(_editor._copy_requests) == requests_before + 1
		and _editor._last_copied_hash == first_hash, "focus.a")
	requests_before = int(_editor._copy_requests)
	_editor._unhandled_input(_key(KEY_C, true))
	_check(int(_editor._copy_requests) == requests_before + 1
		and _editor._last_copied_hash == first_hash, "focus.ctrl_c")
	_check(_editor._library_popup_open and _editor._library_selected_hash == first_hash
		and copy_button.has_focus(), "focus.stays_open")
	# Focus ring: left/right walk the action row and wrap back to Copy hash.
	_check(_editor._library_focus_action_step(1), "focus.ring_step")
	_check(export_button.has_focus(), "focus.ring_right_export")
	_check(_editor._library_focus_action_step(-1), "focus.ring_back")
	_check(copy_button.has_focus(), "focus.ring_back_copy")

	# --- gamepad: A on focused Copy hash, row behavior preserved ------------
	requests_before = int(_editor._copy_requests)
	var pad: Dictionary = _editor.gamepad_action("ui_accept")
	_check(int(_editor._copy_requests) == requests_before + 1
		and _editor._last_copied_hash == first_hash
		and str(pad.get("dialog", "")) == "library"
		and _editor._library_popup_open,
		"pad.accept_copy")
	_check(_editor.gamepad_action("ui_left")
		and repair_button.has_focus(), "pad.left_ring")
	_check(_editor.gamepad_action("ui_right")
		and copy_button.has_focus(), "pad.right_ring")
	requests_before = int(_editor._copy_requests)
	_editor.gamepad_action("ui_accept")
	_check(int(_editor._copy_requests) == requests_before + 1
		and _editor._last_copied_hash == first_hash, "pad.accept_copy_again")
	# Row-focused pad behavior preserved: Down moves highlight, Right is no-op.
	_editor._highlight_library_row()
	await _frames(1)
	var selection_before_pad: int = int(_editor._library_selection)
	var main_focus_before: String = str(_editor.gamepad_snapshot().get("focus", ""))
	_editor.gamepad_action("ui_down")
	var selection_after_down: int = int(_editor._library_selection)
	_check(selection_after_down
			== posmod(selection_before_pad + 1, _editor._library_row_count()),
		"pad.row_down")
	var target_after_down: String = str(
		_editor._library_visible_hashes()[selection_after_down])
	_check(_editor._library_copy_target_hash() == target_after_down,
		"pad.row_copy_target")
	_editor.gamepad_action("ui_right")
	_check(int(_editor._library_selection) == selection_after_down
		and str(_editor.gamepad_snapshot().get("focus", "")) == main_focus_before,
		"pad.row_right_noop")
	_editor.gamepad_action("ui_up")
	_check(int(_editor._library_selection) == selection_before_pad,
		"pad.row_up")

	# --- empty/missing focus fallback while open ----------------------------
	_editor._select_library_row(first_hash)
	await _frames(1)
	copy_button.grab_focus()
	await _frames(1)
	_check(copy_button.has_focus(), "fallback.focused_valid")
	_editor._library_root = empty_root
	_editor._refresh_library_popup()
	await _frames(1)
	_check(copy_button.visible and copy_button.disabled, "fallback.empty_disabled")
	_check(not copy_button.has_focus(), "fallback.copy_released")
	var fallback: Control = _editor._library_focus_fallback()
	_check(fallback != null and fallback.is_inside_tree()
		and fallback.visible and fallback != copy_button,
		"fallback.valid_target")
	_check((close_button.has_focus() or first_row.has_focus()
			or _editor._library_button.has_focus()),
		"fallback.focus_moved")
	var preserved_hash: String = str(_editor._last_copied_hash)
	requests_before = int(_editor._copy_requests)
	var missing_result: Dictionary = _editor.copy_library_hash()
	_check(int(_editor._copy_requests) == requests_before + 1
		and str(missing_result.get("status", "")) == "empty"
		and not bool(missing_result.get("ok", true))
		and _editor._last_copied_hash == preserved_hash
		and _editor._library_popup_status.text
			== _editor._i18n.t("base.editor.library.copy_hash_empty"),
		"fallback.empty_copy_refused")
	_editor._library_root = root
	_editor._refresh_library_popup()
	await _frames(1)
	_editor._select_library_row(first_hash)
	await _frames(1)
	_check(copy_button.visible and not copy_button.disabled, "fallback.restored")

	# --- EN/DE labels, unavailable status, pseudo a11y bounds ---------------
	var en_text: String = copy_button.text
	var en_tooltip: String = copy_button.tooltip_text
	var en_name: String = copy_button.accessibility_name
	var en_desc: String = copy_button.accessibility_description
	_editor._i18n.set_locale("de")
	_editor._apply_locale(false)
	await _frames(1)
	_editor._select_library_row(first_hash)
	await _frames(1)
	_check(copy_button.text != en_text and copy_button.text == "Hash kopieren",
		"i18n.de_label")
	_check(copy_button.tooltip_text != en_tooltip, "i18n.de_tooltip")
	_check(copy_button.accessibility_name != en_name
		and copy_button.accessibility_name.length() <= A11Y_NAME_LIMIT
		and copy_button.accessibility_description != en_desc
		and copy_button.accessibility_description.length() <= A11Y_DESC_LIMIT
		and _pseudo(copy_button.accessibility_name).length() <= A11Y_NAME_LIMIT
		and _pseudo(copy_button.accessibility_description).length()
			<= A11Y_DESC_LIMIT,
		"i18n.de_a11y_bounds")
	copy_button.pressed.emit()
	_check(_editor._last_copied_hash == first_hash
		and _editor._library_popup_status.text
			== _editor._i18n.t("base.editor.library.copy_hash_recorded")
		and _editor._library_popup_status.text != "Clipboard unavailable; hash recorded."
		and _editor._library_popup_status.accessibility_live
			== _editor.A11Y_LIVE_POLITE
		and _editor._library_popup_status.accessibility_description.length()
			<= A11Y_STATUS_LIMIT,
		"i18n.de_status")
	_check(_editor._i18n.t("base.editor.library.copy_hash_empty")
			!= "No package hash to copy."
		and _editor._i18n.t("base.editor.library.copy_hash_none")
			!= "Select a package first."
		and _editor._i18n.t("base.editor.library.copy_hash_copied")
			!= "Hash copied.",
		"i18n.de_messages")
	var de_status_applied: bool = false
	_editor._library_root = empty_root
	_editor._refresh_library_popup()
	await _frames(1)
	_editor.copy_library_hash()
	de_status_applied = _editor._library_popup_status.text \
		== _editor._i18n.t("base.editor.library.copy_hash_empty")
	_editor._library_root = root
	_editor._refresh_library_popup()
	await _frames(1)
	_editor._select_library_row(first_hash)
	await _frames(1)
	_check(de_status_applied, "i18n.de_empty_status")
	_editor._i18n.set_locale("en")
	_editor._apply_locale(false)
	await _frames(1)
	_editor._select_library_row(first_hash)
	await _frames(1)

	# --- readonly: files, thumbnails, config, volume, history unchanged -----
	var tree_after: Dictionary = _tree_state(base_dir)
	_check(tree_after == tree_before, "readonly.files")
	var stats_after: Dictionary = _editor._core.editor_volume_stats()
	_check(int(stats_after.get("solid_voxels", -1))
			== int(stats_before.get("solid_voxels", -2))
		and int(stats_after.get("last_mesh_quads", -1))
			== int(stats_before.get("last_mesh_quads", -2)),
		"readonly.volume")
	_check(_editor._history.size() == history_before
		and _editor._redo.size() == redo_before,
		"readonly.history")
	_check(_editor._blueprint_name.text == name_before
		and _editor._blueprint_author.text == author_before
		and _editor._blueprint_tags.text == tags_before,
		"readonly.metadata")
	_check(_editor._library_root == root_before
		and _editor._library_enabled == enabled_before,
		"readonly.config")
	# Selection is unchanged by the copy action itself.
	_editor._select_library_row(first_hash)
	await _frames(1)
	sel_before = int(_editor._library_selection)
	selected_before = str(_editor._library_selected_hash)
	marked_before = _editor._library_marked.duplicate()
	var stats_click_before: Dictionary = _editor._core.editor_volume_stats()
	copy_button.pressed.emit()
	_check(int(_editor._library_selection) == sel_before
		and _editor._library_selected_hash == selected_before
		and _editor._library_marked == marked_before
		and int(_editor._core.editor_volume_stats().get("solid_voxels", -1))
			== int(stats_click_before.get("solid_voxels", -2)),
		"readonly.click_selection_volume")

	_editor._close_library_popup()
	if _failures.is_empty():
		_report("")
	else:
		_report(str(_failures[0]))


func _report(problem: String) -> void:
	if problem.is_empty():
		print("EDITOR_LIBRARY_COPY_HASH status=ok checks=%d copy=1 hash=1 empty=1 focus=1 pad=1 i18n=1 readonly=1" % _checks)
		get_tree().quit(0)
	else:
		push_error("Editor library copy hash smoke failed: %s (%s)" % [
			problem, ", ".join(_failures)])
		print("EDITOR_LIBRARY_COPY_HASH status=error checks=%d problem=%s" % [
			_checks, problem])
		get_tree().quit(1)
