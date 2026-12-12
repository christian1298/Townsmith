extends Node3D

## Fixed chunk rebuild budget benchmark.
##
## The camera follows `benchmarks/routes/chunk_budget_v1.json` over the seeded
## Phase 0 terrain while `TerrainStreamer` rebuilds chunks. Warm-up is excluded;
## the measured window records per-frame commit counts and apply times, queue
## depth, and budget deferrals. Headless runs emit exactly one `CHUNK_BUDGET`
## marker and write the same numbers as JSON.
##
## Run:
##   godot --headless --path godot res://chunk_budget_bench.tscn -- \
##     --route benchmarks/routes/chunk_budget_v1.json \
##     --output benchmarks/results/chunk_budget_run.json --budget-ms 2.0

const TerrainStreamer = preload("res://terrain_streamer.gd")
const BenchRoute = preload("res://bench_route.gd")
const ChunkBudget = preload("res://chunk_budget.gd")

const SEED := 2026
const DEFAULT_BUDGET_MS := 2.0

var streamer
var camera: Camera3D
var route: Dictionary = {}
var waypoints: Array = []
var route_id := "unknown"
var route_path := ""
var output_path := ""
var duration_s := 24.0
var warmup_s := 4.0
var budget_ms := DEFAULT_BUDGET_MS
var elapsed := 0.0
var profiling := false
var finished := false
var last_usec := 0
var frame_samples_ms: Array[float] = []

func _ready() -> void:
	_configure_target_window()
	var args := OS.get_cmdline_user_args()
	route_path = _arg(args, "--route", _project_root().path_join("benchmarks/routes/chunk_budget_v1.json"))
	output_path = _arg(args, "--output", _project_root().path_join("benchmarks/results/chunk_budget_run.json"))
	var duration_override := _arg(args, "--duration", "")
	var warmup_override := _arg(args, "--warmup", "")
	var budget_arg := _arg(args, "--budget-ms", "")
	if budget_arg != "":
		if not budget_arg.is_valid_float():
			push_error("--budget-ms expects a number (got '%s')" % budget_arg)
			get_tree().quit(2)
			return
		budget_ms = maxf(float(budget_arg), 0.0)
	if not _load_route(route_path):
		get_tree().quit(1)
		return
	if duration_override != "":
		duration_s = maxf(float(duration_override), 0.001)
	else:
		duration_s = float(route.get("duration_seconds", 24.0))
	if warmup_override != "":
		warmup_s = maxf(float(warmup_override), 0.0)
	else:
		warmup_s = float(route.get("warmup_seconds", 4.0))
	_build_world()
	last_usec = Time.get_ticks_usec()

func _arg(args: PackedStringArray, name: String, fallback: String) -> String:
	var index := args.find(name)
	if index >= 0 and index + 1 < args.size():
		return args[index + 1]
	return fallback

func _project_root() -> String:
	return ProjectSettings.globalize_path("res://").path_join("..").simplify_path()

func _load_route(path: String) -> bool:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("Could not read chunk budget route: " + path)
		return false
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Chunk budget route is not a JSON object: " + path)
		return false
	route = parsed
	waypoints = route.get("waypoints", [])
	if waypoints.size() < 2:
		push_error("Chunk budget route needs at least two waypoints")
		return false
	route_id = str(route.get("id", "unknown"))
	return true

func _build_world() -> void:
	streamer = TerrainStreamer.new()
	streamer.name = "TerrainStreamer"
	streamer.seed = SEED
	streamer.view_radius = 2
	streamer.keep_radius = 3
	streamer.builds_per_frame = 2
	streamer.rebuild_budget_ms = budget_ms
	add_child(streamer)

	camera = Camera3D.new()
	camera.current = true
	camera.far = 1500.0
	add_child(camera)
	_apply_route(0.0)
	streamer.bind_camera(camera)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50.0, -30.0, 0.0)
	light.light_energy = 1.2
	add_child(light)

	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.55, 0.72, 0.9)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.75, 0.8, 0.9)
	environment.ambient_light_energy = 0.55
	world_environment.environment = environment
	add_child(world_environment)

func _configure_target_window() -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0

func _process(delta: float) -> void:
	if finished or camera == null:
		return
	elapsed += delta
	var t := clampf((elapsed - warmup_s) / maxf(duration_s, 0.001), 0.0, 1.0)
	_apply_route(t)

	var now := Time.get_ticks_usec()
	var frame_ms := float(now - last_usec) / 1000.0
	last_usec = now
	if elapsed >= warmup_s:
		if not profiling:
			profiling = true
			streamer.start_rebuild_profile()
			frame_samples_ms.clear()
		if frame_ms > 0.0 and frame_ms < 1000.0:
			frame_samples_ms.append(frame_ms)
	if elapsed >= warmup_s + duration_s:
		_finish()

func _apply_route(t: float) -> void:
	if waypoints.size() < 2:
		return
	var left: Dictionary = waypoints[0]
	var right: Dictionary = waypoints[waypoints.size() - 1]
	for index in range(waypoints.size() - 1):
		var a: Dictionary = waypoints[index]
		var b: Dictionary = waypoints[index + 1]
		if t <= float(b.get("t", 1.0)):
			left = a
			right = b
			break
	var span := maxf(float(right.get("t", 1.0)) - float(left.get("t", 0.0)), 0.0001)
	var f := clampf((t - float(left.get("t", 0.0))) / span, 0.0, 1.0)
	var a_pos: Array = left.get("position", [0, 50, 0])
	var b_pos: Array = right.get("position", [0, 50, 0])
	var a_look: Array = left.get("look_at", [0, 0, 0])
	var b_look: Array = right.get("look_at", [0, 0, 0])
	var pos := Vector3(float(a_pos[0]), float(a_pos[1]), float(a_pos[2])).lerp(
		Vector3(float(b_pos[0]), float(b_pos[1]), float(b_pos[2])), f)
	var look := Vector3(float(a_look[0]), float(a_look[1]), float(a_look[2])).lerp(
		Vector3(float(b_look[0]), float(b_look[1]), float(b_look[2])), f)
	BenchRoute.apply_pose(camera, pos, look)
	camera.fov = lerpf(float(left.get("fov", 70.0)), float(right.get("fov", 70.0)), f)

func _hardware_info() -> Dictionary:
	var window_size := DisplayServer.window_get_size()
	var info := {
		"os": OS.get_name(),
		"os_version": OS.get_version(),
		"processor": OS.get_processor_name(),
		"logical_processor_count": OS.get_processor_count(),
		"display_server": DisplayServer.get_name(),
		"window_size": [window_size.x, window_size.y],
		"vsync_mode": DisplayServer.window_get_vsync_mode(),
		"max_fps": Engine.max_fps,
		"refresh_rate_hz": DisplayServer.screen_get_refresh_rate(),
		"rendering_method": str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "unknown")),
	}
	var adapter := RenderingServer.get_video_adapter_name()
	if adapter != "":
		info["video_adapter"] = adapter
	var vendor := RenderingServer.get_video_adapter_vendor()
	if vendor != "":
		info["video_vendor"] = vendor
	var api := RenderingServer.get_video_adapter_api_version()
	if api != "":
		info["video_api"] = api
	return info

func _percentile(sorted_values: Array[float], fraction: float) -> float:
	return ChunkBudget.percentile(sorted_values, fraction)

func _finish() -> void:
	if finished:
		return
	finished = true
	var profile: Dictionary = streamer.finish_rebuild_profile()
	var sorted_frames := frame_samples_ms.duplicate()
	sorted_frames.sort()
	var frame_total := 0.0
	for value in sorted_frames:
		frame_total += value
	var frame_avg := frame_total / maxf(float(sorted_frames.size()), 1.0)
	var status := "ok"
	if int(profile.get("frames", 0)) <= 0:
		status = "error"
	elif int(profile.get("rebuilt", 0)) <= 0:
		status = "error"
	profile["status"] = status
	var result := {
		"format_version": 1,
		"suite": "chunk_budget",
		"status": status,
		"route": route_id,
		"route_path": route_path,
		"seed": SEED,
		"duration_s": duration_s,
		"warmup_s": warmup_s,
		"headless": DisplayServer.get_name() == "headless",
		"engine": Engine.get_version_info(),
		"hardware": _hardware_info(),
		"scene": {
			"view_radius": streamer.view_radius,
			"keep_radius": streamer.keep_radius,
			"builds_per_frame": streamer.builds_per_frame,
			"max_in_flight": streamer.max_in_flight,
		},
		"budget_ms": budget_ms,
		"frames": sorted_frames.size(),
		"frame_ms": {
			"mean": frame_avg,
			"p50": _percentile(sorted_frames, 0.50),
			"p95": _percentile(sorted_frames, 0.95),
			"max": sorted_frames[sorted_frames.size() - 1] if not sorted_frames.is_empty() else 0.0,
		},
		"rebuild": profile,
		"streaming": streamer.stats(),
		"marker": ChunkBudget.marker(profile),
	}
	_write(result)
	print(ChunkBudget.marker(profile))
	get_tree().quit(0 if status == "ok" else 1)

func _write(result: Dictionary) -> void:
	var directory := output_path.get_base_dir()
	if directory != "":
		DirAccess.make_dir_recursive_absolute(directory)
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if file == null:
		push_error("Could not write chunk budget result: " + output_path)
		return
	file.store_string(JSON.stringify(result, "  "))
	file.close()
