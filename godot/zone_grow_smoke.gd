extends Node3D

## Headless contract for player-triggered painted-zone growth
## (docs/101 Zoning row, docs/100 B-100, docs/57 §5.12).
##
## Uses the real world scene and bridge:
##   grow     - Grow next maps the first ready painted cell (score desc then
##              x,z) to a matching starter blueprint at the snapped cell centre
##              with exact rotation/installment preview and commits one building
##   ready    - readiness payload/counts stay unchanged beside the plan
##   blocked  - blocked cells, no ready cell, no valid footprint, and
##              unaffordable/bankrupt plans return stable refusal reasons
##   charge   - confirming charges exactly the previewed first installment
##              through the normal ledger and leaves the zone paint intact
##   site     - the normal world_place_blueprint path creates one incomplete
##              construction site and persists through save/load
##   confirm  - inline confirmation names the exact blueprint/cell/rotation/cost
##              with Cancel as the default focus; pointer/keyboard/pad confirm
##              reaches the bridge once and refreshes the dashboard
##   cancel   - Cancel, Esc, and B close only the confirmation, keep the
##              dashboard open, restore focus, and mutate nothing
##   pad      - budget -> Zone growth -> maintenance focus chain, A opens the
##              confirm defaulting to Cancel, Left/Right switch, B cancels,
##              and A on Confirm commits
##   readonly - plan/readiness/dashboard refreshes, refusals, stale candidates,
##              photo mode, and cancel paths change no store/checksum/save byte
##   i18n     - EN/DE labels and localized numbers differ, no raw keys, and
##              pseudo-expanded labels/a11y names stay within 120 chars
##
## Prints one stable line:
##   ZONE_GROW status=ok checks=<n> grow=1 ready=1 blocked=1 charge=1 site=1 confirm=1 cancel=1 pad=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const ZoneGrowthPanel = preload("res://zone_growth_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const ZONE_GROWTH_KEYS := [
	"base.ui.zone_growth.title",
	"base.ui.zone_growth.a11y.name",
	"base.ui.zone_growth.summary",
	"base.ui.zone_growth.reasons",
	"base.ui.zone_growth.empty",
	"base.ui.zone_growth.next",
	"base.ui.zone_growth.grow_button",
	"base.ui.zone_growth.grow_button_idle",
	"base.ui.zone_growth.confirm",
	"base.ui.zone_growth.confirm_button",
	"base.ui.zone_growth.cancel_button",
	"base.ui.zone_growth.a11y.next",
	"base.ui.zone_growth.a11y.grow",
	"base.ui.zone_growth.a11y.grow_idle",
	"base.ui.zone_growth.a11y.confirm",
	"base.ui.zone_growth.a11y.cancel",
	"base.ui.zone_growth.a11y.description",
	"base.ui.zone_growth.reason.no_ready_cells",
	"base.ui.zone_growth.reason.no_blueprint",
	"base.ui.zone_growth.reason.no_valid_placement",
	"base.ui.zone_growth.reason.insufficient_funds",
	"base.ui.zone_growth.reason.bankrupt",
	"base.ui.zone_growth.reason.unknown",
	"base.ui.zone_growth.done",
	"base.ui.zone_growth.failed",
]

var _world
var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	# 1. Fresh bridge: empty plan is structured and read-only; blocked plan
	# reports no_ready_cells and the panel shows the localized refusal.
	var fresh_core = TownsmithCore.new()
	var empty_plan: Dictionary = fresh_core.zone_growth_plan(SEED)
	var empty_ok := true
	empty_ok = _check(bool(empty_plan.get("ok", false)), "empty.ok") and empty_ok
	empty_ok = _check(str(empty_plan.get("status", "")) == "no_painted_cells", "empty.status") and empty_ok
	empty_ok = _check(str(empty_plan.get("reason", "")) == "no_painted_cells", "empty.reason") and empty_ok
	empty_ok = _check(not bool(empty_plan.get("can_grow", true)), "empty.can_grow") and empty_ok
	empty_ok = _check(empty_plan.get("candidate", null) == null, "empty.candidate") and empty_ok
	empty_ok = _check(int(empty_plan.get("total", -1)) == 0, "empty.total") and empty_ok
	empty_ok = _check(int(empty_plan.get("ready", -1)) == 0, "empty.ready") and empty_ok
	empty_ok = _check(int(empty_plan.get("blocked", -1)) == 0, "empty.blocked") and empty_ok
	empty_ok = _check(int(fresh_core.zone_state(SEED).get("count", -1)) == 0, "empty.no_zone_store") and empty_ok
	var invalid_plan: Dictionary = fresh_core.zone_growth_plan(-1)
	empty_ok = _check(
		not bool(invalid_plan.get("ok", true))
			and str(invalid_plan.get("error_code", "")) == "invalid_seed",
		"empty.invalid_seed"
	) and empty_ok
	_check(empty_ok, "ready.empty_plan")

	var blocked_core = TownsmithCore.new()
	_check(
		bool(blocked_core.zone_paint(SEED, _packed([[60, 60]]), "industrial").get("ok", false)),
		"blocked.paint"
	)
	var blocked_readiness: Dictionary = blocked_core.zone_growth_readiness(SEED)
	var blocked_before := _core_checksums(blocked_core)
	var blocked_plan: Dictionary = blocked_core.zone_growth_plan(SEED)
	var blocked_again: Dictionary = blocked_core.zone_growth_plan(SEED)
	var blocked_after := _core_checksums(blocked_core)
	var blocked_ok := _check(blocked_before == blocked_after, "blocked.readonly") and true
	blocked_ok = _check(JSON.stringify(blocked_plan) == JSON.stringify(blocked_again), "blocked.deterministic") and blocked_ok
	blocked_ok = _check(bool(blocked_plan.get("ok", false)), "blocked.ok") and blocked_ok
	blocked_ok = _check(str(blocked_plan.get("status", "")) == "no_ready_cells", "blocked.status") and blocked_ok
	blocked_ok = _check(str(blocked_plan.get("reason", "")) == "no_ready_cells", "blocked.reason") and blocked_ok
	blocked_ok = _check(not bool(blocked_plan.get("can_grow", true)), "blocked.can_grow") and blocked_ok
	blocked_ok = _check(blocked_plan.get("candidate", null) == null, "blocked.candidate") and blocked_ok
	blocked_ok = _check(int(blocked_readiness.get("blocked", -1)) == 1, "blocked.readiness") and blocked_ok
	var refusal_panel = ZoneGrowthPanel.new()
	refusal_panel.name = "ZoneGrowthRefusalSmoke"
	add_child(refusal_panel)
	refusal_panel.configure(WorldI18n.new("en"))
	refusal_panel.refresh(blocked_readiness, blocked_plan)
	blocked_ok = _check(refusal_panel.plan_status() == "no_ready_cells", "blocked.panel_status") and blocked_ok
	blocked_ok = _check(
		refusal_panel.reason_text() == "No ready zone cells to grow.",
		"blocked.panel_reason"
	) and blocked_ok
	blocked_ok = _check(not refusal_panel.grow_button_enabled(), "blocked.panel_disabled") and blocked_ok
	blocked_ok = _check(refusal_panel.focusable_control_count() == 3 and refusal_panel.auto_grow_focusable() and refusal_panel.actions_visible(), "blocked.panel_not_focusable") and blocked_ok
	blocked_ok = _check(not refusal_panel.press_grow_next() and not refusal_panel.confirm_open(), "blocked.panel_no_confirm") and blocked_ok
	refusal_panel.queue_free()
	_check(blocked_ok, "blocked.refusal")

	# 2. Real fixture city with road frontage, demand, utilities, and a clinic.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var fixture_ok := true
	fixture_ok = _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road_a") and fixture_ok
	fixture_ok = _check(bool(_world._add_road(480, 125, 520, 125).get("ok", false)), "fixture.road_b") and fixture_ok
	if not _world._refresh_starter_order():
		fixture_ok = _check(false, "fixture.starter_order") and fixture_ok
	var home_one := _place_starter("base:cottage", 169.0, 125.0)
	var home_two := _place_starter("base:cottage", 169.0, 141.0)
	var home_three := _place_starter("base:cottage", 169.0, 157.0)
	var workshop := _place_starter("base:workshop", 195.0, 139.0)
	fixture_ok = _check(
		home_one >= 0 and home_two >= 0 and home_three >= 0 and workshop >= 0,
		"fixture.place"
	) and fixture_ok
	if home_one < 0 or home_two < 0 or home_three < 0 or workshop < 0:
		_report()
		return
	fixture_ok = _check(
		_advance_until_complete([home_one, home_two, home_three, workshop]),
		"fixture.complete"
	) and fixture_ok
	for _step in 40:
		if int(_world.core.city_summary().get("population", 0)) > 4:
			break
		_world.core.population_tick(SEED, 3600.0)
	var summary: Dictionary = _world.core.city_summary()
	fixture_ok = _check(int(summary.get("population", 0)) > 4, "fixture.demand_population") and fixture_ok
	fixture_ok = _check(int(summary.get("jobs", 0)) > 0, "fixture.jobs") and fixture_ok
	var workshop_id := _find_job_id()
	fixture_ok = _check(workshop_id >= 0, "fixture.workshop_id") and fixture_ok
	if workshop_id < 0:
		_report()
		return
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
	if not fixture_ok:
		_report()
		return

	# 3. Readiness markers stay unchanged; the plan maps the first ready cell
	# (score desc then x,z) to the matching Workshop at its snapped cell centre.
	_world._update_dashboard()
	var readiness_before: Dictionary = _world.core.zone_growth_readiness(SEED)
	var readiness_repeat: Dictionary = _world.core.zone_growth_readiness(SEED)
	var plan_first: Dictionary = _world.core.zone_growth_plan(SEED)
	var plan_second: Dictionary = _world.core.zone_growth_plan(SEED)
	var ready_ok := true
	ready_ok = _check(JSON.stringify(readiness_before) == JSON.stringify(readiness_repeat), "ready.readiness_deterministic") and ready_ok
	ready_ok = _check(int(readiness_before.get("total", -1)) == 4, "ready.total") and ready_ok
	ready_ok = _check(int(readiness_before.get("ready", -1)) == 1, "ready.ready") and ready_ok
	ready_ok = _check(int(readiness_before.get("blocked", -1)) == 3, "ready.blocked") and ready_ok
	var ready_cells: Array = readiness_before.get("cells", [])
	ready_ok = _check(ready_cells.size() == 4, "ready.cell_count") and ready_ok
	if ready_cells.size() == 4:
		var ready_cell: Dictionary = ready_cells[1]
		ready_ok = _check(
			int(ready_cell.get("x", 0)) == 45
				and int(ready_cell.get("z", 0)) == 30
				and str(ready_cell.get("kind", "")) == "commercial"
				and bool(ready_cell.get("ready", false))
				and str(ready_cell.get("reason", "")) == "ready",
			"ready.commercial_ready_cell"
		) and ready_ok
	ready_ok = _check(bool(plan_first.get("ok", false)), "ready.plan_ok") and ready_ok
	ready_ok = _check(JSON.stringify(plan_first) == JSON.stringify(plan_second), "ready.plan_deterministic") and ready_ok
	ready_ok = _check(str(plan_first.get("status", "")) == "ready", "ready.plan_status") and ready_ok
	ready_ok = _check(str(plan_first.get("reason", "")) == "ready", "ready.plan_reason") and ready_ok
	ready_ok = _check(bool(plan_first.get("can_grow", false)), "ready.plan_can_grow") and ready_ok
	var raw_candidate = plan_first.get("candidate", null)
	ready_ok = _check(raw_candidate is Dictionary, "ready.plan_candidate") and ready_ok
	if not (raw_candidate is Dictionary):
		_report()
		return
	var candidate: Dictionary = raw_candidate
	ready_ok = _check(str(candidate.get("starter_id", "")) == "base:workshop", "ready.starter") and ready_ok
	ready_ok = _check(str(candidate.get("blueprint_name", "")) == "Workshop", "ready.blueprint_name") and ready_ok
	ready_ok = _check(str(candidate.get("kind", "")) == "commercial", "ready.kind") and ready_ok
	ready_ok = _check(int(candidate.get("x", -1)) == 45 and int(candidate.get("z", -1)) == 30, "ready.cell") and ready_ok
	ready_ok = _check(
		absf(float(candidate.get("center_x", 0.0)) - 182.0) < 0.001
			and absf(float(candidate.get("center_z", 0.0)) - 122.0) < 0.001,
		"ready.center"
	) and ready_ok
	ready_ok = _check(int(candidate.get("rotation_deg", -1)) == 0, "ready.rotation") and ready_ok
	var footprint: PackedFloat32Array = candidate.get("footprint", PackedFloat32Array())
	ready_ok = _check(
		footprint.size() == 2
			and absf(footprint[0] - 6.4) < 0.001
			and absf(footprint[1] - 6.4) < 0.001,
		"ready.footprint"
	) and ready_ok
	ready_ok = _check(absf(float(candidate.get("material_cost", 0.0)) - 14000.0) < 0.01, "ready.cost") and ready_ok
	var installment := float(candidate.get("installment_cost", 0.0))
	ready_ok = _check(installment > 0.0 and installment < 14000.0, "ready.installment") and ready_ok
	_check(ready_ok, "grow.ready")

	# Dashboard section renders the candidate, enables the focusable action, and
	# refreshes read-only.
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._update_dashboard()
	var panel = _world.zone_growth_panel
	if panel == null:
		_report("panel")
		return
	var en: WorldI18n = WorldI18n.new("en")
	var installment_en := str(en.format_float(installment, 2))
	var dashboard_ok := true
	dashboard_ok = _check(panel.is_visible_in_tree(), "dashboard.visible") and dashboard_ok
	dashboard_ok = _check(panel.plan_status() == "ready", "dashboard.status") and dashboard_ok
	dashboard_ok = _check(panel.grow_button_enabled(), "dashboard.grow_enabled") and dashboard_ok
	dashboard_ok = _check(panel.focusable_control_count() >= 1, "dashboard.grow_focusable") and dashboard_ok
	dashboard_ok = _check(panel.candidate_text().contains("Workshop"), "dashboard.candidate_name") and dashboard_ok
	dashboard_ok = _check(panel.candidate_text().contains("(45, 30)"), "dashboard.candidate_cell") and dashboard_ok
	dashboard_ok = _check(panel.candidate_text().contains("rotation 0°"), "dashboard.candidate_rotation") and dashboard_ok
	dashboard_ok = _check(panel.candidate_text().contains(installment_en), "dashboard.candidate_cost") and dashboard_ok
	dashboard_ok = _check(
		panel.grow_button_text() == "Grow next · %s" % installment_en,
		"dashboard.button_text"
	) and dashboard_ok
	dashboard_ok = _check(panel.reason_text() == "", "dashboard.no_reason") and dashboard_ok
	dashboard_ok = _check(_check_zone_growth_a11y_bounds(panel, false), "dashboard.a11y_bounds") and dashboard_ok
	_check(dashboard_ok, "confirm.dashboard")

	# Read-only baseline: repeated readiness/plan/dashboard calls leave every
	# store checksum and save byte unchanged.
	var readonly_before := _checksums(_world.core)
	var baseline_bytes := _write_save("readonly.json")
	var baseline_ok := _check(not baseline_bytes.is_empty(), "readonly.save")
	for _refresh in range(4):
		_world.core.zone_growth_readiness(SEED)
		_world.core.zone_growth_plan(SEED)
		_world._update_dashboard()
	baseline_ok = _check(_checksums(_world.core) == readonly_before, "readonly.checksums") and baseline_ok
	baseline_ok = _check(_read_bytes("readonly.json") == baseline_bytes, "readonly.bytes") and baseline_ok
	_check(baseline_ok, "readonly.refresh")

	# 4. Funds refusal: edit a saved copy to an empty treasury, reload, and check
	# the localized refusal disables Grow and a stale confirmation changes
	# nothing.
	var fixture_path := _smoke_dir().path_join("fixture.json")
	if FileAccess.file_exists(fixture_path):
		DirAccess.remove_absolute(fixture_path)
	var fixture_saved: Dictionary = _world.core.world_save(fixture_path)
	_check(bool(fixture_saved.get("ok", false)), "funds.fixture_save")
	var poor_path := _write_zero_balance_copy("fixture.json", "poor.json")
	_check(not poor_path.is_empty(), "funds.poor_copy")
	var poor_loaded: Dictionary = _world.core.world_load(poor_path, SEED)
	_check(bool(poor_loaded.get("ok", false)), "funds.poor_load")
	_world._update_dashboard()
	var funds_ok := true
	var poor_plan: Dictionary = _world.core.zone_growth_plan(SEED)
	funds_ok = _check(str(poor_plan.get("status", "")) == "insufficient_funds", "funds.status") and funds_ok
	funds_ok = _check(str(poor_plan.get("reason", "")) == "insufficient_funds", "funds.reason") and funds_ok
	funds_ok = _check(not bool(poor_plan.get("can_grow", true)), "funds.can_grow") and funds_ok
	funds_ok = _check(poor_plan.get("candidate", null) is Dictionary, "funds.candidate") and funds_ok
	funds_ok = _check(panel.plan_status() == "insufficient_funds", "funds.panel_status") and funds_ok
	funds_ok = _check(panel.reason_text() == "Not enough funds.", "funds.panel_reason") and funds_ok
	funds_ok = _check(not panel.grow_button_enabled(), "funds.panel_disabled") and funds_ok
	funds_ok = _check(panel.focusable_control_count() == 3 and panel.auto_grow_focusable() and panel.actions_visible(), "funds.panel_not_focusable") and funds_ok
	funds_ok = _check(not panel.press_grow_next() and not panel.confirm_open(), "funds.no_confirm") and funds_ok
	var poor_checksum := _checksums(_world.core)
	var poor_bytes := _write_save("poor_checksums.json")
	var poor_calls: int = _world._zone_grow_calls
	_world._on_zone_growth_requested(candidate)
	funds_ok = _check(_world._zone_grow_calls == poor_calls + 1, "funds.handler_once") and funds_ok
	funds_ok = _check(not bool(_world.last_zone_growth_result.get("ok", true)), "funds.handler_refused") and funds_ok
	funds_ok = _check(str(_world.last_zone_growth_result.get("code", "")) == "insufficient_funds", "funds.handler_code") and funds_ok
	funds_ok = _check(_checksums(_world.core) == poor_checksum, "funds.readonly_checksums") and funds_ok
	funds_ok = _check(_read_bytes("poor_checksums.json") == poor_bytes, "funds.readonly_bytes") and funds_ok
	var restored: Dictionary = _world.core.world_load(fixture_path, SEED)
	_check(bool(restored.get("ok", false)), "funds.restore_load")
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	funds_ok = _check(panel.plan_status() == "ready" and panel.grow_button_enabled(), "funds.restored_ready") and funds_ok
	_check(funds_ok, "grow.funds")

	# 5. i18n: EN/DE labels and localized numbers differ, no raw keys, and
	# pseudo-expanded labels/a11y names stay within bounds.
	var i18n_ok := _check_zone_growth_i18n(panel)
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_world._update_dashboard()

	# 6. Cancel paths: pointer, Enter, Esc, B, and Cancel leave every store and
	# save byte untouched and restore Grow focus.
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._update_dashboard()
	var rich_checksum := _checksums(_world.core)
	var rich_balance := float(_world.core.economy_state().get("balance", 0.0))
	var rich_bytes := _write_save("rich.json")
	var cancel_ok := _check(panel.focus_first(), "cancel.focus_first")
	cancel_ok = _check(panel.focused_control_id() == "grow", "cancel.grow_focus") and cancel_ok
	# Pointer activation on the Grow button.
	panel._grow_button.pressed.emit()
	cancel_ok = _check(panel.confirm_open(), "cancel.pointer_opens") and cancel_ok
	var expected_confirm := "Grow Workshop at cell (45, 30) · rotation 0° · %s?" % installment_en
	cancel_ok = _check(panel.confirm_text() == expected_confirm, "cancel.confirm_copy") and cancel_ok
	cancel_ok = _check(panel.confirm_button_text() == "Confirm grow", "cancel.confirm_button") and cancel_ok
	cancel_ok = _check(panel.cancel_button_text() == "Cancel", "cancel.cancel_button") and cancel_ok
	cancel_ok = _check(panel.focused_control_id() == "cancel", "cancel.default_cancel") and cancel_ok
	panel._cancel_button.pressed.emit()
	cancel_ok = _check(not panel.confirm_open(), "cancel.pointer_cancel_closes") and cancel_ok
	cancel_ok = _check(panel.focused_control_id() == "grow", "cancel.pointer_refocus") and cancel_ok
	cancel_ok = _check(_unchanged(rich_checksum, rich_balance, rich_bytes, "rich.json"), "cancel.pointer_readonly") and cancel_ok
	# Keyboard Enter opens; B and Esc cancel and keep the dashboard open.
	panel.focus_first()
	_world._unhandled_input(_key(KEY_ENTER))
	cancel_ok = _check(panel.confirm_open(), "cancel.enter_opens") and cancel_ok
	_world._unhandled_input(_key(KEY_B))
	cancel_ok = _check(not panel.confirm_open() and _world.dashboard_visible, "cancel.b_closes_only") and cancel_ok
	cancel_ok = _check(panel.focused_control_id() == "grow", "cancel.b_refocus") and cancel_ok
	_world._unhandled_input(_key(KEY_ENTER))
	cancel_ok = _check(panel.confirm_open(), "cancel.esc_opens") and cancel_ok
	_world._unhandled_input(_key(KEY_ESCAPE))
	cancel_ok = _check(not panel.confirm_open() and _world.dashboard_visible, "cancel.esc_closes_only") and cancel_ok
	cancel_ok = _check(panel.focused_control_id() == "grow", "cancel.esc_refocus") and cancel_ok
	cancel_ok = _check(_unchanged(rich_checksum, rich_balance, rich_bytes, "rich.json"), "cancel.keys_readonly") and cancel_ok
	# Explicit cancel helper.
	panel.focus_first()
	cancel_ok = _check(panel.press_grow_next() and panel.confirm_open(), "cancel.helper_opens") and cancel_ok
	cancel_ok = _check(panel.cancel_grow() and not panel.confirm_open(), "cancel.helper_closes") and cancel_ok
	cancel_ok = _check(panel.focused_control_id() == "grow", "cancel.helper_refocus") and cancel_ok
	cancel_ok = _check(_unchanged(rich_checksum, rich_balance, rich_bytes, "rich.json"), "cancel.helper_readonly") and cancel_ok
	_check(cancel_ok, "confirm.cancel")

	# 7. Reduced motion reveal + photo mode block.
	MenuSettings.apply_reduced_motion(true)
	panel.focus_first()
	_check(panel.press_grow_next(), "reduced.confirm_opens")
	_check(panel.last_reveal_instant(), "reduced.confirm_instant")
	panel.cancel_grow()
	_world._toggle_dashboard()
	_world._toggle_dashboard()
	_check(panel.last_reveal_instant(), "reduced.panel_instant")
	MenuSettings.apply_reduced_motion(false)
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._update_dashboard()
	panel.focus_first()
	_check(panel.press_grow_next(), "photo.confirm_opens")
	panel.cancel_grow()
	_world._update_dashboard()
	_world._toggle_photo_mode()
	var photo_ok := _check(_world.photo_mode != null and _world.photo_mode.is_active(), "photo.active")
	photo_ok = _check(not _world.dashboard_panel.is_visible_in_tree(), "photo.hides_dashboard") and photo_ok
	photo_ok = _check(not panel.is_visible_in_tree(), "photo.hides_growth") and photo_ok
	var photo_calls: int = _world._zone_grow_calls
	_world._on_zone_growth_requested(panel.previewed_candidate())
	photo_ok = _check(_world._zone_grow_calls == photo_calls, "photo.blocks_handler") and photo_ok
	photo_ok = _check(not _world._dispatch_gamepad("ui_accept"), "photo.blocks_pad") and photo_ok
	photo_ok = _check(_unchanged(rich_checksum, rich_balance, rich_bytes, "rich.json"), "photo.readonly") and photo_ok
	_world._toggle_photo_mode()
	photo_ok = _check(not _world.photo_mode.is_active() and _world.dashboard_panel.is_visible_in_tree(), "photo.restores_dashboard") and photo_ok
	_world._update_dashboard()
	_check(photo_ok, "cancel.photo")

	# 8. Pad chain and stale-plan refusal.
	var pad_ok := _check(_world.budget_panel != null, "pad.budget")
	_world.budget_panel.focus_last()
	var growth_reached := false
	for _step in range(64):
		if not _world._dispatch_gamepad("ui_down"):
			break
		if panel.focused_control_id() == "grow":
			growth_reached = true
			break
	pad_ok = _check(growth_reached, "pad.down_to_growth") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "grow", "pad.growth_focus") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_accept"), "pad.open_confirm") and pad_ok
	pad_ok = _check(panel.confirm_open() and panel.confirm_text() == expected_confirm, "pad.confirm_copy") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "cancel", "pad.default_cancel") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_right"), "pad.right_confirm") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "confirm", "pad.confirm_focus") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_left"), "pad.left_cancel") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "cancel", "pad.cancel_focus") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_cancel"), "pad.cancel") and pad_ok
	pad_ok = _check(not panel.confirm_open() and _world.dashboard_visible, "pad.cancel_keeps_dashboard") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "grow", "pad.cancel_refocus") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_up"), "pad.up_to_previous") and pad_ok
	pad_ok = _check(
		_world.happiness_panel != null and _world.happiness_panel.has_row_focus(),
		"pad.previous_focus"
	) and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_down"), "pad.down_back") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "grow", "pad.growth_refocus") and pad_ok
	# Stale candidate refuses without mutation.
	var stale: Dictionary = candidate.duplicate(true)
	stale["x"] = int(stale.get("x", 0)) + 1
	var stale_calls: int = _world._zone_grow_calls
	_world._on_zone_growth_requested(stale)
	pad_ok = _check(_world._zone_grow_calls == stale_calls + 1, "pad.stale_once") and pad_ok
	pad_ok = _check(str(_world.last_zone_growth_result.get("code", "")) == "plan_changed", "pad.stale_code") and pad_ok
	pad_ok = _check(_unchanged(rich_checksum, rich_balance, rich_bytes, "rich.json"), "pad.stale_readonly") and pad_ok
	_check(pad_ok, "pad.chain")

	# 9. Confirm via pad A: exact previewed blueprint/cell/rotation, one charge,
	# one construction site, normal ledger, refreshed dashboard, and persistence.
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	var before_balance := float(_world.core.economy_state().get("balance", 0.0))
	var before_spent := float(_world.core.economy_state().get("construction_spent", 0.0))
	var before_placements := int(_world.core.world_placement_count())
	var before_sites := (_world.core.construction_sites().get("sites", []) as Array).size()
	var before_zone_checksum := str(_world.core.zone_state(SEED).get("checksum", ""))
	var before_calls: int = _world._zone_grow_calls
	_world.budget_panel.focus_last()
	var apply_reached := false
	for _step in range(64):
		if not _world._dispatch_gamepad("ui_down"):
			break
		if panel.focused_control_id() == "grow":
			apply_reached = true
			break
	pad_ok = _check(apply_reached, "apply.pad_to_growth") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_accept"), "apply.open_confirm") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "cancel", "apply.default_cancel") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_right"), "apply.right_confirm") and pad_ok
	pad_ok = _check(panel.focused_control_id() == "confirm", "apply.confirm_focus") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_accept"), "apply.confirm_pad") and pad_ok
	var apply_ok := _check(_world._zone_grow_calls == before_calls + 1, "apply.bridge_once")
	apply_ok = _check(not panel.confirm_open(), "apply.confirm_closed") and apply_ok
	var result: Dictionary = _world.last_zone_growth_result
	apply_ok = _check(bool(result.get("ok", false)), "apply.result_ok") and apply_ok
	var raw_placement = result.get("placement", {})
	apply_ok = _check(raw_placement is Dictionary, "apply.placement") and apply_ok
	var placement: Dictionary = raw_placement if raw_placement is Dictionary else {}
	var placed_id := int(placement.get("id", -1))
	apply_ok = _check(placed_id > 0, "apply.id") and apply_ok
	apply_ok = _check(str(placement.get("blueprint_id", "")) == str(candidate.get("starter_id", "")), "apply.blueprint") and apply_ok
	apply_ok = _check(int(placement.get("rotation_deg", -1)) == int(candidate.get("rotation_deg", -2)), "apply.rotation") and apply_ok
	var placement_center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	apply_ok = _check(
		placement_center.size() == 3
			and absf(placement_center[0] - float(candidate.get("center_x", 0.0))) < 0.001
			and absf(placement_center[2] - float(candidate.get("center_z", 0.0))) < 0.001,
		"apply.center"
	) and apply_ok
	apply_ok = _check(int(_world.core.world_placement_count()) == before_placements + 1, "apply.count") and apply_ok
	var after_economy: Dictionary = _world.core.economy_state()
	var after_balance := float(after_economy.get("balance", 0.0))
	apply_ok = _check(absf((before_balance - after_balance) - installment) < 0.01, "apply.balance_charge") and apply_ok
	apply_ok = _check(absf((float(after_economy.get("construction_spent", 0.0)) - before_spent) - installment) < 0.02, "apply.ledger") and apply_ok
	var sites: Array = _world.core.construction_sites().get("sites", [])
	var new_site: Dictionary = {}
	for site in sites:
		if site is Dictionary and int((site as Dictionary).get("id", -1)) == placed_id:
			new_site = site
	apply_ok = _check(not new_site.is_empty(), "apply.site_exists") and apply_ok
	apply_ok = _check(not bool(new_site.get("complete", true)), "apply.site_incomplete") and apply_ok
	apply_ok = _check(sites.size() == before_sites + 1, "apply.site_count") and apply_ok
	apply_ok = _check(str(_world.core.zone_state(SEED).get("checksum", "")) == before_zone_checksum, "apply.zone_unchanged") and apply_ok
	apply_ok = _check(not (_world.core.world_placements() as Dictionary).has("undo"), "apply.no_special_undo") and apply_ok
	# Dashboard refreshed to the next refusal: the ready cell is now occupied.
	apply_ok = _check(panel.plan_status() == "no_valid_placement", "apply.next_status") and apply_ok
	apply_ok = _check(not panel.grow_button_enabled(), "apply.next_disabled") and apply_ok
	apply_ok = _check(panel.candidate_text() == "", "apply.next_no_candidate") and apply_ok
	apply_ok = _check(panel.reason_text() == "Next ready cell is blocked.", "apply.next_reason") and apply_ok
	apply_ok = _check(not panel.press_grow_next() and not panel.confirm_open(), "apply.next_no_confirm") and apply_ok
	var done_text := str(_world.i18n.t("base.ui.zone_growth.done", {
		"name": "Workshop",
		"x": _world.i18n.format_int(45),
		"z": _world.i18n.format_int(30),
		"cost": _world.i18n.format_float(installment, 2),
	}))
	apply_ok = _check(
		_world.campaign_toast != null and _world.campaign_toast.visible
			and _world.campaign_toast.text == done_text,
		"apply.toast"
	) and apply_ok
	# Save/load preserves the grown placement, incomplete site, balance, and paint.
	var grown_path := _smoke_dir().path_join("grown.json")
	if FileAccess.file_exists(grown_path):
		DirAccess.remove_absolute(grown_path)
	var grown_saved: Dictionary = _world.core.world_save(grown_path)
	apply_ok = _check(bool(grown_saved.get("ok", false)), "apply.save") and apply_ok
	var verify_core = TownsmithCore.new()
	var verify_loaded: Dictionary = verify_core.world_load(grown_path, SEED)
	apply_ok = _check(bool(verify_loaded.get("ok", false)), "apply.load_ok") and apply_ok
	apply_ok = _check(int(verify_core.world_placement_count()) == before_placements + 1, "apply.load_count") and apply_ok
	apply_ok = _check(absf(float(verify_core.economy_state().get("balance", 0.0)) - after_balance) < 0.01, "apply.load_balance") and apply_ok
	var loaded_site := false
	for site in verify_core.construction_sites().get("sites", []):
		if site is Dictionary and int((site as Dictionary).get("id", -1)) == placed_id \
				and not bool((site as Dictionary).get("complete", true)):
			loaded_site = true
	apply_ok = _check(loaded_site, "apply.load_site") and apply_ok
	apply_ok = _check(str(verify_core.zone_state(SEED).get("checksum", "")) == before_zone_checksum, "apply.load_zone") and apply_ok
	# Refusal after growth changes nothing further.
	var post_checksum := _checksums(_world.core)
	var post_balance := float(_world.core.economy_state().get("balance", 0.0))
	_world._on_zone_growth_requested(candidate)
	apply_ok = _check(str(_world.last_zone_growth_result.get("code", "")) == "no_valid_placement", "apply.refuse_code") and apply_ok
	apply_ok = _check(_checksums(_world.core) == post_checksum, "apply.refuse_checksums") and apply_ok
	apply_ok = _check(absf(float(_world.core.economy_state().get("balance", 0.0)) - post_balance) < 0.001, "apply.refuse_balance") and apply_ok
	apply_ok = apply_ok and pad_ok
	_check(apply_ok, "grow.confirm")

	_report()


func _check_zone_growth_i18n(panel) -> bool:
	var ok := true
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	var candidate: Dictionary = panel.previewed_candidate()
	var cost := float(candidate.get("installment_cost", 0.0))
	var en_cost := str(en.format_float(cost, 2))
	var de_cost := str(de.format_float(cost, 2))
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_world._update_dashboard()
	ok = _check(panel.title_text() == "Zone growth", "i18n.en_title") and ok
	ok = _check(panel.candidate_text().contains("Workshop") and panel.candidate_text().contains(en_cost), "i18n.en_candidate") and ok
	ok = _check(panel.grow_button_text() == "Grow next · %s" % en_cost, "i18n.en_grow_button") and ok
	ok = _check(panel.press_grow_next(), "i18n.en_confirm_opens") and ok
	ok = _check(panel.confirm_text() == "Grow Workshop at cell (45, 30) · rotation 0° · %s?" % en_cost, "i18n.en_confirm") and ok
	ok = _check(panel.confirm_button_text() == "Confirm grow", "i18n.en_confirm_button") and ok
	ok = _check(panel.cancel_button_text() == "Cancel", "i18n.en_cancel_button") and ok
	panel.cancel_grow()
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_world._update_dashboard()
	ok = _check(panel.title_text() == "Zonenwachstum", "i18n.de_title") and ok
	ok = _check(panel.candidate_text().contains("Werkstatt"), "i18n.de_candidate") and ok
	ok = _check(panel.candidate_text().contains("Drehung 0°"), "i18n.de_rotation") and ok
	ok = _check(panel.candidate_text().contains(de_cost), "i18n.de_cost") and ok
	ok = _check(en_cost != de_cost, "i18n.de_number_format") and ok
	ok = _check(panel.grow_button_text() == "Nächstes wachsen · %s" % de_cost, "i18n.de_grow_button") and ok
	ok = _check(not panel.candidate_text().contains("!base.ui."), "i18n.de_no_missing_candidate") and ok
	ok = _check(panel.press_grow_next(), "i18n.de_confirm_opens") and ok
	ok = _check(
		panel.confirm_text().contains("Werkstatt")
			and panel.confirm_text().contains("Zelle (45, 30)")
			and panel.confirm_text().contains("Drehung 0°")
			and panel.confirm_text().contains(de_cost),
		"i18n.de_confirm"
	) and ok
	ok = _check(panel.confirm_button_text() == "Wachsen bestätigen", "i18n.de_confirm_button") and ok
	ok = _check(panel.cancel_button_text() == "Abbrechen", "i18n.de_cancel_button") and ok
	ok = _check(not panel.confirm_text().contains("!base.ui."), "i18n.de_no_missing_confirm") and ok
	panel.cancel_grow()

	# Pseudo locale templates and runtime a11y names stay within bounds.
	var pseudo_table: Dictionary = {}
	for key in ZONE_GROWTH_KEYS:
		var raw_en: String = str(en.raw(key, "en"))
		ok = _check(not raw_en.is_empty(), "i18n.key_%s" % key) and ok
		var raw_de: String = str(de.raw(key, "de"))
		ok = _check(not raw_de.is_empty() and raw_de != raw_en, "i18n.de_key_%s" % key) and ok
		var pseudo_len := maxi(raw_en.length() + 2, ceili(float(raw_en.length()) * 1.3))
		ok = _check(pseudo_len <= A11Y_NAME_LIMIT, "i18n.pseudo_template_%s" % key) and ok
		pseudo_table[key] = _pseudo_text(raw_en)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table(pseudo_table)
	var readiness: Dictionary = _world.core.zone_growth_readiness(SEED)
	var plan: Dictionary = _world.core.zone_growth_plan(SEED)
	panel.configure(_world.i18n)
	panel.refresh(readiness, plan)
	ok = _check(_check_zone_growth_a11y_bounds(panel, true), "i18n.pseudo_panel_bounds") and ok
	ok = _check(panel.press_grow_next(), "i18n.pseudo_confirm_opens") and ok
	ok = _check(_check_zone_growth_a11y_bounds(panel, true), "i18n.pseudo_confirm_bounds") and ok
	panel.cancel_grow()
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_world._update_dashboard()
	return ok


func _check_zone_growth_a11y_bounds(panel, allow_hidden_empty: bool) -> bool:
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var ok := true
	for part in ["title", "summary", "reasons", "candidate", "reason", "button", "confirm"]:
		if part == "confirm":
			var confirm_entry: Dictionary = snapshot.get("confirm", {})
			var confirm_open: bool = bool(confirm_entry.get("open", false))
			var label_entry: Dictionary = confirm_entry.get("label", {})
			var confirm_button: Dictionary = confirm_entry.get("confirm_button", {})
			var cancel_button: Dictionary = confirm_entry.get("cancel_button", {})
			ok = _check(_bounded_entry(label_entry, not confirm_open), "a11y_confirm_label_bound") and ok
			ok = _check(_bounded_entry(confirm_button, false), "a11y_confirm_button_bound") and ok
			ok = _check(_bounded_entry(cancel_button, false), "a11y_cancel_button_bound") and ok
			continue
		var entry: Dictionary = snapshot.get(part, {})
		var allow_empty: bool = (
			(part == "candidate" and panel.candidate_text() == "")
				or (part == "reason" and panel.reason_text() == ""))
		if not allow_hidden_empty and part == "reason":
			allow_empty = panel.reason_text() == ""
		ok = _check(_bounded_entry(entry, allow_empty), "a11y_%s_bound" % part) and ok
	return ok


func _bounded_entry(entry: Dictionary, allow_empty_name: bool) -> bool:
	var name := str(entry.get("name", ""))
	var description := str(entry.get("description", ""))
	if not allow_empty_name:
		if name.is_empty() or name.contains("!base.ui."):
			return false
	if name.length() > A11Y_NAME_LIMIT:
		return false
	if description.length() > A11Y_DESC_LIMIT:
		return false
	return true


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
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(accents.get(ch, ch))
	return out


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


func _unchanged(checksum: String, balance_before: float, save_bytes: PackedByteArray, save_name: String) -> bool:
	var ok := _checksums(_world.core) == checksum
	ok = ok and absf(float(_world.core.economy_state().get("balance", 0.0)) - balance_before) < 0.001
	ok = ok and _read_bytes(save_name) == save_bytes
	return ok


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


func _smoke_dir() -> String:
	var root := OS.get_user_data_dir().path_join("zone_grow_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


func _write_save(name: String) -> PackedByteArray:
	var path := _smoke_dir().path_join(name)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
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
	if FileAccess.file_exists(target):
		DirAccess.remove_absolute(target)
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
			"ZONE_GROW status=ok checks=%d grow=1 ready=1 blocked=1 charge=1 site=1 confirm=1 cancel=1 pad=1 readonly=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		var detail := reason if reason != "" else ",".join(_failures)
		print("ZONE_GROW status=error checks=%d failed=%s" % [_checks, detail])
		get_tree().quit(1)
