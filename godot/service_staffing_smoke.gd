extends Node

## Headless contract for civic service staffing readiness (docs/101, docs/100).
##
## Covers the pure bridge payload, the read-only F1 Service staffing section,
## shortage warnings, dedupe, prefs, Reduced motion, photo mode, focus chain,
## and EN/DE labels:
##   staffed  - a real completed school site with enough assigned workers
##   short    - a real clinic site with fewer workers than required
##   empty    - a real fire site with zero assigned workers
##   missing  - a closed store and a missing workers state render `—` with reason
##   warn     - a populated city raises one warning toast/history row
##   dedupe   - repeated refreshes and the load history reset do not repeat it
##   readonly - queries, panels, and dashboard updates keep every checksum,
##              save byte, and staffing status unchanged
##   pad      - focus ring, D-pad row navigation, cancel and photo hiding
##   i18n     - EN/DE labels differ, pseudo templates fit, a11y <=120/240
##
## Prints exactly:
##   SERVICE_STAFFING status=ok checks=<n> staffed=1 short=1 empty=1 missing=1 warn=1 dedupe=1 readonly=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const ServiceStaffingPanel = preload("res://service_staffing_panel.gd")

const SEED := 2026
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const I18N_KEYS := [
	"base.ui.service_staffing.title",
	"base.ui.service_staffing.a11y.title",
	"base.ui.service_staffing.summary",
	"base.ui.service_staffing.summary_unavailable",
	"base.ui.service_staffing.reason.no_service_store",
	"base.ui.service_staffing.reason.no_workers_state",
	"base.ui.service_staffing.reason.no_sites",
	"base.ui.service_staffing.reason.site_building",
	"base.ui.service_staffing.reason.understaffed",
	"base.ui.service_staffing.reason.no_workers",
	"base.ui.service_staffing.row",
	"base.ui.service_staffing.more",
	"base.ui.service_staffing.row_none",
	"base.ui.service_staffing.row_building",
	"base.ui.service_staffing.row_unavailable",
	"base.ui.service_staffing.site",
	"base.ui.service_staffing.site_building",
	"base.ui.service_staffing.site_unavailable",
	"base.ui.service_staffing.status.staffed",
	"base.ui.service_staffing.status.short",
	"base.ui.service_staffing.status.empty",
	"base.ui.service_staffing.status.incomplete",
	"base.ui.service_staffing.status.unavailable",
	"base.ui.service_staffing.status.none",
	"base.ui.service_staffing.kind.school",
	"base.ui.service_staffing.kind.clinic",
	"base.ui.service_staffing.kind.fire",
	"base.ui.service_staffing.kind.police",
	"base.ui.service_staffing.tier.basic",
	"base.ui.service_staffing.tier.improved",
	"base.ui.service_staffing.tier.advanced",
	"base.ui.service_staffing.warning",
	"base.ui.service_staffing.a11y.summary",
	"base.ui.service_staffing.a11y.row",
	"base.ui.service_staffing.a11y.row_none",
	"base.ui.service_staffing.a11y.row_building",
	"base.ui.service_staffing.a11y.row_unavailable",
	"base.ui.service_staffing.a11y.site",
	"base.ui.service_staffing.a11y.site_building",
	"base.ui.service_staffing.a11y.site_unavailable",
	"base.ui.service_staffing.a11y.unavailable",
	"base.ui.service_staffing.a11y.live",
	"base.ui.service_staffing.filter.label",
	"base.ui.service_staffing.filter.all",
	"base.ui.service_staffing.filter.chip",
	"base.ui.service_staffing.filter.a11y",
	"base.ui.service_staffing.filter.a11y_group",
	"base.ui.service_staffing.filter.a11y_group_desc",
	"base.ui.service_staffing.filter.desc.all",
	"base.ui.service_staffing.filter.desc.staffed",
	"base.ui.service_staffing.filter.desc.short",
	"base.ui.service_staffing.filter.desc.empty",
	"base.ui.service_staffing.filter.no_match",
	"base.ui.service_staffing.filter.summary",
	"base.ui.service_staffing.filter.a11y_summary",
	"base.ui.service_staffing.filter.a11y_summary_join",
	"base.ui.service_staffing.filter.announce",
	"base.ui.service_staffing.filter.announce_none",
]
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
	var staffed_ok := true
	var short_ok := true
	var empty_ok := true
	var missing_ok := true
	var warn_ok := true
	var dedupe_ok := true
	var readonly_ok := true
	var pad_ok := true
	var i18n_ok := true

	# 1. Fresh bridge: closed store is unavailable with a reason, never zeros.
	var fresh = TownsmithCore.new()
	var closed: Dictionary = fresh.service_staffing_state(SEED)
	missing_ok = _check(bool(closed.get("ok", false)), "closed.ok") and missing_ok
	missing_ok = _check(not bool(closed.get("open", true)), "closed.open") and missing_ok
	missing_ok = _check(not bool(closed.get("available", true)), "closed.available") and missing_ok
	missing_ok = _check(str(closed.get("reason", "")) == "no_service_store", "closed.reason") and missing_ok
	var closed_kinds: Array = closed.get("kinds", [])
	missing_ok = _check(closed_kinds.size() == 4, "closed.kinds") and missing_ok
	if closed_kinds.size() == 4:
		var order_ok := true
		for index in 4:
			var expected: String = str(["school", "clinic", "fire", "police"][index])
			order_ok = order_ok and str(closed_kinds[index].get("kind", "")) == expected
			order_ok = order_ok and str(closed_kinds[index].get("status", "")) == "unavailable"
		missing_ok = _check(order_ok, "closed.kind_order") and missing_ok
	missing_ok = _check((closed.get("sites", []) as Array).is_empty(), "closed.sites") and missing_ok
	var invalid: Dictionary = fresh.service_staffing_state(-1)
	missing_ok = _check(
		not bool(invalid.get("ok", true))
			and str(invalid.get("error_code", "")) == "invalid_seed",
		"closed.invalid_seed"
	) and missing_ok

	# 2. Standalone panel: unavailable states, synthetic kind/site rows, pad
	# focus ring, node reuse, Reduced motion, EN/DE and pseudo a11y bounds.
	var fixture_i18n = WorldI18n.new("en")
	var panel = ServiceStaffingPanel.new()
	panel.name = "ServiceStaffingPanelSmoke"
	add_child(panel)
	panel.configure(fixture_i18n)
	await get_tree().process_frame
	missing_ok = _check(panel.title_text() == "Service staffing", "panel.title") and missing_ok
	panel.refresh(closed)
	missing_ok = _check(
		panel.summary_text() == "Service staffing unavailable",
		"panel.closed_summary"
	) and missing_ok
	missing_ok = _check(
		panel.reason_text().contains("No civic service store is open"),
		"panel.closed_reason"
	) and missing_ok
	missing_ok = _check(panel.row_text("school").contains("—"), "panel.closed_dash") and missing_ok
	missing_ok = _check(panel.row_text("school").contains("No civic service store"), "panel.closed_row_reason") and missing_ok
	missing_ok = _check(not panel.is_available(), "panel.closed_unavailable") and missing_ok

	var no_workers_payload := _synthetic_payload(false, "no_workers_state")
	panel.refresh(no_workers_payload)
	missing_ok = _check(
		panel.reason_text().contains("No household workers state is available"),
		"panel.no_workers_reason"
	) and missing_ok
	missing_ok = _check(panel.row_text("clinic").contains("—"), "panel.no_workers_dash") and missing_ok
	missing_ok = _check(
		panel.summary_text() == "Service staffing unavailable",
		"panel.no_workers_summary"
	) and missing_ok

	var synthetic := _synthetic_payload(true, "ok")
	panel.refresh(synthetic)
	staffed_ok = _check(panel.row_text("school").contains("Staffed"), "panel.school_status") and staffed_ok
	staffed_ok = _check(panel.row_text("school").contains("2/2 staff"), "panel.school_counts") and staffed_ok
	staffed_ok = _check(panel.row_text("school").contains("uncovered 1"), "panel.school_uncovered") and staffed_ok
	staffed_ok = _check(panel.row_detail_text("school").contains("School #10"), "panel.site_school") and staffed_ok
	staffed_ok = _check(panel.row_detail_text("school").contains("Basic"), "panel.site_tier") and staffed_ok
	short_ok = _check(panel.row_text("clinic").contains("Short"), "panel.clinic_status") and short_ok
	short_ok = _check(panel.row_text("clinic").contains("1/3 staff"), "panel.clinic_counts") and short_ok
	empty_ok = _check(panel.row_text("fire").contains("Empty"), "panel.fire_status") and empty_ok
	empty_ok = _check(panel.row_text("fire").contains("0/4 staff"), "panel.fire_counts") and empty_ok
	empty_ok = _check(panel.row_detail_text("fire").contains("Fire station #30"), "panel.site_fire") and empty_ok
	empty_ok = _check(panel.row_text("police").contains("Building"), "panel.police_building") and empty_ok
	empty_ok = _check(panel.row_detail_text("police").contains("building 1.5 d"), "panel.site_building") and empty_ok
	empty_ok = _check(panel.summary_text().contains("3 operational"), "panel.summary_operational") and empty_ok
	empty_ok = _check(panel.summary_text().contains("1 short"), "panel.summary_short") and empty_ok
	empty_ok = _check(panel.summary_text().contains("1 empty"), "panel.summary_empty") and empty_ok
	var child_count := panel.get_child_count()
	for _index in 20:
		panel.refresh(synthetic)
	pad_ok = _check(panel.get_child_count() == child_count, "panel.no_new_nodes") and pad_ok
	pad_ok = _check(panel.focused_index() == -1, "pad.no_focus") and pad_ok
	pad_ok = _check(panel.focus_first(), "pad.focus_first") and pad_ok
	pad_ok = _check(panel.focused_index() == 0, "pad.index_zero") and pad_ok
	for index in range(1, 4):
		pad_ok = _check(
			panel.handle_pad("ui_down") and panel.focused_index() == index,
			"pad.down_%d" % index
		) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down")
			and panel.has_filter_focus()
			and panel.focused_filter_mode() == "all",
		"pad.wrap_down"
	) and pad_ok
	pad_ok = _check(panel.handle_pad("ui_up") and panel.focused_index() == 3, "pad.wrap_up") and pad_ok
	var state_before := JSON.stringify(panel.state())
	pad_ok = _check(panel.handle_pad("ui_accept"), "pad.accept_readonly") and pad_ok
	pad_ok = _check(JSON.stringify(panel.state()) == state_before, "pad.accept_no_change") and pad_ok
	pad_ok = _check(not panel.handle_pad("ui_cancel"), "pad.cancel_passthrough") and pad_ok
	pad_ok = _check(panel.focus_style_present(), "pad.focus_style") and pad_ok
	pad_ok = _check(panel.focus_neighbors_ok(), "pad.focus_neighbors") and pad_ok
	for row in panel.rows():
		pad_ok = _check(row.focus_mode == Control.FOCUS_ALL, "pad.focus_mode") and pad_ok
		row.release_focus()
	MenuSettings.apply_reduced_motion(true)
	panel.reveal()
	pad_ok = _check(panel.last_reveal_instant(), "reduced.instant") and pad_ok
	MenuSettings.apply_reduced_motion(false)

	# EN/DE and pseudo expansion.
	for key in I18N_KEYS:
		var en_text := str(fixture_i18n.raw(key, "en"))
		var de_text := str(fixture_i18n.raw(key, "de"))
		i18n_ok = _check(not en_text.is_empty() and not de_text.is_empty(), "i18n.nonempty_%s" % key) and i18n_ok
		var pseudo_len := maxi(en_text.length() + 2, ceili(float(en_text.length()) * 1.3))
		i18n_ok = _check(pseudo_len <= 120, "i18n.pseudo_bound_%s" % key) and i18n_ok
	for key in ["base.ui.service_staffing.title", "base.ui.service_staffing.row", "base.ui.service_staffing.warning"]:
		i18n_ok = _check(
			str(fixture_i18n.raw(key, "en")) != str(fixture_i18n.raw(key, "de")),
			"i18n.differs_%s" % key
		) and i18n_ok
	var names_en: Dictionary = panel.a11y_names()
	var descs_en: Dictionary = panel.a11y_descriptions()
	for key in names_en.keys():
		i18n_ok = _check(
			not str(names_en[key]).is_empty() and str(names_en[key]).length() <= 120,
			"i18n.en_a11y_name_%s" % key
		) and i18n_ok
		i18n_ok = _check(str(descs_en[key]).length() <= 240, "i18n.en_a11y_desc_%s" % key) and i18n_ok
	fixture_i18n.set_locale("de")
	panel.configure(fixture_i18n)
	panel.refresh(synthetic)
	i18n_ok = _check(panel.title_text() == "Dienstpersonal", "i18n.de_title") and i18n_ok
	i18n_ok = _check(panel.row_text("school").contains("Besetzt"), "i18n.de_school") and i18n_ok
	i18n_ok = _check(panel.row_text("clinic").contains("Knapp"), "i18n.de_clinic") and i18n_ok
	i18n_ok = _check(panel.row_text("fire").contains("Leer"), "i18n.de_fire") and i18n_ok
	i18n_ok = _check(panel.row_text("school").contains("Schule"), "i18n.de_kind") and i18n_ok
	i18n_ok = _check(not panel.row_text("school").contains("!base.ui."), "i18n.de_no_missing") and i18n_ok
	i18n_ok = _check(panel.reason_text() == "", "i18n.de_no_site_reason") and i18n_ok
	fixture_i18n.set_locale("en")
	var pseudo_table := {}
	for key in I18N_KEYS:
		pseudo_table[key] = _pseudo(str(fixture_i18n.raw(key, "en")))
	fixture_i18n.set_override_table(pseudo_table)
	panel.configure(fixture_i18n)
	panel.refresh(synthetic)
	var pseudo_names: Dictionary = panel.a11y_names()
	for key in pseudo_names.keys():
		i18n_ok = _check(
			not str(pseudo_names[key]).is_empty() and str(pseudo_names[key]).length() <= 120,
			"i18n.pseudo_a11y_name_%s" % key
		) and i18n_ok
	var pseudo_descs: Dictionary = panel.a11y_descriptions()
	for key in pseudo_descs.keys():
		i18n_ok = _check(str(pseudo_descs[key]).length() <= 240, "i18n.pseudo_a11y_desc_%s" % key) and i18n_ok
	fixture_i18n.set_override_table({})
	fixture_i18n.set_locale("en")
	panel.configure(fixture_i18n)
	panel.refresh(closed)
	panel.queue_free()

	# 3. Real world fixture: two homes and three workshops, completed without
	# population ticks, then five single-resident ticks so the nearest workshop
	# fills, the second is partial, and the far one is empty.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var core = _world.core
	var fixture_ok := true
	fixture_ok = _check(_world._refresh_starter_order(), "fixture.starter_order") and fixture_ok
	var home_a := _place_starter("base:cottage", 169.0, 125.0)
	var home_b := _place_starter("base:cottage", 169.0, 141.0)
	var work_a := _place_starter("base:workshop", 195.0, 125.0)
	var work_b := _place_starter("base:workshop", 300.0, 125.0)
	var work_c := _place_starter("base:workshop", 400.0, 125.0)
	fixture_ok = _check(
		home_a >= 0 and home_b >= 0 and work_a >= 0 and work_b >= 0 and work_c >= 0,
		"fixture.place"
	) and fixture_ok
	if not fixture_ok:
		_report(staffed_ok, short_ok, empty_ok, missing_ok, warn_ok, dedupe_ok, readonly_ok, pad_ok, i18n_ok)
		return
	var all_ids := [home_a, home_b, work_a, work_b, work_c]
	fixture_ok = _check(_complete_without_population(core, all_ids), "fixture.complete") and fixture_ok
	if not fixture_ok:
		_report(staffed_ok, short_ok, empty_ok, missing_ok, warn_ok, dedupe_ok, readonly_ok, pad_ok, i18n_ok)
		return
	for _step in 5:
		core.population_tick(SEED, 1.0)
	var population := int(core.city_summary().get("population", 0))
	fixture_ok = _check(population == 5, "fixture.population") and fixture_ok
	var school_add: Dictionary = core.service_add_site(SEED, work_a, "school")
	var clinic_add: Dictionary = core.service_add_site(SEED, work_b, "clinic")
	var fire_add: Dictionary = core.service_add_site(SEED, work_c, "fire")
	fixture_ok = _check(
		bool(school_add.get("ok", false))
			and bool(clinic_add.get("ok", false))
			and bool(fire_add.get("ok", false)),
		"fixture.services"
	) and fixture_ok
	if not fixture_ok:
		_report(staffed_ok, short_ok, empty_ok, missing_ok, warn_ok, dedupe_ok, readonly_ok, pad_ok, i18n_ok)
		return

	# 4. Bridge payload: real assigned workers, stable order, statuses, supply.
	_world._update_dashboard()
	var before_checksums := _checksums(core)
	var first_payload: Dictionary = core.service_staffing_state(SEED)
	var second_payload: Dictionary = core.service_staffing_state(SEED)
	var after_checksums := _checksums(core)
	readonly_ok = _check(before_checksums == after_checksums, "readonly.checksums") and readonly_ok
	readonly_ok = _check(JSON.stringify(first_payload) == JSON.stringify(second_payload), "readonly.deterministic") and readonly_ok
	var payload_ok := true
	payload_ok = _check(bool(first_payload.get("ok", false)), "payload.ok") and payload_ok
	payload_ok = _check(bool(first_payload.get("open", false)), "payload.open") and payload_ok
	payload_ok = _check(bool(first_payload.get("workers_available", false)), "payload.workers") and payload_ok
	payload_ok = _check(bool(first_payload.get("available", false)), "payload.available") and payload_ok
	payload_ok = _check(str(first_payload.get("reason", "")) == "ok", "payload.reason") and payload_ok
	payload_ok = _check(int(first_payload.get("population", 0)) == 5, "payload.population") and payload_ok
	payload_ok = _check(int(first_payload.get("city_workers", 0)) == 5, "payload.workers_count") and payload_ok
	var counts: Dictionary = first_payload.get("counts", {})
	payload_ok = _check(int(counts.get("sites", 0)) == 3, "payload.sites") and payload_ok
	payload_ok = _check(int(counts.get("operational", 0)) == 3, "payload.operational") and payload_ok
	payload_ok = _check(int(counts.get("required_staff", 0)) == 9, "payload.required") and payload_ok
	payload_ok = _check(int(counts.get("assigned_staff", 0)) == 5, "payload.assigned") and payload_ok
	payload_ok = _check(int(counts.get("staffed_kinds", 0)) == 1, "payload.staffed_kinds") and payload_ok
	payload_ok = _check(int(counts.get("short_kinds", 0)) == 1, "payload.short_kinds") and payload_ok
	payload_ok = _check(int(counts.get("empty_kinds", 0)) == 1, "payload.empty_kinds") and payload_ok
	var payload_kinds: Array = first_payload.get("kinds", [])
	payload_ok = _check(payload_kinds.size() == 4, "payload.kind_rows") and payload_ok
	if payload_kinds.size() == 4:
		var school_row: Dictionary = payload_kinds[0]
		var clinic_row: Dictionary = payload_kinds[1]
		var fire_row: Dictionary = payload_kinds[2]
		var police_row: Dictionary = payload_kinds[3]
		staffed_ok = _check(
			str(school_row.get("kind", "")) == "school"
				and str(school_row.get("status", "")) == "staffed"
				and int(school_row.get("assigned_staff", 0)) == 4
				and int(school_row.get("required_staff", 0)) == 2
				and absf(float(school_row.get("ratio", 0.0)) - 1.0) < 0.001
				and float(school_row.get("supply", 0.0)) > 0.99,
			"payload.school_staffed"
		) and staffed_ok
		short_ok = _check(
			str(clinic_row.get("kind", "")) == "clinic"
				and str(clinic_row.get("status", "")) == "short"
				and int(clinic_row.get("assigned_staff", 0)) == 1
				and int(clinic_row.get("required_staff", 0)) == 3
				and absf(float(clinic_row.get("ratio", 0.0)) - 1.0 / 3.0) < 0.001,
			"payload.clinic_short"
		) and short_ok
		empty_ok = _check(
			str(fire_row.get("kind", "")) == "fire"
				and str(fire_row.get("status", "")) == "empty"
				and int(fire_row.get("assigned_staff", -1)) == 0
				and int(fire_row.get("required_staff", 0)) == 4
				and str(fire_row.get("reason", "")) == "no_workers",
			"payload.fire_empty"
		) and empty_ok
		empty_ok = _check(
			str(police_row.get("kind", "")) == "police"
				and int(police_row.get("sites", -1)) == 0
				and str(police_row.get("status", "")) == "empty"
				and str(police_row.get("reason", "")) == "no_sites",
			"payload.police_no_sites"
		) and empty_ok
	var payload_sites: Array = first_payload.get("sites", [])
	payload_ok = _check(payload_sites.size() == 3, "payload.site_rows") and payload_ok
	if payload_sites.size() == 3:
		payload_ok = _check(
			str(payload_sites[0].get("kind", "")) == "school"
				and int(payload_sites[0].get("placement_id", -1)) == work_a
				and str(payload_sites[0].get("status", "")) == "staffed",
			"payload.site_order_school"
		) and payload_ok
		payload_ok = _check(
			str(payload_sites[1].get("kind", "")) == "clinic"
				and int(payload_sites[1].get("placement_id", -1)) == work_b
				and str(payload_sites[1].get("status", "")) == "short",
			"payload.site_order_clinic"
		) and payload_ok
		payload_ok = _check(
			str(payload_sites[2].get("kind", "")) == "fire"
				and int(payload_sites[2].get("placement_id", -1)) == work_c
				and str(payload_sites[2].get("status", "")) == "empty",
			"payload.site_order_fire"
		) and payload_ok

	# Dashboard section shows the same live statuses and labels.
	_world._update_dashboard()
	if _world.service_staffing_panel != null:
		var live_panel = _world.service_staffing_panel
		payload_ok = _check(live_panel.row_text("school").contains("Staffed"), "world.panel_school") and payload_ok
		payload_ok = _check(live_panel.row_text("clinic").contains("Short"), "world.panel_clinic") and payload_ok
		payload_ok = _check(live_panel.row_text("fire").contains("Empty"), "world.panel_fire") and payload_ok
		payload_ok = _check(live_panel.row_detail_text("clinic").contains("Clinic #%d" % work_b), "world.panel_site") and payload_ok
	else:
		payload_ok = _check(false, "world.panel_missing") and payload_ok
	_check(payload_ok, "marker.payload")
	_check(staffed_ok and short_ok and empty_ok, "marker.statuses")

	# 5. Warning toast/history, pref off, Reduced motion text, dedupe across
	# refreshes and the load history reset. No duplicate announcer: the world
	# uses the existing campaign toast and history sink once.
	_world.reset_notification_history()
	_world._service_staffing_warning_key = ""
	_world.campaign_toast.visible = false
	MenuSettings.apply_notification_pref("citizens", "banner_history")
	_world._refresh_service_staffing_state()
	var entries: Array = _world.toast_center.entries()
	warn_ok = _check(entries.size() == 1, "warn.history_once") and warn_ok
	if entries.size() == 1:
		warn_ok = _check(str(entries[0].get("severity", "")) == "warning", "warn.severity") and warn_ok
		var text := str(entries[0].get("text", ""))
		warn_ok = _check(text.contains("Service staffing shortage"), "warn.text") and warn_ok
		warn_ok = _check(text.contains("Clinic") and text.contains("Fire station"), "warn.kinds") and warn_ok
		warn_ok = _check(not text.contains("!base.ui."), "warn.no_missing") and warn_ok
	for _repeat in 4:
		_world._refresh_service_staffing_state()
	dedupe_ok = _check(_world.toast_center.entries().size() == 1, "dedupe.refreshes") and dedupe_ok
	var first_entry: Dictionary = _world.toast_center.entries()[0]
	dedupe_ok = _check(int(first_entry.get("count", 0)) == 1, "dedupe.count") and dedupe_ok
	_world.reset_notification_history()
	_world._refresh_service_staffing_state()
	dedupe_ok = _check(
		_world.toast_center.entries().is_empty(),
		"dedupe.after_reset"
	) and dedupe_ok
	# Reduced motion does not gate text notifications; the panel reveal snaps.
	_world.reset_notification_history()
	_world._service_staffing_warning_key = ""
	MenuSettings.apply_reduced_motion(true)
	_world._refresh_service_staffing_state()
	warn_ok = _check(_world.toast_center.entries().size() == 1, "warn.reduced_still_announces") and warn_ok
	if _world.service_staffing_panel != null:
		_world.service_staffing_panel.reveal()
		warn_ok = _check(_world.service_staffing_panel.last_reveal_instant(), "warn.reduced_instant") and warn_ok
	MenuSettings.apply_reduced_motion(false)
	# Notification preference Off silences both banner and history row.
	MenuSettings.apply_notification_pref("citizens", "off")
	_world.reset_notification_history()
	_world._service_staffing_warning_key = ""
	_world.campaign_toast.visible = false
	_world._refresh_service_staffing_state()
	warn_ok = _check(_world.toast_center.entries().is_empty(), "warn.pref_off_history") and warn_ok
	warn_ok = _check(not _world.campaign_toast.visible, "warn.pref_off_banner") and warn_ok
	MenuSettings.apply_notification_pref("citizens", "banner_history")

	# 6. Save/load: staffing state persists, no new service_staffing save key,
	# save bytes unchanged by staffing queries, and load history reset dedupes.
	var base := OS.get_user_data_dir().path_join("world_service_staffing_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var save_path := base.path_join("world.json")
	var save_before: Dictionary = core.world_save(save_path)
	readonly_ok = _check(bool(save_before.get("ok", false)), "readonly.save") and readonly_ok
	var bytes_before := FileAccess.get_file_as_string(save_path)
	readonly_ok = _check(not bytes_before.contains("\"service_staffing\""), "readonly.no_save_field") and readonly_ok
	_world._update_dashboard()
	core.service_staffing_state(SEED)
	var save_after: Dictionary = core.world_save(save_path)
	readonly_ok = _check(bool(save_after.get("ok", false)), "readonly.save_after") and readonly_ok
	var bytes_after := FileAccess.get_file_as_string(save_path)
	readonly_ok = _check(bytes_before == bytes_after, "readonly.save_bytes") and readonly_ok
	readonly_ok = _check(_checksums(core) == before_checksums, "readonly.final_checksums") and readonly_ok
	var loaded_core = TownsmithCore.new()
	var loaded: Dictionary = loaded_core.world_load(save_path, SEED)
	readonly_ok = _check(bool(loaded.get("ok", false)), "readonly.load") and readonly_ok
	var loaded_payload: Dictionary = loaded_core.service_staffing_state(SEED)
	readonly_ok = _check(bool(loaded_payload.get("available", false)), "readonly.load_available") and readonly_ok
	var loaded_counts: Dictionary = loaded_payload.get("counts", {})
	readonly_ok = _check(
		int(loaded_counts.get("operational", 0)) == 3
			and int(loaded_counts.get("short_kinds", 0)) == 1
			and int(loaded_counts.get("empty_kinds", 0)) == 1,
		"readonly.load_statuses"
	) and readonly_ok
	_remove_tree(base)

	# 7. Focus chain, photo hiding, and safe read-only dispatch.
	pad_ok = _check(_world._toggle_dashboard(), "world.dashboard_open") and pad_ok
	pad_ok = _check(_world.dashboard_panel.visible, "world.dashboard_visible") and pad_ok
	var live_panel = _world.service_staffing_panel
	pad_ok = _check(live_panel != null and live_panel.is_visible_in_tree(), "world.panel_visible") and pad_ok
	pad_ok = _check(_world.demand_panel.focused_index() == 0, "world.initial_focus") and pad_ok
	pad_ok = _check(live_panel.focus_first(), "world.panel_focus") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_down"), "world.pad_down") and pad_ok
	pad_ok = _check(live_panel.focused_index() == 1, "world.pad_index") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_up"), "world.pad_up") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("ui_up"), "world.pad_cross_section") and pad_ok
	pad_ok = _check(not live_panel.has_row_focus(), "world.pad_left_section") and pad_ok
	pad_ok = _check(live_panel.focus_first(), "world.panel_refocus") and pad_ok
	pad_ok = _check(_world._toggle_photo_mode(), "world.photo_enter") and pad_ok
	pad_ok = _check(not _world.dashboard_panel.is_visible_in_tree(), "world.photo_hides_dashboard") and pad_ok
	pad_ok = _check(not live_panel.is_visible_in_tree(), "world.photo_hides_panel") and pad_ok
	pad_ok = _check(_world._toggle_photo_mode(), "world.photo_exit") and pad_ok
	pad_ok = _check(live_panel.is_visible_in_tree(), "world.photo_restores") and pad_ok
	pad_ok = _check(live_panel.focus_first(), "world.panel_refocus_after_photo") and pad_ok
	_world._dispatch_gamepad("ui_cancel")
	pad_ok = _check(not _world.dashboard_visible, "world.pad_closes_dashboard") and pad_ok

	_report(staffed_ok, short_ok, empty_ok, missing_ok, warn_ok, dedupe_ok, readonly_ok, pad_ok, i18n_ok)


func _synthetic_payload(available: bool, reason: String) -> Dictionary:
	var kinds: Array = []
	var sites: Array = []
	var statuses := ["staffed", "short", "empty", "unavailable"]
	var names := ["school", "clinic", "fire", "police"]
	var sites_counts := [1, 1, 1, 1]
	var operational := [1, 1, 1, 0]
	var incomplete := [0, 0, 0, 1]
	var required := [2, 3, 4, 0]
	var assigned := [2, 1, 0, 0]
	var ratios := [1.0, 1.0 / 3.0, 0.0, 0.0]
	var supplies := [1.0, 0.5, 0.0, 0.0]
	var uncovered := [1, 2, 3, 0]
	for index in 4:
		var status: String = "unavailable" if not available else ("incomplete" if index == 3 else str(statuses[index]))
		kinds.append({
			"kind": names[index],
			"available": available,
			"sites": sites_counts[index],
			"operational": operational[index],
			"incomplete": incomplete[index],
			"required_staff": required[index],
			"assigned_staff": assigned[index],
			"ratio": ratios[index],
			"status": status,
			"reason": reason if not available else ("site_building" if index == 3 else ""),
			"supply": supplies[index],
			"coverage": supplies[index],
			"demand": 4.0,
			"capacity": 200.0,
			"covered_buildings": 1,
			"uncovered_buildings": uncovered[index],
		})
	var site_ids := [10, 20, 30, 40]
	var tiers := ["basic", "basic", "basic", "basic"]
	for index in 4:
		if index == 3:
			sites.append({
				"placement_id": site_ids[index],
				"kind": names[index],
				"tier": tiers[index],
				"operational": false,
				"required_staff": 4,
				"assigned_staff": 0,
				"ratio": 0.0,
				"status": statuses[3] if not available else "incomplete",
				"reason": reason if not available else "site_building",
				"build_days_remaining": 1.5,
			})
		else:
			sites.append({
				"placement_id": site_ids[index],
				"kind": names[index],
				"tier": tiers[index],
				"operational": true,
				"required_staff": required[index],
				"assigned_staff": assigned[index],
				"ratio": ratios[index],
				"status": statuses[index] if available else "unavailable",
				"reason": reason if not available else ("understaffed" if statuses[index] == "short" else ("no_workers" if statuses[index] == "empty" else "")),
				"build_days_remaining": 0.0,
			})
	return {
		"ok": true,
		"seed": SEED,
		"open": available or reason != "no_service_store",
		"workers_available": available or reason != "no_workers_state",
		"available": available,
		"reason": reason,
		"population": 5,
		"city_workers": 5,
		"counts": {
			"sites": 4 if available else 0,
			"operational": 3 if available else 0,
			"incomplete": 1 if available else 0,
			"required_staff": 9 if available else 0,
			"assigned_staff": 3 if available else 0,
			"staffed_kinds": 1 if available else 0,
			"short_kinds": 1 if available else 0,
			"empty_kinds": 1 if available else 0,
			"uncovered_buildings": 6 if available else 0,
			"shortage_kinds": ["clinic", "fire"] if available else [],
		},
		"kinds": kinds,
		"sites": sites,
		"checksum": "0000000000000000",
	}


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


func _complete_without_population(core, ids: Array) -> bool:
	for _call in 40:
		if _all_complete(core, ids):
			return true
		core.construction_set_trades(SEED)
		core.construction_tick(100000.0)
	return _all_complete(core, ids)


func _all_complete(core, ids: Array) -> bool:
	var state: Dictionary = core.construction_sites()
	var seen := 0
	for site in state.get("sites", []):
		if ids.has(int(site.get("id", -1))):
			seen += 1
			if not bool(site.get("complete", false)):
				return false
	return seen == ids.size()


func _checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.road_checksum()),
		str(core.construction_sites().get("checksum", "")),
		str(core.population_checksum()),
		str(core.services_checksum()),
		str(core.economy_checksum()),
	]


func _pseudo(text: String) -> String:
	var body := ""
	var index := 0
	while index < text.length():
		var character := text.substr(index, 1)
		if character == "{":
			var close := text.find("}", index)
			if close >= 0:
				body += text.substr(index, close - index + 1)
				index = close + 1
				continue
		body += str(PSEUDO_ACCENTS.get(character, character))
		index += 1
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var padding := target - body.length() - 2
	if padding > 0:
		body += "·".repeat(padding)
	return "«" + body + "»"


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
	staffed: bool,
	short: bool,
	empty: bool,
	missing: bool,
	warn: bool,
	dedupe: bool,
	readonly: bool,
	pad: bool,
	locale: bool
) -> void:
	var flags := {
		"staffed": 1 if staffed else 0,
		"short": 1 if short else 0,
		"empty": 1 if empty else 0,
		"missing": 1 if missing else 0,
		"warn": 1 if warn else 0,
		"dedupe": 1 if dedupe else 0,
		"readonly": 1 if readonly else 0,
		"pad": 1 if pad else 0,
		"i18n": 1 if locale else 0,
	}
	if _failures.is_empty():
		print(
			"SERVICE_STAFFING status=ok checks=%d staffed=%d short=%d empty=%d missing=%d warn=%d dedupe=%d readonly=%d pad=%d i18n=%d"
			% [
				_checks,
				flags["staffed"], flags["short"], flags["empty"], flags["missing"],
				flags["warn"], flags["dedupe"], flags["readonly"], flags["pad"], flags["i18n"],
			]
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("SERVICE_STAFFING_FAIL %s" % failure)
		print("SERVICE_STAFFING status=error checks=%d failed=%s" % [_checks, ",".join(_failures)])
		get_tree().quit(1)
