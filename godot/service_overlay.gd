class_name ServiceOverlay
extends Node3D

## Read-only service/utility coverage and tourism overlay (docs/100 B-18, B-92).
##
## Service mode — two ground layers plus a legend:
##   - one flat disc per operational water/power utility site and per
##     operational civic service site (school, clinic, fire, police), scaled to
##     that site's `radius_m`;
##   - one small marker per completed residential building, green when the home
##     is covered by water, power, and a civic service, red when at least one
##     coverage network exists but misses it, grey when the city has no
##     operational coverage site at all.
##
## Tourism mode — one flat marker per completed landmark, park, civic attraction,
## or lodging building, classified from the placement name/id with the same
## whole-word tokens the bridge uses, plus a legend naming the counts, overnight
## beds versus capacity, and visitors. `set_mode("tourism")` switches in place.
##
## Everything is read through the existing bridge calls (`world_placements_compact`,
## `utilities_state`, `services_state`, `tourism_state`) and classified with the
## same radius/token tests the bridge uses. Nothing here writes the stores, the
## treasury, the save, or a checksum; a refresh is a pure projection of the
## current state. The legend carries screen-reader names and a bounded
## description per row. There is no animation, so the reduced-motion preference
## needs no branch.

## Coverage networks in draw order. Utilities first, then civic services.
const UiDirection = preload("res://ui_direction.gd")
const OverlayPalette = preload("res://overlay_palette.gd")
const NETWORK_ORDER: Array[String] = [
	"water", "power", "school", "clinic", "fire", "police",
]
const NETWORK_COLORS := {
	"water": Color(0.24, 0.60, 1.0, 0.30),
	"power": Color(1.0, 0.84, 0.28, 0.30),
	"school": Color(0.42, 0.90, 0.52, 0.30),
	"clinic": Color(0.95, 0.55, 0.85, 0.30),
	"fire": Color(1.0, 0.40, 0.30, 0.30),
	"police": Color(0.55, 0.60, 1.0, 0.30),
}
const MODE_SERVICE := "service"
const MODE_TOURISM := "tourism"
const TOURISM_LANDMARK_TOKENS := [
	"landmark", "monument", "cathedral", "memorial", "obelisk", "castle",
]
const TOURISM_PARK_TOKENS := ["park", "garden", "green", "playground", "plaza", "square"]
const TOURISM_CIVIC_TOKENS := [
	"museum", "stadium", "theatre", "theater", "gallery", "library", "arena",
	"zoo", "aquarium", "cinema",
]
const TOURISM_LODGING_TOKENS := ["hotel", "inn", "motel", "hostel", "lodge", "guesthouse"]
const TOURISM_BEDS_PER_LODGING := 20
const TOURISM_COLORS := {
	"landmark": Color(1.0, 0.84, 0.28, 0.85),
	"park": Color(0.36, 0.88, 0.48, 0.85),
	"civic": Color(0.72, 0.55, 1.0, 0.85),
	"lodging": Color(0.24, 0.60, 1.0, 0.85),
}
const MAX_TOURISM_MARKERS := 4096
const HOME_COLORS := {
	"served": Color(0.36, 0.88, 0.48, 0.85),
	"unserved": Color(0.95, 0.28, 0.28, 0.90),
	"no_coverage": Color(0.78, 0.78, 0.78, 0.55),
}
const HOME_MARKER_M := 3.0
## Draw caps keep a pathological store bounded; the counts still report truth.
const MAX_COVERAGE_SITES := 1024
const MAX_HOME_MARKERS := 8192
## Bounded compact placement read (matches the bridge's 8,192 cap).
const MAX_PLACEMENTS_READ := 8192
const LIFT_M := 0.07

var _coverage_instance: MultiMeshInstance3D
var _home_instance: MultiMeshInstance3D
var _tourism_instance: MultiMeshInstance3D
var _legend_layer: CanvasLayer
var _legend_panel: PanelContainer
var _title: Label
var _sites_label: Label
var _served_label: Label
var _unserved_label: Label
var _none_label: Label
var _fire_label: Label
var _hint: Label
var _i18n = null
var _visible := false
var _site_count := 0
var _home_count := 0
var _served := 0
var _unserved := 0
var _none := 0
var _fire_sites := 0
var _fire_coverage := 0.0
var _mode := MODE_SERVICE
var _tourism_markers: Array[Dictionary] = []
var _tourism_count := 0
var _tourism_attractions := 0
var _tourism_landmarks := 0
var _tourism_parks := 0
var _tourism_civic := 0
var _tourism_lodging := 0
var _tourism_beds := 0
var _tourism_visitors := 0.0
var _tourism_overnight := 0.0
var _tourism_capacity := 0
var _palette_mode := "off"
var _coverage_sites: Array = []
var _home_markers: Array = []


func _init() -> void:
	_coverage_instance = _make_layer("ServiceCoverageLayer", 1.0)
	add_child(_coverage_instance)
	_home_instance = _make_layer("ServiceCoverageHomes", HOME_MARKER_M)
	add_child(_home_instance)
	_tourism_instance = _make_layer("TourismHighlightLayer", 1.0)
	add_child(_tourism_instance)
	_build_legend()
	_apply_labels()
	_refresh_visible()


func _make_layer(node_name: String, plane_m: float) -> MultiMeshInstance3D:
	var instance := MultiMeshInstance3D.new()
	instance.name = node_name
	var plane := PlaneMesh.new()
	plane.size = Vector2(plane_m, plane_m)
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	plane.material = material
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_colors = true
	mesh.mesh = plane
	mesh.instance_count = 0
	instance.multimesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return instance


# --- legend ----------------------------------------------------------------

func _build_legend() -> void:
	_legend_layer = CanvasLayer.new()
	_legend_layer.name = "ServiceLegendLayer"
	_legend_layer.layer = 4
	add_child(_legend_layer)
	_legend_panel = PanelContainer.new()
	_legend_panel.name = "ServiceLegend"
	_legend_panel.anchor_top = 1.0
	_legend_panel.anchor_bottom = 1.0
	_legend_panel.offset_left = 16.0
	_legend_panel.offset_right = 300.0
	_legend_panel.offset_top = -150.0
	_legend_panel.offset_bottom = -16.0
	_legend_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.08, 0.82)
	style.border_color = Color(0.55, 0.70, 0.85, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	_legend_panel.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.name = "Rows"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 2)
	_legend_panel.add_child(box)
	_title = _make_label(box, "Title", 14, Color(0.82, 0.92, 1.0))
	_sites_label = _make_label(box, "Sites", 12, Color(0.78, 0.84, 0.92))
	_served_label = _make_label(box, "Served", 12, HOME_COLORS["served"])
	_unserved_label = _make_label(box, "Unserved", 12, HOME_COLORS["unserved"])
	_none_label = _make_label(box, "NoCoverage", 12, HOME_COLORS["no_coverage"])
	_fire_label = _make_label(box, "Fire", 12, NETWORK_COLORS["fire"])
	_hint = _make_label(box, "Hint", 11, Color(0.62, 0.68, 0.76))
	_legend_layer.add_child(_legend_panel)
	_legend_panel.visible = false


func _make_label(parent: Node, node_name: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.name = node_name
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label


func configure(translator) -> void:
	_i18n = translator
	_apply_labels()
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


## Mirror/unmirror the bottom-left legend panel (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _legend_panel != null and is_instance_valid(_legend_panel):
		UiDirection.apply_standalone(_legend_panel, direction)


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	var text := str(_i18n.t(key, values))
	return fallback.format(values) if text.is_empty() or text.begins_with("!") else text


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	return trimmed.substr(0, 160).strip_edges() if trimmed.length() > 160 else trimmed


func _apply_labels() -> void:
	if _legend_panel == null:
		return
	if _mode == MODE_TOURISM:
		_legend_panel.accessibility_name = _t(
			"base.ui.world.tourism_overlay_a11y", "Tourism overlay"
		)
		_title.text = _t("base.ui.world.tourism_overlay_legend", "Tourism overlay")
		_hint.text = _t("base.ui.world.tourism_overlay_hint", "Shift+T or Esc to close")
		var tourism := OverlayPalette.tourism_markers(_palette_mode)
		_set_label_color(_sites_label, Color(0.78, 0.84, 0.92))
		_set_label_color(_served_label, tourism["landmark"])
		_set_label_color(_unserved_label, tourism["park"])
		_set_label_color(_none_label, tourism["civic"])
		_set_label_color(_fire_label, tourism["lodging"])
	else:
		_legend_panel.accessibility_name = _t(
			"base.ui.world.service_coverage_a11y", "Service coverage overlay"
		)
		_title.text = _t("base.ui.world.service_coverage_legend", "Service coverage")
		_hint.text = _t("base.ui.world.service_coverage_hint", "F or Esc to close")
		var homes := OverlayPalette.service_homes(_palette_mode)
		var networks := OverlayPalette.service_networks(_palette_mode)
		_set_label_color(_sites_label, Color(0.78, 0.84, 0.92))
		_set_label_color(_served_label, homes["served"])
		_set_label_color(_unserved_label, homes["unserved"])
		_set_label_color(_none_label, homes["no_coverage"])
		_set_label_color(_fire_label, networks["fire"])
	_title.accessibility_name = _legend_panel.accessibility_name
	_title.accessibility_description = _bounded(_legend_panel.accessibility_name)
	_hint.accessibility_name = _bounded(_hint.text)
	_hint.accessibility_description = _bounded(_hint.text)
	_refresh_counts()


func _set_label_color(label: Label, color: Color) -> void:
	label.add_theme_color_override("font_color", color)


## Re-skin the overlay and legend without touching stores or geometry.
func set_palette_mode(mode) -> String:
	_palette_mode = OverlayPalette.sanitize_mode(mode)
	_apply_labels()
	_recolor_geometry()
	return _palette_mode


func palette_mode() -> String:
	return _palette_mode


func _recolor_geometry() -> void:
	var networks := OverlayPalette.service_networks(_palette_mode)
	var homes := OverlayPalette.service_homes(_palette_mode)
	var tourism := OverlayPalette.tourism_markers(_palette_mode)
	var coverage_mesh: MultiMesh = _coverage_instance.multimesh
	var coverage_count := mini(
		_coverage_sites.size(), coverage_mesh.instance_count
	)
	for index in coverage_count:
		var kind := str((_coverage_sites[index] as Dictionary).get("kind", ""))
		coverage_mesh.set_instance_color(
			index, networks.get(kind, networks["water"])
		)
	var home_mesh: MultiMesh = _home_instance.multimesh
	var home_count := mini(_home_markers.size(), home_mesh.instance_count)
	for index in home_count:
		var state := str(
			(_home_markers[index] as Dictionary).get("state", "no_coverage")
		)
		home_mesh.set_instance_color(
			index, homes.get(state, homes["no_coverage"])
		)
	var tourism_mesh: MultiMesh = _tourism_instance.multimesh
	var tourism_count := mini(
		_tourism_markers.size(), tourism_mesh.instance_count
	)
	for index in tourism_count:
		var kind := str(
			(_tourism_markers[index] as Dictionary).get("kind", "civic")
		)
		tourism_mesh.set_instance_color(
			index, tourism.get(kind, tourism["civic"])
		)


func _refresh_counts() -> void:
	if _sites_label == null:
		return
	if _mode == MODE_TOURISM:
		_sites_label.text = _t(
			"base.ui.world.tourism_overlay_sites",
			"Attractions {attractions} · lodging {lodging}",
			{
				"attractions": _number(_tourism_attractions),
				"lodging": _number(_tourism_lodging),
			}
		)
		_served_label.text = _t(
			"base.ui.world.tourism_overlay_landmarks", "Landmarks: {count}",
			{"count": _number(_tourism_landmarks)}
		)
		_unserved_label.text = _t(
			"base.ui.world.tourism_overlay_parks", "Parks: {count}",
			{"count": _number(_tourism_parks)}
		)
		_none_label.text = _t(
			"base.ui.world.tourism_overlay_civic", "Civic: {count}",
			{"count": _number(_tourism_civic)}
		)
		_fire_label.text = _t(
			"base.ui.world.tourism_overlay_beds",
			"Beds {overnight}/{capacity} · visitors {visitors}",
			{
				"overnight": _number_float(_tourism_overnight),
				"capacity": _number(_tourism_capacity),
				"visitors": _number_float(_tourism_visitors),
			}
		)
	else:
		_sites_label.text = _t(
			"base.ui.world.service_coverage_sites",
			"Coverage sites: {count}",
			{"count": _number(_site_count)}
		)
		_served_label.text = _t(
			"base.ui.world.service_coverage_served", "Served: {count}", {"count": _number(_served)}
		)
		_unserved_label.text = _t(
			"base.ui.world.service_coverage_unserved", "Unserved: {count}", {"count": _number(_unserved)}
		)
		_none_label.text = _t(
			"base.ui.world.service_coverage_none", "No coverage: {count}", {"count": _number(_none)}
		)
		_fire_label.text = _t(
			"base.ui.world.service_coverage_fire",
			"Fire coverage: {percent}% · {sites} stations",
			{"percent": _number(roundi(_fire_coverage * 100.0)), "sites": _number(_fire_sites)}
		)
	for label in [_sites_label, _served_label, _unserved_label, _none_label, _fire_label]:
		label.accessibility_name = _bounded(label.text)
		label.accessibility_description = _bounded(label.text)


func _number(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _number_float(value: float) -> String:
	var rounded := absf(value - roundf(value)) <= 0.05
	if rounded:
		return _number(roundi(value))
	if _i18n != null:
		return _i18n.format_float(value, 1)
	return "%.1f" % value


# --- visibility ------------------------------------------------------------

func overlay_visible() -> bool:
	return _visible


func mode() -> String:
	return _mode


func set_mode(value: String) -> bool:
	if value != MODE_SERVICE and value != MODE_TOURISM:
		return false
	if _mode != value:
		_mode = value
		_apply_labels()
		_refresh_visible()
	return true


func set_overlay_visible(visible: bool) -> bool:
	_visible = visible
	_refresh_visible()
	return _visible


func _refresh_visible() -> void:
	if _mode == MODE_TOURISM:
		var tourism_on := _visible and _tourism_count > 0
		_coverage_instance.visible = false
		_home_instance.visible = false
		_tourism_instance.visible = tourism_on
		_legend_panel.visible = tourism_on
		return
	var on := _visible and (_site_count > 0 or _home_count > 0)
	_coverage_instance.visible = on and _site_count > 0
	_home_instance.visible = on and _home_count > 0
	_tourism_instance.visible = false
	_legend_panel.visible = on


# --- read-only projection --------------------------------------------------

## Project the live store onto the two layers. `construction` is the world's
## id-indexed construction map; a missing entry means the placement predates
## the clock and is treated as complete, matching the first-hour guide.
func refresh(core, seed: int, construction: Dictionary = {}) -> Dictionary:
	_site_count = 0
	_home_count = 0
	_served = 0
	_unserved = 0
	_none = 0
	_fire_sites = 0
	_fire_coverage = 0.0
	_tourism_markers.clear()
	_tourism_count = 0
	_tourism_attractions = 0
	_tourism_landmarks = 0
	_tourism_parks = 0
	_tourism_civic = 0
	_tourism_lodging = 0
	_tourism_beds = 0
	_tourism_visitors = 0.0
	_tourism_overnight = 0.0
	_tourism_capacity = 0
	var networks := OverlayPalette.service_networks(_palette_mode)
	if _mode == MODE_TOURISM:
		if core != null:
			_collect_tourism(core, construction)
		_apply_geometry(core, seed, [], [])
		_refresh_counts()
		_refresh_visible()
		return counts()
	if core == null:
		_apply_geometry(core, seed, [], [])
		_refresh_counts()
		_refresh_visible()
		return counts()
	var live: Array = []
	var utilities: Dictionary = core.utilities_state()
	for site in utilities.get("sites", []):
		if str(site.get("kind", "")) in ["water", "power"]:
			live.append(site)
	var services: Dictionary = core.services_state()
	for site in services.get("sites", []):
		live.append(site)
	# Fire coverage is the same fire-service share the HUD civic line reads; the
	# legend repeats it so an opened overlay carries the numeric answer next to
	# the red discs. Missing or closed stores report zero, never a guess.
	_fire_sites = int(services.get("fire_sites", 0))
	_fire_coverage = float(services.get("fire_coverage", 0.0))
	var operational: Array = []
	for site in live:
		if float(site.get("build_days_remaining", 0.0)) > 0.0:
			continue
		if not networks.has(str(site.get("kind", ""))):
			continue
		operational.append(site)
	var has_network := not operational.is_empty()

	var homes: Array = []
	var placements: Dictionary = core.world_placements_compact(MAX_PLACEMENTS_READ)
	for placement in placements.get("placements", []):
		if int(placement.get("resident_capacity", 0)) <= 0:
			continue
		var id := int(placement.get("id", -1))
		var site: Dictionary = construction.get(id, {})
		if not site.is_empty() and not bool(site.get("complete", false)):
			continue
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		if center.size() != 3:
			continue
		var home := {"x": float(center[0]), "y": float(center[1]), "z": float(center[2])}
		var state := "no_coverage"
		if has_network:
			var covered := _covers(operational, "water", home) \
				and _covers(operational, "power", home) \
				and (_covers(operational, "school", home) or _covers(operational, "clinic", home))
			state = "served" if covered else "unserved"
		home["state"] = state
		homes.append(home)

	_home_count = homes.size()
	for home in homes:
		match str(home.get("state", "")):
			"served":
				_served += 1
			"unserved":
				_unserved += 1
			_:
				_none += 1
	_site_count = operational.size()
	_apply_geometry(core, seed, operational, homes)
	_refresh_counts()
	_refresh_visible()
	return counts()


## Classify completed placements with the bridge's whole-word tokens and read
## the current tourism projection for the legend. Read-only.
func _collect_tourism(core, construction: Dictionary) -> void:
	var placements: Dictionary = core.world_placements_compact(MAX_PLACEMENTS_READ)
	for placement in placements.get("placements", []):
		var id := int(placement.get("id", -1))
		var site: Dictionary = construction.get(id, {})
		if not site.is_empty() and not bool(site.get("complete", false)):
			continue
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		if center.size() != 3:
			continue
		var words := _tokens(
			str(placement.get("name", "")) + " " + str(placement.get("blueprint_id", ""))
		)
		var marker := {
			"x": float(center[0]), "y": float(center[1]), "z": float(center[2]),
		}
		if _matches_tokens(words, TOURISM_LODGING_TOKENS):
			_tourism_lodging += 1
			_tourism_beds += TOURISM_BEDS_PER_LODGING
			var lodging_marker := marker.duplicate()
			lodging_marker["kind"] = "lodging"
			_tourism_markers.append(lodging_marker)
		var kind := ""
		if _matches_tokens(words, TOURISM_LANDMARK_TOKENS):
			kind = "landmark"
		elif _matches_tokens(words, TOURISM_PARK_TOKENS):
			kind = "park"
		elif _matches_tokens(words, TOURISM_CIVIC_TOKENS):
			kind = "civic"
		if kind != "":
			_tourism_attractions += 1
			if kind == "landmark":
				_tourism_landmarks += 1
			elif kind == "park":
				_tourism_parks += 1
			else:
				_tourism_civic += 1
			var attraction_marker := marker.duplicate()
			attraction_marker["kind"] = kind
			_tourism_markers.append(attraction_marker)
	_tourism_count = _tourism_markers.size()
	var state: Dictionary = core.tourism_state()
	_tourism_visitors = float(state.get("visitors", 0.0))
	_tourism_overnight = float(state.get("overnight", 0.0))
	_tourism_capacity = int(state.get("capacity", _tourism_beds))


func _tokens(text: String) -> Dictionary:
	var words := {}
	var current := ""
	for index in text.length():
		var ch := text[index]
		var code := ch.unicode_at(0)
		var alnum := (code >= 48 and code <= 57) or (code >= 65 and code <= 90) \
			or (code >= 97 and code <= 122)
		if alnum:
			current += ch.to_lower()
		elif current != "":
			words[current] = true
			current = ""
	if current != "":
		words[current] = true
	return words


func _matches_tokens(words: Dictionary, tokens: Array) -> bool:
	for token in tokens:
		if words.has(token):
			return true
	return false


func _covers(sites: Array, kind: String, home: Dictionary) -> bool:
	for site in sites:
		if str(site.get("kind", "")) != kind:
			continue
		var radius := float(site.get("radius_m", 0.0))
		var dx := float(site.get("center_x", 0.0)) - float(home.get("x", 0.0))
		var dz := float(site.get("center_z", 0.0)) - float(home.get("z", 0.0))
		if dx * dx + dz * dz <= radius * radius:
			return true
	return false


func _apply_geometry(core, seed: int, sites: Array, homes: Array) -> void:
	_coverage_sites = sites.duplicate()
	_home_markers = homes.duplicate()
	_write_coverage(core, seed, sites)
	_write_homes(core, seed, homes)
	_write_tourism(core, seed, _tourism_markers)


func _write_coverage(core, seed: int, sites: Array) -> void:
	var mesh: MultiMesh = _coverage_instance.multimesh
	var networks := OverlayPalette.service_networks(_palette_mode)
	var count := mini(sites.size(), MAX_COVERAGE_SITES)
	mesh.instance_count = count
	for index in count:
		var site: Dictionary = sites[index]
		var x := float(site.get("center_x", 0.0))
		var z := float(site.get("center_z", 0.0))
		var ground := _ground(core, seed, x, z, float(site.get("center_y", 0.0)))
		var diameter := maxf(1.0, float(site.get("radius_m", 0.0)) * 2.0)
		mesh.set_instance_transform(
			index,
			Transform3D(
				Basis.IDENTITY.scaled(Vector3(diameter, 1.0, diameter)),
				Vector3(x, ground + LIFT_M, z)
			)
		)
		mesh.set_instance_color(
			index, networks.get(str(site.get("kind", "")), networks["water"])
		)


func _write_homes(core, seed: int, homes: Array) -> void:
	var mesh: MultiMesh = _home_instance.multimesh
	var colors := OverlayPalette.service_homes(_palette_mode)
	var count := mini(homes.size(), MAX_HOME_MARKERS)
	mesh.instance_count = count
	for index in count:
		var home: Dictionary = homes[index]
		var x := float(home.get("x", 0.0))
		var z := float(home.get("z", 0.0))
		var ground := _ground(core, seed, x, z, float(home.get("y", 0.0)))
		mesh.set_instance_transform(
			index, Transform3D(Basis.IDENTITY, Vector3(x, ground + LIFT_M * 1.5, z))
		)
		mesh.set_instance_color(
			index,
			colors.get(str(home.get("state", "no_coverage")), colors["no_coverage"])
		)


func _write_tourism(core, seed: int, markers: Array) -> void:
	var mesh: MultiMesh = _tourism_instance.multimesh
	var colors := OverlayPalette.tourism_markers(_palette_mode)
	var count := mini(markers.size(), MAX_TOURISM_MARKERS)
	mesh.instance_count = count
	for index in count:
		var marker: Dictionary = markers[index]
		var x := float(marker.get("x", 0.0))
		var z := float(marker.get("z", 0.0))
		var ground := _ground(core, seed, x, z, float(marker.get("y", 0.0)))
		mesh.set_instance_transform(
			index,
			Transform3D(
				Basis.IDENTITY.scaled(Vector3(5.0, 1.0, 5.0)),
				Vector3(x, ground + LIFT_M, z)
			)
		)
		mesh.set_instance_color(
			index,
			colors.get(str(marker.get("kind", "civic")), colors["civic"])
		)


func _ground(core, seed: int, x: float, z: float, fallback: float) -> float:
	var height := fallback
	if core != null:
		var sampled: float = core.world_height_at(seed, x, z)
		if sampled >= 0.0:
			height = sampled
	return maxf(0.0, height)


# --- smoke interface -------------------------------------------------------

func counts() -> Dictionary:
	return {
		"sites": _site_count,
		"homes": _home_count,
		"served": _served,
		"unserved": _unserved,
		"none": _none,
		"attractions": _tourism_attractions,
		"landmarks": _tourism_landmarks,
		"parks": _tourism_parks,
		"civic": _tourism_civic,
		"lodging": _tourism_lodging,
		"beds": _tourism_beds,
		"markers": _tourism_count,
		"visitors": _tourism_visitors,
		"overnight": _tourism_overnight,
		"capacity": _tourism_capacity,
	}


func site_count() -> int:
	return _site_count


func home_count() -> int:
	return _home_count


func served_count() -> int:
	return _served


func unserved_count() -> int:
	return _unserved


func none_count() -> int:
	return _none


func legend_text() -> String:
	return "\n".join([
		_title.text, _sites_label.text, _served_label.text, _unserved_label.text,
		_none_label.text, _fire_label.text, _hint.text,
	])


func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	for label in [
		_title, _sites_label, _served_label, _unserved_label, _none_label, _fire_label,
		_hint,
	]:
		rows.append({
			"name": label.accessibility_name,
			"description": label.accessibility_description,
		})
	return {"panel": _legend_panel.accessibility_name, "rows": rows}
