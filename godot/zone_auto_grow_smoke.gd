extends Node3D

## Deterministic headless contract for opt-in automatic zone growth
## (docs/100 B-123, docs/101 Zoning row, docs/57 §5.12, docs/102).
##
## Drives the real world scene, bridge, F1 Zone growth panel, and per-profile
## MenuSettings file:
##   default  - Auto-grow defaults Off, sanitizes wrong types to Off, and the
##              off path never attempts, spawns, or charges
##   toggle   - keyboard Enter/Space and pad A/Left/Right toggle, persist the
##              per-profile [gameplay] zone_auto_grow key, announce politely
##   cadence  - one ready cell per full simulated game day (60 simulated
##              seconds), driven only by the simulated construction tick
##   charge   - the automatic attempt calls the normal handler once, charging
##              the previewed first installment and creating a construction site
##   pause    - D-021 pause resets the debounce and blocks attempts
##   photo    - photo mode resets the debounce, hides the panel, and blocks
##   persist  - toggle survives settings reload and per-profile paths stay
##              isolated with unrelated settings preserved
##   reload   - saving with auto-grow On and reloading never backfills missed
##              days; the next attempt needs a fresh full cadence
##   pad      - Budget -> Grow next -> Auto-grow -> Exit chain, Up/Down move
##              inside the section, and Esc/B confirmation semantics are intact
##   readonly - default Off, empty/refused plans, stale candidates, and
##              unaffordable plans change no checksum, placement, ledger, or
##              save byte; only a real automatic growth charges
##   i18n     - EN/DE labels and announcements differ, no raw keys, pseudo
##              a11y names stay <=120 chars, polite live region, Reduced motion
##
## Prints one stable line:
##   ZONE_AUTO_GROW status=ok checks=<n> default=1 toggle=1 cadence=1 charge=1 pause=1 photo=1 persist=1 reload=1 pad=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const Profile = preload("res://profile.gd")
const ContentI18n = preload("res://content_i18n.gd")

const SEED := 2026
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const STEP := 0.25
const AUTO_GROW_KEYS := [
	"base.ui.zone_growth.auto_grow.off",
	"base.ui.zone_growth.auto_grow.on",
	"base.ui.zone_growth.auto_grow.off_desc",
	"base.ui.zone_growth.auto_grow.on_desc",
	"base.ui.zone_growth.auto_grow.a11y.off",
	"base.ui.zone_growth.auto_grow.a11y.on",
	"base.ui.zone_growth.auto_grow.announce.off",
	"base.ui.zone_growth.auto_grow.announce.on",
	"base.ui.zone_growth.auto_grow.a11y.live",
	"base.ui.zone_growth.auto_grow.a11y.live_desc",
	"base.ui.hud.zone_auto_grow",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _world
var _panel
var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	# 1. Defaults, sanitize, and per-profile persistence helpers.
	var active_settings := MenuSettings.active_settings_path()
	_remove_file(active_settings)
	MenuSettings.apply_zone_auto_grow(false)
	var default_ok := true
	default_ok = _check(bool(MenuSettings.defaults().get("zone_auto_grow", true)) == false, "default.default_false") and default_ok
	default_ok = _check(MenuSettings.sanitize_zone_auto_grow("true") == false, "default.sanitize_string") and default_ok
	default_ok = _check(MenuSettings.sanitize_zone_auto_grow(1) == false, "default.sanitize_int") and default_ok
	default_ok = _check(MenuSettings.sanitize_zone_auto_grow(null) == false, "default.sanitize_null") and default_ok
	default_ok = _check(MenuSettings.sanitize_zone_auto_grow(true) == true, "default.sanitize_bool") and default_ok
	default_ok = _check(MenuSettings.ensure_zone_auto_grow_loaded() == false, "default.ensure_false") and default_ok
	default_ok = _check(MenuSettings.load_zone_auto_grow() == false, "default.load_false") and default_ok
	_check(default_ok, "marker.default")

	var persist_ok := true
	var named_path := str(Profile.profile_paths("zone_auto_grow_smoke")["settings"])
	_remove_tree_if_exists(named_path.get_base_dir())
	persist_ok = _check(named_path.contains("profiles/zone_auto_grow_smoke/"), "persist.named_path") and persist_ok
	# Seed an unrelated audio key, then write only the auto-grow key.
	var seed_cfg := ConfigFile.new()
	seed_cfg.set_value("audio", "master_volume", 77)
	seed_cfg.set_value("settings", "version", MenuSettings.VERSION)
	persist_ok = _check(_save_config(seed_cfg, named_path) == OK, "persist.seed_config") and persist_ok
	persist_ok = _check(MenuSettings.save_zone_auto_grow(true, named_path) == OK, "persist.save_true") and persist_ok
	var loaded_named := MenuSettings.load_from(named_path)
	persist_ok = _check(bool(loaded_named.get("zone_auto_grow", false)), "persist.load_true") and persist_ok
	persist_ok = _check(int(loaded_named.get("volume", 0)) == 77, "persist.preserve_unrelated") and persist_ok
	persist_ok = _check(MenuSettings.load_zone_auto_grow(named_path) == true, "persist.live_true") and persist_ok
	persist_ok = _check(MenuSettings.save_zone_auto_grow(false, named_path) == OK, "persist.save_false") and persist_ok
	persist_ok = _check(not bool(MenuSettings.load_from(named_path).get("zone_auto_grow", true)), "persist.load_false") and persist_ok
	persist_ok = _check(MenuSettings.load_zone_auto_grow(named_path) == false, "persist.live_false") and persist_ok
	# save_to keeps an existing zone_auto_grow value when its optional argument is omitted.
	persist_ok = _check(MenuSettings.save_zone_auto_grow(true, named_path) == OK, "persist.reseed_true") and persist_ok
	persist_ok = _check(MenuSettings.save_to(named_path, 55, false) == OK, "persist.save_to_unrelated") and persist_ok
	var saved_named := MenuSettings.load_from(named_path)
	persist_ok = _check(bool(saved_named.get("zone_auto_grow", false)), "persist.save_to_preserves") and persist_ok
	persist_ok = _check(int(saved_named.get("volume", 0)) == 55, "persist.save_to_volume") and persist_ok
	_remove_tree_if_exists(named_path.get_base_dir())
	MenuSettings.apply_zone_auto_grow(false)
	# The active profile settings path is still the default one and untouched.
	persist_ok = _check(active_settings == "user://settings.cfg", "persist.active_default_path") and persist_ok
	persist_ok = _check(not FileAccess.file_exists(active_settings), "persist.active_untouched") and persist_ok
	_check(persist_ok, "marker.persist_helpers")

	# 2. Real world fresh state and fixture city with one ready painted cell.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_panel = _world.zone_growth_panel
	if _panel == null:
		_report("panel_missing")
		return
	var fresh_ok := true
	fresh_ok = _check(not _panel.auto_grow_enabled(), "fresh.off") and fresh_ok
	fresh_ok = _check(_panel.auto_grow_text() == "Auto-grow: Off", "fresh.text") and fresh_ok
	fresh_ok = _check(_panel.auto_grow_focusable(), "fresh.focusable") and fresh_ok
	fresh_ok = _check(float(_world.zone_auto_grow_snapshot().get("accum", -1.0)) == 0.0, "fresh.accum") and fresh_ok
	fresh_ok = _check(not bool(_world.zone_auto_grow_snapshot().get("running", true)), "fresh.not_running") and fresh_ok
	fresh_ok = _check(not _world.status_label.text.contains("Zone auto-grow"), "fresh.hud_no_line") and fresh_ok
	_check(fresh_ok, "marker.fresh")

	if not _build_fixture():
		_report()
		return
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._update_dashboard()

	# 3. Default Off is read-only across queries and simulated ticks.
	var readonly_ok := true
	var placements_before := int(_world.core.world_placement_count())
	var grow_calls_before: int = _world._zone_grow_calls
	readonly_ok = _check(_panel.grow_button_enabled(), "readonly.grow_ready") and readonly_ok
	# One real simulated tick with the toggle Off advances the city but never
	# attempts growth, spawns a building, or charges the ledger.
	_world._process(STEP)
	readonly_ok = _check(int(_world.core.world_placement_count()) == placements_before, "readonly.off_tick_placements") and readonly_ok
	readonly_ok = _check(_world._zone_grow_calls == grow_calls_before, "readonly.off_tick_calls") and readonly_ok
	readonly_ok = _check(int(_world.zone_auto_grow_snapshot().get("attempts", -1)) == 0, "readonly.off_tick_attempts") and readonly_ok
	var baseline := _checksums(_world.core)
	var baseline_bytes := _write_save("off_baseline.json")
	readonly_ok = _check(not baseline_bytes.is_empty(), "readonly.baseline_save") and readonly_ok
	for _refresh in range(4):
		_world._update_dashboard()
		_world._update_hud()
		_world.core.zone_growth_readiness(SEED)
		_world.core.zone_growth_plan(SEED)
	_world._tick_zone_auto_grow(300.0)
	var off_attempt: Dictionary = _world._attempt_zone_auto_grow()
	readonly_ok = _check(_checksums(_world.core) == baseline, "readonly.off_checksums") and readonly_ok
	readonly_ok = _check(_read_bytes("off_baseline.json") == baseline_bytes, "readonly.off_bytes") and readonly_ok
	readonly_ok = _check(int(_world.core.world_placement_count()) == placements_before, "readonly.off_placements") and readonly_ok
	readonly_ok = _check(_world._zone_grow_calls == grow_calls_before, "readonly.off_calls") and readonly_ok
	readonly_ok = _check(str(off_attempt.get("code", "")) == "not_running", "readonly.off_attempt_refused") and readonly_ok
	readonly_ok = _check(int(_world.zone_auto_grow_snapshot().get("attempts", -1)) == 0, "readonly.off_attempts") and readonly_ok
	_check(readonly_ok, "marker.readonly_off")

	# 4. Toggle via keyboard and pad; persist per profile; polite announcement.
	var toggle_ok := true
	_world._update_dashboard()
	toggle_ok = _check(_panel.focus_auto_grow() and _panel.focused_control_id() == "auto_grow", "toggle.focus") and toggle_ok
	_world._unhandled_input(_key(KEY_ENTER))
	toggle_ok = _check(MenuSettings.zone_auto_grow == true, "toggle.enter_on") and toggle_ok
	toggle_ok = _check(_panel.auto_grow_enabled(), "toggle.panel_on") and toggle_ok
	toggle_ok = _check(_panel.auto_grow_text() == "Auto-grow: On (1/game day)", "toggle.text_on") and toggle_ok
	toggle_ok = _check(_panel.last_announcement() == "Auto-grow on: one ready cell per game day.", "toggle.announce_on") and toggle_ok
	toggle_ok = _check(_panel.live_label().accessibility_live == 1, "toggle.live_polite") and toggle_ok
	toggle_ok = _check(not _panel.live_label().accessibility_description.is_empty(), "toggle.live_desc") and toggle_ok
	toggle_ok = _check(_panel.announce_count() == 1, "toggle.announce_count_1") and toggle_ok
	toggle_ok = _check(_world.status_label.text.contains("Zone auto-grow: On"), "toggle.hud_line") and toggle_ok
	var cfg_after_on := ConfigFile.new()
	toggle_ok = _check(cfg_after_on.load(_global(active_settings)) == OK, "toggle.cfg_load") and toggle_ok
	toggle_ok = _check(bool(cfg_after_on.get_value("gameplay", "zone_auto_grow", false)), "toggle.persist_on") and toggle_ok
	toggle_ok = _check(float(_world.zone_auto_grow_snapshot().get("accum", -1.0)) == 0.0, "toggle.reset_accum") and toggle_ok
	# Pad A toggles Off, pad Right toggles On, keyboard Space toggles Off, Enter On.
	_panel.focus_auto_grow()
	toggle_ok = _check(_world._dispatch_gamepad("ui_accept"), "toggle.pad_a") and toggle_ok
	toggle_ok = _check(not MenuSettings.zone_auto_grow and not _panel.auto_grow_enabled(), "toggle.pad_a_off") and toggle_ok
	toggle_ok = _check(_panel.last_announcement() == "Auto-grow off.", "toggle.pad_a_announce") and toggle_ok
	toggle_ok = _check(_world._dispatch_gamepad("ui_right"), "toggle.pad_right") and toggle_ok
	toggle_ok = _check(MenuSettings.zone_auto_grow and _panel.auto_grow_enabled(), "toggle.pad_right_on") and toggle_ok
	_panel.focus_auto_grow()
	_world._unhandled_input(_key(KEY_ENTER))
	toggle_ok = _check(not MenuSettings.zone_auto_grow and not _panel.auto_grow_enabled(), "toggle.enter_off_again") and toggle_ok
	_world._unhandled_input(_key(KEY_ENTER))
	toggle_ok = _check(MenuSettings.zone_auto_grow and _panel.auto_grow_enabled(), "toggle.enter_on_again") and toggle_ok
	toggle_ok = _check(_panel.announce_count() == 5, "toggle.announce_count_5") and toggle_ok
	# Disk reload simulates a restart with the toggle already On.
	var cfg_on_again := ConfigFile.new()
	toggle_ok = _check(cfg_on_again.load(_global(active_settings)) == OK, "toggle.cfg_reload") and toggle_ok
	toggle_ok = _check(bool(cfg_on_again.get_value("gameplay", "zone_auto_grow", false)), "toggle.cfg_true") and toggle_ok
	MenuSettings.apply_zone_auto_grow(false)
	toggle_ok = _check(MenuSettings.ensure_zone_auto_grow_loaded() == false, "toggle.preview_off") and toggle_ok
	toggle_ok = _check(MenuSettings.load_zone_auto_grow() == true, "toggle.reload_from_disk") and toggle_ok
	_world._update_dashboard()
	toggle_ok = _check(_panel.auto_grow_enabled(), "toggle.panel_after_reload") and toggle_ok
	_check(toggle_ok, "marker.toggle")

	# 5. Focus chain and unchanged confirmation semantics.
	var pad_ok := true
	pad_ok = _check(_panel.focus_grow() and _panel.focused_control_id() == "grow", "pad.grow_focus") and pad_ok
	_world._dispatch_gamepad("ui_down")
	pad_ok = _check(_panel.focused_control_id() == "auto_grow", "pad.grow_to_auto") and pad_ok
	_world._dispatch_gamepad("ui_up")
	pad_ok = _check(_panel.focused_control_id() == "grow", "pad.auto_to_grow") and pad_ok
	_world._dispatch_gamepad("ui_up")
	pad_ok = _check(
		_world.happiness_panel != null and _world.happiness_panel.has_row_focus(),
		"pad.grow_up_leaves_section"
	) and pad_ok
	_world.happiness_panel.focus_last()
	_world._dispatch_gamepad("ui_down")
	pad_ok = _check(_panel.focused_control_id() == "grow", "pad.previous_down_grow") and pad_ok
	_world._dispatch_gamepad("ui_down")
	pad_ok = _check(_panel.focused_control_id() == "auto_grow", "pad.down_to_auto") and pad_ok
	_world._dispatch_gamepad("ui_down")
	pad_ok = _check(_panel.focused_control_id() == "copy", "pad.auto_down_copy") and pad_ok
	_world._dispatch_gamepad("ui_down")
	pad_ok = _check(
		_world.dashboard_visible and not _panel.has_control_focus(),
		"pad.auto_down_leaves_section"
	) and pad_ok
	# Confirmation still defaults to Cancel; B/Esc cancel only the confirmation.
	_panel.focus_grow()
	_world._unhandled_input(_key(KEY_ENTER))
	pad_ok = _check(_panel.confirm_open() and _panel.focused_control_id() == "cancel", "pad.confirm_cancel_default") and pad_ok
	_world._unhandled_input(_key(KEY_B))
	pad_ok = _check(
		not _panel.confirm_open() and _world.dashboard_visible
			and _panel.focused_control_id() == "grow" and MenuSettings.zone_auto_grow,
		"pad.b_cancels_only_confirm"
	) and pad_ok
	_world._unhandled_input(_key(KEY_ENTER))
	pad_ok = _check(_panel.confirm_open(), "pad.esc_setup") and pad_ok
	_world._unhandled_input(_key(KEY_ESCAPE))
	pad_ok = _check(
		not _panel.confirm_open() and _world.dashboard_visible
			and _panel.focused_control_id() == "grow",
		"pad.esc_cancels_only_confirm"
	) and pad_ok
	_check(pad_ok, "marker.pad")

	# 6. Save with auto-grow On and partial cadence, then reload: no backfill.
	var reload_ok := true
	_run_process_seconds(25.0)
	var snap_partial: Dictionary = _world.zone_auto_grow_snapshot()
	reload_ok = _check(absf(float(snap_partial.get("accum", 0.0)) - 25.0) < 0.001, "reload.partial_accum") and reload_ok
	reload_ok = _check(int(snap_partial.get("attempts", -1)) == 0, "reload.partial_no_attempt") and reload_ok
	var fixture_path := _smoke_dir().path_join("fixture.json")
	_remove_file(fixture_path)
	var fixture_saved: Dictionary = _world.core.world_save(fixture_path)
	reload_ok = _check(bool(fixture_saved.get("ok", false)), "reload.fixture_save") and reload_ok
	var placements_before_load := int(_world.core.world_placement_count())
	var calls_before_load: int = _world._zone_grow_calls
	_world.explicit_save = true
	_world.save_path = fixture_path
	reload_ok = _check(_world._load_world(), "reload.load") and reload_ok
	reload_ok = _check(MenuSettings.ensure_zone_auto_grow_loaded() == true, "reload.setting_stays_on") and reload_ok
	reload_ok = _check(float(_world.zone_auto_grow_snapshot().get("accum", -1.0)) == 0.0, "reload.accum_reset") and reload_ok
	reload_ok = _check(int(_world.core.world_placement_count()) == placements_before_load, "reload.no_backfill_place") and reload_ok
	reload_ok = _check(_world._zone_grow_calls == calls_before_load, "reload.no_backfill_calls") and reload_ok
	_world._update_dashboard()
	reload_ok = _check(_panel.auto_grow_enabled(), "reload.panel_on") and reload_ok
	# A fresh full cadence is required: 59.75 simulated seconds do nothing.
	_run_process_seconds(59.5)
	_world._process(STEP)
	reload_ok = _check(int(_world.zone_auto_grow_snapshot().get("attempts", -1)) == 0, "reload.before_cadence_no_attempt") and reload_ok
	reload_ok = _check(int(_world.core.world_placement_count()) == placements_before_load, "reload.before_cadence_no_place") and reload_ok
	# One more tick crosses 60.0 simulated seconds: exactly one normal attempt.
	var plan_before: Dictionary = _world.core.zone_growth_plan(SEED)
	reload_ok = _check(bool(plan_before.get("can_grow", false)), "reload.plan_ready") and reload_ok
	var candidate: Dictionary = plan_before.get("candidate", {})
	var installment := float(candidate.get("installment_cost", 0.0))
	var spent_before := float(_world.core.economy_state().get("construction_spent", 0.0))
	var sites_before := (_world.core.construction_sites().get("sites", []) as Array).size()
	var zone_checksum_before := str(_world.core.zone_state(SEED).get("checksum", ""))
	var placements_before_grow := int(_world.core.world_placement_count())
	var calls_before_grow: int = _world._zone_grow_calls
	_world._process(STEP)
	var auto_snap: Dictionary = _world.zone_auto_grow_snapshot()
	reload_ok = _check(int(auto_snap.get("attempts", -1)) == 1, "cadence.one_attempt") and reload_ok
	reload_ok = _check(int(auto_snap.get("grown", -1)) == 1, "cadence.one_grown") and reload_ok
	reload_ok = _check(str(auto_snap.get("last_code", "")) == "ok", "cadence.last_ok") and reload_ok
	reload_ok = _check(_world._zone_grow_calls == calls_before_grow + 1, "cadence.handler_once") and reload_ok
	reload_ok = _check(bool(_world.last_zone_growth_result.get("ok", false)), "cadence.handler_ok") and reload_ok
	reload_ok = _check(int(_world.core.world_placement_count()) == placements_before_grow + 1, "cadence.placement_added") and reload_ok
	var spent_after := float(_world.core.economy_state().get("construction_spent", 0.0))
	reload_ok = _check(absf((spent_after - spent_before) - installment) < 0.02, "cadence.ledger_charge") and reload_ok
	reload_ok = _check(installment > 0.0, "cadence.installment_positive") and reload_ok
	var sites_after: Array = _world.core.construction_sites().get("sites", [])
	var new_site: Dictionary = {}
	for site in sites_after:
		if site is Dictionary and int((site as Dictionary).get("id", -1)) == int(
			(_world.last_zone_growth_result.get("placement", {}) as Dictionary).get("id", -1)
		):
			new_site = site
	reload_ok = _check(sites_after.size() == sites_before + 1, "cadence.site_added") and reload_ok
	reload_ok = _check(not new_site.is_empty() and not bool(new_site.get("complete", true)), "cadence.site_incomplete") and reload_ok
	reload_ok = _check(str(_world.core.zone_state(SEED).get("checksum", "")) == zone_checksum_before, "cadence.zone_keep") and reload_ok
	var done_text := str(_world.i18n.t("base.ui.zone_growth.done", {
		"name": _starter_display("base:workshop", "Workshop"),
		"x": _world.i18n.format_int(int(candidate.get("x", 0))),
		"z": _world.i18n.format_int(int(candidate.get("z", 0))),
		"cost": _world.i18n.format_float(installment, 2),
	}))
	reload_ok = _check(
		_world.campaign_toast != null and _world.campaign_toast.visible
			and _world.campaign_toast.text == done_text,
		"cadence.toast"
	) and reload_ok
	reload_ok = _check(MenuSettings.zone_auto_grow and _panel.auto_grow_enabled(), "cadence.stays_enabled") and reload_ok
	# No duplicate spend on later ticks within the same day.
	for _step in range(8):
		_world._process(STEP)
	reload_ok = _check(int(_world.zone_auto_grow_snapshot().get("attempts", -1)) == 1, "cadence.no_dup_attempt") and reload_ok
	reload_ok = _check(_world._zone_grow_calls == calls_before_grow + 1, "cadence.no_dup_calls") and reload_ok
	reload_ok = _check(int(_world.core.world_placement_count()) == placements_before_grow + 1, "cadence.no_dup_place") and reload_ok
	_check(reload_ok, "marker.reload_cadence_charge")

	# 7. Pause resets the debounce and blocks attempts (no growth while paused).
	var pause_ok := true
	_world._load_world()
	_world._update_dashboard()
	pause_ok = _check(bool(_world.core.zone_growth_plan(SEED).get("can_grow", false)), "pause.fixture_ready") and pause_ok
	_run_process_seconds(30.0)
	pause_ok = _check(absf(float(_world.zone_auto_grow_snapshot().get("accum", 0.0)) - 30.0) < 0.001, "pause.accum_30") and pause_ok
	var pause_calls: int = _world._zone_grow_calls
	var pause_placements := int(_world.core.world_placement_count())
	var pause_attempts := int(_world.zone_auto_grow_snapshot().get("attempts", 0))
	_world._apply_time_pause(true, "manual")
	pause_ok = _check(_world.time_paused, "pause.paused") and pause_ok
	pause_ok = _check(float(_world.zone_auto_grow_snapshot().get("accum", -1.0)) == 0.0, "pause.reset") and pause_ok
	for _step in range(240):
		_world._process(STEP)
	_world._advance_construction(120.0, true)
	pause_ok = _check(int(_world.zone_auto_grow_snapshot().get("attempts", -1)) == pause_attempts, "pause.no_attempt") and pause_ok
	pause_ok = _check(_world._zone_grow_calls == pause_calls, "pause.no_calls") and pause_ok
	pause_ok = _check(int(_world.core.world_placement_count()) == pause_placements, "pause.no_placements") and pause_ok
	_world._apply_time_pause(false, "manual")
	_run_process_seconds(30.0)
	pause_ok = _check(absf(float(_world.zone_auto_grow_snapshot().get("accum", 0.0)) - 30.0) < 0.001, "pause.resumed_from_zero") and pause_ok
	pause_ok = _check(int(_world.zone_auto_grow_snapshot().get("attempts", -1)) == pause_attempts, "pause.resumed_no_attempt") and pause_ok
	_check(pause_ok, "marker.pause")

	# 8. Photo mode resets, hides the panel, and blocks attempts.
	var photo_ok := true
	_world._load_world()
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._update_dashboard()
	photo_ok = _check(bool(_world.core.zone_growth_plan(SEED).get("can_grow", false)), "photo.fixture_ready") and photo_ok
	_run_process_seconds(30.0)
	var photo_calls: int = _world._zone_grow_calls
	var photo_placements := int(_world.core.world_placement_count())
	var photo_attempts := int(_world.zone_auto_grow_snapshot().get("attempts", 0))
	var photo_grown := int(_world.zone_auto_grow_snapshot().get("grown", 0))
	_world._toggle_photo_mode()
	photo_ok = _check(_world.photo_mode.is_active(), "photo.active") and photo_ok
	photo_ok = _check(float(_world.zone_auto_grow_snapshot().get("accum", -1.0)) == 0.0, "photo.reset") and photo_ok
	photo_ok = _check(not _panel.is_visible_in_tree(), "photo.hidden") and photo_ok
	for _step in range(240):
		_world._process(STEP)
	_world._advance_construction(120.0, true)
	photo_ok = _check(int(_world.zone_auto_grow_snapshot().get("attempts", -1)) == photo_attempts, "photo.no_attempt") and photo_ok
	photo_ok = _check(_world._zone_grow_calls == photo_calls, "photo.no_calls") and photo_ok
	photo_ok = _check(int(_world.core.world_placement_count()) == photo_placements, "photo.no_placements") and photo_ok
	_world._toggle_photo_mode()
	photo_ok = _check(not _world.photo_mode.is_active() and _panel.is_visible_in_tree(), "photo.restored") and photo_ok
	photo_ok = _check(float(_world.zone_auto_grow_snapshot().get("accum", -1.0)) == 0.0, "photo.exit_reset") and photo_ok
	# Reload fixture cleanly, then verify the next grown attempt still waits a full cadence.
	_world._load_world()
	_run_process_seconds(59.75)
	photo_ok = _check(int(_world.zone_auto_grow_snapshot().get("attempts", -1)) == photo_attempts, "photo.after_exit_wait") and photo_ok
	_world._process(STEP)
	photo_ok = _check(int(_world.zone_auto_grow_snapshot().get("attempts", -1)) == photo_attempts + 1, "photo.after_exit_attempt") and photo_ok
	photo_ok = _check(int(_world.zone_auto_grow_snapshot().get("grown", -1)) == photo_grown + 1, "photo.after_exit_grown") and photo_ok
	_check(photo_ok, "marker.photo")

	# 9. Bounded catch-up, refusal, and stale no-spend.
	var refusal_ok := true
	# Load the fixture again and advance 5 days in one batched tick: two bounded attempts.
	_world.core.world_load(fixture_path, SEED)
	_world._reset_zone_auto_grow_cadence()
	_world._update_dashboard()
	var attempts_before_catchup := int(_world.zone_auto_grow_snapshot().get("attempts", 0))
	var grown_before_catchup := int(_world.zone_auto_grow_snapshot().get("grown", 0))
	var refused_before_catchup := int(_world.zone_auto_grow_snapshot().get("refused", 0))
	var catchup_calls: int = _world._zone_grow_calls
	var catchup_placements := int(_world.core.world_placement_count())
	_world._advance_construction(300.0, true)
	var catchup_snap: Dictionary = _world.zone_auto_grow_snapshot()
	refusal_ok = _check(int(catchup_snap.get("attempts", -1)) - attempts_before_catchup == 2, "refusal.catchup_attempts_bounded") and refusal_ok
	refusal_ok = _check(int(catchup_snap.get("grown", -1)) - grown_before_catchup == 1, "refusal.catchup_one_grow") and refusal_ok
	refusal_ok = _check(int(catchup_snap.get("refused", -1)) - refused_before_catchup == 1, "refusal.catchup_one_refuse") and refusal_ok
	refusal_ok = _check(_world._zone_grow_calls == catchup_calls + 1, "refusal.catchup_handler_once") and refusal_ok
	refusal_ok = _check(int(_world.core.world_placement_count()) == catchup_placements + 1, "refusal.catchup_one_place") and refusal_ok
	refusal_ok = _check(float(catchup_snap.get("accum", 60.0)) < 60.0, "refusal.catchup_backlog_dropped") and refusal_ok
	refusal_ok = _check(MenuSettings.zone_auto_grow and _panel.auto_grow_enabled(), "refusal.stays_enabled") and refusal_ok

	# Stale candidate through the normal handler refuses without mutation.
	_world.core.world_load(fixture_path, SEED)
	_world._reset_zone_auto_grow_cadence()
	_world._update_dashboard()
	var stale_plan: Dictionary = _world.core.zone_growth_plan(SEED)
	var stale: Dictionary = (stale_plan.get("candidate", {}) as Dictionary).duplicate(true)
	stale["x"] = int(stale.get("x", 0)) + 1
	var stale_checksum := _checksums(_world.core)
	var stale_balance := float(_world.core.economy_state().get("balance", 0.0))
	var stale_bytes := _write_save("stale.json")
	var stale_calls: int = _world._zone_grow_calls
	_world._on_zone_growth_requested(stale)
	refusal_ok = _check(_world._zone_grow_calls == stale_calls + 1, "refusal.stale_handler_once") and refusal_ok
	refusal_ok = _check(str(_world.last_zone_growth_result.get("code", "")) == "plan_changed", "refusal.stale_code") and refusal_ok
	refusal_ok = _check(_checksums(_world.core) == stale_checksum, "refusal.stale_checksums") and refusal_ok
	refusal_ok = _check(absf(float(_world.core.economy_state().get("balance", 0.0)) - stale_balance) < 0.001, "refusal.stale_balance") and refusal_ok
	refusal_ok = _check(_read_bytes("stale.json") == stale_bytes, "refusal.stale_bytes") and refusal_ok

	# Unaffordable plan: the cadence attempt is refused without any handler call,
	# placement, charge, checksum change, or save byte change.
	var poor_path := _write_zero_balance_copy("fixture.json", "poor.json")
	refusal_ok = _check(not poor_path.is_empty(), "refusal.poor_copy") and refusal_ok
	if not poor_path.is_empty():
		_world.explicit_save = true
		_world.save_path = poor_path
		refusal_ok = _check(_world._load_world(), "refusal.poor_load") and refusal_ok
		_world._update_dashboard()
		var poor_plan: Dictionary = _world.core.zone_growth_plan(SEED)
		refusal_ok = _check(str(poor_plan.get("status", "")) == "insufficient_funds", "refusal.poor_status") and refusal_ok
		var poor_checksum := _checksums(_world.core)
		var poor_balance := float(_world.core.economy_state().get("balance", 0.0))
		var poor_placements := int(_world.core.world_placement_count())
		var poor_bytes := _write_save("poor_baseline.json")
		var poor_calls: int = _world._zone_grow_calls
		var poor_grown := int(_world.zone_auto_grow_snapshot().get("grown", 0))
		_world._tick_zone_auto_grow(60.0)
		var poor_snap: Dictionary = _world.zone_auto_grow_snapshot()
		refusal_ok = _check(str(poor_snap.get("last_code", "")) == "insufficient_funds", "refusal.poor_code") and refusal_ok
		refusal_ok = _check(_world._zone_grow_calls == poor_calls, "refusal.poor_no_handler") and refusal_ok
		refusal_ok = _check(int(poor_snap.get("grown", -1)) == poor_grown, "refusal.poor_no_grow") and refusal_ok
		refusal_ok = _check(int(_world.core.world_placement_count()) == poor_placements, "refusal.poor_no_place") and refusal_ok
		refusal_ok = _check(_checksums(_world.core) == poor_checksum, "refusal.poor_checksums") and refusal_ok
		refusal_ok = _check(absf(float(_world.core.economy_state().get("balance", 0.0)) - poor_balance) < 0.001, "refusal.poor_balance") and refusal_ok
		refusal_ok = _check(_read_bytes("poor_baseline.json") == poor_bytes, "refusal.poor_bytes") and refusal_ok
		refusal_ok = _check(MenuSettings.zone_auto_grow and _panel.auto_grow_enabled(), "refusal.poor_stays_enabled") and refusal_ok
	_check(refusal_ok, "marker.refusal_stale")

	# 10. EN/DE labels, announcements, pseudo bounds, polite live region, Reduced motion.
	var i18n_ok := _check_i18n()
	MenuSettings.apply_reduced_motion(false)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_panel.configure(_world.i18n)
	_world._update_dashboard()

	_report()


func _check_i18n() -> bool:
	var ok := true
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	var pseudo_table: Dictionary = {}
	for key in AUTO_GROW_KEYS:
		var raw_en: String = str(en.raw(key, "en"))
		var raw_de: String = str(de.raw(key, "de"))
		ok = _check(not raw_en.is_empty(), "i18n.en_%s" % key) and ok
		ok = _check(not raw_de.is_empty() and raw_de != raw_en, "i18n.de_%s" % key) and ok
		var pseudo_len := maxi(raw_en.length() + 2, ceili(float(raw_en.length()) * 1.3))
		ok = _check(pseudo_len <= A11Y_NAME_LIMIT, "i18n.pseudo_len_%s" % key) and ok
		pseudo_table[key] = _pseudo_text(raw_en)
	_world.i18n.set_locale("de")
	_panel.configure(_world.i18n)
	_world._update_dashboard()
	_world._update_hud()
	ok = _check(_panel.auto_grow_text() == "Auto-Wachstum: An (1/Spieltag)", "i18n.de_on") and ok
	ok = _check(not _panel.auto_grow_text().contains("!base.ui."), "i18n.de_no_raw") and ok
	ok = _check(_world.status_label.text.contains("Zonen-Auto-Wachstum: An"), "i18n.de_hud") and ok
	_panel.focus_auto_grow()
	_world._unhandled_input(_key(KEY_ENTER))
	ok = _check(not _panel.auto_grow_enabled(), "i18n.de_toggle_off") and ok
	ok = _check(_panel.auto_grow_text() == "Auto-Wachstum: Aus", "i18n.de_off") and ok
	ok = _check(_panel.last_announcement() == "Auto-Wachstum aus.", "i18n.de_announce_off") and ok
	_world._unhandled_input(_key(KEY_ENTER))
	ok = _check(_panel.auto_grow_enabled(), "i18n.de_toggle_on") and ok
	ok = _check(_panel.auto_grow_text() == "Auto-Wachstum: An (1/Spieltag)", "i18n.de_on_again") and ok
	ok = _check(_panel.last_announcement() == "Auto-Wachstum an: eine bereite Zelle pro Spieltag.", "i18n.de_announce_on") and ok
	ok = _check(not _panel.last_announcement().contains("!base.ui."), "i18n.de_announce_no_raw") and ok
	ok = _check(str(de.t("base.ui.hud.zone_auto_grow")) != str(en.t("base.ui.hud.zone_auto_grow")), "i18n.de_hud_differs") and ok
	ok = _check(str(de.t("base.ui.zone_growth.auto_grow.on")) != str(en.t("base.ui.zone_growth.auto_grow.on")), "i18n.de_on_differs") and ok
	# Pseudo-expanded a11y names/descriptions and announcements stay bounded.
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table(pseudo_table)
	_panel.configure(_world.i18n)
	_panel.set_auto_grow(true, false)
	_panel.set_auto_grow(false, true)
	var snap: Dictionary = _panel.accessibility_snapshot()
	var auto_entry: Dictionary = snap.get("auto_grow", {})
	ok = _check(_bounded(auto_entry.get("name", ""), A11Y_NAME_LIMIT), "i18n.pseudo_name") and ok
	ok = _check(_bounded(auto_entry.get("description", ""), A11Y_DESC_LIMIT), "i18n.pseudo_desc") and ok
	ok = _check(not str(auto_entry.get("text", "")).contains("!base.ui."), "i18n.pseudo_no_raw") and ok
	ok = _check(not _panel.last_announcement().is_empty() and _panel.last_announcement().length() <= A11Y_NAME_LIMIT, "i18n.pseudo_announce") and ok
	ok = _check(_panel.live_label().accessibility_live == 1, "i18n.pseudo_live_polite") and ok
	ok = _check(_bounded(_panel.a11y_names().get("auto_grow", ""), A11Y_NAME_LIMIT), "i18n.pseudo_a11y_name") and ok
	ok = _check(_bounded(_panel.a11y_descriptions().get("auto_grow", ""), A11Y_DESC_LIMIT), "i18n.pseudo_a11y_desc") and ok
	# Reduced motion: the toggle changes state/text immediately with no tween.
	MenuSettings.apply_reduced_motion(true)
	_panel.reveal()
	ok = _check(_panel.last_reveal_instant(), "i18n.reduced_reveal_instant") and ok
	_panel.set_auto_grow(true, false)
	ok = _check(_panel.auto_grow_enabled(), "i18n.reduced_toggle_instant") and ok
	ok = _check(_panel.announce_count() >= 1, "i18n.reduced_announce") and ok
	_panel.set_auto_grow(true, false)
	# Leave the persisted setting On for consistency with the earlier checks.
	MenuSettings.apply_zone_auto_grow(true)
	return ok


func _build_fixture() -> bool:
	var fixture_ok := true
	fixture_ok = _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road_a") and fixture_ok
	fixture_ok = _check(bool(_world._add_road(480, 125, 520, 125).get("ok", false)), "fixture.road_b") and fixture_ok
	if not _world._refresh_starter_order():
		_check(false, "fixture.starter_order")
		return false
	var home_one := _place_starter("base:cottage", 169.0, 125.0)
	var home_two := _place_starter("base:cottage", 169.0, 141.0)
	var home_three := _place_starter("base:cottage", 169.0, 157.0)
	var workshop := _place_starter("base:workshop", 195.0, 139.0)
	fixture_ok = _check(
		home_one >= 0 and home_two >= 0 and home_three >= 0 and workshop >= 0,
		"fixture.place"
	) and fixture_ok
	if home_one < 0 or home_two < 0 or home_three < 0 or workshop < 0:
		return false
	fixture_ok = _check(
		_advance_until_complete([home_one, home_two, home_three, workshop]),
		"fixture.complete"
	) and fixture_ok
	for _step in 40:
		if int(_world.core.city_summary().get("population", 0)) > 4:
			break
		_world.core.population_tick(SEED, 3600.0)
	var summary: Dictionary = _world.core.city_summary()
	fixture_ok = _check(int(summary.get("population", 0)) > 4, "fixture.population") and fixture_ok
	fixture_ok = _check(int(summary.get("jobs", 0)) > 0, "fixture.jobs") and fixture_ok
	var workshop_id := _find_job_id()
	fixture_ok = _check(workshop_id >= 0, "fixture.workshop_id") and fixture_ok
	if workshop_id < 0:
		return false
	fixture_ok = _check(
		bool(_world.core.utility_add_site(SEED, workshop_id, "water").get("ok", false)),
		"fixture.water"
	) and fixture_ok
	fixture_ok = _check(
		bool(_world.core.utility_add_site(SEED, workshop_id, "power").get("ok", false)),
		"fixture.power"
	) and fixture_ok
	fixture_ok = _check(
		bool(_world.core.service_add_site(SEED, workshop_id, "clinic").get("ok", false)),
		"fixture.clinic"
	) and fixture_ok
	fixture_ok = _check(
		bool(_world.core.zone_paint(SEED, _packed([[45, 29]]), "residential").get("ok", false)),
		"fixture.paint_residential"
	) and fixture_ok
	fixture_ok = _check(
		bool(_world.core.zone_paint(SEED, _packed([[45, 30]]), "commercial").get("ok", false)),
		"fixture.paint_commercial"
	) and fixture_ok
	fixture_ok = _check(
		bool(_world.core.zone_paint(SEED, _packed([[60, 60]]), "industrial").get("ok", false)),
		"fixture.paint_offroad"
	) and fixture_ok
	fixture_ok = _check(
		bool(_world.core.zone_paint(SEED, _packed([[120, 30]]), "industrial").get("ok", false)),
		"fixture.paint_nowater"
	) and fixture_ok
	fixture_ok = _check(
		bool(_world.core.zone_paint(SEED, _packed([[46, 30]]), "park").get("ok", false)),
		"fixture.paint_park"
	) and fixture_ok
	var plan: Dictionary = _world.core.zone_growth_plan(SEED)
	fixture_ok = _check(bool(plan.get("ok", false)) and str(plan.get("status", "")) == "ready", "fixture.plan_ready") and fixture_ok
	fixture_ok = _check(bool(plan.get("can_grow", false)), "fixture.plan_can_grow") and fixture_ok
	return fixture_ok


func _run_process_seconds(seconds: float) -> void:
	var steps := int(round(seconds / STEP))
	for _step in range(steps):
		_world._process(STEP)


func _starter_display(id: String, fallback: String) -> String:
	if not id.begins_with("base:"):
		return fallback
	var key := "base.content.starter.%s" % id.get_slice(":", 1)
	var localized := ContentI18n.display(key, "en")
	return fallback if localized == key else localized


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


func _bounded(text, limit: int) -> bool:
	var value := str(text)
	return not value.is_empty() and not value.contains("!base.ui.") and value.length() <= limit


func _packed(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in cells:
		out.append(int(cell[0]))
		out.append(int(cell[1]))
	return out


func _core_checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s" % [
		str(core.zone_state(SEED).get("checksum", "")),
		str(core.world_placement_checksum()),
		str(core.road_checksum()),
		str(core.utilities_checksum()),
		str(core.services_checksum()),
		str(core.economy_state().get("checksum", "")),
	]


func _checksums(core) -> String:
	return "%s|%s" % [
		_core_checksums(core),
		str(core.construction_sites().get("checksum", "")),
	]


func _find_job_id() -> int:
	var placements: Dictionary = _world.core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			return int(placement.get("id", -1))
	return -1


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
	for placement in (state as Dictionary).get("placements", []):
		best = maxi(best, int(placement.get("id", -1)))
	return best


func _advance_until_complete(ids: Array) -> bool:
	for _call in 200:
		if _all_complete(ids):
			return true
		_world._advance_construction(60.0, true)
	return _all_complete(ids)


func _all_complete(ids: Array) -> bool:
	var state: Dictionary = _world.core.construction_sites()
	var seen := 0
	for site in state.get("sites", []):
		if ids.has(int(site.get("id", -1))):
			seen += 1
			if not bool(site.get("complete", false)):
				return false
	return seen == ids.size()


func _global(path: String) -> String:
	if path.begins_with("user://") or path.begins_with("res://"):
		return ProjectSettings.globalize_path(path)
	return path


func _save_config(config: ConfigFile, path: String) -> Error:
	var absolute := _global(path).get_base_dir()
	if not absolute.is_empty() and not DirAccess.dir_exists_absolute(absolute):
		var dir_error := DirAccess.make_dir_recursive_absolute(absolute)
		if dir_error != OK:
			return dir_error
	return config.save(_global(path))


func _remove_file(path: String) -> void:
	var absolute := _global(path)
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)


func _remove_tree_if_exists(path: String) -> void:
	var absolute := _global(path)
	if not DirAccess.dir_exists_absolute(absolute):
		return
	var dir := DirAccess.open(absolute)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := absolute.path_join(entry)
			if dir.current_is_dir():
				_remove_tree_if_exists(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute)


func _smoke_dir() -> String:
	var root := OS.get_user_data_dir().path_join("zone_auto_grow_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


func _write_save(name: String) -> PackedByteArray:
	var path := _smoke_dir().path_join(name)
	_remove_file(path)
	var saved: Dictionary = _world.core.world_save(path)
	if not bool(saved.get("ok", false)):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _read_bytes(name: String) -> PackedByteArray:
	var path := _smoke_dir().path_join(name)
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _write_zero_balance_copy(source_name: String, target_name: String) -> String:
	var source := _smoke_dir().path_join(source_name)
	var target := _smoke_dir().path_join(target_name)
	if not FileAccess.file_exists(source):
		return ""
	_remove_file(target)
	var raw := FileAccess.get_file_as_string(source)
	var economy_at := raw.find("\"economy\"")
	var balance_at := raw.find("\"balance\"", economy_at)
	if economy_at < 0 or balance_at < 0:
		return ""
	var colon := raw.find(":", balance_at)
	if colon < 0:
		return ""
	var comma := raw.find(",", colon)
	if comma < 0:
		comma = raw.find("\n", colon)
	if comma < 0:
		return ""
	raw = raw.substr(0, colon + 1) + " 0.0" + raw.substr(comma)
	var file := FileAccess.open(target, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_string(raw)
	file.close()
	return target


func _key(code: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	return event


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


func _report(reason := "") -> void:
	if _failures.is_empty() and reason == "":
		print(
			"ZONE_AUTO_GROW status=ok checks=%d default=1 toggle=1 cadence=1 charge=1 pause=1 photo=1 persist=1 reload=1 pad=1 readonly=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		var detail := reason if reason != "" else ",".join(_failures)
		print("ZONE_AUTO_GROW status=error checks=%d failed=%s" % [_checks, detail])
		get_tree().quit(1)
