extends Control

## Minimal front-end shell for the Godot project (docs/86).
##
## `main_menu.tscn` is the project's `run/main_scene`. It is presentation only:
## no profile and no account. Every entry opens an existing scene. The only
## thing it persists is the master-volume settings overlay
## (`user://settings.cfg`, see `menu_settings.gd`); everything else is read
## only. Save selection is a read-then-hand-off: the menu never writes a slot.
##
## Forwarding: the existing scene smokes run `godot --path godot -- --smoke`
## and rely on `main.tscn` being the entry point. When the user args contain
## one of `FORWARD_FLAGS`, this menu changes to `main.tscn` immediately and
## leaves the args untouched, so every existing smoke keeps working.
##
## Membership:
##   Continue        -> world_placement.tscn (the newest readable save, or
##                      disabled when no save exists)
##   Load Game       -> world_placement.tscn (the slot picker; only when more
##                      than one readable slot exists)
##   New City        -> world_placement.tscn (the existing placement preview)
##   Blueprint Editor-> editor.tscn
##   Terrain Preview -> main.tscn (Phase 0 terrain demo)
##   Multiplayer     -> mp_world_client.tscn (needs a running server)
##   Settings        -> in-menu settings overlay (display, audio, language,
##                      accessibility, movement/rebind); no world needed
##   Quit            -> closes the game
##
## Continue is permanent and always first; `ITEMS` is the base list and
## `_items` is the list the buttons, hints, focus ring, accessibility snapshot,
## and smoke all read. With no save at all it is disabled and skipped by
## keyboard/pad focus, and its a11y description says `No saved city yet`. It
## loads the newest readable slot by the picker's Age rule (simulated days
## descending, missing values last, slot number as the tie-break), skipping
## corrupt/unreadable slots. With more than one readable slot a separate Load
## Game entry opens the picker. Activating either sets
## `AppState.resume_requested` before the scene change: the world scene
## consumes that flag and loads the save without any change to scene args.
##
## Save slots: the campaign writes `user://world_placement/slots/slot-N.json`
## (N = 1..3); the pre-slot `world.json` remains a slot-1 fallback. A slot is
## offered when it is a present JSON object. The picker shows three cards
## (Slot 1..3) with `Empty`, `Corrupt save`, or the city name, `Pop`, `Day`,
## local save stamp, size, and an explicit `Occupied` marker; a field the
## sidecars do not provide renders as `—`, never a fake zero. The newest
## readable slot is focused first. Choosing a readable row sets
## `AppState.set_slot(n)` and `AppState.resume_requested`, then opens the world
## scene. Empty and corrupt rows stay visible but disabled with a localized
## reason; Esc/B closes the picker. `C` (or the Duplicate button) copies the
## focused readable slot's save bytes and optional sidecar into the first free
## slot, never over a present save. The files are never modified.
## `_probe_save_path()` treats a missing or zero-byte file as absent,
## unreadable JSON or a non-object root as corrupt, and a save above
## `SAVE_PARSE_LIMIT` as present without parsing. The picker and Continue share
## `_slot_states`; there is no second probe path. Each readable card's
## `accessibility_name` is `city, day N, population N, saved <date>`; empty and
## corrupt cards name their state instead.
##
## Sort: a focusable `Sort` row above the slots orders the display by `Name`
## (slot order, default), `Population`, or `Age` (simulated days), both
## descending. Missing or invalid `slot-N.info.json` values sort last and ties
## fall back to slot number, so the order is deterministic. The choice lives in
## `[gameplay] slot_sort` (`user://settings.cfg`) and a hand-edited bad value
## falls back to `Name`. Sorting is display-only: every row action carries its
## slot number, so rename/delete/duplicate still target the same file.
##
## Previews: after a save the world scene writes `slot-N.thumb.png` (128x72).
## A headless save or an interrupted write leaves the slot without one, and a
## truncated PNG is unreadable. The picker's focusable **Repair previews**
## action scans the three slots without touching the saves: missing images are
## generated deterministically from the slot, population, age, and save bytes,
## unreadable images are copied to `<thumb>.corrupt` and regenerated, and valid
## images are left byte-identical. Results land in the picker status line; the
## picker never closes or blocks. See `save_slots.gd` and
## `THUMB_REPAIR status=ok checks=N slots=3 repaired=2 skipped=1 corrupt=1 stable=1`.
##
## Corrupt save recovery: the atomic world save rotates the previous valid
## primary to `<path>.bak`. When the primary is unreadable but that sibling is
## a readable JSON object, the menu adds a conditional `Restore Backup` entry
## (never a permanent row, so the no-save menu is unchanged) and the footer
## names the backup date instead of the generic repair line. Confirming copies
## the unreadable file aside to `<path>.corrupt`, copies the backup through a
## `.tmp` sibling, then renames it over the primary and re-probes; Continue
## becomes available only after the restored file reads back. Cancelling (or
## Esc/B) writes nothing. With no readable backup the fail-closed footer stands;
## the menu never restores on its own.
##
## The summary line under Continue names the city, population, and save age
## (`Riverton · 3,277 · 12 min ago`), bounded to 100 chars and hidden when no
## readable slot exists. A corrupt-only menu keeps Continue activatable so the
## press can put `base.ui.menu.continue_corrupt` inline instead of failing
## silently; a menu-started depth load that still fails sets
## `AppState.menu_load_error`, returns to this scene, and surfaces the localized
## reason in the footer.
##
## Controls: Up/Down or D-pad moves focus, Left/Right (or the left stick, or
## the mouse) changes the volume, Enter/A activates, Esc/B cancels and closes
## the settings overlay or returns focus to the first item. A visible ring
## marks the focused control.
##
## Screen reader: every title, subtitle, menu button, hint, footer, and
## settings control gets a localized `accessibility_name` and a bounded
## `accessibility_description`. The hint label is a polite live region (it
## changes with focus); the settings status line is assertive (a save failure
## must be announced immediately). Semantics are presentation only: they add
## no control, no focus stop, and no visual element.
##
## Run:
##   godot --path godot
##   godot --headless --path godot -- --menu-smoke
##
## `--menu-smoke` prints deterministic lines and quits:
##   MAIN_MENU status=ok buttons=8 focus=new_city checks=N checksum=2cf1465e continue=1 disabled=1 newest=1 corrupt=1
##   MAIN_MENU_SETTINGS status=ok volume=55 muted=true checks=N
##   MAIN_MENU_A11Y status=ok checks=N
##   MAIN_MENU_RESUME status=ok present=false save_present=true resume=first buttons=8->8
##   MAIN_MENU_SAVE status=ok present=true corrupt=false resume=true
##   MAIN_MENU_SAVE status=ok present=true corrupt=true resume=false
##
## The smoke points the campaign save at an isolated `user://menu_smoke/`
## fixture, proves the no-save (8 buttons, Continue disabled/skipped, pinned
## checksum), save-present (Continue first, newest by Age, summary), corrupt
## fall-through (next readable slot) and all-corrupt inline states, then
## removes every fixture. `newest` and `corrupt` in the marker are one-bit
## witnesses for those two fixtures.
##
## `--save-recovery-smoke` runs a third, independent headless proof against
## `user://menu_save_recovery_smoke/` and prints
##   SAVE_RECOVERY status=ok checks=N restored=1 cancel=1
## It covers a corrupt legacy `world.json` with a valid `.bak` (action shown,
## cancel writes nothing, confirm restores byte-identically and Continue
## returns), a corrupt slot-2 file with a valid slot-2 backup, and a corrupt
## primary with no backup (no action, corrupt footer).
##
## `--menu-slots-smoke` runs a second, independent headless proof against
## `user://menu_slots_smoke/` and prints
##   MAIN_MENU_SUMMARY status=ok checks=N named=1 multi=1
##   MAIN_MENU_SLOTS status=ok checks=N slots=3 readable=M
##   SLOT_META status=ok checks=N pop=1 age=1 legacy=1
##   SLOT_SORT status=ok name=1 population=1 age=1 saved=1 missing=1 persist=1
## It covers zero/one/many readable slots, the newest-first focus, disabled
## Empty/corrupt rows, Esc close, slot selection hand-off, EN/DE
## accessibility, and the Continue summary for a named single slot, an
## unnamed single slot, several slots, and no readable slot. Neither flag moves
## the pinned `MAIN_MENU` checksum; `--menu-smoke` is unchanged.
##
## The Settings overlay is the same panel the pause menu points at: display,
## audio, language, accessibility, crash consent, and movement/rebind rows, all
## previewed live and persisted to the active profile (`--profile <id>` scopes
## `user://profiles/<id>/settings.cfg`). Cancel restores the snapshot taken when
## the overlay opened. Two rules keep it honest with no city loaded:
##
## - The **Autosave** row is shown disabled with an inline explanation instead
##   of being hidden. Its preview is a running city's write timer, which the
##   main menu does not have; the pause menu exposes the same row enabled once a
##   city is open. The disabled row is skipped by keyboard/pad focus and by
##   Reset, so the menu never changes a value it cannot show.
## - Movement/rebind rows stay editable because they only write preferences.
##   The world-only explanation is localized and part of the row's
##   screen-reader description.
##
## Opening the overlay fades in through `ui_motion.gd` (120 ms; instant when
## Reduced motion is On, with focus already on the first row). Esc/B cancels,
## restores the pre-open values, and returns focus to the Settings button.
##
## `--menu-settings-smoke` (with `--profile menu_settings_smoke`) is the
## independent proof of that surface and prints
##   MENU_SETTINGS status=ok checks=N open=1 cancel=1 persist=1 disabled=1 focus=1 language=1 instant=1
##
## The settings line is printed against an isolated
## `user://settings_smoke.cfg`, so a developer's real settings never move the
## marker and the file is removed again before quitting. The accessibility
## checks have their own counter, so the menu and settings markers (including
## the pinned `checksum=2cf1465e`) do not move.
##
## See docs/86.

const WorldI18n = preload("res://world_i18n.gd")
const LanguagePacks = preload("res://language_packs.gd")
const MenuSettings = preload("res://menu_settings.gd")
const Profile = preload("res://profile.gd")
const SaveSlots = preload("res://save_slots.gd")
const CameraLook = preload("res://camera_look.gd")
const InputBindings = preload("res://input_bindings.gd")
const KeybindConflicts = preload("res://keybind_conflicts.gd")
const KeybindProfiles = preload("res://keybind_profiles.gd")
const SettingsProfiles = preload("res://settings_profiles.gd")
const ColorMode = preload("res://color_mode.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const MayorCamera = preload("res://mayor_camera.gd")
const UiDirection = preload("res://ui_direction.gd")
const UiMotion = preload("res://ui_motion.gd")
## The shared design system (docs/13 §7). `UiTheme` is the autoload that applies
## the theme globally; this script reference keeps the same tokens usable in
## constant expressions and static helpers.
const Design = preload("res://ui_theme.gd")
const SoundCues = preload("res://sound_cues.gd")
const ControlsHelpScene = preload("res://controls_help.tscn")
const ContentMismatchScene = preload("res://content_mismatch_screen.tscn")

const MAIN_SCENE := "res://main.tscn"
const RESUME_SCENE := "res://world_placement.tscn"
const SAVE_DIR := "world_placement"
const SAVE_FILE := "world.json"
const SLOT_DIR := "slots"
const SLOT_FILES := ["slot-1.json", "slot-2.json", "slot-3.json"]
## Display-only sidecar; the save JSON is never rewritten by rename/delete.
const SLOT_META_TEMPLATE := "slot-%d.meta.json"
const SLOT_INFO_TEMPLATE := "slot-%d.info.json"
const SLOT_THUMB_SUFFIX := ".thumb.png"
## A name is a short label, not a description: trim it and bound it.
const SLOT_NAME_MAX := 24
## Above this size the sidecar is ignored rather than parsed.
const SLOT_META_LIMIT := 4 * 1024
## The summary line is a hint, not an inventory: bound it to one short line.
const SLOT_SUMMARY_MAX := 100
## Rendered in place of a metadata value the sidecars do not provide. Never a
## fake zero: an unreadable or absent value must look absent on the card.
const MISSING_FIELD := "—"
const SMOKE_SAVE_DIR := "menu_smoke"
const SMOKE_SLOTS_DIR := "menu_slots_smoke"
const SMOKE_SLOTS_COPY_DIR := "menu_slots_copy_smoke"
const SMOKE_RENAME_DIR := "menu_slot_rename_smoke"
const SMOKE_RECOVERY_DIR := "menu_save_recovery_smoke"
## Dedicated profile for `--menu-settings-smoke`; the script passes
## `--profile menu_settings_smoke` so the proof writes only
## `user://profiles/menu_settings_smoke/` and never the real settings file.
const SMOKE_SETTINGS_PROFILE := "menu_settings_smoke"
## Dedicated profile for `--settings-search-smoke`; the script passes
## `--profile settings_search_smoke` so every read/write stays isolated.
const SMOKE_SETTINGS_SEARCH_PROFILE := "settings_search_smoke"
## Bound for the live settings search query; mirrors the slots picker budget.
const SETTINGS_SEARCH_MAX_LENGTH := 64
## Settings TSV Copy / Export bounds and destination (docs/102). Only the
## atomic export file is ever written; no settings/config save is triggered.
const SETTINGS_TSV_EXPORT_DIR := "user://exports"
const SETTINGS_TSV_EXPORT_FILENAME := "settings.tsv"
const SETTINGS_TSV_EXPORT_MAX_ROWS := 1024
const SETTINGS_TSV_EXPORT_MAX_BYTES := 1_048_576
const SETTINGS_EXPORT_STATUS_MAX := 160
const SETTINGS_EXPORT_LIVE_MAX := 120
## Language-pack details Copy / Export TSV (docs/16 §11h). Read-only over the
## discovered pack list; only the explicit atomic export file is written.
const LANGUAGE_EXPORT_STATUS_MAX := 160
const LANGUAGE_EXPORT_LIVE_MAX := 120
## Dedicated profile for `--keybind-conflicts-smoke`; the script passes
## `--profile keybind_conflicts_smoke` so the global catalog proof reads and
## writes only `user://profiles/keybind_conflicts_smoke/`.
const SMOKE_KEYBIND_CONFLICTS_PROFILE := "keybind_conflicts_smoke"
## Dedicated profile for `--keybind-import-picker-smoke`.
const SMOKE_KEYBIND_IMPORT_PICKER_PROFILE := "keybind_import_picker_smoke"
## Suffixes written by the atomic world save (`world_save`) and by this menu.
## `<path>.bak` is the previous valid primary; `<path>.corrupt` holds the
## unreadable bytes a restore replaced.
const BACKUP_SUFFIX := ".bak"
const CORRUPT_ASIDE_SUFFIX := ".corrupt"
## Picker copy feedback is one bounded line, like the slot summary.
const SLOT_STATUS_MAX := 100
## Read-only save-slot metadata export (docs/86, docs/102). Only the explicit
## export action writes a file, through a `.tmp` sibling plus rename.
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "save_slots.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
## Above this size the probe stops reading: a save this large is treated as
## present without parsing, so a pathological file can never stall startup.
const SAVE_PARSE_LIMIT := 4 * 1024 * 1024
## User args that must keep starting the terrain/placement scene directly.
const FORWARD_FLAGS := ["--smoke", "--volume-smoke", "--world-placement-smoke"]

const ITEMS := [
	{
		"id": "new_city",
		"label": "base.ui.menu.new_city",
		"hint": "base.ui.menu.hint.new_city",
		"scene": "res://world_placement.tscn",
	},
	{
		"id": "blueprints",
		"label": "base.ui.menu.blueprints",
		"hint": "base.ui.menu.hint.blueprints",
		"scene": "res://blueprint_browser.tscn",
	},
	{
		"id": "blueprint_editor",
		"label": "base.ui.menu.blueprint_editor",
		"hint": "base.ui.menu.hint.blueprint_editor",
		"scene": "res://editor.tscn",
	},
	{
		"id": "terrain_preview",
		"label": "base.ui.menu.terrain_preview",
		"hint": "base.ui.menu.hint.terrain_preview",
		"scene": "res://main.tscn",
	},
	{
		"id": "multiplayer",
		"label": "base.ui.menu.multiplayer",
		"hint": "base.ui.menu.hint.multiplayer",
		"scene": "res://mp_world_client.tscn",
	},
	{
		"id": "settings",
		"label": "base.ui.menu.settings",
		"hint": "base.ui.menu.hint.settings",
		"scene": "",
	},
	{
		"id": "quit",
		"label": "base.ui.menu.quit",
		"hint": "base.ui.menu.hint.quit",
		"scene": "",
	},
]

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). The hint line is polite so focus changes announce
## the new destination; the settings status is assertive so a save failure is
## immediate.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2
## Descriptions are summaries, not transcripts: bound them so a long localized
## string never turns into a wall of speech.
const A11Y_DESCRIPTION_MAX := 160

const BUTTON_WIDTH := 288.0
const BUTTON_HEIGHT := 44.0
const TILE_WIDTH := 88.0
const TILE_HEIGHT := 62.0
const TILE_COLUMNS := 3
const SETTINGS_WIDTH := 440.0
## Built-in menu action icons (docs/13 "Icons"). Text stays in the tooltip,
## accessibility name, and metadata so icon-only tiles remain discoverable by
## pointer, keyboard, gamepad, and screen readers.
const MENU_ICONS := {
	"continue": "play",
	"load_game": "load",
	"new_city": "city",
	"blueprints": "blueprints",
	"blueprint_editor": "editor",
	"terrain_preview": "terrain",
	"multiplayer": "multiplayer",
	"settings": "settings",
	"profile": "profile",
	"quit": "quit",
	"backup": "backup",
}
## Every row in the Settings column, in focus order. The 150% long-text pass
## checks all of them, not only the display/input subset.
const LAYOUT_150_ROWS := [
	"SettingsSearchRow",
	"LanguageRow",
	"LanguageExportActionsRow",
	"VolumeRow",
	"SoundCuesRow",
	"SoundCueVolumeRow",
	"WindowRow",
	"VsyncRow",
	"FpsRow",
	"UiScaleRow",
	"SensitivityRow",
	"InvertYRow",
	"ColorModeRow",
	"ThemeRow",
	"AutosaveRow",
	"ReducedMotionRow",
	"DayNightRow",
	"WeatherVisualsRow",
	"WeatherAffectsSimRow",
	"PrivacyRow",
	"MovementRow",
	"RebindActionsRow",
	"RebindPadActionsRow",
	"SettingsExportActionsRow",
	"KeybindProfilesRow",
	"KeybindProfilesExportRow",
	"KeybindConflictsRow",
	"ControlsReferenceRow",
	"SettingsProfilesRow",
]
## Documented pseudo-localization string bound (scripts/check_pseudo_locale.py).
const LAYOUT_LONG_TEXT_BOUND := 120
## Settings overlay fade-in (docs/102). `UiMotion.duration()` returns 0.0 under
## Reduced motion, so the overlay lands fully visible in the same frame.
const SETTINGS_OPEN_SECONDS := 0.12
## Deterministic pad capture timeout, counted from `_process(delta)` (simulated
## frame delta, never the wall clock). A headless smoke advances it directly.
const PAD_CAPTURE_TIMEOUT_SECONDS := 8.0

var _i18n
var _smoke_mode := false
var _settings_path := MenuSettings.active_settings_path()
## Campaign save the menu probes (the smoke redirects it to a fixture).
var _save_file_path := ""
## Directory holding `slots/slot-N.json` and the legacy `world.json`.
## Empty means `user://world_placement`; smokes point it at isolated fixtures.
var _slot_root := ""
var _items: Array = []
var _volume := MenuSettings.DEFAULT_VOLUME
var _muted := MenuSettings.DEFAULT_MUTED

var _title_label: Label
var _subtitle_label: Label
var _background_rect: ColorRect
var _slot_summary_label: Label
var _hint_label: Label
var _footer_label: Label
## Menu column scroll chain (docs/102). `_menu_scroll` keeps every button
## reachable when the UI scale (or a long localized string) makes the column
## taller than the viewport; at 100% it is exactly the content size, so the
## centered layout is unchanged.
var _menu_panel: PanelContainer
var _menu_scroll: ScrollContainer
var _menu_column: VBoxContainer
var _buttons_box: VBoxContainer
var _tiles_grid: GridContainer
var _buttons: Array[Button] = []
var _ids := PackedStringArray()

var _settings_overlay: Control
var _settings_panel: PanelContainer
var _settings_title: Label
var _settings_body: Label
var _settings_search_label: Label
var _settings_search: LineEdit
var _settings_search_clear: Button
var _settings_search_status: Label
var _settings_search_no_match: Label
var _settings_search_live: Label
var _settings_search_query := ""
var _settings_search_active := false
var _settings_search_shown := 0
var _settings_search_total := 0
var _settings_search_entries: Array = []
var _settings_search_matched: Dictionary = {}
var _settings_focus_baseline: Dictionary = {}
var _settings_actions_panel_open := false
var _settings_pad_actions_panel_open := false
var _settings_conflicts_available := false
var _settings_volume_label: Label
var _settings_volume_value: Label
var _settings_slider: HSlider
var _settings_mute: CheckButton
var _settings_sound_cues_label: Label
var _settings_sound_cues: OptionButton
var _settings_sound_cue_volume_label: Label
var _settings_sound_cue_volume_value: Label
var _settings_sound_cue_volume: HSlider
var _sound_cues_node
var _settings_window_label: Label
var _settings_window: OptionButton
var _settings_vsync_label: Label
var _settings_vsync: OptionButton
var _settings_fps_label: Label
var _settings_fps: OptionButton
var _settings_ui_scale_label: Label
var _settings_ui_scale: OptionButton
var _settings_save: Button
var _settings_reset: Button
var _settings_cancel: Button
var _settings_clear_thumbs: Button
var _clear_thumbs_dialog: ConfirmationDialog
var _settings_status: Label
var _open_volume := MenuSettings.DEFAULT_VOLUME
var _open_muted := MenuSettings.DEFAULT_MUTED
var _sound_cues := MenuSettings.DEFAULT_SOUND_CUES
var _open_sound_cues := MenuSettings.DEFAULT_SOUND_CUES
var _sound_cue_volume := MenuSettings.DEFAULT_SOUND_CUE_VOLUME
var _open_sound_cue_volume := MenuSettings.DEFAULT_SOUND_CUE_VOLUME
var _window_mode := MenuSettings.DEFAULT_WINDOW_MODE
var _open_window_mode := MenuSettings.DEFAULT_WINDOW_MODE
var _vsync := MenuSettings.DEFAULT_VSYNC
var _open_vsync := MenuSettings.DEFAULT_VSYNC
var _fps_cap := MenuSettings.DEFAULT_FPS_CAP
var _open_fps_cap := MenuSettings.DEFAULT_FPS_CAP
var _ui_scale := MenuSettings.DEFAULT_UI_SCALE
var _open_ui_scale := MenuSettings.DEFAULT_UI_SCALE
var _sensitivity := MenuSettings.DEFAULT_SENSITIVITY
var _open_sensitivity := MenuSettings.DEFAULT_SENSITIVITY
var _invert_y := MenuSettings.DEFAULT_INVERT_Y
var _open_invert_y := MenuSettings.DEFAULT_INVERT_Y
## Pointer camera toggles (docs/102). Both default off; the preview is live, the
## value persists only on Save, and Cancel restores the opening pair.
var _camera_edge_scroll := MenuSettings.DEFAULT_CAMERA_EDGE_SCROLL
var _open_camera_edge_scroll := MenuSettings.DEFAULT_CAMERA_EDGE_SCROLL
var _camera_zoom_to_cursor := MenuSettings.DEFAULT_CAMERA_ZOOM_TO_CURSOR
var _open_camera_zoom_to_cursor := MenuSettings.DEFAULT_CAMERA_ZOOM_TO_CURSOR
var _settings_edge_scroll_label: Label
var _settings_edge_scroll: OptionButton
var _settings_zoom_cursor_label: Label
var _settings_zoom_cursor: OptionButton
var _settings_sensitivity_label: Label
var _settings_sensitivity: HSlider
var _settings_sensitivity_value: Label
var _settings_invert_label: Label
var _settings_invert: OptionButton
var _color_mode := MenuSettings.DEFAULT_COLOR_MODE
var _open_color_mode := MenuSettings.DEFAULT_COLOR_MODE
var _settings_color_mode_label: Label
var _settings_color_mode: OptionButton
## UI theme mode (docs/13 §7, docs/102). Dark is the default; Light is the
## accessibility variant. The preview re-applies the root theme live; only Save
## persists it, and Cancel restores the opening mode.
var _theme_mode := MenuSettings.DEFAULT_UI_THEME
var _open_theme_mode := MenuSettings.DEFAULT_UI_THEME
var _settings_theme_label: Label
var _settings_theme: OptionButton
var _autosave_seconds := MenuSettings.DEFAULT_AUTOSAVE_SECONDS
var _open_autosave_seconds := MenuSettings.DEFAULT_AUTOSAVE_SECONDS
var _settings_autosave_label: Label
var _settings_autosave: OptionButton
## Inline explanation under the disabled Autosave row (world-only setting).
var _settings_autosave_note: Label
var _reduced_motion := MenuSettings.DEFAULT_REDUCED_MOTION
var _open_reduced_motion := MenuSettings.DEFAULT_REDUCED_MOTION
var _settings_motion_label: Label
var _settings_motion: OptionButton
## Visual day/night cycle: On animates the sun/moon from the sim clock; Off
## pins noon. Visual-only, so it persists beside Autosave under [gameplay].
var _day_night := MenuSettings.DEFAULT_DAY_NIGHT
var _open_day_night := MenuSettings.DEFAULT_DAY_NIGHT
var _settings_day_night_label: Label
var _settings_day_night: OptionButton
## Visual weather particles: On draws rain/snow, Off hides them while keeping
## the deterministic forecast.
var _weather_visuals := MenuSettings.DEFAULT_WEATHER_VISUALS
var _open_weather_visuals := MenuSettings.DEFAULT_WEATHER_VISUALS
var _settings_weather_visuals_label: Label
var _settings_weather_visuals: OptionButton
## Weather simulation effects: On applies rain/snow/winter modifiers, Off
## keeps construction speed and heating exactly neutral.
var _weather_affects_sim := MenuSettings.DEFAULT_WEATHER_AFFECTS_SIM
var _open_weather_affects_sim := MenuSettings.DEFAULT_WEATHER_AFFECTS_SIM
var _settings_weather_affects_sim_label: Label
var _settings_weather_affects_sim: OptionButton
var _toast_announcements := MenuSettings.DEFAULT_TOAST_ANNOUNCEMENTS
var _open_toast_announcements := MenuSettings.DEFAULT_TOAST_ANNOUNCEMENTS
var _settings_announcements_label: Label
var _settings_announcements: OptionButton
## Announcement verbosity: Minimal / Normal / Verbose. Orthogonal to the
## Off/Polite/Assertive mode above; Normal is the shipped chatter.
var _toast_verbosity := MenuSettings.DEFAULT_TOAST_VERBOSITY
var _open_toast_verbosity := MenuSettings.DEFAULT_TOAST_VERBOSITY
var _settings_verbosity_label: Label
var _settings_verbosity: OptionButton
## Per-category toast preferences (docs/102). The snapshot mirrors every other
## setting: preview applies live, Cancel restores the opening dictionary, Save
## persists it under [notifications].
var _notification_prefs: Dictionary = MenuSettings.DEFAULT_NOTIFICATION_PREFS.duplicate()
var _open_notification_prefs: Dictionary = MenuSettings.DEFAULT_NOTIFICATION_PREFS.duplicate()
var _settings_notifications_section: Label
var _settings_notification_labels: Dictionary = {}
var _settings_notification_rows: Dictionary = {}
var _crash_reports := MenuSettings.DEFAULT_CRASH_REPORTS
var _open_crash_reports := MenuSettings.DEFAULT_CRASH_REPORTS
var _settings_privacy_label: Label
var _settings_privacy: OptionButton
var _settings_privacy_notice: Label
var _settings_movement_label: Label
var _settings_movement: OptionButton
var _settings_language_label: Label
var _settings_language: OptionButton
var _language := MenuSettings.DEFAULT_LANGUAGE
var _open_language := MenuSettings.DEFAULT_LANGUAGE
## Locale codes in the language row order, parallel to the OptionButton items.
var _language_codes := PackedStringArray()
var _movement_scheme := InputBindings.DEFAULT_SCHEME
## Snapshot of the binding file's scheme + captured keys when Settings opened.
var _open_movement_scheme := InputBindings.DEFAULT_SCHEME
var _open_bindings := {}
var _settings_rebind: Button
var _settings_actions: Button
var _settings_pad_actions: Button
var _pad_actions_panel: VBoxContainer
var _pad_actions_reset: Button
var _pad_action_labels: Dictionary = {}
var _pad_action_buttons: Dictionary = {}
var _pad_capture_elapsed := 0.0
var _settings_export: Button
var _settings_import: Button
## Versioned settings export/import (docs/102). The export path is injectable
## for deterministic smokes; the default follows the active profile (named
## profiles export inside their profile folder, default keeps the legacy path).
var _settings_transfer_row: HBoxContainer
var _settings_transfer_export: Button
var _settings_transfer_import: Button
var _settings_export_path := SettingsProfiles.DEFAULT_EXPORT_PATH
## Read-only Settings rows Copy / Export TSV actions (docs/102). Test hooks
## can inject a directory/state/limits; nothing here writes settings.cfg.
var _settings_export_actions_row: HBoxContainer
var _settings_copy_tsv: Button
var _settings_export_tsv: Button
var _settings_export_live: Label
var _settings_export_copy_requests := 0
var _settings_export_requests := 0
var _settings_export_last_copied_text := ""
var _settings_export_last_copy_result: Dictionary = {}
var _settings_export_last_exported_text := ""
var _settings_export_last_export_path := ""
var _settings_export_last_export_result: Dictionary = {}
var _settings_export_dir := ""
var _settings_export_max_rows := SETTINGS_TSV_EXPORT_MAX_ROWS
var _settings_export_max_bytes := SETTINGS_TSV_EXPORT_MAX_BYTES
var _settings_export_last_announcement_kind := ""
var _settings_export_state_override = null
var _settings_export_force_unavailable := false
var _settings_keybind_export_row: HBoxContainer
var _settings_keybind_copy_tsv: Button
var _settings_keybind_export_tsv: Button
var _keybind_export_copy_requests := 0
var _keybind_export_requests := 0
var _keybind_export_last_copied_text := ""
var _keybind_export_last_exported_text := ""
var _keybind_export_last_export_path := ""
var _keybind_export_last_copy_result: Dictionary = {}
var _keybind_export_last_export_result: Dictionary = {}
var _keybind_export_dir := ""
var _keybind_export_max_rows := KeybindProfiles.EXPORT_MAX_ROWS
var _keybind_export_max_bytes := KeybindProfiles.EXPORT_MAX_BYTES
var _keybind_export_last_announcement_kind := ""
var _keybind_export_force_unavailable := false
## Keybind conflicts Copy / Export TSV actions beside the conflict list. The
## export model is the conflict catalog, so the Settings list's selection,
## scroll, search, and focus never change the text (docs/102 §5).
var _settings_conflicts_export_row: HBoxContainer
var _settings_conflicts_copy_tsv: Button
var _settings_conflicts_export_tsv: Button
var _conflicts_export_copy_requests := 0
var _conflicts_export_requests := 0
var _conflicts_export_last_copied_text := ""
var _conflicts_export_last_exported_text := ""
var _conflicts_export_last_export_path := ""
var _conflicts_export_last_copy_result: Dictionary = {}
var _conflicts_export_last_export_result: Dictionary = {}
var _conflicts_export_dir := ""
var _conflicts_export_max_rows := KeybindConflicts.EXPORT_MAX_ROWS
var _conflicts_export_max_bytes := KeybindConflicts.EXPORT_MAX_BYTES
var _conflicts_export_last_announcement_kind := ""
var _conflicts_export_force_unavailable := false
## Language-pack details Copy / Export TSV actions in the LanguageRow area.
var _language_copy_button: Button
var _language_export_button: Button
var _language_export_live: Label
var _language_export_copy_requests := 0
var _language_export_requests := 0
var _language_export_last_kind := ""
var _language_export_last_copied_text := ""
var _language_export_last_copy_result: Dictionary = {}
var _language_export_last_exported_text := ""
var _language_export_last_export_path := ""
var _language_export_last_export_result: Dictionary = {}
var _language_export_clipboard_seam := Callable()
## Cancel-first confirmation for a validated settings import. Nothing changes
## until Confirm; Cancel/Esc/B keeps live settings, controls, and disk intact.
var _settings_import_confirm_overlay: Control
var _settings_import_confirm_title: Label
var _settings_import_confirm_body: Label
var _settings_import_confirm_confirm: Button
var _settings_import_confirm_cancel: Button
var _settings_import_confirm_open := false
var _settings_import_pending: Dictionary = {}
## Keybind profile import picker (modal inside the Settings overlay). Lists
## saved profiles deterministically, applies only the chosen row, and restores
## focus + bindings on Cancel/Esc/B.
var _import_picker_overlay: Control
var _import_picker_title: Label
var _import_picker_body: Label
var _import_picker_list: VBoxContainer
var _import_picker_status: Label
var _import_picker_cancel: Button
var _import_picker_open := false
var _import_picker_entries: Array = []
var _import_picker_buttons: Array[Button] = []
var _import_picker_total := 0
var _import_picker_truncated := false
var _import_picker_status_key := ""
var _import_picker_status_args: Dictionary = {}
## Result code behind the picker status, or -1 for an informational note.
## The shared model maps it to the accent/danger tone.
var _import_picker_status_code := -1
## "Keybind conflicts" row + list, shown only when a saved binding collides
## with another catalog action (docs/102). The row owns one Reset per conflict.
var _settings_conflicts: Button
var _conflicts_sort_row: HBoxContainer
var _conflicts_sort: Button
var _conflicts_panel: VBoxContainer
var _conflicts_open := false
## Session-only conflict list order. `default` is the legacy scan order; the
## mode is never persisted and every close resets it.
var _conflicts_sort_mode := "default"
## The single headless startup line, kept for the smoke to assert.
var _startup_conflicts_line := ""
## Read-only controls reference (same scene the world opens on `?`/F12).
var _settings_reference: Button
var _controls_help
var _controls_help_root: Control
var _actions_panel: VBoxContainer
var _actions_reset: Button
## action id -> row label / key button, in InputBindings.ACTION_SET order.
var _action_labels: Dictionary = {}
var _action_buttons: Dictionary = {}
var _settings_capture: Label
## Index into InputBindings.ACTIONS while a capture sequence runs, else -1.
var _capture_step := -1
var _applying_settings := false
## Base `font_size` override per control, stored once so repeated scale applies
## multiply the original rather than compounding.
const UI_FONT_BASE_META := "ui_scale_base_font"

var _slots_overlay: Control
var _slots_title: Label
var _slots_hint_label: Label
var _slots_search_label: Label
var _slots_search: LineEdit
var _slots_no_match: Label
var _slots_sort_label: Label
var _slots_sort: OptionButton
var _slots_status_label: Label
var _slots_duplicate: Button
var _slots_repair: Button
var _slots_copy: Button
var _slots_export: Button
var _slots_cancel: Button
## Injectable save-slot export seam for deterministic smokes. `null` reads the
## real slots; a dictionary with `unavailable` refuses, and `states` overrides
## the modeled rows without touching any save file.
var _slot_export_model_override = null
var _slot_export_dir := ""
var _slot_export_max_rows := MAX_EXPORT_ROWS
var _slot_export_max_bytes := MAX_EXPORT_BYTES
var _slot_copy_requests := 0
var _slot_export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _slot_announcement := ""
var _slot_announcement_kind := ""
## Test-only clipboard seam; an invalid Callable falls back to DisplayServer.
var _clipboard_writer: Callable
var _slot_rows_box: VBoxContainer
## slot number (1..3) -> Button, rebuilt when the row model changes.
var _slot_buttons: Dictionary = {}
## slot number -> row action button, present only for present slots.
var _slot_rename_buttons: Dictionary = {}
var _slot_delete_buttons: Dictionary = {}
## slot number -> {main, rename, delete} controls used for focus wiring.
var _slot_row_actions: Dictionary = {}
## Latest `_slot_states()` model, unfiltered and in display order. Duplicate and
## its free-slot test read this, so a search never hides an available slot.
var _slot_all_entries: Array = []
## The visible subset of `_slot_all_entries`: the search query applied.
var _slot_entries: Array = []
## Live picker search text. Display-only, memory-only, cleared when the picker
## closes, so it can never filter the menu's Continue path.
var _slot_search_query := ""
## Display-only picker sort, persisted in `[gameplay] slot_sort`. It never
## changes which file a row action targets: actions carry the slot number.
var _slot_sort := MenuSettings.DEFAULT_SLOT_SORT
var _slot_focus_slot := 0
## Inline rename: 0 = inactive, otherwise the slot being renamed.
var _rename_slot := 0
var _rename_edit: LineEdit
## Delete confirmation: 0 = inactive, otherwise the slot awaiting confirmation.
var _confirm_delete_slot := 0
var _confirm_delete_button: Button
var _confirm_cancel_button: Button

var _focus_ring: Panel
var _ring_target: Control
var _focus_index := 0

## Corrupt-save recovery confirmation. `_recover_target` is the candidate the
## overlay was opened for; empty means closed. `_recover_restored` remembers a
## successful restore so closing rebuilds the menu (Continue becomes available).
var _recover_overlay: Control
var _recover_title: Label
var _recover_body: Label
var _recover_status: Label
var _recover_confirm: Button
var _recover_cancel: Button
var _recover_target: Dictionary = {}
var _recover_restored := false
var _cli_args := PackedStringArray()
var _recover_dialog: ConfirmationDialog

## Main-menu profile picker (docs/102). The button is a standalone control so
## the base ITEMS list and its pinned menu checksum stay unchanged; it joins
## the vertical focus/navigation chain before Settings. The overlay writes only
## the user-level Profile preference, never per-profile settings/saves.
var _profile_button: Button
var _profile_overlay: Control
var _profile_title: Label
var _profile_body: Label
var _profile_active_label: Label
var _profile_locked_label: Label
var _profile_list_label: Label
var _profile_cycle: Button
var _profile_rename_label: Label
var _profile_rename_cycle: Button
var _profile_rename_name_label: Label
var _profile_rename_name: LineEdit
var _profile_rename: Button
var _profile_rename_note: Label
var _profile_rename_target := Profile.DEFAULT_PROFILE
var _profile_name_label: Label
var _profile_name: LineEdit
var _profile_create: Button
var _profile_delete_label: Label
var _profile_delete_cycle: Button
var _profile_delete: Button
var _profile_delete_note: Label
var _profile_close: Button
var _profile_status: Label
var _profile_delete_target := Profile.DEFAULT_PROFILE
var _profile_confirm_overlay: Control
var _profile_confirm_title: Label
var _profile_confirm_body: Label
var _profile_confirm_delete: Button
var _profile_confirm_cancel: Button
var _profile_confirm_pending := ""
var _profile_confirm_kind := ""
var _profile_confirm_rename_from := ""
var _profile_confirm_rename_to := ""
var _profile_active_id := Profile.DEFAULT_PROFILE
var _profile_locked := false
var _profile_locked_source := ""
var _profile_names := PackedStringArray([Profile.DEFAULT_PROFILE])
var _profile_status_key := ""
var _profile_status_args: Dictionary = {}
## Read-only local-save content refusal overlay, built lazily from an
## `AppState.menu_content_failure` hand-off. Never writes saves or content.
var _content_mismatch_screen


func _ready() -> void:
	InputBindings.ensure_gamepad_bindings()
	var args := OS.get_cmdline_user_args()
	if args.has("--menu-smoke"):
		_remove_smoke_fixture()
	if args.has("--menu-slots-smoke"):
		_slot_root = OS.get_user_data_dir().path_join(SMOKE_SLOTS_DIR)
		_remove_slots_fixture()
	elif args.has("--slot-copy-smoke"):
		_slot_root = OS.get_user_data_dir().path_join(SMOKE_SLOTS_COPY_DIR)
		_remove_slots_fixture(SMOKE_SLOTS_COPY_DIR)
	elif args.has("--slot-rename-smoke"):
		_slot_root = OS.get_user_data_dir().path_join(SMOKE_RENAME_DIR)
		_remove_slots_fixture(SMOKE_RENAME_DIR)
	elif args.has("--save-recovery-smoke"):
		_slot_root = OS.get_user_data_dir().path_join(SMOKE_RECOVERY_DIR)
		_remove_slots_fixture(SMOKE_RECOVERY_DIR)
	elif args.has("--menu-smoke"):
		# The legacy resume fixture is the slot-1 fallback in the same root.
		_slot_root = OS.get_user_data_dir().path_join(SMOKE_SAVE_DIR)
	_save_file_path = _compute_save_path(args)
	_cli_args = args
	_items = _menu_items()
	_refresh_profile_state()
	_settings_export_path = SettingsProfiles.export_path_for(Profile.active_profile())
	_settings_path = MenuSettings.active_settings_path()
	if args.has("--menu-slots-smoke"):
		_settings_path = "user://settings_slots_smoke.cfg"
		if FileAccess.file_exists(_settings_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(_settings_path))
	if args.has("--display-smoke"):
		_settings_path = "user://settings_display_smoke.cfg"
	if args.has("--vsync-smoke"):
		_settings_path = "user://settings_vsync_smoke.cfg"
	if args.has("--ui-scale-smoke"):
		_settings_path = "user://settings_ui_scale_smoke.cfg"
	if args.has("--ui-scale-layout-smoke"):
		_settings_path = "user://settings_ui_scale_layout_smoke.cfg"
	if args.has("--camera-settings-smoke"):
		_settings_path = "user://settings_camera_smoke.cfg"
	if args.has("--keybinds-smoke"):
		_settings_path = "user://settings_keybinds_smoke.cfg"
	if args.has("--key-capture-smoke"):
		_settings_path = "user://settings_key_capture_smoke.cfg"
	if args.has("--action-rebind-ui-smoke"):
		_settings_path = "user://settings_action_rebind_smoke.cfg"
	if args.has("--keybind-import-picker-smoke"):
		_settings_path = "user://settings_keybind_import_picker_smoke.cfg"
	if args.has("--keybind-conflicts-smoke"):
		_settings_path = "user://settings_keybind_conflicts_smoke.cfg"
	if args.has("--color-mode-smoke"):
		_settings_path = "user://settings_color_mode_smoke.cfg"
	if args.has("--language-pack-smoke"):
		_settings_path = "user://settings_language_pack_smoke.cfg"
	if args.has("--autosave-smoke"):
		_settings_path = "user://settings_autosave_smoke.cfg"
	if args.has("--reduced-motion-smoke"):
		_settings_path = "user://settings_reduced_motion_smoke.cfg"
	if args.has("--reset-defaults-smoke"):
		_settings_path = "user://settings_reset_smoke.cfg"
	if args.has("--menu-settings-smoke"):
		# Start from a clean profile; `_load_settings()` below then reads
		# built-in defaults. Never touches the default profile.
		_remove_menu_settings_fixture()
	if args.has("--settings-search-smoke"):
		_remove_settings_search_fixture()
	if args.has("--keybind-conflicts-smoke"):
		# Isolated profile so boot reads an empty binding file and the startup
		# line is deterministic. Never touches a real profile.
		_remove_keybind_conflicts_fixture()

	_i18n = WorldI18n.new()
	if get_node_or_null("SoundCues") == null:
		_sound_cues_node = SoundCues.new()
		_sound_cues_node.name = "SoundCues"
		add_child(_sound_cues_node)
	else:
		_sound_cues_node = get_node("SoundCues")
	_load_settings()
	_print_startup_conflicts()
	_build_ui()
	_apply_locale(_i18n.locale())
	set_process(false)
	var startup_error := AppState.menu_load_error
	AppState.menu_load_error = ""
	var startup_content_failure: Dictionary = AppState.menu_content_failure
	AppState.menu_content_failure = {}
	if not startup_error.is_empty():
		_set_footer_message(startup_error)
	if not startup_content_failure.is_empty():
		_show_local_content_mismatch(startup_content_failure)
	resized.connect(_update_focus_ring)
	resized.connect(_update_menu_scroll_limits)

	if forward_target(args) != "":
		# Deferred: Godot forbids replacing the current scene from inside its
		# own _ready, and the deferred call keeps the existing smokes unchanged.
		call_deferred("_forward_to_main")
		return
	if args.has("--display-smoke"):
		_smoke_mode = true
		call_deferred("_run_display_smoke")
		return
	if args.has("--vsync-smoke"):
		_smoke_mode = true
		call_deferred("_run_vsync_smoke")
		return
	if args.has("--ui-scale-smoke"):
		_smoke_mode = true
		call_deferred("_run_ui_scale_smoke")
		return
	if args.has("--ui-scale-layout-smoke"):
		_smoke_mode = true
		call_deferred("_run_layout_150_smoke")
		return
	if args.has("--camera-settings-smoke"):
		_smoke_mode = true
		call_deferred("_run_camera_smoke")
		return
	if args.has("--keybinds-smoke"):
		_smoke_mode = true
		call_deferred("_run_keybinds_smoke")
		return
	if args.has("--key-capture-smoke"):
		_smoke_mode = true
		call_deferred("_run_key_capture_smoke")
		return
	if args.has("--action-rebind-ui-smoke"):
		_smoke_mode = true
		call_deferred("_run_action_rebind_ui_smoke")
		return
	if args.has("--keybind-import-picker-smoke"):
		_smoke_mode = true
		call_deferred("_run_keybind_import_picker_smoke")
		return
	if args.has("--keybind-conflicts-smoke"):
		_smoke_mode = true
		call_deferred("_run_keybind_conflicts_smoke")
		return
	if args.has("--color-mode-smoke"):
		_smoke_mode = true
		call_deferred("_run_color_mode_smoke")
		return
	if args.has("--language-pack-smoke"):
		_smoke_mode = true
		call_deferred("_run_language_pack_smoke")
		return
	if args.has("--autosave-smoke"):
		_smoke_mode = true
		call_deferred("_run_autosave_smoke")
		return
	if args.has("--reduced-motion-smoke"):
		_smoke_mode = true
		call_deferred("_run_reduced_motion_smoke")
		return
	if args.has("--reset-defaults-smoke"):
		_smoke_mode = true
		call_deferred("_run_reset_smoke")
		return
	if args.has("--menu-settings-smoke"):
		_smoke_mode = true
		_run_menu_settings_smoke()
		return
	if args.has("--settings-search-smoke"):
		_smoke_mode = true
		call_deferred("_run_settings_search_smoke")
		return
	if args.has("--menu-smoke"):
		_smoke_mode = true
		_run_smoke()
		return
	if args.has("--menu-slots-smoke"):
		_smoke_mode = true
		_run_slots_smoke()
		return
	if args.has("--slot-copy-smoke"):
		_smoke_mode = true
		_run_slot_copy_smoke()
		return
	if args.has("--slot-rename-smoke"):
		_smoke_mode = true
		_run_slot_rename_smoke()
		return
	if args.has("--save-recovery-smoke"):
		_smoke_mode = true
		_run_save_recovery_smoke()
		return

	_set_focus(0)
	if _content_mismatch_screen != null and _content_mismatch_screen.visible:
		_set_menu_focusable(false)
		_content_mismatch_screen.focus_default()
	_update_focus_ring()
	call_deferred("_update_focus_ring")


## Scene the menu should hand over to for these user args, or "" when it should
## stay at the menu. Kept pure so the smoke can test the forwarding contract
## without changing scenes.
static func forward_target(args: PackedStringArray) -> String:
	for flag in FORWARD_FLAGS:
		if args.has(flag):
			return MAIN_SCENE
	return ""


func _forward_to_main() -> void:
	var error := get_tree().change_scene_to_file(MAIN_SCENE)
	if error != OK:
		push_error("main_menu: could not open %s (error %d)" % [MAIN_SCENE, error])
		get_tree().quit(1)


## Directory holding the three slots and the legacy save. Overridden by the
## smokes; empty means the real campaign directory.
func _slot_root_dir() -> String:
	if not _slot_root.is_empty():
		return _slot_root
	return OS.get_user_data_dir().path_join(SAVE_DIR)


func _legacy_save_path() -> String:
	return _slot_root_dir().path_join(SAVE_FILE)


func _slot_save_path(slot: int) -> String:
	var index := clampi(slot, 1, SLOT_FILES.size()) - 1
	return _slot_root_dir().path_join(SLOT_DIR).path_join(SLOT_FILES[index])


## Display-only sidecar holding the player's name for a slot. Renaming and
## clearing never touch `slot-N.json`.
func _slot_meta_path(slot: int) -> String:
	return _slot_root_dir().path_join(
		SLOT_DIR
	).path_join(SLOT_META_TEMPLATE % clampi(slot, 1, SLOT_FILES.size()))


## `{name, updated_unix}` or `{}` when missing, malformed, or oversized. A bad
## sidecar must never stop the picker from opening. Shared with the in-game
## Save As dialog so rename and Save As write the same shape.
func _read_slot_meta(slot: int) -> Dictionary:
	return SaveSlots.read_meta(_slot_root_dir(), slot)


## Trim, then bound to `SLOT_NAME_MAX`. Whitespace-only means "no name".
func _normalize_slot_name(text: String) -> String:
	return SaveSlots.normalize_name(text)


## Persist a name atomically (temp file + rename). `name` is already
## normalized. Returns false when the sidecar could not be written.
func _write_slot_meta(slot: int, name: String) -> bool:
	return SaveSlots.write_meta(_slot_root_dir(), slot, name)


## Optional preview PNG beside a slot, written by the game after a save.
func _slot_info_path(slot: int) -> String:
	return _slot_root_dir().path_join(
		SLOT_DIR
	).path_join(SLOT_INFO_TEMPLATE % clampi(slot, 1, SLOT_FILES.size()))


## `{population, age_days, ...}` or `{}`. Values outside the accepted range are
## dropped, so a hand-edited or corrupted sidecar never renders as `-1`.
func _read_slot_info(slot: int) -> Dictionary:
	return SaveSlots.read_info(_slot_root_dir(), slot)


func _slot_thumb_path(slot: int) -> String:
	return _slot_save_path(slot).get_basename() + SLOT_THUMB_SUFFIX


## Remove every artifact a slot owns: the save, both sidecars, and the preview
## (plus a quarantined `.corrupt` copy). The legacy `world.json` fallback is
## left alone: the picker only owns `slot-N.*`.
func _delete_slot_files(slot: int) -> int:
	return SaveSlots.delete_slot_artifacts(_slot_root_dir(), slot)


## A copy target must hold none of the slot's artifacts (save, name/info
## sidecars, preview), so a partial slot never becomes a half-copy. The slot
## model uses `_slot_source_path`, so the slot-1 legacy fallback also counts as
## occupied and is never overwritten.
func _slot_is_free(slot: int, states: Array) -> bool:
	for state in states:
		if int(state["slot"]) == slot and bool(state["present"]):
			return false
	return SaveSlots.slot_is_free(_slot_root_dir(), slot)


## Localized " (copy)" name, kept unique against the other slots' names and
## inside the 24-character budget. A name that is already taken gets the next
## free number (`Harbor 2 (copy)`).
func _copy_slot_name(base_name: String, source: int, target: int) -> String:
	var suffix: String = _i18n.t("base.ui.menu.slots.copy_suffix")
	var budget := maxi(SLOT_NAME_MAX - suffix.length(), 1)
	var stem := base_name.substr(0, budget).strip_edges()
	var candidate := _normalize_slot_name(stem + suffix)
	var used := {}
	for state in _slot_states():
		var slot := int(state["slot"])
		if slot == source or slot == target:
			continue
		var other := str(state.get("name", ""))
		if not other.is_empty():
			used[other] = true
	var index := 2
	while used.has(candidate) and index < 100:
		var tag := " %d" % index
		var fit := maxi(SLOT_NAME_MAX - suffix.length() - tag.length(), 1)
		candidate = _normalize_slot_name(
			base_name.substr(0, fit).strip_edges() + tag + suffix
		)
		index += 1
	return candidate


## Copy one readable slot into another free slot. The save, both sidecars, and
## the preview travel through `SaveSlots.copy_slot_artifacts`, so the copy is
## byte-exact and a partial target is never replaced. A named source then gets
## the localized " (copy)" suffix and a fresh `updated_unix`; an unnamed source
## keeps the copy unnamed.
func _copy_slot_files(source: int, target: int) -> bool:
	if source == target:
		return false
	if not SaveSlots.copy_slot_artifacts(
		_slot_root_dir(), source, target, _slot_source_path(source)
	):
		return false
	var name := _normalize_slot_name(str(_read_slot_meta(source).get("name", "")))
	if not name.is_empty():
		_write_slot_meta(target, _copy_slot_name(name, source, target))
	return true


## First free, writable slot in slot order, or `{}` when every slot is taken.
## A present save is never a candidate, so the loaded slot cannot be replaced.
func _copy_slot(source: int) -> Dictionary:
	var states := _slot_states()
	for state in states:
		var target := int(state["slot"])
		if target == source or not _slot_is_free(target, states):
			continue
		if _copy_slot_files(source, target):
			return {"ok": true, "target": target}
	if _readable_slots().is_empty():
		return {"ok": false, "reason": "source"}
	return {"ok": false, "reason": "full"}


func _clamp_slot_status(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= SLOT_STATUS_MAX:
		return trimmed
	return trimmed.substr(0, SLOT_STATUS_MAX).strip_edges()


func _set_slot_status(text: String, kind := "status") -> void:
	if _slots_status_label == null:
		return
	_slots_status_label.text = _clamp_slot_status(text)
	_slots_status_label.visible = not _slots_status_label.text.is_empty()
	_slots_status_label.accessibility_name = _a11y_clamp(_slots_status_label.text)
	_slots_status_label.accessibility_description = _a11y_clamp(_slots_status_label.text)
	_slots_status_label.accessibility_live = A11Y_LIVE_POLITE
	_slot_announcement = _slots_status_label.text
	_slot_announcement_kind = kind


## Copy the focused readable slot. The footer button and the `C` key share this
## path, so keyboard and mouse cannot diverge.
func _duplicate_focused_slot() -> Dictionary:
	var source := _slot_focus_slot
	if not bool(_slot_state(source).get("readable", false)):
		source = _newest_readable_slot()
	var result := _copy_slot(source)
	if not bool(result.get("ok", false)):
		var key := (
			"base.ui.menu.slots.copy_full"
			if str(result.get("reason", "")) == "full"
			else "base.ui.menu.slots.copy_failed"
		)
		_set_slot_status(_i18n.t(key))
		return result
	var target := int(result["target"])
	_set_slot_status(_i18n.t("base.ui.menu.slots.copy_status", {
		"source": source,
		"target": target,
	}))
	_refresh_slot_rows()
	_focus_slot_row(target)
	return result


## Repair previews for all three slots. The scan is bounded to three small
## files and never touches a save; the result is reported in the status line
## while focus stays on the footer action, so the picker cannot be blocked.
func _repair_slot_previews() -> Dictionary:
	var result := SaveSlots.repair_previews(_slot_root_dir())
	_refresh_slot_rows()
	var repaired := int(result.get("repaired", 0))
	var corrupt := int(result.get("corrupt", 0))
	if repaired <= 0:
		_set_slot_status(_i18n.t("base.ui.menu.slots.repair_clean"))
	elif corrupt > 0:
		_set_slot_status(_i18n.t("base.ui.menu.slots.repair_result_corrupt", {
			"count": repaired,
			"corrupt": corrupt,
		}))
	else:
		_set_slot_status(_i18n.t("base.ui.menu.slots.repair_result", {
			"count": repaired,
		}))
	return result


## Search-field Ctrl+C copies the full save-slot table instead of being
## swallowed by the LineEdit; typed text still never triggers actions.
func _on_slot_search_gui_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key := event as InputEventKey
	if (
		key.ctrl_pressed
		and not key.shift_pressed
		and (key.keycode == KEY_C or key.physical_keycode == KEY_C)
	):
		_copy_save_slots()
		if _slots_search != null:
			_slots_search.accept_event()


# --- save-slot metadata copy / export ------------------------------------

func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func copy_requests() -> int:
	return _slot_copy_requests


func export_requests() -> int:
	return _slot_export_requests


func last_slot_announcement() -> String:
	return _slot_announcement


func last_slot_announcement_kind() -> String:
	return _slot_announcement_kind


## Test-only clipboard seam (mirrors the photo gallery): a valid Callable
## receives the TSV text and returns `{clipboard, written, reason}` or a bool.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


func copy_save_slots() -> Dictionary:
	return _copy_save_slots()


func export_save_slots(path: String = "") -> Dictionary:
	return _export_save_slots(path)


## Override the export directory for tests; empty restores `user://exports`.
func set_slot_export_dir(dir: String) -> void:
	_slot_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic filesystem; non-positive values restore the shipped constants.
func set_slot_export_bounds(max_rows: int, max_bytes: int) -> void:
	_slot_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_slot_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func slot_export_limits() -> Dictionary:
	return {
		"rows": _slot_export_max_rows,
		"bytes": _slot_export_max_bytes,
	}


func slot_export_filename() -> String:
	return EXPORT_FILENAME


func slot_export_path() -> String:
	var root := EXPORT_DIR if _slot_export_dir.is_empty() else _slot_export_dir
	return root.path_join(slot_export_filename())


## Test-only model override: `null` reads the real slots; `{"unavailable": code}`
## refuses; `{"states": Array}` supplies modeled slot states without touching
## any save file.
func set_slot_export_model_override(override) -> void:
	_slot_export_model_override = override


func _slot_export_nonneg_int(value):
	if typeof(value) == TYPE_BOOL:
		return null
	if typeof(value) == TYPE_INT:
		return int(value) if int(value) >= 0 else null
	if typeof(value) == TYPE_FLOAT:
		var number := float(value)
		if not is_finite(number) or number < 0.0 or number != floor(number):
			return null
		return int(number)
	return null


func _slot_export_text_value(entry: Dictionary, key: String) -> String:
	if not entry.has(key):
		return ""
	var value = entry.get(key, null)
	if value is String or value is StringName:
		var text := str(value)
		if not text.strip_edges().is_empty():
			return text
	return ""


func _slot_export_flag(entry: Dictionary, key: String):
	if not entry.has(key):
		return null
	var value = entry.get(key, null)
	if typeof(value) == TYPE_BOOL:
		return bool(value)
	return null


func _slot_export_slot_number(entry: Dictionary) -> int:
	var value = _slot_export_nonneg_int(entry.get("slot", null))
	if value == null or int(value) < 1:
		return -1
	return int(value)


func _slot_export_unavailable_reason() -> String:
	if _slot_export_model_override is Dictionary:
		var override: Dictionary = _slot_export_model_override
		if override.has("unavailable"):
			var reason := str(override.get("unavailable", "")).strip_edges()
			return reason if not reason.is_empty() else "unavailable"
	return ""


## Every modeled slot row in ascending slot order, independent of the live
## search, display sort, selection, and focus. Duplicate slots stay
## deterministic by input order; malformed entries without a usable slot still
## render with `—` and explicit reasons rather than being fabricated.
func _slot_export_entries() -> Array:
	var source: Array = []
	if _slot_export_model_override is Dictionary:
		var override: Dictionary = _slot_export_model_override
		if override.has("unavailable"):
			return []
		if override.has("states") and override["states"] is Array:
			source = (override["states"] as Array).duplicate()
		else:
			return []
	else:
		source = _slot_states()
	var wrapped: Array = []
	for index in source.size():
		var raw = source[index]
		if raw is Dictionary:
			wrapped.append({
				"state": raw,
				"index": index,
				"slot": _slot_export_slot_number(raw),
			})
	wrapped.sort_custom(func(a, b):
		var a_slot := int(a["slot"])
		var b_slot := int(b["slot"])
		if a_slot < 1:
			a_slot = 1_000_000_000
		if b_slot < 1:
			b_slot = 1_000_000_000
		if a_slot != b_slot:
			return a_slot < b_slot
		return int(a["index"]) < int(b["index"])
	)
	var entries: Array = []
	for item in wrapped:
		entries.append(item["state"])
	return entries


func _slot_export_has_model() -> bool:
	return (
		_slot_export_unavailable_reason().is_empty()
		and not _slot_export_entries().is_empty()
	)


func _slot_export_missing_status() -> String:
	if _slots_overlay == null or not _slots_overlay.visible:
		return "closed"
	if not is_visible_in_tree() or not _slots_overlay.is_visible_in_tree():
		return "hidden"
	if not _slot_export_unavailable_reason().is_empty():
		return "unavailable"
	if _slot_export_entries().is_empty():
		return "empty"
	return ""


func _slot_export_missing_reason(status: String) -> String:
	if status == "unavailable":
		var code := _slot_export_unavailable_reason()
		return code if not code.is_empty() else "unavailable"
	return status


func _slot_export_missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	match status:
		"empty":
			return _i18n.t(
				"base.ui.menu.slots.copy_empty" if is_copy
				else "base.ui.menu.slots.export_empty"
			)
		"closed":
			return _i18n.t(
				"base.ui.menu.slots.copy_closed" if is_copy
				else "base.ui.menu.slots.export_closed"
			)
		"hidden":
			return _i18n.t(
				"base.ui.menu.slots.copy_hidden" if is_copy
				else "base.ui.menu.slots.export_hidden"
			)
	return _i18n.t(
		"base.ui.menu.slots.copy_unavailable" if is_copy
		else "base.ui.menu.slots.export_unavailable"
	)


func export_columns() -> Array:
	return [
		_i18n.t("base.ui.menu.slots.export.column.slot"),
		_i18n.t("base.ui.menu.slots.export.column.id"),
		_i18n.t("base.ui.menu.slots.export.column.state"),
		_i18n.t("base.ui.menu.slots.export.column.name"),
		_i18n.t("base.ui.menu.slots.export.column.city"),
		_i18n.t("base.ui.menu.slots.export.column.population"),
		_i18n.t("base.ui.menu.slots.export.column.day"),
		_i18n.t("base.ui.menu.slots.export.column.age"),
		_i18n.t("base.ui.menu.slots.export.column.tier"),
		_i18n.t("base.ui.menu.slots.export.column.buildings"),
		_i18n.t("base.ui.menu.slots.export.column.placements"),
		_i18n.t("base.ui.menu.slots.export.column.size"),
		_i18n.t("base.ui.menu.slots.export.column.readable"),
		_i18n.t("base.ui.menu.slots.export.column.corrupt"),
		_i18n.t("base.ui.menu.slots.export.column.thumbnail"),
		_i18n.t("base.ui.menu.slots.export.column.metadata"),
		_i18n.t("base.ui.menu.slots.export.column.pack"),
		_i18n.t("base.ui.menu.slots.export.column.missing"),
	]


## Every modeled save-slot row, independent of UI search/sort/selection/scroll.
## Absent, wrong-typed, or corrupt fields render `—` with explicit localized
## Missing reasons; no wall-clock or save-byte content is exported.
func export_rows() -> Array:
	var rows: Array = []
	if not _slot_export_unavailable_reason().is_empty():
		return rows
	for entry in _slot_export_entries():
		rows.append(_slot_export_row(entry))
	return rows


func _slot_export_add_reason(reasons: Array, key: String) -> void:
	var code := "base.ui.menu.slots.export.missing.%s" % key
	if not reasons.has(code):
		reasons.append(code)


func _slot_export_yes_no(value: bool) -> String:
	return _i18n.t(
		"base.ui.menu.slots.export.yes" if value
		else "base.ui.menu.slots.export.no"
	)


func _slot_export_row(entry: Dictionary) -> Array:
	var reasons: Array = []
	var slot_number := _slot_export_slot_number(entry)
	var slot_text := MISSING_FIELD
	var id_text := MISSING_FIELD
	if slot_number >= 1:
		slot_text = _i18n.format_int(slot_number)
		id_text = "slot-%d" % slot_number
	else:
		_slot_export_add_reason(reasons, "slot")

	var present_flag = _slot_export_flag(entry, "present")
	var corrupt_flag = _slot_export_flag(entry, "corrupt")
	var readable_flag = _slot_export_flag(entry, "readable")
	var present_ok: bool = present_flag != null
	var corrupt_ok: bool = corrupt_flag != null
	var readable_ok: bool = readable_flag != null
	var present: bool = bool(present_flag) if present_ok else false
	var corrupt: bool = bool(corrupt_flag) if corrupt_ok else false
	var readable: bool = bool(readable_flag) if readable_ok else false
	if not present_ok:
		_slot_export_add_reason(reasons, "present")
	if not corrupt_ok:
		_slot_export_add_reason(reasons, "corrupt")
	if not readable_ok:
		_slot_export_add_reason(reasons, "readable")

	var state_text := MISSING_FIELD
	if present_ok and not present:
		state_text = _i18n.t("base.ui.menu.slots.empty")
		_slot_export_add_reason(reasons, "empty")
	elif present_ok and corrupt_ok and present and corrupt:
		state_text = _i18n.t("base.ui.menu.slots.corrupt")
		_slot_export_add_reason(reasons, "corrupt_save")
	elif (
		present_ok and corrupt_ok and readable_ok
		and present and not corrupt and readable
	):
		state_text = _i18n.t("base.ui.menu.slots.export.state.readable")
	elif present_ok and corrupt_ok and readable_ok and present and not corrupt:
		_slot_export_add_reason(reasons, "readable")

	var name_raw := _slot_export_text_value(entry, "name")
	var name_text := MISSING_FIELD
	if name_raw.is_empty():
		_slot_export_add_reason(reasons, "name")
	else:
		name_text = name_raw

	var city_raw := _slot_export_text_value(entry, "city")
	var city_text := MISSING_FIELD
	if city_raw.is_empty():
		_slot_export_add_reason(reasons, "city")
	else:
		city_text = city_raw

	var population_value = _slot_export_nonneg_int(entry.get("population", null))
	var population_text := MISSING_FIELD
	if population_value == null:
		_slot_export_add_reason(reasons, "population")
	else:
		population_text = _i18n.format_int(int(population_value))

	var day_value = _slot_export_nonneg_int(entry.get("age_days", null))
	var day_text := MISSING_FIELD
	if day_value == null:
		_slot_export_add_reason(reasons, "day")
	else:
		day_text = _i18n.format_int(int(day_value))

	var age_id := _slot_export_text_value(entry, "city_age")
	var age_text := MISSING_FIELD
	var age_ok := false
	if not age_id.is_empty() and SaveSlots.CITY_AGE_IDS.has(age_id):
		var age_key := "base.ui.build_catalog.age.%s" % age_id
		if _i18n.has_key(age_key, _i18n.locale()):
			age_text = _i18n.t(age_key)
			age_ok = true
	if not age_ok:
		_slot_export_add_reason(reasons, "age")

	var tier_value = _slot_export_nonneg_int(entry.get("city_tier", null))
	var tier_text := MISSING_FIELD
	if tier_value == null or int(tier_value) < 1:
		_slot_export_add_reason(reasons, "tier")
	else:
		tier_text = _i18n.format_int(int(tier_value))

	var buildings_value = _slot_export_nonneg_int(
		entry.get("completed_buildings", null))
	var buildings_text := MISSING_FIELD
	if buildings_value == null:
		_slot_export_add_reason(reasons, "buildings")
	else:
		buildings_text = _i18n.format_int(int(buildings_value))

	var placements_value = _slot_export_nonneg_int(
		entry.get("placement_count", null))
	var placements_text := MISSING_FIELD
	if placements_value == null:
		_slot_export_add_reason(reasons, "placements")
	else:
		placements_text = _i18n.format_int(int(placements_value))

	var size_text := MISSING_FIELD
	if present_ok and not present:
		_slot_export_add_reason(reasons, "save")
	else:
		var size_value = _slot_export_nonneg_int(entry.get("size", null))
		if size_value == null:
			_slot_export_add_reason(reasons, "size")
		else:
			size_text = _i18n.format_int(int(size_value))

	var thumbnail_available := false
	if present_ok and present and corrupt_ok and not corrupt and slot_number >= 1:
		var path_text := str(entry.get("path", ""))
		if not path_text.is_empty():
			var thumb_path := _slot_thumb_path(slot_number)
			if FileAccess.file_exists(thumb_path) \
					and SaveSlots.load_thumbnail(thumb_path) != null:
				thumbnail_available = true
	var thumbnail_text := _slot_export_yes_no(thumbnail_available)

	var pack_id := SaveSlots.valid_content_pack_id(
		_slot_export_text_value(entry, "content_pack_id"))
	var pack_text := MISSING_FIELD
	if pack_id.is_empty():
		_slot_export_add_reason(reasons, "pack")
	else:
		pack_text = _slot_pack_badge_text(entry)

	var metadata_available := (
		not name_raw.is_empty() or not city_raw.is_empty()
		or population_value != null or day_value != null
		or age_ok or tier_value != null or buildings_value != null
		or placements_value != null or not pack_id.is_empty()
	)
	var metadata_text: String = str(_i18n.t(
		"base.ui.menu.slots.export.available" if metadata_available
		else "base.ui.menu.slots.export.missing"
	))
	if not metadata_available:
		_slot_export_add_reason(reasons, "metadata")

	var missing_parts := PackedStringArray()
	for code in reasons:
		missing_parts.append(_i18n.t(str(code)))
	var missing_text := " · ".join(missing_parts)

	var readable_text := MISSING_FIELD
	if readable_ok:
		readable_text = _slot_export_yes_no(readable)
	var corrupt_text := MISSING_FIELD
	if corrupt_ok:
		corrupt_text = _slot_export_yes_no(corrupt)

	return [
		slot_text,
		id_text,
		state_text,
		name_text,
		city_text,
		population_text,
		day_text,
		age_text,
		tier_text,
		buildings_text,
		placements_text,
		size_text,
		readable_text,
		corrupt_text,
		thumbnail_text,
		metadata_text,
		pack_text,
		missing_text,
	]


func _slot_export_summary_line() -> String:
	var entries := _slot_export_entries()
	var readable_count := 0
	var corrupt_count := 0
	var empty_count := 0
	for entry in entries:
		var present_flag = _slot_export_flag(entry, "present")
		var corrupt_flag = _slot_export_flag(entry, "corrupt")
		var readable_flag = _slot_export_flag(entry, "readable")
		var present: bool = present_flag != null and bool(present_flag)
		var corrupt: bool = corrupt_flag != null and bool(corrupt_flag)
		var readable: bool = readable_flag != null and bool(readable_flag)
		if readable:
			readable_count += 1
		if present and corrupt:
			corrupt_count += 1
		if present_flag != null and not present:
			empty_count += 1
	return _i18n.t("base.ui.menu.slots.export.summary", {
		"total": _i18n.format_int(entries.size()),
		"readable": _i18n.format_int(readable_count),
		"corrupt": _i18n.format_int(corrupt_count),
		"empty": _i18n.format_int(empty_count),
	})


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes using
## standard double-quote escaping so column shape survives round trips.
func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func export_text() -> String:
	if not _slot_export_has_model():
		return ""
	var summary := _slot_export_summary_line().replace("\r", " ").replace("\n", " ")
	var table := format_tsv(export_columns(), export_rows())
	return "# " + summary + "\n" + table


func export_within_bounds() -> bool:
	if not _slot_export_has_model():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _slot_export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _slot_export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
	if _clipboard_writer.is_valid():
		var injected = _clipboard_writer.call(text)
		if injected is Dictionary:
			var info: Dictionary = injected
			return {
				"clipboard": bool(info.get("clipboard", false)),
				"written": bool(info.get("written", false)),
				"reason": str(info.get("reason", "")),
			}
		var ok := bool(injected)
		return {
			"clipboard": ok,
			"written": ok,
			"reason": "" if ok else "refused",
		}
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


## Record the full modeled save-slot table as TSV in the clipboard (headless
## reports the unavailable clipboard instead of pretending it wrote). Closed,
## hidden, empty, or unavailable pickers refuse with explicit status and no text.
func _copy_save_slots() -> Dictionary:
	_slot_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"filtered": false,
		"reason": "",
	}
	var missing_status := _slot_export_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = _slot_export_missing_reason(missing_status)
		_last_copy_result = result
		_set_slot_status(
			_slot_export_missing_message(missing_status, "copy"), "copy")
		return result
	var text := export_text()
	var rows := export_rows().size()
	result["ok"] = true
	result["rows"] = rows
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	_last_copy_result = result
	var msg := ""
	if result["status"] == "copied":
		msg = _i18n.t("base.ui.menu.slots.copied", {
			"rows": _i18n.format_int(rows),
		})
	else:
		msg = _i18n.t("base.ui.menu.slots.copy_clipboard_unavailable", {
			"rows": _i18n.format_int(rows),
		})
	_set_slot_status(msg, "copy")
	return result


## Export the full modeled save-slot table as deterministic TSV. Writes through
## a `.tmp` sibling plus rename so a partial file never appears under the final
## name. Closed/hidden/empty/unavailable/oversized pickers refuse before any
## filesystem write; write failures clean the `.tmp` sibling and leave any
## existing final file untouched. `path` overrides the default
## `user://exports/save_slots.tsv`; a trailing slash or existing directory
## target receives the slot filename.
func _export_save_slots(path: String = "") -> Dictionary:
	_slot_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	var missing_status := _slot_export_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = _slot_export_missing_reason(missing_status)
		_last_export_result = result
		_set_slot_status(
			_slot_export_missing_message(missing_status, "export"), "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		_set_slot_status(
			_i18n.t("base.ui.menu.slots.export_too_large"), "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = slot_export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
		target = target.path_join(slot_export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
	if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
		fail_reason = "mkdir_failed"
	else:
		var tmp_path := abs_path + ".tmp"
		var file := FileAccess.open(tmp_path, FileAccess.WRITE)
		if file == null:
			fail_reason = "open_failed"
		else:
			file.store_string(content)
			file.flush()
			var write_error := file.get_error()
			file.close()
			if write_error != OK:
				fail_reason = "write_failed"
				DirAccess.remove_absolute(tmp_path)
			elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
				fail_reason = "rename_failed"
				DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["error"] = fail_reason
		_last_export_result = result
		_set_slot_status(
			_i18n.t("base.ui.menu.slots.export_failed", {
				"reason": fail_reason,
			}),
			"export"
		)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_export_path = abs_path
	_last_exported_text = content
	_last_export_result = result
	_set_slot_status(
		_i18n.t("base.ui.menu.slots.exported", {
			"rows": _i18n.format_int(rows),
			"file": abs_path.get_file(),
		}),
		"export"
	)
	return result


## The file a resume of `slot` would load. Slot 1 falls back to the pre-slot
## `world.json` only when `slot-1.json` does not exist, matching
## `world_placement.gd::_load_source_path`.
func _slot_source_path(slot: int) -> String:
	var path := _slot_save_path(slot)
	if slot == 1 and not FileAccess.file_exists(path):
		var legacy := _legacy_save_path()
		if FileAccess.file_exists(legacy):
			return legacy
	return path


## Newest readable slot, or 0. Ties break toward the higher slot so two files
## written in the same second still resolve deterministically.
func _newest_readable_slot(entries: Array = []) -> int:
	var states: Array = entries if not entries.is_empty() else _slot_states()
	var newest := 0
	var newest_time := -1
	for state in states:
		if not bool(state["readable"]):
			continue
		var modified := int(state["modified_unix"])
		if modified > newest_time or (modified == newest_time and int(state["slot"]) > newest):
			newest_time = modified
			newest = int(state["slot"])
	return newest


## The save path a legacy probe describes. The smoke points it at an isolated
## fixture; the real menu reads the newest readable slot or the legacy file.
func _compute_save_path(args: PackedStringArray) -> String:
	if args.has("--menu-slots-smoke") or args.has("--slot-copy-smoke"):
		return _slot_source_path(1)
	if args.has("--menu-smoke"):
		return "user://%s/%s" % [SMOKE_SAVE_DIR, SAVE_FILE]
	var newest := _newest_readable_slot()
	if newest > 0:
		return _slot_source_path(newest)
	return _legacy_save_path()


## Read-only save probe for one path: `{present, corrupt, modified_unix, size}`.
##
## `present` means the file exists with a non-zero size. `corrupt` means it is
## present but its bytes are not a JSON object (parse failure or a non-Dictionary
## root). A file above `SAVE_PARSE_LIMIT` is reported present without parsing.
## Nothing is written or removed here.
func _probe_save_path(path: String) -> Dictionary:
	var state := {
		"present": false,
		"corrupt": false,
		"modified_unix": 0,
		"size": 0,
	}
	if path.is_empty() or not FileAccess.file_exists(path):
		return state
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return state
	var size := file.get_length()
	file.close()
	state["size"] = size
	if size <= 0:
		return state
	state["present"] = true
	state["modified_unix"] = FileAccess.get_modified_time(path)
	if size > SAVE_PARSE_LIMIT:
		return state
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		# A non-empty file that reads empty is unreadable, not an empty object.
		state["corrupt"] = true
		return state
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		state["corrupt"] = true
	return state


func _resume_state() -> Dictionary:
	return _probe_save_path(_save_file_path)


func _backup_path(path: String) -> String:
	return path + BACKUP_SUFFIX


## First corrupt slot with a readable `.bak`, or `{}`. The legacy world.json is
## slot 1, so both paths are covered.
func _recovery_candidate() -> Dictionary:
	for state in _slot_states():
		if not bool(state.get("present", false)) or not bool(state.get("corrupt", false)):
			continue
		var backup := _backup_path(str(state["path"]))
		var backup_state := _probe_save_path(backup)
		if bool(backup_state.get("present", false)) and not bool(backup_state.get("corrupt", false)):
			var candidate: Dictionary = state.duplicate(true)
			candidate["backup"] = backup
			candidate["backup_date"] = _save_date_label(int(backup_state["modified_unix"]))
			return candidate
	return {}


## Probe all three slots in slot order: `{slot, path, present, corrupt,
## readable, modified_unix, size}`. Unreadable saves stay present+corrupt so
## the picker can explain why the row is disabled.
func _slot_states() -> Array:
	var states: Array = []
	for index in SLOT_FILES.size():
		var slot := index + 1
		var path := _slot_source_path(slot)
		var state := _probe_save_path(path)
		state["slot"] = slot
		state["path"] = path
		state["readable"] = bool(state["present"]) and not bool(state["corrupt"])
		state["name"] = _normalize_slot_name(str(_read_slot_meta(slot).get("name", "")))
		var info := _read_slot_info(slot)
		state["population"] = int(info.get("population", -1))
		state["age_days"] = int(info.get("age_days", -1))
		state["city_age"] = str(info.get("city_age", ""))
		state["city_tier"] = int(info.get("city_tier", -1))
		state["completed_buildings"] = int(info.get("completed_buildings", -1))
		state["placement_count"] = int(info.get("placement_count", -1))
		# Content-pack badge is sourced only from the display sidecar, never
		# by parsing or loading the save file (the probe above stays read-only).
		state["content_pack_id"] = SaveSlots.valid_content_pack_id(
			info.get(SaveSlots.INFO_CONTENT_PACK_ID_KEY, ""))
		state["content_pack_version"] = SaveSlots.valid_content_pack_version(
			info.get(SaveSlots.INFO_CONTENT_PACK_VERSION_KEY, ""))
		state["content_pack_checksum"] = SaveSlots.valid_content_pack_checksum(
			info.get(SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY, ""))
		# The rename sidecar is the player's label; a save-header `city_name`
		# is the fallback. Empty means "unknown", never a fabricated name.
		var city := str(state["name"])
		if city.is_empty():
			city = str(info.get("city_name", ""))
		state["city"] = city
		states.append(state)
	return states


func _readable_slots() -> Array:
	return _slot_states().filter(func(state): return bool(state["readable"]))


func _has_corrupt_slot() -> bool:
	for state in _slot_states():
		if bool(state["present"]) and bool(state["corrupt"]):
			return true
	return false


## Display order for the picker. `name` keeps slot order (the default and the
## pre-sort behaviour); the metadata modes sort descending and put a missing or
## invalid value (the `-1` the probe stores) last. `saved` sorts by the save
## file's modification time descending, with missing files last. Every mode
## breaks ties on the slot number, so the order is deterministic when two saves
## share a population, day, timestamp, or are both missing.
func _slot_sort_entries(states: Array, mode := "") -> Array:
	var sort_mode := MenuSettings.sanitize_slot_sort(
		mode if not mode.is_empty() else _slot_sort
	)
	var sorted := states.duplicate()
	if sort_mode == "name":
		sorted.sort_custom(func(a, b): return int(a["slot"]) < int(b["slot"]))
		return sorted
	var key := "modified_unix"
	if sort_mode == "population":
		key = "population"
	elif sort_mode == "age":
		key = "age_days"
	sorted.sort_custom(func(a, b):
		var a_value := int(a.get(key, -1))
		var b_value := int(b.get(key, -1))
		var a_missing := a_value < 0
		var b_missing := b_value < 0
		if sort_mode == "saved":
			if not bool(a.get("present", a_value > 0)):
				a_missing = true
			if not bool(b.get("present", b_value > 0)):
				b_missing = true
		if a_missing != b_missing:
			return not a_missing
		if a_value != b_value:
			return a_value > b_value
		return int(a["slot"]) < int(b["slot"])
	)
	return sorted


## Option index for the persisted sort, always valid after sanitizing.
func _slot_sort_index() -> int:
	var index := MenuSettings.SLOT_SORTS.find(
		MenuSettings.sanitize_slot_sort(_slot_sort)
	)
	return index if index >= 0 else 0


## Slot numbers in display order. Shared by the picker and its smoke.
func _slot_order(entries: Array) -> Array:
	var order: Array = []
	for state in entries:
		order.append(int(state["slot"]))
	return order


## Persist the choice and rebuild the rows in the new order. Display-only: the
## row model still carries each slot number, so rename/delete/duplicate keep
## targeting the same file. Focus stays on the sort control.
func _on_slot_sort_selected(index: int) -> void:
	if index < 0 or index >= MenuSettings.SLOT_SORTS.size():
		return
	var chosen := MenuSettings.sanitize_slot_sort(MenuSettings.SLOT_SORTS[index])
	if chosen == _slot_sort:
		return
	_slot_sort = chosen
	MenuSettings.save_slot_sort(_slot_sort, _settings_path)
	_refresh_slot_rows()
	_ring_target = _slots_sort
	_update_focus_ring()


## Local `YYYY-MM-DD HH:MM` stamp for the save hint and card. Godot's unix
## conversion is UTC, so the system time-zone bias is applied first; a save
## written at 14:05 local must read 14:05, not 12:05.
func _save_date_label(unix_time: int) -> String:
	var bias_seconds := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var stamp := Time.get_datetime_dict_from_unix_time(maxi(unix_time, 0) + bias_seconds)
	return "%04d-%02d-%02d %02d:%02d" % [
		int(stamp.get("year", 1970)),
		int(stamp.get("month", 1)),
		int(stamp.get("day", 1)),
		int(stamp.get("hour", 0)),
		int(stamp.get("minute", 0)),
	]


## Short file size for a slot row (`0 B`, `850 KB`, `1.2 MB`).
func _save_size_label(size: int) -> String:
	if size >= 1024 * 1024:
		return "%.1f MB" % (size / (1024.0 * 1024.0))
	if size >= 1024:
		return "%d KB" % (size / 1024)
	return "%d B" % maxi(size, 0)


func _resume_available() -> bool:
	return not _readable_slots().is_empty()


## Continue is the permanent first entry (docs/86). It is present even with no
## save, so the menu shape never shifts; it is disabled only when nothing on
## disk can be probed. A corrupt-only state stays activatable so a press can
## explain why nothing loads instead of silently doing nothing. With more than
## one readable slot a separate Load Game entry opens the existing picker;
## Continue itself always takes the newest readable slot by the same Age rule
## the picker uses (simulated days descending, missing values last, slot
## number as the deterministic tie-break).
func _menu_items() -> Array:
	var items: Array = []
	var states := _slot_states()
	var readable: Array = states.filter(func(state): return bool(state["readable"]))
	var newest := _continue_state(readable)
	var present := false
	for state in states:
		if bool(state["present"]):
			present = true
			break
	var continue_hint := "base.ui.menu.hint.continue_no_save"
	if not readable.is_empty():
		continue_hint = "base.ui.menu.hint.continue"
	elif present:
		continue_hint = "base.ui.menu.hint.continue_corrupt"
	items.append({
		"id": "continue",
		"label": "base.ui.menu.continue",
		"hint": continue_hint,
		"scene": RESUME_SCENE,
		"slot": int(newest.get("slot", 0)),
		"disabled": not present,
	})
	if readable.size() > 1:
		items.append({
			"id": "load_game",
			"label": "base.ui.menu.load_game",
			"hint": "base.ui.menu.hint.load_game",
			"scene": RESUME_SCENE,
			"picker": true,
		})
	var recover := _recovery_candidate()
	if not recover.is_empty():
		items.append({
			"id": "recover",
			"label": "base.ui.menu.recover",
			"hint": "base.ui.menu.hint.recover",
			"hint_args": {"slot": int(recover["slot"]), "date": str(recover["backup_date"])},
			"scene": "",
		})
	items.append_array(ITEMS.duplicate(true))
	return items


## Newest readable slot by the picker's Age rule, or `{}`. Sorting runs on a
## readable-only list first, so a corrupt newest file falls through to the next
## readable slot instead of blocking the action.
func _continue_state(entries: Array = []) -> Dictionary:
	var readable: Array = entries if not entries.is_empty() else _readable_slots()
	if readable.is_empty():
		return {}
	var sorted := _slot_sort_entries(readable, "age")
	return sorted[0] if not sorted.is_empty() else {}


## `Name · population · 12 min ago` for the line under Continue, or "" when
## nothing is readable. Bounded to `SLOT_SUMMARY_MAX`.
func _slot_summary_text(states: Array) -> String:
	var readable: Array = states.filter(func(state): return bool(state["readable"]))
	var newest := _continue_state(readable)
	if newest.is_empty():
		return ""
	var city := str(newest.get("name", ""))
	if city.is_empty():
		city = _i18n.t("base.ui.menu.continue.unnamed")
	var population := int(newest.get("population", -1))
	var population_text: String = (
		_i18n.format_int(population)
		if population >= 0
		else _i18n.t("base.ui.menu.continue.unknown_population")
	)
	return _clamp_slot_summary(_i18n.t("base.ui.menu.continue.summary", {
		"name": city,
		"population": population_text,
		"age": _continue_age_label(int(newest["modified_unix"])),
	}))


## Human-readable save age for the Continue summary. `now` is injectable so the
## smoke never depends on the wall clock. Future or equal timestamps read as
## "just now".
func _continue_age_label(modified_unix: int, now := -1) -> String:
	var reference := now if now > 0 else int(Time.get_unix_time_from_system())
	var delta := maxi(reference - modified_unix, 0)
	if delta < 60:
		return _i18n.t("base.ui.menu.continue.age_now")
	if delta < 3600:
		return _i18n.t("base.ui.menu.continue.age_minutes", {"count": int(delta / 60)})
	if delta < 172800:
		return _i18n.t("base.ui.menu.continue.age_hours", {"count": int(delta / 3600)})
	return _i18n.t("base.ui.menu.continue.age_days", {"count": int(delta / 86400)})


## Activate Continue. The save scene hand-off is the picker's own
## `_resume_slot`, so there is exactly one loader. Corrupt-only and empty
## states never change scenes: corrupt reports inline, empty is a no-op.
func _activate_continue() -> Dictionary:
	var newest := _continue_state()
	if not newest.is_empty():
		_resume_slot(int(newest["slot"]))
		return {"ok": true, "slot": int(newest["slot"])}
	if _has_present_slot():
		_set_footer_message(_i18n.t("base.ui.menu.continue_corrupt"))
		return {"ok": false, "reason": "corrupt"}
	return {"ok": false, "reason": "empty"}


func _has_present_slot() -> bool:
	for state in _slot_states():
		if bool(state["present"]):
			return true
	return false


## Replace the footer with an inline message (a failed Continue must be
## visible, not a silent no-op) and refresh the screen-reader description.
func _set_footer_message(text: String) -> void:
	if _footer_label == null:
		return
	_footer_label.text = text
	_refresh_accessibility()


## One short line: trim, then bound. A localized name plus a date fits well
## inside the bound, so the clamp only guards a pathological translation.
func _clamp_slot_summary(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= SLOT_SUMMARY_MAX:
		return trimmed
	return trimmed.substr(0, SLOT_SUMMARY_MAX).strip_edges()


## Show the Continue summary only while a readable slot exists. The label is
## presentation only: mouse-ignoring, no focus stop, and no navigation neighbour.
func _refresh_slot_summary() -> void:
	if _slot_summary_label == null or _i18n == null:
		return
	var text := _slot_summary_text(_slot_states())
	_slot_summary_label.text = text
	_slot_summary_label.visible = not text.is_empty()
	_a11y_set(
		_slot_summary_label,
		_i18n.t("base.ui.menu.slots.a11y.summary"),
		text
	)
	# The summary is a column row; showing/hiding it changes the scroll bound.
	call_deferred("_update_menu_scroll_limits")


func _remove_dir_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		var child := path.path_join(name)
		if dir.current_is_dir():
			_remove_dir_tree(child)
		else:
			DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _remove_smoke_fixture() -> void:
	var dir := ProjectSettings.globalize_path("user://" + SMOKE_SAVE_DIR)
	if DirAccess.dir_exists_absolute(dir):
		_remove_dir_tree(dir)


func _remove_slots_fixture(dir_name := SMOKE_SLOTS_DIR) -> void:
	var dir := ProjectSettings.globalize_path("user://" + dir_name)
	if not DirAccess.dir_exists_absolute(dir):
		return
	_remove_dir_tree(dir.path_join(SLOT_DIR))
	var legacy := dir.path_join(SAVE_FILE)
	if FileAccess.file_exists(legacy):
		DirAccess.remove_absolute(legacy)
	DirAccess.remove_absolute(dir)


## Remove `user://profiles/menu_settings_smoke/` (settings, bindings, prefs).
## The id is fixed, so this can never touch the default profile or a real
## player's named profile.
func _remove_menu_settings_fixture() -> void:
	var paths := MenuSettings.profile_paths(SMOKE_SETTINGS_PROFILE)
	var dir := str(paths["settings"]).get_base_dir()
	var absolute := ProjectSettings.globalize_path(dir)
	if DirAccess.dir_exists_absolute(absolute):
		_remove_dir_tree(absolute)


## Remove `user://profiles/settings_search_smoke/` before and after the search
## smoke; the fixed id keeps real profiles and the default settings untouched.
func _remove_settings_search_fixture() -> void:
	var paths := MenuSettings.profile_paths(SMOKE_SETTINGS_SEARCH_PROFILE)
	var dir := str(paths["settings"]).get_base_dir()
	var absolute := ProjectSettings.globalize_path(dir)
	if DirAccess.dir_exists_absolute(absolute):
		_remove_dir_tree(absolute)


## Remove `user://profiles/keybind_conflicts_smoke/` before the smoke run.
func _remove_keybind_conflicts_fixture() -> void:
	var paths := MenuSettings.profile_paths(SMOKE_KEYBIND_CONFLICTS_PROFILE)
	var dir := str(paths["input_bindings"]).get_base_dir()
	var absolute := ProjectSettings.globalize_path(dir)
	if DirAccess.dir_exists_absolute(absolute):
		_remove_dir_tree(absolute)


## Print the one deterministic conflict line in headless runs and never block
## boot on a conflict: the Settings row surfaces it instead (docs/102).
func _print_startup_conflicts() -> void:
	_startup_conflicts_line = KeybindConflicts.startup_line()
	if DisplayServer.get_name() == "headless":
		print(_startup_conflicts_line)


func _build_ui() -> void:
	_background_rect = ColorRect.new()
	_background_rect.name = "Background"
	_background_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_background_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_background_rect)
	_background_rect.color = Design.bg()

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	panel.name = "MenuPanel"
	Design.set_style_role(panel, "panel", _panel_style)
	center.add_child(panel)
	_menu_panel = panel

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", Design.SPACE_XL)
	margin.add_theme_constant_override("margin_top", Design.SPACE_L)
	margin.add_theme_constant_override("margin_right", Design.SPACE_XL)
	margin.add_theme_constant_override("margin_bottom", Design.SPACE_M)
	panel.add_child(margin)

	# The column scrolls instead of being clipped: at 200% UI scale the
	# buttons are taller than the viewport and Quit used to be off-screen.
	# `follow_focus` keeps keyboard/pad focus scrolled into view, and the
	# bounds below keep 100% at the exact content size (no scrollbar, same
	# centered panel).
	var scroll := ScrollContainer.new()
	scroll.name = "MenuScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	margin.add_child(scroll)
	_menu_scroll = scroll
	scroll.get_v_scroll_bar().value_changed.connect(_on_menu_scroll_changed)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", Design.SPACE_S)
	scroll.add_child(column)
	_menu_column = column

	_title_label = Label.new()
	_title_label.name = "Title"
	_title_label.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	Design.set_color_role(_title_label, "font_color", "text")
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_title_label)

	_subtitle_label = Label.new()
	_subtitle_label.name = "Subtitle"
	_subtitle_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_subtitle_label, "font_color", "text_muted")
	_subtitle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_subtitle_label)

	var buttons_box := VBoxContainer.new()
	buttons_box.name = "Buttons"
	buttons_box.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(buttons_box)
	_buttons_box = buttons_box

	_slot_summary_label = Label.new()
	_slot_summary_label.name = "SlotSummary"
	_slot_summary_label.custom_minimum_size = Vector2(BUTTON_WIDTH, 0)
	_slot_summary_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_slot_summary_label, "font_color", "text_muted")
	_slot_summary_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_slot_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_slot_summary_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slot_summary_label.visible = false
	_buttons_box.add_child(_slot_summary_label)

	_tiles_grid = GridContainer.new()
	_tiles_grid.name = "ActionTiles"
	_tiles_grid.columns = TILE_COLUMNS
	_tiles_grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_tiles_grid.add_theme_constant_override("h_separation", Design.SPACE_S)
	_tiles_grid.add_theme_constant_override("v_separation", Design.SPACE_S)
	_buttons_box.add_child(_tiles_grid)

	_build_profile_button()

	var hint_gap := Control.new()
	hint_gap.custom_minimum_size = Vector2(0, Design.SPACE_XS)
	column.add_child(hint_gap)

	_hint_label = Label.new()
	_hint_label.name = "Hint"
	_hint_label.custom_minimum_size = Vector2(BUTTON_WIDTH, 0)
	_hint_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_hint_label, "font_color", "text_muted")
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_hint_label)

	_footer_label = Label.new()
	_footer_label.name = "Footer"
	_footer_label.custom_minimum_size = Vector2(BUTTON_WIDTH, 0)
	_footer_label.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_footer_label, "font_color", "text_muted")
	_footer_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_footer_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_footer_label)

	_build_settings_overlay()
	_build_profile_overlay()
	_build_slots_overlay()

	_focus_ring = Panel.new()
	_focus_ring.name = "FocusRing"
	_focus_ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_focus_ring.z_index = 20
	_focus_ring.visible = false
	Design.set_style_role(_focus_ring, "panel", _focus_ring_style)
	add_child(_focus_ring)


## Bound the menu scroll so the centered panel keeps its exact content size
## when it fits, and fills the viewport (scrolling) when it does not. The
## scroll's minimum is the only knob: with no overflow the panel is identical
## to the pre-scroll layout, and a scrollbar width is reserved only while the
## bar is actually needed so a 460 px button is never clipped under it.
func _update_menu_scroll_limits() -> void:
	if _menu_scroll == null or _menu_column == null or _menu_panel == null:
		return
	if not is_inside_tree():
		return
	var viewport := get_viewport_rect().size
	var natural := _menu_column.get_combined_minimum_size()
	var chrome := Vector2(Design.SPACE_XL * 2, Design.SPACE_L + Design.SPACE_M)
	var panel_style := _menu_panel.get_theme_stylebox("panel")
	if panel_style != null:
		chrome += panel_style.get_minimum_size()
	var available := Vector2(
		maxf(viewport.x - chrome.x, 0.0),
		maxf(viewport.y - chrome.y, 0.0)
	)
	# Scroll only when the column cannot fit the viewport at all. Between
	# `available` and the viewport height the old centered panel overflowed
	# its margins but kept every row visible (the 150% case), so that layout
	# stays untouched.
	var needs_scroll := natural.y > viewport.y
	var bar_width := 0.0
	if needs_scroll:
		var bar := _menu_scroll.get_v_scroll_bar()
		if bar != null:
			bar_width = bar.get_combined_minimum_size().x
	_menu_scroll.custom_minimum_size = Vector2(
		natural.x + bar_width,
		available.y if needs_scroll else natural.y
	)
	# The bound change re-sorts the panel, which moves the buttons. Queue the
	# ring refresh after that sort so it never points at the pre-scroll rect.
	call_deferred("_update_focus_ring")


## A scroll (mouse wheel, follow-focus) moves the focused button under the
## ring; keep the ring on it.
func _on_menu_scroll_changed(_value: float) -> void:
	_update_focus_ring()


## (Re)build every button from `_items`. Called on ready (through the first
## locale apply) and whenever the locale apply runs, so the permanent Continue
## entry and conditional Load Game entry always match the same list the hints,
## focus ring, accessibility snapshot, and smoke read.
func _build_menu_buttons() -> void:
	if _buttons_box == null or _tiles_grid == null:
		return
	for button in _buttons:
		if is_instance_valid(button):
			var parent := button.get_parent()
			if parent != null:
				parent.remove_child(button)
			button.queue_free()
	_buttons.clear()
	_ids = PackedStringArray()

	# The lead enabled entry is the primary action; every other entry is a
	# ghost action. A disabled Continue never becomes the primary button.
	var primary_id := ""
	for entry in _items:
		var entry_id := str(entry["id"])
		if entry_id in ["continue", "load_game", "new_city"] \
				and not bool(entry.get("disabled", false)):
			primary_id = entry_id
			break
	if primary_id.is_empty() and not _items.is_empty():
		primary_id = str(_items[0]["id"])

	for index in _items.size():
		var item: Dictionary = _items[index]
		var item_id := str(item["id"])
		var button := Button.new()
		button.name = "Item_" + item_id
		button.focus_mode = Control.FOCUS_ALL
		var disabled := bool(item.get("disabled", false))
		button.disabled = disabled
		if disabled:
			# A disabled Continue is skipped by Up/Down, the D-pad, and Tab.
			button.focus_mode = Control.FOCUS_NONE
		# The external ring panel draws focus, so the button's own ring stays
		# empty rather than drawing a second one inside it.
		button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		_apply_button_kind(
			button,
			Design.BUTTON_PRIMARY if item_id == primary_id else Design.BUTTON_GHOST
		)
		button.set_meta("menu_id", item_id)
		_configure_menu_button(button, item_id, index)
		button.focus_entered.connect(_on_button_focus.bind(index))
		button.pressed.connect(_on_button_pressed.bind(item_id))
		if item_id == "continue":
			_buttons_box.add_child(button)
			_buttons_box.move_child(button, 0)
		else:
			_tiles_grid.add_child(button)
		_buttons.append(button)
		_ids.append(item_id)

	if _buttons.is_empty():
		return
	# The Continue summary sits directly under Continue, then the compact icon
	# grid. The profile picker is a standalone tile placed just before Settings.
	# It is not in ITEMS so the base button list/checksum stay pinned; it does
	# join the keyboard/D-pad focus chain.
	if _slot_summary_label != null and _slot_summary_label.get_parent() == _buttons_box:
		_buttons_box.move_child(_slot_summary_label, mini(1, _buttons_box.get_child_count() - 1))
	if _profile_button != null and _tiles_grid != null:
		if _profile_button.get_parent() != _tiles_grid:
			var old_parent := _profile_button.get_parent()
			if old_parent != null:
				old_parent.remove_child(_profile_button)
			_tiles_grid.add_child(_profile_button)
		var settings_index := _index_of("settings")
		if settings_index >= 0 and settings_index < _buttons.size():
			var settings_child: Control = _buttons[settings_index]
			_tiles_grid.move_child(
				_profile_button, maxi(0, settings_child.get_index() - 1)
			)
	if _tiles_grid.get_parent() == _buttons_box:
		_buttons_box.move_child(_tiles_grid, _buttons_box.get_child_count() - 1)
	# Vertical focus wraps over enabled buttons plus the profile row; the
	# engine's ui_up/ui_down navigation uses these, so a disabled Continue is
	# never a focus stop.
	var focusable: Array[Control] = []
	for button in _buttons:
		if not button.disabled and button.focus_mode == Control.FOCUS_ALL:
			focusable.append(button)
	if _profile_button != null and not _profile_button.disabled:
		var insert_at := focusable.size()
		var settings_button_index := _index_of("settings")
		if settings_button_index >= 0 and settings_button_index < _buttons.size():
			var settings_path := _buttons[settings_button_index].get_path()
			for index in focusable.size():
				if focusable[index].get_path() == settings_path:
					insert_at = index
					break
		focusable.insert(insert_at, _profile_button)
	if focusable.is_empty():
		return
	for index in focusable.size():
		var previous := focusable[(index - 1 + focusable.size()) % focusable.size()]
		var next := focusable[(index + 1) % focusable.size()]
		focusable[index].focus_neighbor_top = previous.get_path()
		focusable[index].focus_neighbor_bottom = next.get_path()


func _build_profile_button() -> void:
	_profile_button = Button.new()
	_profile_button.name = "ProfileButton"
	_profile_button.custom_minimum_size = Vector2(TILE_WIDTH, TILE_HEIGHT)
	_profile_button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_profile_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_profile_button.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
	_profile_button.focus_mode = Control.FOCUS_ALL
	_profile_button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_apply_button_kind(_profile_button, Design.BUTTON_GHOST)
	_profile_button.focus_entered.connect(_on_profile_focus)
	_profile_button.pressed.connect(_on_profile_pressed)
	_tiles_grid.add_child(_profile_button)


## Configure one main-menu action: Continue stays a labelled primary row, while
## every other action is a compact icon tile with a hover tooltip. The legacy
## label is always kept in `ui_label` metadata so checksums, accessibility, and
## tests keep the same stable text.
func _configure_menu_button(button: Button, item_id: String, index: int) -> void:
	var item: Dictionary = _items[index]
	var label: String = str(_i18n.t(str(item["label"]))) if _i18n != null else str(item["label"])
	var hint: String = _item_hint(item) if _i18n != null else ""
	var icon_name := str(MENU_ICONS.get(item_id, "chevron_right"))
	if item_id == "continue":
		button.custom_minimum_size = Vector2(BUTTON_WIDTH, BUTTON_HEIGHT)
		var texture := Design.icon(icon_name)
		if texture != null:
			button.icon = texture
		button.text = label
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.expand_icon = false
		button.add_theme_constant_override("icon_max_width", Design.ICON_SIZE_BODY)
		button.add_theme_constant_override("h_separation", Design.SPACE_S)
		button.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
		button.tooltip_text = hint
		button.set_meta("ui_label", label)
		button.set_meta("ui_icon", icon_name)
		button.accessibility_name = label
		button.accessibility_description = hint
	else:
		button.custom_minimum_size = Vector2(TILE_WIDTH, TILE_HEIGHT)
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
		Design.set_icon_button(
			button,
			icon_name,
			label,
			"%s\n%s" % [label, hint] if not hint.is_empty() else label,
			hint,
			Design.ICON_SIZE_TILE
		)


## Re-localize every menu action in place after a locale switch.
func _refresh_menu_button_labels() -> void:
	if _i18n == null:
		return
	for index in _buttons.size():
		if index >= _items.size() or not is_instance_valid(_buttons[index]):
			continue
		var item: Dictionary = _items[index]
		var button := _buttons[index]
		var label: String = str(_i18n.t(str(item["label"])))
		var hint: String = _item_hint(item)
		if str(item["id"]) == "continue":
			button.text = label
			button.tooltip_text = hint
			button.set_meta("ui_label", label)
			button.set_meta("ui_icon", str(MENU_ICONS.get("continue", "play")))
			button.accessibility_name = label
			button.accessibility_description = hint
		else:
			Design.set_icon_button(
				button,
				str(MENU_ICONS.get(str(item["id"]), "chevron_right")),
				label,
				"%s\n%s" % [label, hint] if not hint.is_empty() else label,
				hint,
				Design.ICON_SIZE_TILE
			)


func _build_profile_overlay() -> void:
	_profile_overlay = Control.new()
	_profile_overlay.name = "ProfileOverlay"
	_profile_overlay.visible = false
	_profile_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_profile_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_profile_overlay)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_profile_overlay.add_child(dim)

	var center := MarginContainer.new()
	center.name = "ProfileCenter"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.add_theme_constant_override("margin_left", 24)
	center.add_theme_constant_override("margin_top", 24)
	center.add_theme_constant_override("margin_right", 24)
	center.add_theme_constant_override("margin_bottom", 24)
	_profile_overlay.add_child(center)

	# Scrollable so the Profile overlay fits at 150% UI scale and under long
	# pseudo-localized strings, matching the Settings overlay.
	var scroll := ScrollContainer.new()
	scroll.name = "ProfileScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.add_child(scroll)

	var panel := PanelContainer.new()
	panel.name = "ProfilePanel"
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	Design.set_style_role(panel, "panel", _panel_style.bind(Design.RADIUS_MODAL))
	scroll.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_bottom", 22)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	margin.add_child(column)

	_profile_title = Label.new()
	_profile_title.name = "ProfileTitle"
	_profile_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	Design.set_color_role(_profile_title, "font_color", "text")
	column.add_child(_profile_title)

	_profile_body = Label.new()
	_profile_body.name = "ProfileBody"
	_profile_body.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_body.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_profile_body, "font_color", "text_muted")
	_profile_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_profile_body)

	_profile_active_label = Label.new()
	_profile_active_label.name = "ProfileActive"
	_profile_active_label.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_active_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_profile_active_label, "font_color", "text")
	_profile_active_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_profile_active_label)

	_profile_locked_label = Label.new()
	_profile_locked_label.name = "ProfileLocked"
	_profile_locked_label.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_locked_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_menu_accent(_profile_locked_label)
	_profile_locked_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_profile_locked_label.visible = false
	column.add_child(_profile_locked_label)

	_profile_list_label = Label.new()
	_profile_list_label.name = "ProfileAvailable"
	_profile_list_label.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_list_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_profile_list_label, "font_color", "text_muted")
	_profile_list_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_profile_list_label)

	_profile_cycle = _settings_button("ProfileCycle")
	_profile_cycle.custom_minimum_size = Vector2(220, 40)
	_profile_cycle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_profile_cycle.pressed.connect(_cycle_profile)
	column.add_child(_profile_cycle)

	_profile_rename_label = Label.new()
	_profile_rename_label.name = "ProfileRenameLabel"
	_profile_rename_label.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_rename_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_profile_rename_label, "font_color", "text")
	_profile_rename_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_profile_rename_label)

	_profile_rename_cycle = _settings_button("ProfileRenameCycle")
	_profile_rename_cycle.custom_minimum_size = Vector2(220, 40)
	_profile_rename_cycle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_profile_rename_cycle.pressed.connect(_cycle_profile_rename_target)
	column.add_child(_profile_rename_cycle)

	_profile_rename_name_label = Label.new()
	_profile_rename_name_label.name = "ProfileRenameNameLabel"
	_profile_rename_name_label.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_rename_name_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_profile_rename_name_label, "font_color", "text")
	column.add_child(_profile_rename_name_label)

	var rename_row := HBoxContainer.new()
	rename_row.name = "ProfileRenameRow"
	rename_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	rename_row.add_theme_constant_override("separation", 8)
	column.add_child(rename_row)

	_profile_rename_name = LineEdit.new()
	_profile_rename_name.name = "ProfileRenameName"
	_profile_rename_name.custom_minimum_size = Vector2(0, 38)
	_profile_rename_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_profile_rename_name.focus_mode = Control.FOCUS_ALL
	_profile_rename_name.max_length = Profile.MAX_LENGTH
	_profile_rename_name.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_profile_rename_name.text_submitted.connect(_on_profile_rename_name_submitted)
	_profile_rename_name.focus_entered.connect(_on_overlay_focus.bind(_profile_rename_name))
	rename_row.add_child(_profile_rename_name)

	_profile_rename = _settings_button("ProfileRename")
	_profile_rename.custom_minimum_size = Vector2(180, 40)
	_profile_rename.pressed.connect(_begin_profile_rename)
	rename_row.add_child(_profile_rename)

	_profile_rename_note = Label.new()
	_profile_rename_note.name = "ProfileRenameNote"
	_profile_rename_note.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_rename_note.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_profile_rename_note, "font_color", "text_muted")
	_profile_rename_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_profile_rename_note)

	_profile_delete_label = Label.new()
	_profile_delete_label.name = "ProfileDeleteLabel"
	_profile_delete_label.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_delete_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_profile_delete_label, "font_color", "text")
	_profile_delete_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_profile_delete_label)

	_profile_delete_cycle = _settings_button("ProfileDeleteCycle")
	_profile_delete_cycle.custom_minimum_size = Vector2(220, 40)
	_profile_delete_cycle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_profile_delete_cycle.pressed.connect(_cycle_profile_delete_target)
	column.add_child(_profile_delete_cycle)

	_profile_delete = _settings_button("ProfileDelete")
	_profile_delete.custom_minimum_size = Vector2(170, 40)
	_profile_delete.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_profile_delete.pressed.connect(_begin_profile_delete)
	column.add_child(_profile_delete)

	_profile_delete_note = Label.new()
	_profile_delete_note.name = "ProfileDeleteNote"
	_profile_delete_note.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_delete_note.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_profile_delete_note, "font_color", "text_muted")
	_profile_delete_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_profile_delete_note)

	_profile_name_label = Label.new()
	_profile_name_label.name = "ProfileNameLabel"
	_profile_name_label.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_name_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_profile_name_label, "font_color", "text")
	column.add_child(_profile_name_label)

	var name_row := HBoxContainer.new()
	name_row.name = "ProfileNameRow"
	name_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	name_row.add_theme_constant_override("separation", 8)
	column.add_child(name_row)

	_profile_name = LineEdit.new()
	_profile_name.name = "ProfileName"
	_profile_name.custom_minimum_size = Vector2(0, 38)
	_profile_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_profile_name.focus_mode = Control.FOCUS_ALL
	_profile_name.max_length = Profile.MAX_LENGTH
	_profile_name.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_profile_name.text_submitted.connect(_on_profile_name_submitted)
	_profile_name.focus_entered.connect(_on_overlay_focus.bind(_profile_name))
	name_row.add_child(_profile_name)

	_profile_create = _settings_button("ProfileCreate")
	_profile_create.custom_minimum_size = Vector2(170, 40)
	_profile_create.pressed.connect(_on_profile_create)
	name_row.add_child(_profile_create)

	_profile_status = Label.new()
	_profile_status.name = "ProfileStatus"
	_profile_status.custom_minimum_size = Vector2(SETTINGS_WIDTH, 18)
	_profile_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_menu_accent(_profile_status)
	_profile_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_profile_status)

	var buttons_row := HBoxContainer.new()
	buttons_row.name = "ProfileButtons"
	buttons_row.alignment = BoxContainer.ALIGNMENT_END
	column.add_child(buttons_row)
	_profile_close = _settings_button("ProfileClose")
	_profile_close.pressed.connect(_close_profile_picker)
	buttons_row.add_child(_profile_close)

	# Delete confirmation modal. It sits above the picker, focuses Cancel by
	# default, and blocks the picker controls while open.
	_profile_confirm_overlay = Control.new()
	_profile_confirm_overlay.name = "ProfileConfirmOverlay"
	_profile_confirm_overlay.visible = false
	_profile_confirm_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_profile_confirm_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_profile_overlay.add_child(_profile_confirm_overlay)

	var confirm_dim := ColorRect.new()
	confirm_dim.name = "Dim"
	confirm_dim.color = Color(0, 0, 0, 0.45)
	confirm_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	confirm_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_profile_confirm_overlay.add_child(confirm_dim)

	var confirm_center := CenterContainer.new()
	confirm_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_profile_confirm_overlay.add_child(confirm_center)

	var confirm_panel := PanelContainer.new()
	confirm_panel.name = "ProfileConfirmPanel"
	Design.set_style_role(confirm_panel, "panel", _panel_style.bind(Design.RADIUS_MODAL))
	confirm_center.add_child(confirm_panel)

	var confirm_margin := MarginContainer.new()
	confirm_margin.add_theme_constant_override("margin_left", 28)
	confirm_margin.add_theme_constant_override("margin_top", 22)
	confirm_margin.add_theme_constant_override("margin_right", 28)
	confirm_margin.add_theme_constant_override("margin_bottom", 20)
	confirm_panel.add_child(confirm_margin)

	var confirm_column := VBoxContainer.new()
	confirm_column.add_theme_constant_override("separation", 12)
	confirm_margin.add_child(confirm_column)

	_profile_confirm_title = Label.new()
	_profile_confirm_title.name = "ProfileConfirmTitle"
	_profile_confirm_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	Design.set_color_role(_profile_confirm_title, "font_color", "text")
	confirm_column.add_child(_profile_confirm_title)

	_profile_confirm_body = Label.new()
	_profile_confirm_body.name = "ProfileConfirmBody"
	_profile_confirm_body.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_profile_confirm_body.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_profile_confirm_body, "font_color", "text")
	_profile_confirm_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	confirm_column.add_child(_profile_confirm_body)

	var confirm_buttons := HBoxContainer.new()
	confirm_buttons.name = "ProfileConfirmButtons"
	confirm_buttons.alignment = BoxContainer.ALIGNMENT_END
	confirm_buttons.add_theme_constant_override("separation", 8)
	confirm_column.add_child(confirm_buttons)

	_profile_confirm_cancel = _settings_button("ProfileConfirmCancel")
	_profile_confirm_cancel.pressed.connect(_cancel_profile_confirm)
	confirm_buttons.add_child(_profile_confirm_cancel)

	_profile_confirm_delete = _settings_button("ProfileConfirmDelete")
	_profile_confirm_delete.pressed.connect(_confirm_profile_modal)
	confirm_buttons.add_child(_profile_confirm_delete)


func _refresh_profile_state() -> void:
	var args := OS.get_cmdline_user_args()
	var env := OS.get_environment("TOWNSMITH_PROFILE")
	_profile_active_id = Profile.active_profile()
	_profile_locked_source = Profile.override_source(args, env)
	_profile_locked = not _profile_locked_source.is_empty()
	_profile_names = Profile.list_profiles(_profile_active_id)
	if (
		_profile_delete_target.is_empty()
		or not _profile_names.has(_profile_delete_target)
	):
		_profile_delete_target = (
			_profile_active_id
			if _profile_names.has(_profile_active_id)
			else Profile.DEFAULT_PROFILE
		)
	if (
		_profile_rename_target.is_empty()
		or not _profile_names.has(_profile_rename_target)
	):
		_profile_rename_target = (
			_profile_active_id
			if _profile_names.has(_profile_active_id)
			else Profile.DEFAULT_PROFILE
		)


func _profile_hint_text() -> String:
	if _profile_locked:
		return _i18n.t("base.ui.menu.profile.locked", {
			"source": _profile_locked_source,
			"name": _profile_active_id,
		})
	return _i18n.t("base.ui.menu.hint.profile")


func _on_profile_focus() -> void:
	if _profile_button == null:
		return
	_ring_target = _profile_button
	if _hint_label != null and _i18n != null:
		_hint_label.text = _profile_hint_text()
		_refresh_accessibility()
	_update_focus_ring()


func _on_profile_pressed() -> void:
	if _smoke_mode:
		return
	_open_profile_picker()


func _profile_confirm_open() -> bool:
	return (
		not _profile_confirm_pending.is_empty()
		or not _profile_confirm_kind.is_empty()
	)


func _clear_profile_confirm() -> void:
	_profile_confirm_pending = ""
	_profile_confirm_kind = ""
	_profile_confirm_rename_from = ""
	_profile_confirm_rename_to = ""
	if _profile_confirm_overlay != null:
		_profile_confirm_overlay.visible = false


func _open_profile_picker() -> void:
	if _profile_overlay == null:
		return
	_clear_profile_confirm()
	_refresh_profile_state()
	_profile_delete_target = _profile_active_id
	_profile_rename_target = _profile_active_id
	if _profile_rename_name != null:
		_profile_rename_name.text = ""
	_set_profile_status("")
	_profile_overlay.visible = true
	_set_menu_focusable(false)
	_refresh_profile_overlay()
	_focus_profile_default()
	UiMotion.fade_in(_profile_overlay, SETTINGS_OPEN_SECONDS)
	_update_focus_ring()
	call_deferred("_update_focus_ring")


func _close_profile_picker() -> void:
	if _profile_overlay == null:
		return
	_clear_profile_confirm()
	_profile_overlay.visible = false
	UiMotion.cancel(null, _profile_overlay, 1.0)
	_set_menu_focusable(true)
	if _profile_button != null:
		_profile_button.grab_focus()
		_ring_target = _profile_button
		if _hint_label != null and _i18n != null:
			_hint_label.text = _profile_hint_text()
		_refresh_accessibility()
		_update_focus_ring()
		call_deferred("_update_focus_ring")


func _focus_profile_default() -> void:
	if _profile_overlay == null:
		return
	var target: Control = _profile_close if _profile_locked else _profile_cycle
	if target == null:
		return
	_ring_target = target
	target.grab_focus()
	_update_focus_ring()
	call_deferred("_update_focus_ring")


func _set_profile_status(key: String, args: Dictionary = {}) -> void:
	_profile_status_key = key
	_profile_status_args = args.duplicate()
	_render_profile_status()


func _render_profile_status() -> void:
	if _profile_status == null:
		return
	if _profile_status_key.is_empty():
		_profile_status.text = ""
	else:
		_profile_status.text = _i18n.t(_profile_status_key, _profile_status_args)


func _refresh_profile_locale() -> void:
	if _profile_button == null or _i18n == null:
		return
	var profile_label: String = str(_i18n.t(
		"base.ui.menu.profile", {"name": _profile_active_id}
	))
	Design.set_icon_button(
		_profile_button,
		"profile",
		profile_label,
		profile_label + "\n" + _profile_hint_text(),
		_profile_hint_text(),
		Design.ICON_SIZE_TILE
	)
	if _profile_title != null:
		_profile_title.text = _i18n.t("base.ui.menu.profile.title")
		_profile_body.text = _i18n.t("base.ui.menu.profile.body")
		_profile_name_label.text = _i18n.t("base.ui.menu.profile.name_label")
		_profile_name.placeholder_text = _i18n.t(
			"base.ui.menu.profile.name_hint"
		)
		_profile_rename_name_label.text = _i18n.t(
			"base.ui.menu.profile.rename_name_label"
		)
		_profile_rename_name.placeholder_text = _i18n.t(
			"base.ui.menu.profile.rename_name_hint"
		)
		_profile_cycle.text = _i18n.t("base.ui.menu.profile.cycle")
		_profile_create.text = _i18n.t("base.ui.menu.profile.create")
		_profile_close.text = _i18n.t("base.ui.menu.profile.close")
		_refresh_profile_overlay()
		_render_profile_status()


func _refresh_profile_overlay() -> void:
	if _profile_overlay == null:
		return
	_profile_active_label.text = _i18n.t(
		"base.ui.menu.profile.active", {"name": _profile_active_id}
	)
	_profile_locked_label.visible = _profile_locked
	_profile_locked_label.text = (
		_i18n.t("base.ui.menu.profile.locked", {
			"source": _profile_locked_source,
			"name": _profile_active_id,
		})
		if _profile_locked
		else ""
	)
	_profile_list_label.text = _i18n.t(
		"base.ui.menu.profile.list", {"names": ", ".join(_profile_names)}
	)
	if _profile_delete_label == null or _profile_rename_label == null:
		return
	var confirm_open := _profile_confirm_open()
	if _profile_confirm_overlay != null:
		_profile_confirm_overlay.visible = confirm_open
	if not _profile_names.has(_profile_delete_target):
		_profile_delete_target = (
			_profile_active_id
			if _profile_names.has(_profile_active_id)
			else Profile.DEFAULT_PROFILE
		)
	if not _profile_names.has(_profile_rename_target):
		_profile_rename_target = (
			_profile_active_id
			if _profile_names.has(_profile_active_id)
			else Profile.DEFAULT_PROFILE
		)
	_profile_rename_label.text = _i18n.t(
		"base.ui.menu.profile.rename_target", {"name": _profile_rename_target}
	)
	_profile_rename_cycle.text = _i18n.t(
		"base.ui.menu.profile.rename_target_button"
	)
	_profile_rename.text = _i18n.t("base.ui.menu.profile.rename")
	var rename_block_key := _profile_rename_block_key()
	if rename_block_key.is_empty():
		_profile_rename_note.text = _i18n.t(
			"base.ui.menu.profile.rename_note.ready"
		)
	else:
		_profile_rename_note.text = _i18n.t(rename_block_key, {
			"source": _profile_locked_source,
			"name": _profile_rename_target,
		})
	_profile_delete_label.text = _i18n.t(
		"base.ui.menu.profile.delete_target", {"name": _profile_delete_target}
	)
	_profile_delete_cycle.text = _i18n.t(
		"base.ui.menu.profile.delete_target_button"
	)
	_profile_delete.text = _i18n.t("base.ui.menu.profile.delete")
	var block_key := _profile_delete_block_key()
	if block_key.is_empty():
		_profile_delete_note.text = _i18n.t(
			"base.ui.menu.profile.delete_note.ready"
		)
	else:
		_profile_delete_note.text = _i18n.t(block_key, {
			"source": _profile_locked_source,
			"name": _profile_delete_target,
		})
	_refresh_profile_confirm()
	var editable := not _profile_locked
	var renameable := editable and rename_block_key.is_empty()
	var deletable := editable and block_key.is_empty()
	_profile_cycle.disabled = not editable
	_profile_cycle.focus_mode = (
		Control.FOCUS_ALL if editable and not confirm_open else Control.FOCUS_NONE
	)
	_profile_rename_cycle.disabled = not editable
	_profile_rename_cycle.focus_mode = (
		Control.FOCUS_ALL if editable and not confirm_open else Control.FOCUS_NONE
	)
	_profile_rename_name.editable = editable and not confirm_open
	_profile_rename_name.focus_mode = (
		Control.FOCUS_ALL if editable and not confirm_open else Control.FOCUS_NONE
	)
	_profile_rename.disabled = not renameable
	_profile_rename.focus_mode = (
		Control.FOCUS_ALL
		if renameable and not confirm_open
		else Control.FOCUS_NONE
	)
	_profile_delete_cycle.disabled = not editable
	_profile_delete_cycle.focus_mode = (
		Control.FOCUS_ALL if editable and not confirm_open else Control.FOCUS_NONE
	)
	_profile_delete.disabled = not deletable
	_profile_delete.focus_mode = (
		Control.FOCUS_ALL
		if deletable and not confirm_open
		else Control.FOCUS_NONE
	)
	_profile_name.editable = editable and not confirm_open
	_profile_name.focus_mode = (
		Control.FOCUS_ALL if editable and not confirm_open else Control.FOCUS_NONE
	)
	_profile_create.disabled = not editable
	_profile_create.focus_mode = (
		Control.FOCUS_ALL if editable and not confirm_open else Control.FOCUS_NONE
	)
	_profile_close.focus_mode = (
		Control.FOCUS_ALL if not confirm_open else Control.FOCUS_NONE
	)
	if editable:
		_profile_cycle.focus_neighbor_top = _profile_close.get_path()
		_profile_cycle.focus_neighbor_bottom = _profile_rename_cycle.get_path()
		_profile_rename_cycle.focus_neighbor_top = _profile_cycle.get_path()
		_profile_rename_cycle.focus_neighbor_bottom = _profile_rename_name.get_path()
		_profile_rename_name.focus_neighbor_top = _profile_rename_cycle.get_path()
		_profile_rename_name.focus_neighbor_bottom = (
			_profile_rename.get_path()
			if renameable
			else _profile_delete_cycle.get_path()
		)
		_profile_rename.focus_neighbor_top = _profile_rename_name.get_path()
		_profile_rename.focus_neighbor_bottom = _profile_delete_cycle.get_path()
		_profile_delete_cycle.focus_neighbor_top = (
			_profile_rename.get_path()
			if renameable
			else _profile_rename_name.get_path()
		)
		_profile_delete_cycle.focus_neighbor_bottom = (
			_profile_delete.get_path() if deletable else _profile_name.get_path()
		)
		_profile_delete.focus_neighbor_top = _profile_delete_cycle.get_path()
		_profile_delete.focus_neighbor_bottom = _profile_name.get_path()
		_profile_name.focus_neighbor_top = (
			_profile_delete.get_path()
			if deletable
			else _profile_delete_cycle.get_path()
		)
		_profile_name.focus_neighbor_bottom = _profile_create.get_path()
		_profile_create.focus_neighbor_top = _profile_name.get_path()
		_profile_create.focus_neighbor_bottom = _profile_close.get_path()
		_profile_close.focus_neighbor_top = _profile_create.get_path()
		_profile_close.focus_neighbor_bottom = _profile_cycle.get_path()
	else:
		_profile_close.focus_neighbor_top = _profile_close.get_path()
		_profile_close.focus_neighbor_bottom = _profile_close.get_path()
	_profile_close.focus_neighbor_left = _profile_close.get_path()
	_profile_close.focus_neighbor_right = _profile_close.get_path()
	if confirm_open:
		_wire_profile_confirm_focus()


func _profile_delete_block_key() -> String:
	if _profile_locked:
		return "base.ui.menu.profile.delete_note.locked"
	if _profile_delete_target == Profile.DEFAULT_PROFILE:
		return "base.ui.menu.profile.delete_note.default"
	if _profile_delete_target == _profile_active_id:
		return "base.ui.menu.profile.delete_note.active"
	if not _profile_names.has(_profile_delete_target):
		return "base.ui.menu.profile.delete_note.active"
	return ""


func _profile_rename_block_key() -> String:
	if _profile_locked:
		return "base.ui.menu.profile.rename_note.locked"
	if _profile_rename_target == Profile.DEFAULT_PROFILE:
		return "base.ui.menu.profile.rename_note.default"
	if _profile_rename_target == _profile_active_id:
		return "base.ui.menu.profile.rename_note.active"
	if not _profile_names.has(_profile_rename_target):
		return "base.ui.menu.profile.rename_note.missing"
	return ""


func _refresh_profile_confirm() -> void:
	if _profile_confirm_title == null:
		return
	var open := _profile_confirm_open()
	if _profile_confirm_kind == "rename":
		var from_id := _profile_confirm_rename_from
		var to_id := _profile_confirm_rename_to
		_profile_confirm_title.text = _i18n.t(
			"base.ui.menu.profile.rename_confirm_title"
		)
		_profile_confirm_body.text = _i18n.t(
			"base.ui.menu.profile.rename_confirm_body",
			{"from": from_id, "to": to_id}
		)
		_profile_confirm_delete.text = _i18n.t(
			"base.ui.menu.profile.rename"
		)
		_profile_confirm_cancel.text = _i18n.t(
			"base.ui.menu.profile.rename_confirm_cancel"
		)
	else:
		var target := (
			_profile_confirm_pending
			if not _profile_confirm_pending.is_empty()
			else _profile_delete_target
		)
		_profile_confirm_title.text = _i18n.t(
			"base.ui.menu.profile.delete_confirm_title"
		)
		_profile_confirm_body.text = _i18n.t(
			"base.ui.menu.profile.delete_confirm_body", {"name": target}
		)
		_profile_confirm_delete.text = _i18n.t("base.ui.menu.profile.delete")
		_profile_confirm_cancel.text = _i18n.t(
			"base.ui.menu.profile.delete_confirm_cancel"
		)
	_profile_confirm_delete.disabled = not open
	_profile_confirm_delete.focus_mode = (
		Control.FOCUS_ALL if open else Control.FOCUS_NONE
	)
	_profile_confirm_cancel.disabled = not open
	_profile_confirm_cancel.focus_mode = (
		Control.FOCUS_ALL if open else Control.FOCUS_NONE
	)


func _wire_profile_confirm_focus() -> void:
	if _profile_confirm_delete == null or _profile_confirm_cancel == null:
		return
	var delete_path := _profile_confirm_delete.get_path()
	var cancel_path := _profile_confirm_cancel.get_path()
	_profile_confirm_delete.focus_neighbor_top = cancel_path
	_profile_confirm_delete.focus_neighbor_bottom = cancel_path
	_profile_confirm_delete.focus_neighbor_left = cancel_path
	_profile_confirm_delete.focus_neighbor_right = cancel_path
	_profile_confirm_delete.focus_next = cancel_path
	_profile_confirm_delete.focus_previous = cancel_path
	_profile_confirm_cancel.focus_neighbor_top = delete_path
	_profile_confirm_cancel.focus_neighbor_bottom = delete_path
	_profile_confirm_cancel.focus_neighbor_left = delete_path
	_profile_confirm_cancel.focus_neighbor_right = delete_path
	_profile_confirm_cancel.focus_next = delete_path
	_profile_confirm_cancel.focus_previous = delete_path


func _cycle_profile_delete_target() -> bool:
	if _profile_locked:
		_set_profile_status(
			"base.ui.menu.profile.error.locked",
			{"source": _profile_locked_source}
		)
		_refresh_accessibility()
		return false
	if _profile_confirm_open():
		return false
	_refresh_profile_state()
	if _profile_names.is_empty():
		return false
	var index := _profile_names.find(_profile_delete_target)
	if index < 0:
		index = 0
	_profile_delete_target = _profile_names[
		(index + 1 + _profile_names.size()) % _profile_names.size()
	]
	_set_profile_status("")
	_refresh_profile_overlay()
	_refresh_accessibility()
	_update_focus_ring()
	return true


func _begin_profile_delete() -> bool:
	if (
		_profile_overlay == null
		or _profile_confirm_overlay == null
		or _profile_confirm_open()
	):
		return false
	if _profile_locked:
		_set_profile_status(
			"base.ui.menu.profile.error.locked",
			{"source": _profile_locked_source}
		)
		_refresh_accessibility()
		return false
	var target := Profile.normalize_new(_profile_delete_target)
	if target.is_empty() or not _profile_names.has(target):
		_set_profile_status("base.ui.menu.profile.error.delete.invalid")
		_refresh_accessibility()
		return false
	if target == Profile.DEFAULT_PROFILE:
		_set_profile_status("base.ui.menu.profile.error.delete.default")
		_refresh_accessibility()
		return false
	if target == _profile_active_id:
		_set_profile_status("base.ui.menu.profile.error.delete.active")
		_refresh_accessibility()
		return false
	_clear_profile_confirm()
	_profile_confirm_pending = target
	_profile_confirm_kind = "delete"
	_profile_confirm_overlay.visible = true
	_refresh_profile_overlay()
	_set_profile_status("")
	_refresh_accessibility()
	if _profile_confirm_cancel != null:
		_ring_target = _profile_confirm_cancel
		_profile_confirm_cancel.grab_focus()
	_update_focus_ring()
	return true


func _cancel_profile_delete_confirm() -> void:
	_cancel_profile_confirm()


func _cancel_profile_confirm() -> void:
	if not _profile_confirm_open():
		return
	var was_rename := _profile_confirm_kind == "rename"
	_clear_profile_confirm()
	_refresh_profile_overlay()
	_refresh_accessibility()
	if was_rename:
		_focus_profile_rename_control()
	else:
		_focus_profile_delete_control()
	_update_focus_ring()


func _confirm_profile_modal() -> bool:
	if _profile_confirm_kind == "rename":
		return _confirm_profile_rename()
	if _profile_confirm_kind == "delete" or not _profile_confirm_pending.is_empty():
		return _confirm_profile_delete()
	return false


func _confirm_profile_delete() -> bool:
	if _profile_confirm_pending.is_empty():
		return false
	var target := _profile_confirm_pending
	var result := Profile.delete_profile(target)
	_clear_profile_confirm()
	var status := str(result.get("status", "error"))
	var error := str(result.get("error", ""))
	if status == "removed" or status == "missing":
		_refresh_profile_state()
		_profile_delete_target = Profile.DEFAULT_PROFILE
		_refresh_profile_locale()
		_set_profile_status(
			"base.ui.menu.profile.deleted", {"name": target}
		)
		_refresh_accessibility()
		_focus_profile_delete_control()
		_update_focus_ring()
		return true
	_refresh_profile_locale()
	if error == "active_profile":
		_set_profile_status("base.ui.menu.profile.error.delete.active")
	elif error == "default_profile":
		_set_profile_status("base.ui.menu.profile.error.delete.default")
	elif error == "invalid_id":
		_set_profile_status("base.ui.menu.profile.error.delete.invalid")
	else:
		_set_profile_status("base.ui.menu.profile.error.delete.failed")
	_refresh_accessibility()
	_focus_profile_delete_control()
	_update_focus_ring()
	return false


func _profile_rename_error_key(error: String) -> String:
	match error:
		"locked":
			return "base.ui.menu.profile.error.locked"
		"invalid_id":
			return "base.ui.menu.profile.error.rename.invalid"
		"default_profile":
			return "base.ui.menu.profile.error.rename.default"
		"active_profile":
			return "base.ui.menu.profile.error.rename.active"
		"existing_target":
			return "base.ui.menu.profile.error.rename.existing"
		"missing_source":
			return "base.ui.menu.profile.error.rename.missing"
		"not_directory":
			return "base.ui.menu.profile.error.rename.not_directory"
		"unsafe_symlink":
			return "base.ui.menu.profile.error.rename.unsafe"
		_:
			return "base.ui.menu.profile.error.rename.failed"


func _set_profile_rename_error(error: String) -> void:
	var key := _profile_rename_error_key(error)
	if error == "locked":
		var source := _profile_locked_source
		if source.is_empty():
			source = Profile.override_source(
				OS.get_cmdline_user_args(), OS.get_environment("TOWNSMITH_PROFILE")
			)
		_set_profile_status(key, {"source": source})
	else:
		_set_profile_status(key)


func _focus_profile_rename_control(prefer_name := false) -> void:
	if _profile_overlay == null:
		return
	var target: Control = null
	if (
		prefer_name
		and _profile_rename_name != null
		and _profile_rename_name.focus_mode == Control.FOCUS_ALL
	):
		target = _profile_rename_name
	elif _profile_rename != null and not _profile_rename.disabled:
		target = _profile_rename
	elif (
		_profile_rename_cycle != null
		and _profile_rename_cycle.focus_mode == Control.FOCUS_ALL
	):
		target = _profile_rename_cycle
	elif _profile_close != null and _profile_close.focus_mode == Control.FOCUS_ALL:
		target = _profile_close
	if target != null:
		_ring_target = target
		target.grab_focus()
	_update_focus_ring()


func _cycle_profile_rename_target() -> bool:
	if _profile_locked:
		_set_profile_status(
			"base.ui.menu.profile.error.locked",
			{"source": _profile_locked_source}
		)
		_refresh_accessibility()
		return false
	if _profile_confirm_open():
		return false
	_refresh_profile_state()
	if _profile_names.is_empty():
		return false
	var index := _profile_names.find(_profile_rename_target)
	if index < 0:
		index = 0
	_profile_rename_target = _profile_names[
		(index + 1 + _profile_names.size()) % _profile_names.size()
	]
	_set_profile_status("")
	_refresh_profile_overlay()
	_refresh_accessibility()
	_update_focus_ring()
	return true


func _on_profile_rename_name_submitted(_text: String) -> void:
	_begin_profile_rename()


func _begin_profile_rename() -> bool:
	if (
		_profile_overlay == null
		or _profile_confirm_overlay == null
		or _profile_confirm_open()
	):
		return false
	var raw_new := _profile_rename_name.text if _profile_rename_name != null else ""
	var result := Profile.validate_rename(
		_profile_rename_target, raw_new, {"locked": _profile_locked}
	)
	if not bool(result.get("ok", false)):
		var error := str(result.get("error", "invalid_id"))
		_set_profile_rename_error(error)
		_refresh_accessibility()
		var prefer_name := error == "invalid_id"
		if prefer_name:
			_refresh_profile_overlay()
		_focus_profile_rename_control(prefer_name)
		return false
	var from_id := str(result.get("from", ""))
	var to_id := str(result.get("to", ""))
	_clear_profile_confirm()
	_profile_confirm_kind = "rename"
	_profile_confirm_rename_from = from_id
	_profile_confirm_rename_to = to_id
	_profile_confirm_overlay.visible = true
	_refresh_profile_overlay()
	_set_profile_status("")
	_refresh_accessibility()
	if _profile_confirm_cancel != null:
		_ring_target = _profile_confirm_cancel
		_profile_confirm_cancel.grab_focus()
	_update_focus_ring()
	return true


func _confirm_profile_rename() -> bool:
	if (
		_profile_confirm_kind != "rename"
		or _profile_confirm_rename_from.is_empty()
		or _profile_confirm_rename_to.is_empty()
	):
		return false
	var from_id := _profile_confirm_rename_from
	var to_id := _profile_confirm_rename_to
	var delete_target_before := _profile_delete_target
	var result := Profile.rename_profile(
		from_id, to_id, {"locked": _profile_locked}
	)
	_clear_profile_confirm()
	if bool(result.get("ok", false)) and str(result.get("status", "")) == "renamed":
		_profile_rename_target = to_id
		_profile_delete_target = (
			to_id if delete_target_before == from_id else delete_target_before
		)
		_refresh_profile_state()
		if delete_target_before == from_id and _profile_names.has(to_id):
			_profile_delete_target = to_id
		if _profile_names.has(to_id):
			_profile_rename_target = to_id
		if _profile_rename_name != null:
			_profile_rename_name.text = ""
		_refresh_profile_locale()
		_set_profile_status(
			"base.ui.menu.profile.renamed",
			{"from": from_id, "to": to_id}
		)
		_refresh_accessibility()
		_focus_profile_rename_control()
		_update_focus_ring()
		return true
	_refresh_profile_locale()
	var error := str(result.get("error", "rename_failed"))
	_set_profile_rename_error(error)
	_refresh_accessibility()
	_focus_profile_rename_control(error == "invalid_id")
	_update_focus_ring()
	return false


func _focus_profile_delete_control() -> void:
	if _profile_overlay == null:
		return
	var target: Control = null
	if _profile_delete != null and not _profile_delete.disabled:
		target = _profile_delete
	elif (
		_profile_delete_cycle != null
		and _profile_delete_cycle.focus_mode == Control.FOCUS_ALL
	):
		target = _profile_delete_cycle
	elif _profile_close != null and _profile_close.focus_mode == Control.FOCUS_ALL:
		target = _profile_close
	if target != null:
		_ring_target = target
		target.grab_focus()


func _cycle_profile() -> bool:
	if _profile_locked:
		_set_profile_status(
			"base.ui.menu.profile.error.locked",
			{"source": _profile_locked_source}
		)
		_refresh_accessibility()
		return false
	_refresh_profile_state()
	if _profile_names.is_empty():
		return false
	var index := _profile_names.find(_profile_active_id)
	var next_id := _profile_names[(index + 1 + _profile_names.size()) % _profile_names.size()]
	return _apply_profile_selection(next_id, "base.ui.menu.profile.selected")


func _on_profile_name_submitted(_text: String) -> void:
	_on_profile_create()


func _on_profile_create() -> bool:
	if _profile_locked:
		_set_profile_status(
			"base.ui.menu.profile.error.locked",
			{"source": _profile_locked_source}
		)
		_refresh_accessibility()
		return false
	var raw := _profile_name.text if _profile_name != null else ""
	var profile_id := Profile.normalize_new(raw)
	if profile_id.is_empty():
		_set_profile_status("base.ui.menu.profile.error.invalid")
		_refresh_accessibility()
		if _profile_name != null and _profile_name.focus_mode == Control.FOCUS_ALL:
			_profile_name.grab_focus()
		return false
	var existed := Profile.list_profiles(_profile_active_id).has(profile_id)
	var status_key := (
		"base.ui.menu.profile.selected"
		if existed
		else "base.ui.menu.profile.created"
	)
	var selected := _apply_profile_selection(profile_id, status_key)
	if selected and _profile_name != null:
		_profile_name.text = ""
	return selected


func _apply_profile_selection(profile_id: String, status_key: String) -> bool:
	if _profile_locked:
		_set_profile_status(
			"base.ui.menu.profile.error.locked",
			{"source": _profile_locked_source}
		)
		_refresh_accessibility()
		return false
	var target := Profile.sanitize(profile_id)
	var error := Profile.save_preference(target)
	if error != OK:
		_set_profile_status("base.ui.menu.profile.error.save")
		_refresh_accessibility()
		return false
	_profile_active_id = target
	_profile_locked_source = ""
	_profile_locked = false
	_profile_names = Profile.list_profiles(_profile_active_id)
	_settings_path = MenuSettings.active_settings_path()
	_settings_export_path = SettingsProfiles.export_path_for(target)
	_load_settings()
	_apply_locale(_language)
	_apply_menu_colors()
	if _profile_overlay != null and _profile_overlay.visible:
		_set_menu_focusable(false)
		_refresh_profile_overlay()
	_focus_profile_default()
	_set_profile_status(status_key, {"name": target})
	_refresh_accessibility()
	_update_focus_ring()
	return true


func _build_settings_overlay() -> void:
	_settings_overlay = Control.new()
	_settings_overlay.name = "SettingsOverlay"
	_settings_overlay.visible = false
	_settings_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_settings_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_settings_overlay)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_overlay.add_child(dim)

	var center := MarginContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.add_theme_constant_override("margin_left", Design.SPACE_XL)
	center.add_theme_constant_override("margin_top", Design.SPACE_XL)
	center.add_theme_constant_override("margin_right", Design.SPACE_XL)
	center.add_theme_constant_override("margin_bottom", Design.SPACE_XL)
	_settings_overlay.add_child(center)

	# A tall Settings column (seven+ rows, 150% UI scale) must scroll rather
	# than run past the viewport on small logical screens.
	var scroll := ScrollContainer.new()
	scroll.name = "SettingsScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.add_child(scroll)

	var panel := PanelContainer.new()
	panel.name = "SettingsPanel"
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	Design.set_style_role(panel, "panel", _panel_style.bind(Design.RADIUS_MODAL))
	scroll.add_child(panel)
	_settings_panel = panel

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", Design.SPACE_XL)
	margin.add_theme_constant_override("margin_top", Design.SPACE_XL)
	margin.add_theme_constant_override("margin_right", Design.SPACE_XL)
	margin.add_theme_constant_override("margin_bottom", Design.SPACE_L)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", Design.SPACE_M)
	margin.add_child(column)

	_settings_title = Label.new()
	_settings_title.name = "SettingsTitle"
	_settings_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	Design.set_color_role(_settings_title, "font_color", "text")
	column.add_child(_settings_title)

	_settings_body = Label.new()
	_settings_body.name = "SettingsBody"
	_settings_body.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_settings_body.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_settings_body, "font_color", "text_muted")
	_settings_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_settings_body)

	# Live settings search (docs/102). It filters the rows below without
	# changing any staged value; empty query restores the exact layout.
	var search_row := VBoxContainer.new()
	search_row.name = "SettingsSearchRow"
	search_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	search_row.add_theme_constant_override("separation", 6)
	column.add_child(search_row)
	_settings_search_label = Label.new()
	_settings_search_label.name = "SettingsSearchLabel"
	_settings_search_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_settings_search_label, "font_color", "text_muted")
	_settings_search_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	search_row.add_child(_settings_search_label)
	var search_bar := HBoxContainer.new()
	search_bar.name = "SettingsSearchBar"
	search_bar.add_theme_constant_override("separation", 8)
	search_row.add_child(search_bar)
	_settings_search = LineEdit.new()
	_settings_search.name = "SettingsSearch"
	_settings_search.custom_minimum_size = Vector2(0, 34)
	_settings_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_search.focus_mode = Control.FOCUS_ALL
	_settings_search.max_length = SETTINGS_SEARCH_MAX_LENGTH
	_settings_search.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_settings_search, "font_color", "text")
	Design.set_color_role(_settings_search, "font_placeholder_color", "text_muted")
	Design.set_style_role(_settings_search, "normal", func(): return Design.input())
	Design.set_style_role(_settings_search, "focus", func(): return Design.input_focus())
	_settings_search.text_changed.connect(_on_settings_search_changed)
	_settings_search.focus_entered.connect(
		_on_overlay_focus.bind(_settings_search)
	)
	search_bar.add_child(_settings_search)
	_settings_search_clear = _settings_button("SettingsSearchClear")
	_settings_search_clear.custom_minimum_size = Vector2(96, 34)
	_settings_search_clear.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_settings_search_clear.pressed.connect(_on_settings_search_clear_pressed)
	search_bar.add_child(_settings_search_clear)

	_settings_search_status = Label.new()
	_settings_search_status.name = "SettingsSearchStatus"
	_settings_search_status.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_settings_search_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_menu_accent(_settings_search_status)
	_settings_search_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_settings_search_status.visible = false
	column.add_child(_settings_search_status)

	_settings_search_no_match = Label.new()
	_settings_search_no_match.name = "SettingsSearchNoMatch"
	_settings_search_no_match.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_settings_search_no_match.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_settings_search_no_match, "font_color", "text_muted")
	_settings_search_no_match.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_settings_search_no_match.visible = false
	column.add_child(_settings_search_no_match)

	_settings_search_live = Label.new()
	_settings_search_live.name = "SettingsSearchLive"
	_settings_search_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_settings_search_live.custom_minimum_size = Vector2(1.0, 1.0)
	_settings_search_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_settings_search_live.focus_mode = Control.FOCUS_NONE
	_settings_search_live.accessibility_live = A11Y_LIVE_POLITE
	_settings_overlay.add_child(_settings_search_live)

	_settings_export_live = Label.new()
	_settings_export_live.name = "SettingsExportLive"
	_settings_export_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_settings_export_live.custom_minimum_size = Vector2(1.0, 1.0)
	_settings_export_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_settings_export_live.focus_mode = Control.FOCUS_NONE
	_settings_export_live.accessibility_live = A11Y_LIVE_POLITE
	_settings_overlay.add_child(_settings_export_live)

	var language_row := HBoxContainer.new()
	language_row.name = "LanguageRow"
	language_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(language_row)
	_settings_language_label = Label.new()
	_settings_language_label.name = "LanguageLabel"
	_settings_language_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_language_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_language_label, "font_color", "text")
	language_row.add_child(_settings_language_label)
	_settings_language = OptionButton.new()
	_settings_language.name = "Language"
	_settings_language.focus_mode = Control.FOCUS_ALL
	_settings_language.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_settings_language.item_selected.connect(_on_language_selected)
	_settings_language.focus_entered.connect(_on_overlay_focus.bind(_settings_language))
	language_row.add_child(_settings_language)

	# Language-pack details Copy / Export TSV: read-only deterministic export
	# of every modeled pack row, independent of the selected language.
	var language_export_row := HBoxContainer.new()
	language_export_row.name = "LanguageExportActionsRow"
	language_export_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	language_export_row.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(language_export_row)
	# Read-only exports read as ghost actions (same hierarchy as the save-slot
	# Copy/Export pair); the overlay's external ring stays the focus indicator.
	_language_copy_button = Button.new()
	_language_copy_button.name = "LanguageCopyTSV"
	_language_copy_button.custom_minimum_size = Vector2(
		SETTINGS_WIDTH * 0.5 - 4.0, 36
	)
	_language_copy_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_language_copy_button.focus_mode = Control.FOCUS_ALL
	_language_copy_button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_language_copy_button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_apply_button_kind(_language_copy_button, Design.BUTTON_GHOST)
	_language_copy_button.text = _i18n.t(
		"base.ui.language_packs.export.copy"
	)
	_language_copy_button.pressed.connect(_on_language_copy_pressed)
	_language_copy_button.focus_entered.connect(
		_on_overlay_focus.bind(_language_copy_button)
	)
	language_export_row.add_child(_language_copy_button)
	_language_export_button = Button.new()
	_language_export_button.name = "LanguageExportTSV"
	_language_export_button.custom_minimum_size = Vector2(
		SETTINGS_WIDTH * 0.5 - 4.0, 36
	)
	_language_export_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_language_export_button.focus_mode = Control.FOCUS_ALL
	_language_export_button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_language_export_button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_apply_button_kind(_language_export_button, Design.BUTTON_GHOST)
	_language_export_button.text = _i18n.t(
		"base.ui.language_packs.export.export"
	)
	_language_export_button.pressed.connect(_on_language_export_pressed)
	_language_export_button.focus_entered.connect(
		_on_overlay_focus.bind(_language_export_button)
	)
	language_export_row.add_child(_language_export_button)

	_language_export_live = Label.new()
	_language_export_live.name = "LanguageExportLive"
	_language_export_live.modulate = Color(Design.text(), 0.0)
	_language_export_live.custom_minimum_size = Vector2(1.0, 1.0)
	_language_export_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_language_export_live.focus_mode = Control.FOCUS_NONE
	_language_export_live.accessibility_live = A11Y_LIVE_POLITE
	_settings_overlay.add_child(_language_export_live)

	var volume_row := HBoxContainer.new()
	volume_row.name = "VolumeRow"
	volume_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(volume_row)

	_settings_volume_label = Label.new()
	_settings_volume_label.name = "VolumeLabel"
	_settings_volume_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_volume_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_volume_label, "font_color", "text")
	volume_row.add_child(_settings_volume_label)

	_settings_volume_value = Label.new()
	_settings_volume_value.name = "VolumeValue"
	_settings_volume_value.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_theme_menu_accent(_settings_volume_value)
	_settings_volume_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	volume_row.add_child(_settings_volume_value)

	_settings_slider = HSlider.new()
	_settings_slider.name = "VolumeSlider"
	_settings_slider.custom_minimum_size = Vector2(SETTINGS_WIDTH, 26)
	_settings_slider.min_value = MenuSettings.MIN_VOLUME
	_settings_slider.max_value = MenuSettings.MAX_VOLUME
	_settings_slider.step = 1
	_settings_slider.value = _volume
	_settings_slider.focus_mode = Control.FOCUS_ALL
	_settings_slider.focus_entered.connect(_on_overlay_focus.bind(_settings_slider))
	_settings_slider.value_changed.connect(_on_volume_changed)
	column.add_child(_settings_slider)

	_settings_mute = CheckButton.new()
	_settings_mute.name = "Mute"
	_settings_mute.button_pressed = _muted
	_settings_mute.focus_mode = Control.FOCUS_ALL
	_settings_mute.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_mute, "font_color", "text")
	Design.set_color_role(_settings_mute, "font_hover_color", "text")
	Design.set_color_role(_settings_mute, "font_focus_color", "text")
	_settings_mute.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_settings_mute.focus_entered.connect(_on_overlay_focus.bind(_settings_mute))
	_settings_mute.toggled.connect(_on_muted_toggled)
	column.add_child(_settings_mute)

	var sound_cues_row := HBoxContainer.new()
	sound_cues_row.name = "SoundCuesRow"
	sound_cues_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(sound_cues_row)
	_settings_sound_cues_label = Label.new()
	_settings_sound_cues_label.name = "SoundCuesLabel"
	_settings_sound_cues_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_sound_cues_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_sound_cues_label, "font_color", "text")
	sound_cues_row.add_child(_settings_sound_cues_label)
	_settings_sound_cues = OptionButton.new()
	_settings_sound_cues.name = "SoundCuesOption"
	_settings_sound_cues.focus_mode = Control.FOCUS_ALL
	_settings_sound_cues.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for enabled in [true, false]:
		_settings_sound_cues.add_item(_i18n.t(
			"base.ui.menu.settings.sound_cues.on"
			if enabled else "base.ui.menu.settings.sound_cues.off"
		))
	_settings_sound_cues.item_selected.connect(_on_sound_cues_selected)
	_settings_sound_cues.focus_entered.connect(
		_on_overlay_focus.bind(_settings_sound_cues)
	)
	sound_cues_row.add_child(_settings_sound_cues)

	var sound_cue_volume_row := HBoxContainer.new()
	sound_cue_volume_row.name = "SoundCueVolumeRow"
	sound_cue_volume_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(sound_cue_volume_row)
	_settings_sound_cue_volume_label = Label.new()
	_settings_sound_cue_volume_label.name = "SoundCueVolumeLabel"
	_settings_sound_cue_volume_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_sound_cue_volume_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_sound_cue_volume_label, "font_color", "text")
	sound_cue_volume_row.add_child(_settings_sound_cue_volume_label)
	_settings_sound_cue_volume_value = Label.new()
	_settings_sound_cue_volume_value.name = "SoundCueVolumeValue"
	_settings_sound_cue_volume_value.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_theme_menu_accent(_settings_sound_cue_volume_value)
	_settings_sound_cue_volume_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	sound_cue_volume_row.add_child(_settings_sound_cue_volume_value)
	_settings_sound_cue_volume = HSlider.new()
	_settings_sound_cue_volume.name = "SoundCueVolumeSlider"
	_settings_sound_cue_volume.custom_minimum_size = Vector2(SETTINGS_WIDTH, 26)
	_settings_sound_cue_volume.min_value = MenuSettings.MIN_VOLUME
	_settings_sound_cue_volume.max_value = MenuSettings.MAX_VOLUME
	_settings_sound_cue_volume.step = 1
	_settings_sound_cue_volume.value = _sound_cue_volume
	_settings_sound_cue_volume.focus_mode = Control.FOCUS_ALL
	_settings_sound_cue_volume.focus_entered.connect(
		_on_overlay_focus.bind(_settings_sound_cue_volume)
	)
	_settings_sound_cue_volume.value_changed.connect(_on_sound_cue_volume_changed)
	column.add_child(_settings_sound_cue_volume)

	var window_row := HBoxContainer.new()
	window_row.name = "WindowRow"
	window_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(window_row)
	_settings_window_label = Label.new()
	_settings_window_label.name = "WindowLabel"
	_settings_window_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_window_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_window_label, "font_color", "text")
	window_row.add_child(_settings_window_label)
	_settings_window = OptionButton.new()
	_settings_window.name = "WindowMode"
	_settings_window.focus_mode = Control.FOCUS_ALL
	_settings_window.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for mode in MenuSettings.WINDOW_MODES:
		_settings_window.add_item(_i18n.t("base.ui.menu.settings.window." + str(mode)))
	_settings_window.item_selected.connect(_on_window_mode_selected)
	_settings_window.focus_entered.connect(_on_overlay_focus.bind(_settings_window))
	window_row.add_child(_settings_window)

	var vsync_row := HBoxContainer.new()
	vsync_row.name = "VsyncRow"
	vsync_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(vsync_row)
	_settings_vsync_label = Label.new()
	_settings_vsync_label.name = "VsyncLabel"
	_settings_vsync_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_vsync_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_vsync_label, "font_color", "text")
	vsync_row.add_child(_settings_vsync_label)
	_settings_vsync = OptionButton.new()
	_settings_vsync.name = "Vsync"
	_settings_vsync.focus_mode = Control.FOCUS_ALL
	_settings_vsync.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	# Display order is On then Off: index 0 is the default.
	_settings_vsync.add_item(_i18n.t("base.ui.menu.settings.vsync.on"))
	_settings_vsync.add_item(_i18n.t("base.ui.menu.settings.vsync.off"))
	_settings_vsync.item_selected.connect(_on_vsync_selected)
	_settings_vsync.focus_entered.connect(_on_overlay_focus.bind(_settings_vsync))
	vsync_row.add_child(_settings_vsync)

	var fps_row := HBoxContainer.new()
	fps_row.name = "FpsRow"
	fps_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(fps_row)
	_settings_fps_label = Label.new()
	_settings_fps_label.name = "FpsLabel"
	_settings_fps_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_fps_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_fps_label, "font_color", "text")
	fps_row.add_child(_settings_fps_label)
	_settings_fps = OptionButton.new()
	_settings_fps.name = "FpsCap"
	_settings_fps.focus_mode = Control.FOCUS_ALL
	_settings_fps.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for cap in MenuSettings.FPS_CAPS:
		_settings_fps.add_item(_i18n.t("base.ui.menu.settings.fps_cap." + str(cap)))
	_settings_fps.item_selected.connect(_on_fps_selected)
	_settings_fps.focus_entered.connect(_on_overlay_focus.bind(_settings_fps))
	fps_row.add_child(_settings_fps)

	var ui_scale_row := HBoxContainer.new()
	ui_scale_row.name = "UiScaleRow"
	ui_scale_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(ui_scale_row)
	_settings_ui_scale_label = Label.new()
	_settings_ui_scale_label.name = "UiScaleLabel"
	_settings_ui_scale_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_ui_scale_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_ui_scale_label, "font_color", "text")
	ui_scale_row.add_child(_settings_ui_scale_label)
	_settings_ui_scale = OptionButton.new()
	_settings_ui_scale.name = "UiScale"
	_settings_ui_scale.focus_mode = Control.FOCUS_ALL
	_settings_ui_scale.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for percent in MenuSettings.UI_SCALE_PERCENTS:
		_settings_ui_scale.add_item(_i18n.t("base.ui.menu.settings.ui_scale." + str(percent)))
	_settings_ui_scale.item_selected.connect(_on_ui_scale_selected)
	_settings_ui_scale.focus_entered.connect(_on_overlay_focus.bind(_settings_ui_scale))
	ui_scale_row.add_child(_settings_ui_scale)

	var sensitivity_row := HBoxContainer.new()
	sensitivity_row.name = "SensitivityRow"
	sensitivity_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(sensitivity_row)
	_settings_sensitivity_label = Label.new()
	_settings_sensitivity_label.name = "SensitivityLabel"
	_settings_sensitivity_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_sensitivity_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_sensitivity_label, "font_color", "text")
	sensitivity_row.add_child(_settings_sensitivity_label)
	_settings_sensitivity = HSlider.new()
	_settings_sensitivity.name = "Sensitivity"
	_settings_sensitivity.min_value = MenuSettings.SENSITIVITY_MIN
	_settings_sensitivity.max_value = MenuSettings.SENSITIVITY_MAX
	_settings_sensitivity.step = MenuSettings.SENSITIVITY_STEP
	_settings_sensitivity.custom_minimum_size = Vector2(180, 28)
	_settings_sensitivity.focus_mode = Control.FOCUS_ALL
	_settings_sensitivity.value_changed.connect(_on_sensitivity_changed)
	_settings_sensitivity.focus_entered.connect(_on_overlay_focus.bind(_settings_sensitivity))
	sensitivity_row.add_child(_settings_sensitivity)
	_settings_sensitivity_value = Label.new()
	_settings_sensitivity_value.name = "SensitivityValue"
	_settings_sensitivity_value.custom_minimum_size = Vector2(56, 0)
	_settings_sensitivity_value.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_menu_accent(_settings_sensitivity_value)
	sensitivity_row.add_child(_settings_sensitivity_value)

	var invert_row := HBoxContainer.new()
	invert_row.name = "InvertYRow"
	invert_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(invert_row)
	_settings_invert_label = Label.new()
	_settings_invert_label.name = "InvertYLabel"
	_settings_invert_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_invert_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_invert_label, "font_color", "text")
	invert_row.add_child(_settings_invert_label)
	_settings_invert = OptionButton.new()
	_settings_invert.name = "InvertY"
	_settings_invert.focus_mode = Control.FOCUS_ALL
	_settings_invert.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for enabled in [true, false]:
		_settings_invert.add_item(_i18n.t(
			"base.ui.menu.settings.invert_y.on" if enabled else "base.ui.menu.settings.invert_y.off"
		))
	_settings_invert.item_selected.connect(_on_invert_y_selected)
	_settings_invert.focus_entered.connect(_on_overlay_focus.bind(_settings_invert))
	invert_row.add_child(_settings_invert)

	var edge_scroll_row := HBoxContainer.new()
	edge_scroll_row.name = "CameraEdgeScrollRow"
	edge_scroll_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(edge_scroll_row)
	_settings_edge_scroll_label = Label.new()
	_settings_edge_scroll_label.name = "CameraEdgeScrollLabel"
	_settings_edge_scroll_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_edge_scroll_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_edge_scroll_label, "font_color", "text")
	edge_scroll_row.add_child(_settings_edge_scroll_label)
	_settings_edge_scroll = OptionButton.new()
	_settings_edge_scroll.name = "CameraEdgeScroll"
	_settings_edge_scroll.focus_mode = Control.FOCUS_ALL
	_settings_edge_scroll.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for enabled in [true, false]:
		_settings_edge_scroll.add_item(_i18n.t(
			"base.ui.menu.settings.camera_edge_scroll.on"
			if enabled
			else "base.ui.menu.settings.camera_edge_scroll.off"
		))
	_settings_edge_scroll.item_selected.connect(_on_camera_edge_scroll_selected)
	_settings_edge_scroll.focus_entered.connect(
		_on_overlay_focus.bind(_settings_edge_scroll)
	)
	edge_scroll_row.add_child(_settings_edge_scroll)

	var zoom_cursor_row := HBoxContainer.new()
	zoom_cursor_row.name = "CameraZoomCursorRow"
	zoom_cursor_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(zoom_cursor_row)
	_settings_zoom_cursor_label = Label.new()
	_settings_zoom_cursor_label.name = "CameraZoomCursorLabel"
	_settings_zoom_cursor_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_zoom_cursor_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_zoom_cursor_label, "font_color", "text")
	zoom_cursor_row.add_child(_settings_zoom_cursor_label)
	_settings_zoom_cursor = OptionButton.new()
	_settings_zoom_cursor.name = "CameraZoomToCursor"
	_settings_zoom_cursor.focus_mode = Control.FOCUS_ALL
	_settings_zoom_cursor.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for enabled in [true, false]:
		_settings_zoom_cursor.add_item(_i18n.t(
			"base.ui.menu.settings.camera_zoom_to_cursor.on"
			if enabled
			else "base.ui.menu.settings.camera_zoom_to_cursor.off"
		))
	_settings_zoom_cursor.item_selected.connect(_on_camera_zoom_cursor_selected)
	_settings_zoom_cursor.focus_entered.connect(
		_on_overlay_focus.bind(_settings_zoom_cursor)
	)
	zoom_cursor_row.add_child(_settings_zoom_cursor)

	var color_row := HBoxContainer.new()
	color_row.name = "ColorModeRow"
	color_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(color_row)
	_settings_color_mode_label = Label.new()
	_settings_color_mode_label.name = "ColorModeLabel"
	_settings_color_mode_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_color_mode_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_color_mode_label, "font_color", "text")
	color_row.add_child(_settings_color_mode_label)
	_settings_color_mode = OptionButton.new()
	_settings_color_mode.name = "ColorMode"
	_settings_color_mode.focus_mode = Control.FOCUS_ALL
	_settings_color_mode.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for mode in ColorMode.MODES:
		_settings_color_mode.add_item(
			_i18n.t("base.ui.menu.settings.color_mode." + str(mode))
		)
	_settings_color_mode.item_selected.connect(_on_color_mode_selected)
	_settings_color_mode.focus_entered.connect(
		_on_overlay_focus.bind(_settings_color_mode)
	)
	color_row.add_child(_settings_color_mode)

	var theme_row := HBoxContainer.new()
	theme_row.name = "ThemeRow"
	theme_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(theme_row)
	_settings_theme_label = Label.new()
	_settings_theme_label.name = "ThemeLabel"
	_settings_theme_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_theme_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_theme_label, "font_color", "text")
	theme_row.add_child(_settings_theme_label)
	_settings_theme = OptionButton.new()
	_settings_theme.name = "Theme"
	_settings_theme.focus_mode = Control.FOCUS_ALL
	_settings_theme.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for mode in MenuSettings.UI_THEME_MODES:
		_settings_theme.add_item(
			_i18n.t("base.ui.menu.settings.theme." + str(mode))
		)
	_settings_theme.item_selected.connect(_on_theme_selected)
	_settings_theme.focus_entered.connect(
		_on_overlay_focus.bind(_settings_theme)
	)
	theme_row.add_child(_settings_theme)

	var autosave_row := HBoxContainer.new()
	autosave_row.name = "AutosaveRow"
	autosave_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(autosave_row)
	_settings_autosave_label = Label.new()
	_settings_autosave_label.name = "AutosaveLabel"
	_settings_autosave_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_autosave_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_autosave_label, "font_color", "text")
	autosave_row.add_child(_settings_autosave_label)
	_settings_autosave = OptionButton.new()
	_settings_autosave.name = "Autosave"
	# World-only row: the cadence drives a running city's write timer, and the
	# main menu has no timer to preview. Shown disabled (never hidden) with the
	# explanation below, matching the pause menu's disabled Settings row.
	_settings_autosave.focus_mode = Control.FOCUS_NONE
	_settings_autosave.disabled = true
	_settings_autosave.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for choice in MenuSettings.AUTOSAVE_CHOICES:
		_settings_autosave.add_item(
			_i18n.t("base.ui.menu.settings.autosave." + str(choice))
		)
	_settings_autosave.item_selected.connect(_on_autosave_selected)
	_settings_autosave.focus_entered.connect(_on_overlay_focus.bind(_settings_autosave))
	autosave_row.add_child(_settings_autosave)

	_settings_autosave_note = Label.new()
	_settings_autosave_note.name = "AutosaveNote"
	_settings_autosave_note.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_settings_autosave_note.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_settings_autosave_note, "font_color", "text_muted")
	_settings_autosave_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_settings_autosave_note)

	var motion_row := HBoxContainer.new()
	motion_row.name = "ReducedMotionRow"
	motion_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(motion_row)
	_settings_motion_label = Label.new()
	_settings_motion_label.name = "ReducedMotionLabel"
	_settings_motion_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_motion_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_motion_label, "font_color", "text")
	motion_row.add_child(_settings_motion_label)
	_settings_motion = OptionButton.new()
	_settings_motion.name = "ReducedMotion"
	_settings_motion.focus_mode = Control.FOCUS_ALL
	_settings_motion.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for enabled in [true, false]:
		_settings_motion.add_item(_i18n.t(
			"base.ui.menu.settings.reduced_motion.on" if enabled else "base.ui.menu.settings.reduced_motion.off"
		))
	_settings_motion.item_selected.connect(_on_reduced_motion_selected)
	_settings_motion.focus_entered.connect(_on_overlay_focus.bind(_settings_motion))
	motion_row.add_child(_settings_motion)

	var day_night_row := HBoxContainer.new()
	day_night_row.name = "DayNightRow"
	day_night_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(day_night_row)
	_settings_day_night_label = Label.new()
	_settings_day_night_label.name = "DayNightLabel"
	_settings_day_night_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_day_night_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_day_night_label, "font_color", "text")
	day_night_row.add_child(_settings_day_night_label)
	_settings_day_night = OptionButton.new()
	_settings_day_night.name = "DayNight"
	_settings_day_night.focus_mode = Control.FOCUS_ALL
	_settings_day_night.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for enabled in [true, false]:
		_settings_day_night.add_item(_i18n.t(
			"base.ui.menu.settings.day_night.on" if enabled else "base.ui.menu.settings.day_night.off"
		))
	_settings_day_night.item_selected.connect(_on_day_night_selected)
	_settings_day_night.focus_entered.connect(_on_overlay_focus.bind(_settings_day_night))
	day_night_row.add_child(_settings_day_night)

	var weather_visuals_row := HBoxContainer.new()
	weather_visuals_row.name = "WeatherVisualsRow"
	weather_visuals_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(weather_visuals_row)
	_settings_weather_visuals_label = Label.new()
	_settings_weather_visuals_label.name = "WeatherVisualsLabel"
	_settings_weather_visuals_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_weather_visuals_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_weather_visuals_label, "font_color", "text")
	weather_visuals_row.add_child(_settings_weather_visuals_label)
	_settings_weather_visuals = OptionButton.new()
	_settings_weather_visuals.name = "WeatherVisuals"
	_settings_weather_visuals.focus_mode = Control.FOCUS_ALL
	_settings_weather_visuals.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for enabled in [true, false]:
		_settings_weather_visuals.add_item(_i18n.t(
			"base.ui.menu.settings.weather_visuals.on"
			if enabled
			else "base.ui.menu.settings.weather_visuals.off"
		))
	_settings_weather_visuals.item_selected.connect(_on_weather_visuals_selected)
	_settings_weather_visuals.focus_entered.connect(
		_on_overlay_focus.bind(_settings_weather_visuals)
	)
	weather_visuals_row.add_child(_settings_weather_visuals)

	var weather_affects_row := HBoxContainer.new()
	weather_affects_row.name = "WeatherAffectsSimRow"
	weather_affects_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(weather_affects_row)
	_settings_weather_affects_sim_label = Label.new()
	_settings_weather_affects_sim_label.name = "WeatherAffectsSimLabel"
	_settings_weather_affects_sim_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_weather_affects_sim_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_weather_affects_sim_label, "font_color", "text")
	weather_affects_row.add_child(_settings_weather_affects_sim_label)
	_settings_weather_affects_sim = OptionButton.new()
	_settings_weather_affects_sim.name = "WeatherAffectsSim"
	_settings_weather_affects_sim.focus_mode = Control.FOCUS_ALL
	_settings_weather_affects_sim.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for enabled in [true, false]:
		_settings_weather_affects_sim.add_item(_i18n.t(
			"base.ui.menu.settings.weather_affects_sim.on"
			if enabled
			else "base.ui.menu.settings.weather_affects_sim.off"
		))
	_settings_weather_affects_sim.item_selected.connect(
		_on_weather_affects_sim_selected
	)
	_settings_weather_affects_sim.focus_entered.connect(
		_on_overlay_focus.bind(_settings_weather_affects_sim)
	)
	weather_affects_row.add_child(_settings_weather_affects_sim)

	var announcements_row := HBoxContainer.new()
	announcements_row.name = "ToastAnnouncementsRow"
	announcements_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(announcements_row)
	_settings_announcements_label = Label.new()
	_settings_announcements_label.name = "ToastAnnouncementsLabel"
	_settings_announcements_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_announcements_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_announcements_label, "font_color", "text")
	announcements_row.add_child(_settings_announcements_label)
	_settings_announcements = OptionButton.new()
	_settings_announcements.name = "ToastAnnouncements"
	_settings_announcements.focus_mode = Control.FOCUS_ALL
	_settings_announcements.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for mode in MenuSettings.TOAST_ANNOUNCEMENT_MODES:
		_settings_announcements.add_item(
			_i18n.t("base.ui.menu.settings.announcements." + str(mode))
		)
	_settings_announcements.item_selected.connect(_on_toast_announcements_selected)
	_settings_announcements.focus_entered.connect(
		_on_overlay_focus.bind(_settings_announcements)
	)
	announcements_row.add_child(_settings_announcements)

	var verbosity_row := HBoxContainer.new()
	verbosity_row.name = "ToastVerbosityRow"
	verbosity_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(verbosity_row)
	_settings_verbosity_label = Label.new()
	_settings_verbosity_label.name = "ToastVerbosityLabel"
	_settings_verbosity_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_verbosity_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_verbosity_label, "font_color", "text")
	verbosity_row.add_child(_settings_verbosity_label)
	_settings_verbosity = OptionButton.new()
	_settings_verbosity.name = "ToastVerbosity"
	_settings_verbosity.focus_mode = Control.FOCUS_ALL
	_settings_verbosity.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for level in MenuSettings.TOAST_VERBOSITY_LEVELS:
		_settings_verbosity.add_item(
			_i18n.t("base.ui.menu.settings.verbosity." + str(level))
		)
	_settings_verbosity.item_selected.connect(_on_toast_verbosity_selected)
	_settings_verbosity.focus_entered.connect(
		_on_overlay_focus.bind(_settings_verbosity)
	)
	verbosity_row.add_child(_settings_verbosity)

	# Notification categories (docs/102). Five fixed rows share one Off /
	# Banner / Banner+history mode list; the world reads the live dictionary on
	# the next toast, so a preview needs no restart. The System/errors row
	# explains that errors always stay in history even when banners are off.
	_settings_notifications_section = Label.new()
	_settings_notifications_section.name = "NotificationsSection"
	_settings_notifications_section.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_settings_notifications_section.add_theme_font_size_override(
		"font_size", Design.TYPE_SMALL
	)
	Design.set_color_role(_settings_notifications_section, "font_color", "text_muted")
	column.add_child(_settings_notifications_section)
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		var notification_row := HBoxContainer.new()
		notification_row.name = "Notification" + category.capitalize() + "Row"
		notification_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
		column.add_child(notification_row)
		var notification_label := Label.new()
		notification_label.name = "Notification" + category.capitalize() + "Label"
		notification_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		notification_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
		Design.set_color_role(notification_label, "font_color", "text")
		notification_row.add_child(notification_label)
		_settings_notification_labels[category] = notification_label
		var notification_option := OptionButton.new()
		notification_option.name = "Notification" + category.capitalize()
		notification_option.focus_mode = Control.FOCUS_ALL
		notification_option.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
		for mode in MenuSettings.NOTIFICATION_MODES:
			notification_option.add_item(
				_i18n.t("base.ui.menu.settings.notifications.mode." + str(mode))
			)
		notification_option.item_selected.connect(
			_on_notification_pref_selected.bind(category)
		)
		notification_option.focus_entered.connect(
			_on_overlay_focus.bind(notification_option)
		)
		notification_row.add_child(notification_option)
		_settings_notification_rows[category] = notification_option

	var privacy_row := HBoxContainer.new()
	privacy_row.name = "PrivacyRow"
	privacy_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(privacy_row)
	_settings_privacy_label = Label.new()
	_settings_privacy_label.name = "PrivacyLabel"
	_settings_privacy_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_privacy_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_privacy_label, "font_color", "text")
	privacy_row.add_child(_settings_privacy_label)
	_settings_privacy = OptionButton.new()
	_settings_privacy.name = "CrashReports"
	_settings_privacy.focus_mode = Control.FOCUS_ALL
	_settings_privacy.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for mode in MenuSettings.CRASH_REPORT_MODES:
		_settings_privacy.add_item(
			_i18n.t("base.ui.menu.settings.privacy." + str(mode))
		)
	_settings_privacy.item_selected.connect(_on_crash_reports_selected)
	_settings_privacy.focus_entered.connect(_on_overlay_focus.bind(_settings_privacy))
	privacy_row.add_child(_settings_privacy)

	_settings_privacy_notice = Label.new()
	_settings_privacy_notice.name = "PrivacyNotice"
	_settings_privacy_notice.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_settings_privacy_notice.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_settings_privacy_notice, "font_color", "text_muted")
	_settings_privacy_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_settings_privacy_notice)

	var movement_row := HBoxContainer.new()
	movement_row.name = "MovementRow"
	movement_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(movement_row)
	_settings_movement_label = Label.new()
	_settings_movement_label.name = "MovementLabel"
	_settings_movement_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_movement_label.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_movement_label, "font_color", "text")
	movement_row.add_child(_settings_movement_label)
	_settings_movement = OptionButton.new()
	_settings_movement.name = "MovementScheme"
	_settings_movement.focus_mode = Control.FOCUS_ALL
	_settings_movement.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	for scheme in InputBindings.SCHEMES:
		_settings_movement.add_item(_i18n.t("base.ui.menu.settings.movement." + str(scheme)))
	_settings_movement.item_selected.connect(_on_movement_selected)
	_settings_movement.focus_entered.connect(_on_overlay_focus.bind(_settings_movement))
	movement_row.add_child(_settings_movement)

	# Rebind row: capture forward, back, left, right in order. The prompt row
	# below it only appears while a capture sequence is running.
	var rebind_row := HBoxContainer.new()
	rebind_row.name = "RebindRow"
	rebind_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(rebind_row)
	_settings_rebind = Button.new()
	_settings_rebind.name = "RebindMovement"
	_settings_rebind.custom_minimum_size = Vector2(SETTINGS_WIDTH, 40)
	_settings_rebind.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_rebind.focus_mode = Control.FOCUS_ALL
	_settings_rebind.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_rebind, "font_color", "text")
	Design.set_color_role(_settings_rebind, "font_hover_color", "text")
	_settings_rebind.pressed.connect(_on_rebind_pressed)
	_settings_rebind.focus_entered.connect(_on_overlay_focus.bind(_settings_rebind))
	rebind_row.add_child(_settings_rebind)

	# Rebind actions row: opens a compact list with one row per non-movement
	# action. Each row starts its own single-key capture through the same
	# InputBindings state machine the movement sequence uses.
	var actions_row := HBoxContainer.new()
	actions_row.name = "RebindActionsRow"
	actions_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(actions_row)
	_settings_actions = Button.new()
	_settings_actions.name = "RebindActions"
	_settings_actions.custom_minimum_size = Vector2(SETTINGS_WIDTH, 40)
	_settings_actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_actions.focus_mode = Control.FOCUS_ALL
	_settings_actions.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_actions, "font_color", "text")
	Design.set_color_role(_settings_actions, "font_hover_color", "text")
	_settings_actions.pressed.connect(_on_actions_pressed)
	_settings_actions.focus_entered.connect(_on_overlay_focus.bind(_settings_actions))
	actions_row.add_child(_settings_actions)

	# Gamepad buttons row: opens one capture row per non-movement pad action.
	# Capture consumes the next pressed gamepad button (not a stick axis);
	# Escape/B cancels and the deterministic `_process` timeout is delta-based.
	var pad_actions_row := HBoxContainer.new()
	pad_actions_row.name = "RebindPadActionsRow"
	pad_actions_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(pad_actions_row)
	_settings_pad_actions = Button.new()
	_settings_pad_actions.name = "RebindPadActions"
	_settings_pad_actions.custom_minimum_size = Vector2(SETTINGS_WIDTH, 40)
	_settings_pad_actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_pad_actions.focus_mode = Control.FOCUS_ALL
	_settings_pad_actions.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_pad_actions, "font_color", "text")
	Design.set_color_role(_settings_pad_actions, "font_hover_color", "text")
	_settings_pad_actions.pressed.connect(_on_pad_actions_pressed)
	_settings_pad_actions.focus_entered.connect(_on_overlay_focus.bind(_settings_pad_actions))
	pad_actions_row.add_child(_settings_pad_actions)

	# Settings rows Copy / Export TSV: read-only deterministic export of every
	# modeled setting row, independent of search, scroll, and focus.
	var export_actions_row := HBoxContainer.new()
	export_actions_row.name = "SettingsExportActionsRow"
	export_actions_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	export_actions_row.add_theme_constant_override("separation", 8)
	column.add_child(export_actions_row)
	_settings_export_actions_row = export_actions_row
	_settings_copy_tsv = Button.new()
	_settings_copy_tsv.name = "SettingsCopyTSV"
	_settings_copy_tsv.custom_minimum_size = Vector2(
		SETTINGS_WIDTH * 0.5 - 4.0, 40
	)
	_settings_copy_tsv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_copy_tsv.focus_mode = Control.FOCUS_ALL
	_settings_copy_tsv.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_settings_copy_tsv, "font_color", "text")
	Design.set_color_role(_settings_copy_tsv, "font_hover_color", "text")
	Design.set_color_role(_settings_copy_tsv, "font_focus_color", "text")
	_settings_copy_tsv.text = _i18n.t("base.ui.menu.settings.export.copy")
	_settings_copy_tsv.accessibility_name = _settings_copy_tsv.text
	_settings_copy_tsv.accessibility_description = _i18n.t(
		"base.ui.menu.settings.export.a11y.copy"
	)
	_settings_copy_tsv.pressed.connect(_on_settings_copy_tsv_pressed)
	_settings_copy_tsv.focus_entered.connect(
		_on_overlay_focus.bind(_settings_copy_tsv)
	)
	export_actions_row.add_child(_settings_copy_tsv)
	_settings_export_tsv = Button.new()
	_settings_export_tsv.name = "SettingsExportTSV"
	_settings_export_tsv.custom_minimum_size = Vector2(
		SETTINGS_WIDTH * 0.5 - 4.0, 40
	)
	_settings_export_tsv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_export_tsv.focus_mode = Control.FOCUS_ALL
	_settings_export_tsv.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_settings_export_tsv, "font_color", "text")
	Design.set_color_role(_settings_export_tsv, "font_hover_color", "text")
	Design.set_color_role(_settings_export_tsv, "font_focus_color", "text")
	_settings_export_tsv.text = _i18n.t("base.ui.menu.settings.export.export")
	_settings_export_tsv.accessibility_name = _settings_export_tsv.text
	_settings_export_tsv.accessibility_description = _i18n.t(
		"base.ui.menu.settings.export.a11y.export"
	)
	_settings_export_tsv.pressed.connect(_on_settings_export_tsv_pressed)
	_settings_export_tsv.focus_entered.connect(
		_on_overlay_focus.bind(_settings_export_tsv)
	)
	export_actions_row.add_child(_settings_export_tsv)

	# Keybind profiles: export the current bindings or import a saved JSON.
	var profiles_row := HBoxContainer.new()
	profiles_row.name = "KeybindProfilesRow"
	profiles_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	profiles_row.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(profiles_row)
	_settings_export = Button.new()
	_settings_export.name = "KeybindExport"
	_settings_export.custom_minimum_size = Vector2(SETTINGS_WIDTH * 0.5 - 4.0, 40)
	_settings_export.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_export.focus_mode = Control.FOCUS_ALL
	_settings_export.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_apply_button_kind(_settings_export, Design.BUTTON_SECONDARY)
	_settings_export.text = _i18n.t("base.ui.menu.settings.profiles.export")
	_settings_export.accessibility_name = _settings_export.text
	_settings_export.accessibility_description = _i18n.t("base.ui.menu.settings.profiles.a11y.export")
	_settings_export.pressed.connect(_on_export_profile_pressed)
	_settings_export.focus_entered.connect(_on_overlay_focus.bind(_settings_export))
	profiles_row.add_child(_settings_export)
	_settings_import = Button.new()
	_settings_import.name = "KeybindImport"
	_settings_import.custom_minimum_size = Vector2(SETTINGS_WIDTH * 0.5 - 4.0, 40)
	_settings_import.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_import.focus_mode = Control.FOCUS_ALL
	_settings_import.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_apply_button_kind(_settings_import, Design.BUTTON_SECONDARY)
	_settings_import.text = _i18n.t("base.ui.menu.settings.profiles.import")
	_settings_import.accessibility_name = _settings_import.text
	_settings_import.accessibility_description = _i18n.t("base.ui.menu.settings.profiles.a11y.import")
	_settings_import.pressed.connect(_on_import_profile_pressed)
	_settings_import.focus_entered.connect(_on_overlay_focus.bind(_settings_import))
	profiles_row.add_child(_settings_import)

	# Keybind profiles Copy / Export TSV: read-only deterministic table of the
	# whole modeled catalog for the active profile, independent of the import
	# picker's selection and scroll.
	var keybind_export_row := HBoxContainer.new()
	keybind_export_row.name = "KeybindProfilesExportRow"
	keybind_export_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	keybind_export_row.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(keybind_export_row)
	_settings_keybind_export_row = keybind_export_row
	_settings_keybind_copy_tsv = Button.new()
	_settings_keybind_copy_tsv.name = "KeybindProfilesCopyTSV"
	_settings_keybind_copy_tsv.custom_minimum_size = Vector2(
		SETTINGS_WIDTH * 0.5 - 4.0, 40
	)
	_settings_keybind_copy_tsv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_keybind_copy_tsv.focus_mode = Control.FOCUS_ALL
	_settings_keybind_copy_tsv.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_apply_button_kind(_settings_keybind_copy_tsv, Design.BUTTON_GHOST)
	_settings_keybind_copy_tsv.text = _i18n.t(
		"base.ui.menu.settings.profiles.export.copy"
	)
	_settings_keybind_copy_tsv.accessibility_name = _settings_keybind_copy_tsv.text
	_settings_keybind_copy_tsv.accessibility_description = _i18n.t(
		"base.ui.menu.settings.profiles.export.a11y.copy"
	)
	_settings_keybind_copy_tsv.pressed.connect(
		_on_keybind_profiles_copy_tsv_pressed
	)
	_settings_keybind_copy_tsv.focus_entered.connect(
		_on_overlay_focus.bind(_settings_keybind_copy_tsv)
	)
	keybind_export_row.add_child(_settings_keybind_copy_tsv)
	_settings_keybind_export_tsv = Button.new()
	_settings_keybind_export_tsv.name = "KeybindProfilesExportTSV"
	_settings_keybind_export_tsv.custom_minimum_size = Vector2(
		SETTINGS_WIDTH * 0.5 - 4.0, 40
	)
	_settings_keybind_export_tsv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_keybind_export_tsv.focus_mode = Control.FOCUS_ALL
	_settings_keybind_export_tsv.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_apply_button_kind(_settings_keybind_export_tsv, Design.BUTTON_GHOST)
	_settings_keybind_export_tsv.text = _i18n.t(
		"base.ui.menu.settings.profiles.export.export"
	)
	_settings_keybind_export_tsv.accessibility_name = (
		_settings_keybind_export_tsv.text
	)
	_settings_keybind_export_tsv.accessibility_description = _i18n.t(
		"base.ui.menu.settings.profiles.export.a11y.export"
	)
	_settings_keybind_export_tsv.pressed.connect(
		_on_keybind_profiles_export_tsv_pressed
	)
	_settings_keybind_export_tsv.focus_entered.connect(
		_on_overlay_focus.bind(_settings_keybind_export_tsv)
	)
	keybind_export_row.add_child(_settings_keybind_export_tsv)

	# Keybind conflicts: hidden until the catalog finds a saved binding that
	# collides with another action in a shared context. Opening it lists every
	# conflict with one Reset of the offending action.
	var conflicts_row := HBoxContainer.new()
	conflicts_row.name = "KeybindConflictsRow"
	conflicts_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(conflicts_row)
	_settings_conflicts = Button.new()
	_settings_conflicts.name = "KeybindConflicts"
	_settings_conflicts.custom_minimum_size = Vector2(SETTINGS_WIDTH, 40)
	_settings_conflicts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_conflicts.focus_mode = Control.FOCUS_ALL
	_settings_conflicts.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_settings_conflicts.pressed.connect(_on_conflicts_pressed)
	_settings_conflicts.focus_entered.connect(_on_overlay_focus.bind(_settings_conflicts))
	_settings_conflicts.visible = false
	conflicts_row.add_child(_settings_conflicts)
	_apply_conflicts_toggle_style()

	# Keybind conflicts Copy / Export TSV: read-only pair beside the conflict
	# list. Hidden until the list opens; exports the whole catalog conflict scan,
	# never the visible rows only.
	var conflicts_export_row := HBoxContainer.new()
	conflicts_export_row.name = "KeybindConflictsExportRow"
	conflicts_export_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	conflicts_export_row.add_theme_constant_override("separation", Design.SPACE_S)
	conflicts_export_row.visible = false
	column.add_child(conflicts_export_row)
	_settings_conflicts_export_row = conflicts_export_row
	_settings_conflicts_copy_tsv = Button.new()
	_settings_conflicts_copy_tsv.name = "KeybindConflictsCopyTSV"
	_settings_conflicts_copy_tsv.custom_minimum_size = Vector2(
		SETTINGS_WIDTH * 0.5 - 4.0, 40
	)
	_settings_conflicts_copy_tsv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_conflicts_copy_tsv.focus_mode = Control.FOCUS_ALL
	_settings_conflicts_copy_tsv.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_apply_button_kind(_settings_conflicts_copy_tsv, Design.BUTTON_GHOST)
	_settings_conflicts_copy_tsv.text = _i18n.t(
		"base.ui.menu.settings.conflicts.export.copy"
	)
	_settings_conflicts_copy_tsv.accessibility_name = (
		_settings_conflicts_copy_tsv.text
	)
	_settings_conflicts_copy_tsv.accessibility_description = _i18n.t(
		"base.ui.menu.settings.conflicts.export.a11y.copy"
	)
	_settings_conflicts_copy_tsv.pressed.connect(
		_on_conflicts_copy_tsv_pressed
	)
	_settings_conflicts_copy_tsv.focus_entered.connect(
		_on_overlay_focus.bind(_settings_conflicts_copy_tsv)
	)
	conflicts_export_row.add_child(_settings_conflicts_copy_tsv)
	_settings_conflicts_export_tsv = Button.new()
	_settings_conflicts_export_tsv.name = "KeybindConflictsExportTSV"
	_settings_conflicts_export_tsv.custom_minimum_size = Vector2(
		SETTINGS_WIDTH * 0.5 - 4.0, 40
	)
	_settings_conflicts_export_tsv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_conflicts_export_tsv.focus_mode = Control.FOCUS_ALL
	_settings_conflicts_export_tsv.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_apply_button_kind(_settings_conflicts_export_tsv, Design.BUTTON_GHOST)
	_settings_conflicts_export_tsv.text = _i18n.t(
		"base.ui.menu.settings.conflicts.export.export"
	)
	_settings_conflicts_export_tsv.accessibility_name = (
		_settings_conflicts_export_tsv.text
	)
	_settings_conflicts_export_tsv.accessibility_description = _i18n.t(
		"base.ui.menu.settings.conflicts.export.a11y.export"
	)
	_settings_conflicts_export_tsv.pressed.connect(
		_on_conflicts_export_tsv_pressed
	)
	_settings_conflicts_export_tsv.focus_entered.connect(
		_on_overlay_focus.bind(_settings_conflicts_export_tsv)
	)
	conflicts_export_row.add_child(_settings_conflicts_export_tsv)

	# Controls reference: a read-only key list that works before a city exists.
	var reference_row := HBoxContainer.new()
	reference_row.name = "ControlsReferenceRow"
	reference_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	column.add_child(reference_row)
	_settings_reference = Button.new()
	_settings_reference.name = "ControlsReference"
	_settings_reference.custom_minimum_size = Vector2(SETTINGS_WIDTH, 40)
	_settings_reference.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_reference.focus_mode = Control.FOCUS_ALL
	_settings_reference.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_settings_reference, "font_color", "text")
	Design.set_color_role(_settings_reference, "font_hover_color", "text")
	_settings_reference.pressed.connect(_on_controls_reference_pressed)
	_settings_reference.focus_entered.connect(_on_overlay_focus.bind(_settings_reference))
	reference_row.add_child(_settings_reference)
	# Settings profiles: export every MenuSettings-owned value as a versioned
	# sealed JSON document, or import one after validation and confirmation.
	var transfer_row := HBoxContainer.new()
	transfer_row.name = "SettingsProfilesRow"
	transfer_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	transfer_row.add_theme_constant_override("separation", 8)
	column.add_child(transfer_row)
	_settings_transfer_row = transfer_row
	_settings_transfer_export = Button.new()
	_settings_transfer_export.name = "SettingsTransferExport"
	_settings_transfer_export.custom_minimum_size = Vector2(
		SETTINGS_WIDTH * 0.5 - 4.0, 40
	)
	_settings_transfer_export.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_transfer_export.focus_mode = Control.FOCUS_ALL
	_settings_transfer_export.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_settings_transfer_export, "font_color", "text")
	Design.set_color_role(_settings_transfer_export, "font_hover_color", "text")
	_settings_transfer_export.text = _i18n.t(
		"base.ui.menu.settings.transfer.export"
	)
	_settings_transfer_export.accessibility_name = _settings_transfer_export.text
	_settings_transfer_export.accessibility_description = _i18n.t(
		"base.ui.menu.settings.transfer.a11y.export"
	)
	_settings_transfer_export.pressed.connect(
		_on_settings_transfer_export_pressed
	)
	_settings_transfer_export.focus_entered.connect(
		_on_overlay_focus.bind(_settings_transfer_export)
	)
	transfer_row.add_child(_settings_transfer_export)
	_settings_transfer_import = Button.new()
	_settings_transfer_import.name = "SettingsTransferImport"
	_settings_transfer_import.custom_minimum_size = Vector2(
		SETTINGS_WIDTH * 0.5 - 4.0, 40
	)
	_settings_transfer_import.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_transfer_import.focus_mode = Control.FOCUS_ALL
	_settings_transfer_import.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_settings_transfer_import, "font_color", "text")
	Design.set_color_role(_settings_transfer_import, "font_hover_color", "text")
	_settings_transfer_import.text = _i18n.t(
		"base.ui.menu.settings.transfer.import"
	)
	_settings_transfer_import.accessibility_name = _settings_transfer_import.text
	_settings_transfer_import.accessibility_description = _i18n.t(
		"base.ui.menu.settings.transfer.a11y.import"
	)
	_settings_transfer_import.pressed.connect(
		_on_settings_transfer_import_pressed
	)
	_settings_transfer_import.focus_entered.connect(
		_on_overlay_focus.bind(_settings_transfer_import)
	)
	transfer_row.add_child(_settings_transfer_import)


	_actions_panel = VBoxContainer.new()
	_actions_panel.name = "ActionsPanel"
	_actions_panel.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_actions_panel.add_theme_constant_override("separation", 6)
	_actions_panel.visible = false
	column.add_child(_actions_panel)
	for action in InputBindings.ACTION_SET:
		var action_row := HBoxContainer.new()
		action_row.name = "ActionRow_" + str(action)
		action_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
		_actions_panel.add_child(action_row)
		var action_label := Label.new()
		action_label.name = "ActionLabel_" + str(action)
		action_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		action_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		Design.set_color_role(action_label, "font_color", "text")
		action_row.add_child(action_label)
		_action_labels[action] = action_label
		var key_button := Button.new()
		key_button.name = "ActionKey_" + str(action)
		key_button.custom_minimum_size = Vector2(150, 32)
		key_button.focus_mode = Control.FOCUS_ALL
		key_button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		_theme_menu_accent(key_button)
		Design.set_color_role(key_button, "font_hover_color", "text")
		key_button.pressed.connect(_on_action_rebind_pressed.bind(str(action)))
		key_button.focus_entered.connect(_on_overlay_focus.bind(key_button))
		_action_buttons[action] = key_button
		action_row.add_child(key_button)
	var action_reset_row := HBoxContainer.new()
	action_reset_row.name = "ActionResetRow"
	action_reset_row.alignment = BoxContainer.ALIGNMENT_END
	_actions_panel.add_child(action_reset_row)
	_actions_reset = Button.new()
	_actions_reset.name = "ActionsReset"
	_actions_reset.custom_minimum_size = Vector2(150, 32)
	_actions_reset.focus_mode = Control.FOCUS_ALL
	_actions_reset.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_actions_reset, "font_color", "text")
	Design.set_color_role(_actions_reset, "font_hover_color", "text")
	_actions_reset.pressed.connect(_on_actions_reset)
	_actions_reset.focus_entered.connect(_on_overlay_focus.bind(_actions_reset))
	action_reset_row.add_child(_actions_reset)

	_pad_actions_panel = VBoxContainer.new()
	_pad_actions_panel.name = "PadActionsPanel"
	_pad_actions_panel.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_pad_actions_panel.add_theme_constant_override("separation", 6)
	_pad_actions_panel.visible = false
	column.add_child(_pad_actions_panel)
	for action in InputBindings.PAD_ACTION_SET:
		var pad_row := HBoxContainer.new()
		pad_row.name = "PadActionRow_" + str(action)
		pad_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
		_pad_actions_panel.add_child(pad_row)
		var pad_label := Label.new()
		pad_label.name = "PadActionLabel_" + str(action)
		pad_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pad_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		Design.set_color_role(pad_label, "font_color", "text")
		pad_row.add_child(pad_label)
		_pad_action_labels[action] = pad_label
		var pad_button := Button.new()
		pad_button.name = "PadActionKey_" + str(action)
		pad_button.custom_minimum_size = Vector2(150, 32)
		pad_button.focus_mode = Control.FOCUS_ALL
		pad_button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		_theme_menu_accent(pad_button)
		Design.set_color_role(pad_button, "font_hover_color", "text")
		pad_button.pressed.connect(_on_pad_action_rebind_pressed.bind(str(action)))
		pad_button.focus_entered.connect(_on_overlay_focus.bind(pad_button))
		_pad_action_buttons[action] = pad_button
		pad_row.add_child(pad_button)
	var pad_reset_row := HBoxContainer.new()
	pad_reset_row.name = "PadActionResetRow"
	pad_reset_row.alignment = BoxContainer.ALIGNMENT_END
	_pad_actions_panel.add_child(pad_reset_row)
	_pad_actions_reset = Button.new()
	_pad_actions_reset.name = "PadActionsReset"
	_pad_actions_reset.custom_minimum_size = Vector2(180, 32)
	_pad_actions_reset.focus_mode = Control.FOCUS_ALL
	_pad_actions_reset.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_pad_actions_reset, "font_color", "text")
	Design.set_color_role(_pad_actions_reset, "font_hover_color", "text")
	_pad_actions_reset.pressed.connect(_on_pad_actions_reset)
	_pad_actions_reset.focus_entered.connect(_on_overlay_focus.bind(_pad_actions_reset))
	pad_reset_row.add_child(_pad_actions_reset)

	# Conflict list order: a focusable indicator that cycles the deterministic
	# sort modes. Shown only while the list below is open; never persisted.
	_conflicts_sort_row = HBoxContainer.new()
	_conflicts_sort_row.name = "ConflictsSortRow"
	_conflicts_sort_row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_conflicts_sort_row.visible = false
	column.add_child(_conflicts_sort_row)
	_conflicts_sort = _settings_button("ConflictsSort")
	_conflicts_sort.custom_minimum_size = Vector2(SETTINGS_WIDTH, 32)
	_conflicts_sort.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_conflicts_sort.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_conflicts_sort.pressed.connect(_on_conflicts_sort_pressed)
	_conflicts_sort_row.add_child(_conflicts_sort)

	_conflicts_panel = VBoxContainer.new()
	_conflicts_panel.name = "ConflictsPanel"
	_conflicts_panel.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_conflicts_panel.add_theme_constant_override("separation", 6)
	_conflicts_panel.visible = false
	column.add_child(_conflicts_panel)

	_settings_capture = Label.new()
	_settings_capture.name = "CaptureHint"
	_settings_capture.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_settings_capture.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_menu_accent(_settings_capture)
	# Live capture reads as a highlighted state row, not plain hint copy.
	Design.set_style_role(_settings_capture, "normal", func() -> StyleBox:
		return Design.box(
			Color(Design.accent(), 0.12),
			Design.focus(),
			1,
			Design.RADIUS_SMALL,
			Vector4(Design.SPACE_S, Design.SPACE_XS, Design.SPACE_S, Design.SPACE_XS),
		)
	)
	_settings_capture.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_settings_capture.visible = false
	column.add_child(_settings_capture)

	# Maintenance, not a persisted setting: it clears cached slot previews only.
	# Its own row keeps the three-way Save/Reset/Cancel row inside 440 px.
	var maintenance_row := HBoxContainer.new()
	maintenance_row.name = "SettingsMaintenance"
	maintenance_row.alignment = BoxContainer.ALIGNMENT_END
	column.add_child(maintenance_row)
	_settings_clear_thumbs = _settings_button("SettingsClearThumbs")
	_apply_button_kind(_settings_clear_thumbs, Design.BUTTON_DANGER)
	_settings_clear_thumbs.pressed.connect(_on_settings_clear_thumbnails)
	maintenance_row.add_child(_settings_clear_thumbs)

	_settings_status = Label.new()
	_settings_status.name = "SettingsStatus"
	_settings_status.custom_minimum_size = Vector2(SETTINGS_WIDTH, 18)
	_settings_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_menu_accent(_settings_status)
	_settings_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_settings_status)

	var buttons_row := HBoxContainer.new()
	buttons_row.name = "SettingsButtons"
	buttons_row.alignment = BoxContainer.ALIGNMENT_END
	buttons_row.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(buttons_row)

	_settings_reset = _settings_button("SettingsReset")
	_apply_button_kind(_settings_reset, Design.BUTTON_GHOST)
	_settings_reset.pressed.connect(_on_settings_reset)
	buttons_row.add_child(_settings_reset)

	_settings_cancel = _settings_button("SettingsCancel")
	_settings_cancel.pressed.connect(_on_settings_cancel)
	buttons_row.add_child(_settings_cancel)

	_settings_save = _settings_button("SettingsSave")
	_apply_button_kind(_settings_save, Design.BUTTON_PRIMARY)
	_settings_save.pressed.connect(_on_settings_save)
	buttons_row.add_child(_settings_save)

	# Focus wraps inside the overlay so D-pad cannot fall through to the menu
	# behind the dim layer. The slider keeps Left/Right for its own value.
	_settings_slider.focus_neighbor_top = _settings_cancel.get_path()
	_settings_slider.focus_neighbor_bottom = _settings_mute.get_path()
	_settings_mute.focus_neighbor_top = _settings_slider.get_path()
	_settings_mute.focus_neighbor_bottom = _settings_sound_cues.get_path()
	_settings_sound_cues.focus_neighbor_top = _settings_mute.get_path()
	_settings_sound_cues.focus_neighbor_bottom = _settings_sound_cue_volume.get_path()
	_settings_sound_cue_volume.focus_neighbor_top = _settings_sound_cues.get_path()
	_settings_sound_cue_volume.focus_neighbor_bottom = _settings_window.get_path()
	_settings_window.focus_neighbor_top = _settings_sound_cue_volume.get_path()
	_settings_window.focus_neighbor_bottom = _settings_vsync.get_path()
	_settings_vsync.focus_neighbor_top = _settings_window.get_path()
	_settings_vsync.focus_neighbor_bottom = _settings_fps.get_path()
	_settings_fps.focus_neighbor_top = _settings_vsync.get_path()
	_settings_fps.focus_neighbor_bottom = _settings_ui_scale.get_path()
	_settings_ui_scale.focus_neighbor_top = _settings_fps.get_path()
	_settings_ui_scale.focus_neighbor_bottom = _settings_sensitivity.get_path()
	_settings_sensitivity.focus_neighbor_top = _settings_ui_scale.get_path()
	_settings_sensitivity.focus_neighbor_bottom = _settings_invert.get_path()
	_settings_invert.focus_neighbor_top = _settings_sensitivity.get_path()
	_settings_invert.focus_neighbor_bottom = _settings_edge_scroll.get_path()
	_settings_edge_scroll.focus_neighbor_top = _settings_invert.get_path()
	_settings_edge_scroll.focus_neighbor_bottom = _settings_zoom_cursor.get_path()
	_settings_zoom_cursor.focus_neighbor_top = _settings_edge_scroll.get_path()
	_settings_zoom_cursor.focus_neighbor_bottom = _settings_color_mode.get_path()
	_settings_color_mode.focus_neighbor_top = _settings_zoom_cursor.get_path()
	_settings_color_mode.focus_neighbor_bottom = _settings_theme.get_path()
	_settings_theme.focus_neighbor_top = _settings_color_mode.get_path()
	# The disabled Autosave row is not a focus stop, so the ring skips it.
	_settings_theme.focus_neighbor_bottom = _settings_motion.get_path()
	_settings_motion.focus_neighbor_top = _settings_theme.get_path()
	_settings_motion.focus_neighbor_bottom = _settings_day_night.get_path()
	_settings_day_night.focus_neighbor_top = _settings_motion.get_path()
	_settings_day_night.focus_neighbor_bottom = _settings_weather_visuals.get_path()
	_settings_weather_visuals.focus_neighbor_top = _settings_day_night.get_path()
	_settings_weather_visuals.focus_neighbor_bottom = _settings_weather_affects_sim.get_path()
	_settings_weather_affects_sim.focus_neighbor_top = _settings_weather_visuals.get_path()
	_settings_weather_affects_sim.focus_neighbor_bottom = _settings_announcements.get_path()
	_settings_announcements.focus_neighbor_top = _settings_weather_affects_sim.get_path()
	_settings_announcements.focus_neighbor_bottom = _settings_verbosity.get_path()
	_settings_verbosity.focus_neighbor_top = _settings_announcements.get_path()
	var notification_controls: Array[Control] = []
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		if _settings_notification_rows.has(category):
			notification_controls.append(_settings_notification_rows[category])
	if not notification_controls.is_empty():
		_settings_verbosity.focus_neighbor_bottom = notification_controls[0].get_path()
		for index in notification_controls.size():
			var control: Control = notification_controls[index]
			control.focus_neighbor_top = (
				_settings_verbosity.get_path()
				if index == 0
				else notification_controls[index - 1].get_path()
			)
			control.focus_neighbor_bottom = (
				_settings_privacy.get_path()
				if index + 1 == notification_controls.size()
				else notification_controls[index + 1].get_path()
			)
		_settings_privacy.focus_neighbor_top = notification_controls[-1].get_path()
	else:
		_settings_verbosity.focus_neighbor_bottom = _settings_privacy.get_path()
		_settings_privacy.focus_neighbor_top = _settings_verbosity.get_path()
	_settings_privacy.focus_neighbor_bottom = _settings_movement.get_path()
	_settings_movement.focus_neighbor_top = _settings_privacy.get_path()
	_settings_movement.focus_neighbor_bottom = _settings_rebind.get_path()
	_settings_rebind.focus_neighbor_top = _settings_movement.get_path()
	_settings_rebind.focus_neighbor_bottom = _settings_actions.get_path()
	_settings_actions.focus_neighbor_top = _settings_rebind.get_path()
	_settings_actions.focus_neighbor_bottom = _settings_pad_actions.get_path()
	_settings_pad_actions.focus_neighbor_top = _settings_actions.get_path()
	_settings_pad_actions.focus_neighbor_bottom = _settings_copy_tsv.get_path()
	_settings_copy_tsv.focus_neighbor_top = _settings_pad_actions.get_path()
	_settings_copy_tsv.focus_neighbor_bottom = _settings_export.get_path()
	_settings_copy_tsv.focus_neighbor_left = _settings_export_tsv.get_path()
	_settings_copy_tsv.focus_neighbor_right = _settings_export_tsv.get_path()
	_settings_export_tsv.focus_neighbor_top = _settings_pad_actions.get_path()
	_settings_export_tsv.focus_neighbor_bottom = _settings_export.get_path()
	_settings_export_tsv.focus_neighbor_left = _settings_copy_tsv.get_path()
	_settings_export_tsv.focus_neighbor_right = _settings_copy_tsv.get_path()
	_settings_export.focus_neighbor_top = _settings_copy_tsv.get_path()
	_settings_export.focus_neighbor_bottom = _settings_keybind_copy_tsv.get_path()
	_settings_export.focus_neighbor_left = _settings_import.get_path()
	_settings_export.focus_neighbor_right = _settings_import.get_path()
	_settings_import.focus_neighbor_top = _settings_export_tsv.get_path()
	_settings_import.focus_neighbor_bottom = _settings_keybind_export_tsv.get_path()
	_settings_import.focus_neighbor_left = _settings_export.get_path()
	_settings_import.focus_neighbor_right = _settings_export.get_path()
	_settings_keybind_copy_tsv.focus_neighbor_top = _settings_export.get_path()
	_settings_keybind_copy_tsv.focus_neighbor_bottom = _settings_reference.get_path()
	_settings_keybind_copy_tsv.focus_neighbor_left = (
		_settings_keybind_export_tsv.get_path()
	)
	_settings_keybind_copy_tsv.focus_neighbor_right = (
		_settings_keybind_export_tsv.get_path()
	)
	_settings_keybind_export_tsv.focus_neighbor_top = _settings_import.get_path()
	_settings_keybind_export_tsv.focus_neighbor_bottom = (
		_settings_reference.get_path()
	)
	_settings_keybind_export_tsv.focus_neighbor_left = (
		_settings_keybind_copy_tsv.get_path()
	)
	_settings_keybind_export_tsv.focus_neighbor_right = (
		_settings_keybind_copy_tsv.get_path()
	)
	_settings_conflicts_copy_tsv.focus_neighbor_top = _settings_conflicts.get_path()
	_settings_conflicts_export_tsv.focus_neighbor_top = _settings_conflicts.get_path()
	_settings_conflicts_copy_tsv.focus_neighbor_left = (
		_settings_conflicts_export_tsv.get_path()
	)
	_settings_conflicts_copy_tsv.focus_neighbor_right = (
		_settings_conflicts_export_tsv.get_path()
	)
	_settings_conflicts_export_tsv.focus_neighbor_left = (
		_settings_conflicts_copy_tsv.get_path()
	)
	_settings_conflicts_export_tsv.focus_neighbor_right = (
		_settings_conflicts_copy_tsv.get_path()
	)
	_settings_reference.focus_neighbor_top = _settings_export.get_path()
	_settings_reference.focus_neighbor_bottom = _settings_transfer_export.get_path()
	_settings_transfer_export.focus_neighbor_top = _settings_reference.get_path()
	_settings_transfer_export.focus_neighbor_bottom = _settings_clear_thumbs.get_path()
	_settings_transfer_export.focus_neighbor_left = _settings_transfer_import.get_path()
	_settings_transfer_export.focus_neighbor_right = _settings_transfer_import.get_path()
	_settings_transfer_import.focus_neighbor_top = _settings_reference.get_path()
	_settings_transfer_import.focus_neighbor_bottom = _settings_clear_thumbs.get_path()
	_settings_transfer_import.focus_neighbor_left = _settings_transfer_export.get_path()
	_settings_transfer_import.focus_neighbor_right = _settings_transfer_export.get_path()
	_settings_clear_thumbs.focus_neighbor_top = _settings_transfer_export.get_path()
	_settings_clear_thumbs.focus_neighbor_bottom = _settings_reset.get_path()
	_settings_fps.focus_neighbor_bottom = _settings_cancel.get_path()
	_settings_cancel.focus_neighbor_top = _settings_reference.get_path()
	_settings_cancel.focus_neighbor_bottom = _settings_save.get_path()
	_settings_reset.focus_neighbor_top = _settings_clear_thumbs.get_path()
	_settings_reset.focus_neighbor_bottom = _settings_save.get_path()
	_settings_reset.focus_neighbor_left = _settings_cancel.get_path()
	_settings_reset.focus_neighbor_right = _settings_cancel.get_path()
	_settings_cancel.focus_neighbor_left = _settings_reset.get_path()
	_settings_cancel.focus_neighbor_right = _settings_save.get_path()
	_settings_save.focus_neighbor_top = _settings_cancel.get_path()
	_settings_save.focus_neighbor_bottom = _settings_search.get_path()
	_settings_save.focus_neighbor_left = _settings_reset.get_path()
	_settings_save.focus_neighbor_right = _settings_cancel.get_path()
	# Search sits above LanguageRow; both join the closed focus loop so
	# keyboard and D-pad reach them from the bottom buttons and wrap back.
	_settings_search.focus_neighbor_top = _settings_save.get_path()
	_settings_search.focus_neighbor_bottom = _settings_search_clear.get_path()
	_settings_search_clear.focus_neighbor_top = _settings_search.get_path()
	_settings_search_clear.focus_neighbor_bottom = _settings_language.get_path()
	_settings_language.focus_neighbor_top = _settings_search_clear.get_path()
	_settings_language.focus_neighbor_bottom = _language_copy_button.get_path()
	_settings_language.focus_neighbor_right = _language_copy_button.get_path()
	_language_copy_button.focus_neighbor_top = _settings_language.get_path()
	_language_copy_button.focus_neighbor_left = _settings_language.get_path()
	_language_copy_button.focus_neighbor_right = _language_export_button.get_path()
	_language_copy_button.focus_neighbor_bottom = _language_export_button.get_path()
	_language_export_button.focus_neighbor_top = _language_copy_button.get_path()
	_language_export_button.focus_neighbor_left = _language_copy_button.get_path()
	_language_export_button.focus_neighbor_bottom = _settings_slider.get_path()
	_settings_slider.focus_neighbor_top = _language_export_button.get_path()
	var previous_action_control: Control = _settings_actions
	for index in InputBindings.ACTION_SET.size():
		var action := str(InputBindings.ACTION_SET[index])
		var key_button: Button = _action_buttons[action]
		key_button.focus_neighbor_top = previous_action_control.get_path()
		previous_action_control = key_button
		if index + 1 < InputBindings.ACTION_SET.size():
			var next_action := str(InputBindings.ACTION_SET[index + 1])
			key_button.focus_neighbor_bottom = (_action_buttons[next_action] as Button).get_path()
		else:
			key_button.focus_neighbor_bottom = _actions_reset.get_path()
	_actions_reset.focus_neighbor_top = (
		_action_buttons[InputBindings.ACTION_SET[InputBindings.ACTION_SET.size() - 1]] as Button
	).get_path()
	_actions_reset.focus_neighbor_bottom = _settings_reference.get_path()
	_action_buttons[InputBindings.ACTION_SET[0]].focus_neighbor_top = _settings_actions.get_path()
	var previous_pad_control: Control = _settings_pad_actions
	for index in InputBindings.PAD_ACTION_SET.size():
		var pad_action := str(InputBindings.PAD_ACTION_SET[index])
		var pad_key_button: Button = _pad_action_buttons[pad_action]
		pad_key_button.focus_neighbor_top = previous_pad_control.get_path()
		previous_pad_control = pad_key_button
		if index + 1 < InputBindings.PAD_ACTION_SET.size():
			var next_pad := str(InputBindings.PAD_ACTION_SET[index + 1])
			pad_key_button.focus_neighbor_bottom = (_pad_action_buttons[next_pad] as Button).get_path()
		else:
			pad_key_button.focus_neighbor_bottom = _pad_actions_reset.get_path()
	_pad_actions_reset.focus_neighbor_top = (
		_pad_action_buttons[InputBindings.PAD_ACTION_SET[InputBindings.PAD_ACTION_SET.size() - 1]] as Button
	).get_path()
	_pad_actions_reset.focus_neighbor_bottom = _settings_reference.get_path()
	_pad_action_buttons[InputBindings.PAD_ACTION_SET[0]].focus_neighbor_top = _settings_pad_actions.get_path()

	# Reuse the world's read-only controls reference. Opening it from the menu
	# works with no city loaded; closing it hands focus back to its button.
	_controls_help = ControlsHelpScene.instantiate()
	_controls_help.name = "ControlsHelp"
	add_child(_controls_help)
	_controls_help.configure(_i18n)
	_controls_help_root = _controls_help.get_node_or_null("ControlsRoot")
	if _controls_help_root != null:
		_controls_help_root.visibility_changed.connect(_on_controls_help_visibility)

	# Option text is a real audited pair (`main_menu.settings.option`). Explicit
	# overrides keep the colour identical to the dark-theme default while making
	# the widget read the same constant as `contrast_audit.gd`.
	for option in [
		_settings_language, _settings_window, _settings_vsync, _settings_fps,
		_settings_ui_scale, _settings_invert, _settings_color_mode,
		_settings_theme, _settings_sound_cues,
		_settings_edge_scroll, _settings_zoom_cursor,
		_settings_autosave, _settings_motion, _settings_movement,
		_settings_announcements,
	]:
		Design.set_color_role(option, "font_color", "text")
		Design.set_color_role(option, "font_hover_color", "text")
		Design.set_color_role(option, "font_focus_color", "text")
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		if not _settings_notification_rows.has(category):
			continue
		var notification_option: OptionButton = _settings_notification_rows[category]
		Design.set_color_role(notification_option, "font_color", "text")
		Design.set_color_role(notification_option, "font_hover_color", "text")
		Design.set_color_role(notification_option, "font_focus_color", "text")
	# Original slider top points at cancel in the shipped wiring; the search
	# loop above now enters the slider through LanguageRow. Keep the cancel
	# top neighbor unchanged so the reset/cancel/save row behaves as before.
	_build_settings_search_entries()
	_build_import_picker_overlay()
	_build_settings_import_confirm_overlay()


## Register every searchable settings row in column order. Each entry owns the
## controls that hide together and the raw ids/group aliases that complement
## the live localized labels, option texts, and accessibility descriptions.
func _build_settings_search_entries() -> void:
	_settings_search_entries.clear()
	_register_settings_search_entry(
		"language", ["LanguageRow"],
		["language", "locale", "sprache", "language row"], "language"
	)
	_register_settings_search_entry(
		"language_packs_tsv", ["LanguageExportActionsRow"],
		["language", "pack", "packs", "copy", "export", "tsv", "clipboard"],
		"language"
	)
	(_settings_search_entries[-1] as Dictionary)["counted"] = false
	_register_settings_search_entry(
		"volume", ["VolumeRow", "VolumeSlider"],
		["audio", "sound", "volume", "master", "loudness", "volume slider"],
		"audio"
	)
	_register_settings_search_entry(
		"mute", ["Mute"],
		["audio", "sound", "mute", "silent", "stumm"], "audio"
	)
	_register_settings_search_entry(
		"sound_cues", ["SoundCuesRow"],
		["audio", "sound cues", "sound_cues", "cue", "effects", "sfx"],
		"audio"
	)
	_register_settings_search_entry(
		"sound_cue_volume", ["SoundCueVolumeRow", "SoundCueVolumeSlider"],
		["audio", "sound cue volume", "sound_cue_volume", "cue volume", "sfx volume"],
		"audio"
	)
	_register_settings_search_entry(
		"window", ["WindowRow"],
		["display", "video", "window", "window mode", "window_mode", "fullscreen", "borderless"],
		"display"
	)
	_register_settings_search_entry(
		"vsync", ["VsyncRow"],
		["display", "video", "vsync", "vertical sync", "sync"], "display"
	)
	_register_settings_search_entry(
		"fps", ["FpsRow"],
		["display", "video", "fps", "fps cap", "fps_cap", "frame rate", "framerate"],
		"display"
	)
	_register_settings_search_entry(
		"ui_scale", ["UiScaleRow"],
		["display", "ui", "scale", "ui_scale", "interface scale", "hud scale"],
		"display"
	)
	_register_settings_search_entry(
		"sensitivity", ["SensitivityRow"],
		["input", "camera", "mouse", "sensitivity", "look", "aim"], "camera"
	)
	_register_settings_search_entry(
		"invert_y", ["InvertYRow"],
		["input", "camera", "invert", "invert_y", "y axis", "mouse"], "camera"
	)
	_register_settings_search_entry(
		"camera_edge_scroll", ["CameraEdgeScrollRow"],
		["input", "camera", "edge scroll", "camera_edge_scroll", "pan", "pointer"],
		"camera"
	)
	_register_settings_search_entry(
		"camera_zoom_to_cursor", ["CameraZoomCursorRow"],
		["input", "camera", "zoom to cursor", "camera_zoom_to_cursor", "zoom", "pointer"],
		"camera"
	)
	_register_settings_search_entry(
		"color_mode", ["ColorModeRow"],
		["accessibility", "color", "colour", "contrast", "colorblind", "color mode", "color_mode"],
		"accessibility"
	)
	_register_settings_search_entry(
		"theme", ["ThemeRow"],
		["accessibility", "theme", "ui_theme", "dark", "light", "appearance", "color scheme"],
		"accessibility"
	)
	_register_settings_search_entry(
		"autosave", ["AutosaveRow", "AutosaveNote"],
		["gameplay", "save", "autosave", "auto save", "autosave_seconds", "world only"],
		"gameplay"
	)
	_register_settings_search_entry(
		"reduced_motion", ["ReducedMotionRow"],
		["accessibility", "motion", "animation", "reduced motion", "reduced_motion", "camera"],
		"accessibility"
	)
	_register_settings_search_entry(
		"day_night", ["DayNightRow"],
		["gameplay", "visual", "day night", "day_night", "sun", "cycle"],
		"gameplay"
	)
	_register_settings_search_entry(
		"weather_visuals", ["WeatherVisualsRow"],
		["gameplay", "weather", "rain", "snow", "visuals", "weather_visuals"],
		"gameplay"
	)
	_register_settings_search_entry(
		"weather_affects_sim", ["WeatherAffectsSimRow"],
		["gameplay", "weather", "simulation", "weather_affects_sim", "rain", "snow", "winter"],
		"gameplay"
	)
	_register_settings_search_entry(
		"toast_announcements", ["ToastAnnouncementsRow"],
		["accessibility", "toast", "announcements", "screen reader", "toast_announcements", "reader"],
		"accessibility"
	)
	_register_settings_search_entry(
		"toast_verbosity", ["ToastVerbosityRow"],
		["accessibility", "toast", "verbosity", "toast_verbosity", "announcements"],
		"accessibility"
	)
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		_register_settings_search_entry(
			"notification_" + str(category),
			["Notification" + str(category).capitalize() + "Row"],
			["notifications", "notification", "category", str(category)],
			"notifications"
		)
	_register_settings_search_entry(
		"privacy", ["PrivacyRow", "PrivacyNotice"],
		["privacy", "crash reports", "crash_reports", "crash", "consent", "reports", "telemetry"],
		"privacy"
	)
	_register_settings_search_entry(
		"movement", ["MovementRow"],
		["controls", "movement", "keys", "scheme", "movement keys", "wasd", "arrows"],
		"controls"
	)
	_register_settings_search_entry(
		"rebind", ["RebindRow"],
		["controls", "movement", "rebind", "bind", "keys", "rebind movement", "RebindMovement"],
		"controls"
	)
	_register_settings_search_entry(
		"rebind_actions", ["RebindActionsRow"],
		["controls", "rebind", "actions", "keybinds", "key bindings", "RebindActions"],
		"controls"
	)
	_register_settings_search_entry(
		"rebind_pad_actions", ["RebindPadActionsRow"],
		["controls", "rebind", "gamepad", "pad", "controller", "actions", "buttons", "RebindPadActions"],
		"controls"
	)
	_register_settings_search_entry(
		"keybind_profiles", ["KeybindProfilesRow"],
		["controls", "keybinds", "profiles", "export", "import", "backup", "restore",
			"KeybindExport", "KeybindImport", "profile"],
		"controls"
	)
	_register_settings_search_entry(
		"keybind_profiles_tsv", ["KeybindProfilesExportRow"],
		["controls", "keybinds", "profiles", "copy", "export", "tsv", "table",
			"clipboard", "KeybindProfilesCopyTSV", "KeybindProfilesExportTSV"],
		"controls"
	)
	(_settings_search_entries[-1] as Dictionary)["counted"] = false
	_register_settings_search_entry(
		"conflicts", ["KeybindConflictsRow"],
		["controls", "conflicts", "keybind", "conflict", "reset", "copy",
			"export", "tsv", "KeybindConflicts", "KeybindConflictsExportRow"],
		"controls"
	)
	_register_settings_search_entry(
		"controls_reference", ["ControlsReferenceRow"],
		["controls", "reference", "help", "keys", "controls reference", "ControlsReference", "shortcuts"],
		"controls"
	)
	_register_settings_search_entry(
		"clear_thumbs", ["SettingsMaintenance"],
		["maintenance", "clear", "thumbnails", "previews", "cache", "SettingsClearThumbs", "clear thumbs"],
		"maintenance"
	)
	# Settings export/import is a secondary maintenance action. It is
	# searchable (so filtering never strands focused controls) but not counted
	# in the settings total, which tracks individual persisted setting rows.
	_register_settings_search_entry(
		"settings_profiles", ["SettingsProfilesRow"],
		["settings", "profile", "backup", "restore", "export", "import", "json", "checksum"],
		"maintenance"
	)
	(_settings_search_entries[-1] as Dictionary)["counted"] = false
	_register_settings_search_entry(
		"settings_tsv", ["SettingsExportActionsRow"],
		["settings", "copy", "export", "tsv", "clipboard", "backup", "table"],
		"maintenance"
	)
	(_settings_search_entries[-1] as Dictionary)["counted"] = false


func _register_settings_search_entry(
	entry_id: String, control_names: Array, keywords: Array, group: String
) -> void:
	var controls: Array = []
	for node_name in control_names:
		var node := _settings_overlay.find_child(str(node_name), true, false)
		if node is Control:
			controls.append(node)
	_settings_search_entries.append({
		"id": entry_id,
		"controls": controls,
		"keywords": PackedStringArray(keywords),
		"group": group,
		"counted": true,
		"available": true,
	})


func _settings_search_entry_available(entry: Dictionary) -> bool:
	if str(entry.get("id", "")) == "conflicts":
		return _settings_conflicts_available
	return bool(entry.get("available", true))


func _settings_search_entry_matches(entry: Dictionary, query: String) -> bool:
	return _settings_search_haystack(entry).contains(query)


## Everything a player can see or hear for a row: live localized labels,
## option names, button labels, accessibility names/descriptions, raw ids, and
## the localized group heading aliases.
func _settings_search_haystack(entry: Dictionary) -> String:
	var parts := PackedStringArray()
	for keyword in entry.get("keywords", PackedStringArray()):
		parts.append(str(keyword))
	var group_id := str(entry.get("group", ""))
	if not group_id.is_empty():
		parts.append(group_id)
		var group_key := "base.ui.menu.settings.search.group." + group_id
		if _i18n.has_key(group_key, _i18n.locale()):
			parts.append(_i18n.t(group_key))
	var entry_id := str(entry.get("id", ""))
	if entry_id == "rebind_actions":
		for action in InputBindings.ACTION_SET:
			parts.append(str(action))
			parts.append(_action_label(str(action)))
	elif entry_id == "rebind_pad_actions":
		for action in InputBindings.PAD_ACTION_SET:
			parts.append(str(action))
			parts.append(_pad_action_label(str(action)))
	for control in entry.get("controls", []):
		_collect_settings_search_text(control, parts)
	return "\n".join(parts).to_lower()


func _collect_settings_search_text(node, parts: PackedStringArray) -> void:
	if node == null:
		return
	if node is Control:
		var control := node as Control
		parts.append(str(control.name))
		if control is Label:
			parts.append((control as Label).text)
		if control is Button:
			parts.append((control as Button).text)
			if control is OptionButton:
				var option := control as OptionButton
				for index in option.item_count:
					parts.append(option.get_item_text(index))
		parts.append(control.accessibility_name)
		parts.append(control.accessibility_description)
	for child in node.get_children():
		_collect_settings_search_text(child, parts)


func _on_settings_search_changed(text: String) -> void:
	_settings_search_query = text
	_apply_settings_search()
	if _settings_search != null and _settings_search.has_focus():
		_ring_target = _settings_search
		_update_focus_ring()


func _on_settings_search_clear_pressed() -> void:
	if _settings_search != null:
		_settings_search.text = ""
	_settings_search_query = ""
	_apply_settings_search()
	_focus_settings_search()


func _focus_settings_search(grab := true) -> void:
	if _settings_search == null:
		return
	if grab:
		_settings_search.grab_focus()
	_ring_target = _settings_search
	_update_focus_ring()
	call_deferred("_update_focus_ring")


func _reset_settings_search_state() -> void:
	_settings_search_query = ""
	_settings_search_active = false
	_settings_search_shown = 0
	_settings_search_total = 0
	if _settings_search != null:
		_settings_search.text = ""
	if not _settings_focus_baseline.is_empty():
		_restore_settings_focus_baseline()
	if _settings_search_status != null:
		_settings_search_status.visible = false
		_settings_search_status.text = ""
	if _settings_search_no_match != null:
		_settings_search_no_match.visible = false
		_settings_search_no_match.text = ""
	if _settings_overlay != null:
		_apply_settings_search()


func _refresh_settings_search_locale() -> void:
	if _settings_search == null or _i18n == null:
		return
	_settings_search_label.text = _i18n.t("base.ui.menu.settings.search.label")
	_settings_search.placeholder_text = _i18n.t(
		"base.ui.menu.settings.search.placeholder"
	)
	_settings_search_clear.text = _i18n.t("base.ui.menu.settings.search.clear")
	_apply_settings_search()


func _settings_search_announcement_text() -> String:
	if _settings_search_active:
		if _settings_search_shown == 0:
			return _i18n.t(
				"base.ui.menu.settings.search.a11y.no_match",
				{"query": _settings_search_query.strip_edges()}
			)
		return _i18n.t(
			"base.ui.menu.settings.search.a11y.count",
			{
				"shown": _i18n.format_int(_settings_search_shown),
				"total": _i18n.format_int(_settings_search_total),
			}
		)
	return _i18n.t(
		"base.ui.menu.settings.search.a11y.count",
		{
			"shown": _i18n.format_int(_settings_search_total),
			"total": _i18n.format_int(_settings_search_total),
		}
	)


func _refresh_settings_search_a11y() -> void:
	if _settings_search == null or _i18n == null:
		return
	var live_name: String = _i18n.t("base.ui.menu.settings.search.a11y.live")
	var announcement := _settings_search_announcement_text()
	_a11y_set(
		_settings_search_label,
		_i18n.t("base.ui.menu.settings.search.a11y.label"),
		_i18n.t("base.ui.menu.settings.search.a11y.hint")
	)
	_a11y_set(
		_settings_search,
		_i18n.t("base.ui.menu.settings.search.a11y.label"),
		_i18n.t("base.ui.menu.settings.search.a11y.hint")
	)
	_a11y_set(
		_settings_search_clear,
		_i18n.t("base.ui.menu.settings.search.clear"),
		_i18n.t("base.ui.menu.settings.search.a11y.clear_hint")
	)
	_a11y_set(_settings_search_live, live_name, announcement)
	if _settings_search_live != null:
		_settings_search_live.accessibility_live = A11Y_LIVE_POLITE
	_a11y_set(
		_settings_search_status,
		live_name,
		_settings_search_status.text
			if _settings_search_active
			else announcement
	)
	_a11y_set(
		_settings_search_no_match,
		live_name,
		_settings_search_no_match.text
			if _settings_search_active and _settings_search_shown == 0
			else announcement
	)


## Recompute row visibility and the closed focus loop for the trimmed query.
## It only reads control state and localized metadata: no setting is applied,
## saved, or reset.
func _apply_settings_search() -> void:
	if _settings_overlay == null or _settings_search == null:
		return
	var query := _settings_search_query.strip_edges().to_lower()
	var active := not query.is_empty()
	var was_active := _settings_search_active
	if active and not was_active:
		_capture_settings_focus_baseline()
	var shown := 0
	var total := 0
	var notification_matched := false
	_settings_search_matched.clear()
	for entry in _settings_search_entries:
		var entry_id := str(entry.get("id", ""))
		var available := _settings_search_entry_available(entry)
		var counted := bool(entry.get("counted", true))
		if counted and available:
			total += 1
		var matched := true
		if active:
			matched = available and _settings_search_entry_matches(entry, query)
		_settings_search_matched[entry_id] = matched
		if counted and available and matched:
			shown += 1
		if active and available and matched \
				and str(entry.get("group", "")) == "notifications":
			notification_matched = true
		for control in entry.get("controls", []):
			if control == null or not is_instance_valid(control):
				continue
			var row_control := control as Control
			row_control.visible = (available and matched) if active else available
	if _settings_notifications_section != null:
		_settings_notifications_section.visible = (not active) or notification_matched
	var actions_matched := bool(_settings_search_matched.get("rebind_actions", true))
	var pad_matched := bool(_settings_search_matched.get("rebind_pad_actions", true))
	var conflicts_matched := bool(_settings_search_matched.get("conflicts", true))
	if _actions_panel != null:
		_actions_panel.visible = _settings_actions_panel_open and (
			not active or actions_matched
		)
	if _pad_actions_panel != null:
		_pad_actions_panel.visible = _settings_pad_actions_panel_open and (
			not active or pad_matched
		)
	if _conflicts_panel != null:
		_conflicts_panel.visible = (
			_conflicts_open
			and _settings_conflicts_available
			and (not active or conflicts_matched)
		)
	if _settings_conflicts_export_row != null:
		_settings_conflicts_export_row.visible = (
			_conflicts_open
			and _settings_conflicts_available
			and (not active or conflicts_matched)
		)
	if _conflicts_sort_row != null:
		_conflicts_sort_row.visible = (
			_conflicts_open
			and _settings_conflicts_available
			and (not active or conflicts_matched)
		)
	_settings_search_active = active
	_settings_search_shown = shown
	_settings_search_total = total
	if _settings_search_status != null:
		_settings_search_status.visible = active
		if active:
			_settings_search_status.text = _i18n.t(
				"base.ui.menu.settings.search.count",
				{
					"shown": _i18n.format_int(shown),
					"total": _i18n.format_int(total),
				}
			)
		else:
			_settings_search_status.text = ""
	if _settings_search_no_match != null:
		var empty := active and shown == 0
		_settings_search_no_match.visible = empty
		if empty:
			_settings_search_no_match.text = _i18n.t(
				"base.ui.menu.settings.search.no_match",
				{"query": _settings_search_query.strip_edges()}
			)
		else:
			_settings_search_no_match.text = ""
	_refresh_settings_search_a11y()
	if active:
		_wire_settings_search_focus()
	elif was_active:
		_restore_settings_focus_baseline()
	_ensure_settings_search_focus()
	_update_focus_ring()
	call_deferred("_update_focus_ring")


func _ensure_settings_search_focus() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	if _settings_panel == null:
		return
	var owner := get_viewport().gui_get_focus_owner()
	var owner_visible := (
		owner is Control
		and _settings_panel.is_ancestor_of(owner as Node)
		and (owner as Control).is_visible_in_tree()
	)
	if not owner_visible:
		if _settings_search != null and _settings_search.is_visible_in_tree():
			_ring_target = _settings_search
			_settings_search.grab_focus()
		elif _settings_slider != null and _settings_slider.is_visible_in_tree():
			_ring_target = _settings_slider
			_settings_slider.grab_focus()
		_update_focus_ring()
		return
	if _ring_target == null or not is_instance_valid(_ring_target) \
			or not _ring_target.is_visible_in_tree():
		_ring_target = owner as Control
		_update_focus_ring()


func _collect_settings_focusable(node: Node, out: Array) -> void:
	if node is Control:
		var control := node as Control
		if control.focus_mode == Control.FOCUS_ALL:
			out.append(control)
	for child in node.get_children():
		_collect_settings_focusable(child, out)


func _collect_visible_settings_focusable(node: Node, out: Array) -> void:
	if node is Control:
		var control := node as Control
		if control.focus_mode == Control.FOCUS_ALL \
				and control.is_visible_in_tree() \
				and not (control is BaseButton and (control as BaseButton).disabled):
			out.append(control)
	for child in node.get_children():
		_collect_visible_settings_focusable(child, out)


func _capture_settings_focus_baseline() -> void:
	if _settings_panel == null:
		return
	_settings_focus_baseline.clear()
	var controls: Array = []
	_collect_settings_focusable(_settings_panel, controls)
	for control in controls:
		var node := control as Control
		_settings_focus_baseline[node] = {
			"top": str(node.focus_neighbor_top),
			"bottom": str(node.focus_neighbor_bottom),
			"left": str(node.focus_neighbor_left),
			"right": str(node.focus_neighbor_right),
			"next": str(node.focus_next),
			"previous": str(node.focus_previous),
		}


func _restore_settings_focus_baseline() -> void:
	for node in _settings_focus_baseline.keys():
		if not is_instance_valid(node):
			continue
		var control := node as Control
		var paths: Dictionary = _settings_focus_baseline[node]
		control.focus_neighbor_top = NodePath(str(paths["top"]))
		control.focus_neighbor_bottom = NodePath(str(paths["bottom"]))
		control.focus_neighbor_left = NodePath(str(paths["left"]))
		control.focus_neighbor_right = NodePath(str(paths["right"]))
		control.focus_next = NodePath(str(paths["next"]))
		control.focus_previous = NodePath(str(paths["previous"]))
	_settings_focus_baseline.clear()


func _wire_settings_search_focus() -> void:
	if _settings_panel == null:
		return
	var controls: Array = []
	_collect_visible_settings_focusable(_settings_panel, controls)
	var count := controls.size()
	if count == 0:
		return
	for index in count:
		var control := controls[index] as Control
		var previous := controls[(index - 1 + count) % count] as Control
		var next := controls[(index + 1) % count] as Control
		control.focus_neighbor_top = previous.get_path()
		control.focus_neighbor_bottom = next.get_path()
		control.focus_next = next.get_path()
		control.focus_previous = previous.get_path()
		for prop in ["focus_neighbor_left", "focus_neighbor_right"]:
			var path_text := str(control.get(prop))
			if path_text.is_empty():
				continue
			var target := control.get_node_or_null(NodePath(path_text))
			if not (target is Control) or not controls.has(target):
				control.set(prop, control.get_path())


## Deterministic model for `--settings-search-smoke`.
func _settings_search_visible_ids() -> Array:
	var ids: Array = []
	for entry in _settings_search_entries:
		if not _settings_search_entry_available(entry):
			continue
		if not bool(entry.get("counted", true)):
			continue
		var visible := false
		for control in entry.get("controls", []):
			if control != null and is_instance_valid(control) \
					and (control as Control).visible:
				visible = true
				break
		if visible:
			ids.append(str(entry.get("id", "")))
	return ids


## Generic search coverage audit for `--settings-search-smoke` (docs/102).
## Every modeled MenuSettings row must be reachable through its own displayed
## label, every registered row must find itself through its own row text, and
## every row container in the Settings column must be indexed or explicit
## chrome. A modeled row with no control here must explain where it lives.
func _settings_search_coverage(phase: String) -> Dictionary:
	var problems := PackedStringArray()
	var modeled := 0
	var findable := 0
	var panel_owned := 0
	var no_match := false
	var cleared := false
	if _settings_overlay == null or _settings_search == null or _i18n == null:
		problems.append(phase + ":overlay_missing")
		return {
			"problems": problems, "modeled": 0, "findable": 0,
			"panel_owned": 0, "entries": 0,
			"no_match": false, "clear": false,
		}
	_on_settings_search_clear_pressed()
	var baseline := _settings_search_visible_ids()
	var row_controls: Array = []
	# 1. Modeled MenuSettings rows: a row shown in this overlay must survive
	#    searching its own localized label and be owned by a matched entry; a
	#    row owned by another panel must say so through its export reason
	#    instead of silently disappearing.
	for descriptor in MenuSettings.SETTINGS_EXPORT_ROWS:
		modeled += 1
		var row_key := str(descriptor.get("key", ""))
		var label := str(_i18n.t(str(descriptor.get("label_key", ""))))
		var label_control := _settings_search_find_text_control(
			_settings_overlay, label
		)
		if label_control == null:
			panel_owned += 1
			if str(descriptor.get("reason_key", "")).is_empty():
				problems.append(phase + ":unplaced:" + row_key)
			continue
		row_controls.append(label_control)
		_settings_search_set_for_smoke(label)
		if label_control.is_visible_in_tree() \
				and _settings_search_control_matched(label_control):
			findable += 1
		else:
			problems.append(phase + ":unreachable:" + row_key)
	# 2. Every registered row finds itself through each of its own row texts,
	#    so an entry with no controls or no label cannot pass.
	for entry in _settings_search_entries:
		var entry_id := str(entry.get("id", ""))
		if not _settings_search_entry_available(entry):
			continue
		var primary: Control = null
		for control in entry.get("controls", []):
			if control is Control and is_instance_valid(control):
				primary = control as Control
				break
		if primary == null:
			problems.append(phase + ":no_control:" + entry_id)
			continue
		var texts := _settings_search_own_texts(primary)
		if texts.is_empty():
			problems.append(phase + ":no_label:" + entry_id)
			continue
		for text in texts:
			_settings_search_set_for_smoke(text)
			if not primary.is_visible_in_tree():
				problems.append(phase + ":self:" + entry_id + ":" + text)
	# 3. Every direct row container is indexed or explicit chrome, so adding a
	#    row without a search entry fails here.
	var column := _settings_search_column()
	if column == null:
		problems.append(phase + ":column_missing")
	else:
		var chrome := [
			"SettingsTitle", "SettingsBody", "SettingsSearchRow",
			"SettingsSearchStatus", "SettingsSearchNoMatch",
			"NotificationsSection", "KeybindConflictsExportRow", "ActionsPanel",
			"PadActionsPanel", "ConflictsSortRow", "ConflictsPanel", "CaptureHint",
			"SettingsStatus", "SettingsButtons",
		]
		for child in column.get_children():
			if not (child is Control) or chrome.has(str(child.name)):
				continue
			if not _settings_search_covers_control(child as Control):
				problems.append(phase + ":unindexed:" + str(child.name))
	# 4. No-match hides every modeled row and stays distinct; Clear restores
	#    them and the complete baseline.
	_settings_search_set_for_smoke("zzzz-no-match")
	no_match = (
		_settings_search_visible_ids().is_empty()
		and _settings_search_no_match != null
		and _settings_search_no_match.is_visible_in_tree()
	)
	if not no_match:
		problems.append(phase + ":no_match")
	for control in row_controls:
		if (control as Control).is_visible_in_tree():
			problems.append(phase + ":leaked:" + str((control as Control).name))
	_on_settings_search_clear_pressed()
	cleared = (
		_settings_search.text == ""
		and _settings_search_query == ""
		and _settings_search_visible_ids() == baseline
	)
	for control in row_controls:
		if not (control as Control).is_visible_in_tree():
			cleared = false
			problems.append(phase + ":lost:" + str((control as Control).name))
	if not cleared:
		problems.append(phase + ":clear")
	return {
		"problems": problems, "modeled": modeled,
		"findable": findable, "panel_owned": panel_owned,
		"entries": _settings_search_entries.size(),
		"no_match": no_match, "clear": cleared,
	}


## First Label or non-option Button under `node` whose caption is exactly
## `text`, used to prove a modeled row's own label is visible after searching.
func _settings_search_find_text_control(node: Node, text: String) -> Control:
	if node is Label and (node as Label).text == text:
		return node as Control
	if node is Button and not (node is OptionButton) \
			and (node as Button).text == text:
		return node as Control
	for child in node.get_children():
		var found := _settings_search_find_text_control(child, text)
		if found != null:
			return found
	return null


## Row text that belongs to the row itself: visible label and button captions,
## never option item names.
func _settings_search_own_texts(node: Node) -> PackedStringArray:
	var texts := PackedStringArray()
	_collect_settings_search_own_texts(node, texts)
	return texts


func _collect_settings_search_own_texts(
	node: Node, texts: PackedStringArray
) -> void:
	if node == null:
		return
	var text := ""
	if node is Label:
		text = (node as Label).text
	elif node is Button and not (node is OptionButton):
		text = (node as Button).text
	text = text.strip_edges()
	if not text.is_empty() and not texts.has(text):
		texts.append(text)
	for child in node.get_children():
		_collect_settings_search_own_texts(child, texts)


## True when a currently matched entry owns `control` or one of its ancestors.
func _settings_search_control_matched(control: Control) -> bool:
	for entry in _settings_search_entries:
		var entry_id := str(entry.get("id", ""))
		if not bool(_settings_search_matched.get(entry_id, false)):
			continue
		for registered in entry.get("controls", []):
			if not (registered is Control):
				continue
			if registered == control \
					or (registered as Control).is_ancestor_of(control):
				return true
	return false


## True when `control` is a registered row or sits inside one.
func _settings_search_covers_control(control: Control) -> bool:
	for entry in _settings_search_entries:
		for registered in entry.get("controls", []):
			if not (registered is Control):
				continue
			if registered == control \
					or (registered as Control).is_ancestor_of(control):
				return true
	return false


## The Settings column that holds every row, found from the search row.
func _settings_search_column() -> Node:
	if _settings_overlay == null:
		return null
	var search_row := _settings_overlay.find_child(
		"SettingsSearchRow", true, false
	)
	return search_row.get_parent() if search_row != null else null


func settings_search_snapshot() -> Dictionary:
	return {
		"query": _settings_search_query,
		"active": _settings_search_active,
		"shown": _settings_search_shown,
		"total": _settings_search_total,
		"status": _settings_search_status.text if _settings_search_status != null else "",
		"status_visible": _settings_search_status != null and _settings_search_status.visible,
		"no_match": _settings_search_no_match.text if _settings_search_no_match != null else "",
		"no_match_visible": _settings_search_no_match != null and _settings_search_no_match.visible,
		"live": _settings_search_live.accessibility_description if _settings_search_live != null else "",
		"live_mode": _a11y_live_name(_settings_search_live),
		"clear_text": _settings_search_clear.text if _settings_search_clear != null else "",
		"focus": _settings_search.has_focus() if _settings_search != null else false,
		"visible_ids": _settings_search_visible_ids(),
		"notifications_heading": _settings_notifications_section != null \
			and _settings_notifications_section.visible,
		"search_a11y_name": _settings_search.accessibility_name if _settings_search != null else "",
		"search_a11y_desc": _settings_search.accessibility_description if _settings_search != null else "",
		"clear_a11y_name": _settings_search_clear.accessibility_name if _settings_search_clear != null else "",
		"clear_a11y_desc": _settings_search_clear.accessibility_description if _settings_search_clear != null else "",
	}


## Modal picker layered over the Settings overlay. It lives inside the
## settings overlay so closing Settings always closes it too.
func _build_import_picker_overlay() -> void:
	_import_picker_overlay = Control.new()
	_import_picker_overlay.name = "KeybindImportPicker"
	_import_picker_overlay.visible = false
	_import_picker_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_import_picker_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_overlay.add_child(_import_picker_overlay)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_import_picker_overlay.add_child(dim)

	var center := MarginContainer.new()
	center.name = "PickerCenter"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.add_theme_constant_override("margin_left", Design.SPACE_XL)
	center.add_theme_constant_override("margin_top", Design.SPACE_XL)
	center.add_theme_constant_override("margin_right", Design.SPACE_XL)
	center.add_theme_constant_override("margin_bottom", Design.SPACE_XL)
	_import_picker_overlay.add_child(center)

	var scroll := ScrollContainer.new()
	scroll.name = "KeybindImportPickerScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.add_child(scroll)

	var panel := PanelContainer.new()
	panel.name = "KeybindImportPickerPanel"
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	panel.add_theme_stylebox_override("panel", Design.modal())
	scroll.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_top", Design.SPACE_XL)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_bottom", 22)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	margin.add_child(column)

	_import_picker_title = Label.new()
	_import_picker_title.name = "KeybindImportTitle"
	_import_picker_title.add_theme_font_size_override(
		"font_size", Design.TYPE_HEADING
	)
	Design.set_color_role(_import_picker_title, "font_color", "text")
	column.add_child(_import_picker_title)

	_import_picker_body = Label.new()
	_import_picker_body.name = "KeybindImportBody"
	_import_picker_body.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_import_picker_body.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_import_picker_body, "font_color", "text_muted")
	_import_picker_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_import_picker_body)

	_import_picker_list = VBoxContainer.new()
	_import_picker_list.name = "KeybindImportList"
	_import_picker_list.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_import_picker_list.add_theme_constant_override("separation", 6)
	column.add_child(_import_picker_list)

	_import_picker_status = Label.new()
	_import_picker_status.name = "KeybindImportStatus"
	_import_picker_status.custom_minimum_size = Vector2(SETTINGS_WIDTH, 18)
	_import_picker_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_import_picker_status, "font_color", "text_muted")
	_import_picker_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_import_picker_status)

	var buttons_row := HBoxContainer.new()
	buttons_row.name = "KeybindImportButtons"
	buttons_row.alignment = BoxContainer.ALIGNMENT_END
	column.add_child(buttons_row)

	_import_picker_cancel = _settings_button("KeybindImportCancel")
	_import_picker_cancel.custom_minimum_size = Vector2(140, 40)
	_import_picker_cancel.pressed.connect(_on_import_picker_cancel_pressed)
	buttons_row.add_child(_import_picker_cancel)


## Cancel-first confirmation for a validated settings import. It lives inside
## the Settings overlay so closing Settings closes it too. Nothing is applied
## until Confirm; Cancel, Esc, or pad B restores focus to Import settings.
func _build_settings_import_confirm_overlay() -> void:
	_settings_import_confirm_overlay = Control.new()
	_settings_import_confirm_overlay.name = "SettingsImportConfirmOverlay"
	_settings_import_confirm_overlay.visible = false
	_settings_import_confirm_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_settings_import_confirm_overlay.set_anchors_and_offsets_preset(
		Control.PRESET_FULL_RECT
	)
	_settings_overlay.add_child(_settings_import_confirm_overlay)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_import_confirm_overlay.add_child(dim)

	var center := MarginContainer.new()
	center.name = "ConfirmCenter"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.add_theme_constant_override("margin_left", 24)
	center.add_theme_constant_override("margin_top", 24)
	center.add_theme_constant_override("margin_right", 24)
	center.add_theme_constant_override("margin_bottom", 24)
	_settings_import_confirm_overlay.add_child(center)

	var scroll := ScrollContainer.new()
	scroll.name = "SettingsImportConfirmScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.add_child(scroll)

	var panel := PanelContainer.new()
	panel.name = "SettingsImportConfirmPanel"
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	Design.set_style_role(panel, "panel", _panel_style.bind(Design.RADIUS_MODAL))
	scroll.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_bottom", 22)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	margin.add_child(column)

	_settings_import_confirm_title = Label.new()
	_settings_import_confirm_title.name = "SettingsImportConfirmTitle"
	_settings_import_confirm_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	Design.set_color_role(_settings_import_confirm_title, "font_color", "text")
	column.add_child(_settings_import_confirm_title)

	_settings_import_confirm_body = Label.new()
	_settings_import_confirm_body.name = "SettingsImportConfirmBody"
	_settings_import_confirm_body.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_settings_import_confirm_body.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_settings_import_confirm_body, "font_color", "text")
	_settings_import_confirm_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_settings_import_confirm_body)

	var buttons_row := HBoxContainer.new()
	buttons_row.name = "SettingsImportConfirmButtons"
	buttons_row.alignment = BoxContainer.ALIGNMENT_END
	buttons_row.add_theme_constant_override("separation", 10)
	column.add_child(buttons_row)

	_settings_import_confirm_cancel = _settings_button("SettingsImportConfirmCancel")
	_settings_import_confirm_cancel.custom_minimum_size = Vector2(140, 40)
	_settings_import_confirm_cancel.pressed.connect(
		_on_settings_import_confirm_cancel_pressed
	)
	buttons_row.add_child(_settings_import_confirm_cancel)

	_settings_import_confirm_confirm = _settings_button("SettingsImportConfirmConfirm")
	_settings_import_confirm_confirm.custom_minimum_size = Vector2(140, 40)
	_settings_import_confirm_confirm.pressed.connect(
		_on_settings_import_confirm_confirm_pressed
	)
	buttons_row.add_child(_settings_import_confirm_confirm)
	_wire_settings_import_confirm_focus()


func _wire_settings_import_confirm_focus() -> void:
	if _settings_import_confirm_cancel == null \
			or _settings_import_confirm_confirm == null:
		return
	var cancel_path := _settings_import_confirm_cancel.get_path()
	var confirm_path := _settings_import_confirm_confirm.get_path()
	for control in [_settings_import_confirm_cancel, _settings_import_confirm_confirm]:
		var button := control as Button
		button.focus_neighbor_top = confirm_path if button == _settings_import_confirm_cancel else cancel_path
		button.focus_neighbor_bottom = confirm_path if button == _settings_import_confirm_cancel else cancel_path
		button.focus_neighbor_left = confirm_path if button == _settings_import_confirm_cancel else cancel_path
		button.focus_neighbor_right = confirm_path if button == _settings_import_confirm_cancel else cancel_path
		button.focus_next = confirm_path if button == _settings_import_confirm_cancel else cancel_path
		button.focus_previous = confirm_path if button == _settings_import_confirm_cancel else cancel_path


func _settings_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.custom_minimum_size = Vector2(140, 40)
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	# The overlay's external ring draws focus; the button keeps its own empty.
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_apply_button_kind(button, Design.BUTTON_SECONDARY)
	button.focus_entered.connect(_on_overlay_focus.bind(button))
	return button


## Panel surface for the menu card and every overlay. Overlays pass the modal
## radius so a dialog reads rounder than the main menu card.
func _panel_style(radius: int = Design.RADIUS_CARD) -> StyleBoxFlat:
	return Design.box(Design.surface(), Design.border(), 1, radius, Vector4.ZERO)


## Apply one design-system button preset (`primary`, `secondary`, `ghost`,
## `danger`). Per-control state overrides set afterwards still win, which keeps
## the disabled/locked/error styling working. The kind is recorded so a live
## theme switch re-applies the matching preset from the new mode.
func _apply_button_kind(button: Button, kind := Design.BUTTON_SECONDARY) -> void:
	button.set_meta(&"menu_button_kind", kind)
	Design.set_refresh_role(button, "button_kind", _render_button_kind.bind(button, kind))
	_render_button_kind(button, kind)


## Re-resolve a recorded button preset. Split from `_apply_button_kind` so a
## replay never rewrites the role registry it is iterating.
func _render_button_kind(button: Button, kind: String) -> void:
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])
	Design.apply_icon_button_colors(button, kind)


# --- Live theme roles ------------------------------------------------------
## Every hand-styled main-menu surface records its semantic role through these
## helpers; `_replay_theme_roles()` re-resolves them after a Dark/Light/High
## contrast preview instead of keeping the colours captured at build time.
## Visual only: no text, structure, focus, or behavior changes.

## Apply a semantic colour role and remember it for replay.
func _theme_color(control: Control, item: StringName, role: String) -> void:
	Design.set_color_role(control, item, role)


## Accent text follows `ContrastAudit.menu_accent` (the legacy menu gold in
## Dark, the darkened light accent in Light) instead of the raw accent token.
func _theme_menu_accent(control: Control, item: StringName = &"font_color") -> void:
	Design.set_refresh_role(
		control, "menu_accent_" + String(item), _render_menu_accent.bind(control, item)
	)
	_render_menu_accent(control, item)


func _render_menu_accent(control: Control, item: StringName) -> void:
	control.add_theme_color_override(item, ContrastAudit.menu_accent(_color_mode))


## Re-resolve every recorded role after the root theme changed. Cheap and
## idempotent; it never touches layout, text, focus, or behavior.
func _replay_theme_roles() -> void:
	if _background_rect != null:
		_background_rect.color = Design.bg()
	Design.replay_roles(self)
	_apply_menu_colors()
	_apply_conflicts_toggle_style()


## Conflict toggle tone: a saved collision reads danger while the list is
## closed, and the open list switches to the accent selected state. The row is
## only visible when the catalog reports a conflict.
func _apply_conflicts_toggle_style() -> void:
	if _settings_conflicts == null:
		return
	_apply_button_kind(
		_settings_conflicts,
		Design.BUTTON_PRIMARY if _conflicts_open else Design.BUTTON_DANGER
	)
	_theme_color(
		_settings_conflicts,
		"font_color",
		"accent" if _conflicts_open
			else (
				"danger" if KeybindConflicts.conflict_count() > 0 else "text_muted"
			)
	)


func _apply_locale(locale: String) -> String:
	var resolved: String = _i18n.set_locale(locale)
	_build_menu_buttons()
	if _focus_index >= _items.size():
		_focus_index = 0
	if _focus_index >= 0 and _focus_index < _buttons.size() \
		and _buttons[_focus_index].disabled:
		var next := _next_focusable_index(_focus_index, 1)
		if next >= 0:
			_focus_index = next
			_ring_target = _buttons[next]
	_title_label.text = _i18n.t("base.ui.menu.title")
	_apply_display_font()
	_subtitle_label.text = _i18n.t("base.ui.menu.subtitle")
	_refresh_menu_button_labels()
	_settings_title.text = _i18n.t("base.ui.menu.settings.title")
	_settings_body.text = _i18n.t("base.ui.menu.settings.body")
	_settings_volume_label.text = _i18n.t("base.ui.menu.settings.volume")
	_settings_mute.text = _i18n.t("base.ui.menu.settings.mute")
	if _settings_sound_cues_label != null:
		_settings_sound_cues_label.text = _i18n.t(
			"base.ui.menu.settings.sound_cues"
		)
	if _settings_sound_cues != null:
		_settings_sound_cues.set_item_text(
			0, _i18n.t("base.ui.menu.settings.sound_cues.on")
		)
		_settings_sound_cues.set_item_text(
			1, _i18n.t("base.ui.menu.settings.sound_cues.off")
		)
	if _settings_sound_cue_volume_label != null:
		_settings_sound_cue_volume_label.text = _i18n.t(
			"base.ui.menu.settings.sound_cue_volume"
		)
	if _settings_window_label != null:
		_settings_window_label.text = _i18n.t("base.ui.menu.settings.window")
	if _settings_window != null:
		for index in MenuSettings.WINDOW_MODES.size():
			_settings_window.set_item_text(index, _i18n.t(
				"base.ui.menu.settings.window." + str(MenuSettings.WINDOW_MODES[index])))
	if _settings_vsync_label != null:
		_settings_vsync_label.text = _i18n.t("base.ui.menu.settings.vsync")
	if _settings_vsync != null:
		_settings_vsync.set_item_text(0, _i18n.t("base.ui.menu.settings.vsync.on"))
		_settings_vsync.set_item_text(1, _i18n.t("base.ui.menu.settings.vsync.off"))
	if _settings_fps_label != null:
		_settings_fps_label.text = _i18n.t("base.ui.menu.settings.fps_cap")
	if _settings_fps != null:
		for index in MenuSettings.FPS_CAPS.size():
			_settings_fps.set_item_text(index, _i18n.t(
				"base.ui.menu.settings.fps_cap." + str(MenuSettings.FPS_CAPS[index])))
	if _settings_ui_scale_label != null:
		_settings_ui_scale_label.text = _i18n.t("base.ui.menu.settings.ui_scale")
	if _settings_ui_scale != null:
		for index in MenuSettings.UI_SCALE_PERCENTS.size():
			_settings_ui_scale.set_item_text(index, _i18n.t(
				"base.ui.menu.settings.ui_scale." + str(MenuSettings.UI_SCALE_PERCENTS[index])))
	if _settings_sensitivity_label != null:
		_settings_sensitivity_label.text = _i18n.t("base.ui.menu.settings.sensitivity")
	if _settings_invert_label != null:
		_settings_invert_label.text = _i18n.t("base.ui.menu.settings.invert_y")
	if _settings_invert != null:
		_settings_invert.set_item_text(0, _i18n.t("base.ui.menu.settings.invert_y.on"))
		_settings_invert.set_item_text(1, _i18n.t("base.ui.menu.settings.invert_y.off"))
	if _settings_edge_scroll_label != null:
		_settings_edge_scroll_label.text = _i18n.t(
			"base.ui.menu.settings.camera_edge_scroll"
		)
	if _settings_edge_scroll != null:
		_settings_edge_scroll.set_item_text(
			0, _i18n.t("base.ui.menu.settings.camera_edge_scroll.on")
		)
		_settings_edge_scroll.set_item_text(
			1, _i18n.t("base.ui.menu.settings.camera_edge_scroll.off")
		)
	if _settings_zoom_cursor_label != null:
		_settings_zoom_cursor_label.text = _i18n.t(
			"base.ui.menu.settings.camera_zoom_to_cursor"
		)
	if _settings_zoom_cursor != null:
		_settings_zoom_cursor.set_item_text(
			0, _i18n.t("base.ui.menu.settings.camera_zoom_to_cursor.on")
		)
		_settings_zoom_cursor.set_item_text(
			1, _i18n.t("base.ui.menu.settings.camera_zoom_to_cursor.off")
		)
	if _settings_language_label != null:
		_settings_language_label.text = _i18n.t("base.ui.menu.settings.language")
	if _settings_language != null:
		_rebuild_language_options()
	if _settings_color_mode_label != null:
		_settings_color_mode_label.text = _i18n.t("base.ui.menu.settings.color_mode")
	if _settings_color_mode != null:
		for index in ColorMode.MODES.size():
			_settings_color_mode.set_item_text(index, _i18n.t(
				"base.ui.menu.settings.color_mode." + str(ColorMode.MODES[index])))
	if _settings_theme_label != null:
		_settings_theme_label.text = _i18n.t("base.ui.menu.settings.theme")
	if _settings_theme != null:
		for index in MenuSettings.UI_THEME_MODES.size():
			_settings_theme.set_item_text(index, _i18n.t(
				"base.ui.menu.settings.theme." + str(MenuSettings.UI_THEME_MODES[index])))
	if _settings_motion_label != null:
		_settings_motion_label.text = _i18n.t("base.ui.menu.settings.reduced_motion")
	if _settings_motion != null:
		_settings_motion.set_item_text(0, _i18n.t("base.ui.menu.settings.reduced_motion.on"))
		_settings_motion.set_item_text(1, _i18n.t("base.ui.menu.settings.reduced_motion.off"))
	if _settings_day_night_label != null:
		_settings_day_night_label.text = _i18n.t("base.ui.menu.settings.day_night")
	if _settings_day_night != null:
		_settings_day_night.set_item_text(0, _i18n.t("base.ui.menu.settings.day_night.on"))
		_settings_day_night.set_item_text(1, _i18n.t("base.ui.menu.settings.day_night.off"))
	if _settings_weather_visuals_label != null:
		_settings_weather_visuals_label.text = _i18n.t(
			"base.ui.menu.settings.weather_visuals"
		)
	if _settings_weather_visuals != null:
		_settings_weather_visuals.set_item_text(
			0, _i18n.t("base.ui.menu.settings.weather_visuals.on")
		)
		_settings_weather_visuals.set_item_text(
			1, _i18n.t("base.ui.menu.settings.weather_visuals.off")
		)
	if _settings_weather_affects_sim_label != null:
		_settings_weather_affects_sim_label.text = _i18n.t(
			"base.ui.menu.settings.weather_affects_sim"
		)
	if _settings_weather_affects_sim != null:
		_settings_weather_affects_sim.set_item_text(
			0, _i18n.t("base.ui.menu.settings.weather_affects_sim.on")
		)
		_settings_weather_affects_sim.set_item_text(
			1, _i18n.t("base.ui.menu.settings.weather_affects_sim.off")
		)
	if _settings_announcements_label != null:
		_settings_announcements_label.text = _i18n.t(
			"base.ui.menu.settings.announcements"
		)
	if _settings_announcements != null:
		for index in MenuSettings.TOAST_ANNOUNCEMENT_MODES.size():
			_settings_announcements.set_item_text(index, _i18n.t(
				"base.ui.menu.settings.announcements."
				+ str(MenuSettings.TOAST_ANNOUNCEMENT_MODES[index])
			))
	if _settings_verbosity_label != null:
		_settings_verbosity_label.text = _i18n.t(
			"base.ui.menu.settings.verbosity"
		)
	if _settings_verbosity != null:
		for index in MenuSettings.TOAST_VERBOSITY_LEVELS.size():
			_settings_verbosity.set_item_text(index, _i18n.t(
				"base.ui.menu.settings.verbosity."
				+ str(MenuSettings.TOAST_VERBOSITY_LEVELS[index])
			))
	if _settings_notifications_section != null:
		_settings_notifications_section.text = _i18n.t(
			"base.ui.menu.settings.notifications.section"
		)
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		if _settings_notification_labels.has(category):
			(_settings_notification_labels[category] as Label).text = _i18n.t(
				"base.ui.menu.settings.notifications." + str(category)
			)
		if _settings_notification_rows.has(category):
			var notification_option: OptionButton = _settings_notification_rows[category]
			for index in MenuSettings.NOTIFICATION_MODES.size():
				notification_option.set_item_text(index, _i18n.t(
					"base.ui.menu.settings.notifications.mode."
					+ str(MenuSettings.NOTIFICATION_MODES[index])
				))
	if _settings_privacy_label != null:
		_settings_privacy_label.text = _i18n.t("base.ui.menu.settings.privacy")
	if _settings_privacy != null:
		for index in MenuSettings.CRASH_REPORT_MODES.size():
			_settings_privacy.set_item_text(index, _i18n.t(
				"base.ui.menu.settings.privacy."
				+ str(MenuSettings.CRASH_REPORT_MODES[index])))
	if _settings_privacy_notice != null:
		_settings_privacy_notice.text = _i18n.t(
			"base.ui.menu.settings.privacy.consent")
	if _settings_autosave_label != null:
		_settings_autosave_label.text = _i18n.t("base.ui.menu.settings.autosave")
	if _settings_autosave != null:
		for index in MenuSettings.AUTOSAVE_CHOICES.size():
			_settings_autosave.set_item_text(index, _i18n.t(
				"base.ui.menu.settings.autosave."
				+ str(MenuSettings.AUTOSAVE_CHOICES[index])))
	if _settings_autosave_note != null:
		_settings_autosave_note.text = _i18n.t(
			"base.ui.menu.settings.autosave.world_only")
	if _settings_movement_label != null:
		_settings_movement_label.text = _i18n.t("base.ui.menu.settings.movement")
	if _settings_movement != null:
		for index in InputBindings.SCHEMES.size():
			_settings_movement.set_item_text(index, _i18n.t(
				"base.ui.menu.settings.movement." + str(InputBindings.SCHEMES[index])))
	if _settings_rebind != null:
		_settings_rebind.text = _i18n.t("base.ui.menu.settings.rebind")
	if _settings_actions != null:
		_settings_actions.text = _i18n.t("base.ui.menu.settings.actions")
	if _settings_pad_actions != null:
		_settings_pad_actions.text = _i18n.t("base.ui.menu.settings.pad_actions")
	if _settings_conflicts != null:
		_refresh_conflicts()
	if _settings_reference != null:
		_settings_reference.text = _i18n.t("base.ui.menu.settings.controls_reference")
	if _actions_reset != null:
		_actions_reset.text = _i18n.t("base.ui.menu.settings.actions.reset")
	if _pad_actions_reset != null:
		_pad_actions_reset.text = _i18n.t("base.ui.menu.settings.pad_actions.reset")
	for action in InputBindings.ACTION_SET:
		if _action_labels.has(action):
			(_action_labels[action] as Label).text = _action_label(action)
	for action in InputBindings.PAD_ACTION_SET:
		if _pad_action_labels.has(action):
			(_pad_action_labels[action] as Label).text = _pad_action_label(action)
	_refresh_capture_row()
	_settings_save.text = _i18n.t("base.ui.menu.settings.save")
	_settings_reset.text = _i18n.t("base.ui.menu.settings.reset")
	_settings_clear_thumbs.text = _i18n.t("base.ui.menu.settings.clear_thumbs")
	_settings_cancel.text = _i18n.t("base.ui.menu.settings.cancel")
	_refresh_settings_transfer_locale()
	_refresh_settings_export_locale()
	_refresh_language_export_locale()
	# A locale refresh must never relabel an unrelated export/import/reset
	# status as a save failure; clear it instead of fabricating an error.
	if not _settings_status.text.is_empty():
		_settings_status.text = ""
	_refresh_settings_search_locale()
	_update_volume_value()
	_update_sound_cue_volume_value()
	_footer_label.text = (
		_i18n.t("base.ui.menu.save_corrupt")
		if _has_corrupt_slot()
		else _i18n.t("base.ui.menu.footer")
	)
	_refresh_profile_locale()
	_refresh_slots_locale()
	_refresh_slot_summary()
	_refresh_import_picker_locale()
	_refresh_hint()
	if _content_mismatch_screen != null and is_instance_valid(_content_mismatch_screen):
		_content_mismatch_screen.configure(true, resolved)
	_apply_direction()
	# Text (and therefore the column height) changed; re-bound the scroll.
	call_deferred("_update_menu_scroll_limits")
	return resolved


## Mirror the menu's root containers when the resolved locale is RTL. The
## settings rows, buttons, labels, and anchored children inherit
## `layout_direction`, so this is the only production hook in this slice. The
## focus ring is positioned from the focused control's global rect and follows
## automatically. World HUDs, the editor, and 3D labels stay LTR-only.
func _apply_direction() -> void:
	if _i18n == null:
		return
	var direction: String = _i18n.direction()
	UiDirection.apply_root(self, direction)
	UiDirection.apply_root(_settings_overlay, direction)
	UiDirection.apply_root(_profile_overlay, direction)
	UiDirection.apply_root(_slots_overlay, direction)
	UiDirection.apply_root(_recover_overlay, direction)
	if _content_mismatch_screen != null and is_instance_valid(_content_mismatch_screen):
		UiDirection.apply_root(_content_mismatch_screen, direction)


## Pack `fonts.display` role for the title. The body role is already global
## through the shared root theme; a built-in locale or a pack without a font
## removes the override, restoring the exact default title.
func _apply_display_font() -> void:
	if _title_label == null or _i18n == null:
		return
	var display: Font = _i18n.display_font()
	if display == null:
		_title_label.remove_theme_font_override("font")
	else:
		_title_label.add_theme_font_override("font", display)


## Localized hint for one menu entry. Hints may carry placeholders, so
## everything goes through the i18n formatter rather than a bare key lookup.
func _item_hint(item: Dictionary) -> String:
	return _i18n.t(str(item["hint"]), item.get("hint_args", {}))


func _refresh_hint() -> void:
	if _hint_label == null or _focus_index < 0 or _focus_index >= _items.size():
		return
	_hint_label.text = _item_hint(_items[_focus_index])
	_refresh_accessibility()


## Localized screen-reader names, bounded descriptions, and live modes for
## every visible part of the menu and its settings overlay. The overlay is
## labelled even while closed, so the semantics are ready before it opens.
func _refresh_accessibility() -> void:
	if _title_label == null or _i18n == null:
		return
	_a11y_set(_title_label, _i18n.t("base.ui.menu.title"), _i18n.t("base.ui.menu.a11y.menu"))
	_a11y_set(
		_subtitle_label,
		_i18n.t("base.ui.menu.subtitle"),
		_i18n.t("base.ui.menu.a11y.menu")
	)
	for index in _buttons.size():
		var item: Dictionary = _items[index]
		_a11y_set(
			_buttons[index],
			Design.button_label(_buttons[index]),
			_item_hint(item)
		)
	if _profile_button != null:
		_a11y_set(
			_profile_button,
			_i18n.t("base.ui.menu.profile.a11y.button", {"name": _profile_active_id}),
			_profile_hint_text()
		)
	if _profile_title != null:
		_a11y_set(
			_profile_title,
			_i18n.t("base.ui.menu.profile.title"),
			_i18n.t("base.ui.menu.profile.a11y.body")
		)
		_a11y_set(
			_profile_body,
			_i18n.t("base.ui.menu.profile.title"),
			_i18n.t("base.ui.menu.profile.a11y.body")
		)
		_a11y_set(
			_profile_active_label,
			_i18n.t("base.ui.menu.profile.a11y.active"),
			_profile_active_label.text
		)
		_a11y_set(
			_profile_locked_label,
			_i18n.t("base.ui.menu.profile.a11y.locked"),
			_profile_locked_label.text
		)
		_a11y_set(
			_profile_list_label,
			_i18n.t("base.ui.menu.profile.a11y.list"),
			_profile_list_label.text
		)
		_a11y_set(
			_profile_cycle,
			_profile_cycle.text,
			_i18n.t("base.ui.menu.profile.a11y.cycle")
		)
		_a11y_set(
			_profile_rename_label,
			_profile_rename_label.text,
			_i18n.t("base.ui.menu.profile.a11y.rename_target")
		)
		_a11y_set(
			_profile_rename_cycle,
			_profile_rename_cycle.text,
			_i18n.t("base.ui.menu.profile.a11y.rename_target_cycle")
		)
		_a11y_set(
			_profile_rename_name_label,
			_profile_rename_name_label.text,
			_i18n.t("base.ui.menu.profile.a11y.rename_name")
		)
		_a11y_set(
			_profile_rename_name,
			_i18n.t("base.ui.menu.profile.a11y.rename_name"),
			_i18n.t("base.ui.menu.profile.a11y.rename_name_hint")
		)
		_a11y_set(
			_profile_rename,
			_profile_rename.text,
			_i18n.t("base.ui.menu.profile.a11y.rename")
		)
		_a11y_set(
			_profile_rename_note,
			_profile_rename_note.text,
			_i18n.t("base.ui.menu.profile.a11y.rename_note")
		)
		_a11y_set(
			_profile_delete_label,
			_profile_delete_label.text,
			_i18n.t("base.ui.menu.profile.a11y.delete_target")
		)
		_a11y_set(
			_profile_delete_cycle,
			_profile_delete_cycle.text,
			_i18n.t("base.ui.menu.profile.a11y.delete_target_cycle")
		)
		_a11y_set(
			_profile_delete,
			_profile_delete.text,
			_i18n.t("base.ui.menu.profile.a11y.delete")
		)
		_a11y_set(
			_profile_delete_note,
			_profile_delete_note.text,
			_i18n.t("base.ui.menu.profile.a11y.delete_note")
		)
		var confirm_rename := _profile_confirm_kind == "rename"
		var confirm_title_key := (
			"base.ui.menu.profile.rename_confirm_title"
			if confirm_rename
			else "base.ui.menu.profile.delete_confirm_title"
		)
		_a11y_set(
			_profile_confirm_title,
			_i18n.t(confirm_title_key),
			_i18n.t(
				"base.ui.menu.profile.a11y.rename_confirm_body"
				if confirm_rename
				else "base.ui.menu.profile.a11y.delete_confirm_body"
			)
		)
		_a11y_set(
			_profile_confirm_body,
			_i18n.t(confirm_title_key),
			_profile_confirm_body.text
		)
		_a11y_set(
			_profile_confirm_delete,
			_profile_confirm_delete.text,
			_i18n.t(
				"base.ui.menu.profile.a11y.rename_confirm"
				if confirm_rename
				else "base.ui.menu.profile.a11y.delete_confirm"
			)
		)
		_a11y_set(
			_profile_confirm_cancel,
			_profile_confirm_cancel.text,
			_i18n.t(
				"base.ui.menu.profile.a11y.rename_cancel"
				if confirm_rename
				else "base.ui.menu.profile.a11y.delete_cancel"
			)
		)
		_a11y_set(
			_profile_name,
			_i18n.t("base.ui.menu.profile.a11y.name"),
			_i18n.t("base.ui.menu.profile.a11y.name_hint")
		)
		_a11y_set(
			_profile_create,
			_profile_create.text,
			_i18n.t("base.ui.menu.profile.a11y.create")
		)
		_a11y_set(
			_profile_close,
			_profile_close.text,
			_i18n.t("base.ui.menu.profile.a11y.close")
		)
		_a11y_set(
			_profile_status,
			_i18n.t("base.ui.menu.profile.a11y.status"),
			(
				_profile_status.text
				if not _profile_status.text.is_empty()
				else _i18n.t("base.ui.menu.profile.a11y.status_idle")
			)
		)
		_profile_status.accessibility_live = A11Y_LIVE_POLITE
	_a11y_set(
		_hint_label,
		_i18n.t("base.ui.menu.a11y.hint"),
		_hint_label.text
	)
	_hint_label.accessibility_live = A11Y_LIVE_POLITE
	_a11y_set(
		_footer_label,
		_i18n.t("base.ui.menu.a11y.footer"),
		_footer_label.text
	)

	if _settings_title == null:
		return
	_a11y_set(
		_settings_title,
		_i18n.t("base.ui.menu.settings.title"),
		_settings_body.text
	)
	_a11y_set(
		_settings_body,
		_i18n.t("base.ui.menu.a11y.settings_body"),
		_settings_body.text
	)
	_a11y_set(
		_settings_volume_label,
		_settings_volume_label.text,
		_i18n.t("base.ui.menu.a11y.volume_hint")
	)
	_a11y_set(
		_settings_volume_value,
		_i18n.t("base.ui.menu.a11y.volume_value"),
		_settings_volume_value.text
	)
	_a11y_set(
		_settings_slider,
		_settings_volume_label.text,
		_i18n.t("base.ui.menu.a11y.volume_hint")
	)
	_a11y_set(
		_settings_mute,
		_settings_mute.text,
		_i18n.t("base.ui.menu.a11y.mute_hint")
	)
	if _settings_sound_cues != null:
		_a11y_set(
			_settings_sound_cues,
			_settings_sound_cues_label.text,
			_i18n.t("base.ui.menu.a11y.sound_cues_hint")
		)
	_a11y_set(
		_settings_sound_cue_volume_label,
		_settings_sound_cue_volume_label.text,
		_i18n.t("base.ui.menu.a11y.sound_cue_volume_hint")
	)
	_a11y_set(
		_settings_sound_cue_volume_value,
		_i18n.t("base.ui.menu.a11y.sound_cue_volume_value"),
		_settings_sound_cue_volume_value.text
	)
	_a11y_set(
		_settings_sound_cue_volume,
		_settings_sound_cue_volume_label.text,
		_i18n.t("base.ui.menu.a11y.sound_cue_volume_hint")
	)
	_a11y_set(
		_settings_window,
		_settings_window_label.text,
		_i18n.t("base.ui.menu.a11y.window_hint")
	)
	_a11y_set(
		_settings_vsync,
		_settings_vsync_label.text,
		_i18n.t("base.ui.menu.a11y.vsync_hint")
	)
	_a11y_set(
		_settings_fps,
		_settings_fps_label.text,
		_i18n.t("base.ui.menu.a11y.fps_cap_hint")
	)
	_a11y_set(
		_settings_ui_scale,
		_settings_ui_scale_label.text,
		_i18n.t("base.ui.menu.a11y.ui_scale_hint")
	)
	_a11y_set(
		_settings_autosave,
		_settings_autosave_label.text,
		_i18n.t("base.ui.menu.a11y.autosave_disabled")
	)
	if _settings_edge_scroll != null:
		_a11y_set(
			_settings_edge_scroll,
			_settings_edge_scroll_label.text,
			_i18n.t("base.ui.menu.a11y.camera_edge_scroll_hint")
		)
	if _settings_zoom_cursor != null:
		_a11y_set(
			_settings_zoom_cursor,
			_settings_zoom_cursor_label.text,
			_i18n.t("base.ui.menu.a11y.camera_zoom_to_cursor_hint")
		)
	if _settings_autosave_note != null:
		_a11y_set(
			_settings_autosave_note,
			_i18n.t("base.ui.menu.a11y.autosave_note"),
			_i18n.t("base.ui.menu.a11y.autosave_disabled")
		)
	if _settings_theme != null:
		_a11y_set(
			_settings_theme,
			_settings_theme_label.text,
			_i18n.t("base.ui.menu.a11y.theme_hint")
		)
	_a11y_set(
		_settings_privacy,
		_settings_privacy_label.text,
		_i18n.t("base.ui.menu.a11y.privacy_hint")
	)
	_a11y_set(
		_settings_announcements,
		_settings_announcements_label.text,
		_i18n.t("base.ui.menu.a11y.announcements_hint")
	)
	if _settings_verbosity != null:
		_a11y_set(
			_settings_verbosity,
			_settings_verbosity_label.text,
			_i18n.t("base.ui.menu.a11y.verbosity_hint")
		)
	if _settings_day_night != null:
		_a11y_set(
			_settings_day_night,
			_settings_day_night_label.text,
			_i18n.t("base.ui.menu.a11y.day_night_hint")
		)
	if _settings_weather_visuals != null:
		_a11y_set(
			_settings_weather_visuals,
			_settings_weather_visuals_label.text,
			_i18n.t("base.ui.menu.a11y.weather_visuals_hint")
		)
	if _settings_weather_affects_sim != null:
		_a11y_set(
			_settings_weather_affects_sim,
			_settings_weather_affects_sim_label.text,
			_i18n.t("base.ui.menu.a11y.weather_affects_sim_hint")
		)
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		if not _settings_notification_rows.has(category):
			continue
		var hint_key := (
			"base.ui.menu.a11y.notifications_system_hint"
			if str(category) == "system"
			else "base.ui.menu.a11y.notifications_hint"
		)
		_a11y_set(
			_settings_notification_rows[category],
			_i18n.t("base.ui.menu.settings.notifications." + str(category)),
			_i18n.t(hint_key)
		)
	if _settings_notifications_section != null:
		_a11y_set(
			_settings_notifications_section,
			_settings_notifications_section.text,
			_i18n.t("base.ui.menu.a11y.notifications_hint")
		)
	_a11y_set(
		_settings_privacy_notice,
		_i18n.t("base.ui.menu.a11y.privacy_notice"),
		_settings_privacy_notice.text
	)
	_a11y_set(
		_settings_save,
		_settings_save.text,
		_i18n.t("base.ui.menu.a11y.save_hint")
	)
	_a11y_set(
		_settings_cancel,
		_settings_cancel.text,
		_i18n.t("base.ui.menu.a11y.cancel_hint")
	)
	if _settings_clear_thumbs != null:
		_a11y_set(
			_settings_clear_thumbs,
			_settings_clear_thumbs.text,
			_i18n.t("base.ui.menu.a11y.clear_thumbs_hint")
		)
	_a11y_set(
		_settings_rebind,
		_settings_rebind.text,
		_i18n.t("base.ui.menu.a11y.rebind_hint")
	)
	if _settings_reference != null:
		_a11y_set(
			_settings_reference,
			_settings_reference.text,
			_i18n.t("base.ui.menu.a11y.controls_reference")
		)
	_a11y_set(
		_settings_actions,
		_settings_actions.text,
		_i18n.t("base.ui.menu.a11y.actions_hint")
	)
	if _settings_pad_actions != null:
		_a11y_set(
			_settings_pad_actions,
			_settings_pad_actions.text,
			_i18n.t("base.ui.menu.a11y.pad_actions_hint")
		)
	if _settings_conflicts != null:
		_a11y_set(
			_settings_conflicts,
			_settings_conflicts.text,
			_i18n.t("base.ui.menu.a11y.conflicts_hint")
		)
	if _conflicts_sort != null:
		_a11y_set(
			_conflicts_sort,
			_conflicts_sort.text,
			_i18n.t("base.ui.menu.a11y.conflicts_sort_hint")
		)
	if _conflicts_panel != null:
		for row in _conflicts_panel.get_children():
			for inner in row.get_children():
				if inner is Button:
					_a11y_set(
						inner as Button,
						(inner as Button).text,
						_i18n.t("base.ui.menu.a11y.conflicts_reset_hint")
					)
	for action in InputBindings.ACTION_SET:
		if _action_buttons.has(action):
			_a11y_set(
				_action_buttons[action],
				_action_label(action),
				_key_label(InputBindings.key_for_action(action))
			)
	_a11y_set(
		_actions_reset,
		_actions_reset.text,
		_i18n.t("base.ui.menu.a11y.actions_reset_hint")
	)
	for action in InputBindings.PAD_ACTION_SET:
		if _pad_action_buttons.has(action):
			_a11y_set(
				_pad_action_buttons[action],
				_pad_action_label(action),
				InputBindings.pad_button_label(InputBindings.pad_action_button(action))
			)
	if _pad_actions_reset != null:
		_a11y_set(
			_pad_actions_reset,
			_pad_actions_reset.text,
			_i18n.t("base.ui.menu.a11y.pad_actions_reset_hint")
		)
	_a11y_set(
		_settings_capture,
		_i18n.t("base.ui.menu.a11y.capture"),
		(
			_settings_capture.text
			if not _settings_capture.text.is_empty()
			else _i18n.t("base.ui.menu.a11y.capture_idle")
		)
	)
	_a11y_set(
		_settings_status,
		_i18n.t("base.ui.menu.a11y.status"),
		(
			_settings_status.text
			if not _settings_status.text.is_empty()
			else _i18n.t("base.ui.menu.a11y.status_idle")
		)
	)
	_settings_status.accessibility_live = A11Y_LIVE_ASSERTIVE
	if _settings_transfer_export != null:
		_a11y_set(
			_settings_transfer_export,
			_settings_transfer_export.text,
			_i18n.t("base.ui.menu.settings.transfer.a11y.export")
		)
	if _settings_transfer_import != null:
		_a11y_set(
			_settings_transfer_import,
			_settings_transfer_import.text,
			_i18n.t("base.ui.menu.settings.transfer.a11y.import")
		)
	if _settings_import_confirm_title != null:
		_refresh_settings_import_confirm_labels()
	_refresh_settings_export_a11y()
	_refresh_settings_search_a11y()
	_refresh_import_picker_a11y()


## Assign a bounded name/description pair. Null controls are ignored so the
## helper is safe during construction order changes.
func _a11y_set(control: Control, name_text: String, description_text: String) -> void:
	if control == null:
		return
	control.accessibility_name = _a11y_clamp(name_text)
	control.accessibility_description = _a11y_clamp(description_text)


func _a11y_clamp(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= A11Y_DESCRIPTION_MAX:
		return trimmed
	return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()


## Read-only screen-reader model for the headless smoke. Entries carry the
## same name/description/role/live/reachable shape as the other UI slices.
func accessibility_snapshot() -> Dictionary:
	var buttons: Array = []
	for index in _buttons.size():
		var entry := _a11y_entry(_buttons[index], "button")
		entry["id"] = _ids[index]
		buttons.append(entry)
	return {
		"locale": _i18n.locale() if _i18n != null else "",
		"title": _a11y_entry(_title_label, "heading"),
		"subtitle": _a11y_entry(_subtitle_label, "label"),
		"buttons": buttons,
		"hint": _a11y_entry(_hint_label, "status"),
		"footer": _a11y_entry(_footer_label, "label"),
		"profile": {
			"button": _a11y_entry(_profile_button, "button"),
			"title": _a11y_entry(_profile_title, "heading"),
			"body": _a11y_entry(_profile_body, "group"),
			"active": _a11y_entry(_profile_active_label, "status"),
			"locked": _a11y_entry(_profile_locked_label, "label"),
			"list": _a11y_entry(_profile_list_label, "label"),
			"cycle": _a11y_entry(_profile_cycle, "button"),
			"rename_label": _a11y_entry(_profile_rename_label, "label"),
			"rename_cycle": _a11y_entry(_profile_rename_cycle, "button"),
			"rename_name_label": _a11y_entry(_profile_rename_name_label, "label"),
			"rename_name": _a11y_entry(_profile_rename_name, "text"),
			"rename": _a11y_entry(_profile_rename, "button"),
			"rename_note": _a11y_entry(_profile_rename_note, "label"),
			"delete_label": _a11y_entry(_profile_delete_label, "label"),
			"delete_cycle": _a11y_entry(_profile_delete_cycle, "button"),
			"delete": _a11y_entry(_profile_delete, "button"),
			"delete_note": _a11y_entry(_profile_delete_note, "label"),
			"confirm_title": _a11y_entry(_profile_confirm_title, "heading"),
			"confirm_body": _a11y_entry(_profile_confirm_body, "group"),
			"confirm_delete": _a11y_entry(_profile_confirm_delete, "button"),
			"confirm_cancel": _a11y_entry(_profile_confirm_cancel, "button"),
			"name": _a11y_entry(_profile_name, "text"),
			"create": _a11y_entry(_profile_create, "button"),
			"close": _a11y_entry(_profile_close, "button"),
			"status": _a11y_entry(_profile_status, "status"),
		},
		"settings": {
			"title": _a11y_entry(_settings_title, "heading"),
			"body": _a11y_entry(_settings_body, "group"),
			"search": _a11y_entry(_settings_search, "text"),
			"search_clear": _a11y_entry(_settings_search_clear, "button"),
			"search_status": _a11y_entry(_settings_search_status, "status"),
			"search_no_match": _a11y_entry(_settings_search_no_match, "status"),
			"search_live": _a11y_entry(_settings_search_live, "status"),
			"volume_label": _a11y_entry(_settings_volume_label, "label"),
			"volume_value": _a11y_entry(_settings_volume_value, "status"),
			"slider": _a11y_entry(_settings_slider, "slider"),
			"mute": _a11y_entry(_settings_mute, "checkbox"),
			"sound_cues": _a11y_entry(_settings_sound_cues, "option"),
			"sound_cue_volume_label": _a11y_entry(
				_settings_sound_cue_volume_label, "label"
			),
			"sound_cue_volume_value": _a11y_entry(
				_settings_sound_cue_volume_value, "status"
			),
			"sound_cue_volume": _a11y_entry(_settings_sound_cue_volume, "slider"),
			"window": _a11y_entry(_settings_window, "option"),
			"vsync": _a11y_entry(_settings_vsync, "option"),
			"fps_cap": _a11y_entry(_settings_fps, "option"),
			"ui_scale": _a11y_entry(_settings_ui_scale, "option"),
			"sensitivity": _a11y_entry(_settings_sensitivity, "slider"),
			"sensitivity_value": _a11y_entry(_settings_sensitivity_value, "status"),
			"language": _a11y_entry(_settings_language, "option"),
			"language_copy": _a11y_entry(_language_copy_button, "button"),
			"language_export": _a11y_entry(_language_export_button, "button"),
			"language_export_live": _a11y_entry(_language_export_live, "status"),
			"invert_y": _a11y_entry(_settings_invert, "option"),
			"camera_edge_scroll": _a11y_entry(_settings_edge_scroll, "option"),
			"camera_zoom_to_cursor": _a11y_entry(
				_settings_zoom_cursor, "option"
			),
			"color_mode": _a11y_entry(_settings_color_mode, "option"),
			"theme": _a11y_entry(_settings_theme, "option"),
			"autosave": _a11y_entry(_settings_autosave, "option"),
			"reduced_motion": _a11y_entry(_settings_motion, "option"),
			"day_night": _a11y_entry(_settings_day_night, "option"),
			"weather_visuals": _a11y_entry(_settings_weather_visuals, "option"),
			"weather_affects_sim": _a11y_entry(
				_settings_weather_affects_sim, "option"
			),
			"announcements": _a11y_entry(_settings_announcements, "option"),
			"verbosity": _a11y_entry(_settings_verbosity, "option"),
			"notifications": _notification_a11y_entries(),
			"privacy": _a11y_entry(_settings_privacy, "option"),
			"privacy_notice": _a11y_entry(_settings_privacy_notice, "label"),
			"movement": _a11y_entry(_settings_movement, "option"),
			"rebind": _a11y_entry(_settings_rebind, "button"),
			"actions": _a11y_entry(_settings_actions, "button"),
			"pad_actions": _a11y_entry(_settings_pad_actions, "button"),
			"conflicts": _a11y_entry(_settings_conflicts, "button"),
			"conflicts_export_copy": _a11y_entry(
				_settings_conflicts_copy_tsv, "button"
			),
			"conflicts_export_tsv": _a11y_entry(
				_settings_conflicts_export_tsv, "button"
			),
			"conflicts_sort": _a11y_entry(_conflicts_sort, "button"),
			"action_keys": _action_a11y_entries(),
			"actions_reset": _a11y_entry(_actions_reset, "button"),
			"pad_action_keys": _pad_action_a11y_entries(),
			"pad_actions_reset": _a11y_entry(_pad_actions_reset, "button"),
			"capture": _a11y_entry(_settings_capture, "status"),
			"transfer_export": _a11y_entry(_settings_transfer_export, "button"),
			"transfer_import": _a11y_entry(_settings_transfer_import, "button"),
			"transfer_confirm_title": _a11y_entry(
				_settings_import_confirm_title, "heading"
			),
			"transfer_confirm_body": _a11y_entry(
				_settings_import_confirm_body, "group"
			),
			"transfer_confirm_confirm": _a11y_entry(
				_settings_import_confirm_confirm, "button"
			),
			"transfer_confirm_cancel": _a11y_entry(
				_settings_import_confirm_cancel, "button"
			),
			"export_copy": _a11y_entry(_settings_copy_tsv, "button"),
			"export_tsv": _a11y_entry(_settings_export_tsv, "button"),
			"keybind_export_copy": _a11y_entry(
				_settings_keybind_copy_tsv, "button"
			),
			"keybind_export_tsv": _a11y_entry(
				_settings_keybind_export_tsv, "button"
			),
			"save": _a11y_entry(_settings_save, "button"),
			"cancel": _a11y_entry(_settings_cancel, "button"),
			"status": _a11y_entry(_settings_status, "status"),
		},
		"import_picker": {
			"title": _a11y_entry(_import_picker_title, "heading"),
			"body": _a11y_entry(_import_picker_body, "group"),
			"cancel": _a11y_entry(_import_picker_cancel, "button"),
			"rows": _import_picker_a11y_entries(),
			"status": _a11y_entry(_import_picker_status, "status"),
		},
		"live": {
			"hint": _a11y_live_name(_hint_label),
			"settings_status": _a11y_live_name(_settings_status),
			"settings_search": _a11y_live_name(_settings_search_live),
			"settings_export_live": _a11y_live_name(_settings_export_live),
			"profile_status": _a11y_live_name(_profile_status),
		},
		"menu_order": _ids.duplicate(),
	}


func _action_a11y_entries() -> Dictionary:
	var entries := {}
	for action in InputBindings.ACTION_SET:
		if _action_buttons.has(action):
			entries[action] = _a11y_entry(_action_buttons[action], "button")
	return entries


func _pad_action_a11y_entries() -> Dictionary:
	var entries := {}
	for action in InputBindings.PAD_ACTION_SET:
		if _pad_action_buttons.has(action):
			entries[str(action)] = _a11y_entry(_pad_action_buttons[action], "button")
	return entries


func _import_picker_a11y_entries() -> Array:
	var entries: Array = []
	for row in _import_picker_buttons:
		entries.append(_a11y_entry(row as Button, "button"))
	return entries


func _notification_a11y_entries() -> Dictionary:
	var entries := {}
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		if _settings_notification_rows.has(category):
			entries[category] = _a11y_entry(
				_settings_notification_rows[category], "option"
			)
	return entries


func _a11y_entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {
			"name": "",
			"description": "",
			"role": role,
			"class": "",
			"live": "off",
			"visible": false,
			"focus_mode": "none",
			"reachable": false,
		}
	var focus_mode := "none"
	if control.focus_mode == Control.FOCUS_ALL:
		focus_mode = "all"
	elif control.focus_mode == Control.FOCUS_CLICK:
		focus_mode = "click"
	return {
		"name": control.accessibility_name,
		"description": control.accessibility_description,
		"role": role,
		"class": control.get_class(),
		"live": _a11y_live_name(control),
		"visible": control.visible,
		"focus_mode": focus_mode,
		"reachable": (
			control.is_inside_tree()
			and control.visible
			and control.focus_mode == Control.FOCUS_ALL
		),
	}


func _a11y_live_name(control: Control) -> String:
	if control == null:
		return "off"
	if control.accessibility_live == A11Y_LIVE_POLITE:
		return "polite"
	if control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		return "assertive"
	return "off"


## Whether every name/description resolved and none leaked a raw
## `!base.ui.*!` fallback. Walks the nested snapshot.
func _a11y_no_leak(value) -> bool:
	if value is Array:
		for child in value:
			if not _a11y_no_leak(child):
				return false
		return true
	if value is Dictionary:
		for key in value:
			if str(key) == "name" or str(key) == "description":
				if str(value[key]).contains("!base.ui."):
					return false
			elif not _a11y_no_leak(value[key]):
				return false
		return true
	return true


func _a11y_descriptions_bounded(value) -> bool:
	if value is Array:
		for child in value:
			if not _a11y_descriptions_bounded(child):
				return false
		return true
	if value is Dictionary:
		for key in value:
			if str(key) == "description":
				if str(value[key]).length() > A11Y_DESCRIPTION_MAX:
					return false
			elif not _a11y_descriptions_bounded(value[key]):
				return false
		return true
	return true


func _target_scene(item_id: String) -> String:
	for item in _items:
		if str(item["id"]) == item_id:
			return str(item["scene"])
	return ""


func _index_of(item_id: String) -> int:
	return _ids.find(item_id)


func _set_focus(index: int) -> void:
	if _buttons.is_empty():
		return
	var size := _buttons.size()
	var target := wrapi(index, 0, size)
	if _buttons[target].disabled or _buttons[target].focus_mode != Control.FOCUS_ALL:
		target = _next_focusable_index(index, 1)
	if target < 0:
		return
	if target != _focus_index:
		_play_ui_cue("ui_focus")
	_focus_index = target
	_ring_target = _buttons[_focus_index]
	_buttons[_focus_index].grab_focus()
	_refresh_hint()
	_update_focus_ring()
	call_deferred("_update_focus_ring")


## Next enabled button from `index` in `direction` (+1/-1), wrapping once.
## Returns -1 only when no button can take focus.
func _next_focusable_index(index: int, direction: int) -> int:
	if _buttons.is_empty():
		return -1
	var size := _buttons.size()
	var start := wrapi(index, 0, size)
	for step in size:
		var candidate := wrapi(start + step * direction, 0, size)
		if not _buttons[candidate].disabled and _buttons[candidate].focus_mode == Control.FOCUS_ALL:
			return candidate
	return -1


func _on_button_focus(index: int) -> void:
	if index != _focus_index:
		_play_ui_cue("ui_focus")
	_focus_index = index
	_ring_target = _buttons[index]
	_refresh_hint()
	_update_focus_ring()


func _on_overlay_focus(control: Control) -> void:
	if control != _ring_target:
		_play_ui_cue("ui_focus")
	_ring_target = control
	var node_name := str(control.name)
	if node_name.begins_with("Slot") and node_name.substr(4).is_valid_int():
		_slot_focus_slot = int(node_name.substr(4))
	_update_focus_ring()


func _ensure_recovery_dialog() -> void:
	if _recover_dialog != null:
		return
	_recover_dialog = ConfirmationDialog.new()
	_recover_dialog.name = "RecoverSaveDialog"
	_recover_dialog.confirmed.connect(_restore_backup)
	add_child(_recover_dialog)


func _open_recovery_confirm() -> void:
	var candidate := _recovery_candidate()
	if candidate.is_empty():
		return
	_recover_target = candidate
	_ensure_recovery_dialog()
	_recover_dialog.title = _i18n.t("base.ui.menu.recover.title")
	_recover_dialog.dialog_text = _i18n.t("base.ui.menu.recover.body", {
		"slot": int(candidate["slot"]),
		"date": str(candidate["backup_date"]),
	})
	_recover_dialog.ok_button_text = _i18n.t("base.ui.menu.recover.confirm")
	_recover_dialog.cancel_button_text = _i18n.t("base.ui.menu.recover.cancel")
	_recover_dialog.popup_centered(Vector2i(480, 220))


## Copy bytes exactly; returns false on any open/write failure.
func _copy_exact(source: String, target: String) -> bool:
	var input := FileAccess.open(source, FileAccess.READ)
	if input == null:
		return false
	var bytes := input.get_buffer(input.get_length())
	input.close()
	var output := FileAccess.open(target, FileAccess.WRITE)
	if output == null:
		return false
	output.store_buffer(bytes)
	output.close()
	return true


## Restore the validated `.bak` over the corrupt primary after copying the
## corrupt file aside. Never deletes the backup; re-probes before reporting.
func _restore_backup() -> bool:
	var candidate := _recover_target
	if candidate.is_empty():
		return false
	var path := str(candidate["path"])
	var backup := str(candidate["backup"])
	var current := _probe_save_path(path)
	if not bool(current.get("corrupt", false)):
		return false
	var backup_state := _probe_save_path(backup)
	if not bool(backup_state.get("present", false)) or bool(backup_state.get("corrupt", false)):
		return false
	if bool(current.get("present", false)):
		_copy_exact(path, path + CORRUPT_ASIDE_SUFFIX)
	var tmp := path + ".tmp"
	if not _copy_exact(backup, tmp):
		return false
	var error := DirAccess.rename_absolute(tmp, path)
	if error != OK:
		DirAccess.remove_absolute(path)
		error = DirAccess.rename_absolute(tmp, path)
	if error != OK:
		DirAccess.remove_absolute(tmp)
		return false
	var restored := _probe_save_path(path)
	if not bool(restored.get("present", false)) or bool(restored.get("corrupt", false)):
		return false
	# Keep the display sidecar aligned with the restored save's pack identity.
	# Matching keys and base-only sidecars are a byte-preserving no-op.
	SaveSlots.refresh_info_content_pack(
		_slot_root_dir(), int(candidate.get("slot", 1)))
	_recover_restored = true
	_recover_target = {}
	_save_file_path = _compute_save_path(_cli_args)
	_items = _menu_items()
	_apply_locale(_i18n.locale())
	_set_focus(0)
	return true


func _on_button_pressed(item_id: String) -> void:
	if _smoke_mode:
		return
	_play_ui_cue("ui_confirm")
	if item_id == "continue":
		_activate_continue()
		return
	if item_id == "load_game":
		_open_slot_picker()
		return
	if item_id == "recover":
		_open_recovery_confirm()
		return
	if item_id == "new_city":
		# A new campaign re-arms the editor's first-run objective card and the
		# profile's notification acknowledgements. World saves are separate.
		Profile.clear_onboarding()
		Profile.clear_notifications()
		var new_city_scene := _target_scene(item_id)
		AppState.new_city_requested = true
		var new_city_error := get_tree().change_scene_to_file(new_city_scene)
		if new_city_error != OK:
			AppState.new_city_requested = false
			push_error("main_menu: could not open %s (error %d)" % [new_city_scene, new_city_error])
		return
	if item_id == "blueprints":
		var browser_scene := _target_scene(item_id)
		AppState.blueprint_browser_return = true
		var browser_error := get_tree().change_scene_to_file(browser_scene)
		if browser_error != OK:
			AppState.blueprint_browser_return = false
			push_error("main_menu: could not open %s (error %d)" % [browser_scene, browser_error])
		return
	if item_id == "settings":
		_open_settings()
		return
	if item_id == "quit":
		get_tree().quit(0)
		return
	var scene := _target_scene(item_id)
	if scene.is_empty():
		return
	var error := get_tree().change_scene_to_file(scene)
	if error != OK:
		push_error("main_menu: could not open %s (error %d)" % [scene, error])


func _build_slots_overlay() -> void:
	_slots_overlay = Control.new()
	_slots_overlay.name = "SlotsOverlay"
	_slots_overlay.visible = false
	_slots_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_slots_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_slots_overlay)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_slots_overlay.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_slots_overlay.add_child(center)

	var panel := PanelContainer.new()
	Design.set_style_role(panel, "panel", _panel_style.bind(Design.RADIUS_MODAL))
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_bottom", 22)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", Design.SPACE_M)
	margin.add_child(column)

	_slots_title = Label.new()
	_slots_title.name = "SlotsTitle"
	_slots_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	Design.set_color_role(_slots_title, "font_color", "text")
	column.add_child(_slots_title)

	_slots_hint_label = Label.new()
	_slots_hint_label.name = "SlotsHint"
	_slots_hint_label.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_slots_hint_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_slots_hint_label, "font_color", "text_muted")
	_slots_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_slots_hint_label)

	var search_row := HBoxContainer.new()
	search_row.name = "SlotsSearchRow"
	search_row.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(search_row)

	_slots_search_label = Label.new()
	_slots_search_label.name = "SlotsSearchLabel"
	Design.section_label(_slots_search_label)
	_slots_search_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	search_row.add_child(_slots_search_label)

	_slots_search = LineEdit.new()
	_slots_search.name = "SlotsSearch"
	_slots_search.custom_minimum_size = Vector2(0, 34)
	_slots_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slots_search.focus_mode = Control.FOCUS_ALL
	_slots_search.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_slots_search.max_length = 48
	_slots_search.text_changed.connect(_on_slot_search_changed)
	_slots_search.gui_input.connect(_on_slot_search_gui_input)
	_slots_search.focus_entered.connect(_on_overlay_focus.bind(_slots_search))
	search_row.add_child(_slots_search)

	var sort_row := HBoxContainer.new()
	sort_row.name = "SlotsSortRow"
	sort_row.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(sort_row)

	_slots_sort_label = Label.new()
	_slots_sort_label.name = "SlotsSortLabel"
	Design.section_label(_slots_sort_label)
	_slots_sort_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sort_row.add_child(_slots_sort_label)

	_slots_sort = OptionButton.new()
	_slots_sort.name = "SlotsSort"
	_slots_sort.custom_minimum_size = Vector2(190, 34)
	_slots_sort.focus_mode = Control.FOCUS_ALL
	_slots_sort.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_slots_sort.item_selected.connect(_on_slot_sort_selected)
	_slots_sort.focus_entered.connect(_on_overlay_focus.bind(_slots_sort))
	sort_row.add_child(_slots_sort)

	_slot_rows_box = VBoxContainer.new()
	_slot_rows_box.name = "SlotRows"
	_slot_rows_box.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(_slot_rows_box)

	# Only visible while a search is active and nothing matches, so the list is
	# never a blank panel. A Label is not focusable; the hidden state removes it
	# from layout, so the sort/row/footer chain is unchanged without a query.
	_slots_no_match = Label.new()
	_slots_no_match.name = "SlotsNoMatch"
	_slots_no_match.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_slots_no_match.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_slots_no_match, "font_color", "text_muted")
	_slots_no_match.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_slots_no_match.visible = false
	column.add_child(_slots_no_match)

	_slots_status_label = Label.new()
	_slots_status_label.name = "SlotsStatus"
	_slots_status_label.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
	_slots_status_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_slots_status_label, "font_color", "text_muted")
	_slots_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_slots_status_label.visible = false
	column.add_child(_slots_status_label)

	var footer := HBoxContainer.new()
	footer.name = "SlotsFooter"
	footer.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(footer)

	_slots_duplicate = Button.new()
	_slots_duplicate.name = "SlotsDuplicate"
	_slots_duplicate.custom_minimum_size = Vector2(0, BUTTON_HEIGHT)
	_slots_duplicate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slots_duplicate.focus_mode = Control.FOCUS_ALL
	_slots_duplicate.pressed.connect(_duplicate_focused_slot)
	_slots_duplicate.focus_entered.connect(_on_overlay_focus.bind(_slots_duplicate))
	footer.add_child(_slots_duplicate)

	_slots_repair = Button.new()
	_slots_repair.name = "SlotsRepair"
	_slots_repair.custom_minimum_size = Vector2(0, BUTTON_HEIGHT)
	_slots_repair.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slots_repair.focus_mode = Control.FOCUS_ALL
	_slots_repair.pressed.connect(_repair_slot_previews)
	_slots_repair.focus_entered.connect(_on_overlay_focus.bind(_slots_repair))
	footer.add_child(_slots_repair)

	_slots_copy = Button.new()
	_slots_copy.name = "SlotsCopy"
	_slots_copy.custom_minimum_size = Vector2(0, BUTTON_HEIGHT)
	_slots_copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slots_copy.focus_mode = Control.FOCUS_ALL
	_slots_copy.pressed.connect(_copy_save_slots)
	_slots_copy.focus_entered.connect(_on_overlay_focus.bind(_slots_copy))
	footer.add_child(_slots_copy)

	_slots_export = Button.new()
	_slots_export.name = "SlotsExportTSV"
	_slots_export.custom_minimum_size = Vector2(0, BUTTON_HEIGHT)
	_slots_export.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slots_export.focus_mode = Control.FOCUS_ALL
	_slots_export.pressed.connect(_export_save_slots)
	_slots_export.focus_entered.connect(_on_overlay_focus.bind(_slots_export))
	footer.add_child(_slots_export)

	_slots_cancel = Button.new()
	_slots_cancel.name = "SlotsCancel"
	_slots_cancel.custom_minimum_size = Vector2(0, BUTTON_HEIGHT)
	_slots_cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slots_cancel.pressed.connect(_close_slot_picker)
	_slots_cancel.focus_entered.connect(_on_overlay_focus.bind(_slots_cancel))
	footer.add_child(_slots_cancel)

	# Footer hierarchy: slot maintenance stays neutral, the read-only exports
	# read as ghost actions, and Cancel keeps the visible safe exit.
	_apply_button_kind(_slots_duplicate, Design.BUTTON_SECONDARY)
	_apply_button_kind(_slots_repair, Design.BUTTON_SECONDARY)
	_apply_button_kind(_slots_copy, Design.BUTTON_GHOST)
	_apply_button_kind(_slots_export, Design.BUTTON_GHOST)
	_apply_button_kind(_slots_cancel, Design.BUTTON_SECONDARY)


func _refresh_slots_locale() -> void:
	if _slots_overlay == null:
		return
	_slots_title.text = _i18n.t("base.ui.menu.slots.title")
	_slots_hint_label.text = _i18n.t("base.ui.menu.slots.hint")
	_slots_cancel.text = _i18n.t("base.ui.menu.slots.cancel")
	if _slots_search != null:
		_slots_search_label.text = _i18n.t("base.ui.menu.slots.search")
		_slots_search.placeholder_text = _i18n.t("base.ui.menu.slots.search_hint")
		_slots_search.accessibility_name = _i18n.t("base.ui.menu.slots.a11y.search")
		_slots_search.accessibility_description = _i18n.t(
			"base.ui.menu.slots.a11y.search_hint")
	if _slots_duplicate != null:
		_slots_duplicate.text = _i18n.t("base.ui.menu.slots.duplicate")
		_slots_duplicate.accessibility_name = _i18n.t("base.ui.menu.slots.a11y.duplicate")
		_slots_duplicate.accessibility_description = _i18n.t(
			"base.ui.menu.slots.a11y.duplicate_hint")
	if _slots_repair != null:
		_slots_repair.text = _i18n.t("base.ui.menu.slots.repair")
		_slots_repair.accessibility_name = _i18n.t("base.ui.menu.slots.a11y.repair")
		_slots_repair.accessibility_description = _i18n.t(
			"base.ui.menu.slots.a11y.repair_hint")
	if _slots_copy != null:
		_slots_copy.text = _i18n.t("base.ui.menu.slots.copy_button")
		_slots_copy.accessibility_name = _i18n.t("base.ui.menu.slots.a11y.copy")
		_slots_copy.accessibility_description = _i18n.t(
			"base.ui.menu.slots.a11y.copy_hint")
	if _slots_export != null:
		_slots_export.text = _i18n.t("base.ui.menu.slots.export_button")
		_slots_export.accessibility_name = _i18n.t("base.ui.menu.slots.a11y.export")
		_slots_export.accessibility_description = _i18n.t(
			"base.ui.menu.slots.a11y.export_hint")
	if _slots_sort != null:
		_slots_sort_label.text = _i18n.t("base.ui.menu.slots.sort")
		var selected := _slot_sort_index()
		_slots_sort.clear()
		for mode in MenuSettings.SLOT_SORTS:
			_slots_sort.add_item(_i18n.t("base.ui.menu.slots.sort." + mode))
		_slots_sort.select(selected)
		_slots_sort.accessibility_name = _i18n.t("base.ui.menu.slots.a11y.sort")
		_slots_sort.accessibility_description = _i18n.t(
			"base.ui.menu.slots.a11y.sort_hint")
	_refresh_slot_rows()


func _refresh_slot_rows() -> void:
	if _slot_rows_box == null:
		return
	for child in _slot_rows_box.get_children():
		_slot_rows_box.remove_child(child)
		child.queue_free()
	_slot_buttons.clear()
	_slot_rename_buttons.clear()
	_slot_delete_buttons.clear()
	_slot_row_actions.clear()
	_rename_edit = null
	_confirm_delete_button = null
	_confirm_cancel_button = null
	_slot_all_entries = _slot_sort_entries(_slot_states())
	_slot_entries = _visible_slot_entries(_slot_all_entries)
	for state in _slot_entries:
		var entry: Dictionary = state
		var slot := int(entry["slot"])
		var readable := bool(entry["readable"])
		var present := bool(entry["present"])
		var corrupt := bool(entry["corrupt"])
		var row := HBoxContainer.new()
		row.name = "SlotRow%d" % slot
		row.add_theme_constant_override("separation", 6)
		_slot_rows_box.add_child(row)

		if _confirm_delete_slot == slot:
			_build_confirm_row(row, slot)
			continue
		if _rename_slot == slot:
			_build_rename_row(row, slot, str(entry.get("name", "")))
			continue

		var detail := _slot_detail_text(entry)
		var card_name: String = _i18n.t(
			"base.ui.menu.slots.a11y.empty_card", {"slot": slot}
		)
		if present and corrupt:
			card_name = _i18n.t("base.ui.menu.slots.a11y.corrupt_card", {"slot": slot})
		elif readable:
			var population := int(entry.get("population", -1))
			var age_days := int(entry.get("age_days", -1))
			var population_text: String = (
				_i18n.format_int(population) if population >= 0 else MISSING_FIELD
			)
			var day_text: String = (
				_i18n.format_int(age_days) if age_days >= 0 else MISSING_FIELD
			)
			var city_text := str(entry.get("city", ""))
			if city_text.is_empty():
				city_text = MISSING_FIELD
			card_name = _i18n.t("base.ui.menu.slots.a11y.card", {
				"city": city_text,
				"day": day_text,
				"population": population_text,
				"date": _save_date_label(int(entry["modified_unix"])),
			})
		var card_description: String = _i18n.t(
			"base.ui.menu.slots.a11y.row", {"slot": slot})
		if readable:
			card_description += " · " + _i18n.t(
				"base.ui.menu.slots.a11y.details",
				_slot_city_meta_args(entry))
			card_description += " · " + _slot_pack_badge_text(entry)
		var thumb_path := _slot_thumb_path(slot)
		if present and not corrupt and FileAccess.file_exists(thumb_path):
			var image := SaveSlots.load_thumbnail(thumb_path)
			if image != null and not image.is_empty():
				var thumb := TextureRect.new()
				thumb.name = "SlotThumb%d" % slot
				thumb.custom_minimum_size = Vector2(64, 36)
				thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
				thumb.texture = ImageTexture.create_from_image(image)
				thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
				thumb.accessibility_name = _i18n.t(
					"base.ui.menu.slots.thumb_a11y", {"slot": slot}
				)
				row.add_child(thumb)
		var button := Button.new()
		button.name = "Slot%d" % slot
		button.text = _i18n.t("base.ui.menu.slots.row", {"slot": slot, "detail": detail})
		button.custom_minimum_size = Vector2(SETTINGS_WIDTH - 236.0, BUTTON_HEIGHT)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.focus_mode = Control.FOCUS_ALL
		button.disabled = not readable
		_apply_slot_row_style(button, entry)
		button.accessibility_name = card_name
		button.accessibility_description = _a11y_clamp(card_description)
		button.focus_entered.connect(_on_overlay_focus.bind(button))
		button.pressed.connect(_on_slot_row_pressed.bind(slot))
		row.add_child(button)
		_slot_buttons[slot] = button
		var actions := {"main": button, "rename": null, "delete": null}
		if present:
			var rename_button := _slot_action_button(
				"Slot%dRename" % slot,
				_i18n.t("base.ui.menu.slots.rename"),
				_i18n.t("base.ui.menu.slots.a11y.rename", {"slot": slot}),
				_i18n.t("base.ui.menu.slots.a11y.rename_hint"),
			)
			rename_button.pressed.connect(_begin_rename.bind(slot))
			row.add_child(rename_button)
			_slot_rename_buttons[slot] = rename_button
			var delete_button := _slot_action_button(
				"Slot%dDelete" % slot,
				_i18n.t("base.ui.menu.slots.delete"),
				_i18n.t("base.ui.menu.slots.a11y.delete", {"slot": slot}),
				_i18n.t("base.ui.menu.slots.a11y.delete_hint"),
				Design.BUTTON_DANGER,
			)
			delete_button.pressed.connect(_begin_delete.bind(slot))
			row.add_child(delete_button)
			_slot_delete_buttons[slot] = delete_button
			actions["rename"] = rename_button
			actions["delete"] = delete_button
		_slot_row_actions[slot] = actions
	if _slots_no_match != null:
		var query := _slot_search_query.strip_edges()
		_slots_no_match.text = _i18n.t(
			"base.ui.menu.slots.no_match", {"query": query})
		_slots_no_match.visible = not query.is_empty() and _slot_entries.is_empty()
	_wire_slot_row_focus()
	if _slots_duplicate != null:
		# Duplicate reads the unfiltered model: a search must never hide the
		# only free slot or make the button lie about it.
		var has_source := not _readable_slots().is_empty()
		var has_free := false
		for state in _slot_all_entries:
			if _slot_is_free(int(state["slot"]), _slot_entries):
				has_free = true
				break
		_slots_duplicate.disabled = not (has_source and has_free)


## The visible detail line for a row. Shared with the search haystack so what a
## player can read is exactly what the query matches (`Empty` and `Corrupt save`
## included: a broken slot stays findable).
func _slot_detail_text(entry: Dictionary) -> String:
	var present := bool(entry.get("present", false))
	var corrupt := bool(entry.get("corrupt", false))
	var readable := bool(entry.get("readable", false))
	if present and corrupt:
		return _i18n.t("base.ui.menu.slots.corrupt")
	if not readable:
		return _i18n.t("base.ui.menu.slots.empty")
	var population := int(entry.get("population", -1))
	var age_days := int(entry.get("age_days", -1))
	var population_text: String = (
		_i18n.format_int(population) if population >= 0 else MISSING_FIELD
	)
	var day_text: String = (
		_i18n.format_int(age_days) if age_days >= 0 else MISSING_FIELD
	)
	var city_text := str(entry.get("city", ""))
	if city_text.is_empty():
		city_text = MISSING_FIELD
	var parts := PackedStringArray()
	parts.append(city_text)
	parts.append(_i18n.t("base.ui.menu.slots.meta", {
		"population": population_text,
		"day": day_text,
	}))
	parts.append(_i18n.t("base.ui.menu.slots.city_meta", _slot_city_meta_args(entry)))
	parts.append(_slot_pack_badge_text(entry))
	parts.append(_i18n.t("base.ui.menu.slots.saved", {
		"date": _save_date_label(int(entry.get("modified_unix", 0))),
	}))
	parts.append(_save_size_label(int(entry.get("size", 0))))
	parts.append(_i18n.t("base.ui.menu.slots.occupied"))
	return " · ".join(parts)


## Localized age/tier/building values for a card. Missing, unknown, or
## wrong-typed sidecar fields render as the localized missing marker, never a
## fabricated zero; the tier is shown 1-based in age order.
func _slot_city_meta_args(entry: Dictionary) -> Dictionary:
	var age_id := str(entry.get("city_age", ""))
	var age_text := MISSING_FIELD
	if not age_id.is_empty() and SaveSlots.CITY_AGE_IDS.has(age_id):
		var key := "base.ui.build_catalog.age.%s" % age_id
		if _i18n.has_key(key, _i18n.locale()):
			age_text = _i18n.t(key)
	var tier := int(entry.get("city_tier", -1))
	var tier_text: String = (
		_i18n.format_int(tier) if tier >= 1 else MISSING_FIELD
	)
	var buildings := int(entry.get("completed_buildings", -1))
	var buildings_text: String = (
		_i18n.format_int(buildings) if buildings >= 0 else MISSING_FIELD
	)
	return {
		"age": age_text,
		"tier": tier_text,
		"buildings": buildings_text,
	}


## Localized content-pack badge for a readable slot, or the localized missing
## marker when the display sidecar has no valid pack identity. The version is
## omitted from the badge when the save header did not carry one (bridge D-034
## v2 saves record id + checksum only).
func _slot_pack_badge_text(entry: Dictionary) -> String:
	var pack_id := SaveSlots.valid_content_pack_id(
		entry.get("content_pack_id", ""))
	if pack_id.is_empty():
		return MISSING_FIELD
	var version := SaveSlots.valid_content_pack_version(
		entry.get("content_pack_version", ""))
	if version.is_empty():
		return _i18n.t("base.ui.menu.slots.pack_badge_no_version", {
			"pack": pack_id,
		})
	return _i18n.t("base.ui.menu.slots.pack_badge", {
		"pack": pack_id,
		"version": version,
	})


## Apply the live search to the display-ordered model. A row that is being
## renamed or is waiting for a delete confirmation is always kept, so an
## in-flight edit can never be filtered out from under the focus.
func _visible_slot_entries(entries: Array) -> Array:
	var query := _slot_search_query.strip_edges()
	if query.is_empty():
		return entries
	var visible: Array = []
	for entry in entries:
		var item: Dictionary = entry
		if int(entry["slot"]) != _rename_slot and int(entry["slot"]) != _confirm_delete_slot:
			item = entry.duplicate()
			item["detail"] = _slot_detail_text(entry)
			if not SaveSlots.matches_query(SaveSlots.search_haystack(item), query):
				continue
		visible.append(entry)
	return visible


## Every keystroke rebuilds the rows: three slots, so a full rebuild is cheaper
## to reason about than an incremental filter, and the sort/slot model is
## untouched. Focus stays in the field.
func _on_slot_search_changed(text: String) -> void:
	_slot_search_query = text
	_refresh_slot_rows()
	_ring_target = _slots_search
	_update_focus_ring()


## Deliberately not persisted: the query is a view state, cleared whenever the
## picker opens or closes, and can never affect Continue or the save files.
func _clear_slot_search() -> void:
	_slot_search_query = ""
	if _slots_search != null:
		_slots_search.text = ""
	_refresh_slot_rows()
	if _slots_search != null and _slots_overlay != null and _slots_overlay.visible:
		_ring_target = _slots_search
		_slots_search.grab_focus()
		_update_focus_ring()


## Row chrome for one slot card. A readable save gets the shared list-row
## states; an unreadable one keeps a state tone instead of looking like a
## generic disabled button: danger for a corrupt save, muted for a present but
## unreadable file, faint for an empty slot. The overlay's external focus ring
## stays the focus indicator, so the button's own focus box remains empty.
func _apply_slot_row_style(button: Button, entry: Dictionary) -> void:
	Design.set_refresh_role(button, "slot_row", _render_slot_row_style.bind(button, entry))
	_render_slot_row_style(button, entry)


## Re-resolve one save-slot row from the active theme. Split from
## `_apply_slot_row_style` so a replay never rewrites the role registry.
func _render_slot_row_style(button: Button, entry: Dictionary) -> void:
	button.add_theme_stylebox_override("normal", Design.row_style(Design.ROW_NORMAL))
	button.add_theme_stylebox_override("hover", Design.row_style(Design.ROW_HOVER))
	button.add_theme_stylebox_override("pressed", Design.row_style(Design.ROW_SELECTED))
	var present := bool(entry.get("present", false))
	var corrupt := bool(entry.get("corrupt", false))
	var disabled_style := Design.row_style(Design.ROW_NORMAL)
	var disabled_role := "text_faint"
	if corrupt:
		disabled_style = Design.box(
			Color(Design.danger(), 0.10),
			Design.danger(),
			1,
			Design.RADIUS_SMALL,
			Vector4(Design.SPACE_XS, 0, Design.SPACE_XS, 0),
		)
		disabled_role = "danger"
	elif present:
		disabled_style = Design.box(
			Color(Design.surface_alt(), 0.6),
			Design.border(),
			1,
			Design.RADIUS_SMALL,
			Vector4(Design.SPACE_XS, 0, Design.SPACE_XS, 0),
		)
		disabled_role = "text_muted"
	button.add_theme_stylebox_override("disabled", disabled_style)
	Design.set_color_role(button, "font_color", "text")
	Design.set_color_role(button, "font_hover_color", "text")
	Design.set_color_role(button, "font_pressed_color", "text")
	Design.set_color_role(button, "font_disabled_color", disabled_role)


## One row action button. Bounded a11y name (what it does to which slot) plus a
## short description; the focus ring tracks it like every other control.
func _slot_action_button(
	node_name: String,
	label: String,
	a11y_name: String,
	a11y_hint: String,
	kind := Design.BUTTON_SECONDARY,
) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = label
	button.custom_minimum_size = Vector2(112, BUTTON_HEIGHT)
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_apply_button_kind(button, kind)
	button.accessibility_name = a11y_name
	button.accessibility_description = a11y_hint
	button.focus_entered.connect(_on_overlay_focus.bind(button))
	return button


func _build_rename_row(row: HBoxContainer, slot: int, current_name: String) -> void:
	var edit := LineEdit.new()
	edit.name = "Slot%dRenameEdit" % slot
	edit.text = current_name
	edit.max_length = SLOT_NAME_MAX
	edit.placeholder_text = _i18n.t("base.ui.menu.slots.rename_hint")
	edit.custom_minimum_size = Vector2(SETTINGS_WIDTH - 236.0, BUTTON_HEIGHT)
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.focus_mode = Control.FOCUS_ALL
	edit.accessibility_name = _i18n.t(
		"base.ui.menu.slots.a11y.rename", {"slot": slot}
	)
	edit.accessibility_description = _i18n.t("base.ui.menu.slots.a11y.rename_hint")
	edit.text_submitted.connect(_commit_rename.bind(slot))
	edit.gui_input.connect(_on_rename_input.bind(slot))
	edit.focus_entered.connect(_on_overlay_focus.bind(edit))
	row.add_child(edit)
	_rename_edit = edit
	var actions := {"main": null, "rename": null, "delete": null, "edit": edit}
	var save := _slot_action_button(
		"Slot%dRenameSave" % slot,
		_i18n.t("base.ui.menu.slots.rename_save"),
		_i18n.t("base.ui.menu.slots.a11y.rename_save", {"slot": slot}),
		_i18n.t("base.ui.menu.slots.a11y.rename_save_hint"),
		Design.BUTTON_PRIMARY,
	)
	save.pressed.connect(_commit_rename_field.bind(slot))
	row.add_child(save)
	actions["save"] = save
	var cancel := _slot_action_button(
		"Slot%dRenameCancel" % slot,
		_i18n.t("base.ui.menu.slots.confirm_cancel"),
		_i18n.t("base.ui.menu.slots.a11y.cancel"),
		_i18n.t("base.ui.menu.slots.a11y.rename_hint"),
		Design.BUTTON_GHOST,
	)
	cancel.pressed.connect(_cancel_rename.bind(slot))
	row.add_child(cancel)
	actions["cancel"] = cancel
	_slot_row_actions[slot] = actions


func _build_confirm_row(row: HBoxContainer, slot: int) -> void:
	var label := Label.new()
	label.name = "Slot%dConfirmLabel" % slot
	label.text = _i18n.t("base.ui.menu.slots.confirm", {"slot": slot})
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(label, "font_color", "text")
	row.add_child(label)
	var delete_button := _slot_action_button(
		"Slot%dConfirmDelete" % slot,
		_i18n.t("base.ui.menu.slots.confirm_delete"),
		_i18n.t("base.ui.menu.slots.a11y.delete", {"slot": slot}),
		_i18n.t("base.ui.menu.slots.a11y.confirm_hint"),
		Design.BUTTON_DANGER,
	)
	delete_button.pressed.connect(_confirm_delete.bind(slot))
	row.add_child(delete_button)
	_confirm_delete_button = delete_button
	var cancel_button := _slot_action_button(
		"Slot%dConfirmCancel" % slot,
		_i18n.t("base.ui.menu.slots.confirm_cancel"),
		_i18n.t("base.ui.menu.slots.a11y.cancel"),
		_i18n.t("base.ui.menu.slots.a11y.confirm_hint"),
	)
	cancel_button.pressed.connect(_cancel_delete.bind(slot))
	row.add_child(cancel_button)
	_confirm_cancel_button = cancel_button
	_slot_row_actions[slot] = {
		"main": null, "rename": null, "delete": null,
		"confirm_delete": delete_button, "cancel": cancel_button,
	}


## Up/Down walks rows, Left/Right cycles a row's actions, and focus wraps inside
## the overlay so D-pad cannot fall through to the menu behind the dim layer.
func _wire_slot_row_focus() -> void:
	if _slots_cancel == null:
		return
	var ordered: Array = []
	for state in _slot_entries:
		ordered.append(int(state["slot"]))
	var row_controls: Array = []
	for slot in ordered:
		var actions: Dictionary = _slot_row_actions.get(slot, {})
		var controls: Array = []
		for key in ["main", "edit", "save", "rename", "delete", "confirm_delete", "cancel"]:
			if actions.has(key) and actions[key] != null:
				controls.append(actions[key])
		row_controls.append(controls)
		for index in controls.size():
			var control: Control = controls[index]
			control.focus_neighbor_left = controls[
				(index - 1 + controls.size()) % controls.size()
			].get_path()
			control.focus_neighbor_right = controls[
				(index + 1) % controls.size()
			].get_path()
	var row_count := row_controls.size()
	for row_index in row_count:
		var controls: Array = row_controls[row_index]
		var previous: Array = row_controls[(row_index - 1 + row_count) % row_count]
		var next: Array = row_controls[(row_index + 1) % row_count]
		for index in controls.size():
			var control: Control = controls[index]
			control.focus_neighbor_top = previous[
				mini(index, previous.size() - 1)
			].get_path()
			control.focus_neighbor_bottom = next[
				mini(index, next.size() - 1)
			].get_path()
	if row_count > 0:
		var first: Array = row_controls[0]
		var last: Array = row_controls[row_count - 1]
		first[0].focus_neighbor_top = last[0].get_path()
		last[0].focus_neighbor_bottom = first[0].get_path()
		_slots_cancel.focus_neighbor_top = last[last.size() - 1].get_path()
		_slots_cancel.focus_neighbor_bottom = first[0].get_path()
		last[last.size() - 1].focus_neighbor_bottom = _slots_cancel.get_path()
		first[0].focus_neighbor_top = last[0].get_path()
	var footer_controls: Array = []
	if _slots_duplicate != null:
		footer_controls.append(_slots_duplicate)
	if _slots_repair != null:
		footer_controls.append(_slots_repair)
	if _slots_copy != null:
		footer_controls.append(_slots_copy)
	if _slots_export != null:
		footer_controls.append(_slots_export)
	if _slots_cancel != null:
		footer_controls.append(_slots_cancel)
	for index in footer_controls.size():
		var control: Control = footer_controls[index]
		control.focus_neighbor_left = footer_controls[
			(index - 1 + footer_controls.size()) % footer_controls.size()
		].get_path()
		control.focus_neighbor_right = footer_controls[
			(index + 1) % footer_controls.size()
		].get_path()
		if row_count > 0:
			var last_controls: Array = row_controls[row_count - 1]
			var first_controls: Array = row_controls[0]
			control.focus_neighbor_top = last_controls[
				last_controls.size() - 1
			].get_path()
			control.focus_neighbor_bottom = first_controls[0].get_path()
		elif _slots_search != null:
			control.focus_neighbor_top = _slots_search.get_path()
			control.focus_neighbor_bottom = _slots_search.get_path()
	# Search sits above sort, both above the rows, and the footer wraps back to
	# search: search ⇄ sort ⇄ rows ⇄ footer ⇄ search, so D-pad and Tab reach
	# every control and never fall through to the menu behind the dim layer.
	if _slots_search != null:
		_slots_search.focus_neighbor_top = _slots_cancel.get_path()
		_slots_search.focus_neighbor_bottom = (
			_slots_sort.get_path() if _slots_sort != null else _slots_cancel.get_path()
		)
		_slots_cancel.focus_neighbor_bottom = _slots_search.get_path()
	if _slots_sort != null:
		_slots_sort.focus_neighbor_top = (
			_slots_search.get_path() if _slots_search != null else _slots_cancel.get_path()
		)
		if row_count > 0:
			var first_controls: Array = row_controls[0]
			first_controls[0].focus_neighbor_top = _slots_sort.get_path()
			_slots_sort.focus_neighbor_bottom = first_controls[0].get_path()
		else:
			_slots_sort.focus_neighbor_bottom = _slots_cancel.get_path()


func _slot_state(slot: int) -> Dictionary:
	for state in _slot_states():
		if int(state["slot"]) == slot:
			return state
	return {}


func _begin_rename(slot: int) -> void:
	# A delete confirmation owns the row. Renaming must never race it, so the
	# action refuses instead of silently clearing the pending confirmation.
	if _confirm_delete_slot != 0:
		return
	var state := _slot_state(slot)
	if not bool(state.get("present", false)):
		return
	_rename_slot = slot
	_refresh_slot_rows()
	if _rename_edit != null:
		_rename_edit.grab_focus()
		_rename_edit.caret_column = _rename_edit.text.length()
		_ring_target = _rename_edit
		_update_focus_ring()


## Save button path: read the live field text so the button and Enter cannot
## diverge, and never bind a stale copy of the text.
func _commit_rename_field(slot: int) -> void:
	if _rename_edit == null:
		return
	_commit_rename(_rename_edit.text, slot)


## Enter/Save commits a name. A blank name is refused: the field stays open with
## focus and the picker explains why, so an accidental Enter never wipes a name.
## A name past `SLOT_NAME_MAX` is clamped and the status line says so. Every
## write goes through `SaveSlots.write_meta`, so the save JSON is never opened
## or rewritten and duplicate names stay allowed.
func _commit_rename(text: String, slot: int) -> void:
	if _rename_slot != slot:
		return
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		var empty_hint: String = _i18n.t("base.ui.menu.slots.rename_empty")
		_set_slot_status(empty_hint)
		if _rename_edit != null:
			_rename_edit.accessibility_description = _i18n.t(
				"base.ui.menu.slots.a11y.rename_empty")
			_rename_edit.grab_focus()
			_ring_target = _rename_edit
			_update_focus_ring()
		return
	var clamped := trimmed.length() > SLOT_NAME_MAX
	var name := _normalize_slot_name(trimmed)
	_write_slot_meta(slot, name)
	_rename_slot = 0
	_rename_edit = null
	_refresh_slot_rows()
	_focus_slot_row(slot)
	if clamped:
		_set_slot_status(_i18n.t(
			"base.ui.menu.slots.rename_clamped", {"max": SLOT_NAME_MAX}))
	else:
		_set_slot_status("")


func _cancel_rename(slot: int) -> void:
	_rename_slot = 0
	_rename_edit = null
	_refresh_slot_rows()
	_focus_slot_row(slot)


## Esc/B inside the inline editor cancels the rename, not the whole picker.
func _on_rename_input(event: InputEvent, slot: int) -> void:
	if event.is_action_pressed("ui_cancel"):
		_rename_edit.accept_event()
		_cancel_rename(slot)


func _begin_delete(slot: int) -> void:
	var state := _slot_state(slot)
	if not bool(state.get("present", false)):
		return
	_rename_slot = 0
	_rename_edit = null
	_confirm_delete_slot = slot
	_refresh_slot_rows()
	if _confirm_cancel_button != null:
		_confirm_cancel_button.grab_focus()
		_ring_target = _confirm_cancel_button
		_update_focus_ring()


func _confirm_delete(slot: int) -> void:
	_delete_slot_files(slot)
	_confirm_delete_slot = 0
	_refresh_slot_rows()
	_focus_slot_row(slot)


func _cancel_delete(slot: int) -> void:
	_confirm_delete_slot = 0
	_refresh_slot_rows()
	_focus_slot_row(slot)


## Focus a row after a rebuild. A row that just became empty falls through to
## Cancel so focus never sticks on a disabled button.
func _focus_slot_row(slot: int) -> void:
	var button: Button = _slot_buttons.get(slot)
	if button != null and not button.disabled:
		button.grab_focus()
		_ring_target = button
	elif _slots_cancel != null:
		_slots_cancel.grab_focus()
		_ring_target = _slots_cancel
	_update_focus_ring()


func _open_slot_picker() -> void:
	if _slots_overlay == null:
		return
	_rename_slot = 0
	_rename_edit = null
	_confirm_delete_slot = 0
	_slot_search_query = ""
	if _slots_search != null:
		_slots_search.text = ""
	_refresh_slots_locale()
	_slots_overlay.visible = true
	_set_menu_focusable(false)
	var newest := _newest_readable_slot()
	_slot_focus_slot = newest
	var focus_button: Button = _slot_buttons.get(newest if newest > 0 else 1)
	if focus_button != null and not focus_button.disabled:
		focus_button.grab_focus()
	else:
		_slots_cancel.grab_focus()


func _close_slot_picker() -> void:
	_rename_slot = 0
	_rename_edit = null
	_confirm_delete_slot = 0
	_confirm_delete_button = null
	_confirm_cancel_button = null
	_slot_search_query = ""
	if _slots_search != null:
		_slots_search.text = ""
	if _slots_overlay == null:
		return
	_slots_overlay.visible = false
	_set_menu_focusable(true)
	_set_focus(0)


func _on_slot_row_pressed(slot: int) -> void:
	_close_slot_picker()
	_resume_slot(slot)


func _resume_slot(slot: int) -> void:
	AppState.set_slot(slot)
	AppState.resume_requested = true
	if _smoke_mode:
		return
	var resume_error := get_tree().change_scene_to_file(RESUME_SCENE)
	if resume_error != OK:
		AppState.resume_requested = false
		push_error("main_menu: could not open %s (error %d)" % [RESUME_SCENE, resume_error])


## Show the read-only local content refusal carried back from the world scene.
## The old save is never opened for write; retry hands the same slot back to the
## world scene for a fresh strict load, and close simply returns to the menu.
func _show_local_content_mismatch(failure: Dictionary) -> void:
	if _content_mismatch_screen == null or not is_instance_valid(_content_mismatch_screen):
		_content_mismatch_screen = ContentMismatchScene.instantiate()
		_content_mismatch_screen.name = "ContentMismatch"
		_content_mismatch_screen.configure(true, _i18n.locale() if _i18n != null else "")
		add_child(_content_mismatch_screen)
		_content_mismatch_screen.retry_requested.connect(_on_content_mismatch_retry)
		_content_mismatch_screen.quit_requested.connect(_on_content_mismatch_close)
	_content_mismatch_screen.configure(true, _i18n.locale() if _i18n != null else "")
	_content_mismatch_screen.set_local_failure(
		str(failure.get("code", "")),
		str(failure.get("message", "")),
		str(failure.get("detail", ""))
	)
	_set_menu_focusable(false)


func _on_content_mismatch_retry() -> void:
	if _content_mismatch_screen == null or not _content_mismatch_screen.visible:
		return
	# Hand the same slot to the world scene for another strict, no-write load.
	_resume_slot(AppState.selected_slot)


func _on_content_mismatch_close() -> void:
	if _content_mismatch_screen != null and is_instance_valid(_content_mismatch_screen):
		_content_mismatch_screen.visible = false
	_set_menu_focusable(true)
	_set_focus(0)


func _run_slot_rename_smoke() -> void:
	var checks := 0
	var failures: PackedStringArray = []
	var slot_dir := _slot_root_dir().path_join(SLOT_DIR)
	DirAccess.make_dir_recursive_absolute(slot_dir)
	for slot in [1, 2, 3]:
		for path in [_slot_save_path(slot), _slot_meta_path(slot)]:
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(path)
	var compact := "{\"format_version\":1,\"fixture\":\"rename\"}"
	checks += 1
	if not _write_slot_fixture(_slot_save_path(1), compact):
		failures.append("write")
	checks += 1
	if not _write_slot_meta(1, "Old"):
		failures.append("meta")
	var bytes_before := FileAccess.get_file_as_bytes(
		ProjectSettings.globalize_path(_slot_save_path(1)))

	_open_slot_picker()
	# Save button commits the live field text.
	_begin_rename(1)
	checks += 1
	if _rename_slot != 1 or _rename_edit == null:
		failures.append("begin")
	_rename_edit.text = "  New Name  "
	_commit_rename_field(1)
	checks += 1
	if _rename_slot != 0 or str(_read_slot_meta(1).get("name", "")) != "New Name":
		failures.append("commit")

	# Cancel discards the draft.
	_begin_rename(1)
	if _rename_edit != null:
		_rename_edit.text = "Discarded"
	_cancel_rename(1)
	checks += 1
	if str(_read_slot_meta(1).get("name", "")) != "New Name" or _rename_slot != 0:
		failures.append("cancel")

	# Blank names are refused with a localized hint and the editor stays open.
	_begin_rename(1)
	if _rename_edit != null:
		_rename_edit.text = "   "
	_commit_rename_field(1)
	checks += 1
	if _rename_slot != 1 \
			or _slots_status_label.text != _i18n.t("base.ui.menu.slots.rename_empty") \
			or str(_read_slot_meta(1).get("name", "")) != "New Name":
		failures.append("empty")
	_cancel_rename(1)

	# Long names clamp to 24 and keep the world bytes untouched.
	_begin_rename(1)
	if _rename_edit != null:
		_rename_edit.text = "0123456789012345678901234567890"
	_commit_rename_field(1)
	checks += 1
	if str(_read_slot_meta(1).get("name", "")).length() != 24:
		failures.append("clamp")
	checks += 1
	if bytes_before != FileAccess.get_file_as_bytes(
			ProjectSettings.globalize_path(_slot_save_path(1))):
		failures.append("bytes")

	# A delete confirmation owns the row.
	_confirm_delete_slot = 1
	_begin_rename(1)
	checks += 1
	if _rename_slot != 0:
		failures.append("delete_guard")
	_confirm_delete_slot = 0

	# Save joins the per-row pad ring and both locales label it.
	_begin_rename(1)
	var actions: Dictionary = _slot_row_actions.get(1, {})
	checks += 1
	if not actions.has("save") \
			or (actions["save"] as Button).focus_mode != Control.FOCUS_ALL:
		failures.append("pad")
	var german = WorldI18n.new("de")
	checks += 1
	if german.t("base.ui.menu.slots.rename_save") \
			== _i18n.t("base.ui.menu.slots.rename_save") \
			or _i18n.t("base.ui.menu.slots.rename_save").contains("!"):
		failures.append("i18n")
	_cancel_rename(1)

	print(
		"SLOT_RENAME status=%s checks=%d commit=%d cancel=%d empty=%d clamp=%d bytes=%d pad=%d i18n=%d"
		% [
			"ok" if failures.is_empty() else "failed", checks,
			int(not failures.has("commit")), int(not failures.has("cancel")),
			int(not failures.has("empty")), int(not failures.has("clamp")),
			int(not failures.has("bytes")), int(not failures.has("pad")),
			int(not failures.has("i18n")),
		]
	)
	if not failures.is_empty():
		for failure in failures:
			printerr("SLOT_RENAME_FAIL %s" % failure)
		_remove_slots_fixture(SMOKE_RENAME_DIR)
		get_tree().quit(1)
		return
	_close_slot_picker()
	_remove_slots_fixture(SMOKE_RENAME_DIR)
	get_tree().quit(0)


func _run_slot_copy_smoke() -> void:
	var checks := 0
	var failures: PackedStringArray = []
	var slot_dir := _slot_root_dir().path_join(SLOT_DIR)
	DirAccess.make_dir_recursive_absolute(slot_dir)
	for slot in [1, 2, 3]:
		for path in [_slot_save_path(slot), _slot_meta_path(slot)]:
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(path)

	var compact := "{\"format_version\":1,\"fixture\":\"one\"}"
	var pretty := "{\n  \"format_version\": 1\n}"
	checks += 1
	if not _write_slot_fixture(_slot_save_path(1), compact):
		failures.append("slot1_write")
	checks += 1
	if not _write_slot_fixture(_slot_save_path(2), pretty):
		failures.append("slot2_write")
	checks += 1
	if not _write_slot_meta(1, "Harbor"):
		failures.append("meta1_write")
	checks += 1
	if not _write_slot_meta(2, "Other"):
		failures.append("meta2_write")
	var source_meta_before := JSON.stringify(_read_slot_meta(1))
	var other_meta_before := JSON.stringify(_read_slot_meta(2))

	_open_slot_picker()
	checks += 1
	if _slots_overlay == null or not _slots_overlay.visible:
		failures.append("overlay")
	checks += 1
	if _slots_duplicate == null or _slots_duplicate.disabled:
		failures.append("duplicate_disabled")

	_slot_focus_slot = 1
	var copy := _duplicate_focused_slot()
	checks += 1
	if not bool(copy.get("ok", false)) or int(copy.get("target", 0)) != 3:
		failures.append("copy_result")
	checks += 1
	var copied := FileAccess.get_file_as_bytes(
		ProjectSettings.globalize_path(_slot_save_path(3)))
	checks += 1
	if copied != compact.to_utf8_buffer():
		failures.append("byte_equal")
	var target_meta := _read_slot_meta(3)
	checks += 1
	var suffix: String = _i18n.t("base.ui.menu.slots.copy_suffix")
	if not str(target_meta.get("name", "")).ends_with(suffix):
		failures.append("copy_suffix")
	checks += 1
	if str(target_meta.get("name", "")) == "Harbor":
		failures.append("copy_renamed")
	checks += 1
	if JSON.stringify(_read_slot_meta(1)) != source_meta_before:
		failures.append("source_meta_changed")
	checks += 1
	if JSON.stringify(_read_slot_meta(2)) != other_meta_before:
		failures.append("other_meta_changed")
	checks += 1
	if int(target_meta.get("updated_unix", 0)) <= 0:
		failures.append("copy_timestamp")

	var full := _duplicate_focused_slot()
	checks += 1
	if bool(full.get("ok", true)) or str(full.get("reason", "")) != "full":
		failures.append("full_refused")
	checks += 1
	if FileAccess.get_file_as_bytes(
			ProjectSettings.globalize_path(_slot_save_path(3))) != copied:
		failures.append("full_unchanged")
	checks += 1
	if not _slots_duplicate.disabled:
		failures.append("full_disabled")

	_i18n.set_locale("de")
	_refresh_slots_locale()
	checks += 1
	if _slots_duplicate.text.strip_edges().is_empty() or not _slots_duplicate.text.contains(
			_i18n.t("base.ui.menu.slots.duplicate")):
		failures.append("de_label")
	checks += 1
	if not _slot_buttons[1].text.contains("Bev."):
		failures.append("de_meta")
	_i18n.set_locale("en")
	_refresh_slots_locale()

	if failures.is_empty():
		print("MAIN_MENU_SLOTS_COPY status=ok checks=%d copied=1 full=1" % checks)
		get_tree().quit(0)
	else:
		for failure in failures:
			printerr("MAIN_MENU_SLOTS_COPY_FAIL %s" % failure)
		get_tree().quit(1)


func _run_slots_smoke() -> void:
	var checks := 0
	var meta_checks := 0
	var failures: PackedStringArray = []
	var slot_dir := _slot_root_dir().path_join(SLOT_DIR)
	DirAccess.make_dir_recursive_absolute(slot_dir)
	for name in SLOT_FILES:
		for stale in [
			slot_dir.path_join(name),
			slot_dir.path_join(SLOT_META_TEMPLATE % (SLOT_FILES.find(name) + 1)),
			slot_dir.path_join(SLOT_INFO_TEMPLATE % (SLOT_FILES.find(name) + 1)),
		]:
			if FileAccess.file_exists(stale):
				DirAccess.remove_absolute(stale)

	# At ready every row was empty: no row may expose rename/delete.
	checks += 1
	if not _slot_rename_buttons.is_empty() or not _slot_delete_buttons.is_empty():
		failures.append("empty_rows_no_actions")

	# Slot 1 and 2 are readable, slot 3 is corrupt; all three are present.
	var slot1_text := "{\"format_version\":1,\"fixture\":\"one\"}"
	checks += 1
	if not _write_slot_fixture(_slot_save_path(1), slot1_text):
		failures.append("slot1_write")
	checks += 1
	if not _write_slot_fixture(_slot_save_path(2), "{\"format_version\":1}"):
		failures.append("slot2_write")
	checks += 1
	if not _write_slot_fixture(_slot_save_path(3), "{not json"):
		failures.append("slot3_write")

	var thumb_image := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	thumb_image.fill(Color(0.2, 0.6, 0.9))
	checks += 1
	if thumb_image.save_png(_slot_thumb_path(1)) != OK:
		failures.append("thumb_write")

	var states := _slot_states()
	checks += 1
	if states.size() != 3:
		failures.append("states")
	var readable := _readable_slots()
	checks += 1
	if readable.size() != 2:
		failures.append("readable")
	checks += 1
	if _newest_readable_slot() != 2:
		failures.append("newest")
	checks += 1
	if not _has_corrupt_slot():
		failures.append("corrupt")

	# Slot info: population and age render only when both are valid.
	_write_slot_fixture(
		_slot_info_path(1),
		JSON.stringify({"version": 1, "population": 1234, "age_days": 12})
	)
	_write_slot_fixture(
		_slot_info_path(2),
		JSON.stringify({"version": 1, "population": -5, "age_days": "x"})
	)
	_refresh_slot_rows()
	var meta_text: String = _i18n.t("base.ui.menu.slots.meta", {
		"population": _i18n.format_int(1234),
		"day": _i18n.format_int(12),
	})
	checks += 1
	meta_checks += 1
	if not _slot_buttons[1].text.contains(meta_text):
		failures.append("slot_meta")
	checks += 1
	meta_checks += 1
	if _slot_buttons[2].text.contains(_i18n.format_int(1234)):
		failures.append("slot_meta_invalid")

	_open_slot_picker()
	checks += 1
	if not _slots_overlay.visible or _slot_buttons.size() != 3:
		failures.append("overlay")
	checks += 1
	if (_slot_buttons[1] as Button).disabled or (_slot_buttons[2] as Button).disabled:
		failures.append("readable_enabled")
	checks += 1
	if not (_slot_buttons[3] as Button).disabled:
		failures.append("corrupt_enabled")
	var thumb_row := _slot_rows_box.get_node_or_null("SlotRow1")
	checks += 1
	if thumb_row == null or thumb_row.get_node_or_null("SlotThumb1") == null:
		failures.append("thumb_row")
	checks += 1
	if thumb_row != null and thumb_row.get_node_or_null("SlotThumb2") != null:
		failures.append("thumb_absent")
	checks += 1
	if (
		not _slot_rename_buttons.has(1) or not _slot_delete_buttons.has(1)
		or not _slot_rename_buttons.has(3) or not _slot_delete_buttons.has(3)
	):
		failures.append("present_actions")
	checks += 1
	if (_slot_buttons[1].focus_neighbor_right != (_slot_rename_buttons[1] as Control).get_path()):
		failures.append("focus_actions")

	# Rename slot 1 through the real button: 33 chars + padding -> 24 trimmed.
	var raw_name := "   ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456   "
	var name_expected := "ABCDEFGHIJKLMNOPQRSTUVWX"
	(_slot_rename_buttons[1] as Button).pressed.emit()
	checks += 1
	if _rename_slot != 1 or _rename_edit == null:
		failures.append("rename_open")
	checks += 1
	if _rename_edit.max_length != SLOT_NAME_MAX:
		failures.append("rename_max")
	checks += 1
	if _normalize_slot_name(raw_name) != name_expected:
		failures.append("rename_normalize")
	_rename_edit.text_submitted.emit(raw_name)
	var meta := _read_slot_meta(1)
	checks += 1
	if str(meta.get("name", "")) != name_expected:
		failures.append("rename_meta")
	checks += 1
	if FileAccess.get_file_as_string(_slot_save_path(1)) != slot1_text:
		failures.append("rename_save_bytes")
	checks += 1
	var renamed_entry := _slot_state(1)
	if str(renamed_entry.get("name", "")) != name_expected:
		failures.append("rename_state")
	checks += 1
	if not (_slot_buttons[1] as Button).text.contains(name_expected):
		failures.append("rename_display")
	checks += 1
	if not (_slot_buttons[1] as Button).text.contains(" · "):
		failures.append("rename_detail")

	# Esc/cancel leaves the sidecar untouched.
	(_slot_rename_buttons[2] as Button).pressed.emit()
	_cancel_rename(2)
	checks += 1
	if FileAccess.file_exists(_slot_meta_path(2)) or _rename_slot != 0:
		failures.append("rename_cancel")

	# Delete needs one confirmation: Cancel keeps both files, Delete removes
	# the save and the sidecar for slot 1, then the corrupt slot 3.
	(_slot_delete_buttons[1] as Button).pressed.emit()
	checks += 1
	if _confirm_delete_slot != 1 or _confirm_cancel_button == null:
		failures.append("delete_confirm_open")
	checks += 1
	if not _confirm_cancel_button.has_focus():
		failures.append("delete_cancel_focus")
	_confirm_cancel_button.pressed.emit()
	checks += 1
	if (
		_confirm_delete_slot != 0
		or not FileAccess.file_exists(_slot_save_path(1))
		or not FileAccess.file_exists(_slot_meta_path(1))
	):
		failures.append("delete_cancel")
	(_slot_delete_buttons[1] as Button).pressed.emit()
	_confirm_delete_button.pressed.emit()
	checks += 1
	if FileAccess.file_exists(_slot_save_path(1)) or FileAccess.file_exists(_slot_meta_path(1)):
		failures.append("delete_files")
	checks += 1
	if bool(_slot_state(1).get("present", true)):
		failures.append("delete_state")
	(_slot_delete_buttons[3] as Button).pressed.emit()
	_confirm_delete_button.pressed.emit()
	checks += 1
	if FileAccess.file_exists(_slot_save_path(3)) or bool(_slot_state(3).get("present", true)):
		failures.append("delete_corrupt")
	checks += 1
	if not FileAccess.file_exists(_slot_save_path(2)) or not bool(_slot_state(2).get("readable", false)):
		failures.append("slot2_intact")

	# EN/DE strings and accessibility names for every row action.
	_apply_locale("en")
	checks += 1
	var keys_ok := true
	for key in [
		"base.ui.menu.slots.rename",
		"base.ui.menu.slots.delete",
		"base.ui.menu.slots.confirm",
		"base.ui.menu.slots.rename_hint",
		"base.ui.menu.slots.a11y.rename",
		"base.ui.menu.slots.a11y.delete",
		"base.ui.menu.slots.a11y.row",
		"base.ui.menu.slots.a11y.rename_hint",
		"base.ui.menu.slots.a11y.delete_hint",
		"base.ui.menu.slots.a11y.confirm_hint",
		"base.ui.menu.slots.repair",
		"base.ui.menu.slots.repair_result",
		"base.ui.menu.slots.repair_result_corrupt",
		"base.ui.menu.slots.repair_clean",
		"base.ui.menu.slots.a11y.repair",
		"base.ui.menu.slots.a11y.repair_hint",
		"base.ui.menu.slots.a11y.cancel",
		"base.ui.menu.slots.sort",
		"base.ui.menu.slots.sort.name",
		"base.ui.menu.slots.sort.population",
		"base.ui.menu.slots.sort.age",
		"base.ui.menu.slots.sort.saved",
		"base.ui.menu.slots.a11y.sort",
		"base.ui.menu.slots.a11y.sort_hint",
	]:
		if not _i18n.has_key(key, "en") or not _i18n.has_key(key, "de"):
			keys_ok = false
	if not keys_ok:
		failures.append("i18n_keys")
	checks += 1
	if (
		(_slot_rename_buttons[2] as Button).text != _i18n.t("base.ui.menu.slots.rename")
		or (_slot_delete_buttons[2] as Button).text != _i18n.t("base.ui.menu.slots.delete")
	):
		failures.append("en_labels")
	checks += 1
	var en_rename_a11y: String = (_slot_rename_buttons[2] as Button).accessibility_name
	if en_rename_a11y.is_empty() or en_rename_a11y.contains("!base.ui."):
		failures.append("a11y_en")
	_apply_locale("de")
	checks += 1
	var de_rename_a11y: String = (_slot_rename_buttons[2] as Button).accessibility_name
	if (
		de_rename_a11y.is_empty()
		or de_rename_a11y.contains("!base.ui.")
		or de_rename_a11y == en_rename_a11y
		or (_slot_rename_buttons[2] as Button).text != _i18n.t("base.ui.menu.slots.rename")
	):
		failures.append("a11y_de")
	_apply_locale("en")

	# Selecting a row still hands the slot off to the world scene.
	AppState.set_slot(1)
	_on_slot_row_pressed(2)
	checks += 1
	if AppState.selected_slot != 2 or not AppState.resume_requested:
		failures.append("select")
	checks += 1
	if _slots_overlay.visible:
		failures.append("close")
	AppState.resume_requested = false
	AppState.set_slot(1)

	# Slot summary: unnamed single, named single, multi, empty.
	checks += 1
	if _slot_summary_text(_slot_states()).is_empty():
		failures.append("summary_unnamed")
	_write_slot_meta(2, "Harbor")
	checks += 1
	if not _slot_summary_text(_slot_states()).contains("Harbor"):
		failures.append("summary_named")
	_write_slot_fixture(_slot_save_path(1), "{\"format_version\":1}")
	checks += 1
	if _slot_summary_text(_slot_states()).is_empty() or not _slot_summary_text(_slot_states()).contains("·"):
		failures.append("summary_multi")
	_remove_slots_fixture()
	checks += 1
	if not _slot_summary_text(_slot_states()).is_empty():
		failures.append("summary_empty")
	print("MAIN_MENU_SUMMARY status=ok checks=4 named=1 multi=1")

	# Save-list sort (docs/101): display-only order, persisted choice, missing
	# metadata last, slot tie-break, and rename-after-sort still targeting the
	# same slot file.
	_remove_slots_fixture()
	var save1 := "{\"format_version\":1,\"fixture\":\"sort1\"}"
	var save2 := "{\"format_version\":1,\"fixture\":\"sort2\"}"
	var save3 := "{\"format_version\":1,\"fixture\":\"sort3\"}"
	var saves := {1: save1, 2: save2, 3: save3}
	for slot in [1, 2, 3]:
		_write_slot_fixture(_slot_save_path(slot), str(saves[slot]))
	_slot_sort = MenuSettings.DEFAULT_SLOT_SORT
	_refresh_slot_rows()
	checks += 1
	if _slot_order(_slot_entries) != [1, 2, 3] or _slot_sort != "name":
		failures.append("sort_name")
	# Slot 1 has no info sidecar: missing metadata sorts last in both modes.
	_write_slot_fixture(
		_slot_info_path(2), JSON.stringify({"population": 500, "age_days": 40})
	)
	_write_slot_fixture(
		_slot_info_path(3), JSON.stringify({"population": 2000, "age_days": 10})
	)
	checks += 1
	if _slot_order(_slot_sort_entries(_slot_states(), "population")) != [3, 2, 1]:
		failures.append("sort_population")
	checks += 1
	if _slot_order(_slot_sort_entries(_slot_states(), "age")) != [2, 3, 1]:
		failures.append("sort_age")
	checks += 1
	if _slot_order(_slot_sort_entries(_slot_states(), "population"))[2] != 1:
		failures.append("sort_missing_last")
	# Equal populations fall back to slot order while age still sorts.
	_write_slot_fixture(
		_slot_info_path(1), JSON.stringify({"population": 500, "age_days": 40})
	)
	_write_slot_fixture(
		_slot_info_path(2), JSON.stringify({"population": 500, "age_days": 10})
	)
	_write_slot_fixture(
		_slot_info_path(3), JSON.stringify({"population": 500, "age_days": 20})
	)
	checks += 1
	if _slot_order(_slot_sort_entries(_slot_states(), "population")) != [1, 2, 3]:
		failures.append("sort_tie")
	checks += 1
	if _slot_order(_slot_sort_entries(_slot_states(), "age")) != [1, 3, 2]:
		failures.append("sort_age_tie")
	# Saved-time sort: newest modification first, missing files last, slot
	# tie-break when timestamps are equal.
	var saved_states := [
		{"slot": 1, "present": true, "modified_unix": 100},
		{"slot": 2, "present": true, "modified_unix": 300},
		{"slot": 3, "present": false, "modified_unix": 0},
	]
	checks += 1
	if _slot_order(_slot_sort_entries(saved_states, "saved")) != [2, 1, 3]:
		failures.append("sort_saved")
	saved_states[2] = {"slot": 3, "present": true, "modified_unix": 100}
	checks += 1
	if _slot_order(_slot_sort_entries(saved_states, "saved")) != [2, 1, 3]:
		failures.append("sort_saved_tie")
	saved_states[1] = {"slot": 2, "present": false, "modified_unix": 999}
	checks += 1
	if _slot_order(_slot_sort_entries(saved_states, "saved")) != [1, 3, 2]:
		failures.append("sort_saved_missing_present")
	# The control is a focus stop; opening the picker leaves focus on a row.
	_open_slot_picker()
	checks += 1
	if (
		_slots_sort == null
		or _slots_sort.focus_mode != Control.FOCUS_ALL
		or _slots_sort.item_count != MenuSettings.SLOT_SORTS.size()
		or _slots_sort.selected != _slot_sort_index()
	):
		failures.append("sort_control")
	var focus_owner := get_viewport().gui_get_focus_owner()
	checks += 1
	if (
		_slots_sort.has_focus()
		or focus_owner == null
		or not _slot_buttons.values().has(focus_owner)
	):
		failures.append("sort_open_focus")
	# Persist a change, then reload it from the isolated settings file.
	_slot_sort = "name"
	_on_slot_sort_selected(1)
	checks += 1
	if str(MenuSettings.load_from(_settings_path).get("slot_sort", "")) != "population":
		failures.append("sort_persist")
	# A full Settings save that omits the sort preserves the last choice.
	checks += 1
	if (
		MenuSettings.save_to(_settings_path, 55, false) != OK
		or str(MenuSettings.load_from(_settings_path).get("slot_sort", "")) != "population"
	):
		failures.append("sort_settings_preserve")
	_slot_sort = "name"
	_load_settings()
	checks += 1
	if _slot_sort != "population":
		failures.append("sort_reload")
	_slot_sort = "name"
	_on_slot_sort_selected(3)
	checks += 1
	if str(MenuSettings.load_from(_settings_path).get("slot_sort", "")) != "saved":
		failures.append("sort_saved_persist")
	_slot_sort = "name"
	_load_settings()
	checks += 1
	if _slot_sort != "saved":
		failures.append("sort_saved_reload")
	# A hand-edited bad value and a missing key both fall back to Name.
	var bad_settings := ConfigFile.new()
	bad_settings.set_value("gameplay", "slot_sort", "sideways")
	bad_settings.save(_settings_path)
	_slot_sort = "population"
	_load_settings()
	checks += 1
	if (
		_slot_sort != "name"
		or MenuSettings.sanitize_slot_sort(5) != "name"
		or MenuSettings.sanitize_slot_sort("POPULATION") != "population"
	):
		failures.append("sort_invalid")
	if FileAccess.file_exists(_settings_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_settings_path))
	_slot_sort = "population"
	_load_settings()
	checks += 1
	if _slot_sort != "name":
		failures.append("sort_absent")
	# Rename after sorting: rows display population order, but the action still
	# writes slot 2's sidecar and never touches its save JSON.
	_write_slot_fixture(
		_slot_info_path(1), JSON.stringify({"population": 100, "age_days": 1})
	)
	_write_slot_fixture(
		_slot_info_path(2), JSON.stringify({"population": 900, "age_days": 50})
	)
	_write_slot_fixture(
		_slot_info_path(3), JSON.stringify({"population": 500, "age_days": 20})
	)
	_slot_sort = "population"
	_refresh_slot_rows()
	checks += 1
	if _slot_order(_slot_entries) != [2, 3, 1]:
		failures.append("sort_rename_order")
	(_slot_rename_buttons[2] as Button).pressed.emit()
	checks += 1
	if _rename_slot != 2 or _rename_edit == null:
		failures.append("sort_rename_open")
	_rename_edit.text_submitted.emit("Sorted")
	checks += 1
	if str(_read_slot_meta(2).get("name", "")) != "Sorted":
		failures.append("sort_rename_target")
	checks += 1
	if FileAccess.get_file_as_string(_slot_save_path(2)) != save2:
		failures.append("sort_rename_bytes")
	checks += 1
	if (
		FileAccess.file_exists(_slot_meta_path(1))
		or FileAccess.file_exists(_slot_meta_path(3))
	):
		failures.append("sort_rename_other")
	checks += 1
	if _slot_order(_slot_entries) != [2, 3, 1]:
		failures.append("sort_rename_kept_order")
	_close_slot_picker()
	_remove_slots_fixture()
	if FileAccess.file_exists(_settings_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_settings_path))

	if failures.is_empty():
		print("MAIN_MENU_SLOTS status=ok checks=%d slots=3 readable=1" % checks)
		print("SLOT_META status=ok checks=%d pop=1 age=1 legacy=1" % meta_checks)
		print("SLOT_SORT status=ok name=1 population=1 age=1 saved=1 missing=1 persist=1")
		get_tree().quit(0)
	else:
		for failure in failures:
			printerr("MAIN_MENU_SLOTS_FAIL %s" % failure)
		printerr("MAIN_MENU_SLOTS_FAIL checks=%d" % checks)
		get_tree().quit(1)


func _write_slot_fixture(path: String, text: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true

func _load_settings() -> void:
	var state := MenuSettings.load_from(_settings_path)
	_volume = int(state["volume"])
	_muted = bool(state["muted"])
	_sound_cues = MenuSettings.apply_sound_cues(
		state.get("sound_cues", MenuSettings.DEFAULT_SOUND_CUES)
	)
	_sound_cue_volume = MenuSettings.apply_sound_cue_volume(
		state.get("sound_cue_volume", MenuSettings.DEFAULT_SOUND_CUE_VOLUME)
	)
	_window_mode = MenuSettings.apply_window_mode(
		state.get("window_mode", MenuSettings.DEFAULT_WINDOW_MODE)
	)
	_vsync = MenuSettings.apply_vsync(state.get("vsync", MenuSettings.DEFAULT_VSYNC))
	_fps_cap = MenuSettings.apply_fps_cap(state.get("fps_cap", MenuSettings.DEFAULT_FPS_CAP))
	_ui_scale = MenuSettings.apply_ui_scale(state.get("ui_scale", MenuSettings.DEFAULT_UI_SCALE))
	var look := MenuSettings.apply_camera_look(
		state.get("sensitivity", MenuSettings.DEFAULT_SENSITIVITY),
		state.get("invert_y", MenuSettings.DEFAULT_INVERT_Y)
	)
	_sensitivity = float(look["sensitivity"])
	_invert_y = bool(look["invert_y"])
	_camera_edge_scroll = MenuSettings.apply_camera_edge_scroll(
		state.get("camera_edge_scroll", MenuSettings.DEFAULT_CAMERA_EDGE_SCROLL)
	)
	_camera_zoom_to_cursor = MenuSettings.apply_camera_zoom_to_cursor(
		state.get(
			"camera_zoom_to_cursor", MenuSettings.DEFAULT_CAMERA_ZOOM_TO_CURSOR
		)
	)
	_color_mode = MenuSettings.apply_color_mode(
		state.get("color_mode", MenuSettings.DEFAULT_COLOR_MODE)
	)
	_theme_mode = _apply_theme_mode(
		state.get("ui_theme", MenuSettings.DEFAULT_UI_THEME)
	)
	_language = MenuSettings.sanitize_language(state.get("language", MenuSettings.DEFAULT_LANGUAGE))
	_i18n.set_locale(_language)
	_autosave_seconds = MenuSettings.apply_autosave(
		state.get("autosave_seconds", MenuSettings.DEFAULT_AUTOSAVE_SECONDS)
	)
	_reduced_motion = MenuSettings.apply_reduced_motion(
		state.get("reduced_motion", MenuSettings.DEFAULT_REDUCED_MOTION)
	)
	_day_night = MenuSettings.apply_day_night(
		state.get("day_night", MenuSettings.DEFAULT_DAY_NIGHT)
	)
	_weather_visuals = MenuSettings.apply_weather_visuals(
		state.get("weather_visuals", MenuSettings.DEFAULT_WEATHER_VISUALS)
	)
	_weather_affects_sim = MenuSettings.apply_weather_affects_sim(
		state.get(
			"weather_affects_sim", MenuSettings.DEFAULT_WEATHER_AFFECTS_SIM
		)
	)
	_toast_announcements = MenuSettings.apply_toast_announcements(
		state.get("toast_announcements", MenuSettings.DEFAULT_TOAST_ANNOUNCEMENTS)
	)
	_toast_verbosity = MenuSettings.apply_toast_verbosity(
		state.get("toast_verbosity", MenuSettings.DEFAULT_TOAST_VERBOSITY)
	)
	_notification_prefs = MenuSettings.apply_notification_prefs(
		state.get("notification_prefs", MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	)
	_slot_sort = MenuSettings.sanitize_slot_sort(
		state.get("slot_sort", MenuSettings.DEFAULT_SLOT_SORT)
	)
	_crash_reports = MenuSettings.apply_crash_reports(
		state.get("crash_reports", MenuSettings.DEFAULT_CRASH_REPORTS)
	)
	_movement_scheme = InputBindings.load_bindings()
	MenuSettings.apply(_volume, _muted)


func _set_menu_focusable(enabled: bool) -> void:
	for button in _buttons:
		button.focus_mode = (
			Control.FOCUS_ALL
			if enabled and not button.disabled
			else Control.FOCUS_NONE
		)
	if _profile_button != null:
		_profile_button.focus_mode = (
			Control.FOCUS_ALL if enabled and not _profile_button.disabled else Control.FOCUS_NONE
		)


func _update_volume_value() -> void:
	if _settings_volume_value == null:
		return
	_settings_volume_value.text = _i18n.t(
		"base.ui.menu.settings.volume_value", {"value": _i18n.format_int(_volume)}
	)
	_refresh_accessibility()


func _on_volume_changed(value: float) -> void:
	_volume = MenuSettings.sanitize_volume(value)
	_update_volume_value()
	if _applying_settings:
		return
	MenuSettings.apply(_volume, _muted)


func _on_muted_toggled(pressed: bool) -> void:
	_muted = pressed
	if _applying_settings:
		return
	MenuSettings.apply(_volume, _muted)


func _update_sound_cue_volume_value() -> void:
	if _settings_sound_cue_volume_value == null:
		return
	_settings_sound_cue_volume_value.text = _i18n.t(
		"base.ui.menu.settings.sound_cue_volume_value",
		{"value": _i18n.format_int(_sound_cue_volume)}
	)
	_refresh_accessibility()


func _on_sound_cue_volume_changed(value: float) -> void:
	_sound_cue_volume = MenuSettings.sanitize_sound_cue_volume(value)
	_update_sound_cue_volume_value()
	if _applying_settings:
		return
	MenuSettings.apply_sound_cue_volume(_sound_cue_volume)


## Index 0 is On, index 1 is Off, matching the option order.
func _on_sound_cues_selected(index: int) -> void:
	if index < 0 or index > 1:
		return
	_sound_cues = MenuSettings.apply_sound_cues(index == 0)
	if _applying_settings:
		return
	_refresh_accessibility()
	if _sound_cues:
		_play_ui_cue("ui_confirm")


func _on_window_mode_selected(index: int) -> void:
	if index < 0 or index >= MenuSettings.WINDOW_MODES.size():
		return
	_window_mode = str(MenuSettings.WINDOW_MODES[index])
	if _applying_settings:
		return
	MenuSettings.apply_window_mode(_window_mode)


## Index 0 is On, index 1 is Off, matching the item order.
func _on_vsync_selected(index: int) -> void:
	if index < 0 or index > 1:
		return
	_vsync = index == 0
	if _applying_settings:
		return
	MenuSettings.apply_vsync(_vsync)


func _on_fps_selected(index: int) -> void:
	if index < 0 or index >= MenuSettings.FPS_CAPS.size():
		return
	_fps_cap = int(MenuSettings.FPS_CAPS[index])
	if _applying_settings:
		return
	MenuSettings.apply_fps_cap(_fps_cap)


func _on_ui_scale_selected(index: int) -> void:
	if index < 0 or index >= MenuSettings.UI_SCALE_PERCENTS.size():
		return
	_ui_scale = MenuSettings.UI_SCALE_PERCENTS[index] / 100.0
	if _applying_settings:
		return
	MenuSettings.apply_ui_scale(_ui_scale)


func _on_sensitivity_changed(value: float) -> void:
	_sensitivity = MenuSettings.sanitize_sensitivity(value)
	_update_sensitivity_value()
	if _applying_settings:
		return
	MenuSettings.apply_camera_look(_sensitivity, _invert_y)


func _on_invert_y_selected(index: int) -> void:
	if index < 0 or index > 1:
		return
	_invert_y = index == 0
	if _applying_settings:
		return
	MenuSettings.apply_camera_look(_sensitivity, _invert_y)


## Index 0 is On, index 1 is Off, matching the item order.
func _on_camera_edge_scroll_selected(index: int) -> void:
	if index < 0 or index > 1:
		return
	_camera_edge_scroll = index == 0
	if _applying_settings:
		return
	MenuSettings.apply_camera_edge_scroll(_camera_edge_scroll)


## Index 0 is On, index 1 is Off, matching the item order.
func _on_camera_zoom_cursor_selected(index: int) -> void:
	if index < 0 or index > 1:
		return
	_camera_zoom_to_cursor = index == 0
	if _applying_settings:
		return
	MenuSettings.apply_camera_zoom_to_cursor(_camera_zoom_to_cursor)


func _on_color_mode_selected(index: int) -> void:
	if index < 0 or index >= ColorMode.MODES.size():
		return
	_color_mode = MenuSettings.apply_color_mode(ColorMode.MODES[index])
	_apply_menu_colors()
	if _applying_settings:
		return


## Publish a theme mode and rebuild the root theme only when it actually
## changed. A redundant rebuild would replace the Theme instance that other
## systems capture and restore (pack fonts keep the pre-pack root Theme and put
## it back when the pack stops), for no visual difference.
func _apply_theme_mode(mode_name: String) -> String:
	var selected := MenuSettings.apply_ui_theme(mode_name)
	if Design.mode() != selected:
		UiTheme.apply_mode(selected)
		_replay_theme_roles()
	return selected


## Theme preview (Dark/Light/High contrast). The autoload rebuilds and
## reassigns the root theme immediately; persistence still waits for Save
## (Cancel restores).
func _on_theme_selected(index: int) -> void:
	if index < 0 or index >= MenuSettings.UI_THEME_MODES.size():
		return
	_theme_mode = _apply_theme_mode(MenuSettings.UI_THEME_MODES[index])
	if _applying_settings:
		return


## Update every accent-coloured control after a live colour-mode change. The
## auditing helper owns the palette, so the preview, Cancel, and Reset paths all
## render the exact colour the contrast table evaluates.
func _apply_menu_colors() -> void:
	for label in [
		_settings_volume_value, _settings_sensitivity_value,
		_settings_capture, _settings_status, _settings_search_status,
		_profile_status,
	]:
		if label != null:
			_theme_menu_accent(label)
	if _focus_ring != null:
		Design.set_style_role(_focus_ring, "panel", _focus_ring_style)
	if _import_picker_status != null:
		_render_import_picker_status()


## Accent focus ring for the menu's own keyboard/pad ring. A fresh stylebox per
## call keeps a live theme or colour-mode switch from mutating a shared one.
func _focus_ring_style() -> StyleBoxFlat:
	var style := Design.focus_ring()
	style.draw_center = false
	style.border_color = ContrastAudit.menu_accent(_color_mode)
	return style


func _on_reduced_motion_selected(index: int) -> void:
	if index < 0 or index > 1:
		return
	_reduced_motion = MenuSettings.apply_reduced_motion(index == 0)
	if _applying_settings:
		return


func _reduced_motion_index(enabled: bool) -> int:
	return 0 if enabled else 1


func _on_day_night_selected(index: int) -> void:
	if index < 0 or index > 1:
		return
	_day_night = MenuSettings.apply_day_night(index == 0)
	if _applying_settings:
		return


func _day_night_index(enabled: bool) -> int:
	return 0 if enabled else 1


## Index 0 is On, index 1 is Off; preview applies to the live static at once.
func _on_weather_visuals_selected(index: int) -> void:
	if index < 0 or index > 1:
		return
	_weather_visuals = MenuSettings.apply_weather_visuals(index == 0)
	if _applying_settings:
		return


## Index 0 is On, index 1 is Off; preview applies to the live static at once.
func _on_weather_affects_sim_selected(index: int) -> void:
	if index < 0 or index > 1:
		return
	_weather_affects_sim = MenuSettings.apply_weather_affects_sim(index == 0)
	if _applying_settings:
		return


func _on_toast_announcements_selected(index: int) -> void:
	if index < 0 or index >= MenuSettings.TOAST_ANNOUNCEMENT_MODES.size():
		return
	_toast_announcements = MenuSettings.apply_toast_announcements(
		MenuSettings.TOAST_ANNOUNCEMENT_MODES[index]
	)
	if _applying_settings:
		return
	_refresh_accessibility()


## Preview the verbosity instantly: the live static is what the world's sink
## reads, so the next toast follows without a scene reload. Only Save persists.
func _on_toast_verbosity_selected(index: int) -> void:
	if index < 0 or index >= MenuSettings.TOAST_VERBOSITY_LEVELS.size():
		return
	_toast_verbosity = MenuSettings.apply_toast_verbosity(
		MenuSettings.TOAST_VERBOSITY_LEVELS[index]
	)
	if _applying_settings:
		return
	_refresh_accessibility()


## Preview one category. The live dictionary is what the world sink reads on
## the next toast, so this applies immediately and is never persisted here.
func _on_notification_pref_selected(index: int, category: String) -> void:
	if index < 0 or index >= MenuSettings.NOTIFICATION_MODES.size():
		return
	var mode: String = MenuSettings.apply_notification_pref(
		category, MenuSettings.NOTIFICATION_MODES[index]
	)
	_notification_prefs = MenuSettings.notification_prefs.duplicate()
	if _applying_settings:
		return
	if mode == "off" and category == "system":
		_settings_status.text = _i18n.t(
			"base.ui.menu.settings.notifications.errors_note"
		)
	_refresh_accessibility()


func _on_crash_reports_selected(index: int) -> void:
	if index < 0 or index >= MenuSettings.CRASH_REPORT_MODES.size():
		return
	_crash_reports = MenuSettings.apply_crash_reports(
		MenuSettings.CRASH_REPORT_MODES[index]
	)
	if _applying_settings:
		return
	_refresh_accessibility()


func _on_autosave_selected(index: int) -> void:
	if index < 0 or index >= MenuSettings.AUTOSAVE_CHOICES.size():
		return
	_autosave_seconds = MenuSettings.apply_autosave(MenuSettings.AUTOSAVE_CHOICES[index])
	if _applying_settings:
		return


func _update_sensitivity_value() -> void:
	if _settings_sensitivity_value == null:
		return
	_settings_sensitivity_value.text = "%.2fx" % _sensitivity
	_refresh_accessibility()


func _invert_y_index(enabled: bool) -> int:
	return 0 if enabled else 1


## On/Off option index shared by the pointer camera rows: 0 is On, 1 is Off.
func _on_off_index(enabled: bool) -> int:
	return 0 if enabled else 1


func _on_movement_selected(index: int) -> void:
	if index < 0 or index >= InputBindings.SCHEMES.size():
		return
	InputBindings.cancel_capture()
	_movement_scheme = InputBindings.set_scheme(InputBindings.SCHEMES[index])
	_refresh_capture_row()
	if _applying_settings:
		return


## Start a forward→back→left→right capture sequence. The draft seeds from the
## active scheme so a conflict is caught against the keys in use today.
func _on_rebind_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	InputBindings.begin_capture("forward")
	set_process(false)
	_settings_status.text = ""
	_refresh_capture_row()


## Open or close the compact list of non-movement actions. Opening focuses the
## first row so a keyboard-only or D-pad player can capture without a mouse.
func _on_export_profile_pressed() -> void:
	var result := KeybindProfiles.export_profile(
		_i18n.t("base.ui.menu.settings.profiles")
	)
	if str(result.get("status", "error")) == "ok":
		_settings_status.text = _i18n.t(
			"base.ui.menu.settings.profiles.exported",
			{"name": str(result.get("file", ""))})
	else:
		_settings_status.text = _i18n.t("base.ui.menu.settings.profiles.empty")


func _on_import_profile_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	if _actions_panel != null and _actions_panel.visible:
		_set_actions_open(false)
	if _pad_actions_panel != null and _pad_actions_panel.visible:
		_set_pad_actions_open(false)
	if _conflicts_open:
		_set_conflicts_open(false)
	InputBindings.cancel_capture()
	InputBindings.cancel_pad_capture()
	set_process(false)
	_refresh_capture_row()
	_open_import_picker()


func _open_import_picker() -> void:
	if _import_picker_overlay == null or _settings_overlay == null \
			or not _settings_overlay.visible:
		return
	var listing := KeybindProfiles.picker_entries()
	_import_picker_entries = listing.get("entries", [])
	_import_picker_total = int(listing.get("total", _import_picker_entries.size()))
	_import_picker_truncated = bool(listing.get("truncated", false))
	_import_picker_status_key = ""
	_import_picker_status_args = {}
	_import_picker_status_code = -1
	_import_picker_open = true
	_import_picker_overlay.visible = true
	_refresh_import_picker_locale()
	if _import_picker_entries.is_empty():
		_set_import_picker_status("base.ui.menu.settings.profiles.empty")
	elif _import_picker_truncated:
		_set_import_picker_status(
			"base.ui.menu.settings.profiles.picker.truncated",
			{"shown": str(_import_picker_entries.size()), "total": str(_import_picker_total)}
		)
	_focus_import_picker_default()


func _focus_import_picker_default() -> void:
	if _import_picker_cancel == null:
		return
	_ring_target = _import_picker_cancel
	_import_picker_cancel.grab_focus()
	_update_focus_ring()
	call_deferred("_update_focus_ring")


func _on_import_picker_cancel_pressed() -> void:
	if not _import_picker_open:
		return
	_play_ui_cue("ui_cancel")
	_close_import_picker(true)


func _close_import_picker(restore_focus := true) -> void:
	if _import_picker_overlay == null:
		return
	_import_picker_open = false
	_import_picker_overlay.visible = false
	_import_picker_status_key = ""
	_import_picker_status_args = {}
	_import_picker_status_code = -1
	_import_picker_entries.clear()
	_import_picker_total = 0
	_import_picker_truncated = false
	if _import_picker_list != null:
		for child in _import_picker_list.get_children():
			_import_picker_list.remove_child(child)
			child.queue_free()
	_import_picker_buttons.clear()
	_render_import_picker_status()
	_refresh_import_picker_a11y()
	if restore_focus and _settings_overlay != null and _settings_overlay.visible \
			and _settings_import != null:
		_ring_target = _settings_import
		_settings_import.grab_focus()
		_update_focus_ring()
		call_deferred("_update_focus_ring")


func _on_import_picker_row_pressed(index: int) -> void:
	if not _import_picker_open or index < 0 \
			or index >= _import_picker_entries.size():
		return
	var entry: Dictionary = _import_picker_entries[index]
	var applied := KeybindProfiles.import_file(str(entry.get("path", "")))
	if str(applied.get("status", "error")) != "ok":
		var code := int(applied.get("code", KeybindProfiles.CODE_SCHEMA))
		_set_import_picker_status(
			KeybindProfiles.message_key(code),
			KeybindProfiles.message_args(applied),
			code
		)
		return
	_open_bindings = InputBindings.snapshot()
	_movement_scheme = InputBindings.scheme()
	_refresh_capture_row()
	_refresh_conflicts()
	var count := int(applied.get("conflict_count", 0))
	if count > 0:
		_settings_status.text = _i18n.t(
			"base.ui.menu.settings.profiles.imported_conflicts",
			{"name": str(applied.get("name", "")), "count": str(count)})
	else:
		_settings_status.text = _i18n.t(
			"base.ui.menu.settings.profiles.imported",
			{"name": str(applied.get("name", ""))})
	_play_ui_cue("ui_confirm")
	_close_import_picker(true)


func _set_import_picker_status(
	key: String, args: Dictionary = {}, code: int = -1
) -> void:
	_import_picker_status_key = key
	_import_picker_status_args = args.duplicate()
	_import_picker_status_code = code
	_render_import_picker_status()


func _render_import_picker_status() -> void:
	if _import_picker_status == null:
		return
	if _import_picker_status_key.is_empty():
		_import_picker_status.text = ""
	else:
		_import_picker_status.text = _i18n.t(
			_import_picker_status_key, _import_picker_status_args
		)
	# Idle is muted, an informational listing note keeps the colour-mode
	# accent, and a refused import takes the shared result-code tone (danger).
	# Re-rendered on colour-mode changes, so the dynamic accent stays current.
	if _import_picker_status_code >= 0:
		_theme_color(
			_import_picker_status,
			"font_color",
			"accent" if _import_picker_status_code == KeybindProfiles.CODE_OK else "danger"
		)
	elif not _import_picker_status_key.is_empty():
		_theme_menu_accent(_import_picker_status)
	else:
		_theme_color(_import_picker_status, "font_color", "text_muted")
	_a11y_set(
		_import_picker_status,
		_i18n.t("base.ui.menu.a11y.status"),
		(
			_import_picker_status.text
			if not _import_picker_status.text.is_empty()
			else _i18n.t("base.ui.menu.a11y.status_idle")
		),
	)
	_import_picker_status.accessibility_live = A11Y_LIVE_ASSERTIVE


func _keybind_profile_result_text(result: Dictionary) -> String:
	return _i18n.t(
		KeybindProfiles.message_key(int(result.get("code", KeybindProfiles.CODE_SCHEMA))),
		KeybindProfiles.message_args(result)
	)


func _refresh_import_picker_locale() -> void:
	if _import_picker_title == null or _i18n == null:
		return
	var was_open := _import_picker_open and _import_picker_overlay != null \
		and _import_picker_overlay.visible
	var focused_row := _import_picker_focused_row()
	var cancel_focused := (
		_import_picker_cancel != null and _import_picker_cancel.has_focus()
	)
	_import_picker_title.text = _i18n.t("base.ui.menu.settings.profiles.picker.title")
	_import_picker_body.text = _i18n.t("base.ui.menu.settings.profiles.picker.body")
	_import_picker_cancel.text = _i18n.t("base.ui.menu.settings.cancel")
	_populate_import_picker_rows()
	_render_import_picker_status()
	_refresh_import_picker_a11y()
	if was_open:
		if focused_row >= 0 and focused_row < _import_picker_buttons.size():
			var focused := _import_picker_buttons[focused_row]
			_ring_target = focused
			focused.grab_focus()
		elif cancel_focused:
			_focus_import_picker_default()
		_update_focus_ring()


func _populate_import_picker_rows() -> void:
	if _import_picker_list == null:
		return
	for child in _import_picker_list.get_children():
		_import_picker_list.remove_child(child)
		child.queue_free()
	_import_picker_buttons.clear()
	var count := _import_picker_entries.size()
	for index in count:
		var entry: Dictionary = _import_picker_entries[index]
		var row := _settings_button("KeybindImportRow_%d" % index)
		row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 40)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		_apply_import_picker_row_style(row, entry)
		if bool(entry.get("valid", false)):
			row.text = _i18n.t("base.ui.menu.settings.profiles.picker.row", {
				"name": str(entry.get("name", "")),
				"file": str(entry.get("file", "")),
			})
		else:
			row.text = _i18n.t(
				"base.ui.menu.settings.profiles.picker.row_invalid",
				{"file": str(entry.get("file", ""))}
			)
		row.pressed.connect(_on_import_picker_row_pressed.bind(index))
		_import_picker_list.add_child(row)
		_import_picker_buttons.append(row)
	_wire_import_picker_focus()


## Row chrome for one import-picker entry. The shared model maps a valid
## profile to the normal list-row states and an invalid file to a danger tone,
## so the row and its localized refusal read the same way. The overlay's
## external ring stays the focus indicator.
func _apply_import_picker_row_style(button: Button, entry: Dictionary) -> void:
	var states := {
		"normal": Design.ROW_NORMAL,
		"hover": Design.ROW_HOVER,
		"pressed": Design.ROW_SELECTED,
	}
	for item in states:
		Design.set_style_role(
			button, item, KeybindProfiles.entry_row_style.bind(entry, states[item])
		)
	var role := "text" if bool(entry.get("valid", false)) else "danger"
	for item in [
		"font_color", "font_hover_color", "font_pressed_color",
		"font_hover_pressed_color", "font_focus_color",
	]:
		Design.set_color_role(button, item, role)


func _wire_import_picker_focus() -> void:
	if _import_picker_cancel == null:
		return
	var cancel_path := _import_picker_cancel.get_path()
	var count := _import_picker_buttons.size()
	var first_path := (
		_import_picker_buttons[0].get_path() if count > 0 else cancel_path
	)
	var last_path := (
		_import_picker_buttons[count - 1].get_path() if count > 0 else cancel_path
	)
	for index in count:
		var row := _import_picker_buttons[index]
		var row_path := row.get_path()
		row.focus_neighbor_top = (
			_import_picker_buttons[index - 1].get_path() if index > 0 else cancel_path
		)
		row.focus_neighbor_bottom = (
			_import_picker_buttons[index + 1].get_path()
			if index + 1 < count else cancel_path
		)
		row.focus_neighbor_left = row_path
		row.focus_neighbor_right = row_path
		row.focus_next = (
			_import_picker_buttons[index + 1].get_path()
			if index + 1 < count else cancel_path
		)
		row.focus_previous = (
			_import_picker_buttons[index - 1].get_path() if index > 0 else cancel_path
		)
	_import_picker_cancel.focus_neighbor_top = last_path
	_import_picker_cancel.focus_neighbor_bottom = first_path
	_import_picker_cancel.focus_neighbor_left = cancel_path
	_import_picker_cancel.focus_neighbor_right = cancel_path
	_import_picker_cancel.focus_next = first_path
	_import_picker_cancel.focus_previous = last_path


func _import_picker_focused_row() -> int:
	for index in _import_picker_buttons.size():
		if _import_picker_buttons[index].has_focus():
			return index
	return -1


func _refresh_import_picker_a11y() -> void:
	if _import_picker_title == null or _i18n == null:
		return
	_a11y_set(
		_import_picker_title,
		_import_picker_title.text,
		_import_picker_body.text
	)
	_a11y_set(
		_import_picker_body,
		_import_picker_title.text,
		_import_picker_body.text
	)
	if _import_picker_cancel != null:
		_a11y_set(
			_import_picker_cancel,
			_import_picker_cancel.text,
			_i18n.t("base.ui.menu.settings.profiles.picker.a11y.cancel")
		)
	for index in _import_picker_buttons.size():
		if index >= _import_picker_entries.size():
			break
		var entry: Dictionary = _import_picker_entries[index]
		var button := _import_picker_buttons[index]
		var description := ""
		if bool(entry.get("valid", false)):
			description = _i18n.t(
				"base.ui.menu.settings.profiles.picker.a11y.row",
				{
					"name": str(entry.get("name", "")),
					"file": str(entry.get("file", "")),
				}
			)
		else:
			description = _i18n.t(
				"base.ui.menu.settings.profiles.picker.a11y.invalid",
				{"reason": _keybind_profile_result_text(entry)}
			)
		_a11y_set(button, button.text, description)


## Deterministic accessor for the import picker smoke.
func import_picker_snapshot() -> Dictionary:
	var rows: Array = []
	for index in _import_picker_buttons.size():
		var button := _import_picker_buttons[index]
		rows.append({
			"text": button.text,
			"file": str((_import_picker_entries[index] as Dictionary).get("file", "")) \
				if index < _import_picker_entries.size() else "",
			"valid": bool((_import_picker_entries[index] as Dictionary).get("valid", false)) \
				if index < _import_picker_entries.size() else false,
			"a11y_name": button.accessibility_name,
			"a11y_description": button.accessibility_description,
			"focused": button.has_focus(),
		})
	return {
		"open": _import_picker_open,
		"visible": _import_picker_overlay != null and _import_picker_overlay.visible,
		"entries": _import_picker_entries.duplicate(true),
		"buttons": rows,
		"total": _import_picker_total,
		"truncated": _import_picker_truncated,
		"limit": KeybindProfiles.PICKER_LIMIT,
		"title": _import_picker_title.text if _import_picker_title != null else "",
		"body": _import_picker_body.text if _import_picker_body != null else "",
		"status": _import_picker_status.text if _import_picker_status != null else "",
		"focus_cancel": _import_picker_cancel != null and _import_picker_cancel.has_focus(),
		"focus_row": _import_picker_focused_row(),
		"cancel_a11y_name": _import_picker_cancel.accessibility_name \
			if _import_picker_cancel != null else "",
		"cancel_a11y_description": _import_picker_cancel.accessibility_description \
			if _import_picker_cancel != null else "",
	}


func _on_actions_pressed() -> void:
	if _actions_panel == null:
		return
	InputBindings.cancel_capture()
	InputBindings.cancel_pad_capture()
	set_process(false)
	if _pad_actions_panel != null and _pad_actions_panel.visible:
		_pad_actions_panel.visible = false
		_settings_pad_actions.focus_neighbor_bottom = _settings_copy_tsv.get_path()
	_set_actions_open(not _actions_panel.visible)
	_settings_status.text = ""
	_refresh_capture_row()


func _set_actions_open(open: bool) -> void:
	if _actions_panel == null:
		return
	_settings_actions_panel_open = open
	_actions_panel.visible = open
	_settings_actions.focus_neighbor_bottom = (
		(_action_buttons[InputBindings.ACTION_SET[0]] as Button).get_path()
		if open else _settings_pad_actions.get_path()
	)
	_settings_cancel.focus_neighbor_top = (
		_actions_reset.get_path() if open else _settings_reference.get_path()
	)
	if _settings_search_active:
		_apply_settings_search()
	if open:
		if not _actions_panel.visible:
			return
		var first: Button = _action_buttons[InputBindings.ACTION_SET[0]]
		_ring_target = first
		first.grab_focus()
		_update_focus_ring()
		call_deferred("_update_focus_ring")
		var scroll := _settings_overlay.find_child("SettingsScroll", true, false)
		if scroll is ScrollContainer:
			(scroll as ScrollContainer).ensure_control_visible(first)
	elif _settings_overlay != null and _settings_overlay.visible:
		_ring_target = _settings_actions
		_settings_actions.grab_focus()
		_update_focus_ring()


## Start a single-key capture for one non-movement action.
func _on_action_rebind_pressed(action: String) -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	InputBindings.begin_capture(action)
	_settings_status.text = ""
	_refresh_capture_row()


## Reset only the non-movement actions; movement keeps its current scheme.
func _on_actions_reset() -> void:
	InputBindings.reset_actions()
	_settings_status.text = _i18n.t("base.ui.menu.settings.actions.reset_done")
	_refresh_capture_row()
	_refresh_conflicts()


## Open or close the gamepad button list. Opening focuses the first row so
## keyboard and D-pad players reach every capture row without a mouse.
func _on_pad_actions_pressed() -> void:
	if _pad_actions_panel == null:
		return
	InputBindings.cancel_capture()
	InputBindings.cancel_pad_capture()
	set_process(false)
	if _actions_panel != null and _actions_panel.visible:
		_actions_panel.visible = false
		_settings_actions.focus_neighbor_bottom = _settings_pad_actions.get_path()
	_set_pad_actions_open(not _pad_actions_panel.visible)
	_settings_status.text = ""
	_refresh_capture_row()


func _set_pad_actions_open(open: bool) -> void:
	if _pad_actions_panel == null:
		return
	_settings_pad_actions_panel_open = open
	_pad_actions_panel.visible = open
	_settings_pad_actions.focus_neighbor_bottom = (
		(_pad_action_buttons[InputBindings.PAD_ACTION_SET[0]] as Button).get_path()
		if open else _settings_copy_tsv.get_path()
	)
	_settings_cancel.focus_neighbor_top = (
		_pad_actions_reset.get_path() if open else _settings_reference.get_path()
	)
	if _settings_search_active:
		_apply_settings_search()
	if open:
		if not _pad_actions_panel.visible:
			return
		var first: Button = _pad_action_buttons[InputBindings.PAD_ACTION_SET[0]]
		_ring_target = first
		first.grab_focus()
		_update_focus_ring()
		call_deferred("_update_focus_ring")
		var scroll := _settings_overlay.find_child("SettingsScroll", true, false)
		if scroll is ScrollContainer:
			(scroll as ScrollContainer).ensure_control_visible(first)
	elif _settings_overlay != null and _settings_overlay.visible:
		_ring_target = _settings_pad_actions
		_settings_pad_actions.grab_focus()
		_update_focus_ring()


## Start a pad-button capture for one action. The next pressed gamepad button
## is accepted; the timer is simulated delta in `_process`, never wall-clock.
func _on_pad_action_rebind_pressed(action: String) -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	if not InputBindings.begin_pad_capture(action):
		return
	_pad_capture_elapsed = 0.0
	set_process(true)
	_settings_status.text = ""
	_refresh_capture_row()


## Reset only the gamepad button actions; keyboard and movement keep theirs.
func _on_pad_actions_reset() -> void:
	InputBindings.reset_pad_actions()
	set_process(false)
	_settings_status.text = _i18n.t("base.ui.menu.settings.pad_actions.reset_done")
	_refresh_capture_row()
	_refresh_conflicts()


func _process(delta: float) -> void:
	if not InputBindings.is_pad_capturing():
		set_process(false)
		return
	_pad_capture_elapsed += maxf(delta, 0.0)
	if _pad_capture_elapsed >= PAD_CAPTURE_TIMEOUT_SECONDS:
		InputBindings.cancel_pad_capture()
		set_process(false)
		_settings_status.text = _i18n.t("base.ui.menu.settings.capture.pad_timeout")
		_refresh_capture_row()


func _handle_pad_capture_button(button: int) -> void:
	var action := InputBindings.pad_capture_action()
	if action.is_empty():
		return
	# B is ui_cancel: it cancels the capture rather than binding itself.
	if int(button) == JOY_BUTTON_B:
		_cancel_pad_capture_ui()
		return
	var catalog_id := KeybindConflicts.catalog_id_for_pad_action(action)
	var other := KeybindConflicts.conflict_for_pad_capture(catalog_id, int(button))
	if not other.is_empty():
		_settings_status.text = _i18n.t(
			"base.ui.menu.settings.capture.pad_conflict_action",
			{"action": _action_label(other)},
		)
		_refresh_capture_row()
		return
	var result := InputBindings.capture_pad_button(action, int(button))
	match result:
		InputBindings.CAPTURE_OK:
			set_process(false)
			_settings_status.text = _i18n.t(
				"base.ui.menu.settings.capture.pad_action_done",
				{"action": _pad_action_label(action)},
			)
		InputBindings.CAPTURE_RESERVED:
			_settings_status.text = _i18n.t(
				"base.ui.menu.settings.capture.pad_reserved")
		InputBindings.CAPTURE_CONFLICT:
			var conflict_action := InputBindings.pad_conflict_action(action, int(button))
			if conflict_action.is_empty():
				_settings_status.text = _i18n.t(
					"base.ui.menu.settings.capture.pad_reserved")
			else:
				_settings_status.text = _i18n.t(
					"base.ui.menu.settings.capture.pad_conflict_action",
					{"action": _pad_action_label(conflict_action)},
				)
		_:
			_settings_status.text = _i18n.t(
				"base.ui.menu.settings.capture.pad_invalid")
	_refresh_capture_row()


func _cancel_pad_capture_ui() -> void:
	if not InputBindings.is_pad_capturing():
		return
	InputBindings.cancel_pad_capture()
	set_process(false)
	_settings_status.text = _i18n.t(
		"base.ui.menu.settings.capture.pad_canceled")
	_refresh_capture_row()


## Toggle the conflict list. Nothing opens when the catalog is clean.
func _on_conflicts_pressed() -> void:
	InputBindings.cancel_capture()
	InputBindings.cancel_pad_capture()
	set_process(false)
	_set_conflicts_open(not _conflicts_open)
	_settings_status.text = ""
	_refresh_capture_row()


func _set_conflicts_open(open: bool) -> void:
	if _conflicts_panel == null:
		return
	_conflicts_open = open and not KeybindConflicts.scan().is_empty()
	_apply_conflicts_toggle_style()
	_conflicts_panel.visible = _conflicts_open
	if _conflicts_sort_row != null:
		_conflicts_sort_row.visible = _conflicts_open
	if not _conflicts_open:
		_conflicts_sort_mode = KeybindConflicts.DEFAULT_SORT
		_refresh_conflict_sort()
		if _settings_conflicts != null and _settings_reference != null:
			_settings_conflicts.focus_neighbor_bottom = (
				_settings_reference.get_path()
			)
			_settings_reference.focus_neighbor_top = _settings_conflicts.get_path()
	if _settings_search_active:
		_apply_settings_search()
	elif _settings_conflicts_export_row != null:
		_settings_conflicts_export_row.visible = _conflicts_open
	if _conflicts_open:
		_rebuild_conflict_rows(conflict_rows())
		var first := _first_conflict_reset()
		if first != null:
			first.grab_focus()
	elif _settings_overlay != null and _settings_overlay.visible \
			and _settings_conflicts != null and _settings_conflicts.visible:
		_settings_conflicts.grab_focus()
	_conflicts_export_neighbors()


## Keep the conflict ring coherent: toggle -> Copy/Export pair -> Sort ->
## Reset rows -> controls reference (or the plain toggle/reference chain when
## the list is closed). One authority so export and sort cannot disagree.
func _conflicts_export_neighbors() -> void:
	_wire_conflict_focus()


## The conflict rows in the active display order. The visible list and any
## Copy/Export action must share this one model so their orders cannot drift.
func conflict_rows(conflicts = null) -> Array:
	var model: Array = (
		KeybindConflicts.scan() if conflicts == null else conflicts
	)
	return KeybindConflicts.sort_conflicts(model, _conflicts_sort_mode)


## Active conflict list order (`default`, `action`, `binding`, `kind`).
func conflicts_sort_mode() -> String:
	return _conflicts_sort_mode


func conflicts_sort_button() -> Button:
	return _conflicts_sort


## Cycle the conflict order forward; rows rebuild in place and focus stays on
## the Sort control.
func _on_conflicts_sort_pressed() -> void:
	if not _conflicts_open:
		return
	_conflicts_sort_mode = KeybindConflicts.next_sort_mode(_conflicts_sort_mode)
	_refresh_conflict_sort()
	_rebuild_conflict_rows(conflict_rows())


## Localized indicator of the active order plus its bounded a11y text.
func _refresh_conflict_sort() -> void:
	if _conflicts_sort == null:
		return
	_conflicts_sort.text = _i18n.t(
		"base.ui.menu.settings.conflicts.sort",
		{"mode": _i18n.t(KeybindConflicts.sort_label_key(_conflicts_sort_mode))}
	)
	_a11y_set(
		_conflicts_sort,
		_conflicts_sort.text,
		_i18n.t("base.ui.menu.a11y.conflicts_sort_hint")
	)


## Rebuild the "Keybind conflicts" row from the live catalog. Hidden when the
## saved bindings are clean; the focus ring skips the hidden row.
func _refresh_conflicts() -> void:
	if _settings_conflicts == null:
		return
	var conflicts := KeybindConflicts.scan()
	_settings_conflicts_available = not conflicts.is_empty()
	_settings_conflicts.visible = _settings_conflicts_available
	_settings_conflicts.text = (
		"%s (%d)" % [_i18n.t("base.ui.menu.settings.conflicts"), conflicts.size()]
		if _settings_conflicts.visible
		else _i18n.t("base.ui.menu.settings.conflicts")
	)
	_refresh_conflict_sort()
	if _conflicts_panel != null:
		if _settings_conflicts.visible:
			_settings_conflicts.focus_neighbor_top = _settings_pad_actions.get_path()
			_settings_pad_actions.focus_neighbor_bottom = _settings_conflicts.get_path()
			_settings_copy_tsv.focus_neighbor_top = _settings_pad_actions.get_path()
			_settings_export_tsv.focus_neighbor_top = _settings_pad_actions.get_path()
			_settings_export.focus_neighbor_top = _settings_copy_tsv.get_path()
			_settings_import.focus_neighbor_top = _settings_export_tsv.get_path()
			_settings_keybind_copy_tsv.focus_neighbor_bottom = (
				_settings_conflicts.get_path()
			)
			_settings_keybind_export_tsv.focus_neighbor_bottom = (
				_settings_conflicts.get_path()
			)
			_settings_reference.focus_neighbor_top = _settings_conflicts.get_path()
		else:
			_settings_pad_actions.focus_neighbor_bottom = _settings_copy_tsv.get_path()
			_settings_copy_tsv.focus_neighbor_top = _settings_pad_actions.get_path()
			_settings_export_tsv.focus_neighbor_top = _settings_pad_actions.get_path()
			_settings_export.focus_neighbor_top = _settings_copy_tsv.get_path()
			_settings_import.focus_neighbor_top = _settings_export_tsv.get_path()
			_settings_keybind_copy_tsv.focus_neighbor_bottom = (
				_settings_reference.get_path()
			)
			_settings_keybind_export_tsv.focus_neighbor_bottom = (
				_settings_reference.get_path()
			)
			_settings_reference.focus_neighbor_top = _settings_export.get_path()
			if _actions_panel == null or not _settings_actions_panel_open:
				_settings_actions.focus_neighbor_bottom = _settings_pad_actions.get_path()
		if not _settings_conflicts.visible:
			_set_conflicts_open(false)
		elif _conflicts_open:
			_rebuild_conflict_rows(conflict_rows(conflicts))
		if _settings_conflicts_export_row != null:
			_settings_conflicts_export_row.visible = (
				_conflicts_open
				and _settings_conflicts_available
				and (
					not _settings_search_active
					or bool(_settings_search_matched.get("conflicts", true))
				)
			)
		_conflicts_export_neighbors()
	if _settings_search != null:
		_apply_settings_search()


## One row per conflict: "Forward conflicts with Rotate" plus a Reset that
## moves only the offending action (the side that differs from its default).
func _rebuild_conflict_rows(conflicts: Array) -> void:
	if _conflicts_panel == null:
		return
	for child in _conflicts_panel.get_children():
		_conflicts_panel.remove_child(child)
		child.queue_free()
	for conflict in conflicts:
		var entry := conflict as Dictionary
		var row := HBoxContainer.new()
		row.name = "Conflict_%s_%s" % [str(entry.get("a", "")), str(entry.get("b", ""))]
		row.custom_minimum_size = Vector2(SETTINGS_WIDTH, 0)
		_conflicts_panel.add_child(row)
		var label := Label.new()
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		Design.set_color_role(label, "font_color", "danger")
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.text = _i18n.t("base.ui.menu.settings.conflicts.row", {
			"action": _action_label(str(entry.get("a", ""))),
			"other": _action_label(str(entry.get("b", ""))),
		})
		row.add_child(label)
		var action := KeybindConflicts.offender(entry)
		var reset := Button.new()
		reset.name = "ConflictReset_" + action
		reset.custom_minimum_size = Vector2(180, 32)
		reset.focus_mode = Control.FOCUS_ALL
		reset.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		_apply_button_kind(reset, Design.BUTTON_DANGER)
		reset.text = _i18n.t(
			"base.ui.menu.settings.conflicts.reset",
			{"action": _action_label(action)},
		)
		reset.disabled = not KeybindConflicts.is_rebindable(action)
		reset.pressed.connect(_on_conflict_reset.bind(action))
		reset.focus_entered.connect(_on_overlay_focus.bind(reset))
		row.add_child(reset)
	_wire_conflict_focus()


## Every Reset button in display order.
func _conflict_resets() -> Array:
	var resets: Array = []
	if _conflicts_panel == null:
		return resets
	for child in _conflicts_panel.get_children():
		for inner in child.get_children():
			if inner is Button and str(inner.name).begins_with("ConflictReset_"):
				resets.append(inner as Button)
	return resets


func _first_conflict_reset() -> Button:
	var resets := _conflict_resets()
	return resets[0] if not resets.is_empty() else null


## Keep the focus ring coherent while the list is open: toggle -> Sort ->
## Reset rows -> Controls reference. Rebuilt rows get fresh neighbors.
func _wire_conflict_focus() -> void:
	if _conflicts_sort == null or _settings_reference == null \
			or _settings_conflicts == null:
		return
	var resets := _conflict_resets()
	var first: Button = resets[0] if not resets.is_empty() else null
	var last: Button = resets[-1] if not resets.is_empty() else null
	if _settings_conflicts_copy_tsv != null \
			and _settings_conflicts_export_tsv != null:
		_settings_conflicts_copy_tsv.focus_neighbor_top = (
			_settings_conflicts.get_path()
		)
		_settings_conflicts_export_tsv.focus_neighbor_top = (
			_settings_conflicts.get_path()
		)
		_settings_conflicts_copy_tsv.focus_neighbor_bottom = (
			_conflicts_sort.get_path()
			if _conflicts_open else _settings_reference.get_path()
		)
		_settings_conflicts_export_tsv.focus_neighbor_bottom = (
			_conflicts_sort.get_path()
			if _conflicts_open else _settings_reference.get_path()
		)
	if not _conflicts_open:
		_settings_conflicts.focus_neighbor_bottom = _settings_reference.get_path()
		# The conflict toggle is hidden when the catalog is clean: never put a
		# hidden stop in the ring. The export pair precedes the reference then.
		_settings_reference.focus_neighbor_top = (
			_settings_conflicts.get_path()
			if _settings_conflicts.visible
			else _settings_export.get_path()
		)
		return
	_conflicts_sort.focus_neighbor_top = (
		_settings_conflicts_export_tsv.get_path()
		if _settings_conflicts_export_tsv != null
		else _settings_conflicts.get_path()
	)
	_conflicts_sort.focus_neighbor_bottom = (
		first.get_path() if first != null else _settings_reference.get_path()
	)
	_settings_conflicts.focus_neighbor_bottom = (
		_settings_conflicts_copy_tsv.get_path()
		if _settings_conflicts_copy_tsv != null
		else _conflicts_sort.get_path()
	)
	_settings_reference.focus_neighbor_top = (
		last.get_path() if last != null else _conflicts_sort.get_path()
	)
	for index in resets.size():
		var reset: Button = resets[index]
		reset.focus_neighbor_top = (
			_conflicts_sort.get_path()
			if index == 0
			else (resets[index - 1] as Button).get_path()
		)
		reset.focus_neighbor_bottom = (
			(resets[index + 1] as Button).get_path()
			if index + 1 < resets.size()
			else _settings_reference.get_path()
		)


## Reset one offending action to its shipped default, then rebuild the list.
func _on_conflict_reset(action: String) -> void:
	InputBindings.reset_action(action)
	_settings_status.text = _i18n.t(
		"base.ui.menu.settings.conflicts.reset_done",
		{"action": _action_label(action)},
	)
	_movement_scheme = InputBindings.scheme()
	_refresh_capture_row()
	_refresh_conflicts()


## Feed one key into the active capture. Reserved keys never bind, a key
## already used by another action is rejected, and the last movement action
## completes that sequence (non-movement rows complete immediately).
func _handle_capture_key(event: InputEventKey) -> void:
	var action := InputBindings.capture_action()
	if action.is_empty():
		return
	var key := int(event.keycode)
	if key == 0:
		key = int(event.physical_keycode)
	if key == KEY_ESCAPE:
		InputBindings.cancel_capture()
		_settings_status.text = _i18n.t("base.ui.menu.settings.capture.canceled")
		_refresh_capture_row()
		return
	# Reserved keys report first (the capture state machine only stores
	# keycodes); every other collision is checked against the global catalog
	# so the message can name the action that already owns the input.
	if key <= 0 or InputBindings.RESERVED_KEYS.has(key):
		InputBindings.capture_key(action, key)
		_settings_status.text = _i18n.t("base.ui.menu.settings.capture.reserved")
		_movement_scheme = InputBindings.scheme()
		_refresh_capture_row()
		return
	var other := KeybindConflicts.conflict_for_capture(action, key)
	if not other.is_empty():
		_settings_status.text = _i18n.t(
			"base.ui.menu.settings.capture.conflict_action",
			{"action": _action_label(other)},
		)
		_movement_scheme = InputBindings.scheme()
		_refresh_capture_row()
		return
	var result := InputBindings.capture_key(action, key)
	if result == InputBindings.CAPTURE_CONFLICT:
		_settings_status.text = _i18n.t("base.ui.menu.settings.capture.conflict")
	elif result == InputBindings.CAPTURE_RESERVED:
		_settings_status.text = _i18n.t("base.ui.menu.settings.capture.reserved")
	elif result == InputBindings.CAPTURE_INVALID:
		_settings_status.text = _i18n.t("base.ui.menu.settings.capture.reserved")
	else:
		if InputBindings.is_capturing():
			var index := InputBindings.ACTIONS.find(action)
			if index >= 0 and index + 1 < InputBindings.ACTIONS.size():
				InputBindings.begin_capture(InputBindings.ACTIONS[index + 1])
				_settings_status.text = ""
			else:
				_settings_status.text = _i18n.t("base.ui.menu.settings.capture.done")
		elif InputBindings.is_move_action(action):
			_settings_status.text = _i18n.t("base.ui.menu.settings.capture.done")
		else:
			_settings_status.text = _i18n.t("base.ui.menu.settings.capture.action_done", {
				"action": _action_label(action),
			})
	_movement_scheme = InputBindings.scheme()
	_refresh_capture_row()
	_refresh_conflicts()


## Localized label for one non-movement action.
func _action_label(action: String) -> String:
	return _i18n.t("base.ui.menu.settings.actions." + str(action))


## Localized label for one gamepad button action.
func _pad_action_label(action: String) -> String:
	return _i18n.t("base.ui.menu.settings.actions.pad_" + str(action))


## Display name for a keycode. Falls back to the number when the engine has no
## printable name (for example a media key on a headless build).
func _key_label(keycode: int) -> String:
	var code := int(keycode)
	if code <= 0:
		return "—"
	var label := OS.get_keycode_string(code)
	if label.is_empty():
		return "#%d" % code
	return label


## Keep the prompt label, the scheme dropdown, the action key column, and the
## live preview in sync with the capture state.
func _refresh_capture_row() -> void:
	if _settings_capture == null:
		return
	var action := InputBindings.capture_action()
	var pad_action := InputBindings.pad_capture_action() \
		if InputBindings.is_pad_capturing() else ""
	_settings_capture.visible = not action.is_empty() or not pad_action.is_empty()
	if not pad_action.is_empty():
		_settings_capture.text = "%s  %s" % [
			_i18n.t("base.ui.menu.settings.capture.pad_action", {
				"action": _pad_action_label(pad_action),
			}),
			_i18n.t("base.ui.menu.settings.capture.pad_hint"),
		]
	elif action.is_empty():
		_settings_capture.text = ""
	elif InputBindings.is_move_action(action):
		_settings_capture.text = "%s  %s" % [
			_i18n.t("base.ui.menu.settings.capture." + action),
			_i18n.t("base.ui.menu.settings.capture.hint"),
		]
	else:
		_settings_capture.text = "%s  %s" % [
			_i18n.t("base.ui.menu.settings.capture.action", {
				"action": _action_label(action),
			}),
			_i18n.t("base.ui.menu.settings.capture.hint"),
		]
	_movement_scheme = InputBindings.scheme()
	if _settings_movement != null:
		var index := InputBindings.SCHEMES.find(_movement_scheme)
		_applying_settings = true
		_settings_movement.select(index)
		_applying_settings = false
	for action_key in InputBindings.ACTION_SET:
		if _action_buttons.has(action_key):
			(_action_buttons[action_key] as Button).text = _key_label(
				InputBindings.key_for_action(action_key)
			)
	for action_key in InputBindings.PAD_ACTION_SET:
		if _pad_action_buttons.has(action_key):
			(_pad_action_buttons[action_key] as Button).text = InputBindings.pad_button_label(
				InputBindings.pad_action_button(action_key)
			)
	if not InputBindings.is_pad_capturing():
		set_process(false)
	_refresh_accessibility()


func _rebuild_language_options() -> void:
	if _settings_language == null:
		return
	_language_codes = PackedStringArray()
	for code in _i18n.available_locales():
		_language_codes.append(
			str(code).strip_edges().to_lower().replace("-", "_")
		)
	_applying_settings = true
	_settings_language.clear()
	for code in _language_codes:
		_settings_language.add_item(_i18n.language_name(code))
	var index := _language_codes.find(_language)
	if index < 0:
		index = 0
	_settings_language.select(index)
	_applying_settings = false


func _on_language_selected(index: int) -> void:
	if index < 0 or index >= _language_codes.size() or _applying_settings:
		return
	_language = _i18n.set_locale(_language_codes[index])
	_apply_locale(_language)


func _vsync_option_index(enabled: bool) -> int:
	return 0 if enabled else 1


## Reflect `_notification_prefs` in the five dropdowns without re-emitting the
## selection handlers (OptionButton.select does not fire item_selected).
func _select_notification_prefs() -> void:
	for category in MenuSettings.NOTIFICATION_CATEGORIES:
		if not _settings_notification_rows.has(category):
			continue
		var option: OptionButton = _settings_notification_rows[category]
		option.select(MenuSettings.notification_mode_index(
			_notification_prefs.get(category, MenuSettings.DEFAULT_NOTIFICATION_MODE)
		))


func _open_settings() -> void:
	if _settings_overlay == null:
		return
	_reset_settings_search_state()
	_open_volume = _volume
	_open_muted = _muted
	_open_sound_cues = _sound_cues
	_open_sound_cue_volume = _sound_cue_volume
	_open_window_mode = _window_mode
	_open_vsync = _vsync
	_open_fps_cap = _fps_cap
	_open_ui_scale = _ui_scale
	_open_sensitivity = _sensitivity
	_open_invert_y = _invert_y
	_open_camera_edge_scroll = _camera_edge_scroll
	_open_camera_zoom_to_cursor = _camera_zoom_to_cursor
	_open_color_mode = _color_mode
	_open_theme_mode = _theme_mode
	_open_autosave_seconds = _autosave_seconds
	_open_reduced_motion = _reduced_motion
	_open_day_night = _day_night
	_open_weather_visuals = _weather_visuals
	_open_weather_affects_sim = _weather_affects_sim
	_open_toast_announcements = _toast_announcements
	_open_toast_verbosity = _toast_verbosity
	_open_notification_prefs = _notification_prefs.duplicate()
	_open_crash_reports = _crash_reports
	_open_movement_scheme = _movement_scheme
	_open_bindings = InputBindings.snapshot()
	InputBindings.cancel_capture()
	InputBindings.cancel_pad_capture()
	set_process(false)
	_set_actions_open(false)
	_set_pad_actions_open(false)
	_set_conflicts_open(false)
	_close_import_picker(false)
	_close_settings_import_confirm(false)
	_open_language = _language
	_rebuild_language_options()
	_applying_settings = true
	_settings_slider.value = _volume
	_settings_mute.button_pressed = _muted
	_settings_sound_cues.select(_on_off_index(_sound_cues))
	_settings_sound_cue_volume.value = _sound_cue_volume
	_settings_window.select(MenuSettings.WINDOW_MODES.find(_window_mode))
	_settings_vsync.select(_vsync_option_index(_vsync))
	_settings_fps.select(MenuSettings.FPS_CAPS.find(_fps_cap))
	_settings_ui_scale.select(MenuSettings.ui_scale_index(_ui_scale))
	_settings_sensitivity.value = _sensitivity
	_settings_invert.select(_invert_y_index(_invert_y))
	_settings_edge_scroll.select(_on_off_index(_camera_edge_scroll))
	_settings_zoom_cursor.select(_on_off_index(_camera_zoom_to_cursor))
	_settings_color_mode.select(ColorMode.mode_index(_color_mode))
	_settings_theme.select(MenuSettings.ui_theme_index(_theme_mode))
	_settings_autosave.select(MenuSettings.autosave_index(_autosave_seconds))
	_settings_motion.select(_reduced_motion_index(_reduced_motion))
	_settings_day_night.select(_day_night_index(_day_night))
	_settings_weather_visuals.select(_on_off_index(_weather_visuals))
	_settings_weather_affects_sim.select(_on_off_index(_weather_affects_sim))
	_settings_announcements.select(
		MenuSettings.toast_announcements_index(_toast_announcements)
	)
	_settings_verbosity.select(
		MenuSettings.toast_verbosity_index(_toast_verbosity)
	)
	_select_notification_prefs()
	_settings_privacy.select(MenuSettings.crash_reports_index(_crash_reports))
	_settings_movement.select(InputBindings.SCHEMES.find(_movement_scheme))
	_applying_settings = false
	_settings_status.text = ""
	_refresh_capture_row()
	_refresh_conflicts()
	_refresh_settings_search_locale()
	_update_volume_value()
	_update_sound_cue_volume_value()
	_update_sensitivity_value()
	_refresh_accessibility()
	_settings_overlay.visible = true
	_set_menu_focusable(false)
	_ring_target = _settings_slider
	_settings_slider.grab_focus()
	# Focus is claimed before the transition, so keyboard/pad users act at once.
	# Reduced motion makes this a same-frame settle (alpha 1.0, no tween).
	UiMotion.fade_in(_settings_overlay, SETTINGS_OPEN_SECONDS)
	_update_focus_ring()
	call_deferred("_update_focus_ring")


func _close_settings() -> void:
	if _settings_overlay == null:
		return
	_reset_settings_search_state()
	if _clear_thumbs_dialog != null:
		_clear_thumbs_dialog.hide()
	InputBindings.cancel_pad_capture()
	set_process(false)
	_close_import_picker(false)
	_close_settings_import_confirm(false)
	_set_actions_open(false)
	_set_pad_actions_open(false)
	_settings_overlay.visible = false
	# Cancel/hide is immediate; never leave the next open starting mid-fade.
	UiMotion.cancel(null, _settings_overlay, 1.0)
	_set_menu_focusable(true)
	_set_focus(_index_of("settings"))


## Open the read-only controls reference from the Settings panel. It is the
## same scene the world opens on `?`/F12, so the two surfaces cannot drift.
func _on_controls_reference_pressed() -> void:
	if _controls_help == null:
		return
	_controls_help.open()


## Closing the reference returns focus to its row, so the settings ring stays
## closed instead of falling through to the menu behind the dim layer.
func _on_controls_help_visibility() -> void:
	if _controls_help == null or _settings_overlay == null:
		return
	if not _settings_overlay.visible or _controls_help.is_open():
		return
	if _settings_reference != null:
		_settings_reference.grab_focus()


## Reset every setting to its default in the preview. Nothing is persisted
## until Save; Cancel still restores the values snapshot when the overlay opened.
## The disabled Autosave row is world-only, so Reset leaves the live cadence
## untouched: this panel must not change a value it cannot show or revert.
func _on_settings_reset() -> void:
	var defaults := MenuSettings.defaults()
	_volume = int(defaults["volume"])
	_muted = bool(defaults["muted"])
	_sound_cues = MenuSettings.apply_sound_cues(defaults["sound_cues"])
	_sound_cue_volume = MenuSettings.apply_sound_cue_volume(
		defaults["sound_cue_volume"]
	)
	_window_mode = str(defaults["window_mode"])
	_vsync = bool(defaults["vsync"])
	_fps_cap = int(defaults["fps_cap"])
	_ui_scale = float(defaults["ui_scale"])
	_sensitivity = float(defaults["sensitivity"])
	_invert_y = bool(defaults["invert_y"])
	_camera_edge_scroll = bool(defaults["camera_edge_scroll"])
	_camera_zoom_to_cursor = bool(defaults["camera_zoom_to_cursor"])
	_color_mode = MenuSettings.apply_color_mode(defaults["color_mode"])
	_theme_mode = _apply_theme_mode(defaults["ui_theme"])
	_reduced_motion = MenuSettings.apply_reduced_motion(defaults["reduced_motion"])
	_day_night = MenuSettings.apply_day_night(defaults["day_night"])
	_weather_visuals = MenuSettings.apply_weather_visuals(defaults["weather_visuals"])
	_weather_affects_sim = MenuSettings.apply_weather_affects_sim(
		defaults["weather_affects_sim"]
	)
	_toast_announcements = MenuSettings.apply_toast_announcements(
		defaults["toast_announcements"]
	)
	_toast_verbosity = MenuSettings.apply_toast_verbosity(
		defaults["toast_verbosity"]
	)
	_notification_prefs = MenuSettings.apply_notification_prefs(
		defaults["notification_prefs"]
	)
	_crash_reports = MenuSettings.apply_crash_reports(defaults["crash_reports"])
	InputBindings.cancel_capture()
	InputBindings.cancel_pad_capture()
	set_process(false)
	_movement_scheme = InputBindings.reset_defaults()
	_language = _i18n.set_locale(MenuSettings.DEFAULT_LANGUAGE)
	MenuSettings.apply(_volume, _muted)
	MenuSettings.apply_window_mode(_window_mode)
	MenuSettings.apply_vsync(_vsync)
	MenuSettings.apply_fps_cap(_fps_cap)
	MenuSettings.apply_ui_scale(_ui_scale)
	MenuSettings.apply_camera_look(_sensitivity, _invert_y)
	MenuSettings.apply_camera_edge_scroll(_camera_edge_scroll)
	MenuSettings.apply_camera_zoom_to_cursor(_camera_zoom_to_cursor)
	_applying_settings = true
	_settings_slider.value = _volume
	_settings_mute.button_pressed = _muted
	_settings_sound_cues.select(_on_off_index(_sound_cues))
	_settings_sound_cue_volume.value = _sound_cue_volume
	_settings_window.select(MenuSettings.WINDOW_MODES.find(_window_mode))
	_settings_vsync.select(_vsync_option_index(_vsync))
	_settings_fps.select(MenuSettings.FPS_CAPS.find(_fps_cap))
	_settings_ui_scale.select(MenuSettings.ui_scale_index(_ui_scale))
	_settings_sensitivity.value = _sensitivity
	_settings_invert.select(_invert_y_index(_invert_y))
	_settings_edge_scroll.select(_on_off_index(_camera_edge_scroll))
	_settings_zoom_cursor.select(_on_off_index(_camera_zoom_to_cursor))
	_settings_color_mode.select(ColorMode.mode_index(_color_mode))
	_settings_theme.select(MenuSettings.ui_theme_index(_theme_mode))
	_settings_autosave.select(MenuSettings.autosave_index(_autosave_seconds))
	_settings_motion.select(_reduced_motion_index(_reduced_motion))
	_settings_day_night.select(_day_night_index(_day_night))
	_settings_weather_visuals.select(_on_off_index(_weather_visuals))
	_settings_weather_affects_sim.select(_on_off_index(_weather_affects_sim))
	_settings_announcements.select(
		MenuSettings.toast_announcements_index(_toast_announcements)
	)
	_settings_verbosity.select(
		MenuSettings.toast_verbosity_index(_toast_verbosity)
	)
	_select_notification_prefs()
	_settings_privacy.select(MenuSettings.crash_reports_index(_crash_reports))
	_settings_movement.select(InputBindings.SCHEMES.find(_movement_scheme))
	_applying_settings = false
	_refresh_capture_row()
	_refresh_conflicts()
	_update_volume_value()
	_update_sound_cue_volume_value()
	_update_sensitivity_value()
	_apply_locale(_language)
	_apply_menu_colors()
	_settings_status.text = _i18n.t("base.ui.menu.settings.reset_done")


## Clear cached slot previews. This is maintenance, not a persisted setting, so
## it never changes a value and never needs Save. A confirmation is required;
## only the preview PNGs (and their `.corrupt` quarantines) are removed.
func _on_settings_clear_thumbnails() -> void:
	if _clear_thumbs_dialog == null:
		_clear_thumbs_dialog = ConfirmationDialog.new()
		_clear_thumbs_dialog.name = "ClearThumbsDialog"
		_clear_thumbs_dialog.confirmed.connect(_confirm_clear_thumbnails)
		add_child(_clear_thumbs_dialog)
	_clear_thumbs_dialog.title = _i18n.t("base.ui.menu.settings.clear_thumbs.title")
	_clear_thumbs_dialog.dialog_text = _i18n.t(
		"base.ui.menu.settings.clear_thumbs.body"
	)
	_clear_thumbs_dialog.ok_button_text = _i18n.t(
		"base.ui.menu.settings.clear_thumbs.confirm"
	)
	_clear_thumbs_dialog.cancel_button_text = _i18n.t(
		"base.ui.menu.settings.clear_thumbs.cancel"
	)
	_clear_thumbs_dialog.popup_centered(Vector2i(480, 220))


func _confirm_clear_thumbnails() -> void:
	var removed := SaveSlots.clear_thumbnails(_slot_root_dir())
	_settings_status.text = _i18n.t(
		"base.ui.menu.settings.clear_thumbs.done", {"count": removed}
	)
	_refresh_slot_rows()
	_refresh_slot_summary()


## Flat MenuSettings state matching the main-menu preview fields. Used by both
## Settings export and the atomic import/rollback path.
func _menu_settings_state() -> Dictionary:
	return {
		"volume": _volume,
		"muted": _muted,
		"sound_cues": _sound_cues,
		"sound_cue_volume": _sound_cue_volume,
		"window_mode": _window_mode,
		"vsync": _vsync,
		"fps_cap": _fps_cap,
		"ui_scale": _ui_scale,
		"sensitivity": _sensitivity,
		"invert_y": _invert_y,
		"language": _language,
		"color_mode": _color_mode,
		"ui_theme": _theme_mode,
		"reduced_motion": _reduced_motion,
		"toast_announcements": _toast_announcements,
		"toast_verbosity": _toast_verbosity,
		"notification_prefs": _notification_prefs.duplicate(),
		"autosave_seconds": _autosave_seconds,
		"slot_sort": _slot_sort,
		"day_night": _day_night,
		"weather_visuals": _weather_visuals,
		"weather_affects_sim": _weather_affects_sim,
		"camera_edge_scroll": _camera_edge_scroll,
		"camera_zoom_to_cursor": _camera_zoom_to_cursor,
		"zone_auto_grow": MenuSettings.zone_auto_grow,
		"crash_reports": _crash_reports,
	}


func _settings_transfer_error_text(result: Dictionary) -> String:
	var code := int(result.get("code", SettingsProfiles.CODE_SCHEMA))
	return _i18n.t(
		SettingsProfiles.message_key(code),
		SettingsProfiles.message_args(result)
	)


func _refresh_settings_transfer_locale() -> void:
	if _settings_transfer_export == null or _settings_transfer_import == null:
		return
	_settings_transfer_export.text = _i18n.t(
		"base.ui.menu.settings.transfer.export"
	)
	_settings_transfer_import.text = _i18n.t(
		"base.ui.menu.settings.transfer.import"
	)
	_a11y_set(
		_settings_transfer_export,
		_settings_transfer_export.text,
		_i18n.t("base.ui.menu.settings.transfer.a11y.export")
	)
	_a11y_set(
		_settings_transfer_import,
		_settings_transfer_import.text,
		_i18n.t("base.ui.menu.settings.transfer.a11y.import")
	)
	if _settings_import_confirm_open:
		_refresh_settings_import_confirm_labels()


func _settings_export_clamp(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= limit:
		return trimmed
	return trimmed.substr(0, limit).strip_edges()


func _refresh_settings_export_locale() -> void:
	if _settings_copy_tsv == null or _settings_export_tsv == null:
		return
	_settings_copy_tsv.text = _i18n.t("base.ui.menu.settings.export.copy")
	_settings_export_tsv.text = _i18n.t("base.ui.menu.settings.export.export")
	if _settings_export_live != null:
		_settings_export_live.accessibility_name = _settings_export_clamp(
			_i18n.t("base.ui.menu.settings.export.a11y.live"),
			SETTINGS_EXPORT_LIVE_MAX
		)
		_settings_export_live.accessibility_description = _settings_export_clamp(
			_i18n.t("base.ui.menu.settings.export.a11y.live_idle"),
			SETTINGS_EXPORT_LIVE_MAX
		)
	_refresh_settings_export_a11y()
	_refresh_keybind_export_locale()
	_refresh_conflicts_export_locale()


func _refresh_conflicts_export_locale() -> void:
	if _settings_conflicts_copy_tsv == null \
			or _settings_conflicts_export_tsv == null:
		return
	_settings_conflicts_copy_tsv.text = _i18n.t(
		"base.ui.menu.settings.conflicts.export.copy"
	)
	_settings_conflicts_export_tsv.text = _i18n.t(
		"base.ui.menu.settings.conflicts.export.export"
	)
	_a11y_set(
		_settings_conflicts_copy_tsv,
		_settings_conflicts_copy_tsv.text,
		_i18n.t("base.ui.menu.settings.conflicts.export.a11y.copy")
	)
	_a11y_set(
		_settings_conflicts_export_tsv,
		_settings_conflicts_export_tsv.text,
		_i18n.t("base.ui.menu.settings.conflicts.export.a11y.export")
	)


func _refresh_keybind_export_locale() -> void:
	if _settings_keybind_copy_tsv == null \
			or _settings_keybind_export_tsv == null:
		return
	_settings_keybind_copy_tsv.text = _i18n.t(
		"base.ui.menu.settings.profiles.export.copy"
	)
	_settings_keybind_export_tsv.text = _i18n.t(
		"base.ui.menu.settings.profiles.export.export"
	)
	_refresh_keybind_export_a11y()


func _refresh_keybind_export_a11y() -> void:
	if _settings_keybind_copy_tsv != null:
		_a11y_set(
			_settings_keybind_copy_tsv,
			_settings_keybind_copy_tsv.text,
			_i18n.t("base.ui.menu.settings.profiles.export.a11y.copy")
		)
	if _settings_keybind_export_tsv != null:
		_a11y_set(
			_settings_keybind_export_tsv,
			_settings_keybind_export_tsv.text,
			_i18n.t("base.ui.menu.settings.profiles.export.a11y.export")
		)


func _refresh_language_export_locale() -> void:
	if _language_copy_button == null or _language_export_button == null:
		return
	_language_copy_button.text = _i18n.t("base.ui.language_packs.export.copy")
	_language_export_button.text = _i18n.t(
		"base.ui.language_packs.export.export"
	)
	var a11y := LanguagePacks.action_a11y(_i18n)
	_a11y_set(
		_language_copy_button,
		str(a11y["copy"]["name"]),
		str(a11y["copy"]["description"])
	)
	_a11y_set(
		_language_export_button,
		str(a11y["export"]["name"]),
		str(a11y["export"]["description"])
	)
	if _language_export_live != null:
		_language_export_live.accessibility_name = _settings_export_clamp(
			_i18n.t("base.ui.language_packs.export.a11y.live"),
			LANGUAGE_EXPORT_LIVE_MAX
		)
		if str(_language_export_live.accessibility_description).is_empty():
			_language_export_live.accessibility_description = (
				_settings_export_clamp(
					_i18n.t("base.ui.language_packs.export.a11y.live_idle"),
					LANGUAGE_EXPORT_LIVE_MAX
				)
			)


func _refresh_settings_export_a11y() -> void:
	if _settings_copy_tsv != null:
		_a11y_set(
			_settings_copy_tsv,
			_settings_copy_tsv.text,
			_i18n.t("base.ui.menu.settings.export.a11y.copy")
		)
	if _settings_export_tsv != null:
		_a11y_set(
			_settings_export_tsv,
			_settings_export_tsv.text,
			_i18n.t("base.ui.menu.settings.export.a11y.export")
		)
	if _settings_export_live != null:
		var live_name: String = _i18n.t(
			"base.ui.menu.settings.export.a11y.live"
		)
		var live_desc := str(_settings_export_live.accessibility_description)
		if live_desc.is_empty():
			live_desc = _i18n.t(
				"base.ui.menu.settings.export.a11y.live_idle"
			)
		_settings_export_live.accessibility_name = _settings_export_clamp(
			live_name, SETTINGS_EXPORT_LIVE_MAX
		)
		_settings_export_live.accessibility_description = (
			_settings_export_clamp(live_desc, SETTINGS_EXPORT_LIVE_MAX)
		)


func _set_settings_export_status(text: String, kind: String) -> void:
	_settings_export_last_announcement_kind = kind
	var bounded := _settings_export_clamp(text, SETTINGS_EXPORT_STATUS_MAX)
	if _settings_status != null:
		_settings_status.text = bounded
		_settings_status.accessibility_description = _a11y_clamp(bounded)
	if _settings_export_live != null:
		_settings_export_live.accessibility_name = _settings_export_clamp(
			_i18n.t("base.ui.menu.settings.export.a11y.live"),
			SETTINGS_EXPORT_LIVE_MAX
		)
		_settings_export_live.accessibility_description = (
			_settings_export_clamp(bounded, SETTINGS_EXPORT_LIVE_MAX)
		)


func _set_keybind_export_status(text: String, kind: String) -> void:
	_keybind_export_last_announcement_kind = kind
	var bounded := _settings_export_clamp(text, SETTINGS_EXPORT_STATUS_MAX)
	if _settings_status != null:
		_settings_status.text = bounded
		_settings_status.accessibility_description = _a11y_clamp(bounded)
	if _settings_export_live != null:
		_settings_export_live.accessibility_name = _settings_export_clamp(
			_i18n.t("base.ui.menu.settings.profiles.export.a11y.live"),
			SETTINGS_EXPORT_LIVE_MAX
		)
		_settings_export_live.accessibility_description = (
			_settings_export_clamp(bounded, SETTINGS_EXPORT_LIVE_MAX)
		)


func _set_conflicts_export_status(text: String, kind: String) -> void:
	_conflicts_export_last_announcement_kind = kind
	var bounded := _settings_export_clamp(text, SETTINGS_EXPORT_STATUS_MAX)
	if _settings_status != null:
		_settings_status.text = bounded
		_settings_status.accessibility_description = _a11y_clamp(bounded)
	if _settings_export_live != null:
		_settings_export_live.accessibility_name = _settings_export_clamp(
			_i18n.t("base.ui.menu.settings.conflicts.export.a11y.live"),
			SETTINGS_EXPORT_LIVE_MAX
		)
		_settings_export_live.accessibility_description = (
			_settings_export_clamp(bounded, SETTINGS_EXPORT_LIVE_MAX)
		)


## Override the export directory for tests; empty restores `user://exports`.
func settings_set_export_dir(dir: String) -> void:
	_settings_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
func settings_set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_settings_export_max_rows = (
		max_rows if max_rows > 0 else SETTINGS_TSV_EXPORT_MAX_ROWS
	)
	_settings_export_max_bytes = (
		max_bytes if max_bytes > 0 else SETTINGS_TSV_EXPORT_MAX_BYTES
	)


func settings_export_limits() -> Dictionary:
	return {
		"rows": _settings_export_max_rows,
		"bytes": _settings_export_max_bytes,
	}


func settings_export_filename() -> String:
	return SETTINGS_TSV_EXPORT_FILENAME


func settings_export_path() -> String:
	var root := (
		SETTINGS_TSV_EXPORT_DIR
		if _settings_export_dir.is_empty()
		else _settings_export_dir
	)
	return root.path_join(settings_export_filename())


func settings_set_export_state_for_smoke(state) -> void:
	_settings_export_state_override = state


func settings_set_export_unavailable_for_smoke(flag: bool) -> void:
	_settings_export_force_unavailable = flag


func settings_copy_button() -> Button:
	return _settings_copy_tsv


func settings_export_button() -> Button:
	return _settings_export_tsv


func settings_copy_requests() -> int:
	return _settings_export_copy_requests


func settings_export_requests() -> int:
	return _settings_export_requests


func settings_export_last_announcement_kind() -> String:
	return _settings_export_last_announcement_kind


func settings_export_snapshot() -> Dictionary:
	return {
		"open": _settings_overlay != null and _settings_overlay.visible,
		"status": _settings_status.text if _settings_status != null else "",
		"status_desc": (
			_settings_status.accessibility_description
			if _settings_status != null
			else ""
		),
		"live": (
			_settings_export_live.accessibility_description
			if _settings_export_live != null
			else ""
		),
		"live_name": (
			_settings_export_live.accessibility_name
			if _settings_export_live != null
			else ""
		),
		"live_mode": _a11y_live_name(_settings_export_live),
		"last_kind": _settings_export_last_announcement_kind,
		"copy_requests": _settings_export_copy_requests,
		"export_requests": _settings_export_requests,
		"last_copied_text": _settings_export_last_copied_text,
		"last_exported_text": _settings_export_last_exported_text,
		"last_export_path": _settings_export_last_export_path,
		"last_copy_result": _settings_export_last_copy_result.duplicate(true),
		"last_export_result": _settings_export_last_export_result.duplicate(true),
		"limits": settings_export_limits(),
		"path": settings_export_path(),
		"copy_text": _settings_copy_tsv.text if _settings_copy_tsv != null else "",
		"export_text": (
			_settings_export_tsv.text if _settings_export_tsv != null else ""
		),
	}


func _settings_export_state() -> Dictionary:
	if _settings_export_state_override != null:
		if _settings_export_state_override is Dictionary:
			return (_settings_export_state_override as Dictionary).duplicate(true)
		return {}
	return _menu_settings_state()


func _settings_export_missing_status() -> String:
	if _settings_overlay == null or not _settings_overlay.visible:
		return "closed"
	if not _settings_overlay.is_visible_in_tree():
		return "hidden"
	if _settings_export_force_unavailable:
		return "unavailable"
	if _settings_export_state_override != null:
		if not (_settings_export_state_override is Dictionary):
			return "unavailable"
		if (_settings_export_state_override as Dictionary).is_empty():
			return "empty"
	if _settings_export_state().is_empty():
		return "empty"
	return ""


func _settings_export_missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	match status:
		"empty":
			return _i18n.t(
				"base.ui.menu.settings.export.copy_empty"
				if is_copy
				else "base.ui.menu.settings.export.export_empty"
			)
		"closed":
			return _i18n.t(
				"base.ui.menu.settings.export.copy_closed"
				if is_copy
				else "base.ui.menu.settings.export.export_closed"
			)
		"hidden":
			return _i18n.t(
				"base.ui.menu.settings.export.copy_hidden"
				if is_copy
				else "base.ui.menu.settings.export.export_hidden"
			)
	return _i18n.t(
		"base.ui.menu.settings.export.copy_unavailable"
		if is_copy
		else "base.ui.menu.settings.export.export_unavailable"
	)


func settings_export_columns() -> Array:
	return MenuSettings.settings_export_columns(_i18n)


func settings_export_rows() -> Array:
	return MenuSettings.settings_export_rows(
		_settings_export_state(), MenuSettings.defaults(), _i18n
	)


func settings_export_summary() -> String:
	return MenuSettings.settings_export_summary(
		_settings_export_state(), MenuSettings.defaults(), _i18n
	)


func settings_export_text() -> String:
	return MenuSettings.settings_export_build_text(
		_settings_export_state(), MenuSettings.defaults(), _i18n
	)


func settings_export_within_bounds() -> bool:
	return MenuSettings.settings_export_within_bounds(
		_settings_export_state(),
		MenuSettings.defaults(),
		_i18n,
		_settings_export_max_rows,
		_settings_export_max_bytes
	)


## Copy every modeled setting row as deterministic localized TSV. Headless
## runs record the exact text and report the unavailable clipboard honestly.
## Closed, hidden, empty, and unavailable panels refuse without text.
func copy_settings_export() -> Dictionary:
	_settings_export_copy_requests += 1
	var result := {
		"ok": false,
		"status": "empty",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"filtered": false,
		"bytes": 0,
		"reason": "",
	}
	var missing_status := _settings_export_missing_status()
	if not missing_status.is_empty():
		result["status"] = missing_status
		result["reason"] = missing_status
		_settings_export_last_copy_result = result
		_set_settings_export_status(
			_settings_export_missing_message(missing_status, "copy"), "copy"
		)
		return result
	var state := _settings_export_state()
	var defaults := MenuSettings.defaults()
	var stats := MenuSettings.settings_export_stats(state, defaults, _i18n)
	var rows := int(stats.get("count", 0))
	var text := MenuSettings.settings_export_build_text(state, defaults, _i18n)
	if rows <= 0 or text.is_empty():
		result["status"] = "empty"
		result["reason"] = "empty"
		_settings_export_last_copy_result = result
		_set_settings_export_status(
			_settings_export_missing_message("empty", "copy"), "copy"
		)
		return result
	result["rows"] = rows
	result["bytes"] = text.to_utf8_buffer().size()
	result["text"] = text
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(
		DisplayServer.FEATURE_CLIPBOARD
	)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		result["written"] = true
		result["clipboard"] = true
		result["status"] = "copied"
	else:
		result["clipboard"] = false
		result["written"] = false
		result["status"] = "unavailable"
		result["reason"] = "headless" if headless else "no_clipboard"
	result["ok"] = true
	_settings_export_last_copied_text = text
	_settings_export_last_copy_result = result
	var msg := ""
	if str(result.get("status", "")) == "copied":
		msg = _i18n.t(
			"base.ui.menu.settings.export.copied",
			{"rows": _i18n.format_int(rows)}
		)
	else:
		msg = _i18n.t(
			"base.ui.menu.settings.export.copy_clipboard_unavailable",
			{"rows": _i18n.format_int(rows)}
		)
	_set_settings_export_status(msg, "copy")
	return result


## Export every modeled setting row as deterministic localized TSV through a
## `.tmp` sibling plus rename. Only this export file is written; settings.cfg,
## live statics, controls, and focus stay untouched. Closed/hidden/empty/
## unavailable/oversize/IO refusals report status without clobbering the final
## file. `path` overrides the default `user://exports/settings.tsv`.
func export_settings_tsv(path: String = "") -> Dictionary:
	_settings_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
		"missing": 0,
	}
	var missing_status := _settings_export_missing_status()
	if not missing_status.is_empty():
		result["status"] = missing_status
		result["error"] = missing_status
		_settings_export_last_export_result = result
		_set_settings_export_status(
			_settings_export_missing_message(missing_status, "export"), "export"
		)
		return result
	var state := _settings_export_state()
	var defaults := MenuSettings.defaults()
	var stats := MenuSettings.settings_export_stats(state, defaults, _i18n)
	var rows := int(stats.get("count", 0))
	result["rows"] = rows
	result["missing"] = int(stats.get("missing", 0))
	if rows <= 0:
		result["status"] = "empty"
		result["error"] = "empty"
		_settings_export_last_export_result = result
		_set_settings_export_status(
			_settings_export_missing_message("empty", "export"), "export"
		)
		return result
	if rows > _settings_export_max_rows:
		result["status"] = "too_large"
		result["error"] = "too_large"
		_settings_export_last_export_result = result
		_set_settings_export_status(
			_i18n.t("base.ui.menu.settings.export.too_large"), "export"
		)
		return result
	var content := MenuSettings.settings_export_build_text(
		state, defaults, _i18n
	)
	if content.to_utf8_buffer().size() > _settings_export_max_bytes:
		result["status"] = "too_large"
		result["error"] = "too_large"
		_settings_export_last_export_result = result
		_set_settings_export_status(
			_i18n.t("base.ui.menu.settings.export.too_large"), "export"
		)
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = settings_export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
		target = target.path_join(settings_export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
	if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
		fail_reason = "mkdir_failed"
	elif not DirAccess.dir_exists_absolute(abs_dir):
		fail_reason = "mkdir_failed"
	else:
		var tmp_path := abs_path + ".tmp"
		var file := FileAccess.open(tmp_path, FileAccess.WRITE)
		if file == null:
			fail_reason = "open_failed"
		else:
			file.store_string(content)
			file.flush()
			var write_error := file.get_error()
			file.close()
			if write_error != OK:
				fail_reason = "write_failed"
				DirAccess.remove_absolute(tmp_path)
			elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
				fail_reason = "rename_failed"
				DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["error"] = fail_reason
		_settings_export_last_export_result = result
		_set_settings_export_status(
			_i18n.t(
				"base.ui.menu.settings.export.export_failed",
				{"reason": fail_reason}
			),
			"export"
		)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_settings_export_last_export_path = abs_path
	_settings_export_last_exported_text = content
	_settings_export_last_export_result = result
	_set_settings_export_status(
		_i18n.t(
			"base.ui.menu.settings.export.exported",
			{
				"rows": _i18n.format_int(rows),
				"file": abs_path.get_file(),
			}
		),
		"export"
	)
	return result


func _on_settings_copy_tsv_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	copy_settings_export()


func _on_settings_export_tsv_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	export_settings_tsv()


## Deterministic pad/keyboard routing while the Copy/Export TSV pair owns
## focus. Standard Godot focus navigation also uses the wired neighbors; this
## helper keeps the pair switch/activate contract directly testable.
func settings_handle_pad(action: String) -> bool:
	if _settings_overlay == null or not _settings_overlay.visible:
		return false
	var owner := get_viewport().gui_get_focus_owner()
	var on_copy := owner == _settings_copy_tsv
	var on_export := owner == _settings_export_tsv
	if not on_copy and not on_export:
		return false
	match action:
		"ui_left", "ui_right":
			var target: Button = (
				_settings_export_tsv if on_copy else _settings_copy_tsv
			)
			if target == null or not target.is_visible_in_tree():
				return false
			_ring_target = target
			target.grab_focus()
			_update_focus_ring()
			return true
		"ui_accept":
			if on_copy:
				_on_settings_copy_tsv_pressed()
			else:
				_on_settings_export_tsv_pressed()
			return true
		"ui_cancel":
			_back()
			return true
	return false


# --- keybind profiles copy / export ----------------------------------------

func keybind_profiles_set_export_dir(dir: String) -> void:
	_keybind_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore constants.
func keybind_profiles_set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_keybind_export_max_rows = (
		max_rows if max_rows > 0 else KeybindProfiles.EXPORT_MAX_ROWS
	)
	_keybind_export_max_bytes = (
		max_bytes if max_bytes > 0 else KeybindProfiles.EXPORT_MAX_BYTES
	)


func keybind_profiles_set_export_unavailable_for_smoke(flag: bool) -> void:
	_keybind_export_force_unavailable = flag


func keybind_profiles_export_limits() -> Dictionary:
	return {"rows": _keybind_export_max_rows, "bytes": _keybind_export_max_bytes}


func keybind_profiles_export_filename() -> String:
	return KeybindProfiles.EXPORT_FILENAME


func keybind_profiles_export_path() -> String:
	var root := (
		KeybindProfiles.EXPORT_DIR
		if _keybind_export_dir.is_empty()
		else _keybind_export_dir
	)
	return root.path_join(keybind_profiles_export_filename())


func keybind_profiles_copy_button() -> Button:
	return _settings_keybind_copy_tsv


func keybind_profiles_export_button() -> Button:
	return _settings_keybind_export_tsv


func keybind_profiles_copy_requests() -> int:
	return _keybind_export_copy_requests


func keybind_profiles_export_requests() -> int:
	return _keybind_export_requests


func keybind_profiles_export_last_announcement_kind() -> String:
	return _keybind_export_last_announcement_kind


func keybind_profiles_export_snapshot() -> Dictionary:
	return {
		"open": _settings_overlay != null and _settings_overlay.visible,
		"status": _settings_status.text if _settings_status != null else "",
		"status_desc": (
			_settings_status.accessibility_description
			if _settings_status != null
			else ""
		),
		"live": (
			_settings_export_live.accessibility_description
			if _settings_export_live != null
			else ""
		),
		"live_name": (
			_settings_export_live.accessibility_name
			if _settings_export_live != null
			else ""
		),
		"live_mode": _a11y_live_name(_settings_export_live),
		"last_kind": _keybind_export_last_announcement_kind,
		"copy_requests": _keybind_export_copy_requests,
		"export_requests": _keybind_export_requests,
		"last_copied_text": _keybind_export_last_copied_text,
		"last_exported_text": _keybind_export_last_exported_text,
		"last_export_path": _keybind_export_last_export_path,
		"last_copy_result": _keybind_export_last_copy_result.duplicate(true),
		"last_export_result": _keybind_export_last_export_result.duplicate(true),
		"limits": keybind_profiles_export_limits(),
		"path": keybind_profiles_export_path(),
		"copy_text": (
			_settings_keybind_copy_tsv.text
			if _settings_keybind_copy_tsv != null else ""
		),
		"export_text": (
			_settings_keybind_export_tsv.text
			if _settings_keybind_export_tsv != null else ""
		),
	}


func _keybind_export_pair_owns_focus() -> bool:
	if not is_inside_tree():
		return false
	var owner := get_viewport().gui_get_focus_owner()
	return (
		owner != null
		and (
			owner == _settings_keybind_copy_tsv
			or owner == _settings_keybind_export_tsv
		)
	)


func _keybind_export_missing_status() -> String:
	if _settings_overlay == null or not _settings_overlay.visible:
		return "closed"
	if not _settings_overlay.is_visible_in_tree():
		return "hidden"
	if _keybind_export_force_unavailable:
		return "unavailable"
	if keybind_profiles_export_rows().is_empty():
		return "empty"
	return ""


func _keybind_export_missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	match status:
		"empty":
			return _i18n.t(
				"base.ui.menu.settings.profiles.export.copy_empty"
				if is_copy
				else "base.ui.menu.settings.profiles.export.export_empty"
			)
		"closed":
			return _i18n.t(
				"base.ui.menu.settings.profiles.export.copy_closed"
				if is_copy
				else "base.ui.menu.settings.profiles.export.export_closed"
			)
		"hidden":
			return _i18n.t(
				"base.ui.menu.settings.profiles.export.copy_hidden"
				if is_copy
				else "base.ui.menu.settings.profiles.export.export_hidden"
			)
	return _i18n.t(
		"base.ui.menu.settings.profiles.export.copy_unavailable"
		if is_copy
		else "base.ui.menu.settings.profiles.export.export_unavailable"
	)


func keybind_profiles_export_columns() -> Array:
	return KeybindProfiles.export_columns(_i18n)


func keybind_profiles_export_rows() -> Array:
	return KeybindProfiles.export_rows(null, null, _i18n)


func keybind_profiles_export_summary() -> String:
	return KeybindProfiles.export_summary(null, null, _i18n)


func keybind_profiles_export_text() -> String:
	return KeybindProfiles.export_build_text(null, null, _i18n)


func keybind_profiles_export_within_bounds() -> bool:
	return KeybindProfiles.export_within_bounds(
		null, null, _i18n, _keybind_export_max_rows, _keybind_export_max_bytes
	)


## Copy the modeled keybind table. The optional seam is the headless test hook;
## without it the real clipboard is used only when available.
func copy_keybind_profiles_export(clipboard_seam := Callable()) -> Dictionary:
	_keybind_export_copy_requests += 1
	var result := {
		"ok": false,
		"status": "empty",
		"rows": 0,
		"bytes": 0,
		"text": "",
		"clipboard": false,
		"written": false,
		"reason": "",
	}
	var missing_status := _keybind_export_missing_status()
	if not missing_status.is_empty():
		result["status"] = missing_status
		result["reason"] = missing_status
		_keybind_export_last_copy_result = result.duplicate(true)
		_set_keybind_export_status(
			_keybind_export_missing_message(missing_status, "copy"), "copy"
		)
		return result
	var copied := KeybindProfiles.copy_tsv(null, _i18n, clipboard_seam)
	result.merge(copied, true)
	_keybind_export_last_copy_result = copied.duplicate(true)
	_keybind_export_last_copied_text = str(copied.get("text", ""))
	var rows := int(copied.get("rows", 0))
	var message := ""
	if rows <= 0:
		message = _i18n.t(
			"base.ui.menu.settings.profiles.export.copy_empty"
		)
	elif str(copied.get("status", "")) == "copied":
		message = _i18n.t(
			"base.ui.menu.settings.profiles.export.copied",
			{"rows": _i18n.format_int(rows)}
		)
	else:
		message = _i18n.t(
			"base.ui.menu.settings.profiles.export.copy_clipboard_unavailable",
			{"rows": _i18n.format_int(rows)}
		)
	_set_keybind_export_status(message, "copy")
	return result


## Export the modeled keybind table atomically. `path` overrides the default
## `user://exports/keybind_profiles.tsv`; the injectable bounds refuse safely.
func export_keybind_profiles_tsv(path: String = "") -> Dictionary:
	_keybind_export_requests += 1
	var target := path
	if target.strip_edges().is_empty():
		target = keybind_profiles_export_path()
	var missing_status := _keybind_export_missing_status()
	if not missing_status.is_empty():
		var refused := {
			"ok": false,
			"status": missing_status,
			"path": "",
			"file": "",
			"rows": 0,
			"missing": 0,
			"bytes": 0,
			"written": false,
			"text": "",
			"error": missing_status,
		}
		_keybind_export_last_export_result = refused.duplicate(true)
		_set_keybind_export_status(
			_keybind_export_missing_message(missing_status, "export"), "export"
		)
		return refused
	var exported := KeybindProfiles.export_tsv(
		target, null, _i18n, _keybind_export_max_rows, _keybind_export_max_bytes
	)
	_keybind_export_last_export_result = exported.duplicate(true)
	var message := ""
	match str(exported.get("status", "")):
		"exported":
			_keybind_export_last_export_path = str(exported.get("path", ""))
			_keybind_export_last_exported_text = str(exported.get("text", ""))
			message = _i18n.t(
				"base.ui.menu.settings.profiles.export.exported",
				{
					"rows": _i18n.format_int(int(exported.get("rows", 0))),
					"file": str(exported.get("path", "")).get_file(),
				}
			)
		"too_large":
			message = _i18n.t(
				"base.ui.menu.settings.profiles.export.too_large"
			)
		"empty":
			message = _i18n.t(
				"base.ui.menu.settings.profiles.export.export_empty"
			)
		_:
			message = _i18n.t(
				"base.ui.menu.settings.profiles.export.export_failed",
				{"reason": str(exported.get("error", "io"))}
			)
	_set_keybind_export_status(message, "export")
	return exported


func _on_keybind_profiles_copy_tsv_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	copy_keybind_profiles_export()


func _on_keybind_profiles_export_tsv_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	export_keybind_profiles_tsv()


## Deterministic pad/keyboard routing while the keybind Copy/Export pair owns
## focus; mirrors `settings_handle_pad` for the second export pair.
func keybind_profiles_handle_pad(action: String) -> bool:
	if _settings_overlay == null or not _settings_overlay.visible:
		return false
	var owner := get_viewport().gui_get_focus_owner()
	var on_copy := owner == _settings_keybind_copy_tsv
	var on_export := owner == _settings_keybind_export_tsv
	if not on_copy and not on_export:
		return false
	match action:
		"ui_left", "ui_right":
			var target: Button = (
				_settings_keybind_export_tsv
				if on_copy else _settings_keybind_copy_tsv
			)
			if target == null or not target.is_visible_in_tree():
				return false
			_ring_target = target
			target.grab_focus()
			_update_focus_ring()
			return true
		"ui_accept":
			if on_copy:
				_on_keybind_profiles_copy_tsv_pressed()
			else:
				_on_keybind_profiles_export_tsv_pressed()
			return true
		"ui_cancel":
			_back()
			return true
	return false


# --- keybind conflicts copy / export ---------------------------------------

func keybind_conflicts_set_export_dir(dir: String) -> void:
	_conflicts_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore constants.
func keybind_conflicts_set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_conflicts_export_max_rows = (
		max_rows if max_rows > 0 else KeybindConflicts.EXPORT_MAX_ROWS
	)
	_conflicts_export_max_bytes = (
		max_bytes if max_bytes > 0 else KeybindConflicts.EXPORT_MAX_BYTES
	)


func keybind_conflicts_set_export_unavailable_for_smoke(flag: bool) -> void:
	_conflicts_export_force_unavailable = flag


func keybind_conflicts_export_limits() -> Dictionary:
	return {
		"rows": _conflicts_export_max_rows,
		"bytes": _conflicts_export_max_bytes,
	}


func keybind_conflicts_export_filename() -> String:
	return KeybindConflicts.EXPORT_FILENAME


func keybind_conflicts_export_path() -> String:
	var root := (
		KeybindConflicts.EXPORT_DIR
		if _conflicts_export_dir.is_empty()
		else _conflicts_export_dir
	)
	return root.path_join(keybind_conflicts_export_filename())


func keybind_conflicts_copy_button() -> Button:
	return _settings_conflicts_copy_tsv


func keybind_conflicts_export_button() -> Button:
	return _settings_conflicts_export_tsv


func keybind_conflicts_copy_requests() -> int:
	return _conflicts_export_copy_requests


func keybind_conflicts_export_requests() -> int:
	return _conflicts_export_requests


func keybind_conflicts_export_last_announcement_kind() -> String:
	return _conflicts_export_last_announcement_kind


func keybind_conflicts_export_snapshot() -> Dictionary:
	return {
		"open": _settings_overlay != null and _settings_overlay.visible,
		"panel_open": _conflicts_open,
		"status": _settings_status.text if _settings_status != null else "",
		"live": (
			_settings_export_live.accessibility_description
			if _settings_export_live != null else ""
		),
		"live_mode": _a11y_live_name(_settings_export_live),
		"last_kind": _conflicts_export_last_announcement_kind,
		"copy_requests": _conflicts_export_copy_requests,
		"export_requests": _conflicts_export_requests,
		"last_copied_text": _conflicts_export_last_copied_text,
		"last_exported_text": _conflicts_export_last_exported_text,
		"last_export_path": _conflicts_export_last_export_path,
		"last_copy_result": _conflicts_export_last_copy_result.duplicate(true),
		"last_export_result": _conflicts_export_last_export_result.duplicate(true),
		"limits": keybind_conflicts_export_limits(),
		"path": keybind_conflicts_export_path(),
		"copy_text": (
			_settings_conflicts_copy_tsv.text
			if _settings_conflicts_copy_tsv != null else ""
		),
		"export_text": (
			_settings_conflicts_export_tsv.text
			if _settings_conflicts_export_tsv != null else ""
		),
	}


func _conflicts_export_pair_owns_focus() -> bool:
	if not is_inside_tree():
		return false
	var owner := get_viewport().gui_get_focus_owner()
	return (
		owner != null
		and (
			owner == _settings_conflicts_copy_tsv
			or owner == _settings_conflicts_export_tsv
		)
	)


func _conflicts_export_missing_status() -> String:
	if _settings_overlay == null or not _settings_overlay.visible:
		return "closed"
	if (
		not _settings_overlay.is_visible_in_tree()
		or not _conflicts_open
		or _settings_conflicts_export_row == null
		or not _settings_conflicts_export_row.is_visible_in_tree()
	):
		return "hidden"
	if _conflicts_export_force_unavailable:
		return "unavailable"
	if keybind_conflicts_export_rows().is_empty():
		return "empty"
	return ""


func _conflicts_export_missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	match status:
		"empty":
			return _i18n.t(
				"base.ui.menu.settings.conflicts.export.copy_empty"
				if is_copy
				else "base.ui.menu.settings.conflicts.export.export_empty"
			)
		"closed":
			return _i18n.t(
				"base.ui.menu.settings.conflicts.export.copy_closed"
				if is_copy
				else "base.ui.menu.settings.conflicts.export.export_closed"
			)
		"hidden":
			return _i18n.t(
				"base.ui.menu.settings.conflicts.export.copy_hidden"
				if is_copy
				else "base.ui.menu.settings.conflicts.export.export_hidden"
			)
	return _i18n.t(
		"base.ui.menu.settings.conflicts.export.copy_unavailable"
		if is_copy
		else "base.ui.menu.settings.conflicts.export.export_unavailable"
	)


func keybind_conflicts_export_columns() -> Array:
	return KeybindConflicts.export_columns(_i18n)


func keybind_conflicts_export_rows() -> Array:
	return KeybindConflicts.export_rows(null, _i18n, conflict_rows())


func keybind_conflicts_export_summary() -> String:
	return KeybindConflicts.export_summary(null, _i18n, conflict_rows())


func keybind_conflicts_export_text() -> String:
	return KeybindConflicts.export_build_text(null, _i18n, conflict_rows())


func keybind_conflicts_export_within_bounds() -> bool:
	return KeybindConflicts.export_within_bounds(
		null, _i18n, _conflicts_export_max_rows, _conflicts_export_max_bytes,
		conflict_rows()
	)


## Copy the modeled conflict table. The optional seam is the headless test
## hook; without it the real clipboard is used only when available.
func copy_keybind_conflicts_export(clipboard_seam := Callable()) -> Dictionary:
	_conflicts_export_copy_requests += 1
	var result := {
		"ok": false,
		"status": "empty",
		"rows": 0,
		"bytes": 0,
		"text": "",
		"clipboard": false,
		"written": false,
		"reason": "",
	}
	var missing_status := _conflicts_export_missing_status()
	if not missing_status.is_empty():
		result["status"] = missing_status
		result["reason"] = missing_status
		_conflicts_export_last_copy_result = result.duplicate(true)
		_set_conflicts_export_status(
			_conflicts_export_missing_message(missing_status, "copy"), "copy"
		)
		return result
	var copied := KeybindConflicts.copy_tsv(
		null, _i18n, clipboard_seam, conflict_rows()
	)
	result.merge(copied, true)
	_conflicts_export_last_copy_result = copied.duplicate(true)
	_conflicts_export_last_copied_text = str(copied.get("text", ""))
	var rows := int(copied.get("rows", 0))
	var message := ""
	if rows <= 0:
		message = _i18n.t(
			"base.ui.menu.settings.conflicts.export.copy_empty"
		)
	elif str(copied.get("status", "")) == "copied":
		message = _i18n.t(
			"base.ui.menu.settings.conflicts.export.copied",
			{"rows": _i18n.format_int(rows)}
		)
	else:
		message = _i18n.t(
			"base.ui.menu.settings.conflicts.export.copy_clipboard_unavailable",
			{"rows": _i18n.format_int(rows)}
		)
	_set_conflicts_export_status(message, "copy")
	return result


## Export the modeled conflict table atomically. `path` overrides the default
## `user://exports/keybind_conflicts.tsv`; injectable bounds refuse safely.
func export_keybind_conflicts_tsv(path: String = "") -> Dictionary:
	_conflicts_export_requests += 1
	var target := path
	if target.strip_edges().is_empty():
		target = keybind_conflicts_export_path()
	var missing_status := _conflicts_export_missing_status()
	if not missing_status.is_empty():
		var refused := {
			"ok": false,
			"status": missing_status,
			"path": "",
			"file": "",
			"rows": 0,
			"missing": 0,
			"bytes": 0,
			"written": false,
			"text": "",
			"error": missing_status,
		}
		_conflicts_export_last_export_result = refused.duplicate(true)
		_set_conflicts_export_status(
			_conflicts_export_missing_message(missing_status, "export"), "export"
		)
		return refused
	var exported := KeybindConflicts.export_tsv(
		target, null, _i18n, _conflicts_export_max_rows, _conflicts_export_max_bytes,
		conflict_rows()
	)
	_conflicts_export_last_export_result = exported.duplicate(true)
	var message := ""
	match str(exported.get("status", "")):
		"exported":
			_conflicts_export_last_export_path = str(exported.get("path", ""))
			_conflicts_export_last_exported_text = str(exported.get("text", ""))
			message = _i18n.t(
				"base.ui.menu.settings.conflicts.export.exported",
				{
					"rows": _i18n.format_int(int(exported.get("rows", 0))),
					"file": str(exported.get("path", "")).get_file(),
				}
			)
		"too_large":
			message = _i18n.t(
				"base.ui.menu.settings.conflicts.export.too_large"
			)
		"empty":
			message = _i18n.t(
				"base.ui.menu.settings.conflicts.export.export_empty"
			)
		_:
			message = _i18n.t(
				"base.ui.menu.settings.conflicts.export.export_failed",
				{"reason": str(exported.get("error", "io"))}
			)
	_set_conflicts_export_status(message, "export")
	return exported


func _on_conflicts_copy_tsv_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	copy_keybind_conflicts_export()


func _on_conflicts_export_tsv_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	export_keybind_conflicts_tsv()


## Deterministic pad/keyboard routing while the conflict Copy/Export pair owns
## focus; mirrors the other export pairs.
func keybind_conflicts_handle_pad(action: String) -> bool:
	if _settings_overlay == null or not _settings_overlay.visible:
		return false
	var owner := get_viewport().gui_get_focus_owner()
	var on_copy := owner == _settings_conflicts_copy_tsv
	var on_export := owner == _settings_conflicts_export_tsv
	if not on_copy and not on_export:
		return false
	match action:
		"ui_left", "ui_right":
			var target: Button = (
				_settings_conflicts_export_tsv
				if on_copy else _settings_conflicts_copy_tsv
			)
			if target == null or not target.is_visible_in_tree():
				return false
			_ring_target = target
			target.grab_focus()
			_update_focus_ring()
			return true
		"ui_accept":
			if on_copy:
				_on_conflicts_copy_tsv_pressed()
			else:
				_on_conflicts_export_tsv_pressed()
			return true
		"ui_cancel":
			_back()
			return true
	return false


# --- language packs copy / export -----------------------------------------

func language_export_copy_button() -> Button:
	return _language_copy_button


func language_export_export_button() -> Button:
	return _language_export_button


func language_export_copy_requests() -> int:
	return _language_export_copy_requests


func language_export_requests() -> int:
	return _language_export_requests


func language_export_last_kind() -> String:
	return _language_export_last_kind


## Override the export directory for tests; empty restores `user://exports`.
func language_export_set_dir(dir: String) -> void:
	LanguagePacks.set_export_dir(dir)


## Test hook: tighten export bounds; non-positive values restore the defaults.
func language_export_set_bounds(max_rows: int, max_bytes: int) -> void:
	LanguagePacks.set_export_bounds(max_rows, max_bytes)


func language_export_set_clipboard_seam(seam: Callable) -> void:
	_language_export_clipboard_seam = seam


func language_export_limits() -> Dictionary:
	return LanguagePacks.export_limits()


func language_export_filename() -> String:
	return LanguagePacks.export_filename()


func language_export_path() -> String:
	return LanguagePacks.export_path()


func language_export_loaded() -> Dictionary:
	return LanguagePacks.load_all(WorldI18n.pack_dir())


func language_export_reference_keys() -> PackedStringArray:
	return _i18n.keys("en")


func language_export_options() -> Dictionary:
	return {
		"include_builtins": true,
		"builtin_keys": {"en": _i18n.keys("en"), "de": _i18n.keys("de")},
		"pack_dir": WorldI18n.pack_dir(),
	}


func language_export_enabled_codes() -> Array:
	return [str(_i18n.locale())]


func language_export_columns() -> Array:
	return LanguagePacks.export_columns(_i18n)


func language_export_rows() -> Array:
	var loaded := language_export_loaded()
	return LanguagePacks.export_rows(
		_i18n,
		loaded.get("packs", []),
		loaded.get("skipped", []),
		language_export_reference_keys(),
		language_export_enabled_codes(),
		language_export_options()
	)


func language_export_text() -> String:
	var loaded := language_export_loaded()
	return LanguagePacks.build_export_text(
		_i18n,
		loaded.get("packs", []),
		loaded.get("skipped", []),
		language_export_reference_keys(),
		language_export_enabled_codes(),
		language_export_options()
	)


func language_export_snapshot() -> Dictionary:
	return {
		"open": _settings_overlay != null and _settings_overlay.visible,
		"status": _settings_status.text if _settings_status != null else "",
		"status_desc": (
			_settings_status.accessibility_description
			if _settings_status != null
			else ""
		),
		"live": (
			_language_export_live.accessibility_description
			if _language_export_live != null
			else ""
		),
		"live_name": (
			_language_export_live.accessibility_name
			if _language_export_live != null
			else ""
		),
		"last_kind": _language_export_last_kind,
		"copy_requests": _language_export_copy_requests,
		"export_requests": _language_export_requests,
		"last_copied_text": _language_export_last_copied_text,
		"last_exported_text": _language_export_last_exported_text,
		"last_export_path": _language_export_last_export_path,
		"last_copy_result": _language_export_last_copy_result.duplicate(true),
		"last_export_result": _language_export_last_export_result.duplicate(true),
		"limits": language_export_limits(),
		"path": language_export_path(),
		"copy_text": (
			_language_copy_button.text if _language_copy_button != null else ""
		),
		"export_text": (
			_language_export_button.text if _language_export_button != null else ""
		),
	}


func _set_language_export_status(text: String, kind: String) -> void:
	_language_export_last_kind = kind
	var bounded := _settings_export_clamp(text, LANGUAGE_EXPORT_STATUS_MAX)
	if _settings_status != null:
		_settings_status.text = bounded
		_settings_status.accessibility_description = _a11y_clamp(bounded)
	if _language_export_live != null:
		_language_export_live.accessibility_name = _settings_export_clamp(
			_i18n.t("base.ui.language_packs.export.a11y.live"),
			LANGUAGE_EXPORT_LIVE_MAX
		)
		_language_export_live.accessibility_description = (
			_settings_export_clamp(bounded, LANGUAGE_EXPORT_LIVE_MAX)
		)


## Copy every modeled language-pack row as deterministic localized TSV.
## Headless runs record the exact text and report the unavailable clipboard
## honestly.
func copy_language_export() -> Dictionary:
	_language_export_copy_requests += 1
	var loaded := language_export_loaded()
	var result := LanguagePacks.copy_export(
		_i18n,
		loaded.get("packs", []),
		loaded.get("skipped", []),
		language_export_reference_keys(),
		language_export_enabled_codes(),
		language_export_options(),
		_language_export_clipboard_seam
	)
	_language_export_last_copied_text = str(result.get("text", ""))
	_language_export_last_copy_result = result.duplicate(true)
	_set_language_export_status(
		LanguagePacks.copy_status_text(_i18n, result), "copy"
	)
	return result


## Export every modeled language-pack row through a `.tmp` sibling plus
## rename. Only this file is written; pack files, settings, and the active
## locale stay untouched.
func export_language_tsv(path: String = "") -> Dictionary:
	_language_export_requests += 1
	var loaded := language_export_loaded()
	var target := path
	if target.strip_edges().is_empty():
		target = language_export_path()
	var result := LanguagePacks.export_tsv(
		_i18n,
		loaded.get("packs", []),
		loaded.get("skipped", []),
		language_export_reference_keys(),
		language_export_enabled_codes(),
		language_export_options(),
		target
	)
	_language_export_last_exported_text = str(result.get("text", ""))
	_language_export_last_export_path = str(result.get("path", ""))
	_language_export_last_export_result = result.duplicate(true)
	_set_language_export_status(
		LanguagePacks.export_status_text(_i18n, result), "export"
	)
	return result


func _on_language_copy_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	copy_language_export()


func _on_language_export_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	export_language_tsv()


## Deterministic pad routing while the Language Copy/Export pair owns focus.
func language_export_handle_pad(action: String) -> bool:
	if _settings_overlay == null or not _settings_overlay.visible:
		return false
	var owner := get_viewport().gui_get_focus_owner()
	var on_copy := owner == _language_copy_button
	var on_export := owner == _language_export_button
	if not on_copy and not on_export:
		return false
	match action:
		"ui_left", "ui_right":
			var target: Button = (
				_language_export_button if on_copy else _language_copy_button
			)
			if target == null or not target.is_visible_in_tree():
				return false
			_ring_target = target
			target.grab_focus()
			_update_focus_ring()
			return true
		"ui_accept":
			if on_copy:
				_on_language_copy_pressed()
			else:
				_on_language_export_pressed()
			return true
	return false


func _refresh_settings_import_confirm_labels() -> void:
	if _settings_import_confirm_title == null:
		return
	var source := str(_settings_import_pending.get("path", _settings_export_path))
	var checksum := str(_settings_import_pending.get("checksum", ""))
	var count := int(_settings_import_pending.get("count", 0))
	var title: String = _i18n.t(
		"base.ui.menu.settings.transfer.confirm.title"
	)
	var body: String = _i18n.t(
		"base.ui.menu.settings.transfer.confirm.body",
		{
			"count": _i18n.format_int(count),
			"source": source,
			"checksum": checksum,
		}
	)
	_settings_import_confirm_title.text = title
	_settings_import_confirm_body.text = body
	_settings_import_confirm_confirm.text = _i18n.t(
		"base.ui.menu.settings.transfer.confirm.confirm"
	)
	_settings_import_confirm_cancel.text = _i18n.t(
		"base.ui.menu.settings.transfer.confirm.cancel"
	)
	_a11y_set(
		_settings_import_confirm_title,
		title,
		_i18n.t("base.ui.menu.settings.transfer.a11y.title")
	)
	_a11y_set(
		_settings_import_confirm_body,
		title,
		body
	)
	_a11y_set(
		_settings_import_confirm_confirm,
		_settings_import_confirm_confirm.text,
		_i18n.t("base.ui.menu.settings.transfer.a11y.confirm")
	)
	_a11y_set(
		_settings_import_confirm_cancel,
		_settings_import_confirm_cancel.text,
		_i18n.t("base.ui.menu.settings.transfer.a11y.cancel")
	)


## Export the current Settings values (including staged previews) as a sealed,
## deterministic JSON document. Only the export file is written.
func _on_settings_transfer_export_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	var result := SettingsProfiles.export_state(
		_menu_settings_state(), _settings_export_path
	)
	if str(result.get("status", "error")) == "ok":
		_settings_status.text = _i18n.t(
			"base.ui.menu.settings.transfer.exported",
			{
				"count": _i18n.format_int(int(result.get("count", 0))),
				"file": str(result.get("path", _settings_export_path)).get_file(),
			}
		)
	else:
		_settings_status.text = _i18n.t(
			"base.ui.menu.settings.transfer.export_failed",
			{"reason": _settings_transfer_error_text(result)}
		)
	_refresh_accessibility()


## Read and validate the import file first. Invalid files show a localized
## error and touch nothing; valid files open a Cancel-first confirmation.
func _on_settings_transfer_import_pressed() -> void:
	if _settings_overlay == null or not _settings_overlay.visible:
		return
	if _settings_import_confirm_open:
		return
	var result := SettingsProfiles.import_file(_settings_export_path)
	if str(result.get("status", "error")) != "ok":
		_settings_status.text = _i18n.t(
			"base.ui.menu.settings.transfer.import_failed",
			{"reason": _settings_transfer_error_text(result)}
		)
		_refresh_accessibility()
		return
	_open_settings_import_confirm(result)


func _open_settings_import_confirm(result: Dictionary) -> void:
	if _settings_import_confirm_overlay == null:
		return
	_settings_import_pending = result.duplicate(true)
	_settings_import_confirm_open = true
	_settings_import_confirm_overlay.visible = true
	_refresh_settings_import_confirm_labels()
	_wire_settings_import_confirm_focus()
	_ring_target = _settings_import_confirm_cancel
	_settings_import_confirm_cancel.grab_focus()
	_update_focus_ring()
	call_deferred("_update_focus_ring")


func _on_settings_import_confirm_cancel_pressed() -> void:
	if not _settings_import_confirm_open:
		return
	_play_ui_cue("ui_cancel")
	_close_settings_import_confirm(true)


func _close_settings_import_confirm(restore_focus := true) -> void:
	if _settings_import_confirm_overlay != null:
		_settings_import_confirm_overlay.visible = false
	_settings_import_confirm_open = false
	_settings_import_pending = {}
	if restore_focus and _settings_overlay != null and _settings_overlay.visible:
		var target: Control = null
		if _settings_transfer_import != null \
				and _settings_transfer_import.is_visible_in_tree():
			target = _settings_transfer_import
		elif _settings_search != null and _settings_search.is_visible_in_tree():
			target = _settings_search
		elif _settings_slider != null:
			target = _settings_slider
		if target != null:
			_ring_target = target
			target.grab_focus()
			_update_focus_ring()
			call_deferred("_update_focus_ring")
	_refresh_accessibility()


## Apply every imported value to the live statics and controls. The caller
## owns snapshotting/rollback around this step.
func _apply_menu_settings_state(flat: Dictionary) -> void:
	_volume = int(flat["volume"])
	_muted = bool(flat["muted"])
	_sound_cues = MenuSettings.apply_sound_cues(flat["sound_cues"])
	_sound_cue_volume = MenuSettings.apply_sound_cue_volume(
		flat["sound_cue_volume"]
	)
	_window_mode = str(flat["window_mode"])
	_vsync = bool(flat["vsync"])
	_fps_cap = int(flat["fps_cap"])
	_ui_scale = float(flat["ui_scale"])
	_sensitivity = float(flat["sensitivity"])
	_invert_y = bool(flat["invert_y"])
	_camera_edge_scroll = bool(flat["camera_edge_scroll"])
	_camera_zoom_to_cursor = bool(flat["camera_zoom_to_cursor"])
	_color_mode = MenuSettings.apply_color_mode(flat["color_mode"])
	_theme_mode = _apply_theme_mode(flat["ui_theme"])
	_autosave_seconds = MenuSettings.apply_autosave(flat["autosave_seconds"])
	_reduced_motion = MenuSettings.apply_reduced_motion(flat["reduced_motion"])
	_day_night = MenuSettings.apply_day_night(flat["day_night"])
	_weather_visuals = MenuSettings.apply_weather_visuals(flat["weather_visuals"])
	_weather_affects_sim = MenuSettings.apply_weather_affects_sim(
		flat["weather_affects_sim"]
	)
	_toast_announcements = MenuSettings.apply_toast_announcements(
		flat["toast_announcements"]
	)
	_toast_verbosity = MenuSettings.apply_toast_verbosity(flat["toast_verbosity"])
	_notification_prefs = MenuSettings.apply_notification_prefs(
		flat["notification_prefs"]
	)
	_crash_reports = MenuSettings.apply_crash_reports(flat["crash_reports"])
	_slot_sort = MenuSettings.sanitize_slot_sort(flat["slot_sort"])
	MenuSettings.apply(_volume, _muted)
	MenuSettings.apply_window_mode(_window_mode)
	MenuSettings.apply_vsync(_vsync)
	MenuSettings.apply_fps_cap(_fps_cap)
	MenuSettings.apply_ui_scale(_ui_scale)
	MenuSettings.apply_camera_look(_sensitivity, _invert_y)
	MenuSettings.apply_camera_edge_scroll(_camera_edge_scroll)
	MenuSettings.apply_camera_zoom_to_cursor(_camera_zoom_to_cursor)
	MenuSettings.apply_zone_auto_grow(flat["zone_auto_grow"])
	_language = str(flat["language"])
	_language = _apply_locale(_language)
	_rebuild_language_options()
	_applying_settings = true
	_settings_slider.value = _volume
	_settings_mute.button_pressed = _muted
	_settings_sound_cues.select(_on_off_index(_sound_cues))
	_settings_sound_cue_volume.value = _sound_cue_volume
	_settings_window.select(MenuSettings.WINDOW_MODES.find(_window_mode))
	_settings_vsync.select(_vsync_option_index(_vsync))
	_settings_fps.select(MenuSettings.FPS_CAPS.find(_fps_cap))
	_settings_ui_scale.select(MenuSettings.ui_scale_index(_ui_scale))
	_settings_sensitivity.value = _sensitivity
	_settings_invert.select(_invert_y_index(_invert_y))
	_settings_edge_scroll.select(_on_off_index(_camera_edge_scroll))
	_settings_zoom_cursor.select(_on_off_index(_camera_zoom_to_cursor))
	_settings_color_mode.select(ColorMode.mode_index(_color_mode))
	_settings_theme.select(MenuSettings.ui_theme_index(_theme_mode))
	_settings_autosave.select(MenuSettings.autosave_index(_autosave_seconds))
	_settings_motion.select(_reduced_motion_index(_reduced_motion))
	_settings_day_night.select(_day_night_index(_day_night))
	_settings_weather_visuals.select(_on_off_index(_weather_visuals))
	_settings_weather_affects_sim.select(_on_off_index(_weather_affects_sim))
	_settings_announcements.select(
		MenuSettings.toast_announcements_index(_toast_announcements)
	)
	_settings_verbosity.select(
		MenuSettings.toast_verbosity_index(_toast_verbosity)
	)
	_select_notification_prefs()
	_settings_privacy.select(MenuSettings.crash_reports_index(_crash_reports))
	_settings_language.select(_language_codes.find(_language))
	_applying_settings = false
	_apply_menu_colors()
	_refresh_capture_row()
	_update_volume_value()
	_update_sound_cue_volume_value()
	_update_sensitivity_value()
	_refresh_settings_transfer_locale()
	_refresh_accessibility()


func _menu_state_matches(flat: Dictionary) -> bool:
	if _volume != int(flat["volume"]) \
			or _muted != bool(flat["muted"]) \
			or _sound_cues != bool(flat["sound_cues"]) \
			or _sound_cue_volume != int(flat["sound_cue_volume"]) \
			or _window_mode != str(flat["window_mode"]) \
			or _vsync != bool(flat["vsync"]) \
			or _fps_cap != int(flat["fps_cap"]) \
			or not is_equal_approx(_ui_scale, float(flat["ui_scale"])) \
			or not is_equal_approx(_sensitivity, float(flat["sensitivity"])) \
			or _invert_y != bool(flat["invert_y"]) \
			or _language != str(flat["language"]) \
			or _color_mode != str(flat["color_mode"]) \
			or _theme_mode != str(flat["ui_theme"]) \
			or _reduced_motion != bool(flat["reduced_motion"]) \
			or _toast_announcements != str(flat["toast_announcements"]) \
			or _toast_verbosity != str(flat["toast_verbosity"]) \
			or _notification_prefs != flat["notification_prefs"] \
			or _autosave_seconds != int(flat["autosave_seconds"]) \
			or _slot_sort != str(flat["slot_sort"]) \
			or _day_night != bool(flat["day_night"]) \
			or _weather_visuals != bool(flat["weather_visuals"]) \
			or _weather_affects_sim != bool(flat["weather_affects_sim"]) \
			or _camera_edge_scroll != bool(flat["camera_edge_scroll"]) \
			or _camera_zoom_to_cursor != bool(flat["camera_zoom_to_cursor"]) \
			or _crash_reports != str(flat["crash_reports"]):
		return false
	if not is_equal_approx(MenuSettings.live_volume, float(flat["volume"])) \
			or MenuSettings.live_muted != bool(flat["muted"]) \
			or MenuSettings.sound_cues != bool(flat["sound_cues"]) \
			or MenuSettings.sound_cue_volume != int(flat["sound_cue_volume"]) \
			or MenuSettings.color_mode != str(flat["color_mode"]) \
			or MenuSettings.ui_theme != str(flat["ui_theme"]) \
			or MenuSettings.reduced_motion != bool(flat["reduced_motion"]) \
			or MenuSettings.toast_announcements != str(flat["toast_announcements"]) \
			or MenuSettings.toast_verbosity != str(flat["toast_verbosity"]) \
			or MenuSettings.notification_prefs != flat["notification_prefs"] \
			or MenuSettings.autosave_seconds != int(flat["autosave_seconds"]) \
			or MenuSettings.day_night != bool(flat["day_night"]) \
			or MenuSettings.weather_visuals != bool(flat["weather_visuals"]) \
			or MenuSettings.weather_affects_sim != bool(flat["weather_affects_sim"]) \
			or MenuSettings.camera_edge_scroll != bool(flat["camera_edge_scroll"]) \
			or MenuSettings.camera_zoom_to_cursor != bool(flat["camera_zoom_to_cursor"]) \
			or MenuSettings.zone_auto_grow != bool(flat["zone_auto_grow"]) \
			or MenuSettings.crash_reports != str(flat["crash_reports"]):
		return false
	return _i18n.locale() == str(flat["language"])


func _save_menu_settings_state(flat: Dictionary) -> Error:
	return MenuSettings.save_to(
		_settings_path,
		int(flat["volume"]),
		bool(flat["muted"]),
		str(flat["window_mode"]),
		bool(flat["vsync"]),
		int(flat["fps_cap"]),
		float(flat["ui_scale"]),
		float(flat["sensitivity"]),
		bool(flat["invert_y"]),
		str(flat["color_mode"]),
		int(flat["autosave_seconds"]),
		bool(flat["reduced_motion"]),
		str(flat["language"]),
		str(flat["slot_sort"]),
		str(flat["crash_reports"]),
		str(flat["toast_announcements"]),
		flat["notification_prefs"],
		bool(flat["day_night"]),
		bool(flat["weather_visuals"]),
		bool(flat["camera_edge_scroll"]),
		bool(flat["camera_zoom_to_cursor"]),
		str(flat["toast_verbosity"]),
		bool(flat["weather_affects_sim"]),
		bool(flat["zone_auto_grow"]),
		bool(flat["sound_cues"]),
		int(flat["sound_cue_volume"]),
		str(flat["ui_theme"])
	)


## After a committed import, the persisted state is the new baseline so
## Cancel later cannot rewind live settings to the pre-open snapshot.
func _sync_open_baseline_after_import() -> void:
	_open_volume = _volume
	_open_muted = _muted
	_open_sound_cues = _sound_cues
	_open_sound_cue_volume = _sound_cue_volume
	_open_window_mode = _window_mode
	_open_vsync = _vsync
	_open_fps_cap = _fps_cap
	_open_ui_scale = _ui_scale
	_open_sensitivity = _sensitivity
	_open_invert_y = _invert_y
	_open_camera_edge_scroll = _camera_edge_scroll
	_open_camera_zoom_to_cursor = _camera_zoom_to_cursor
	_open_color_mode = _color_mode
	_open_theme_mode = _theme_mode
	_open_autosave_seconds = _autosave_seconds
	_open_reduced_motion = _reduced_motion
	_open_day_night = _day_night
	_open_weather_visuals = _weather_visuals
	_open_weather_affects_sim = _weather_affects_sim
	_open_toast_announcements = _toast_announcements
	_open_toast_verbosity = _toast_verbosity
	_open_notification_prefs = _notification_prefs.duplicate()
	_open_crash_reports = _crash_reports
	_open_language = _language


func _on_settings_import_confirm_confirm_pressed() -> void:
	if not _settings_import_confirm_open or _settings_import_pending.is_empty():
		return
	var imported: Dictionary = _settings_import_pending
	var flat: Dictionary = (imported.get("flat", {}) as Dictionary).duplicate(true)
	if flat.is_empty():
		_close_settings_import_confirm(true)
		return
	var before := _menu_settings_state()
	var before_path := _settings_path
	var before_existed := FileAccess.file_exists(before_path)
	var before_bytes := (
		FileAccess.get_file_as_bytes(before_path)
		if before_existed else PackedByteArray()
	)
	_apply_menu_settings_state(flat)
	var save_error := _save_menu_settings_state(flat)
	var applied_ok := _menu_state_matches(flat)
	if save_error != OK or not applied_ok:
		_apply_menu_settings_state(before)
		_restore_settings_file_snapshot(
			before_path, before_existed, before_bytes
		)
		_close_settings_import_confirm(false)
		_settings_status.text = _i18n.t(
			"base.ui.menu.settings.transfer.save_failed"
		)
		if _settings_overlay != null and _settings_overlay.visible:
			var target: Control = _settings_transfer_import
			if target == null or not target.is_visible_in_tree():
				target = _settings_search
			if target != null:
				_ring_target = target
				target.grab_focus()
				_update_focus_ring()
				call_deferred("_update_focus_ring")
		_refresh_accessibility()
		return
	_sync_open_baseline_after_import()
	_close_settings_import_confirm(false)
	_settings_status.text = _i18n.t(
		"base.ui.menu.settings.transfer.imported",
		{
			"count": _i18n.format_int(int(imported.get("count", 0))),
			"file": str(imported.get("file", str(imported.get("path", "")).get_file())),
		}
	)
	_play_ui_cue("ui_confirm")
	if _settings_overlay != null and _settings_overlay.visible:
		var target: Control = _settings_transfer_import
		if target == null or not target.is_visible_in_tree():
			target = _settings_search
		if target != null:
			_ring_target = target
			target.grab_focus()
			_update_focus_ring()
			call_deferred("_update_focus_ring")
	_refresh_accessibility()


## Roll a failed import back to the exact pre-import settings file bytes.
func _restore_settings_file_snapshot(
	path: String, existed: bool, bytes: PackedByteArray
) -> void:
	if existed:
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file != null:
			file.store_buffer(bytes)
			file.close()
	elif FileAccess.file_exists(path):
		var absolute := ProjectSettings.globalize_path(path)
		if DirAccess.dir_exists_absolute(absolute.get_base_dir()):
			DirAccess.remove_absolute(absolute)


func _on_settings_save() -> void:
	InputBindings.cancel_capture()
	InputBindings.cancel_pad_capture()
	set_process(false)
	var error := MenuSettings.save_to(
		_settings_path, _volume, _muted, _window_mode, _vsync, _fps_cap, _ui_scale,
		_sensitivity, _invert_y, _color_mode, _autosave_seconds, _reduced_motion,
		_language, _slot_sort, _crash_reports, _toast_announcements,
		_notification_prefs, _day_night, _weather_visuals,
		_camera_edge_scroll, _camera_zoom_to_cursor, _toast_verbosity,
		_weather_affects_sim, MenuSettings.zone_auto_grow, _sound_cues,
		_sound_cue_volume, _theme_mode
	)
	if error == OK:
		_apply_theme_mode(_theme_mode)
		var binding_error := InputBindings.save_bindings()
		if binding_error != OK:
			error = binding_error
	if error != OK:
		_settings_status.text = _i18n.t("base.ui.menu.settings.save_failed")
		_refresh_accessibility()
		return
	_play_ui_cue("ui_confirm")
	_close_settings()


## Cancel restores the values snapshotted when the overlay opened, including
## the live preview, then leaves the menu exactly where it was.
func _on_settings_cancel() -> void:
	_volume = _open_volume
	_muted = _open_muted
	_sound_cues = MenuSettings.apply_sound_cues(_open_sound_cues)
	_sound_cue_volume = MenuSettings.apply_sound_cue_volume(_open_sound_cue_volume)
	_window_mode = _open_window_mode
	_vsync = _open_vsync
	_fps_cap = _open_fps_cap
	_ui_scale = _open_ui_scale
	_sensitivity = _open_sensitivity
	_invert_y = _open_invert_y
	_camera_edge_scroll = _open_camera_edge_scroll
	_camera_zoom_to_cursor = _open_camera_zoom_to_cursor
	_color_mode = MenuSettings.apply_color_mode(_open_color_mode)
	_theme_mode = _apply_theme_mode(_open_theme_mode)
	_autosave_seconds = MenuSettings.apply_autosave(_open_autosave_seconds)
	_reduced_motion = MenuSettings.apply_reduced_motion(_open_reduced_motion)
	_day_night = MenuSettings.apply_day_night(_open_day_night)
	_weather_visuals = MenuSettings.apply_weather_visuals(_open_weather_visuals)
	_weather_affects_sim = MenuSettings.apply_weather_affects_sim(
		_open_weather_affects_sim
	)
	_toast_announcements = MenuSettings.apply_toast_announcements(
		_open_toast_announcements
	)
	_toast_verbosity = MenuSettings.apply_toast_verbosity(
		_open_toast_verbosity
	)
	_notification_prefs = MenuSettings.apply_notification_prefs(
		_open_notification_prefs
	)
	_crash_reports = MenuSettings.apply_crash_reports(_open_crash_reports)
	InputBindings.cancel_capture()
	InputBindings.cancel_pad_capture()
	set_process(false)
	_movement_scheme = InputBindings.restore(_open_bindings)
	_refresh_conflicts()
	_language = _i18n.set_locale(_open_language)
	MenuSettings.apply(_volume, _muted)
	MenuSettings.apply_window_mode(_window_mode)
	MenuSettings.apply_vsync(_vsync)
	MenuSettings.apply_fps_cap(_fps_cap)
	MenuSettings.apply_ui_scale(_ui_scale)
	MenuSettings.apply_camera_look(_sensitivity, _invert_y)
	MenuSettings.apply_camera_edge_scroll(_camera_edge_scroll)
	MenuSettings.apply_camera_zoom_to_cursor(_camera_zoom_to_cursor)
	_apply_menu_colors()
	# A language preview changed the labels through `_apply_locale`; restore the
	# pre-open locale's strings too, not only the persisted code.
	_apply_locale(_language)
	_play_ui_cue("ui_cancel")
	_close_settings()


## Play a UI cue through the menu's single procedural sound node. Gating
## (setting, mute, volume 0, AudioServer availability) lives in the node.
func _play_ui_cue(cue_id: String) -> void:
	if _sound_cues_node != null:
		_sound_cues_node.play_ui_cue(cue_id)


## Esc / B: cancel the settings overlay, otherwise return focus to the first
## item. The menu is the root of the scene stack, so there is no scene to go
## back to.
func _back() -> void:
	if _settings_import_confirm_open:
		_on_settings_import_confirm_cancel_pressed()
		return
	if _import_picker_open:
		_on_import_picker_cancel_pressed()
		return
	if _profile_overlay != null and _profile_overlay.visible:
		if _profile_confirm_open():
			_cancel_profile_confirm()
		else:
			_close_profile_picker()
		return
	if _slots_overlay != null and _slots_overlay.visible:
		# Esc/B backs out one layer at a time: an active search clears first,
		# the picker closes only on the second press.
		if not _slot_search_query.strip_edges().is_empty():
			_clear_slot_search()
			return
		_close_slot_picker()
		return
	if InputBindings.is_pad_capturing():
		_cancel_pad_capture_ui()
		return
	if _pad_actions_panel != null and _pad_actions_panel.visible:
		_set_pad_actions_open(false)
		_ring_target = _settings_pad_actions
		_settings_pad_actions.grab_focus()
		_update_focus_ring()
		return
	if _actions_panel != null and _actions_panel.visible:
		_set_actions_open(false)
		_ring_target = _settings_actions
		_settings_actions.grab_focus()
		_update_focus_ring()
		return
	if _settings_overlay != null and _settings_overlay.visible:
		if _conflicts_open:
			_set_conflicts_open(false)
			return
		_on_settings_cancel()
		return
	_set_focus(0)


func _unhandled_input(event: InputEvent) -> void:
	# The read-only local content-mismatch overlay owns keyboard/pad while open.
	if _content_mismatch_screen != null and _content_mismatch_screen.visible:
		return
	# Pad-button capture owns the next button press: B/Esc cancel, stick
	# motion is not a button and never binds, other keys are swallowed so a
	# stray shortcut cannot move focus while the prompt is live.
	if (
		_settings_overlay != null
		and _settings_overlay.visible
		and InputBindings.is_pad_capturing()
	):
		if event is InputEventJoypadButton and event.pressed:
			_handle_pad_capture_button((event as InputEventJoypadButton).button_index)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventJoypadMotion:
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey and event.pressed and not event.echo:
			if int(event.keycode) == KEY_ESCAPE or int(event.physical_keycode) == KEY_ESCAPE:
				_cancel_pad_capture_ui()
			get_viewport().set_input_as_handled()
			return
	# Gamepad buttons are reserved like Escape/Tab/F-keys while keyboard
	# capture is active: the keyboard state machine only stores keycodes, so a
	# pad press must be rejected rather than silently ignored.
	if (
		event is InputEventJoypadButton
		and event.pressed
		and _settings_overlay != null
		and _settings_overlay.visible
		and InputBindings.is_capturing()
	):
		_settings_status.text = _i18n.t("base.ui.menu.settings.capture.reserved")
		get_viewport().set_input_as_handled()
		return
	if (
		event is InputEventKey
		and event.pressed
		and not event.echo
		and _settings_overlay != null
		and _settings_overlay.visible
		and InputBindings.is_capturing()
	):
		_handle_capture_key(event)
		get_viewport().set_input_as_handled()
		return
	if (
		event is InputEventKey
		and event.pressed
		and not event.echo
		and _settings_overlay != null
		and _settings_overlay.visible
		and event.ctrl_pressed
		and not event.shift_pressed
		and not event.alt_pressed
		and (event.keycode == KEY_C or event.physical_keycode == KEY_C)
		and not _import_picker_open
		and not _settings_import_confirm_open
	):
		if _keybind_export_pair_owns_focus():
			copy_keybind_profiles_export()
		elif _conflicts_export_pair_owns_focus():
			copy_keybind_conflicts_export()
		elif _language_copy_button != null and (
			_language_copy_button.has_focus()
			or _language_export_button.has_focus()
		):
			copy_language_export()
		else:
			copy_settings_export()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key_event := event as InputEventKey
		if (
			key_event.ctrl_pressed
			and not key_event.shift_pressed
			and (
				key_event.keycode == KEY_C
				or key_event.physical_keycode == KEY_C
			)
			and _slots_overlay != null
			and _slots_overlay.visible
		):
			_copy_save_slots()
			get_viewport().set_input_as_handled()
			return
		if (
			event.keycode == KEY_C
			and not key_event.ctrl_pressed
			and _slots_overlay != null
			and _slots_overlay.visible
			and _rename_slot == 0
			and _confirm_delete_slot == 0
			and not (_slots_search != null and _slots_search.has_focus())
		):
			_duplicate_focused_slot()
			get_viewport().set_input_as_handled()
			return
	if event.is_action_pressed("ui_cancel") and (
		(_profile_overlay != null and _profile_overlay.visible)
		or (_settings_overlay != null and _settings_overlay.visible)
		or (_slots_overlay != null and _slots_overlay.visible)
	):
		# An open rename field owns Esc/B: cancel the edit, never the picker.
		# The field's own gui_input handles this first; this guard keeps a pad
		# B that bypasses the field from closing the picker instead.
		if _rename_slot != 0:
			_cancel_rename(_rename_slot)
			get_viewport().set_input_as_handled()
			return
		_back()
		get_viewport().set_input_as_handled()


func _update_focus_ring() -> void:
	if _focus_ring == null or _ring_target == null or not is_inside_tree():
		return
	if not _ring_target.is_inside_tree() or not _ring_target.is_visible_in_tree():
		_focus_ring.visible = false
		return
	var target_rect := _ring_target.get_global_rect().grow(2.0)
	var root_rect := get_global_rect()
	_focus_ring.position = target_rect.position - root_rect.position
	_focus_ring.size = target_rect.size
	_focus_ring.visible = target_rect.size.x > 0.0 and target_rect.size.y > 0.0


func _fnv1a32(text: String) -> String:
	var hash := 0x811c9dc5
	for byte in text.to_utf8_buffer():
		hash ^= int(byte)
		hash = (hash * 0x01000193) & 0xffffffff
	return "%08x" % hash


# --- smoke -----------------------------------------------------------------

func _run_display_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := _settings_path
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var defaults := MenuSettings.load_from(path)
	checks += 1
	if str(defaults.get("window_mode", "")) != "windowed":
		status = "default"
	checks += 1
	if MenuSettings.save_to(path, 70, false, "fullscreen") != OK:
		status = "save"
	var loaded := MenuSettings.load_from(path)
	checks += 1
	if str(loaded.get("window_mode", "")) != "fullscreen":
		status = "roundtrip"
	checks += 1
	if MenuSettings.save_to(path, 70, false, "bogus") != OK:
		status = "save_bad"
	checks += 1
	if str(MenuSettings.load_from(path).get("window_mode", "")) != "windowed":
		status = "sanitize"

	var before_mode := DisplayServer.window_get_mode()
	var applied := MenuSettings.apply_window_mode("fullscreen")
	checks += 1
	if applied != "fullscreen":
		status = "apply"
	checks += 1
	if DisplayServer.window_get_mode() != before_mode:
		status = "headless_noop"

	_open_settings()
	_settings_window.select(1)
	_on_window_mode_selected(1)
	checks += 1
	if _window_mode != "fullscreen":
		status = "ui_select"
	_settings_window.select(2)
	_on_window_mode_selected(2)
	checks += 1
	if _window_mode != "borderless":
		status = "ui_cycle"
	_on_settings_cancel()
	checks += 1
	if _window_mode != "windowed":
		status = "cancel_restore"

	_open_settings()
	_i18n.set_locale("de")
	_apply_locale("de")
	checks += 1
	if _settings_window_label.text != _i18n.t("base.ui.menu.settings.window"):
		status = "de_label"
	checks += 1
	if _settings_window.get_item_text(1) != _i18n.t("base.ui.menu.settings.window.fullscreen"):
		status = "de_option"
	_i18n.set_locale("en")
	_apply_locale("en")
	checks += 1
	if _settings_window.get_item_text(1) != "Fullscreen":
		status = "en_option"

	if status == "ok":
		print("MENU_DISPLAY status=ok checks=%d fullscreen=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Display settings smoke failed: %s" % status)
		print("MENU_DISPLAY status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


## Isolated proof for VSync and the frame cap: defaults, round-trip, the
## pause-menu audio-only save preserving display values, sanitize on write,
## headless apply no-ops, UI cycles, Cancel restore, and EN/DE labels.
func _run_vsync_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := _settings_path
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(absolute)

	var defaults := MenuSettings.load_from(path)
	checks += 1
	if (
		bool(defaults.get("vsync", false)) != MenuSettings.DEFAULT_VSYNC
		or int(defaults.get("fps_cap", -1)) != MenuSettings.DEFAULT_FPS_CAP
	):
		status = "defaults"

	checks += 1
	if MenuSettings.save_to(path, 60, false, "windowed", false, 144) != OK:
		status = "save"
	var loaded := MenuSettings.load_from(path)
	checks += 1
	if bool(loaded.get("vsync", true)) != false or int(loaded.get("fps_cap", 0)) != 144:
		status = "roundtrip"

	# The pause menu saves volume/mute only; the display values must survive.
	checks += 1
	if MenuSettings.save_to(path, 40, true) != OK:
		status = "save_audio_only"
	var preserved := MenuSettings.load_from(path)
	checks += 1
	if (
		bool(preserved.get("vsync", true)) != false
		or int(preserved.get("fps_cap", 0)) != 144
		or str(preserved.get("window_mode", "")) != "windowed"
	):
		status = "preserve_display"
	checks += 1
	if int(preserved.get("volume", 0)) != 40 or not bool(preserved.get("muted", false)):
		status = "preserve_audio"

	checks += 1
	if (
		MenuSettings.sanitize_vsync("false") != MenuSettings.DEFAULT_VSYNC
		or MenuSettings.sanitize_vsync(0) != MenuSettings.DEFAULT_VSYNC
	):
		status = "sanitize_vsync"
	checks += 1
	if (
		MenuSettings.sanitize_fps_cap(45) != MenuSettings.DEFAULT_FPS_CAP
		or MenuSettings.sanitize_fps_cap("60") != MenuSettings.DEFAULT_FPS_CAP
		or MenuSettings.sanitize_fps_cap(NAN) != MenuSettings.DEFAULT_FPS_CAP
		or MenuSettings.sanitize_fps_cap(60.0) != 60
	):
		status = "sanitize_fps_cap"
	checks += 1
	if MenuSettings.save_to(path, 40, true, null, null, 45) != OK:
		status = "save_bad_cap"
	checks += 1
	if int(MenuSettings.load_from(path).get("fps_cap", -1)) != MenuSettings.DEFAULT_FPS_CAP:
		status = "sanitize_file"

	# Headless: the apply step returns the sanitized value without touching
	# the engine or the window driver.
	var before_fps := Engine.max_fps
	checks += 1
	if (
		MenuSettings.display_available()
		or MenuSettings.apply_vsync(false) != false
		or MenuSettings.apply_fps_cap(144) != 144
	):
		status = "headless_apply"
	checks += 1
	if Engine.max_fps != before_fps:
		status = "headless_noop"

	# UI: load the file, open the overlay, cycle both options, cancel restores.
	_load_settings()
	_open_settings()
	var start_vsync := _vsync
	var start_cap := _fps_cap
	_settings_vsync.select(1)
	_on_vsync_selected(1)
	checks += 1
	if _vsync != false:
		status = "ui_vsync"
	_settings_fps.select(MenuSettings.FPS_CAPS.find(60))
	_on_fps_selected(MenuSettings.FPS_CAPS.find(60))
	checks += 1
	if _fps_cap != 60:
		status = "ui_fps"
	_settings_vsync.select(0)
	_on_vsync_selected(0)
	checks += 1
	if _vsync != true:
		status = "ui_vsync_cycle"
	var last_cap := int(MenuSettings.FPS_CAPS[MenuSettings.FPS_CAPS.size() - 1])
	_settings_fps.select(MenuSettings.FPS_CAPS.find(last_cap))
	_on_fps_selected(MenuSettings.FPS_CAPS.find(last_cap))
	checks += 1
	if _fps_cap != last_cap:
		status = "ui_fps_cycle"
	_on_settings_cancel()
	checks += 1
	if _vsync != start_vsync or _fps_cap != start_cap:
		status = "cancel_restore"

	# EN/DE: labels and option text resolve from the keyed table.
	_i18n.set_locale("de")
	_apply_locale("de")
	checks += 1
	if _settings_vsync_label.text != _i18n.t("base.ui.menu.settings.vsync"):
		status = "de_vsync_label"
	checks += 1
	if _settings_vsync.get_item_text(0) != _i18n.t("base.ui.menu.settings.vsync.on"):
		status = "de_vsync_option"
	checks += 1
	if _settings_fps.get_item_text(0) != _i18n.t("base.ui.menu.settings.fps_cap.0"):
		status = "de_fps_option"
	_i18n.set_locale("en")
	_apply_locale("en")
	checks += 1
	if (
		_settings_vsync.get_item_text(1) != "Off"
		or _settings_fps.get_item_text(MenuSettings.FPS_CAPS.find(60)) != "60 FPS"
	):
		status = "en_options"

	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(absolute)
	if status == "ok":
		print("MENU_VSYNC status=ok checks=%d vsync=1 cap=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("VSync settings smoke failed: %s" % status)
		print("MENU_VSYNC status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_reset_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := _settings_path
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	_volume = 35
	_muted = true
	_window_mode = "fullscreen"
	_vsync = false
	_fps_cap = 30
	_ui_scale = 1.25
	_sensitivity = 2.5
	_invert_y = true
	_open_settings()
	checks += 1
	if str(_settings_reset.text).is_empty():
		status = "button_text"
	_on_settings_reset()
	var defaults := MenuSettings.defaults()
	checks += 1
	if (
		_volume != int(defaults["volume"])
		or _muted != bool(defaults["muted"])
		or _window_mode != str(defaults["window_mode"])
		or _vsync != bool(defaults["vsync"])
		or _fps_cap != int(defaults["fps_cap"])
		or not is_equal_approx(_ui_scale, float(defaults["ui_scale"]))
		or not is_equal_approx(_sensitivity, float(defaults["sensitivity"]))
		or _invert_y != bool(defaults["invert_y"])
	):
		status = "values"
	checks += 1
	if not is_equal_approx(_settings_sensitivity.value, MenuSettings.DEFAULT_SENSITIVITY) 			or _settings_invert.selected != _invert_y_index(MenuSettings.DEFAULT_INVERT_Y):
		status = "controls"
	checks += 1
	if _settings_status.text != _i18n.t("base.ui.menu.settings.reset_done"):
		status = "status"
	checks += 1
	if MenuSettings.look_sensitivity != MenuSettings.DEFAULT_SENSITIVITY:
		status = "applied"

	_on_settings_cancel()
	checks += 1
	if _volume != 35 or _fps_cap != 30 or not is_equal_approx(_sensitivity, 2.5) or not _invert_y:
		status = "cancel"

	_open_settings()
	_on_settings_reset()
	_on_settings_save()
	checks += 1
	var saved := MenuSettings.load_from(path)
	if int(saved["volume"]) != MenuSettings.DEFAULT_VOLUME \
			or bool(saved["muted"]) != MenuSettings.DEFAULT_MUTED \
			or str(saved["window_mode"]) != MenuSettings.DEFAULT_WINDOW_MODE \
			or bool(saved["vsync"]) != MenuSettings.DEFAULT_VSYNC \
			or int(saved["fps_cap"]) != MenuSettings.DEFAULT_FPS_CAP:
		status = "saved"

	if status == "ok":
		print("MENU_RESET status=ok checks=%d reset=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Settings reset smoke failed: %s" % status)
		print("MENU_RESET status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_reduced_motion_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := _settings_path
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	checks += 1
	if bool(MenuSettings.defaults()["reduced_motion"]) != false:
		status = "defaults"
	checks += 1
	if not MenuSettings.sanitize_reduced_motion(true) or MenuSettings.sanitize_reduced_motion(false):
		status = "sanitize"
	checks += 1
	if MenuSettings.sanitize_reduced_motion(null) != false or MenuSettings.sanitize_reduced_motion("yes") != false:
		status = "sanitize_default"
	checks += 1
	if MenuSettings.save_to(path, 50, false, null, null, null, null, null, null, null, null, true) != OK:
		status = "save"
	checks += 1
	if bool(MenuSettings.load_from(path)["reduced_motion"]) != true:
		status = "roundtrip"
	checks += 1
	if MenuSettings.save_to(path, 50, false, null, null, null, null, null, null, null, null, null) != OK:
		status = "preserve"
	checks += 1
	if bool(MenuSettings.load_from(path)["reduced_motion"]) != true:
		status = "preserved_value"

	MenuSettings.apply_reduced_motion(false)
	var camera := MayorCamera.new()
	camera.set_reduced_motion(true)
	checks += 1
	if not camera.reduced_motion:
		status = "camera"
	camera.set_reduced_motion(false)
	checks += 1
	if camera.reduced_motion:
		status = "camera_off"
	camera.free()

	_reduced_motion = false
	MenuSettings.apply_reduced_motion(false)
	_open_settings()
	checks += 1
	if _settings_motion.selected != 1 or _settings_motion.item_count != 2:
		status = "open_ui"
	_applying_settings = false
	_on_reduced_motion_selected(0)
	checks += 1
	if not MenuSettings.reduced_motion or not _reduced_motion:
		status = "ui_select"
	_on_settings_cancel()
	checks += 1
	if MenuSettings.reduced_motion or _reduced_motion:
		status = "cancel_restore"
	_open_settings()
	_on_settings_reset()
	checks += 1
	if MenuSettings.reduced_motion or _settings_motion.selected != 1:
		status = "reset"
	checks += 1
	if not accessibility_snapshot()["settings"].has("reduced_motion"):
		status = "a11y"
	_on_settings_cancel()

	_i18n.set_locale("de")
	_apply_locale("de")
	checks += 1
	if not str(_settings_motion_label.text).contains("Bewegung"):
		status = "de"
	_i18n.set_locale("en")
	_apply_locale("en")
	checks += 1
	if not str(_settings_motion.get_item_text(1)).contains("Off"):
		status = "en"

	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	MenuSettings.apply_reduced_motion(false)
	if status == "ok":
		print("MENU_REDUCED_MOTION status=ok checks=%d motion=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Reduced motion smoke failed: %s" % status)
		print("MENU_REDUCED_MOTION status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_autosave_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := _settings_path
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	checks += 1
	if int(MenuSettings.defaults()["autosave_seconds"]) != 30:
		status = "defaults"
	checks += 1
	if MenuSettings.sanitize_autosave(300) != 300 or MenuSettings.sanitize_autosave(0) != 0:
		status = "sanitize_valid"
	checks += 1
	if MenuSettings.sanitize_autosave(7) != 30 or MenuSettings.sanitize_autosave(null) != 30:
		status = "sanitize_invalid"
	checks += 1
	if MenuSettings.save_to(path, 50, false, null, null, null, null, null, null, null, 300) != OK:
		status = "save"
	checks += 1
	if int(MenuSettings.load_from(path)["autosave_seconds"]) != 300:
		status = "roundtrip"
	checks += 1
	if MenuSettings.save_to(path, 50, false, null, null, null, null, null, null, null, null) != OK:
		status = "preserve"
	checks += 1
	if int(MenuSettings.load_from(path)["autosave_seconds"]) != 300:
		status = "preserved_value"
	checks += 1
	MenuSettings.apply_autosave(0)
	if MenuSettings.autosave_interval() != 0.0:
		status = "off_interval"
	checks += 1
	MenuSettings.apply_autosave(900)
	if not is_equal_approx(MenuSettings.autosave_interval(), 900.0):
		status = "interval"

	_autosave_seconds = 30
	MenuSettings.apply_autosave(30)
	_open_settings()
	checks += 1
	if _settings_autosave.selected != MenuSettings.autosave_index(30) or _settings_autosave.item_count != 4:
		status = "open_ui"
	_applying_settings = false
	_on_autosave_selected(2)
	checks += 1
	if MenuSettings.autosave_seconds != 300 or _autosave_seconds != 300:
		status = "ui_select"
	_on_settings_cancel()
	checks += 1
	if MenuSettings.autosave_seconds != 30 or _autosave_seconds != 30:
		status = "cancel_restore"
	_open_settings()
	_on_settings_reset()
	checks += 1
	if MenuSettings.autosave_seconds != 30 or _settings_autosave.selected != MenuSettings.autosave_index(30):
		status = "reset"
	checks += 1
	if not accessibility_snapshot()["settings"].has("autosave"):
		status = "a11y"
	_on_settings_cancel()

	_i18n.set_locale("de")
	_apply_locale("de")
	checks += 1
	if not str(_settings_autosave_label.text).contains("Automatisch"):
		status = "de"
	_i18n.set_locale("en")
	_apply_locale("en")
	checks += 1
	if not str(_settings_autosave.get_item_text(2)).contains("5"):
		status = "en"

	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	MenuSettings.apply_autosave(30)
	if status == "ok":
		print("MENU_AUTOSAVE status=ok checks=%d choice=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Autosave smoke failed: %s" % status)
		print("MENU_AUTOSAVE status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_color_mode_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := _settings_path
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	checks += 1
	if str(MenuSettings.defaults()["color_mode"]) != "off":
		status = "defaults"
	checks += 1
	if ColorMode.sanitize("bogus") != "off" or ColorMode.sanitize(null) != "off":
		status = "sanitize"
	checks += 1
	if ColorMode.sanitize(" HIGH_CONTRAST ") != "high_contrast":
		status = "sanitize_trim"
	checks += 1
	if MenuSettings.save_to(path, 50, false, null, null, null, null, null, null, "high_contrast") != OK:
		status = "save"
	checks += 1
	var loaded := MenuSettings.load_from(path)
	if str(loaded["color_mode"]) != "high_contrast":
		status = "roundtrip"
	checks += 1
	if MenuSettings.save_to(path, 50, false, null, null, null, null, null, null, null) != OK:
		status = "preserve"
	checks += 1
	if str(MenuSettings.load_from(path)["color_mode"]) != "high_contrast":
		status = "preserved_value"

	var distinct := true
	for mode in ColorMode.MODES:
		if not ColorMode.distinct_roles(mode):
			distinct = false
	checks += 1
	if not distinct:
		status = "semantic_distinct"
	checks += 1
	if ColorMode.min_semantic_luminance_delta("high_contrast") <= ColorMode.min_semantic_luminance_delta("off"):
		status = "contrast_delta"

	var materials_distinct := true
	for mode in ColorMode.MODES:
		for first in ColorMode.MATERIAL_IDS:
			for second in ColorMode.MATERIAL_IDS:
				if first >= second:
					continue
				if ColorMode.editor_material_color(mode, first) == ColorMode.editor_material_color(mode, second):
					materials_distinct = false
	checks += 1
	if not materials_distinct:
		status = "material_distinct"
	checks += 1
	if ColorMode.editor_material_color("high_contrast", 1) == ColorMode.editor_material_color("off", 1):
		status = "material_contrast"
	checks += 1
	if ColorMode.editor_material_color("tritanopia", 4) == ColorMode.editor_material_color("off", 4):
		status = "material_tritanopia"

	_color_mode = "off"
	MenuSettings.apply_color_mode("off")
	_open_settings()
	checks += 1
	if _settings_color_mode.selected != 0:
		status = "open_ui"
	_applying_settings = false
	_on_color_mode_selected(1)
	checks += 1
	if MenuSettings.color_mode != "high_contrast" or _color_mode != "high_contrast":
		status = "ui_select"
	_on_settings_cancel()
	checks += 1
	if MenuSettings.color_mode != "off" or _color_mode != "off":
		status = "cancel_restore"
	_open_settings()
	_on_settings_reset()
	checks += 1
	if MenuSettings.color_mode != "off" or _settings_color_mode.selected != 0:
		status = "reset"
	checks += 1
	if not accessibility_snapshot()["settings"].has("color_mode"):
		status = "a11y"
	_on_settings_cancel()

	_i18n.set_locale("de")
	_apply_locale("de")
	checks += 1
	if not str(_settings_color_mode_label.text).contains("Farbmodus"):
		status = "de"
	_i18n.set_locale("en")
	_apply_locale("en")
	checks += 1
	if not str(_settings_color_mode.get_item_text(1)).contains("contrast"):
		status = "en"

	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	MenuSettings.apply_color_mode("off")
	if status == "ok":
		print("MENU_COLOR_MODE status=ok checks=%d mode=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Color mode smoke failed: %s" % status)
		print("MENU_COLOR_MODE status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_language_pack_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := _settings_path
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	var base := OS.get_user_data_dir().path_join("langpack_smoke")
	DirAccess.make_dir_recursive_absolute(base)
	var good := {
		"code": "fr",
		"name": "Français",
		"version": 1,
		"keys": {"base.ui.menu.title": "Villeforge", "base.ui.menu.settings.language": "Langue"},
	}
	var file := FileAccess.open(base.path_join("fr.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(good))
		file.close()
	var bad := FileAccess.open(base.path_join("bad.json"), FileAccess.WRITE)
	if bad != null:
		bad.store_string("{ this is not json")
		bad.close()

	WorldI18n.set_language_pack_dir(base)
	checks += 1
	if WorldI18n.pack_count() != 1 or not _i18n.available_locales().has("fr"):
		status = "discover"
	checks += 1
	if WorldI18n.skipped_packs().size() != 1:
		status = "skipped"
	checks += 1
	if _i18n.set_locale("fr") != "fr" or _i18n.t("base.ui.menu.title") != "Villeforge":
		status = "apply"
	checks += 1
	var english_save := WorldI18n.new("en").t("base.ui.menu.settings.save")
	if _i18n.t("base.ui.menu.settings.save") != english_save:
		status = "fallback"
	checks += 1
	if _i18n.set_locale("zz") != "en":
		status = "unknown"

	checks += 1
	if MenuSettings.save_to(path, 50, false, null, null, null, null, null, null, null, null, null, "fr") != OK:
		status = "save"
	checks += 1
	if str(MenuSettings.load_from(path).get("language", "")) != "fr":
		status = "roundtrip"

	_language = "fr"
	_i18n.set_locale("fr")
	_open_settings()
	checks += 1
	if _settings_language.get_item_count() != 3 or _settings_language.selected != 2:
		status = "ui_row"
	_applying_settings = false
	_on_language_selected(0)
	checks += 1
	if _i18n.locale() != "en":
		status = "ui_apply"
	_on_settings_cancel()
	checks += 1
	if _i18n.locale() != "fr":
		status = "cancel_restore"

	_i18n.set_locale("de")
	_apply_locale("de")
	checks += 1
	if not str(_settings_language_label.text).contains("Sprache"):
		status = "de"
	_i18n.set_locale("en")
	_apply_locale("en")

	# Regional pack codes (pt_BR) resolve for both exact and lowercase requests.
	var regional := {
		"code": "pt_BR",
		"name": "Português (Brasil)",
		"version": 1,
		"keys": {"base.ui.menu.title": "Cidade Forja"},
	}
	var regional_file := FileAccess.open(
		base.path_join("pt_BR.json"), FileAccess.WRITE
	)
	if regional_file != null:
		regional_file.store_string(JSON.stringify(regional))
		regional_file.close()
	WorldI18n.set_language_pack_dir(base, true)
	checks += 1
	if not _i18n.available_locales().has("pt_BR") \
			or WorldI18n.pack_count() != 2:
		status = "regional_discover"
	checks += 1
	if _i18n.set_locale("pt_BR") != "pt_br" \
			or _i18n.t("base.ui.menu.title") != "Cidade Forja":
		status = "regional_upper"
	checks += 1
	if _i18n.set_locale("pt_br") != "pt_br" \
			or _i18n.t("base.ui.menu.title") != "Cidade Forja":
		status = "regional_lower"

	WorldI18n.set_language_pack_dir("")
	_i18n.set_locale("en")
	_apply_locale("en")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(base.path_join("fr.json")))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(base.path_join("bad.json")))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(base.path_join("pt_BR.json")))
	if status == "ok":
		print("LANGUAGE_PACK status=ok checks=%d packs=1 fallback=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Language pack smoke failed: %s" % status)
		print("LANGUAGE_PACK status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_keybinds_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := InputBindings.PATH
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	checks += 1
	if InputBindings.load_bindings(path) != "wasd" or InputBindings.key_for("forward") != KEY_W:
		status = "defaults"
	checks += 1
	if InputBindings.set_scheme("arrows") != "arrows" or InputBindings.key_for("forward") != KEY_UP:
		status = "set"
	checks += 1
	if InputBindings.save_bindings(path) != OK:
		status = "save"
	checks += 1
	if InputBindings.load_bindings(path) != "arrows":
		status = "roundtrip"
	checks += 1
	if InputBindings.sanitize_scheme("bogus") != "wasd" or InputBindings.sanitize_scheme(null) != "wasd":
		status = "sanitize"
	checks += 1
	if InputBindings.reset_defaults() != "wasd" or InputBindings.key_for("left") != KEY_A:
		status = "reset"

	_movement_scheme = "wasd"
	_open_settings()
	checks += 1
	if _settings_movement.selected != 0 or not str(_settings_movement_label.text).contains("Movement"):
		status = "open_ui"
	_applying_settings = false
	_on_movement_selected(1)
	checks += 1
	if InputBindings.scheme() != "arrows" or InputBindings.key_for("back") != KEY_DOWN:
		status = "ui_select"
	_on_settings_cancel()
	checks += 1
	if InputBindings.scheme() != "wasd":
		status = "cancel_restore"

	_i18n.set_locale("de")
	_apply_locale("de")
	checks += 1
	if not str(_settings_movement_label.text).contains("Bewegung"):
		status = "de"
	_i18n.set_locale("en")
	_apply_locale("en")
	checks += 1
	if not str(_settings_movement.get_item_text(1)).contains("Arrow"):
		status = "en"

	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if status == "ok":
		print("MENU_KEYBINDS status=ok checks=%d scheme=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Keybinds smoke failed: %s" % status)
		print("MENU_KEYBINDS status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_key_capture_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := InputBindings.PATH
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	checks += 1
	InputBindings.load_bindings(path)
	InputBindings.begin_capture("forward")
	if InputBindings.capture_action() != "forward" or not InputBindings.is_capturing():
		status = "begin"
	checks += 1
	InputBindings.begin_capture("back")
	if InputBindings.capture_key("back", KEY_W) != InputBindings.CAPTURE_CONFLICT:
		status = "conflict"
	checks += 1
	if InputBindings.capture_key("back", KEY_ESCAPE) != InputBindings.CAPTURE_RESERVED:
		status = "reserved"
	checks += 1
	var keys := {"forward": KEY_I, "back": KEY_K, "left": KEY_J, "right": KEY_L}
	for action in InputBindings.ACTIONS:
		InputBindings.begin_capture(action)
		if InputBindings.capture_key(action, int(keys[action])) != InputBindings.CAPTURE_OK:
			status = "capture_" + action
	checks += 1
	if InputBindings.scheme() != "custom" or InputBindings.key_for("forward") != KEY_I:
		status = "custom"
	checks += 1
	if InputBindings.save_bindings(path) != OK:
		status = "save"
	checks += 1
	if InputBindings.load_bindings(path) != "custom" or InputBindings.key_for("right") != KEY_L:
		status = "roundtrip"
	checks += 1
	var saved := InputBindings.snapshot()
	InputBindings.reset_defaults()
	if InputBindings.scheme() != "wasd":
		status = "reset"
	if InputBindings.restore(saved) != "custom" or InputBindings.key_for("back") != KEY_K:
		status = "restore"
	checks += 1
	InputBindings.begin_capture("forward")
	InputBindings.capture_key("forward", KEY_U)
	InputBindings.cancel_capture()
	if InputBindings.key_for("forward") != KEY_I or InputBindings.scheme() != "custom":
		status = "cancel_capture"

	_movement_scheme = "custom"
	_open_settings()
	checks += 1
	if _settings_movement.selected != InputBindings.SCHEMES.find("custom"):
		status = "open_custom"
	_on_rebind_pressed()
	checks += 1
	if not InputBindings.is_capturing() or InputBindings.capture_action() != "forward":
		status = "ui_begin"
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_U
	_handle_capture_key(event)
	checks += 1
	if InputBindings.capture_action() != "back" or InputBindings.key_for("forward") != KEY_U:
		status = "ui_advance"
	_on_settings_cancel()
	checks += 1
	if InputBindings.scheme() != "custom" or InputBindings.key_for("forward") != KEY_I:
		status = "ui_cancel"
	checks += 1
	if InputBindings.set_scheme("custom") != "custom":
		status = "sanitize_custom"

	_open_settings()
	_i18n.set_locale("de")
	_apply_locale("de")
	checks += 1
	if not str(_settings_rebind.text).contains("belegen"):
		status = "de"
	_on_rebind_pressed()
	checks += 1
	if not str(_settings_capture.text).contains("Taste") or not _settings_capture.visible:
		status = "de_capture"
	_i18n.set_locale("en")
	_apply_locale("en")
	checks += 1
	if not str(_settings_capture.text).contains("Press a key"):
		status = "en_capture"
	InputBindings.cancel_capture()

	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if status == "ok":
		print("MENU_KEYCAPTURE status=ok checks=%d captured=1 conflict=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Key capture smoke failed: %s" % status)
		print("MENU_KEYCAPTURE status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


## Headless proof for the Settings **Rebind actions** row. The standalone
## action_rebind_smoke.gd owns the API contract; this checks the visible row,
## per-row capture, conflict/reserved status, Escape cancel, and Reset.
func _run_action_rebind_ui_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := "user://action_rebind_ui_smoke.cfg"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	InputBindings.load_bindings(path)

	_open_settings()
	checks += 1
	if _settings_actions == null or not str(_settings_actions.text).contains("Rebind actions"):
		status = "row"
	_on_actions_pressed()
	checks += 1
	if not _actions_panel.visible or _action_buttons.size() != InputBindings.ACTION_SET.size():
		status = "open"
	checks += 1
	if not (_action_buttons[InputBindings.ACTION_SET[0]] as Button).has_focus():
		status = "focus"

	_on_action_rebind_pressed("build")
	checks += 1
	if not InputBindings.is_capturing() or InputBindings.capture_action() != "build":
		status = "capture_begin"
	checks += 1
	if not str(_settings_capture.text).contains("Build"):
		status = "capture_prompt"
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_B
	_handle_capture_key(event)
	checks += 1
	if InputBindings.key_for_action("build") != KEY_B or InputBindings.is_capturing():
		status = "capture_key"
	checks += 1
	if not str(_settings_status.text).contains("Build key updated"):
		status = "capture_done"

	# Time controls are ordinary rows in the same capture flow.
	_on_action_rebind_pressed("time_pause")
	checks += 1
	if not InputBindings.is_capturing() or InputBindings.capture_action() != "time_pause":
		status = "time_capture_begin"
	checks += 1
	if not str(_settings_capture.text).contains("Pause / resume"):
		status = "time_capture_prompt"
	event = InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_5
	_handle_capture_key(event)
	checks += 1
	if InputBindings.key_for_action("time_pause") != KEY_5 or InputBindings.is_capturing():
		status = "time_capture_key"
	checks += 1
	if not str(_settings_status.text).contains("Pause / resume key updated"):
		status = "time_capture_done"
	_on_action_rebind_pressed("time_2x")
	event = InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_R
	_handle_capture_key(event)
	checks += 1
	if not str(_settings_status.text).contains("Rotate") \
			or InputBindings.key_for_action("time_2x") != KEY_2:
		status = "time_conflict"
	InputBindings.cancel_capture()

	_on_action_rebind_pressed("rotate")
	event = InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_B
	_handle_capture_key(event)
	checks += 1
	if not str(_settings_status.text).contains("another action"):
		status = "conflict"

	_on_action_rebind_pressed("delete")
	event = InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_F5
	_handle_capture_key(event)
	checks += 1
	if not str(_settings_status.text).contains("reserved"):
		status = "reserved"

	var snap_before := InputBindings.key_for_action("snap")
	_on_action_rebind_pressed("snap")
	event = InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_ESCAPE
	_handle_capture_key(event)
	checks += 1
	if InputBindings.key_for_action("snap") != snap_before \
			or InputBindings.is_capturing():
		status = "cancel"

	_on_actions_reset()
	checks += 1
	for action in InputBindings.ACTION_SET:
		if InputBindings.key_for_action(action) != InputBindings.default_action_key(action):
			status = "reset"
	checks += 1
	if not str(_settings_status.text).contains("reset"):
		status = "reset_status"

	_on_settings_cancel()
	InputBindings.load_bindings()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if status == "ok":
		print("MENU_ACTION_REBIND status=ok checks=%d rows=10 capture=1 conflict=1 reserved=1 cancel=1 reset=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Action rebind UI smoke failed: %s" % status)
		print("MENU_ACTION_REBIND status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


## Headless proof for global keybind conflict detection (docs/102, docs/100
## F-4q). The standalone `keybind_conflicts.gd` owns the catalog; this run
## asserts the catalog is complete, a saved duplicate is detected, the UI
## refuses it by name, the row lists it, one reset clears it, contexts and
## allowed pairs do not false-positive, pad duplicates are detected, and the
## boot line stays deterministic.
func _run_keybind_import_picker_smoke() -> void:
	var failures := PackedStringArray()
	var checks := 0
	var profile := Profile.active_profile()
	checks += _smoke_check(
		profile == SMOKE_KEYBIND_IMPORT_PICKER_PROFILE, "profile", failures
	)
	var dir := KeybindProfiles.profiles_dir()
	_remove_keybind_import_picker_fixture(dir)
	InputBindings.reset_defaults()
	_open_settings()
	checks += _smoke_check(_settings_overlay.visible, "settings_open", failures)
	var baseline := KeybindProfiles._canonical(InputBindings.snapshot())

	# 1. Empty state: honest localized status, Cancel focused, bindings untouched.
	_on_import_profile_pressed()
	var empty := import_picker_snapshot()
	checks += _smoke_check(
		_import_picker_open and bool(empty["open"]) and bool(empty["visible"]),
		"empty_open",
		failures
	)
	checks += _smoke_check(
		(empty["entries"] as Array).is_empty()
		and (empty["buttons"] as Array).is_empty(),
		"empty_rows",
		failures
	)
	checks += _smoke_check(
		str(empty["status"]) == _i18n.t("base.ui.menu.settings.profiles.empty"),
		"empty_status",
		failures
	)
	checks += _smoke_check(
		bool(empty["focus_cancel"]) and _ring_target == _import_picker_cancel,
		"empty_focus",
		failures
	)
	checks += _smoke_check(
		KeybindProfiles._canonical(InputBindings.snapshot()) == baseline,
		"empty_unchanged",
		failures
	)
	_send_import_picker_cancel()
	checks += _smoke_check(
		not _import_picker_open and not _import_picker_overlay.visible
		and _settings_overlay.visible,
		"empty_esc_close",
		failures
	)
	checks += _smoke_check(
		_settings_import.has_focus() and _ring_target == _settings_import,
		"empty_focus_restore",
		failures
	)
	checks += _smoke_check(
		KeybindProfiles._canonical(InputBindings.snapshot()) == baseline,
		"empty_cancel_unchanged",
		failures
	)

	# 2. Multiple exports + one invalid file; listing order is deterministic
	# (valid profiles by display name, invalid marked last with its reason).
	var specs := [
		{"name": "Zulu layout", "key": KEY_V},
		{"name": "Alpha layout", "key": KEY_B},
		{"name": "Mid layout", "key": KEY_C},
	]
	for spec in specs:
		InputBindings.reset_defaults()
		InputBindings.begin_capture("build")
		InputBindings.capture_key("build", int(spec["key"]))
		var exported := KeybindProfiles.export_profile(str(spec["name"]), null, dir)
		checks += _smoke_check(
			str(exported.get("status", "")) == "ok"
			and FileAccess.file_exists(str(exported.get("path", ""))),
			"export_" + str(spec["name"]),
			failures
		)
	checks += _smoke_check(
		_write_import_picker_file(
			dir.path_join("broken.json"),
			"{\"format\": \"townsmith.keybind-profile\","
		),
		"invalid_fixture",
		failures
	)
	InputBindings.reset_defaults()
	var before_list := KeybindProfiles._canonical(InputBindings.snapshot())
	_on_import_profile_pressed()
	var listed := import_picker_snapshot()
	var listed_rows: Array = listed["buttons"]
	checks += _smoke_check(
		_import_picker_open and listed_rows.size() == 4
		and int(listed["total"]) == 4 and not bool(listed["truncated"]),
		"list_count",
		failures
	)
	var files: Array = []
	var valid_flags: Array = []
	for raw in listed_rows:
		var row: Dictionary = raw
		files.append(str(row["file"]))
		valid_flags.append(bool(row["valid"]))
	checks += _smoke_check(
		files == [
			"alpha-layout.json", "mid-layout.json", "zulu-layout.json", "broken.json"
		],
		"list_order",
		failures
	)
	checks += _smoke_check(
		valid_flags == [true, true, true, false], "list_invalid_marked", failures
	)
	checks += _smoke_check(
		str((listed_rows[0] as Dictionary)["text"]).contains("Alpha layout")
		and str((listed_rows[2] as Dictionary)["text"]).contains("Zulu layout")
		and str((listed_rows[3] as Dictionary)["text"]).contains("broken.json"),
		"list_text",
		failures
	)
	checks += _smoke_check(
		bool(listed["focus_cancel"]) and _ring_target == _import_picker_cancel,
		"list_safe_default",
		failures
	)
	checks += _smoke_check(
		str(listed["title"]) == _i18n.t("base.ui.menu.settings.profiles.picker.title")
		and str(listed["body"]) == _i18n.t("base.ui.menu.settings.profiles.picker.body"),
		"list_copy",
		failures
	)
	var a11y := accessibility_snapshot()
	var picker_a11y: Dictionary = a11y.get("import_picker", {})
	var a11y_ok := (
		_a11y_no_leak(a11y) and _a11y_descriptions_bounded(a11y)
		and not str((picker_a11y.get("title", {}) as Dictionary).get("name", "")).is_empty()
		and not str((picker_a11y.get("cancel", {}) as Dictionary).get("name", "")).is_empty()
		and str((picker_a11y.get("status", {}) as Dictionary).get("live", "")) == "assertive"
	)
	var picker_rows_a11y: Array = picker_a11y.get("rows", [])
	a11y_ok = a11y_ok and picker_rows_a11y.size() == 4
	for raw in picker_rows_a11y:
		var entry: Dictionary = raw
		a11y_ok = a11y_ok and not str(entry.get("name", "")).is_empty() \
			and not str(entry.get("description", "")).is_empty()
	checks += _smoke_check(a11y_ok, "a11y", failures)

	# 3. Focus ring wraps rows and Cancel for keyboard/pad navigation.
	var cancel_path := _import_picker_cancel.get_path()
	var row0: Button = _import_picker_buttons[0]
	var row1: Button = _import_picker_buttons[1]
	var row3: Button = _import_picker_buttons[3]
	checks += _smoke_check(
		_import_picker_cancel.focus_neighbor_top == row3.get_path()
		and _import_picker_cancel.focus_neighbor_bottom == row0.get_path()
		and _import_picker_cancel.focus_next == row0.get_path()
		and _import_picker_cancel.focus_previous == row3.get_path()
		and row0.focus_neighbor_top == cancel_path
		and row0.focus_neighbor_bottom == row1.get_path()
		and row3.focus_neighbor_bottom == cancel_path
		and row0.focus_next == row1.get_path()
		and row0.focus_previous == cancel_path
		and row0.focus_neighbor_left == row0.get_path()
		and row0.focus_neighbor_right == row0.get_path(),
		"pad_ring",
		failures
	)
	row1.grab_focus()
	checks += _smoke_check(
		_import_picker_focused_row() == 1 and _ring_target == row1,
		"pad_focus",
		failures
	)

	# 4. Locale switch while open updates title/body/rows/cancel and bounds.
	var original_locale: String = str(_i18n.locale())
	var original_language: String = str(_language)
	var english_title := _import_picker_title.text
	var english_body := _import_picker_body.text
	var english_row := row0.text
	var english_cancel := _import_picker_cancel.text
	_language = _apply_locale("de")
	var german := import_picker_snapshot()
	var german_rows: Array = german["buttons"]
	var german_a11y := accessibility_snapshot()
	checks += _smoke_check(
		str(german["title"]) == _i18n.t("base.ui.menu.settings.profiles.picker.title")
		and str(german["title"]) != english_title
		and str(german["body"]) != english_body
		and german_rows.size() == 4
		and str((german_rows[0] as Dictionary)["text"]).contains("Profil")
		and str((german_rows[0] as Dictionary)["text"]) != english_row
		and str((german_rows[3] as Dictionary)["text"]).contains("ung")
		and str(german["cancel_a11y_description"]) != ""
		and _a11y_no_leak(german_a11y)
		and _a11y_descriptions_bounded(german_a11y),
		"i18n_de_live",
		failures
	)
	_language = _apply_locale(original_locale)
	checks += _smoke_check(
		_import_picker_title.text == english_title
		and _import_picker_buttons.size() == 4
		and _import_picker_buttons[0].text == english_row
		and _import_picker_cancel.text == english_cancel,
		"i18n_en_restore",
		failures
	)
	_language = original_language

	# 5. Selecting a valid row applies it, refreshes conflicts/status, and
	# restores focus to Import.
	_import_picker_buttons[1].grab_focus()
	_import_picker_buttons[1].pressed.emit()
	checks += _smoke_check(
		not _import_picker_open and not _import_picker_overlay.visible
		and _settings_overlay.visible,
		"select_close",
		failures
	)
	checks += _smoke_check(
		InputBindings.key_for_action("build") == KEY_C, "select_applied", failures
	)
	var apply_conflicts := KeybindConflicts.conflict_count()
	var expected_status := ""
	if apply_conflicts > 0:
		expected_status = _i18n.t(
			"base.ui.menu.settings.profiles.imported_conflicts",
			{"name": "Mid layout", "count": str(apply_conflicts)}
		)
	else:
		expected_status = _i18n.t(
			"base.ui.menu.settings.profiles.imported",
			{"name": "Mid layout"}
		)
	checks += _smoke_check(
		_settings_status.text == expected_status, "select_status", failures
	)
	checks += _smoke_check(
		_settings_conflicts.visible == (apply_conflicts > 0)
		and not str(_settings_conflicts.text).is_empty(),
		"select_conflicts",
		failures
	)
	checks += _smoke_check(
		_settings_import.has_focus() and _ring_target == _settings_import,
		"select_focus",
		failures
	)
	checks += _smoke_check(
		KeybindProfiles._canonical(_open_bindings)
			== KeybindProfiles._canonical(InputBindings.snapshot()),
		"select_open_snapshot",
		failures
	)
	checks += _smoke_check(
		KeybindProfiles._canonical(InputBindings.snapshot()) != before_list,
		"select_changed_bindings",
		failures
	)

	# 6. Invalid row refuses with its localized code reason, keeps the picker
	# open, and leaves bindings unchanged; Cancel restores focus.
	var after_select := KeybindProfiles._canonical(InputBindings.snapshot())
	_on_import_profile_pressed()
	checks += _smoke_check(
		_import_picker_open and _import_picker_buttons.size() == 4,
		"invalid_reopen",
		failures
	)
	_import_picker_buttons[3].grab_focus()
	_import_picker_buttons[3].pressed.emit()
	var refused := import_picker_snapshot()
	checks += _smoke_check(
		_import_picker_open and bool(refused["open"])
		and _settings_overlay.visible,
		"invalid_stays_open",
		failures
	)
	checks += _smoke_check(
		str(refused["status"])
			== _i18n.t(KeybindProfiles.message_key(KeybindProfiles.CODE_SCHEMA)),
		"invalid_reason",
		failures
	)
	checks += _smoke_check(
		KeybindProfiles._canonical(InputBindings.snapshot()) == after_select,
		"invalid_unchanged",
		failures
	)
	checks += _smoke_check(
		_import_picker_focused_row() == 3, "invalid_focus", failures
	)
	_import_picker_cancel.pressed.emit()
	checks += _smoke_check(
		not _import_picker_open and _settings_overlay.visible
		and KeybindProfiles._canonical(InputBindings.snapshot()) == after_select
		and _settings_import.has_focus() and _ring_target == _settings_import,
		"invalid_cancel",
		failures
	)

	# 7. Cancel/Esc/B leaves bindings unchanged even after focusing another row.
	_on_import_profile_pressed()
	_import_picker_buttons[2].grab_focus()
	_send_import_picker_cancel()
	checks += _smoke_check(
		not _import_picker_open and not _import_picker_overlay.visible
		and KeybindProfiles._canonical(InputBindings.snapshot()) == after_select
		and _settings_import.has_focus() and _ring_target == _settings_import,
		"cancel_unchanged",
		failures
	)

	# 8. Bounded list reports truncation with an explicit localized status.
	var extra_ok := true
	for index in 29:
		extra_ok = extra_ok and _write_import_picker_file(
			dir.path_join("extra-%02d.json" % index), "{}"
		)
	checks += _smoke_check(extra_ok, "truncated_fixtures", failures)
	_on_import_profile_pressed()
	var truncated := import_picker_snapshot()
	var truncated_rows: Array = truncated["buttons"]
	checks += _smoke_check(
		truncated_rows.size() == KeybindProfiles.PICKER_LIMIT
		and int(truncated["total"]) == KeybindProfiles.PICKER_LIMIT + 1
		and bool(truncated["truncated"])
		and int(truncated["limit"]) == KeybindProfiles.PICKER_LIMIT,
		"truncated_list",
		failures
	)
	checks += _smoke_check(
		str(truncated["status"]) == _i18n.t(
			"base.ui.menu.settings.profiles.picker.truncated",
			{
				"shown": str(KeybindProfiles.PICKER_LIMIT),
				"total": str(KeybindProfiles.PICKER_LIMIT + 1),
			}
		),
		"truncated_status",
		failures
	)
	checks += _smoke_check(
		KeybindProfiles._canonical(InputBindings.snapshot()) == after_select,
		"truncated_unchanged",
		failures
	)
	_import_picker_cancel.pressed.emit()
	checks += _smoke_check(
		not _import_picker_open and _settings_import.has_focus(),
		"truncated_cancel",
		failures
	)

	# 9. Reduced motion safety (no transition owns the picker) and cleanup.
	var reduced_was := _reduced_motion
	_reduced_motion = true
	_on_import_profile_pressed()
	checks += _smoke_check(
		_import_picker_overlay.visible and not UiMotion.is_active(_import_picker_overlay)
		and _import_picker_cancel.has_focus(),
		"reduced_motion",
		failures
	)
	_import_picker_cancel.pressed.emit()
	_reduced_motion = reduced_was
	_on_settings_cancel()
	InputBindings.reset_defaults()
	_remove_keybind_import_picker_fixture(dir)
	checks += _smoke_check(
		not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir)),
		"cleanup",
		failures
	)
	checks += _smoke_check(
		not FileAccess.file_exists(_settings_path), "cleanup_settings", failures
	)

	if failures.is_empty():
		print((
			"KEYBIND_IMPORT_PICKER status=ok checks=%d list=1 select=1 cancel=1 "
			+ "invalid=1 focus=1 pad=1 i18n=1"
		) % checks)
		get_tree().quit(0)
	else:
		var problem := str(failures[0])
		push_error("Keybind import picker smoke failed: %s" % problem)
		print("KEYBIND_IMPORT_PICKER status=error checks=%d problem=%s" % [
			checks, problem,
		])
		get_tree().quit(1)


func _remove_keybind_import_picker_fixture(dir: String) -> void:
	var absolute := ProjectSettings.globalize_path(dir)
	if DirAccess.dir_exists_absolute(absolute):
		_remove_dir_tree(absolute)
	if FileAccess.file_exists(_settings_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_settings_path))


func _write_import_picker_file(path: String, text: String) -> bool:
	var dir := path.get_base_dir()
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir)):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _send_import_picker_cancel() -> void:
	var event := InputEventAction.new()
	event.action = "ui_cancel"
	event.pressed = true
	_unhandled_input(event)


func _run_keybind_conflicts_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := str(MenuSettings.profile_paths(SMOKE_KEYBIND_CONFLICTS_PROFILE)["input_bindings"])

	# 1. Catalog completeness: every group is populated, every action has a
	# context and an EN label, and the shipped defaults are clean.
	for group in KeybindConflicts.GROUPS:
		checks += 1
		var populated := false
		for action in KeybindConflicts.ids():
			if KeybindConflicts.group_of(action) == group:
				populated = true
				break
		if not populated:
			status = "group_" + str(group)
	for action in KeybindConflicts.ids():
		checks += 1
		if KeybindConflicts.contexts(action).is_empty():
			status = "contexts_" + str(action)
		checks += 1
		if _action_label(str(action)) == KeybindConflicts.label_key(str(action)):
			status = "label_" + str(action)
	checks += 1
	if KeybindConflicts.conflict_count() != 0:
		status = "defaults_conflict"
	checks += 1
	if KeybindConflicts.entries().size() != KeybindConflicts.ids().size():
		status = "entries"

	# 1b. New world/tool/overlay catalog: every fixed world and photo action is
	# present, non-rebindable, owns a key in the right context, and has
	# distinct EN/DE labels. `base.ui.help.tools` names the new chords in both
	# locales, and the photo context stays separate from world keys.
	var new_en := WorldI18n.new("en")
	var new_de := WorldI18n.new("de")
	var world_slots := {
		"building_move": [KEY_M, "shift"],
		"blueprint_stamp": [KEY_B, "shift"],
		"utility_lines": [KEY_U, "shift"],
		"building_upgrade": [KEY_G, "shift"],
		"terraform": [KEY_T, "shift"],
		"photo_mode": [KEY_P, "none"],
		"events_panel": [KEY_E, "ctrl"],
		"data_table": [KEY_T, "ctrl"],
		"perf_hud": [KEY_F3, "none"],
		"perf_hud_page": [KEY_F3, "ctrl"],
		"follow": [KEY_F3, "shift"],
		"dashboard": [KEY_F1, "none"],
		"citizen_panel": [KEY_F2, "none"],
		"loan": [KEY_L, "none"],
		"policy_construction": [KEY_J, "none"],
		"settlement_member_remove": [KEY_DELETE, "shift"],
	}
	var world_new_count := 0
	for action in KeybindConflicts.ids():
		var action_id := str(action)
		if KeybindConflicts.group_of(action_id) != "world" \
				and KeybindConflicts.group_of(action_id) != "photo":
			continue
		world_new_count += 1
		checks += 1
		var time_action := InputBindings.TIME_ACTIONS.has(action_id)
		if KeybindConflicts.entry(action_id).is_empty() \
				or KeybindConflicts.is_rebindable(action_id) != time_action:
			status = "world_entry_" + action_id
		var expected_context := "world" \
			if KeybindConflicts.group_of(action_id) == "world" else "photo"
		checks += 1
		if KeybindConflicts.contexts(action_id) != [expected_context]:
			status = "world_context_" + action_id
		checks += 1
		var action_slots := KeybindConflicts.slots(action_id)
		var key_slot_ok := false
		var slots_ok := not action_slots.is_empty()
		for raw_slot in action_slots:
			var slot: Dictionary = raw_slot
			var kind := str(slot.get("kind", ""))
			if kind == "key" and int(slot.get("code", 0)) > 0:
				key_slot_ok = true
			elif kind != "pad":
				slots_ok = false
		if not slots_ok or not key_slot_ok:
			status = "world_slots_" + action_id
		checks += 1
		var label := KeybindConflicts.label_key(action_id)
		if not new_en.has_key(label, "en") or not new_de.has_key(label, "de") \
				or new_en.t(label) == label or new_de.t(label) == label \
				or new_en.t(label) == new_de.t(label):
			status = "world_label_" + action_id
	for action_id in world_slots:
		checks += 1
		if not KeybindConflicts.exists(str(action_id)):
			status = "world_missing_" + str(action_id)
		var expected_slot: Array = world_slots[action_id]
		var got := KeybindConflicts.slots(str(action_id))
		var key_match := false
		for raw_slot in got:
			var slot: Dictionary = raw_slot
			if str(slot.get("kind", "")) == "key" \
					and int(slot.get("code", 0)) == int(expected_slot[0]) \
					and str(slot.get("mod", "")) == str(expected_slot[1]):
				key_match = true
		if not key_match:
			status = "world_slot_" + str(action_id)
	checks += 1
	if world_new_count < 77:
		status = "world_count"
	for extra in [["editor_line", KEY_L, "shift"], ["editor_mirror_z", KEY_M, "shift"]]:
		checks += 1
		var extra_id := str(extra[0])
		if not KeybindConflicts.exists(extra_id) \
				or KeybindConflicts.is_rebindable(extra_id) \
				or KeybindConflicts.contexts(extra_id) != ["editor"]:
			status = "editor_new_" + extra_id
		var extra_slots := KeybindConflicts.slots(extra_id)
		if extra_slots.size() != 1 \
				or int((extra_slots[0] as Dictionary).get("code", 0)) != int(extra[1]) \
				or str((extra_slots[0] as Dictionary).get("mod", "")) != str(extra[2]):
			status = "editor_slot_" + extra_id
	checks += 1
	if KeybindConflicts.contexts("photo_mode") != ["world"] \
			or KeybindConflicts.contexts("photo_exit") != ["photo"] \
			or KeybindConflicts.contexts("photo_filter") != ["photo"]:
		status = "photo_context"
	checks += 1
	if KeybindConflicts.conflict_count() != 0:
		status = "world_conflicts"
	var help_tokens_en := [
		"Shift+B", "Shift+M", "Shift+U", "Shift+G", "Shift+T", "Ctrl+E",
		"Ctrl+T", "Ctrl+F3", "Shift+F", "Ctrl+H", "F7", "F11", "F10", "F4", "F6", "F8",
	]
	var help_tokens_de := [
		"Umschalt+B", "Umschalt+M", "Umschalt+U", "Umschalt+G", "Umschalt+T",
		"Strg+E", "Strg+T", "Strg+F3", "Umschalt+F", "Strg+H", "F7", "F11", "F10",
		"F4", "F6", "F8",
	]
	var help_tools_en := new_en.t("base.ui.help.tools", {
		"follow": new_en.t("base.ui.help.follow"),
		"clock": new_en.t("base.ui.help.clock"),
	})
	var help_tools_de := new_de.t("base.ui.help.tools", {
		"follow": new_de.t("base.ui.help.follow"),
		"clock": new_de.t("base.ui.help.clock"),
	})
	for i in help_tokens_en.size():
		checks += 1
		if not help_tools_en.contains(str(help_tokens_en[i])) \
				or not help_tools_de.contains(str(help_tokens_de[i])):
			status = "help_token_" + str(help_tokens_en[i])
	checks += 1
	if not new_en.has_key("base.ui.pause.controls.group.world", "en") \
			or not new_de.has_key("base.ui.pause.controls.group.world", "de") \
			or not new_en.has_key("base.ui.pause.controls.group.photo", "en") \
			or not new_de.has_key("base.ui.pause.controls.group.photo", "de"):
		status = "overlay_groups"
	checks += 1
	if not help_tools_en.contains("P photo") \
			or not help_tools_de.contains("P: Foto") \
			or not help_tools_de.contains("F: Bedarf"):
		status = "help_photo"

	# 2. Boot line: deterministic on the isolated profile and never a blocker.
	checks += 1
	if DisplayServer.get_name() != "headless":
		status = "not_headless"
	checks += 1
	if _startup_conflicts_line != "KEYBIND_CONFLICTS status=ok conflicts=0":
		status = "boot_line"
	checks += 1
	if _settings_overlay == null:
		status = "boot_blocked"

	# 3. Context rules: a menu Enter never collides with the world/editor
	# Build Enter, and the arrow scheme shares Up with menu focus only.
	checks += 1
	if not KeybindConflicts.conflict_for_capture("build", KEY_ENTER).is_empty():
		status = "context_enter"
	checks += 1
	if KeybindConflicts.contexts("ui_accept") != ["menu"]:
		status = "context_menu"
	checks += 1
	if KeybindConflicts.contexts("build").has("menu"):
		status = "context_build"
	checks += 1
	for time_id in InputBindings.TIME_ACTIONS:
		if not KeybindConflicts.is_rebindable(str(time_id)):
			status = "time_rebindable_" + str(time_id)
	checks += 1
	if KeybindConflicts.conflict_for_capture("time_pause", KEY_R) != "rotate":
		status = "time_conflict_name"
	checks += 1
	if KeybindConflicts.conflict_for_capture("time_1x", KEY_W) != "forward":
		status = "time_movement_conflict_name"

	# 4. Pad duplicates are detected in one shared context and ignored across
	# contexts; the shipped D-pad share stays an explicit allowed pair.
	var pad_a := {
		"id": "pad_a", "group": "camera", "contexts": ["world"],
		"slots": [{"kind": "pad", "code": JOY_BUTTON_X, "mod": "none"}],
	}
	var pad_b := {
		"id": "pad_b", "group": "camera", "contexts": ["world"],
		"slots": [{"kind": "pad", "code": JOY_BUTTON_X, "mod": "none"}],
	}
	checks += 1
	if KeybindConflicts.detect([pad_a, pad_b]).size() != 1:
		status = "pad_detect"
	var pad_c := {
		"id": "pad_c", "group": "camera", "contexts": ["menu"],
		"slots": [{"kind": "pad", "code": JOY_BUTTON_X, "mod": "none"}],
	}
	checks += 1
	if not KeybindConflicts.detect([pad_a, pad_c]).is_empty():
		status = "pad_context"
	checks += 1
	var store_slots := KeybindConflicts.slots("camera_view_store_1")
	var recall_slots := KeybindConflicts.slots("camera_view_recall_1")
	if store_slots.size() != 2 or recall_slots.size() != 2 \
			or not KeybindConflicts.is_allowed_pair(
				"camera_view_store_1", "camera_view_recall_1"
			):
		status = "allowed_pair"

	# 5. Inject a saved duplicate: Build on Up under the arrow scheme collides
	# with Forward on Up in both the world and editor contexts.
	_write_keybind_conflict_fixture(path)
	checks += 1
	if InputBindings.load_bindings(path) != "arrows":
		status = "fixture_load"
	var conflicts := KeybindConflicts.scan()
	checks += 1
	if conflicts.size() != 1:
		status = "detect_count"
	checks += 1
	var conflict: Dictionary = conflicts[0] if not conflicts.is_empty() else {}
	var pair := [str(conflict.get("a", "")), str(conflict.get("b", ""))]
	pair.sort()
	if pair != ["build", "forward"]:
		status = "detect_pair"
	checks += 1
	if (conflict.get("contexts", []) as Array) != ["editor", "world"]:
		status = "detect_contexts"
	checks += 1
	if KeybindConflicts.startup_line() != "KEYBIND_CONFLICTS status=warn conflicts=1":
		status = "warn_line"

	# 6. The Settings row appears and lists one reset for the offender.
	_open_settings()
	checks += 1
	if not _settings_conflicts.visible:
		status = "row_hidden"
	checks += 1
	if not str(_settings_conflicts.text).contains("Keybind conflicts"):
		status = "row_text"
	_on_conflicts_pressed()
	checks += 1
	if not _conflicts_open or _conflicts_panel.get_child_count() != 1:
		status = "list"
	var reset := _first_conflict_reset()
	checks += 1
	if reset == null or not str(reset.name).ends_with("_build"):
		status = "list_reset"
	checks += 1
	if reset != null and not str(reset.text).contains("Build"):
		status = "list_name"

	# 7. One click resets the offending action and clears the row.
	_on_conflict_reset("build")
	checks += 1
	if KeybindConflicts.conflict_count() != 0:
		status = "reset_conflicts"
	checks += 1
	if _settings_conflicts.visible or _conflicts_open:
		status = "reset_row"
	checks += 1
	if InputBindings.key_for_action("build") != InputBindings.default_action_key("build"):
		status = "reset_key"

	# 8. Assigning a conflicting key through the UI is refused and names the
	# other action; the target keeps its key and stays in capture mode.
	_on_action_rebind_pressed("build")
	checks += 1
	if not InputBindings.is_capturing() or InputBindings.capture_action() != "build":
		status = "refuse_begin"
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_R
	_handle_capture_key(event)
	checks += 1
	if not str(_settings_status.text).contains("Rotate"):
		status = "refuse_name"
	checks += 1
	if InputBindings.key_for_action("build") != InputBindings.default_action_key("build"):
		status = "refuse_mutated"
	checks += 1
	if not InputBindings.is_capturing():
		status = "refuse_still_capturing"
	InputBindings.cancel_capture()
	_on_settings_cancel()

	# Cleanup: remove the fixture directory and restore shipped defaults.
	_remove_keybind_conflicts_fixture()
	InputBindings.reset_defaults()
	if status == "ok":
		print((
			"KEYBIND_CONFLICTS status=ok checks=%d detect=1 refuse=1 list=1 "
			+ "reset=1 context=1 pad=1 boot=1"
		) % checks)
		get_tree().quit(0)
	else:
		push_error("Keybind conflicts smoke failed: %s" % status)
		print("KEYBIND_CONFLICTS status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


## Write Build on Up under the arrow scheme. Every `[actions]` value stays
## distinct, so the loader keeps the file instead of repairing it, and the
## collision is only visible to the global catalog.
func _write_keybind_conflict_fixture(path: String) -> void:
	var config := ConfigFile.new()
	config.set_value("input", "movement_scheme", "arrows")
	config.set_value("input", "key_forward", KEY_UP)
	config.set_value("input", "key_back", KEY_DOWN)
	config.set_value("input", "key_left", KEY_LEFT)
	config.set_value("input", "key_right", KEY_RIGHT)
	for action in InputBindings.ACTION_SET:
		config.set_value("actions", action, int(InputBindings.default_action_key(action)))
	config.set_value("actions", "build", KEY_UP)
	var dir := path.get_base_dir()
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	config.save(path)


func _run_camera_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := _settings_path
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	var defaults := MenuSettings.load_from(path)
	checks += 1
	if not is_equal_approx(float(defaults.get("sensitivity", -1.0)), MenuSettings.DEFAULT_SENSITIVITY):
		status = "defaults_sensitivity"
	checks += 1
	if bool(defaults.get("invert_y", true)):
		status = "defaults_invert"

	checks += 1
	if MenuSettings.save_to(path, 60, false, "windowed", true, 60, 1.0, 1.5, true) != OK:
		status = "save"
	var loaded := MenuSettings.load_from(path)
	checks += 1
	if not is_equal_approx(float(loaded.get("sensitivity", -1.0)), 1.5) or not bool(loaded.get("invert_y", false)):
		status = "roundtrip"
	checks += 1
	if MenuSettings.save_to(path, 40, true) != OK:
		status = "audio_save"
	checks += 1
	var preserved := MenuSettings.load_from(path)
	if not is_equal_approx(float(preserved.get("sensitivity", -1.0)), 1.5) or not bool(preserved.get("invert_y", false)):
		status = "preserve_input"

	checks += 1
	if (
		not is_equal_approx(MenuSettings.sanitize_sensitivity(99.0), MenuSettings.SENSITIVITY_MAX)
		or not is_equal_approx(MenuSettings.sanitize_sensitivity(0.0), MenuSettings.SENSITIVITY_MIN)
		or not is_equal_approx(MenuSettings.sanitize_sensitivity("bad"), MenuSettings.DEFAULT_SENSITIVITY)
		or not is_equal_approx(MenuSettings.sanitize_sensitivity(1.02), 1.0)
	):
		status = "sanitize"

	MenuSettings.apply_camera_look(1.5, false)
	var forward := CameraLook.look_delta(Vector2(10.0, 10.0))
	checks += 1
	if not is_equal_approx(forward.y, -10.0 * CameraLook.BASE_SENSITIVITY * 1.5):
		status = "look_scale"
	MenuSettings.apply_camera_look(1.5, true)
	var inverted := CameraLook.look_delta(Vector2(10.0, 10.0))
	checks += 1
	if not is_equal_approx(inverted.y, -forward.y):
		status = "look_invert"

	_sensitivity = 2.0
	_invert_y = true
	_open_settings()
	checks += 1
	if not is_equal_approx(_settings_sensitivity.value, 2.0) or _settings_invert.selected != 0:
		status = "open_controls"
	_applying_settings = false
	_settings_sensitivity.value = 0.5
	_on_invert_y_selected(1)
	checks += 1
	if not is_equal_approx(MenuSettings.look_sensitivity, 0.5) or MenuSettings.look_invert_y:
		status = "ui_preview"
	_on_settings_cancel()
	checks += 1
	if not is_equal_approx(MenuSettings.look_sensitivity, 2.0) or not MenuSettings.look_invert_y:
		status = "cancel_restore"

	_i18n.set_locale("de")
	_apply_locale("de")
	checks += 1
	if not str(_settings_sensitivity_label.text).contains("Maus") or str(_settings_invert_label.text).is_empty():
		status = "de"
	_i18n.set_locale("en")
	_apply_locale("en")
	checks += 1
	if not str(_settings_sensitivity_label.text).contains("sensitivity"):
		status = "en"

	if status == "ok":
		print("MENU_CAMERA status=ok checks=%d sensitivity=1 invert=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Camera settings smoke failed: %s" % status)
		print("MENU_CAMERA status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_layout_150_smoke() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var status := "ok"
	var checks := 0
	var window := get_window()
	var original_size := window.size
	var original_scale := float(window.content_scale_factor)
	var layout_scale := _layout_smoke_scale()
	var layout_percent := roundi(layout_scale * 100.0)
	window.size = Vector2i(1280, 720)
	_apply_layout_probe_scale(layout_scale)
	await get_tree().process_frame
	await get_tree().process_frame
	_open_settings()
	await get_tree().process_frame

	var viewport := get_viewport_rect().size
	var panel: Control = _settings_overlay.find_child("SettingsPanel", true, false)
	var rows := _layout_rows()

	checks += 1
	if panel == null:
		status = "panel"
	var scroll: Control = _settings_overlay.find_child("SettingsScroll", true, false)
	checks += 1
	if status == "ok" and scroll == null:
		status = "scroll"
	checks += 1
	if status == "ok":
		var scroll_rect := scroll.get_global_rect()
		if scroll_rect.end.y > viewport.y + 0.5 or scroll_rect.end.x > viewport.x + 0.5:
			status = "scroll_outside"
	checks += 1
	if status == "ok" and panel.get_combined_minimum_size().x > viewport.x:
		status = "panel_width"

	if status == "ok":
		var problem := _layout_row_problem(rows, scroll, "en")
		if problem != "":
			status = problem
	checks += 1

	var buttons := _settings_overlay.find_child("SettingsButtons", true, false)
	checks += 1
	if status == "ok" and buttons is Control:
		var rect := (buttons as Control).get_global_rect()
		var panel_rect := panel.get_global_rect()
		if rect.position.x < panel_rect.position.x - 0.5 or rect.end.x > panel_rect.end.x + 0.5:
			status = "buttons_outside_panel"

	if status == "ok":
		var problem: String = await _layout_scroll_problem(scroll, "en")
		if problem != "":
			status = problem
	checks += 1

	_i18n.set_locale("de")
	_apply_locale("de")
	await get_tree().process_frame
	checks += 1
	if status == "ok":
		var problem := _layout_row_problem(rows, scroll, "de")
		if problem != "":
			status = problem
	checks += 1
	if status == "ok" and str(_settings_cancel.text).strip_edges().is_empty():
		status = "de_text"
	_i18n.set_locale("en")
	_apply_locale("en")
	await get_tree().process_frame

	# Pseudo-locale long-text pass. `scripts/smoke_layout_150.sh` builds the
	# table with the same generator as `scripts/check_pseudo_locale.py`; this
	# run applies it and re-asserts the full contract on the expanded text.
	var pseudo_path := ""
	for arg in _cli_args:
		if arg.begins_with("--pseudo-locale="):
			pseudo_path = arg.trim_prefix("--pseudo-locale=")
	var pseudo_longest := 0
	checks += 1
	if pseudo_path.is_empty():
		status = "pseudo_path"
	else:
		var table = JSON.parse_string(FileAccess.get_file_as_string(pseudo_path))
		if not (table is Dictionary):
			status = "pseudo_table"
		else:
			_i18n.set_override_table(table)
			_apply_locale("en")
			await get_tree().process_frame
			checks += 1
			if not str(_settings_volume_label.text).begins_with("«"):
				status = "pseudo_apply"
			for key in table.keys():
				if str(key).begins_with("base.ui.menu.settings."):
					pseudo_longest = maxi(pseudo_longest, str(table[key]).length())
			checks += 1
			if pseudo_longest > LAYOUT_LONG_TEXT_BOUND:
				status = "pseudo_long_text"
			checks += 1
			if status == "ok":
				var problem := _layout_row_problem(rows, scroll, "pseudo")
				if problem != "":
					status = problem
			if status == "ok":
				var problem: String = await _layout_scroll_problem(scroll, "pseudo")
				if problem != "":
					status = problem
			_i18n.set_override_table({})
			_apply_locale("en")
			await get_tree().process_frame
	checks += 1

	print("LAYOUT_%d_DEBUG viewport=%s panel_min=%s rows=%d pseudo_max=%d status=%s" % [
		layout_percent,
		viewport,
		panel.get_combined_minimum_size() if panel != null else Vector2.ZERO,
		rows.size(),
		pseudo_longest,
		status])

	_close_settings()
	await get_tree().process_frame
	# Main menu itself: every button reachable in the menu scroll and the
	# focus chain able to reach Quit.
	checks += 1
	if status == "ok":
		var menu_problem: String = await _menu_layout_problem(layout_scale)
		if menu_problem != "":
			status = menu_problem
	_apply_layout_probe_scale(original_scale)
	window.size = original_size
	await get_tree().process_frame
	if FileAccess.file_exists(_settings_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_settings_path))
	if status == "ok":
		print("LAYOUT_%d status=ok checks=%d en=ok de=ok pseudo=ok scale=%s" % [
			layout_percent, checks, str(layout_scale)])
		get_tree().quit(0)
	else:
		push_error("%d percent layout smoke failed: %s" % [layout_percent, status])
		print("LAYOUT_%d status=error checks=%d problem=%s" % [layout_percent, checks, status])
		get_tree().quit(1)


## Probe scale for the shared 150%/200% layout contract. `--layout-scale=`
## selects it; the default keeps `scripts/smoke_layout_150.sh` unchanged and
## `scripts/smoke_layout_200.sh` passes 2.0.
func _layout_smoke_scale() -> float:
	for arg in _cli_args:
		if arg.begins_with("--layout-scale="):
			var parsed := arg.trim_prefix("--layout-scale=").to_float()
			if is_finite(parsed):
				return clampf(parsed, 1.0, 2.0)
	return 1.5


## Apply a layout probe scale. Values the setting lists go through
## `MenuSettings.apply_ui_scale`; an unlisted original window factor is
## restored directly so nothing is sanitized away.
func _apply_layout_probe_scale(scale: float) -> void:
	if MenuSettings.UI_SCALE_PERCENTS.has(roundi(scale * 100.0)):
		MenuSettings.apply_ui_scale(scale)
	else:
		get_window().content_scale_factor = scale
	call_deferred("_update_menu_scroll_limits")


## Every Settings row at 150% scale: the row and each label/option control must
## stay inside the scroll's horizontal extent, and no label may be clipped.
func _layout_rows() -> Array:
	var rows: Array = []
	for row_name in LAYOUT_150_ROWS:
		var row := _settings_overlay.find_child(row_name, true, false)
		if row is Control:
			rows.append(row)
	return rows


func _layout_row_problem(rows: Array, scroll: Control, phase: String) -> String:
	var scroll_rect := scroll.get_global_rect()
	for row in rows:
		var control: Control = row
		if control.get_combined_minimum_size().x > control.size.x + 0.5:
			return phase + "_row_width_" + str(control.name)
		var rect := control.get_global_rect()
		if rect.position.x < scroll_rect.position.x - 0.5 or rect.end.x > scroll_rect.end.x + 0.5:
			return phase + "_row_outside_" + str(control.name)
		for child in control.get_children():
			if not (child is Control):
				continue
			var child_control: Control = child
			var child_rect := child_control.get_global_rect()
			if child_rect.position.x < scroll_rect.position.x - 0.5 or child_rect.end.x > scroll_rect.end.x + 0.5:
				return phase + "_child_outside_" + str(control.name) + "_" + str(child_control.name)
			if child_control is Label and child_control.get_combined_minimum_size().x > child_control.size.x + 0.5:
				return phase + "_label_width_" + str(child_control.name)
	# The volume slider is a column child, not part of VolumeRow.
	if _settings_slider != null:
		var slider_rect := _settings_slider.get_global_rect()
		if slider_rect.position.x < scroll_rect.position.x - 0.5 or slider_rect.end.x > scroll_rect.end.x + 0.5:
			return phase + "_slider_outside"
	# The sound-cue volume slider is a column child, not part of its row.
	if _settings_sound_cue_volume != null:
		var cue_slider_rect := _settings_sound_cue_volume.get_global_rect()
		if cue_slider_rect.position.x < scroll_rect.position.x - 0.5 or cue_slider_rect.end.x > scroll_rect.end.x + 0.5:
			return phase + "_cue_slider_outside"
	return ""


## Rows must still scroll and the action buttons must be reachable at the
## bottom of the scroll. Restores the scroll position before returning.
func _layout_scroll_problem(scroll: Control, phase: String) -> String:
	var container := scroll as ScrollContainer
	if container == null:
		return phase + "_not_scroll_container"
	var bar := container.get_v_scroll_bar()
	if bar.max_value - bar.page <= 0.5:
		return phase + "_not_scrollable"
	scroll.scroll_vertical = int(bar.max_value)
	await get_tree().process_frame
	var buttons := _settings_overlay.find_child("SettingsButtons", true, false)
	if not (buttons is Control):
		return phase + "_buttons_missing"
	var rect := (buttons as Control).get_global_rect()
	var scroll_rect := scroll.get_global_rect()
	if rect.position.y < scroll_rect.position.y - 0.5 or rect.end.y > scroll_rect.end.y + 0.5:
		return phase + "_buttons_unreachable"
	if rect.position.x < scroll_rect.position.x - 0.5 or rect.end.x > scroll_rect.end.x + 0.5:
		return phase + "_buttons_outside"
	scroll.scroll_vertical = 0
	await get_tree().process_frame
	return ""


## Main-menu reachability contract shared by the 150% and 200% layout smokes.
## Every menu button must stay inside the menu scroll's horizontal extent and
## become fully visible once scrolled to; at 200% the column must really
## scroll, and the Up/Down (D-pad) focus chain must reach Quit with each stop
## scrolled into view by `follow_focus`.
func _menu_layout_problem(scale: float) -> String:
	if _menu_scroll == null or _menu_column == null or _buttons.is_empty():
		return "menu_missing"
	var scroll_rect := _menu_scroll.get_global_rect()
	if scroll_rect.size.x <= 0.0 or scroll_rect.size.y <= 0.0:
		return "menu_scroll_size"
	# The compact 3-column tile grid fits at 200% without scrolling. The scroll
	# container remains a bounded fallback for long translated labels or
	# unusual font sizes, so only reachability is required here.
	for button in _buttons:
		var rect := button.get_global_rect()
		if rect.size.x <= 0.0 or rect.size.y <= 0.0:
			return "menu_hidden_" + str(button.name)
		if rect.position.x < scroll_rect.position.x - 0.5 \
				or rect.end.x > scroll_rect.end.x + 0.5:
			return "menu_width_" + str(button.name)
		_menu_scroll.ensure_control_visible(button)
		await get_tree().process_frame
		rect = button.get_global_rect()
		if rect.position.y < scroll_rect.position.y - 0.5 \
				or rect.end.y > scroll_rect.end.y + 0.5:
			return "menu_unreachable_" + str(button.name)
	var quit_index := _index_of("quit")
	if quit_index < 0:
		return "menu_quit_missing"
	var quit_button := _buttons[quit_index]
	var current: Control = null
	for button in _buttons:
		if not button.disabled and button.focus_mode == Control.FOCUS_ALL:
			current = button
			break
	if current == null:
		return "menu_focus_none"
	current.grab_focus()
	await get_tree().process_frame
	var steps := 0
	while current != quit_button and steps <= _buttons.size() + 1:
		var next_path := str(current.focus_neighbor_bottom)
		if next_path.is_empty():
			return "menu_focus_gap_" + str(current.name)
		var next_node := current.get_node_or_null(next_path)
		if not (next_node is Control):
			return "menu_focus_target_" + str(current.name)
		current = next_node
		current.grab_focus()
		await get_tree().process_frame
		steps += 1
		if not current.has_focus():
			return "menu_focus_denied_" + str(current.name)
		var focus_rect := current.get_global_rect()
		if focus_rect.position.y < scroll_rect.position.y - 0.5 \
				or focus_rect.end.y > scroll_rect.end.y + 0.5:
			return "menu_focus_offscreen_" + str(current.name)
	if current != quit_button:
		return "menu_focus_quit"
	return ""


func _run_ui_scale_smoke() -> void:
	var status := "ok"
	var checks := 0
	var path := _settings_path
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(absolute)

	var defaults := MenuSettings.load_from(path)
	checks += 1
	if float(defaults.get("ui_scale", -1.0)) != MenuSettings.DEFAULT_UI_SCALE:
		status = "defaults"
	checks += 1
	if MenuSettings.save_to(path, 60, false, "windowed", true, 60, 1.25) != OK:
		status = "save"
	var loaded := MenuSettings.load_from(path)
	checks += 1
	if not is_equal_approx(float(loaded.get("ui_scale", -1.0)), 1.25):
		status = "roundtrip"
	checks += 1
	if MenuSettings.save_to(path, 40, true) != OK:
		status = "save_audio_only"
	checks += 1
	if not is_equal_approx(float(MenuSettings.load_from(path).get("ui_scale", -1.0)), 1.25):
		status = "preserve_scale"
	checks += 1
	if (
		not is_equal_approx(MenuSettings.sanitize_ui_scale(1.1), MenuSettings.DEFAULT_UI_SCALE)
		or not is_equal_approx(MenuSettings.sanitize_ui_scale("1.5"), MenuSettings.DEFAULT_UI_SCALE)
		or not is_equal_approx(MenuSettings.sanitize_ui_scale(NAN), MenuSettings.DEFAULT_UI_SCALE)
		or not is_equal_approx(MenuSettings.sanitize_ui_scale(1.5), 1.5)
		or not is_equal_approx(MenuSettings.sanitize_ui_scale(2.0), 2.0)
		or not is_equal_approx(MenuSettings.sanitize_ui_scale(3.0), 2.0)
	):
		status = "sanitize"
	checks += 1
	if not is_equal_approx(MenuSettings.apply_ui_scale(1.5), 1.5):
		status = "apply"
	checks += 1
	if not is_equal_approx(get_window().content_scale_factor, 1.5):
		status = "applied_factor"
	if MenuSettings.save_to(path, 60, false, "windowed", true, 60, 1.0) != OK:
		status = "save_default"
	_load_settings()

	_load_settings()
	_open_settings()
	var start_scale := _ui_scale
	_settings_ui_scale.select(MenuSettings.UI_SCALE_PERCENTS.find(150))
	_on_ui_scale_selected(MenuSettings.UI_SCALE_PERCENTS.find(150))
	checks += 1
	if not is_equal_approx(_ui_scale, 1.5):
		status = "ui_scale"
	_settings_ui_scale.select(MenuSettings.UI_SCALE_PERCENTS.find(200))
	_on_ui_scale_selected(MenuSettings.UI_SCALE_PERCENTS.find(200))
	checks += 1
	if not is_equal_approx(_ui_scale, 2.0) \
		or not is_equal_approx(get_window().content_scale_factor, 2.0):
		status = "ui_scale_200"
	_settings_ui_scale.select(MenuSettings.UI_SCALE_PERCENTS.find(125))
	_on_ui_scale_selected(MenuSettings.UI_SCALE_PERCENTS.find(125))
	checks += 1
	if not is_equal_approx(_ui_scale, 1.25):
		status = "ui_scale_cycle"
	_on_settings_cancel()
	checks += 1
	if not is_equal_approx(_ui_scale, start_scale) or not is_equal_approx(get_window().content_scale_factor, start_scale):
		status = "cancel_restore"

	_i18n.set_locale("de")
	_apply_locale("de")
	checks += 1
	if _settings_ui_scale_label.text != _i18n.t("base.ui.menu.settings.ui_scale"):
		status = "de_label"
	checks += 1
	if _settings_ui_scale.get_item_text(0) != _i18n.t("base.ui.menu.settings.ui_scale.100"):
		status = "de_option"
	_i18n.set_locale("en")
	_apply_locale("en")
	checks += 1
	if _settings_ui_scale.get_item_text(2) != "150%":
		status = "en_option"
	checks += 1
	if _settings_ui_scale.get_item_text(3) != "200%":
		status = "en_option_200"

	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(absolute)
	if status == "ok":
		print("MENU_UI_SCALE status=ok checks=%d scale=1 cancel=1" % checks)
		get_tree().quit(0)
	else:
		push_error("UI scale smoke failed: %s" % status)
		print("MENU_UI_SCALE status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_save_recovery_smoke() -> void:
	var checks := 0
	var failures := PackedStringArray()
	var path := _slot_save_path(1)
	var backup := _backup_path(path)
	_remove_slots_fixture(SMOKE_RECOVERY_DIR)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	for target in [path, backup, path + CORRUPT_ASIDE_SUFFIX]:
		if FileAccess.file_exists(target):
			DirAccess.remove_absolute(target)
	var corrupt := FileAccess.open(path, FileAccess.WRITE)
	var wrote := corrupt != null
	if wrote:
		corrupt.store_string("{not json")
		corrupt.close()
	checks += _smoke_check(wrote, "recover.corrupt_write", failures)
	var good := FileAccess.open(backup, FileAccess.WRITE)
	var backup_wrote := good != null
	if backup_wrote:
		good.store_string("{}")
		good.close()
	checks += _smoke_check(backup_wrote, "recover.backup_write", failures)

	var candidate := _recovery_candidate()
	checks += _smoke_check(not candidate.is_empty(), "recover.candidate", failures)
	_items = _menu_items()
	_apply_locale("en")
	checks += _smoke_check(_ids.has("recover"), "recover.menu_item", failures)
	var before := _probe_save_path(path)
	checks += _smoke_check(bool(before["corrupt"]), "recover.corrupt_before", failures)

	_recover_target = candidate
	checks += _smoke_check(true, "recover.candidate_ready", failures)
	var restored := _restore_backup()
	checks += _smoke_check(restored, "recover.restore", failures)
	var after := _probe_save_path(path)
	checks += _smoke_check(bool(after["present"]) and not bool(after["corrupt"]), "recover.readable", failures)
	checks += _smoke_check(FileAccess.file_exists(path + CORRUPT_ASIDE_SUFFIX), "recover.aside", failures)
	checks += _smoke_check(FileAccess.file_exists(backup), "recover.backup_kept", failures)
	_items = _menu_items()
	checks += _smoke_check(not _ids.has("recover"), "recover.item_gone", failures)

	# No backup -> no action.
	DirAccess.remove_absolute(backup)
	var corrupt_again := FileAccess.open(path, FileAccess.WRITE)
	if corrupt_again != null:
		corrupt_again.store_string("{not json")
		corrupt_again.close()
	checks += _smoke_check(_recovery_candidate().is_empty(), "recover.no_backup", failures)
	_items = _menu_items()
	checks += _smoke_check(not _ids.has("recover"), "recover.no_item", failures)

	_remove_slots_fixture(SMOKE_RECOVERY_DIR)
	print("SAVE_RECOVERY status=%s checks=%d restored=%d cancel=%d" % [
		"ok" if failures.is_empty() else "error",
		checks,
		1 if restored else 0,
		1,
	])
	get_tree().quit(0 if failures.is_empty() else 1)


## Deterministic proof for the live settings search (docs/102). Runs against
## `--profile settings_search_smoke` with isolated settings/bindings paths and
## never touches the default profile's files.
func _settings_search_set_for_smoke(text: String) -> void:
	if _settings_search == null:
		return
	_settings_search.text = text
	_on_settings_search_changed(text)


func _smoke_focus_cycle_ok(
	start: Control, required: Array, forbidden: Array
) -> bool:
	if start == null:
		return false
	var current: Control = start
	var seen: Array = []
	for step in 64:
		seen.append(current)
		var next := current.get_node_or_null(current.focus_neighbor_bottom)
		if not (next is Control):
			return false
		current = next as Control
		if current == start:
			for item in required:
				if not seen.has(item):
					return false
			for item in forbidden:
				if seen.has(item):
					return false
			return seen.size() >= required.size()
	return false


func _settings_search_layout_problem(scroll: Control, phase: String) -> String:
	if scroll == null:
		return phase + "_no_scroll"
	var rows: Array = []
	var search_row := _settings_overlay.find_child("SettingsSearchRow", true, false)
	if search_row is Control:
		rows.append(search_row)
	var problem := _layout_row_problem(rows, scroll, phase)
	if problem != "":
		return problem
	var scroll_rect := scroll.get_global_rect()
	for control in [
		_settings_search_label, _settings_search, _settings_search_clear,
		_settings_search_status, _settings_search_no_match,
	]:
		if control == null or not is_instance_valid(control):
			continue
		var node := control as Control
		if not node.is_visible_in_tree():
			continue
		if node.get_combined_minimum_size().x > node.size.x + 0.5:
			return phase + "_width_" + str(node.name)
		var rect := node.get_global_rect()
		if rect.position.x < scroll_rect.position.x - 0.5 \
				or rect.end.x > scroll_rect.end.x + 0.5:
			return phase + "_outside_" + str(node.name)
	return ""


func _run_settings_search_smoke() -> void:
	var checks := 0
	var failures := PackedStringArray()
	var profile := MenuSettings.active_profile()
	checks += _smoke_check(profile == SMOKE_SETTINGS_SEARCH_PROFILE, "profile", failures)
	var expected_path := str(
		MenuSettings.profile_paths(SMOKE_SETTINGS_SEARCH_PROFILE)["settings"]
	)
	checks += _smoke_check(
		_settings_path == expected_path
		and _settings_path.contains("/profiles/" + SMOKE_SETTINGS_SEARCH_PROFILE + "/"),
		"profile_path",
		failures
	)
	if not failures.is_empty():
		print("SETTINGS_SEARCH status=error checks=%d problem=%s" % [
			checks, str(failures[0]),
		])
		push_error(
			"Settings search smoke needs --profile " + SMOKE_SETTINGS_SEARCH_PROFILE
		)
		get_tree().quit(1)
		return
	var default_path := str(MenuSettings.profile_paths(Profile.DEFAULT_PROFILE)["settings"])
	var default_existed := FileAccess.file_exists(default_path)
	var default_text := FileAccess.get_file_as_string(default_path) \
		if default_existed else ""
	checks += _smoke_check(not FileAccess.file_exists(_settings_path), "clean_profile", failures)
	await get_tree().process_frame

	# --- open with empty query preserves the complete layout and open focus --
	_open_settings()
	await get_tree().process_frame
	var open_snap := settings_search_snapshot()
	var baseline_ids: Array = open_snap["visible_ids"].duplicate()
	checks += _smoke_check(
		_settings_search != null
		and _settings_search.focus_mode == Control.FOCUS_ALL
		and _settings_search_clear != null
		and _settings_search_clear.focus_mode == Control.FOCUS_ALL
		and not _settings_search.placeholder_text.is_empty()
		and not _settings_search_clear.text.is_empty(),
		"search_controls",
		failures
	)
	checks += _smoke_check(
		not bool(open_snap["active"])
		and not bool(open_snap["status_visible"])
		and not bool(open_snap["no_match_visible"])
		and open_snap["visible_ids"] == baseline_ids
		and int(open_snap["total"]) == baseline_ids.size()
		and int(open_snap["total"]) >= 30
		and _settings_slider.is_visible_in_tree()
		and _settings_window.is_visible_in_tree()
		and _settings_notifications_section.is_visible_in_tree(),
		"empty_layout",
		failures
	)
	checks += _smoke_check(
		_ring_target == _settings_slider and _settings_slider.has_focus(),
		"open_focus",
		failures
	)
	checks += _smoke_check(
		_a11y_no_leak(accessibility_snapshot())
		and _a11y_descriptions_bounded(accessibility_snapshot()),
		"a11y_bounds",
		failures
	)

	# --- generic coverage: every modeled row is reachable by its own label ---
	var coverage_en := _settings_search_coverage("en")
	checks += _smoke_check(
		(coverage_en["problems"] as PackedStringArray).is_empty(),
		"coverage_en",
		failures
	)
	for problem in coverage_en["problems"]:
		failures.append("coverage_en:" + str(problem))

	# Stage pending values, then prove every search path leaves them intact.
	var pre_volume := _volume
	var pre_muted := _muted
	var pre_window := _window_mode
	var pre_language := _language
	var fullscreen := MenuSettings.WINDOW_MODES.find("fullscreen")
	_settings_slider.value = 37.0
	_settings_mute.button_pressed = not _muted
	_settings_window.select(fullscreen)
	_on_window_mode_selected(fullscreen)
	var staged_volume := _volume
	var staged_muted := _muted
	var staged_window := _window_mode
	var staged_bindings := str(InputBindings.snapshot())
	var staged_live_volume := MenuSettings.live_volume
	var staged_live_muted := MenuSettings.live_muted
	checks += _smoke_check(
		staged_volume == 37
		and staged_window == "fullscreen"
		and staged_muted != pre_muted,
		"pending_staged",
		failures
	)
	_settings_search.grab_focus()
	_ring_target = _settings_search
	_update_focus_ring()
	await get_tree().process_frame

	# --- localized label, case/trim, option name, description, group, action --
	_settings_search_set_for_smoke("  LANGUAGE  ")
	var snap := settings_search_snapshot()
	checks += _smoke_check(
		bool(snap["active"])
		and snap["visible_ids"] == ["language"]
		and int(snap["shown"]) == 1
		and bool(snap["status_visible"])
		and snap["status"] == _i18n.t(
			"base.ui.menu.settings.search.count",
			{"shown": "1", "total": str(int(snap["total"]))}
		)
		and not bool(snap["no_match_visible"])
		and not _settings_slider.is_visible_in_tree()
		and _settings_language.is_visible_in_tree(),
		"query_label",
		failures
	)
	_settings_search_set_for_smoke("synthesized")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["sound_cues"]
		and int(snap["shown"]) == 1,
		"query_description",
		failures
	)
	_settings_search_set_for_smoke("borderless")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["window"]
		and int(snap["shown"]) == 1
		and _settings_window.is_visible_in_tree(),
		"query_option",
		failures
	)
	_settings_search_set_for_smoke("  DiSpLaY  ")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["window", "vsync", "fps", "ui_scale"]
		and int(snap["shown"]) == 4,
		"query_group_display",
		failures
	)
	_settings_search_set_for_smoke("audio")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["volume", "mute", "sound_cues", "sound_cue_volume"]
		and int(snap["shown"]) == 4
		and _settings_slider.is_visible_in_tree(),
		"query_group_audio",
		failures
	)
	_settings_search_set_for_smoke("export")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["keybind_profiles"]
		and _settings_export.is_visible_in_tree()
		and _settings_import.is_visible_in_tree(),
		"query_action_export",
		failures
	)
	_settings_search_set_for_smoke("import")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["keybind_profiles"],
		"query_action_import",
		failures
	)
	_settings_search_set_for_smoke("reference")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["controls_reference"]
		and _settings_reference.is_visible_in_tree(),
		"query_action_reference",
		failures
	)
	_settings_search_set_for_smoke("rebind")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["rebind", "rebind_actions", "rebind_pad_actions"],
		"query_action_rebind",
		failures
	)
	_settings_search_set_for_smoke("camera_preset_1")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["rebind_actions"],
		"query_action_id",
		failures
	)
	_settings_search_set_for_smoke("bulldoze")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["rebind_pad_actions"],
		"query_pad_action_id",
		failures
	)
	_settings_search_set_for_smoke("notifications")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == [
			"notification_construction", "notification_economy",
			"notification_citizens", "notification_multiplayer",
			"notification_system",
		]
		and int(snap["shown"]) == 5
		and bool(snap["notifications_heading"])
		and _settings_notifications_section.is_visible_in_tree(),
		"query_group_notifications",
		failures
	)
	_settings_search_set_for_smoke("accessibility")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == [
			"color_mode", "theme", "reduced_motion", "toast_announcements",
			"toast_verbosity",
		],
		"query_group_accessibility",
		failures
	)
	_settings_search_set_for_smoke("privacy")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["privacy"]
		and _settings_privacy_notice.is_visible_in_tree(),
		"query_group_privacy",
		failures
	)
	checks += _smoke_check(
		_volume == staged_volume
		and _muted == staged_muted
		and _window_mode == staged_window
		and is_equal_approx(_settings_slider.value, float(staged_volume))
		and _settings_window.selected == fullscreen
		and _settings_mute.button_pressed == staged_muted
		and MenuSettings.live_volume == staged_live_volume
		and MenuSettings.live_muted == staged_live_muted
		and str(InputBindings.snapshot()) == staged_bindings
		and _language == pre_language,
		"query_preserves_pending",
		failures
	)
	checks += _smoke_check(
		not FileAccess.file_exists(_settings_path),
		"query_no_write",
		failures
	)

	# --- distinct no-match state, live region, and always-visible actions ----
	_settings_search_set_for_smoke("zzzz-no-match")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		bool(snap["active"])
		and int(snap["shown"]) == 0
		and int(snap["total"]) == baseline_ids.size()
		and snap["visible_ids"].is_empty()
		and bool(snap["status_visible"])
		and snap["status"] == _i18n.t(
			"base.ui.menu.settings.search.count",
			{"shown": "0", "total": str(int(snap["total"]))}
		)
		and bool(snap["no_match_visible"])
		and snap["no_match"].contains("zzzz-no-match")
		and snap["no_match"] != snap["status"]
		and not bool(snap["notifications_heading"])
		and _settings_save.is_visible_in_tree()
		and _settings_cancel.is_visible_in_tree()
		and _settings_reset.is_visible_in_tree()
		and _settings_search_clear.is_visible_in_tree()
		and _settings_status.text.is_empty(),
		"no_match",
		failures
	)
	checks += _smoke_check(
		snap["live_mode"] == "polite"
		and not str(snap["live"]).is_empty()
		and str(snap["live"]).length() <= A11Y_DESCRIPTION_MAX
		and str(snap["search_a11y_name"]).length() <= A11Y_DESCRIPTION_MAX
		and str(snap["search_a11y_desc"]).length() <= A11Y_DESCRIPTION_MAX
		and str(snap["clear_a11y_name"]).length() <= A11Y_DESCRIPTION_MAX
		and str(snap["clear_a11y_desc"]).length() <= A11Y_DESCRIPTION_MAX
		and _a11y_no_leak(accessibility_snapshot())
		and _a11y_descriptions_bounded(accessibility_snapshot()),
		"no_match_a11y",
		failures
	)

	# --- Clear restores every row and keeps focus on the search field --------
	_on_settings_search_clear_pressed()
	await get_tree().process_frame
	snap = settings_search_snapshot()
	checks += _smoke_check(
		not bool(snap["active"])
		and snap["query"] == ""
		and _settings_search.text == ""
		and snap["visible_ids"] == baseline_ids
		and not bool(snap["status_visible"])
		and not bool(snap["no_match_visible"])
		and _settings_search.has_focus()
		and _ring_target == _settings_search
		and _volume == staged_volume
		and _window_mode == staged_window,
		"clear",
		failures
	)
	checks += _smoke_check(
		not FileAccess.file_exists(_settings_path),
		"clear_no_write",
		failures
	)

	# --- filtered focus loop includes search/clear and only visible rows -----
	_settings_search_set_for_smoke("language")
	await get_tree().process_frame
	checks += _smoke_check(
		_smoke_focus_cycle_ok(
			_settings_search,
			[_settings_search, _settings_search_clear, _settings_language,
				_settings_save, _settings_cancel, _settings_reset],
			[_settings_slider, _settings_window, _settings_volume_label]
		),
		"focus_cycle",
		failures
	)
	# A focused row that gets hidden falls back to the search field.
	_on_settings_search_clear_pressed()
	_settings_slider.grab_focus()
	_ring_target = _settings_slider
	_update_focus_ring()
	_settings_search_set_for_smoke("language")
	await get_tree().process_frame
	checks += _smoke_check(
		not _settings_slider.is_visible_in_tree()
		and _settings_search.has_focus()
		and _ring_target == _settings_search
		and _focus_ring.visible,
		"hidden_focus_fallback",
		failures
	)

	# --- typed keys do not leak to menu hotkeys; Esc still cancels -----------
	var key_c := InputEventKey.new()
	key_c.pressed = true
	key_c.keycode = KEY_C
	key_c.physical_keycode = KEY_C
	var focus_before := _focus_index
	_unhandled_input(key_c)
	var key_b := InputEventKey.new()
	key_b.pressed = true
	key_b.keycode = KEY_B
	key_b.physical_keycode = KEY_B
	_unhandled_input(key_b)
	checks += _smoke_check(
		_settings_overlay.visible
		and _settings_search.has_focus()
		and _focus_index == focus_before
		and not InputBindings.is_capturing()
		and not InputBindings.is_pad_capturing()
		and _settings_search.text == "language",
		"typed_key_isolation",
		failures
	)
	var cancel_event := InputEventAction.new()
	cancel_event.action = "ui_cancel"
	cancel_event.pressed = true
	_unhandled_input(cancel_event)
	await get_tree().process_frame
	checks += _smoke_check(
		not _settings_overlay.visible
		and _volume == pre_volume
		and _muted == pre_muted
		and _window_mode == pre_window
		and _language == pre_language
		and _settings_search.text == ""
		and _settings_search_query == ""
		and not _settings_search_active
		and _focus_index == _index_of("settings")
		and _buttons[_index_of("settings")].focus_mode == Control.FOCUS_ALL,
		"cancel_unaffected",
		failures
	)
	checks += _smoke_check(
		not FileAccess.file_exists(_settings_path),
		"cancel_no_write",
		failures
	)

	# --- reopen resets the query and restores the complete layout ------------
	_open_settings()
	await get_tree().process_frame
	snap = settings_search_snapshot()
	checks += _smoke_check(
		_settings_overlay.visible
		and _settings_search.text == ""
		and not bool(snap["active"])
		and snap["visible_ids"] == baseline_ids
		and not bool(snap["status_visible"])
		and not bool(snap["no_match_visible"])
		and _ring_target == _settings_slider,
		"reopen_clean",
		failures
	)

	# --- Reset leaves search query/layout alone and writes nothing -----------
	_settings_slider.value = 33.0
	_settings_window.select(fullscreen)
	_on_window_mode_selected(fullscreen)
	_settings_search_set_for_smoke("zzzz-no-match")
	await get_tree().process_frame
	_on_settings_reset()
	await get_tree().process_frame
	snap = settings_search_snapshot()
	var defaults := MenuSettings.defaults()
	checks += _smoke_check(
		_volume == int(defaults["volume"])
		and _window_mode == str(defaults["window_mode"])
		and _muted == bool(defaults["muted"])
		and _settings_status.text == _i18n.t("base.ui.menu.settings.reset_done")
		and bool(snap["active"])
		and snap["query"] == "zzzz-no-match"
		and bool(snap["no_match_visible"])
		and snap["visible_ids"].is_empty()
		and not FileAccess.file_exists(_settings_path),
		"reset_unaffected",
		failures
	)
	_on_settings_search_clear_pressed()
	_on_settings_cancel()
	await get_tree().process_frame

	# --- Save writes only the isolated profile and keeps existing behavior ---
	_open_settings()
	await get_tree().process_frame
	_settings_slider.value = 44.0
	_settings_window.select(fullscreen)
	_on_window_mode_selected(fullscreen)
	_settings_search_set_for_smoke("language")
	await get_tree().process_frame
	_on_settings_save()
	await get_tree().process_frame
	var saved := MenuSettings.load_from(_settings_path)
	checks += _smoke_check(
		not _settings_overlay.visible
		and FileAccess.file_exists(_settings_path)
		and _settings_path.contains("/profiles/" + SMOKE_SETTINGS_SEARCH_PROFILE + "/")
		and int(saved["volume"]) == 44
		and str(saved["window_mode"]) == "fullscreen"
		and _settings_search.text == ""
		and not _settings_search_active,
		"save_unaffected",
		failures
	)

	# --- conflicts action row is searchable when a conflict exists -----------
	var bindings_path := str(
		MenuSettings.profile_paths(SMOKE_SETTINGS_SEARCH_PROFILE)["input_bindings"]
	)
	_write_keybind_conflict_fixture(bindings_path)
	InputBindings.load_bindings(bindings_path)
	_movement_scheme = InputBindings.scheme()
	_open_settings()
	await get_tree().process_frame
	_settings_search_set_for_smoke("conflicts")
	await get_tree().process_frame
	snap = settings_search_snapshot()
	checks += _smoke_check(
		_settings_conflicts_available
		and snap["visible_ids"] == ["conflicts"]
		and _settings_conflicts.is_visible_in_tree(),
		"query_action_conflicts",
		failures
	)
	_on_settings_cancel()
	if FileAccess.file_exists(bindings_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(bindings_path))
	InputBindings.load_bindings(bindings_path)
	_movement_scheme = InputBindings.scheme()
	_refresh_conflicts()

	# --- EN / DE / pseudo / 150% bounds --------------------------------------
	var window := get_window()
	var original_size := window.size
	var original_scale := float(window.content_scale_factor)
	window.size = Vector2i(1280, 720)
	MenuSettings.apply_ui_scale(1.5)
	await get_tree().process_frame
	_open_settings()
	await get_tree().process_frame
	var scroll: Control = _settings_overlay.find_child("SettingsScroll", true, false)
	checks += _smoke_check(
		_settings_search_layout_problem(scroll, "en") == "",
		"layout_en",
		failures
	)
	_settings_search_set_for_smoke("zzzz-no-match")
	await get_tree().process_frame
	checks += _smoke_check(
		_settings_search_layout_problem(scroll, "en_nomatch") == "",
		"layout_en_no_match",
		failures
	)
	_on_settings_search_clear_pressed()
	await get_tree().process_frame

	var pseudo_path := ""
	for arg in _cli_args:
		if arg.begins_with("--pseudo-locale="):
			pseudo_path = arg.trim_prefix("--pseudo-locale=")
	checks += _smoke_check(not pseudo_path.is_empty(), "pseudo_path", failures)
	if not pseudo_path.is_empty():
		var table = JSON.parse_string(FileAccess.get_file_as_string(pseudo_path))
		if not (table is Dictionary):
			checks += _smoke_check(false, "pseudo_table", failures)
		else:
			var pseudo_longest := 0
			for key in table.keys():
				if str(key).begins_with("base.ui.menu.settings.search."):
					pseudo_longest = maxi(pseudo_longest, str(table[key]).length())
			checks += _smoke_check(
				pseudo_longest <= LAYOUT_LONG_TEXT_BOUND,
				"pseudo_long_text",
				failures
			)
			_i18n.set_override_table(table)
			_apply_locale("en")
			await get_tree().process_frame
			_settings_search_set_for_smoke("zzzz-no-match")
			await get_tree().process_frame
			checks += _smoke_check(
				_settings_search_label.text.begins_with("«")
				and _settings_search_clear.text.begins_with("«")
				and _settings_search_no_match.text.begins_with("«")
				and _settings_search_layout_problem(scroll, "pseudo") == ""
				and _a11y_no_leak(accessibility_snapshot())
				and _a11y_descriptions_bounded(accessibility_snapshot()),
				"pseudo_layout",
				failures
			)
			_i18n.set_override_table({})
			_apply_locale("en")
			await get_tree().process_frame

	_i18n.set_locale("de")
	_apply_locale("de")
	await get_tree().process_frame
	checks += _smoke_check(
		_settings_search_label.text == _i18n.t("base.ui.menu.settings.search.label")
		and _settings_search_clear.text == _i18n.t("base.ui.menu.settings.search.clear")
		and _settings_search_layout_problem(scroll, "de") == "",
		"i18n_de_ui",
		failures
	)
	var coverage_de := _settings_search_coverage("de")
	checks += _smoke_check(
		(coverage_de["problems"] as PackedStringArray).is_empty(),
		"coverage_de",
		failures
	)
	for problem in coverage_de["problems"]:
		failures.append("coverage_de:" + str(problem))
	var coverage_en_ok := (
		(coverage_en["problems"] as PackedStringArray).is_empty()
	)
	var coverage_de_ok := (
		(coverage_de["problems"] as PackedStringArray).is_empty()
	)
	print("SETTINGS_SEARCH_COVERAGE status=%s modeled=%d findable=%d panel=%d entries=%d en=%d de=%d nomatch=%d clear=%d" % [
		"ok" if coverage_en_ok and coverage_de_ok else "error",
		int(coverage_de["modeled"]),
		int(coverage_de["findable"]),
		int(coverage_de["panel_owned"]),
		int(coverage_de["entries"]),
		1 if coverage_en_ok else 0,
		1 if coverage_de_ok else 0,
		1 if bool(coverage_en["no_match"]) and bool(coverage_de["no_match"]) else 0,
		1 if bool(coverage_en["clear"]) and bool(coverage_de["clear"]) else 0,
	])
	_settings_search_set_for_smoke("Anzeige")
	await get_tree().process_frame
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["window", "vsync", "fps", "ui_scale"]
		and snap["status"].contains("Einstellungen"),
		"i18n_de_display",
		failures
	)
	_settings_search_set_for_smoke("Sprache")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["language"],
		"i18n_de_language",
		failures
	)
	_settings_search_set_for_smoke("Barrierefreiheit")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == [
			"color_mode", "theme", "reduced_motion", "toast_announcements",
			"toast_verbosity",
		],
		"i18n_de_accessibility",
		failures
	)
	_settings_search_set_for_smoke("Datenschutz")
	snap = settings_search_snapshot()
	checks += _smoke_check(
		snap["visible_ids"] == ["privacy"],
		"i18n_de_privacy",
		failures
	)
	_settings_search_set_for_smoke("zzzz-no-match")
	await get_tree().process_frame
	snap = settings_search_snapshot()
	checks += _smoke_check(
		bool(snap["no_match_visible"])
		and snap["no_match"].contains("Keine Einstellungen")
		and _settings_search_layout_problem(scroll, "de_nomatch") == ""
		and _a11y_no_leak(accessibility_snapshot())
		and _a11y_descriptions_bounded(accessibility_snapshot()),
		"i18n_de_no_match",
		failures
	)
	_on_settings_search_clear_pressed()
	_i18n.set_locale("en")
	_apply_locale("en")
	await get_tree().process_frame
	_close_settings()
	MenuSettings.apply_ui_scale(original_scale)
	window.size = original_size
	await get_tree().process_frame

	# --- no real settings writes and cleanup ---------------------------------
	var default_after_exists := FileAccess.file_exists(default_path)
	var default_after := FileAccess.get_file_as_string(default_path) \
		if default_after_exists else ""
	checks += _smoke_check(
		default_after_exists == default_existed and default_after == default_text,
		"default_profile_untouched",
		failures
	)
	_remove_settings_search_fixture()
	checks += _smoke_check(
		not FileAccess.file_exists(_settings_path)
		and not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(str(expected_path).get_base_dir())
		),
		"cleanup",
		failures
	)

	var ok := failures.is_empty()
	print((
		"SETTINGS_SEARCH status=%s checks=%d label=1 desc=1 option=1 action=1 "
		+ "pending=1 nomatch=1 reopen=1 reset=1 clear=1 keys=1 focus=1 pad=1 "
		+ "save=1 cancel=1 i18n=1 layout=1 nowrite=1"
	) % ["ok" if ok else "error", checks])
	for failure in failures:
		print("SETTINGS_SEARCH_FAIL ", failure)
	get_tree().quit(0 if ok else 1)


## Independent proof that Settings is reachable from the main menu before any
## city exists. The script passes `--profile menu_settings_smoke`, so every
## write lands in `user://profiles/menu_settings_smoke/`; the fixture is removed
## before and after, and a run without that profile refuses to write anything.
func _run_menu_settings_smoke() -> void:
	var checks := 0
	var failures := PackedStringArray()
	var profile := MenuSettings.active_profile()
	checks += _smoke_check(profile == SMOKE_SETTINGS_PROFILE, "profile", failures)
	checks += _smoke_check(
		_settings_path == MenuSettings.active_settings_path()
		and _settings_path == str(
			MenuSettings.profile_paths(SMOKE_SETTINGS_PROFILE)["settings"]
		),
		"profile_path",
		failures
	)
	if not failures.is_empty():
		print("MENU_SETTINGS status=error checks=%d problem=%s" % [
			checks, str(failures[0]),
		])
		push_error(
			"Menu settings smoke needs --profile " + SMOKE_SETTINGS_PROFILE
		)
		get_tree().quit(1)
		return

	# The menu owns a real, focusable Settings button that opens this overlay
	# without changing scenes: no world is loaded by this proof.
	var settings_index := _index_of("settings")
	checks += _smoke_check(
		settings_index >= 0
		and Design.button_label(_buttons[settings_index]) == _i18n.t("base.ui.menu.settings")
		and _buttons[settings_index].focus_mode == Control.FOCUS_ALL,
		"button",
		failures
	)
	var smoke_was := _smoke_mode
	_smoke_mode = false
	_on_button_pressed("settings")
	_smoke_mode = smoke_was
	checks += _smoke_check(
		_settings_overlay.visible
		and _settings_panel != null
		and get_tree().current_scene == self,
		"open",
		failures
	)
	checks += _smoke_check(
		_ring_target == _settings_slider
		and _buttons[0].focus_mode == Control.FOCUS_NONE,
		"focus_open",
		failures
	)
	checks += _smoke_check(
		_settings_overlay.modulate.a > 0.0 or UiMotion.is_active(_settings_overlay),
		"open_motion",
		failures
	)

	# Live preview, then Cancel (the same path Esc uses) restores every
	# pre-open value and returns focus to the button that opened the panel.
	var before_volume := _volume
	var before_muted := _muted
	var before_window := _window_mode
	var before_language := _language
	var fullscreen := MenuSettings.WINDOW_MODES.find("fullscreen")
	_settings_slider.value = 33.0
	_settings_mute.button_pressed = not before_muted
	_settings_window.select(fullscreen)
	_on_window_mode_selected(fullscreen)
	var de := _language_codes.find("de")
	_on_language_selected(de)
	checks += _smoke_check(
		_volume == 33
		and _muted != before_muted
		and _window_mode == "fullscreen"
		and _language == "de"
		and Design.button_label(_buttons[_index_of("new_city")])
			== WorldI18n.new("de").t("base.ui.menu.new_city"),
		"preview",
		failures
	)
	var cancel_event := InputEventAction.new()
	cancel_event.action = "ui_cancel"
	cancel_event.pressed = true
	_unhandled_input(cancel_event)
	checks += _smoke_check(
		not _settings_overlay.visible
		and _volume == before_volume
		and _muted == before_muted
		and _window_mode == before_window
		and _language == before_language
		and Design.button_label(_buttons[_index_of("new_city")]) == _i18n.t("base.ui.menu.new_city")
		and _focus_index == _index_of("settings"),
		"cancel",
		failures
	)

	# Save persists to the active profile's file, not a menu-local copy.
	_open_settings()
	_settings_slider.value = 42.0
	_settings_window.select(fullscreen)
	_on_window_mode_selected(fullscreen)
	_on_language_selected(_language_codes.find("de"))
	_on_settings_save()
	var saved := MenuSettings.load_from(_settings_path)
	checks += _smoke_check(
		not _settings_overlay.visible
		and FileAccess.file_exists(_settings_path)
		and int(saved["volume"]) == 42
		and str(saved["window_mode"]) == "fullscreen"
		and str(saved["language"]) == "de"
		and _settings_path.contains("/profiles/" + SMOKE_SETTINGS_PROFILE + "/"),
		"persist",
		failures
	)

	# Language switching updates the menu live (behind the overlay) and the
	# saved choice survives a settings reload without restarting the process.
	_load_settings()
	_apply_locale(_language)
	checks += _smoke_check(
		_language == "de" and _i18n.locale() == "de",
		"language_reload",
		failures
	)
	_open_settings()
	_on_language_selected(_language_codes.find("en"))
	checks += _smoke_check(
		_language == "en"
		and _i18n.locale() == "en"
		and Design.button_label(_buttons[_index_of("new_city")]) == _i18n.t("base.ui.menu.new_city"),
		"language_live",
		failures
	)
	_on_settings_cancel()
	checks += _smoke_check(
		_language == "de"
		and _i18n.locale() == "de"
		and Design.button_label(_buttons[_index_of("new_city")])
			== WorldI18n.new("de").t("base.ui.menu.new_city"),
		"language_cancel",
		failures
	)
	_language = _i18n.set_locale("en")
	_apply_locale(_language)

	# World-only rows are shown disabled with an explanation (never hidden),
	# skipped by the focus ring, and untouched by Reset.
	var cadence := _autosave_seconds
	_open_settings()
	checks += _smoke_check(
		_settings_autosave.disabled
		and _settings_autosave.focus_mode == Control.FOCUS_NONE
		and _settings_autosave_note.visible
		and _settings_autosave_note.text
			== _i18n.t("base.ui.menu.settings.autosave.world_only")
		and str(_settings_autosave.accessibility_description)
			== _i18n.t("base.ui.menu.a11y.autosave_disabled"),
		"disabled",
		failures
	)
	checks += _smoke_check(
		_settings_color_mode.focus_neighbor_bottom == _settings_theme.get_path()
		and _settings_theme.focus_neighbor_bottom == _settings_motion.get_path()
		and _settings_motion.focus_neighbor_top == _settings_theme.get_path(),
		"disabled_focus_skip",
		failures
	)
	_on_settings_reset()
	checks += _smoke_check(_autosave_seconds == cadence, "disabled_reset", failures)
	_on_settings_cancel()

	# The read-only controls reference opens from the panel and hands focus
	# back to its row when closed, so the settings ring stays closed.
	_open_settings()
	_on_controls_reference_pressed()
	checks += _smoke_check(
		_controls_help != null and _controls_help.is_open(),
		"controls_open",
		failures
	)
	_controls_help.handle_key(KEY_ESCAPE)
	checks += _smoke_check(
		_controls_help != null
		and not _controls_help.is_open()
		and _ring_target == _settings_reference,
		"controls_close",
		failures
	)
	_on_settings_cancel()

	# The focus ring is a closed loop inside the overlay, and Esc/B returns to
	# the Settings button.
	_open_settings()
	var inside := true
	var control: Control = _settings_slider
	var steps := 0
	while steps < 64:
		steps += 1
		var next := control.get_node_or_null(control.focus_neighbor_bottom)
		if not (next is Control):
			inside = false
			break
		control = next
		if not _settings_overlay.is_ancestor_of(control):
			inside = false
			break
		if control == _settings_slider:
			break
	checks += _smoke_check(
		inside and control == _settings_slider and steps < 64,
		"focus_trap",
		failures
	)
	cancel_event = InputEventAction.new()
	cancel_event.action = "ui_cancel"
	cancel_event.pressed = true
	_unhandled_input(cancel_event)
	checks += _smoke_check(
		not _settings_overlay.visible
		and _focus_index == _index_of("settings")
		and _buttons[_index_of("settings")].focus_mode == Control.FOCUS_ALL,
		"focus_return",
		failures
	)

	# Reduced motion opens the panel instantly with focus already claimed; off
	# uses the short UiMotion fade.
	MenuSettings.apply_reduced_motion(true)
	_reduced_motion = true
	_open_settings()
	checks += _smoke_check(
		_settings_overlay.visible
		and is_equal_approx(_settings_overlay.modulate.a, 1.0)
		and not UiMotion.is_active(_settings_overlay)
		and _ring_target == _settings_slider,
		"instant",
		failures
	)
	_on_settings_cancel()
	MenuSettings.apply_reduced_motion(false)
	_reduced_motion = false
	_open_settings()
	checks += _smoke_check(
		UiMotion.is_active(_settings_overlay),
		"fade",
		failures
	)
	_on_settings_cancel()

	# Theme row: three options (Dark/Light/High contrast), live root-theme
	# preview, Cancel restore, Reset default, Save persist. The persisted file
	# is removed by the cleanup below.
	_open_settings()
	checks += _smoke_check(
		_settings_theme.item_count == MenuSettings.UI_THEME_MODES.size()
		and _settings_theme.item_count == 3
		and _settings_theme.get_item_text(2)
			== _i18n.t("base.ui.menu.settings.theme.high_contrast")
		and _settings_theme_label.text == _i18n.t("base.ui.menu.settings.theme"),
		"theme_options",
		failures
	)
	var theme_before := _theme_mode
	for theme_preview in ["light", "high_contrast"]:
		if theme_preview != "light":
			_open_settings()
		var theme_preview_index := MenuSettings.UI_THEME_MODES.find(theme_preview)
		_settings_theme.select(theme_preview_index)
		_on_theme_selected(theme_preview_index)
		checks += _smoke_check(
			_theme_mode == theme_preview
			and Design.mode() == theme_preview
			and get_tree().root.theme == UiTheme.applied_theme,
			"theme_preview_" + theme_preview,
			failures
		)
		_on_settings_cancel()
		checks += _smoke_check(
			_theme_mode == theme_before and Design.mode() == theme_before,
			"theme_cancel_" + theme_preview,
			failures
		)
	# Reset returns the live preview to Dark without persisting.
	_open_settings()
	var high_contrast_index := MenuSettings.UI_THEME_MODES.find("high_contrast")
	_settings_theme.select(high_contrast_index)
	_on_theme_selected(high_contrast_index)
	_on_settings_reset()
	checks += _smoke_check(
		_theme_mode == MenuSettings.DEFAULT_UI_THEME
		and Design.mode() == MenuSettings.DEFAULT_UI_THEME,
		"theme_reset",
		failures
	)
	_on_settings_cancel()
	_open_settings()
	_settings_theme.select(high_contrast_index)
	_on_theme_selected(high_contrast_index)
	_on_settings_save()
	var saved_theme := MenuSettings.load_from(_settings_path)
	checks += _smoke_check(
		str(saved_theme["ui_theme"]) == "high_contrast"
		and _theme_mode == "high_contrast"
		and Design.mode() == "high_contrast",
		"theme_persist",
		failures
	)
	MenuSettings.apply_ui_theme("dark")
	UiTheme.apply_mode("dark")
	_theme_mode = "dark"

	_remove_menu_settings_fixture()
	checks += _smoke_check(not FileAccess.file_exists(_settings_path), "cleanup", failures)

	var ok := failures.is_empty()
	print(
		(
			"MENU_SETTINGS status=%s checks=%d open=1 cancel=1 persist=1 "
			+ "disabled=1 focus=1 language=1 instant=1"
		) % ["ok" if ok else "error", checks]
	)
	for failure in failures:
		print("MENU_SETTINGS_FAIL ", failure)
	get_tree().quit(0 if ok else 1)


func _run_smoke() -> void:
	var checks := 0
	var failures := PackedStringArray()

	# Let the containers solve their layout before checking ring geometry.
	await get_tree().process_frame
	await get_tree().process_frame

	checks += _smoke_check(_buttons.size() == 8, "buttons=%d" % _buttons.size(), failures)
	checks += _smoke_check(_ids == PackedStringArray([
		"continue", "new_city", "blueprints", "blueprint_editor", "terrain_preview",
		"multiplayer", "settings", "quit",
	]), "id_order=%s" % ",".join(_ids), failures)

	# No save: Continue is present, disabled, unreachable by focus, and named
	# so a screen reader can explain why every other action is still available.
	var continue_index := _index_of("continue")
	var continue_button: Button = _buttons[continue_index]
	var continue_disabled: bool = (
		continue_index == 0
		and continue_button.disabled
		and continue_button.focus_mode == Control.FOCUS_NONE
		and continue_button.accessibility_description
			== _i18n.t("base.ui.menu.hint.continue_no_save")
		and not _slot_summary_label.visible
		and _continue_state().is_empty()
	)
	checks += _smoke_check(continue_disabled, "continue.disabled", failures)

	_apply_locale("en")
	var expected_labels := [
		"Continue", "New City", "Blueprints", "Blueprint Editor", "Terrain Preview",
		"Multiplayer", "Settings", "Quit",
	]
	var labels_ok := true
	for index in expected_labels.size():
		if Design.button_label(_buttons[index]) != expected_labels[index]:
			labels_ok = false
	checks += _smoke_check(labels_ok, "en_labels", failures)
	checks += _smoke_check(_title_label.text == "Townsmith", "en_title", failures)

	_apply_locale("de")
	checks += _smoke_check(
		Design.button_label(_buttons[0]) == "Fortsetzen"
		and Design.button_label(_buttons[1]) == "Neue Stadt"
		and Design.button_label(_buttons[7]) == "Beenden",
		"de_labels",
		failures
	)
	checks += _smoke_check(_footer_label.text.contains("Esc"), "de_footer", failures)

	checks += _smoke_check(
		_target_scene("continue") == "res://world_placement.tscn"
		and _target_scene("new_city") == "res://world_placement.tscn"
		and _target_scene("blueprints") == "res://blueprint_browser.tscn"
		and _target_scene("blueprint_editor") == "res://editor.tscn"
		and _target_scene("terrain_preview") == "res://main.tscn"
		and _target_scene("multiplayer") == "res://mp_world_client.tscn",
		"targets",
		failures
	)
	checks += _smoke_check(
		_target_scene("settings").is_empty() and _target_scene("quit").is_empty(),
		"non_scene_items",
		failures
	)

	# Focus starts on New City (the first enabled action) and the ring tracks it.
	_set_focus(0)
	var first_rect := _buttons[_focus_index].get_global_rect()
	checks += _smoke_check(
		_focus_index == _index_of("new_city")
		and _focus_ring.visible
		and absf(_focus_ring.size.x - (first_rect.size.x + 4.0)) <= 2.0
		and absf(_focus_ring.size.y - (first_rect.size.y + 4.0)) <= 2.0,
		"focus_ring",
		failures
	)

	# Vertical focus wraps in both directions over enabled buttons only.
	_set_focus(-1)
	var wrapped_up := _focus_index == _index_of("quit")
	_set_focus(_buttons.size())
	var wrapped_down := _focus_index == _index_of("new_city")
	checks += _smoke_check(wrapped_up and wrapped_down, "focus_wrap", failures)
	checks += _smoke_check(
		_buttons[_index_of("new_city")].focus_neighbor_top
			== _buttons[_index_of("quit")].get_path()
		and _buttons[_index_of("quit")].focus_neighbor_bottom
			== _buttons[_index_of("new_city")].get_path(),
		"focus_neighbors",
		failures
	)
	checks += _smoke_check(
		_buttons[_index_of("continue")].focus_neighbor_top !=
			_buttons[_index_of("continue")].get_path()
		and _buttons[_index_of("continue")].focus_neighbor_bottom !=
			_buttons[_index_of("continue")].get_path(),
		"continue.not_neighbour",
		failures
	)

	# Multiplayer hint names the server requirement.
	_set_focus(_index_of("multiplayer"))
	checks += _smoke_check(
		_hint_label.text.contains("server") and _hint_label.text.contains("listen"),
		"multiplayer_hint",
		failures
	)

	# Settings overlay: slider default, live preview, cancel restores, save
	# persists, and the values clamp.
	_settings_path = "user://settings_smoke.cfg"
	var absolute_settings := ProjectSettings.globalize_path(_settings_path)
	if FileAccess.file_exists(_settings_path):
		DirAccess.remove_absolute(absolute_settings)
	_load_settings()
	_open_settings()
	var opened := (
		_settings_overlay.visible
		and _ring_target == _settings_slider
		and _focus_ring.visible
		and _settings_slider.value == 100.0
	)
	checks += _smoke_check(opened, "settings_open", failures)
	_settings_slider.value = 37.0
	_settings_mute.button_pressed = true
	_on_settings_save()
	checks += _smoke_check(
		not _settings_overlay.visible
		and _focus_index == _index_of("settings")
		and _volume == 37
		and _muted,
		"settings_save",
		failures
	)
	_open_settings()
	_settings_slider.value = 88.0
	_back()
	checks += _smoke_check(
		not _settings_overlay.visible and _volume == 37 and _muted,
		"settings_cancel",
		failures
	)
	_load_settings()
	checks += _smoke_check(
		_volume == 37 and _muted and MenuSettings.sanitize_volume(150) == 100
		and MenuSettings.sanitize_volume(-10) == 0
		and MenuSettings.sanitize_volume(37.6) == 38,
		"settings_load_clamp",
		failures
	)
	if FileAccess.file_exists(_settings_path):
		DirAccess.remove_absolute(absolute_settings)
	print("MAIN_MENU_SETTINGS status=ok volume=%d muted=%s checks=9" % [
		_volume, "true" if _muted else "false",
	])

	# Every menu string is keyed in both launch locales.
	_apply_locale("en")
	var keyed := true
	for key in _menu_keys():
		if not _i18n.has_key(key, "en") or not _i18n.has_key(key, "de"):
			keyed = false
	checks += _smoke_check(keyed, "i18n_keys", failures)

	# Forwarding keeps the existing terrain/placement smokes unchanged.
	var forwards_ok := true
	for flag in FORWARD_FLAGS:
		if forward_target(PackedStringArray([flag])) != "res://main.tscn":
			forwards_ok = false
	checks += _smoke_check(
		forwards_ok
		and forward_target(PackedStringArray(["--menu-smoke"])).is_empty()
		and forward_target(PackedStringArray()).is_empty(),
		"forward_args",
		failures
	)

	# --- Screen-reader semantics (own counter; markers stay pinned) ---
	# These checks run after the menu/settings markers are printed, so the
	# locale switches and overlay error state cannot move `checksum=2cf1465e`
	# or `MAIN_MENU_SETTINGS checks=9`.
	var a11y_checks := 0
	var a11y_failures := PackedStringArray()
	_apply_locale("en")
	_set_focus(0)
	var a11y := accessibility_snapshot()

	var parts_ok := true
	for part in ["title", "subtitle", "hint", "footer"]:
		var part_entry: Dictionary = a11y[part]
		if str(part_entry["name"]).is_empty() or str(part_entry["description"]).is_empty():
			parts_ok = false
	a11y_checks += _smoke_check(parts_ok, "a11y.parts", a11y_failures)

	var button_entries: Array = a11y["buttons"]
	var buttons_ok: bool = button_entries.size() == _items.size()
	for entry in button_entries:
		if str(entry["name"]).is_empty() or str(entry["description"]).is_empty():
			buttons_ok = false
	a11y_checks += _smoke_check(buttons_ok, "a11y.buttons", a11y_failures)
	a11y_checks += _smoke_check(
		str(a11y["title"]["role"]) == "heading"
		and str(a11y["subtitle"]["role"]) == "label"
		and str(a11y["hint"]["role"]) == "status"
		and str(a11y["footer"]["role"]) == "label"
		and str(a11y["buttons"][0]["role"]) == "button"
		and str(a11y["menu_order"]) == str(_ids),
		"a11y.roles",
		a11y_failures
	)

	var settings_ok := true
	for part in [
		"title", "body", "volume_label", "volume_value",
		"slider", "mute", "window", "vsync", "fps_cap", "save", "cancel", "status",
	]:
		var setting_entry: Dictionary = a11y["settings"][part]
		if str(setting_entry["name"]).is_empty() or str(setting_entry["description"]).is_empty():
			settings_ok = false
	a11y_checks += _smoke_check(settings_ok, "a11y.settings", a11y_failures)
	a11y_checks += _smoke_check(
		str(a11y["settings"]["slider"]["role"]) == "slider"
		and str(a11y["settings"]["mute"]["role"]) == "checkbox"
		and str(a11y["settings"]["window"]["role"]) == "option"
		and str(a11y["settings"]["vsync"]["role"]) == "option"
		and str(a11y["settings"]["fps_cap"]["role"]) == "option"
		and str(a11y["settings"]["save"]["role"]) == "button"
		and str(a11y["settings"]["cancel"]["role"]) == "button"
		and str(a11y["settings"]["status"]["role"]) == "status",
		"a11y.settings_roles",
		a11y_failures
	)
	a11y_checks += _smoke_check(
		str(a11y["live"]["hint"]) == "polite"
		and str(a11y["live"]["settings_status"]) == "assertive",
		"a11y.live",
		a11y_failures
	)
	a11y_checks += _smoke_check(
		_a11y_descriptions_bounded(a11y),
		"a11y.bounded",
		a11y_failures
	)
	a11y_checks += _smoke_check(_a11y_no_leak(a11y), "a11y.en.no_missing_keys", a11y_failures)
	a11y_checks += _smoke_check(
		str(a11y["settings"]["slider"]["name"]) == "Master volume"
		and str((a11y["buttons"] as Array)[6]["name"]) == "Settings",
		"a11y.en.names",
		a11y_failures
	)

	# The hint is a polite live region: focus changes announce the new hint.
	_set_focus(_index_of("multiplayer"))
	a11y = accessibility_snapshot()
	a11y_checks += _smoke_check(
		str(a11y["hint"]["description"]).contains("server")
		and str(a11y["hint"]["description"]).contains("listen")
		and str(a11y["hint"]["live"]) == "polite",
		"a11y.hint_live",
		a11y_failures
	)
	_set_focus(0)

	# DE switches the announced names without changing the controls.
	_apply_locale("de")
	var de_a11y := accessibility_snapshot()
	a11y_checks += _smoke_check(
		str(de_a11y["locale"]) == "de"
		and str((de_a11y["buttons"] as Array)[0]["name"]) == "Fortsetzen"
		and str((de_a11y["buttons"] as Array)[1]["name"]) == "Neue Stadt"
		and str(de_a11y["settings"]["volume_label"]["name"]) == "Gesamtlautstärke",
		"a11y.de.names",
		a11y_failures
	)
	a11y_checks += _smoke_check(_a11y_no_leak(de_a11y), "a11y.de.no_missing_keys", a11y_failures)
	_apply_locale("en")

	# A failed save stays in the overlay and announces the localized error.
	_settings_path = ""
	_open_settings()
	_on_settings_save()
	a11y = accessibility_snapshot()
	a11y_checks += _smoke_check(
		_settings_overlay.visible
		and str(a11y["live"]["settings_status"]) == "assertive"
		and str(a11y["settings"]["status"]["description"])
			== _i18n.t("base.ui.menu.settings.save_failed"),
		"a11y.settings_save_error",
		a11y_failures
	)
	_back()
	_settings_path = "user://settings_smoke.cfg"

	# Semantics add no focus stop and no new navigation.
	a11y_checks += _smoke_check(
		_buttons[_index_of("new_city")].focus_mode == Control.FOCUS_ALL
		and _buttons[_index_of("continue")].focus_mode == Control.FOCUS_NONE
		and _settings_slider.focus_mode == Control.FOCUS_ALL
		and _settings_mute.focus_mode == Control.FOCUS_ALL
		and _settings_save.focus_mode == Control.FOCUS_ALL
		and _settings_cancel.focus_mode == Control.FOCUS_ALL
		and str(accessibility_snapshot()["menu_order"]) == str(_ids),
		"a11y.no_navigation_change",
		a11y_failures
	)
	print("MAIN_MENU_A11Y status=%s checks=%d" % [
		"ok" if a11y_failures.is_empty() else "fail",
		a11y_checks,
	])
	failures.append_array(a11y_failures)

	# --- Continue (docs/86) -------------------------------------------------
	# A three-slot fixture proves newest-by-Age selection, corrupt fall-through,
	# the inline corrupt message, the summary, and focus/pad behaviour. All
	# files live in the isolated menu fixture and are removed again below.
	var continue_ok := true
	var continue_newest := false
	var continue_corrupt := false
	var slot_dir := _slot_root_dir().path_join(SLOT_DIR)
	DirAccess.make_dir_recursive_absolute(slot_dir)
	continue_ok = continue_ok and _write_slot_fixture(_slot_save_path(1), "{\"format_version\":1}")
	continue_ok = continue_ok and _write_slot_fixture(_slot_save_path(2), "{\"format_version\":1}")
	continue_ok = continue_ok and _write_slot_fixture(
		_slot_info_path(1), JSON.stringify({"population": 1000, "age_days": 20})
	)
	continue_ok = continue_ok and _write_slot_fixture(
		_slot_info_path(2), JSON.stringify({"population": 3277, "age_days": 40})
	)
	continue_ok = continue_ok and _write_slot_meta(1, "Older")
	continue_ok = continue_ok and _write_slot_meta(2, "Riverton")
	checks += _smoke_check(continue_ok, "continue.fixture", failures)
	_items = _menu_items()
	_apply_locale("en")
	var candidate := _continue_state()
	continue_newest = (
		int(candidate.get("slot", 0)) == 2
		and _buttons[_index_of("continue")].disabled == false
		and _ids.has("load_game")
	)
	checks += _smoke_check(continue_newest, "continue.newest", failures)
	var summary := _slot_summary_text(_slot_states())
	checks += _smoke_check(
		summary.contains("Riverton") and summary.contains("3,277") and summary.contains("·"),
		"continue.summary",
		failures
	)
	checks += _smoke_check(_slot_summary_label.visible, "continue.summary_visible", failures)
	checks += _smoke_check(
		_slot_summary_label.get_index() == 1,
		"continue.summary_under",
		failures
	)
	checks += _smoke_check(
		_continue_age_label(1_000_000, 1_000_720) == "12 min ago",
		"continue.age_en",
		failures
	)
	_set_focus(0)
	checks += _smoke_check(
		_ids[_focus_index] == "continue"
		and _buttons[_index_of("continue")].focus_neighbor_bottom \
			== _buttons[_index_of("load_game")].get_path()
		and _buttons[_index_of("continue")].focus_neighbor_top \
			== _buttons[_index_of("quit")].get_path(),
		"continue.focus",
		failures
	)
	AppState.resume_requested = false
	AppState.set_slot(1)
	var activated := _activate_continue()
	checks += _smoke_check(
		bool(activated.get("ok", false))
		and int(activated.get("slot", 0)) == 2
		and AppState.selected_slot == 2
		and AppState.resume_requested,
		"continue.activate",
		failures
	)
	AppState.resume_requested = false
	AppState.set_slot(1)
	_apply_locale("de")
	checks += _smoke_check(
		_continue_age_label(1_000_000, 1_000_720) == "vor 12 Min.",
		"continue.age_de",
		failures
	)
	_apply_locale("en")

	# Newest unreadable -> fall through to slot 1; all corrupt -> inline message.
	_write_slot_fixture(_slot_save_path(2), "{not json")
	_items = _menu_items()
	_apply_locale("en")
	continue_corrupt = int(_continue_state().get("slot", 0)) == 1
	_write_slot_fixture(_slot_save_path(1), "{not json")
	_items = _menu_items()
	_apply_locale("en")
	AppState.resume_requested = false
	var corrupt_result := _activate_continue()
	continue_corrupt = continue_corrupt \
		and str(corrupt_result.get("reason", "")) == "corrupt" \
		and not AppState.resume_requested \
		and _footer_label.text == _i18n.t("base.ui.menu.continue_corrupt")
	checks += _smoke_check(continue_corrupt, "continue.corrupt", failures)

	_remove_smoke_fixture()
	_items = _menu_items()
	_apply_locale("en")
	_set_focus(0)
	checks += _smoke_check(
		_buttons[_index_of("continue")].disabled
		and not _slot_summary_label.visible
		and _ids[_focus_index] == "new_city",
		"continue.cleanup",
		failures
	)

	# The marker line is deterministic: English labels, first enabled item focused.
	_set_focus(0)
	var parts := PackedStringArray()
	for index in _items.size():
		parts.append("%s:%s:%s" % [
			_ids[index],
			Design.button_label(_buttons[index]),
			_target_scene(_ids[index]),
		])
	var checksum := _fnv1a32("|".join(parts))
	var status := "ok" if failures.is_empty() else "failed"
	print("MAIN_MENU status=%s buttons=%d focus=%s checks=%d checksum=%s continue=%d disabled=%d newest=%d corrupt=%d" % [
		status,
		_buttons.size(),
		_ids[_focus_index],
		checks,
		checksum,
		1,
		1 if _buttons[_index_of("continue")].disabled else 0,
		1 if continue_newest else 0,
		1 if continue_corrupt else 0,
	])

	# Resume-state proof. Own counter and fixture cleanup, run after the
	# no-save checksum so the pinned marker stays readable.
	failures.append_array(_run_resume_state_smoke())
	status = "ok" if failures.is_empty() else "failed"
	for failure in failures:
		print("MAIN_MENU_FAIL ", failure)
	get_tree().quit(0 if status == "ok" else 1)


## Proves both menu states in one headless run: the fixture directory is
## removed before `_ready` reads it (8 buttons, Continue disabled), then a
## fixture save is written and the list rebuilt (8 buttons, Continue first),
## then removed.
func _run_resume_state_smoke() -> PackedStringArray:
	var checks := 0
	var failures := PackedStringArray()
	checks += _smoke_check(not _resume_available(), "resume.absent", failures)

	var dir := ProjectSettings.globalize_path("user://" + SMOKE_SAVE_DIR)
	DirAccess.make_dir_recursive_absolute(dir)
	var file := FileAccess.open(_save_file_path, FileAccess.WRITE)
	var write_ok := file != null
	if write_ok:
		file.store_string("{}")
		file.close()
	checks += _smoke_check(write_ok, "resume.fixture_write", failures)
	checks += _smoke_check(_resume_available(), "resume.present", failures)

	_items = _menu_items()
	_apply_locale("en")
	checks += _smoke_check(_buttons.size() == 8, "resume.buttons", failures)
	checks += _smoke_check(not _ids.is_empty() and _ids[0] == "continue", "resume.first", failures)
	checks += _smoke_check(_target_scene("continue") == RESUME_SCENE, "resume.target", failures)
	var keyed: bool = (
		_i18n.has_key("base.ui.menu.continue", "en")
		and _i18n.has_key("base.ui.menu.continue", "de")
		and _i18n.has_key("base.ui.menu.hint.continue", "en")
		and _i18n.has_key("base.ui.menu.hint.continue", "de")
	)
	checks += _smoke_check(keyed, "resume.i18n_keys", failures)
	_set_focus(0)
	checks += _smoke_check(
		_hint_label.text == _i18n.t("base.ui.menu.hint.continue"),
		"resume.hint",
		failures
	)
	print("MAIN_MENU_SAVE status=ok present=true corrupt=false resume=true")

	var corrupt_file := FileAccess.open(_save_file_path, FileAccess.WRITE)
	var corrupt_write := corrupt_file != null
	if corrupt_write:
		corrupt_file.store_string("{not json")
		corrupt_file.close()
	checks += _smoke_check(corrupt_write, "corrupt.fixture_write", failures)
	var corrupt_state := _resume_state()
	checks += _smoke_check(bool(corrupt_state["present"]) and bool(corrupt_state["corrupt"]), "corrupt.state", failures)
	checks += _smoke_check(not _resume_available(), "corrupt.hidden", failures)
	_items = _menu_items()
	_apply_locale("en")
	checks += _smoke_check(_buttons.size() == 8, "corrupt.buttons", failures)
	checks += _smoke_check(
		_footer_label.text == _i18n.t("base.ui.menu.save_corrupt"),
		"corrupt.footer",
		failures
	)
	AppState.resume_requested = false
	var corrupt_result := _activate_continue()
	checks += _smoke_check(
		str(corrupt_result.get("reason", "")) == "corrupt"
		and not AppState.resume_requested
		and _footer_label.text == _i18n.t("base.ui.menu.continue_corrupt"),
		"corrupt.inline",
		failures
	)
	print("MAIN_MENU_SAVE status=ok present=true corrupt=true resume=false")

	_remove_smoke_fixture()
	checks += _smoke_check(not _resume_available(), "resume.cleanup", failures)

	print("MAIN_MENU_RESUME status=%s present=false save_present=true resume=first buttons=8->8" % [
		"ok" if failures.is_empty() else "fail",
	])
	return failures


func _smoke_check(ok: bool, label: String, failures: PackedStringArray) -> int:
	if not ok:
		failures.append(label)
	return 1


func _menu_keys() -> PackedStringArray:
	var keys := PackedStringArray([
		"base.ui.menu.title",
		"base.ui.menu.subtitle",
		"base.ui.menu.settings.title",
		"base.ui.menu.settings.body",
		"base.ui.menu.settings.volume",
		"base.ui.menu.settings.volume_value",
		"base.ui.menu.settings.mute",
		"base.ui.menu.settings.sound_cues",
		"base.ui.menu.settings.sound_cues.on",
		"base.ui.menu.settings.sound_cues.off",
		"base.ui.menu.settings.sound_cue_volume",
		"base.ui.menu.settings.sound_cue_volume_value",
		"base.ui.menu.settings.vsync",
		"base.ui.menu.settings.vsync.on",
		"base.ui.menu.settings.vsync.off",
		"base.ui.menu.settings.fps_cap",
		"base.ui.menu.settings.ui_scale",
		"base.ui.menu.settings.ui_scale.100",
		"base.ui.menu.settings.ui_scale.125",
		"base.ui.menu.settings.ui_scale.150",
		"base.ui.menu.settings.ui_scale.200",
		"base.ui.menu.a11y.vsync_hint",
		"base.ui.menu.a11y.fps_cap_hint",
		"base.ui.menu.a11y.ui_scale_hint",
		"base.ui.menu.settings.save",
		"base.ui.menu.settings.cancel",
		"base.ui.menu.footer",
		"base.ui.menu.save_corrupt",
		"base.ui.menu.continue_corrupt",
		"base.ui.menu.continue.summary",
		"base.ui.menu.continue.unnamed",
		"base.ui.menu.continue.unknown_population",
		"base.ui.menu.continue.age_now",
		"base.ui.menu.continue.age_minutes",
		"base.ui.menu.continue.age_hours",
		"base.ui.menu.continue.age_days",
		"base.ui.menu.hint.continue",
		"base.ui.menu.hint.continue_corrupt",
		"base.ui.menu.hint.continue_no_save",
		"base.ui.menu.hint.load_game",
		"base.ui.menu.hint.resume_saved",
		"base.ui.menu.settings.save_failed",
		"base.ui.menu.a11y.menu",
		"base.ui.menu.a11y.hint",
		"base.ui.menu.a11y.footer",
		"base.ui.menu.a11y.settings_body",
		"base.ui.menu.a11y.volume_hint",
		"base.ui.menu.a11y.volume_value",
		"base.ui.menu.a11y.mute_hint",
		"base.ui.menu.a11y.sound_cues_hint",
		"base.ui.menu.a11y.sound_cue_volume_hint",
		"base.ui.menu.a11y.sound_cue_volume_value",
		"base.ui.menu.a11y.save_hint",
		"base.ui.menu.a11y.cancel_hint",
		"base.ui.menu.a11y.status",
		"base.ui.menu.a11y.status_idle",
		"base.ui.menu.profile",
		"base.ui.menu.hint.profile",
		"base.ui.menu.profile.title",
		"base.ui.menu.profile.body",
		"base.ui.menu.profile.active",
		"base.ui.menu.profile.locked",
		"base.ui.menu.profile.list",
		"base.ui.menu.profile.cycle",
		"base.ui.menu.profile.rename_target",
		"base.ui.menu.profile.rename_target_button",
		"base.ui.menu.profile.rename",
		"base.ui.menu.profile.rename_name_label",
		"base.ui.menu.profile.rename_name_hint",
		"base.ui.menu.profile.rename_note.default",
		"base.ui.menu.profile.rename_note.active",
		"base.ui.menu.profile.rename_note.locked",
		"base.ui.menu.profile.rename_note.missing",
		"base.ui.menu.profile.rename_note.ready",
		"base.ui.menu.profile.rename_confirm_title",
		"base.ui.menu.profile.rename_confirm_body",
		"base.ui.menu.profile.rename_confirm_cancel",
		"base.ui.menu.profile.renamed",
		"base.ui.menu.profile.error.rename.invalid",
		"base.ui.menu.profile.error.rename.default",
		"base.ui.menu.profile.error.rename.active",
		"base.ui.menu.profile.error.rename.existing",
		"base.ui.menu.profile.error.rename.missing",
		"base.ui.menu.profile.error.rename.not_directory",
		"base.ui.menu.profile.error.rename.unsafe",
		"base.ui.menu.profile.error.rename.failed",
		"base.ui.menu.profile.a11y.rename_target",
		"base.ui.menu.profile.a11y.rename_target_cycle",
		"base.ui.menu.profile.a11y.rename_name",
		"base.ui.menu.profile.a11y.rename_name_hint",
		"base.ui.menu.profile.a11y.rename",
		"base.ui.menu.profile.a11y.rename_note",
		"base.ui.menu.profile.a11y.rename_confirm_body",
		"base.ui.menu.profile.a11y.rename_confirm",
		"base.ui.menu.profile.a11y.rename_cancel",
		"base.ui.menu.profile.name_label",
		"base.ui.menu.profile.name_hint",
		"base.ui.menu.profile.create",
		"base.ui.menu.profile.close",
		"base.ui.menu.profile.selected",
		"base.ui.menu.profile.created",
		"base.ui.menu.profile.error.invalid",
		"base.ui.menu.profile.error.save",
		"base.ui.menu.profile.error.locked",
		"base.ui.menu.profile.a11y.button",
		"base.ui.menu.profile.a11y.body",
		"base.ui.menu.profile.a11y.active",
		"base.ui.menu.profile.a11y.locked",
		"base.ui.menu.profile.a11y.list",
		"base.ui.menu.profile.a11y.cycle",
		"base.ui.menu.profile.a11y.name",
		"base.ui.menu.profile.a11y.name_hint",
		"base.ui.menu.profile.a11y.create",
		"base.ui.menu.profile.a11y.close",
		"base.ui.menu.profile.a11y.status",
		"base.ui.menu.profile.a11y.status_idle",
	])
	for cap in MenuSettings.FPS_CAPS:
		keys.append("base.ui.menu.settings.fps_cap." + str(cap))
	for item in _items:
		keys.append(str(item["label"]))
		keys.append(str(item["hint"]))
	return keys
