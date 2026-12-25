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
##   * the EN/DE zoom chip, hint line, and view description.
##
## The recentre contract (also in this smoke, against the real world scene):
##   * a left click inside the map square maps through the inverse transform,
##     clamps to the fitted bounds, recentres the real Mayor camera, and is
##     consumed so it never places a building or changes a world checksum;
##   * outside clicks while open and any click while closed pass through as
##     before and never move the camera;
##   * Enter and pad A on the focused panel recentre to the map centre;
##   * camera snapping is instant (no Reduced-motion branch).
##
## Markers (printed once each):
##   MINIMAP status=ok checks=<n> roads=1 placements=1 camera=1 toggle=1 readonly=1 i18n=1
##   MINIMAP_VIEW status=ok checks=<n> zoom=1 clamp=1 pan=1 reset=1 layers=1 pad=1
##   MINIMAP_RECENTRE status=ok checks=<n> click=1 clamp=1 outside=0 readonly=1 pad=1 i18n=1
##   MINIMAP_ROTATION status=ok checks=<n> rot90=1 rot180=1 rot270=1 span=1 readonly=1
##   MINIMAP_SMOKE status=ok

const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")

var _checks := 0
var _view_checks := 0
var _recentre_checks := 0
var _rotation_checks := 0
var _failures: PackedStringArray = []
var _roads: Dictionary = {"open": false, "roads": []}
var _placements: Dictionary = {"open": false, "placements": []}
var _camera_x := 169.0
var _camera_z := 125.0
var _camera_yaw := 0.0
var _road_calls := 0
var _placement_calls := 0
var _placement_limit := 0
var _recentre_calls := 0
var _last_recentre := Vector2.ZERO


func _ready() -> void:
	await _run_all()


func _run_all() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Headless starts at a 64x64 window; use the project's real viewport so
	# screen-space GUI click routing matches the shipped layout.
	get_window().size = Vector2i(1920, 1080)
	await get_tree().process_frame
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
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target")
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
	placements_ok = _expect(_placement_limit == Minimap.MAX_PLACEMENTS, "city.compact_limit") \
		and placements_ok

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

	# --- rotation-aware oriented footprints ---------------------------------
	var rot90_ok := true
	var rot180_ok := true
	var rot270_ok := true
	var span_ok := true
	var rot_readonly_ok := true
	_rotation_checks = 0
	var saved_roads := _roads
	var saved_placements := _placements
	var saved_camera_x := _camera_x
	var saved_camera_z := _camera_z
	# A wide fixed road anchors the fitted city so only the footprint corners
	# vary as the test cycles rotations.
	_roads = {
		"open": true,
		"roads": [{
			"id": 9,
			"start": PackedInt32Array([100, 60]),
			"end": PackedInt32Array([400, 200]),
			"width_m": 8,
		}],
	}
	var rot_center_world := Vector2(180.0, 130.0)
	var rot_size := Vector2(80.0, 40.0)
	var rot_center_panel := Vector2.ZERO
	var rot_corners := {}
	for rotation in [0, 90, 180, 270]:
		_placements = {
			"open": true,
			"placements": [_placement(10, Vector3(180.0, 40.0, 130.0), 80.0, 40.0, 4, 0, rotation)],
		}
		var rot_digest_before := _digest()
		panel.reset_view()
		panel.refresh()
		rot_readonly_ok = _rotcheck(_digest() == rot_digest_before, "readonly.digest") \
			and rot_readonly_ok
		var rot_counts: Dictionary = panel.marker_counts()
		rot_readonly_ok = _rotcheck(
			int(rot_counts.get("roads", -1)) == 1
			and int(rot_counts.get("placements", -1)) == 1
			and int(rot_counts.get("camera", -1)) == 1,
			"layers.counts"
		) and rot_readonly_ok
		var rot_kinds: Dictionary = panel.kind_counts()
		rot_readonly_ok = _rotcheck(
			int(rot_kinds.get("home", 0)) == 1 and int(rot_kinds.get("work", 0)) == 0
			and int(rot_kinds.get("civic", 0)) == 0,
			"layers.kinds"
		) and rot_readonly_ok
		var actual: PackedVector2Array = panel.footprint_polygon(0)
		span_ok = _rotcheck(actual.size() == 4, "shape.size") and span_ok
		var center_panel: Vector2 = panel.world_to_panel(rot_center_world)
		if rotation == 0:
			rot_center_panel = center_panel
		span_ok = _rotcheck(_near_vec(center_panel, rot_center_panel), "center.stable") \
			and span_ok
		var expected_world := _expected_rot_corners(rot_center_world, rot_size, float(rotation))
		var expected_panel := PackedVector2Array()
		for corner in expected_world:
			expected_panel.append(panel.world_to_panel(corner))
			span_ok = _rotcheck(
				panel.fit_rect().has_point(corner), "span.fit_contains"
			) and span_ok
		for expected in expected_panel:
			var found := false
			for point in actual:
				if _near_vec(point, expected):
					found = true
					break
			span_ok = _rotcheck(found, "corner.projection") and span_ok
		if actual.size() == expected_panel.size():
			for i in expected_panel.size():
				span_ok = _rotcheck(
					_near_vec(actual[i], expected_panel[i]), "corner.ordered"
				) and span_ok
		var rot_map: Rect2 = panel.map_area()
		for point in actual:
			span_ok = _rotcheck(
				point.x >= rot_map.position.x - 0.001
				and point.x <= rot_map.end.x + 0.001
				and point.y >= rot_map.position.y - 0.001
				and point.y <= rot_map.end.y + 0.001,
				"clip.inside_map"
			) and span_ok
		# The quad is centred on the same point at every rotation.
		var centroid := Vector2.ZERO
		for point in actual:
			centroid += point
		if actual.size() > 0:
			centroid /= float(actual.size())
		span_ok = _rotcheck(_near_vec(centroid, center_panel), "quad.centered") and span_ok
		rot_corners[rotation] = actual
		if rotation == 90:
			var s0 := _span_of(rot_corners[0])
			var s90 := _span_of(rot_corners[90])
			rot90_ok = _rotcheck(
				s90.x < s0.x and s90.y > s0.y and s90.x > 4.0 and s90.y > 4.0,
				"rot90.swap"
			) and rot90_ok
		elif rotation == 180:
			rot180_ok = _rotcheck(
				_span_match(rot_corners[180], rot_corners[0]), "rot180.span"
			) and rot180_ok
			rot180_ok = _rotcheck(
				not _near_vec(rot_corners[180][0], rot_corners[0][0]), "rot180.corners"
			) and rot180_ok
		elif rotation == 270:
			var s90b := _span_of(rot_corners[90])
			var s270 := _span_of(rot_corners[270])
			rot270_ok = _rotcheck(
				s270.x < s90b.y + 0.001 and s270.y > s90b.x - 0.001,
				"rot270.swap"
			) and rot270_ok
			rot270_ok = _rotcheck(
				_span_match_vec(s270, s90b)
				and not _near_vec(rot_corners[270][0], rot_corners[90][0]),
				"rot270.corners"
			) and rot270_ok
	var span0 := _span_of(rot_corners[0])
	span_ok = _rotcheck(span0.x > span0.y * 1.5, "rot0.wide") and span_ok
	span_ok = _rotcheck(
		_span_match(rot_corners[90], rot_corners[270]), "rot90_270.span_match"
	) and span_ok

	# Deterministic normalization: equivalent wrapped degrees match, while
	# unknown/non-finite values fall back to 0 and are unchanged and crash-free.
	var base_placement: Dictionary = _placement(10, Vector3(180.0, 40.0, 130.0), 80.0, 40.0, 4, 0)
	base_placement.erase("rotation_deg")
	_placements = {"open": true, "placements": [base_placement]}
	panel.refresh()
	var missing_corners: PackedVector2Array = panel.footprint_polygon(0)
	span_ok = _rotcheck(_same_corner(missing_corners, rot_corners[0]), "norm.missing") and span_ok
	for norm_case in [
		[450, rot_corners[90]],
		[-90, rot_corners[270]],
		[360, rot_corners[0]],
		[INF, rot_corners[0]],
		[-INF, rot_corners[0]],
		[NAN, rot_corners[0]],
		["east", rot_corners[0]],
		[null, rot_corners[0]],
	]:
		var raw_rotation = norm_case[0]
		var expected_corners: PackedVector2Array = norm_case[1]
		var raw_placement: Dictionary = _placement(
			10, Vector3(180.0, 40.0, 130.0), 80.0, 40.0, 4, 0
		)
		raw_placement["rotation_deg"] = raw_rotation
		_placements = {"open": true, "placements": [raw_placement]}
		panel.refresh()
		var raw_corners: PackedVector2Array = panel.footprint_polygon(0)
		span_ok = _rotcheck(
			_same_corner(raw_corners, expected_corners), "norm.fallback"
		) and span_ok

	# Polygon clipping keeps a partially visible quad inside the map square.
	var clip_poly := PackedVector2Array([
		Vector2(-10.0, -10.0),
		Vector2(1000.0, -10.0),
		Vector2(1000.0, 1000.0),
		Vector2(-10.0, 1000.0),
	])
	var clipped: PackedVector2Array = panel._clip_polygon_to_rect(clip_poly, panel.map_area())
	var clip_map: Rect2 = panel.map_area()
	span_ok = _rotcheck(clipped.size() >= 3, "clip.polygon") and span_ok
	for point in clipped:
		span_ok = _rotcheck(
			point.x >= clip_map.position.x - 0.001
			and point.x <= clip_map.end.x + 0.001
			and point.y >= clip_map.position.y - 0.001
			and point.y <= clip_map.end.y + 0.001,
			"clip.bounds"
		) and span_ok

	# Restore the city fixture and verify the layer counts are unchanged.
	_roads = saved_roads
	_placements = saved_placements
	_camera_x = saved_camera_x
	_camera_z = saved_camera_z
	panel.reset_view()
	panel.refresh()
	var restored_counts: Dictionary = panel.marker_counts()
	rot_readonly_ok = _rotcheck(
		int(restored_counts.get("roads", -1)) == 2
		and int(restored_counts.get("placements", -1)) == 3
		and int(restored_counts.get("camera", -1)) == 1,
		"restore.layers"
	) and rot_readonly_ok
	var restored_kinds: Dictionary = panel.kind_counts()
	rot_readonly_ok = _rotcheck(
		int(restored_kinds.get("home", 0)) == 1
		and int(restored_kinds.get("work", 0)) == 1
		and int(restored_kinds.get("civic", 0)) == 1,
		"restore.kinds"
	) and rot_readonly_ok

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

	# --- recentre: inverse transform, clamp, outside/closed, keys/pad --------
	var r_click_ok := true
	var r_clamp_ok := true
	var r_outside_ok := true
	var r_readonly_ok := true
	var r_pad_ok := true
	_recentre_checks = 0
	_recentre_calls = 0
	panel.reset_view()
	panel.refresh()
	var fit0: Rect2 = panel.fit_rect()
	var map0: Rect2 = panel.map_area()
	var digest_r0 := _digest()
	var world_click := fit0.get_center() + Vector2(37.0, -21.0)
	var panel_click: Vector2 = panel.world_to_panel(world_click)
	r_click_ok = _rcheck(panel.recentre_at(panel_click), "click.handled") and r_click_ok
	r_click_ok = _rcheck(_recentre_calls == 1, "click.callback") and r_click_ok
	r_click_ok = _rcheck(_near_vec(_last_recentre, world_click), "click.maps") and r_click_ok
	r_click_ok = _rcheck(_digest() == digest_r0, "click.readonly") and r_click_ok
	var ui_click := InputEventMouseButton.new()
	ui_click.button_index = MOUSE_BUTTON_LEFT
	ui_click.pressed = true
	ui_click.position = panel_click
	_recentre_calls = 0
	panel._gui_input(ui_click)
	r_click_ok = _rcheck(_recentre_calls == 1, "gui.click") and r_click_ok

	# 2x with a pan: the inverse still lands on the exact world point.
	panel.reset_view()
	panel.set_zoom(2.0)
	panel.pan_by_pixels(Vector2(40.0, -25.0))
	var view2r: Rect2 = panel.view_rect()
	var world2r: Vector2 = view2r.get_center() + Vector2(18.0, -12.0)
	_recentre_calls = 0
	var handled2: bool = panel.recentre_at(panel.world_to_panel(world2r))
	r_click_ok = _rcheck(handled2, "zoom.handled") and r_click_ok
	r_click_ok = _rcheck(_near_vec(_last_recentre, world2r), "zoom.maps") and r_click_ok

	# 0.5x shows twice the fitted city; the point clamps to the fit rect.
	panel.reset_view()
	panel.set_zoom(Minimap.MIN_ZOOM)
	var fit_low: Rect2 = panel.fit_rect()
	var map_low: Rect2 = panel.map_area()
	_recentre_calls = 0
	var handled_clamp: bool = panel.recentre_at(map_low.position + Vector2(2.0, 2.0))
	r_clamp_ok = _rcheck(handled_clamp, "clamp.handled") and r_clamp_ok
	r_clamp_ok = _rcheck(_recentre_calls == 1, "clamp.callback") and r_clamp_ok
	r_clamp_ok = _rcheck(_near(_last_recentre.x, fit_low.position.x), "clamp.min_x") and r_clamp_ok
	r_clamp_ok = _rcheck(_near(_last_recentre.y, fit_low.position.y), "clamp.min_y") and r_clamp_ok
	r_clamp_ok = _rcheck(
		_last_recentre.x >= fit_low.position.x - 0.001
		and _last_recentre.x <= fit_low.end.x + 0.001
		and _last_recentre.y >= fit_low.position.y - 0.001
		and _last_recentre.y <= fit_low.end.y + 0.001,
		"clamp.inside"
	) and r_clamp_ok

	# Outside clicks and closed panel clicks are ignored and never consumed.
	panel.reset_view()
	var outside_point := Vector2(map0.position.x - 3.0, map0.get_center().y)
	_recentre_calls = 0
	r_outside_ok = _rcheck(not panel.recentre_at(outside_point), "outside.ignored") and r_outside_ok
	r_outside_ok = _rcheck(_recentre_calls == 0, "outside.callback") and r_outside_ok
	var outside_title := Vector2(map0.position.x + 4.0, 4.0)
	r_outside_ok = _rcheck(not panel.recentre_at(outside_title), "outside.title") and r_outside_ok
	var outside_click := InputEventMouseButton.new()
	outside_click.button_index = MOUSE_BUTTON_LEFT
	outside_click.pressed = true
	outside_click.position = outside_point
	panel._gui_input(outside_click)
	r_outside_ok = _rcheck(_recentre_calls == 0, "gui.outside_callback") and r_outside_ok

	# Enter and pad A on the focused panel recentre to the visible map centre.
	panel.reset_view()
	panel.refresh()
	var fit_center: Vector2 = panel.fit_rect().get_center()
	_recentre_calls = 0
	r_pad_ok = _rcheck(panel.handle_key(KEY_ENTER), "key.enter") and r_pad_ok
	r_pad_ok = _rcheck(
		_recentre_calls == 1 and _near_vec(_last_recentre, fit_center), "key.center"
	) and r_pad_ok
	_recentre_calls = 0
	r_pad_ok = _rcheck(panel.handle_key(KEY_KP_ENTER), "key.kp_enter") and r_pad_ok
	r_pad_ok = _rcheck(
		_recentre_calls == 1 and _near_vec(_last_recentre, fit_center), "key.kp_center"
	) and r_pad_ok
	panel.grab_focus()
	r_pad_ok = _rcheck(panel.has_focus(), "pad.focus") and r_pad_ok
	var pad_a := InputEventJoypadButton.new()
	pad_a.button_index = JOY_BUTTON_A
	pad_a.pressed = true
	_recentre_calls = 0
	r_pad_ok = _rcheck(panel.handle_pad(pad_a), "pad.a") and r_pad_ok
	r_pad_ok = _rcheck(
		_recentre_calls == 1 and _near_vec(_last_recentre, fit_center), "pad.center"
	) and r_pad_ok
	panel.release_focus()
	_recentre_calls = 0
	r_pad_ok = _rcheck(not panel.handle_pad(pad_a), "pad.unfocused") and r_pad_ok
	r_pad_ok = _rcheck(_recentre_calls == 0, "pad.unfocused_callback") and r_pad_ok

	panel.set_open(false)
	_recentre_calls = 0
	var closed_point: Vector2 = panel._map_rect().get_center()
	r_outside_ok = _rcheck(not panel.recentre_at(closed_point), "closed.ignored") and r_outside_ok
	r_outside_ok = _rcheck(_recentre_calls == 0, "closed.callback") and r_outside_ok
	r_pad_ok = _rcheck(not panel.handle_key(KEY_ENTER), "closed.enter") and r_pad_ok
	r_pad_ok = _rcheck(not panel.handle_pad(pad_a), "closed.pad_a") and r_pad_ok
	var closed_click := InputEventMouseButton.new()
	closed_click.button_index = MOUSE_BUTTON_LEFT
	closed_click.pressed = true
	closed_click.position = closed_point
	panel._gui_input(closed_click)
	r_outside_ok = _rcheck(_recentre_calls == 0, "gui.closed_callback") and r_outside_ok
	panel.set_open(true)
	panel.reset_view()
	r_readonly_ok = _rcheck(_digest() == digest_r0, "readonly.after") and r_readonly_ok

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
	var en_hint: String = panel.hint_text()
	var en_view_a11y: String = panel._zoom_label.tooltip_text
	var en_view_desc: String = panel.accessibility_description
	i18n.set_locale("de")
	# The world re-applies the panel text when the locale changes.
	panel._apply_text()
	var de_title: String = panel.title_text()
	var de_zoom: String = panel._zoom_label.text
	var de_hint: String = panel.hint_text()
	var de_view_a11y: String = panel._zoom_label.tooltip_text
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
	i18n_ok = _expect(
		en_hint != "" and de_hint != "" and en_hint != de_hint, "i18n.hint"
	) and i18n_ok
	i18n_ok = _expect(
		not en_hint.contains("!base.ui.") and not de_hint.contains("!base.ui."),
		"i18n.hint_keys"
	) and i18n_ok
	i18n_ok = _expect(_pseudo_len(en_hint) <= 120, "i18n.hint_pseudo") and i18n_ok
	i18n_ok = _expect(_pseudo_len(en_view_a11y) <= 120, "i18n.view_a11y_pseudo") and i18n_ok
	i18n_ok = _expect(
		en_view_a11y != de_view_a11y and not en_view_a11y.contains("!base.ui."),
		"i18n.view_a11y"
	) and i18n_ok

	# --- real world scene: click recentres without placing or writing --------
	var w_click_ok := true
	var w_clamp_ok := true
	var w_outside_ok := true
	var w_readonly_ok := true
	var w_pad_ok := true
	var w_i18n_ok := true
	panel.visible = false
	var world = load("res://world_placement.tscn").instantiate()
	add_child(world)
	await get_tree().process_frame
	await get_tree().process_frame
	var setup_ok := _rcheck(
		world != null and world.minimap != null and world.mayor_camera != null
		and world.core != null, "world.setup"
	)
	if setup_ok:
		# Freeze simulation ticks so checksum assertions measure only the input.
		world.set_process(false)
		world.i18n.set_locale("en")
		var w_minimap = world.minimap
		w_minimap.set_open(true)
		await get_tree().process_frame
		w_minimap.refresh()
		w_i18n_ok = _rcheck(
			w_minimap.hint_text() == en_hint, "world.hint_en"
		) and w_i18n_ok
		world.i18n.set_locale("de")
		w_minimap._apply_text()
		w_i18n_ok = _rcheck(
			w_minimap.hint_text() == de_hint, "world.hint_de"
		) and w_i18n_ok
		world.i18n.set_locale("en")
		w_minimap._apply_text()
		var before_placements := int(world.core.world_placement_count())
		var before_checksum := str(world.core.world_placement_checksum())
		var before_construction := str(world.core.construction_checksum())
		var before_population := str(world.core.population_checksum())
		var before_balance := float(world.core.economy_state().get("balance", 0.0))
		var save_path: String = world.save_path
		var save_before := FileAccess.file_exists(save_path)
		w_minimap.reset_view()
		w_minimap.refresh()
		var w_map: Rect2 = w_minimap.map_area()
		var w_world: Vector2 = w_minimap.fit_rect().get_center() + Vector2(31.0, -17.0)
		var w_click_local: Vector2 = w_minimap.world_to_panel(w_world)
		w_click_ok = _rcheck(w_map.has_point(w_click_local), "world.click_inside") and w_click_ok
		world.first_click_guard = true
		await _push_left_click(_panel_screen_point(w_minimap, w_click_local))
		var target_after: Vector3 = world.mayor_camera.target
		w_click_ok = _rcheck(
			_near(target_after.x, w_world.x) and _near(target_after.z, w_world.y),
			"world.click_target"
		) and w_click_ok
		w_click_ok = _rcheck(world.first_click_guard, "world.click_consumed") and w_click_ok
		w_readonly_ok = _rcheck(
			int(world.core.world_placement_count()) == before_placements
			and str(world.core.world_placement_checksum()) == before_checksum
			and str(world.core.construction_checksum()) == before_construction
			and str(world.core.population_checksum()) == before_population
			and is_equal_approx(
				float(world.core.economy_state().get("balance", 0.0)), before_balance
			)
			and FileAccess.file_exists(save_path) == save_before,
			"world.click_readonly"
		) and w_readonly_ok

		# Clamp: at 0.5x a corner click that maps outside the fit lands on it.
		w_minimap.reset_view()
		w_minimap.set_zoom(Minimap.MIN_ZOOM)
		var w_fit: Rect2 = w_minimap.fit_rect()
		var w_low_map: Rect2 = w_minimap.map_area()
		var w_corner_handled: bool = w_minimap.recentre_at(
			w_low_map.position + Vector2(2.0, 2.0)
		)
		var w_clamped: Vector3 = world.mayor_camera.target
		w_clamp_ok = _rcheck(w_corner_handled, "world.clamp_handled") and w_clamp_ok
		w_clamp_ok = _rcheck(
			_near(w_clamped.x, w_fit.position.x) and _near(w_clamped.z, w_fit.position.y),
			"world.clamp_target"
		) and w_clamp_ok
		w_clamp_ok = _rcheck(
			w_clamped.x >= w_fit.position.x - 0.001
			and w_clamped.x <= w_fit.end.x + 0.001
			and w_clamped.z >= w_fit.position.y - 0.001
			and w_clamped.z <= w_fit.end.y + 0.001,
			"world.clamp_bounds"
		) and w_clamp_ok

		# Outside the map square while open still passes through to the world.
		w_minimap.reset_view()
		w_minimap.refresh()
		var before_outside: Vector3 = world.mayor_camera.target
		world.first_click_guard = true
		var out_local := Vector2(4.0, 4.0)
		await _push_left_click(_panel_screen_point(w_minimap, out_local))
		w_outside_ok = _rcheck(
			not world.first_click_guard, "world.outside_passthrough"
		) and w_outside_ok
		w_outside_ok = _rcheck(
			world.mayor_camera.target.is_equal_approx(before_outside),
			"world.outside_no_recentre"
		) and w_outside_ok

		# Closed panel passes a map click through and moves nothing.
		w_minimap.set_open(false)
		await get_tree().process_frame
		var center_local: Vector2 = w_minimap._map_rect().get_center()
		var before_closed: Vector3 = world.mayor_camera.target
		world.first_click_guard = true
		await _push_left_click(_panel_screen_point(w_minimap, center_local))
		w_outside_ok = _rcheck(
			not world.first_click_guard, "world.closed_passthrough"
		) and w_outside_ok
		w_outside_ok = _rcheck(
			world.mayor_camera.target.is_equal_approx(before_closed),
			"world.closed_no_recentre"
		) and w_outside_ok
		w_minimap.set_open(true)
		await get_tree().process_frame

		# Pad A on the focused panel recentres to the map centre, not a build.
		w_minimap.reset_view()
		w_minimap.refresh()
		w_minimap.grab_focus()
		w_pad_ok = _rcheck(w_minimap.has_focus(), "world.pad_focus") and w_pad_ok
		var center_world: Vector2 = w_minimap.fit_rect().get_center()
		var before_pad_count := int(world.core.world_placement_count())
		var before_pad_checksum := str(world.core.world_placement_checksum())
		var pad_world_event := InputEventJoypadButton.new()
		pad_world_event.button_index = JOY_BUTTON_A
		pad_world_event.pressed = true
		world._input(pad_world_event)
		var pad_target: Vector3 = world.mayor_camera.target
		w_pad_ok = _rcheck(
			_near(pad_target.x, center_world.x) and _near(pad_target.z, center_world.y),
			"world.pad_target"
		) and w_pad_ok
		w_readonly_ok = _rcheck(
			int(world.core.world_placement_count()) == before_pad_count
			and str(world.core.world_placement_checksum()) == before_pad_checksum,
			"world.pad_readonly"
		) and w_readonly_ok

		# Reduced motion: the snap path has no Tween and applies in-frame.
		world.mayor_camera.set_reduced_motion(true)
		var before_instant: Vector3 = world.mayor_camera.target
		w_minimap.set_open(true)
		w_minimap.reset_view()
		w_minimap.refresh()
		var instant_world: Vector2 = w_minimap.fit_rect().get_center() + Vector2(-24.0, 19.0)
		w_minimap.recentre_at(w_minimap.world_to_panel(instant_world))
		w_readonly_ok = _rcheck(
			not world.mayor_camera.is_view_easing()
			and _near(world.mayor_camera.target.x, instant_world.x)
			and _near(world.mayor_camera.target.z, instant_world.y)
			and not world.mayor_camera.target.is_equal_approx(before_instant),
			"world.reduced_motion_snap"
		) and w_readonly_ok
		world.mayor_camera.set_reduced_motion(false)
		w_readonly_ok = _rcheck(
			int(world.core.world_placement_count()) == before_placements
			and str(world.core.world_placement_checksum()) == before_checksum
			and str(world.core.construction_checksum()) == before_construction
			and str(world.core.population_checksum()) == before_population
			and FileAccess.file_exists(save_path) == save_before,
			"world.final_readonly"
		) and w_readonly_ok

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
	var r_click_flag := 1 if (r_click_ok and w_click_ok) else 0
	var r_clamp_flag := 1 if (r_clamp_ok and w_clamp_ok) else 0
	# `outside=0` records that outside/closed clicks were not handled or consumed.
	var r_outside_flag := 0 if (r_outside_ok and w_outside_ok) else 1
	var r_readonly_flag := 1 if (r_readonly_ok and w_readonly_ok) else 0
	var r_pad_flag := 1 if (r_pad_ok and w_pad_ok) else 0
	var r_i18n_flag := 1 if (i18n_ok and w_i18n_ok) else 0
	var rot90_flag := 1 if rot90_ok else 0
	var rot180_flag := 1 if rot180_ok else 0
	var rot270_flag := 1 if rot270_ok else 0
	var span_flag := 1 if span_ok else 0
	var rot_readonly_flag := 1 if rot_readonly_ok else 0
	var all_ok: bool = _failures.is_empty() and empty_ok and roads_ok and placements_ok \
		and camera_ok and toggle_ok and readonly_ok and i18n_ok and throttle_ok \
		and zoom_ok and clamp_ok and pan_ok and reset_ok and layers_ok and pad_ok \
		and r_click_ok and r_clamp_ok and r_outside_ok and r_readonly_ok \
		and r_pad_ok and w_click_ok and w_clamp_ok and w_outside_ok \
		and w_readonly_ok and w_pad_ok and w_i18n_ok \
		and rot90_ok and rot180_ok and rot270_ok and span_ok and rot_readonly_ok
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
		print(
			"MINIMAP_RECENTRE status=ok checks=%d click=%d clamp=%d outside=%d readonly=%d pad=%d i18n=%d"
			% [
				_recentre_checks, r_click_flag, r_clamp_flag, r_outside_flag,
				r_readonly_flag, r_pad_flag, r_i18n_flag,
			]
		)
		print(
			"MINIMAP_ROTATION status=ok checks=%d rot90=%d rot180=%d rot270=%d span=%d readonly=%d"
			% [
				_rotation_checks, rot90_flag, rot180_flag, rot270_flag,
				span_flag, rot_readonly_flag,
			]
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


func _placements_state(_limit: int = Minimap.MAX_PLACEMENTS) -> Dictionary:
	_placement_calls += 1
	_placement_limit = _limit
	return _placements


func _camera_state() -> Dictionary:
	return {"x": _camera_x, "z": _camera_z, "yaw_deg": _camera_yaw}


func _recentre_target(point: Vector2) -> void:
	_recentre_calls += 1
	_last_recentre = point


func _pseudo_len(text: String) -> int:
	return maxi(text.length() + 2, ceili(float(text.length()) * 1.3))



func _panel_screen_point(control: Control, local: Vector2) -> Vector2:
	return control.get_global_transform_with_canvas() * local


func _push_left_click(screen_pos: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = screen_pos
	press.global_position = screen_pos
	get_viewport().push_input(press)
	await get_tree().process_frame
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = screen_pos
	release.global_position = screen_pos
	get_viewport().push_input(release)
	await get_tree().process_frame


func _placement(
	id: int, center: Vector3, width: float, depth: float, residents: int,
	jobs: int, rotation_deg = 0
) -> Dictionary:
	return {
		"id": id,
		"center": PackedFloat32Array([center.x, center.y, center.z]),
		"footprint": PackedFloat32Array([width, depth]),
		"rotation_deg": rotation_deg,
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


func _expected_rot_corners(center: Vector2, size: Vector2, rotation_deg: float) -> PackedVector2Array:
	var half := size * 0.5
	var rot := deg_to_rad(rotation_deg)
	return PackedVector2Array([
		center + Vector2(-half.x, -half.y).rotated(rot),
		center + Vector2(half.x, -half.y).rotated(rot),
		center + Vector2(half.x, half.y).rotated(rot),
		center + Vector2(-half.x, half.y).rotated(rot),
	])


func _span_of(points: PackedVector2Array) -> Vector2:
	if points.is_empty():
		return Vector2.ZERO
	var lo := points[0]
	var hi := points[0]
	for point in points:
		lo = lo.min(point)
		hi = hi.max(point)
	return hi - lo


func _span_match(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	return _span_match_vec(_span_of(a), _span_of(b))


func _span_match_vec(sa: Vector2, sb: Vector2) -> bool:
	return _near(sa.x, sb.x) and _near(sa.y, sb.y)


func _same_corner(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	if a.size() != b.size():
		return false
	for point in a:
		if not b.has(point):
			return false
	return true


func _rotcheck(condition: bool, label: String) -> bool:
	_rotation_checks += 1
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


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


func _rcheck(condition: bool, label: String) -> bool:
	_recentre_checks += 1
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition
