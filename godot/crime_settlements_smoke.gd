extends Node

## Headless contract for the read-only per-settlement crime and police
## coverage breakdown and the production settlement screen rows.
##
## Boots the real `world_placement.tscn`, builds two completed home/workshop
## pairs in separate settlements plus an empty settlement, attaches one police
## station near the first pair, and ticks 30 days. It verifies the
## `crime_settlements_state(seed)` bridge rows (coverage, population served,
## crime/safety, zero/no-police fallbacks, sorting, deterministic output, seed
## errors), then opens the embedded settlement screen and checks its read-only
## list/detail rows, EN/DE parity, pad focus, live a11y text, and unchanged
## checksums/save bytes. A fresh bridge and empty screen cover the closed/empty
## state. Never mutates simulation state.
##
## Prints exactly:
##   CRIME_SETTLEMENTS status=ok checks=<n> coverage=1 crime=1 empty=1 pad=1 readonly=1 i18n=1

const SEED := 2026
const WorldScene = preload("res://world_placement.tscn")
const ScreenScene = preload("res://settlement_screen.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const CRIME_I18N_KEYS := [
	"base.ui.settlement_screen.crime.detail.police",
	"base.ui.settlement_screen.crime.detail.crime",
	"base.ui.settlement_screen.crime.police.covered",
	"base.ui.settlement_screen.crime.police.zero_population",
	"base.ui.settlement_screen.crime.police.no_coverage",
	"base.ui.settlement_screen.crime.police.services_closed",
	"base.ui.settlement_screen.crime.police.missing_row",
	"base.ui.settlement_screen.crime.police.unavailable",
	"base.ui.settlement_screen.crime.crime.tracked",
	"base.ui.settlement_screen.crime.crime.zero_population",
	"base.ui.settlement_screen.crime.crime.no_police_coverage",
	"base.ui.settlement_screen.crime.crime.services_closed",
	"base.ui.settlement_screen.crime.crime.crime_closed",
	"base.ui.settlement_screen.crime.crime.crime_pending",
	"base.ui.settlement_screen.crime.crime.missing_row",
	"base.ui.settlement_screen.crime.crime.unavailable",
	"base.ui.settlement_screen.crime.reason.connected_unavailable",
	"base.ui.settlement_screen.crime.reason.no_core",
	"base.ui.settlement_screen.crime.reason.seed_mismatch",
	"base.ui.settlement_screen.crime.row.safety",
	"base.ui.settlement_screen.crime.row.police_covered",
	"base.ui.settlement_screen.crime.row.police_none",
	"base.ui.settlement_screen.crime.row.police_zero_population",
	"base.ui.settlement_screen.crime.row.police_missing",
	"base.ui.settlement_screen.crime.row.crime_tracked",
	"base.ui.settlement_screen.crime.row.crime_missing",
]

var _checks := 0
var _failures: PackedStringArray = []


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
	var coverage_ok := true
	var crime_ok := true
	var empty_ok := true
	var pad_ok := true
	var readonly_ok := true
	var locale_ok := true

	# 1. Fresh bridge and empty settlement screen: explicit closed/empty state.
	var empty_core = TownsmithCore.new()
	var empty_bridge: Dictionary = empty_core.crime_settlements_state(SEED)
	empty_ok = _check(bool(empty_bridge.get("ok", false)), "empty.bridge_ok") and empty_ok
	empty_ok = _check(not bool(empty_bridge.get("open", true)), "empty.bridge_closed") and empty_ok
	empty_ok = _check(int(empty_bridge.get("count", -1)) == 0, "empty.bridge_count") and empty_ok
	empty_ok = _check(str(empty_bridge.get("reason", "")) == "settlement_closed", "empty.bridge_reason") and empty_ok
	empty_ok = _check((empty_bridge.get("settlements", []) as Array).is_empty(), "empty.bridge_rows") and empty_ok
	var empty_screen = ScreenScene.instantiate()
	empty_screen.configure_shared(empty_core, SEED)
	add_child(empty_screen)
	await get_tree().process_frame
	empty_screen.refresh()
	var empty_snap: Dictionary = empty_screen.crime_breakdown_snapshot()
	empty_ok = _check(bool(empty_snap.get("ok", false)), "empty.screen_ok") and empty_ok
	empty_ok = _check(int(empty_snap.get("row_count", -1)) == 0, "empty.screen_rows") and empty_ok
	empty_ok = _check(empty_screen._list.item_count == 0, "empty.screen_list") and empty_ok
	empty_ok = _check(empty_screen.detail_police_text() == "" and empty_screen.detail_crime_text() == "", "empty.screen_detail") and empty_ok
	empty_ok = _check(empty_screen._status_label.text.contains("No settlements"), "empty.screen_text") and empty_ok
	empty_ok = _check(not empty_screen._all_text().contains("!base.ui."), "empty.no_key") and empty_ok
	empty_screen.queue_free()
	await get_tree().process_frame

	# 2. Real world fixture: home+workshop in Alpha and Beta, empty Gamma, one
	# police station covering only Alpha, then 30 crime days.
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	if not _check(bool(world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road_a"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	if not _check(bool(world._add_road(480, 125, 520, 125).get("ok", false)), "fixture.road_b"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	world._refresh_starter_order()
	var home_index: int = world.starter_ids.find("base:cottage")
	var workshop_index: int = world.starter_ids.find("base:workshop")
	if not _check(home_index >= 0 and workshop_index >= 0, "fixture.starter_ids"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	if not _check(_place(world, home_index, 169.0, 125.0), "fixture.home_a"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	if not _check(_place_any(world, workshop_index, [Vector2i(181,139),Vector2i(155,125),Vector2i(183,153),Vector2i(205,139)]), "fixture.work_a"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	if not _check(_place(world, home_index, 509.0, 125.0), "fixture.home_b"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	if not _check(_place_any(world, workshop_index, [Vector2i(519,139),Vector2i(500,139),Vector2i(490,150),Vector2i(510,150)]), "fixture.work_b"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	for _step in 7:
		world._advance_construction(1000.0)
	world._refresh_first_hour_guide()
	if not _check(int(world.core.city_summary().get("population", 0)) > 1, "fixture.population"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	var job_ids: Array[int] = _job_ids(world)
	if not _check(job_ids.size() >= 2, "fixture.job_ids"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	var alpha_result: Dictionary = world.core.settlement_found(SEED, "Alpha", "player", 169, 125, 80)
	var beta_result: Dictionary = world.core.settlement_found(SEED, "Beta", "player", 509, 125, 80)
	var gamma_result: Dictionary = world.core.settlement_found(SEED, "Gamma", "player", -500, -500, 32)
	if not _check(
		bool(alpha_result.get("ok", false))
			and bool(beta_result.get("ok", false))
			and bool(gamma_result.get("ok", false)),
		"fixture.settlements"
	):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	var alpha_id := int((alpha_result.get("settlement", {}) as Dictionary).get("id", -1))
	var beta_id := int((beta_result.get("settlement", {}) as Dictionary).get("id", -1))
	var gamma_id := int((gamma_result.get("settlement", {}) as Dictionary).get("id", -1))
	if not _check(alpha_id > 0 and beta_id > alpha_id and gamma_id > beta_id, "fixture.settlement_ids"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	if not _check(bool(world.core.service_add_site(SEED, job_ids[0], "police").get("ok", false)), "fixture.police"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	for _day in 30:
		world.core.crime_tick(SEED)

	# 3. Bridge rows: deterministic order, coverage/population, crime/safety,
	# explicit zero/no-police and zero-population fallbacks, mismatch errors.
	var bridge: Dictionary = world.core.crime_settlements_state(SEED)
	var bridge_again: Dictionary = world.core.crime_settlements_state(SEED)
	coverage_ok = _check(bool(bridge.get("ok", false)), "bridge.ok") and coverage_ok
	coverage_ok = _check(bool(bridge.get("open", false)), "bridge.open") and coverage_ok
	coverage_ok = _check(bool(bridge.get("services_open", false)), "bridge.services_open") and coverage_ok
	coverage_ok = _check(bool(bridge.get("crime_open", false)), "bridge.crime_open") and coverage_ok
	coverage_ok = _check(int(bridge.get("count", -1)) == 3, "bridge.count") and coverage_ok
	coverage_ok = _check(int(bridge.get("total", -1)) == 3, "bridge.total") and coverage_ok
	coverage_ok = _check(int(bridge.get("truncated", -1)) == 0, "bridge.truncated") and coverage_ok
	coverage_ok = _check(int(bridge.get("covered", -1)) == 1, "bridge.covered") and coverage_ok
	coverage_ok = _check(str(bridge) == str(bridge_again), "bridge.deterministic") and coverage_ok
	var rows: Array = bridge.get("settlements", [])
	coverage_ok = _check(rows.size() == 3, "bridge.rows") and coverage_ok
	if rows.size() == 3:
		var alpha_row: Dictionary = rows[0]
		var beta_row: Dictionary = rows[1]
		var gamma_row: Dictionary = rows[2]
		coverage_ok = _check(
			int(alpha_row.get("id", -1)) == alpha_id and str(alpha_row.get("name", "")) == "Alpha"
				and int(beta_row.get("id", -1)) == beta_id and str(beta_row.get("name", "")) == "Beta"
				and int(gamma_row.get("id", -1)) == gamma_id and str(gamma_row.get("name", "")) == "Gamma",
			"bridge.order"
		) and coverage_ok
		coverage_ok = _check(
			int(alpha_row.get("police_coverage_percent", -1)) == 100
				and int(alpha_row.get("police_sites", -1)) == 1
				and int(alpha_row.get("consumers", -1)) >= 2
				and int(alpha_row.get("covered_consumers", -1)) == int(alpha_row.get("consumers", -2))
				and int(alpha_row.get("population", 0)) > 0
				and int(alpha_row.get("served_population", -1)) == int(alpha_row.get("population", -2))
				and bool(alpha_row.get("has_police_coverage", false))
				and bool(alpha_row.get("police_available", false)),
			"bridge.alpha_coverage"
		) and coverage_ok
		crime_ok = _check(
			bool(alpha_row.get("crime_available", false))
				and bool(alpha_row.get("crime_covered", false))
				and float(alpha_row.get("crime_rate", 0.0)) > 0.0
				and float(alpha_row.get("crime_safety", 1.0)) < 1.0
				and float(alpha_row.get("crime_tax_penalty", 1.0)) < 1.0
				and str(alpha_row.get("reason", "x")) == "",
			"bridge.alpha_crime"
		) and crime_ok
		coverage_ok = _check(
			int(beta_row.get("police_coverage_percent", -1)) == 0
				and int(beta_row.get("police_sites", -1)) == 0
				and not bool(beta_row.get("has_police_coverage", true))
				and str(beta_row.get("reason", "")) == "no_police_coverage"
				and not bool(beta_row.get("crime_available", true)),
			"bridge.beta_zero"
		) and coverage_ok
		coverage_ok = _check(
			int(gamma_row.get("population", -1)) == 0
				and int(gamma_row.get("police_coverage_percent", -1)) == 0
				and str(gamma_row.get("reason", "")) == "zero_population"
				and not bool(gamma_row.get("crime_available", true)),
			"bridge.gamma_zero_population"
		) and coverage_ok
	var mismatch: Dictionary = world.core.crime_settlements_state(SEED + 1)
	coverage_ok = _check(
		not bool(mismatch.get("ok", true))
			and str(mismatch.get("error_code", "")) == "seed_mismatch",
		"bridge.seed_mismatch"
	) and coverage_ok
	var invalid_seed: Dictionary = world.core.crime_settlements_state(-1)
	coverage_ok = _check(
		not bool(invalid_seed.get("ok", true))
			and str(invalid_seed.get("error_code", "")) == "invalid_seed",
		"bridge.invalid_seed"
	) and coverage_ok

	# 4. Read-only checksums and save bytes before opening the screen.
	var base := OS.get_user_data_dir().path_join("crime_settlements_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var save_before_path := base.path_join("before.json")
	var saved_before: Dictionary = world.core.world_save(save_before_path)
	if not _check(bool(saved_before.get("ok", false)), "readonly.save_before"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	var before_bytes := FileAccess.get_file_as_string(save_before_path)
	var before_world := str(world.core.world_placement_checksum())
	var before_settlements := str(world.core.settlement_checksum())
	var before_services := str(world.core.services_state().get("checksum", ""))
	var before_crime := str(world.core.crime_state().get("checksum", ""))

	# 5. Embedded settlement screen: one read-only list row per settlement and
	# selected detail rows.
	if not _check(bool(world._toggle_settlement_screen()), "screen.open"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	var screen = world.settlement_screen
	await get_tree().process_frame
	var snap: Dictionary = screen.crime_breakdown_snapshot()
	coverage_ok = _check(bool(snap.get("ok", false)), "screen.ok") and coverage_ok
	coverage_ok = _check(int(snap.get("row_count", -1)) == 3, "screen.row_count") and coverage_ok
	var list_rows: Array = snap.get("list_rows", [])
	coverage_ok = _check(list_rows.size() == 3, "screen.list_rows") and coverage_ok
	if list_rows.size() == 3:
		coverage_ok = _check(
			str(list_rows[0]).contains("Alpha") and str(list_rows[0]).contains("Safety: police 100% (1 sites)")
				and str(list_rows[0]).contains("crime ") and str(list_rows[0]).contains("safety "),
			"screen.row_alpha: %s" % str(list_rows[0])
		) and coverage_ok
		coverage_ok = _check(
			str(list_rows[1]).contains("Beta") and str(list_rows[1]).contains("police 0% (no coverage)")
				and str(list_rows[1]).contains("crime —"),
			"screen.row_beta: %s" % str(list_rows[1])
		) and coverage_ok
		coverage_ok = _check(
			str(list_rows[2]).contains("Gamma")
				and str(list_rows[2]).contains("police 0% (no residents or workers)")
				and str(list_rows[2]).contains("crime —"),
			"screen.row_gamma: %s" % str(list_rows[2])
		) and coverage_ok
	screen._select_page_number(1)
	coverage_ok = _check(screen.detail_police_text().contains("100%"), "screen.detail_alpha_police") and coverage_ok
	coverage_ok = _check(screen.detail_police_text().contains("served"), "screen.detail_alpha_served") and coverage_ok
	coverage_ok = _check(screen.detail_police_text().contains("buildings"), "screen.detail_alpha_buildings") and coverage_ok
	crime_ok = _check(
		screen.detail_crime_text().contains("crime") and screen.detail_crime_text().contains("safety")
			and screen.detail_crime_text().contains("tax") and screen.detail_crime_text().contains("incidents"),
		"screen.detail_alpha_crime: %s" % screen.detail_crime_text()
	) and crime_ok
	screen._select_page_number(2)
	coverage_ok = _check(
		screen.detail_police_text().contains("0%")
			and screen.detail_police_text().contains("No police coverage yet"),
		"screen.detail_beta_police"
	) and coverage_ok
	crime_ok = _check(
		screen.detail_crime_text().contains("—")
			and screen.detail_crime_text().contains("No police coverage yet"),
		"screen.detail_beta_crime"
	) and crime_ok
	screen._select_page_number(3)
	coverage_ok = _check(
		screen.detail_police_text().contains("No residents or workers"),
		"screen.detail_gamma_police"
	) and coverage_ok
	crime_ok = _check(
		screen.detail_crime_text().contains("No residents or workers"),
		"screen.detail_gamma_crime"
	) and crime_ok

	# 6. Pad traversal and a11y/live announcements preserved; Accept is read-only.
	screen._select_page_number(1)
	screen._focus_group = "rows"
	screen._clear_gamepad_modality()
	var pad: Dictionary = screen.gamepad_action("ui_down")
	pad_ok = _check(int(pad.get("selected", 0)) == beta_id, "pad.down_selects_beta") and pad_ok
	pad = screen.gamepad_action("ui_down")
	pad_ok = _check(int(pad.get("selected", 0)) == gamma_id, "pad.down_selects_gamma") and pad_ok
	pad = screen.gamepad_action("ui_up")
	pad_ok = _check(int(pad.get("selected", 0)) == beta_id, "pad.up_selects_beta") and pad_ok
	pad = screen.gamepad_action("ui_accept")
	pad_ok = _check(str(pad.get("group", "")) == "detail", "pad.accept_focus_detail") and pad_ok
	pad_ok = _check(int(pad.get("selected", 0)) == beta_id, "pad.accept_readonly_selection") and pad_ok
	screen._select_page_number(1)
	screen._refresh_accessibility()
	var a11y: Dictionary = screen.accessibility_snapshot()
	pad_ok = _check((a11y.get("counts", {}) as Dictionary).get("unlabelled", ["x"]).is_empty(), "a11y.unlabelled") and pad_ok
	pad_ok = _check(str((a11y.get("live", {}) as Dictionary).get("detail", "")) == "polite", "a11y.detail_live") and pad_ok
	pad_ok = _check(
		str((a11y.get("entries", {}) as Dictionary).get("detail", {}).get("description", "")).contains("Police coverage"),
		"a11y.detail_description"
	) and pad_ok
	pad_ok = _check(screen._a11y_no_leak(a11y), "a11y.no_leak") and pad_ok

	# 7. EN/DE parity, no raw keys, and pseudo-expanded length bound.
	var en_before_police: String = screen.detail_police_text()
	var en_before_crime: String = screen.detail_crime_text()
	screen._switch_locale("de")
	locale_ok = _check(screen._title_label.text == "Siedlungen", "locale.de_title") and locale_ok
	locale_ok = _check(screen.detail_police_text().contains("Polizeiabdeckung"), "locale.de_police") and locale_ok
	locale_ok = _check(screen.detail_crime_text().contains("Kriminalität"), "locale.de_crime") and locale_ok
	locale_ok = _check(screen.detail_police_text() != en_before_police and screen.detail_crime_text() != en_before_crime, "locale.de_differs") and locale_ok
	locale_ok = _check(not screen._all_text().contains("!base.ui."), "locale.de_no_key") and locale_ok
	screen._switch_locale("en")
	locale_ok = _check(
		screen.detail_police_text() == en_before_police and screen.detail_crime_text() == en_before_crime,
		"locale.en_restored"
	) and locale_ok
	var en = WorldI18n.new("en")
	var de = WorldI18n.new("de")
	for key in CRIME_I18N_KEYS:
		var en_text := str(en.raw(key, "en"))
		var de_text := str(de.raw(key, "de"))
		locale_ok = _check(not en_text.is_empty() and not de_text.is_empty(), "i18n.nonempty_%s" % key) and locale_ok
		var pseudo_len := maxi(en_text.length() + 2, ceili(float(en_text.length()) * 1.3))
		locale_ok = _check(pseudo_len <= 120, "i18n.pseudo_bound_%s" % key) and locale_ok
	for key in [
		"base.ui.settlement_screen.crime.detail.police",
		"base.ui.settlement_screen.crime.detail.crime",
		"base.ui.settlement_screen.crime.row.safety",
	]:
		locale_ok = _check(str(en.raw(key, "en")) != str(de.raw(key, "de")), "i18n.differs_%s" % key) and locale_ok

	# 8. Close/reopen through the host and verify nothing mutated.
	screen._refresh_accessibility()
	var closed: Dictionary = {"visible": world._toggle_settlement_screen()}
	readonly_ok = _check(not bool(closed.get("visible", true)) and not world.settlement_screen_visible, "embed.close") and readonly_ok
	if not _check(bool(world._toggle_settlement_screen()), "embed.reopen"):
		return _report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)
	await get_tree().process_frame
	var reopened: Dictionary = world.settlement_screen.crime_breakdown_snapshot()
	readonly_ok = _check(int(reopened.get("row_count", -1)) == 3, "embed.reopen_rows") and readonly_ok
	readonly_ok = _check(str(world.core.world_placement_checksum()) == before_world, "readonly.world") and readonly_ok
	readonly_ok = _check(str(world.core.settlement_checksum()) == before_settlements, "readonly.settlements") and readonly_ok
	readonly_ok = _check(str(world.core.services_state().get("checksum", "")) == before_services, "readonly.services") and readonly_ok
	readonly_ok = _check(str(world.core.crime_state().get("checksum", "")) == before_crime, "readonly.crime") and readonly_ok
	var save_after_path := base.path_join("after.json")
	var saved_after: Dictionary = world.core.world_save(save_after_path)
	readonly_ok = _check(bool(saved_after.get("ok", false)), "readonly.save_after") and readonly_ok
	readonly_ok = _check(FileAccess.get_file_as_string(save_after_path) == before_bytes, "readonly.save_bytes") and readonly_ok
	world.queue_free()
	_remove_tree(base)

	_report(coverage_ok, crime_ok, empty_ok, pad_ok, readonly_ok, locale_ok)


func _place(world, index: int, x: float, z: float) -> bool:
	world._select_starter(index, false)
	world.target_x = x
	world.target_z = z
	world.rotation_deg = 0
	world._refresh_preview(true)
	return world.preview_valid and world._place_at_target()


func _place_any(world, index: int, cells: Array) -> bool:
	for cell in cells:
		if _place(world, index, float(cell.x), float(cell.y)):
			return true
	return false


func _job_ids(world) -> Array[int]:
	var ids: Array[int] = []
	var placements: Dictionary = world.core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			ids.append(int(placement.get("id", -1)))
	return ids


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
	coverage_ok: bool,
	crime_ok: bool,
	empty_ok: bool,
	pad_ok: bool,
	readonly_ok: bool,
	locale_ok: bool
) -> void:
	if _failures.is_empty():
		print(
			"CRIME_SETTLEMENTS status=ok checks=%d coverage=%d crime=%d empty=%d pad=%d readonly=%d i18n=%d"
			% [
				_checks,
				1 if coverage_ok else 0,
				1 if crime_ok else 0,
				1 if empty_ok else 0,
				1 if pad_ok else 0,
				1 if readonly_ok else 0,
				1 if locale_ok else 0,
			]
		)
		get_tree().quit(0)
		return
	print("CRIME_SETTLEMENTS status=error checks=%d failed=%s" % [_checks, ",".join(_failures)])
	get_tree().quit(1)
