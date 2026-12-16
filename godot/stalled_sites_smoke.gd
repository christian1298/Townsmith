extends Node3D

## Headless contract for stalled-construction hints (docs/100 B-35).
##
## Boots the real world scene so every assertion drives the real bridge
## construction tick, the real stall tracker, the real toast sink, the real
## notification history, and the real Mayor-camera focus path.
##
## Covered:
##   detect  - a stall shorter than the threshold says nothing; crossing it
##             emits exactly one warning that names the site and the reason
##   dedupe  - the same stall never repeats, however long it lasts
##   resume  - restoring crew clears the episode; a later stall is a new
##             episode with its own single notice
##   clear   - completion, and a site that leaves the store, forget the episode
##   pref    - the construction preference `off` silences the toast and the
##             history row while the chip still counts the stall
##   focus   - the toast carries the site's own anchor and the focus action
##             flies the camera there
##   i18n    - EN and DE text
##
## Presentation only: the placement and construction checksums never move.
##
## Run with `--headless`; prints one stable line plus the smoke marker.

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const StalledSites = preload("res://stalled_sites.gd")
const WorldI18n = preload("res://world_i18n.gd")
const ToastA11y = preload("res://toast_a11y.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const SECOND_X := 193.0
const SECOND_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const ADVANCE_STEP := 60.0
const MAX_COMPLETE_CALLS := 200

var _world
var _checks := 0
var _duplicates := 0
var _failures: PackedStringArray = []
var _blueprint_path := ""
var _chip_flags := {
	"click": false,
	"cycle": false,
	"wrap": false,
	"zero": false,
	"focus": false,
	"readonly": false,
	"pad": false,
	"i18n": false,
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	# Every tick is driven below, so no construction progress can land between
	# an assertion and its observation.
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_world.reset_notification_history()
	_world._reset_stalled_sites()
	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_report("blueprint")
		return
	var placement_checksum := ""

	# --- tracker contract without the bridge ------------------------------
	var tracker = StalledSites.new()
	_check(tracker.count() == 0, "module.empty")
	var sweep: Array = tracker.observe(0.0, [{"id": 9, "stall_reason": "materials"}])
	_check(sweep.is_empty(), "module.first_sweep")
	_check(tracker.count() == 1, "module.tracked")
	_check(tracker.reason_for(9) == "materials", "module.reason")
	_check(tracker.observe(19.9, [{"id": 9, "stall_reason": "materials"}]).is_empty(),
		"module.below_threshold")
	var crossed: Array = tracker.observe(20.0, [{"id": 9, "stall_reason": "materials"}])
	_check(crossed.size() == 1, "module.threshold")
	_check(tracker.is_notified(9), "module.notified")
	_check(tracker.observe(40.0, [{"id": 9, "stall_reason": "materials"}]).is_empty(),
		"module.dedupe")
	_check(tracker.observe(40.0, []).is_empty() and tracker.count() == 0,
		"module.missing_clears")
	# A reason change inside one episode is still one notice; the episode ends
	# when the site resumes, not when the bridge picks a different reason.
	tracker.reset()
	tracker.observe(0.0, [{"id": 4, "stall_reason": "crew"}])
	var remapped: Array = tracker.observe(25.0, [{"id": 4, "stall_reason": "materials"}])
	_check(remapped.size() == 1 and str(remapped[0].get("code", "")) == "materials",
		"module.remap_once")
	_check(StalledSites.reason_code("payment") == "funds", "module.funds")
	_check(StalledSites.reason_code("crew") == "trade", "module.trade")
	_check(StalledSites.reason_code("materials") == "materials", "module.materials")
	_check(StalledSites.reason_code("unknown") == "other", "module.other")
	tracker.reset()

	# --- detect after the threshold ---------------------------------------
	var first_id := _place_one(FIXTURE_X, FIXTURE_Z)
	_check(first_id >= 0, "detect.place")
	_check(not _world.stalled_chip.visible, "detect.chip_hidden")
	_world.core.construction_add_materials(1000000)
	_world.core.construction_set_crew(0)
	_world._advance_construction(10.0, true)
	_check(_stall_reason(first_id) == "crew", "detect.stalled")
	_check(_world.stalled_sites.count() == 1, "detect.count")
	_check(_world.stalled_chip.visible, "detect.chip_visible")
	_check(_world.stalled_chip_label.text == "Stalled sites: 1", "detect.chip_text")
	_check(_world.last_stalled_notice().is_empty(), "detect.before_threshold")
	_check(_world.toast_center.entries().is_empty(), "detect.no_history")
	# 19 simulated seconds past the first stalled observation is still quiet.
	_world._advance_construction(19.0, true)
	_check(_world.last_stalled_notice().is_empty(), "detect.still_quiet")
	_world._advance_construction(2.0, true)
	var notice: Dictionary = _world.last_stalled_notice()
	_check(not notice.is_empty(), "detect.notice")
	_check(int(notice.get("id", -1)) == first_id, "detect.id")
	_check(str(notice.get("reason", "")) == "crew", "detect.reason")
	_check(str(notice.get("code", "")) == "trade", "detect.code")
	_check(bool(notice.get("shown", false)), "detect.shown")
	_check(
		str(notice.get("text", ""))
		== "%s is stalled: no free crew of the required trade." % BUILDING_NAME,
		"detect.text"
	)
	_check(_world.toast_center.entries().size() == 1, "detect.history_once")
	_check(_world.campaign_toast.visible, "detect.banner")

	# --- focus: the toast flies the camera to the site ---------------------
	var focus: Dictionary = notice.get("focus", {})
	_check(not focus.is_empty(), "focus.anchor")
	var placed := _placement_for(first_id)
	var center: PackedFloat32Array = placed.get("center", PackedFloat32Array())
	_check(center.size() == 3, "focus.center")
	_check(absf(float(focus.get("x", 0.0)) - float(center[0])) < 0.01, "focus.x")
	_check(absf(float(focus.get("z", 0.0)) - float(center[2])) < 0.01, "focus.z")
	_check(_world.focus_notification(focus), "focus.action")
	var landed: Dictionary = _world.last_toast_focus()
	_check(absf(float(landed.get("x", 0.0)) - float(center[0])) < 0.01, "focus.camera_x")
	_check(absf(float(landed.get("z", 0.0)) - float(center[2])) < 0.01, "focus.camera_z")

	# --- dedupe: the same stall never repeats -----------------------------
	var accepted := int(_world.toast_a11y.accepted_count())
	var history := int(_world.toast_center.entries().size())
	_world._advance_construction(120.0, true)
	_check(_world.stalled_sites.is_notified(first_id), "dedupe.flagged")
	if _world.toast_center.entries().size() != history \
			or _world.toast_a11y.accepted_count() != accepted:
		_duplicates += 1
	_check(_duplicates == 0, "dedupe.no_repeat")
	_check(str(_world.last_stalled_notice().get("id", -1)) == str(first_id),
		"dedupe.same_notice")

	# --- resume clears, and a later stall is a new episode -----------------
	_world.core.construction_set_crew(4)
	# A material gate only clears once enough stock is delivered, so the resume
	# advance covers most of the build but can never finish it.
	_check(_resume(first_id), "resume.cleared")
	_check(_world.stalled_sites.count() == 0, "resume.count")
	_check(not _world.stalled_chip.visible, "resume.chip_hidden")
	_check(not _world.stalled_sites.is_notified(first_id), "resume.forgot")
	history = _world.toast_center.entries().size()
	_world.core.construction_set_crew(0)
	_world._advance_construction(1.0, true)
	_world._advance_construction(25.0, true)
	_check(_world.toast_center.entries().size() == history + 1, "resume.new_episode")
	_check(str(_world.last_stalled_notice().get("code", "")) == "trade",
		"resume.new_notice")

	# --- completion clears the episode -------------------------------------
	_world.reset_notification_history()
	_world.core.construction_set_crew(4)
	_check(_advance_until_complete([first_id]), "clear.complete")
	_check(_world.stalled_sites.count() == 0, "clear.count")
	_check(not _world.stalled_chip.visible, "clear.chip_hidden")
	_check(not _world.stalled_sites.is_notified(first_id), "clear.forgot")

	# --- the construction preference owns the toast ------------------------
	MenuSettings.apply_notification_pref("construction", "off")
	_world.reset_notification_history()
	var second_id := _place_one(SECOND_X, SECOND_Z)
	_check(second_id >= 0, "pref.place")
	var accepted_off := int(_world.toast_a11y.accepted_count())
	_world.core.construction_set_crew(0)
	_world._advance_construction(1.0, true)
	_world._advance_construction(25.0, true)
	var suppressed: Dictionary = _world.last_stalled_notice()
	_check(int(suppressed.get("id", -1)) == second_id, "pref.notice")
	_check(not bool(suppressed.get("shown", true)), "pref.suppressed")
	_check(_world.toast_a11y.accepted_count() == accepted_off, "pref.no_announce")
	_check(_world.toast_center.entries().is_empty(), "pref.no_history")
	_check(_world.stalled_chip.visible, "pref.chip_counts")
	_check(_world.stalled_chip_label.text == "Stalled sites: 1", "pref.chip_text")
	MenuSettings.apply_notification_pref("construction", "banner_history")

	# --- EN / DE text ------------------------------------------------------
	_world.i18n.set_locale("de")
	_check(
		_world.i18n.t("base.ui.stalled.chip", {"count": "2"}) == "Stockende Baustellen: 2",
		"i18n.de_chip"
	)
	_check(
		_world.i18n.t("base.ui.stalled.toast.funds", {"name": BUILDING_NAME})
		== "%s steht still: Die Staatskasse kann die nächste Rate nicht zahlen."
		% BUILDING_NAME,
		"i18n.de_funds"
	)
	# Resume the still-stalled second site, then stall a fresh third site under
	# DE so the emitted toast is translated end to end.
	_world.core.construction_set_crew(4)
	_check(_resume(second_id), "i18n.resume")
	var third_id := _place_one(FIXTURE_X + 40.0, FIXTURE_Z + 40.0)
	_check(third_id >= 0, "i18n.place")
	_world.core.construction_set_crew(0)
	_world._advance_construction(1.0, true)
	_world._advance_construction(25.0, true)
	_check(int(_world.last_stalled_notice().get("id", -1)) == third_id, "i18n.de_site")
	_check(
		str(_world.last_stalled_notice().get("text", ""))
		== "%s steht still: Kein freier Bautrupp für das nötige Gewerk." % BUILDING_NAME,
		"i18n.de_toast"
	)
	_world.i18n.set_locale("en")
	_check(
		_world.i18n.t("base.ui.stalled.toast.materials", {"name": BUILDING_NAME})
		== "%s is stalled: the material stockpile is too low." % BUILDING_NAME,
		"i18n.en_materials"
	)
	_check(
		_world.i18n.t("base.ui.stalled.chip", {"count": "1"}) == "Stalled sites: 1",
		"i18n.en_chip"
	)

	# --- the notification path is read-only --------------------------------
	# Both checksums are captured after every legitimate mutation (placement,
	# tick, completion), so only the announcement itself can move them now.
	placement_checksum = str(_world.core.world_placement_checksum())
	var construction_checksum := str(_world.core.construction_checksum())
	_check(
		_world._announce_stalled_site({
			"id": third_id, "reason": "crew", "code": "trade", "seconds": 21.0,
		}),
		"readonly.announce"
	)
	_world._refresh_stalled_chip()
	_check(str(_world.core.construction_checksum()) == construction_checksum,
		"readonly.construction")
	_check(str(_world.core.world_placement_checksum()) == placement_checksum,
		"readonly.placement")

	_run_chip_contract()

	_report("")


## Actionable stalled-chip contract (docs/100 B-86): a focusable button attached
## to the passive count chip and the free Ctrl+H / pad MISC2 controls cycle all
## currently stalled sites in ascending id order, wrap, name the building with
## an index/total, focus the camera through the existing anchor path (instant
## under Reduced motion), stay polite in the live region, hide/refuse in photo
## mode, handle zero stalled sites gracefully, and never move a store checksum.
func _run_chip_contract() -> void:
	_world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	MenuSettings.apply_reduced_motion(false)
	_world.reset_notification_history()
	# Finish every earlier construction site first, so the chip contract owns
	# exactly the three stalled sites it places below.
	_world.core.construction_set_crew(4)
	var existing_ids: Array = []
	for raw_id in _sites_by_id().keys():
		existing_ids.append(int(raw_id))
	if not existing_ids.is_empty():
		_advance_until_complete(existing_ids)
	_check(_world.stalled_sites.count() == 0, "chip.baseline_clear")
	var extra_a := _place_one(FIXTURE_X + 80.0, FIXTURE_Z + 80.0)
	var extra_b := _place_one(FIXTURE_X - 80.0, FIXTURE_Z + 80.0)
	var extra_c := _place_one(FIXTURE_X + 80.0, FIXTURE_Z - 80.0)
	_check(extra_a >= 0 and extra_b >= 0 and extra_c >= 0, "chip.place_more")
	_world.core.construction_set_crew(0)
	_world._advance_construction(1.0, true)
	var ids: Array = _world.stalled_sites.ordered_ids()
	var three_ok := _check(ids.size() == 3, "chip.three_stalled")
	three_ok = _check(ids == _sorted_ids(ids), "chip.order_sorted") and three_ok
	three_ok = _check(_world.stalled_chip.visible, "chip.visible") and three_ok
	three_ok = _check(
		_world.stalled_chip.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and _world.stalled_chip.focus_mode == Control.FOCUS_NONE,
		"chip.passive_panel"
	) and three_ok
	three_ok = _check(
		_world.stalled_chip_label.text == "Stalled sites: 3",
		"chip.passive_count"
	) and three_ok
	three_ok = _check(
		_world.stalled_action_button != null
		and _world.stalled_action_button.focus_mode == Control.FOCUS_ALL
		and _world.stalled_action_button.mouse_filter == Control.MOUSE_FILTER_STOP
		and _world.stalled_action_button.is_visible_in_tree(),
		"chip.action_focusable"
	) and three_ok
	var placement_checksum := str(_world.core.world_placement_checksum())
	var construction_checksum := str(_world.core.construction_checksum())
	var economy_checksum := str(_world.core.economy_checksum())

	# --- click: the real button cycles and names/focuses the first site ----
	var click_ok := three_ok
	_world.stalled_action_button.pressed.emit()
	click_ok = _check_chip_action(ids, 0, false, "click") and click_ok
	click_ok = _check(
		_world.stalled_chip_label.text.contains("1/3")
		and _world.stalled_chip_label.text.contains(BUILDING_NAME)
		and _world.stalled_chip_label.text.contains("Stalled sites: 3"),
		"click.chip_hint"
	) and click_ok
	click_ok = _check(
		_world.stalled_chip_a11y != null
		and _world.stalled_chip_a11y.accessibility_live == ToastA11y.A11Y_LIVE_POLITE
		and _world.stalled_chip_a11y.text.contains("1/3")
		and _world.stalled_chip_a11y.text.contains(BUILDING_NAME)
		and _world.stalled_chip_a11y.text.length() <= 120,
		"click.polite_live"
	) and click_ok

	# --- cycle: Ctrl+H and the button advance in id order ----------------
	var cycle_ok := click_ok
	MenuSettings.apply_notification_pref("construction", "off")
	var history_before: int = _world.toast_center.entries().size()
	var accepted_before: int = _world.toast_a11y.accepted_count()
	var focus_before := get_viewport().gui_get_focus_owner()
	_world._smoke_press_key(KEY_H, false, false, true)
	cycle_ok = _check_chip_action(ids, 1, false, "cycle.chord") and cycle_ok
	cycle_ok = _check(
		_world.toast_center.entries().size() == history_before
		and _world.toast_a11y.accepted_count() == accepted_before
		and _world.stalled_chip.visible,
		"cycle.pref_off_action"
	) and cycle_ok
	cycle_ok = _check(
		get_viewport().gui_get_focus_owner() == focus_before,
		"cycle.chord_focus_unchanged"
	) and cycle_ok
	MenuSettings.apply_notification_pref("construction", "banner_history")
	_world.stalled_action_button.pressed.emit()
	cycle_ok = _check_chip_action(ids, 2, false, "cycle.button") and cycle_ok

	# --- wrap: after the last stalled site the cursor returns to the first --
	_world.stalled_action_button.pressed.emit()
	var wrap_ok: bool = _check_chip_action(ids, 0, true, "wrap")

	# --- focus: Reduced motion takes the existing instant camera path -------
	MenuSettings.apply_reduced_motion(true)
	_world.stalled_action_button.pressed.emit()
	var reduced_action: Dictionary = _world.last_stalled_action()
	var reduced_target := _placement_for(int(ids[1]))
	var reduced_center: PackedFloat32Array = reduced_target.get("center", PackedFloat32Array())
	var reduced_landed: Dictionary = _world.last_toast_focus()
	var focus_ok: bool = _check_chip_action(ids, 1, false, "focus.reduced")
	focus_ok = _check(
		bool(reduced_action.get("instant", false))
		and reduced_landed.get("instant", false)
		and reduced_center.size() == 3
		and absf(float(reduced_landed.get("x", 0.0)) - float(reduced_center[0])) < 0.01
		and absf(float(reduced_landed.get("z", 0.0)) - float(reduced_center[2])) < 0.01,
		"focus.reduced_instant"
	) and focus_ok
	MenuSettings.apply_reduced_motion(false)

	# --- photo mode hides and disables the action ---------------------------
	var photo_ok := _check(
		_world._photo_hud_items().has(_world.stalled_chip)
		and _world._photo_hud_items().has(_world.stalled_action_button),
		"photo.items"
	)
	var last_before_photo: Dictionary = _world.last_stalled_action()
	var clicked_before_photo := int(last_before_photo.get("id", -1))
	_world._enter_photo_mode()
	photo_ok = _check(
		not _world.stalled_chip.visible
		and not _world.stalled_action_button.visible
		and not _world.stalled_action_button.is_visible_in_tree(),
		"photo.hidden"
	) and photo_ok
	photo_ok = _check(
		not _world._activate_stalled_site()
		and int(_world.last_stalled_action().get("id", -1)) == clicked_before_photo,
		"photo.disabled"
	) and photo_ok
	_world._exit_photo_mode()
	photo_ok = _check(
		_world.stalled_chip.visible
		and _world.stalled_action_button.visible
		and _world.stalled_action_button.is_visible_in_tree(),
		"photo.restored"
	) and photo_ok
	click_ok = click_ok and photo_ok

	# --- pad: focused A/B and MISC2 dispatch cycle the same chip -----------
	var pad_ok := true
	var current_id := int(_world.last_stalled_action().get("id", -1))
	var current_pos := ids.find(current_id)
	var expected_next := int(ids[(current_pos + 1) % ids.size()])
	_world._ensure_focus_owner()
	_world.stalled_action_button.grab_focus()
	pad_ok = _check(
		get_viewport().gui_get_focus_owner() == _world.stalled_action_button,
		"pad.button_focus"
	) and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_accept")
		and int(_world.last_stalled_action().get("id", -1)) == expected_next
		and get_viewport().gui_get_focus_owner() == _world.stalled_action_button,
		"pad.accept_button"
	) and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_cancel")
		and get_viewport().gui_get_focus_owner() == _world._build_pad,
		"pad.cancel_button"
	) and pad_ok
	var misc_event := InputEventJoypadButton.new()
	misc_event.button_index = JOY_BUTTON_MISC2
	misc_event.pressed = true
	pad_ok = _check(
		_world._gamepad_action_for_event(misc_event) == "stalled_sites",
		"pad.misc2_mapping"
	) and pad_ok
	current_id = int(_world.last_stalled_action().get("id", -1))
	current_pos = ids.find(current_id)
	expected_next = int(ids[(current_pos + 1) % ids.size()])
	_world._ensure_focus_owner()
	pad_ok = _check(
		_world._dispatch_gamepad("stalled_sites")
		and int(_world.last_stalled_action().get("id", -1)) == expected_next,
		"pad.action"
	) and pad_ok

	# --- readonly: cycling never moves a store checksum ---------------------
	var readonly_ok := _check(
		str(_world.core.world_placement_checksum()) == placement_checksum
		and str(_world.core.construction_checksum()) == construction_checksum
		and str(_world.core.economy_checksum()) == economy_checksum,
		"readonly.checksums"
	)

	# --- i18n: EN/DE labels, pseudo bound, bounded a11y, DE live hint -------
	var i18n_ok := _check_chip_i18n(ids)
	_world.i18n.set_locale("en")
	_world._refresh_stalled_chip()

	# --- zero: completing every stalled site is a graceful no-op -----------
	_world.core.construction_set_crew(4)
	var completed := _advance_until_complete(ids)
	var zero_ok := _check(completed, "zero.complete")
	zero_ok = _check(
		_world.stalled_sites.count() == 0
		and not _world.stalled_chip.visible
		and not _world.stalled_action_button.visible,
		"zero.hidden"
	) and zero_ok
	var camera_before := Vector2(_world.mayor_camera.target.x, _world.mayor_camera.target.z)
	zero_ok = _check(not _world._activate_stalled_site(), "zero.noop") and zero_ok
	var zero_action: Dictionary = _world.last_stalled_action()
	zero_ok = _check(
		bool(zero_action.get("none", false))
		and int(zero_action.get("id", -1)) == -1
		and int(zero_action.get("total", -1)) == 0
		and str(zero_action.get("text", ""))
			== _world.i18n.t("base.ui.stalled.action.none"),
		"zero.status"
	) and zero_ok
	zero_ok = _check(
		_world.stalled_chip_a11y.text == _world.i18n.t("base.ui.stalled.action.none")
		and _world.stalled_chip_a11y.accessibility_live == ToastA11y.A11Y_LIVE_POLITE,
		"zero.live"
	) and zero_ok
	zero_ok = _check(
		absf(_world.mayor_camera.target.x - camera_before.x) < 0.01
		and absf(_world.mayor_camera.target.z - camera_before.y) < 0.01
		and not _world._dispatch_gamepad("stalled_sites"),
		"zero.camera_and_pad"
	) and zero_ok

	_chip_flags["click"] = click_ok
	_chip_flags["cycle"] = cycle_ok
	_chip_flags["wrap"] = wrap_ok
	_chip_flags["zero"] = zero_ok
	_chip_flags["focus"] = focus_ok
	_chip_flags["readonly"] = readonly_ok
	_chip_flags["pad"] = pad_ok
	_chip_flags["i18n"] = i18n_ok


## Verify one chip activation expected to select `ids[expected_index]`.
func _check_chip_action(ids: Array, expected_index: int, expected_wrapped: bool, label: String) -> bool:
	var action: Dictionary = _world.last_stalled_action()
	var expected_id := int(ids[expected_index])
	var total := ids.size()
	var ok := _check(
		bool(action.get("ok", false))
		and not bool(action.get("none", true))
		and int(action.get("id", -1)) == expected_id
		and int(action.get("index", 0)) == expected_index + 1
		and int(action.get("total", -1)) == total
		and bool(action.get("wrapped", not expected_wrapped)) == expected_wrapped,
		label + ".state"
	)
	var placement := _placement_for(expected_id)
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	var landed: Dictionary = _world.last_toast_focus()
	var anchor_ok: bool = center.size() == 3 \
		and absf(float(landed.get("x", 0.0)) - float(center[0])) < 0.01 \
		and absf(float(landed.get("z", 0.0)) - float(center[2])) < 0.01
	ok = _check(anchor_ok, label + ".camera") and ok
	var index_text := "%d/%d" % [expected_index + 1, total]
	var chip_text: String = _world.stalled_chip_label.text
	var live_text: String = _world.stalled_chip_a11y.text
	ok = _check(
		chip_text.contains(index_text)
		and chip_text.contains(BUILDING_NAME)
		and live_text.contains(index_text)
		and live_text.contains(BUILDING_NAME)
		and live_text.length() <= 120
		and _world.stalled_chip_a11y.accessibility_live == ToastA11y.A11Y_LIVE_POLITE,
		label + ".hint"
	) and ok
	return ok


func _sorted_ids(ids: Array) -> Array:
	var copy := ids.duplicate()
	copy.sort()
	return copy


func _check_chip_i18n(ids: Array) -> bool:
	var ok := true
	var keys := [
		"base.ui.stalled.chip_focus",
		"base.ui.stalled.action.button",
		"base.ui.stalled.action.button_a11y",
		"base.ui.stalled.action.a11y_name",
		"base.ui.stalled.action.desc",
		"base.ui.stalled.action.hint",
		"base.ui.stalled.action.none",
		"base.ui.menu.settings.actions.stalled_sites",
		"base.ui.controls.row.stalled",
	]
	for key in keys:
		var en: String = str(WorldI18n.TABLES["en"].get(key, ""))
		var de: String = str(WorldI18n.TABLES["de"].get(key, ""))
		var pseudo_len := maxi(en.length() + 2, ceili(float(en.length()) * 1.3))
		ok = _check(
			not en.is_empty()
			and not de.is_empty()
			and en != de
			and pseudo_len <= 120
			and not en.contains("!base.ui."),
			"i18n.%s" % key
		) and ok
	_world.i18n.set_locale("de")
	_world._refresh_stalled_chip()
	ok = _check(
		_world.stalled_action_button.text == _world.i18n.t("base.ui.stalled.action.button")
		and _world.stalled_action_button.text != "Inspect stalled"
		and _world.stalled_chip_label.text.contains("Stockende Baustellen: 3")
		and _world.stalled_chip_label.text.contains(BUILDING_NAME)
		and _world.stalled_action_button.accessibility_name.length() <= 120
		and _world.stalled_action_button.accessibility_description.length() <= 120
		and _world.stalled_chip_label.accessibility_name.length() <= 120
		and not _world.stalled_action_button.accessibility_description.contains("!base.ui."),
		"i18n.de_controls"
	) and ok
	var current_id := int(_world.last_stalled_action().get("id", -1))
	var current_pos := ids.find(current_id)
	var expected_index := (current_pos + 1) % ids.size()
	_world.stalled_action_button.pressed.emit()
	var de_action: Dictionary = _world.last_stalled_action()
	ok = _check(
		int(de_action.get("id", -1)) == int(ids[expected_index])
		and str(de_action.get("text", "")).contains("steht still")
		and str(de_action.get("text", "")).contains("%d/%d" % [expected_index + 1, ids.size()])
		and _world.stalled_chip_a11y.text == str(de_action.get("text", "")),
		"i18n.de_action"
	) and ok
	_world.i18n.set_locale("en")
	_world._refresh_stalled_chip()
	ok = _check(
		_world.stalled_action_button.text == "Inspect stalled"
		and _world.stalled_chip_label.text.contains("Stalled sites: 3"),
		"i18n.en_restored"
	) and ok
	return ok


## One stable marker line. `detect`, `dedupe`, `resume`, `clear`, `pref`,
## `focus`, and `i18n` are pinned to 1 because the checks above fail the run
## otherwise. The actionable-chip contract prints a second marker alongside.
func _chip_flags_ok() -> bool:
	for key in _chip_flags:
		if not bool(_chip_flags[key]):
			return false
	return true


func _report(reason: String) -> void:
	if reason == "" and _failures.is_empty() and _duplicates == 0 \
			and _chip_flags_ok():
		print(
			"STALLED_SITES status=ok checks=%d detect=1 dedupe=1 resume=1 clear=1 pref=1 focus=1 i18n=1"
			% _checks
		)
		print(
			"STALLED_CHIP status=ok checks=%d click=1 cycle=1 wrap=1 zero=1 focus=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		print("STALLED_SITES_SMOKE status=ok")
		print("STALLED_CHIP_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print(
		"STALLED_SITES status=failed checks=%d dup=%d reason=%s"
		% [_checks, _duplicates, detail]
	)
	print(
		"STALLED_CHIP status=failed checks=%d click=%d cycle=%d wrap=%d zero=%d focus=%d readonly=%d pad=%d i18n=%d reason=%s"
		% [
			_checks,
			1 if bool(_chip_flags["click"]) else 0,
			1 if bool(_chip_flags["cycle"]) else 0,
			1 if bool(_chip_flags["wrap"]) else 0,
			1 if bool(_chip_flags["zero"]) else 0,
			1 if bool(_chip_flags["focus"]) else 0,
			1 if bool(_chip_flags["readonly"]) else 0,
			1 if bool(_chip_flags["pad"]) else 0,
			1 if bool(_chip_flags["i18n"]) else 0,
			detail,
		]
	)
	print("STALLED_SITES_SMOKE status=failed")
	print("STALLED_CHIP_SMOKE status=failed")
	get_tree().quit(1)


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


## Deterministic acceptance-house fixture, written under the smoke's own user
## directory so it never touches a real library.
func _ensure_blueprint() -> String:
	var root := OS.get_user_data_dir().path_join("stalled_sites_smoke")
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


## First free, flat, dry spot near `(x, z)`; the bridge validation is the same
## one the player's placement path uses.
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


## Place one fixture house near `(x, z)` and return its placement id, or -1.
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


func _sites_by_id() -> Dictionary:
	var result := {}
	var state = _world.core.construction_sites()
	if typeof(state) != TYPE_DICTIONARY:
		return result
	for site in (state as Dictionary).get("sites", []):
		if site is Dictionary:
			result[int(site.get("id", -1))] = site
	return result


func _stall_reason(id: int) -> String:
	var site: Dictionary = _sites_by_id().get(id, {})
	return str(site.get("stall_reason", ""))


## The placement record for one id, read the same way the world reads it.
func _placement_for(id: int) -> Dictionary:
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return {}
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary and int(placement.get("id", -1)) == id:
			return placement
	return {}


## Advance enough simulated time to let delivered material catch up with the
## current phase target without completing the building: 0.8 of its developer
## duration always clears a material gate and can never finish it.
func _resume(id: int) -> bool:
	var site: Dictionary = _sites_by_id().get(id, {})
	var total := float(site.get("total_s", 0.0))
	var step := maxf(total / 10.0, 10.0)
	for _call in 14:
		if _stall_reason(id) == "":
			return true
		_world._advance_construction(step, true)
	return _stall_reason(id) == ""


func _all_complete(ids: Array) -> bool:
	var sites := _sites_by_id()
	for raw_id in ids:
		var site: Dictionary = sites.get(int(raw_id), {})
		if site.is_empty() or not bool(site.get("complete", false)):
			return false
	return true


func _advance_until_complete(ids: Array) -> bool:
	for _call in MAX_COMPLETE_CALLS:
		if _all_complete(ids):
			return true
		_world._advance_construction(ADVANCE_STEP, true)
	return _all_complete(ids)
