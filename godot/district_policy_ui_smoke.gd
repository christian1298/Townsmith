extends Node

## Headless contract for the in-game F1 district policy rate and service
## funding editor (docs/101, docs/100 B-80, docs/57 §5.3).
##
## Boots the real world scene, builds a small city with a completed home,
## workshop, and school so the treasury budget breakdown has a real civic
## upkeep base, then drives the real dashboard keys and panel:
##   - F1 + P creates a neutral policy; the dashboard row names all four values;
##   - Shift+D opens the editor; Confirm is disabled and saving writes identical
##     bytes with no `zone_rates`;
##   - keyboard preview shows old -> new, live bridge projections, and bounded
##     clamp reasons while store/world checksums stay unchanged;
##   - explicit Cancel discards pending values and returns focus to the row;
##   - explicit Confirm writes res/com/ind/funding, survives a save/load reload,
##     and updates the dashboard row;
##   - pad A opens from the row, D-pad steps and walks the focus ring, B cancels;
##   - Esc closes, Reduced motion opens instantly, photo mode hides the panel;
##   - EN/DE labels differ, never leak keys, and every a11y name/description
##     stays inside 120 characters after pseudo expansion.
##
## Prints exactly:
##   DISTRICT_POLICY_UI status=ok checks=<n> res=1 com=1 ind=1 clamp=1 cancel=1 confirm=1 persist=1 projection=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const SEED := 2026
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const ADVANCE_STEP := 60.0
const MAX_COMPLETE_CALLS := 200
const PROJECTION_RESIDENTS := 1000
const PROJECTION_JOBS := 500
const SAVE_PATH := "user://district_policy_ui_smoke.json"
const NEUTRAL_PATH := "user://district_policy_ui_smoke_neutral.json"

var _world
var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	_remove(SAVE_PATH)
	_remove(NEUTRAL_PATH)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_world.reset_notification_history()
	var panel = _world.district_policy_panel
	if not _check(panel != null and _world.dashboard_policy_button != null, "setup.controls"):
		return _report()

	# --- Real city fixture for the treasury upkeep reference ----------------
	if not _ensure_city():
		return _report()
	var workshop_id := _find_job_id()
	if not _check(workshop_id >= 0, "fixture.workshop_id"):
		return _report()
	var service_added: Dictionary = _world.core.service_add_site(SEED, workshop_id, "school")
	if not _check(bool(service_added.get("ok", false)), "fixture.service"):
		return _report()
	var reference: Dictionary = _world._policy_service_upkeep_reference()
	if not _check(bool(reference.get("ok", false)) and float(reference.get("base_per_day", 0.0)) > 0.0, "fixture.upkeep_base"):
		return _report()

	# --- F1 dashboard row and neutral policy --------------------------------
	_key(_world, KEY_F1)
	if not _check(_world.dashboard_visible and _world.dashboard_policy_button.visible, "dashboard.open"):
		return _report()
	_key(_world, KEY_P)
	var neutral_state: Dictionary = _world.core.district_policies_state(SEED)
	var policies: Array = neutral_state.get("policies", [])
	if not _check(int(neutral_state.get("count", -1)) == 1 and policies.size() == 1, "neutral.created"):
		return _report()
	var policy_id := int((policies[0] as Dictionary).get("id", 0))
	if not _check(policy_id == 1, "neutral.id"):
		return _report()
	_world._update_dashboard()
	if not _check(_world.dashboard_policy_detail.text.contains("100"), "dashboard.row_summary"):
		return _report()
	var neutral_save: Dictionary = _world.core.world_save(
		ProjectSettings.globalize_path(NEUTRAL_PATH)
	)
	if not _check(bool(neutral_save.get("ok", false)), "neutral.save"):
		return _report()
	var neutral_text_before := FileAccess.get_file_as_string(NEUTRAL_PATH)
	if not _check(not neutral_text_before.contains("zone_rates"), "neutral.no_zone_rates"):
		return _report()

	# --- Shift+D opens; unchanged preview writes nothing --------------------
	_key(_world, KEY_D, true)
	if not _check(panel.is_open() and panel.visible, "open.shift_d"):
		return _report()
	if not _check(panel.title_text() == "District policy rates", "open.title"):
		return _report()
	if not _check(panel.policy_id() == policy_id and panel.target_ok(), "open.target"):
		return _report()
	if not _check(panel.focused_id() == "residential", "open.focus_first"):
		return _report()
	if not _check(panel.confirm_disabled(), "open.confirm_disabled"):
		return _report()
	if not _check(
		panel.row_text("residential") == "Residential rate: 100%"
		and panel.row_text("commercial") == "Commercial rate: 100%"
		and panel.row_text("industrial") == "Industrial rate: 100%"
		and panel.row_text("funding") == "Service funding: 100%",
		"open.rows"
	):
		return _report()
	var baseline_projection: Dictionary = _world.core.district_policy_zone_projection(
		SEED, policy_id, 100, 100, 100, PROJECTION_RESIDENTS, PROJECTION_JOBS
	)
	if not _check(
		bool(baseline_projection.get("ok", false))
		and panel.zone_projection_text().contains(
			_world.i18n.format_float(float(baseline_projection.get("monthly_income", 0.0)), 0)
		),
		"open.projection"
	):
		return _report()
	var base_month := float(reference.get("base_per_day", 0.0)) * float(reference.get("month_days", 30.0))
	if not _check(
		panel.funding_projection_text().contains(_world.i18n.format_float(base_month, 0)),
		"open.funding_projection"
	):
		return _report()
	var policy_checksum := str(neutral_state.get("checksum", ""))
	var world_checksum := str(_world.core.world_placement_checksum())
	var population_checksum := str(_world.core.population_checksum())
	var construction_checksum := str(_world.core.construction_checksum())
	var unchanged: Dictionary = _world._confirm_district_policy_changes({
		"residential": 100, "commercial": 100, "industrial": 100, "funding": 100,
	})
	if not _check(bool(unchanged.get("ok", false)) and bool(unchanged.get("unchanged", false)), "unchanged.noop"):
		return _report()
	if not _check(
		str(_world.core.district_policies_state(SEED).get("checksum", "")) == policy_checksum,
		"unchanged.checksum"
	):
		return _report()
	_key(_world, KEY_ESCAPE)
	if not _check(
		not panel.is_open()
		and _world.dashboard_visible
		and _world.get_viewport().gui_get_focus_owner() == _world.dashboard_policy_button,
		"cancel.esc_focus"
	):
		return _report()
	if not _check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "cancel.no_pause"):
		return _report()
	_world.core.world_save(ProjectSettings.globalize_path(NEUTRAL_PATH))
	var neutral_text_after := FileAccess.get_file_as_string(NEUTRAL_PATH)
	if not _check(neutral_text_after == neutral_text_before, "neutral.bytes_identical"):
		return _report()

	# --- Preview: res/com/ind/funding, clamp reason, live projection --------
	var res_ok := false
	var com_ok := false
	var ind_ok := false
	var clamp_ok := false
	var projection_ok := false
	var cancel_ok := false
	_key(_world, KEY_D, true)
	if not _check(panel.is_open(), "preview.open"):
		return _report()
	_key(_world, KEY_RIGHT)
	if not _check(
		panel.pending_value("residential") == 105
		and panel.row_text("residential") == "Residential rate: 100% → 105%"
		and not panel.confirm_disabled(),
		"preview.res_pending"
	):
		return _report()
	if not _check(
		str(_world.core.district_policies_state(SEED).get("checksum", "")) == policy_checksum
		and str(_world.core.world_placement_checksum()) == world_checksum
		and str(_world.core.population_checksum()) == population_checksum
		and str(_world.core.construction_checksum()) == construction_checksum,
		"preview.readonly"
	):
		return _report()
	_key(_world, KEY_LEFT)
	if not _check(
		panel.pending_value("residential") == 100 and panel.confirm_disabled(),
		"preview.return_clean"
	):
		return _report()
	for _step in 11:
		_key(_world, KEY_RIGHT)
	clamp_ok = _check(
		panel.pending_value("residential") == 150
		and panel.row_text("residential") == "Residential rate: 100% → 150%"
		and panel.status_text().contains("50–150%")
		and panel.status_kind() == "warning",
		"clamp.reason"
	)
	for _step in 4:
		_key(_world, KEY_LEFT)
	_key(_world, KEY_DOWN)
	for _step in 4:
		_key(_world, KEY_RIGHT)
	_key(_world, KEY_DOWN)
	for _step in 2:
		_key(_world, KEY_LEFT)
	_key(_world, KEY_DOWN)
	_key(_world, KEY_RIGHT)
	if not _check(
		panel.pending_value("residential") == 130
		and panel.pending_value("commercial") == 120
		and panel.pending_value("industrial") == 90
		and panel.pending_value("funding") == 105
		and panel.row_text("funding") == "Service funding: 100% → 105%",
		"preview.values"
	):
		return _report()
	var expected_zone: Dictionary = _world.core.district_policy_zone_projection(
		SEED, policy_id, 130, 120, 90, PROJECTION_RESIDENTS, PROJECTION_JOBS
	)
	var expected_funding: Dictionary = _world.core.district_policy_service_funding_projection(
		SEED, policy_id, 105, float(reference.get("base_per_day", 0.0))
	)
	var expected_month_days := float(reference.get("month_days", 30.0))
	var expected_upkeep := float(expected_funding.get("projected_upkeep_per_day", 0.0)) * expected_month_days
	projection_ok = _check(
		panel.zone_projection_text().contains(
			_world.i18n.format_float(float(expected_zone.get("monthly_income", 0.0)), 0)
		)
		and panel.funding_projection_text().contains(
			_world.i18n.format_float(expected_upkeep, 0)
		)
		and panel.zone_projection_text() != "",
		"projection.live"
	)
	if not _check(
		str(_world.core.district_policies_state(SEED).get("checksum", "")) == policy_checksum
		and str(_world.core.world_placement_checksum()) == world_checksum
		and str(_world.core.population_checksum()) == population_checksum
		and str(_world.core.construction_checksum()) == construction_checksum,
		"preview.checksums_unchanged"
	):
		return _report()
	# Explicit Cancel button via the focus ring discards everything.
	_key(_world, KEY_DOWN)
	if not _check(panel.focused_id() == "confirm", "cancel.focus_confirm"):
		return _report()
	_key(_world, KEY_DOWN)
	if not _check(panel.focused_id() == "cancel", "cancel.focus_cancel"):
		return _report()
	_key(_world, KEY_ENTER)
	cancel_ok = _check(
		not panel.is_open()
		and _world.get_viewport().gui_get_focus_owner() == _world.dashboard_policy_button
		and str(_world.core.district_policies_state(SEED).get("checksum", "")) == policy_checksum
		and panel.committed_value("funding") == 100,
		"cancel.restore"
	)
	if not _check(
		str(_world.core.world_placement_checksum()) == world_checksum
		and str(_world.core.population_checksum()) == population_checksum
		and str(_world.core.construction_checksum()) == construction_checksum,
		"cancel.readonly"
	):
		return _report()

	# --- Confirm applies res/com/ind/funding through the real setters -------
	_key(_world, KEY_D, true)
	if not _check(panel.is_open() and panel.committed_value("residential") == 100, "confirm.reopen_committed"):
		return _report()
	for _step in 6:
		_key(_world, KEY_RIGHT)
	_key(_world, KEY_DOWN)
	for _step in 4:
		_key(_world, KEY_RIGHT)
	_key(_world, KEY_DOWN)
	for _step in 2:
		_key(_world, KEY_LEFT)
	_key(_world, KEY_DOWN)
	_key(_world, KEY_RIGHT)
	_key(_world, KEY_DOWN)
	if not _check(panel.focused_id() == "confirm", "confirm.focus_confirm"):
		return _report()
	_key(_world, KEY_ENTER)
	var saved_state: Dictionary = _world.core.district_policies_state(SEED)
	var saved_policy: Dictionary = (saved_state.get("policies", []) as Array)[0]
	var saved_rates: Dictionary = saved_policy.get("zone_rates", {})
	res_ok = _check(int(saved_rates.get("residential", 0)) == 130, "confirm.res")
	com_ok = _check(int(saved_rates.get("commercial", 0)) == 120, "confirm.com")
	ind_ok = _check(int(saved_rates.get("industrial", 0)) == 90, "confirm.ind")
	var confirm_ok := _check(
		not panel.is_open()
		and _world.get_viewport().gui_get_focus_owner() == _world.dashboard_policy_button
		and int(saved_policy.get("service_funding_percent", 0)) == 105
		and absf(float(saved_policy.get("service_funding", 0.0)) - 1.05) < 0.001
		and _world.dashboard_policy_detail.text.contains("130")
		and _world.dashboard_policy_detail.text.contains("120")
		and _world.dashboard_policy_detail.text.contains("90"),
		"confirm.values"
	)
	var confirmed_checksum := str(saved_state.get("checksum", ""))
	if not _check(confirmed_checksum != policy_checksum, "confirm.checksum_changed"):
		return _report()

	# --- Persist through save/load and live reload --------------------------
	var saved: Dictionary = _world.core.world_save(ProjectSettings.globalize_path(SAVE_PATH))
	if not _check(bool(saved.get("ok", false)), "persist.save"):
		return _report()
	var saved_text := FileAccess.get_file_as_string(SAVE_PATH)
	if not _check(
		saved_text.contains("\"zone_rates\"") and saved_text.contains("\"service_funding\""),
		"persist.saved_fields"
	):
		return _report()
	var fresh = TownsmithCore.new()
	var loaded: Dictionary = fresh.world_load(ProjectSettings.globalize_path(SAVE_PATH), SEED)
	if not _check(bool(loaded.get("ok", false)), "persist.load"):
		return _report()
	var loaded_state: Dictionary = fresh.district_policies_state(SEED)
	var loaded_policy: Dictionary = (loaded_state.get("policies", []) as Array)[0]
	var loaded_rates: Dictionary = loaded_policy.get("zone_rates", {})
	var persist_ok := _check(
		int(loaded_rates.get("residential", 0)) == 130
		and int(loaded_rates.get("commercial", 0)) == 120
		and int(loaded_rates.get("industrial", 0)) == 90
		and int(loaded_policy.get("service_funding_percent", 0)) == 105
		and str(loaded_state.get("checksum", "")) == confirmed_checksum,
		"persist.roundtrip"
	)
	var reloaded: Dictionary = _world.core.world_load(ProjectSettings.globalize_path(SAVE_PATH), SEED)
	if not _check(bool(reloaded.get("ok", false)), "persist.live_reload"):
		return _report()
	_world._update_dashboard()
	if not _check(
		_world.dashboard_policy_detail.text.contains("130")
		and _world.dashboard_policy_detail.text.contains("105"),
		"persist.dashboard_row"
	):
		return _report()

	# --- Pad: open from row, step, focus ring, B cancels --------------------
	var pad_ok := false
	if not _check(_world._focus_dashboard_policy_row(), "pad.focus_row"):
		return _report()
	_pad(_world, JOY_BUTTON_A)
	if not _check(panel.is_open() and panel.focused_id() == "residential", "pad.open"):
		return _report()
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	if not _check(
		panel.pending_value("residential") == 135
		and panel.row_text("residential") == "Residential rate: 130% → 135%",
		"pad.step"
	):
		return _report()
	# Four rows plus Confirm plus Cancel: reach Confirm then Cancel by pad.
	for _step in 5:
		_pad(_world, JOY_BUTTON_DPAD_DOWN)
	var pad_cancel_focus := _check(panel.focused_id() == "cancel", "pad.focus_cancel")
	_pad(_world, JOY_BUTTON_B)
	pad_ok = _check(
		pad_cancel_focus
		and not panel.is_open()
		and _world.get_viewport().gui_get_focus_owner() == _world.dashboard_policy_button
		and int(_world.core.district_policies_state(SEED).get("policies", [{}])[0].get("zone_rates", {}).get("residential", 0)) == 130,
		"pad.cancel_restore"
	)

	# --- Reduced motion instant reveal, Esc close ---------------------------
	var motion_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	_key(_world, KEY_D, true)
	var reduced_ok := _check(
		panel.is_open()
		and panel.open_instant()
		and is_equal_approx(panel.panel_node().modulate.a, 1.0)
		and not UiMotion.is_active(panel.panel_node()),
		"reduced.instant"
	)
	_key(_world, KEY_ESCAPE)
	MenuSettings.apply_reduced_motion(motion_before)
	_check(not panel.is_open(), "reduced.esc_close")

	# --- Photo mode hides the panel and closes it ---------------------------
	_key(_world, KEY_D, true)
	if not _check(panel.is_open(), "photo.open"):
		return _report()
	var entered_photo: bool = _world._enter_photo_mode()
	var photo_hidden := _check(
		entered_photo and not panel.is_open() and not panel.visible,
		"photo.hidden"
	)
	_world._exit_photo_mode()
	_check(photo_hidden and panel.visible and not panel.is_open(), "photo.restore")

	# --- EN / DE labels, a11y bounds after pseudo expansion -----------------
	var en_title: String = panel.title_text()
	var en_row: String = panel.row_text("residential")
	_world.i18n.set_locale("de")
	_world._update_dashboard()
	var de_row_ok := _check(
		_world.dashboard_policy_button.text != "District policy rates · Shift+D"
		and not _world.dashboard_policy_detail.text.contains("!base.ui."),
		"i18n.de_row"
	)
	_key(_world, KEY_D, true)
	var de_title_ok := _check(
		panel.is_open()
		and panel.title_text() != en_title
		and panel.title_text() == "Bezirks-Richtliniensätze"
		and panel.row_text("residential") != en_row
		and not panel.row_text("residential").contains("!base.ui."),
		"i18n.de_panel"
	)
	var a11y_ok := _check_a11y(panel, "de")
	_key(_world, KEY_ESCAPE)
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	_key(_world, KEY_D, true)
	a11y_ok = _check_a11y(panel, "en") and a11y_ok
	_check(
		panel.title_text() == en_title and panel.row_text("residential") == en_row,
		"i18n.en_restore"
	)
	_key(_world, KEY_ESCAPE)
	var final_focus: Node = _world.get_viewport().gui_get_focus_owner()
	_check(final_focus == _world.dashboard_policy_button, "close.focus_row")

	_remove(SAVE_PATH)
	_remove(NEUTRAL_PATH)
	var all_flags := _check(
		res_ok and com_ok and ind_ok and clamp_ok and cancel_ok and confirm_ok
		and persist_ok and projection_ok and pad_ok and reduced_ok
		and de_row_ok and de_title_ok and a11y_ok,
		"flags"
	)
	if all_flags:
		print(
			"DISTRICT_POLICY_UI status=ok checks=%d res=1 com=1 ind=1 clamp=1 cancel=1 confirm=1 persist=1 projection=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	_report()


func _check_a11y(panel, locale: String) -> bool:
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var entries: Dictionary = snapshot.get("entries", {})
	var ok := true
	for key in entries.keys():
		var entry: Dictionary = entries[key]
		var name_text := str(entry.get("name", ""))
		var desc := str(entry.get("description", ""))
		if name_text.is_empty() or desc.is_empty():
			ok = false
			_failures.append("a11y.%s.%s.empty" % [locale, key])
			continue
		if name_text.contains("!base.ui.") or desc.contains("!base.ui."):
			ok = false
			_failures.append("a11y.%s.%s.leak" % [locale, key])
		if name_text.length() > 120 or desc.length() > 120:
			ok = false
			_failures.append("a11y.%s.%s.length" % [locale, key])
		if _pseudo_length(name_text) > 120 or _pseudo_length(desc) > 120:
			ok = false
			_failures.append("a11y.%s.%s.pseudo" % [locale, key])
	if str(snapshot.get("live", "")) != "polite":
		ok = false
		_failures.append("a11y.%s.live" % locale)
	_checks += 1
	return ok


func _pseudo_length(text: String) -> int:
	# Mirrors scripts/check_pseudo_locale.py: accented vowels keep length, then
	# pad to max(len + 2, ceil(len * 1.3)) with markers.
	var length := text.length()
	return maxi(length + 2, int(ceil(float(length) * 1.3)))


func _ensure_city() -> bool:
	_world._refresh_starter_order()
	var home := _place_starter("base:cottage", 169.0, 125.0)
	var workshop := _place_starter("base:workshop", 195.0, 139.0)
	if not _check(home >= 0 and workshop >= 0, "fixture.place"):
		return false
	if not _check(_advance_until_complete([home, workshop]), "fixture.complete"):
		return false
	for _step in 12:
		if int(_world.core.city_summary().get("population", 0)) > 0:
			break
		_world.core.population_tick(SEED, 120.0)
	return _check(int(_world.core.city_summary().get("population", 0)) > 0, "fixture.residents")


func _place_starter(kind: String, x: float, z: float) -> int:
	var index: int = _world.starter_ids.find(kind)
	if index < 0:
		return -1
	if not _world._select_starter(index, false):
		return -1
	var spot := _find_spot(x, z)
	_world.target_x = spot.x
	_world.target_z = spot.y
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _world.preview_valid:
		return -1
	if not _world._place_at_target():
		return -1
	return _newest_id()


func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, _world.blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _newest_id() -> int:
	var best := -1
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return best
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary:
			best = maxi(best, int(placement.get("id", -1)))
	return best


func _find_job_id() -> int:
	var state: Dictionary = _world.core.world_placements()
	for placement in state.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			return int(placement.get("id", -1))
	return -1


func _all_complete(ids: Array) -> bool:
	var sites := {}
	var state: Dictionary = _world.core.construction_sites()
	for site in state.get("sites", []):
		if site is Dictionary:
			sites[int(site.get("id", -1))] = site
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


func _key(world, code: int, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.shift_pressed = shift
	world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _report() -> void:
	if _failures.is_empty():
		print(
			"DISTRICT_POLICY_UI status=ok checks=%d res=1 com=1 ind=1 clamp=1 cancel=1 confirm=1 persist=1 projection=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("District policy UI smoke failed: " + ", ".join(_failures))
	print("DISTRICT_POLICY_UI status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
