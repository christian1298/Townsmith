extends Node

## Deterministic UI screenshot capture harness for the visual regression tool.
##
## Every view is built from the real scene at a fixed 1920x1080 offscreen
## SubViewport, frozen before a single process tick (no clock, no autosave, no
## terrain streaming), drawn for a few frames, and saved as `<out>/<name>.png`.
##
## Run display-backed (Godot's headless driver is the dummy renderer and
## cannot read back a viewport texture):
##
##   godot --path godot res://visual_capture.tscn -- --out /tmp/opencode/ui-shots
##   godot --path godot res://visual_capture.tscn -- --out DIR --views hud,dashboard
##   godot --path godot res://visual_capture.tscn -- --list
##
## `scripts/visual_regression.sh` owns baseline/compare/JSON handling; this
## scene only renders and writes PNGs, then prints one marker per view plus a
## final `VISUAL_CAPTURE status=...` line.
##
## Determinism: reduced motion (no tweens/transitions), English locale, a fresh
## isolated `user://` per run (the shell script sets XDG_*), a fixed viewport,
## and the world-backed views hide the 3D branch so only UI is captured. The
## world scene is frozen right after `_ready`, so `_game_seconds` stays 0 and no
## autosave/lifecycle tick ever runs.

const MainMenuScene = preload("res://main_menu.tscn")
const WorldScene = preload("res://world_placement.tscn")
const DistrictPanelScene = preload("res://district_panel.tscn")
const MenuSettings = preload("res://menu_settings.gd")

const VIEW_SIZE := Vector2i(1920, 1080)
## Stable capture order. The manifest sorts by name, but rendering one world
## instance for hud/dashboard/build_catalog keeps a run short.
const VIEW_NAMES := [
	"main_menu",
	"settings",
	"hud",
	"dashboard",
	"build_catalog",
	"district_panel",
]
## Frames drawn before the readback; more than one so deferred layout and
## focus-ring updates have settled.
const SETTLE_FRAMES := 3

var _out_dir := ""
var _views: Array = []
var _viewport: SubViewport
var _failures := 0


func _ready() -> void:
	match _parse_args():
		"ok":
			_run()
		"listed":
			get_tree().quit(0)
		_:
			get_tree().quit(2)


func _parse_args() -> String:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		match arg:
			"--out":
				index += 1
				if index >= args.size():
					_usage("--out needs a directory")
					return "invalid"
				_out_dir = args[index]
			"--views":
				index += 1
				if index >= args.size():
					_usage("--views needs a comma-separated list")
					return "invalid"
				var requested: Array = []
				for raw in String(args[index]).split(",", false):
					var name := String(raw).strip_edges()
					if name.is_empty():
						continue
					if not VIEW_NAMES.has(name):
						_usage("unknown view: %s" % name)
						return "invalid"
					requested.append(name)
				if requested.is_empty():
					_usage("--views selected no view")
					return "invalid"
				_views = requested
			"--list":
				print("VISUAL_CAPTURE_VIEWS ", ",".join(VIEW_NAMES))
				return "listed"
			_:
				# Ignore engine-facing flags a caller may pass through.
				pass
		index += 1
	if _out_dir.is_empty():
		_usage("--out is required")
		return "invalid"
	if _views.is_empty():
		_views = VIEW_NAMES.duplicate()
	return "ok"


func _usage(reason: String) -> void:
	printerr("VISUAL_CAPTURE status=error reason=%s" % reason)
	printerr("usage: godot --path godot res://visual_capture.tscn -- --out DIR [--views a,b] [--list]")


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		printerr(
			"VISUAL_CAPTURE status=error reason=headless_no_framebuffer "
			+ "(Godot's headless driver uses the dummy renderer; run display-backed or under xvfb-run)"
		)
		get_tree().quit(2)
		return
	var absolute := ProjectSettings.globalize_path(_out_dir) if _out_dir.begins_with("res://") or _out_dir.begins_with("user://") else _out_dir
	if DirAccess.make_dir_recursive_absolute(absolute) != OK:
		printerr("VISUAL_CAPTURE status=error reason=out_dir path=%s" % _out_dir)
		get_tree().quit(1)
		return
	MenuSettings.apply_reduced_motion(true)
	_viewport = SubViewport.new()
	_viewport.name = "CaptureViewport"
	_viewport.size = VIEW_SIZE
	_viewport.transparent_bg = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.gui_disable_input = true
	add_child(_viewport)
	var captured := 0
	for view_name in _views:
		var ok := await _capture_view(String(view_name), absolute)
		if ok:
			captured += 1
		else:
			_failures += 1
	if _failures == 0:
		print("VISUAL_CAPTURE status=ok views=%d out=%s" % [captured, absolute])
		get_tree().quit(0)
	else:
		printerr("VISUAL_CAPTURE status=error views=%d failed=%d" % [captured, _failures])
		get_tree().quit(1)


func _frames(count: int) -> void:
	for _i in count:
		await get_tree().process_frame


func _capture_view(view_name: String, out_dir: String) -> bool:
	var root: Node = null
	match view_name:
		"main_menu":
			root = MainMenuScene.instantiate()
			_viewport.add_child(root)
			root._i18n.set_locale("en")
		"settings":
			root = MainMenuScene.instantiate()
			_viewport.add_child(root)
			root._i18n.set_locale("en")
			root._open_settings()
		"hud", "dashboard", "build_catalog":
			root = _build_world_view(view_name)
		"district_panel":
			root = DistrictPanelScene.instantiate()
			_viewport.add_child(root)
			root._i18n.set_locale("en")
			root._load_fixture()
		_:
			printerr("VISUAL_CAPTURE_VIEW name=%s status=error reason=unknown_view" % view_name)
			return false
	if root == null:
		printerr("VISUAL_CAPTURE_VIEW name=%s status=error reason=build_failed" % view_name)
		return false
	# Freeze before the first process tick: after this point nothing in the view
	# advances, so the captured frame is a pure function of the fixed fixtures.
	root.process_mode = Node.PROCESS_MODE_DISABLED
	await _frames(SETTLE_FRAMES)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := _viewport.get_texture().get_image()
	if image == null or image.is_empty():
		printerr("VISUAL_CAPTURE_VIEW name=%s status=error reason=empty_readback" % view_name)
		root.queue_free()
		await _frames(1)
		return false
	var path := out_dir.path_join("%s.png" % view_name)
	if image.save_png(path) != OK:
		printerr("VISUAL_CAPTURE_VIEW name=%s status=error reason=write_failed" % view_name)
		root.queue_free()
		await _frames(1)
		return false
	print(
		"VISUAL_CAPTURE_VIEW name=%s status=ok width=%d height=%d bytes=%d"
		% [view_name, image.get_width(), image.get_height(), FileAccess.get_file_as_bytes(path).size()]
	)
	root.queue_free()
	await _frames(1)
	return true


## Build one world-backed UI state. The 3D branch is hidden (cameras, terrain,
## weather, day/night) so a GPU/driver difference cannot move the baseline; the
## CanvasLayer UI stays visible.
func _build_world_view(view_name: String) -> Node:
	var world = WorldScene.instantiate()
	_viewport.add_child(world)
	world.i18n.set_locale("en")
	# No autosave, lifecycle clock, or focus auto-pause may tick in a capture.
	world.focus_auto_pause_enabled = false
	world.lifecycle_clock_enabled = false
	world._autosave_allowed = false
	world._autosave_enabled = false
	# The HUD prints the active save path. Pin it so the image cannot depend on
	# the isolated XDG home directory (or a developer's real profile path).
	world.save_path = "user://world_placement/slots/slot-1.json"
	world._update_hud()
	for child in world.get_children():
		if child is Node3D:
			child.visible = false
	match view_name:
		"dashboard":
			world._toggle_dashboard()
		"build_catalog":
			world._toggle_build_catalog()
	return world
