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
## Markers (printed once each):
##   MINIMAP status=ok checks=<n> roads=1 placements=1 camera=1 toggle=1 readonly=1 i18n=1
##   MINIMAP_SMOKE status=ok

const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")

var _checks := 0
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

	# EN/DE title; both locales must render a real string, not a missing key.
	var en_title: String = panel.title_text()
	i18n.set_locale("de")
	var de_title: String = panel.title_text()
	i18n.set_locale("en")
	var i18n_ok := _expect(en_title != "" and de_title != "", "i18n.nonempty")
	i18n_ok = _expect(en_title != de_title, "i18n.locales") and i18n_ok
	i18n_ok = _expect(
		not en_title.contains("!base.ui.") and not de_title.contains("!base.ui."), "i18n.keys"
	) and i18n_ok

	var roads_flag := 1 if roads_ok else 0
	var placements_flag := 1 if placements_ok else 0
	var camera_flag := 1 if camera_ok else 0
	var toggle_flag := 1 if toggle_ok else 0
	var readonly_flag := 1 if readonly_ok else 0
	var i18n_flag := 1 if i18n_ok else 0
	var all_ok: bool = _failures.is_empty() and empty_ok and roads_ok and placements_ok \
		and camera_ok and toggle_ok and readonly_ok and i18n_ok and throttle_ok
	if all_ok:
		print(
			"MINIMAP status=ok checks=%d roads=%d placements=%d camera=%d toggle=%d readonly=%d i18n=%d"
			% [
				_checks, roads_flag, placements_flag, camera_flag,
				toggle_flag, readonly_flag, i18n_flag,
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


func _digest() -> String:
	return JSON.stringify(_roads) + "|" + JSON.stringify(_placements)


func _expect(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition
