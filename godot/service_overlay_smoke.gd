extends Node

## Headless contract for the F service/utility coverage overlay (docs/100 B-18).
##
## Boots the real `world_placement.tscn` and builds a real fixture city: a
## bridge road, a completed Cottage (one home), a completed Workshop, then the
## real U/K shortcuts that attach water, power, and a school to it.
##
## Covered:
##   - a home with no coverage site reads as "no coverage", never "served";
##   - after water, power, and a school, the same home reads served;
##   - the legend names the title, the three counts, and the F/Esc hint;
##   - every legend row has a screen-reader name and a bounded description;
##   - EN and DE render different, non-empty legend text;
##   - F toggles on, Esc/B close it, and the world keeps the same visibility
##     flag the overlay reports;
##   - services, utilities, world placements, and the economy checksums are
##     byte-identical across open, refresh, and close: the overlay is read-only.
##
## Run with `--headless`; prints exactly:
##
##   SERVICE_OVERLAY status=ok checks=<n> sites=<n> served=<n> unserved=<n> none=<n> legend=1 a11y=1 locale=1 dismiss=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const ServiceOverlayScript = preload("res://service_overlay.gd")

class CompactOnlyCore:
	var compact_calls := 0
	var full_calls := 0
	var last_limit := -1

	func utilities_state() -> Dictionary:
		return {"ok": true, "open": true, "sites": []}

	func services_state() -> Dictionary:
		return {
			"ok": true, "open": true, "sites": [],
			"fire_sites": 0, "fire_coverage": 0.0,
		}

	func world_placements() -> Dictionary:
		full_calls += 1
		return {"ok": false, "open": false, "error_code": "full_query_forbidden"}

	func world_placements_compact(limit: int) -> Dictionary:
		compact_calls += 1
		last_limit = limit
		return {
			"ok": true, "open": true, "count": 2, "total": 2,
			"matched": 2, "returned": 2, "truncated": false,
			"culled": 0, "limit": limit,
			"placements": [
				{
					"id": 7,
					"center": PackedFloat32Array([20.0, 40.0, 20.0]),
					"rotation_deg": 0,
					"footprint": PackedFloat32Array([4.0, 4.0]),
					"bounds": PackedFloat32Array([4.0, 6.0, 4.0]),
					"resident_capacity": 2,
					"job_slots": 0,
					"blueprint_id": "base:cottage",
					"name": "Compact Cottage",
				},
				{
					"id": 8,
					"center": PackedFloat32Array([24.0, 40.0, 24.0]),
					"rotation_deg": 0,
					"footprint": PackedFloat32Array([4.0, 4.0]),
					"bounds": PackedFloat32Array([4.0, 6.0, 4.0]),
					"resident_capacity": 0,
					"job_slots": 0,
					"blueprint_id": "base:park",
					"name": "Compact Town Park",
				},
			],
		}

	func world_height_at(_seed: int, _x: float, _z: float) -> float:
		return 40.0

	func tourism_state() -> Dictionary:
		return {
			"ok": true, "open": true, "visitors": 4.0,
			"overnight": 0.0, "capacity": 0,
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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.i18n.set_locale("en")
	var overlay = _world.service_coverage_overlay
	if not _check(overlay != null, "overlay.node"):
		return _report(0, 0, 0, 0)
	if not _check(not _world.service_coverage_visible, "overlay.off_start"):
		return _report(0, 0, 0, 0)

	# --- fixture city ------------------------------------------------------
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		return _report(0, 0, 0, 0)
	_world._refresh_starter_order()
	var home_index: int = _world.starter_ids.find("base:cottage")
	if not _check(home_index >= 0, "fixture.cottage_id"):
		return _report(0, 0, 0, 0)
	_world._select_starter(home_index, false)
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "fixture.cottage"):
		return _report(0, 0, 0, 0)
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
		return _report(0, 0, 0, 0)
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)

	# --- no coverage yet: the home is uncovered, never served -------------
	var counts: Dictionary = overlay.refresh(
		_world.core, _world.SEED, _world._construction_index()
	)
	_check(overlay.home_count() >= 1, "empty.home_count")
	_check(int(counts.get("sites", -1)) == 0, "empty.sites")
	_check(int(counts.get("served", -1)) == 0, "empty.served")
	_check(int(counts.get("none", 0)) >= 1, "empty.none")
	_check(overlay.legend_text().contains("No coverage"), "empty.legend")

	# --- attach water, power, and a school through the real shortcuts ------
	var workshop_id := _find_job_id(_world)
	_check(workshop_id >= 0, "fixture.job_id")
	_check(_world._select_placement(workshop_id), "fixture.select")
	_world._cycle_utility()
	_world._cycle_utility()
	_world._cycle_service()

	# --- read-only baselines: same city state as the close sample ---------
	var before := _checksums()
	_check((before.get("placements", "") as String) != "", "baseline.checksum")

	# --- F opens the layer -------------------------------------------------
	_check(_world._toggle_service_coverage(), "toggle.open")
	_check(_world.service_coverage_visible and overlay.overlay_visible(), "toggle.visible")
	counts = overlay.counts()
	var sites := int(counts.get("sites", 0))
	var served := int(counts.get("served", 0))
	var unserved := int(counts.get("unserved", 0))
	var none := int(counts.get("none", 0))
	_check(sites >= 3, "sites.water_power_school")
	_check(served >= 1, "served.home")
	_check(served + unserved + none == overlay.home_count(), "counts.sum")
	_check(int(overlay.home_count()) == 1, "counts.one_home")

	# --- legend, a11y, locale ---------------------------------------------
	var legend: String = overlay.legend_text()
	for needle in ["Service coverage", "Coverage sites:", "Served:", "Unserved:", "Shift+F or Esc"]:
		_check(legend.contains(needle), "legend." + needle.to_lower().replace(" ", "_"))
	var a11y_ok := true
	var snapshot: Dictionary = overlay.accessibility_snapshot()
	a11y_ok = a11y_ok and not str(snapshot.get("panel", "")).is_empty()
	for row in snapshot.get("rows", []):
		if str(row.get("name", "")).is_empty():
			a11y_ok = false
		if str(row.get("description", "")).length() > 160:
			a11y_ok = false
	_check(a11y_ok, "a11y.rows")
	var en_legend: String = legend
	_world.i18n.set_locale("de")
	overlay.configure(_world.i18n)
	var de_legend: String = overlay.legend_text()
	_world.i18n.set_locale("en")
	overlay.configure(_world.i18n)
	_check(de_legend != en_legend, "locale.differs")
	_check(not de_legend.is_empty(), "locale.present")

	# --- a refresh is idempotent, and nothing wrote a store ---------------
	_world._refresh_service_coverage()
	_check(overlay.counts() == counts, "refresh.idempotent")
	var after := _checksums()
	_check(
		str(after.get("services", "")) == str(before.get("services", ""))
		and str(after.get("utilities", "")) == str(before.get("utilities", ""))
		and str(after.get("placements", "")) == str(before.get("placements", ""))
		and str(after.get("economy", "")) == str(before.get("economy", "")),
		"readonly.checksums"
	)

	# --- compact-query-only probe (fake core) -----------------------------
	var compact_probe = ServiceOverlayScript.new()
	compact_probe.name = "CompactOnlyServiceProbe"
	add_child(compact_probe)
	compact_probe.configure(_world.i18n)
	compact_probe.set_mode("service")
	compact_probe.set_overlay_visible(true)
	var fake_core = CompactOnlyCore.new()
	var fake_counts: Dictionary = compact_probe.refresh(fake_core, _world.SEED, {})
	_check(fake_core.compact_calls == 1 and fake_core.full_calls == 0, "compact.service_only_query")
	_check(fake_core.last_limit == ServiceOverlayScript.MAX_PLACEMENTS_READ, "compact.service_limit")
	_check(int(fake_counts.get("homes", -1)) == 1 and int(fake_counts.get("none", -1)) == 1, "compact.service_home")
	compact_probe.set_mode("tourism")
	var fake_tourism: Dictionary = compact_probe.refresh(fake_core, _world.SEED, {})
	_check(fake_core.compact_calls == 2 and fake_core.full_calls == 0, "compact.tourism_only_query")
	_check(int(fake_tourism.get("attractions", -1)) == 1 and int(fake_tourism.get("parks", -1)) == 1, "compact.tourism_park")
	compact_probe.queue_free()

	# Real bridge compact payload stays minimal and rejects invalid arguments.
	var real_compact: Dictionary = _world.core.world_placements_compact(
		ServiceOverlayScript.MAX_PLACEMENTS_READ
	)
	var real_rows: Array = real_compact.get("placements", [])
	var real_ok := bool(real_compact.get("ok", false)) \
		and int(real_compact.get("returned", -1)) == real_rows.size() \
		and real_rows.size() == 2
	for row in real_rows:
		real_ok = real_ok and row is Dictionary and not row.has("structure") \
			and not row.has("blueprint_path") and not row.has("condition") \
			and row.has("id") and row.has("center") and row.has("blueprint_id") \
			and row.has("name")
	_check(real_ok, "compact.real_bridge_fields")
	var bad_limit: Dictionary = _world.core.world_placements_compact(-1)
	_check(not bool(bad_limit.get("ok", true)) \
		and str(bad_limit.get("error_code", "")) == "invalid_limit", "compact.invalid_limit")
	var bad_bounds: Dictionary = _world.core.world_placements_compact(
		4, PackedFloat64Array([0.0, 0.0, 1.0])
	)
	_check(not bool(bad_bounds.get("ok", true)) \
		and str(bad_bounds.get("error_code", "")) == "invalid_bounds", "compact.invalid_bounds")

	# --- dismissal: Shift+F toggles closed, then Esc and pad B ------------
	_check(not _world._toggle_service_coverage(), "dismiss.toggle")
	_check(not overlay.overlay_visible(), "dismiss.hidden")
	_check(_world._toggle_service_coverage(), "dismiss.reopen")
	_check(_world.service_coverage_visible, "dismiss.open_state")
	_check(_world._dismiss_service_coverage(), "dismiss.esc")
	_check(not _world.service_coverage_visible and not overlay.overlay_visible(), "dismiss.esc_state")
	_check(_world._toggle_service_coverage(), "dismiss.reopen_pad")
	_check(_world.service_coverage_visible, "dismiss.open_pad_state")
	# A focused building card owns B before the overlay (the shipped pad
	# contract), so close the card and prove the overlay survived it.
	if _world.building_detail != null and _world.building_detail.is_open():
		_check(_world._close_building_detail(), "dismiss.card_closed")
		_check(_world.service_coverage_visible, "dismiss.card_keeps_overlay")
	_check(bool(_world._dispatch_gamepad("ui_cancel")), "dismiss.pad")
	_check(not _world.service_coverage_visible, "dismiss.pad_state")
	_check(not overlay.overlay_visible(), "dismiss.pad_overlay")

	_report(sites, served, unserved, none)


func _checksums() -> Dictionary:
	return {
		"services": str(_world.core.services_checksum()),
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


func _report(sites: int, served: int, unserved: int, none: int) -> void:
	if _failures.is_empty():
		print(
			"SERVICE_OVERLAY status=ok checks=%d sites=%d served=%d unserved=%d none=%d legend=1 a11y=1 locale=1 dismiss=1 readonly=1"
			% [_checks, sites, served, unserved, none]
		)
		get_tree().quit(0)
		return
	push_error("Service overlay smoke failed: " + ", ".join(_failures))
	print("SERVICE_OVERLAY status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
