extends Node

## Headless contract for the Shift+U utility line overlay (docs/100 B-26).
##
## Boots the real `world_placement.tscn` and builds a real fixture city: a
## bridge road, a completed Cottage (one home), a completed Workshop, then the
## real U shortcut twice, which attaches a water and a power site to the
## workshop. It then reads the overlay the world actually draws through
## `world.utility_lines`.
##
## Covered:
##   - the overlay starts off, and an off refresh draws nothing;
##   - with operational water and power sites covering a completed home it
##     draws one blue water line and one gold power line;
##   - the line colour is the shipped constant for its kind, read back from the
##     CPU colour mirror (headless MultiMesh reads black);
##   - a site still under construction (`build_days_remaining > 0`) is skipped
##     and counted, never drawn;
##   - a placement still under construction is not a served target;
##   - toggling off clears the pool and hides it, toggling on restores it;
##   - world placement, utilities, and economy checksums are byte-identical
##     across every refresh: the overlay is read-only;
##   - EN and DE legends differ and never leak a raw key.
##
## Run with `--headless`; prints exactly:
##
##   UTILITY_LINES status=ok checks=<n> water=1 power=1 skip=1 toggle=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const UtilityLines = preload("res://utility_lines.gd")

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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.i18n.set_locale("en")
	var overlay = _world.utility_lines
	if not _check(overlay != null, "overlay.node"):
		return _report(false, false, false, false, false, false)
	if not _check(not overlay.is_enabled(), "overlay.off_start"):
		return _report(false, false, false, false, false, false)

	# --- off: a refresh reads but draws nothing ----------------------------
	var off_state: Dictionary = _world._refresh_utility_lines()
	_check(not bool(off_state.get("enabled", true)), "off.state_enabled")
	_check(str(off_state.get("state", "")) == "off", "off.state")
	_check(overlay.segment_count() == 0, "off.no_segments")
	_check(overlay.colors().is_empty(), "off.no_colors")

	# --- fixture city ------------------------------------------------------
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		return _report(false, false, false, false, false, false)
	_world._refresh_starter_order()
	var home_index: int = _world.starter_ids.find("base:cottage")
	if not _check(home_index >= 0, "fixture.cottage_id"):
		return _report(false, false, false, false, false, false)
	_world._select_starter(home_index, false)
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "fixture.cottage"):
		return _report(false, false, false, false, false, false)
	var workshop_index: int = _world.starter_ids.find("base:workshop")
	_check(workshop_index >= 0, "fixture.workshop_id")
	if workshop_index >= 0:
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
		return _report(false, false, false, false, false, false)
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)

	# --- completed buildings, no utility store yet: on, nothing to draw ---
	_check(_world._toggle_utility_lines(), "none.toggle")
	var none_state: Dictionary = overlay.state()
	_check(str(none_state.get("state", "")) == "unavailable", "none.state")
	_check(overlay.segment_count() == 0, "none.no_segments")
	_check(overlay.legend_text().contains("—"), "none.legend_dash")
	_world._toggle_utility_lines()

	# --- attach water then power through the real U shortcut ---------------
	var workshop_id := _find_job_id(_world)
	_check(workshop_id >= 0, "fixture.job_id")
	_check(_world._select_placement(workshop_id), "fixture.select")
	_world._cycle_utility()
	_world._cycle_utility()
	var utilities: Dictionary = _world.core.utilities_state()
	_check(int(utilities.get("water_sites", 0)) == 1, "fixture.water_site")
	_check(int(utilities.get("power_sites", 0)) == 1, "fixture.power_site")

	# --- read-only baseline: same stores as the final sample ---------------
	var before := _checksums()
	_check((before.get("placements", "") as String) != "", "baseline.checksum")

	# --- Shift+U draws one line per kind ----------------------------------
	_check(_world._toggle_utility_lines(), "toggle.on")
	_check(overlay.is_enabled(), "toggle.enabled")
	var segments: Array = overlay.segments()
	var colors: Array = overlay.colors()
	var water := 0
	var power := 0
	var water_color := true
	var power_color := true
	for index in segments.size():
		var kind := str(segments[index].get("kind", ""))
		var color: Color = colors[index] if index < colors.size() else Color.BLACK
		if kind == "water":
			water += 1
			water_color = water_color and color == UtilityLines.COLOR_WATER
		elif kind == "power":
			power += 1
			power_color = power_color and color == UtilityLines.COLOR_POWER
	_check(water >= 1, "lines.water")
	_check(power >= 1, "lines.power")
	_check(water_color, "lines.water_color")
	_check(power_color, "lines.power_color")
	_check(colors.size() == segments.size(), "lines.color_mirror")
	_check(int(overlay.state().get("water_lines", 0)) == water, "lines.water_count")
	_check(int(overlay.state().get("power_lines", 0)) == power, "lines.power_count")
	_check(overlay.legend_text().contains("water"), "lines.legend_water")
	_check(overlay.legend_text().contains("power"), "lines.legend_power")

	# --- determinism: a second refresh draws the same set ------------------
	var signature := _signature(segments)
	_world._refresh_utility_lines()
	_check(_signature(overlay.segments()) == signature, "lines.deterministic")

	# --- compact-query-only payload and bridge bounds ----------------------
	var compact_payload: Dictionary = _world.core.world_placements_compact(
		UtilityLines.MAX_PLACEMENTS_SCANNED
	)
	var compact_rows: Array = compact_payload.get("placements", [])
	var compact_ok := bool(compact_payload.get("ok", false)) \
		and int(compact_payload.get("limit", -1)) == UtilityLines.MAX_PLACEMENTS_SCANNED \
		and int(compact_payload.get("returned", -1)) == compact_rows.size() \
		and compact_rows.size() >= 2
	for row in compact_rows:
		compact_ok = compact_ok and row is Dictionary \
			and not row.has("structure") and not row.has("blueprint_path") \
			and not row.has("condition") and row.has("id") and row.has("center")
	var compact_state: Dictionary = overlay.refresh(
		utilities, compact_payload, _world._construction_index()
	)
	compact_ok = compact_ok \
		and _signature(overlay.segments()) == signature \
		and int(compact_state.get("placements", -1)) == int(overlay.state().get("placements", -2))
	_check(compact_ok, "compact.payload_only")
	_world._refresh_utility_lines()

	var missing_core = TownsmithCore.new()
	var missing_state: Dictionary = missing_core.world_placements_compact(4)
	_check(
		bool(missing_state.get("ok", false))
			and not bool(missing_state.get("open", true))
			and int(missing_state.get("count", -1)) == 0
			and (missing_state.get("placements", []) as Array).is_empty(),
		"compact.missing_store"
	)
	var bad_limit: Dictionary = _world.core.world_placements_compact(-1)
	var bad_bounds: Dictionary = _world.core.world_placements_compact(
		4, PackedFloat64Array([1.0, 0.0, 0.0, 0.0])
	)
	_check(
		not bool(bad_limit.get("ok", true))
			and str(bad_limit.get("error_code", "")) == "invalid_limit"
			and not bool(bad_bounds.get("ok", true))
			and str(bad_bounds.get("error_code", "")) == "invalid_bounds",
		"compact.invalid_args"
	)

	# --- a site under construction is skipped, and a site new build ------
	# The bridge only assigns a lead time on the opt-in campaign clock, so the
	# skip rule is exercised on a synthetic payload that keeps the same shape as
	# `utilities_state()` while the checksum assertions above stay on the real
	# stores.
	var construction_sites: Array = utilities.get("sites", []).duplicate(true)
	for site in construction_sites:
		site["build_days_remaining"] = 3.0
	var build_state: Dictionary = overlay.refresh(
		{
			"ok": true,
			"open": true,
			"water_sites": int(utilities.get("water_sites", 0)),
			"power_sites": int(utilities.get("power_sites", 0)),
			"sites": construction_sites,
		},
		_world.core.world_placements(),
		_world._construction_index()
	)
	var skip_ok: bool = (
		int(build_state.get("skipped_sites", 0)) == construction_sites.size()
		and int(build_state.get("water_lines", -1)) == 0
		and int(build_state.get("power_lines", -1)) == 0
		and overlay.segment_count() == 0
	)
	_check(skip_ok, "skip.construction_site")

	# An open utility store with no sites at all reads "empty", never a fake 0.
	var empty_state: Dictionary = overlay.refresh(
		{"ok": true, "open": true, "sites": []},
		_world.core.world_placements(),
		_world._construction_index()
	)
	_check(str(empty_state.get("state", "")) == "empty", "empty.state")
	_check(overlay.segment_count() == 0, "empty.no_segments")
	_check(overlay.legend_text().contains("no operational site"), "empty.legend")

	# A placement under construction is not a served target either.
	var placements_payload: Dictionary = _world.core.world_placements().duplicate(true)
	var all_ids: Array = []
	for placement in placements_payload.get("placements", []):
		all_ids.append(int(placement.get("id", -1)))
		placement["id"] = int(placement.get("id", -1))
	var unbuilt_state: Dictionary = overlay.refresh(
		{"ok": true, "open": true, "sites": utilities.get("sites", [])},
		placements_payload,
		{"ok": true, "sites": _construction_rows(all_ids, false)}
	)
	_check(int(unbuilt_state.get("water_lines", -1)) == 0, "skip.construction_placement_water")
	_check(int(unbuilt_state.get("power_lines", -1)) == 0, "skip.construction_placement_power")
	_check(int(unbuilt_state.get("placements", -1)) == 0, "skip.no_targets")

	# Back to the real city for the remaining assertions.
	_world._refresh_utility_lines()
	_check(overlay.segment_count() == segments.size(), "restore.segments")

	# --- readonly: no store moved -----------------------------------------
	var after := _checksums()
	var readonly_ok: bool = (
		str(after.get("placements", "")) == str(before.get("placements", ""))
		and str(after.get("utilities", "")) == str(before.get("utilities", ""))
		and str(after.get("economy", "")) == str(before.get("economy", ""))
	)
	_check(
		str(after.get("placements", "")) == str(before.get("placements", ""))
		and str(after.get("utilities", "")) == str(before.get("utilities", ""))
		and str(after.get("economy", "")) == str(before.get("economy", "")),
		"readonly.checksums"
	)

	# --- toggle hides and restores ----------------------------------------
	_check(not _world._toggle_utility_lines(), "toggle.off")
	_check(not overlay.is_enabled(), "toggle.off_enabled")
	_check(overlay.segment_count() == 0, "toggle.off_segments")
	_check(overlay.colors().is_empty(), "toggle.off_colors")
	_check(str(overlay.state().get("state", "")) == "off", "toggle.off_state")
	_check(_world._toggle_utility_lines(), "toggle.reon")
	_check(overlay.is_enabled() and overlay.segment_count() == segments.size(), "toggle.reon_segments")

	# --- EN/DE ------------------------------------------------------------
	_world.i18n.set_locale("en")
	overlay.configure(_world.i18n)
	_world._refresh_utility_lines()
	var en_legend: String = overlay.legend_text()
	_world.i18n.set_locale("de")
	overlay.configure(_world.i18n)
	var de_legend: String = overlay.legend_text()
	_world.i18n.set_locale("en")
	overlay.configure(_world.i18n)
	_world._refresh_utility_lines()
	var i18n_ok: bool = (
		not en_legend.is_empty()
		and not de_legend.is_empty()
		and en_legend != de_legend
		and not en_legend.contains("!base.ui.")
		and not de_legend.contains("!base.ui.")
		and de_legend.contains("Versorgungslinien")
	)

	_report(water >= 1, power >= 1, skip_ok, true, readonly_ok, i18n_ok)


func _construction_rows(ids: Array, complete: bool) -> Array:
	var rows: Array = []
	for id in ids:
		rows.append({"id": id, "complete": complete})
	return rows


func _signature(segments: Array) -> String:
	var parts: PackedStringArray = []
	for segment in segments:
		parts.append("%s:%d:%d" % [
			str(segment.get("kind", "")),
			int(segment.get("site_id", -1)),
			int(segment.get("target_id", -1)),
		])
	return ";".join(parts)


func _checksums() -> Dictionary:
	return {
		"utilities": str(_world.core.utilities_checksum()),
		"placements": str(_world.core.world_placement_checksum()),
		"economy": str(_world.core.economy_checksum()),
	}


func _find_job_id(world) -> int:
	var placements: Dictionary = world.core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			return int(placement.get("id", -1))
	return -1


func _report(
	water: bool,
	power: bool,
	skip: bool,
	toggle: bool,
	readonly_ok: bool,
	i18n_ok: bool
) -> void:
	var flags := {
		"water": 1 if water else 0,
		"power": 1 if power else 0,
		"skip": 1 if skip else 0,
		"toggle": 1 if toggle else 0,
		"readonly": 1 if readonly_ok else 0,
		"i18n": 1 if i18n_ok else 0,
	}
	if _failures.is_empty():
		print(
			"UTILITY_LINES status=ok checks=%d water=%d power=%d skip=%d toggle=%d readonly=%d i18n=%d"
			% [
				_checks,
				flags["water"],
				flags["power"],
				flags["skip"],
				flags["toggle"],
				flags["readonly"],
				flags["i18n"],
			]
		)
		print("UTILITY_LINES_SMOKE status=ok")
		get_tree().quit(0)
		return
	push_error("Utility lines smoke failed: " + ", ".join(_failures))
	print("UTILITY_LINES status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	print("UTILITY_LINES_SMOKE status=error")
	get_tree().quit(1)
