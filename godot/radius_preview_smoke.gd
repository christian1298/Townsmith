extends Node

## Headless contract for the placement-time coverage radius preview
## (docs/100 B-100, docs/101).
##
## Boots the real `world_placement.tscn` with a small completed fixture city
## (road, Cottage, Workshop), drives the real starter path and preview hooks,
## and checks:
##   - a blueprint with no radius effect (Workshop/Cottage) hides the preview
##     with zero visible ring/marker/hint nodes;
##   - the bridge preview returns the exact service table radius/capacity/tier
##     (School basic 180 m / 200 / 8 research at Wood) and covered completed
##     buildings using the shared covers_point arithmetic;
##   - the armed ghost draws one pooled ground disc scaled to the exact radius
##     at the ghost position, markers over covered completed buildings, and a
##     compact hint naming kind, radius, and served count;
##   - an invalid ghost keeps the exact radius but dims the ring red and names
##     the validation reason in the hint;
##   - cancel/mode exit (bulldoze), photo mode, and the modal pause hide the
##     preview; leaving restores it;
##   - EN/DE hints differ, with bounded screen-reader names and no raw keys;
##   - the preview is static (no pulse) and changes no placement, road,
##     construction, population, services, utilities, or economy checksum.
##
## Run with `--headless`; prints exactly:
##   RADIUS_PREVIEW status=ok checks=<n> ring=1 radius=1 served=1 none=1 invalid=1 cancel=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const RadiusPreviewScript = preload("res://radius_preview.gd")

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _preview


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
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.time_paused = true
	_world._autosave_allowed = false
	_world._autosave_enabled = false
	_preview = _world.radius_preview
	if not _check(_preview != null, "setup.node"):
		return _report()
	if not _check(not _preview.preview_visible(), "setup.hidden"):
		return _report()

	# --- fixture city: road + completed Cottage + completed Workshop ------
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		return _report()
	if not _check(_world._refresh_starter_order(), "fixture.starter_order"):
		return _report()
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	var workshop_index: int = _world.starter_ids.find("base:workshop")
	if not _check(cottage_index >= 0 and workshop_index >= 0, "fixture.starter_ids"):
		return _report()
	if not _place_starter(cottage_index, Vector2i(169, 125)):
		return _report()
	if not _place_starter_any(workshop_index, [Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153)]):
		return _report()
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)
	var placements: Dictionary = _world.core.world_placements()
	var placement_list: Array = placements.get("placements", [])
	if not _check(placement_list.size() == 2, "fixture.placements"):
		return _report()
	for placement in placement_list:
		var placement_id := int(placement.get("id", -1))
		var index: Dictionary = _world._construction_index()
		var site: Dictionary = index.get(placement_id, {})
		if not _check(bool(site.get("complete", false)), "fixture.complete"):
			return _report()

	# --- no-effect blueprint hides the preview with zero nodes -----------
	_check(_world._select_starter(workshop_index, false), "none.select")
	_world.target_x = 175.0
	_world.target_z = 141.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	var none_state: Dictionary = _preview.state()
	_check(not _preview.preview_visible(), "none.hidden")
	_check(str(none_state.get("reason", "")) == "none", "none.reason")
	_check(_no_preview_nodes(), "none.no_nodes")

	# --- exact bridge metadata: School at Wood is basic 180 m / 200 ------
	var origin: Vector3 = _world.ghost.position
	var bridge_school: Dictionary = _world.core.blueprint_effect_preview(
		_world.SEED, "base:school", "School", origin.x, origin.z
	)
	_check(bool(bridge_school.get("ok", false)), "bridge.ok")
	_check(bool(bridge_school.get("has_effect", false)), "bridge.has_effect")
	_check(str(bridge_school.get("effect", "")) == "service", "bridge.effect")
	_check(str(bridge_school.get("kind", "")) == "school", "bridge.kind")
	_check(str(bridge_school.get("tier", "")) == "basic", "bridge.tier")
	_check(absf(float(bridge_school.get("radius_m", 0.0)) - 180.0) < 0.001, "bridge.radius")
	_check(absf(float(bridge_school.get("capacity", 0.0)) - 200.0) < 0.001, "bridge.capacity")
	_check(int(bridge_school.get("completed_total", 0)) == 2, "bridge.completed")
	_check(int(bridge_school.get("covered_total", -1)) >= 0, "bridge.covered")

	var bridge_power: Dictionary = _world.core.blueprint_effect_preview(
		_world.SEED, "base:power_plant", "Power Plant", origin.x, origin.z
	)
	_check(str(bridge_power.get("effect", "")) == "utility", "bridge.utility_effect")
	_check(str(bridge_power.get("kind", "")) == "power", "bridge.utility_kind")
	_check(absf(float(bridge_power.get("radius_m", 0.0)) - 150.0) < 0.001, "bridge.utility_radius")
	var bridge_none: Dictionary = _world.core.blueprint_effect_preview(
		_world.SEED, "base:workshop", "Workshop", origin.x, origin.z
	)
	_check(bool(bridge_none.get("ok", false)) and not bool(bridge_none.get("has_effect", true)), "bridge.none")

	# --- armed ghost with a synthetic School blueprint id -----------------
	# The starter catalog locks School until Masonry age; this Wood fixture
	# overrides the session blueprint metadata so the real preview path runs
	# without changing any store or save state.
	var original_id := str(_world.blueprint_info.get("id", ""))
	var original_name := str(_world.blueprint_info.get("name", ""))
	_world.blueprint_info["id"] = "base:school"
	_world.blueprint_info["name"] = "School"
	var chosen := -1
	var candidates := [
		Vector2i(175, 141), Vector2i(181, 125), Vector2i(160, 141),
		Vector2i(185, 153), Vector2i(175, 109), Vector2i(160, 109),
	]
	for cell in candidates:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _preview.preview_visible() \
				and int(_preview.state().get("served", 0)) >= 2:
			chosen = candidates.find(cell)
			break
	if not _check(chosen >= 0, "armed.valid_candidate"):
		_restore_blueprint(original_id, original_name)
		return _report()

	var armed_state: Dictionary = _preview.state()
	var radius := float(armed_state.get("radius_m", 0.0))
	var served := int(armed_state.get("served", 0))
	_check(_preview.preview_visible(), "ring.visible")
	_check(absf(radius - 180.0) < 0.001, "radius.exact_180")
	_check(str(armed_state.get("kind", "")) == "school", "ring.kind")
	_check(served >= 2, "served.covered_buildings")
	_check(int(armed_state.get("completed_total", 0)) == 2, "served.completed_total")
	_check(int(armed_state.get("markers", 0)) == mini(served, RadiusPreviewScript.MAX_COVERED_MARKERS), "served.markers")
	_check(_preview.covered_marker_count() == int(armed_state.get("markers", -1)), "served.marker_count")
	_check(_ring_has_exact_radius(radius), "ring.scaled_radius")
	_check(_ring_follows_ghost(), "ring.follows_ghost")
	_check(_preview.ring_node().visible, "ring.node_visible")
	_check(_preview.ring_node().multimesh.visible_instance_count == 1, "ring.one_instance")
	_check(_preview.covered_node().visible, "markers.node_visible")
	_check(_preview.hint_panel().visible, "hint.visible")
	var hint_en: String = _preview.hint_text()
	_check(hint_en.contains("Coverage preview") and hint_en.contains("School"), "hint.en_kind")
	_check(hint_en.contains("180 m") and hint_en.contains("%d covered" % served), "hint.en_numbers")
	_check(_preview.hint_panel().accessibility_name.length() > 0, "hint.a11y_panel")
	_check(_preview.hint_panel().get_child(0).accessibility_name.length() <= 160, "hint.a11y_bounded")
	_check(_preview.pulse_seconds() == 0.0, "reduced.static")
	var valid_color: Color = _preview.ring_color()
	_check(valid_color.a > 0.0 and valid_color != RadiusPreviewScript.INVALID_COLOR, "ring.valid_color")

	# Rotation refreshes at the ghost without changing the exact radius.
	_world._rotate_placement()
	var rotated_state: Dictionary = _preview.state()
	_check(int(rotated_state.get("rotation_deg", -1)) == 90, "ring.rotation_state")
	_check(absf(float(rotated_state.get("radius_m", 0.0)) - 180.0) < 0.001, "ring.rotation_radius")
	_check(_ring_follows_ghost(), "ring.rotation_follows_ghost")
	_world.rotation_deg = 0
	_world._refresh_preview(true)

	# --- invalid ghost: keep exact radius, dim red, name the reason -------
	var bad_cell := Vector2i(roundi(_world.ghost.position.x), roundi(_world.ghost.position.z))
	# Aim at the occupied Cottage cell so validation rejects the overlap.
	var cottage_center: PackedFloat32Array = placement_list[0].get("center", PackedFloat32Array())
	if cottage_center.size() == 3:
		bad_cell = Vector2i(roundi(cottage_center[0]), roundi(cottage_center[2]))
	_world.target_x = float(bad_cell.x)
	_world.target_z = float(bad_cell.y)
	_world._refresh_preview(true)
	var invalid_state: Dictionary = _preview.state()
	_check(not _world.preview_valid, "invalid.preview_false")
	_check(_preview.preview_visible(), "invalid.still_visible")
	_check(not bool(invalid_state.get("valid", true)), "invalid.state_false")
	_check(str(invalid_state.get("reason", "")) == "invalid", "invalid.reason_state")
	_check(str(invalid_state.get("error_code", "")) != "", "invalid.error_code")
	_check(absf(float(invalid_state.get("radius_m", 0.0)) - 180.0) < 0.001, "invalid.radius_kept")
	_check(_preview.ring_color() == RadiusPreviewScript.INVALID_COLOR, "invalid.red_ring")
	_check(_preview.hint_text().contains("cannot place here"), "invalid.hint_reason")
	_check(_ring_has_exact_radius(180.0), "invalid.ring_scaled")

	# --- i18n: EN/DE differ, no raw keys, bounded a11y --------------------
	# Return to a valid cell before checking the localized valid hint.
	for cell in candidates:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world._refresh_preview(true)
		if _world.preview_valid and _preview.preview_visible():
			break
	_check(_preview.preview_visible(), "i18n.valid_restored")
	var i18n_en: String = _preview.hint_text()
	_world.i18n.set_locale("de")
	_preview.configure(_world.i18n)
	_world._refresh_radius_preview()
	var i18n_de: String = _preview.hint_text()
	_check(i18n_de != i18n_en, "i18n.differs")
	_check(i18n_de.contains("Abdeckungsvorschau") and i18n_de.contains("Schule"), "i18n.de_text")
	_check(not i18n_de.contains("!base.ui.") and not i18n_en.contains("!base.ui."), "i18n.no_raw")
	_check(_preview.hint_panel().get_child(0).accessibility_name.length() <= 160, "i18n.a11y_bounded")
	_world.i18n.set_locale("en")
	_preview.configure(_world.i18n)
	_world._refresh_radius_preview()
	_check(_preview.hint_text().contains("Coverage preview"), "i18n.back_en")

	# --- readonly baselines (warm HUD reads first) ------------------------
	_world._update_hud()
	var before := _checksums()
	_check(str(before.get("placements", "")) != "" and str(before.get("road", "")) != "", "readonly.baseline")

	# Re-read the same ghost and compare: no store or checksum moved.
	var again: Dictionary = _world._refresh_radius_preview()
	_check(bool(again.get("visible", false)), "readonly.visible")
	_check(str(_checksums().get("placements", "")) == str(before.get("placements", "")), "readonly.placements")
	_check(str(_checksums().get("services", "")) == str(before.get("services", "")), "readonly.services")
	_check(str(_checksums().get("utilities", "")) == str(before.get("utilities", "")), "readonly.utilities")

	# --- cancel / mode exit hides; leaving restores -----------------------
	_check(_world._toggle_bulldoze_mode(), "cancel.bulldoze_on")
	_world._refresh_radius_preview()
	_check(not _preview.preview_visible(), "cancel.hidden")
	_check(_no_preview_nodes(), "cancel.no_nodes")
	_check(str(_preview.state().get("reason", "")) == "inactive", "cancel.reason")
	_check(_world._toggle_bulldoze_mode(), "cancel.bulldoze_off")
	_world._refresh_preview(true)
	_check(_preview.preview_visible(), "cancel.restored")

	# --- photo mode and modal pause hide; exit restores -------------------
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not _preview.preview_visible(), "photo.hidden")
	_check(_no_preview_nodes(), "photo.no_nodes")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(_preview.preview_visible(), "photo.restored")

	_check(_world._open_pause_menu(), "pause.open")
	_check(get_tree().paused, "pause.tree")
	_check(not _preview.preview_visible(), "pause.hidden")
	_check(_no_preview_nodes(), "pause.no_nodes")
	_world.pause_menu.handle_key(KEY_ESCAPE)
	_check(not get_tree().paused, "pause.resumed")
	_world._refresh_radius_preview()
	_check(_preview.preview_visible(), "pause.restored")

	# --- final read-only check after every toggle -------------------------
	var after := _checksums()
	_check(after == before, "readonly.checksums")

	_restore_blueprint(original_id, original_name)
	_report()


func _place_starter(index: int, cell: Vector2i) -> bool:
	if not _check(_world._select_starter(index, false), "fixture.select"):
		return false
	_world.target_x = float(cell.x)
	_world.target_z = float(cell.y)
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid, "fixture.valid_%d_%d" % [cell.x, cell.y]):
		return false
	return _check(_world._place_at_target(), "fixture.place_%d_%d" % [cell.x, cell.y])


func _place_starter_any(index: int, cells: Array) -> bool:
	for cell in cells:
		if not _check(_world._select_starter(index, false), "fixture.select_any"):
			return false
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _world._place_at_target():
			return true
	return _check(false, "fixture.place_any")


func _no_preview_nodes() -> bool:
	var ring = _preview.ring_node()
	var covered = _preview.covered_node()
	return (
		not ring.visible
		and ring.multimesh.visible_instance_count == 0
		and not covered.visible
		and covered.multimesh.visible_instance_count == 0
		and not _preview.hint_panel().visible
	)


func _ring_has_exact_radius(radius: float) -> bool:
	var ring = _preview.ring_node()
	if ring == null or ring.multimesh == null or ring.multimesh.visible_instance_count != 1:
		return false
	var transform: Transform3D = _preview.ring_transform()
	return (
		absf(transform.basis.x.length() - radius) < 0.001
		and absf(transform.basis.z.length() - radius) < 0.001
	)


func _ring_follows_ghost() -> bool:
	var ring = _preview.ring_node()
	if ring == null or ring.multimesh == null or ring.multimesh.visible_instance_count != 1:
		return false
	var transform: Transform3D = _preview.ring_transform()
	var ghost_pos: Vector3 = _world.ghost.position
	return (
		absf(transform.origin.x - ghost_pos.x) < 0.001
		and absf(transform.origin.z - ghost_pos.z) < 0.001
		and absf(transform.origin.y - (ghost_pos.y + RadiusPreviewScript.RING_LIFT_M)) < 0.001
	)


func _restore_blueprint(id: String, name: String) -> void:
	if _world == null or _world.blueprint_info.is_empty():
		return
	_world.blueprint_info["id"] = id
	_world.blueprint_info["name"] = name


func _checksums() -> Dictionary:
	var core = _world.core
	return {
		"placements": str(core.world_placement_checksum()),
		"road": str(core.road_checksum()),
		"construction": str(core.construction_checksum()),
		"economy": str(core.economy_checksum()),
		"population": str(core.population_checksum()),
		"services": str(core.services_checksum()),
		"utilities": str(core.utilities_checksum()),
	}


func _report() -> void:
	if _failures.is_empty():
		print(
			"RADIUS_PREVIEW status=ok checks=%d ring=1 radius=1 served=1 none=1 invalid=1 cancel=1 readonly=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Radius preview smoke failed: " + ", ".join(_failures))
	print("RADIUS_PREVIEW status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
