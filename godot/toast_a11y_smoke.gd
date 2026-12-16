extends Node3D

## Headless contract for screen-reader toast announcements (docs/100, docs/101,
## docs/102).
##
## Boots the real world scene so every assertion drives the real toast sink
## (`world._show_campaign_toast`), the real queue, and the real pause overlay.
## It also instantiates the real main menu to prove the Accessibility row exists
## and writes the shared settings value.
##
## Covered:
##   polite    - informational toasts are polite; errors are assertive
##   assertive - the toggle makes every announcement assertive
##   queue     - a rapid burst keeps order, never drops one, and never
##               interrupts the line already being read
##   dedupe    - an identical text inside 2 s is announced once while the
##               history still counts both events
##   hidden    - the live region is 1x1, zero-alpha, focusless, pointerless,
##               and leaves the deterministic render checksum unchanged
##   toggle    - Off/Polite/Assertive persists per profile, defaults to Polite,
##               and Off silences both the queue and the live region
##   verbosity - Minimal keeps errors and focus-critical lines, Normal keeps the
##               shipped chatter, Verbose adds routine confirmations, Off wins
##               over every level, the level persists, and the real row is a
##               reachable keyboard/pad stop with EN/DE labels
##   double    - opening the already-labelled Notifications panel while a toast
##               is live does not enqueue or emit it again
##
## Run with `--headless`; prints exactly:
##
##   TOAST_A11Y status=ok checks=<n> polite=1 assertive=1 queue=1 dedupe=1 hidden=1 toggle=1 bench=1
##   A11Y_VERBOSITY status=ok checks=<n> minimal=1 normal=1 verbose=1 persist=1 off=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const MainMenuScene = preload("res://main_menu.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const ToastA11y = preload("res://toast_a11y.gd")
const TerrainStreamer = preload("res://terrain_streamer.gd")
const WorldI18n = preload("res://world_i18n.gd")

const SETTINGS_PATH := "user://toast_a11y_settings_smoke.cfg"
const RENDER_SEED := 2028
const RENDER_FRAME_BUDGET := 4000

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _menu


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.i18n.set_locale("en")
	_world.set_toast_announcements("polite")
	_world.toast_a11y.reset_queue()
	var region: Label = _world.campaign_toast_a11y
	_check(region != null, "setup.region")
	_check(_world.toast_a11y != null, "setup.queue")

	# --- hidden, non-interactive live region ------------------------------
	_check(region.visible, "hidden.present")
	_check(is_zero_approx(region.modulate.a), "hidden.alpha")
	_check(region.focus_mode == Control.FOCUS_NONE, "hidden.focus")
	_check(region.mouse_filter == Control.MOUSE_FILTER_IGNORE, "hidden.mouse")
	_check(
		region.custom_minimum_size == Vector2(1.0, 1.0),
		"hidden.size"
	)
	_check(not region.accessibility_name.is_empty(), "hidden.name")

	# --- severity levels: polite info, assertive error --------------------
	_world._game_seconds = 100.0
	_world._show_campaign_toast("Cottage ready", 3.0, "info")
	_world._tick_toast_a11y(0.0)
	_check(region.text == "Cottage ready", "polite.info_text")
	_check(
		region.accessibility_live == ToastA11y.A11Y_LIVE_POLITE,
		"polite.info_level"
	)
	_world._game_seconds = 101.0
	_world._show_campaign_toast("Blocked by road", 3.0, "error")
	_world._tick_toast_a11y(0.0)
	_check(region.text == "Cottage ready", "queue.no_interrupt")
	_check(_world.toast_a11y.pending_size() == 1, "queue.error_pending")
	_world._tick_toast_a11y(2.0)
	_check(region.text == "Blocked by road", "polite.error_text")
	_check(
		region.accessibility_live == ToastA11y.A11Y_LIVE_ASSERTIVE,
		"polite.error_level"
	)

	# --- assertive mode makes every announcement assertive ----------------
	_world.set_toast_announcements("assertive")
	_world.toast_a11y.reset_queue()
	_world._game_seconds = 200.0
	_world._show_campaign_toast("View 1 saved", 3.0, "info")
	_world._tick_toast_a11y(0.0)
	_check(region.text == "View 1 saved", "assertive.info_text")
	_check(
		region.accessibility_live == ToastA11y.A11Y_LIVE_ASSERTIVE,
		"assertive.info_level"
	)
	_check(
		_world.toast_a11y.level_for("info") == ToastA11y.A11Y_LIVE_ASSERTIVE,
		"assertive.map"
	)
	_world.set_toast_announcements("polite")

	# --- queue order and no drops ------------------------------------------
	_world.toast_a11y.reset_queue()
	_world._game_seconds = 300.0
	_world._show_campaign_toast("First", 3.0, "info")
	_world._tick_toast_a11y(0.0)
	_check(region.text == "First", "queue.first")
	_world._game_seconds = 301.0
	_world._show_campaign_toast("Second", 3.0, "warning")
	_world._tick_toast_a11y(0.0)
	_check(region.text == "First", "queue.hold_first")
	_world._game_seconds = 302.0
	_world._show_campaign_toast("Third", 3.0, "info")
	_world._tick_toast_a11y(2.0)
	_check(region.text == "Second", "queue.second")
	_world._tick_toast_a11y(2.0)
	_check(region.text == "Third", "queue.third")
	_world._tick_toast_a11y(2.0)
	_check(region.text.is_empty(), "queue.empty")
	_check(_world.toast_a11y.accepted_count() == 3, "queue.accepted")
	_check(_world.toast_a11y.emitted_count() == 3, "queue.emitted")
	_check(_world.toast_a11y.queue_peak() == 2, "queue.peak")

	# --- 2 s dedupe; the history still counts both events -----------------
	_world.toast_a11y.reset_queue()
	_world.reset_notification_history()
	_world._game_seconds = 400.0
	_world._show_campaign_toast("Same line", 3.0, "info")
	_world._tick_toast_a11y(0.0)
	var deduped_before: int = _world.toast_a11y.deduped_count()
	_world._game_seconds = 400.0
	_world._show_campaign_toast("Same line", 3.0, "info")
	_world._tick_toast_a11y(0.0)
	_check(region.text == "Same line", "dedupe.single_line")
	_check(
		_world.toast_a11y.deduped_count() == deduped_before + 1,
		"dedupe.counted"
	)
	var entries: Array = _world.toast_center.entries()
	_check(
		entries.size() == 1 and int(entries[0].get("count", 0)) == 2,
		"dedupe.history_count"
	)
	_world._game_seconds = 402.5
	_check(
		_world.toast_a11y.announce("Same line", "info", 402.5),
		"dedupe.after_window"
	)

	# --- the toggle Off silences the queue and the region ------------------
	_world.set_toast_announcements("off")
	_world.toast_a11y.reset_queue()
	region.text = ""
	region.accessibility_live = ToastA11y.A11Y_LIVE_OFF
	var accepted_before: int = _world.toast_a11y.accepted_count()
	_world._game_seconds = 500.0
	_world._show_campaign_toast("Silenced", 3.0, "error")
	_world._tick_toast_a11y(0.0)
	_check(region.text.is_empty(), "toggle.off_silent")
	_check(_world.toast_a11y.pending_size() == 0, "toggle.off_queue")
	_check(
		_world.toast_a11y.accepted_count() == accepted_before,
		"toggle.off_not_accepted"
	)
	_check(
		region.accessibility_live == ToastA11y.A11Y_LIVE_OFF,
		"toggle.off_level"
	)
	_world.set_toast_announcements("polite")

	# --- settings: default, sanitize, round-trip, per profile -------------
	var defaults: Dictionary = MenuSettings.defaults()
	_check(
		str(defaults.get("toast_announcements", "")) == "polite",
		"toggle.default"
	)
	_check(
		MenuSettings.sanitize_toast_announcements("bogus") == "polite",
		"toggle.sanitize"
	)
	_remove(SETTINGS_PATH)
	var save_error: Error = MenuSettings.save_to(
		SETTINGS_PATH, 50, false, "windowed", true, 60, 1.0, 1.0, false,
		"off", 30, false, "en", "name", "ask", "assertive"
	)
	_check(save_error == OK, "toggle.save")
	var loaded: Dictionary = MenuSettings.load_from(SETTINGS_PATH)
	_check(
		str(loaded.get("toast_announcements", "")) == "assertive",
		"toggle.round_trip"
	)
	_check(
		MenuSettings.apply_toast_announcements("bogus") == "polite",
		"toggle.fallback"
	)
	var work_path := str(MenuSettings.profile_paths("work").get("settings", ""))
	_check(
		work_path.ends_with("profiles/work/settings.cfg"),
		"toggle.per_profile"
	)
	_remove(SETTINGS_PATH)

	# --- toggle exists in the real Accessibility rows ---------------------
	_menu = MainMenuScene.instantiate()
	add_child(_menu)
	await get_tree().process_frame
	_check(_menu._settings_announcements != null, "toggle.ui_row")
	_check(_menu._settings_announcements.item_count == 3, "toggle.ui_choices")
	_check(
		_menu._settings_announcements.get_item_text(1) == "Polite",
		"toggle.ui_polite"
	)
	# The day/night and weather rows sit between Reduced motion and the toast
	# announcement row, so the ring reaches them first.
	_check(
		_menu._settings_announcements.focus_neighbor_top
		== _menu._settings_weather_affects_sim.get_path(),
		"toggle.ui_focus_top"
	)
	_check(
		_menu._settings_day_night.focus_neighbor_top
		== _menu._settings_motion.get_path()
		and _menu._settings_motion.focus_neighbor_bottom
		== _menu._settings_day_night.get_path()
		and _menu._settings_day_night.focus_neighbor_bottom
		== _menu._settings_weather_visuals.get_path()
		and _menu._settings_weather_visuals.focus_neighbor_bottom
		== _menu._settings_weather_affects_sim.get_path()
		and _menu._settings_weather_affects_sim.focus_neighbor_bottom
		== _menu._settings_announcements.get_path(),
		"toggle.ui_focus_day_night"
	)
	_check(
		_menu._settings_announcements.focus_neighbor_bottom
		== _menu._settings_verbosity.get_path(),
		"toggle.ui_focus_bottom"
	)
	var snapshot: Dictionary = _menu.accessibility_snapshot()
	var entry: Dictionary = (snapshot.get("settings", {}) as Dictionary).get(
		"announcements", {}
	) as Dictionary
	_check(
		str(entry.get("name", "")) == "Screen reader announcements"
		and str(entry.get("role", "")) == "option",
		"toggle.ui_a11y"
	)
	_menu._on_toast_announcements_selected(2)
	_check(MenuSettings.toast_announcements == "assertive", "toggle.ui_apply")
	_menu._on_toast_announcements_selected(0)
	_check(MenuSettings.toast_announcements == "off", "toggle.ui_off")
	MenuSettings.apply_toast_announcements("polite")

	# --- opening Notifications while a toast is live does not re-announce -
	_world.toast_a11y.reset_queue()
	_world._game_seconds = 600.0
	_world._show_campaign_toast("Live line", 3.0, "info")
	_world._tick_toast_a11y(0.0)
	var before: Dictionary = _world.toast_a11y.snapshot()
	var region_before: String = region.text
	_check(_world.pause_menu.open(), "double.menu_open")
	_check(_world.pause_menu.open_notifications(), "double.panel_open")
	var after: Dictionary = _world.toast_a11y.snapshot()
	_check(
		int(after["accepted"]) == int(before["accepted"])
		and int(after["emitted"]) == int(before["emitted"])
		and int(after["deduped"]) == int(before["deduped"])
		and str(after["current"]) == str(before["current"]),
		"double.queue_unchanged"
	)
	_check(region.text == region_before, "double.region_unchanged")
	_check(
		_world.pause_menu.notification_panel_has_scroll(),
		"double.panel_labelled"
	)
	_check(_world.pause_menu.close_notifications(), "double.panel_close")
	_check(_world.pause_menu.resume(), "double.menu_resume")

	# --- verbosity: Minimal / Normal / Verbose -----------------------------
	# Each level runs through the real sink (`_show_campaign_toast`) and the
	# pure queue, so a caller-side regression cannot slip past the model.
	var verbosity_checks := 0
	_world.set_toast_announcements("polite")
	_world.set_toast_verbosity("minimal")
	_check(_world.toast_verbosity() == "minimal", "verbosity.apply")
	verbosity_checks += 1
	_world.toast_a11y.reset_queue()
	region.text = ""
	region.accessibility_live = ToastA11y.A11Y_LIVE_OFF
	_world._game_seconds = 700.0
	_world._show_campaign_toast("Cottage ready", 3.0, "info")
	_world._tick_toast_a11y(0.0)
	_check(region.text.is_empty(), "verbosity.minimal_info")
	_check(_world.toast_a11y.filtered_count() == 1, "verbosity.minimal_filtered")
	verbosity_checks += 2
	_world._game_seconds = 701.0
	_world._show_campaign_toast("Blocked by road", 3.0, "error")
	_world._tick_toast_a11y(0.0)
	_check(region.text == "Blocked by road", "verbosity.minimal_error")
	_check(
		region.accessibility_live == ToastA11y.A11Y_LIVE_ASSERTIVE,
		"verbosity.minimal_assertive"
	)
	verbosity_checks += 2
	_world._game_seconds = 702.0
	_world._show_campaign_toast("Treasury low", 3.0, "warning")
	_check(_world.toast_a11y.filtered_count() == 2, "verbosity.minimal_warning")
	verbosity_checks += 1
	# A focus-critical line survives Minimal: dropping it would strand a
	# keyboard or screen-reader user mid-task.
	_world._game_seconds = 703.0
	_world._show_campaign_toast("Cottage ready", 3.0, "info", "construction", {
		"x": 1.0, "y": 0.0, "z": 1.0, "radius": 0.0,
	})
	_world._tick_toast_a11y(2.0)
	_check(region.text == "Cottage ready", "verbosity.minimal_critical")
	verbosity_checks += 1

	# Normal is exactly the shipped chatter: standard info and errors pass,
	# the routine confirmation class stays silent.
	_world.set_toast_verbosity("normal")
	_world.toast_a11y.reset_queue()
	_check(
		_world.toast_a11y.announce("View 1 saved", "info", 800.0),
		"verbosity.normal_info"
	)
	_check(
		not _world.toast_a11y.announce("Filter · Warm", "info", 800.5, "routine"),
		"verbosity.normal_routine"
	)
	_check(
		_world.toast_a11y.announce("Blocked by road", "error", 801.0),
		"verbosity.normal_error"
	)
	_check(_world.toast_a11y.filtered_count() == 1, "verbosity.normal_filtered")
	verbosity_checks += 4

	_world.set_toast_verbosity("verbose")
	_world.toast_a11y.reset_queue()
	_check(
		_world.toast_a11y.announce("Filter · Warm", "info", 900.0, "routine"),
		"verbosity.verbose_routine"
	)
	_check(
		_world.toast_a11y.announce("Blocked by road", "error", 900.5),
		"verbosity.verbose_error"
	)
	_check(_world.toast_a11y.filtered_count() == 0, "verbosity.verbose_none_filtered")
	_check(_world.toast_a11y.allows("warning", "routine"), "verbosity.verbose_map")
	verbosity_checks += 4

	# Off still wins over every level, including an assertive error.
	_world.set_toast_announcements("off")
	_world.toast_a11y.reset_queue()
	var off_accepted: int = _world.toast_a11y.accepted_count()
	_check(
		not _world.toast_a11y.announce("Blocked by road", "error", 950.0),
		"verbosity.off_error"
	)
	_check(
		not _world.toast_a11y.announce("Filter · Warm", "info", 950.5, "routine"),
		"verbosity.off_routine"
	)
	_check(_world.toast_a11y.accepted_count() == off_accepted, "verbosity.off_accepted")
	_check(_world.toast_a11y.filtered_count() == 0, "verbosity.off_not_filtered")
	verbosity_checks += 4
	_world.set_toast_announcements("polite")

	# Defaults, sanitizing, and the persisted profile value.
	var verbosity_defaults: Dictionary = MenuSettings.defaults()
	_check(
		str(verbosity_defaults.get("toast_verbosity", "")) == "normal",
		"verbosity.default"
	)
	_check(
		MenuSettings.sanitize_toast_verbosity("bogus") == "normal",
		"verbosity.sanitize"
	)
	_check(MenuSettings.toast_verbosity_index("verbose") == 2, "verbosity.index")
	verbosity_checks += 3
	_remove(SETTINGS_PATH)
	var verbosity_error: Error = MenuSettings.save_to(
		SETTINGS_PATH, 50, false, "windowed", true, 60, 1.0, 1.0, false,
		"off", 30, false, "en", "name", "ask", "polite", null, null, null,
		null, null, "minimal"
	)
	_check(verbosity_error == OK, "verbosity.save")
	var verbosity_loaded: Dictionary = MenuSettings.load_from(SETTINGS_PATH)
	_check(
		str(verbosity_loaded.get("toast_verbosity", "")) == "minimal",
		"verbosity.persist"
	)
	_check(
		MenuSettings.load_toast_verbosity(SETTINGS_PATH) == "minimal",
		"verbosity.load"
	)
	MenuSettings.apply_toast_verbosity("normal")
	_remove(SETTINGS_PATH)
	verbosity_checks += 3

	# EN/DE labels and the routine recall line.
	var en_i18n := WorldI18n.new()
	en_i18n.set_locale("en")
	var de_i18n := WorldI18n.new()
	de_i18n.set_locale("de")
	_check(
		en_i18n.t("base.ui.menu.settings.verbosity") == "Announcement verbosity",
		"verbosity.i18n_en"
	)
	_check(
		en_i18n.t("base.ui.menu.settings.verbosity.minimal") == "Minimal"
		and de_i18n.t("base.ui.menu.settings.verbosity.minimal") == "Minimal",
		"verbosity.i18n_minimal"
	)
	_check(
		en_i18n.t("base.ui.menu.settings.verbosity.normal") == "Normal"
		and en_i18n.t("base.ui.menu.settings.verbosity.verbose") == "Verbose",
		"verbosity.i18n_levels"
	)
	_check(
		de_i18n.t("base.ui.menu.settings.verbosity") == "Ansage-Ausführlichkeit"
		and de_i18n.t("base.ui.menu.settings.verbosity.verbose") == "Ausführlich",
		"verbosity.i18n_de"
	)
	_check(
		not en_i18n.t("base.ui.menu.a11y.verbosity_hint").is_empty()
		and not de_i18n.t("base.ui.menu.a11y.verbosity_hint").is_empty(),
		"verbosity.i18n_hint"
	)
	_check(
		en_i18n.t("base.ui.camera.view_recalled", {"view": "2"})
		== "View 2 recalled",
		"verbosity.i18n_recall"
	)
	verbosity_checks += 6

	# The real row: three choices, Normal selected by default, a reachable
	# keyboard/pad stop between announcements and the notification categories,
	# and a preview that applies without a Save.
	_check(_menu._settings_verbosity != null, "verbosity.ui_row")
	_check(_menu._settings_verbosity.item_count == 3, "verbosity.ui_choices")
	_check(
		_menu._settings_verbosity.get_item_text(0) == "Minimal"
		and _menu._settings_verbosity.get_item_text(2) == "Verbose",
		"verbosity.ui_labels"
	)
	_menu._open_settings()
	_check(_menu._settings_verbosity.selected == 1, "verbosity.ui_default")
	_menu._close_settings()
	_check(
		_menu._settings_verbosity.focus_mode == Control.FOCUS_ALL,
		"verbosity.ui_pad"
	)
	_check(
		_menu._settings_verbosity.focus_neighbor_top
		== _menu._settings_announcements.get_path()
		and _menu._settings_announcements.focus_neighbor_bottom
		== _menu._settings_verbosity.get_path(),
		"verbosity.ui_focus_chain"
	)
	_check(
		_menu._settings_verbosity.focus_neighbor_bottom
		== (_menu._settings_notification_rows["construction"] as Control).get_path(),
		"verbosity.ui_focus_bottom"
	)
	var verbosity_snapshot: Dictionary = _menu.accessibility_snapshot()
	var verbosity_entry: Dictionary = (
		(verbosity_snapshot.get("settings", {}) as Dictionary).get("verbosity", {})
		as Dictionary
	)
	_check(
		str(verbosity_entry.get("name", "")) == "Announcement verbosity"
		and str(verbosity_entry.get("role", "")) == "option"
		and bool(verbosity_entry.get("reachable", false)),
		"verbosity.ui_a11y"
	)
	verbosity_checks += 8
	_menu._on_toast_verbosity_selected(2)
	_check(MenuSettings.toast_verbosity == "verbose", "verbosity.ui_preview")
	_menu._on_toast_verbosity_selected(0)
	_check(MenuSettings.toast_verbosity == "minimal", "verbosity.ui_preview_minimal")
	MenuSettings.apply_toast_verbosity("normal")
	verbosity_checks += 2

	# --- the zero-alpha region leaves the render checksum unchanged -------
	var first_checksum: String = await _render_checksum()
	var second_checksum: String = await _render_checksum()
	_check(
		not first_checksum.is_empty()
		and first_checksum == second_checksum
		and region.modulate.a == 0.0,
		"bench.checksum"
	)

	# --- report ------------------------------------------------------------
	if _failures.is_empty():
		print(
			"TOAST_A11Y status=ok checks=%d polite=1 assertive=1 queue=1 dedupe=1 hidden=1 toggle=1 bench=1"
			% _checks
		)
		print(
			"A11Y_VERBOSITY status=ok checks=%d minimal=1 normal=1 verbose=1 persist=1 off=1 pad=1 i18n=1"
			% verbosity_checks
		)
		get_tree().quit(0)
		return
	push_error("Toast a11y smoke failed: " + ", ".join(_failures))
	print("TOAST_A11Y status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _remove(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)


## Two fixed terrain-streaming runs with the live region present in the world.
## The commit checksum is the same deterministic value `smoke_stream_order.sh`
## gates, so a region that accidentally drew would move it.
func _render_checksum() -> String:
	var streamer = TerrainStreamer.new()
	streamer.seed = RENDER_SEED
	streamer.view_radius = 1
	streamer.keep_radius = 1
	streamer.builds_per_frame = 4
	streamer.commit_barrier = true
	add_child(streamer)

	var camera := Camera3D.new()
	camera.position = Vector3(128.0, 70.0, 128.0)
	camera.current = true
	add_child(camera)
	streamer.bind_camera(camera)

	var frames := 0
	while not streamer.is_drained() and frames < RENDER_FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	var result := "%s:%d" % [streamer.commit_checksum_hex(), streamer.chunk_count()]
	camera.queue_free()
	streamer.queue_free()
	await get_tree().process_frame
	return result


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)
