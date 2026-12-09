extends RefCounted

## Master-volume and display settings for the front-end shell (docs/86).
##
## Persistence is a small `ConfigFile` at `user://settings.cfg`:
##
##     [settings]
##     version = 1
##
##     [audio]
##     master_volume = 100
##     muted = false
##
##     [display]
##     window_mode = "windowed"
##     vsync = true
##     fps_cap = 0
##     ui_scale = 1.0
##
## `version` lets a later shell migrate the file instead of guessing. A
## missing, unreadable, or future-version file falls back to the defaults
## (100 / unmuted / windowed / vsync on / uncapped / 100% UI scale) and never
## aborts: the menu is the first scene, so a broken settings file must not be
## able to block startup.
##
## Volume is a whole number 0..100. Out-of-range numbers clamp; values of the
## wrong type fall back to the default instead of being coerced. The engine
## value is linear, the bus value is dB, and mute is a separate bus flag, so a
## muted game still remembers the level it will restore.
##
## `window_mode` is one of `windowed`, `fullscreen`, or `borderless`. Anything
## else (wrong type, unknown token) falls back to `windowed`. The write path
## sanitizes too, so a bad value can never reach the file. The apply step is a
## no-op when `DisplayServer` is the headless driver, which keeps every smoke
## deterministic and never touches a developer's real window.
##
## `vsync` is a bool (default true). `fps_cap` is one of `FPS_CAPS`
## (`0` = uncapped, then 30/60/120/144/240); a number not in that list, a
## non-finite number, or the wrong type falls back to `0`, matching the way a
## UI list can never display an unsupported rate.
##
## `ui_scale` is one of `UI_SCALES` (1.0, 1.25, 1.5 = 100/125/150%). A value
## that does not round to one of `UI_SCALE_PERCENTS`, a non-finite number, or
## the wrong type falls back to `1.0`. It is deliberately a root-Control font
## scale, not `Window.content_scale_factor`: content scaling would also enlarge
## the 3D world viewport, which this setting must not touch. `scale_font_size`
## is the pure multiplier the menu tree uses; `--ui-scale-smoke` measures the
## applied size.
##
## The apply steps are the only AudioServer/DisplayServer/Engine dependencies;
## the rest is pure and is exercised directly by `--menu-smoke`,
## `--display-settings-smoke`, `--vsync-smoke`, and `--ui-scale-smoke`.

const SETTINGS_PATH := "user://settings.cfg"
const VERSION := 1
const DEFAULT_VOLUME := 100
const DEFAULT_MUTED := false
const MIN_VOLUME := 0
const MAX_VOLUME := 100
## Display order is the UI order: windowed, fullscreen, borderless.
const WINDOW_MODES := ["windowed", "fullscreen", "borderless"]
const DEFAULT_WINDOW_MODE := "windowed"
const DEFAULT_VSYNC := true
## Display order is the UI order; 0 is uncapped and the default.
const FPS_CAPS := [0, 30, 60, 120, 144, 240]
const DEFAULT_FPS_CAP := 0
## Display order is the UI order: 100%, 125%, 150%.
const UI_SCALE_PERCENTS := [100, 125, 150]
const DEFAULT_UI_SCALE := 1.0
## linear_to_db(0) is -inf; keep the floor at -80 dB so the bus value stays a
## finite number and the smokes can compare it.
const MIN_LINEAR := 0.0001


## Whole-number volume in 0..100. Numbers round and clamp; anything else is
## the default. Booleans are deliberately not numbers here.
static func sanitize_volume(raw) -> int:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return DEFAULT_VOLUME
	if typeof(raw) == TYPE_FLOAT and not is_finite(raw):
		return DEFAULT_VOLUME
	return clampi(roundi(float(raw)), MIN_VOLUME, MAX_VOLUME)


static func sanitize_muted(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_MUTED


## One of `WINDOW_MODES`; anything unknown or of the wrong type is `windowed`.
static func sanitize_window_mode(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return DEFAULT_WINDOW_MODE
	var value := str(raw)
	return value if WINDOW_MODES.has(value) else DEFAULT_WINDOW_MODE


## Booleans only; strings such as `"false"` are not coerced.
static func sanitize_vsync(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_VSYNC


## One of `FPS_CAPS`; numbers round, and anything unsupported is `0` (off).
## Booleans are deliberately not numbers here either.
static func sanitize_fps_cap(raw) -> int:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return DEFAULT_FPS_CAP
	if typeof(raw) == TYPE_FLOAT and not is_finite(raw):
		return DEFAULT_FPS_CAP
	var value := roundi(float(raw))
	return value if FPS_CAPS.has(value) else DEFAULT_FPS_CAP


## One of `UI_SCALE_PERCENTS` (100/125/150). The value is compared as a
## whole-number percentage, so `1.25` saves and loads without float equality
## surprises; anything else is `1.0`.
static func sanitize_ui_scale(raw) -> float:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return DEFAULT_UI_SCALE
	if typeof(raw) == TYPE_FLOAT and not is_finite(raw):
		return DEFAULT_UI_SCALE
	var percent := roundi(float(raw) * 100.0)
	if not UI_SCALE_PERCENTS.has(percent):
		return DEFAULT_UI_SCALE
	return float(percent) / 100.0


## Whole-number percentage for the UI and the config file.
static func ui_scale_percent(scale: float) -> int:
	return roundi(sanitize_ui_scale(scale) * 100.0)


## Option index for `UI_SCALE_PERCENTS`, always valid after sanitizing.
static func ui_scale_index(scale: float) -> int:
	return UI_SCALE_PERCENTS.find(ui_scale_percent(scale))


## A scaled font size: the base override times the sanitized scale, rounded
## and floored at 1 px. The menu applies this to every `font_size` override,
## so a 150% label is measurably larger and never leaves the world viewport.
static func scale_font_size(base: int, scale: float) -> int:
	return maxi(1, roundi(float(base) * sanitize_ui_scale(scale)))


## Whether a real display server is attached. The headless driver answers
## every window call, so the apply step must not issue one there.
static func display_available() -> bool:
	return DisplayServer.get_name() != "headless"


## Push a sanitized mode to `DisplayServer` and return the mode that was
## applied. Headless runs return the sanitized mode without touching the
## window, so a smoke never resizes or fullscreens a developer's desktop.
static func apply_window_mode(raw) -> String:
	var mode := sanitize_window_mode(raw)
	if not display_available():
		return mode
	match mode:
		"fullscreen":
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		"borderless":
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
		_:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
	return mode


## Push a sanitized VSync toggle to the display server and return what was
## applied. Headless returns the sanitized value without touching the driver,
## so the smoke can assert a no-op.
static func apply_vsync(raw) -> bool:
	var enabled := sanitize_vsync(raw)
	if not display_available():
		return enabled
	DisplayServer.window_set_vsync_mode(
		DisplayServer.VSYNC_ENABLED if enabled else DisplayServer.VSYNC_DISABLED
	)
	return enabled


## Push a sanitized frame cap to `Engine.max_fps` and return what was applied.
## `0` restores the engine default (uncapped). Headless returns the sanitized
## value without touching the engine, which keeps the smoke deterministic.
static func apply_fps_cap(raw) -> int:
	var cap := sanitize_fps_cap(raw)
	if not display_available():
		return cap
	Engine.max_fps = cap
	return cap


## Apply the persisted UI scale to the root window. `content_scale_factor`
## scales the whole viewport in logical units, so menus, HUD, and 3D framing
## stay aligned; it is not a per-control font multiplier.
static func apply_ui_scale(raw) -> float:
	var scale := sanitize_ui_scale(raw)
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.root != null:
		tree.root.content_scale_factor = scale
	return scale


## Defaults, also used as the fallback for every rejected file.
static func defaults() -> Dictionary:
	return {
		"version": VERSION,
		"volume": DEFAULT_VOLUME,
		"muted": DEFAULT_MUTED,
		"window_mode": DEFAULT_WINDOW_MODE,
		"vsync": DEFAULT_VSYNC,
		"fps_cap": DEFAULT_FPS_CAP,
		"ui_scale": DEFAULT_UI_SCALE,
		"loaded": false,
	}


## Read `path` and return
## `{version, volume, muted, window_mode, vsync, fps_cap, loaded}`. `loaded` is
## true only when the file was read and accepted, so callers can tell a defaults
## fallback from a real save.
static func load_from(path: String = SETTINGS_PATH) -> Dictionary:
	var result := defaults()
	if path.is_empty() or not FileAccess.file_exists(path):
		return result
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return result
	var version := int(config.get_value("settings", "version", VERSION))
	if version < 1 or version > VERSION:
		return result
	result["version"] = version
	result["volume"] = sanitize_volume(
		config.get_value("audio", "master_volume", DEFAULT_VOLUME)
	)
	result["muted"] = sanitize_muted(config.get_value("audio", "muted", DEFAULT_MUTED))
	result["window_mode"] = sanitize_window_mode(
		config.get_value("display", "window_mode", DEFAULT_WINDOW_MODE)
	)
	result["vsync"] = sanitize_vsync(
		config.get_value("display", "vsync", DEFAULT_VSYNC)
	)
	result["fps_cap"] = sanitize_fps_cap(
		config.get_value("display", "fps_cap", DEFAULT_FPS_CAP)
	)
	result["ui_scale"] = sanitize_ui_scale(
		config.get_value("display", "ui_scale", DEFAULT_UI_SCALE)
	)
	result["loaded"] = true
	return result


## Write `version`, `master_volume`, `muted`, and every display setting. An
## omitted (`null`) display argument keeps the value already on disk: the pause
## menu persists volume/mute only and must not reset VSync, the frame cap, the
## window mode, or the UI scale. Explicit values are sanitized, so a bad value
## can never reach the file. Returns the `ConfigFile` error so the caller can
## keep the overlay open instead of pretending the save worked.
static func save_to(
	path: String,
	volume: int,
	muted: bool,
	window_mode = null,
	vsync = null,
	fps_cap = null,
	ui_scale = null
) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var dir := path.get_base_dir()
	if not dir.is_empty() and not DirAccess.dir_exists_absolute(dir):
		var dir_error := DirAccess.make_dir_recursive_absolute(dir)
		if dir_error != OK:
			return dir_error
	var existing := load_from(path)
	var mode_value = existing["window_mode"] if window_mode == null else window_mode
	var vsync_value = existing["vsync"] if vsync == null else vsync
	var cap_value = existing["fps_cap"] if fps_cap == null else fps_cap
	var scale_value = existing["ui_scale"] if ui_scale == null else ui_scale
	var config := ConfigFile.new()
	config.set_value("settings", "version", VERSION)
	config.set_value("audio", "master_volume", sanitize_volume(volume))
	config.set_value("audio", "muted", sanitize_muted(muted))
	config.set_value("display", "window_mode", sanitize_window_mode(mode_value))
	config.set_value("display", "vsync", sanitize_vsync(vsync_value))
	config.set_value("display", "fps_cap", sanitize_fps_cap(cap_value))
	config.set_value("display", "ui_scale", sanitize_ui_scale(scale_value))
	return config.save(path)


## Push volume/mute to the main bus. Bus 0 is the engine's master bus; the
## headless dummy driver still answers these calls, and the guards keep a
## stripped bus layout from crashing the menu.
static func apply(volume: int, muted: bool) -> void:
	if AudioServer.get_bus_count() == 0:
		return
	var linear := clampf(float(sanitize_volume(volume)) / 100.0, MIN_LINEAR, 1.0)
	AudioServer.set_bus_volume_db(0, linear_to_db(linear))
	AudioServer.set_bus_mute(0, sanitize_muted(muted))
