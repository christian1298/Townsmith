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
##   godot --path godot res://visual_capture.tscn -- --out DIR --theme light --scale 150
##   godot --path godot res://visual_capture.tscn -- --out DIR --matrix
##   godot --path godot res://visual_capture.tscn -- --list
##
## `--matrix` renders the full review matrix (dark/light/high_contrast themes at
## 100/150/200% UI scale) into `<out>/<theme>/<scale>/<view>.png`. `--themes`,
## `--scales`, and `--views` narrow it. UI scale is emulated with the viewport's
## 2D size override (the same logical layout as the app's content_scale_factor)
## and each themed run gets a Control wrapper carrying the built theme, because
## a SubViewport is its own theme scope. High contrast is the shipped
## `high_contrast` color mode on the dark theme; the app has no separate
## high-contrast theme mode.
##
## `scripts/visual_regression.sh` owns baseline/compare/JSON handling and
## `scripts/visual_matrix.sh` owns the review matrix; this scene only renders
## and writes PNGs, then prints one marker per view plus a final
## `VISUAL_CAPTURE status=...` line.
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
## Review matrix axes. High contrast is the color mode, not a theme mode.
const MATRIX_THEMES := ["dark", "light", "high_contrast"]
const MATRIX_SCALES := [100, 150, 200]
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
## Empty unless the caller asked for an explicit theme/scale run.
var _theme := ""
var _scale := 0
var _matrix := false
var _themes: Array = MATRIX_THEMES.duplicate()
var _scales: Array = MATRIX_SCALES.duplicate()
## Themed runs parent every view under one Control so the built Theme reaches
## Controls under CanvasLayers too (a SubViewport does not inherit the window
## theme). The plain regression path keeps adding views to the SubViewport
## directly, so its output is unchanged.
var _wrapper: Control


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
			"--matrix":
				_matrix = true
			"--theme":
				index += 1
				if index >= args.size() or not MATRIX_THEMES.has(String(args[index]).strip_edges()):
					_usage("--theme needs one of: %s" % ",".join(MATRIX_THEMES))
					return "invalid"
				_theme = String(args[index]).strip_edges()
			"--scale":
				index += 1
				if index >= args.size() or not MenuSettings.UI_SCALE_PERCENTS.has(int(String(args[index]))):
					_usage("--scale needs one of: 100,125,150,200")
					return "invalid"
				_scale = int(String(args[index]))
			"--themes":
				index += 1
				if index >= args.size():
					_usage("--themes needs a comma-separated list")
					return "invalid"
				var themes: Array = []
				for raw in String(args[index]).split(",", false):
					var theme_name := String(raw).strip_edges()
					if not MATRIX_THEMES.has(theme_name):
						_usage("unknown theme: %s" % theme_name)
						return "invalid"
					themes.append(theme_name)
				if themes.is_empty():
					_usage("--themes selected no theme")
					return "invalid"
				_themes = themes
			"--scales":
				index += 1
				if index >= args.size():
					_usage("--scales needs a comma-separated list")
					return "invalid"
				var scales: Array = []
				for raw in String(args[index]).split(",", false):
					var percent := int(String(raw).strip_edges())
					if not MenuSettings.UI_SCALE_PERCENTS.has(percent):
						_usage("unknown scale: %s" % raw)
						return "invalid"
					scales.append(percent)
				if scales.is_empty():
					_usage("--scales selected no scale")
					return "invalid"
				_scales = scales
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
	printerr("usage: godot --path godot res://visual_capture.tscn -- --out DIR [--views a,b] [--theme dark|light|high_contrast] [--scale 100|125|150|200] [--matrix [--themes ...] [--scales ...]] [--list]")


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
	if _matrix:
		for theme_name in _themes:
			for percent in _scales:
				var combo_dir := absolute.path_join(String(theme_name)).path_join(str(percent))
				if DirAccess.make_dir_recursive_absolute(combo_dir) != OK:
					printerr("VISUAL_CAPTURE_COMBO theme=%s scale=%d status=error reason=out_dir" % [theme_name, percent])
					_failures += 1
					continue
				_apply_combo(String(theme_name), int(percent))
				var combo_failures := 0
				for view_name in _views:
					var ok := await _capture_view(String(view_name), combo_dir)
					if ok:
						captured += 1
					else:
						_failures += 1
						combo_failures += 1
				print("VISUAL_CAPTURE_COMBO theme=%s scale=%d views=%d status=%s" % [
					theme_name, percent, _views.size(),
					"ok" if combo_failures == 0 else "error",
				])
	else:
		if _theme != "" or _scale != 0:
			_apply_combo(_theme if _theme != "" else "dark", _scale if _scale != 0 else 100)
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


## Apply one matrix cell: theme mode, color mode, UI scale, and the persisted
## settings the real scenes read on `_ready` (the isolated XDG home keeps this
## out of a developer profile). The 2D size override gives the same logical
## layout as `Window.content_scale_factor` while the PNG stays 1920x1080.
func _apply_combo(theme_name: String, percent: int) -> void:
	_theme = theme_name
	_scale = percent
	var color_mode := "high_contrast" if theme_name == "high_contrast" else "off"
	var ui_theme := "dark" if theme_name == "high_contrast" else theme_name
	MenuSettings.apply_ui_theme(ui_theme)
	MenuSettings.apply_color_mode(color_mode)
	UiTheme.apply_mode(ui_theme)
	_write_capture_settings(ui_theme, color_mode, percent)
	if _wrapper == null:
		_wrapper = Control.new()
		_wrapper.name = "CaptureThemeRoot"
		_wrapper.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_viewport.add_child(_wrapper)
		_wrapper.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_wrapper.theme = UiTheme.build()
	_viewport.size_2d_override = Vector2i(
		VIEW_SIZE.x * 100 / percent, VIEW_SIZE.y * 100 / percent
	)
	_viewport.size_2d_override_stretch = true


func _write_capture_settings(ui_theme: String, color_mode: String, percent: int) -> void:
	var path := MenuSettings.active_settings_path()
	var config := ConfigFile.new()
	config.load(path)
	config.set_value("display", "ui_scale", percent / 100.0)
	config.set_value("accessibility", "ui_theme", ui_theme)
	config.set_value("accessibility", "color_mode", color_mode)
	config.set_value("accessibility", "reduced_motion", true)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(path.get_base_dir())
	)
	config.save(path)


## Views go under the themed wrapper in combo runs and straight into the
## SubViewport otherwise, keeping the plain regression output unchanged.
func _parent() -> Node:
	return _wrapper if _wrapper != null else _viewport


func _capture_view(view_name: String, out_dir: String) -> bool:
	var root: Node = null
	match view_name:
		"main_menu":
			root = MainMenuScene.instantiate()
			_parent().add_child(root)
			root._i18n.set_locale("en")
		"settings":
			root = MainMenuScene.instantiate()
			_parent().add_child(root)
			root._i18n.set_locale("en")
			root._open_settings()
		"hud", "dashboard", "build_catalog":
			root = _build_world_view(view_name)
		"district_panel":
			root = DistrictPanelScene.instantiate()
			_parent().add_child(root)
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
	_parent().add_child(world)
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
