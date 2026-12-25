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
##     sound_cues = true
##     sound_cue_volume = 80
##
##     [display]
##     window_mode = "windowed"
##     vsync = true
##     fps_cap = 0
##     ui_scale = 1.0
##
##     [input]
##     sensitivity = 1.0
##     invert_y = false
##
##     [accessibility]
##     color_mode = "off"
##     ui_theme = "dark"
##     reduced_motion = false
##     toast_announcements = "polite"
##     toast_verbosity = "normal"
##
##     [gameplay]
##     autosave_seconds = 30
##     slot_sort = "name"
##     day_night = true
##     weather_visuals = true
##     weather_affects_sim = true
##     zone_auto_grow = false
##
##     [privacy]
##     crash_reports = "ask"
##
##     [notifications]
##     construction = "banner_history"
##     economy = "banner_history"
##     citizens = "banner_history"
##     multiplayer = "banner_history"
##     system = "banner_history"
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
## `ui_scale` is one of `UI_SCALE_PERCENTS` (1.0, 1.25, 1.5, 2.0 =
## 100/125/150/200%). A value that does not round to one of them, a non-finite
## number, or the wrong type falls back to `1.0`; a stored percentage above the
## largest option clamps to it. It is applied as the root window's
## `content_scale_factor`, so menus, HUD, and 3D framing scale together.
## `scale_font_size` is the pure multiplier the menu tree uses;
## `--ui-scale-smoke` measures the applied size.
##
## `reduced_motion` is a bool (default false, so the shipped camera and
## overlay motion is unchanged). When true, camera smoothing and the campaign
## intro snap to their final pose instead of interpolating; the world scene
## reads `ensure_reduced_motion_loaded` once at setup.
##
## `day_night` is a bool (default true) in `[gameplay]`. When false it pins the
## visual cycle at noon, the "stop the sky moving" counterpart to Reduced
## motion. It only changes the sun/moon light and ambient colour: simulation
## rate, save data, and checksums are untouched. The world reads the live value
## every frame through `ensure_day_night_loaded`, so Save applies without a
## scene reload.
##
## `weather_visuals` is a bool (default true) in `[gameplay]`. When false the
## world hides the rain/snow particle layer, the "stop the weather drawing"
## counterpart to `day_night`. It only toggles presentation: the deterministic
## day/seed forecast still exists, and simulation, saves, and checksums are
## untouched. The world reads the live value every frame through
## `ensure_weather_visuals_loaded`, so an edited file applies without a scene
## reload.
##
## `weather_affects_sim` is a bool (default true) in `[gameplay]`. It is the
## simulation counterpart to `weather_visuals`: when false, rain, snow, and
## winter leave construction speed and heating demand exactly neutral, so a
## save keeps the numbers it had before weather existed. When true the world
## configures the bridge weather clock from the simulated day and seed, and
## rain/snow slow construction while winter raises heating demand. The world
## reads the live value every frame through `ensure_weather_affects_sim_loaded`,
## so an edit or Save applies without a scene reload.
## `camera_edge_scroll` and `camera_zoom_to_cursor` are bools (both default
## false, both in `[gameplay]`). Edge scroll pans while the pointer is in the
## 8 px screen-edge band (interior dead zone, speed capped at the camera's
## `move_speed_mps`, blocked by modals/captured pointer/drags/text entry); zoom
## to cursor keeps the ground point under the pointer fixed across a wheel
## zoom. Both are read by `mayor_camera.gd` at `_ready`; Off/Off is the shipped
## keyboard-pan and centre-zoom behaviour, and neither touches simulation,
## saves, or checksums.
##
## `zone_auto_grow` is a bool (default false) in `[gameplay]`, persisted per
## profile like every other setting. When true the world attempts one ready
## painted zone cell per full simulated game day while the simulation runs,
## through the ordinary `world_place_blueprint` path. It adds no save field or
## checksum: Off is the shipped manual-only behaviour byte for byte. The
## world reads the live static every tick through `ensure_zone_auto_grow_loaded`
## and `save_zone_auto_grow` writes only this key so the F1 toggle can persist
## immediately without disturbing other settings previews.
##
## `toast_announcements` is one of `TOAST_ANNOUNCEMENT_MODES` (`off`,
## `polite`, `assertive`) and defaults to `polite`, so old files gain
## screen-reader toast announcements without a migration. `polite` announces
## informational/completion toasts politely and errors assertively;
## `assertive` makes every announcement assertive; `off` silences them. The
## world reads the live value at setup; it lives in `[accessibility]`, is per
## profile like every other setting, and unknown/wrong-typed values fall back
## to `polite`.
##
## `toast_verbosity` is one of `TOAST_VERBOSITY_LEVELS` (`minimal`, `normal`,
## `verbose`) and defaults to `normal`, so an old file keeps today's chatter.
## It only classifies announcements, never rewrites them: `minimal` keeps
## errors and focus-critical lines, `normal` keeps everything that shipped
## before this setting, and `verbose` also announces routine confirmations
## (camera presets, filter changes). `off` always wins over every level. It
## lives in `[accessibility]` beside `toast_announcements` and is read by
## `toast_a11y.gd`; unknown or wrong-typed values fall back to `normal`.
##
## `notification_prefs` maps the five toast categories (`construction`,
## `economy`, `citizens`, `multiplayer`, `system`) to `off`, `banner`, or
## `banner_history`, persisted under `[notifications]`. `banner` shows the
## transient line but writes no history row; `banner_history` does both. The
## `system` category always records `error` severities even when its banner is
## off, so a failure can never be silenced completely. The world sink reads the
## live dictionary on every toast, so a preview applies without a restart.
## Missing, unknown, or wrong-typed values fall back to the all-on default.
##
## `color_mode` is one of `ColorMode.MODES` (`off`, `high_contrast`,
## `protanopia`, `deuteranopia`, `tritanopia`). Unknown strings, wrong types,
## and null sanitize to `off`; the live value is `color_mode`, applied through
## `apply_color_mode` so the editor and menu read the same choice without a
## scene reload. It lives in `[accessibility]` and an audio-only save preserves
## it, like every other setting.
##
## `ui_theme` is one of `UI_THEME_MODES` (`dark`, `light`, `high_contrast`) and
## defaults to `dark`, the shipped long-session look; `light` and
## `high_contrast` are the accessibility variants (docs/13 §7). Unknown
## strings, wrong types, and null sanitize to `dark`. The
## live value is `ui_theme`, published through `apply_ui_theme`; the `UiTheme`
## autoload reads it at startup and re-applies the root theme live when the
## Settings row changes. It lives in `[accessibility]` beside `color_mode` and
## never touches saves or simulation state.
##
## `sensitivity` is the mouse-look multiplier shared by the editor and world
## cameras (`0.25`..`3.0`, step `0.05`, default `1.0`). Out-of-range numbers
## clamp, everything is quantized to the slider step, and the wrong type falls
## back to the default. `invert_y` is a bool (default false) that flips only the
## vertical look axis. Both are sanitized on load and on write. The statics
## `look_sensitivity`/`look_invert_y` are the live values the cameras read;
## `apply_camera_look`/`load_camera_look` update them, so a Save in the menu
## changes an already loaded camera without a scene reload. Nothing here
## touches the display, AudioServer, or InputMap, so headless stays a no-op.
##
## `autosave_seconds` is one of `AUTOSAVE_CHOICES` (`0` = Off, then 30 s,
## 5 min, 15 min); anything else, including null and the wrong type, falls back
## to `30`, which is exactly the cadence shipped before this setting existed.
## It lives in `[gameplay]` and is read once per world load through
## `ensure_autosave_loaded`; `0` disables the periodic write. The live value is
## pushed to a running world through `autosave_bus.changed` (a tiny static
## registry, not an autoload), so applying a new cadence swaps the timer without
## a reload. Applying is a preview: only `save_to` persists the value.
##
## `slot_sort` is the save-picker display order: `name` (slot order, default),
## `population` (highest population first), `age` (highest simulated day
## first), or `saved` (most recently saved file first by modification time). It lives in `[gameplay]` and is display-only: the picker never
## rewrites a save or a sidecar because of it. A hand-edited unknown token or
## the wrong type falls back to `name`, so a bad file cannot break the picker.
## `save_slot_sort` writes only this key so choosing a sort does not disturb
## unsaved Settings previews.
##
## `sound_cues` is a bool (default true) in `[audio]`. Off silences the
## procedural UI/city cue node (`sound_cues.gd`); the Master volume and mute
## still gate playback immediately, volume 0/mute never queues a stream, and an
## older file without the key loads as On. It lives in `[audio]` so an
## audio-only pause save preserves it beside volume/mute, and the main-menu and
## pause-menu rows preview and persist it through the shared helper.
##
## `sound_cue_volume` is a whole number 0..100 (default 80) in `[audio]`. It is
## the playback gain for the procedural cue node only: 100 plays the base cue
## at full level, 0 keeps playback at zero amplitude (no generated bytes or
## synth hashes change), while Master volume 0/mute and `sound_cues` Off still
## gate cues before anything is queued. Out-of-range numbers clamp and wrong
## types fall back to 80, so old files and hand-edited values stay safe. It is
## per-profile like every other setting and loaded through `ensure_*`/`apply_*`.
##
## `crash_reports` is one of `PrivacyConsent.MODES` (`off`, `ask`, `always`)
## and lives in `[privacy]`. `ask` is the default: the crash wrapper may write
## a local report, and the consent copy is shown in Settings and in the report.
## `off` suppresses every automatic capture, and `always` captures without the
## prompt. There is no upload path in this slice; the live value and the
## predicate live in `privacy_consent.gd` so the menu, the smoke, and
## `scripts/crash_report.sh` share one definition.
##
## The apply steps are the only AudioServer/DisplayServer/Engine dependencies;
## the rest is pure and is exercised directly by `--menu-smoke`,
## `--display-settings-smoke`, `--vsync-smoke`, `--ui-scale-smoke`, and
## `--camera-settings-smoke`.
##
## Persistence is per profile (`profile.gd`, docs/102): `default` keeps
## `user://settings.cfg` byte-for-byte and a named profile uses
## `user://profiles/<id>/settings.cfg`. Every function that takes a `path`
## accepts `ACTIVE_PATH` (the default) to use the live profile, or an explicit
## path (the smokes do this) unchanged. An explicit empty path still means an
## invalid target, as before.

const SETTINGS_PATH := "user://settings.cfg"
## Sentinel for "resolve the live profile's path". Never handed to ConfigFile.
const ACTIVE_PATH := "@active"
const Profile = preload("res://profile.gd")
const ColorMode = preload("res://color_mode.gd")
const PrivacyConsent = preload("res://privacy_consent.gd")
const VERSION := 1
const DEFAULT_VOLUME := 100
const DEFAULT_MUTED := false
const DEFAULT_SOUND_CUES := true
const DEFAULT_SOUND_CUE_VOLUME := 80
const MIN_VOLUME := 0
const MAX_VOLUME := 100
## Display order is the UI order: windowed, fullscreen, borderless.
const WINDOW_MODES := ["windowed", "fullscreen", "borderless"]
const DEFAULT_WINDOW_MODE := "windowed"
const DEFAULT_VSYNC := true
## Display order is the UI order; 0 is uncapped and the default.
const FPS_CAPS := [0, 30, 60, 120, 144, 240]
const DEFAULT_FPS_CAP := 0
## Display order is the UI order: 100%, 125%, 150%, 200%.
const UI_SCALE_PERCENTS := [100, 125, 150, 200]
const DEFAULT_UI_SCALE := 1.0
## Camera look: 0.25x .. 3.0x in 0.05 steps, 1.0x (the old fixed speed) default.
const SENSITIVITY_MIN := 0.25
const SENSITIVITY_MAX := 3.0
const SENSITIVITY_STEP := 0.05
const DEFAULT_SENSITIVITY := 1.0
const DEFAULT_INVERT_Y := false
const DEFAULT_COLOR_MODE := ColorMode.DEFAULT_MODE
## UI theme mode persisted in `[accessibility] ui_theme`. Dark is the shipped
## default; light is the accessibility variant and high_contrast the
## maximum-contrast variant (docs/13 §7). Display order is the UI order.
const UI_THEME_MODES := ["dark", "light", "high_contrast"]
const DEFAULT_UI_THEME := "dark"
## Locale code persisted in `[ui] language`; packs are validated at apply time.
const DEFAULT_LANGUAGE := "en"
## Reduced motion is off by default, so a missing file keeps the shipped
## interpolation. The live value is `reduced_motion`.
const DEFAULT_REDUCED_MOTION := false
## Screen-reader toast announcements: off / polite / assertive. Polite is the
## default and still makes errors assertive; see `toast_a11y.gd`.
const TOAST_ANNOUNCEMENT_MODES := ["off", "polite", "assertive"]
const DEFAULT_TOAST_ANNOUNCEMENTS := "polite"
## Announcement verbosity: minimal (errors and focus-critical lines only),
## normal (everything that shipped before this setting, the default), verbose
## (also routine confirmations). See `toast_a11y.gd` for the class rules.
const TOAST_VERBOSITY_LEVELS := ["minimal", "normal", "verbose"]
const DEFAULT_TOAST_VERBOSITY := "normal"
## Per-category notification preferences (docs/102). Every category defaults to
## `banner_history`, matching the shipped behaviour before the setting existed.
const NOTIFICATION_CATEGORIES := [
	"construction", "economy", "citizens", "multiplayer", "system",
]
const NOTIFICATION_MODES := ["off", "banner", "banner_history"]
const DEFAULT_NOTIFICATION_MODE := "banner_history"
const DEFAULT_NOTIFICATION_PREFS := {
	"construction": DEFAULT_NOTIFICATION_MODE,
	"economy": DEFAULT_NOTIFICATION_MODE,
	"citizens": DEFAULT_NOTIFICATION_MODE,
	"multiplayer": DEFAULT_NOTIFICATION_MODE,
	"system": DEFAULT_NOTIFICATION_MODE,
}
## Live values the cameras read. Updated by `apply_camera_look` and
## `load_camera_look`; never written outside this file.
static var look_sensitivity := DEFAULT_SENSITIVITY
static var look_invert_y := DEFAULT_INVERT_Y
static var _look_loaded := false
## Live audio mirror updated by `apply` (and `ensure_audio_loaded`), so the
## procedural cue node can gate playback immediately without re-reading disk.
static var live_volume := DEFAULT_VOLUME
static var live_muted := DEFAULT_MUTED
static var _audio_loaded := false
static var sound_cues := DEFAULT_SOUND_CUES
static var _sound_cues_loaded := false
## Live procedural cue playback volume (0..100, default 80). Read by
## `sound_cues.gd`; out-of-range/wrong-typed values sanitize to the default.
static var sound_cue_volume := DEFAULT_SOUND_CUE_VOLUME
static var _sound_cue_volume_loaded := false
## Live color mode read by the editor and menu. Updated by `apply_color_mode`
## and `load_color_mode`; the file path is the only persistence.
static var color_mode := DEFAULT_COLOR_MODE
static var _color_mode_loaded := false
## Live UI theme mode read by the `UiTheme` autoload. Updated by
## `apply_ui_theme` and `load_ui_theme`; the file path is the only persistence.
static var ui_theme := DEFAULT_UI_THEME
static var _ui_theme_loaded := false
## Live reduced-motion flag read by the cameras. Updated by
## `apply_reduced_motion` and `load_reduced_motion`; never written elsewhere.
static var reduced_motion := DEFAULT_REDUCED_MOTION
static var _reduced_motion_loaded := false
## Live toast-announcement mode read by the world. Updated by
## `apply_toast_announcements` and `load_toast_announcements`.
static var toast_announcements := DEFAULT_TOAST_ANNOUNCEMENTS
static var _toast_announcements_loaded := false
## Live announcement verbosity read by the world. Updated by
## `apply_toast_verbosity` and `load_toast_verbosity`.
static var toast_verbosity := DEFAULT_TOAST_VERBOSITY
static var _toast_verbosity_loaded := false
## Live per-category notification preferences read by the world's toast sink.
## Updated by `apply_notification_pref(s)`/`load_notification_prefs`.
static var notification_prefs: Dictionary = DEFAULT_NOTIFICATION_PREFS.duplicate()
static var _notification_prefs_loaded := false
## Autosave cadence in seconds (`0` = Off). Display order is the UI order; the
## default keeps the shipped 30-second behaviour. The world reads the current
## value at setup, then `autosave_bus.changed` hot-swaps a later edit into the
## running timer.
const AUTOSAVE_CHOICES := [0, 30, 300, 900]
const DEFAULT_AUTOSAVE_SECONDS := 30
static var autosave_seconds := DEFAULT_AUTOSAVE_SECONDS
static var _autosave_loaded := false
## Visual day/night cycle. On by default; Off pins the light at noon.
const DEFAULT_DAY_NIGHT := true
static var day_night := DEFAULT_DAY_NIGHT
static var _day_night_loaded := false
## Visual rain/snow layer. On by default; Off hides every weather particle.
const DEFAULT_WEATHER_VISUALS := true
static var weather_visuals := DEFAULT_WEATHER_VISUALS
static var _weather_visuals_loaded := false
## Weather simulation modifiers (construction speed, winter heating). On by
## default; Off keeps every modifier exactly neutral.
const DEFAULT_WEATHER_AFFECTS_SIM := true
static var weather_affects_sim := DEFAULT_WEATHER_AFFECTS_SIM
static var _weather_affects_sim_loaded := false
## Pointer camera behaviours. Both default off so an old file keeps the shipped
## keyboard-only pan and centre zoom. Live values are read by the Mayor camera.
const DEFAULT_CAMERA_EDGE_SCROLL := false
const DEFAULT_CAMERA_ZOOM_TO_CURSOR := false
static var camera_edge_scroll := DEFAULT_CAMERA_EDGE_SCROLL
static var _camera_edge_scroll_loaded := false
static var camera_zoom_to_cursor := DEFAULT_CAMERA_ZOOM_TO_CURSOR
static var _camera_zoom_to_cursor_loaded := false
## Opt-in automatic zone growth (docs/100 B-123). Off by default; persisted
## per profile under [gameplay] zone_auto_grow. No save field or checksum.
const DEFAULT_ZONE_AUTO_GROW := false
static var zone_auto_grow := DEFAULT_ZONE_AUTO_GROW
static var _zone_auto_grow_loaded := false

## Tiny static notification registry. GDScript 4 has no static signals, so the
## live world connects to this shared object's `changed` signal instead of the
## menu or an autoload. There is one instance per script resource, which every
## `preload("res://menu_settings.gd")` shares.
class AutosaveBus:
	signal changed(seconds: int)

static var autosave_bus := AutosaveBus.new()
## Save-picker sort order. `name` keeps slot order; the other two read the
## display-only `slot-N.info.json` sidecars and never touch the save JSON.
## Missing values sort last, and ties fall back to slot order.
const SLOT_SORTS := ["name", "population", "age", "saved"]
const DEFAULT_SLOT_SORT := "name"
## Crash-report consent: one of `CRASH_REPORT_MODES`; `ask` is the default.
## `off` writes nothing, `ask` and `always` allow a local report, and no mode
## uploads anything. The menu and the crash wrapper share this value.
const CRASH_REPORT_MODES := PrivacyConsent.MODES
const DEFAULT_CRASH_REPORTS := PrivacyConsent.DEFAULT_MODE
static var crash_reports := DEFAULT_CRASH_REPORTS
static var _crash_reports_loaded := false
## linear_to_db(0) is -inf; keep the floor at -80 dB so the bus value stays a
## finite number and the smokes can compare it.
const MIN_LINEAR := 0.0001


## `@active` resolves to the live profile; every other string is returned
## unchanged, so explicit paths (including `""`) keep their old meaning.
static func _resolve_path(path: String) -> String:
	if path == ACTIVE_PATH:
		return Profile.settings_path()
	return path


## The live profile id (`default` when no flag/env is set).
static func active_profile() -> String:
	return Profile.active_profile()


## The three paths for `id`; see `profile.gd`. Sanitizes the id.
static func profile_paths(id: String) -> Dictionary:
	return Profile.profile_paths(id)


## The live profile's settings file.
static func active_settings_path() -> String:
	return Profile.settings_path()


## The live profile's editor preferences file.
static func active_editor_prefs_path() -> String:
	return Profile.editor_prefs_path()


## The live profile's editor recently-used-materials file.
static func active_editor_recent_materials_path() -> String:
	return Profile.editor_recent_materials_path()


## The live profile's editor onboarding/objective state file.
static func active_onboarding_path() -> String:
	return Profile.onboarding_path()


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


## Booleans only; old or malformed files keep procedural sound cues On.
static func sanitize_sound_cues(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_SOUND_CUES


## Set the live sound-cue flag and mark it loaded. Returns the applied value.
static func apply_sound_cues(raw) -> bool:
	sound_cues = sanitize_sound_cues(raw)
	_sound_cues_loaded = true
	return sound_cues


## Read `[audio] sound_cues` from `path` into the live value.
static func load_sound_cues(path: String = ACTIVE_PATH) -> bool:
	var state := load_from(path)
	return apply_sound_cues(state.get("sound_cues", DEFAULT_SOUND_CUES))


## Load the flag once per process; worlds/menus opened without a prior load
## call this so an older file gets the default On.
static func ensure_sound_cues_loaded(path: String = ACTIVE_PATH) -> bool:
	if _sound_cues_loaded:
		return sound_cues
	return load_sound_cues(path)


## Whole-number cue volume in 0..100. Numbers round and clamp; wrong types,
## booleans, null, and non-finite floats fall back to 80.
static func sanitize_sound_cue_volume(raw) -> int:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return DEFAULT_SOUND_CUE_VOLUME
	if typeof(raw) == TYPE_FLOAT and not is_finite(raw):
		return DEFAULT_SOUND_CUE_VOLUME
	return clampi(roundi(float(raw)), MIN_VOLUME, MAX_VOLUME)


## Set the live cue volume and mark it loaded. Returns the applied value.
static func apply_sound_cue_volume(raw) -> int:
	sound_cue_volume = sanitize_sound_cue_volume(raw)
	_sound_cue_volume_loaded = true
	return sound_cue_volume


## Read `[audio] sound_cue_volume` from `path` into the live value.
static func load_sound_cue_volume(path: String = ACTIVE_PATH) -> int:
	var state := load_from(path)
	return apply_sound_cue_volume(
		state.get("sound_cue_volume", DEFAULT_SOUND_CUE_VOLUME)
	)


## Load the cue volume once per process; older files without the key get 80.
static func ensure_sound_cue_volume_loaded(path: String = ACTIVE_PATH) -> int:
	if _sound_cue_volume_loaded:
		return sound_cue_volume
	return load_sound_cue_volume(path)


## Read the active profile's audio volume/mute into the live statics and push
## them to the Master bus once per process. Sound cues call this so a world
## opened directly still gates on the persisted volume/mute.
static func ensure_audio_loaded(path: String = ACTIVE_PATH) -> void:
	if _audio_loaded:
		return
	var state := load_from(path)
	apply(state.get("volume", DEFAULT_VOLUME), state.get("muted", DEFAULT_MUTED))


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


## One of `UI_SCALE_PERCENTS` (100/125/150/200). The value is compared as a
## whole-number percentage, so `1.25` saves and loads without float equality
## surprises; a stored percentage above the largest option clamps to it and
## anything else is `1.0`.
static func sanitize_ui_scale(raw) -> float:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return DEFAULT_UI_SCALE
	if typeof(raw) == TYPE_FLOAT and not is_finite(raw):
		return DEFAULT_UI_SCALE
	var percent := roundi(float(raw) * 100.0)
	var max_percent: int = UI_SCALE_PERCENTS[UI_SCALE_PERCENTS.size() - 1]
	if percent > max_percent:
		return float(max_percent) / 100.0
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
## so a 200% label is measurably larger and never leaves the world viewport.
static func scale_font_size(base: int, scale: float) -> int:
	return maxi(1, roundi(float(base) * sanitize_ui_scale(scale)))


## Camera look multiplier in `SENSITIVITY_MIN`..`SENSITIVITY_MAX`, quantized
## to `SENSITIVITY_STEP`. Out-of-range numbers clamp; a non-finite number or
## the wrong type is the default. Booleans are not numbers here.
static func sanitize_sensitivity(raw) -> float:
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return DEFAULT_SENSITIVITY
	if typeof(raw) == TYPE_FLOAT and not is_finite(raw):
		return DEFAULT_SENSITIVITY
	var value := clampf(float(raw), SENSITIVITY_MIN, SENSITIVITY_MAX)
	var steps := roundi((value - SENSITIVITY_MIN) / SENSITIVITY_STEP)
	return clampf(
		SENSITIVITY_MIN + float(steps) * SENSITIVITY_STEP,
		SENSITIVITY_MIN,
		SENSITIVITY_MAX
	)


## Booleans only; strings such as `"true"` are not coerced.
static func sanitize_invert_y(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_INVERT_Y


## One of `ColorMode.MODES`; null, wrong types, and unknown tokens are `off`.
## Lowercase locale code; anything malformed falls back to `en`. Whether the
## code is actually available (built-in or an installed pack) is decided by
## `WorldI18n.set_locale`, which falls back to `en` for an unknown code.
static func sanitize_language(raw) -> String:
	if raw == null or (typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME):
		return DEFAULT_LANGUAGE
	var value := str(raw).strip_edges().to_lower().replace("-", "_")
	if value.is_empty() or value.length() > 16:
		return DEFAULT_LANGUAGE
	for index in value.length():
		var code := value.unicode_at(index)
		var ok := (code >= 97 and code <= 122) or (code >= 48 and code <= 57) or code == 95
		if not ok:
			return DEFAULT_LANGUAGE
	return value


static func sanitize_color_mode(raw) -> String:
	return ColorMode.sanitize(raw)


## Set the live color mode and mark it loaded, so a later
## `ensure_color_mode_loaded` does not overwrite it from disk. Returns the
## applied mode, which is what the menu preview and the smoke assert.
static func apply_color_mode(raw) -> String:
	color_mode = sanitize_color_mode(raw)
	_color_mode_loaded = true
	return color_mode


## Read `[accessibility] color_mode` from `path` into the live value.
static func load_color_mode(path: String = ACTIVE_PATH) -> String:
	var state := load_from(path)
	return apply_color_mode(state.get("color_mode", DEFAULT_COLOR_MODE))


## Load the color mode once per process. A scene opened directly (the editor)
## never passes through the menu's settings load, so it calls this in `_ready`.
static func ensure_color_mode_loaded(path: String = ACTIVE_PATH) -> String:
	if _color_mode_loaded:
		return color_mode
	return load_color_mode(path)


## One of `UI_THEME_MODES`; unknown values, wrong types, and null mean dark.
static func sanitize_ui_theme(raw) -> String:
	if typeof(raw) == TYPE_STRING or typeof(raw) == TYPE_STRING_NAME:
		var value := str(raw).strip_edges().to_lower()
		if UI_THEME_MODES.has(value):
			return value
	return DEFAULT_UI_THEME


## Set the live theme mode and mark it loaded, so a later
## `ensure_ui_theme_loaded` does not overwrite it from disk. Returns the applied
## mode, which is what the menu preview and the autoload read.
static func apply_ui_theme(raw) -> String:
	ui_theme = sanitize_ui_theme(raw)
	_ui_theme_loaded = true
	return ui_theme


## Read `[accessibility] ui_theme` from `path` into the live value.
static func load_ui_theme(path: String = ACTIVE_PATH) -> String:
	var state := load_from(path)
	return apply_ui_theme(state.get("ui_theme", DEFAULT_UI_THEME))


## Load the theme mode once per process. The `UiTheme` autoload calls this at
## startup so the persisted choice applies before the first scene builds.
static func ensure_ui_theme_loaded(path: String = ACTIVE_PATH) -> String:
	if _ui_theme_loaded:
		return ui_theme
	return load_ui_theme(path)


## Index of `raw` in `UI_THEME_MODES`, or 0 (dark) for the default.
static func ui_theme_index(raw) -> int:
	var index := UI_THEME_MODES.find(sanitize_ui_theme(raw))
	return index if index >= 0 else 0


## Booleans only; strings such as `"true"` are not coerced. Default false.
static func sanitize_reduced_motion(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_REDUCED_MOTION


## Set the live flag and mark it loaded. Returns the applied value, which is
## what the menu preview, the camera setup, and the smoke assert.
static func apply_reduced_motion(raw) -> bool:
	reduced_motion = sanitize_reduced_motion(raw)
	_reduced_motion_loaded = true
	return reduced_motion


## Read `[accessibility] reduced_motion` from `path` into the live value.
static func load_reduced_motion(path: String = ACTIVE_PATH) -> bool:
	var state := load_from(path)
	return apply_reduced_motion(
		state.get("reduced_motion", DEFAULT_REDUCED_MOTION)
	)


## Load the flag once per process. A world or editor scene opened directly
## never passes through the menu's settings load, so it calls this at setup.
static func ensure_reduced_motion_loaded(path: String = ACTIVE_PATH) -> bool:
	if _reduced_motion_loaded:
		return reduced_motion
	return load_reduced_motion(path)


## One of `TOAST_ANNOUNCEMENT_MODES`; anything else (including null and the
## wrong type) falls back to `polite`.
static func sanitize_toast_announcements(raw) -> String:
	var value := str(raw).strip_edges().to_lower() if raw != null else ""
	return value if TOAST_ANNOUNCEMENT_MODES.has(value) else DEFAULT_TOAST_ANNOUNCEMENTS


## Set the live mode and mark it loaded. Returns the applied mode.
static func apply_toast_announcements(raw) -> String:
	toast_announcements = sanitize_toast_announcements(raw)
	_toast_announcements_loaded = true
	return toast_announcements


## Read `[accessibility] toast_announcements` from `path` into the live value.
static func load_toast_announcements(path: String = ACTIVE_PATH) -> String:
	var state := load_from(path)
	return apply_toast_announcements(
		state.get("toast_announcements", DEFAULT_TOAST_ANNOUNCEMENTS)
	)


## Load the mode once per process; a world opened directly calls this at setup.
static func ensure_toast_announcements_loaded(path: String = ACTIVE_PATH) -> String:
	if _toast_announcements_loaded:
		return toast_announcements
	return load_toast_announcements(path)


static func toast_announcements_index(raw) -> int:
	return TOAST_ANNOUNCEMENT_MODES.find(sanitize_toast_announcements(raw))


## One of `TOAST_VERBOSITY_LEVELS`; anything else (including null and the wrong
## type) falls back to `normal`.
static func sanitize_toast_verbosity(raw) -> String:
	var value := str(raw).strip_edges().to_lower() if raw != null else ""
	return value if TOAST_VERBOSITY_LEVELS.has(value) else DEFAULT_TOAST_VERBOSITY


## Set the live verbosity and mark it loaded. Returns the applied level.
static func apply_toast_verbosity(raw) -> String:
	toast_verbosity = sanitize_toast_verbosity(raw)
	_toast_verbosity_loaded = true
	return toast_verbosity


## Read `[accessibility] toast_verbosity` from `path` into the live value.
static func load_toast_verbosity(path: String = ACTIVE_PATH) -> String:
	var state := load_from(path)
	return apply_toast_verbosity(
		state.get("toast_verbosity", DEFAULT_TOAST_VERBOSITY)
	)


## Load the level once per process; a world opened directly calls this at setup.
static func ensure_toast_verbosity_loaded(path: String = ACTIVE_PATH) -> String:
	if _toast_verbosity_loaded:
		return toast_verbosity
	return load_toast_verbosity(path)


static func toast_verbosity_index(raw) -> int:
	return TOAST_VERBOSITY_LEVELS.find(sanitize_toast_verbosity(raw))


## One of `NOTIFICATION_MODES`; null, wrong types, and unknown tokens fall back
## to `banner_history`, so a hand-edited file cannot hide history by accident.
static func sanitize_notification_mode(raw) -> String:
	var value := str(raw).strip_edges().to_lower() if raw != null else ""
	return value if NOTIFICATION_MODES.has(value) else DEFAULT_NOTIFICATION_MODE


## Known category or `system`, so an internal caller cannot introduce a sixth
## bucket or a null key.
static func notification_category(category) -> String:
	var value := str(category).strip_edges().to_lower() if category != null else ""
	return value if NOTIFICATION_CATEGORIES.has(value) else "system"


## A complete five-key dictionary with every value sanitized. Missing keys and
## non-dictionary input become the defaults instead of aborting.
static func sanitize_notification_prefs(raw) -> Dictionary:
	var source = raw if typeof(raw) == TYPE_DICTIONARY else {}
	var result := DEFAULT_NOTIFICATION_PREFS.duplicate()
	for category in NOTIFICATION_CATEGORIES:
		result[category] = sanitize_notification_mode(
			source.get(category, DEFAULT_NOTIFICATION_MODE)
		)
	return result


## Replace the live preferences atomically. This is the preview path used by
## the menu and Cancel/Reset; it never writes the settings file.
static func apply_notification_prefs(raw) -> Dictionary:
	notification_prefs = sanitize_notification_prefs(raw)
	_notification_prefs_loaded = true
	return notification_prefs.duplicate()


## Preview one category change; the next toast sees it without a restart.
static func apply_notification_pref(category, raw) -> String:
	var key := notification_category(category)
	var mode := sanitize_notification_mode(raw)
	notification_prefs[key] = mode
	_notification_prefs_loaded = true
	return mode


## Current mode for a category; never null and never out of range.
static func notification_mode(category) -> String:
	var key := notification_category(category)
	return sanitize_notification_mode(
		notification_prefs.get(key, DEFAULT_NOTIFICATION_MODE)
	)


## Whether this category may show a transient banner right now.
static func notification_banner_enabled(category) -> bool:
	return notification_mode(category) != "off"


## Whether this event may write a history row. `system` errors are always
## recorded, even when the category's banner is off, so failures cannot vanish.
static func notification_history_enabled(category, severity := "info") -> bool:
	var key := notification_category(category)
	if key == "system" and str(severity) == "error":
		return true
	return notification_mode(key) == "banner_history"


static func notification_mode_index(raw) -> int:
	return NOTIFICATION_MODES.find(sanitize_notification_mode(raw))


## Read all five `[notifications]` keys from `path` into the live dictionary.
static func load_notification_prefs(path: String = ACTIVE_PATH) -> Dictionary:
	var state := load_from(path)
	return apply_notification_prefs(
		state.get("notification_prefs", DEFAULT_NOTIFICATION_PREFS)
	)


## Load once per process; a world opened directly calls this at setup.
static func ensure_notification_prefs_loaded(path: String = ACTIVE_PATH) -> Dictionary:
	if _notification_prefs_loaded:
		return notification_prefs.duplicate()
	return load_notification_prefs(path)


## One of `AUTOSAVE_CHOICES`; numbers outside the list, other types, and null
## are the default (30). A float that matches a choice is accepted.
static func sanitize_autosave(raw) -> int:
	if typeof(raw) == TYPE_INT or typeof(raw) == TYPE_FLOAT:
		var value := int(raw)
		if AUTOSAVE_CHOICES.has(value):
			return value
	return DEFAULT_AUTOSAVE_SECONDS


## One of `SLOT_SORTS`; unknown tokens (including a hand-edited value), other
## types, and null are `name`, so a bad settings file can never break the
## picker. The token is trimmed and lowercased before matching.
static func sanitize_slot_sort(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return DEFAULT_SLOT_SORT
	var value := str(raw).strip_edges().to_lower()
	return value if SLOT_SORTS.has(value) else DEFAULT_SLOT_SORT


## Persist only `[gameplay] slot_sort`, preserving every other key in `path`
## (including a developer's real volume/display choices). A missing or
## unreadable file starts from an empty ConfigFile; the value is sanitized so a
## bad token can never reach the file.
static func save_slot_sort(raw, path: String = ACTIVE_PATH) -> Error:
	path = _resolve_path(path)
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var dir := path.get_base_dir()
	if not dir.is_empty() and not DirAccess.dir_exists_absolute(dir):
		var dir_error := DirAccess.make_dir_recursive_absolute(dir)
		if dir_error != OK:
			return dir_error
	var config := ConfigFile.new()
	config.load(path)
	config.set_value("gameplay", "slot_sort", sanitize_slot_sort(raw))
	return config.save(path)


## Set the live cadence and mark it loaded, then notify a running world when the
## value actually changes. This is the preview/apply path only: it never writes
## the settings file, so Cancel can restore the opening value without touching
## disk. Returns the applied seconds.
static func apply_autosave(raw) -> int:
	var next := sanitize_autosave(raw)
	var changed := next != autosave_seconds
	autosave_seconds = next
	_autosave_loaded = true
	if changed:
		autosave_bus.changed.emit(autosave_seconds)
	return autosave_seconds


## Read `[gameplay] autosave_seconds` from `path` into the live value.
static func load_autosave(path: String = ACTIVE_PATH) -> int:
	var state := load_from(path)
	return apply_autosave(state.get("autosave_seconds", DEFAULT_AUTOSAVE_SECONDS))


## Load the cadence once per process. The world scene calls this at setup so a
## world opened without the menu still honours the saved choice.
static func ensure_autosave_loaded(path: String = ACTIVE_PATH) -> int:
	if _autosave_loaded:
		return autosave_seconds
	return load_autosave(path)


## Visual day/night cycle: only a real bool is accepted. Null and wrong types
## fall back to On, so a hand-edited file cannot silently switch the sky off.
static func sanitize_day_night(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_DAY_NIGHT


## Set the live cycle flag and mark it loaded. Preview only: no file write.
static func apply_day_night(raw) -> bool:
	day_night = sanitize_day_night(raw)
	_day_night_loaded = true
	return day_night


## Read `[gameplay] day_night` from `path` into the live value.
static func load_day_night(path: String = ACTIVE_PATH) -> bool:
	var state := load_from(path)
	return apply_day_night(state.get("day_night", DEFAULT_DAY_NIGHT))


## Load the cycle flag once per process; the world's `_process` reads the live
## static every frame, so a later Save applies without a scene reload.
static func ensure_day_night_loaded(path: String = ACTIVE_PATH) -> bool:
	if _day_night_loaded:
		return day_night
	return load_day_night(path)


## Visual weather particles: only a real bool is accepted. Null and wrong types
## fall back to On, so a hand-edited file cannot silently hide the weather.
static func sanitize_weather_visuals(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_WEATHER_VISUALS


## Set the live weather-visuals flag and mark it loaded. Preview only.
static func apply_weather_visuals(raw) -> bool:
	weather_visuals = sanitize_weather_visuals(raw)
	_weather_visuals_loaded = true
	return weather_visuals


## Read `[gameplay] weather_visuals` from `path` into the live value.
static func load_weather_visuals(path: String = ACTIVE_PATH) -> bool:
	var state := load_from(path)
	return apply_weather_visuals(
		state.get("weather_visuals", DEFAULT_WEATHER_VISUALS)
	)


## Load the weather-visuals flag once per process; the world reads the live
## static every frame, so an edit applies without a scene reload.
static func ensure_weather_visuals_loaded(path: String = ACTIVE_PATH) -> bool:
	if _weather_visuals_loaded:
		return weather_visuals
	return load_weather_visuals(path)


## Weather simulation modifiers: only a real bool is accepted. Null and wrong
## types fall back to On, so a hand-edited file cannot silently drop the
## season's effect on construction and heating.
static func sanitize_weather_affects_sim(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_WEATHER_AFFECTS_SIM


## Set the live weather-simulation flag and mark it loaded. Preview only: no
## file write. Returns the applied value.
static func apply_weather_affects_sim(raw) -> bool:
	weather_affects_sim = sanitize_weather_affects_sim(raw)
	_weather_affects_sim_loaded = true
	return weather_affects_sim


## Read `[gameplay] weather_affects_sim` from `path` into the live value.
static func load_weather_affects_sim(path: String = ACTIVE_PATH) -> bool:
	var state := load_from(path)
	return apply_weather_affects_sim(
		state.get("weather_affects_sim", DEFAULT_WEATHER_AFFECTS_SIM)
	)


## Load the weather-simulation flag once per process; the world reads the live
## static every frame, so an edit applies without a scene reload.
static func ensure_weather_affects_sim_loaded(path: String = ACTIVE_PATH) -> bool:
	if _weather_affects_sim_loaded:
		return weather_affects_sim
	return load_weather_affects_sim(path)
## Booleans only; strings such as `"true"` are not coerced. Default off.
static func sanitize_camera_edge_scroll(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_CAMERA_EDGE_SCROLL


## Set the live edge-scroll flag and mark it loaded. Preview only: no file
## write. Returns the applied value.
static func apply_camera_edge_scroll(raw) -> bool:
	camera_edge_scroll = sanitize_camera_edge_scroll(raw)
	_camera_edge_scroll_loaded = true
	return camera_edge_scroll


## Read `[gameplay] camera_edge_scroll` from `path` into the live value.
static func load_camera_edge_scroll(path: String = ACTIVE_PATH) -> bool:
	var state := load_from(path)
	return apply_camera_edge_scroll(
		state.get("camera_edge_scroll", DEFAULT_CAMERA_EDGE_SCROLL)
	)


## Load the flag once per process; a camera opened without the menu calls this.
static func ensure_camera_edge_scroll_loaded(path: String = ACTIVE_PATH) -> bool:
	if _camera_edge_scroll_loaded:
		return camera_edge_scroll
	return load_camera_edge_scroll(path)


## Booleans only; strings such as `"true"` are not coerced. Default off.
static func sanitize_camera_zoom_to_cursor(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_CAMERA_ZOOM_TO_CURSOR


## Set the live zoom-to-cursor flag and mark it loaded. Preview only.
static func apply_camera_zoom_to_cursor(raw) -> bool:
	camera_zoom_to_cursor = sanitize_camera_zoom_to_cursor(raw)
	_camera_zoom_to_cursor_loaded = true
	return camera_zoom_to_cursor


## Read `[gameplay] camera_zoom_to_cursor` from `path` into the live value.
static func load_camera_zoom_to_cursor(path: String = ACTIVE_PATH) -> bool:
	var state := load_from(path)
	return apply_camera_zoom_to_cursor(
		state.get("camera_zoom_to_cursor", DEFAULT_CAMERA_ZOOM_TO_CURSOR)
	)


## Load the flag once per process; a camera opened without the menu calls this.
static func ensure_camera_zoom_to_cursor_loaded(path: String = ACTIVE_PATH) -> bool:
	if _camera_zoom_to_cursor_loaded:
		return camera_zoom_to_cursor
	return load_camera_zoom_to_cursor(path)


## Opt-in automatic zone growth: only a real bool is accepted. Null, strings,
## and wrong types fall back to Off, so a hand-edited file cannot enable
## automatic spending. The world calls ensure_* each tick; the F1 toggle uses
## save_zone_auto_grow to persist just this key.
static func sanitize_zone_auto_grow(raw) -> bool:
	if typeof(raw) == TYPE_BOOL:
		return raw
	return DEFAULT_ZONE_AUTO_GROW


## Set the live auto-grow flag and mark it loaded. Preview only: no file write.
static func apply_zone_auto_grow(raw) -> bool:
	zone_auto_grow = sanitize_zone_auto_grow(raw)
	_zone_auto_grow_loaded = true
	return zone_auto_grow


## Read `[gameplay] zone_auto_grow` from `path` into the live value.
static func load_zone_auto_grow(path: String = ACTIVE_PATH) -> bool:
	var state := load_from(path)
	return apply_zone_auto_grow(
		state.get("zone_auto_grow", DEFAULT_ZONE_AUTO_GROW)
	)


## Load the flag once per process; the world reads the live value every tick.
static func ensure_zone_auto_grow_loaded(path: String = ACTIVE_PATH) -> bool:
	if _zone_auto_grow_loaded:
		return zone_auto_grow
	return load_zone_auto_grow(path)


## Persist only `[gameplay] zone_auto_grow`, preserving every other key in
## `path` (including unsaved Settings previews elsewhere in the file). A
## missing or unreadable file starts from an empty ConfigFile; the value is
## sanitized so a bad value can never reach the file. Applies live on success.
static func save_zone_auto_grow(raw, path: String = ACTIVE_PATH) -> Error:
	path = _resolve_path(path)
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var dir := path.get_base_dir()
	if not dir.is_empty() and not DirAccess.dir_exists_absolute(dir):
		var dir_error := DirAccess.make_dir_recursive_absolute(dir)
		if dir_error != OK:
			return dir_error
	var config := ConfigFile.new()
	config.load(path)
	var value := sanitize_zone_auto_grow(raw)
	config.set_value("gameplay", "zone_auto_grow", value)
	var error := config.save(path)
	if error == OK:
		apply_zone_auto_grow(value)
	return error


## The live interval as `float` seconds; `0.0` means Off.
static func autosave_interval() -> float:
	return float(sanitize_autosave(ensure_autosave_loaded()))


## Index of `seconds` in `AUTOSAVE_CHOICES`, or the default's index.
static func autosave_index(seconds: int) -> int:
	var index := AUTOSAVE_CHOICES.find(sanitize_autosave(seconds))
	return index if index >= 0 else AUTOSAVE_CHOICES.find(DEFAULT_AUTOSAVE_SECONDS)


## One of `PrivacyConsent.MODES`; null, wrong types, and unknown tokens are
## `ask`. The write path sanitizes too, so a bad value can never reach the file.
static func sanitize_crash_reports(raw) -> String:
	return PrivacyConsent.sanitize(raw)


## Set the live consent mode and mark it loaded. Returns the applied value.
static func apply_crash_reports(raw) -> String:
	crash_reports = sanitize_crash_reports(raw)
	_crash_reports_loaded = true
	return crash_reports


## Read `[privacy] crash_reports` from `path` into the live value.
static func load_crash_reports(path: String = ACTIVE_PATH) -> String:
	var state := load_from(path)
	return apply_crash_reports(
		state.get("crash_reports", DEFAULT_CRASH_REPORTS)
	)


## Load the consent mode once per process. The menu's settings load and the
## standalone smoke call this; the wrapper reads the same key via
## `scripts/privacy_consent.sh`.
static func ensure_crash_reports_loaded(path: String = ACTIVE_PATH) -> String:
	if _crash_reports_loaded:
		return crash_reports
	return load_crash_reports(path)


## Whether a local crash report may be written for the live value.
static func crash_capture_enabled(mode = null) -> bool:
	return PrivacyConsent.capture_enabled(crash_reports if mode == null else mode)


## Whether the consent copy should be surfaced for the live value.
static func crash_should_prompt(mode = null) -> bool:
	return PrivacyConsent.should_prompt(crash_reports if mode == null else mode)


## OptionButton index for the mode; always valid after sanitizing.
static func crash_reports_index(mode) -> int:
	return PrivacyConsent.mode_index(mode)


## A multiplier that is always safe to divide by: the sanitized live value,
## never zero, never NaN/INF.
static func safe_look_sensitivity() -> float:
	var value := look_sensitivity
	if not is_finite(value) or value <= 0.0:
		return DEFAULT_SENSITIVITY
	return clampf(value, SENSITIVITY_MIN, SENSITIVITY_MAX)


## Set the live camera-look values and mark them loaded, so a later
## `ensure_camera_look_loaded` does not overwrite them from disk. Returns the
## applied pair, which is what the smoke asserts.
static func apply_camera_look(sensitivity_raw, invert_raw) -> Dictionary:
	look_sensitivity = sanitize_sensitivity(sensitivity_raw)
	look_invert_y = sanitize_invert_y(invert_raw)
	_look_loaded = true
	return {"sensitivity": look_sensitivity, "invert_y": look_invert_y}


## Read `[input]` from `path` into the live values. Called by the menu when it
## loads settings and by `ensure_camera_look_loaded`.
static func load_camera_look(path: String = ACTIVE_PATH) -> Dictionary:
	var state := load_from(path)
	return apply_camera_look(
		state.get("sensitivity", DEFAULT_SENSITIVITY),
		state.get("invert_y", DEFAULT_INVERT_Y)
	)


## Load the camera look once per process. A scene opened directly (the editor,
## a world scene) never passes through the menu's settings load, so its camera
## calls this in `_ready`. Missing or broken files fall back to the defaults and
## never touch the display.
static func ensure_camera_look_loaded(path: String = ACTIVE_PATH) -> Dictionary:
	if _look_loaded:
		return {"sensitivity": safe_look_sensitivity(), "invert_y": look_invert_y}
	return load_camera_look(path)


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
		"sound_cues": DEFAULT_SOUND_CUES,
		"sound_cue_volume": DEFAULT_SOUND_CUE_VOLUME,
		"window_mode": DEFAULT_WINDOW_MODE,
		"vsync": DEFAULT_VSYNC,
		"fps_cap": DEFAULT_FPS_CAP,
		"ui_scale": DEFAULT_UI_SCALE,
		"sensitivity": DEFAULT_SENSITIVITY,
		"invert_y": DEFAULT_INVERT_Y,
		"color_mode": DEFAULT_COLOR_MODE,
		"ui_theme": DEFAULT_UI_THEME,
		"language": DEFAULT_LANGUAGE,
		"reduced_motion": DEFAULT_REDUCED_MOTION,
		"toast_announcements": DEFAULT_TOAST_ANNOUNCEMENTS,
		"toast_verbosity": DEFAULT_TOAST_VERBOSITY,
		"notification_prefs": DEFAULT_NOTIFICATION_PREFS.duplicate(),
		"autosave_seconds": DEFAULT_AUTOSAVE_SECONDS,
		"slot_sort": DEFAULT_SLOT_SORT,
		"day_night": DEFAULT_DAY_NIGHT,
		"weather_visuals": DEFAULT_WEATHER_VISUALS,
		"weather_affects_sim": DEFAULT_WEATHER_AFFECTS_SIM,
		"camera_edge_scroll": DEFAULT_CAMERA_EDGE_SCROLL,
		"camera_zoom_to_cursor": DEFAULT_CAMERA_ZOOM_TO_CURSOR,
		"zone_auto_grow": DEFAULT_ZONE_AUTO_GROW,
		"crash_reports": DEFAULT_CRASH_REPORTS,
		"loaded": false,
	}


## Read `path` and return
## `{version, volume, muted, window_mode, vsync, fps_cap, ui_scale,
## sensitivity, invert_y, color_mode, language, reduced_motion,
## toast_announcements, toast_verbosity, autosave_seconds, day_night, weather_visuals,
## crash_reports, loaded}`. `loaded` is
## toast_announcements, autosave_seconds, day_night, camera_edge_scroll,
## camera_zoom_to_cursor, crash_reports, loaded}`. `loaded` is
## true only when the
## file was read and accepted, so callers can tell a defaults fallback from a
## real save.
static func load_from(path: String = ACTIVE_PATH) -> Dictionary:
	path = _resolve_path(path)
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
	result["sound_cues"] = sanitize_sound_cues(
		config.get_value("audio", "sound_cues", DEFAULT_SOUND_CUES)
	)
	result["sound_cue_volume"] = sanitize_sound_cue_volume(
		config.get_value(
			"audio", "sound_cue_volume", DEFAULT_SOUND_CUE_VOLUME
		)
	)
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
	result["sensitivity"] = sanitize_sensitivity(
		config.get_value("input", "sensitivity", DEFAULT_SENSITIVITY)
	)
	result["invert_y"] = sanitize_invert_y(
		config.get_value("input", "invert_y", DEFAULT_INVERT_Y)
	)
	result["color_mode"] = sanitize_color_mode(
		config.get_value("accessibility", "color_mode", DEFAULT_COLOR_MODE)
	)
	result["ui_theme"] = sanitize_ui_theme(
		config.get_value("accessibility", "ui_theme", DEFAULT_UI_THEME)
	)
	result["language"] = sanitize_language(
		config.get_value("ui", "language", DEFAULT_LANGUAGE)
	)
	result["reduced_motion"] = sanitize_reduced_motion(
		config.get_value("accessibility", "reduced_motion", DEFAULT_REDUCED_MOTION)
	)
	result["toast_announcements"] = sanitize_toast_announcements(
		config.get_value(
			"accessibility", "toast_announcements", DEFAULT_TOAST_ANNOUNCEMENTS
		)
	)
	result["toast_verbosity"] = sanitize_toast_verbosity(
		config.get_value(
			"accessibility", "toast_verbosity", DEFAULT_TOAST_VERBOSITY
		)
	)
	var notification_values := {}
	for category in NOTIFICATION_CATEGORIES:
		notification_values[category] = config.get_value(
			"notifications", category, DEFAULT_NOTIFICATION_MODE
		)
	result["notification_prefs"] = sanitize_notification_prefs(notification_values)
	result["autosave_seconds"] = sanitize_autosave(
		config.get_value("gameplay", "autosave_seconds", DEFAULT_AUTOSAVE_SECONDS)
	)
	result["slot_sort"] = sanitize_slot_sort(
		config.get_value("gameplay", "slot_sort", DEFAULT_SLOT_SORT)
	)
	result["day_night"] = sanitize_day_night(
		config.get_value("gameplay", "day_night", DEFAULT_DAY_NIGHT)
	)
	result["weather_visuals"] = sanitize_weather_visuals(
		config.get_value("gameplay", "weather_visuals", DEFAULT_WEATHER_VISUALS)
	)
	result["weather_affects_sim"] = sanitize_weather_affects_sim(
		config.get_value(
			"gameplay", "weather_affects_sim", DEFAULT_WEATHER_AFFECTS_SIM
		)
	)
	result["camera_edge_scroll"] = sanitize_camera_edge_scroll(
		config.get_value(
			"gameplay", "camera_edge_scroll", DEFAULT_CAMERA_EDGE_SCROLL
		)
	)
	result["camera_zoom_to_cursor"] = sanitize_camera_zoom_to_cursor(
		config.get_value(
			"gameplay", "camera_zoom_to_cursor", DEFAULT_CAMERA_ZOOM_TO_CURSOR
		)
	)
	result["zone_auto_grow"] = sanitize_zone_auto_grow(
		config.get_value("gameplay", "zone_auto_grow", DEFAULT_ZONE_AUTO_GROW)
	)
	result["crash_reports"] = sanitize_crash_reports(
		config.get_value("privacy", "crash_reports", DEFAULT_CRASH_REPORTS)
	)
	result["loaded"] = true
	return result


## Write `version`, `master_volume`, `muted`, and every display/input setting.
## An omitted (`null`) argument keeps the value already on disk: the pause menu
## persists volume/mute only and must not reset VSync, the frame cap, the
## window mode, the UI scale, or the camera look. Explicit values are
## sanitized, so a bad value can never reach the file. Returns the
## `ConfigFile` error so the caller can keep the overlay open instead of
## pretending the save worked.
static func save_to(
	path: String,
	volume: int,
	muted: bool,
	window_mode = null,
	vsync = null,
	fps_cap = null,
	ui_scale = null,
	sensitivity = null,
	invert_y = null,
	color_mode = null,
	autosave_seconds = null,
	reduced_motion = null,
	language = null,
	slot_sort = null,
	crash_reports = null,
	toast_announcements_value = null,
	notification_prefs_value = null,
	day_night_value = null,
	weather_visuals_value = null,
	camera_edge_scroll_value = null,
	camera_zoom_to_cursor_value = null,
	toast_verbosity_value = null,
	weather_affects_sim_value = null,
	zone_auto_grow_value = null,
	sound_cues_value = null,
	sound_cue_volume_value = null,
	ui_theme_value = null
) -> Error:
	path = _resolve_path(path)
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
	var sensitivity_value = (
		existing["sensitivity"] if sensitivity == null else sensitivity
	)
	var invert_value = existing["invert_y"] if invert_y == null else invert_y
	var color_value = existing["color_mode"] if color_mode == null else color_mode
	var theme_value = existing["ui_theme"] if ui_theme_value == null else ui_theme_value
	var language_value = existing["language"] if language == null else language
	var autosave_value := sanitize_autosave(
		existing["autosave_seconds"] if autosave_seconds == null else autosave_seconds
	)
	var reduced_motion_value = (
		existing["reduced_motion"] if reduced_motion == null else reduced_motion
	)
	var slot_sort_value = existing["slot_sort"] if slot_sort == null else slot_sort
	var day_night_enabled = (
		existing["day_night"] if day_night_value == null else day_night_value
	)
	var weather_visuals_enabled = (
		existing["weather_visuals"]
		if weather_visuals_value == null
		else weather_visuals_value
	)
	var weather_affects_sim_enabled = (
		existing["weather_affects_sim"]
		if weather_affects_sim_value == null
		else weather_affects_sim_value
	)
	var edge_scroll_enabled = (
		existing["camera_edge_scroll"]
		if camera_edge_scroll_value == null
		else camera_edge_scroll_value
	)
	var zoom_to_cursor_enabled = (
		existing["camera_zoom_to_cursor"]
		if camera_zoom_to_cursor_value == null
		else camera_zoom_to_cursor_value
	)
	var zone_auto_grow_enabled = (
		existing["zone_auto_grow"]
		if zone_auto_grow_value == null
		else zone_auto_grow_value
	)
	var crash_reports_value = (
		existing["crash_reports"] if crash_reports == null else crash_reports
	)
	var sound_cues_enabled = (
		existing["sound_cues"] if sound_cues_value == null else sound_cues_value
	)
	var sound_cue_volume_percent = (
		existing["sound_cue_volume"]
		if sound_cue_volume_value == null
		else sound_cue_volume_value
	)
	var sound_cue_volume_sanitized := sanitize_sound_cue_volume(
		sound_cue_volume_percent
	)
	var toast_announcements_mode = (
		existing["toast_announcements"]
		if toast_announcements_value == null
		else toast_announcements_value
	)
	var toast_verbosity_level = (
		existing["toast_verbosity"]
		if toast_verbosity_value == null
		else toast_verbosity_value
	)
	var notification_values = (
		existing["notification_prefs"]
		if notification_prefs_value == null
		else notification_prefs_value
	)
	var notification_prefs_sanitized := sanitize_notification_prefs(
		notification_values
	)
	var config := ConfigFile.new()
	# Preserve unrelated sections (for example `[live_pack]`, written by the
	# profile-local mod-manager live-pack selection) across a Settings save.
	if FileAccess.file_exists(path):
		config.load(path)
	config.set_value("settings", "version", VERSION)
	config.set_value("audio", "master_volume", sanitize_volume(volume))
	config.set_value("audio", "muted", sanitize_muted(muted))
	config.set_value(
		"audio", "sound_cues", sanitize_sound_cues(sound_cues_enabled)
	)
	config.set_value("audio", "sound_cue_volume", sound_cue_volume_sanitized)
	config.set_value("display", "window_mode", sanitize_window_mode(mode_value))
	config.set_value("display", "vsync", sanitize_vsync(vsync_value))
	config.set_value("display", "fps_cap", sanitize_fps_cap(cap_value))
	config.set_value("display", "ui_scale", sanitize_ui_scale(scale_value))
	config.set_value("input", "sensitivity", sanitize_sensitivity(sensitivity_value))
	config.set_value("input", "invert_y", sanitize_invert_y(invert_value))
	config.set_value("accessibility", "color_mode", sanitize_color_mode(color_value))
	config.set_value("accessibility", "ui_theme", sanitize_ui_theme(theme_value))
	config.set_value("ui", "language", sanitize_language(language_value))
	config.set_value(
		"accessibility", "reduced_motion", sanitize_reduced_motion(reduced_motion_value)
	)
	config.set_value(
		"accessibility",
		"toast_announcements",
		sanitize_toast_announcements(toast_announcements_mode)
	)
	config.set_value(
		"accessibility",
		"toast_verbosity",
		sanitize_toast_verbosity(toast_verbosity_level)
	)
	for category in NOTIFICATION_CATEGORIES:
		config.set_value(
			"notifications",
			category,
			str(notification_prefs_sanitized[category])
		)
	config.set_value("gameplay", "autosave_seconds", autosave_value)
	config.set_value("gameplay", "slot_sort", sanitize_slot_sort(slot_sort_value))
	config.set_value(
		"gameplay", "day_night", sanitize_day_night(day_night_enabled)
	)
	config.set_value(
		"gameplay",
		"weather_visuals",
		sanitize_weather_visuals(weather_visuals_enabled)
	)
	config.set_value(
		"gameplay",
		"weather_affects_sim",
		sanitize_weather_affects_sim(weather_affects_sim_enabled)
	)
	config.set_value(
		"gameplay",
		"camera_edge_scroll",
		sanitize_camera_edge_scroll(edge_scroll_enabled)
	)
	config.set_value(
		"gameplay",
		"camera_zoom_to_cursor",
		sanitize_camera_zoom_to_cursor(zoom_to_cursor_enabled)
	)
	config.set_value(
		"gameplay",
		"zone_auto_grow",
		sanitize_zone_auto_grow(zone_auto_grow_enabled)
	)
	config.set_value(
		"privacy", "crash_reports", sanitize_crash_reports(crash_reports_value)
	)
	var error := config.save(path)
	# A successful write is the authoritative "Save" action. Apply the just
	# persisted cadence so a running world follows even if the caller wrote the
	# file without previewing first; a failed write changes nothing live.
	if error == OK:
		apply_autosave(autosave_value)
		apply_notification_prefs(notification_prefs_sanitized)
		apply_day_night(day_night_enabled)
		apply_weather_visuals(weather_visuals_enabled)
		apply_weather_affects_sim(weather_affects_sim_enabled)
		apply_zone_auto_grow(zone_auto_grow_enabled)
		apply_sound_cues(sound_cues_enabled)
		apply_sound_cue_volume(sound_cue_volume_sanitized)
		apply_ui_theme(theme_value)
	return error


## Push volume/mute to the main bus. Bus 0 is the engine's master bus; the
## headless dummy driver still answers these calls, and the guards keep a
## stripped bus layout from crashing the menu.
static func apply(volume: int, muted: bool) -> void:
	live_volume = sanitize_volume(volume)
	live_muted = sanitize_muted(muted)
	_audio_loaded = true
	if AudioServer.get_bus_count() == 0:
		return
	var linear := clampf(float(live_volume) / 100.0, MIN_LINEAR, 1.0)
	AudioServer.set_bus_volume_db(0, linear_to_db(linear))
	AudioServer.set_bus_mute(0, live_muted)


# --- Settings TSV export model (docs/102) ----------------------------------
#
# Read-only presentation over the modeled MenuSettings schema. Every row is
# described once here in canonical alphabetical section/key order, so the
# exported table is independent of UI search, scroll, focus, or tab state and
# never mutates a setting, config file, or live static. Absent or invalid
# values render as `—` with a localized reason instead of being sanitized into
# a fabricated default.

const SETTINGS_EXPORT_DIR := "user://exports"
const SETTINGS_EXPORT_FILENAME := "settings.tsv"
const SETTINGS_EXPORT_MAX_ROWS := 1024
const SETTINGS_EXPORT_MAX_BYTES := 1_048_576
const SETTINGS_EXPORT_DASH := "—"

## Canonical export rows: section id, config key, state/default lookup key,
## localized label key, value kind, and modeled UI state (focusable/disabled/
## reason). Notifications share `notification_prefs` and add `nested_key`.
const SETTINGS_EXPORT_ROWS := [
	{
		"section": "accessibility", "key": "accessibility.color_mode",
		"source_key": "color_mode", "kind": "color_mode",
		"label_key": "base.ui.menu.settings.color_mode",
		"label_fallback": "Color mode",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "accessibility", "key": "accessibility.reduced_motion",
		"source_key": "reduced_motion", "kind": "bool",
		"label_key": "base.ui.menu.settings.reduced_motion",
		"label_fallback": "Reduced motion",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "accessibility", "key": "accessibility.toast_announcements",
		"source_key": "toast_announcements", "kind": "announcements",
		"label_key": "base.ui.menu.settings.announcements",
		"label_fallback": "Screen reader announcements",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "accessibility", "key": "accessibility.toast_verbosity",
		"source_key": "toast_verbosity", "kind": "verbosity",
		"label_key": "base.ui.menu.settings.verbosity",
		"label_fallback": "Announcement verbosity",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "accessibility", "key": "accessibility.ui_theme",
		"source_key": "ui_theme", "kind": "ui_theme",
		"label_key": "base.ui.menu.settings.theme",
		"label_fallback": "Theme",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "audio", "key": "audio.master_volume",
		"source_key": "volume", "kind": "volume",
		"label_key": "base.ui.menu.settings.volume",
		"label_fallback": "Master volume",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "audio", "key": "audio.muted",
		"source_key": "muted", "kind": "bool",
		"label_key": "base.ui.menu.settings.mute",
		"label_fallback": "Mute",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "audio", "key": "audio.sound_cues",
		"source_key": "sound_cues", "kind": "bool",
		"label_key": "base.ui.menu.settings.sound_cues",
		"label_fallback": "Sound cues",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "audio", "key": "audio.sound_cue_volume",
		"source_key": "sound_cue_volume", "kind": "volume",
		"label_key": "base.ui.menu.settings.sound_cue_volume",
		"label_fallback": "Sound cue volume",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "display", "key": "display.window_mode",
		"source_key": "window_mode", "kind": "window_mode",
		"label_key": "base.ui.menu.settings.window",
		"label_fallback": "Window mode",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "display", "key": "display.vsync",
		"source_key": "vsync", "kind": "bool",
		"label_key": "base.ui.menu.settings.vsync",
		"label_fallback": "VSync",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "display", "key": "display.fps_cap",
		"source_key": "fps_cap", "kind": "fps_cap",
		"label_key": "base.ui.menu.settings.fps_cap",
		"label_fallback": "FPS cap",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "display", "key": "display.ui_scale",
		"source_key": "ui_scale", "kind": "ui_scale",
		"label_key": "base.ui.menu.settings.ui_scale",
		"label_fallback": "UI scale",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "gameplay", "key": "gameplay.autosave_seconds",
		"source_key": "autosave_seconds", "kind": "autosave",
		"label_key": "base.ui.menu.settings.autosave",
		"label_fallback": "Autosave",
		"focusable": false, "disabled": true,
		"reason_key": "base.ui.menu.settings.export.reason.autosave_world_only",
		"reason_fallback": "World-only setting; change it in the pause menu.",
	},
	{
		"section": "gameplay", "key": "gameplay.slot_sort",
		"source_key": "slot_sort", "kind": "slot_sort",
		"label_key": "base.ui.menu.settings.export.label.slot_sort",
		"label_fallback": "Save slot sort",
		"focusable": false, "disabled": false,
		"reason_key": "base.ui.menu.settings.export.reason.slot_sort_picker",
		"reason_fallback": "Changed in the save picker.",
	},
	{
		"section": "gameplay", "key": "gameplay.day_night",
		"source_key": "day_night", "kind": "bool",
		"label_key": "base.ui.menu.settings.day_night",
		"label_fallback": "Day/night cycle",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "gameplay", "key": "gameplay.weather_visuals",
		"source_key": "weather_visuals", "kind": "bool",
		"label_key": "base.ui.menu.settings.weather_visuals",
		"label_fallback": "Weather visuals",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "gameplay", "key": "gameplay.weather_affects_sim",
		"source_key": "weather_affects_sim", "kind": "bool",
		"label_key": "base.ui.menu.settings.weather_affects_sim",
		"label_fallback": "Weather affects simulation",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "gameplay", "key": "gameplay.camera_edge_scroll",
		"source_key": "camera_edge_scroll", "kind": "bool",
		"label_key": "base.ui.menu.settings.camera_edge_scroll",
		"label_fallback": "Edge scroll",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "gameplay", "key": "gameplay.camera_zoom_to_cursor",
		"source_key": "camera_zoom_to_cursor", "kind": "bool",
		"label_key": "base.ui.menu.settings.camera_zoom_to_cursor",
		"label_fallback": "Zoom to cursor",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "gameplay", "key": "gameplay.zone_auto_grow",
		"source_key": "zone_auto_grow", "kind": "bool",
		"label_key": "base.ui.menu.settings.export.label.zone_auto_grow",
		"label_fallback": "Zone auto-grow",
		"focusable": false, "disabled": false,
		"reason_key": "base.ui.menu.settings.export.reason.zone_auto_grow_panel",
		"reason_fallback": "Changed in the zone growth panel.",
	},
	{
		"section": "input", "key": "input.sensitivity",
		"source_key": "sensitivity", "kind": "sensitivity",
		"label_key": "base.ui.menu.settings.sensitivity",
		"label_fallback": "Mouse sensitivity",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "input", "key": "input.invert_y",
		"source_key": "invert_y", "kind": "bool",
		"label_key": "base.ui.menu.settings.invert_y",
		"label_fallback": "Invert Y",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "notifications", "key": "notifications.construction",
		"source_key": "notification_prefs", "nested_key": "construction",
		"kind": "notification",
		"label_key": "base.ui.menu.settings.notifications.construction",
		"label_fallback": "Construction",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "notifications", "key": "notifications.economy",
		"source_key": "notification_prefs", "nested_key": "economy",
		"kind": "notification",
		"label_key": "base.ui.menu.settings.notifications.economy",
		"label_fallback": "Economy",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "notifications", "key": "notifications.citizens",
		"source_key": "notification_prefs", "nested_key": "citizens",
		"kind": "notification",
		"label_key": "base.ui.menu.settings.notifications.citizens",
		"label_fallback": "Citizens and needs",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "notifications", "key": "notifications.multiplayer",
		"source_key": "notification_prefs", "nested_key": "multiplayer",
		"kind": "notification",
		"label_key": "base.ui.menu.settings.notifications.multiplayer",
		"label_fallback": "Multiplayer and chat",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "notifications", "key": "notifications.system",
		"source_key": "notification_prefs", "nested_key": "system",
		"kind": "notification",
		"label_key": "base.ui.menu.settings.notifications.system",
		"label_fallback": "System and errors",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "privacy", "key": "privacy.crash_reports",
		"source_key": "crash_reports", "kind": "crash_reports",
		"label_key": "base.ui.menu.settings.privacy",
		"label_fallback": "Crash reports",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
	{
		"section": "language", "key": "ui.language",
		"source_key": "language", "kind": "language",
		"label_key": "base.ui.menu.settings.language",
		"label_fallback": "Language",
		"focusable": true, "disabled": false, "reason_key": "",
		"reason_fallback": "",
	},
]

const SETTINGS_EXPORT_SECTION_FALLBACKS := {
	"accessibility": "Accessibility",
	"audio": "Audio",
	"display": "Display",
	"gameplay": "Gameplay",
	"input": "Camera and input",
	"language": "Language",
	"notifications": "Notifications",
	"privacy": "Privacy",
}
const SETTINGS_EXPORT_SECTION_GROUPS := {
	"accessibility": "accessibility",
	"audio": "audio",
	"display": "display",
	"gameplay": "gameplay",
	"input": "camera",
	"language": "language",
	"notifications": "notifications",
	"privacy": "privacy",
}


static func _settings_export_t(
	i18n, key: String, fallback: String, params: Dictionary = {}
) -> String:
	if i18n != null and i18n.has_method("t"):
		var value := str(i18n.t(key, params))
		if not value.is_empty() and not value.begins_with("!"):
			return value
	var result := fallback
	for name in params.keys():
		result = result.replace("{%s}" % str(name), str(params[name]))
	return result


static func _settings_export_int(i18n, value: int) -> String:
	if i18n != null and i18n.has_method("format_int"):
		return str(i18n.format_int(value))
	return str(value)


static func _settings_export_float(i18n, value: float, decimals: int) -> String:
	if i18n != null and i18n.has_method("format_float"):
		return str(i18n.format_float(value, decimals))
	return str(snappedf(value, pow(10.0, -decimals)))


static func settings_export_columns(i18n = null) -> Array:
	return [
		_settings_export_t(
			i18n, "base.ui.menu.settings.export.column.section", "Section"
		),
		_settings_export_t(
			i18n, "base.ui.menu.settings.export.column.key", "Key"
		),
		_settings_export_t(
			i18n, "base.ui.menu.settings.export.column.label", "Label"
		),
		_settings_export_t(
			i18n, "base.ui.menu.settings.export.column.value", "Value"
		),
		_settings_export_t(
			i18n, "base.ui.menu.settings.export.column.default", "Default"
		),
		_settings_export_t(
			i18n, "base.ui.menu.settings.export.column.override", "Override"
		),
		_settings_export_t(
			i18n, "base.ui.menu.settings.export.column.disabled", "Disabled"
		),
		_settings_export_t(
			i18n, "base.ui.menu.settings.export.column.focusable", "Focusable"
		),
		_settings_export_t(
			i18n, "base.ui.menu.settings.export.column.reason", "Reason"
		),
		_settings_export_t(
			i18n, "base.ui.menu.settings.export.column.missing", "Missing"
		),
	]


static func _settings_export_lookup(
	state, descriptor: Dictionary
) -> Dictionary:
	if not (state is Dictionary):
		return {"present": false, "value": null, "container_invalid": false}
	var dictionary: Dictionary = state
	var source_key := str(descriptor.get("source_key", ""))
	if not dictionary.has(source_key):
		return {"present": false, "value": null, "container_invalid": false}
	if descriptor.has("nested_key"):
		var container = dictionary.get(source_key, null)
		if not (container is Dictionary):
			return {"present": true, "value": null, "container_invalid": true}
		var nested := str(descriptor.get("nested_key", ""))
		if not (container as Dictionary).has(nested):
			return {"present": false, "value": null, "container_invalid": false}
		return {
			"present": true,
			"value": (container as Dictionary).get(nested, null),
			"container_invalid": false,
		}
	return {
		"present": true,
		"value": dictionary.get(source_key, null),
		"container_invalid": false,
	}


static func _settings_export_number(raw) -> bool:
	if typeof(raw) == TYPE_INT:
		return true
	if typeof(raw) == TYPE_FLOAT:
		return is_finite(float(raw))
	return false


static func _settings_export_integral(raw) -> bool:
	if not _settings_export_number(raw):
		return false
	var value := float(raw)
	return is_equal_approx(value, float(roundi(value)))


static func _settings_export_valid(kind: String, raw) -> bool:
	match kind:
		"bool":
			return typeof(raw) == TYPE_BOOL
		"volume":
			if not _settings_export_integral(raw):
				return false
			var volume := float(raw)
			return volume >= float(MIN_VOLUME) and volume <= float(MAX_VOLUME)
		"window_mode":
			return (
				(typeof(raw) == TYPE_STRING or typeof(raw) == TYPE_STRING_NAME)
				and WINDOW_MODES.has(str(raw))
			)
		"fps_cap":
			return (
				_settings_export_integral(raw)
				and FPS_CAPS.has(roundi(float(raw)))
			)
		"ui_scale":
			if not _settings_export_number(raw):
				return false
			var scale := float(raw)
			if scale <= 0.0:
				return false
			var percent := roundi(scale * 100.0)
			if not UI_SCALE_PERCENTS.has(percent):
				return false
			return absf(scale - float(percent) / 100.0) < 0.0001
		"sensitivity":
			if not _settings_export_number(raw):
				return false
			var sensitivity := float(raw)
			return (
				sensitivity >= SENSITIVITY_MIN
				and sensitivity <= SENSITIVITY_MAX
			)
		"language":
			if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
				return false
			var value := str(raw).strip_edges().to_lower().replace("-", "_")
			if value.is_empty() or value.length() > 16:
				return false
			for index in value.length():
				var code := value.unicode_at(index)
				var ok := (
					(code >= 97 and code <= 122)
					or (code >= 48 and code <= 57)
					or code == 95
				)
				if not ok:
					return false
			return true
		"color_mode":
			return (
				(typeof(raw) == TYPE_STRING or typeof(raw) == TYPE_STRING_NAME)
				and ColorMode.MODES.has(str(raw))
			)
		"announcements":
			return (
				(typeof(raw) == TYPE_STRING or typeof(raw) == TYPE_STRING_NAME)
				and TOAST_ANNOUNCEMENT_MODES.has(str(raw))
			)
		"verbosity":
			return (
				(typeof(raw) == TYPE_STRING or typeof(raw) == TYPE_STRING_NAME)
				and TOAST_VERBOSITY_LEVELS.has(str(raw))
			)
		"ui_theme":
			return (
				(typeof(raw) == TYPE_STRING or typeof(raw) == TYPE_STRING_NAME)
				and UI_THEME_MODES.has(str(raw))
			)
		"notification":
			return (
				(typeof(raw) == TYPE_STRING or typeof(raw) == TYPE_STRING_NAME)
				and NOTIFICATION_MODES.has(str(raw))
			)
		"autosave":
			return (
				_settings_export_integral(raw)
				and AUTOSAVE_CHOICES.has(roundi(float(raw)))
			)
		"slot_sort":
			return (
				(typeof(raw) == TYPE_STRING or typeof(raw) == TYPE_STRING_NAME)
				and SLOT_SORTS.has(str(raw))
			)
		"crash_reports":
			return (
				(typeof(raw) == TYPE_STRING or typeof(raw) == TYPE_STRING_NAME)
				and CRASH_REPORT_MODES.has(str(raw))
			)
	return false


static func _settings_export_format_value(
	kind: String, raw, i18n
) -> String:
	if not _settings_export_valid(kind, raw):
		return ""
	match kind:
		"bool":
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.export.on"
				if bool(raw)
				else "base.ui.menu.settings.export.off",
				"On" if bool(raw) else "Off"
			)
		"volume":
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.volume_value",
				"{value}%",
				{"value": _settings_export_int(i18n, roundi(float(raw)))}
			)
		"window_mode":
			var mode := str(raw)
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.window." + mode,
				mode.capitalize()
			)
		"fps_cap":
			var cap := roundi(float(raw))
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.fps_cap." + str(cap),
				"Uncapped" if cap == 0 else "%d FPS" % cap
			)
		"ui_scale":
			var percent := roundi(float(raw) * 100.0)
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.ui_scale." + str(percent),
				"%d%%" % percent
			)
		"sensitivity":
			return _settings_export_float(i18n, float(raw), 2) + "x"
		"language":
			var code := str(raw).strip_edges().to_lower().replace("-", "_")
			if i18n != null and i18n.has_method("language_name"):
				return str(i18n.language_name(code))
			return code
		"color_mode":
			var color := str(raw)
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.color_mode." + color,
				color.capitalize()
			)
		"announcements":
			var announcements := str(raw)
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.announcements." + announcements,
				announcements.capitalize()
			)
		"verbosity":
			var verbosity := str(raw)
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.verbosity." + verbosity,
				verbosity.capitalize()
			)
		"ui_theme":
			var theme_mode := str(raw)
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.theme." + theme_mode,
				theme_mode.capitalize()
			)
		"notification":
			var notification := str(raw)
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.notifications.mode." + notification,
				notification.capitalize()
			)
		"autosave":
			var seconds := roundi(float(raw))
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.autosave." + str(seconds),
				"Off" if seconds == 0 else "%d s" % seconds
			)
		"slot_sort":
			var sort_mode := str(raw)
			return _settings_export_t(
				i18n,
				"base.ui.menu.slots.sort." + sort_mode,
				sort_mode.capitalize()
			)
		"crash_reports":
			var crash_mode := str(raw)
			return _settings_export_t(
				i18n,
				"base.ui.menu.settings.privacy." + crash_mode,
				crash_mode.capitalize()
			)
	return ""


static func _settings_export_label(descriptor: Dictionary, i18n) -> String:
	return _settings_export_t(
		i18n,
		str(descriptor.get("label_key", "")),
		str(descriptor.get("label_fallback", ""))
	)


static func _settings_export_section(descriptor: Dictionary, i18n) -> String:
	var section := str(descriptor.get("section", ""))
	var group_id := str(
		SETTINGS_EXPORT_SECTION_GROUPS.get(section, section)
	)
	return _settings_export_t(
		i18n,
		"base.ui.menu.settings.search.group." + group_id,
		str(SETTINGS_EXPORT_SECTION_FALLBACKS.get(section, section))
	)


static func _settings_export_reason(
	i18n, key: String, fallback: String, label: String
) -> String:
	return _settings_export_t(i18n, key, fallback, {"label": label})


static func _settings_export_row_data(
	descriptor: Dictionary, state: Dictionary, defaults: Dictionary, i18n
) -> Dictionary:
	var label := _settings_export_label(descriptor, i18n)
	var kind := str(descriptor.get("kind", ""))
	var missing_reasons: Array = []

	var current := _settings_export_lookup(state, descriptor)
	var value_text := SETTINGS_EXPORT_DASH
	var current_ok := false
	if not bool(current.get("present", false)):
		missing_reasons.append(_settings_export_reason(
			i18n,
			"base.ui.menu.settings.export.missing.value",
			"{label} unavailable",
			label
		))
	elif bool(current.get("container_invalid", false)) \
			or not _settings_export_valid(kind, current.get("value", null)):
		missing_reasons.append(_settings_export_reason(
			i18n,
			"base.ui.menu.settings.export.missing.invalid",
			"{label} has an invalid value",
			label
		))
	else:
		value_text = _settings_export_format_value(
			kind, current.get("value", null), i18n
		)
		current_ok = true

	var default_lookup := _settings_export_lookup(defaults, descriptor)
	var default_text := SETTINGS_EXPORT_DASH
	var default_ok := false
	if not bool(default_lookup.get("present", false)):
		missing_reasons.append(_settings_export_reason(
			i18n,
			"base.ui.menu.settings.export.missing.default",
			"{label} default unavailable",
			label
		))
	elif bool(default_lookup.get("container_invalid", false)) \
			or not _settings_export_valid(
				kind, default_lookup.get("value", null)
			):
		missing_reasons.append(_settings_export_reason(
			i18n,
			"base.ui.menu.settings.export.missing.default_invalid",
			"{label} default has an invalid value",
			label
		))
	else:
		default_text = _settings_export_format_value(
			kind, default_lookup.get("value", null), i18n
		)
		default_ok = true

	var yes_text := _settings_export_t(
		i18n, "base.ui.menu.settings.export.yes", "Yes"
	)
	var no_text := _settings_export_t(
		i18n, "base.ui.menu.settings.export.no", "No"
	)
	var override_text := SETTINGS_EXPORT_DASH
	if current_ok and default_ok:
		override_text = yes_text if value_text != default_text else no_text
	var disabled := bool(descriptor.get("disabled", false))
	var focusable := bool(descriptor.get("focusable", false))
	var disabled_text := yes_text if disabled else no_text
	var focusable_text := yes_text if focusable else no_text

	var reasons: Array = []
	var reason_key := str(descriptor.get("reason_key", ""))
	if not reason_key.is_empty():
		reasons.append(_settings_export_t(
			i18n, reason_key, str(descriptor.get("reason_fallback", ""))
		))
	reasons.append_array(missing_reasons)
	var reason_text := (
		SETTINGS_EXPORT_DASH
		if reasons.is_empty()
		else " · ".join(PackedStringArray(reasons))
	)
	var missing_text := yes_text if not missing_reasons.is_empty() else no_text
	return {
		"cells": [
			_settings_export_section(descriptor, i18n),
			str(descriptor.get("key", "")),
			label,
			value_text,
			default_text,
			override_text,
			disabled_text,
			focusable_text,
			reason_text,
			missing_text,
		],
		"missing": not missing_reasons.is_empty(),
		"disabled": disabled,
	}


static func settings_export_stats(
	state = null, defaults = null, i18n = null
) -> Dictionary:
	var state_dict: Dictionary = state if state is Dictionary else {}
	var defaults_dict: Dictionary = defaults if defaults is Dictionary else {}
	var rows: Array = []
	var disabled := 0
	var missing := 0
	for descriptor in SETTINGS_EXPORT_ROWS:
		var data := _settings_export_row_data(
			descriptor as Dictionary, state_dict, defaults_dict, i18n
		)
		rows.append(data.get("cells", []))
		if bool(data.get("disabled", false)):
			disabled += 1
		if bool(data.get("missing", false)):
			missing += 1
	return {
		"rows": rows,
		"count": rows.size(),
		"disabled": disabled,
		"missing": missing,
	}


static func settings_export_rows(
	state = null, defaults = null, i18n = null
) -> Array:
	return settings_export_stats(state, defaults, i18n).get("rows", [])


static func settings_export_summary(
	state = null, defaults = null, i18n = null
) -> String:
	var stats := settings_export_stats(state, defaults, i18n)
	return _settings_export_t(
		i18n,
		"base.ui.menu.settings.export.summary",
		"Settings — {rows} rows · {disabled} disabled · {missing} missing",
		{
			"rows": _settings_export_int(i18n, int(stats.get("count", 0))),
			"disabled": _settings_export_int(
				i18n, int(stats.get("disabled", 0))
			),
			"missing": _settings_export_int(
				i18n, int(stats.get("missing", 0))
			),
		}
	)


static func settings_export_missing_summary(missing: int, i18n = null) -> String:
	return _settings_export_t(
		i18n,
		"base.ui.menu.settings.export.missing_summary",
		"Missing values: {count}",
		{"count": _settings_export_int(i18n, missing)}
	)


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes using
## standard double-quote escaping so row/column shape survives round trips.
static func settings_tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


static func settings_format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(settings_tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for index in columns.size():
			var cell := str(cells[index]) if index < cells.size() else ""
			parts.append(settings_tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


static func settings_export_build_text(
	state = null, defaults = null, i18n = null
) -> String:
	var stats := settings_export_stats(state, defaults, i18n)
	if int(stats.get("count", 0)) <= 0:
		return ""
	var summary := settings_export_summary(state, defaults, i18n)
	summary = summary.replace("\r", " ").replace("\n", " ")
	var missing_line := settings_export_missing_summary(
		int(stats.get("missing", 0)), i18n
	)
	missing_line = missing_line.replace("\r", " ").replace("\n", " ")
	return (
		"# " + summary + "\n# " + missing_line + "\n"
		+ settings_format_tsv(
			settings_export_columns(i18n), stats.get("rows", [])
		)
	)


static func settings_export_within_bounds(
	state = null, defaults = null, i18n = null,
	max_rows: int = SETTINGS_EXPORT_MAX_ROWS,
	max_bytes: int = SETTINGS_EXPORT_MAX_BYTES
) -> bool:
	var stats := settings_export_stats(state, defaults, i18n)
	var count := int(stats.get("count", 0))
	if count <= 0 or count > max_rows:
		return false
	var text := settings_export_build_text(state, defaults, i18n)
	return text.to_utf8_buffer().size() <= max_bytes
