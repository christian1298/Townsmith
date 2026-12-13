extends Control

## Headless contract for the read-only corner minimap (M).
##
## The panel is fed fixed dictionary fixtures and a plain camera callable, so
## no bridge, world scene, save, or server is loaded. It covers:
##   * an empty city: the panel is open and titled, but draws no roads or
##     placements;
##   * a fixture city: the expected road/placement counts and kinds, a view
##     that contains every marker;
##   * the camera marker moving with the camera target;
##   * toggle off/on, with the snapshot surviving a hide;
##   * read-only behaviour: both source dictionaries are byte-identical after
##     every refresh;
##   * the 0.5 s static refresh throttle;
##   * the EN/DE title.
##
## The zoom/pan view (session-only) is covered separately:
##   * wheel steps and the 0.5x / 4x clamps, including repeated steps;
##   * a pan clamp that keeps the visible square inside the fitted city rect,
##     and a locked (centred) view at or below 1x;
##   * `Home` reset and the closed-panel rejects;
##   * one world-to-panel transform at two zoom levels (marker and footprints
##     stay aligned);
##   * pad LT/RT stepping once per press;
##   * the EN/DE zoom chip and view description.
##
## Markers (printed once each):
##   MINIMAP status=ok checks=<n> roads=1 placements=1 camera=1 toggle=1 readonly=1 i18n=1
##   MINIMAP_VIEW status=ok checks=<n> zoom=1 clamp=1 pan=1 reset=1 layers=1 pad=1
##   MINIMAP_SMOKE status=ok

const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")

var _checks := 0
var _view_checks := 0
var _failures: PackedStringArray = []
var _roads: Dictionary = {"open": false, "roads": []}
var _placements: Dictionary = {"open": false, "placements": []}
var _camera_x := 169.0
var _camera_z := 125.0
var _camera_yaw := 0.0
var _road_calls := 0
var _placement_calls := 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var i18n = WorldI18n.new()
	i18n.set_locale("en")

	var panel = Minimap.new()
	panel.name = "Minimap"
	panel.size = Vector2(200.0, 200.0)
	add_child(panel)
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state")
	)

	var empty_ok := true
	empty_ok = _expect(panel.set_open(true), "empty.open") and empty_ok
	var empty_counts: Dictionary = panel.marker_counts()
	empty_ok = _expect(int(empty_counts.get("roads", -1)) == 0, "empty.roads") and empty_ok
	empty_ok = _expect(int(empty_counts.get("placements", -1)) == 0, "empty.placements") and empty_ok
	empty_ok = _expect(int(empty_counts.get("camera", 0)) == 1, "empty.camera") and empty_ok
	empty_ok = _expect(panel.visible, "empty.visible") and empty_ok
	empty_ok = _expect(panel.title_text() != "", "empty.title") and empty_ok
	empty_ok = _expect(panel.view_rect().size.x >= 400.0, "empty.min_span") and empty_ok
	empty_ok = _expect(panel.is_default_view(), "empty.default_view") and empty_ok

	# Fixture city: two roads and one home, one workplace, one civic site.
	_roads = {
		"open": true,
		"roads": [
			{
				"id": 1,
				"start": PackedInt32Array([160, 125]),
				"end": PackedInt32Array([210, 125]),
				"width_m": 8,
			},
			{
				"id": 2,
				"start": PackedInt32Array([180, 100]),
				"end": PackedInt32Array([180, 150]),
				"width_m": 8,
			},
		],
	}
	_placements = {
		"open": true,
		"placements": [
			_placement(1, Vector3(170.0, 40.0, 130.0), 6.0, 5.0, 6, 0),
			_placement(2, Vector3(190.0, 40.0, 120.0), 8.0, 6.0, 0, 12),
			_placement(3, Vector3(200.0, 40.0, 140.0), 10.0, 8.0, 0, 0),
		],
	}
	_camera_x = 169.0
	_camera_z = 125.0
	_road_calls = 0
	_placement_calls = 0
	var digest_before := _digest()
	panel.refresh()
	var digest_after := _digest()

	var roads_ok := true
	var placements_ok := true
	roads_ok = _expect(int(panel.marker_counts().get("roads", -1)) == 2, "city.roads") and roads_ok
	placements_ok = _expect(
		int(panel.marker_counts().get("placements", -1)) == 3, "city.placements"
	) and placements_ok
	var kinds: Dictionary = panel.kind_counts()
	placements_ok = _expect(int(kinds.get("home", 0)) == 1, "city.home") and placements_ok
	placements_ok = _expect(int(kinds.get("work", 0)) == 1, "city.work") and placements_ok
	placements_ok = _expect(int(kinds.get("civic", 0)) == 1, "city.civic") and placements_ok
	var view: Rect2 = panel.view_rect()
	placements_ok = _expect(
		view.has_point(Vector2(170.0, 130.0)) and view.has_point(Vector2(200.0, 140.0)),
		"city.view_contains"
	) and placements_ok

	var readonly_ok := _expect(digest_before == digest_after, "readonly.digest")
	readonly_ok = _expect(_road_calls == 1 and _placement_calls == 1, "readonly.one_read") \
		and readonly_ok

	# Camera marker follows the camera target and stays inside the panel.
	var camera_ok := true
	var first_marker: Vector2 = panel.camera_marker()
	var first_cone: PackedVector2Array = panel.camera_cone()
	camera_ok = _expect(first_cone.size() == 3, "camera.cone") and camera_ok
	_camera_x = 260.0
	_camera_z = 140.0
	panel.refresh()
	var second_marker: Vector2 = panel.camera_marker()
	camera_ok = _expect(second_marker != first_marker, "camera.moves") and camera_ok
	camera_ok = _expect(second_marker.x > first_marker.x, "camera.direction") and camera_ok
	camera_ok = _expect(
		Rect2(Vector2.ZERO, panel.size).has_point(second_marker), "camera.in_panel"
	) and camera_ok
	camera_ok = _expect(
		int(panel.marker_counts().get("camera", 0)) == 1, "camera.count"
	) and camera_ok

	# Toggle: hiding removes the panel but keeps the snapshot; showing redraws.
	var toggle_ok := true
	toggle_ok = _expect(not panel.set_open(false), "toggle.off") and toggle_ok
	toggle_ok = _expect(not panel.visible, "toggle.hidden") and toggle_ok
	toggle_ok = _expect(int(panel.marker_counts().get("placements", -1)) == 3, "toggle.retained") \
		and toggle_ok
	toggle_ok = _expect(panel.toggle(), "toggle.on") and toggle_ok
	toggle_ok = _expect(panel.visible, "toggle.shown") and toggle_ok

	# Static 0.5 s throttle: a partial step never re-reads the sources.
	var throttle_ok := true
	var reads_before := _road_calls
	panel.set_open(false)
	panel.set_open(true)
	reads_before = _road_calls
	panel._process(0.1)
	panel._process(0.2)
	throttle_ok = _expect(_road_calls == reads_before, "throttle.partial") and throttle_ok
	panel._process(0.4)
	throttle_ok = _expect(_road_calls == reads_before + 1, "throttle.refresh") and throttle_ok

	# --- session-only zoom / pan -------------------------------------------
	var zoom_ok := true
	var clamp_ok := true
	var pan_ok := true
	var reset_ok := true
	var layers_ok := true
	var pad_ok := true
	_view_checks = 0

	zoom_ok = _vcheck(panel.is_default_view(), "zoom.default") and zoom_ok
	zoom_ok = _vcheck(is_equal_approx(panel.zoom(), 1.0), "zoom.one") and zoom_ok
	var fit: Rect2 = panel.fit_rect()
	var fit_side := fit.size.x
	zoom_ok = _vcheck(fit_side > 0.0, "zoom.fit") and zoom_ok

	# Wheel steps are multiplicative and symmetric.
	zoom_ok = _vcheck(panel.handle_wheel(MOUSE_BUTTON_WHEEL_UP), "zoom.wheel_up") and zoom_ok
	zoom_ok = _vcheck(
		is_equal_approx(panel.zoom(), Minimap.ZOOM_STEP), "zoom.wheel_factor"
	) and zoom_ok
	zoom_ok = _vcheck(
		is_equal_approx(panel.view_rect().size.x, fit_side / Minimap.ZOOM_STEP),
		"zoom.wheel_view"
	) and zoom_ok
	zoom_ok = _vcheck(panel.handle_wheel(MOUSE_BUTTON_WHEEL_DOWN), "zoom.wheel_down") and zoom_ok
	zoom_ok = _vcheck(is_equal_approx(panel.zoom(), 1.0), "zoom.wheel_back") and zoom_ok
	zoom_ok = _vcheck(
		not panel.handle_wheel(MOUSE_BUTTON_LEFT), "zoom.wheel_ignored"
	) and zoom_ok

	# Clamps 0.5x .. 4x, including repeated steps.
	zoom_ok = _vcheck(is_equal_approx(panel.set_zoom(99.0), Minimap.MAX_ZOOM), "zoom.max") and zoom_ok
	zoom_ok = _vcheck(
		is_equal_approx(panel.set_zoom(0.001), Minimap.MIN_ZOOM), "zoom.min"
	) and zoom_ok
	for i in 24:
		panel.handle_wheel(MOUSE_BUTTON_WHEEL_UP)
	clamp_ok = _vcheck(is_equal_approx(panel.zoom(), Minimap.MAX_ZOOM), "clamp.up") and clamp_ok
	for i in 48:
		panel.handle_wheel(MOUSE_BUTTON_WHEEL_DOWN)
	clamp_ok = _vcheck(is_equal_approx(panel.zoom(), Minimap.MIN_ZOOM), "clamp.down") and clamp_ok
	clamp_ok = _vcheck(
		is_equal_approx(panel.view_rect().size.x, fit_side * 2.0), "clamp.view"
	) and clamp_ok

	# At or below 1x the fitted city fills the window, so pan stays centred.
	panel.pan_by_pixels(Vector2(4000.0, -4000.0))
	clamp_ok = _vcheck(
		panel.view_rect().get_center().is_equal_approx(fit.get_center()), "clamp.centred"
	) and clamp_ok

	# 2x: a quarter of the fitted area, and pan clamps at the city bounds.
	panel.reset_view()
	panel.set_zoom(2.0)
	pan_ok = _vcheck(
		is_equal_approx(panel.view_rect().size.x, fit_side * 0.5), "pan.view_size"
	) and pan_ok
	panel.pan_by_pixels(Vector2(40000.0, 40000.0))
	var edge: Rect2 = panel.view_rect()
	pan_ok = _vcheck(_near(edge.end.x, fit.end.x) and _near(edge.end.y, fit.end.y), "pan.max") \
		and pan_ok
	pan_ok = _vcheck(edge.position.x >= fit.position.x - 0.001, "pan.inside_x") and pan_ok
	panel.pan_by_pixels(Vector2(-80000.0, -80000.0))
	var low: Rect2 = panel.view_rect()
	pan_ok = _vcheck(
		_near(low.position.x, fit.position.x) and _near(low.position.y, fit.position.y), "pan.min"
	) and pan_ok
	pan_ok = _vcheck(panel.pan_offset().x < 0.0, "pan.offset") and pan_ok

	# Home restores the fitted view; the reset is session state only.
	panel.zoom_by(1.0)
	reset_ok = _vcheck(panel.handle_key(KEY_HOME), "reset.home") and reset_ok
	reset_ok = _vcheck(panel.is_default_view(), "reset.default") and reset_ok
	reset_ok = _vcheck(
		panel.view_rect().is_equal_approx(fit), "reset.fit"
	) and reset_ok
	reset_ok = _vcheck(panel.handle_key(KEY_F1) == false, "reset.other_key") and reset_ok

	# Layers share one world-to-panel transform at two zoom levels.
	var map: Rect2 = panel.map_area()
	panel.set_zoom(2.0)
	var view2: Rect2 = panel.view_rect()
	var a2: Vector2 = panel.world_to_panel(Vector2(190.0, 120.0))
	var b2: Vector2 = panel.world_to_panel(Vector2(200.0, 140.0))
	layers_ok = _vcheck(_near_vec(a2, _expected_panel(Vector2(190.0, 120.0), view2, map)), "layers.a2") \
		and layers_ok
	layers_ok = _vcheck(
		_near_vec(panel.camera_marker(), panel.world_to_panel(Vector2(_camera_x, _camera_z))),
		"layers.marker2"
	) and layers_ok
	panel.set_zoom(4.0)
	var view4: Rect2 = panel.view_rect()
	var a4: Vector2 = panel.world_to_panel(Vector2(190.0, 120.0))
	var b4: Vector2 = panel.world_to_panel(Vector2(200.0, 140.0))
	layers_ok = _vcheck(_near_vec(a4, _expected_panel(Vector2(190.0, 120.0), view4, map)), "layers.a4") \
		and layers_ok
	layers_ok = _vcheck(
		_near_vec(b4 - a4, (b2 - a2) * 2.0), "layers.scale"
	) and layers_ok
	layers_ok = _vcheck(
		_near_vec(panel.camera_marker(), panel.world_to_panel(Vector2(_camera_x, _camera_z))),
		"layers.marker4"
	) and layers_ok

	# Pad: LT/RT step once per press, holding does not run away.
	panel.reset_view()
	pad_ok = _vcheck(panel.handle_pad(_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0)), "pad.right") and pad_ok
	pad_ok = _vcheck(
		is_equal_approx(panel.zoom(), Minimap.ZOOM_STEP), "pad.step"
	) and pad_ok
	pad_ok = _vcheck(panel.handle_pad(_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0)), "pad.held") and pad_ok
	pad_ok = _vcheck(
		is_equal_approx(panel.zoom(), Minimap.ZOOM_STEP), "pad.edge"
	) and pad_ok
	panel.handle_pad(_motion(JOY_AXIS_TRIGGER_RIGHT, 0.0))
	panel.handle_pad(_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0))
	pad_ok = _vcheck(panel.zoom() > Minimap.ZOOM_STEP, "pad.repeat") and pad_ok
	pad_ok = _vcheck(panel.handle_pad(_motion(JOY_AXIS_TRIGGER_LEFT, 1.0)), "pad.left") and pad_ok
	pad_ok = _vcheck(
		is_equal_approx(panel.zoom(), Minimap.ZOOM_STEP), "pad.left_step"
	) and pad_ok
	pad_ok = _vcheck(not panel.handle_pad(_motion(JOY_AXIS_LEFT_X, 1.0)), "pad.other_axis") and pad_ok
	panel.reset_view()

	# A closed panel rejects every view input and keeps its session view.
	panel.set_zoom(2.0)
	panel.set_open(false)
	reset_ok = _vcheck(not panel.handle_wheel(MOUSE_BUTTON_WHEEL_UP), "closed.wheel") and reset_ok
	reset_ok = _vcheck(not panel.handle_key(KEY_HOME), "closed.key") and reset_ok
	reset_ok = _vcheck(
		not panel.handle_pad(_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0)), "closed.pad"
	) and reset_ok
	reset_ok = _vcheck(not panel.reset_view(), "closed.reset") and reset_ok
	reset_ok = _vcheck(is_equal_approx(panel.zoom(), 2.0), "closed.retained") and reset_ok
	panel.set_open(true)
	panel.reset_view()

	# EN/DE title; both locales must render a real string, not a missing key.
	var en_title: String = panel.title_text()
	var en_zoom: String = panel._zoom_label.text
	var en_view_desc: String = panel.accessibility_description
	i18n.set_locale("de")
	# The world re-applies the panel text when the locale changes.
	panel._apply_text()
	var de_title: String = panel.title_text()
	var de_zoom: String = panel._zoom_label.text
	var de_view_desc: String = panel.accessibility_description
	i18n.set_locale("en")
	var i18n_ok := _expect(en_title != "" and de_title != "", "i18n.nonempty")
	i18n_ok = _expect(en_title != de_title, "i18n.locales") and i18n_ok
	i18n_ok = _expect(
		not en_title.contains("!base.ui.") and not de_title.contains("!base.ui."), "i18n.keys"
	) and i18n_ok
	i18n_ok = _expect(
		en_zoom.contains("Zoom") and en_zoom.contains("×") 			and de_zoom.contains("Zoom") and de_zoom.contains("×"), "i18n.zoom_chip"
	) and i18n_ok
	i18n_ok = _expect(
		not en_zoom.contains("!base.ui.") and not de_zoom.contains("!base.ui."), "i18n.zoom_keys"
	) and i18n_ok
	i18n_ok = _expect(en_view_desc != de_view_desc, "i18n.view_desc") and i18n_ok
	i18n_ok = _expect(
		not en_view_desc.contains("!base.ui.") and not de_view_desc.contains("!base.ui."),
		"i18n.view_keys"
	) and i18n_ok

	var roads_flag := 1 if roads_ok else 0
	var placements_flag := 1 if placements_ok else 0
	var camera_flag := 1 if camera_ok else 0
	var toggle_flag := 1 if toggle_ok else 0
	var readonly_flag := 1 if readonly_ok else 0
	var i18n_flag := 1 if i18n_ok else 0
	var zoom_flag := 1 if zoom_ok else 0
	var clamp_flag := 1 if clamp_ok else 0
	var pan_flag := 1 if pan_ok else 0
	var reset_flag := 1 if reset_ok else 0
	var layers_flag := 1 if layers_ok else 0
	var pad_flag := 1 if pad_ok else 0
	var all_ok: bool = _failures.is_empty() and empty_ok and roads_ok and placements_ok \
		and camera_ok and toggle_ok and readonly_ok and i18n_ok and throttle_ok \
		and zoom_ok and clamp_ok and pan_ok and reset_ok and layers_ok and pad_ok
	if all_ok:
		print(
			"MINIMAP status=ok checks=%d roads=%d placements=%d camera=%d toggle=%d readonly=%d i18n=%d"
			% [
				_checks, roads_flag, placements_flag, camera_flag,
				toggle_flag, readonly_flag, i18n_flag,
			]
		)
		print(
			"MINIMAP_VIEW status=ok checks=%d zoom=%d clamp=%d pan=%d reset=%d layers=%d pad=%d"
			% [_view_checks, zoom_flag, clamp_flag, pan_flag, reset_flag, layers_flag, pad_flag]
		)
		print("MINIMAP_SMOKE status=ok")
		get_tree().quit(0)
	else:
		printerr("MINIMAP_FAIL " + ", ".join(_failures))
		print("MINIMAP status=error checks=%d problem=%s" % [
			_checks, _failures[0] if not _failures.is_empty() else "unknown",
		])
		get_tree().quit(1)


func _roads_state() -> Dictionary:
	_road_calls += 1
	return _roads


func _placements_state() -> Dictionary:
	_placement_calls += 1
	return _placements


func _camera_state() -> Dictionary:
	return {"x": _camera_x, "z": _camera_z, "yaw_deg": _camera_yaw}


func _placement(
	id: int, center: Vector3, width: float, depth: float, residents: int, jobs: int
) -> Dictionary:
	return {
		"id": id,
		"center": PackedFloat32Array([center.x, center.y, center.z]),
		"footprint": PackedFloat32Array([width, depth]),
		"resident_capacity": residents,
		"job_slots": jobs,
	}


func _motion(axis: int, value: float) -> InputEventJoypadMotion:
	var motion := InputEventJoypadMotion.new()
	motion.axis = axis
	motion.axis_value = value
	return motion


## Mirror of the panel's per-axis world-to-panel transform, from public values.
func _expected_panel(world: Vector2, view: Rect2, map: Rect2) -> Vector2:
	return Vector2(
		map.position.x + (world.x - view.position.x) / view.size.x * map.size.x,
		map.position.y + (world.y - view.position.y) / view.size.y * map.size.y
	)


func _near(a: float, b: float) -> bool:
	return absf(a - b) <= 0.001


func _near_vec(a: Vector2, b: Vector2) -> bool:
	return _near(a.x, b.x) and _near(a.y, b.y)


func _digest() -> String:
	return JSON.stringify(_roads) + "|" + JSON.stringify(_placements)


func _expect(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _vcheck(condition: bool, label: String) -> bool:
	_view_checks += 1
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition
