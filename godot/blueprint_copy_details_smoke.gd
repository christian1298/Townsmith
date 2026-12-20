extends Control

## Headless contract for the standalone read-only blueprint browser's
## **Copy details** action and its unchanged **Copy hash** shortcuts.
##
## Drives a real `blueprint_browser.gd` instance (`test_mode`) over a temp
## content-addressed library with one clean package, one package declaring
## present/missing mod and resource-pack dependencies, and a written preview
## for only one of them. Covers:
##   - exact localized multi-line summary (name, id, full hash, size,
##     footprint, bounds, preview state, dependency markers/prefixes, preview
##     activation readiness/blockers/definitions-added);
##   - absent fields use `—` and absent dependencies use the explicit none line;
##   - copy is visible/enabled only with a selected package and details;
##   - click and focused Enter/Space/A, Ctrl+Shift+C, Ctrl+C/Y hash shortcuts,
##     filter focus rules, and D-pad focus/accept;
##   - status line + polite bounded live announcement for success/empty/
##     no-selection/clipboard-unavailable (headless records exact text);
##   - EN/DE strings, RTL layout mirroring, pseudo-expanded a11y bounds;
##   - no library/thumbnail/world mutation and unchanged hash copy contract.
##
## Success marker:
##   BLUEPRINT_COPY_DETAILS status=ok checks=<n> copy=1 details=1 deps=1
##     blockers=1 ready=1 empty=1 focus=1 pad=1 i18n=1 readonly=1

const BlueprintBrowser = preload("res://blueprint_browser.gd")
const MpPlacementUi = preload("res://mp_placement_ui.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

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
	var base := OS.get_user_data_dir().path_join("blueprint_copy_details_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var library_root := base.path_join("library")
	var empty_root := base.path_join("empty")
	DirAccess.make_dir_recursive_absolute(library_root)
	DirAccess.make_dir_recursive_absolute(empty_root)

	_browser = BlueprintBrowser.new()
	_browser.test_mode = true
	_browser.name = "BlueprintBrowser"
	add_child(_browser)
	await get_tree().process_frame

	var core = _browser._core
	_check(core != null and core.create_editor_volume(5, 3, 5), "fixture.volume")
	var alpha_path := base.path_join("alpha.tsbp")
	var deps_path := base.path_join("deps.tsbp")
	_check(_save_package(core, alpha_path, "local:cd_alpha", "Copy Alpha", 9, 2, 1), "fixture.alpha_save")
	_check(_save_package(core, deps_path, "local:cd_deps", "Copy Deps", 12, 3, 2), "fixture.deps_save")
	var insert_alpha: Dictionary = core.blueprint_library_insert(library_root, alpha_path)
	_check(bool(insert_alpha.get("ok", false)), "fixture.alpha_insert")
	var mods := PackedStringArray(["local:cd_alpha", "mymod", "zzz_missing"])
	var packs := PackedStringArray()
	var save_deps: Dictionary = core.editor_save_blueprint_with_dependencies(
		deps_path, "local:cd_deps", "Copy Deps", mods, packs
	)
	_check(bool(save_deps.get("ok", false)), "fixture.deps_resave")
	var insert_deps: Dictionary = core.blueprint_library_insert_with_dependencies(
		library_root, deps_path, mods
	)
	_check(bool(insert_deps.get("ok", false)), "fixture.deps_insert")

	_browser._root_edit.text = library_root
	_browser._refresh()
	var alpha_hash := ""
	var deps_hash := ""
	for entry in _browser._entries:
		if str(entry.get("name", "")) == "Copy Alpha":
			alpha_hash = str(entry.get("hash", ""))
		elif str(entry.get("name", "")) == "Copy Deps":
			deps_hash = str(entry.get("hash", ""))
	_check(not alpha_hash.is_empty() and not deps_hash.is_empty(), "fixture.hashes")
	var alpha_entry: Dictionary = _browser._find_entry(alpha_hash)
	var deps_entry: Dictionary = _browser._find_entry(deps_hash)
	_check(not alpha_entry.is_empty() and not deps_entry.is_empty(), "fixture.entries")

	# Write one fixture thumbnail for alpha so the summary covers both explicit
	# preview states without adding an error state for the other package.
	var thumb_dir := base.path_join("thumbnails")
	DirAccess.make_dir_recursive_absolute(thumb_dir)
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.8, 0.35, 0.2))
	var alpha_thumb := thumb_dir.path_join(
		alpha_hash.trim_prefix(MpPlacementUi.BLUEPRINT_HASH_PREFIX) + ".png"
	)
	_check(image.save_png(alpha_thumb) == OK, "fixture.thumbnail")
	_browser._refresh()
	alpha_entry = _browser._find_entry(alpha_hash)
	deps_entry = _browser._find_entry(deps_hash)
	_browser._select_hash(alpha_hash)
	await get_tree().process_frame

	# Snapshot every fixture file (library packages and thumbnail) before any
	# copy action; copy details must leave all of it byte-identical.
	var tree_before := _tree_state(base)
	var summary_before: Dictionary = core.blueprint_library_summary(library_root)

	# --- selected package: exact EN details summary + copy seam ------------
	var expected_alpha := _expected_alpha_en(alpha_entry)
	_check(_browser._copy_details_button != null, "ui.button_exists")
	_check(
		_browser._copy_details_button.visible
			and not _browser._copy_details_button.disabled
			and _browser._copy_details_button.focus_mode == Control.FOCUS_ALL
			and _browser._copy_details_button.text == "Copy details",
		"ui.button_visible_enabled"
	)
	_check(
		_browser._copy_details_button.get_parent().get_class() == "HBoxContainer"
			and _browser._copy_button.get_parent() == _browser._copy_details_button.get_parent(),
		"ui.action_row"
	)
	_check(
		_browser.details_summary_text() == expected_alpha,
		"details.summary_exact"
	)
	var expected_alpha_lines := expected_alpha.split("\n")
	_check(
		expected_alpha_lines.size() == 13
			and expected_alpha_lines[0] == "Name: Copy Alpha"
			and expected_alpha_lines[1] == "Id: local:cd_alpha"
			and expected_alpha_lines[2] == "Hash: %s" % alpha_hash
			and expected_alpha_lines[6] == "Preview: Thumbnail loaded."
			and expected_alpha_lines[7] == "Dependencies: none"
			and expected_alpha_lines[9] == "Preview activation"
			and expected_alpha_lines[10] == "Ready to activate. Activation is not enabled in this build."
			and expected_alpha_lines[11] == "Would add 1 definition(s):"
			and expected_alpha_lines[12] == "  blueprint: local:cd_alpha",
		"details.summary_fields_order"
	)
	_check(
		not expected_alpha.contains("/") and not expected_alpha.contains(base)
			and not expected_alpha.contains("res://") and not expected_alpha.contains("user://"),
		"details.no_paths"
	)

	var details_req := int(_browser._copy_details_requests)
	var copy_req := int(_browser._copy_requests)
	_browser._copy_details_button.pressed.emit()
	_check(_browser._copy_details_requests == details_req + 1, "copy.click_requests")
	_check(_browser._copy_requests == copy_req, "copy.click_does_not_hash")
	var result: Dictionary = _browser._last_copy_details_result
	_check(
		bool(result.get("ok", false))
			and str(result.get("status", "")) == "unavailable"
			and str(result.get("reason", "")) == "headless"
			and str(result.get("text", "")) == expected_alpha
			and not bool(result.get("written", true))
			and not bool(result.get("clipboard", true)),
		"copy.headless_result"
	)
	_check(
		_browser._last_copied_details == expected_alpha
			and _browser._message_label.text == "Clipboard unavailable; details recorded."
			and _browser._message_label.text.length() <= A11Y_STATUS_LIMIT
			and _browser._message_label.accessibility_live == _browser.A11Y_LIVE_POLITE
			and _browser._message_label.accessibility_description.length() <= A11Y_DESC_LIMIT,
		"copy.status_live"
	)
	_check(
		_browser._copy_details_message("copied") == "Details copied."
			and _browser._copy_details_message("unavailable")
				== "Clipboard unavailable; details recorded."
			and _browser._copy_details_message("empty") == "No package details to copy."
			and _browser._copy_details_message("none") == "Select a package first.",
		"copy.message_cases"
	)

	# --- dependency package: markers/prefixes, blockers, adds --------------
	_browser._select_hash(deps_hash)
	await get_tree().process_frame
	var expected_deps := _expected_deps_en(deps_entry)
	_check(_browser._copy_details_button.visible and not _browser._copy_details_button.disabled, "deps.button_visible")
	_check(_browser._details_summary_for_entry(deps_entry) == expected_deps, "deps.summary_exact")
	_check(
		expected_deps.contains("Dependencies:\n  local:cd_alpha · present\n  mymod · missing\n  zzz_missing · missing\n")
			and expected_deps.contains("Preview: No preview available.")
			and expected_deps.contains("Activation blocked (2):")
			and expected_deps.contains("  mymod · missing dependency (deps.missing)")
			and expected_deps.contains("  zzz_missing · missing dependency (deps.missing)")
			and expected_deps.contains("Would add 1 definition(s):\n  blueprint: local:cd_deps"),
		"deps.markers_blockers_adds"
	)
	_check(
		expected_deps.find("local:cd_alpha · present") < expected_deps.find("mymod · missing")
			and expected_deps.find("mymod · missing") < expected_deps.find("zzz_missing · missing")
			and expected_deps.find("mymod · missing dependency") < expected_deps.find("zzz_missing · missing dependency"),
		"deps.deterministic_order"
	)
	_browser.copy_selected_details()
	_check(
		_browser._last_copied_details == expected_deps
			and _browser._last_copy_details_result.get("hash", "") == deps_hash
			and _browser._message_label.text == "Clipboard unavailable; details recorded.",
		"deps.copy_exact"
	)

	# --- absent fields/dependencies use explicit missing values ------------
	var synthetic_hash := "blake3:" + "0".repeat(64)
	var synthetic := {"hash": synthetic_hash}
	_browser._entries.append(synthetic)
	_browser._select_hash(synthetic_hash)
	await get_tree().process_frame
	var expected_missing := (
		"Name: —\nId: —\nHash: %s\nSize: —\nFootprint: —\nBounds: —\n"
		+ "Preview: No preview available.\nDependencies: none\n\n"
		+ "Preview activation\n"
		+ "Ready to activate. Activation is not enabled in this build.\n"
		+ "Would add no definitions."
	) % synthetic_hash
	_check(_browser._copy_details_button.visible and not _browser._copy_details_button.disabled, "missing.button_visible")
	_check(_browser.details_summary_text() == expected_missing, "missing.summary_exact")
	_browser.copy_selected_details()
	_check(_browser._last_copied_details == expected_missing, "missing.copy_exact")
	var partial_dep := {
		"hash": synthetic_hash,
		"dependencies": [
			{"id": "orphan"},
			{"kind": "resource_pack", "id": "mypack:hud", "present": true},
		],
	}
	var partial_summary: String = _browser._details_summary_for_entry(partial_dep)
	_check(
		partial_summary.contains("Dependencies:\n  orphan · missing\n  pack:mypack:hud · present\n"),
		"missing.dependency_defaults_and_prefix"
	)
	_browser._entries.erase(synthetic)
	_browser._refresh()

	# --- keyboard/focus/click: details vs hash shortcuts --------------------
	_browser._select_hash(alpha_hash)
	await get_tree().process_frame
	_browser._copy_details_button.grab_focus()
	await get_tree().process_frame
	_check(_browser._copy_details_button.has_focus(), "focus.details_focused")
	details_req = int(_browser._copy_details_requests)
	copy_req = int(_browser._copy_requests)
	_check(
		_browser._handle_key_event(_key(KEY_ENTER))
			and _browser._copy_details_requests == details_req + 1
			and _browser._copy_requests == copy_req,
		"focus.enter_details"
	)
	details_req = int(_browser._copy_details_requests)
	_check(
		_browser._handle_key_event(_key(KEY_SPACE))
			and _browser._copy_details_requests == details_req + 1
			and _browser._copy_requests == copy_req,
		"focus.space_details"
	)
	details_req = int(_browser._copy_details_requests)
	_check(
		_browser._handle_key_event(_key(KEY_A))
			and _browser._copy_details_requests == details_req + 1
			and _browser._copy_requests == copy_req,
		"focus.a_details"
	)
	# Hash shortcuts still work while the details action holds focus.
	_browser._last_copied_hash = ""
	copy_req = int(_browser._copy_requests)
	details_req = int(_browser._copy_details_requests)
	_check(
		_browser._handle_key_event(_key(KEY_Y))
			and _browser._copy_requests == copy_req + 1
			and _browser._last_copied_hash == alpha_hash
			and _browser._copy_details_requests == details_req,
		"focus.y_hash"
	)
	_browser._last_copied_hash = ""
	# Ctrl+C copies the hash; Ctrl+Shift+C copies the details summary.
	var hash_before := int(_browser._copy_requests)
	var details_before_hash := int(_browser._copy_details_requests)
	_check(
		_browser._handle_key_event(_key(KEY_C, true))
			and _browser._copy_requests == hash_before + 1
			and _browser._last_copied_hash == alpha_hash
			and _browser._copy_details_requests == details_before_hash,
		"focus.ctrl_c_hash"
	)
	var details_before2 := int(_browser._copy_details_requests)
	_check(
		_browser._handle_key_event(_key(KEY_C, true, true))
			and _browser._copy_details_requests == details_before2 + 1
			and _browser._last_copied_details == expected_alpha,
		"focus.ctrl_shift_c_details"
	)
	# Copy hash button focused: Enter/Space/A still activate hash copy.
	_browser._copy_button.grab_focus()
	await get_tree().process_frame
	_check(_browser._copy_button.has_focus(), "focus.hash_focused")
	_browser._last_copied_hash = ""
	copy_req = int(_browser._copy_requests)
	_check(
		_browser._handle_key_event(_key(KEY_ENTER))
			and _browser._copy_requests == copy_req + 1
			and _browser._last_copied_hash == alpha_hash,
		"focus.hash_enter"
	)
	# List focus rules stay unchanged: Enter is read-only, Y/Ctrl+C hash,
	# Ctrl+Shift+C details. Filter focus leaves Ctrl+Shift+C to the field.
	_browser._focus_list()
	await get_tree().process_frame
	_check(not _browser._copy_details_button.has_focus() and _browser._list.has_focus(), "focus.list_focus")
	_browser._handle_key_event(_key(KEY_ENTER))
	_check(_browser._message_label.text == _browser._t("message_readonly"), "focus.list_enter_readonly")
	copy_req = int(_browser._copy_requests)
	details_req = int(_browser._copy_details_requests)
	_check(
		_browser._handle_key_event(_key(KEY_Y))
			and _browser._copy_requests == copy_req + 1
			and _browser._copy_details_requests == details_req,
		"focus.list_y_hash"
	)
	var copy_before_list := int(_browser._copy_requests)
	var details_before_list := int(_browser._copy_details_requests)
	_check(
		_browser._handle_key_event(_key(KEY_C, true, true))
			and _browser._copy_details_requests == details_before_list + 1
			and _browser._copy_requests == copy_before_list,
		"focus.list_ctrl_shift_c_details"
	)
	_browser._focus_filter()
	await get_tree().process_frame
	var copy_before_filter := int(_browser._copy_requests)
	var details_before_filter := int(_browser._copy_details_requests)
	_check(
		not _browser._handle_key_event(_key(KEY_C, true, true))
			and _browser._copy_requests == copy_before_filter
			and _browser._copy_details_requests == details_before_filter,
		"focus.filter_ctrl_shift_c_ignored"
	)
	_check(
		not _browser._handle_key_event(_key(KEY_Y))
			and _browser._copy_requests == copy_before_filter,
		"focus.filter_y_ignored"
	)
	_browser._focus_list()
	await get_tree().process_frame

	# --- pad: focus swap between actions and A activates focused action -----
	_browser._copy_details_button.grab_focus()
	await get_tree().process_frame
	_check(_browser.handle_pad("ui_left") and _browser._copy_button.has_focus(), "pad.left_to_hash")
	_browser._last_copied_hash = ""
	copy_req = int(_browser._copy_requests)
	_check(
		_browser.handle_pad("ui_accept")
			and _browser._copy_requests == copy_req + 1
			and _browser._last_copied_hash == alpha_hash,
		"pad.accept_hash"
	)
	_check(_browser.handle_pad("ui_right") and _browser._copy_details_button.has_focus(), "pad.right_to_details")
	details_req = int(_browser._copy_details_requests)
	_check(
		_browser.handle_pad("ui_accept")
			and _browser._copy_details_requests == details_req + 1
			and _browser._last_copied_details == expected_alpha,
		"pad.accept_details"
	)
	_check(not _browser.handle_pad("ui_cancel"), "pad.cancel_passthrough")
	_browser._focus_list()
	_check(not _browser.handle_pad("ui_accept"), "pad.list_passthrough")

	# --- locale, RTL, pseudo/a11y bounds ------------------------------------
	_browser._set_locale("de")
	_browser._select_hash(alpha_hash)
	await get_tree().process_frame
	_check(_browser._copy_details_button.text == "Details kopieren", "i18n.de_button")
	_check(_browser._keys_hint_label.text != _browser.STRINGS["en"]["keys_hint"], "i18n.de_hint")
	var de_alpha := _expected_alpha_de(alpha_entry)
	_check(_browser.details_summary_text() == de_alpha, "i18n.de_summary_exact")
	_browser.copy_selected_details()
	_check(
		_browser._last_copied_details == de_alpha
			and _browser._message_label.text == "Zwischenablage nicht verfügbar; Details erfasst.",
		"i18n.de_copy_message"
	)
	_check(
		_browser._copy_details_message("copied") == "Details kopiert."
			and _browser._copy_details_message("empty") == "Keine Paketdetails zum Kopieren."
			and _browser._copy_details_message("none") == "Zuerst ein Paket auswählen.",
		"i18n.de_message_cases"
	)
	_browser._select_hash(deps_hash)
	await get_tree().process_frame
	_check(
		_browser.details_summary_text().contains("Abhängigkeiten:\n  local:cd_alpha · vorhanden\n  mymod · fehlt\n  zzz_missing · fehlt\n")
			and _browser.details_summary_text().contains("Aktivierung blockiert (2):"),
		"i18n.de_deps_summary"
	)
	_browser._set_locale("en")
	_browser._select_hash(alpha_hash)
	await get_tree().process_frame

	# EN/DE key parity and non-empty values for the local table.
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
	# Pseudo-expanded localized strings stay within name/description/status caps.
	var pseudo_ok := true
	var pseudo_names: Array = [
		"a11y_copy_details_name", "copy_details", "a11y_message_name",
	]
	for key in pseudo_names:
		for locale in ["en", "de"]:
			if _pseudo_text(str(_browser.STRINGS[locale][key])).length() > A11Y_NAME_LIMIT:
				pseudo_ok = false
	var pseudo_descs: Array = [
		"a11y_copy_details_desc", "a11y_copy_desc", "a11y_message_desc",
		"a11y_keys_desc",
	]
	for key in pseudo_descs:
		for locale in ["en", "de"]:
			if _pseudo_text(str(_browser.STRINGS[locale][key])).length() > A11Y_DESC_LIMIT:
				pseudo_ok = false
	for key in [
		"message_copy_details_copied", "message_copy_details_no_clipboard",
		"message_copy_details_empty", "message_copy_none", "message_copied",
	]:
		for locale in ["en", "de"]:
			if _pseudo_text(str(_browser.STRINGS[locale][key])).length() > A11Y_STATUS_LIMIT:
				pseudo_ok = false
	var long_pseudo := "«" + _pseudo_text("Long expanded pseudo details status ").repeat(8) + "»"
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
	_browser._set_message(_browser._t("message_copied"), false)
	# Action/a11y controls all carry bounded non-empty names/descriptions.
	var controls: Array = [
		_browser._copy_button, _browser._copy_details_button,
		_browser._message_label, _browser._title_label, _browser._list,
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
	_check(controls_ok, "i18n.a11y_controls_bounds")
	# RTL mirroring through UiDirection, restored to LTR.
	_browser.apply_direction("rtl")
	_check(
		_browser.layout_direction == Control.LAYOUT_DIRECTION_RTL
			and _browser.is_layout_rtl()
			and _browser._copy_details_button.get_parent().is_layout_rtl(),
		"i18n.rtl_mirror"
	)
	_browser.apply_direction("ltr")
	_check(
		_browser.layout_direction == Control.LAYOUT_DIRECTION_LTR
			and not _browser.is_layout_rtl(),
		"i18n.rtl_restore"
	)

	# --- empty library and no-selection refusals ----------------------------
	_browser._root_edit.text = empty_root
	_browser._refresh()
	await get_tree().process_frame
	_check(
		_browser._entries.is_empty()
			and not _browser._copy_details_button.visible
			and _browser._copy_details_button.disabled,
		"empty.actions_hidden"
	)
	_check(
		_browser._copy_details_button.focus_mode == Control.FOCUS_NONE
			and not _browser._copy_details_button.has_focus(),
		"empty.not_focusable"
	)
	var kept_details: String = _browser._last_copied_details
	details_req = int(_browser._copy_details_requests)
	var empty_result: Dictionary = _browser.copy_selected_details()
	_check(_browser._copy_details_requests == details_req + 1, "empty.requests")
	_check(
		not bool(empty_result.get("ok", true))
			and str(empty_result.get("status", "")) == "empty"
			and str(empty_result.get("reason", "")) == "empty"
			and str(empty_result.get("text", "x")).is_empty()
			and _browser._last_copied_details == kept_details
			and _browser._message_label.text == "No package details to copy."
			and _browser._message_label.accessibility_live == _browser.A11Y_LIVE_POLITE,
		"empty.result_status"
	)
	var empty_hash_result: Dictionary = _browser.copy_selected_hash()
	_check(
		not bool(empty_hash_result.get("ok", true))
			and _browser._message_label.text == _browser._t("message_copy_none"),
		"empty.hash_refused"
	)

	_browser._root_edit.text = library_root
	_browser._set_filter("")
	_browser._refresh()
	_browser._set_filter("no-such-package")
	await get_tree().process_frame
	_check(
		not _browser._entries.is_empty()
			and _browser._selected_hash.is_empty()
			and not _browser._copy_details_button.visible
			and _browser._copy_details_button.disabled,
		"none.selection_cleared"
	)
	kept_details = _browser._last_copied_details
	details_req = int(_browser._copy_details_requests)
	var none_result: Dictionary = _browser.copy_selected_details()
	_check(
		not bool(none_result.get("ok", true))
			and str(none_result.get("status", "")) == "none"
			and str(none_result.get("reason", "")) == "none"
			and str(none_result.get("text", "x")).is_empty()
			and _browser._last_copied_details == kept_details
			and _browser._message_label.text == "Select a package first."
			and _browser._message_label.accessibility_live == _browser.A11Y_LIVE_POLITE,
		"none.result_status"
	)
	_check(_browser._copy_requests > 0, "hash.requests_preserved")
	_browser._set_filter("")
	_browser._select_hash(alpha_hash)
	await get_tree().process_frame
	_check(_browser._copy_details_button.visible and not _browser._copy_details_button.disabled, "restore.actions_visible")

	# --- read-only: library, thumbnails, and summary checksums unchanged ----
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
			and _browser._selected_hash == alpha_hash
			and _browser._last_copied_hash == alpha_hash,
		"readonly.browser_state"
	)

	_remove_tree(base)
	if _failures.is_empty():
		print(
			"BLUEPRINT_COPY_DETAILS status=ok checks=%d copy=1 details=1 deps=1 blockers=1 ready=1 empty=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	print(
		"BLUEPRINT_COPY_DETAILS status=failed checks=%d failures=%s"
		% [_checks, ",".join(_failures)]
	)
	push_error("Blueprint copy details smoke failed: " + ",".join(_failures))
	get_tree().quit(1)


func _expected_alpha_en(entry: Dictionary) -> String:
	var hash := str(entry.get("hash", ""))
	var footprint: Array = entry.get("footprint_m", [0.0, 0.0])
	var bounds: Array = entry.get("bounds_m", [0.0, 0.0, 0.0])
	var i18n = _browser._i18n
	return (
		"Name: Copy Alpha\n"
		+ "Id: local:cd_alpha\n"
		+ "Hash: %s\n"
		+ "Size: %s B\n"
		+ "Footprint: %s × %s m\n"
		+ "Bounds: %s × %s × %s m\n"
		+ "Preview: Thumbnail loaded.\n"
		+ "Dependencies: none\n"
		+ "\n"
		+ "Preview activation\n"
		+ "Ready to activate. Activation is not enabled in this build.\n"
		+ "Would add 1 definition(s):\n"
		+ "  blueprint: local:cd_alpha"
	) % [
		hash,
		i18n.format_int(int(entry.get("bytes", 0))),
		i18n.format_float(float(footprint[0]), 1),
		i18n.format_float(float(footprint[1]), 1),
		i18n.format_float(float(bounds[0]), 1),
		i18n.format_float(float(bounds[1]), 1),
		i18n.format_float(float(bounds[2]), 1),
	]


func _expected_alpha_de(entry: Dictionary) -> String:
	var hash := str(entry.get("hash", ""))
	var footprint: Array = entry.get("footprint_m", [0.0, 0.0])
	var bounds: Array = entry.get("bounds_m", [0.0, 0.0, 0.0])
	var i18n = _browser._i18n
	return (
		"Name: Copy Alpha\n"
		+ "Kennung: local:cd_alpha\n"
		+ "Hash: %s\n"
		+ "Größe: %s B\n"
		+ "Grundfläche: %s × %s m\n"
		+ "Ausdehnung: %s × %s × %s m\n"
		+ "Vorschau: Miniatur geladen.\n"
		+ "Abhängigkeiten: keine\n"
		+ "\n"
		+ "Aktivierungsvorschau\n"
		+ "Bereit zur Aktivierung. Die Aktivierung ist in diesem Build nicht verfügbar.\n"
		+ "Würde 1 Definition(en) hinzufügen:\n"
		+ "  blueprint: local:cd_alpha"
	) % [
		hash,
		i18n.format_int(int(entry.get("bytes", 0))),
		i18n.format_float(float(footprint[0]), 1),
		i18n.format_float(float(footprint[1]), 1),
		i18n.format_float(float(bounds[0]), 1),
		i18n.format_float(float(bounds[1]), 1),
		i18n.format_float(float(bounds[2]), 1),
	]


func _expected_deps_en(entry: Dictionary) -> String:
	var hash := str(entry.get("hash", ""))
	var footprint: Array = entry.get("footprint_m", [0.0, 0.0])
	var bounds: Array = entry.get("bounds_m", [0.0, 0.0, 0.0])
	var i18n = _browser._i18n
	return (
		"Name: Copy Deps\n"
		+ "Id: local:cd_deps\n"
		+ "Hash: %s\n"
		+ "Size: %s B\n"
		+ "Footprint: %s × %s m\n"
		+ "Bounds: %s × %s × %s m\n"
		+ "Preview: No preview available.\n"
		+ "Dependencies:\n"
		+ "  local:cd_alpha · present\n"
		+ "  mymod · missing\n"
		+ "  zzz_missing · missing\n"
		+ "\n"
		+ "Preview activation\n"
		+ "Activation blocked (2):\n"
		+ "  mymod · missing dependency (deps.missing)\n"
		+ "  zzz_missing · missing dependency (deps.missing)\n"
		+ "Would add 1 definition(s):\n"
		+ "  blueprint: local:cd_deps"
	) % [
		hash,
		i18n.format_int(int(entry.get("bytes", 0))),
		i18n.format_float(float(footprint[0]), 1),
		i18n.format_float(float(footprint[1]), 1),
		i18n.format_float(float(bounds[0]), 1),
		i18n.format_float(float(bounds[1]), 1),
		i18n.format_float(float(bounds[2]), 1),
	]


func _save_package(
	core, path: String, id: String, name: String, size: int, height: int, material: int
) -> bool:
	if not core.editor_clear():
		return false
	if not core.editor_fill_box(0, 0, 0, size, height, size, material):
		return false
	var saved: Dictionary = core.editor_save_blueprint(path, id, name)
	return bool(saved.get("ok", false))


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
