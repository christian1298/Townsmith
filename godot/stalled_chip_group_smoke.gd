extends Node3D

## Headless contract for grouped stalled-construction chip copy (docs/100
## B-132, docs/101, docs/102).
##
## Boots the real world scene and uses one real bridge fixture stall for the
## small-count, focus, preference, photo-mode, pad, and affordance checks,
## plus synthetic many-site trackers for the grouped large-count path without
## placing hundreds of real buildings.
##
## Covered:
##   small  - counts 1..GROUP_THRESHOLD keep the original `Stalled sites: N`
##            and `Inspect stalled` copy and name the focused building
##   large  - counts above GROUP_THRESHOLD use the compact locale-grouped
##            summary (`N stalled`, `Inspect stalled (N)`), locale digit
##            grouping, and a bounded `<cap>+` overflow summary
##   cycle  - large counts still cycle all ids in ascending order and wrap
##   clamp  - counts changing while cycling clamp the cursor deterministically
##            and crossing back below the threshold restores the original copy
##   bounded- chip/label/button/live-region strings stay within 120 chars and
##            only the focused placement record is read
##   pref   - construction preference Off leaves the chip/action working
##   photo  - photo mode hides and refuses the chip/action, then restores it
##   pad    - MISC2 mapping and dispatch still cycle the chip
##   readonly - presentation-only chip updates never move store checksums
##   i18n   - EN/DE grouped copy, placeholders, and pseudo-bounded a11y names
##
## Run with `--headless`; prints one stable marker line plus the smoke marker.

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const StalledSites = preload("res://stalled_sites.gd")
const WorldI18n = preload("res://world_i18n.gd")
const ToastA11y = preload("res://toast_a11y.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const A11Y_LIMIT := 120

var _world
var _checks := 0
var _failures: PackedStringArray = []
var _blueprint_path := ""
var _flags := {
	"small": false,
	"large": false,
	"cycle": false,
	"clamp": false,
	"bounded": false,
	"pref": false,
	"photo": false,
	"pad": false,
	"readonly": false,
	"i18n": false,
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_weather_affects_sim(false)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	# Every construction tick below is driven explicitly.
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	MenuSettings.apply_reduced_motion(false)
	_world.reset_notification_history()
	_world._reset_stalled_sites()
	var placeholder_tracker = _world.stalled_sites
	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_report("blueprint")
		return

	# --- pure tracker helpers --------------------------------------------
	_check(StalledSites.GROUP_THRESHOLD == 99, "module.threshold")
	_check(not StalledSites.is_grouped(StalledSites.GROUP_THRESHOLD), "module.small_limit")
	_check(StalledSites.is_grouped(StalledSites.GROUP_THRESHOLD + 1), "module.large_limit")
	_check(not StalledSites.is_overflow(StalledSites.GROUP_OVERFLOW_CAP),
		"module.cap")
	_check(StalledSites.is_overflow(StalledSites.GROUP_OVERFLOW_CAP + 1),
		"module.overflow")
	_check(StalledSites.clamp_cursor(7, 3) == 2, "module.clamp_high")
	_check(StalledSites.clamp_cursor(-4, 3) == 0, "module.clamp_low")
	_check(StalledSites.clamp_cursor(0, 0) == -1, "module.clamp_zero")

	# --- real bridge fixture: small count keeps original copy -------------
	var real_tracker = _world.stalled_sites
	_world.stalled_sites = real_tracker
	var site_id := _place_one(FIXTURE_X, FIXTURE_Z)
	_check(site_id >= 0, "small.place")
	_world.core.construction_add_materials(1000000)
	_world.core.construction_set_crew(0)
	_world._advance_construction(1.0, true)
	_check(_world.stalled_sites.count() == 1, "small.stalled")
	var placement_checksum := str(_world.core.world_placement_checksum())
	var construction_checksum := str(_world.core.construction_checksum())
	var economy_checksum := str(_world.core.economy_checksum())

	var small_ok := true
	small_ok = _check(_world.stalled_chip.visible, "small.visible") and small_ok
	small_ok = _check(
		_world.stalled_chip_label.text == "Stalled sites: 1",
		"small.passive"
	) and small_ok
	small_ok = _check(
		_world.stalled_action_button.text == "Inspect stalled",
		"small.button"
	) and small_ok
	_world.stalled_action_button.pressed.emit()
	var first_action: Dictionary = _world.last_stalled_action()
	small_ok = _check(
		int(first_action.get("id", -1)) == site_id
		and int(first_action.get("index", 0)) == 1
		and int(first_action.get("total", 0)) == 1
		and not bool(first_action.get("wrapped", true))
		and bool(first_action.get("ok", false))
		and not bool(first_action.get("grouped", true)),
		"small.action"
	) and small_ok
	small_ok = _check(
		_world.stalled_chip_label.text
			== "Stalled sites: 1 · 1/1: %s" % BUILDING_NAME,
		"small.focus_chip"
	) and small_ok
	small_ok = _check(
		_world.stalled_chip_a11y.accessibility_live == ToastA11y.A11Y_LIVE_POLITE
		and _world.stalled_chip_a11y.text.contains("1/1")
		and _world.stalled_chip_a11y.text.contains(BUILDING_NAME)
		and _world.stalled_chip_a11y.text.length() <= A11Y_LIMIT,
		"small.live"
	) and small_ok
	# The focused button remains keyboard/pad focusable and consumes accept.
	_world._ensure_focus_owner()
	_world.stalled_action_button.grab_focus()
	small_ok = _check(
		_world.stalled_action_button.focus_mode == Control.FOCUS_ALL
		and _world.stalled_action_button.is_visible_in_tree()
		and get_viewport().gui_get_focus_owner() == _world.stalled_action_button,
		"small.focusable"
	) and small_ok
	_world.stalled_action_button.pressed.emit()
	var wrapped_action: Dictionary = _world.last_stalled_action()
	small_ok = _check(
		bool(wrapped_action.get("wrapped", false))
		and int(wrapped_action.get("id", -1)) == site_id,
		"small.wrap"
	) and small_ok

	# --- preference Off keeps chip/action working --------------------------
	var pref_ok := true
	MenuSettings.apply_notification_pref("construction", "off")
	var history_before: int = _world.toast_center.entries().size()
	var accepted_before: int = _world.toast_a11y.accepted_count()
	_world.stalled_action_button.pressed.emit()
	pref_ok = _check(
		_world.stalled_chip.visible
		and _world.stalled_action_button.visible
		and int(_world.last_stalled_action().get("id", -1)) == site_id
		and _world.toast_center.entries().size() == history_before
		and _world.toast_a11y.accepted_count() == accepted_before,
		"pref.off_action"
	) and pref_ok
	MenuSettings.apply_notification_pref("construction", "banner_history")

	# --- photo mode hides and refuses --------------------------------------
	var photo_ok := true
	photo_ok = _check(
		_world._photo_hud_items().has(_world.stalled_chip)
		and _world._photo_hud_items().has(_world.stalled_action_button),
		"photo.items"
	) and photo_ok
	var photo_before := int(_world.last_stalled_action().get("id", -1))
	_world._enter_photo_mode()
	photo_ok = _check(
		not _world.stalled_chip.visible
		and not _world.stalled_action_button.visible
		and not _world.stalled_action_button.is_visible_in_tree(),
		"photo.hidden"
	) and photo_ok
	photo_ok = _check(
		not _world._activate_stalled_site()
		and int(_world.last_stalled_action().get("id", -1)) == photo_before,
		"photo.refused"
	) and photo_ok
	_world._exit_photo_mode()
	photo_ok = _check(
		_world.stalled_chip.visible
		and _world.stalled_action_button.visible
		and _world.stalled_action_button.is_visible_in_tree(),
		"photo.restored"
	) and photo_ok

	# --- pad MISC2 mapping/dispatch on the real bridge fixture -------------
	var pad_ok := true
	var misc_event := InputEventJoypadButton.new()
	misc_event.button_index = JOY_BUTTON_MISC2
	misc_event.pressed = true
	pad_ok = _check(
		_world._gamepad_action_for_event(misc_event) == "stalled_sites",
		"pad.misc2_mapping"
	) and pad_ok
	_world._ensure_focus_owner()
	_world.stalled_action_button.grab_focus()
	var pad_before := int(_world.last_stalled_action().get("index", -1))
	pad_ok = _check(
		_world._dispatch_gamepad("stalled_sites")
		and int(_world.last_stalled_action().get("id", -1)) == site_id,
		"pad.action"
	) and pad_ok
	var pad_after := int(_world.last_stalled_action().get("index", -1))
	pad_ok = _check(
		pad_before == 1 and pad_after == 1
		and get_viewport().gui_get_focus_owner() == _world.stalled_action_button,
		"pad.focus_retained"
	) and pad_ok

	# --- synthetic large tracker: grouped display, cycle, wrap -------------
	var large := StalledSites.new()
	large.observe(0.0, _synthetic_sites(120, 1000))
	_install_tracker(large)
	var large_ok := true
	large_ok = _check(
		_world.stalled_sites.count() == 120
		and _world.stalled_chip.visible
		and _world.stalled_chip_label.text == "120 stalled",
		"large.passive"
	) and large_ok
	large_ok = _check(
		_world.stalled_action_button.text == "Inspect stalled (120)",
		"large.button"
	) and large_ok
	_world._smoke_press_key(KEY_H, false, false, true)
	large_ok = _check(
		int(_world.last_stalled_action().get("id", -1)) == 1000
		and int(_world.last_stalled_action().get("index", 0)) == 1
		and int(_world.last_stalled_action().get("total", 0)) == 120
		and bool(_world.last_stalled_action().get("grouped", false)),
		"large.first_action"
	) and large_ok
	large_ok = _check(
		_world.stalled_chip_label.text.begins_with("120 stalled · 1/120")
		and _world.stalled_chip_a11y.text.begins_with("120 stalled · 1/120")
		and _world.stalled_chip_a11y.text.length() <= A11Y_LIMIT
		and _world.stalled_chip_a11y.accessibility_live == ToastA11y.A11Y_LIVE_POLITE,
		"large.live"
	) and large_ok
	_world.stalled_action_button.pressed.emit()
	large_ok = _check(
		int(_world.last_stalled_action().get("id", -1)) == 1001
		and int(_world.last_stalled_action().get("index", 0)) == 2,
		"large.second_action"
	) and large_ok

	var cycle_ok := large_ok
	# Advance from index 2 to index 120 in ascending site id order.
	for _step in 118:
		_world.stalled_action_button.pressed.emit()
	cycle_ok = _check(
		int(_world.last_stalled_action().get("id", -1)) == 1119
		and int(_world.last_stalled_action().get("index", 0)) == 120
		and int(_world.last_stalled_action().get("total", 0)) == 120
		and not bool(_world.last_stalled_action().get("wrapped", true))
		and _world.stalled_chip_label.text.begins_with("120 stalled · 120/120"),
		"cycle.last"
	) and cycle_ok
	_world.stalled_action_button.pressed.emit()
	cycle_ok = _check(
		int(_world.last_stalled_action().get("id", -1)) == 1000
		and int(_world.last_stalled_action().get("index", 0)) == 1
		and bool(_world.last_stalled_action().get("wrapped", false))
		and _world.stalled_chip_label.text.begins_with("120 stalled · 1/120"),
		"cycle.wrap"
	) and cycle_ok

	# --- clamp index deterministically when counts change while cycling ----
	var clamp_ok := true
	var second_large := StalledSites.new()
	second_large.observe(0.0, _synthetic_sites(120, 2000))
	_install_tracker(second_large)
	_world.stalled_action_button.pressed.emit()
	for _step in 119:
		_world.stalled_action_button.pressed.emit()
	clamp_ok = _check(
		int(_world.last_stalled_action().get("id", -1)) == 2119
		and int(_world.last_stalled_action().get("index", 0)) == 120,
		"clamp.focused_last"
	) and clamp_ok
	# Shrink to 100 sites (still grouped) removing focused id 2119: cursor 119
	# clamps to index 99 -> id 2099.
	var shrunk := StalledSites.new()
	shrunk.observe(0.0, _synthetic_sites(100, 2000))
	_world.stalled_sites = shrunk
	_world._refresh_stalled_chip()
	clamp_ok = _check(
		_world._stalled_focus_id == 2099
		and _world._stalled_cursor == 99
		and _world.stalled_chip_label.text.begins_with("100 stalled · 100/100")
		and _world.stalled_action_button.text == "Inspect stalled (100)",
		"clamp.grouped"
	) and clamp_ok
	# Shrink below the grouped threshold: cursor 99 clamps to index 59 and the
	# original small-count copy returns.
	var small_shrunk := StalledSites.new()
	small_shrunk.observe(0.0, _synthetic_sites(60, 2000))
	_world.stalled_sites = small_shrunk
	_world._refresh_stalled_chip()
	clamp_ok = _check(
		_world._stalled_focus_id == 2059
		and _world._stalled_cursor == 59
		and _world.stalled_chip_label.text.begins_with(
			"Stalled sites: 60 · 60/60"
		)
		and _world.stalled_action_button.text == "Inspect stalled",
		"clamp.small_mode"
	) and clamp_ok
	# Grow by one while the focused site remains: its index shifts with the
	# sorted order instead of restarting at the first site.
	var grown := StalledSites.new()
	grown.observe(0.0, _synthetic_sites(61, 2000))
	_world.stalled_sites = grown
	_world._refresh_stalled_chip()
	clamp_ok = _check(
		_world._stalled_focus_id == 2059
		and _world._stalled_cursor == 59
		and _world.stalled_chip_label.text.begins_with(
			"Stalled sites: 61 · 60/61"
		),
		"clamp.grow_keeps_site"
	) and clamp_ok

	# --- bounded text and overflow summary --------------------------------
	var bounded_ok := true
	var overflow := StalledSites.new()
	overflow.observe(0.0, _synthetic_sites(
		StalledSites.GROUP_OVERFLOW_CAP + 51, 3000
	))
	_install_tracker(overflow)
	bounded_ok = _check(
		_world.stalled_sites.count() == 10050
		and _world.stalled_chip_label.text == "9,999+ stalled"
		and _world.stalled_action_button.text == "Inspect stalled (9,999+)"
		and _world.stalled_chip_label.text.length() <= A11Y_LIMIT
		and _world.stalled_action_button.text.length() <= A11Y_LIMIT,
		"bounded.overflow_summary"
	) and bounded_ok
	_world.stalled_action_button.pressed.emit()
	var overflow_action: Dictionary = _world.last_stalled_action()
	bounded_ok = _check(
		int(overflow_action.get("total", 0)) == 10050
		and int(overflow_action.get("id", -1)) == 3000
		and str(overflow_action.get("text", "")).begins_with(
			"9,999+ stalled · 1/10,050"
		)
		and _world.stalled_chip_label.text.length() <= A11Y_LIMIT
		and _world.stalled_chip_a11y.text.length() <= A11Y_LIMIT
		and _world.stalled_action_button.accessibility_name.length() <= A11Y_LIMIT
		and _world.stalled_action_button.accessibility_description.length() <= A11Y_LIMIT,
		"bounded.large_all"
	) and bounded_ok
	# Long building names are clipped through the same bound by _stalled_a11y_clip.
	var long_clip: String = _world._stalled_a11y_clip("x".repeat(400))
	bounded_ok = _check(
		long_clip.length() == A11Y_LIMIT,
		"bounded.clip"
	) and bounded_ok

	# --- zero: hidden/disabled honestly ------------------------------------
	clamp_ok = _check(_install_zero_contract(), "clamp.zero") and clamp_ok

	# --- EN / DE grouped copy and pseudo bounds ---------------------------
	var i18n_ok := _check_chip_group_i18n()

	# Restore the real bridge tracker and confirm the small copy still holds.
	real_tracker.observe(0.0, [])
	_world.stalled_sites = placeholder_tracker
	_world.i18n.set_locale("en")
	_world._reset_stalled_sites()
	# placeholder_tracker is the same real tracker captured above.
	small_ok = _check(
		_world.stalled_sites == real_tracker and real_tracker.count() == 0
		and not _world.stalled_chip.visible
		and not _world.stalled_action_button.visible,
		"small.restored_zero"
	) and small_ok

	# --- readonly: every presentation-only chip action left stores alone ---
	var readonly_ok := _check(
		str(_world.core.world_placement_checksum()) == placement_checksum
		and str(_world.core.construction_checksum()) == construction_checksum
		and str(_world.core.economy_checksum()) == economy_checksum,
		"readonly.checksums"
	)

	_flags["small"] = small_ok
	_flags["large"] = large_ok
	_flags["cycle"] = cycle_ok
	_flags["clamp"] = clamp_ok
	_flags["bounded"] = bounded_ok
	_flags["pref"] = pref_ok
	_flags["photo"] = photo_ok
	_flags["pad"] = pad_ok
	_flags["readonly"] = readonly_ok
	_flags["i18n"] = i18n_ok
	_report("")


func _install_tracker(tracker) -> void:
	_world.stalled_sites = tracker
	_world._stalled_focus_id = -1
	_world._stalled_focus_name = ""
	_world._stalled_cursor = -1
	_world._refresh_stalled_chip()


func _install_zero_contract() -> bool:
	var zero := StalledSites.new()
	zero.observe(0.0, [])
	_install_tracker(zero)
	var ok := _check(
		_world.stalled_sites.count() == 0
		and not _world.stalled_chip.visible
		and not _world.stalled_action_button.visible
		and _world._stalled_focus_id == -1
		and _world._stalled_cursor == -1,
		"zero.hidden"
	)
	var camera_before := Vector2(_world.mayor_camera.target.x, _world.mayor_camera.target.z)
	ok = _check(not _world._activate_stalled_site(), "zero.noop") and ok
	var action: Dictionary = _world.last_stalled_action()
	ok = _check(
		bool(action.get("none", false))
		and int(action.get("id", -1)) == -1
		and int(action.get("index", 0)) == 0
		and int(action.get("total", -1)) == 0
		and not bool(action.get("grouped", true))
		and str(action.get("text", ""))
			== _world.i18n.t("base.ui.stalled.action.none"),
		"zero.action"
	) and ok
	ok = _check(
		_world.stalled_chip_a11y.accessibility_live == ToastA11y.A11Y_LIVE_POLITE
		and _world.stalled_chip_a11y.text
			== _world.i18n.t("base.ui.stalled.action.none")
		and _world.stalled_chip_a11y.text.length() <= A11Y_LIMIT,
		"zero.live"
	) and ok
	ok = _check(
		absf(_world.mayor_camera.target.x - camera_before.x) < 0.01
		and absf(_world.mayor_camera.target.z - camera_before.y) < 0.01
		and not _world._dispatch_gamepad("stalled_sites"),
		"zero.camera_and_pad"
	) and ok
	return ok


func _check_chip_group_i18n() -> bool:
	var ok := true
	var keys := [
		"base.ui.stalled.chip",
		"base.ui.stalled.chip_focus",
		"base.ui.stalled.chip_grouped",
		"base.ui.stalled.chip_grouped_focus",
		"base.ui.stalled.action.button",
		"base.ui.stalled.action.button_grouped",
		"base.ui.stalled.action.hint",
		"base.ui.stalled.action.hint_grouped",
		"base.ui.stalled.action.none",
	]
	for key in keys:
		var en: String = str(WorldI18n.TABLES["en"].get(key, ""))
		var de: String = str(WorldI18n.TABLES["de"].get(key, ""))
		var pseudo_len := maxi(en.length() + 2, ceili(float(en.length()) * 1.3))
		ok = _check(
			not en.is_empty()
			and not de.is_empty()
			and en != de
			and pseudo_len <= A11Y_LIMIT
			and not en.contains("!base.ui.")
			and not de.contains("!base.ui."),
			"i18n.%s" % key
		) and ok

	# Large EN display.
	var en_large := StalledSites.new()
	en_large.observe(0.0, _synthetic_sites(120, 4000))
	_install_tracker(en_large)
	_world.i18n.set_locale("en")
	_world._refresh_stalled_chip()
	ok = _check(
		_world.stalled_chip_label.text == "120 stalled"
		and _world.stalled_action_button.text == "Inspect stalled (120)",
		"i18n.en_grouped_passive"
	) and ok
	# Large DE display and live action.
	_world.i18n.set_locale("de")
	_world._refresh_stalled_chip()
	ok = _check(
		_world.stalled_chip_label.text == "120 stockend"
		and _world.stalled_action_button.text == "Baustelle prüfen (120)",
		"i18n.de_grouped_passive"
	) and ok
	_world.stalled_action_button.pressed.emit()
	var de_action: Dictionary = _world.last_stalled_action()
	ok = _check(
		_world.stalled_chip_label.text.begins_with("120 stockend · 1/120")
		and str(de_action.get("text", "")).begins_with(
			"120 stockend · 1/120"
		)
		and _world.stalled_chip_a11y.text == str(de_action.get("text", ""))
		and _world.stalled_chip_a11y.text.length() <= A11Y_LIMIT
		and _world.stalled_chip_a11y.accessibility_live == ToastA11y.A11Y_LIVE_POLITE
		and _world.stalled_chip_label.accessibility_name.length() <= A11Y_LIMIT
		and not _world.stalled_action_button.accessibility_description.contains(
			"!base.ui."
		),
		"i18n.de_grouped_focus"
	) and ok
	# DE locale digit grouping and overflow summary.
	var de_overflow := StalledSites.new()
	de_overflow.observe(0.0, _synthetic_sites(
		StalledSites.GROUP_OVERFLOW_CAP + 51, 5000
	))
	_install_tracker(de_overflow)
	_world.i18n.set_locale("de")
	_world._refresh_stalled_chip()
	ok = _check(
		_world.stalled_chip_label.text == "9.999+ stockend"
		and _world.stalled_action_button.text == "Baustelle prüfen (9.999+)",
		"i18n.de_overflow_digits"
	) and ok
	_world.i18n.set_locale("en")
	_world._refresh_stalled_chip()
	ok = _check(
		_world.stalled_chip_label.text == "9,999+ stalled"
		and _world.stalled_action_button.text == "Inspect stalled (9,999+)",
		"i18n.en_restored"
	) and ok
	return ok


func _synthetic_sites(count: int, start_id: int) -> Array:
	var sites: Array = []
	for index in count:
		sites.append({"id": start_id + index, "stall_reason": "crew"})
	return sites


func _report(reason: String) -> void:
	var failed_reason := reason
	if failed_reason == "" and not _failures.is_empty():
		failed_reason = ",".join(_failures)
	if failed_reason == "":
		print(
			"STALLED_CHIP_GROUP status=ok checks=%d small=1 large=1 cycle=1 clamp=1 bounded=1 pref=1 photo=1 pad=1 readonly=1 i18n=1"
			% _checks
		)
		print("STALLED_CHIP_GROUP_SMOKE status=ok")
		get_tree().quit(0)
		return
	print(
		"STALLED_CHIP_GROUP status=failed checks=%d small=%d large=%d cycle=%d clamp=%d bounded=%d pref=%d photo=%d pad=%d readonly=%d i18n=%d reason=%s"
		% [
			_checks,
			1 if bool(_flags["small"]) else 0,
			1 if bool(_flags["large"]) else 0,
			1 if bool(_flags["cycle"]) else 0,
			1 if bool(_flags["clamp"]) else 0,
			1 if bool(_flags["bounded"]) else 0,
			1 if bool(_flags["pref"]) else 0,
			1 if bool(_flags["photo"]) else 0,
			1 if bool(_flags["pad"]) else 0,
			1 if bool(_flags["readonly"]) else 0,
			1 if bool(_flags["i18n"]) else 0,
			failed_reason,
		]
	)
	print("STALLED_CHIP_GROUP_SMOKE status=failed")
	get_tree().quit(1)


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


func _ensure_blueprint() -> String:
	var root := OS.get_user_data_dir().path_join("stalled_chip_group_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	var path := root.path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not _world.core.create_editor_volume(0, 0, 0):
		return ""
	if not _world.core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = _world.core.editor_save_blueprint(
		path, "local:acceptance_house", BUILDING_NAME
	)
	if not bool(saved.get("ok", false)):
		return ""
	return path


func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP
				)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, _blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _place_one(x: float, z: float) -> int:
	var spot := _find_spot(x, z)
	var result: Dictionary = _world.core.world_place_blueprint(
		SEED, _blueprint_path, spot.x, spot.y, 0.0
	)
	if not bool(result.get("ok", false)):
		_check(
			false,
			"place:%s" % str(result.get("error_code", result.get("error", "unknown")))
		)
		return -1
	var placement = result.get("placement", {})
	if not (placement is Dictionary):
		return -1
	return int((placement as Dictionary).get("id", -1))
