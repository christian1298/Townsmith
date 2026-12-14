extends Node

## Headless contract for per-category notification preferences (docs/100,
## docs/101, docs/102).
##
## Boots the real world scene so the assertions drive the actual toast sink
## (`world._show_campaign_toast`) and the real settings model, then instantiates
## the real main menu to check the five rows, their focus ring, localized
## labels, and live application.
##
## Covered:
##   banner   - Banner shows the transient line but writes no history row
##   history  - Banner + history shows the line and records one row
##   off      - Off suppresses the banner and drops a non-error history row
##   errors   - System/errors always records errors, even with banners Off; an
##              error labelled with another category is still recorded
##   apply    - a preference change reaches the next toast without a restart
##   persist  - [notifications] round-trips per profile; unknown values fall
##              back to the default without crashing
##   pad      - the five rows are focus stops in the closed settings ring
##
## Run with `--headless -- --profile toast_prefs_smoke`; prints exactly:
##
##   TOAST_PREFS status=ok checks=<n> banner=1 history=1 off=1 errors=1 persist=1 apply=1 pad=1

const WorldScene = preload("res://world_placement.tscn")
const MainMenuScene = preload("res://main_menu.tscn")
const MenuSettings = preload("res://menu_settings.gd")

const SETTINGS_PATH := "user://toast_prefs_smoke.cfg"
const PROFILE := "toast_prefs_smoke"

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _menu


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_cleanup_profile()
	_remove(SETTINGS_PATH)
	# --- defaults and sanitization ----------------------------------------
	var defaults: Dictionary = MenuSettings.defaults()
	var default_prefs: Dictionary = defaults.get("notification_prefs", {})
	_check(
		default_prefs.size() == MenuSettings.NOTIFICATION_CATEGORIES.size(),
		"default.count"
	)
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		_check(
			str(default_prefs.get(category, "")) == MenuSettings.DEFAULT_NOTIFICATION_MODE,
			"default." + str(category)
		)
	_check(
		MenuSettings.sanitize_notification_mode("bogus")
			== MenuSettings.DEFAULT_NOTIFICATION_MODE,
		"sanitize.mode"
	)
	_check(
		MenuSettings.sanitize_notification_mode(null)
			== MenuSettings.DEFAULT_NOTIFICATION_MODE,
		"sanitize.null"
	)
	_check(
		MenuSettings.sanitize_notification_prefs({"construction": "bogus"}).get(
			"construction", ""
		) == MenuSettings.DEFAULT_NOTIFICATION_MODE,
		"sanitize.dict"
	)
	_check(
		MenuSettings.sanitize_notification_prefs("not a dictionary").size()
			== MenuSettings.NOTIFICATION_CATEGORIES.size(),
		"sanitize.wrong_type"
	)

	# --- real world sink ---------------------------------------------------
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.i18n.set_locale("en")
	_check(_world.toast_center != null and _world.campaign_toast != null, "setup.world")

	MenuSettings.apply_notification_prefs({
		"construction": "off",
		"economy": "banner",
		"citizens": "banner_history",
		"multiplayer": "off",
		"system": "off",
	})
	_world.reset_notification_history()
	_world.campaign_toast.visible = false

	# Off, non-error: no banner and no history row.
	_world._game_seconds = 100.0
	var shown: bool = _world._show_campaign_toast(
		"Construction finished", 3.0, "info", "construction"
	)
	_check(not shown, "off.banner")
	_check(not _world.campaign_toast.visible, "off.visible")
	_check(_world.toast_center.size() == 0, "off.history_dropped")

	# Banner: the line appears but no history row.
	_world.campaign_toast.visible = false
	_world._game_seconds = 101.0
	shown = _world._show_campaign_toast("Taxes collected", 3.0, "info", "economy")
	_check(shown and _world.campaign_toast.visible, "banner.shown")
	_check(_world.toast_center.size() == 0, "banner.no_history")

	# Banner + history: both.
	_world.campaign_toast.visible = false
	_world._game_seconds = 102.0
	shown = _world._show_campaign_toast("A resident moved in", 3.0, "info", "citizens")
	_check(shown and _world.campaign_toast.visible, "history.banner")
	_check(_world.toast_center.size() == 1, "history.row")

	# Off, non-error multiplayer: no banner and no history.
	_world.campaign_toast.visible = false
	_world._game_seconds = 103.0
	shown = _world._show_campaign_toast("Chat muted", 3.0, "info", "multiplayer")
	_check(not shown and _world.toast_center.size() == 1, "off.multiplayer")

	# Off System/errors: banner suppressed, error history still recorded.
	_world.campaign_toast.visible = false
	_world._game_seconds = 104.0
	shown = _world._show_campaign_toast("Build blocked", 3.0, "error", "system")
	_check(not shown and not _world.campaign_toast.visible, "errors.no_banner")
	var entries: Array = _world.toast_center.entries()
	_check(_world.toast_center.size() == 2, "errors.history")
	if entries.size() == 2:
		_check(str(entries[0].get("severity", "")) == "error", "errors.severity")

	# An error labelled construction is still a system event and is recorded.
	_world._game_seconds = 105.0
	shown = _world._show_campaign_toast("Road blocked", 3.0, "error", "construction")
	_check(not shown, "errors.flavour_banner")
	_check(_world.toast_center.size() == 3, "errors.flavour_history")

	# Off System/errors informational line is dropped.
	_world.campaign_toast.visible = false
	_world._game_seconds = 106.0
	shown = _world._show_campaign_toast("System notice", 3.0, "info", "system")
	_check(not shown and _world.toast_center.size() == 3, "off.system_info")

	# --- live apply --------------------------------------------------------
	MenuSettings.apply_notification_pref("construction", "banner_history")
	_world.campaign_toast.visible = false
	_world._game_seconds = 107.0
	shown = _world._show_campaign_toast("Cottage complete", 3.0, "info", "construction")
	_check(shown and _world.campaign_toast.visible, "apply.banner")
	_check(_world.toast_center.size() == 4, "apply.history")

	# --- persistence and unknown-value fallback ---------------------------
	_remove(SETTINGS_PATH)
	var saved_prefs := {
		"construction": "off",
		"economy": "banner",
		"citizens": "banner_history",
		"multiplayer": "off",
		"system": "banner",
	}
	var save_error: Error = MenuSettings.save_to(
		SETTINGS_PATH, 50, false, "windowed", true, 60, 1.0, 1.0, false,
		"off", 30, false, "en", "name", "ask", "polite", saved_prefs
	)
	_check(save_error == OK, "persist.save")
	var config := ConfigFile.new()
	_check(config.load(SETTINGS_PATH) == OK, "persist.file")
	_check(
		config.has_section_key("notifications", "construction")
		and config.has_section_key("notifications", "system"),
		"persist.section"
	)
	var loaded: Dictionary = MenuSettings.load_from(SETTINGS_PATH)
	var loaded_prefs: Dictionary = loaded.get("notification_prefs", {})
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		_check(
			str(loaded_prefs.get(category, "")) == str(saved_prefs[category]),
			"persist." + str(category)
		)
	# Reload the live model through the public loader.
	MenuSettings.apply_notification_prefs({})
	var reloaded: Dictionary = MenuSettings.load_notification_prefs(SETTINGS_PATH)
	_check(str(reloaded.get("construction", "")) == "off", "persist.reload")
	_check(str(reloaded.get("system", "")) == "banner", "persist.reload_system")

	# A hand-edited unknown value becomes the default; no crash.
	config.set_value("notifications", "construction", "bogus")
	_check(config.save(SETTINGS_PATH) == OK, "persist.rewrite")
	var sanitized: Dictionary = MenuSettings.load_notification_prefs(SETTINGS_PATH)
	_check(
		str(sanitized.get("construction", "")) == MenuSettings.DEFAULT_NOTIFICATION_MODE,
		"persist.unknown"
	)
	_check(
		MenuSettings.sanitize_notification_prefs({"system": 42}).get("system", "")
			== MenuSettings.DEFAULT_NOTIFICATION_MODE,
		"persist.wrong_type"
	)
	_remove(SETTINGS_PATH)

	# --- menu rows, localization, focus ring, live apply ------------------
	_menu = MainMenuScene.instantiate()
	add_child(_menu)
	await get_tree().process_frame
	_menu._i18n.set_locale("en")
	_check(
		_menu._settings_notification_rows.size()
			== MenuSettings.NOTIFICATION_CATEGORIES.size(),
		"ui.rows"
	)
	var controls: Array[Control] = []
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		_check(_menu._settings_notification_rows.has(category), "ui.row." + str(category))
		if not _menu._settings_notification_rows.has(category):
			continue
		var option: OptionButton = _menu._settings_notification_rows[category]
		controls.append(option)
		_check(option.item_count == MenuSettings.NOTIFICATION_MODES.size(), "ui.choices")
		_check(option.focus_mode == Control.FOCUS_ALL, "pad.focus_mode")
		var snapshot: Dictionary = _menu.accessibility_snapshot()
		var entry: Dictionary = (
			(snapshot.get("settings", {}) as Dictionary).get("notifications", {}) as Dictionary
		).get(category, {}) as Dictionary
		_check(
			not str(entry.get("name", "")).is_empty()
			and not str(entry.get("description", "")).is_empty()
			and str(entry.get("description", "")).length() <= 160,
			"ui.a11y." + str(category)
		)

	_check(
		controls.size() == MenuSettings.NOTIFICATION_CATEGORIES.size(), "pad.controls"
	)
	if controls.size() == MenuSettings.NOTIFICATION_CATEGORIES.size():
		_check(
			_menu._settings_announcements.focus_neighbor_bottom
				== _menu._settings_verbosity.get_path(),
			"pad.announcements_out"
		)
		_check(
			_menu._settings_verbosity.focus_neighbor_bottom
				== controls[0].get_path(),
			"pad.verbosity_out"
		)
		for index in controls.size() - 1:
			_check(
				controls[index].focus_neighbor_bottom == controls[index + 1].get_path(),
				"pad.chain_%d" % index
			)
			_check(
				controls[index + 1].focus_neighbor_top == controls[index].get_path(),
				"pad.chain_up_%d" % index
			)
		_check(
			controls[-1].focus_neighbor_bottom == _menu._settings_privacy.get_path(),
			"pad.ring_out"
		)
		_check(
			_menu._settings_privacy.focus_neighbor_top == controls[-1].get_path(),
			"pad.privacy_in"
		)
		_menu._open_settings()
		controls[0].grab_focus()
		await get_tree().process_frame
		_check(_menu._ring_target == controls[0], "pad.ring_target")
		_menu._on_settings_cancel()

	# EN/DE labels and live handler.
	_menu._i18n.set_locale("en")
	_menu._apply_locale("en")
	var en_label := str(_menu._settings_notification_labels["construction"].text)
	_check(en_label == "Construction", "ui.en_label")
	_check(
		_menu._settings_notification_rows["construction"].get_item_text(2)
			== "Banner + history",
		"ui.en_options"
	)
	_menu._i18n.set_locale("de")
	_menu._apply_locale("de")
	var de_label := str(_menu._settings_notification_labels["construction"].text)
	_check(not de_label.is_empty() and de_label != en_label, "ui.de_label")
	_check(
		_menu._settings_notification_rows["construction"].get_item_text(0) == "Aus",
		"ui.de_options"
	)
	_menu._i18n.set_locale("en")
	_menu._apply_locale("en")

	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_menu._on_notification_pref_selected(0, "construction")
	_check(
		MenuSettings.notification_mode("construction") == "off", "ui.apply_off"
	)

	# Cancel restores the opening dictionary; Save persists the selected row.
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_menu._notification_prefs = MenuSettings.DEFAULT_NOTIFICATION_PREFS.duplicate()
	_menu._open_settings()
	_menu._on_notification_pref_selected(0, "construction")
	_check(
		MenuSettings.notification_mode("construction") == "off", "ui.preview"
	)
	_menu._on_settings_cancel()
	_check(
		MenuSettings.notification_mode("construction")
			== MenuSettings.DEFAULT_NOTIFICATION_MODE,
		"ui.cancel"
	)
	_menu._open_settings()
	_menu._on_notification_pref_selected(1, "economy")
	_menu._on_settings_save()
	var profile_loaded := MenuSettings.load_from(_menu._settings_path)
	var profile_prefs: Dictionary = profile_loaded.get("notification_prefs", {})
	_check(str(profile_prefs.get("economy", "")) == "banner", "ui.persist")
	_check(
		_menu._settings_path.contains("/profiles/" + PROFILE + "/"),
		"ui.profile_path"
	)

	_cleanup_profile()
	_remove(SETTINGS_PATH)

	if _failures.is_empty():
		print(
			"TOAST_PREFS status=ok checks=%d banner=1 history=1 off=1 errors=1 persist=1 apply=1 pad=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Toast preferences smoke failed: " + ", ".join(_failures))
	print("TOAST_PREFS status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _cleanup_profile() -> void:
	for key in ["settings", "input_bindings", "editor_prefs", "onboarding"]:
		var path := str(MenuSettings.profile_paths(PROFILE).get(key, ""))
		if not path.is_empty():
			_remove(path)
	var dir := ProjectSettings.globalize_path(
		MenuSettings.profile_paths(PROFILE).get("settings", "").get_base_dir()
	)
	if not dir.is_empty() and DirAccess.dir_exists_absolute(dir):
		DirAccess.remove_absolute(dir)


func _remove(path: String) -> void:
	if path.is_empty():
		return
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)
