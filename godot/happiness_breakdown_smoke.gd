extends Control

## Headless contract for the F1 dashboard happiness and needs factor breakdown
## (docs/101, docs/100 B-100, docs/57 §5.14, docs/50 §2.1).
##
## Drives the real bridge query, the real world-scene dashboard wiring, and
## the standalone panel across:
##   rows      - fixed 18-factor list, sorted ids, exact/diagnostic counts
##   reconcile - exact contributions sum to the reported happiness within
##               tolerance and the top-driver summary is derived
##   short     - concise top-driver/row/a11y strings stay bounded (<=120)
##   empty     - fresh bridge reports no_world; panel renders the empty reason
##   missing   - closed stores report unavailable with a reason, never 0
##   readonly  - repeated queries and dashboard refreshes keep every store
##               checksum and save bytes unchanged
##   pad       - keyboard/pad rows, agreement with the dashboard focus chain,
##               Esc/B/cancel behavior, Reduced-motion instant reveal, and
##               photo-mode hiding
##   i18n      - EN/DE labels differ with no raw keys; pseudo-expanded a11y
##               names stay <=120 chars and descriptions <=240
##
## Prints exactly:
##   HAPPINESS_BREAKDOWN status=ok checks=<n> rows=1 reconcile=1 short=1 empty=1 missing=1 readonly=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const HappinessBreakdownPanel = preload("res://happiness_breakdown_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const SEED := 2026
const FACTOR_IDS := [
	"budget", "clinic", "commute", "condition", "employment", "fire", "food",
	"health", "housing", "land_value", "police", "power_service", "rest",
	"safety", "school", "taxes", "water", "water_service",
]
const EXACT_IDS := ["food", "water", "rest", "employment", "commute"]
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var rows_ok := true
	var reconcile_ok := true
	var short_ok := true
	var empty_ok := true
	var missing_ok := true
	var readonly_ok := true
	var pad_ok := true

	# 1. Fresh bridge: no world is an explicit empty state, never fabricated 0.
	var fresh = TownsmithCore.new()
	var empty: Dictionary = fresh.happiness_breakdown(SEED)
	empty_ok = _check(bool(empty.get("ok", false)), "empty.ok") and empty_ok
	empty_ok = _check(int(empty.get("seed", -1)) == SEED, "empty.seed") and empty_ok
	empty_ok = _check(not bool(empty.get("available", true)), "empty.available") and empty_ok
	empty_ok = _check(bool(empty.get("empty", false)), "empty.empty") and empty_ok
	empty_ok = _check(str(empty.get("empty_reason", "")) == "no_world", "empty.reason") and empty_ok
	empty_ok = _check(int(empty.get("factor_count", -1)) == 18, "empty.factor_count") and empty_ok
	empty_ok = _check(int(empty.get("exact_count", -1)) == 5, "empty.exact_count") and empty_ok
	empty_ok = _check(int(empty.get("diagnostic_count", -1)) == 13, "empty.diagnostic_count") and empty_ok
	var empty_factors: Array = empty.get("factors", [])
	empty_ok = _check(empty_factors.size() == 18, "empty.factors_len") and empty_ok
	var empty_factor_ok := true
	for item in empty_factors:
		if not (item is Dictionary):
			empty_factor_ok = false
			continue
		var factor: Dictionary = item
		empty_factor_ok = empty_factor_ok \
			and str(factor.get("status", "")) == "unavailable" \
			and not bool(factor.get("available", true)) \
			and not factor.has("value") \
			and not factor.has("contribution") \
			and str(factor.get("reason_key", "")) != ""
	empty_ok = _check(empty_factor_ok, "empty.factors_unavailable") and empty_ok
	empty_ok = _check((empty.get("top_driver", {}) as Dictionary).is_empty(), "empty.top_driver") and empty_ok
	var invalid: Dictionary = fresh.happiness_breakdown(-1)
	empty_ok = _check(
		not bool(invalid.get("ok", true))
			and str(invalid.get("error_code", "")) == "invalid_seed",
		"empty.invalid_seed"
	) and empty_ok

	# 2. Real world fixture: one completed home + workshop, residents move in.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		_report(rows_ok, reconcile_ok, short_ok, empty_ok, missing_ok, readonly_ok, pad_ok, false)
		return
	_world._refresh_starter_order()
	var home_index: int = _world.starter_ids.find("base:cottage")
	if not _check(home_index >= 0, "fixture.cottage_id"):
		_report(rows_ok, reconcile_ok, short_ok, empty_ok, missing_ok, readonly_ok, pad_ok, false)
		return
	_world._select_starter(home_index, false)
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "fixture.cottage"):
		_report(rows_ok, reconcile_ok, short_ok, empty_ok, missing_ok, readonly_ok, pad_ok, false)
		return
	var workshop_index: int = _world.starter_ids.find("base:workshop")
	if not _check(workshop_index >= 0, "fixture.workshop_id"):
		_report(rows_ok, reconcile_ok, short_ok, empty_ok, missing_ok, readonly_ok, pad_ok, false)
		return
	_world._select_starter(workshop_index, false)
	var placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153)]:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _world._place_at_target():
			placed = true
			break
	if not _check(placed, "fixture.workshop"):
		_report(rows_ok, reconcile_ok, short_ok, empty_ok, missing_ok, readonly_ok, pad_ok, false)
		return
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)
	_world._refresh_first_hour_guide()
	var summary: Dictionary = _world.core.city_summary()
	var population := int(summary.get("population", 0))
	empty_ok = _check(population > 0, "fixture.population") and empty_ok
	var job_id := _find_job_id(_world)
	rows_ok = _check(job_id >= 0, "fixture.job_id") and rows_ok
	var founded: Dictionary = _world.core.settlement_found(SEED, "Happiness Hamlet", "player", 169, 125, 90)
	rows_ok = _check(bool(founded.get("ok", false)), "fixture.settlement") and rows_ok
	var mismatch: Dictionary = _world.core.happiness_breakdown(SEED + 1)
	missing_ok = _check(
		not bool(mismatch.get("ok", true))
			and str(mismatch.get("error_code", "")) == "seed_mismatch",
		"missing.seed_mismatch"
	) and missing_ok

	# 2a. Low-need snapshot before utilities/services exist: exact water is
	# bad, with a remediation key and an existing advisor code; closed stores
	# are unavailable with reasons instead of fabricated zeroes.
	var low: Dictionary = _world.core.happiness_breakdown(SEED)
	rows_ok = _check(_payload_rows_ok(low, true), "rows.low_shape") and rows_ok
	reconcile_ok = _check(_payload_reconciles(low, summary), "reconcile.low") and reconcile_ok
	var low_water: Dictionary = _factor_by_id(low, "water")
	reconcile_ok = _check(str(low_water.get("status", "")) in ["warn", "bad"], "reconcile.low_water_status") and reconcile_ok
	reconcile_ok = _check(
		str(low_water.get("remediation_key", "")) == "base.ui.happiness.action.water"
			and str(low_water.get("advisor_code", "")) == "city.water_shortage",
		"reconcile.low_water_remediation"
	) and reconcile_ok
	for id in ["water_service", "power_service"]:
		var factor: Dictionary = _factor_by_id(low, id)
		missing_ok = _check(
			not bool(factor.get("available", true))
				and str(factor.get("status", "")) == "unavailable"
				and str(factor.get("reason", "")) == "utilities_closed"
				and not factor.has("value")
				and str(factor.get("reason_key", "")) != "",
			"missing.%s_utilities" % id
		) and missing_ok
	for id in ["school", "clinic", "fire", "police"]:
		missing_ok = _check(
			str(_factor_by_id(low, id).get("reason", "")) == "services_closed",
			"missing.%s_services" % id
		) and missing_ok
	for id in ["health", "safety", "land_value"]:
		var reason := str(_factor_by_id(low, id).get("reason", ""))
		missing_ok = _check(
			str(_factor_by_id(low, id).get("status", "")) == "unavailable" and not reason.is_empty(),
			"missing.%s_closed" % id
		) and missing_ok
	missing_ok = _check(
		str(_factor_by_id(low, "water_service").get("reason_key", ""))
			== "base.ui.happiness.reason.utilities_closed",
		"missing.reason_key"
	) and missing_ok

	# 2b. Attach all utilities and civic services, advance, and tick the
	# health/crime/land-value layers so every diagnostic factor is backed by a
	# real store reading.
	rows_ok = _check(bool(_world.core.utility_add_site(SEED, job_id, "water").get("ok", false)), "fixture.water") and rows_ok
	rows_ok = _check(bool(_world.core.utility_add_site(SEED, job_id, "power").get("ok", false)), "fixture.power") and rows_ok
	# A service site is keyed by placement id, so add one kind at a time:
	# clinic first to track health, then police to cover crime.
	rows_ok = _check(
		bool(_world.core.service_add_site(SEED, job_id, "clinic").get("ok", false)),
		"fixture.clinic"
	) and rows_ok
	_world._advance_construction(1000.0)
	for _day in 5:
		_world.core.health_tick(SEED)
	rows_ok = _check(
		bool(_world.core.service_add_site(SEED, job_id, "police").get("ok", false)),
		"fixture.police"
	) and rows_ok
	_world._advance_construction(1000.0)
	for _day in 5:
		_world.core.crime_tick(SEED)
	_world.core.land_value_tick(SEED)
	_world.i18n.set_locale("en")
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._update_dashboard()
	var full: Dictionary = _world.core.happiness_breakdown(SEED)
	summary = _world.core.city_summary()
	rows_ok = _check(_payload_rows_ok(full, true), "rows.full_shape") and rows_ok
	reconcile_ok = _check(_payload_reconciles(full, summary), "reconcile.full") and reconcile_ok
	rows_ok = _check(_factor_by_id(full, "water_service").get("available", false), "rows.water_service_available") and rows_ok
	rows_ok = _check(_factor_by_id(full, "school").get("available", false), "rows.school_available") and rows_ok
	rows_ok = _check(_factor_by_id(full, "health").get("available", false), "rows.health_available") and rows_ok
	rows_ok = _check(_factor_by_id(full, "safety").get("available", false), "rows.safety_available") and rows_ok
	rows_ok = _check(_factor_by_id(full, "land_value").get("available", false), "rows.land_value_available") and rows_ok
	rows_ok = _check(_factor_by_id(full, "condition").get("available", false), "rows.condition_available") and rows_ok
	rows_ok = _check(_factor_by_id(full, "budget").get("available", false), "rows.budget_available") and rows_ok
	rows_ok = _check(_factor_by_id(full, "taxes").get("available", false), "rows.taxes_available") and rows_ok
	rows_ok = _check(str(_factor_by_id(full, "water_service").get("contribution", -1.0)) == "0.0" \
		or float(_factor_by_id(full, "water_service").get("contribution", -1.0)) == 0.0,
		"rows.diagnostic_zero") and rows_ok
	rows_ok = _check(not _factor_by_id(full, "water_service").get("remediation_key", "").is_empty() \
		or str(_factor_by_id(full, "water_service").get("status", "")) == "good",
		"rows.diagnostic_action_only_when_low") and rows_ok

	# 3. Read-only bridge query: repeated calls keep every store checksum and
	# save bytes unchanged, and repeated payloads are identical.
	var base := OS.get_user_data_dir().path_join("world_happiness_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var save_before := base.path_join("before.json")
	var saved_before: Dictionary = _world.core.world_save(save_before)
	readonly_ok = _check(bool(saved_before.get("ok", false)), "readonly.save_before") and readonly_ok
	var bytes_before := FileAccess.get_file_as_string(save_before)
	var before_checks: Dictionary = _checksums(_world)
	var first_payload: Dictionary = _world.core.happiness_breakdown(SEED)
	for _index in 5:
		_world.core.happiness_breakdown(SEED)
	var second_payload: Dictionary = _world.core.happiness_breakdown(SEED)
	readonly_ok = _check(JSON.stringify(first_payload) == JSON.stringify(second_payload), "readonly.deterministic") and readonly_ok
	readonly_ok = _check(_checksums(_world) == before_checks, "readonly.checksums_query") and readonly_ok
	var save_after := base.path_join("after.json")
	var saved_after: Dictionary = _world.core.world_save(save_after)
	readonly_ok = _check(bool(saved_after.get("ok", false)), "readonly.save_after") and readonly_ok
	readonly_ok = _check(
		bytes_before == FileAccess.get_file_as_string(save_after),
		"readonly.save_bytes"
	) and readonly_ok
	for _index in 3:
		_world._update_dashboard()
	readonly_ok = _check(_checksums(_world) == before_checks, "readonly.checksums_dashboard") and readonly_ok
	readonly_ok = _check(
		bytes_before == FileAccess.get_file_as_string(save_after),
		"readonly.save_bytes_dashboard"
	) and readonly_ok

	# 4. Standalone panel against the real bridge payloads.
	var i18n = WorldI18n.new("en")
	var panel = HappinessBreakdownPanel.new()
	panel.name = "HappinessBreakdownSmokePanel"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame
	panel.refresh(full)
	rows_ok = _check(panel.factor_count() == 18, "panel.factor_count") and rows_ok
	rows_ok = _check(panel.factor_ids() == FACTOR_IDS, "panel.factor_ids") and rows_ok
	rows_ok = _check(panel.row_text("food").contains("Food:"), "panel.row_food") and rows_ok
	rows_ok = _check(panel.row_text("employment").contains("Employment:"), "panel.row_employment") and rows_ok
	rows_ok = _check(panel.row_text("water_service").contains("Wasserversorgung") == false, "panel.row_i18n_sanity") and rows_ok
	rows_ok = _check(panel.row_text("water_service").contains("diagnostic"), "panel.row_diagnostic") and rows_ok
	short_ok = _check(panel.title_text() == "Happiness breakdown", "short.title") and short_ok
	short_ok = _check(panel.overall_text().contains("Happiness:") and panel.overall_text().contains("%"), "short.overall") and short_ok
	short_ok = _check(
		panel.counts_text().contains("18 factors")
			and panel.counts_text().contains("5 scored")
			and panel.counts_text().contains("13 diagnostic"),
		"short.counts"
	) and short_ok
	short_ok = _check(
		panel.top_driver_text().contains("Top driver:")
			and not panel.top_driver_text().contains("—"),
		"short.top_driver"
	) and short_ok
	short_ok = _check(panel.top_driver_text().length() <= A11Y_NAME_LIMIT, "short.top_driver_bound") and short_ok
	short_ok = _check(not panel.empty_visible(), "short.not_empty") and short_ok

	# 4a. Low-snapshot remediation, reason fallback, live region, a11y bounds.
	panel.refresh(low)
	var low_water_text := panel.row_text("water")
	short_ok = _check(low_water_text.contains("Water:") and low_water_text.contains("pts"), "short.low_water_row") and short_ok
	pad_ok = _check(not panel.is_expanded("water"), "pad.collapsed_initially") and pad_ok
	pad_ok = _check(panel.toggle("water"), "pad.expand_low_water") and pad_ok
	var water_detail := panel.detail_text("water")
	missing_ok = _check(
		water_detail.contains("Suggested: Build water sites")
			and water_detail.contains("Advisor: Water shortage"),
		"missing.low_water_detail"
	) and missing_ok
	pad_ok = _check(panel.live_region().accessibility_live == 1, "pad.live_polite") and pad_ok
	pad_ok = _check(panel.last_announcement_kind() == "expand", "pad.expand_announce") and pad_ok
	pad_ok = _check(panel.announce_count() > 0, "pad.announce_count") and pad_ok
	pad_ok = _check(not panel.toggle("water"), "pad.collapse_low_water") and pad_ok
	pad_ok = _check(panel.last_announcement_kind() == "collapse", "pad.collapse_announce") and pad_ok
	missing_ok = _check(panel.row_text("water_service").contains("—"), "missing.closed_row_dash") and missing_ok
	missing_ok = _check(panel.row_text("water_service").contains("Utilities unavailable."), "missing.closed_row_reason") and missing_ok
	missing_ok = _check(not panel.row_text("water_service").contains("0%"), "missing.closed_no_zero") and missing_ok
	panel.toggle("water_service")
	missing_ok = _check(panel.detail_text("water_service").contains("Reason: Utilities unavailable."), "missing.closed_detail") and missing_ok
	panel.toggle("water_service")

	# 4b. Missing/closed payload: every row is `—` with unavailable reason.
	var unavailable: Dictionary = panel.refresh({})
	empty_ok = _check(not bool(unavailable.get("ok", true)), "empty.panel_ok") and empty_ok
	empty_ok = _check(panel.overall_text().contains("—"), "empty.panel_overall") and empty_ok
	empty_ok = _check(panel.top_driver_text().contains("—"), "empty.panel_top_driver") and empty_ok
	empty_ok = _check(panel.empty_visible() and panel.empty_text().contains("Unavailable"), "empty.panel_empty") and empty_ok
	var all_dash := true
	for key in FACTOR_IDS:
		all_dash = all_dash and panel.row_text(key).contains("—") \
			and panel.row_a11y_name(key).contains("not available")
	empty_ok = _check(all_dash, "empty.panel_rows_dash") and empty_ok
	empty_ok = _check(not panel.row_text("food").contains("0%"), "empty.panel_no_fake") and empty_ok

	# 4c. Bounded a11y names/descriptions under EN and DE.
	panel.refresh(full)
	var a11y_ok := true
	for key in FACTOR_IDS:
		a11y_ok = _check(
			not panel.row_a11y_name(key).is_empty()
				and panel.row_a11y_name(key).length() <= A11Y_NAME_LIMIT,
			"a11y.%s_name_bound" % key
		) and a11y_ok
		a11y_ok = _check(
			panel.row_a11y_description(key).length() <= A11Y_DESCRIPTION_LIMIT,
			"a11y.%s_desc_bound" % key
		) and a11y_ok
	short_ok = _check(panel.row_text("food").length() <= A11Y_NAME_LIMIT, "short.food_row_bound") and short_ok

	# 4d. Pad navigation, focus ring, no allocation per refresh.
	var children_before := panel.get_child_count()
	pad_ok = _check(panel.focused_index() == -1, "pad.no_focus_initially") and pad_ok
	pad_ok = _check(panel.focus_first(), "pad.focus_first") and pad_ok
	pad_ok = _check(panel.focused_index() == 0, "pad.focus_index_zero") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == 1, "pad.down") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_up") and panel.focused_index() == 0, "pad.up") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_up") and panel.focused_index() == panel.rows().size() - 1, "pad.up_wrap") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == 0, "pad.down_wrap") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_accept") and panel.is_expanded("budget"), "pad.accept_expand") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_accept") and not panel.is_expanded("budget"), "pad.accept_collapse") and pad_ok
	pad_ok = _check(not panel.handle_pad("ui_cancel"), "pad.cancel_passthrough") and pad_ok
	pad_ok = _check(panel.focus_style_present(), "pad.focus_style") and pad_ok
	pad_ok = _check(panel.focus_neighbors_ok(), "pad.focus_neighbors") and pad_ok
	pad_ok = _check((panel.rows()[0] as Button).focus_mode == Control.FOCUS_ALL, "pad.focus_mode") and pad_ok
	for _index in 20:
		panel.refresh(full)
	pad_ok = _check(panel.get_child_count() == children_before, "pad.no_new_nodes") and pad_ok

	# Reduced-motion reveal is instant and leaves no active tween.
	MenuSettings.apply_reduced_motion(true)
	panel.reveal()
	pad_ok = _check(panel.last_reveal_instant(), "pad.reduced_instant") and pad_ok
	pad_ok = _check(not UiMotion.is_active(panel), "pad.reduced_no_tween") and pad_ok
	pad_ok = _check(is_equal_approx(panel.modulate.a, 1.0), "pad.reduced_alpha") and pad_ok
	MenuSettings.apply_reduced_motion(false)

	# 4e. World-scene layout and focus chain: Budget -> Happiness -> Maintenance,
	# Esc/cancel closes only the dashboard, and photo mode hides/restores it.
	for row in panel.rows():
		row.release_focus()
	if _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._toggle_dashboard()
	var world_panel = _world.happiness_panel
	rows_ok = _check(world_panel != null, "rows.world_panel") and rows_ok
	if world_panel != null:
		rows_ok = _check(
			_world.budget_panel.get_index() + 1 == world_panel.get_index()
				and world_panel.get_index() < _world.zone_growth_panel.get_index(),
			"rows.layout_order"
		) and rows_ok
		rows_ok = _check(world_panel.is_visible_in_tree(), "rows.world_visible") and rows_ok
		rows_ok = _check(bool(world_panel.state().get("available", false)), "rows.world_payload") and rows_ok
		rows_ok = _check(_world.demand_panel.focused_index() == 0, "rows.initial_demand_focus") and rows_ok
		pad_ok = _check(_world.budget_panel.focus_last(), "pad.world_budget_last") and pad_ok
		_world._dispatch_gamepad("ui_down")
		pad_ok = _check(world_panel.focused_index() == 0, "pad.world_budget_to_happiness") and pad_ok
		_world._dispatch_gamepad("ui_up")
		pad_ok = _check(_world.budget_panel.focused_index() == _world.budget_panel.rows().size() - 1, "pad.world_happiness_to_budget") and pad_ok
		_world._dispatch_gamepad("ui_down")
		pad_ok = _check(world_panel.focused_index() == 0, "pad.world_reenter_happiness") and pad_ok
		# Esc closes the dashboard without changing any simulation store.
		var ui_before: Dictionary = _checksums(_world)
		_world._unhandled_input(_key(KEY_ESCAPE))
		pad_ok = _check(not _world.dashboard_visible and not _world.dashboard_panel.visible, "pad.esc_closes") and pad_ok
		readonly_ok = _check(_checksums(_world) == ui_before, "readonly.esc") and readonly_ok
		_world._toggle_dashboard()
		pad_ok = _check(_world.dashboard_visible and world_panel.is_visible_in_tree(), "pad.reopen") and pad_ok
		pad_ok = _check(world_panel.focus_first(), "pad.world_focus_first") and pad_ok
		_world._dispatch_gamepad("ui_cancel")
		pad_ok = _check(not _world.dashboard_visible, "pad.cancel_closes") and pad_ok
		_world._toggle_dashboard()
		pad_ok = _check(_world.dashboard_visible, "pad.reopen_photo") and pad_ok
		pad_ok = _check(_world._toggle_photo_mode(), "pad.photo_enter") and pad_ok
		pad_ok = _check(not world_panel.is_visible_in_tree(), "pad.photo_hidden") and pad_ok
		pad_ok = _check(_world._toggle_photo_mode(), "pad.photo_exit") and pad_ok
		pad_ok = _check(world_panel.is_visible_in_tree(), "pad.photo_restored") and pad_ok
		pad_ok = _check(_checksums(_world) == ui_before, "pad.photo_readonly") and pad_ok

	# 5. EN/DE parity on the real panel.
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(full)
	var de_title := panel.title_text()
	var de_overall := panel.overall_text()
	var de_food := panel.row_text("food")
	var de_water_service := panel.row_text("water_service")
	var de_ok := _check(de_title == "Zufriedenheitsanalyse", "i18n.de_title")
	de_ok = de_ok and _check(de_overall.contains("Zufriedenheit"), "i18n.de_overall")
	de_ok = de_ok and _check(de_food.contains("Nahrung") and not de_food.contains("Food:"), "i18n.de_food")
	de_ok = de_ok and _check(de_water_service.contains("Wasserversorgung") and de_water_service.contains("diagnostisch"), "i18n.de_diagnostic")
	de_ok = de_ok and _check(
		not de_food.contains("!base.ui.") and not de_water_service.contains("!base.ui.") and not de_overall.contains("!base.ui."),
		"i18n.de_no_missing_keys"
	)
	panel.toggle("water_service")
	var de_detail := panel.detail_text("water_service")
	de_ok = de_ok and _check(not de_detail.contains("!base.ui."), "i18n.de_detail_keys")
	i18n.set_locale("en")
	panel.configure(i18n)

	# Pseudo expansion for every new happiness key and every live a11y name.
	var pseudo_table: Dictionary = {}
	var pseudo_keys: PackedStringArray = i18n.keys("en")
	var pseudo_ok := true
	for key in pseudo_keys:
		if not str(key).begins_with("base.ui.happiness."):
			continue
		var template := str(i18n.raw(str(key), "en"))
		var pseudo_len := maxi(template.length() + 2, ceili(float(template.length()) * 1.3))
		pseudo_ok = _check(pseudo_len <= A11Y_NAME_LIMIT, "i18n.pseudo_template_%s" % str(key)) and pseudo_ok
		pseudo_table[str(key)] = _pseudo_text(template)
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(full)
	panel.toggle("water_service")
	for key in FACTOR_IDS:
		pseudo_ok = _check(
			not panel.row_a11y_name(key).is_empty()
				and panel.row_a11y_name(key).length() <= A11Y_NAME_LIMIT,
			"i18n.pseudo_name_%s" % key
		) and pseudo_ok
		pseudo_ok = _check(
			panel.row_a11y_description(key).length() <= A11Y_DESCRIPTION_LIMIT,
			"i18n.pseudo_desc_%s" % key
		) and pseudo_ok
	pseudo_ok = _check(panel.live_region().text.length() <= A11Y_NAME_LIMIT, "i18n.pseudo_live") and pseudo_ok
	pseudo_ok = _check(panel.title_text().contains("«"), "i18n.pseudo_applied") and pseudo_ok
	i18n.set_override_table({})
	panel.configure(i18n)
	panel.refresh(full)
	panel.queue_free()
	_world.queue_free()

	_report(
		rows_ok, reconcile_ok, short_ok, empty_ok, missing_ok,
		readonly_ok, pad_ok, de_ok and pseudo_ok
	)


func _payload_rows_ok(payload: Dictionary, require_available: bool) -> bool:
	var ok := bool(payload.get("ok", false))
	ok = ok and int(payload.get("factor_count", -1)) == 18
	ok = ok and int(payload.get("exact_count", -1)) == 5
	ok = ok and int(payload.get("diagnostic_count", -1)) == 13
	ok = ok and bool(payload.get("available", false)) == require_available
	var factors_value = payload.get("factors", [])
	if not (factors_value is Array):
		return false
	var factors: Array = factors_value
	if factors.size() != 18:
		return false
	var ids: Array = []
	for item in factors:
		if not (item is Dictionary):
			return false
		var factor: Dictionary = item
		var id := str(factor.get("id", ""))
		ids.append(id)
		ok = ok and id != "" and str(factor.get("label_key", "")) != "" \
			and str(factor.get("label", "")) != "" and str(factor.get("group", "")) != "" \
			and str(factor.get("unit", "")) != "" and str(factor.get("status", "")) != ""
		var exact := bool(factor.get("exact", false))
		ok = ok and (EXACT_IDS.has(id) == exact)
		if bool(factor.get("available", false)):
			ok = ok and factor.has("value") and factor.has("contribution")
			ok = ok and is_finite(float(factor.get("weight", 0.0)))
			if exact:
				ok = ok and float(factor.get("weight", 0.0)) > 0.0
			else:
				ok = ok and float(factor.get("weight", -1.0)) == 0.0 \
					and float(factor.get("contribution", -1.0)) == 0.0
			ok = ok and str(factor.get("status", "")) in ["good", "neutral", "warn", "bad"]
		else:
			ok = ok and not factor.has("value") and not factor.has("contribution") \
				and str(factor.get("status", "")) == "unavailable" \
				and str(factor.get("reason_key", "")) != ""
	ok = ok and ids == FACTOR_IDS
	var top: Dictionary = payload.get("top_driver", {})
	if require_available:
		ok = ok and bool(payload.get("empty", true)) == false
		ok = ok and not top.is_empty() \
			and str(top.get("id", "")) == str(payload.get("top_driver_id", "")) \
			and bool(top.get("exact", false))
	return ok


func _payload_reconciles(payload: Dictionary, summary: Dictionary) -> bool:
	if not bool(payload.get("ok", false)) or not bool(payload.get("available", false)):
		return false
	var happiness := float(payload.get("happiness", -1.0))
	var reported := float(summary.get("happiness", -2.0))
	var contribution_sum := 0.0
	for item in payload.get("factors", []):
		if not (item is Dictionary):
			return false
		var factor: Dictionary = item
		if bool(factor.get("exact", false)):
			if not bool(factor.get("available", false)):
				return false
			contribution_sum += float(factor.get("contribution", 0.0))
	var tolerance := float(payload.get("reconcile_tolerance", 0.0))
	var delta := absf(happiness - contribution_sum)
	var payload_delta := float(payload.get("reconcile_delta", 1.0))
	var top_id := str(payload.get("top_driver_id", ""))
	var top_driver: Dictionary = payload.get("top_driver", {})
	var best_id := ""
	var best_value := -1.0
	for item in payload.get("factors", []):
		if not (item is Dictionary):
			continue
		var factor: Dictionary = item
		if not bool(factor.get("exact", false)) or not bool(factor.get("available", false)):
			continue
		var value := absf(float(factor.get("contribution", 0.0)))
		if value > best_value or (is_equal_approx(value, best_value) and (best_id.is_empty() or str(factor.get("id", "")) < best_id)):
			best_value = value
			best_id = str(factor.get("id", ""))
	return bool(payload.get("reconcile", false)) \
		and tolerance > 0.0 \
		and delta <= tolerance \
		and absf(payload_delta) <= tolerance \
		and absf(happiness - reported) <= 0.00001 \
		and top_id == best_id \
		and top_id == str(top_driver.get("id", "")) \
		and not top_driver.is_empty() \
		and absf(float(top_driver.get("contribution", 0.0)) - best_value) <= 0.0000001


func _factor_by_id(payload: Dictionary, id: String) -> Dictionary:
	for item in payload.get("factors", []):
		if item is Dictionary and str(item.get("id", "")) == id:
			return item
	return {}


func _find_job_id(world) -> int:
	var placements: Dictionary = world.core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			return int(placement.get("id", -1))
	return -1


func _checksums(world) -> Dictionary:
	var population: Dictionary = world.core.population_state()
	var economy: Dictionary = world.core.economy_state()
	var construction: Dictionary = world.core.construction_sites()
	var health: Dictionary = world.core.health_state()
	var crime: Dictionary = world.core.crime_state()
	var land: Dictionary = world.core.land_value_state()
	return {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(world.core.utilities_checksum()),
		"services": str(world.core.services_checksum()),
		"health": str(health.get("checksum", "")),
		"crime": str(crime.get("checksum", "")),
		"land": str(land.get("checksum", "")),
	}


func _key(code: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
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


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _report(
	rows_ok: bool, reconcile_ok: bool, short_ok: bool, empty_ok: bool,
	missing_ok: bool, readonly_ok: bool, pad_ok: bool, i18n_ok: bool
) -> void:
	var flags := {
		"rows": 1 if rows_ok else 0,
		"reconcile": 1 if reconcile_ok else 0,
		"short": 1 if short_ok else 0,
		"empty": 1 if empty_ok else 0,
		"missing": 1 if missing_ok else 0,
		"readonly": 1 if readonly_ok else 0,
		"pad": 1 if pad_ok else 0,
		"i18n": 1 if i18n_ok else 0,
	}
	if _failures.is_empty() and i18n_ok and flags.values().all(func(value): return value == 1):
		print(
			"HAPPINESS_BREAKDOWN status=ok checks=%d rows=%d reconcile=%d short=%d empty=%d missing=%d readonly=%d pad=%d i18n=%d"
			% [
				_checks,
				flags["rows"],
				flags["reconcile"],
				flags["short"],
				flags["empty"],
				flags["missing"],
				flags["readonly"],
				flags["pad"],
				flags["i18n"],
			]
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("HAPPINESS_BREAKDOWN_FAIL %s" % failure)
		if not i18n_ok:
			printerr("HAPPINESS_BREAKDOWN_FAIL i18n")
		print(
			"HAPPINESS_BREAKDOWN status=failed checks=%d rows=%d reconcile=%d short=%d empty=%d missing=%d readonly=%d pad=%d i18n=%d"
			% [
				_checks,
				flags["rows"],
				flags["reconcile"],
				flags["short"],
				flags["empty"],
				flags["missing"],
				flags["readonly"],
				flags["pad"],
				flags["i18n"],
			]
		)
		get_tree().quit(1)
