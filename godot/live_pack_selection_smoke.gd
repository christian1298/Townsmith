extends Node

## Headless contract for the mod-manager live-pack single selection (Wave 105).
##
## Drives the real `mod_manager.tscn` against the real bridge
## `content_live_packs_json` with a temp mods root containing two valid packs
## and one invalid pack, an isolated profile (`--profile
## live_pack_selection_smoke`) and isolated XDG dirs. Covers:
## - catalog rows (None + valid + invalid disabled/refusal), accessible labels;
## - staging a valid pack, Cancel restoring, Apply persisting profile-locally
##   and activating the bridge live slot;
## - fresh panel reload reading the profile selection and applying it;
## - None clearing the persisted selection and bridge slot (base);
## - invalid/missing persisted selection refusal and no file mutation;
## - profile isolation (default settings sentinel untouched, mods.cfg absent);
## - focus ring / pad selection, RTL mirroring, Dark/Light/High-contrast role
##   replay, EN/DE labels and pseudo-expanded a11y bounds;
## - read-only world/mod save surfaces (no world save is created).
##
## Prints exactly one marker:
##   LIVE_PACK_SELECTION status=ok checks=<n> catalog=1 invalid=1 persist=1 cancel=1 clear=1 reload=1 refuse=1 profile=1 theme=1 rtl=1 focus=1 i18n=1 readonly=1

const ModManagerScene = preload("res://mod_manager.tscn")
const LivePackSelection = preload("res://live_pack_selection.gd")
const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Design = preload("res://ui_theme.gd")

const PROFILE := "live_pack_selection_smoke"

var _cfg := ""
var _mods_dir := ""
var _expected_valid := ["copper:age", "example:copper_age"]
var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _flags := {
	"catalog": false,
	"invalid": false,
	"persist": false,
	"cancel": false,
	"clear": false,
	"reload": false,
	"refuse": false,
	"profile": false,
	"theme": false,
	"rtl": false,
	"focus": false,
	"i18n": false,
	"browser": false,
	"readonly": false,
}


func _ready() -> void:
	_parse_args()
	get_window().size = Vector2i(1920, 1080)
	await get_tree().process_frame
	await _run()


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--mods-cfg" and index + 1 < args.size():
			index += 1
			_cfg = args[index]
		elif arg == "--mods-dir" and index + 1 < args.size():
			index += 1
			_mods_dir = args[index]
		index += 1


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _frames(count: int = 2) -> void:
	for _index in count:
		await get_tree().process_frame


func _make_panel():
	var panel = ModManagerScene.instantiate()
	panel.configure(true, _cfg)
	add_child(panel)
	panel.set_locale("en")
	return panel


func _free_panel(panel) -> void:
	if panel != null and is_instance_valid(panel):
		panel.free()


func _abs(path: String) -> String:
	return ProjectSettings.globalize_path(path)


func _file_exists(path: String) -> bool:
	return FileAccess.file_exists(_abs(path))


func _file_bytes(path: String) -> PackedByteArray:
	var absolute := _abs(path)
	if not FileAccess.file_exists(absolute):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(absolute)


func _stored_live(path: String) -> Dictionary:
	var absolute := _abs(path)
	if not FileAccess.file_exists(absolute):
		return {}
	var config := ConfigFile.new()
	if config.load(absolute) != OK:
		return {}
	return {
		"pack_id": str(config.get_value("live_pack", "pack_id", "")),
		"pack_dir": str(config.get_value("live_pack", "pack_dir", "")),
	}


func _bridge_live(panel) -> Dictionary:
	if panel == null or panel._core == null:
		return {}
	var raw = panel._core.live_content_json()
	var parsed = JSON.parse_string(str(raw))
	if not (parsed is Dictionary):
		return {}
	var live = (parsed as Dictionary).get("live", null)
	if live is Dictionary:
		return live
	return {}


func _row_texts(panel) -> Array:
	var out: Array = []
	for row in panel._live_rows:
		out.append(str(row.text) if row != null and is_instance_valid(row) else "")
	return out


func _invalid_row(panel):
	for index in panel._live_rows.size():
		var row = panel._live_rows[index]
		if row != null and is_instance_valid(row) and row.disabled:
			return row
	return null


func _pseudo_text(raw: String) -> String:
	var body := raw
	var target: int = maxi(raw.length() + 2, int(ceil(float(raw.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _run() -> void:
	var active_path: String = MenuSettings.active_settings_path()
	var default_abs: String = _abs("user://settings.cfg")
	var default_before := FileAccess.get_file_as_bytes(default_abs) if FileAccess.file_exists(default_abs) else PackedByteArray()
	_check(active_path.contains("/profiles/" + PROFILE + "/"), "profile.active_path")
	_check(not _file_exists(active_path), "setup.clean_profile")

	# --- catalog=1: None + valid entries + invalid refused/disabled ----------
	var panel = _make_panel()
	await _frames(2)
	panel.set_locale("en")
	var entries: Array = panel.live_entries()
	_check(entries.size() == 3, "catalog.entry_count=%d" % entries.size())
	var valid_ids: Array = []
	var invalid_entry: Dictionary = {}
	for entry in entries:
		if bool((entry as Dictionary).get("valid", false)) \
				and str((entry as Dictionary).get("status", "ok")) == "ok":
			valid_ids.append(str((entry as Dictionary).get("id", "")))
		else:
			invalid_entry = entry
	_check(valid_ids == _expected_valid, "catalog.valid_ids=%s" % str(valid_ids))
	_check(not invalid_entry.is_empty(), "catalog.invalid_entry")
	_check(panel.live_row_count() == 4, "catalog.row_count=%d" % panel.live_row_count())
	var texts: Array = _row_texts(panel)
	var rows_ok: bool = texts.size() == 4
	var joined_parts := PackedStringArray()
	for text_value in texts:
		joined_parts.append(str(text_value))
	var joined := "\n".join(joined_parts)
	for token in ["None (base)", "copper:age", "0.1.0", "namespace copper", "11 definitions", "materials", "example:copper_age"]:
		rows_ok = rows_ok and joined.contains(token)
	_check(rows_ok, "catalog.row_text")
	_check(str(invalid_entry.get("id", "")) == "bad:pack", "catalog.invalid_id")
	var invalid_row = _invalid_row(panel)
	_check(invalid_row != null, "catalog.invalid_row_disabled")
	var invalid_code := str(invalid_entry.get("code", ""))
	_check(not invalid_code.is_empty(), "catalog.invalid_code")
	if invalid_row != null:
		_check(str(invalid_row.text).contains("bad:pack"), "catalog.invalid_text_id")
		_check(str(invalid_row.text).contains("Invalid"), "catalog.invalid_text_word")
		_check(str(invalid_row.text).contains(invalid_code), "catalog.invalid_text_code")
		_check(invalid_row.focus_mode == Control.FOCUS_NONE, "catalog.invalid_not_focusable")
		_check(str(invalid_row.accessibility_name).contains("invalid"), "catalog.invalid_a11y_name")
		_check(not str(invalid_row.accessibility_description).is_empty(), "catalog.invalid_a11y_desc")
	_check(panel.live_catalog_text().contains("2 valid"), "catalog.summary_valid")
	_check(panel.live_catalog_text().contains("1 invalid"), "catalog.summary_invalid")
	_check(panel.live_persisted_id() == "", "setup.base_persisted")
	_check(panel.live_selected_id() == "", "setup.base_selected")
	_check(panel.live_applied_id() == "", "setup.base_applied")
	_check(_bridge_live(panel).is_empty(), "setup.bridge_base")
	_check(panel.live_preview_text().contains("Base content"), "setup.preview_base")
	_check(not _file_exists(active_path), "setup.no_profile_write")
	var snap: Dictionary = panel.accessibility_snapshot()
	_check((snap["counts"]["unlabelled"] as Array).is_empty(), "catalog.a11y_labelled")
	_check(int(snap["counts"]["live_rows"]) == 4, "catalog.a11y_rows")
	_check(panel._a11y_no_leak(snap), "catalog.a11y_leak")
	_check(int(snap["counts"]["max_description"]) <= 200, "catalog.a11y_bound")
	_check(str(snap["entries"]["live_title"]["name"]) == "Live pack selection", "catalog.a11y_title")
	_check(str(snap["entries"]["live_status"]["live"]) == "polite", "catalog.a11y_live")
	_flags["catalog"] = true
	_flags["invalid"] = (
		invalid_row != null and not invalid_code.is_empty()
		and not invalid_entry.is_empty()
	)

	# --- browser=1: launch button, helper seam, a11y, focus -------------------
	var browser_ok := true
	var open_btn = panel.open_browser_button()
	browser_ok = _check(open_btn != null, "browser.button") and browser_ok
	if open_btn != null:
		browser_ok = _check(
			open_btn.focus_mode == Control.FOCUS_ALL and open_btn.visible,
			"browser.button_focusable"
		) and browser_ok
		browser_ok = _check(
			open_btn.text == WorldI18n.new("en").t("base.ui.mod_live_pack.browser")
			and not str(open_btn.tooltip_text).is_empty()
			and not str(open_btn.tooltip_text).contains("!base.ui."),
			"browser.button_text_tooltip"
		) and browser_ok
		browser_ok = _check(
			ResourceLoader.exists("res://content_browser.tscn"),
			"browser.scene_exists"
		) and browser_ok
		var launched: Array = []
		var launch_cb = func(path: String) -> bool:
			launched.append(path)
			return true
		panel.set_browser_launch_callback(launch_cb)
		var launch_before: int = panel.browser_launch_requests()
		open_btn.pressed.emit()
		browser_ok = _check(
			panel.browser_launch_requests() == launch_before + 1,
			"browser.launch_once"
		) and browser_ok
		browser_ok = _check(
			launched == ["res://content_browser.tscn"]
			and panel.last_browser_launch() == "res://content_browser.tscn",
			"browser.launch_target"
		) and browser_ok
		panel._set_focus("open_browser")
		await _frames(1)
		browser_ok = _check(
			panel._focus == "open_browser"
			and panel.get_viewport().gui_get_focus_owner() == open_btn,
			"browser.focus_owner"
		) and browser_ok
		browser_ok = _check(
			panel._focus_label.text.contains("Content browser"),
			"browser.focus_label"
		) and browser_ok
		var accept_launch: Dictionary = panel.gamepad_action("ui_accept")
		browser_ok = _check(
			panel.browser_launch_requests() == launch_before + 2
			and str(accept_launch.get("focus", "")) == "open_browser",
			"browser.accept_launches"
		) and browser_ok
		var browser_a11y: Dictionary = panel.accessibility_snapshot()
		var browser_entry: Dictionary = (browser_a11y["entries"] as Dictionary).get(
			"open_browser", {}
		)
		browser_ok = _check(
			str(browser_entry.get("role", "")) == "button"
			and bool(browser_entry.get("reachable", false))
			and not str(browser_entry.get("name", "")).is_empty()
			and not str(browser_entry.get("description", "")).is_empty(),
			"browser.a11y"
		) and browser_ok
		browser_ok = _check(panel._a11y_no_leak(browser_a11y), "browser.a11y_no_leak") and browser_ok
		panel.set_browser_launch_callback(func(_path: String) -> bool: return false)
		var refused_launch: bool = panel.open_content_browser()
		browser_ok = _check(
			not refused_launch
			and panel.browser_launch_requests() == launch_before + 3,
			"browser.callback_refused"
		) and browser_ok
		panel.set_browser_launch_callback(launch_cb)
		panel._set_focus("list")

	# --- cancel=1: stage valid then Cancel restores persisted None ------------
	_check(panel.select_live_pack("copper:age"), "cancel.select")
	_check(panel.live_selected_id() == "copper:age", "cancel.staged_id")
	_check(not panel.live_preview_text().contains("Base content"), "cancel.preview_pack")
	_check(panel.live_preview_text().contains("copper:age"), "cancel.preview_pack_id")
	_check(panel.live_preview_text().contains("11 definitions"), "cancel.preview_pack_defs")
	_check(panel.live_preview_text().contains("3 materials"), "cancel.preview_pack_counts")
	_check(panel.live_preview_text().contains("blake3:"), "cancel.preview_pack_checksum")
	_check(_bridge_live(panel).is_empty(), "cancel.not_applied_yet")
	_check(panel.cancel_live_pack(), "cancel.action")
	_check(panel.live_selected_id() == "", "cancel.restored_id")
	_check(panel.live_persisted_id() == "", "cancel.restored_persisted")
	_check(panel.live_preview_text().contains("Base content"), "cancel.preview_restored")
	_check(not _file_exists(active_path), "cancel.no_write")
	_flags["cancel"] = not _file_exists(active_path) and panel.live_selected_id() == ""

	# --- persist=1: apply valid -> profile settings + bridge identity ---------
	_check(panel.select_live_pack("copper:age"), "persist.select")
	var apply_before: int = panel.live_apply_requests()
	_check(panel.apply_live_pack(), "persist.apply")
	_check(panel.live_apply_requests() == apply_before + 1, "persist.apply_count")
	_check(panel.live_apply_ok(), "persist.apply_ok")
	_check(_file_exists(active_path), "persist.file_exists")
	var stored: Dictionary = _stored_live(active_path)
	_check(str(stored.get("pack_id", "")) == "copper:age", "persist.file_id")
	_check(str(stored.get("pack_dir", "")) == _mods_dir, "persist.file_dir")
	_check(panel.live_persisted_id() == "copper:age", "persist.panel_id")
	_check(panel.live_applied_id() == "copper:age", "persist.applied_id")
	_check(panel.live_status_text().contains("Applied"), "persist.status")
	var live: Dictionary = _bridge_live(panel)
	_check(str(live.get("pack_id", "")) == "copper:age", "persist.bridge_id")
	_check(str(live.get("pack_version", "")) == "0.1.0", "persist.bridge_version")
	_check(int(live.get("definitions", -1)) == 11, "persist.bridge_definitions")
	_check(str(live.get("checksum", "")).begins_with("blake3:"), "persist.bridge_checksum")
	_check(not _file_exists(_cfg), "persist.mods_cfg_untouched")
	_check(not _file_exists("user://world_placement/world.json"), "persist.no_world_save")
	var applied_bytes := _file_bytes(active_path)
	_flags["persist"] = (
		str(stored.get("pack_id", "")) == "copper:age"
		and int(live.get("definitions", -1)) == 11
		and not _file_exists(_cfg)
	)

	# --- reload=1: fresh panel reads the profile selection + applies bridge ---
	var panel2 = _make_panel()
	await _frames(2)
	_check(panel2.live_persisted_id() == "copper:age", "reload.persisted")
	_check(panel2.live_selected_id() == "copper:age", "reload.staged")
	_check(panel2.live_applied_id() == "copper:age", "reload.applied")
	_check(panel2.live_preview_text().contains("copper:age"), "reload.preview")
	var live2: Dictionary = _bridge_live(panel2)
	_check(str(live2.get("pack_id", "")) == "copper:age", "reload.bridge_id")
	_check(int(live2.get("definitions", -1)) == 11, "reload.bridge_definitions")
	_check(_file_bytes(active_path) == applied_bytes, "reload.file_unchanged")
	_free_panel(panel2)
	_flags["reload"] = str(live2.get("pack_id", "")) == "copper:age"

	# --- clear=1: None clears persisted selection + bridge slot --------------
	_check(panel.select_live_none(), "clear.select_none")
	_check(panel.apply_live_pack(), "clear.apply")
	var cleared_stored: Dictionary = _stored_live(active_path)
	_check(str(cleared_stored.get("pack_id", "")) == "", "clear.file_id_empty")
	_check(str(cleared_stored.get("pack_dir", "")) == "", "clear.file_dir_empty")
	_check(panel.live_persisted_id() == "", "clear.persisted_empty")
	_check(panel.live_applied_id() == "", "clear.applied_empty")
	_check(_bridge_live(panel).is_empty(), "clear.bridge_null")
	_check(panel.live_preview_text().contains("Base content"), "clear.preview_base")
	var panel3 = _make_panel()
	await _frames(2)
	_check(panel3.live_persisted_id() == "", "clear.reload_persisted")
	_check(_bridge_live(panel3).is_empty(), "clear.reload_bridge")
	_free_panel(panel3)
	_flags["clear"] = _bridge_live(panel).is_empty() and panel.live_persisted_id() == ""

	# --- refuse=1: invalid pack row/API and persisted invalid selection ------
	_check(not panel.select_live_pack("bad:pack"), "refuse.select_invalid")
	_check(panel.live_selected_id() == "", "refuse.staged_unchanged")
	_check(not bool(panel.live_last_result().get("ok", true)), "refuse.last_result_false")
	_check(panel.live_status_text().contains("invalid"), "refuse.status_invalid")
	_check(not panel.select_live_pack("ghost:pack"), "refuse.select_missing")
	_check(panel.live_selected_id() == "", "refuse.missing_staged_unchanged")
	# Persist an invalid id directly (simulating a pack removed after selection).
	var saved_invalid: Dictionary = LivePackSelection.save_selection("bad:pack", _mods_dir, active_path)
	_check(bool(saved_invalid.get("ok", false)), "refuse.seed_invalid")
	var before_refuse_bytes := _file_bytes(active_path)
	var panel4 = _make_panel()
	await _frames(2)
	_check(panel4.live_persisted_id() == "bad:pack", "refuse.persisted_invalid")
	_check(panel4.live_applied_id() == "", "refuse.applied_empty")
	_check(panel4.live_preview_text().contains("refused"), "refuse.preview_refusal")
	_check(panel4.live_preview_text().contains(invalid_code), "refuse.preview_reason")
	_check(not panel4.apply_live_pack(), "refuse.apply_invalid")
	_check(_file_bytes(active_path) == before_refuse_bytes, "refuse.file_unchanged")
	_check(panel4.live_last_result().get("ok", true) == false, "refuse.apply_result")
	_check(panel4.select_live_pack("copper:age"), "refuse.recover_select")
	_check(panel4.apply_live_pack(), "refuse.recover_apply")
	_check(panel4.live_persisted_id() == "copper:age", "refuse.recovered_panel")
	_free_panel(panel4)
	# Re-read from disk to assert recovery persisted.
	_check(str(_stored_live(active_path).get("pack_id", "")) == "copper:age", "refuse.recovered_id")
	_flags["refuse"] = (
		str(_stored_live(active_path).get("pack_id", "")) == "copper:age"
		and panel.live_selected_id() == ""
	)

	# --- profile=1: profile-local file; default profile + mods.cfg untouched --
	_check(_abs(active_path) != default_abs, "profile.different_file")
	var default_after := FileAccess.get_file_as_bytes(default_abs) if FileAccess.file_exists(default_abs) else PackedByteArray()
	_check(default_after == default_before, "profile.default_untouched")
	_check(not _file_exists(_cfg), "profile.mods_cfg_absent")
	_flags["profile"] = default_after == default_before and not _file_exists(_cfg)

	# --- theme=1: Dark/Light/High-contrast role replay on live controls -------
	var ui_theme = get_node_or_null("/root/UiTheme")
	_check(ui_theme != null, "theme.autoload")
	if ui_theme != null:
		ui_theme.apply_mode(Design.MODE_DARK)
		await _frames(2)
		var dark_title: Color = panel._live_title.get_theme_color("font_color")
		var dark_preview: Color = panel._live_preview_label.get_theme_color("font_color")
		ui_theme.apply_mode(Design.MODE_LIGHT)
		await _frames(2)
		var light_title: Color = panel._live_title.get_theme_color("font_color")
		var light_preview: Color = panel._live_preview_label.get_theme_color("font_color")
		var light_ok: bool = (
			light_title == Design.LIGHT_TEXT
			and light_title != dark_title
			and light_preview == Design.LIGHT_TEXT
			and light_preview != dark_preview
		)
		ui_theme.apply_mode(Design.MODE_HIGH_CONTRAST)
		await _frames(2)
		var hc_title: Color = panel._live_title.get_theme_color("font_color")
		var hc_preview: Color = panel._live_preview_label.get_theme_color("font_color")
		var hc_ok: bool = (
			hc_title == Design.HC_TEXT
			and hc_title != light_title
			and hc_title != dark_title
			and hc_preview == Design.HC_TEXT
		)
		ui_theme.apply_mode(Design.MODE_DARK)
		await _frames(2)
		var restored_title: Color = panel._live_title.get_theme_color("font_color")
		_check(light_ok, "theme.light_replay")
		_check(hc_ok, "theme.high_contrast_replay")
		_check(restored_title == dark_title, "theme.dark_restore")
		_flags["theme"] = light_ok and hc_ok and restored_title == dark_title

	# --- rtl=1: new live controls mirror and data stays LTR -------------------
	panel.apply_direction("rtl")
	await _frames(2)
	var rtl_ok: bool = panel.layout_direction == Control.LAYOUT_DIRECTION_RTL
	rtl_ok = rtl_ok and panel._live_panel.is_layout_rtl()
	rtl_ok = rtl_ok and panel._live_apply_button.is_layout_rtl()
	rtl_ok = rtl_ok and panel._live_cancel_button.is_layout_rtl()
	rtl_ok = rtl_ok and panel._open_browser_button.is_layout_rtl()
	rtl_ok = rtl_ok and panel._open_browser_button.text_direction == Control.TEXT_DIRECTION_LTR
	rtl_ok = rtl_ok and panel._live_preview_label.text_direction == Control.TEXT_DIRECTION_LTR
	for row in panel._live_rows:
		rtl_ok = rtl_ok and row.is_layout_rtl()
		rtl_ok = rtl_ok and row.text_direction == Control.TEXT_DIRECTION_LTR
	_check(rtl_ok, "rtl.mirror")
	panel.apply_direction("ltr")
	await _frames(2)
	_check(panel.layout_direction == Control.LAYOUT_DIRECTION_LTR, "rtl.restore")
	_check(
		not panel._live_apply_button.is_layout_rtl()
		and not panel._open_browser_button.is_layout_rtl(),
		"rtl.restore_button"
	)
	_flags["rtl"] = rtl_ok and panel.layout_direction == Control.LAYOUT_DIRECTION_LTR

	# --- focus=1: ring includes live rows/apply/cancel; pad selection works ---
	panel._set_focus("reload")
	await _frames(1)
	var ring: Dictionary = panel.gamepad_action("ui_right")
	var focus_ok: bool = str(ring.get("focus", "")) == "live_pack"
	_check(focus_ok, "focus.right_live_pack")
	ring = panel.gamepad_action("ui_right")
	_check(str(ring.get("focus", "")) == "live_apply", "focus.right_live_apply")
	_check(panel.get_viewport().gui_get_focus_owner() == panel._live_apply_button, "focus.live_apply_owner")
	ring = panel.gamepad_action("ui_right")
	_check(str(ring.get("focus", "")) == "live_cancel", "focus.right_live_cancel")
	ring = panel.gamepad_action("ui_right")
	_check(str(ring.get("focus", "")) == "open_browser", "focus.right_open_browser")
	_check(
		panel.get_viewport().gui_get_focus_owner() == panel.open_browser_button(),
		"focus.open_browser_owner"
	)
	ring = panel.gamepad_action("ui_right")
	_check(str(ring.get("focus", "")) == "search", "focus.wrap_search")
	panel._set_focus("live_pack")
	await _frames(1)
	_check(panel.get_viewport().gui_get_focus_owner() == panel._live_rows[0], "focus.live_row_owner")
	var stepped: Dictionary = panel.gamepad_action("ui_down")
	_check(str(stepped.get("focus", "")) == "live_pack", "focus.step_live")
	_check(str(stepped.get("live_selected", "")) == "copper:age", "focus.step_selected")
	_check(panel.get_viewport().gui_get_focus_owner() == panel._live_rows[2], "focus.step_owner")
	# Step back to None so the visible state stays base for later checks.
	panel.gamepad_action("ui_up")
	_check(panel.live_selected_id() == "", "focus.step_back_none")
	# Keyboard/UI accept on live_pack selects the focused row.
	panel._set_focus("live_pack")
	panel.gamepad_action("ui_down")
	panel._on_live_row_pressed("copper:age")
	_check(panel.live_selected_id() == "copper:age", "focus.select_valid")
	panel._on_live_row_pressed("")
	_check(panel.live_selected_id() == "", "focus.select_none")
	_flags["focus"] = focus_ok and str(panel._focus) == "live_pack"

	# --- i18n=1: EN/DE labels differ; no key leaks; pseudo a11y bounds --------
	var en_title: String = str(panel._live_title.text)
	var en_browser_text: String = str(panel._open_browser_button.text)
	panel.set_locale("de")
	await _frames(2)
	var de_title: String = str(panel._live_title.text)
	var i18n_ok: bool = de_title != en_title and not de_title.contains("!base.ui.")
	i18n_ok = i18n_ok and panel._live_apply_button.text.contains("Live-Paket")
	i18n_ok = i18n_ok and panel._live_preview_label.text.contains("Basisinhalt")
	i18n_ok = i18n_ok and _row_texts(panel)[2].contains("Definitionen")
	i18n_ok = i18n_ok and panel._open_browser_button.text.contains("Inhaltsbrowser")
	i18n_ok = i18n_ok and str(panel._open_browser_button.text) != en_browser_text
	_check(i18n_ok, "i18n.de_labels")
	panel.set_locale("en")
	await _frames(2)
	_check(panel._live_title.text == en_title, "i18n.en_restore")
	var pseudo_table: Dictionary = {}
	var keys := [
		"title", "hint", "none", "row", "row_counts", "invalid", "row_invalid",
		"invalid_detail", "counts.primary", "counts.more", "preview.title",
		"preview.pack", "preview.base", "preview.refusal", "preview.checksum", "preview.definitions",
		"applied.title", "applied.base", "applied.pack", "applied.refused",
		"catalog.summary", "catalog.truncated", "catalog.empty", "catalog.error",
		"apply", "cancel", "status.idle", "status.staged_base",
		"status.staged_pack", "status.applied_base", "status.applied_pack",
		"status.cancelled", "status.refused", "status.invalid_selection",
		"a11y.section", "a11y.section_desc", "a11y.none", "a11y.none_desc",
		"a11y.row", "a11y.row_desc", "a11y.invalid", "a11y.invalid_desc",
		"a11y.preview", "a11y.applied", "a11y.apply", "a11y.apply_desc",
		"a11y.cancel", "a11y.cancel_desc", "a11y.status",
		"focus.live_pack", "focus.live_apply", "focus.live_cancel",
		"browser", "browser_tooltip", "browser_a11y_name", "browser_a11y_desc",
		"focus.browser",
	]
	var raw_i18n := WorldI18n.new("en")
	for short in keys:
		var key := "base.ui.mod_live_pack." + str(short)
		pseudo_table[key] = _pseudo_text(raw_i18n.raw(key, "en"))
	panel._i18n.set_override_table(pseudo_table)
	panel.set_locale("en")
	await _frames(2)
	var pseudo_ok: bool = not str(panel._live_title.text).contains("!base.ui.")
	pseudo_ok = pseudo_ok and not panel._live_preview_label.text.contains("!base.ui.")
	var pseudo_snap: Dictionary = panel.accessibility_snapshot()
	pseudo_ok = pseudo_ok and (pseudo_snap["counts"]["unlabelled"] as Array).is_empty()
	pseudo_ok = pseudo_ok and int(pseudo_snap["counts"]["max_description"]) <= 200
	for row in pseudo_snap["live_rows"]:
		var row_name := str((row as Dictionary).get("name", ""))
		var row_desc := str((row as Dictionary).get("description", ""))
		pseudo_ok = pseudo_ok and not row_name.is_empty() and not row_name.contains("!base.ui.")
		pseudo_ok = pseudo_ok and row_name.length() <= 200 and row_desc.length() <= 200
	var pseudo_browser_entry: Dictionary = (pseudo_snap["entries"] as Dictionary).get(
		"open_browser", {}
	)
	pseudo_ok = pseudo_ok and not str(pseudo_browser_entry.get("name", "")).is_empty()
	pseudo_ok = pseudo_ok and not str(pseudo_browser_entry.get("description", "")).is_empty()
	pseudo_ok = pseudo_ok and not str(panel._open_browser_button.text).contains("!base.ui.")
	_check(pseudo_ok, "i18n.pseudo_bounds")
	panel._i18n.set_override_table({})
	panel.set_locale("en")
	await _frames(2)
	_flags["i18n"] = i18n_ok and pseudo_ok

	# --- browser=1: 200% layout fit for the launch action row ----------------
	var original_scale := float(get_window().content_scale_factor)
	var original_size := get_window().size
	get_window().size = Vector2i(1920, 1080)
	await _frames(1)
	MenuSettings.apply_ui_scale(2.0)
	await _frames(3)
	var layout_vp: Vector2 = get_viewport().get_visible_rect().size
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	panel.position = Vector2.ZERO
	panel.size = layout_vp
	await _frames(2)
	var layout_200_ok := layout_vp.is_equal_approx(Vector2(960.0, 540.0))
	var actions_rect: Rect2 = _panel_rect(panel._live_actions)
	layout_200_ok = layout_200_ok and actions_rect.size.x > 0.0 \
		and actions_rect.position.x >= -1.0 and actions_rect.end.x <= layout_vp.x + 1.0
	for live_button in [
		panel._live_apply_button, panel._live_cancel_button,
		panel._open_browser_button,
	]:
		var button_rect: Rect2 = _panel_rect(live_button)
		layout_200_ok = layout_200_ok and live_button.is_visible_in_tree() \
			and button_rect.size.x > 0.0 and button_rect.size.y >= 18.0 \
			and button_rect.position.x >= -1.0 and button_rect.end.x <= layout_vp.x + 1.0
	panel._set_focus("open_browser")
	await _frames(1)
	layout_200_ok = layout_200_ok \
		and panel._focus == "open_browser" \
		and panel.get_viewport().gui_get_focus_owner() == panel.open_browser_button()
	panel._set_focus("list")
	MenuSettings.apply_ui_scale(original_scale)
	get_window().size = original_size
	await _frames(3)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frames(1)
	browser_ok = _check(layout_200_ok, "browser.layout_200") and browser_ok
	_flags["browser"] = browser_ok

	# --- readonly=1: no world save or mods.cfg; final persisted pack valid ----
	var readonly_ok: bool = not _file_exists(_cfg)
	readonly_ok = readonly_ok and not _file_exists("user://world_placement/world.json")
	readonly_ok = readonly_ok and str(_stored_live(active_path).get("pack_id", "")) == "copper:age"
	readonly_ok = readonly_ok and panel._live_preview_label.autowrap_mode != TextServer.AUTOWRAP_OFF
	var default_final := FileAccess.get_file_as_bytes(default_abs) if FileAccess.file_exists(default_abs) else PackedByteArray()
	readonly_ok = readonly_ok and default_final == default_before
	_check(readonly_ok, "readonly.surfaces")
	_flags["readonly"] = readonly_ok

	_free_panel(panel)
	await _frames(1)
	_report()


func _panel_rect(control) -> Rect2:
	if control == null or not (control is Control) or not is_instance_valid(control):
		return Rect2()
	return (control as Control).get_global_rect()


func _report() -> void:
	var flags_ok := true
	for key in _flags:
		flags_ok = flags_ok and bool(_flags[key])
	var status: String = "ok" if _failures.is_empty() and flags_ok else "failed"
	var line: String = "LIVE_PACK_SELECTION status=%s checks=%d" % [status, _checks]
	for key in [
		"catalog", "invalid", "persist", "cancel", "clear", "reload", "refuse",
		"profile", "theme", "rtl", "focus", "i18n", "browser", "readonly",
	]:
		line += " %s=%d" % [key, 1 if bool(_flags[key]) else 0]
	print(line)
	if status != "ok":
		for failure in _failures:
			print("LIVE_PACK_SELECTION_FAIL %s" % failure)
		get_tree().quit(1)
		return
	get_tree().quit(0)
