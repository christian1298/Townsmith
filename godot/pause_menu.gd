extends CanvasLayer

## In-game pause overlay (M0, docs/94).
##
## A `CanvasLayer` so it stays above the HUD and the dashboard while the scene
## tree is paused. `PROCESS_MODE_ALWAYS` keeps the menu's input alive after
## `get_tree().paused = true`; every other node (including the world scene's
## construction and autosave tick) stops.
##
## The menu owns no game state. "Save Now" calls the callback the world scene
## supplies, so persistence stays in `world_placement.gd`; "Save to slot N"
## cycles the three autosave slots (1→2→3→1) and calls the slot callback with
## the current slot; "Save As…" opens an in-panel dialog that lists the three
## slots, takes a name, and asks before overwriting; "Restart City" opens an
## in-panel confirmation and, on confirm, hands off to the world's campaign
## bootstrap (docs/94 §38) rather than rebuilding state here; "Main Menu"
## unpauses before changing scenes; "Quit" closes the game. Focus wraps
## through the nine buttons and then the settings rows (master volume, autosave,
## mute, edge scroll, and zoom to cursor), and Up/Down, Left/Right on value rows,
## Enter/A, Esc/B work on keyboard and gamepad.
##
## **Report a problem** (docs/107) opens the local bundle confirmation: the
## screenshot toggle, the per-bundle save/logs consent for `ask`, and an exact
## inclusion preview. Writing is local only; success reveals the absolute
## folder path in the pause status, failure keeps the dialog open with copy.
##
## The Save As dialog is a third modal focus surface: three slot rows, a name
## field, Save, and Cancel. Activating an occupied slot's Save asks for an
## overwrite confirmation first (Cancel is the safe default). Cancel and Esc
## write nothing and return focus to the Save As row; the world still owns the
## save file, name sidecar, and thumbnail through callbacks.
##
## The restart confirmation is a second modal focus surface inside the same
## overlay: it starts on Cancel, consumes every key while open, and Esc/B
## returns to the Restart City row. Cancel never touches the city; confirm
## closes the overlay and lets the world replace the scene, so a loaded slot
## file is left intact until the next autosave or manual save.
##
## New City is its own confirmation with the same safe default. It exists so a
## player can start a fresh city from inside a world without quitting the app:
## confirm arms the one-shot `AppState.new_city_requested` hand-off on the
## default slot and reloads `world_placement.tscn` through the world callback,
## so the fresh city runs the same first-hour guide and intro as Main Menu ->
## New City. Nothing is saved, and a cancel leaves every file untouched.
##
## **Notifications** is a modal history panel inside the same overlay
## (docs/102, docs/100 B-126). It lists the bounded in-memory toast history the
## world records, newest first, with severity, message, and age. Two focusable
## filter controls cycle the category (All + the five authoritative categories)
## and severity (All + info/warning/error); a focusable search field filters
## live over localized message/category/severity/anchor copy plus the raw
## canonical row fields, trimming and matching case-insensitively. Search,
## category, and severity combine with AND, filtering is read-only and
## deterministic, preserves chronological order, and shows a distinct localized
## empty-filter state from the no-history empty state (and a search-specific
## no-match copy when a query is active). The search query is session-only like
## the filters: it survives closing and reopening the panel, never touches the
## save/profile, and is cleared only by its Clear search action. Esc/B always
## closes the panel (the existing convention) rather than clearing the query.
## The list is a `ScrollContainer` with a closed focus ring over the entry rows,
## the filter controls, search, Clear search when enabled, Clear all, and
## Close; Esc/B returns focus to the Notifications row.
## Rows that carry a validated world anchor are actions: Enter/Space/A or a click closes the
## panel and overlay through the normal resume flow, restores gameplay focus,
## and flies the camera to the recorded anchor. Rows without an anchor stay
## visible and focusable but are visually muted, announce a localized reason,
## and never move the camera. A stale row or refused anchor keeps the overlay
## open and pauses consistently with a localized reason. Opening it never
## changes the tree pause state, and the panel is usable because the whole
## overlay runs with `PROCESS_MODE_ALWAYS`. The history itself lives in
## `toast_center.gd`; this menu only reads it.
##
## Audio, autosave, and pointer-camera settings reuse `MenuSettings`: the same
## `user://settings.cfg`, defaults, sanitizing, and save error reporting as the
## front-end shell. Changes apply immediately (Master bus, running-world cadence,
## and the live `MenuSettings` camera flags the world reads each frame) and are
## persisted at most once per discrete change or slider drag end, never per
## frame. The status line stays reserved for failures so a working menu does not
## announce itself on every key press.
##
## Screen-reader semantics: the title, hint, status line, every button, the
## volume slider, autosave, mute, edge scroll, and zoom-to-cursor rows get a
## localized `accessibility_name` and a bounded `accessibility_description`. The
## option descriptions include the current state where it is a toggle. The
## status line is a polite live region.

const UiDirection = preload("res://ui_direction.gd")
const WorldI18n = preload("res://world_i18n.gd")
const CameraPresets = preload("res://camera_presets.gd")
const MenuSettings = preload("res://menu_settings.gd")
const InputBindings = preload("res://input_bindings.gd")
## The shared design system (docs/13 §7). The overlay is a CanvasLayer, so the
## root Window theme does not reach its Controls; this surface applies the
## tokens and component presets explicitly.
const Design = preload("res://ui_theme.gd")
const UiMotion = preload("res://ui_motion.gd")
const UiFocus = preload("res://ui_focus.gd")
const SaveSlots = preload("res://save_slots.gd")
const BugBundle = preload("res://bug_bundle.gd")
const ControlsOverlay = preload("res://controls_overlay.gd")
const ToastCenter = preload("res://toast_center.gd")
const SoundCues = preload("res://sound_cues.gd")

## Subtle open/close spans (docs/102). `UiMotion.duration()` clamps these and
## returns 0.0 under Reduced motion, so the whole overlay lands in one frame.
const OPEN_SECONDS := 0.12
const CLOSE_SECONDS := 0.10
const DIALOG_SECONDS := 0.10

const MAIN_MENU_SCENE := "res://main_menu.tscn"
## Fallback target for New City when the world supplied no reload callback.
const WORLD_SCENE := "res://world_placement.tscn"
const BUTTON_WIDTH := 320.0
const BUTTON_HEIGHT := 44.0
const A11Y_DESCRIPTION_MAX := 160
## Notification history a11y copy stays within 120 characters even when the
## pseudo-locale expands every string (docs/100 B-126, docs/102).
const NOTIFICATION_A11Y_MAX := 120
## "All" choice shared by the notification-history filters.
const NOTIFICATION_FILTER_ALL := "all"
## Deterministic read-only presentation sort modes for the notification history.
const NOTIFICATION_SORT_NEWEST := "newest"
const NOTIFICATION_SORT_OLDEST := "oldest"
const NOTIFICATION_SORT_SEVERITY := "severity"
const NOTIFICATION_SORT_CATEGORY := "category"
const NOTIFICATION_SORT_NAME := "name"
const NOTIFICATION_SORT_ORDER := [
	NOTIFICATION_SORT_NEWEST,
	NOTIFICATION_SORT_OLDEST,
	NOTIFICATION_SORT_SEVERITY,
	NOTIFICATION_SORT_CATEGORY,
	NOTIFICATION_SORT_NAME,
]
const NOTIFICATION_SEVERITY_RANK := {"info": 1, "warning": 2, "error": 3}
## Bounded live search query length in the notification history.
const NOTIFICATION_SEARCH_MAX_LENGTH := 64
## Copy/Export bounds and default destination for the notification history.
const NOTIFICATION_EXPORT_DIR := "user://exports"
const NOTIFICATION_EXPORT_FILENAME := "notifications.tsv"
const NOTIFICATION_EXPORT_MAX_ROWS := 1024
const NOTIFICATION_EXPORT_MAX_BYTES := 1_048_576
## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants).
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1

const BUTTON_IDS := ["resume", "save", "save_as", "notifications", "report", "controls", "reload_packs", "restart", "save_slot", "new_city", "main_menu", "quit"]
## Focus ring order: the action buttons, then volume, autosave, mute, sound
## cues, sound cue volume, edge scroll, zoom to cursor, and the camera-view
## Copy/Export pair.
const FOCUS_IDS := ["resume", "save", "save_as", "notifications", "report", "controls", "reload_packs", "restart", "save_slot", "new_city", "main_menu", "quit", "volume", "autosave", "mute", "sound_cues", "sound_cue_volume", "edge_scroll", "zoom_cursor", "camera_views_copy", "camera_views_export"]
## Restart confirmation ring. Cancel is first so the safe choice owns the
## default focus; wrapping is deterministic in both directions.
const CONFIRM_IDS := ["confirm_cancel", "confirm_restart"]
## Quit-to-main-menu confirmation ring. Cancel is first for the same
## safe-default reason as Restart City.
const QUIT_CONFIRM_IDS := ["quit_cancel", "quit_confirm"]
## New City confirmation ring. Cancel owns the default focus for the same
## safe-default reason as Restart City.
const NEW_CITY_CONFIRM_IDS := ["new_city_cancel", "new_city_confirm"]
## Save As dialog ring: three slot rows, the name field, Save, then Cancel.
const SAVE_AS_IDS := ["slot_1", "slot_2", "slot_3", "name", "save", "cancel"]
## Overwrite confirmation ring. Cancel is first for the same safe-default
## reason as Restart City.
const SAVE_AS_CONFIRM_IDS := ["overwrite_cancel", "overwrite"]
## Save-to-slot cycles the same three numbered slots as the world autosave.
const SAVE_SLOT_COUNT := 3
## One key press moves the master volume or sound cue volume by this many whole points.
const VOLUME_KEY_STEP := 5
const SOUND_CUE_VOLUME_KEY_STEP := 5
const MASTER_BUS := "Master"

var _i18n
var _save_callback := Callable()
var _save_slot_callback := Callable()
var _save_as_callback := Callable()
var _slot_states_callback := Callable()
var _restart_callback := Callable()
## New City hand-off. The menu owns the one-shot `AppState` flag and the default
## slot reset; the world callback performs the scene reload (and re-arms its
## first-run onboarding) exactly like Main Menu -> New City.
var _new_city_callback := Callable()
var _new_city_calls := 0
var _quit_callback := Callable()
var _main_menu_callback := Callable()
var _dirty_callback := Callable()
var _reload_callback := Callable()
var _reload_calls := 0
var _reload_pending := false
var _reload_reasons_value: Array = []
var _main_menu_scene := MAIN_MENU_SCENE
var _save_calls := 0
var _save_slot_calls := 0
var _restart_calls := 0
var _quit_calls := 0
var _main_menu_calls := 0
## The slot the next "Save to slot N" press writes; advances after a success.
var _save_slot := 1
var _open := false
var _focus_index := 0

var _root: Control
var _panel: PanelContainer
var _title: Label
var _hint: Label
var _status: Label
var _buttons_box: VBoxContainer
var _buttons: Array[Button] = []
var _focusables: Array[Control] = []
## The main-menu Settings overlay owns display, language, and input settings;
## the pause overlay only has room for audio. This row states that boundary
## instead of silently hiding the destination on keyboard/gamepad users.
var _settings_button: Button
var _settings_note: Label

## Notification history panel. `_notifications_open` is the modal flag the
## input path and the smoke read; `_notifications_focus` indexes the rebuilt
## ring (rows, then Clear all, then Close). The history model is owned by the
## world and injected through `configure()`, so loading a city can clear it
## without rebuilding this menu.
var _notifications_open := false
var _notifications_focus := 0
var _notifications_clears := 0
## Session-only display filters over the read-only history model. Filtering
## never mutates, clears, or reorders stored entries.
var _notification_category_filter := NOTIFICATION_FILTER_ALL
var _notification_severity_filter := NOTIFICATION_FILTER_ALL
## Session-only display sort over the filtered history. Presentation only:
## never mutates, clears, reorders stored entries, or touches any save/wire/ack.
var _notification_sort_mode := NOTIFICATION_SORT_NEWEST
## Live search query (raw field text; trimmed/case-folded only for matching).
## Session-only like the filters: never written to saves or profile files.
var _notification_search := ""
var _notification_search_updating := false
var _notifications_filter_empty := false
var _notifications_root: Control
var _notifications_panel: PanelContainer
var _notifications_title: Label
var _notifications_hint: Label
var _notifications_status: Label
var _notifications_scroll: ScrollContainer
var _notifications_list: VBoxContainer
var _notifications_empty: Label
var _notifications_category_filter_button: Button
var _notifications_severity_filter_button: Button
var _notifications_sort_button: Button
var _notifications_search_edit: LineEdit
var _notifications_search_clear: Button
var _notifications_copy: Button
var _notifications_export: Button
var _notifications_rows: Array[Button] = []
## What each rendered row was built from: text, stamp, and normalized anchor.
## Activation rechecks this snapshot before acting, so a replaced or cleared
## history refuses a stale row instead of flying to the wrong target.
var _notifications_row_entries: Array[Dictionary] = []
var _notifications_clear: Button
var _notifications_close: Button
## Unread badge overlaid on the Notifications entry. Display-only and
## pointer/focus transparent; hidden when the count is 0 or photo mode owns
## the frame (docs/102).
var _notifications_badge: Label
## True while the world's photo mode is active. The pause overlay itself is
## not reachable in photo mode, and the badge explicitly hides even if a
## caller queries or opens the menu programmatically.
var _photo_mode_active := false
var _notifications_focusables: Array[Control] = []
var _notifications_tween: Tween = null
var _notifications_panel_tween: Tween = null
var _toast_center = null
var _notification_clock := Callable()
## Copy/Export state for the visible notification rows. Test hooks can point
## exports at an isolated directory or tighten limits; nothing here writes the
## save, settings, or profile acknowledgement files.
var _notification_copy_requests := 0
var _notification_export_requests := 0
var _notification_last_copied_text := ""
var _notification_last_copy_result: Dictionary = {}
var _notification_last_exported_text := ""
var _notification_last_export_path := ""
var _notification_last_export_result: Dictionary = {}
var _notification_export_dir := ""
var _notification_export_max_rows := NOTIFICATION_EXPORT_MAX_ROWS
var _notification_export_max_bytes := NOTIFICATION_EXPORT_MAX_BYTES
var _notification_last_announcement_kind := ""
## World hook invoked after an actionable row closes the panel and resumes the
## game. It receives the stored anchor dictionary; an absent world or a stub
## menu simply closes without moving anything.
var _notification_focus_callback := Callable()

## Read-only controls reference (docs/102 §2.2). It is a modal inside the same
## overlay, owns its own scroll/focus surface, and never changes the pause
## state. Closing it returns focus to the `controls` row.
var _controls = null

## Restart confirmation. `_confirm_open` is the modal flag the input path and
## the smoke read; `_confirm_focus` indexes `CONFIRM_IDS`.
var _confirm_open := false
var _confirm_focus := 0
var _confirm_root: Control
var _confirm_panel: PanelContainer
var _confirm_title: Label
var _confirm_body: Label
var _confirm_buttons: Array[Button] = []

## Quit-to-main-menu confirmation. A separate modal surface from Restart City
## so each dialog owns its copy and its own return row. `_quit_dirty` is
## snapshotted when the dialog opens, so the copy cannot change underneath the
## player while they are deciding.
var _quit_confirm_open := false
var _quit_confirm_focus := 0
var _quit_dirty := false
var _quit_root: Control
var _quit_panel: PanelContainer
var _quit_title: Label
var _quit_body: Label
var _quit_buttons: Array[Button] = []

## New City confirmation. Its own modal surface so the copy, the safe default,
## and the return row (`new_city`) stay independent of Restart City.
var _new_city_confirm_open := false
var _new_city_confirm_focus := 0
var _new_city_root: Control
var _new_city_panel: PanelContainer
var _new_city_title: Label
var _new_city_body: Label
var _new_city_buttons: Array[Button] = []

## Save As dialog. `_save_as_open` is the modal flag the input path and the
## smoke read; `_save_as_confirm` is the overwrite step inside it.
var _save_as_open := false
var _save_as_confirm := false
var _save_as_selected := 1
var _save_as_focus := 0
var _save_as_confirm_focus := 0
var _save_as_calls := 0
var _save_as_states: Array = []
var _save_as_root: Control
var _save_as_panel: PanelContainer
var _save_as_title: Label
var _save_as_hint: Label
var _save_as_rows: Array[Button] = []
var _save_as_name_label: Label
var _save_as_name: LineEdit
var _save_as_status: Label
var _save_as_save: Button
var _save_as_cancel: Button
var _save_as_focusables: Array[Control] = []
var _save_as_confirm_panel: VBoxContainer
var _save_as_confirm_title: Label
var _save_as_confirm_body: Label
var _save_as_confirm_buttons: Array[Button] = []

## Bug-report bundle modal (docs/107). `_report_open` blocks the main ring;
## `_report_focus` indexes the four controls. The bundle writer is a plain
## `RefCounted`, and the world supplies tick/day/save through `_report_callback`.
var _report_open := false
var _report_focus := 0
var _report_writes := 0
var _report_failures := 0
var _report_last_path := ""
var _report_root := ""
var _report_callback := Callable()
var _report_root_panel: Control
var _report_panel: PanelContainer
var _report_title: Label
var _report_hint: Label
var _report_preview: Label
var _report_privacy: Label
var _report_status: Label
var _report_screenshot_toggle: CheckButton
var _report_consent_toggle: CheckButton
var _report_copy: Button
var _report_export: Button
var _report_write: Button
var _report_cancel: Button
var _report_last_copy: Dictionary = {}
var _report_last_export: Dictionary = {}
var _report_focusables: Array[Control] = []
var _report_tween: Tween = null
var _report_panel_tween: Tween = null

var _settings_panel: VBoxContainer
var _settings_label: Label
var _volume_label: Label
var _volume_value: Label
var _volume_slider: HSlider
var _autosave_label: Label
var _autosave_option: OptionButton
var _mute_toggle: CheckButton
var _sound_cues_label: Label
var _sound_cues_option: OptionButton
var _sound_cue_volume_label: Label
var _sound_cue_volume_value: Label
var _sound_cue_volume_slider: HSlider
var _sound_cues_node
var _edge_scroll_label: Label
var _edge_scroll_option: OptionButton
var _zoom_cursor_label: Label
var _zoom_cursor_option: OptionButton
## Camera-view Copy/Export pair (docs/102). The world supplies the active
## slot's four views through `_camera_views_callback`; the pause menu only
## formats the read-only TSV and writes it through `CameraPresets`.
var _camera_views_copy: Button
var _camera_views_export: Button
var _camera_views_status: Label
var _camera_views_callback := Callable()
## Headless test hook for the clipboard; empty uses the DisplayServer path.
var _clipboard_writer := Callable()
var _camera_views_last_copy: Dictionary = {}
var _camera_views_last_export: Dictionary = {}
var _reload_panel: VBoxContainer
var _reload_reason_labels: Array[Label] = []

## Absolute persistence target; the smoke points this at an isolated file so it
## never touches the real `user://settings.cfg`.
var _settings_path: String = MenuSettings.active_settings_path()
var _volume := MenuSettings.DEFAULT_VOLUME
var _muted := MenuSettings.DEFAULT_MUTED
var _sound_cues := MenuSettings.DEFAULT_SOUND_CUES
var _sound_cue_volume := MenuSettings.DEFAULT_SOUND_CUE_VOLUME
## Live cadence mirrored from `MenuSettings`. Changing it applies to the running
## world through the shared signal and persists with the other pause settings.
var _autosave_seconds := MenuSettings.DEFAULT_AUTOSAVE_SECONDS
## Live pointer-camera flags mirrored from `MenuSettings`; the world reads the
## shared statics each frame, so a toggle applies when the player resumes.
var _camera_edge_scroll := MenuSettings.DEFAULT_CAMERA_EDGE_SCROLL
var _camera_zoom_to_cursor := MenuSettings.DEFAULT_CAMERA_ZOOM_TO_CURSOR
var _settings_dirty := false
var _settings_saves := 0
var _settings_save_failures := 0
var _updating_settings_ui := false

## Transitions owned by this overlay. Kept so a reopen cancels an in-flight
## close (and vice versa) instead of leaving the root at a partial alpha.
var _open_tween: Tween = null
var _panel_tween: Tween = null
var _close_tween: Tween = null
var _dialog_tween: Tween = null
var _dialog_panel_tween: Tween = null
var _quit_tween: Tween = null
var _quit_panel_tween: Tween = null
var _new_city_tween: Tween = null
var _new_city_panel_tween: Tween = null
var _save_as_tween: Tween = null
var _save_as_panel_tween: Tween = null


func _ready() -> void:
	InputBindings.ensure_gamepad_bindings()
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 90
	# Share the world's single sound node when the overlay is owned by a world
	# scene (one node/player per world); standalone menu smokes create one.
	var parent_node := get_parent()
	var shared_sound = parent_node.get_node_or_null("SoundCues") if parent_node != null else null
	if shared_sound != null:
		_sound_cues_node = shared_sound
	elif get_node_or_null("SoundCues") == null:
		_sound_cues_node = SoundCues.new()
		_sound_cues_node.name = "SoundCues"
		add_child(_sound_cues_node)
	else:
		_sound_cues_node = get_node("SoundCues")
	_i18n = WorldI18n.new() if _i18n == null else _i18n
	if _report_root.is_empty():
		_report_root = BugBundle.default_root()
	_build_ui()
	_apply_labels()
	_apply_direction()
	_root.visible = false
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)


# --- Live theme roles -------------------------------------------------------
## The overlay is a CanvasLayer, outside the root theme's Control chain, so
## every hand-applied token records its semantic role here and is re-resolved
## after a live Dark/Light/High contrast switch (docs/13 §7.1, docs/102 §4).
## Visual only: no text, layout, focus, or behavior changes.

## Re-resolve every recorded role from the active theme mode.
func apply_theme() -> void:
	Design.replay_roles(self)


## Apply a palette token and remember it for replay.
func _theme_color(control: Control, item: StringName, role: String) -> void:
	Design.set_color_role(control, item, role)


## Apply a translucent palette token (selection fills, scrims).
func _theme_color_alpha(control: Control, item: StringName, role: String, alpha: float) -> void:
	var key := "alpha:%s:%s:%.2f" % [item, role, alpha]
	Design.set_refresh_role(control, key, func() -> void:
		control.add_theme_color_override(item, Color(Design.token(role), alpha))
	)
	control.add_theme_color_override(item, Color(Design.token(role), alpha))


## Re-fill a ColorRect scrim from the active background token.
func _theme_dim(rect: ColorRect, alpha: float) -> void:
	var key := "dim:%.2f" % alpha
	Design.set_refresh_role(rect, key, func() -> void: rect.color = Color(Design.bg(), alpha))
	rect.color = Color(Design.bg(), alpha)


## One stylebox from palette roles; an empty border role means transparent.
func _box_style(
	fill_role: String,
	border_role: String = "",
	border_width: int = 0,
	radius: int = Design.RADIUS_SMALL,
	margins: Vector4 = Design.BUTTON_MARGINS,
	fill_alpha: float = 1.0
) -> StyleBoxFlat:
	var fill := Design.token(fill_role) if not fill_role.is_empty() else Color.TRANSPARENT
	fill.a *= fill_alpha
	var border := Design.token(border_role) if not border_role.is_empty() else Color.TRANSPARENT
	return Design.box(fill, border, border_width, radius, margins)


## Mirror/unmirror the pause root and every nested modal (notifications,
## controls, save-as, report) for the active locale (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _root != null and is_instance_valid(_root):
		UiDirection.apply_root(_root, direction)
		if _notifications_root != null and is_instance_valid(_notifications_root):
			UiDirection.apply_root(_notifications_root, direction)
		if _report_root_panel != null and is_instance_valid(_report_root_panel):
			UiDirection.apply_root(_report_root_panel, direction)


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


## Wire the world-owned save hook and the scene/callback targets. Called by the
## world scene after the menu is added to the tree; the smoke passes stubs so
## it never writes a save or changes scenes.
func configure(
	p_i18n = null,
	p_save_callback := Callable(),
	p_main_menu_scene := MAIN_MENU_SCENE,
	p_quit_callback := Callable(),
	p_save_slot_callback := Callable(),
	p_restart_callback := Callable(),
	p_save_as_callback := Callable(),
	p_slot_states_callback := Callable(),
	p_main_menu_callback := Callable(),
	p_dirty_callback := Callable(),
	p_toast_center = null,
	p_notification_clock := Callable(),
	p_report_callback := Callable(),
	p_notification_focus := Callable(),
	p_reload_callback := Callable(),
	p_new_city_callback := Callable(),
	p_camera_views_callback := Callable()
) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	_save_callback = p_save_callback
	_save_slot_callback = p_save_slot_callback
	_restart_callback = p_restart_callback
	_new_city_callback = p_new_city_callback
	_quit_callback = p_quit_callback
	_save_as_callback = p_save_as_callback
	_slot_states_callback = p_slot_states_callback
	_main_menu_callback = p_main_menu_callback
	_dirty_callback = p_dirty_callback
	_report_callback = p_report_callback
	_reload_callback = p_reload_callback
	if p_camera_views_callback.is_valid():
		_camera_views_callback = p_camera_views_callback
	_reload_pending = false
	# Keep the injected model on a later configure() that omits it (the
	# pause-menu smoke reconfigures stubs without the notifications panel).
	if p_toast_center != null:
		_toast_center = p_toast_center
	if p_notification_clock.is_valid():
		_notification_clock = p_notification_clock
	if p_notification_focus.is_valid():
		_notification_focus_callback = p_notification_focus
	_main_menu_scene = p_main_menu_scene if not p_main_menu_scene.is_empty() else MAIN_MENU_SCENE
	if _root != null:
		_apply_labels()
		_apply_direction()


## Point persistence at another `ConfigFile`. The smoke uses an isolated path;
## an empty path restores the shared default.
func set_settings_path(path: String) -> void:
	_settings_path = path if not path.is_empty() else MenuSettings.active_settings_path()


# --- Design-system chrome ----------------------------------------------------

## Modal surface from the shared tokens, keeping this dialog's existing padding
## (only the fill, border, and radius migrate). The border is a role name so a
## live theme switch re-resolves it.
func _apply_modal_chrome(
	panel: PanelContainer,
	padding: int,
	border_role: String = "border_strong"
) -> void:
	if panel == null:
		return
	Design.set_style_role(panel, &"panel", _modal_style.bind(padding, border_role))


func _modal_style(padding: int, border_role: String) -> StyleBoxFlat:
	var style := Design.modal()
	style.border_color = Design.token(border_role)
	style.set_content_margin_all(padding)
	return style


## One button preset (`primary`, `secondary`, `ghost`, `danger`): surface,
## border, radius, disabled palette, and the 2 px focus ring. The kind is
## recorded so a live theme switch re-applies the matching preset.
func _apply_button_chrome(
	button: Button,
	kind: String = Design.BUTTON_GHOST,
	font_size: int = Design.TYPE_TITLE
) -> void:
	if button == null:
		return
	button.add_theme_font_size_override("font_size", font_size)
	Design.set_refresh_role(button, "button_chrome", _render_button_chrome.bind(button, kind))
	_render_button_chrome(button, kind)


func _render_button_chrome(button: Button, kind: String) -> void:
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


## List-row states for the notification and Save As rows.
func _apply_row_chrome(button: Button, font_size: int = Design.TYPE_BODY) -> void:
	if button == null:
		return
	Design.set_style_role(button, &"normal", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
	Design.set_style_role(button, &"hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(button, &"pressed", func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED))
	Design.set_style_role(button, &"hover_pressed", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(button, &"focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))
	button.add_theme_font_size_override("font_size", font_size)


## Toggle rows (mute, report options) with the shared check colours and ring.
func _apply_toggle_chrome(toggle: BaseButton, font_size: int = Design.TYPE_BODY) -> void:
	if toggle == null:
		return
	Design.set_style_role(toggle, &"normal", _box_style.bind("", "", 0, Design.RADIUS_SMALL, Design.CHECK_MARGINS))
	Design.set_style_role(toggle, &"hover", _box_style.bind("surface_alt", "", 0, Design.RADIUS_SMALL, Design.CHECK_MARGINS, 0.7))
	Design.set_style_role(toggle, &"pressed", _box_style.bind("surface_alt", "", 0, Design.RADIUS_SMALL, Design.CHECK_MARGINS))
	Design.set_style_role(toggle, &"hover_pressed", _box_style.bind("surface_raised", "", 0, Design.RADIUS_SMALL, Design.CHECK_MARGINS))
	Design.set_style_role(toggle, &"disabled", _box_style.bind("", "", 0, Design.RADIUS_SMALL, Design.CHECK_MARGINS))
	Design.set_style_role(toggle, &"focus", func() -> StyleBox: return Design.focus_ring())
	for item in [
		&"font_color", &"font_hover_color", &"font_pressed_color",
		&"font_hover_pressed_color", &"font_focus_color",
	]:
		_theme_color(toggle, item, "text")
	_theme_color(toggle, &"font_disabled_color", "text_faint")
	_theme_color(toggle, &"checkbox_checked_color", "accent")
	_theme_color(toggle, &"checkbox_unchecked_color", "border_strong")
	_theme_color(toggle, &"button_checked_color", "accent")
	_theme_color(toggle, &"button_unchecked_color", "border_strong")
	toggle.add_theme_font_size_override("font_size", font_size)


## Option buttons use the neutral secondary preset.
func _apply_option_chrome(option: OptionButton, font_size: int = Design.TYPE_BODY) -> void:
	if option == null:
		return
	_apply_button_chrome(option, Design.BUTTON_SECONDARY, font_size)


## Slider track and filled area; the grabber keeps the shipped icon.
func _apply_slider_chrome(slider: HSlider) -> void:
	if slider == null:
		return
	var margins := Vector4(0, Design.SPACE_XS, 0, Design.SPACE_XS)
	Design.set_style_role(slider, &"slider", _box_style.bind("surface_alt", "border", 1, Design.RADIUS_SMALL, margins))
	Design.set_style_role(slider, &"grabber_area", _box_style.bind("accent", "", 0, Design.RADIUS_SMALL, margins))
	Design.set_style_role(slider, &"grabber_area_highlight", _box_style.bind("accent_hover", "", 0, Design.RADIUS_SMALL, margins))


## Text-field resting/focus surfaces and caret/selection tones.
func _apply_input_chrome(edit: LineEdit) -> void:
	if edit == null:
		return
	Design.set_style_role(edit, &"normal", func() -> StyleBox: return Design.input())
	Design.set_style_role(edit, &"focus", func() -> StyleBox: return Design.input_focus())
	_theme_color(edit, &"font_color", "text")
	_theme_color(edit, &"font_placeholder_color", "text_faint")
	_theme_color(edit, &"caret_color", "accent")
	_theme_color_alpha(edit, &"selection_color", "accent", 0.35)


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "PauseRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	_theme_dim(dim, 0.62)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Scroll the column on short logical viewports (200% UI scale): at 100%
	# the centre fills the root and the panel stays centred exactly as before.
	var scroll := ScrollContainer.new()
	scroll.name = "PauseScroll"
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	scroll.focus_mode = Control.FOCUS_NONE
	_root.add_child(scroll)
	scroll.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_apply_modal_chrome(_panel, Design.SPACE_XL)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_M)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", Design.TYPE_DISPLAY)
	_theme_color(_title, &"font_color", "text")
	column.add_child(_title)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, Design.SPACE_S)
	column.add_child(gap)

	_buttons_box = VBoxContainer.new()
	_buttons_box.name = "Buttons"
	_buttons_box.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(_buttons_box)

	for index in BUTTON_IDS.size():
		var button := Button.new()
		var button_id := str(BUTTON_IDS[index])
		button.name = "Item_" + button_id
		button.custom_minimum_size = Vector2(BUTTON_WIDTH, BUTTON_HEIGHT)
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.focus_mode = Control.FOCUS_ALL
		# Resume is the lead action; every other entry is a quieter ghost.
		_apply_button_chrome(
			button,
			Design.BUTTON_PRIMARY if button_id == "resume" else Design.BUTTON_GHOST
		)
		button.pressed.connect(_on_button_pressed.bind(button_id))
		button.focus_entered.connect(_on_focus_entered.bind(index))
		_buttons_box.add_child(button)
		_buttons.append(button)

	# Unread badge sits at the right edge of the Notifications entry without
	# changing the localized button label or its closed focus ring.
	var notifications_button: Button = _buttons[BUTTON_IDS.find("notifications")]
	_notifications_badge = Label.new()
	_notifications_badge.name = "UnreadBadge"
	_notifications_badge.visible = false
	_notifications_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notifications_badge.focus_mode = Control.FOCUS_NONE
	_notifications_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notifications_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_notifications_badge.anchor_left = 1.0
	_notifications_badge.anchor_right = 1.0
	_notifications_badge.anchor_top = 0.5
	_notifications_badge.anchor_bottom = 0.5
	_notifications_badge.offset_left = -54.0
	_notifications_badge.offset_right = -10.0
	_notifications_badge.offset_top = -12.0
	_notifications_badge.offset_bottom = 12.0
	_notifications_badge.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_notifications_badge, &"font_color", "accent")
	Design.set_style_role(
		_notifications_badge,
		&"normal",
		func() -> StyleBox: return _box_style(
			"accent", "accent", 1, Design.RADIUS_SMALL,
			Vector4(Design.SPACE_XS, 0, Design.SPACE_XS, 0), 0.16
		)
	)
	notifications_button.add_child(_notifications_badge)

	# The full Settings overlay lives in the front-end shell. The pause menu
	# exposes audio only, so this row is deliberately disabled and explains
	# the destination instead of pretending to open a second copy.
	var settings_row := HBoxContainer.new()
	settings_row.name = "SettingsRow"
	settings_row.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(settings_row)

	_settings_button = Button.new()
	_settings_button.name = "Item_settings"
	_settings_button.custom_minimum_size = Vector2(BUTTON_WIDTH, BUTTON_HEIGHT)
	_settings_button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_apply_button_chrome(_settings_button, Design.BUTTON_GHOST)
	_settings_button.disabled = true
	_settings_button.focus_mode = Control.FOCUS_NONE
	settings_row.add_child(_settings_button)

	_settings_note = Label.new()
	_settings_note.name = "SettingsNote"
	_settings_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_settings_note.custom_minimum_size = Vector2(190.0, 0.0)
	_settings_note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_settings_note.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_settings_note, &"font_color", "text_muted")
	settings_row.add_child(_settings_note)

	_build_settings_row(column)
	_build_reload_panel(column)

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_status, &"font_color", "success")
	_status.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_status)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_hint, &"font_color", "text_muted")
	column.add_child(_hint)

	# The focus ring is the nine buttons plus the volume slider, autosave cadence,
	# mute toggle, sound cues, sound cue volume, edge scroll, and zoom cursor.
	_focusables.clear()
	for button in _buttons:
		_focusables.append(button)
	_focusables.append(_volume_slider)
	_focusables.append(_autosave_option)
	_focusables.append(_mute_toggle)
	_focusables.append(_sound_cues_option)
	_focusables.append(_sound_cue_volume_slider)
	_focusables.append(_edge_scroll_option)
	_focusables.append(_zoom_cursor_option)
	_focusables.append(_camera_views_copy)
	_focusables.append(_camera_views_export)
	for index in _focusables.size():
		var previous := _focusables[(index - 1 + _focusables.size()) % _focusables.size()]
		var next := _focusables[(index + 1) % _focusables.size()]
		_focusables[index].focus_neighbor_top = previous.get_path()
		_focusables[index].focus_neighbor_bottom = next.get_path()
		# Tab and D-pad Left/Right use the same closed ring as Up/Down; the
		# volume row still consumes Left/Right for its own value change.
		_focusables[index].focus_neighbor_left = previous.get_path()
		_focusables[index].focus_neighbor_right = next.get_path()

	_build_confirm_overlay()
	_build_quit_confirm_overlay()
	_build_new_city_confirm_overlay()
	_build_save_as_overlay()
	_build_notifications_overlay()
	_build_report_overlay()
	_build_controls_overlay()

	_root.accessibility_name = _t("base.ui.pause.title", "Paused")


## Bounded reasons list for a refused content reload. Hidden until a failure
## or the dirty-world confirmation needs a line. The status line carries the
## one-sentence summary; this list carries the stable codes/reasons.
func _build_reload_panel(column: VBoxContainer) -> void:
	_reload_panel = VBoxContainer.new()
	_reload_panel.name = "ReloadReasons"
	_reload_panel.add_theme_constant_override("separation", Design.SPACE_XS)
	_reload_panel.visible = false
	column.add_child(_reload_panel)
	for index in 8:
		var label := Label.new()
		label.name = "ReloadReason%d" % index
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		_theme_color(label, &"font_color", "text_muted")
		label.visible = false
		_reload_panel.add_child(label)
		_reload_reason_labels.append(label)


func _build_settings_row(column: VBoxContainer) -> void:
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, Design.SPACE_XS)
	column.add_child(gap)

	_settings_panel = VBoxContainer.new()
	_settings_panel.name = "Settings"
	_settings_panel.add_theme_constant_override("separation", Design.SPACE_XS)
	column.add_child(_settings_panel)

	_settings_label = Label.new()
	_settings_label.name = "SettingsLabel"
	Design.section_label(_settings_label)
	_theme_color(_settings_label, &"font_color", "text_muted")
	_settings_panel.add_child(_settings_label)

	var volume_row := HBoxContainer.new()
	volume_row.name = "VolumeRow"
	volume_row.add_theme_constant_override("separation", Design.SPACE_S)
	_settings_panel.add_child(volume_row)

	_volume_label = Label.new()
	_volume_label.name = "VolumeLabel"
	_volume_label.custom_minimum_size = Vector2(74.0, 0.0)
	_volume_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_volume_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	volume_row.add_child(_volume_label)

	_volume_slider = HSlider.new()
	_volume_slider.name = "VolumeSlider"
	_volume_slider.min_value = float(MenuSettings.MIN_VOLUME)
	_volume_slider.max_value = float(MenuSettings.MAX_VOLUME)
	_volume_slider.step = 1.0
	_volume_slider.value = float(_volume)
	_volume_slider.custom_minimum_size = Vector2(150.0, 18.0)
	_volume_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_volume_slider.focus_mode = Control.FOCUS_ALL
	_apply_slider_chrome(_volume_slider)
	_volume_slider.value_changed.connect(_on_volume_changed)
	_volume_slider.drag_ended.connect(_on_volume_drag_ended)
	_volume_slider.focus_entered.connect(_on_focus_entered.bind(BUTTON_IDS.size()))
	volume_row.add_child(_volume_slider)

	_volume_value = Label.new()
	_volume_value.name = "VolumeValue"
	_volume_value.custom_minimum_size = Vector2(44.0, 0.0)
	_volume_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_volume_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_volume_value.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_volume_value, &"font_color", "text_muted")
	volume_row.add_child(_volume_value)

	var autosave_row := HBoxContainer.new()
	autosave_row.name = "AutosaveRow"
	autosave_row.add_theme_constant_override("separation", Design.SPACE_S)
	_settings_panel.add_child(autosave_row)

	_autosave_label = Label.new()
	_autosave_label.name = "AutosaveLabel"
	_autosave_label.custom_minimum_size = Vector2(74.0, 0.0)
	_autosave_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_autosave_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	autosave_row.add_child(_autosave_label)

	_autosave_option = OptionButton.new()
	_autosave_option.name = "Autosave"
	_autosave_option.focus_mode = Control.FOCUS_ALL
	_autosave_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_option_chrome(_autosave_option)
	for choice in MenuSettings.AUTOSAVE_CHOICES:
		_autosave_option.add_item(
			_t("base.ui.menu.settings.autosave." + str(choice), str(choice))
		)
	_autosave_option.item_selected.connect(_on_autosave_selected)
	_autosave_option.focus_entered.connect(_on_focus_entered.bind(BUTTON_IDS.size() + 1))
	autosave_row.add_child(_autosave_option)

	_mute_toggle = CheckButton.new()
	_mute_toggle.name = "MuteToggle"
	_mute_toggle.focus_mode = Control.FOCUS_ALL
	_apply_toggle_chrome(_mute_toggle)
	_mute_toggle.toggled.connect(_on_mute_toggled)
	_mute_toggle.focus_entered.connect(_on_focus_entered.bind(BUTTON_IDS.size() + 2))
	_settings_panel.add_child(_mute_toggle)

	var sound_cues_row := HBoxContainer.new()
	sound_cues_row.name = "SoundCuesRow"
	sound_cues_row.add_theme_constant_override("separation", Design.SPACE_S)
	_settings_panel.add_child(sound_cues_row)

	_sound_cues_label = Label.new()
	_sound_cues_label.name = "SoundCuesLabel"
	_sound_cues_label.custom_minimum_size = Vector2(74.0, 0.0)
	_sound_cues_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_sound_cues_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	sound_cues_row.add_child(_sound_cues_label)

	_sound_cues_option = OptionButton.new()
	_sound_cues_option.name = "SoundCuesOption"
	_sound_cues_option.focus_mode = Control.FOCUS_ALL
	_sound_cues_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_option_chrome(_sound_cues_option)
	for enabled in [true, false]:
		_sound_cues_option.add_item(_t(
			"base.ui.menu.settings.sound_cues.on"
			if enabled else "base.ui.menu.settings.sound_cues.off",
			"On" if enabled else "Off"
		))
	_sound_cues_option.item_selected.connect(_on_sound_cues_selected)
	_sound_cues_option.focus_entered.connect(
		_on_focus_entered.bind(BUTTON_IDS.size() + 3)
	)
	sound_cues_row.add_child(_sound_cues_option)

	var sound_cue_volume_row := HBoxContainer.new()
	sound_cue_volume_row.name = "SoundCueVolumeRow"
	sound_cue_volume_row.add_theme_constant_override("separation", Design.SPACE_S)
	_settings_panel.add_child(sound_cue_volume_row)

	_sound_cue_volume_label = Label.new()
	_sound_cue_volume_label.name = "SoundCueVolumeLabel"
	_sound_cue_volume_label.custom_minimum_size = Vector2(74.0, 0.0)
	_sound_cue_volume_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_sound_cue_volume_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	sound_cue_volume_row.add_child(_sound_cue_volume_label)

	_sound_cue_volume_slider = HSlider.new()
	_sound_cue_volume_slider.name = "SoundCueVolumeSlider"
	_sound_cue_volume_slider.min_value = float(MenuSettings.MIN_VOLUME)
	_sound_cue_volume_slider.max_value = float(MenuSettings.MAX_VOLUME)
	_sound_cue_volume_slider.step = 1.0
	_sound_cue_volume_slider.value = float(_sound_cue_volume)
	_sound_cue_volume_slider.custom_minimum_size = Vector2(150.0, 18.0)
	_sound_cue_volume_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sound_cue_volume_slider.focus_mode = Control.FOCUS_ALL
	_apply_slider_chrome(_sound_cue_volume_slider)
	_sound_cue_volume_slider.value_changed.connect(_on_sound_cue_volume_changed)
	_sound_cue_volume_slider.drag_ended.connect(_on_sound_cue_volume_drag_ended)
	_sound_cue_volume_slider.focus_entered.connect(
		_on_focus_entered.bind(BUTTON_IDS.size() + 4)
	)
	sound_cue_volume_row.add_child(_sound_cue_volume_slider)

	_sound_cue_volume_value = Label.new()
	_sound_cue_volume_value.name = "SoundCueVolumeValue"
	_sound_cue_volume_value.custom_minimum_size = Vector2(44.0, 0.0)
	_sound_cue_volume_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_sound_cue_volume_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_sound_cue_volume_value.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_sound_cue_volume_value, &"font_color", "text_muted")
	sound_cue_volume_row.add_child(_sound_cue_volume_value)

	var edge_row := HBoxContainer.new()
	edge_row.name = "EdgeScrollRow"
	edge_row.add_theme_constant_override("separation", Design.SPACE_S)
	_settings_panel.add_child(edge_row)

	_edge_scroll_label = Label.new()
	_edge_scroll_label.name = "EdgeScrollLabel"
	_edge_scroll_label.custom_minimum_size = Vector2(74.0, 0.0)
	_edge_scroll_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_edge_scroll_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	edge_row.add_child(_edge_scroll_label)

	_edge_scroll_option = OptionButton.new()
	_edge_scroll_option.name = "EdgeScroll"
	_edge_scroll_option.focus_mode = Control.FOCUS_ALL
	_edge_scroll_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_option_chrome(_edge_scroll_option)
	for enabled in [true, false]:
		_edge_scroll_option.add_item(_t(
			"base.ui.menu.settings.camera_edge_scroll.on"
			if enabled else "base.ui.menu.settings.camera_edge_scroll.off",
			"On" if enabled else "Off"
		))
	_edge_scroll_option.item_selected.connect(_on_edge_scroll_selected)
	_edge_scroll_option.focus_entered.connect(
		_on_focus_entered.bind(BUTTON_IDS.size() + 5)
	)
	edge_row.add_child(_edge_scroll_option)

	var zoom_cursor_row := HBoxContainer.new()
	zoom_cursor_row.name = "ZoomCursorRow"
	zoom_cursor_row.add_theme_constant_override("separation", Design.SPACE_S)
	_settings_panel.add_child(zoom_cursor_row)

	_zoom_cursor_label = Label.new()
	_zoom_cursor_label.name = "ZoomCursorLabel"
	_zoom_cursor_label.custom_minimum_size = Vector2(74.0, 0.0)
	_zoom_cursor_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_zoom_cursor_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	zoom_cursor_row.add_child(_zoom_cursor_label)

	_zoom_cursor_option = OptionButton.new()
	_zoom_cursor_option.name = "ZoomCursor"
	_zoom_cursor_option.focus_mode = Control.FOCUS_ALL
	_zoom_cursor_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_option_chrome(_zoom_cursor_option)
	for enabled in [true, false]:
		_zoom_cursor_option.add_item(_t(
			"base.ui.menu.settings.camera_zoom_to_cursor.on"
			if enabled else "base.ui.menu.settings.camera_zoom_to_cursor.off",
			"On" if enabled else "Off"
		))
	_zoom_cursor_option.item_selected.connect(_on_zoom_cursor_selected)
	_zoom_cursor_option.focus_entered.connect(
		_on_focus_entered.bind(BUTTON_IDS.size() + 6)
	)
	zoom_cursor_row.add_child(_zoom_cursor_option)

	# Read-only camera-view Copy/Export pair. The world injects the active
	# slot's views; with no provider the actions stay focusable and refuse with
	# a localized status instead of pretending there is data.
	var views_row := HBoxContainer.new()
	views_row.name = "CameraViewsRow"
	views_row.alignment = BoxContainer.ALIGNMENT_CENTER
	views_row.add_theme_constant_override("separation", Design.SPACE_S)
	_settings_panel.add_child(views_row)

	_camera_views_copy = Button.new()
	_camera_views_copy.name = "CameraViewsCopy"
	_camera_views_copy.custom_minimum_size = Vector2(150.0, 32.0)
	_camera_views_copy.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_camera_views_copy, Design.BUTTON_SECONDARY, Design.TYPE_SMALL)
	_camera_views_copy.pressed.connect(_copy_camera_views)
	_camera_views_copy.focus_entered.connect(
		_on_focus_entered.bind(BUTTON_IDS.size() + 7)
	)
	views_row.add_child(_camera_views_copy)

	_camera_views_export = Button.new()
	_camera_views_export.name = "CameraViewsExport"
	_camera_views_export.custom_minimum_size = Vector2(150.0, 32.0)
	_camera_views_export.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_camera_views_export, Design.BUTTON_SECONDARY, Design.TYPE_SMALL)
	_camera_views_export.pressed.connect(_export_camera_views)
	_camera_views_export.focus_entered.connect(
		_on_focus_entered.bind(BUTTON_IDS.size() + 8)
	)
	views_row.add_child(_camera_views_export)

	_camera_views_status = Label.new()
	_camera_views_status.name = "CameraViewsStatus"
	_camera_views_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_camera_views_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_camera_views_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_camera_views_status, &"font_color", "text_muted")
	_camera_views_status.accessibility_live = A11Y_LIVE_POLITE
	_settings_panel.add_child(_camera_views_status)


## Second modal layer for "Restart City". It sits above the main panel, blocks
## pointer input, and owns focus while open. Kept inside the same overlay so
## the tree stays paused and no extra `Window` is created in a headless run.
func _build_confirm_overlay() -> void:
	_confirm_root = Control.new()
	_confirm_root.name = "ConfirmRoot"
	_confirm_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_confirm_root.mouse_filter = Control.MOUSE_FILTER_STOP
	# Attach before wiring focus neighbors: `get_path()` is only meaningful for
	# a node that is already inside the scene tree.
	_root.add_child(_confirm_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	_theme_dim(dim, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_confirm_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_confirm_root.add_child(center)

	_confirm_panel = PanelContainer.new()
	_confirm_panel.name = "RestartConfirm"
	_apply_modal_chrome(_confirm_panel, 22)
	center.add_child(_confirm_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_M)
	_confirm_panel.add_child(column)

	_confirm_title = Label.new()
	_confirm_title.name = "Title"
	_confirm_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_confirm_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	_theme_color(_confirm_title, &"font_color", "text")
	column.add_child(_confirm_title)

	_confirm_body = Label.new()
	_confirm_body.name = "Body"
	_confirm_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_confirm_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_body.custom_minimum_size = Vector2(420.0, 0.0)
	_confirm_body.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_confirm_body, &"font_color", "text_muted")
	column.add_child(_confirm_body)

	var row := HBoxContainer.new()
	row.name = "Buttons"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(row)

	for index in CONFIRM_IDS.size():
		var button := Button.new()
		var confirm_id := str(CONFIRM_IDS[index])
		button.name = "Item_" + confirm_id
		button.custom_minimum_size = Vector2(160.0, 40.0)
		button.focus_mode = Control.FOCUS_ALL
		_apply_button_chrome(
			button,
			Design.BUTTON_DANGER if confirm_id == "confirm_restart" else Design.BUTTON_GHOST
		)
		button.pressed.connect(_on_confirm_pressed.bind(confirm_id))
		button.focus_entered.connect(_on_confirm_focus_entered.bind(index))
		row.add_child(button)
		_confirm_buttons.append(button)

	# Paths resolve only once the overlay is in the tree (`_root` receives it
	# above), so wire the ring after the add.
	for index in _confirm_buttons.size():
		var previous := _confirm_buttons[(index - 1 + _confirm_buttons.size()) % _confirm_buttons.size()]
		var next := _confirm_buttons[(index + 1) % _confirm_buttons.size()]
		_confirm_buttons[index].focus_neighbor_top = previous.get_path()
		_confirm_buttons[index].focus_neighbor_bottom = next.get_path()

	_confirm_root.visible = false

## Modal layer for "Main Menu". It mirrors the Restart City confirmation,
## starts on Cancel, and deliberately does not touch the tree pause state until
## the player confirms. Kept inside the same overlay so a headless run creates
## no extra `Window`.
func _build_quit_confirm_overlay() -> void:
	_quit_root = Control.new()
	_quit_root.name = "QuitConfirmRoot"
	_quit_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_quit_root.mouse_filter = Control.MOUSE_FILTER_STOP
	# Attach before wiring focus neighbours: `get_path()` needs a tree parent.
	_root.add_child(_quit_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	_theme_dim(dim, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_quit_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_quit_root.add_child(center)

	_quit_panel = PanelContainer.new()
	_quit_panel.name = "QuitConfirm"
	_apply_modal_chrome(_quit_panel, 22)
	center.add_child(_quit_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_M)
	_quit_panel.add_child(column)

	_quit_title = Label.new()
	_quit_title.name = "Title"
	_quit_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_quit_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	_theme_color(_quit_title, &"font_color", "text")
	column.add_child(_quit_title)

	_quit_body = Label.new()
	_quit_body.name = "Body"
	_quit_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_quit_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_quit_body.custom_minimum_size = Vector2(420.0, 0.0)
	_quit_body.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_quit_body, &"font_color", "text_muted")
	column.add_child(_quit_body)

	var row := HBoxContainer.new()
	row.name = "Buttons"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(row)

	for index in QUIT_CONFIRM_IDS.size():
		var button := Button.new()
		var quit_id := str(QUIT_CONFIRM_IDS[index])
		button.name = "Item_" + quit_id
		button.custom_minimum_size = Vector2(160.0, 40.0)
		button.focus_mode = Control.FOCUS_ALL
		_apply_button_chrome(
			button,
			Design.BUTTON_DANGER if quit_id == "quit_confirm" else Design.BUTTON_GHOST
		)
		button.pressed.connect(_on_quit_confirm_pressed.bind(quit_id))
		button.focus_entered.connect(_on_quit_confirm_focus_entered.bind(index))
		row.add_child(button)
		_quit_buttons.append(button)

	_wire_closed_ring(_quit_buttons)
	_quit_root.visible = false

## Modal layer for "New City". It mirrors the Main Menu confirmation: it starts
## on Cancel, never touches the tree pause state until the player confirms, and
## returns focus to the `new_city` row on cancel. Kept inside the same overlay
## so a headless run creates no extra `Window`.
func _build_new_city_confirm_overlay() -> void:
	_new_city_root = Control.new()
	_new_city_root.name = "NewCityConfirmRoot"
	_new_city_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_new_city_root.mouse_filter = Control.MOUSE_FILTER_STOP
	# Attach before wiring focus neighbours: `get_path()` needs a tree parent.
	_root.add_child(_new_city_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	_theme_dim(dim, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_new_city_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_new_city_root.add_child(center)

	_new_city_panel = PanelContainer.new()
	_new_city_panel.name = "NewCityConfirm"
	_apply_modal_chrome(_new_city_panel, 22)
	center.add_child(_new_city_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_M)
	_new_city_panel.add_child(column)

	_new_city_title = Label.new()
	_new_city_title.name = "Title"
	_new_city_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_new_city_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	_theme_color(_new_city_title, &"font_color", "text")
	column.add_child(_new_city_title)

	_new_city_body = Label.new()
	_new_city_body.name = "Body"
	_new_city_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_new_city_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_new_city_body.custom_minimum_size = Vector2(420.0, 0.0)
	_new_city_body.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_new_city_body, &"font_color", "text_muted")
	column.add_child(_new_city_body)

	var row := HBoxContainer.new()
	row.name = "Buttons"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(row)

	for index in NEW_CITY_CONFIRM_IDS.size():
		var button := Button.new()
		var new_city_id := str(NEW_CITY_CONFIRM_IDS[index])
		button.name = "Item_" + new_city_id
		button.custom_minimum_size = Vector2(160.0, 40.0)
		button.focus_mode = Control.FOCUS_ALL
		_apply_button_chrome(
			button,
			Design.BUTTON_DANGER if new_city_id == "new_city_confirm" else Design.BUTTON_GHOST
		)
		button.pressed.connect(_on_new_city_confirm_pressed.bind(new_city_id))
		button.focus_entered.connect(_on_new_city_confirm_focus_entered.bind(index))
		row.add_child(button)
		_new_city_buttons.append(button)

	_wire_closed_ring(_new_city_buttons)
	_new_city_root.visible = false

## Third modal layer for "Save As…". Kept inside the same overlay so the tree
## stays paused and no extra `Window` is created in a headless run. The root is
## attached to `_root` before the ring is wired, so every neighbour path is
## valid at construction time.
func _build_save_as_overlay() -> void:
	_save_as_root = Control.new()
	_save_as_root.name = "SaveAsRoot"
	_save_as_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_save_as_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_save_as_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	_theme_dim(dim, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_save_as_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_save_as_root.add_child(center)

	_save_as_panel = PanelContainer.new()
	_save_as_panel.name = "SaveAsPanel"
	_apply_modal_chrome(_save_as_panel, 22, "accent")
	center.add_child(_save_as_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_M)
	_save_as_panel.add_child(column)

	_save_as_title = Label.new()
	_save_as_title.name = "Title"
	_save_as_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_save_as_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	_theme_color(_save_as_title, &"font_color", "text")
	column.add_child(_save_as_title)

	_save_as_hint = Label.new()
	_save_as_hint.name = "Hint"
	_save_as_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_save_as_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_save_as_hint.custom_minimum_size = Vector2(440.0, 0.0)
	_save_as_hint.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_save_as_hint, &"font_color", "text_muted")
	column.add_child(_save_as_hint)

	var rows := VBoxContainer.new()
	rows.name = "SlotRows"
	rows.add_theme_constant_override("separation", Design.SPACE_XS)
	column.add_child(rows)
	for slot in SAVE_SLOT_COUNT:
		var button := Button.new()
		button.name = "Slot%d" % (slot + 1)
		button.custom_minimum_size = Vector2(440.0, 38.0)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.focus_mode = Control.FOCUS_ALL
		_apply_row_chrome(button)
		button.focus_entered.connect(_on_save_as_row_focus.bind(slot + 1))
		button.pressed.connect(_on_save_as_row_pressed.bind(slot + 1))
		rows.add_child(button)
		_save_as_rows.append(button)

	var name_row := HBoxContainer.new()
	name_row.name = "NameRow"
	name_row.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(name_row)

	_save_as_name_label = Label.new()
	_save_as_name_label.name = "NameLabel"
	_save_as_name_label.custom_minimum_size = Vector2(64.0, 0.0)
	_save_as_name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_save_as_name_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	name_row.add_child(_save_as_name_label)

	_save_as_name = LineEdit.new()
	_save_as_name.name = "Name"
	_save_as_name.max_length = 24
	_save_as_name.custom_minimum_size = Vector2(360.0, 38.0)
	_save_as_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_save_as_name.focus_mode = Control.FOCUS_ALL
	_apply_input_chrome(_save_as_name)
	_save_as_name.text_submitted.connect(_on_save_as_name_submitted)
	name_row.add_child(_save_as_name)

	_save_as_status = Label.new()
	_save_as_status.name = "SaveAsStatus"
	_save_as_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_theme_color(_save_as_status, &"font_color", "success")
	_save_as_status.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_save_as_status)

	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(buttons)

	_save_as_save = Button.new()
	_save_as_save.name = "Save"
	_save_as_save.custom_minimum_size = Vector2(170.0, 40.0)
	_save_as_save.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_save_as_save, Design.BUTTON_PRIMARY)
	_save_as_save.pressed.connect(_request_save_as)
	buttons.add_child(_save_as_save)

	_save_as_cancel = Button.new()
	_save_as_cancel.name = "Cancel"
	_save_as_cancel.custom_minimum_size = Vector2(170.0, 40.0)
	_save_as_cancel.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_save_as_cancel, Design.BUTTON_GHOST)
	_save_as_cancel.pressed.connect(close_save_as)
	buttons.add_child(_save_as_cancel)

	_save_as_confirm_panel = VBoxContainer.new()
	_save_as_confirm_panel.name = "OverwriteConfirm"
	_save_as_confirm_panel.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(_save_as_confirm_panel)

	_save_as_confirm_title = Label.new()
	_save_as_confirm_title.name = "Title"
	_save_as_confirm_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_save_as_confirm_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_theme_color(_save_as_confirm_title, &"font_color", "danger")
	_save_as_confirm_panel.add_child(_save_as_confirm_title)

	_save_as_confirm_body = Label.new()
	_save_as_confirm_body.name = "Body"
	_save_as_confirm_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_save_as_confirm_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_save_as_confirm_body.custom_minimum_size = Vector2(440.0, 0.0)
	_save_as_confirm_body.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_save_as_confirm_body, &"font_color", "text_muted")
	_save_as_confirm_panel.add_child(_save_as_confirm_body)

	var confirm_row := HBoxContainer.new()
	confirm_row.name = "ConfirmButtons"
	confirm_row.alignment = BoxContainer.ALIGNMENT_CENTER
	confirm_row.add_theme_constant_override("separation", Design.SPACE_M)
	_save_as_confirm_panel.add_child(confirm_row)
	for index in SAVE_AS_CONFIRM_IDS.size():
		var button := Button.new()
		var save_as_id := str(SAVE_AS_CONFIRM_IDS[index])
		button.name = "Item_" + save_as_id
		button.custom_minimum_size = Vector2(160.0, 38.0)
		button.focus_mode = Control.FOCUS_ALL
		_apply_button_chrome(
			button,
			Design.BUTTON_DANGER if save_as_id == "overwrite" else Design.BUTTON_GHOST
		)
		button.pressed.connect(_on_save_as_confirm_pressed.bind(save_as_id))
		button.focus_entered.connect(_on_save_as_confirm_focus.bind(index))
		confirm_row.add_child(button)
		_save_as_confirm_buttons.append(button)

	_save_as_focusables = []
	for button in _save_as_rows:
		_save_as_focusables.append(button)
	_save_as_focusables.append(_save_as_name)
	_save_as_focusables.append(_save_as_save)
	_save_as_focusables.append(_save_as_cancel)
	for index in _save_as_focusables.size():
		_save_as_focusables[index].focus_entered.connect(_on_save_as_focus_entered.bind(index))
	_wire_closed_ring(_save_as_focusables)
	_wire_closed_ring(_save_as_confirm_buttons)

	_save_as_confirm_panel.visible = false
	_save_as_root.visible = false


## Fourth modal layer: the **Notifications** history (docs/102). It reads the
## world-owned `ToastCenter` through `_toast_center` and never writes it except
## through **Clear all**. The scroll list is rebuilt on every open, so the
## focus ring is rewired from the current rows.
func _build_notifications_overlay() -> void:
	_notifications_root = Control.new()
	_notifications_root.name = "NotificationsRoot"
	_notifications_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_notifications_root.mouse_filter = Control.MOUSE_FILTER_STOP
	# Attach before wiring focus neighbours: `get_path()` needs a tree parent.
	_root.add_child(_notifications_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	_theme_dim(dim, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_notifications_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_notifications_root.add_child(center)

	_notifications_panel = PanelContainer.new()
	_notifications_panel.name = "NotificationsPanel"
	_apply_modal_chrome(_notifications_panel, 22, "accent")
	center.add_child(_notifications_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_M)
	_notifications_panel.add_child(column)

	_notifications_title = Label.new()
	_notifications_title.name = "Title"
	_notifications_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notifications_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	_theme_color(_notifications_title, &"font_color", "text")
	column.add_child(_notifications_title)

	_notifications_hint = Label.new()
	_notifications_hint.name = "Hint"
	_notifications_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notifications_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notifications_hint.custom_minimum_size = Vector2(440.0, 0.0)
	_notifications_hint.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_notifications_hint, &"font_color", "text_muted")
	column.add_child(_notifications_hint)

	_notifications_scroll = ScrollContainer.new()
	_notifications_scroll.name = "Scroll"
	_notifications_scroll.custom_minimum_size = Vector2(460.0, 300.0)
	_notifications_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_notifications_scroll.focus_mode = Control.FOCUS_NONE
	column.add_child(_notifications_scroll)

	_notifications_list = VBoxContainer.new()
	_notifications_list.name = "List"
	_notifications_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_notifications_list.add_theme_constant_override("separation", Design.SPACE_XS)
	_notifications_scroll.add_child(_notifications_list)

	var filter_column := VBoxContainer.new()
	filter_column.name = "Filters"
	filter_column.add_theme_constant_override("separation", Design.SPACE_XS)
	column.add_child(filter_column)

	_notifications_category_filter_button = Button.new()
	_notifications_category_filter_button.name = "CategoryFilter"
	_notifications_category_filter_button.custom_minimum_size = Vector2(460.0, 36.0)
	_notifications_category_filter_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_notifications_category_filter_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notifications_category_filter_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_notifications_category_filter_button, Design.BUTTON_SECONDARY)
	_notifications_category_filter_button.pressed.connect(_notification_category_pressed)
	_notifications_category_filter_button.focus_entered.connect(
		_on_notification_focus_entered.bind(_notifications_category_filter_button)
	)
	filter_column.add_child(_notifications_category_filter_button)

	_notifications_severity_filter_button = Button.new()
	_notifications_severity_filter_button.name = "SeverityFilter"
	_notifications_severity_filter_button.custom_minimum_size = Vector2(460.0, 36.0)
	_notifications_severity_filter_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_notifications_severity_filter_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notifications_severity_filter_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_notifications_severity_filter_button, Design.BUTTON_SECONDARY)
	_notifications_severity_filter_button.pressed.connect(_notification_severity_pressed)
	_notifications_severity_filter_button.focus_entered.connect(
		_on_notification_focus_entered.bind(_notifications_severity_filter_button)
	)
	filter_column.add_child(_notifications_severity_filter_button)

	_notifications_sort_button = Button.new()
	_notifications_sort_button.name = "Sort"
	_notifications_sort_button.custom_minimum_size = Vector2(460.0, 36.0)
	_notifications_sort_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_notifications_sort_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notifications_sort_button.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_notifications_sort_button, Design.BUTTON_SECONDARY)
	_notifications_sort_button.pressed.connect(_notification_sort_pressed)
	_notifications_sort_button.focus_entered.connect(
		_on_notification_focus_entered.bind(_notifications_sort_button)
	)
	filter_column.add_child(_notifications_sort_button)

	var search_row := HBoxContainer.new()
	search_row.name = "SearchRow"
	search_row.add_theme_constant_override("separation", Design.SPACE_S)
	filter_column.add_child(search_row)

	_notifications_search_edit = LineEdit.new()
	_notifications_search_edit.name = "Search"
	_notifications_search_edit.custom_minimum_size = Vector2(0.0, 34.0)
	_notifications_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_notifications_search_edit.max_length = NOTIFICATION_SEARCH_MAX_LENGTH
	_notifications_search_edit.focus_mode = Control.FOCUS_ALL
	_notifications_search_edit.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_apply_input_chrome(_notifications_search_edit)
	_notifications_search_edit.text_changed.connect(_on_notification_search_changed)
	_notifications_search_edit.focus_entered.connect(
		_on_notification_focus_entered.bind(_notifications_search_edit)
	)
	search_row.add_child(_notifications_search_edit)

	_notifications_search_clear = Button.new()
	_notifications_search_clear.name = "ClearSearch"
	_notifications_search_clear.custom_minimum_size = Vector2(120.0, 34.0)
	_notifications_search_clear.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_notifications_search_clear, Design.BUTTON_GHOST, Design.TYPE_SMALL)
	_notifications_search_clear.disabled = true
	_notifications_search_clear.pressed.connect(_clear_notification_search)
	_notifications_search_clear.focus_entered.connect(
		_on_notification_focus_entered.bind(_notifications_search_clear)
	)
	search_row.add_child(_notifications_search_clear)

	var action_row := HBoxContainer.new()
	action_row.name = "Actions"
	action_row.alignment = BoxContainer.ALIGNMENT_CENTER
	action_row.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(action_row)

	_notifications_copy = Button.new()
	_notifications_copy.name = "Copy"
	_notifications_copy.custom_minimum_size = Vector2(160.0, 36.0)
	_notifications_copy.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_notifications_copy, Design.BUTTON_SECONDARY, Design.TYPE_BODY)
	_notifications_copy.pressed.connect(_copy_notifications_pressed)
	_notifications_copy.focus_entered.connect(
		_on_notification_focus_entered.bind(_notifications_copy)
	)
	action_row.add_child(_notifications_copy)

	_notifications_export = Button.new()
	_notifications_export.name = "Export"
	_notifications_export.custom_minimum_size = Vector2(160.0, 36.0)
	_notifications_export.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_notifications_export, Design.BUTTON_SECONDARY, Design.TYPE_BODY)
	_notifications_export.pressed.connect(_export_notifications_pressed)
	_notifications_export.focus_entered.connect(
		_on_notification_focus_entered.bind(_notifications_export)
	)
	action_row.add_child(_notifications_export)

	_notifications_status = Label.new()
	_notifications_status.name = "NotificationsStatus"
	_notifications_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notifications_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_notifications_status, &"font_color", "text_muted")
	_notifications_status.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_notifications_status)

	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(buttons)

	_notifications_clear = Button.new()
	_notifications_clear.name = "ClearAll"
	_notifications_clear.custom_minimum_size = Vector2(170.0, 40.0)
	_notifications_clear.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_notifications_clear, Design.BUTTON_DANGER)
	_notifications_clear.pressed.connect(_clear_notifications)
	_notifications_clear.focus_entered.connect(
		_on_notification_focus_entered.bind(_notifications_clear)
	)
	buttons.add_child(_notifications_clear)

	_notifications_close = Button.new()
	_notifications_close.name = "Close"
	_notifications_close.custom_minimum_size = Vector2(170.0, 40.0)
	_notifications_close.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_notifications_close, Design.BUTTON_GHOST)
	_notifications_close.pressed.connect(close_notifications)
	_notifications_close.focus_entered.connect(
		_on_notification_focus_entered.bind(_notifications_close)
	)
	buttons.add_child(_notifications_close)

	_notifications_root.visible = false


## Fifth modal layer: **Report a problem** (docs/107). It owns the one consent
## prompt for `ask`, an optional screenshot toggle, and the exact inclusion
## preview. Writing is local only; the dossier path is revealed in the pause
## status after the dialog closes.
func _build_report_overlay() -> void:
	_report_root_panel = Control.new()
	_report_root_panel.name = "ReportRoot"
	_report_root_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_report_root_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_report_root_panel)

	var dim := ColorRect.new()
	dim.name = "Dim"
	_theme_dim(dim, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_report_root_panel.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_report_root_panel.add_child(center)

	_report_panel = PanelContainer.new()
	_report_panel.name = "ReportPanel"
	_apply_modal_chrome(_report_panel, 22, "accent")
	center.add_child(_report_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_M)
	_report_panel.add_child(column)

	_report_title = Label.new()
	_report_title.name = "Title"
	_report_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_report_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	_theme_color(_report_title, &"font_color", "text")
	column.add_child(_report_title)

	_report_hint = Label.new()
	_report_hint.name = "Hint"
	_report_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_report_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_report_hint.custom_minimum_size = Vector2(460.0, 0.0)
	_report_hint.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_report_hint, &"font_color", "text_muted")
	column.add_child(_report_hint)

	_report_privacy = Label.new()
	_report_privacy.name = "Privacy"
	_report_privacy.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_report_privacy.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_report_privacy.custom_minimum_size = Vector2(460.0, 0.0)
	_report_privacy.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_report_privacy, &"font_color", "text_muted")
	column.add_child(_report_privacy)

	_report_screenshot_toggle = CheckButton.new()
	_report_screenshot_toggle.name = "Screenshot"
	_report_screenshot_toggle.focus_mode = Control.FOCUS_ALL
	_apply_toggle_chrome(_report_screenshot_toggle)
	_report_screenshot_toggle.toggled.connect(_on_report_option_toggled)
	column.add_child(_report_screenshot_toggle)

	_report_consent_toggle = CheckButton.new()
	_report_consent_toggle.name = "Consent"
	_report_consent_toggle.focus_mode = Control.FOCUS_ALL
	_apply_toggle_chrome(_report_consent_toggle)
	_report_consent_toggle.toggled.connect(_on_report_option_toggled)
	column.add_child(_report_consent_toggle)

	_report_preview = Label.new()
	_report_preview.name = "Preview"
	_report_preview.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_report_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_report_preview.custom_minimum_size = Vector2(460.0, 0.0)
	_report_preview.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_theme_color(_report_preview, &"font_color", "success")
	column.add_child(_report_preview)

	# Copy / Export TSV over the complete bundle file list (docs/103). Both are
	# read-only: they never write a bundle, copy the save, or touch the log.
	var export_row := HBoxContainer.new()
	export_row.name = "ExportRow"
	export_row.alignment = BoxContainer.ALIGNMENT_CENTER
	export_row.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(export_row)

	_report_copy = Button.new()
	_report_copy.name = "Copy"
	_report_copy.custom_minimum_size = Vector2(160.0, 36.0)
	_report_copy.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_report_copy, Design.BUTTON_SECONDARY, Design.TYPE_BODY)
	_report_copy.pressed.connect(_copy_report_pressed)
	export_row.add_child(_report_copy)

	_report_export = Button.new()
	_report_export.name = "Export"
	_report_export.custom_minimum_size = Vector2(160.0, 36.0)
	_report_export.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_report_export, Design.BUTTON_SECONDARY, Design.TYPE_BODY)
	_report_export.pressed.connect(_export_report_pressed)
	export_row.add_child(_report_export)

	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(buttons)

	_report_write = Button.new()
	_report_write.name = "Write"
	_report_write.custom_minimum_size = Vector2(190.0, 40.0)
	_report_write.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_report_write, Design.BUTTON_PRIMARY)
	_report_write.pressed.connect(_write_report)
	buttons.add_child(_report_write)

	_report_cancel = Button.new()
	_report_cancel.name = "Cancel"
	_report_cancel.custom_minimum_size = Vector2(190.0, 40.0)
	_report_cancel.focus_mode = Control.FOCUS_ALL
	_apply_button_chrome(_report_cancel, Design.BUTTON_GHOST)
	_report_cancel.pressed.connect(close_report)
	buttons.add_child(_report_cancel)

	_report_status = Label.new()
	_report_status.name = "ReportStatus"
	_report_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_report_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_report_status.custom_minimum_size = Vector2(460.0, 0.0)
	_report_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_report_status, &"font_color", "success")
	_report_status.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_report_status)

	# The ring is rebuilt on every preview refresh (the ask consent row can
	# disappear), so focus handlers bind the control, not a stale index.
	for control in [
		_report_screenshot_toggle, _report_consent_toggle, _report_copy,
		_report_export, _report_write, _report_cancel,
	]:
		control.focus_entered.connect(_on_report_focus_entered.bind(control))
	_report_focusables = [
		_report_screenshot_toggle,
		_report_consent_toggle,
		_report_copy,
		_report_export,
		_report_write,
		_report_cancel,
	]
	_wire_closed_ring(_report_focusables)
	_report_root_panel.visible = false
## Fifth modal layer: the read-only **Controls** reference (docs/102 §2.2).
## The list itself is owned by `controls_overlay.gd`, which reads the live
## binding model; this overlay only adds it above the other modals and restores
## focus to the row when it closes.
func _build_controls_overlay() -> void:
	_controls = ControlsOverlay.new()
	_controls.name = "ControlsOverlay"
	_controls.closed.connect(_on_controls_closed)
	_root.add_child(_controls)


## Rebuild the scroll list from the filtered history and rewire the closed
## focus ring (entry rows, the two filter controls, Sort, search, Clear all
## when enabled, then Close). Filters and search choose which entries render
## first, then the session sort applies with a deterministic total order.
## Default/newest preserves the model's existing arrival order. The newest
## entry owns the initial focus so a keyboard/pad player lands on the message
## they missed.
func _refresh_notifications() -> void:
	if _notifications_list == null:
		return
	for child in _notifications_list.get_children():
		_notifications_list.remove_child(child)
		child.queue_free()
	_notifications_rows.clear()
	_notifications_row_entries.clear()
	_notifications_empty = null
	var history: Array = []
	if _toast_center != null:
		history = _toast_center.entries()
	var now := _notification_now()
	var search_query := _notification_search_normalized()
	var candidates: Array = []
	for history_index in history.size():
		var entry: Dictionary = history[history_index]
		if not _notification_entry_matches_filters(entry):
			continue
		var formatted: Dictionary = _toast_center.format_entry(entry, now)
		var focus: Dictionary = _toast_center.focus_target(entry)
		if not search_query.is_empty() \
				and not _notification_entry_matches_search(
					entry, formatted, focus, search_query
				):
			continue
		candidates.append({
			"history_index": history_index,
			"entry": entry,
			"formatted": formatted,
			"focus": focus,
		})
	if _notification_sort_mode != NOTIFICATION_SORT_NEWEST:
		candidates.sort_custom(_notification_sort_before)
	var display_index := 0
	for candidate in candidates:
		var history_index := int(candidate.get("history_index", 0))
		var entry: Dictionary = candidate.get("entry", {})
		var formatted: Dictionary = candidate.get("formatted", {})
		var focus: Dictionary = candidate.get("focus", {})
		var actionable := not focus.is_empty()
		var row := Button.new()
		row.name = "Notification%d" % display_index
		row.custom_minimum_size = Vector2(460.0, 38.0)
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.focus_mode = Control.FOCUS_ALL
		_apply_row_chrome(row)
		row.text = str(formatted.get("text", ""))
		if actionable:
			# A row with a world anchor advertises its action.
			_theme_color(row, &"font_color", "text")
			row.text = _t(
				"base.ui.notifications.row_action",
				"{row} · Look",
				{"row": row.text}
			)
			row.accessibility_description = _notification_bounded(
				_t(
					"base.ui.notifications.a11y.row_action",
					"Activate to look at this notification's location"
				)
			)
		else:
			# A row without an anchor stays visible and readable but is
			# honestly non-actionable: muted styling, no Look suffix, and a
			# localized reason in its description and when activated.
			_theme_color(row, &"font_color", "text_muted")
			row.accessibility_description = _notification_bounded(
				_t(
					"base.ui.notifications.no_location",
					"No camera location is recorded for this notification."
				)
			)
		row.set_meta("actionable", actionable)
		row.accessibility_name = _notification_bounded(str(formatted.get("a11y", "")))
		row.focus_entered.connect(_on_notification_focus_entered.bind(row))
		row.pressed.connect(_activate_notification_row.bind(display_index))
		_notifications_list.add_child(row)
		_notifications_rows.append(row)
		_notifications_row_entries.append({
			"text": str(entry.get("text", "")),
			"at_seconds": float(entry.get("at_seconds", 0.0)),
			"focus": focus.duplicate(true),
			"history_index": history_index,
			"severity": str(entry.get("severity", "info")),
			"category": str(entry.get("category", ToastCenter.DEFAULT_CATEGORY)),
		})
		display_index += 1
	_notifications_filter_empty = not history.is_empty() and display_index == 0
	if history.is_empty() or _notifications_filter_empty:
		_notifications_empty = Label.new()
		_notifications_empty.name = "Empty"
		_notifications_empty.text = _notification_empty_copy(history.is_empty())
		_notifications_empty.accessibility_name = _notification_bounded(
			_notifications_empty.text
		)
		_notifications_empty.accessibility_description = _notification_bounded(
			_notifications_empty.text
		)
		_notifications_empty.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		_theme_color(_notifications_empty, &"font_color", "text_muted")
		_notifications_list.add_child(_notifications_empty)
	if _notifications_search_clear != null:
		_notifications_search_clear.disabled = _notification_search.is_empty()
	_notifications_clear.disabled = history.is_empty()
	_notifications_focusables.clear()
	for row in _notifications_rows:
		_notifications_focusables.append(row)
	_notifications_focusables.append(_notifications_category_filter_button)
	_notifications_focusables.append(_notifications_severity_filter_button)
	if _notifications_sort_button != null:
		_notifications_focusables.append(_notifications_sort_button)
	if _notifications_search_edit != null:
		_notifications_focusables.append(_notifications_search_edit)
	if _notifications_search_clear != null and not _notifications_search_clear.disabled:
		_notifications_focusables.append(_notifications_search_clear)
	if _notifications_copy != null:
		_notifications_focusables.append(_notifications_copy)
	if _notifications_export != null:
		_notifications_focusables.append(_notifications_export)
	if not _notifications_clear.disabled:
		_notifications_focusables.append(_notifications_clear)
	_notifications_focusables.append(_notifications_close)
	_wire_closed_ring(_notifications_focusables)
	_apply_notifications_button_labels()


## True when a history entry passes both session display filters. Unknown or
## missing category/severity fields fold into the model defaults rather than
## hiding rows accidentally.
func _notification_entry_matches_filters(entry: Dictionary) -> bool:
	var category := str(entry.get("category", ToastCenter.DEFAULT_CATEGORY))
	var severity := str(entry.get("severity", "info"))
	if _notification_category_filter != NOTIFICATION_FILTER_ALL \
			and category != _notification_category_filter:
		return false
	if _notification_severity_filter != NOTIFICATION_FILTER_ALL \
			and severity != _notification_severity_filter:
		return false
	return true


func _notification_search_normalized() -> String:
	return _notification_search.strip_edges().to_lower()


func _notification_search_active() -> bool:
	return not _notification_search_normalized().is_empty()


## True no-history vs filtered/search no-match copy. Empty/whitespace query
## keeps the existing filter-only copy verbatim.
func _notification_empty_copy(history_is_empty: bool) -> String:
	if history_is_empty:
		return _t("base.ui.notifications.empty", "No notifications yet.")
	if _notification_search_active():
		return _t(
			"base.ui.notifications.empty_search",
			"No notifications match this search."
		)
	return _t(
		"base.ui.notifications.empty_filter",
		"No notifications match these filters."
	)


## Search combines with category/severity with AND over the same stored rows;
## callers keep chronological order. Matching is a trimmed, case-folded
## substring check over localized copy plus raw canonical known fields.
func _notification_entry_matches_search(
	entry: Dictionary,
	formatted: Dictionary,
	focus: Dictionary,
	query: String
) -> bool:
	if query.is_empty():
		return true
	return _notification_search_haystack(entry, formatted, focus).contains(query)


func _notification_search_haystack(
	entry: Dictionary,
	formatted: Dictionary,
	focus: Dictionary
) -> String:
	var parts: PackedStringArray = []
	for key in ["text", "a11y", "severity", "age"]:
		parts.append(str(formatted.get(key, "")))
	# Raw/canonical known fields already on the row (message, severity,
	# category, day, time, count, seq, ack_key, at_seconds, ...).
	for key in entry.keys():
		var value = entry.get(key)
		if value is String:
			parts.append(value)
		elif value is int or value is float or value is bool:
			parts.append(str(value))
	var category := str(entry.get("category", ToastCenter.DEFAULT_CATEGORY))
	var severity := str(entry.get("severity", "info"))
	parts.append(category)
	parts.append(_notification_filter_value_text("category", category))
	parts.append(severity)
	if _toast_center != null:
		parts.append(_toast_center.severity_text(severity))
	else:
		parts.append(_severity_fallback(severity))
	if focus.is_empty():
		parts.append(_t("base.ui.notifications.search.anchor_absent", "no anchor"))
		parts.append(_t(
			"base.ui.notifications.no_location",
			"No camera location is recorded for this notification."
		))
	else:
		parts.append(_t("base.ui.notifications.search.anchor_present", "anchored"))
		parts.append("focus")
		parts.append(_t(
			"base.ui.notifications.row_action", "{row} · Look", {"row": ""}
		))
		parts.append(_t(
			"base.ui.notifications.a11y.row_action",
			"Activate to look at this notification's location"
		))
		for key in focus.keys():
			parts.append(str(key))
			parts.append(str(focus.get(key)))
	return "\n".join(parts).to_lower()


func _notification_category_choices() -> Array:
	return [NOTIFICATION_FILTER_ALL] + MenuSettings.NOTIFICATION_CATEGORIES


func _notification_severity_choices() -> Array:
	return [NOTIFICATION_FILTER_ALL] + ToastCenter.SEVERITIES


func _notification_filter_value_text(kind: String, value: String) -> String:
	if value == NOTIFICATION_FILTER_ALL:
		return _t("base.ui.notifications.filter.all", "All")
	if kind == "category":
		var category_fallback := value.capitalize()
		return _t(
			"base.ui.notifications.filter.category.value." + value,
			category_fallback
		)
	if _toast_center != null:
		return _toast_center.severity_text(value)
	return _severity_fallback(value)


func _severity_fallback(value: String) -> String:
	var fallback := value.capitalize() if ToastCenter.SEVERITIES.has(value) else "Info"
	return _t("base.ui.notifications.severity." + value, fallback)


func _notification_sort_value_text(mode: String) -> String:
	var fallback := mode.capitalize()
	if mode == NOTIFICATION_SORT_NEWEST:
		fallback = "Newest"
	elif mode == NOTIFICATION_SORT_OLDEST:
		fallback = "Oldest"
	return _t("base.ui.notifications.sort.value." + mode, fallback)


## Deterministic tie-breaker for primary sort keys: newer simulated day/time
## first, then higher sequence, then the stored arrival order. `-1` means `a`
## sorts before `b`.
func _notification_compare_newer_first(a: Dictionary, b: Dictionary) -> int:
	var a_entry: Dictionary = a.get("entry", {})
	var b_entry: Dictionary = b.get("entry", {})
	var a_day := int(a_entry.get("day", 1))
	var b_day := int(b_entry.get("day", 1))
	if a_day != b_day:
		return -1 if a_day > b_day else 1
	var a_at := float(a_entry.get("at_seconds", 0.0))
	var b_at := float(b_entry.get("at_seconds", 0.0))
	if not is_equal_approx(a_at, b_at):
		return -1 if a_at > b_at else 1
	var a_seq := int(a_entry.get("seq", 0))
	var b_seq := int(b_entry.get("seq", 0))
	if a_seq != b_seq:
		return -1 if a_seq > b_seq else 1
	var a_time := str(a_entry.get("time", "00:00"))
	var b_time := str(b_entry.get("time", "00:00"))
	if a_time != b_time:
		return -1 if a_time > b_time else 1
	return 0


## Total-order comparator over filtered candidate rows. Equal severity,
## category, or name never reorders arbitrarily because every branch falls
## through to the deterministic day/time/seq/arrival tie-breaker.
func _notification_sort_before(a: Dictionary, b: Dictionary) -> bool:
	var mode := _notification_sort_mode
	var compared := 0
	if mode == NOTIFICATION_SORT_OLDEST:
		compared = -_notification_compare_newer_first(a, b)
	elif mode == NOTIFICATION_SORT_SEVERITY:
		var a_severity := int(NOTIFICATION_SEVERITY_RANK.get(
			str((a.get("entry", {}) as Dictionary).get("severity", "info")), 0
		))
		var b_severity := int(NOTIFICATION_SEVERITY_RANK.get(
			str((b.get("entry", {}) as Dictionary).get("severity", "info")), 0
		))
		if a_severity != b_severity:
			compared = -1 if a_severity > b_severity else 1
	elif mode == NOTIFICATION_SORT_CATEGORY:
		var a_category := str((a.get("entry", {}) as Dictionary).get(
			"category", ToastCenter.DEFAULT_CATEGORY
		))
		var b_category := str((b.get("entry", {}) as Dictionary).get(
			"category", ToastCenter.DEFAULT_CATEGORY
		))
		if a_category != b_category:
			compared = -1 if a_category < b_category else 1
	elif mode == NOTIFICATION_SORT_NAME:
		var a_text := str((a.get("entry", {}) as Dictionary).get("text", ""))
		var b_text := str((b.get("entry", {}) as Dictionary).get("text", ""))
		var a_fold := a_text.to_lower()
		var b_fold := b_text.to_lower()
		if a_fold != b_fold:
			compared = -1 if a_fold < b_fold else 1
		elif a_text != b_text:
			compared = -1 if a_text < b_text else 1
	if compared == 0:
		compared = _notification_compare_newer_first(a, b)
	var a_index := int(a.get("history_index", 0))
	var b_index := int(b.get("history_index", 0))
	if compared == 0:
		if mode == NOTIFICATION_SORT_OLDEST:
			compared = -1 if a_index > b_index else (1 if a_index < b_index else 0)
		else:
			compared = -1 if a_index < b_index else (1 if a_index > b_index else 0)
	return compared < 0


func _apply_notification_sort_labels() -> void:
	if _notifications_sort_button == null:
		return
	var value := _notification_sort_value_text(_notification_sort_mode)
	var label := _t(
		"base.ui.notifications.sort.label",
		"Sort: {value}",
		{"value": value}
	)
	_notifications_sort_button.text = label
	_notifications_sort_button.accessibility_name = _notification_bounded(label)
	_notifications_sort_button.accessibility_description = _notification_bounded(
		_t(
			"base.ui.notifications.sort.a11y",
			"Sort notifications: {value}. Activate or Left/Right to cycle.",
			{"value": value}
		)
	)


func _apply_notification_filter_labels() -> void:
	if _notifications_category_filter_button == null \
			or _notifications_severity_filter_button == null:
		return
	var category_value := _notification_filter_value_text(
		"category", _notification_category_filter
	)
	var severity_value := _notification_filter_value_text(
		"severity", _notification_severity_filter
	)
	var category_label := _t(
		"base.ui.notifications.filter.category",
		"Category: {value}",
		{"value": category_value}
	)
	_notifications_category_filter_button.text = category_label
	_notifications_category_filter_button.accessibility_name = _notification_bounded(
		category_label
	)
	_notifications_category_filter_button.accessibility_description = _notification_bounded(
		_t(
			"base.ui.notifications.filter.category.a11y",
			"Category filter: {value}. Activate or Left/Right to cycle.",
			{"value": category_value}
		)
	)
	var severity_label := _t(
		"base.ui.notifications.filter.severity",
		"Severity: {value}",
		{"value": severity_value}
	)
	_notifications_severity_filter_button.text = severity_label
	_notifications_severity_filter_button.accessibility_name = _notification_bounded(
		severity_label
	)
	_notifications_severity_filter_button.accessibility_description = _notification_bounded(
		_t(
			"base.ui.notifications.filter.severity.a11y",
			"Severity filter: {value}. Activate or Left/Right to cycle.",
			{"value": severity_value}
		)
	)


## Closed neighbour ring used by Tab, Up/Down, and the four D-pad directions.
## Callers must attach the controls to the scene tree first.
func _wire_closed_ring(controls: Array) -> void:
	if controls.is_empty():
		return
	for index in controls.size():
		var previous: Control = controls[(index - 1 + controls.size()) % controls.size()]
		var next: Control = controls[(index + 1) % controls.size()]
		controls[index].focus_neighbor_top = previous.get_path()
		controls[index].focus_neighbor_bottom = next.get_path()
		controls[index].focus_neighbor_left = previous.get_path()
		controls[index].focus_neighbor_right = next.get_path()


func _apply_labels() -> void:
	var title := _t("base.ui.pause.title", "Paused")
	_title.text = title
	_root.accessibility_name = title
	_title.accessibility_name = title
	_title.accessibility_description = _bounded(_t("base.ui.pause.a11y.title", title))
	_panel.accessibility_name = title
	_panel.accessibility_description = _bounded(
		_t("base.ui.pause.a11y.panel", "Pause menu dialog")
	)

	var labels := {
		"resume": _t("base.ui.pause.resume", "Resume"),
		"save": _t("base.ui.pause.save", "Save Now"),
		"save_as": _t("base.ui.pause.save_as", "Save As…"),
		"notifications": _t("base.ui.notifications.button", "Notifications"),
		"report": _t("base.ui.pause.report", "Report a problem"),
		"controls": _t("base.ui.pause.controls", "Controls"),
		"reload_packs": _t("base.ui.pause.reload", "Reload content packs"),
		"restart": _t("base.ui.pause.restart", "Restart City"),
		"save_slot": _t("base.ui.pause.save_slot", "Save to slot {slot}", {"slot": str(_save_slot)}),
		"new_city": _t("base.ui.pause.new_city", "New City"),
		"main_menu": _t("base.ui.pause.main_menu", "Main Menu"),
		"quit": _t("base.ui.pause.quit", "Quit"),
	}
	var descriptions := {
		"resume": _t("base.ui.pause.a11y.resume", "Closes the pause menu and returns to the game"),
		"save": _t("base.ui.pause.a11y.save", "Saves the settlement immediately"),
		"save_as": _t("base.ui.pause.a11y.save_as", "Opens the Save As dialog to choose a slot and a name"),
		"notifications": _t("base.ui.notifications.a11y.button", "Opens the notification history"),
		"report": _t("base.ui.pause.a11y.report", "Collects a local bug report folder; nothing is uploaded"),
		"controls": _t("base.ui.pause.a11y.controls", "Opens the read-only controls reference"),
		"reload_packs": _t("base.ui.pause.a11y.reload", "Reloads resource and language packs without restarting the game or saving the settlement"),
		"restart": _t("base.ui.pause.a11y.restart", "Starts a fresh city from the founding site; unsaved changes are lost"),
		"save_slot": _t("base.ui.pause.a11y.save_slot", "Saves the settlement to slot {slot}", {"slot": str(_save_slot)}),
		"new_city": _t("base.ui.pause.a11y.new_city", "Starts a fresh city without restarting the game; unsaved progress is lost"),
		"main_menu": _t("base.ui.pause.a11y.main_menu", "Unpauses and opens the main menu"),
		"quit": _t("base.ui.pause.a11y.quit", "Closes the game"),
	}
	for index in _buttons.size():
		var id := str(BUTTON_IDS[index])
		var label := str(labels[id])
		_buttons[index].text = label
		_buttons[index].accessibility_name = label
		_buttons[index].accessibility_description = _bounded(str(descriptions[id]))
	_update_save_slot_label()

	_confirm_title.text = _t("base.ui.pause.restart.title", "Restart the city?")
	_confirm_body.text = _t(
		"base.ui.pause.restart.body",
		"Unsaved changes are discarded and a new city starts at the founding site. "
		+ "The saved slot is only replaced by the next autosave or manual save."
	)
	_confirm_title.accessibility_name = _confirm_title.text
	_confirm_title.accessibility_description = _bounded(_confirm_title.text)
	_confirm_body.accessibility_name = _t("base.ui.pause.a11y.restart_body", "Restart warning")
	_confirm_body.accessibility_description = _bounded(_confirm_body.text)
	_confirm_panel.accessibility_name = _confirm_title.text
	_confirm_panel.accessibility_description = _bounded(_confirm_body.text)
	var confirm_labels := {
		"confirm_cancel": _t("base.ui.pause.restart.cancel", "Cancel"),
		"confirm_restart": _t("base.ui.pause.restart.confirm", "Restart"),
	}
	var confirm_descriptions := {
		"confirm_cancel": _t("base.ui.pause.a11y.restart_cancel", "Keeps the current city"),
		"confirm_restart": _t("base.ui.pause.a11y.restart_confirm", "Discards the current city and starts a fresh one"),
	}
	for index in _confirm_buttons.size():
		var confirm_id := str(CONFIRM_IDS[index])
		var confirm_label := str(confirm_labels[confirm_id])
		_confirm_buttons[index].text = confirm_label
		_confirm_buttons[index].accessibility_name = confirm_label
		_confirm_buttons[index].accessibility_description = _bounded(str(confirm_descriptions[confirm_id]))

	_apply_quit_confirm_labels()

	_apply_new_city_labels()

	_apply_save_as_labels()

	_apply_notifications_labels()

	_apply_report_labels()
	if _controls != null:
		_controls.configure(_i18n)

	_settings_label.text = _t("base.ui.pause.settings", "Gameplay & audio")
	_settings_label.accessibility_name = _settings_label.text
	_settings_label.accessibility_description = _bounded(
		_t("base.ui.pause.a11y.audio", "Gameplay and audio settings")
	)
	_volume_label.text = _t("base.ui.pause.volume", "Volume")
	_volume_label.accessibility_name = _volume_label.text
	_volume_label.accessibility_description = _bounded(
		_t("base.ui.pause.a11y.volume_label", "Master volume label")
	)
	_autosave_label.text = _t("base.ui.pause.autosave", "Autosave")
	_autosave_label.accessibility_name = _autosave_label.text
	_autosave_label.accessibility_description = _bounded(
		_t("base.ui.pause.a11y.autosave_label", "Autosave cadence label")
	)
	_mute_toggle.text = _t("base.ui.pause.mute", "Mute")
	_sound_cues_label.text = _t("base.ui.pause.sound_cues", "Sound cues")
	_sound_cues_label.accessibility_name = _sound_cues_label.text
	_sound_cues_label.accessibility_description = _bounded(
		_t("base.ui.pause.a11y.sound_cues_label", "Sound cues label")
	)
	_sound_cue_volume_label.text = _t(
		"base.ui.pause.sound_cue_volume", "Sound cue volume"
	)
	_sound_cue_volume_label.accessibility_name = _sound_cue_volume_label.text
	_sound_cue_volume_label.accessibility_description = _bounded(
		_t("base.ui.pause.a11y.sound_cue_volume_label", "Sound cue volume label")
	)
	_edge_scroll_label.text = _t(
		"base.ui.menu.settings.camera_edge_scroll", "Edge scroll"
	)
	_edge_scroll_label.accessibility_name = _edge_scroll_label.text
	_edge_scroll_label.accessibility_description = _bounded(_t(
		"base.ui.menu.a11y.camera_edge_scroll_hint",
		"Pans the camera when the pointer touches a screen edge; Off disables edge scrolling"
	))
	_zoom_cursor_label.text = _t(
		"base.ui.menu.settings.camera_zoom_to_cursor", "Zoom to cursor"
	)
	_zoom_cursor_label.accessibility_name = _zoom_cursor_label.text
	_zoom_cursor_label.accessibility_description = _bounded(_t(
		"base.ui.menu.a11y.camera_zoom_to_cursor_hint",
		"Zooming keeps the ground point under the pointer fixed; Off zooms toward the screen centre"
	))
	_update_camera_views_text()
	_update_autosave_option_text()
	_update_camera_option_text()
	_update_sound_option_text()
	_update_settings_labels()

	var settings_name := _t("base.ui.pause.settings_button", "Settings")
	_settings_button.text = settings_name
	_settings_button.accessibility_name = settings_name
	_settings_button.accessibility_description = _bounded(_t(
		"base.ui.pause.a11y.settings_disabled",
		"Full settings are available from the Main Menu. Audio, autosave, and camera rows are in this pause menu."
	))
	_settings_note.text = _t(
		"base.ui.pause.settings_notice",
		"Full settings: Main Menu. Audio, autosave, and camera rows are below."
	)
	_settings_note.accessibility_name = _t(
		"base.ui.pause.a11y.settings_notice",
		"Settings notice"
	)
	_settings_note.accessibility_description = _bounded(_settings_note.text)

	_hint.text = _t("base.ui.pause.hint", "Up/Down or D-pad: focus · Left/Right: volume · Enter/A: choose · Esc/B: resume")
	_hint.accessibility_name = _t("base.ui.pause.a11y.hint", "Pause menu controls")
	_hint.accessibility_description = _bounded(_hint.text)
	_status.accessibility_name = _t("base.ui.pause.a11y.status", "Pause menu status")
	_status.accessibility_description = _bounded(_status.text)


func _update_settings_labels() -> void:
	if _volume_value == null:
		return
	_volume_value.text = "%d%%" % _volume
	var state := _t("base.ui.pause.a11y.on", "on") if _muted \
		else _t("base.ui.pause.a11y.off", "off")
	_volume_slider.accessibility_name = _t("base.ui.pause.volume", "Volume")
	_volume_slider.accessibility_description = _bounded(_t(
		"base.ui.pause.a11y.volume",
		"Master volume, {volume} percent",
		{"volume": str(_volume)}
	))
	var cadence := _autosave_choice_text()
	_autosave_option.accessibility_name = _t("base.ui.pause.autosave", "Autosave")
	_autosave_option.accessibility_description = _bounded(_t(
		"base.ui.pause.a11y.autosave",
		"Autosave cadence: {value}",
		{"value": cadence}
	))
	_mute_toggle.accessibility_name = _t("base.ui.pause.mute", "Mute")
	_mute_toggle.accessibility_description = _bounded(_t(
		"base.ui.pause.a11y.mute",
		"Mute all game audio ({state})",
		{"state": state}
	))
	_sound_cues_option.accessibility_name = _sound_cues_label.text
	_sound_cues_option.accessibility_description = _bounded(_t(
		"base.ui.pause.a11y.sound_cues",
		"Short synthesized UI and city sound cues ({state})",
		{"state": _on_off_state_text(_sound_cues)}
	))
	_sound_cue_volume_value.text = "%d%%" % _sound_cue_volume
	_sound_cue_volume_slider.accessibility_name = _sound_cue_volume_label.text
	_sound_cue_volume_slider.accessibility_description = _bounded(_t(
		"base.ui.pause.a11y.sound_cue_volume",
		"Sound cue playback volume, {volume} percent",
		{"volume": str(_sound_cue_volume)}
	))
	_edge_scroll_option.accessibility_name = _edge_scroll_label.text
	_edge_scroll_option.accessibility_description = _bounded(_t(
		"base.ui.pause.a11y.edge_scroll",
		"Edge scroll: {state}",
		{"state": _on_off_state_text(_camera_edge_scroll)}
	))
	_zoom_cursor_option.accessibility_name = _zoom_cursor_label.text
	_zoom_cursor_option.accessibility_description = _bounded(_t(
		"base.ui.pause.a11y.zoom_cursor",
		"Zoom to cursor: {state}",
		{"state": _on_off_state_text(_camera_zoom_to_cursor)}
	))


func _on_off_state_text(enabled: bool) -> String:
	return _t(
		"base.ui.pause.a11y.on" if enabled else "base.ui.pause.a11y.off",
		"on" if enabled else "off"
	)


## Localized label for the currently selected cadence.
func _autosave_choice_text() -> String:
	return _t(
		"base.ui.menu.settings.autosave." + str(_autosave_seconds),
		str(_autosave_seconds)
	)


## Rebuild the four option labels after a locale change, then restore the
## selection without firing `item_selected`.
func _update_autosave_option_text() -> void:
	if _autosave_option == null:
		return
	_updating_settings_ui = true
	for index in MenuSettings.AUTOSAVE_CHOICES.size():
		_autosave_option.set_item_text(index, _t(
			"base.ui.menu.settings.autosave."
			+ str(MenuSettings.AUTOSAVE_CHOICES[index]),
			str(MenuSettings.AUTOSAVE_CHOICES[index])
		))
	_autosave_option.select(MenuSettings.autosave_index(_autosave_seconds))
	_updating_settings_ui = false


## Rebuild the two camera option labels after a locale change, then restore the
## selections without firing `item_selected`.
func _update_camera_option_text() -> void:
	if _edge_scroll_option == null or _zoom_cursor_option == null:
		return
	_updating_settings_ui = true
	_edge_scroll_option.set_item_text(
		0, _t("base.ui.menu.settings.camera_edge_scroll.on", "On")
	)
	_edge_scroll_option.set_item_text(
		1, _t("base.ui.menu.settings.camera_edge_scroll.off", "Off")
	)
	_edge_scroll_option.select(0 if _camera_edge_scroll else 1)
	_zoom_cursor_option.set_item_text(
		0, _t("base.ui.menu.settings.camera_zoom_to_cursor.on", "On")
	)
	_zoom_cursor_option.set_item_text(
		1, _t("base.ui.menu.settings.camera_zoom_to_cursor.off", "Off")
	)
	_zoom_cursor_option.select(0 if _camera_zoom_to_cursor else 1)
	_updating_settings_ui = false


## Localized labels and bounded a11y copy for the camera-view Copy/Export pair.
func _update_camera_views_text() -> void:
	if _camera_views_copy == null or _camera_views_export == null:
		return
	var a11y: Dictionary = CameraPresets.action_a11y(_i18n)
	var copy_a11y: Dictionary = a11y.get("copy", {}) as Dictionary
	var export_a11y: Dictionary = a11y.get("export", {}) as Dictionary
	_camera_views_copy.text = _t(
		"base.ui.camera.export.copy", "Copy views"
	)
	_camera_views_copy.accessibility_name = _bounded(
		str(copy_a11y.get("name", _camera_views_copy.text))
	)
	_camera_views_copy.accessibility_description = _bounded(
		str(copy_a11y.get("description", ""))
	)
	_camera_views_export.text = _t(
		"base.ui.camera.export.export", "Export views"
	)
	_camera_views_export.accessibility_name = _bounded(
		str(export_a11y.get("name", _camera_views_export.text))
	)
	_camera_views_export.accessibility_description = _bounded(
		str(export_a11y.get("description", ""))
	)
	if _camera_views_status != null:
		_camera_views_status.accessibility_name = _bounded(_t(
			"base.ui.camera.export.a11y_status",
			"Camera view export status"
		))


## The active slot's views from the world provider, or an empty dictionary
## when no world wired one. The provider is read-only: this never stores,
## recalls, or clears a preset.
func _camera_views_data() -> Dictionary:
	if not _camera_views_callback.is_valid():
		return {}
	var data = _camera_views_callback.call()
	if not (data is Dictionary):
		return {}
	var views = (data as Dictionary).get("views", [])
	if not (views is Array):
		views = []
	return {
		"slot": int((data as Dictionary).get("slot", 0)),
		"views": (views as Array).duplicate(true),
	}


func _set_camera_views_status(text: String) -> void:
	if _camera_views_status == null:
		return
	_camera_views_status.text = text.strip_edges()
	_camera_views_status.accessibility_description = _bounded(
		_camera_views_status.text
	)


## Copy every modeled camera view of the active slot as TSV. Headless or a
## refused seam reports the honest unavailable status.
func _copy_camera_views() -> Dictionary:
	var data := _camera_views_data()
	if data.is_empty():
		_set_camera_views_status(_t(
			"base.ui.camera.export.unavailable", "Camera views unavailable."
		))
		return {}
	var result: Dictionary = CameraPresets.copy_export(
		_i18n,
		int(data.get("slot", 0)),
		data.get("views", []),
		_clipboard_writer
	)
	_camera_views_last_copy = result.duplicate(true)
	_set_camera_views_status(CameraPresets.copy_status_text(_i18n, result))
	return result


## Export every modeled camera view of the active slot through the atomic
## `.tmp` + rename path in `CameraPresets`.
func _export_camera_views() -> Dictionary:
	var data := _camera_views_data()
	if data.is_empty():
		_set_camera_views_status(_t(
			"base.ui.camera.export.unavailable", "Camera views unavailable."
		))
		return {}
	var result: Dictionary = CameraPresets.export_tsv(
		_i18n, int(data.get("slot", 0)), data.get("views", [])
	)
	_camera_views_last_export = result.duplicate(true)
	_set_camera_views_status(CameraPresets.export_status_text(_i18n, result))
	return result


## Headless test hook for the clipboard; an invalid Callable restores the
## DisplayServer path.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


func camera_views_snapshot() -> Dictionary:
	var data := _camera_views_data()
	var views: Array = data.get("views", []) if not data.is_empty() else []
	return {
		"available": not data.is_empty(),
		"slot": int(data.get("slot", 0)) if not data.is_empty() else 0,
		"views": views.size(),
		"copy": _camera_views_last_copy.duplicate(true),
		"export": _camera_views_last_export.duplicate(true),
		"status": _camera_views_status.text if _camera_views_status != null else "",
		"text": CameraPresets.last_copied_text(),
		"path": CameraPresets.last_export_path(),
	}


func _update_sound_option_text() -> void:
	if _sound_cues_option == null:
		return
	_updating_settings_ui = true
	_sound_cues_option.set_item_text(
		0, _t("base.ui.menu.settings.sound_cues.on", "On")
	)
	_sound_cues_option.set_item_text(
		1, _t("base.ui.menu.settings.sound_cues.off", "Off")
	)
	_sound_cues_option.select(0 if _sound_cues else 1)
	_updating_settings_ui = false


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	return str(_i18n.t(key, values))


## The button label and its screen-reader copy both name the slot the next
## press will write. Called on configure, on open, and after every attempt.
func _update_save_slot_label() -> void:
	var index := BUTTON_IDS.find("save_slot")
	if index < 0 or index >= _buttons.size():
		return
	var label := _t(
		"base.ui.pause.save_slot",
		"Save to slot {slot}",
		{"slot": str(_save_slot)}
	)
	_buttons[index].text = label
	_buttons[index].accessibility_name = label
	_buttons[index].accessibility_description = _bounded(_t(
		"base.ui.pause.a11y.save_slot",
		"Saves the settlement to slot {slot}",
		{"slot": str(_save_slot)}
	))


## Dialog chrome and button copy for the quit-to-menu confirmation. The body is
## refreshed separately because it depends on the live dirty flag.
func _apply_quit_confirm_labels() -> void:
	if _quit_root == null:
		return
	_quit_title.text = _t("base.ui.pause.quit_confirm.title", "Leave to the main menu?")
	_quit_title.accessibility_name = _quit_title.text
	_quit_title.accessibility_description = _bounded(_quit_title.text)
	_quit_root.accessibility_name = _quit_title.text
	_quit_root.accessibility_description = _bounded(
		_t("base.ui.pause.a11y.quit_confirm_body", "Main menu warning")
	)
	_quit_panel.accessibility_name = _quit_title.text
	var quit_labels := {
		"quit_cancel": _t("base.ui.pause.quit_confirm.cancel", "Cancel"),
		"quit_confirm": _t("base.ui.pause.quit_confirm.confirm", "Main Menu"),
	}
	var quit_descriptions := {
		"quit_cancel": _t("base.ui.pause.a11y.quit_confirm_cancel", "Keeps the current world open"),
		"quit_confirm": _t(
			"base.ui.pause.a11y.quit_confirm_confirm",
			"Leaves the world and opens the main menu"
		),
	}
	for index in _quit_buttons.size():
		var id := str(QUIT_CONFIRM_IDS[index])
		var label := str(quit_labels[id])
		_quit_buttons[index].text = label
		_quit_buttons[index].accessibility_name = label
		_quit_buttons[index].accessibility_description = _bounded(str(quit_descriptions[id]))
	_update_quit_confirm_text()


## Plain copy when the world matches its last save; the explicit warning when
## the world's existing dirty flag reports unsaved changes. The dialog never
## triggers a save, so confirming with a dirty world is a real loss.
func _update_quit_confirm_text() -> void:
	if _quit_body == null:
		return
	_quit_body.text = _t(
		"base.ui.pause.quit_confirm.body_dirty",
		"Unsaved changes will be lost."
	) if _quit_dirty else _t(
		"base.ui.pause.quit_confirm.body",
		"Return to the main menu? Your last save is kept."
	)
	_quit_body.accessibility_name = _t(
		"base.ui.pause.a11y.quit_confirm_body", "Main menu warning"
	)
	_quit_body.accessibility_description = _bounded(_quit_body.text)
	_quit_panel.accessibility_description = _bounded(_quit_body.text)


## Dialog chrome and button copy for the New City confirmation. The body is a
## fixed warning: the dialog never saves, so confirming always costs unsaved
## progress.
func _apply_new_city_labels() -> void:
	if _new_city_root == null:
		return
	var title := _t("base.ui.pause.new_city.title", "Start a new city?")
	_new_city_title.text = title
	_new_city_title.accessibility_name = title
	_new_city_title.accessibility_description = _bounded(title)
	_new_city_root.accessibility_name = title
	_new_city_root.accessibility_description = _bounded(
		_t("base.ui.pause.a11y.new_city_body", "New City warning")
	)
	_new_city_body.text = _t(
		"base.ui.pause.new_city.body", "Unsaved progress is lost."
	)
	_new_city_body.accessibility_name = _t(
		"base.ui.pause.a11y.new_city_body", "New City warning"
	)
	_new_city_body.accessibility_description = _bounded(_new_city_body.text)
	_new_city_panel.accessibility_name = title
	_new_city_panel.accessibility_description = _bounded(_new_city_body.text)
	var new_city_labels := {
		"new_city_cancel": _t("base.ui.pause.new_city.cancel", "Cancel"),
		"new_city_confirm": _t("base.ui.pause.new_city.confirm", "New City"),
	}
	var new_city_descriptions := {
		"new_city_cancel": _t("base.ui.pause.a11y.new_city_cancel", "Keeps the current city open"),
		"new_city_confirm": _t(
			"base.ui.pause.a11y.new_city_confirm",
			"Discards unsaved progress and starts a fresh city"
		),
	}
	for index in _new_city_buttons.size():
		var id := str(NEW_CITY_CONFIRM_IDS[index])
		var label := str(new_city_labels[id])
		_new_city_buttons[index].text = label
		_new_city_buttons[index].accessibility_name = label
		_new_city_buttons[index].accessibility_description = _bounded(
			str(new_city_descriptions[id])
		)


## Dialog chrome and the overwrite question. Row text is refreshed separately
## because it depends on the live slot states.
func _apply_save_as_labels() -> void:
	if _save_as_root == null:
		return
	var title := _t("base.ui.pause.save_as.title", "Save As")
	_save_as_title.text = title
	_save_as_title.accessibility_name = title
	_save_as_title.accessibility_description = _bounded(
		_t("base.ui.pause.save_as.a11y.title", "Save As dialog")
	)
	_save_as_root.accessibility_name = title
	_save_as_root.accessibility_description = _bounded(
		_t("base.ui.pause.save_as.a11y.hint", "Choose a slot, type a name, then save.")
	)
	_save_as_panel.accessibility_name = title
	_save_as_panel.accessibility_description = _bounded(
		_t("base.ui.pause.save_as.a11y.hint", "Choose a slot, type a name, then save.")
	)
	_save_as_hint.text = _t(
		"base.ui.pause.save_as.hint", "Choose a slot, type a name, then Save."
	)
	_save_as_hint.accessibility_name = _save_as_hint.text
	_save_as_hint.accessibility_description = _bounded(_save_as_hint.text)
	_save_as_name_label.text = _t("base.ui.pause.save_as.name", "Name")
	_save_as_name_label.accessibility_name = _save_as_name_label.text
	_save_as_name_label.accessibility_description = _bounded(
		_t("base.ui.pause.save_as.a11y.name", "Save name")
	)
	_save_as_name.placeholder_text = _t(
		"base.ui.pause.save_as.name_placeholder", "Name (optional)"
	)
	_save_as_name.accessibility_name = _t("base.ui.pause.save_as.name", "Name")
	_save_as_name.accessibility_description = _bounded(
		_t("base.ui.pause.save_as.a11y.name", "Save name")
	)
	_save_as_save.text = _t("base.ui.pause.save_as.save", "Save")
	_save_as_save.accessibility_name = _save_as_save.text
	_save_as_save.accessibility_description = _bounded(
		_t("base.ui.pause.save_as.a11y.save", "Saves the settlement to the chosen slot")
	)
	_save_as_cancel.text = _t("base.ui.pause.save_as.cancel", "Cancel")
	_save_as_cancel.accessibility_name = _save_as_cancel.text
	_save_as_cancel.accessibility_description = _bounded(
		_t("base.ui.pause.save_as.a11y.cancel", "Closes Save As without writing")
	)
	_save_as_status.accessibility_name = _t(
		"base.ui.pause.save_as.a11y.status", "Save As status"
	)
	_save_as_status.accessibility_description = _bounded(_save_as_status.text)
	var confirm_labels := {
		"overwrite_cancel": _t("base.ui.pause.save_as.overwrite.cancel", "Cancel"),
		"overwrite": _t("base.ui.pause.save_as.overwrite.confirm", "Overwrite"),
	}
	var confirm_descriptions := {
		"overwrite_cancel": _t(
			"base.ui.pause.save_as.a11y.overwrite_cancel",
			"Keeps the existing save in the slot"
		),
		"overwrite": _t(
			"base.ui.pause.save_as.a11y.overwrite",
			"Confirms overwriting the occupied slot"
		),
	}
	for index in _save_as_confirm_buttons.size():
		var id := str(SAVE_AS_CONFIRM_IDS[index])
		_save_as_confirm_buttons[index].text = str(confirm_labels[id])
		_save_as_confirm_buttons[index].accessibility_name = str(confirm_labels[id])
		_save_as_confirm_buttons[index].accessibility_description = _bounded(
			str(confirm_descriptions[id])
		)
	_update_save_as_confirm_text()
	_refresh_save_as_rows()


## Public hook the world calls after recording a toast, resetting history, or
## changing photo mode. While the panel is open, newly recorded entries are
## acknowledged immediately; the badge hides under photo mode.
func refresh_notification_unread() -> void:
	if _toast_center != null and _notifications_open \
			and _toast_center.has_method("mark_all_read"):
		_toast_center.mark_all_read()
	_apply_notifications_button_labels()


func set_photo_mode_active(active: bool) -> void:
	_photo_mode_active = active
	_apply_notifications_button_labels()


## Refresh the Notifications row text, badge, and unread a11y copy from the
## model. The badge displays `N` (history is capped at 50, so the 99+ overflow
## helper stays bounded for any direct call).
func _apply_notifications_button_labels() -> void:
	var index := BUTTON_IDS.find("notifications")
	if index < 0 or index >= _buttons.size() or _buttons[index] == null:
		return
	var button: Button = _buttons[index]
	var base_label := _t("base.ui.notifications.button", "Notifications")
	button.text = base_label
	var unread := 0
	if _toast_center != null and _toast_center.has_method("unread_count"):
		unread = maxi(0, int(_toast_center.unread_count()))
	var show_badge := unread > 0 and not _photo_mode_active
	if _notifications_badge != null:
		_notifications_badge.visible = show_badge
		_notifications_badge.text = _unread_badge_text(unread) if show_badge else ""
		_notifications_badge.accessibility_name = (
			_notification_bounded(_t(
				"base.ui.notifications.a11y.unread_badge",
				"Unread notifications: {count}",
				{"count": str(unread)}
			))
			if show_badge
			else ""
		)
		_notifications_badge.accessibility_description = _notifications_badge.accessibility_name
	if unread > 0 and not _photo_mode_active:
		var count_text := str(unread)
		button.accessibility_name = _notification_bounded(_t(
			"base.ui.notifications.a11y.button_unread",
			"Notifications, {count} unread",
			{"count": count_text}
		))
		button.accessibility_description = _bounded(_t(
			"base.ui.notifications.a11y.button_unread_desc",
			"Opens the notification history. {count} unread notifications.",
			{"count": count_text}
		))
	else:
		button.accessibility_name = base_label
		button.accessibility_description = _bounded(
			_t("base.ui.notifications.a11y.button", "Opens the notification history")
		)


static func _unread_badge_text(count: int) -> String:
	if count <= 0:
		return ""
	if count > 99:
		return "99+"
	return str(count)


## Panel chrome and the two actions. Entry rows are localized by the model in
## `_refresh_notifications`, so a locale change only has to relabel the shell.
func _apply_notifications_labels() -> void:
	if _notifications_root == null:
		return
	var title := _t("base.ui.notifications.title", "Notifications")
	_notifications_title.text = title
	_notifications_title.accessibility_name = _notification_bounded(title)
	_notifications_title.accessibility_description = _notification_bounded(title)
	_notifications_root.accessibility_name = _notification_bounded(title)
	_notifications_root.accessibility_description = _notification_bounded(
		_t("base.ui.notifications.a11y.panel", "Notification history list")
	)
	_notifications_panel.accessibility_name = _notification_bounded(title)
	_notifications_panel.accessibility_description = _notification_bounded(
		_t("base.ui.notifications.a11y.panel", "Notification history list")
	)
	_notifications_hint.text = _t(
		"base.ui.notifications.hint", "Up/Down: browse · Enter: look · Esc: close"
	)
	_notifications_hint.accessibility_name = _notification_bounded(_t(
		"base.ui.notifications.a11y.hint", "Notification history controls"
	))
	_notifications_hint.accessibility_description = _notification_bounded(
		_notifications_hint.text
	)
	_notifications_status.accessibility_name = _notification_bounded(_t(
		"base.ui.notifications.a11y.status", "Notification history status"
	))
	_notifications_status.accessibility_description = _notification_bounded(
		_notifications_status.text
	)
	_notifications_clear.text = _t("base.ui.notifications.clear", "Clear all")
	_notifications_clear.accessibility_name = _notification_bounded(
		_notifications_clear.text
	)
	_notifications_clear.accessibility_description = _notification_bounded(
		_t("base.ui.notifications.a11y.clear", "Clears every notification")
	)
	_notifications_close.text = _t("base.ui.notifications.close", "Close")
	_notifications_close.accessibility_name = _notification_bounded(
		_notifications_close.text
	)
	_notifications_close.accessibility_description = _notification_bounded(
		_t("base.ui.notifications.a11y.close", "Closes the notification history")
	)
	if _notifications_copy != null:
		_notifications_copy.text = _t("base.ui.notifications.copy", "Copy")
		_notifications_copy.accessibility_name = _notification_bounded(
			_notifications_copy.text
		)
		_notifications_copy.accessibility_description = _notification_bounded(
			_t(
				"base.ui.notifications.copy_desc",
				"Copy the visible notifications to the clipboard."
			)
		)
	if _notifications_export != null:
		_notifications_export.text = _t(
			"base.ui.notifications.export", "Export TSV"
		)
		_notifications_export.accessibility_name = _notification_bounded(
			_notifications_export.text
		)
		_notifications_export.accessibility_description = _notification_bounded(
			_t(
				"base.ui.notifications.export_desc",
				"Save the visible notifications as a TSV file."
			)
		)
	_apply_notification_filter_labels()
	_apply_notification_sort_labels()
	_apply_notification_search_labels()
	_apply_notifications_button_labels()


## Search field chrome, placeholder, and bounded a11y copy. The query text is
## owned by the LineEdit and mirrored in `_notification_search`; this never
## overwrites what the player typed.
func _apply_notification_search_labels() -> void:
	if _notifications_search_edit == null:
		return
	var placeholder := _t(
		"base.ui.notifications.search.placeholder", "Search notifications"
	)
	_notifications_search_edit.placeholder_text = placeholder
	_notifications_search_edit.accessibility_name = _notification_bounded(_t(
		"base.ui.notifications.search.a11y_name", "Search notifications"
	))
	_notifications_search_edit.accessibility_description = _notification_bounded(
		_t(
			"base.ui.notifications.search.a11y",
			"Type to filter notifications by message, category, severity, or anchor."
		)
	)
	if _notifications_search_clear != null:
		_notifications_search_clear.text = _t(
			"base.ui.notifications.search.clear", "Clear search"
		)
		_notifications_search_clear.accessibility_name = _notification_bounded(
			_notifications_search_clear.text
		)
		_notifications_search_clear.accessibility_description = _notification_bounded(
			_t(
				"base.ui.notifications.search.clear_a11y",
				"Clear the notification search query."
			)
		)


## Report-dialog chrome and the live inclusion preview. Privacy copy depends on
## `[privacy] crash_reports`, so it is refreshed on every open as well.
func _apply_report_labels() -> void:
	if _report_root_panel == null:
		return
	var title := _t("base.ui.pause.report.title", "Report a problem")
	_report_title.text = title
	_report_title.accessibility_name = title
	_report_title.accessibility_description = _bounded(
		_t("base.ui.pause.report.a11y.title", "Local bug report bundle dialog")
	)
	_report_root_panel.accessibility_name = title
	_report_root_panel.accessibility_description = _bounded(
		_t("base.ui.pause.report.a11y.panel", "Collects local diagnostic files; nothing is uploaded")
	)
	_report_panel.accessibility_name = title
	_report_hint.text = _t(
		"base.ui.pause.report.hint",
		"Creates one local folder with this report. Review it before sharing it. Nothing is uploaded."
	)
	_report_hint.accessibility_name = _report_hint.text
	_report_hint.accessibility_description = _bounded(_report_hint.text)
	_report_screenshot_toggle.text = _t(
		"base.ui.pause.report.screenshot", "Include a screenshot of the current frame"
	)
	_report_screenshot_toggle.accessibility_name = _report_screenshot_toggle.text
	_report_screenshot_toggle.accessibility_description = _bounded(
		_t("base.ui.pause.report.a11y.screenshot", "Off by default; adds one PNG of the current frame")
	)
	_report_consent_toggle.text = _t(
		"base.ui.pause.report.consent", "Include the current save and recent logs"
	)
	_report_copy.text = _t("base.ui.pause.report.copy", "Copy")
	_report_copy.accessibility_name = _bounded(
		_t("base.ui.pause.report.export.a11y.copy", "Copy the bundle file list")
	)
	_report_copy.accessibility_description = _bounded(
		_t(
			"base.ui.pause.report.export.a11y.copy_desc",
			"Copies every bundle file row as TSV text."
		)
	)
	_report_export.text = _t("base.ui.pause.report.export", "Export TSV")
	_report_export.accessibility_name = _bounded(
		_t("base.ui.pause.report.export.a11y.export", "Export the bundle file list")
	)
	_report_export.accessibility_description = _bounded(
		_t(
			"base.ui.pause.report.export.a11y.export_desc",
			"Writes every bundle file row to a TSV file."
		)
	)
	_report_write.text = _t("base.ui.pause.report.write", "Write bundle")
	_report_write.accessibility_name = _report_write.text
	_report_write.accessibility_description = _bounded(
		_t("base.ui.pause.report.a11y.write", "Writes the listed files to a local folder")
	)
	_report_cancel.text = _t("base.ui.pause.report.cancel", "Cancel")
	_report_cancel.accessibility_name = _report_cancel.text
	_report_cancel.accessibility_description = _bounded(
		_t("base.ui.pause.report.a11y.cancel", "Closes the report dialog without writing")
	)
	_report_status.accessibility_name = _t(
		"base.ui.pause.report.a11y.status", "Report status"
	)
	_report_status.accessibility_description = _bounded(_report_status.text)
	_refresh_report_preview()


func _report_mode() -> String:
	var state: Dictionary = MenuSettings.load_from(_settings_path)
	return BugBundle.sanitize_mode(
		state.get("crash_reports", MenuSettings.DEFAULT_CRASH_REPORTS)
	)


## World-owned tick/day/save plus the pause menu's own settings path and locale.
func _report_context() -> Dictionary:
	var context := {}
	if _report_callback.is_valid():
		var result = _report_callback.call()
		if result is Dictionary:
			context = (result as Dictionary).duplicate(true)
	context["settings_path"] = _settings_path
	if str(context.get("locale", "")).is_empty():
		context["locale"] = _i18n.locale() if _i18n != null else OS.get_locale()
	if str(context.get("profile", "")).is_empty():
		context["profile"] = OS.get_environment("TOWNSMITH_PROFILE").to_lower()
		if str(context["profile"]).is_empty():
			context["profile"] = "default"
	return context


## The shared read-only plan behind the preview and the Copy / Export TSV
## model. Resolves the log path the same way the writer does, without writing.
func _report_plan() -> Dictionary:
	var context := _report_context()
	var log_path := str(context.get("log_path", ""))
	if log_path.is_empty():
		log_path = BugBundle.new().find_log_path()
	context["log_path"] = log_path
	return BugBundle.plan({
		"context": context,
		"mode": _report_mode(),
		"include_save_logs": _report_include_save_logs(),
		"screenshot": _report_screenshot_toggle != null \
			and _report_screenshot_toggle.button_pressed,
	})


## The exact list the manifest/write step will produce for the current toggles.
func _report_preview_items() -> Array:
	var plan_data := _report_plan()
	var items: Array = ["manifest.json"]
	if bool((plan_data.get("screenshot", {}) as Dictionary).get("included", false)):
		items.append("screenshot.png")
	var save: Dictionary = plan_data.get("save", {})
	match str(save.get("reason", "")):
		"included":
			items.append("save.json")
		"unsaved":
			items.append(_t("base.ui.pause.report.save_unsaved", "save (city not saved yet)"))
		"too_large":
			items.append(_t("base.ui.pause.report.save_too_large", "save (too large; noted instead)"))
	if _report_include_save_logs():
		if bool((plan_data.get("log", {}) as Dictionary).get("included", false)):
			items.append("log.txt")
		else:
			items.append(_t("base.ui.pause.report.log_unavailable", "log (none found)"))
	return items


func _report_include_save_logs() -> bool:
	match _report_mode():
		"always":
			return true
		"ask":
			return _report_consent_toggle != null and _report_consent_toggle.button_pressed
		_:
			return false


## Recompute visibility (the ask-only consent row), labels, and the preview.
func _refresh_report_preview() -> void:
	if _report_root_panel == null:
		return
	var mode := _report_mode()
	if _report_consent_toggle != null:
		_report_consent_toggle.visible = mode == "ask"
		_report_consent_toggle.accessibility_name = _t(
			"base.ui.pause.report.consent", "Include the current save and recent logs"
		)
		_report_consent_toggle.accessibility_description = _bounded(
			_t(
				"base.ui.pause.report.a11y.consent",
				"One-time choice for this bundle; off excludes both the save and the logs"
			)
		)
	var privacy_text := ""
	match mode:
		"off":
			privacy_text = _t(
				"base.ui.pause.report.privacy_off",
				"Privacy: crash reports are Off, so the save and logs are excluded."
			)
		"always":
			privacy_text = _t(
				"base.ui.pause.report.privacy_always",
				"Privacy: crash reports are Always, so the save and logs are included."
			)
		_:
			privacy_text = _t(
				"base.ui.pause.report.privacy_ask",
				"Privacy: Ask. Choose once whether this bundle includes the save and logs."
			)
	_report_privacy.text = privacy_text
	_report_privacy.accessibility_name = privacy_text
	_report_privacy.accessibility_description = _bounded(privacy_text)
	var items := _report_preview_items()
	var preview := _t(
		"base.ui.pause.report.preview",
		"Will include: {items}",
		{"items": ", ".join(items)}
	)
	_report_preview.text = preview
	_report_preview.accessibility_name = preview
	_report_preview.accessibility_description = _bounded(preview)
	_report_focusables = []
	_report_focusables.append(_report_screenshot_toggle)
	if mode == "ask":
		_report_focusables.append(_report_consent_toggle)
	_report_focusables.append(_report_copy)
	_report_focusables.append(_report_export)
	_report_focusables.append(_report_write)
	_report_focusables.append(_report_cancel)
	_wire_closed_ring(_report_focusables)


func _on_report_option_toggled(_pressed: bool) -> void:
	_refresh_report_preview()


## Point the writer at an isolated root. The smoke uses a private directory; an
## empty path restores `user://reports`.
func set_reports_root(path: String) -> void:
	_report_root = path if not path.is_empty() else BugBundle.default_root()


# --- report dialog ---------------------------------------------------------

## Open the report dialog from the pause ring. One modal at a time; the ask
## consent row starts unchecked so the player opts in explicitly.
func open_report() -> bool:
	if not _open or _report_open:
		return false
	if _confirm_open or _save_as_open or _quit_confirm_open or _notifications_open:
		return false
	_report_open = true
	_report_screenshot_toggle.set_pressed_no_signal(false)
	_report_consent_toggle.set_pressed_no_signal(false)
	_report_last_copy = {}
	_report_last_export = {}
	_report_status.text = _t(
		"base.ui.pause.report.ready",
		"Review the list, then choose Write bundle. Nothing is written yet."
	)
	_report_status.accessibility_description = _bounded(_report_status.text)
	_refresh_report_preview()
	_report_root_panel.visible = true
	_report_root_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_set_report_focus(_report_focusables.size() - 1)
	_cancel_report_motion()
	_report_tween = UiMotion.fade_in(_report_root_panel, DIALOG_SECONDS)
	_report_panel_tween = UiMotion.slide_in(_report_panel, Vector2(0.0, 10.0), DIALOG_SECONDS)
	return true


## Close without writing and return focus to the Report row.
func close_report() -> bool:
	if not _report_open:
		return false
	_report_open = false
	_cancel_report_motion()
	_report_root_panel.visible = false
	_report_root_panel.modulate.a = 1.0
	_set_focus(maxi(BUTTON_IDS.find("report"), 0))
	return true


## Write the bundle. With the screenshot toggle off this runs synchronously, so
## the pad path and the smoke never depend on a rendered frame.
func _write_report() -> void:
	if not _report_open:
		return
	_report_write.disabled = true
	var image: Image = null
	if _report_screenshot_toggle.button_pressed:
		image = await _capture_frame()
	var builder := BugBundle.new()
	builder.reports_root = _report_root
	var result: Dictionary = builder.write({
		"context": _report_context(),
		"mode": _report_mode(),
		"include_save_logs": _report_include_save_logs(),
		"screenshot": image,
	})
	_report_write.disabled = false
	if bool(result.get("ok", false)):
		_report_writes += 1
		_report_last_path = BugBundle.absolute_path(str(result.get("path", "")))
		close_report()
		_status.text = _t(
			"base.ui.pause.report.written",
			"Bundle written: {path}",
			{"path": _report_last_path}
		)
		_status.tooltip_text = _report_last_path
		_status.accessibility_description = _bounded(_status.text)
		return
	_report_failures += 1
	_report_status.text = _t(
		"base.ui.pause.report.failed", "The bundle could not be written."
	)
	_report_status.accessibility_description = _bounded(_report_status.text)


## Copy the complete bundle file list as TSV through the shared read-only
## model. Headless or a refused seam reports the honest unavailable status.
func copy_report_tsv() -> Dictionary:
	if not _report_open:
		return {}
	var result := BugBundle.copy_bundle(_i18n, _report_plan(), _clipboard_writer)
	_report_last_copy = result.duplicate(true)
	_set_report_status(str(result.get("message", "")))
	return result


## Export the complete bundle file list atomically. `path` overrides
## `user://exports/bug_bundle.tsv` for the smoke.
func export_report_tsv(path := "") -> Dictionary:
	if not _report_open:
		return {}
	var result := BugBundle.export_bundle(path, _i18n, _report_plan())
	_report_last_export = result.duplicate(true)
	_set_report_status(str(result.get("message", "")))
	return result


func _set_report_status(text: String) -> void:
	if _report_status == null:
		return
	_report_status.text = text.strip_edges()
	_report_status.accessibility_description = _bounded(_report_status.text)


func _copy_report_pressed() -> void:
	copy_report_tsv()


func _export_report_pressed() -> void:
	export_report_tsv()


## Hide the dialog for one drawn frame so the screenshot is the game, not the
## report dialog. The response is captured after the frame is presented.
func _capture_frame() -> Image:
	var was_visible := _report_root_panel.visible
	_report_root_panel.visible = false
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	_report_root_panel.visible = was_visible
	return image


func _set_report_focus(index: int) -> void:
	if _report_focusables.is_empty():
		return
	_report_focus = wrapi(index, 0, _report_focusables.size())
	_report_focusables[_report_focus].grab_focus()


func _move_report_focus(step: int) -> void:
	_set_report_focus(_report_focus + step)


func _on_report_focus_entered(control: Control) -> void:
	var index := _report_focusables.find(control)
	if index >= 0:
		_report_focus = index


func _report_focus_id() -> String:
	if _report_focusables.is_empty():
		return ""
	var control := _report_focusables[clampi(_report_focus, 0, _report_focusables.size() - 1)]
	if control == _report_screenshot_toggle:
		return "report_screenshot"
	if control == _report_consent_toggle:
		return "report_consent"
	if control == _report_copy:
		return "report_copy"
	if control == _report_export:
		return "report_export"
	if control == _report_write:
		return "report_write"
	if control == _report_cancel:
		return "report_cancel"
	return ""


func _activate_report() -> void:
	var id := _report_focus_id()
	match id:
		"report_screenshot":
			_report_screenshot_toggle.button_pressed = not _report_screenshot_toggle.button_pressed
		"report_consent":
			_report_consent_toggle.button_pressed = not _report_consent_toggle.button_pressed
		"report_copy":
			copy_report_tsv()
		"report_export":
			export_report_tsv()
		"report_write":
			_write_report()
		"report_cancel":
			close_report()


func _handle_report_key(code: int, shift: bool) -> bool:
	match code:
		KEY_UP:
			_move_report_focus(-1)
			return true
		KEY_DOWN:
			_move_report_focus(1)
			return true
		KEY_TAB:
			_move_report_focus(-1 if shift else 1)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_activate_report()
			return true
		KEY_ESCAPE:
			close_report()
			return true
	return false


func _handle_report_joy(button: int) -> bool:
	match button:
		JOY_BUTTON_DPAD_UP:
			_move_report_focus(-1)
			return true
		JOY_BUTTON_DPAD_DOWN:
			_move_report_focus(1)
			return true
		JOY_BUTTON_A:
			_activate_report()
			return true
		JOY_BUTTON_B:
			close_report()
			return true
	return false


func _cancel_report_motion() -> void:
	if _report_tween != null:
		UiMotion.cancel(_report_tween, _report_root_panel, 1.0)
		_report_tween = null
	if _report_panel_tween != null:
		UiMotion.cancel(_report_panel_tween, _report_panel, 1.0)
		_report_panel_tween = null


func _update_save_as_confirm_text() -> void:
	if _save_as_confirm_title == null:
		return
	_save_as_confirm_title.text = _t(
		"base.ui.pause.save_as.overwrite.title",
		"Overwrite slot {slot}?",
		{"slot": str(_save_as_selected)}
	)
	_save_as_confirm_body.text = _t(
		"base.ui.pause.save_as.overwrite.body",
		"Slot {slot} already has a save. Overwriting replaces it.",
		{"slot": str(_save_as_selected)}
	)
	_save_as_confirm_title.accessibility_name = _save_as_confirm_title.text
	_save_as_confirm_title.accessibility_description = _bounded(
		_save_as_confirm_title.text
	)
	_save_as_confirm_body.accessibility_name = _t(
		"base.ui.pause.save_as.a11y.overwrite_body", "Overwrite warning"
	)
	_save_as_confirm_body.accessibility_description = _bounded(
		_save_as_confirm_body.text
	)


## Piece together one bounded row line: slot, name (or Empty), population/day
## when the info sidecar is valid, and an explicit occupied marker.
func _refresh_save_as_rows() -> void:
	_save_as_states = []
	if _slot_states_callback.is_valid():
		var result = _slot_states_callback.call()
		if result is Array:
			_save_as_states = result
	for index in _save_as_rows.size():
		var slot := index + 1
		var button := _save_as_rows[index]
		var state := _save_as_state(slot)
		var present := bool(state.get("present", false))
		var parts := PackedStringArray()
		if present:
			var name_text := str(state.get("name", "")).strip_edges()
			parts.append(name_text if not name_text.is_empty() else _t(
				"base.ui.pause.save_as.unnamed", "Unnamed"
			))
			var population := int(state.get("population", -1))
			var age_days := int(state.get("age_days", -1))
			if population >= 0 and age_days >= 0:
				parts.append(_t(
					"base.ui.pause.save_as.meta",
					"Pop {population} · Day {day}",
					{
						"population": str(population),
						"day": str(age_days),
					}
				))
			parts.append(_t("base.ui.pause.save_as.occupied", "Occupied"))
		else:
			parts.append(_t("base.ui.pause.save_as.empty", "Empty"))
		var detail := " · ".join(parts)
		var label := _t(
			"base.ui.pause.save_as.row",
			"Slot {slot} · {detail}",
			{"slot": str(slot), "detail": detail}
		)
		button.text = label
		button.accessibility_name = label
		button.accessibility_description = _bounded(_t(
			"base.ui.pause.save_as.a11y.row",
			"Slot {slot}: {detail}",
			{"slot": str(slot), "detail": detail}
		))
		button.icon = null
		if present:
			var thumb_image := SaveSlots.load_thumbnail(
				str(state.get("thumb_path", ""))
			)
			if thumb_image != null and not thumb_image.is_empty():
				button.icon = ImageTexture.create_from_image(thumb_image)
				button.add_theme_constant_override("icon_max_width", 64)


func _save_as_state(slot: int) -> Dictionary:
	for state in _save_as_states:
		if int((state as Dictionary).get("slot", 0)) == slot:
			return state
	return {"slot": slot, "present": false, "name": "", "population": -1, "age_days": -1, "thumb_path": ""}


func _save_as_slot_name(slot: int) -> String:
	return str(_save_as_state(slot).get("name", "")).strip_edges()


func _save_as_slot_occupied(slot: int) -> bool:
	return bool(_save_as_state(slot).get("present", false))


func _save_as_first_empty() -> int:
	for slot in range(1, SAVE_SLOT_COUNT + 1):
		if not _save_as_slot_occupied(slot):
			return slot
	return 0


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESCRIPTION_MAX:
		return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()
	return trimmed


func _notification_bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > NOTIFICATION_A11Y_MAX:
		return trimmed.substr(0, NOTIFICATION_A11Y_MAX).strip_edges()
	return trimmed


# --- audio settings --------------------------------------------------------

## Read the shared settings file and push it to the Master bus.
func _load_settings() -> void:
	var loaded: Dictionary = MenuSettings.load_from(_settings_path)
	_volume = clampi(int(loaded.get("volume", MenuSettings.DEFAULT_VOLUME)), MenuSettings.MIN_VOLUME, MenuSettings.MAX_VOLUME)
	_muted = bool(loaded.get("muted", MenuSettings.DEFAULT_MUTED))
	_sound_cues = MenuSettings.apply_sound_cues(
		loaded.get("sound_cues", MenuSettings.DEFAULT_SOUND_CUES)
	)
	_sound_cue_volume = MenuSettings.apply_sound_cue_volume(
		loaded.get("sound_cue_volume", MenuSettings.DEFAULT_SOUND_CUE_VOLUME)
	)
	# The running world owns the live cadence; the file is the persistence
	# target, not the source, so an unsaved preview is never overwritten here.
	_autosave_seconds = MenuSettings.sanitize_autosave(MenuSettings.autosave_seconds)
	_camera_edge_scroll = MenuSettings.apply_camera_edge_scroll(
		loaded.get("camera_edge_scroll", MenuSettings.DEFAULT_CAMERA_EDGE_SCROLL)
	)
	_camera_zoom_to_cursor = MenuSettings.apply_camera_zoom_to_cursor(
		loaded.get(
			"camera_zoom_to_cursor", MenuSettings.DEFAULT_CAMERA_ZOOM_TO_CURSOR
		)
	)
	_settings_dirty = false
	_sync_settings_ui()
	_apply_audio()


## Mirror the model into the controls without re-entering the change handlers.
func _sync_settings_ui() -> void:
	_updating_settings_ui = true
	_volume_slider.value = float(_volume)
	_autosave_option.select(MenuSettings.autosave_index(_autosave_seconds))
	_mute_toggle.button_pressed = _muted
	_sound_cues_option.select(0 if _sound_cues else 1)
	_sound_cue_volume_slider.value = float(_sound_cue_volume)
	_edge_scroll_option.select(0 if _camera_edge_scroll else 1)
	_zoom_cursor_option.select(0 if _camera_zoom_to_cursor else 1)
	_updating_settings_ui = false
	_update_settings_labels()


## The single AudioServer touch point. The bus index is looked up by name so a
## stripped bus layout never crashes the overlay.
func _apply_audio() -> void:
	# MenuSettings.apply updates the live volume/mute mirror (so procedural
	# sound cues gate immediately) and pushes the Master bus when available.
	MenuSettings.apply(_volume, _muted)


## Write the current values at most once per discrete change. A failed write
## keeps the dirty flag and reports through the status line only; a successful
## one is silent so the overlay does not spam a live region.
func _persist_settings() -> void:
	if not _settings_dirty:
		return
	_settings_dirty = false
	var error := MenuSettings.save_to(
		_settings_path, _volume, _muted, null, null, null, null, null, null, null,
		_autosave_seconds, null, null, null, null, null, null, null, null,
		_camera_edge_scroll, _camera_zoom_to_cursor, null, null,
		MenuSettings.zone_auto_grow, _sound_cues, _sound_cue_volume
	)
	if error == OK:
		_settings_saves += 1
		return
	_settings_dirty = true
	_settings_save_failures += 1
	_status.text = _t("base.ui.pause.settings.failed", "Audio settings could not be saved.")
	_status.accessibility_description = _bounded(_status.text)


func _on_volume_changed(value: float) -> void:
	if _updating_settings_ui:
		return
	_volume = clampi(roundi(value), MenuSettings.MIN_VOLUME, MenuSettings.MAX_VOLUME)
	_muted = _mute_toggle.button_pressed
	_apply_audio()
	_settings_dirty = true
	_update_settings_labels()


## Dragging fires `value_changed` per integer step; persist once at the end.
func _on_volume_drag_ended(value_changed: bool) -> void:
	if value_changed:
		_persist_settings()


## Apply the chosen cadence to the running world immediately (through
## `MenuSettings`) and persist it once, matching the pause menu's audio model.
func _on_autosave_selected(index: int) -> void:
	if _updating_settings_ui:
		return
	if index < 0 or index >= MenuSettings.AUTOSAVE_CHOICES.size():
		return
	_autosave_seconds = MenuSettings.apply_autosave(MenuSettings.AUTOSAVE_CHOICES[index])
	_settings_dirty = true
	_update_settings_labels()
	_persist_settings()


## Keyboard/gamepad Left/Right and Enter step the option ring without opening
## the popup, which keeps the headless and pad paths deterministic.
func _cycle_autosave(step: int) -> void:
	var index := MenuSettings.autosave_index(_autosave_seconds)
	var next := wrapi(index + step, 0, MenuSettings.AUTOSAVE_CHOICES.size())
	if next == index:
		return
	_autosave_option.select(next)
	_on_autosave_selected(next)


func _on_mute_toggled(pressed: bool) -> void:
	if _updating_settings_ui:
		return
	_muted = pressed
	_apply_audio()
	_settings_dirty = true
	_update_settings_labels()
	_persist_settings()


func _adjust_volume(step: int) -> void:
	var current := roundi(_volume_slider.value)
	var target := clampi(current + step, MenuSettings.MIN_VOLUME, MenuSettings.MAX_VOLUME)
	if target == current:
		return
	_volume_slider.value = float(target)
	_persist_settings()


## Apply the chosen edge-scroll toggle to the live camera flags and persist.
func _on_edge_scroll_selected(index: int) -> void:
	if _updating_settings_ui:
		return
	if index < 0 or index > 1:
		return
	_camera_edge_scroll = MenuSettings.apply_camera_edge_scroll(index == 0)
	_settings_dirty = true
	_update_settings_labels()
	_persist_settings()


## Apply the chosen zoom-to-cursor toggle to the live camera flags and persist.
func _on_zoom_cursor_selected(index: int) -> void:
	if _updating_settings_ui:
		return
	if index < 0 or index > 1:
		return
	_camera_zoom_to_cursor = MenuSettings.apply_camera_zoom_to_cursor(index == 0)
	_settings_dirty = true
	_update_settings_labels()
	_persist_settings()


func _cycle_edge_scroll(step: int) -> void:
	var current := 0 if _camera_edge_scroll else 1
	var next := wrapi(current + step, 0, 2)
	if next == current:
		return
	_edge_scroll_option.select(next)
	_on_edge_scroll_selected(next)


func _cycle_zoom_cursor(step: int) -> void:
	var current := 0 if _camera_zoom_to_cursor else 1
	var next := wrapi(current + step, 0, 2)
	if next == current:
		return
	_zoom_cursor_option.select(next)
	_on_zoom_cursor_selected(next)


## Preview the per-profile sound-cue toggle and persist it immediately, like
## the other audio rows. Off silences the node; On previews a short confirm.
func _on_sound_cues_selected(index: int) -> void:
	if _updating_settings_ui:
		return
	if index < 0 or index > 1:
		return
	_sound_cues = MenuSettings.apply_sound_cues(index == 0)
	_settings_dirty = true
	_update_settings_labels()
	_persist_settings()
	if _sound_cues:
		_play_ui_cue("ui_confirm")


func _cycle_sound_cues(step: int) -> void:
	var current := 0 if _sound_cues else 1
	var next := wrapi(current + step, 0, 2)
	if next == current:
		return
	_sound_cues_option.select(next)
	_on_sound_cues_selected(next)


## Preview the per-profile sound cue volume and persist it like master volume.
func _on_sound_cue_volume_changed(value: float) -> void:
	if _updating_settings_ui:
		return
	_sound_cue_volume = MenuSettings.apply_sound_cue_volume(roundi(value))
	_settings_dirty = true
	_update_settings_labels()


func _on_sound_cue_volume_drag_ended(value_changed: bool) -> void:
	if value_changed:
		_persist_settings()


func _adjust_sound_cue_volume(step: int) -> void:
	var current := roundi(_sound_cue_volume_slider.value)
	var target := clampi(current + step, MenuSettings.MIN_VOLUME, MenuSettings.MAX_VOLUME)
	if target == current:
		return
	_sound_cue_volume_slider.value = float(target)
	_persist_settings()


## Play a UI cue through the pause overlay's single procedural sound node.
## UI cues stay audible while the tree is paused; world cues stay suppressed.
func _play_ui_cue(cue_id: String) -> void:
	if _sound_cues_node != null:
		_sound_cues_node.play_ui_cue(cue_id)


# --- open/close ------------------------------------------------------------

func is_open() -> bool:
	return _open


## Show the overlay and pause the tree. Returns false when it was already open.
## Focus is claimed before the transition starts, so keyboard and gamepad users
## can act immediately and never wait for a tween to finish.
func open() -> bool:
	if _open:
		return false
	if _close_tween != null:
		UiMotion.cancel(_close_tween, _root, 1.0)
		_close_tween = null
	_open = true
	# Own pointer input while the overlay is up: the Mayor camera refuses edge
	# scroll and zoom-to-cursor while a member of this group is in the tree.
	add_to_group("camera_input_modal")
	_confirm_open = false
	_confirm_root.visible = false
	_cancel_dialog_motion()
	_quit_confirm_open = false
	_cancel_quit_motion()
	_quit_root.visible = false
	_new_city_confirm_open = false
	_cancel_new_city_motion()
	_new_city_root.visible = false
	_new_city_root.modulate.a = 1.0
	_save_as_open = false
	_save_as_confirm = false
	_cancel_save_as_motion()
	_save_as_root.visible = false
	_save_as_confirm_panel.visible = false
	_notifications_open = false
	_cancel_notifications_motion()
	_notifications_root.visible = false
	_notifications_root.modulate.a = 1.0
	_report_open = false
	_cancel_report_motion()
	_report_root_panel.visible = false
	_report_root_panel.modulate.a = 1.0
	if _controls != null and _controls.is_open():
		_controls.close()
	_root.visible = true
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_status.text = _t("base.ui.pause.opened", "Paused. Resume is focused.")
	_status.accessibility_description = _bounded(_status.text)
	_reload_pending = false
	if _reload_panel != null:
		_reload_panel.visible = false
	_reload_reasons_value = []
	_update_save_slot_label()
	_load_settings()
	_apply_notifications_button_labels()
	get_tree().paused = true
	_set_focus(0)
	_open_tween = UiMotion.fade_in(_root, OPEN_SECONDS)
	_panel_tween = UiMotion.slide_in(_panel, Vector2(0.0, 12.0), OPEN_SECONDS)
	return true


## Hide the overlay and unpause the tree. Flushes a pending slider value that
## never reached `drag_ended`. The close transition keeps input blocked only
## for its short span; Reduced motion hides in the same frame.
func resume() -> bool:
	if not _open:
		return false
	_play_ui_cue("ui_cancel")
	_persist_settings()
	_open = false
	remove_from_group("camera_input_modal")
	_reload_pending = false
	_confirm_open = false
	_cancel_dialog_motion()
	_confirm_root.visible = false
	_quit_confirm_open = false
	_cancel_quit_motion()
	_quit_root.visible = false
	_quit_root.modulate.a = 1.0
	_new_city_confirm_open = false
	_cancel_new_city_motion()
	_new_city_root.visible = false
	_new_city_root.modulate.a = 1.0
	_save_as_open = false
	_save_as_confirm = false
	_cancel_save_as_motion()
	_save_as_root.visible = false
	_save_as_confirm_panel.visible = false
	_notifications_open = false
	_cancel_notifications_motion()
	_notifications_root.visible = false
	_notifications_root.modulate.a = 1.0
	_report_open = false
	_cancel_report_motion()
	_report_root_panel.visible = false
	_report_root_panel.modulate.a = 1.0
	if _controls != null and _controls.is_open():
		_controls.close()
	_confirm_root.modulate.a = 1.0
	get_tree().paused = false
	if _open_tween != null:
		UiMotion.cancel(_open_tween, _root, 1.0)
		_open_tween = null
	if _panel_tween != null:
		UiMotion.cancel(_panel_tween, _panel, 1.0)
		_panel_tween = null
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_apply_notifications_button_labels()
	_close_tween = UiMotion.fade_out(_root, CLOSE_SECONDS)
	if _close_tween == null:
		_root.visible = false
	else:
		_close_tween.finished.connect(_on_close_finished, CONNECT_ONE_SHOT)
	return true


## The fade-out finished naturally: hide the overlay but leave the final alpha
## at 0.0 so the next open starts from a clean slate.
func _on_close_finished() -> void:
	_close_tween = null
	if _open:
		return
	_root.visible = false
	_root.mouse_filter = Control.MOUSE_FILTER_STOP


# --- focus and actions -----------------------------------------------------

func _set_focus(index: int) -> void:
	if _focusables.is_empty():
		return
	var next_index := wrapi(index, 0, _focusables.size())
	if next_index != _focus_index:
		_play_ui_cue("ui_focus")
	_focus_index = next_index
	_focusables[_focus_index].grab_focus()


func _move_focus(step: int) -> void:
	_set_focus(_focus_index + step)


func _on_focus_entered(index: int) -> void:
	if index != _focus_index:
		_play_ui_cue("ui_focus")
	_focus_index = index


func _activate() -> void:
	if _notifications_open:
		_activate_notifications()
		return
	if _quit_confirm_open:
		_activate_quit_confirm()
		return
	if _new_city_confirm_open:
		_activate_new_city_confirm()
		return
	if _save_as_open:
		_activate_save_as()
		return
	if _confirm_open:
		_activate_confirm()
		return
	if _focusables.is_empty():
		return
	var id := focused_id()
	match id:
		"mute":
			_play_ui_cue("ui_confirm")
			_mute_toggle.button_pressed = not _mute_toggle.button_pressed
		"autosave":
			_play_ui_cue("ui_confirm")
			_cycle_autosave(1)
		"sound_cues":
			_cycle_sound_cues(1)
		"sound_cue_volume":
			pass
		"edge_scroll":
			_play_ui_cue("ui_confirm")
			_cycle_edge_scroll(1)
		"zoom_cursor":
			_play_ui_cue("ui_confirm")
			_cycle_zoom_cursor(1)
		"volume":
			pass
		_:
			_on_button_pressed(id)


func _on_button_pressed(id: String) -> void:
	if _open:
		_play_ui_cue("ui_confirm")
	match id:
		"resume":
			resume()
		"save":
			_save_now()
		"save_as":
			open_save_as()
		"notifications":
			open_notifications()
		"report":
			open_report()
		"controls":
			open_controls()
		"reload_packs":
			_request_reload()
		"restart":
			open_restart_confirm()
		"save_slot":
			_save_to_slot()
		"new_city":
			open_new_city_confirm()
		"main_menu":
			open_quit_confirm()
		"quit":
			_quit()
		"camera_views_copy":
			_copy_camera_views()
		"camera_views_export":
			_export_camera_views()


## One press with a dirty world arms the action and states that the reload
## never saves; a second press performs it. A clean world reloads immediately.
## The reload callback owns the pack stack; the menu only reports the result
## and the reasons list.
func _request_reload() -> void:
	if not _reload_callback.is_valid():
		_reload_pending = false
		_show_reload_reasons([], _t(
			"base.ui.pause.reload.unavailable",
			"Content reload is not available in this session."
		))
		return
	if not _reload_pending and _dirty_callback.is_valid() and bool(_dirty_callback.call()):
		_reload_pending = true
		_show_reload_reasons([], _t(
			"base.ui.pause.reload.dirty",
			"Unsaved changes are not saved by this action. Press again to reload content packs."
		))
		return
	_reload_pending = false
	_reload_calls += 1
	var result = _reload_callback.call()
	var status: Dictionary = result if typeof(result) == TYPE_DICTIONARY else {}
	var ok := false
	if typeof(result) == TYPE_DICTIONARY:
		ok = bool(status.get("ok", false))
	elif result != null:
		ok = bool(result)
	else:
		ok = true
	if ok:
		_show_reload_reasons([], _t(
			"base.ui.pause.reload.ok",
			"Content packs reloaded: {packs} packs, {tiles} tiles, {strings} strings.",
			{
				"packs": str(int(status.get("packs", 0))),
				"tiles": str(int(status.get("tiles", 0))),
				"strings": str(int(status.get("strings", 0))),
			}
		))
		return
	var reasons: Array = []
	for reason in status.get("reasons", []):
		reasons.append(str(reason))
	_show_reload_reasons(reasons, _t(
		"base.ui.pause.reload.failed",
		"Content reload refused: {code}",
		{"code": str(status.get("code", "content.reload_failed"))}
	))


func _show_reload_reasons(reasons: Array, summary: String) -> void:
	_status.text = summary
	_status.accessibility_description = _bounded(summary)
	_reload_reasons_value = reasons.duplicate()
	for index in _reload_reason_labels.size():
		var label := _reload_reason_labels[index]
		label.visible = index < reasons.size()
		label.text = str(reasons[index]) if index < reasons.size() else ""
		label.accessibility_name = label.text
	_reload_panel.visible = not reasons.is_empty()
	_reload_panel.accessibility_name = _t("base.ui.pause.reload.reasons", "Reasons")
	_reload_panel.accessibility_description = _bounded(summary)


## Smokes: whether a dirty confirmation is armed and the last reasons list.
func reload_pending() -> bool:
	return _reload_pending


func reload_reasons() -> Array:
	return _reload_reasons_value.duplicate()


func reload_call_count() -> int:
	return _reload_calls


func reload_status_text() -> String:
	return _status.text


func _save_now() -> void:
	if not _save_callback.is_valid():
		_status.text = _t("base.ui.pause.save_failed", "Save failed.")
		_status.accessibility_description = _bounded(_status.text)
		return
	_save_calls += 1
	var result = _save_callback.call()
	var ok := true if result == null else bool(result)
	_status.text = _t(
		"base.ui.pause.saved" if ok else "base.ui.pause.save_failed",
		"Saved." if ok else "Save failed."
	)
	_status.accessibility_description = _bounded(_status.text)


## Call the world's slot save hook with the current slot. Success advances the
## cycle (1→2→3→1); a failure keeps the slot so the next press retries it.
func _save_to_slot() -> void:
	if not _save_slot_callback.is_valid():
		_status.text = _t("base.ui.pause.save_failed", "Save failed.")
		_status.accessibility_description = _bounded(_status.text)
		return
	_save_slot_calls += 1
	var requested := _save_slot
	var result = _save_slot_callback.call(requested)
	var saved_slot := 0
	var kind := typeof(result)
	if kind == TYPE_INT or kind == TYPE_FLOAT:
		saved_slot = int(result)
	elif kind == TYPE_BOOL and bool(result):
		saved_slot = requested
	if saved_slot > 0:
		saved_slot = clampi(saved_slot, 1, SAVE_SLOT_COUNT)
		_save_slot = (saved_slot % SAVE_SLOT_COUNT) + 1
		_status.text = _t(
			"base.ui.pause.saved_slot",
			"Saved slot {slot}",
			{"slot": str(saved_slot)}
		)
	else:
		_status.text = _t("base.ui.pause.save_failed", "Save failed.")
	_status.accessibility_description = _bounded(_status.text)
	_update_save_slot_label()


# --- save as dialog ---------------------------------------------------------

## Open the dialog on the first empty slot, or the current save target when all
## three are occupied. The world supplies the slot snapshot; the dialog never
## reads the filesystem itself.
func open_save_as() -> bool:
	if not _open or _save_as_open or _confirm_open:
		return false
	_refresh_save_as_rows()
	var target := _save_as_first_empty()
	if target == 0:
		target = clampi(_save_slot, 1, SAVE_SLOT_COUNT)
	_save_as_selected = target
	_save_as_confirm = false
	_save_as_confirm_panel.visible = false
	_save_as_name.text = _save_as_slot_name(target) if _save_as_slot_occupied(target) else ""
	_save_as_status.text = ""
	_save_as_root.visible = true
	_save_as_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_save_as_open = true
	_update_save_as_confirm_text()
	_set_save_as_focus("slot_" + str(target))
	_cancel_save_as_motion()
	_save_as_tween = UiMotion.fade_in(_save_as_root, DIALOG_SECONDS)
	_save_as_panel_tween = UiMotion.slide_in(_save_as_panel, Vector2(0.0, 10.0), DIALOG_SECONDS)
	return true


## Dismiss the dialog without writing and return focus to the Save As row. Safe
## from both the slot list and the overwrite confirmation.
func close_save_as() -> bool:
	if not _save_as_open:
		return false
	_save_as_open = false
	_save_as_confirm = false
	_cancel_save_as_motion()
	_save_as_root.visible = false
	_save_as_root.modulate.a = 1.0
	_save_as_confirm_panel.visible = false
	_set_focus(maxi(BUTTON_IDS.find("save_as"), 0))
	return true


func _on_save_as_row_focus(slot: int) -> void:
	_save_as_selected = clampi(slot, 1, SAVE_SLOT_COUNT)
	_save_as_focus = clampi(slot - 1, 0, _save_as_rows.size() - 1)


func _on_save_as_focus_entered(index: int) -> void:
	_save_as_focus = clampi(index, 0, maxi(_save_as_focusables.size() - 1, 0))


func _on_save_as_row_pressed(slot: int) -> void:
	_save_as_selected = clampi(slot, 1, SAVE_SLOT_COUNT)
	_update_save_as_confirm_text()


func _on_save_as_name_submitted(_text: String) -> void:
	_set_save_as_focus("save")


func _set_save_as_focus(id: String) -> void:
	if _save_as_focusables.is_empty():
		return
	var index := SAVE_AS_IDS.find(id)
	if index < 0:
		index = 0
	_save_as_focus = wrapi(index, 0, _save_as_focusables.size())
	_save_as_focusables[_save_as_focus].grab_focus()


func _move_save_as_focus(step: int) -> void:
	if _save_as_focusables.is_empty():
		return
	_save_as_focus = wrapi(_save_as_focus + step, 0, _save_as_focusables.size())
	_save_as_focusables[_save_as_focus].grab_focus()


func _set_save_as_confirm_focus(index: int) -> void:
	if _save_as_confirm_buttons.is_empty():
		return
	_save_as_confirm_focus = wrapi(index, 0, _save_as_confirm_buttons.size())
	_save_as_confirm_buttons[_save_as_confirm_focus].grab_focus()


func _move_save_as_confirm_focus(step: int) -> void:
	if _save_as_confirm_buttons.is_empty():
		return
	_save_as_confirm_focus = wrapi(
		_save_as_confirm_focus + step, 0, _save_as_confirm_buttons.size()
	)
	_save_as_confirm_buttons[_save_as_confirm_focus].grab_focus()


func _on_save_as_confirm_focus(index: int) -> void:
	_save_as_confirm_focus = index


func _on_save_as_confirm_pressed(id: String) -> void:
	if id == "overwrite":
		_commit_save_as()
	else:
		_cancel_save_as_confirm()


## Save writes immediately to a free slot. An occupied slot only raises the
## inline confirmation; nothing touches the disk until Overwrite is activated.
func _request_save_as() -> void:
	if _save_as_confirm:
		_commit_save_as()
		return
	if _save_as_slot_occupied(_save_as_selected):
		_save_as_confirm = true
		_update_save_as_confirm_text()
		_save_as_confirm_panel.visible = true
		_set_save_as_confirm_focus(0)
		return
	_commit_save_as()


func _cancel_save_as_confirm() -> void:
	_save_as_confirm = false
	_save_as_confirm_panel.visible = false
	_set_save_as_focus("save")


func _commit_save_as() -> void:
	if not _save_as_callback.is_valid():
		_save_as_status.text = _t("base.ui.pause.save_as.failed", "Save failed.")
		_save_as_status.accessibility_description = _bounded(_save_as_status.text)
		return
	var slot := _save_as_selected
	_save_as_calls += 1
	var result = _save_as_callback.call(slot, _save_as_name.text)
	var saved_slot := 0
	var kind := typeof(result)
	if kind == TYPE_INT or kind == TYPE_FLOAT:
		saved_slot = int(result)
	elif kind == TYPE_BOOL and bool(result):
		saved_slot = slot
	if saved_slot <= 0:
		_save_as_status.text = _t("base.ui.pause.save_as.failed", "Save failed.")
		_save_as_status.accessibility_description = _bounded(_save_as_status.text)
		return
	saved_slot = clampi(saved_slot, 1, SAVE_SLOT_COUNT)
	# Save As makes the chosen slot current: the next quick Save should write
	# here, not advance to the next slot.
	_save_slot = saved_slot
	close_save_as()
	_update_save_slot_label()
	_status.text = _t(
		"base.ui.pause.save_as.saved", "Saved slot {slot}", {"slot": str(saved_slot)}
	)
	_status.accessibility_description = _bounded(_status.text)


func _activate_save_as() -> void:
	if _save_as_confirm:
		if _save_as_confirm_id() == "overwrite":
			_commit_save_as()
		else:
			_cancel_save_as_confirm()
		return
	var id := _save_as_focus_id()
	if id.begins_with("slot_"):
		_save_as_selected = int(id.substr(5))
		_on_save_as_row_pressed(_save_as_selected)
		_set_save_as_focus("name")
	elif id == "name":
		_set_save_as_focus("save")
	elif id == "save":
		_request_save_as()
	elif id == "cancel":
		close_save_as()


func _save_as_focus_id() -> String:
	if _save_as_confirm:
		return _save_as_confirm_id()
	if _save_as_focusables.is_empty():
		return ""
	return str(SAVE_AS_IDS[clampi(_save_as_focus, 0, SAVE_AS_IDS.size() - 1)])


func _save_as_confirm_id() -> String:
	if _save_as_confirm_buttons.is_empty():
		return ""
	return str(SAVE_AS_CONFIRM_IDS[
		clampi(_save_as_confirm_focus, 0, SAVE_AS_CONFIRM_IDS.size() - 1)
	])


func _handle_save_as_key(code: int, shift: bool) -> bool:
	if _save_as_confirm:
		match code:
			KEY_UP:
				_move_save_as_confirm_focus(-1)
				return true
			KEY_DOWN:
				_move_save_as_confirm_focus(1)
				return true
			KEY_TAB:
				_move_save_as_confirm_focus(-1 if shift else 1)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				_activate_save_as()
				return true
			KEY_ESCAPE:
				_cancel_save_as_confirm()
				return true
		return false
	match code:
		KEY_UP:
			_move_save_as_focus(-1)
			return true
		KEY_DOWN:
			_move_save_as_focus(1)
			return true
		KEY_TAB:
			_move_save_as_focus(-1 if shift else 1)
			return true
		KEY_LEFT:
			# The name field owns Left/Right for caret movement.
			if _save_as_focus_id() != "name":
				_move_save_as_focus(-1)
				return true
		KEY_RIGHT:
			if _save_as_focus_id() != "name":
				_move_save_as_focus(1)
				return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_activate_save_as()
			return true
		KEY_ESCAPE:
			close_save_as()
			return true
	return false


func _handle_save_as_joy(button: int) -> bool:
	if _save_as_confirm:
		match button:
			JOY_BUTTON_DPAD_UP:
				_move_save_as_confirm_focus(-1)
				return true
			JOY_BUTTON_DPAD_DOWN:
				_move_save_as_confirm_focus(1)
				return true
			JOY_BUTTON_A:
				_activate_save_as()
				return true
			JOY_BUTTON_B:
				_cancel_save_as_confirm()
				return true
		return false
	match button:
		JOY_BUTTON_DPAD_UP:
			_move_save_as_focus(-1)
			return true
		JOY_BUTTON_DPAD_DOWN:
			_move_save_as_focus(1)
			return true
		JOY_BUTTON_DPAD_LEFT:
			if _save_as_focus_id() != "name":
				_move_save_as_focus(-1)
				return true
		JOY_BUTTON_DPAD_RIGHT:
			if _save_as_focus_id() != "name":
				_move_save_as_focus(1)
				return true
		JOY_BUTTON_A:
			_activate_save_as()
			return true
		JOY_BUTTON_B:
			close_save_as()
			return true
	return false


# --- restart confirmation -------------------------------------------------

## Show the confirmation and move focus to Cancel. Returns false when the menu
## is closed or the confirmation is already up. Focus is claimed before the
## fade/slide starts.
func open_restart_confirm() -> bool:
	if not _open or _confirm_open or _save_as_open or _quit_confirm_open \
		or _new_city_confirm_open:
		return false
	_confirm_open = true
	_confirm_root.visible = true
	_confirm_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_set_confirm_focus(0)
	_cancel_dialog_motion()
	_dialog_tween = UiMotion.fade_in(_confirm_root, DIALOG_SECONDS)
	_dialog_panel_tween = UiMotion.slide_in(_confirm_panel, Vector2(0.0, 10.0), DIALOG_SECONDS)
	return true


## Dismiss the confirmation without restarting and return to the Restart City
## row. The city, the placements, and the save files are untouched.
func close_restart_confirm() -> bool:
	if not _confirm_open:
		return false
	_confirm_open = false
	_cancel_dialog_motion()
	_confirm_root.visible = false
	_confirm_root.modulate.a = 1.0
	_set_focus(maxi(BUTTON_IDS.find("restart"), 0))
	return true


# --- new-city confirmation -------------------------------------------------

## Show the confirmation and move focus to Cancel. Returns false when the menu
## is closed or another modal is already up. Nothing is saved, so the copy is
## the fixed "unsaved progress is lost" warning.
func open_new_city_confirm() -> bool:
	if not _open or _new_city_confirm_open or _confirm_open or _save_as_open \
		or _quit_confirm_open:
		return false
	_new_city_confirm_open = true
	_new_city_root.visible = true
	_new_city_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_set_new_city_focus(0)
	_cancel_new_city_motion()
	_new_city_tween = UiMotion.fade_in(_new_city_root, DIALOG_SECONDS)
	_new_city_panel_tween = UiMotion.slide_in(
		_new_city_panel, Vector2(0.0, 10.0), DIALOG_SECONDS
	)
	return true


## Dismiss the confirmation without starting a city and return to the New City
## row. The city, placements, save files, and AppState are untouched.
func close_new_city_confirm() -> bool:
	if not _new_city_confirm_open:
		return false
	_new_city_confirm_open = false
	_cancel_new_city_motion()
	_new_city_root.visible = false
	_new_city_root.modulate.a = 1.0
	_set_focus(maxi(BUTTON_IDS.find("new_city"), 0))
	return true


func _on_new_city_confirm_pressed(id: String) -> void:
	if id == "new_city_confirm":
		_start_new_city()
	else:
		close_new_city_confirm()


func _set_new_city_focus(index: int) -> void:
	if _new_city_buttons.is_empty():
		return
	_new_city_confirm_focus = wrapi(index, 0, _new_city_buttons.size())
	_new_city_buttons[_new_city_confirm_focus].grab_focus()


func _move_new_city_focus(step: int) -> void:
	_set_new_city_focus(_new_city_confirm_focus + step)


func _on_new_city_confirm_focus_entered(index: int) -> void:
	_new_city_confirm_focus = index


func _activate_new_city_confirm() -> void:
	if _new_city_focus_id() == "new_city_confirm":
		_start_new_city()
	else:
		close_new_city_confirm()


## Confirm arms the one-shot hand-off on the default slot and hands the scene
## reload to the world callback (the same path Main Menu -> New City uses).
## The overlay closes and unpauses first because the world replaces the scene;
## a failed reload clears the flag and brings the overlay back paused.
func _start_new_city() -> void:
	_new_city_confirm_open = false
	_cancel_new_city_motion()
	_new_city_root.visible = false
	_new_city_root.modulate.a = 1.0
	_open = false
	_cancel_open_motion()
	_root.visible = false
	get_tree().paused = false
	_new_city_calls += 1
	# One-shot cross-scene hand-off: a fresh city starts in the default slot
	# with no resume, exactly like the front-end New City action.
	# Resolved dynamically: `-s` script smokes load this menu before autoloads
	# exist, so a bare `AppState` identifier would fail to compile there.
	var app_state = get_node_or_null("/root/AppState")
	if app_state != null:
		app_state.resume_requested = false
		app_state.new_city_requested = true
		app_state.set_slot(1)
	var result = null
	if _new_city_callback.is_valid():
		result = _new_city_callback.call()
	else:
		result = get_tree().change_scene_to_file(WORLD_SCENE) == OK
	var ok := true if result == null else bool(result)
	if ok:
		return
	if app_state != null:
		app_state.new_city_requested = false
	_open = true
	_root.visible = true
	get_tree().paused = true
	_set_focus(maxi(BUTTON_IDS.find("new_city"), 0))
	_show_status(_t("base.ui.pause.new_city_failed", "Could not start a new city."))


## Cancel both New City transitions and restore the modal's resting pose.
func _cancel_new_city_motion() -> void:
	if _new_city_tween != null:
		UiMotion.cancel(_new_city_tween, _new_city_root, 1.0)
		_new_city_tween = null
	if _new_city_panel_tween != null:
		UiMotion.cancel(_new_city_panel_tween, _new_city_panel, 1.0)
		_new_city_panel_tween = null


# --- quit-to-main-menu confirmation ---------------------------------------

## Show the confirmation and move focus to Cancel. Returns false when the menu
## is closed or another modal is already up. The dirty flag is snapshotted so
## the body copy matches the world state at the moment the player asked.
func open_quit_confirm() -> bool:
	if not _open or _confirm_open or _save_as_open or _quit_confirm_open \
		or _new_city_confirm_open:
		return false
	_quit_confirm_open = true
	_quit_dirty = _world_dirty()
	_update_quit_confirm_text()
	_quit_root.visible = true
	_quit_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_set_quit_focus(0)
	_cancel_quit_motion()
	_quit_tween = UiMotion.fade_in(_quit_root, DIALOG_SECONDS)
	_quit_panel_tween = UiMotion.slide_in(_quit_panel, Vector2(0.0, 10.0), DIALOG_SECONDS)
	return true


## Dismiss the confirmation without leaving and return to the Main Menu row.
## Nothing is saved, unpaused, or changed.
func close_quit_confirm() -> bool:
	if not _quit_confirm_open:
		return false
	_quit_confirm_open = false
	_cancel_quit_motion()
	_quit_root.visible = false
	_quit_root.modulate.a = 1.0
	_set_focus(maxi(BUTTON_IDS.find("main_menu"), 0))
	return true


## Confirm leaves the world through the configured main-menu callback, or the
## menu's own scene-change path when the world supplied none. The overlay closes
## and unpauses first, exactly like Restart City, so the destination scene never
## appears behind a frozen world. No save is attempted.
func _leave_to_main_menu() -> void:
	_quit_confirm_open = false
	_cancel_quit_motion()
	_quit_root.visible = false
	_quit_root.modulate.a = 1.0
	_open = false
	_cancel_open_motion()
	_root.visible = false
	get_tree().paused = false
	_main_menu_calls += 1
	if _main_menu_callback.is_valid():
		_main_menu_callback.call()
		return
	_open_main_menu()


func _on_quit_confirm_pressed(id: String) -> void:
	if id == "quit_confirm":
		_leave_to_main_menu()
	else:
		close_quit_confirm()


func _set_quit_focus(index: int) -> void:
	if _quit_buttons.is_empty():
		return
	_quit_confirm_focus = wrapi(index, 0, _quit_buttons.size())
	_quit_buttons[_quit_confirm_focus].grab_focus()


func _move_quit_focus(step: int) -> void:
	_set_quit_focus(_quit_confirm_focus + step)


func _on_quit_confirm_focus_entered(index: int) -> void:
	_quit_confirm_focus = index


func _activate_quit_confirm() -> void:
	if _quit_confirm_focus_id() == "quit_confirm":
		_leave_to_main_menu()
	else:
		close_quit_confirm()


## The world-owned dirty read. An invalid callback (a bare menu or the smoke)
## reports clean so the plain copy is deterministic.
func _world_dirty() -> bool:
	if not _dirty_callback.is_valid():
		return false
	return bool(_dirty_callback.call())


## Cancel both quit-dialog transitions and restore the modal's resting pose.
func _cancel_quit_motion() -> void:
	if _quit_tween != null:
		UiMotion.cancel(_quit_tween, _quit_root, 1.0)
		_quit_tween = null
	if _quit_panel_tween != null:
		UiMotion.cancel(_quit_panel_tween, _quit_panel, 1.0)
		_quit_panel_tween = null


## Cancel both Save As transitions and restore the modal's resting pose.
func _cancel_save_as_motion() -> void:
	if _save_as_tween != null:
		UiMotion.cancel(_save_as_tween, _save_as_root, 1.0)
		_save_as_tween = null
	if _save_as_panel_tween != null:
		UiMotion.cancel(_save_as_panel_tween, _save_as_panel, 1.0)
		_save_as_panel_tween = null


## Cancel both notification-panel transitions and restore its resting pose.
func _cancel_notifications_motion() -> void:
	if _notifications_tween != null:
		UiMotion.cancel(_notifications_tween, _notifications_root, 1.0)
		_notifications_tween = null
	if _notifications_panel_tween != null:
		UiMotion.cancel(_notifications_panel_tween, _notifications_panel, 1.0)
		_notifications_panel_tween = null


## Show the history panel inside an already-open pause overlay. The tree pause
## state is untouched: it was set by `open()` and the panel inherits it. Focus
## is claimed before the transition, so keyboard and pad users act immediately
## and Reduced motion opens without any Tween at all.
func open_notifications() -> bool:
	if not _open or _notifications_open:
		return false
	if _notifications_root == null:
		return false
	_notifications_open = true
	if _toast_center != null and _toast_center.has_method("mark_all_read"):
		_toast_center.mark_all_read()
	_refresh_notifications()
	_apply_notifications_button_labels()
	_notifications_status.text = ""
	_notifications_status.accessibility_description = ""
	_notification_last_announcement_kind = ""
	_notifications_root.visible = true
	_set_notifications_focus(0)
	_notifications_tween = UiMotion.fade_in(_notifications_root, DIALOG_SECONDS)
	_notifications_panel_tween = UiMotion.slide_in(
		_notifications_panel, Vector2(0.0, 10.0), DIALOG_SECONDS
	)
	return true


## Hide the panel and return focus to the row that opened it.
func close_notifications() -> bool:
	if not _notifications_open:
		return false
	_notifications_open = false
	_cancel_notifications_motion()
	_notifications_root.visible = false
	_notifications_root.modulate.a = 1.0
	_set_focus(maxi(BUTTON_IDS.find("notifications"), 0))
	return true


func _clear_notifications() -> void:
	if not _notifications_open:
		return
	_notifications_clears += 1
	if _toast_center != null:
		_toast_center.clear()
		if _toast_center.has_method("clear_acknowledgements"):
			_toast_center.clear_acknowledgements()
	_notifications_status.text = _t(
		"base.ui.notifications.cleared", "Notifications cleared."
	)
	_notifications_status.accessibility_description = _notification_bounded(
		_notifications_status.text
	)
	_refresh_notifications()
	_apply_notifications_button_labels()
	_set_notifications_focus(0)


func _notification_now() -> float:
	if not _notification_clock.is_valid():
		return 0.0
	return float(_notification_clock.call())


func _set_notifications_focus(index: int) -> void:
	if _notifications_focusables.is_empty():
		return
	_notifications_focus = wrapi(index, 0, _notifications_focusables.size())
	_notifications_focusables[_notifications_focus].grab_focus()


func _move_notifications_focus(step: int) -> void:
	_set_notifications_focus(_notifications_focus + step)


func _on_notification_focus_entered(control: Control) -> void:
	_notifications_focus = maxi(0, _notifications_focusables.find(control))


## Enter/Space/A on a row activates its world anchor, when it has one; Clear
## all and Close do what their labels say. A row without an anchor, or a stale
## row whose history changed under the panel, stays open with a localized
## reason instead of guessing a target.
func _activate_notifications() -> void:
	if not _notifications_open or _notifications_focusables.is_empty():
		return
	var control := _notifications_focusables[
		clampi(_notifications_focus, 0, _notifications_focusables.size() - 1)
	]
	if control == _notifications_category_filter_button:
		_cycle_notification_category(1)
	elif control == _notifications_severity_filter_button:
		_cycle_notification_severity(1)
	elif control == _notifications_sort_button:
		_cycle_notification_sort(1)
	elif control == _notifications_search_edit:
		# Live search already applied; Enter/A in the field does not fly to a
		# row or toggle anything.
		pass
	elif control == _notifications_search_clear:
		_clear_notification_search()
	elif control == _notifications_copy:
		copy_notifications()
	elif control == _notifications_export:
		export_notifications()
	elif control == _notifications_clear:
		_clear_notifications()
	elif control == _notifications_close:
		close_notifications()
	else:
		var index := _notifications_rows.find(control)
		if index >= 0:
			_activate_notification_row(index)


## Activate one history row by its model index (the stable contract older
## smokes and callers use). Under filters the displayed row maps back to its
## original history index, so an entry that is hidden cannot be activated.
func activate_notification(index: int) -> bool:
	if not _notifications_open or _toast_center == null:
		return false
	var history: Array = _toast_center.entries()
	if index < 0 or index >= history.size():
		_show_notification_refusal(
			"base.ui.notifications.stale", "This location is no longer available."
		)
		return false
	for display_index in _notifications_row_entries.size():
		if int(_notifications_row_entries[display_index].get("history_index", -1)) == index:
			return _activate_notification_row(display_index)
	return false


## Activate one displayed row. Only a row carrying a validated world anchor
## acts: the panel closes through the normal modal flow, the overlay resumes
## through `resume()`, and the injected world hook eases the camera to the
## recorded point. Returns false without closing for a row with no anchor, a
## stale snapshot, or a callback that refuses the target; the panel stays open
## and the tree stays consistently paused with a localized reason.
func _activate_notification_row(display_index: int) -> bool:
	if not _notifications_open or _toast_center == null:
		return false
	var history: Array = _toast_center.entries()
	if display_index < 0 or display_index >= _notifications_rows.size() \
			or display_index >= _notifications_row_entries.size():
		_show_notification_refusal(
			"base.ui.notifications.stale", "This location is no longer available."
		)
		return false
	var snapshot: Dictionary = _notifications_row_entries[display_index]
	var history_index := int(snapshot.get("history_index", display_index))
	if history_index < 0 or history_index >= history.size():
		_show_notification_refusal(
			"base.ui.notifications.stale", "This location is no longer available."
		)
		return false
	var entry: Dictionary = history[history_index]
	if not _notification_snapshot_matches(snapshot, entry):
		_show_notification_refusal(
			"base.ui.notifications.stale", "This location is no longer available."
		)
		return false
	if not _toast_center.has_focus(entry):
		_show_notification_refusal(
			"base.ui.notifications.no_location",
			"No camera location is recorded for this notification."
		)
		return false
	var focus: Dictionary = _toast_center.focus_target(entry)
	if focus.is_empty():
		_show_notification_refusal(
			"base.ui.notifications.no_location",
			"No camera location is recorded for this notification."
		)
		return false
	if not _notification_focus_callback.is_valid():
		_show_notification_refusal(
			"base.ui.notifications.stale", "This location is no longer available."
		)
		return false
	close_notifications()
	if not resume():
		# Defensive recovery: if the overlay was not open, never leave a
		# hidden paused tree behind. Re-open through the normal pause flow so
		# the panel and pause state stay consistent.
		if not _open:
			open()
		if not _notifications_open:
			open_notifications()
		_show_notification_refusal(
			"base.ui.notifications.stale", "This location is no longer available."
		)
		return false
	var result = _notification_focus_callback.call(focus)
	var accepted := true
	var kind := typeof(result)
	if kind == TYPE_BOOL:
		accepted = bool(result)
	elif kind == TYPE_DICTIONARY:
		accepted = bool((result as Dictionary).get("ok", false))
	if accepted:
		return true
	# The world refused the anchor (a stale or missing target). Reopen through
	# the normal pause flow so the panel stays modal and the tree is paused
	# consistently, then explain the refusal in the live status line.
	if not _open:
		open()
	if not _notifications_open:
		open_notifications()
	_show_notification_refusal(
		"base.ui.notifications.stale", "This location is no longer available."
	)
	return false


## A row snapshot only matches the same message, simulated stamp, and
## normalized anchor: a cleared, shifted, or replaced history is stale.
func _notification_snapshot_matches(snapshot: Dictionary, entry: Dictionary) -> bool:
	if str(snapshot.get("text", "")) != str(entry.get("text", "")):
		return false
	var expected_at := float(snapshot.get("at_seconds", -1.0))
	var actual_at := float(entry.get("at_seconds", -2.0))
	if not is_equal_approx(expected_at, actual_at):
		return false
	if str(snapshot.get("severity", "info")) != str(entry.get("severity", "info")):
		return false
	if str(snapshot.get("category", ToastCenter.DEFAULT_CATEGORY)) \
			!= str(entry.get("category", ToastCenter.DEFAULT_CATEGORY)):
		return false
	return ToastCenter.same_focus(
		snapshot.get("focus", {}), entry.get("focus", {})
	)


func _show_notification_refusal(key: String, fallback: String) -> void:
	if _notifications_status == null:
		return
	var text := _t(key, fallback)
	_notifications_status.text = text
	_notifications_status.accessibility_description = _notification_bounded(text)


## Left/Right or D-pad left/right only cycles when a filter control owns focus;
## elsewhere the caller keeps the existing ring movement (analog) or ignores it.
func _cycle_notification_filter_from_focus(step: int) -> bool:
	if not _notifications_open:
		return false
	var id := _notification_focus_id()
	if id == "notifications_category":
		_cycle_notification_category(step)
		return true
	if id == "notifications_severity":
		_cycle_notification_severity(step)
		return true
	if id == "notifications_sort":
		_cycle_notification_sort(step)
		return true
	return false


func _notification_category_pressed() -> void:
	_cycle_notification_category(1)


func _notification_severity_pressed() -> void:
	_cycle_notification_severity(1)


func _notification_sort_pressed() -> void:
	_cycle_notification_sort(1)


## Live search input. The LineEdit stays the source of the visible text while
## `_notification_search` mirrors it; whitespace-only queries are inactive.
func _on_notification_search_changed(text: String) -> void:
	if _notification_search_updating or not _notifications_open:
		return
	_notification_search = text
	_after_notification_search_change(true)


func _sync_notification_search_field() -> void:
	if _notifications_search_edit == null:
		return
	if _notifications_search_edit.text == _notification_search:
		return
	_notification_search_updating = true
	_notifications_search_edit.text = _notification_search
	_notification_search_updating = false


## Programmatic search setter (same refresh/announce path as typing). Bounded
## to the field's max length; an empty or whitespace-only query restores the
## existing filter-only behavior.
func set_notification_search_text(text: String, announce: bool = true) -> void:
	var bounded := str(text)
	if bounded.length() > NOTIFICATION_SEARCH_MAX_LENGTH:
		bounded = bounded.substr(0, NOTIFICATION_SEARCH_MAX_LENGTH)
	_notification_search = bounded
	_sync_notification_search_field()
	if _notifications_open:
		_after_notification_search_change(announce)
	elif _notifications_search_clear != null:
		_notifications_search_clear.disabled = _notification_search.is_empty()


func clear_notification_search(announce: bool = true) -> void:
	set_notification_search_text("", announce)


func _clear_notification_search() -> void:
	if not _notifications_open:
		return
	clear_notification_search(true)


func _after_notification_search_change(announce: bool = true) -> void:
	var previous: Control = null
	if not _notifications_focusables.is_empty():
		previous = _notifications_focusables[
			clampi(_notifications_focus, 0, _notifications_focusables.size() - 1)
		]
	_refresh_notifications()
	if announce:
		_announce_notification_filter_result()
	if not _notifications_open:
		return
	var target: Control = null
	if previous != null and _notifications_focusables.has(previous):
		target = previous
	elif _notifications_search_edit != null \
			and _notifications_focusables.has(_notifications_search_edit):
		target = _notifications_search_edit
	elif not _notifications_focusables.is_empty():
		target = _notifications_focusables[0]
	if target != null:
		var index := _notifications_focusables.find(target)
		if index >= 0:
			_set_notifications_focus(index)


## Cycle the category filter through All plus the five authoritative category
## tokens and refresh only the displayed rows. Focus stays on the filter.
func _cycle_notification_category(step: int) -> void:
	if not _notifications_open:
		return
	var choices := _notification_category_choices()
	var current := maxi(0, choices.find(_notification_category_filter))
	var next := wrapi(current + step, 0, choices.size())
	_notification_category_filter = str(choices[next])
	_after_notification_filter_change(_notifications_category_filter_button)


## Cycle the severity filter through All plus info/warning/error.
func _cycle_notification_severity(step: int) -> void:
	if not _notifications_open:
		return
	var choices := _notification_severity_choices()
	var current := maxi(0, choices.find(_notification_severity_filter))
	var next := wrapi(current + step, 0, choices.size())
	_notification_severity_filter = str(choices[next])
	_after_notification_filter_change(_notifications_severity_filter_button)


## Cycle the read-only presentation sort (Newest, Oldest, Severity, Category,
## Name). Focus stays on the sort control across refresh; filters and search
## stay active and are applied before the sort.
func _cycle_notification_sort(step: int) -> void:
	if not _notifications_open:
		return
	var current := maxi(0, NOTIFICATION_SORT_ORDER.find(_notification_sort_mode))
	var next := wrapi(current + step, 0, NOTIFICATION_SORT_ORDER.size())
	_notification_sort_mode = str(NOTIFICATION_SORT_ORDER[next])
	_after_notification_sort_change()


## Programmatic session sort setter used by deterministic smokes. Unknown
## modes leave the current selection unchanged; valid modes refresh/announce
## through the same path as keyboard, pad, and click activation.
func set_notification_sort_mode(mode: String, announce: bool = true) -> bool:
	if not NOTIFICATION_SORT_ORDER.has(mode):
		return false
	if _notification_sort_mode == mode:
		if _notifications_open:
			_apply_notification_sort_labels()
		return true
	_notification_sort_mode = mode
	_apply_notification_sort_labels()
	if _notifications_open:
		var previous: Control = _notifications_sort_button
		_refresh_notifications()
		if announce:
			_announce_notification_filter_result()
		if previous != null and _notifications_focusables.has(previous):
			_set_notifications_focus(_notifications_focusables.find(previous))
	return true


func _after_notification_sort_change() -> void:
	_apply_notification_sort_labels()
	_refresh_notifications()
	_announce_notification_filter_result()
	var index := _notifications_focusables.find(_notifications_sort_button)
	_set_notifications_focus(index if index >= 0 else 0)


func _after_notification_filter_change(control: Control) -> void:
	_apply_notification_filter_labels()
	_refresh_notifications()
	_announce_notification_filter_result()
	var index := _notifications_focusables.find(control)
	_set_notifications_focus(index if index >= 0 else 0)


func _announce_notification_filter_result() -> void:
	if _notifications_status == null:
		return
	var sort_value := _notification_sort_value_text(_notification_sort_mode)
	var sorted_active := _notification_sort_mode != NOTIFICATION_SORT_NEWEST
	if _notifications_filter_empty:
		_notifications_status.text = _notification_empty_copy(false)
	elif _notification_search_active():
		if sorted_active:
			_notifications_status.text = _t(
				"base.ui.notifications.sort.result_search",
				"Search: {query} · Sort: {value} · {count} shown",
				{
					"query": _notification_search.strip_edges(),
					"value": sort_value,
					"count": str(_notifications_rows.size()),
				}
			)
		else:
			_notifications_status.text = _t(
				"base.ui.notifications.filter.result_search",
				"Search: {query} · Category: {category} · Severity: {severity} · {count} shown",
				{
					"query": _notification_search.strip_edges(),
					"category": _notification_filter_value_text(
						"category", _notification_category_filter
					),
					"severity": _notification_filter_value_text(
						"severity", _notification_severity_filter
					),
					"count": str(_notifications_rows.size()),
				}
			)
	elif sorted_active:
		_notifications_status.text = _t(
			"base.ui.notifications.sort.result",
			"Sort: {value} · Category: {category} · Severity: {severity} · {count} shown",
			{
				"value": sort_value,
				"category": _notification_filter_value_text(
					"category", _notification_category_filter
				),
				"severity": _notification_filter_value_text(
					"severity", _notification_severity_filter
				),
				"count": str(_notifications_rows.size()),
			}
		)
	else:
		_notifications_status.text = _t(
			"base.ui.notifications.filter.result",
			"Category: {category} · Severity: {severity} · {count} shown",
			{
				"category": _notification_filter_value_text(
					"category", _notification_category_filter
				),
				"severity": _notification_filter_value_text(
					"severity", _notification_severity_filter
				),
				"count": str(_notifications_rows.size()),
			}
		)
	_notifications_status.accessibility_description = _notification_bounded(
		_notifications_status.text
	)


# --- notification copy / export -------------------------------------------

func _notification_filters_active() -> bool:
	return _notification_category_filter != NOTIFICATION_FILTER_ALL \
		or _notification_severity_filter != NOTIFICATION_FILTER_ALL \
		or _notification_search_active()


## Quote TSV fields containing tabs, newlines, carriage returns, quotes, or
## backslashes using standard double-quote escaping so row/column shape
## survives round trips (same rule as the controls reference and overlay data
## tables; the toast centre owns the shared implementation).
func notification_tsv_escape(value: String) -> String:
	return ToastCenter.escape_tsv(value)


func notification_format_tsv(columns: Array, rows: Array) -> String:
	return ToastCenter.format_tsv(columns, rows)


func _notification_header_safe(value: String) -> String:
	return value.replace("\t", " ").replace("\r", " ").replace("\n", " ")


## Override the export directory for tests; empty restores `user://exports`.
func notification_set_export_dir(dir: String) -> void:
	_notification_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without
## a synthetic history; non-positive values restore the shipped constants.
func notification_set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_notification_export_max_rows = (
		max_rows if max_rows > 0 else NOTIFICATION_EXPORT_MAX_ROWS
	)
	_notification_export_max_bytes = (
		max_bytes if max_bytes > 0 else NOTIFICATION_EXPORT_MAX_BYTES
	)


func notification_export_limits() -> Dictionary:
	return {
		"rows": _notification_export_max_rows,
		"bytes": _notification_export_max_bytes,
	}


func notification_export_filename() -> String:
	return NOTIFICATION_EXPORT_FILENAME


func notification_export_path() -> String:
	var root := (
		NOTIFICATION_EXPORT_DIR
		if _notification_export_dir.is_empty()
		else _notification_export_dir
	)
	return root.path_join(notification_export_filename())


func notification_export_columns() -> Array:
	if _toast_center != null:
		return _toast_center.export_columns()
	return [
		_t("base.ui.notifications.export.column.day", "Day"),
		_t("base.ui.notifications.export.column.time", "Time"),
		_t("base.ui.notifications.export.column.category", "Category"),
		_t("base.ui.notifications.export.column.severity", "Severity"),
		_t("base.ui.notifications.export.column.anchor", "Anchor"),
		_t("base.ui.notifications.export.column.message", "Message"),
		_t("base.ui.notifications.export.column.count", "Count"),
		_t("base.ui.notifications.export.column.seq", "Seq"),
		_t("base.ui.notifications.export.column.ack", "Ack key"),
	]


func _notification_summary_for(
	shown: int, total: int, filtered: bool
) -> String:
	var title := _t("base.ui.notifications.title", "Notifications")
	if filtered:
		return _t(
			"base.ui.notifications.export.summary_filtered",
			"{title} — showing {shown} of {total} notifications",
			{
				"title": title,
				"shown": str(shown),
				"total": str(total),
			}
		)
	return _t(
		"base.ui.notifications.export.summary_all",
		"{title} — showing all {total} notifications",
		{"title": title, "total": str(total)}
	)


func notification_export_summary() -> String:
	return _notification_summary_for(
		_notifications_row_entries.size(),
		notification_history_count(),
		_notification_filters_active()
	)


## Deterministic filter-context header: localized active category/severity and
## the trimmed search query (or the localized "none"), with control characters
## folded to spaces so the comment lines stay single-line.
func notification_filter_context() -> String:
	var search_value := _t(
		"base.ui.notifications.export.search_none", "none"
	)
	if _notification_search_active():
		search_value = _notification_header_safe(
			_notification_search.strip_edges()
		)
	return _t(
		"base.ui.notifications.export.filters",
		"Category: {category} · Severity: {severity} · Search: {search}",
		{
			"category": _notification_filter_value_text(
				"category", _notification_category_filter
			),
			"severity": _notification_filter_value_text(
				"severity", _notification_severity_filter
			),
			"search": search_value,
		}
	)


## Visible rows in displayed order as export cells. The toast centre owns the
## shared row schema (simulated day/time stamp, localized category and severity,
## normalized anchor with a Missing reason, message, dedupe count, additive
## sequence, and stable acknowledgement key); this panel only chooses which
## rows are visible through its filters/search/sort.
func notification_visible_export_rows() -> Array:
	var rows: Array = []
	if _toast_center == null or _notifications_row_entries.is_empty():
		return rows
	var history: Array = _toast_center.entries()
	for row_entry in _notifications_row_entries:
		var history_index := int(
			(row_entry as Dictionary).get("history_index", -1)
		)
		if history_index < 0 or history_index >= history.size():
			continue
		var entry: Dictionary = history[history_index]
		if _toast_center.has_method("export_row"):
			rows.append(_toast_center.export_row(entry))
			continue
		var focus: Dictionary = (
			(row_entry as Dictionary).get("focus", {}) as Dictionary
		)
		var anchor_text := ""
		if not focus.is_empty():
			anchor_text = "%.3f,%.3f,%.3f,%.3f" % [
				float(focus.get("x", 0.0)),
				float(focus.get("y", 0.0)),
				float(focus.get("z", 0.0)),
				float(focus.get("radius", 0.0)),
			]
		var category := str(entry.get("category", "system"))
		var severity := str(entry.get("severity", "info"))
		var ack_key := ""
		if _toast_center.has_method("entry_ack_key"):
			ack_key = str(_toast_center.entry_ack_key(entry))
		else:
			ack_key = str(entry.get("ack_key", ""))
		rows.append([
			str(int(entry.get("day", 1))),
			str(entry.get("time", "00:00")),
			_notification_filter_value_text("category", category),
			_severity_fallback(severity),
			anchor_text,
			str(entry.get("text", (row_entry as Dictionary).get("text", ""))),
			str(maxi(1, int(entry.get("count", 1)))),
			str(int(entry.get("seq", 0))),
			ack_key,
		])
	return rows


func notification_build_export_text(
	columns: Array,
	rows: Array,
	summary: String = "",
	filter_context: String = ""
) -> String:
	if columns.is_empty() or rows.is_empty():
		return ""
	var summary_line := _notification_header_safe(summary.strip_edges())
	if summary_line.is_empty():
		summary_line = _notification_header_safe(
			_notification_summary_for(
				rows.size(),
				maxi(rows.size(), notification_history_count()),
				_notification_filters_active()
			)
		)
	var context_line := _notification_header_safe(filter_context.strip_edges())
	if context_line.is_empty():
		context_line = notification_filter_context()
	return (
		"# " + summary_line + "\n# " + context_line + "\n"
		+ notification_format_tsv(columns, rows) + "\n"
	)


func notification_export_text() -> String:
	var rows := notification_visible_export_rows()
	if rows.is_empty():
		return ""
	return notification_build_export_text(
		notification_export_columns(),
		rows,
		notification_export_summary(),
		notification_filter_context()
	)


func notification_export_within_bounds(columns: Array, rows: Array) -> bool:
	if columns.is_empty() or rows.is_empty():
		return false
	if rows.size() > _notification_export_max_rows:
		return false
	var text := notification_build_export_text(columns, rows)
	return text.to_utf8_buffer().size() <= _notification_export_max_bytes


func _set_notification_status(text: String, kind: String) -> void:
	_notification_last_announcement_kind = kind
	if _notifications_status == null:
		return
	_notifications_status.text = text.strip_edges()
	_notifications_status.accessibility_description = _notification_bounded(
		_notifications_status.text
	)


## Copy the visible (filtered) notifications as localized TSV. A headless
## display server records the value and reports an unavailable clipboard
## status without pretending the OS clipboard was written. Empty/no-match
## lists are refused with explicit localized status and announce kind.
func copy_notifications() -> Dictionary:
	_notification_copy_requests += 1
	var filtered := _notification_filters_active()
	var rows := notification_visible_export_rows()
	var total := notification_history_count()
	var result := {
		"ok": false,
		"status": "empty",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": rows.size(),
		"total_rows": total,
		"filtered": filtered,
		"reason": "",
	}
	if rows.is_empty():
		_notification_last_copy_result = result
		var empty_msg: String
		if filtered and total > 0:
			empty_msg = _t(
				"base.ui.notifications.copy_no_match",
				"No matching notifications to copy."
			)
		else:
			empty_msg = _t(
				"base.ui.notifications.copy_empty",
				"No notifications to copy."
			)
		_set_notification_status(empty_msg, "copy")
		return result
	var text := notification_build_export_text(
		notification_export_columns(),
		rows,
		_notification_summary_for(rows.size(), total, filtered),
		notification_filter_context()
	)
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
	result["text"] = text
	_notification_last_copied_text = text
	_notification_last_copy_result = result
	var msg: String
	if str(result.get("status", "")) == "copied":
		if filtered:
			msg = _t(
				"base.ui.notifications.copied_filtered",
				"Copied {rows} of {total} notifications.",
				{"rows": str(rows.size()), "total": str(total)}
			)
		else:
			msg = _t(
				"base.ui.notifications.copied",
				"Copied {rows} notifications.",
				{"rows": str(rows.size())}
			)
	else:
		if filtered:
			msg = _t(
				"base.ui.notifications.copy_unavailable_filtered",
				"Clipboard unavailable; {rows} of {total} notifications recorded.",
				{"rows": str(rows.size()), "total": str(total)}
			)
		else:
			msg = _t(
				"base.ui.notifications.copy_unavailable",
				"Clipboard unavailable; {rows} notifications recorded.",
				{"rows": str(rows.size())}
			)
	_set_notification_status(msg, "copy")
	return result


## Export the visible (filtered) notifications as deterministic TSV through a
## `.tmp` sibling plus rename, so a partial file never appears under the final
## name. Empty/no-match/oversize/unavailable lists are refused before any
## filesystem write; write failures report an explicit failed status. `path`
## overrides the default `user://exports/notifications.tsv`.
func export_notifications(path: String = "") -> Dictionary:
	_notification_export_requests += 1
	var filtered := _notification_filters_active()
	var rows := notification_visible_export_rows()
	var total := notification_history_count()
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": rows.size(),
		"total_rows": total,
		"filtered": filtered,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	if _notifications_root == null or _notifications_panel == null:
		_notification_last_export_result = result
		var unavailable_msg := _t(
			"base.ui.notifications.export_unavailable",
			"Export unavailable."
		)
		_set_notification_status(unavailable_msg, "export")
		return result
	if rows.is_empty():
		result["status"] = "empty"
		_notification_last_export_result = result
		var empty_msg: String
		if filtered and total > 0:
			empty_msg = _t(
				"base.ui.notifications.export_no_match",
				"No matching notifications to export."
			)
		else:
			empty_msg = _t(
				"base.ui.notifications.export_empty",
				"No notifications to export."
			)
		_set_notification_status(empty_msg, "export")
		return result
	var columns := notification_export_columns()
	var content := notification_build_export_text(
		columns,
		rows,
		_notification_summary_for(rows.size(), total, filtered),
		notification_filter_context()
	)
	if rows.size() > _notification_export_max_rows \
			or content.to_utf8_buffer().size() > _notification_export_max_bytes:
		result["status"] = "too_large"
		_notification_last_export_result = result
		var large_msg := _t(
			"base.ui.notifications.export_too_large",
			"Notifications list too large to export."
		)
		_set_notification_status(large_msg, "export")
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = notification_export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(notification_export_filename())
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
		_notification_last_export_result = result
		var failed_msg := _t(
			"base.ui.notifications.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_set_notification_status(failed_msg, "export")
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_notification_last_export_path = abs_path
	_notification_last_exported_text = content
	_notification_last_export_result = result
	var msg: String
	if filtered:
		msg = _t(
			"base.ui.notifications.exported_filtered",
			"Exported {rows} of {total} notifications to {file}.",
			{
				"rows": str(rows.size()),
				"total": str(total),
				"file": abs_path.get_file(),
			}
		)
	else:
		msg = _t(
			"base.ui.notifications.exported",
			"Exported {rows} notifications to {file}.",
			{"rows": str(rows.size()), "file": abs_path.get_file()}
		)
	_set_notification_status(msg, "export")
	return result


func _copy_notifications_pressed() -> void:
	if not _notifications_open:
		return
	copy_notifications()


func _export_notifications_pressed() -> void:
	if not _notifications_open:
		return
	export_notifications()


func _notification_focus_id() -> String:
	if _notifications_focusables.is_empty():
		return ""
	var control := _notifications_focusables[
		clampi(_notifications_focus, 0, _notifications_focusables.size() - 1)
	]
	if control == _notifications_category_filter_button:
		return "notifications_category"
	if control == _notifications_severity_filter_button:
		return "notifications_severity"
	if control == _notifications_sort_button:
		return "notifications_sort"
	if control == _notifications_search_edit:
		return "notifications_search"
	if control == _notifications_search_clear:
		return "notifications_search_clear"
	if control == _notifications_copy:
		return "notifications_copy"
	if control == _notifications_export:
		return "notifications_export"
	if control == _notifications_clear:
		return "notifications_clear"
	if control == _notifications_close:
		return "notifications_close"
	var index := _notifications_rows.find(control)
	return "notification_%d" % index if index >= 0 else ""


# --- controls reference ----------------------------------------------------

## Show the read-only reference inside the already-open pause overlay. The tree
## pause state is untouched: it was set by `open()` and the panel inherits it.
## Focus moves into the panel before the short fade starts.
func open_controls() -> bool:
	if not _open or _controls == null:
		return false
	if _confirm_open or _save_as_open or _quit_confirm_open or _notifications_open:
		return false
	if _controls.is_open():
		return false
	_controls.configure(_i18n)
	return _controls.open(_i18n)


## Hide the reference and return focus to the Controls row.
func close_controls() -> bool:
	if _controls == null:
		return false
	return _controls.close()


func controls_open() -> bool:
	return _controls != null and _controls.is_open()


func controls_overlay():
	return _controls


func _on_controls_closed() -> void:
	_set_focus(maxi(BUTTON_IDS.find("controls"), 0))


## Cancel both dialog transitions and restore the modal's resting pose.
func _cancel_dialog_motion() -> void:
	if _dialog_tween != null:
		UiMotion.cancel(_dialog_tween, _confirm_root, 1.0)
		_dialog_tween = null
	if _dialog_panel_tween != null:
		UiMotion.cancel(_dialog_panel_tween, _confirm_panel, 1.0)
		_dialog_panel_tween = null


func _on_confirm_pressed(id: String) -> void:
	if id == "confirm_restart":
		_restart_city()
	else:
		close_restart_confirm()


func _set_confirm_focus(index: int) -> void:
	if _confirm_buttons.is_empty():
		return
	_confirm_focus = wrapi(index, 0, _confirm_buttons.size())
	_confirm_buttons[_confirm_focus].grab_focus()


func _move_confirm_focus(step: int) -> void:
	_set_confirm_focus(_confirm_focus + step)


func _on_confirm_focus_entered(index: int) -> void:
	_confirm_focus = index


func _activate_confirm() -> void:
	if _confirm_focus_id() == "confirm_restart":
		_restart_city()
	else:
		close_restart_confirm()


## Confirm hands the whole campaign bootstrap to the world callback. The
## overlay closes and unpauses first because the world replaces the scene; if
## the world reports failure the overlay comes back paused with an error.
func _restart_city() -> void:
	if not _restart_callback.is_valid():
		_show_status(_t("base.ui.pause.restart_failed", "Restart failed."))
		return
	_confirm_open = false
	_cancel_dialog_motion()
	_confirm_root.visible = false
	_confirm_root.modulate.a = 1.0
	_open = false
	_cancel_open_motion()
	_root.visible = false
	get_tree().paused = false
	_restart_calls += 1
	var result = _restart_callback.call()
	var ok := true if result == null else bool(result)
	if ok:
		return
	_open = true
	_root.visible = true
	get_tree().paused = true
	_set_focus(maxi(BUTTON_IDS.find("restart"), 0))
	_show_status(_t("base.ui.pause.restart_failed", "Restart failed."))


func _show_status(text: String) -> void:
	_status.text = text
	_status.accessibility_description = _bounded(text)


func _open_main_menu() -> void:
	_open = false
	_cancel_open_motion()
	_root.visible = false
	get_tree().paused = false
	var error := get_tree().change_scene_to_file(_main_menu_scene)
	if error != OK:
		push_error("pause_menu: could not open %s (error %d)" % [_main_menu_scene, error])
		get_tree().quit(1)


## Cancel any live open/close/panel transition and leave the overlay hidden
## at rest. Used when the scene changes underneath the menu.
func _cancel_open_motion() -> void:
	if _open_tween != null:
		UiMotion.cancel(_open_tween, _root, 1.0)
		_open_tween = null
	if _panel_tween != null:
		UiMotion.cancel(_panel_tween, _panel, 1.0)
		_panel_tween = null
	if _close_tween != null:
		UiMotion.cancel(_close_tween, _root, 1.0)
		_close_tween = null
	_cancel_save_as_motion()
	_cancel_quit_motion()
	_cancel_new_city_motion()
	_cancel_notifications_motion()
	if _controls != null and _controls.is_open():
		_controls.close()
	_root.mouse_filter = Control.MOUSE_FILTER_STOP


func _quit() -> void:
	_quit_calls += 1
	if _quit_callback.is_valid():
		_quit_callback.call()
		return
	get_tree().quit(0)


# --- input -----------------------------------------------------------------

## Keyboard/action path. Kept public so the headless smoke can drive the same
## code without synthesising viewport events. `shift` reverses Tab.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not _open:
		return false
	if _report_open:
		return _handle_report_key(code, shift)
	if _controls != null and _controls.is_open():
		return _controls.handle_key(code, shift, ctrl)
	if _notifications_open:
		if ctrl and code == KEY_C:
			copy_notifications()
			return true
		# While the search field owns focus, typed characters, Space, Backspace,
		# Left/Right cursor keys, and Home/End stay with the LineEdit (return
		# false so the GUI receives them and they never leak to world hotkeys).
		# Esc/B still closes the panel per the existing convention; Tab and
		# Up/Down move the panel focus ring.
		if _notification_focus_id() == "notifications_search":
			match code:
				KEY_ESCAPE:
					close_notifications()
					return true
				KEY_TAB:
					_move_notifications_focus(-1 if shift else 1)
					return true
				KEY_UP:
					_move_notifications_focus(-1)
					return true
				KEY_DOWN:
					_move_notifications_focus(1)
					return true
				KEY_ENTER, KEY_KP_ENTER:
					return true
			return false
		match code:
			KEY_UP:
				_move_notifications_focus(-1)
				return true
			KEY_DOWN:
				_move_notifications_focus(1)
				return true
			KEY_TAB:
				_move_notifications_focus(-1 if shift else 1)
				return true
			KEY_LEFT:
				return _cycle_notification_filter_from_focus(-1)
			KEY_RIGHT:
				return _cycle_notification_filter_from_focus(1)
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				_activate_notifications()
				return true
			KEY_ESCAPE:
				close_notifications()
				return true
		return false
	if _save_as_open:
		return _handle_save_as_key(code, shift)
	if _quit_confirm_open:
		match code:
			KEY_UP:
				_move_quit_focus(-1)
				return true
			KEY_DOWN:
				_move_quit_focus(1)
				return true
			KEY_TAB:
				_move_quit_focus(-1 if shift else 1)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				_activate_quit_confirm()
				return true
			KEY_ESCAPE:
				close_quit_confirm()
				return true
		return false
	if _confirm_open:
		match code:
			KEY_UP:
				_move_confirm_focus(-1)
				return true
			KEY_DOWN:
				_move_confirm_focus(1)
				return true
			KEY_TAB:
				_move_confirm_focus(-1 if shift else 1)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				_activate_confirm()
				return true
			KEY_ESCAPE:
				close_restart_confirm()
				return true
		return false
	if _new_city_confirm_open:
		match code:
			KEY_UP:
				_move_new_city_focus(-1)
				return true
			KEY_DOWN:
				_move_new_city_focus(1)
				return true
			KEY_TAB:
				_move_new_city_focus(-1 if shift else 1)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				_activate_new_city_confirm()
				return true
			KEY_ESCAPE:
				close_new_city_confirm()
				return true
		return false
	if ctrl and code == KEY_C \
			and focused_id() in ["camera_views_copy", "camera_views_export"]:
		_copy_camera_views()
		return true
	match code:
		KEY_UP:
			_move_focus(-1)
			return true
		KEY_DOWN:
			_move_focus(1)
			return true
		KEY_TAB:
			_move_focus(-1 if shift else 1)
			return true
		KEY_LEFT:
			if focused_id() == "volume":
				_adjust_volume(-VOLUME_KEY_STEP)
				return true
			if focused_id() == "autosave":
				_cycle_autosave(-1)
				return true
			if focused_id() == "sound_cues":
				_cycle_sound_cues(-1)
				return true
			if focused_id() == "sound_cue_volume":
				_adjust_sound_cue_volume(-SOUND_CUE_VOLUME_KEY_STEP)
				return true
			if focused_id() == "edge_scroll":
				_cycle_edge_scroll(-1)
				return true
			if focused_id() == "zoom_cursor":
				_cycle_zoom_cursor(-1)
				return true
		KEY_RIGHT:
			if focused_id() == "volume":
				_adjust_volume(VOLUME_KEY_STEP)
				return true
			if focused_id() == "autosave":
				_cycle_autosave(1)
				return true
			if focused_id() == "sound_cues":
				_cycle_sound_cues(1)
				return true
			if focused_id() == "sound_cue_volume":
				_adjust_sound_cue_volume(SOUND_CUE_VOLUME_KEY_STEP)
				return true
			if focused_id() == "edge_scroll":
				_cycle_edge_scroll(1)
				return true
			if focused_id() == "zoom_cursor":
				_cycle_zoom_cursor(1)
				return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_activate()
			return true
		KEY_ESCAPE:
			resume()
			return true
	return false


## Gamepad D-pad/A/B path for the smoke and for `_input`.
func handle_joy_button(button: int) -> bool:
	if not _open:
		return false
	if _report_open:
		return _handle_report_joy(button)
	if _controls != null and _controls.is_open():
		return _controls.handle_joy_button(button)
	if _notifications_open:
		match button:
			JOY_BUTTON_DPAD_UP:
				_move_notifications_focus(-1)
				return true
			JOY_BUTTON_DPAD_DOWN:
				_move_notifications_focus(1)
				return true
			JOY_BUTTON_DPAD_LEFT:
				return _cycle_notification_filter_from_focus(-1)
			JOY_BUTTON_DPAD_RIGHT:
				return _cycle_notification_filter_from_focus(1)
			JOY_BUTTON_A:
				_activate_notifications()
				return true
			JOY_BUTTON_B:
				close_notifications()
				return true
		return false
	if _save_as_open:
		return _handle_save_as_joy(button)
	if _quit_confirm_open:
		match button:
			JOY_BUTTON_DPAD_UP:
				_move_quit_focus(-1)
				return true
			JOY_BUTTON_DPAD_DOWN:
				_move_quit_focus(1)
				return true
			JOY_BUTTON_A:
				_activate_quit_confirm()
				return true
			JOY_BUTTON_B:
				close_quit_confirm()
				return true
		return false
	if _confirm_open:
		match button:
			JOY_BUTTON_DPAD_UP:
				_move_confirm_focus(-1)
				return true
			JOY_BUTTON_DPAD_DOWN:
				_move_confirm_focus(1)
				return true
			JOY_BUTTON_A:
				_activate_confirm()
				return true
			JOY_BUTTON_B:
				close_restart_confirm()
				return true
		return false
	if _new_city_confirm_open:
		match button:
			JOY_BUTTON_DPAD_UP:
				_move_new_city_focus(-1)
				return true
			JOY_BUTTON_DPAD_DOWN:
				_move_new_city_focus(1)
				return true
			JOY_BUTTON_A:
				_activate_new_city_confirm()
				return true
			JOY_BUTTON_B:
				close_new_city_confirm()
				return true
		return false
	match button:
		JOY_BUTTON_DPAD_UP:
			_move_focus(-1)
			return true
		JOY_BUTTON_DPAD_DOWN:
			_move_focus(1)
			return true
		JOY_BUTTON_DPAD_LEFT:
			if focused_id() == "volume":
				_adjust_volume(-VOLUME_KEY_STEP)
				return true
			if focused_id() == "autosave":
				_cycle_autosave(-1)
				return true
			if focused_id() == "sound_cues":
				_cycle_sound_cues(-1)
				return true
			if focused_id() == "sound_cue_volume":
				_adjust_sound_cue_volume(-SOUND_CUE_VOLUME_KEY_STEP)
				return true
			if focused_id() == "edge_scroll":
				_cycle_edge_scroll(-1)
				return true
			if focused_id() == "zoom_cursor":
				_cycle_zoom_cursor(-1)
				return true
		JOY_BUTTON_DPAD_RIGHT:
			if focused_id() == "volume":
				_adjust_volume(VOLUME_KEY_STEP)
				return true
			if focused_id() == "autosave":
				_cycle_autosave(1)
				return true
			if focused_id() == "sound_cues":
				_cycle_sound_cues(1)
				return true
			if focused_id() == "sound_cue_volume":
				_adjust_sound_cue_volume(SOUND_CUE_VOLUME_KEY_STEP)
				return true
			if focused_id() == "edge_scroll":
				_cycle_edge_scroll(1)
				return true
			if focused_id() == "zoom_cursor":
				_cycle_zoom_cursor(1)
				return true
		JOY_BUTTON_A:
			_activate()
			return true
		JOY_BUTTON_B:
			resume()
			return true
	return false


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if UiFocus.has_text_input_focus(self):
			if _notifications_open and _notification_focus_id() == "notifications_search":
				# Editing shortcuts (Ctrl+C included) and caret keys stay with
				# the LineEdit; Esc/Tab/Up/Down/Enter keep the panel ring.
				if code in [KEY_ESCAPE, KEY_TAB, KEY_UP, KEY_DOWN, KEY_ENTER, KEY_KP_ENTER]:
					if handle_key(code, event.shift_pressed, event.ctrl_pressed):
						get_viewport().set_input_as_handled()
				return
			if _controls != null and _controls.is_open() \
					and _controls.filter_has_focus():
				# Esc/Tab keep the overlay convention; Ctrl+C and caret keys
				# belong to the filter LineEdit (not the reference copy).
				if code in [KEY_ESCAPE, KEY_TAB]:
					if handle_key(code, event.shift_pressed, event.ctrl_pressed):
						get_viewport().set_input_as_handled()
				return
		if handle_key(code, event.shift_pressed, event.ctrl_pressed):
			get_viewport().set_input_as_handled()
		return
	if event is InputEventJoypadButton and event.pressed:
		if handle_joy_button(event.button_index):
			get_viewport().set_input_as_handled()
		return
	# Controls reference is modal: wheel stays inside it, pointer clicks reach
	# its own filter/clear controls (the full-rect overlay still blocks the
	# pause menu behind), and every scroll/navigation action stays inside it.
	if _controls != null and _controls.is_open():
		if event is InputEventMouseButton:
			var mouse := event as InputEventMouseButton
			if mouse.pressed and (
				mouse.button_index == MOUSE_BUTTON_WHEEL_UP
				or mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN
			):
				_controls.handle_wheel(mouse.button_index)
				get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseMotion:
			return
		if event is InputEventKey:
			return
		for action in [
			"ui_up", "ui_down", "ui_page_up", "ui_page_down",
			"ui_left", "ui_right", "ui_accept", "ui_cancel",
		]:
			if event.is_action_pressed(action):
				_controls.handle_action(action)
				break
		get_viewport().set_input_as_handled()
		return
	# Analog stick or remapped actions.
	if event.is_action_pressed("ui_up"):
		if _report_open:
			_move_report_focus(-1)
		elif _notifications_open:
			_move_notifications_focus(-1)
		elif _save_as_open:
			if _save_as_confirm:
				_move_save_as_confirm_focus(-1)
			else:
				_move_save_as_focus(-1)
		elif _quit_confirm_open:
			_move_quit_focus(-1)
		elif _new_city_confirm_open:
			_move_new_city_focus(-1)
		elif _confirm_open:
			_move_confirm_focus(-1)
		else:
			_move_focus(-1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_down"):
		if _report_open:
			_move_report_focus(1)
		elif _notifications_open:
			_move_notifications_focus(1)
		elif _save_as_open:
			if _save_as_confirm:
				_move_save_as_confirm_focus(1)
			else:
				_move_save_as_focus(1)
		elif _quit_confirm_open:
			_move_quit_focus(1)
		elif _new_city_confirm_open:
			_move_new_city_focus(1)
		elif _confirm_open:
			_move_confirm_focus(1)
		else:
			_move_focus(1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_left"):
		if _notifications_open:
			if not _cycle_notification_filter_from_focus(-1):
				_move_notifications_focus(-1)
		elif _save_as_open:
			if not _save_as_confirm and _save_as_focus_id() != "name":
				_move_save_as_focus(-1)
				get_viewport().set_input_as_handled()
		elif focused_id() == "volume":
			_adjust_volume(-VOLUME_KEY_STEP)
			get_viewport().set_input_as_handled()
		elif focused_id() == "autosave":
			_cycle_autosave(-1)
			get_viewport().set_input_as_handled()
		elif focused_id() == "sound_cues":
			_cycle_sound_cues(-1)
			get_viewport().set_input_as_handled()
		elif focused_id() == "sound_cue_volume":
			_adjust_sound_cue_volume(-SOUND_CUE_VOLUME_KEY_STEP)
			get_viewport().set_input_as_handled()
		elif focused_id() == "edge_scroll":
			_cycle_edge_scroll(-1)
			get_viewport().set_input_as_handled()
		elif focused_id() == "zoom_cursor":
			_cycle_zoom_cursor(-1)
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_right"):
		if _notifications_open:
			if not _cycle_notification_filter_from_focus(1):
				_move_notifications_focus(1)
		elif _save_as_open:
			if not _save_as_confirm and _save_as_focus_id() != "name":
				_move_save_as_focus(1)
				get_viewport().set_input_as_handled()
		elif focused_id() == "volume":
			_adjust_volume(VOLUME_KEY_STEP)
			get_viewport().set_input_as_handled()
		elif focused_id() == "autosave":
			_cycle_autosave(1)
			get_viewport().set_input_as_handled()
		elif focused_id() == "sound_cues":
			_cycle_sound_cues(1)
			get_viewport().set_input_as_handled()
		elif focused_id() == "sound_cue_volume":
			_adjust_sound_cue_volume(SOUND_CUE_VOLUME_KEY_STEP)
			get_viewport().set_input_as_handled()
		elif focused_id() == "edge_scroll":
			_cycle_edge_scroll(1)
			get_viewport().set_input_as_handled()
		elif focused_id() == "zoom_cursor":
			_cycle_zoom_cursor(1)
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		if _report_open:
			_activate_report()
		elif _notifications_open:
			_activate_notifications()
		else:
			_activate()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		if _report_open:
			close_report()
		elif _notifications_open:
			close_notifications()
		elif _save_as_open:
			if _save_as_confirm:
				_cancel_save_as_confirm()
			else:
				close_save_as()
		elif _quit_confirm_open:
			close_quit_confirm()
		elif _new_city_confirm_open:
			close_new_city_confirm()
		elif _confirm_open:
			close_restart_confirm()
		else:
			resume()
		get_viewport().set_input_as_handled()


# --- smoke interface -------------------------------------------------------

func focused_id() -> String:
	if _report_open:
		return _report_focus_id()
	if _notifications_open:
		return _notification_focus_id()
	if _save_as_open:
		return _save_as_focus_id()
	if _quit_confirm_open:
		return _quit_confirm_focus_id()
	if _new_city_confirm_open:
		return _new_city_focus_id()
	if _confirm_open:
		return _confirm_focus_id()
	if _focusables.is_empty():
		return ""
	return str(FOCUS_IDS[wrapi(_focus_index, 0, FOCUS_IDS.size())])


func _confirm_focus_id() -> String:
	if _confirm_buttons.is_empty():
		return ""
	return str(CONFIRM_IDS[clampi(_confirm_focus, 0, CONFIRM_IDS.size() - 1)])


func _quit_confirm_focus_id() -> String:
	if _quit_buttons.is_empty():
		return ""
	return str(QUIT_CONFIRM_IDS[
		clampi(_quit_confirm_focus, 0, QUIT_CONFIRM_IDS.size() - 1)
	])


func _new_city_focus_id() -> String:
	if _new_city_buttons.is_empty():
		return ""
	return str(NEW_CITY_CONFIRM_IDS[
		clampi(_new_city_confirm_focus, 0, NEW_CITY_CONFIRM_IDS.size() - 1)
	])


func quit_confirm_open() -> bool:
	return _quit_confirm_open


func quit_confirm_body_text() -> String:
	return _quit_body.text if _quit_body != null else ""


func quit_confirm_dirty() -> bool:
	return _quit_dirty


func main_menu_call_count() -> int:
	return _main_menu_calls


func confirm_open() -> bool:
	return _confirm_open


# --- new-city smoke interface ----------------------------------------------

func new_city_confirm_open() -> bool:
	return _new_city_confirm_open


func new_city_confirm_focus_id() -> String:
	return _new_city_focus_id()


## The New City row's localized label.
func new_city_text() -> String:
	var index := BUTTON_IDS.find("new_city")
	if index < 0 or index >= _buttons.size():
		return ""
	return _buttons[index].text


## The confirmation body currently shown, for the copy check.
func new_city_confirm_text() -> String:
	return _new_city_body.text if _new_city_body != null else ""


func new_city_call_count() -> int:
	return _new_city_calls


## Bounded screen-reader snapshot of the confirmation surface.
func new_city_a11y() -> Dictionary:
	return {
		"title": _a11y_entry(_new_city_title),
		"body": _a11y_entry(_new_city_body),
		"panel": _a11y_entry(_new_city_panel),
		"cancel": _a11y_entry(
			_new_city_buttons[0] if _new_city_buttons.size() > 0 else null
		),
		"confirm": _a11y_entry(
			_new_city_buttons[1] if _new_city_buttons.size() > 1 else null
		),
		"focus": _new_city_focus_id(),
	}


func restart_call_count() -> int:
	return _restart_calls


func restart_text() -> String:
	var index := BUTTON_IDS.find("restart")
	if index < 0 or index >= _buttons.size():
		return ""
	return _buttons[index].text


func focus_order() -> Array:
	return FOCUS_IDS.duplicate()


func report_open() -> bool:
	return _report_open


func report_write_count() -> int:
	return _report_writes


func report_failure_count() -> int:
	return _report_failures


func report_last_path() -> String:
	return _report_last_path


## Stable view of the confirmation body for the smoke: the exact artifact list
## and the privacy sentence currently shown.
func report_preview() -> Dictionary:
	return {
		"items": _report_preview_items(),
		"text": _report_preview.text if _report_preview != null else "",
		"privacy": _report_privacy.text if _report_privacy != null else "",
		"mode": _report_mode(),
	}


## Toggle one report option by id (`report_screenshot` / `report_consent`).
func set_report_option(id: String, pressed: bool) -> void:
	if id == "report_screenshot" and _report_screenshot_toggle != null:
		_report_screenshot_toggle.set_pressed_no_signal(pressed)
	elif id == "report_consent" and _report_consent_toggle != null:
		_report_consent_toggle.set_pressed_no_signal(pressed)
	_refresh_report_preview()


func report_focus_order() -> Array:
	var ids: Array = []
	for control in _report_focusables:
		if control == _report_screenshot_toggle:
			ids.append("report_screenshot")
		elif control == _report_consent_toggle:
			ids.append("report_consent")
		elif control == _report_copy:
			ids.append("report_copy")
		elif control == _report_export:
			ids.append("report_export")
		elif control == _report_write:
			ids.append("report_write")
		elif control == _report_cancel:
			ids.append("report_cancel")
	return ids


func report_a11y() -> Dictionary:
	return {
		"title": _a11y_entry(_report_title),
		"hint": _a11y_entry(_report_hint),
		"preview": _a11y_entry(_report_preview),
		"status": _a11y_entry(_report_status),
		"screenshot": _a11y_entry(_report_screenshot_toggle),
		"consent": _a11y_entry(_report_consent_toggle),
		"copy": _a11y_entry(_report_copy),
		"export": _a11y_entry(_report_export),
		"write": _a11y_entry(_report_write),
		"cancel": _a11y_entry(_report_cancel),
	}


## Stable view of the Copy / Export TSV model for the smoke: the exact text
## currently modeled, the row count, and the last action results.
func report_export_snapshot() -> Dictionary:
	var plan_data := _report_plan()
	var rows := BugBundle.export_rows(_i18n, plan_data)
	return {
		"text": BugBundle.export_text(_i18n, plan_data),
		"rows": rows.size(),
		"kinds": BugBundle.EXPORT_KINDS.duplicate(),
		"copy": _report_last_copy.duplicate(true),
		"export": _report_last_export.duplicate(true),
	}


func volume() -> int:
	return _volume


func autosave_seconds() -> int:
	return _autosave_seconds


func muted() -> bool:
	return _muted


func sound_cues_enabled() -> bool:
	return _sound_cues


func sound_cue_volume() -> int:
	return _sound_cue_volume


func camera_edge_scroll() -> bool:
	return _camera_edge_scroll


func camera_zoom_to_cursor() -> bool:
	return _camera_zoom_to_cursor


func settings_path() -> String:
	return _settings_path


func settings_save_count() -> int:
	return _settings_saves


func settings_failure_count() -> int:
	return _settings_save_failures


func save_call_count() -> int:
	return _save_calls


func save_slot_call_count() -> int:
	return _save_slot_calls


## The slot the next "Save to slot N" press will write.
func save_slot_target() -> int:
	return _save_slot


func save_slot_text() -> String:
	var index := BUTTON_IDS.find("save_slot")
	if index < 0 or index >= _buttons.size():
		return ""
	return _buttons[index].text


func save_as_open() -> bool:
	return _save_as_open


func save_as_confirm_open() -> bool:
	return _save_as_confirm


func save_as_selected_slot() -> int:
	return _save_as_selected


func save_as_call_count() -> int:
	return _save_as_calls


func save_as_row_count() -> int:
	return _save_as_rows.size()


func save_as_row_text(slot: int) -> String:
	var index := clampi(slot, 1, SAVE_SLOT_COUNT) - 1
	if index < 0 or index >= _save_as_rows.size():
		return ""
	return _save_as_rows[index].text


func save_as_text() -> String:
	var index := BUTTON_IDS.find("save_as")
	if index < 0 or index >= _buttons.size():
		return ""
	return _buttons[index].text


## Smoke/test hook: set the name field without synthesising typing.
func save_as_set_name(text: String) -> void:
	if _save_as_name != null:
		_save_as_name.text = text


## Smoke/test hook: select a slot row and keep the dialog's model in step.
func save_as_select_slot(slot: int) -> void:
	_save_as_selected = clampi(slot, 1, SAVE_SLOT_COUNT)
	_on_save_as_row_pressed(_save_as_selected)


## Smoke/test hook: focus a dialog control by its stable id.
func save_as_focus_control(id: String) -> bool:
	if not _save_as_open or not SAVE_AS_IDS.has(id):
		return false
	_set_save_as_focus(id)
	return _save_as_focus_id() == id


func status_text() -> String:
	return _status.text


func quit_call_count() -> int:
	return _quit_calls


func main_menu_target() -> String:
	return _main_menu_scene


## --- notification history hooks (docs/102) ---------------------------------

func notifications_open() -> bool:
	return _notifications_open


func notification_row_count() -> int:
	return _notifications_rows.size()


func notification_row_text(index: int) -> String:
	if index < 0 or index >= _notifications_rows.size():
		return ""
	return _notifications_rows[index].text


func notification_row_a11y(index: int) -> String:
	if index < 0 or index >= _notifications_rows.size():
		return ""
	return _notifications_rows[index].accessibility_name


## Whether a displayed row carries a world anchor and can fly the camera.
## Read-only rows answer false and show the localized disabled reason instead
## of a Look action. `index` names the currently displayed row, so it follows
## the active category/severity filters.
func notification_row_actionable(index: int) -> bool:
	if _toast_center == null:
		return false
	if index < 0 or index >= _notifications_row_entries.size():
		return false
	var history_index := int(
		_notifications_row_entries[index].get("history_index", -1)
	)
	var history: Array = _toast_center.entries()
	if history_index < 0 or history_index >= history.size():
		return false
	return _toast_center.has_focus(history[history_index])


## Localized reason a displayed row is non-actionable, or an empty string when
## it is an anchored action. Rows without an anchor stay visible/listable with
## this reason; no coordinate is ever invented.
func notification_row_reason(index: int) -> String:
	if _toast_center == null:
		return ""
	if index < 0 or index >= _notifications_row_entries.size():
		return ""
	var history_index := int(
		_notifications_row_entries[index].get("history_index", -1)
	)
	var history: Array = _toast_center.entries()
	if history_index < 0 or history_index >= history.size():
		return ""
	if _toast_center.has_focus(history[history_index]):
		return ""
	return _t(
		"base.ui.notifications.no_location",
		"No camera location is recorded for this notification."
	)


## Stable focus ids for the panel: `notification_<row>`,
## `notifications_category`, `notifications_severity`,
## `notifications_clear`, or `notifications_close`.
func notification_focus_id() -> String:
	return _notification_focus_id()


func notification_clear_count() -> int:
	return _notifications_clears


func notification_clear_enabled() -> bool:
	return _notifications_clear != null and not _notifications_clear.disabled


func notification_panel_has_scroll() -> bool:
	return _notifications_scroll is ScrollContainer


func notification_status_text() -> String:
	return _notifications_status.text if _notifications_status != null else ""


func notification_empty_visible() -> bool:
	return _notifications_empty != null and _notifications_empty.visible


## Session display filter state and honest counts for deterministic smokes.
## Reading these changes nothing; filtering never mutates the stored history.
func notification_category_filter() -> String:
	return _notification_category_filter


func notification_severity_filter() -> String:
	return _notification_severity_filter


func notification_sort_mode() -> String:
	return _notification_sort_mode


func notification_sort_button() -> Button:
	return _notifications_sort_button


func notification_search_text() -> String:
	return _notification_search


func notification_search_active() -> bool:
	return _notification_search_active()


func notification_search_clear_enabled() -> bool:
	return _notifications_search_clear != null \
		and not _notifications_search_clear.disabled


func notification_search_node() -> LineEdit:
	return _notifications_search_edit


## Copy/Export controls and state for deterministic smokes. Reading these never
## changes the visible list, stored history, or any persisted file.
func notification_copy_button() -> Button:
	return _notifications_copy


func notification_export_button() -> Button:
	return _notifications_export


func notification_copy_requests() -> int:
	return _notification_copy_requests


func notification_export_requests() -> int:
	return _notification_export_requests


func notification_last_copied_text() -> String:
	return _notification_last_copied_text


func notification_last_copy_result() -> Dictionary:
	return _notification_last_copy_result.duplicate(true)


func notification_last_exported_text() -> String:
	return _notification_last_exported_text


func notification_last_export_path() -> String:
	return _notification_last_export_path


func notification_last_export_result() -> Dictionary:
	return _notification_last_export_result.duplicate(true)


func notification_last_announcement_kind() -> String:
	return _notification_last_announcement_kind


func notification_history_count() -> int:
	if _toast_center == null:
		return 0
	return _toast_center.size()


func notification_shown_count() -> int:
	return _notifications_rows.size()


## True only when stored history exists but the active filters hide every row;
## the no-history empty state answers false.
func notification_filter_empty() -> bool:
	return _notifications_filter_empty


func notification_empty_text() -> String:
	if _notifications_empty == null:
		return ""
	return _notifications_empty.text


## Unread badge/count and Notifications button hooks for deterministic smokes.
func notification_unread_count() -> int:
	if _toast_center == null or not _toast_center.has_method("unread_count"):
		return 0
	return maxi(0, int(_toast_center.unread_count()))


func notification_badge_visible() -> bool:
	return _notifications_badge != null and _notifications_badge.visible


func notification_badge_text() -> String:
	if _notifications_badge == null:
		return ""
	return _notifications_badge.text


func notification_button_text() -> String:
	var index := BUTTON_IDS.find("notifications")
	if index < 0 or index >= _buttons.size():
		return ""
	return _buttons[index].text


func notification_button_a11y_name() -> String:
	var index := BUTTON_IDS.find("notifications")
	if index < 0 or index >= _buttons.size():
		return ""
	return _buttons[index].accessibility_name


func notification_button_a11y_description() -> String:
	var index := BUTTON_IDS.find("notifications")
	if index < 0 or index >= _buttons.size():
		return ""
	return _buttons[index].accessibility_description


func notification_photo_mode_active() -> bool:
	return _photo_mode_active


## Headless a11y snapshot for the panel. Bounded like the pause rows so the
## smoke can pin labels without reading private controls.
func notifications_snapshot() -> Dictionary:
	var rows: Array = []
	for index in _notifications_rows.size():
		var row := _notifications_rows[index]
		rows.append({
			"name": row.accessibility_name,
			"description": row.accessibility_description,
			"focus_mode": row.focus_mode == Control.FOCUS_ALL,
			"actionable": notification_row_actionable(index),
			"reason": notification_row_reason(index),
		})
	return {
		"open": _notifications_open,
		"title": _a11y_entry(_notifications_title),
		"panel": _a11y_entry(_notifications_panel),
		"hint": _a11y_entry(_notifications_hint),
		"status": _a11y_entry(_notifications_status),
		"clear": _a11y_entry(_notifications_clear),
		"clear_enabled": notification_clear_enabled(),
		"copy": _a11y_entry(_notifications_copy),
		"export": _a11y_entry(_notifications_export),
		"close": _a11y_entry(_notifications_close),
		"filters": {
			"category": _a11y_entry(_notifications_category_filter_button),
			"severity": _a11y_entry(_notifications_severity_filter_button),
			"sort": _a11y_entry(_notifications_sort_button),
			"search": _a11y_entry(_notifications_search_edit),
			"search_clear": _a11y_entry(_notifications_search_clear),
			"category_value": notification_category_filter(),
			"severity_value": notification_severity_filter(),
			"sort_value": notification_sort_mode(),
			"search_value": notification_search_text(),
			"search_active": notification_search_active(),
			"search_clear_enabled": notification_search_clear_enabled(),
			"shown": notification_shown_count(),
			"history": notification_history_count(),
			"empty_filter": notification_filter_empty(),
			"empty_text": notification_empty_text(),
		},
		"rows": rows,
		"empty": _notifications_empty != null,
		"empty_label": _a11y_entry(_notifications_empty),
		"scroll": notification_panel_has_scroll(),
		"focus": notification_focus_id(),
		"unread": notification_unread_count(),
		"badge_visible": notification_badge_visible(),
		"badge_text": notification_badge_text(),
	}


func accessibility_snapshot() -> Dictionary:
	var buttons: Array = []
	for index in _buttons.size():
		var button := _buttons[index]
		buttons.append({
			"id": str(BUTTON_IDS[index]),
			"name": button.accessibility_name,
			"description": button.accessibility_description,
			"focus_mode": button.focus_mode == Control.FOCUS_ALL,
		})
	return {
		"locale": _i18n.locale() if _i18n != null else "",
		"title": _a11y_entry(_title),
		"panel": _a11y_entry(_panel),
		"buttons": buttons,
		"settings": {
			"volume": _a11y_entry(_volume_slider),
			"autosave": _a11y_entry(_autosave_option),
			"mute": _a11y_entry(_mute_toggle),
			"sound_cues": _a11y_entry(_sound_cues_option),
			"sound_cue_volume": _a11y_entry(_sound_cue_volume_slider),
			"edge_scroll": _a11y_entry(_edge_scroll_option),
			"zoom_cursor": _a11y_entry(_zoom_cursor_option),
			"camera_views_copy": _a11y_entry(_camera_views_copy),
			"camera_views_export": _a11y_entry(_camera_views_export),
			"camera_views_status": _a11y_entry(_camera_views_status),
			"label": _a11y_entry(_settings_label),
			"volume_label": _a11y_entry(_volume_label),
			"autosave_label": _a11y_entry(_autosave_label),
			"sound_cues_label": _a11y_entry(_sound_cues_label),
			"sound_cue_volume_label": _a11y_entry(_sound_cue_volume_label),
			"sound_cue_volume_value": _a11y_entry(_sound_cue_volume_value),
			"edge_scroll_label": _a11y_entry(_edge_scroll_label),
			"zoom_cursor_label": _a11y_entry(_zoom_cursor_label),
			"value": _volume,
			"autosave_seconds": _autosave_seconds,
			"muted": _muted,
			"sound_cues_on": _sound_cues,
			"sound_cue_volume_percent": _sound_cue_volume,
			"camera_edge_scroll": _camera_edge_scroll,
			"camera_zoom_to_cursor": _camera_zoom_to_cursor,
			"focus_order": focus_order(),
		},
		"settings_row": {
			"id": "settings",
			"name": _settings_button.accessibility_name,
			"description": _settings_button.accessibility_description,
			"disabled": _settings_button.disabled,
			"note": _settings_note.text,
		},
		"hint": _a11y_entry(_hint),
		"status": _a11y_entry(_status),
		"notifications": notifications_snapshot(),
		"new_city": new_city_a11y(),
		"report": report_a11y(),
		"controls": (
			_controls.accessibility_snapshot() if _controls != null else {}
		),
		"main_menu_target": _main_menu_scene,
		"quit_target": "quit",
	}


## Closed focus ring used by Tab, Up/Down, and the four gamepad directions.
## Returns the ids in order plus one flag per neighbour direction so the smoke
## can pin the cycle without reading private arrays.
func focus_cycle() -> Dictionary:
	var order: Array = []
	var top_ok := true
	var bottom_ok := true
	var left_ok := true
	var right_ok := true
	var count := _focusables.size()
	for index in count:
		var control := _focusables[index]
		order.append(str(FOCUS_IDS[index]))
		var previous := _focusables[(index - 1 + count) % count]
		var next := _focusables[(index + 1) % count]
		top_ok = top_ok and control.focus_neighbor_top == previous.get_path()
		bottom_ok = bottom_ok and control.focus_neighbor_bottom == next.get_path()
		left_ok = left_ok and control.focus_neighbor_left == previous.get_path()
		right_ok = right_ok and control.focus_neighbor_right == next.get_path()
	return {
		"order": order,
		"top": top_ok,
		"bottom": bottom_ok,
		"left": left_ok,
		"right": right_ok,
	}


func _a11y_entry(control: Control) -> Dictionary:
	if control == null:
		return {"name": "", "description": "", "live": 0}
	return {
		"name": control.accessibility_name,
		"description": control.accessibility_description,
		"live": control.accessibility_live,
	}
