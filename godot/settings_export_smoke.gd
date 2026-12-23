extends Node

## Headless contract for the read-only Settings rows Copy / Export TSV actions
## (docs/102, docs/86).
##
## Drives the real main-menu Settings overlay over an isolated profile and
## XDG data directory, plus the shared MenuSettings export model:
##   copy     - focusable Copy action, click/Enter, Ctrl+C, and API copy the
##              full modeled 30-row settings table as localized TSV; headless
##              clipboard records the exact text and reports unavailable
##   export   - focusable Export TSV action and API write deterministic atomic
##              `user://exports/settings.tsv` (injectable dir); overwrite,
##              directory target, write-failure cleanup, default path
##   full     - fixed 10 columns and all 30 modeled rows in canonical
##              alphabetical section/key order independent of search, scroll,
##              focus, locale UI state, and dictionary insertion order
##   search   - active search/scroll/focus never change the exported table
##   escape   - tabs, quotes, newlines, and carriage returns escape with
##              doubled quotes; LF endings and trailing newline
##   absent   - missing/invalid/non-finite/out-of-range values render `—` with
##              localized Missing reasons; defaults never fabricated
##   empty    - closed/hidden/empty/unavailable refusals report status and
##              never create or clobber the exported file
##   bounds   - 1,024-row / 1 MiB caps and tightened test hooks refuse safely
##   focus    - Copy/Export join the settings ring with Left/Right pair switch,
##              Enter/Space/A/click activation, Ctrl+C, and unchanged
##              Cancel/Reset/focus-return behavior
##   pad      - D-pad pair switch/accept and cancel routing
##   i18n     - exact EN/DE TSV, EN/DE keys, pseudo-locale <=120/240 bounds,
##              bounded status/live/a11y text with no raw keys
##   readonly - copy/export never touch settings file, live statics, staged
##              values, input bindings, or default profile
##
## Prints:
##   SETTINGS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")
const InputBindings = preload("res://input_bindings.gd")

const PROFILE := "settings_export_smoke"
const EXPORT_DIR := "user://settings_export_smoke_exports"
const FAILURE_DIR := "user://settings_export_smoke_fail"
const BLOCKER := "user://settings_export_smoke_blocker"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 160
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const EXPECTED_ROWS := 30
const COL_COUNT := 10
const COL_SECTION := 0
const COL_KEY := 1
const COL_LABEL := 2
const COL_VALUE := 3
const COL_DEFAULT := 4
const COL_OVERRIDE := 5
const COL_DISABLED := 6
const COL_FOCUSABLE := 7
const COL_REASON := 8
const COL_MISSING := 9

const EN_COLUMNS := ["Section", "Key", "Label", "Value", "Default", "Override", "Disabled", "Focusable", "Reason", "Missing"]
const EN_SUMMARY := "Settings — 30 rows · 1 disabled · 0 missing"
const EN_MISSING := "Missing values: 0"
const DE_COLUMNS := ["Bereich", "Schlüssel", "Bezeichnung", "Wert", "Standard", "Geändert", "Deaktiviert", "Fokussierbar", "Grund", "Fehlend"]
const DE_SUMMARY := "Einstellungen — 30 Zeilen · 1 deaktiviert · 0 fehlend"
const DE_MISSING := "Fehlende Werte: 0"

const EXPORT_I18N_KEYS := [
	"base.ui.menu.settings.export.copy",
	"base.ui.menu.settings.export.export",
	"base.ui.menu.settings.export.a11y.copy",
	"base.ui.menu.settings.export.a11y.export",
	"base.ui.menu.settings.export.a11y.live",
	"base.ui.menu.settings.export.a11y.live_idle",
	"base.ui.menu.settings.export.copy_empty",
	"base.ui.menu.settings.export.copy_closed",
	"base.ui.menu.settings.export.copy_hidden",
	"base.ui.menu.settings.export.copy_unavailable",
	"base.ui.menu.settings.export.export_empty",
	"base.ui.menu.settings.export.export_closed",
	"base.ui.menu.settings.export.export_hidden",
	"base.ui.menu.settings.export.export_unavailable",
	"base.ui.menu.settings.export.copied",
	"base.ui.menu.settings.export.copy_clipboard_unavailable",
	"base.ui.menu.settings.export.exported",
	"base.ui.menu.settings.export.export_failed",
	"base.ui.menu.settings.export.too_large",
	"base.ui.menu.settings.export.summary",
	"base.ui.menu.settings.export.missing_summary",
	"base.ui.menu.settings.export.column.section",
	"base.ui.menu.settings.export.column.key",
	"base.ui.menu.settings.export.column.label",
	"base.ui.menu.settings.export.column.value",
	"base.ui.menu.settings.export.column.default",
	"base.ui.menu.settings.export.column.override",
	"base.ui.menu.settings.export.column.disabled",
	"base.ui.menu.settings.export.column.focusable",
	"base.ui.menu.settings.export.column.reason",
	"base.ui.menu.settings.export.column.missing",
	"base.ui.menu.settings.export.yes",
	"base.ui.menu.settings.export.no",
	"base.ui.menu.settings.export.on",
	"base.ui.menu.settings.export.off",
	"base.ui.menu.settings.export.label.slot_sort",
	"base.ui.menu.settings.export.label.zone_auto_grow",
	"base.ui.menu.settings.export.reason.autosave_world_only",
	"base.ui.menu.settings.export.reason.slot_sort_picker",
	"base.ui.menu.settings.export.reason.zone_auto_grow_panel",
	"base.ui.menu.settings.export.missing.value",
	"base.ui.menu.settings.export.missing.invalid",
	"base.ui.menu.settings.export.missing.default",
	"base.ui.menu.settings.export.missing.default_invalid",
]

var _checks := 0
var _failures: PackedStringArray = []
var _menu


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _key(code: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	return event


func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func _bytes(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _write_text(path: String, text: String) -> bool:
	var absolute := ProjectSettings.globalize_path(path)
	var dir := absolute.get_base_dir()
	if not dir.is_empty() and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _remove_tree(path: String) -> void:
	if path.is_empty():
		return
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _list_files(dir_path: String) -> Array:
	var out: Array = []
	var absolute := ProjectSettings.globalize_path(dir_path)
	if not DirAccess.dir_exists_absolute(absolute):
		return out
	var dir := DirAccess.open(absolute)
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != ".." and not dir.current_is_dir():
			out.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


func _arg_value(flag: String, fallback: String) -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(flag + "="):
			return arg.substr(flag.length() + 1)
	return fallback


func _expected_tsv(
	summary: String, missing_summary: String, columns: Array, rows: Array
) -> String:
	var lines: PackedStringArray = PackedStringArray()
	lines.append("# " + summary)
	lines.append("# " + missing_summary)
	lines.append("\t".join(PackedStringArray(columns)))
	for row in rows:
		lines.append("\t".join(PackedStringArray(row)))
	return "\n".join(lines) + "\n"


func _expected_rows_en() -> Array:
	return [
		["Accessibility", "accessibility.color_mode", "Color mode", "Off", "Off", "No", "No", "Yes", "—", "No"],
		["Accessibility", "accessibility.reduced_motion", "Reduced motion", "Off", "Off", "No", "No", "Yes", "—", "No"],
		["Accessibility", "accessibility.toast_announcements", "Screen reader announcements", "Polite", "Polite", "No", "No", "Yes", "—", "No"],
		["Accessibility", "accessibility.toast_verbosity", "Announcement verbosity", "Normal", "Normal", "No", "No", "Yes", "—", "No"],
		["Accessibility", "accessibility.ui_theme", "Theme", "Dark", "Dark", "No", "No", "Yes", "—", "No"],
		["Audio", "audio.master_volume", "Master volume", "100%", "100%", "No", "No", "Yes", "—", "No"],
		["Audio", "audio.muted", "Mute", "Off", "Off", "No", "No", "Yes", "—", "No"],
		["Audio", "audio.sound_cues", "Sound cues", "On", "On", "No", "No", "Yes", "—", "No"],
		["Audio", "audio.sound_cue_volume", "Sound cue volume", "80%", "80%", "No", "No", "Yes", "—", "No"],
		["Display", "display.window_mode", "Window mode", "Windowed", "Windowed", "No", "No", "Yes", "—", "No"],
		["Display", "display.vsync", "VSync", "On", "On", "No", "No", "Yes", "—", "No"],
		["Display", "display.fps_cap", "FPS cap", "Uncapped", "Uncapped", "No", "No", "Yes", "—", "No"],
		["Display", "display.ui_scale", "UI scale", "100%", "100%", "No", "No", "Yes", "—", "No"],
		["Gameplay", "gameplay.autosave_seconds", "Autosave", "30 seconds", "30 seconds", "No", "Yes", "No", "World-only setting; change it in the pause menu.", "No"],
		["Gameplay", "gameplay.slot_sort", "Save slot sort", "Name", "Name", "No", "No", "No", "Changed in the save picker.", "No"],
		["Gameplay", "gameplay.day_night", "Day/night cycle", "On", "On", "No", "No", "Yes", "—", "No"],
		["Gameplay", "gameplay.weather_visuals", "Weather visuals", "On", "On", "No", "No", "Yes", "—", "No"],
		["Gameplay", "gameplay.weather_affects_sim", "Weather affects simulation", "On", "On", "No", "No", "Yes", "—", "No"],
		["Gameplay", "gameplay.camera_edge_scroll", "Edge scroll", "Off", "Off", "No", "No", "Yes", "—", "No"],
		["Gameplay", "gameplay.camera_zoom_to_cursor", "Zoom to cursor", "Off", "Off", "No", "No", "Yes", "—", "No"],
		["Gameplay", "gameplay.zone_auto_grow", "Zone auto-grow", "Off", "Off", "No", "No", "No", "Changed in the zone growth panel.", "No"],
		["Camera and input", "input.sensitivity", "Mouse sensitivity", "1.00x", "1.00x", "No", "No", "Yes", "—", "No"],
		["Camera and input", "input.invert_y", "Invert Y", "Off", "Off", "No", "No", "Yes", "—", "No"],
		["Notifications", "notifications.construction", "Construction", "Banner + history", "Banner + history", "No", "No", "Yes", "—", "No"],
		["Notifications", "notifications.economy", "Economy", "Banner + history", "Banner + history", "No", "No", "Yes", "—", "No"],
		["Notifications", "notifications.citizens", "Citizens and needs", "Banner + history", "Banner + history", "No", "No", "Yes", "—", "No"],
		["Notifications", "notifications.multiplayer", "Multiplayer and chat", "Banner + history", "Banner + history", "No", "No", "Yes", "—", "No"],
		["Notifications", "notifications.system", "System and errors", "Banner + history", "Banner + history", "No", "No", "Yes", "—", "No"],
		["Privacy", "privacy.crash_reports", "Crash reports", "Ask", "Ask", "No", "No", "Yes", "—", "No"],
		["Language", "ui.language", "Language", "English", "English", "No", "No", "Yes", "—", "No"],
	]


func _expected_rows_de() -> Array:
	return [
		["Barrierefreiheit", "accessibility.color_mode", "Farbmodus", "Aus", "Aus", "Nein", "Nein", "Ja", "—", "Nein"],
		["Barrierefreiheit", "accessibility.reduced_motion", "Bewegung reduzieren", "Aus", "Aus", "Nein", "Nein", "Ja", "—", "Nein"],
		["Barrierefreiheit", "accessibility.toast_announcements", "Bildschirmleser-Ansagen", "Höflich", "Höflich", "Nein", "Nein", "Ja", "—", "Nein"],
		["Barrierefreiheit", "accessibility.toast_verbosity", "Ansage-Ausführlichkeit", "Normal", "Normal", "Nein", "Nein", "Ja", "—", "Nein"],
		["Barrierefreiheit", "accessibility.ui_theme", "Farbschema", "Dunkel", "Dunkel", "Nein", "Nein", "Ja", "—", "Nein"],
		["Audio", "audio.master_volume", "Gesamtlautstärke", "100 %", "100 %", "Nein", "Nein", "Ja", "—", "Nein"],
		["Audio", "audio.muted", "Stumm", "Aus", "Aus", "Nein", "Nein", "Ja", "—", "Nein"],
		["Audio", "audio.sound_cues", "Klangsignale", "Ein", "Ein", "Nein", "Nein", "Ja", "—", "Nein"],
		["Audio", "audio.sound_cue_volume", "Klangsignallautstärke", "80 %", "80 %", "Nein", "Nein", "Ja", "—", "Nein"],
		["Anzeige", "display.window_mode", "Fenstermodus", "Fenster", "Fenster", "Nein", "Nein", "Ja", "—", "Nein"],
		["Anzeige", "display.vsync", "VSync", "Ein", "Ein", "Nein", "Nein", "Ja", "—", "Nein"],
		["Anzeige", "display.fps_cap", "FPS-Begrenzung", "Unbegrenzt", "Unbegrenzt", "Nein", "Nein", "Ja", "—", "Nein"],
		["Anzeige", "display.ui_scale", "UI-Skalierung", "100 %", "100 %", "Nein", "Nein", "Ja", "—", "Nein"],
		["Spielablauf", "gameplay.autosave_seconds", "Automatisch speichern", "30 Sekunden", "30 Sekunden", "Nein", "Ja", "Nein", "Nur in offener Stadt; im Pausenmenü ändern.", "Nein"],
		["Spielablauf", "gameplay.slot_sort", "Spielstand-Sortierung", "Name", "Name", "Nein", "Nein", "Nein", "Wird in der Spielstandauswahl geändert.", "Nein"],
		["Spielablauf", "gameplay.day_night", "Tag-Nacht-Zyklus", "Ein", "Ein", "Nein", "Nein", "Ja", "—", "Nein"],
		["Spielablauf", "gameplay.weather_visuals", "Wetterdarstellung", "Ein", "Ein", "Nein", "Nein", "Ja", "—", "Nein"],
		["Spielablauf", "gameplay.weather_affects_sim", "Wetter beeinflusst Simulation", "Ein", "Ein", "Nein", "Nein", "Ja", "—", "Nein"],
		["Spielablauf", "gameplay.camera_edge_scroll", "Rand-Scrollen", "Aus", "Aus", "Nein", "Nein", "Ja", "—", "Nein"],
		["Spielablauf", "gameplay.camera_zoom_to_cursor", "Zoom auf Cursor", "Aus", "Aus", "Nein", "Nein", "Ja", "—", "Nein"],
		["Spielablauf", "gameplay.zone_auto_grow", "Zonen-Auto-Wachstum", "Aus", "Aus", "Nein", "Nein", "Nein", "Wird im Zonenwachstum-Panel geändert.", "Nein"],
		["Kamera und Eingabe", "input.sensitivity", "Maus-Empfindlichkeit", "1,00x", "1,00x", "Nein", "Nein", "Ja", "—", "Nein"],
		["Kamera und Eingabe", "input.invert_y", "Y invertieren", "Aus", "Aus", "Nein", "Nein", "Ja", "—", "Nein"],
		["Benachrichtigungen", "notifications.construction", "Bau", "Einblendung + Verlauf", "Einblendung + Verlauf", "Nein", "Nein", "Ja", "—", "Nein"],
		["Benachrichtigungen", "notifications.economy", "Wirtschaft", "Einblendung + Verlauf", "Einblendung + Verlauf", "Nein", "Nein", "Ja", "—", "Nein"],
		["Benachrichtigungen", "notifications.citizens", "Bürger und Bedürfnisse", "Einblendung + Verlauf", "Einblendung + Verlauf", "Nein", "Nein", "Ja", "—", "Nein"],
		["Benachrichtigungen", "notifications.multiplayer", "Mehrspieler und Chat", "Einblendung + Verlauf", "Einblendung + Verlauf", "Nein", "Nein", "Ja", "—", "Nein"],
		["Benachrichtigungen", "notifications.system", "System und Fehler", "Einblendung + Verlauf", "Einblendung + Verlauf", "Nein", "Nein", "Ja", "—", "Nein"],
		["Datenschutz", "privacy.crash_reports", "Absturzberichte", "Fragen", "Fragen", "Nein", "Nein", "Ja", "—", "Nein"],
		["Sprache", "ui.language", "Sprache", "English", "English", "Nein", "Nein", "Ja", "—", "Nein"],
	]


func _rows_by_key(rows: Array) -> Dictionary:
	var out := {}
	for raw in rows:
		var cells: Array = raw
		if cells.size() > COL_KEY:
			out[str(cells[COL_KEY])] = cells
	return out


func _row_for(rows: Array, key: String) -> Array:
	return _rows_by_key(rows).get(key, [])


func _live_snapshot() -> Dictionary:
	return {
		"live_volume": MenuSettings.live_volume,
		"live_muted": MenuSettings.live_muted,
		"sound_cues": MenuSettings.sound_cues,
		"sound_cue_volume": MenuSettings.sound_cue_volume,
		"color_mode": MenuSettings.color_mode,
		"ui_theme": MenuSettings.ui_theme,
		"reduced_motion": MenuSettings.reduced_motion,
		"toast_announcements": MenuSettings.toast_announcements,
		"toast_verbosity": MenuSettings.toast_verbosity,
		"notification_prefs": MenuSettings.notification_prefs.duplicate(true),
		"autosave_seconds": MenuSettings.autosave_seconds,
		"day_night": MenuSettings.day_night,
		"weather_visuals": MenuSettings.weather_visuals,
		"weather_affects_sim": MenuSettings.weather_affects_sim,
		"camera_edge_scroll": MenuSettings.camera_edge_scroll,
		"camera_zoom_to_cursor": MenuSettings.camera_zoom_to_cursor,
		"zone_auto_grow": MenuSettings.zone_auto_grow,
		"crash_reports": MenuSettings.crash_reports,
		"look_sensitivity": MenuSettings.look_sensitivity,
		"look_invert_y": MenuSettings.look_invert_y,
		"bindings": str(InputBindings.snapshot()),
	}


func _focus_cycle_top_ok(start: Control, required: Array) -> bool:
	if start == null:
		return false
	var current: Control = start
	var seen: Array = []
	for _step in 64:
		seen.append(current)
		var next := current.get_node_or_null(current.focus_neighbor_top)
		if not (next is Control):
			return false
		current = next as Control
		if current == start:
			for item in required:
				if not seen.has(item):
					return false
			return seen.size() >= required.size()
	return false


func _a11y_bounded(snapshot: Dictionary) -> bool:
	if not _menu._a11y_no_leak(snapshot):
		return false
	if not _menu._a11y_descriptions_bounded(snapshot):
		return false
	var settings: Dictionary = snapshot.get("settings", {})
	for key in ["export_copy", "export_tsv"]:
		var entry: Dictionary = settings.get(key, {})
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty() \
				or str(entry.get("name", "")).length() > A11Y_NAME_LIMIT \
				or str(entry.get("description", "")).length() > A11Y_DESC_LIMIT:
			return false
	var live: Dictionary = snapshot.get("live", {})
	return str(live.get("settings_export_live", "")) == "polite"


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var search_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var en_i18n = WorldI18n.new("en")
	var de_i18n = WorldI18n.new("de")
	var expected_en := _expected_tsv(
		EN_SUMMARY, EN_MISSING, EN_COLUMNS, _expected_rows_en()
	)
	var expected_de := _expected_tsv(
		DE_SUMMARY, DE_MISSING, DE_COLUMNS, _expected_rows_de()
	)

	var settings_path := MenuSettings.active_settings_path()
	var default_settings_path := str(
		MenuSettings.profile_paths("default")["settings"]
	)
	var profile_dir := settings_path.get_base_dir()
	var default_existed := FileAccess.file_exists(default_settings_path)
	var default_bytes := _bytes(default_settings_path)
	_remove_tree(ProjectSettings.globalize_path(profile_dir))
	_remove_tree(ProjectSettings.globalize_path(EXPORT_DIR))
	_remove_tree(ProjectSettings.globalize_path(FAILURE_DIR))
	if FileAccess.file_exists(BLOCKER):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(BLOCKER))

	copy_ok = _check(MenuSettings.active_profile() == PROFILE, "profile") and copy_ok
	copy_ok = _check(
		settings_path.contains("/profiles/" + PROFILE + "/"),
		"profile_path"
	) and copy_ok

	var menu = load("res://main_menu.tscn").instantiate()
	add_child(menu)
	_menu = menu
	for _index in 3:
		await get_tree().process_frame

	_menu.settings_set_export_dir("")
	empty_ok = _check(
		menu.settings_export_filename() == "settings.tsv"
			and menu.settings_export_path() == "user://exports/settings.tsv"
			and ProjectSettings.globalize_path(
				menu.settings_export_path()
			).is_absolute_path()
			and menu.settings_export_limits() == {
				"rows": 1024, "bytes": 1048576,
			},
		"default_path_limits"
	) and empty_ok
	focus_ok = _check(
		menu.settings_copy_button() != null
			and menu.settings_export_button() != null
			and menu.settings_copy_button().focus_mode == Control.FOCUS_ALL
			and menu.settings_export_button().focus_mode == Control.FOCUS_ALL
			and menu._settings_export_actions_row != null
			and menu._settings_export_live != null
			and menu.settings_export_snapshot()["live_mode"] == "polite",
		"controls_built"
	) and focus_ok

	# --- closed refusal before the panel opens -------------------------------
	var closed_copy: Dictionary = menu.copy_settings_export()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and int(closed_copy.get("rows", -1)) == 0
			and not bool(closed_copy.get("written", true))
			and str(menu._settings_status.text)
				== en_i18n.t("base.ui.menu.settings.export.copy_closed"),
		"closed_copy_refused"
	) and empty_ok
	var closed_export: Dictionary = menu.export_settings_tsv()
	empty_ok = _check(
		not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and str(closed_export.get("path", "x")).is_empty()
			and not bool(closed_export.get("written", true))
			and str(menu._settings_status.text)
				== en_i18n.t("base.ui.menu.settings.export.export_closed")
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(EXPORT_DIR)
			),
		"closed_export_refused"
	) and empty_ok

	# --- open: default full EN copy/export ------------------------------------
	menu._open_settings()
	await get_tree().process_frame
	full_ok = _check(
		menu._settings_overlay.visible
			and menu._settings_export_actions_row.is_visible_in_tree()
			and menu.settings_copy_button().is_visible_in_tree()
			and menu.settings_export_button().is_visible_in_tree()
			and not menu.settings_copy_button().disabled
			and not menu.settings_export_button().disabled
			and menu.settings_copy_button().text == "Copy"
			and menu.settings_export_button().text == "Export TSV"
			and str(menu.settings_copy_button().accessibility_name) == "Copy"
			and str(menu.settings_export_button().accessibility_name) == "Export TSV"
			and not str(menu.settings_copy_button().accessibility_description).is_empty()
			and not str(menu.settings_export_button().accessibility_description).is_empty()
			and _a11y_bounded(menu.accessibility_snapshot()),
		"open_controls"
	) and full_ok

	full_ok = _check(
		menu.settings_export_columns() == EN_COLUMNS
			and menu.settings_export_rows() == _expected_rows_en()
			and menu.settings_export_rows().size() == EXPECTED_ROWS
			and menu.settings_export_summary() == EN_SUMMARY
			and menu.settings_export_text() == expected_en
			and expected_en.ends_with("\n")
			and not expected_en.contains("\r")
			and expected_en.count("\n") == EXPECTED_ROWS + 3,
		"full_en_text"
	) and full_ok

	var state_before: Dictionary = menu._menu_settings_state()
	var live_before := _live_snapshot()
	var settings_existed := FileAccess.file_exists(settings_path)
	var settings_bytes := _bytes(settings_path)
	var bindings_before := str(InputBindings.snapshot())

	# --- copy default EN ------------------------------------------------------
	var copy_before: int = menu.settings_copy_requests()
	var copy_result: Dictionary = menu.copy_settings_export()
	var copy_snap: Dictionary = menu.settings_export_snapshot()
	var expected_copy_status: String = en_i18n.t(
		"base.ui.menu.settings.export.copy_clipboard_unavailable",
		{"rows": en_i18n.format_int(EXPECTED_ROWS)}
	)
	copy_ok = _check(
		menu.settings_copy_requests() == copy_before + 1
			and bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and str(copy_result.get("reason", "")) == "headless"
			and not bool(copy_result.get("clipboard", true))
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("filtered", true))
			and int(copy_result.get("rows", -1)) == EXPECTED_ROWS
			and int(copy_result.get("bytes", -1))
				== expected_en.to_utf8_buffer().size()
			and str(copy_result.get("text", "")) == expected_en
			and menu._settings_export_last_copied_text == expected_en
			and str(copy_snap["status"]) == expected_copy_status
			and str(copy_snap["status"]).length() <= A11Y_STATUS_LIMIT
			and str(copy_snap["live"]) == str(copy_snap["status"])
			and str(copy_snap["live"]).length() <= A11Y_LIVE_LIMIT
			and str(copy_snap["last_kind"]) == "copy"
			and _a11y_bounded(menu.accessibility_snapshot()),
		"copy_default"
	) and copy_ok

	menu.settings_copy_button().grab_focus()
	await get_tree().process_frame
	var button_copy_before: int = menu.settings_copy_requests()
	menu.settings_copy_button().pressed.emit()
	copy_ok = _check(
		menu.settings_copy_requests() == button_copy_before + 1
			and menu._settings_export_last_copied_text == expected_en
			and menu.settings_copy_button().has_focus(),
		"copy_button"
	) and copy_ok
	var ctrl_before: int = menu.settings_copy_requests()
	menu._unhandled_input(_key(KEY_C, true))
	copy_ok = _check(
		menu.settings_copy_requests() == ctrl_before + 1
			and menu._settings_export_last_copied_text == expected_en
			and menu.settings_export_last_announcement_kind() == "copy",
		"copy_ctrl_c"
	) and copy_ok
	var plain_before: int = menu.settings_copy_requests()
	menu._unhandled_input(_key(KEY_C, false))
	copy_ok = _check(
		menu.settings_copy_requests() == plain_before,
		"plain_c_no_copy"
	) and copy_ok

	# --- export default EN: atomic, overwrite, directory target ---------------
	menu.settings_set_export_dir(EXPORT_DIR)
	var export_rel: String = menu.settings_export_path()
	var export_abs := ProjectSettings.globalize_path(export_rel)
	export_ok = _check(
		export_rel == EXPORT_DIR.path_join("settings.tsv")
			and export_abs.is_absolute_path(),
		"export_path"
	) and export_ok
	var export_before: int = menu.settings_export_requests()
	var export_result: Dictionary = menu.export_settings_tsv()
	export_ok = _check(
		menu.settings_export_requests() == export_before + 1
			and bool(export_result.get("ok", false))
			and str(export_result.get("status", "")) == "exported"
			and bool(export_result.get("written", false))
			and int(export_result.get("rows", -1)) == EXPECTED_ROWS
			and int(export_result.get("bytes", -1))
				== expected_en.to_utf8_buffer().size()
			and str(export_result.get("path", "")) == export_abs
			and str(export_result.get("file", "")) == export_rel
			and str(export_result.get("text", "")) == expected_en
			and str(export_result.get("error", "x")).is_empty()
			and FileAccess.file_exists(export_rel)
			and _read_text(export_rel) == expected_en
			and not FileAccess.file_exists(export_abs + ".tmp")
			and menu._settings_export_last_export_path == export_abs
			and menu._settings_export_last_exported_text == expected_en
			and menu._settings_status.text == en_i18n.t(
				"base.ui.menu.settings.export.exported",
				{"rows": en_i18n.format_int(EXPECTED_ROWS), "file": "settings.tsv"}
			)
			and menu.settings_export_last_announcement_kind() == "export",
		"export_default"
	) and export_ok
	export_ok = _check(
		_write_text(export_rel, "sentinel") and _read_text(export_rel) == "sentinel",
		"overwrite_fixture"
	) and export_ok
	var overwrite_result: Dictionary = menu.export_settings_tsv()
	export_ok = _check(
		bool(overwrite_result.get("ok", false))
			and str(overwrite_result.get("status", "")) == "exported"
			and _read_text(export_rel) == expected_en
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export_overwrite"
	) and export_ok
	var dir_result: Dictionary = menu.export_settings_tsv(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", "")).ends_with("/settings.tsv")
			and _read_text(export_rel) == expected_en
			and _list_files(EXPORT_DIR) == ["settings.tsv"],
		"export_directory_target"
	) and export_ok
	menu.settings_export_button().grab_focus()
	await get_tree().process_frame
	var button_export_before: int = menu.settings_export_requests()
	menu.settings_export_button().pressed.emit()
	export_ok = _check(
		menu.settings_export_requests() == button_export_before + 1
			and menu.settings_export_button().has_focus()
			and _read_text(export_rel) == expected_en,
		"export_button"
	) and export_ok

	# --- readonly: copy/export touch no settings, statics, or bindings --------
	readonly_ok = _check(
		menu._menu_settings_state() == state_before
			and _live_snapshot() == live_before
			and str(InputBindings.snapshot()) == bindings_before
			and FileAccess.file_exists(settings_path) == settings_existed
			and _bytes(settings_path) == settings_bytes
			and FileAccess.file_exists(default_settings_path) == default_existed
			and _bytes(default_settings_path) == default_bytes,
		"readonly_state"
	) and readonly_ok

	# --- IO failure leaves existing export and blocker untouched --------------
	export_ok = _check(
		_write_text(BLOCKER, "not a directory"), "blocker_fixture"
	) and export_ok
	var before_fail := _read_text(export_rel)
	var fail_result: Dictionary = menu.export_settings_tsv(
		BLOCKER.path_join("settings.tsv")
	)
	export_ok = _check(
		not bool(fail_result.get("ok", true))
			and str(fail_result.get("status", "")) == "failed"
			and str(fail_result.get("error", "")) == "mkdir_failed"
			and not bool(fail_result.get("written", true))
			and str(fail_result.get("path", "x")).is_empty()
			and int(fail_result.get("rows", -1)) == EXPECTED_ROWS
			and _read_text(BLOCKER) == "not a directory"
			and _read_text(export_rel) == before_fail
			and menu._settings_status.text == en_i18n.t(
				"base.ui.menu.settings.export.export_failed",
				{"reason": "mkdir_failed"}
			),
		"export_io_failure"
	) and export_ok

	# --- DE exact TSV and locale labels ---------------------------------------
	menu._i18n.set_locale("de")
	menu._apply_locale("de")
	await get_tree().process_frame
	i18n_ok = _check(
		menu.settings_copy_button().text == de_i18n.t("base.ui.menu.settings.export.copy")
			and menu.settings_copy_button().text != en_i18n.t("base.ui.menu.settings.export.copy")
			and menu.settings_export_button().text == de_i18n.t("base.ui.menu.settings.export.export")
			and menu.settings_export_button().text != en_i18n.t("base.ui.menu.settings.export.export")
			and menu.settings_export_columns() == DE_COLUMNS
			and menu.settings_export_rows() == _expected_rows_de()
			and menu.settings_export_summary() == DE_SUMMARY
			and menu.settings_export_text() == expected_de
			and _a11y_bounded(menu.accessibility_snapshot()),
		"i18n_de_ui_full"
	) and i18n_ok
	var de_export: Dictionary = menu.export_settings_tsv()
	i18n_ok = _check(
		bool(de_export.get("ok", false))
			and str(de_export.get("text", "")) == expected_de
			and _read_text(export_rel) == expected_de,
		"i18n_de_export"
	) and i18n_ok
	menu._i18n.set_locale("en")
	menu._apply_locale("en")
	await get_tree().process_frame

	# --- escape: tabs, quotes, newlines, CR -----------------------------------
	escape_ok = _check(
		MenuSettings.settings_tsv_escape("plain") == "plain"
			and MenuSettings.settings_tsv_escape("a\tb") == "\"a\tb\""
			and MenuSettings.settings_tsv_escape("line1\nline2") == "\"line1\nline2\""
			and MenuSettings.settings_tsv_escape("car\rreturn") == "\"car\rreturn\""
			and MenuSettings.settings_tsv_escape("say \"hi\"") == "\"say \"\"hi\"\"\"",
		"escape_fields"
	) and escape_ok
	var escaped_tsv := MenuSettings.settings_format_tsv(
		["A", "B"], [["x\ty", "q\"z\nw"]]
	)
	escape_ok = _check(
		escaped_tsv == "A\tB\n\"x\ty\"\t\"q\"\"z\nw\"\n"
			and escaped_tsv.ends_with("\n")
			and not escaped_tsv.contains("\r"),
		"escape_table"
	) and escape_ok

	# --- absent/invalid values use `—` + localized reasons --------------------
	var partial: Dictionary = MenuSettings.defaults().duplicate(true)
	partial.erase("volume")
	partial["vsync"] = "true"
	partial["sensitivity"] = NAN
	partial["fps_cap"] = 999
	partial["ui_scale"] = 1.3
	partial["notification_prefs"] = {"construction": "banner_history"}
	var bad_defaults: Dictionary = MenuSettings.defaults().duplicate(true)
	bad_defaults.erase("crash_reports")
	var partial_rows: Array = MenuSettings.settings_export_rows(
		partial, bad_defaults, en_i18n
	)
	var partial_stats: Dictionary = MenuSettings.settings_export_stats(
		partial, bad_defaults, en_i18n
	)
	var volume_row := _row_for(partial_rows, "audio.master_volume")
	var vsync_row := _row_for(partial_rows, "display.vsync")
	var sensitivity_row := _row_for(partial_rows, "input.sensitivity")
	var fps_row := _row_for(partial_rows, "display.fps_cap")
	var scale_row := _row_for(partial_rows, "display.ui_scale")
	var economy_row := _row_for(partial_rows, "notifications.economy")
	var privacy_row := _row_for(partial_rows, "privacy.crash_reports")
	absent_ok = _check(
		partial_rows.size() == EXPECTED_ROWS
			and int(partial_stats.get("missing", -1)) == 10
			and int(partial_stats.get("disabled", -1)) == 1
			and volume_row.size() == COL_COUNT
			and str(volume_row[COL_VALUE]) == "—"
			and str(volume_row[COL_DEFAULT]) == "100%"
			and str(volume_row[COL_OVERRIDE]) == "—"
			and str(volume_row[COL_REASON]) == "Master volume unavailable"
			and str(volume_row[COL_MISSING]) == "Yes"
			and str(vsync_row[COL_VALUE]) == "—"
			and str(vsync_row[COL_DEFAULT]) == "On"
			and str(vsync_row[COL_REASON]) == "VSync has an invalid value"
			and str(vsync_row[COL_MISSING]) == "Yes"
			and str(sensitivity_row[COL_VALUE]) == "—"
			and str(sensitivity_row[COL_REASON]) == "Mouse sensitivity has an invalid value"
			and str(sensitivity_row[COL_MISSING]) == "Yes"
			and str(fps_row[COL_VALUE]) == "—"
			and str(fps_row[COL_REASON]) == "FPS cap has an invalid value"
			and str(scale_row[COL_VALUE]) == "—"
			and str(scale_row[COL_REASON]) == "UI scale has an invalid value"
			and str(economy_row[COL_VALUE]) == "—"
			and str(economy_row[COL_REASON]) == "Economy unavailable"
			and str(economy_row[COL_MISSING]) == "Yes"
			and str(privacy_row[COL_DEFAULT]) == "—"
			and str(privacy_row[COL_VALUE]) == "Ask"
			and str(privacy_row[COL_OVERRIDE]) == "—"
			and str(privacy_row[COL_REASON]) == "Crash reports default unavailable"
			and str(privacy_row[COL_MISSING]) == "Yes",
		"absent_rows"
	) and absent_ok
	var partial_text: String = MenuSettings.settings_export_build_text(
		partial, bad_defaults, en_i18n
	)
	absent_ok = _check(
		partial_text.begins_with(
			"# Settings — 30 rows · 1 disabled · 10 missing\n# Missing values: 10\n"
		)
			and partial_text.contains("Audio\taudio.master_volume\tMaster volume\t—\t100%\t—\tNo\tYes\tMaster volume unavailable\tYes")
			and not partial_text.contains("Master volume\t0\t"),
		"absent_text"
	) and absent_ok
	# Container wrong type invalidates every nested notification row.
	var bad_container: Dictionary = MenuSettings.defaults().duplicate(true)
	bad_container["notification_prefs"] = []
	var container_rows: Array = MenuSettings.settings_export_rows(
		bad_container, MenuSettings.defaults(), en_i18n
	)
	var container_row := _row_for(container_rows, "notifications.construction")
	absent_ok = _check(
		str(container_row[COL_VALUE]) == "—"
			and str(container_row[COL_REASON]) == "Construction has an invalid value"
			and str(container_row[COL_MISSING]) == "Yes",
		"absent_container"
	) and absent_ok
	# Same missing state through the real overlay export path (normal defaults).
	var overlay_partial_text: String = MenuSettings.settings_export_build_text(
		partial, MenuSettings.defaults(), en_i18n
	)
	menu.settings_set_export_state_for_smoke(partial)
	var partial_export: Dictionary = menu.export_settings_tsv()
	absent_ok = _check(
		bool(partial_export.get("ok", false))
			and str(partial_export.get("text", "")) == overlay_partial_text
			and _read_text(export_rel) == overlay_partial_text
			and int(partial_export.get("missing", -1)) == 9,
		"absent_overlay_export"
	) and absent_ok
	menu.settings_set_export_state_for_smoke(null)

	# --- empty/unavailable/hidden refusals ------------------------------------
	var sentinel_text := expected_en
	_write_text(export_rel, sentinel_text)
	menu.settings_set_export_state_for_smoke({})
	var empty_copy: Dictionary = menu.copy_settings_export()
	var empty_copy_status: String = menu._settings_status.text
	var empty_export: Dictionary = menu.export_settings_tsv()
	empty_ok = _check(
		not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and empty_copy_status == en_i18n.t(
				"base.ui.menu.settings.export.copy_empty"
			)
			and not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and str(empty_export.get("path", "x")).is_empty()
			and menu._settings_status.text == en_i18n.t(
				"base.ui.menu.settings.export.export_empty"
			)
			and _read_text(export_rel) == sentinel_text,
		"empty_refused"
	) and empty_ok
	menu.settings_set_export_state_for_smoke(null)
	menu.settings_set_export_unavailable_for_smoke(true)
	var unavailable_copy: Dictionary = menu.copy_settings_export()
	var unavailable_export: Dictionary = menu.export_settings_tsv()
	empty_ok = _check(
		str(unavailable_copy.get("status", "")) == "unavailable"
			and menu._settings_status.text == en_i18n.t(
				"base.ui.menu.settings.export.export_unavailable"
			)
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and _read_text(export_rel) == sentinel_text,
		"unavailable_refused"
	) and empty_ok
	menu.settings_set_export_unavailable_for_smoke(false)
	menu.visible = false
	await get_tree().process_frame
	var hidden_copy: Dictionary = menu.copy_settings_export()
	empty_ok = _check(
		not menu._settings_overlay.is_visible_in_tree()
			and str(hidden_copy.get("status", "")) == "hidden"
			and str(hidden_copy.get("reason", "")) == "hidden"
			and menu._settings_status.text == en_i18n.t(
				"base.ui.menu.settings.export.copy_hidden"
			),
		"hidden_copy_refused"
	) and empty_ok
	var hidden_export: Dictionary = menu.export_settings_tsv()
	empty_ok = _check(
		str(hidden_export.get("status", "")) == "hidden"
			and str(hidden_export.get("error", "")) == "hidden"
			and menu._settings_status.text == en_i18n.t(
				"base.ui.menu.settings.export.export_hidden"
			)
			and _read_text(export_rel) == sentinel_text,
		"hidden_export_refused"
	) and empty_ok
	menu.visible = true
	await get_tree().process_frame
	empty_ok = _check(
		menu._settings_overlay.is_visible_in_tree()
			and menu._settings_export_actions_row.is_visible_in_tree(),
		"hidden_restored"
	) and empty_ok

	# --- bounds: row/byte caps and restore ------------------------------------
	menu.settings_set_export_bounds(28, 1048576)
	bounds_ok = _check(
		menu.settings_export_limits() == {"rows": 28, "bytes": 1048576}
			and not menu.settings_export_within_bounds(),
		"bounds_row_limit"
	) and bounds_ok
	var row_bound: Dictionary = menu.export_settings_tsv()
	bounds_ok = _check(
		not bool(row_bound.get("ok", true))
			and str(row_bound.get("status", "")) == "too_large"
			and str(row_bound.get("error", "")) == "too_large"
			and not bool(row_bound.get("written", true))
			and menu._settings_status.text == en_i18n.t(
				"base.ui.menu.settings.export.too_large"
			)
			and _read_text(export_rel) == sentinel_text,
		"bounds_row_refused"
	) and bounds_ok
	menu.settings_set_export_bounds(1024, 64)
	var byte_bound: Dictionary = menu.export_settings_tsv()
	bounds_ok = _check(
		menu.settings_export_limits() == {"rows": 1024, "bytes": 64}
			and str(byte_bound.get("status", "")) == "too_large"
			and _read_text(export_rel) == sentinel_text,
		"bounds_byte_refused"
	) and bounds_ok
	menu.settings_set_export_bounds(0, 0)
	bounds_ok = _check(
		menu.settings_export_limits() == {"rows": 1024, "bytes": 1048576}
			and menu.settings_export_within_bounds(),
		"bounds_restored"
	) and bounds_ok

	# --- focus/pad/Ctrl+C routing and search independence ---------------------
	focus_ok = _check(
		menu.settings_copy_button().focus_neighbor_left
			== menu.settings_export_button().get_path()
			and menu.settings_copy_button().focus_neighbor_right
			== menu.settings_export_button().get_path()
			and menu.settings_export_button().focus_neighbor_left
			== menu.settings_copy_button().get_path()
			and menu.settings_export_button().focus_neighbor_right
			== menu.settings_copy_button().get_path()
			and menu._settings_pad_actions.focus_neighbor_bottom
			== menu.settings_copy_button().get_path()
			and menu.settings_copy_button().focus_neighbor_top
			== menu._settings_pad_actions.get_path()
			and menu.settings_export_button().focus_neighbor_top
			== menu._settings_pad_actions.get_path()
			and menu.settings_copy_button().focus_neighbor_bottom
			== menu._settings_export.get_path()
			and menu.settings_export_button().focus_neighbor_bottom
			== menu._settings_export.get_path()
			and menu._settings_export.focus_neighbor_top
			== menu.settings_copy_button().get_path()
			and menu._settings_import.focus_neighbor_top
			== menu.settings_export_button().get_path(),
		"focus_wiring"
	) and focus_ok
	var ring_ok: bool = _focus_cycle_top_ok(
		menu.settings_copy_button(),
		[
			menu.settings_copy_button(),
			menu._settings_pad_actions,
			menu._settings_export,
			menu._settings_reference,
		]
	)
	focus_ok = _check(ring_ok, "focus_ring_closed") and focus_ok
	menu.settings_copy_button().grab_focus()
	await get_tree().process_frame
	focus_ok = _check(
		menu.settings_copy_button().has_focus()
			and menu._ring_target == menu.settings_copy_button(),
		"focus_copy"
	) and focus_ok
	var pad_copy_before: int = menu.settings_copy_requests()
	pad_ok = _check(
		menu.settings_handle_pad("ui_right")
			and menu.settings_export_button().has_focus()
			and menu._ring_target == menu.settings_export_button()
			and menu.settings_handle_pad("ui_left")
			and menu.settings_copy_button().has_focus(),
		"pad_pair_switch"
	) and pad_ok
	pad_ok = _check(
		menu.settings_handle_pad("ui_accept")
			and menu.settings_copy_requests() == pad_copy_before + 1
			and menu.settings_copy_button().has_focus()
			and menu._settings_export_last_copied_text == expected_en,
		"pad_accept_copy"
	) and pad_ok
	menu.settings_export_button().grab_focus()
	await get_tree().process_frame
	var pad_export_before: int = menu.settings_export_requests()
	pad_ok = _check(
		menu.settings_handle_pad("ui_accept")
			and menu.settings_export_requests() == pad_export_before + 1
			and menu.settings_export_button().has_focus()
			and _read_text(export_rel) == expected_en,
		"pad_accept_export"
	) and pad_ok

	# Stage preview values, then prove search/scroll/focus/dict order do not
	# change the exported table.
	menu._on_volume_changed(37.0)
	menu._on_muted_toggled(true)
	menu._on_window_mode_selected(MenuSettings.WINDOW_MODES.find("fullscreen"))
	menu._on_fps_selected(MenuSettings.FPS_CAPS.find(60))
	var staged_text: String = menu.settings_export_text()
	search_ok = _check(
		menu._volume == 37
			and menu._muted
			and menu._window_mode == "fullscreen"
			and menu._fps_cap == 60
			and staged_text.contains("Audio\taudio.master_volume\tMaster volume\t37%\t100%\tYes\tNo\tYes\t—\tNo")
			and staged_text.contains("Audio\taudio.muted\tMute\tOn\tOff\tYes\tNo\tYes\t—\tNo")
			and staged_text.contains("Display\tdisplay.window_mode\tWindow mode\tFullscreen\tWindowed\tYes\tNo\tYes\t—\tNo")
			and staged_text.contains("Display\tdisplay.fps_cap\tFPS cap\t60 FPS\tUncapped\tYes\tNo\tYes\t—\tNo")
			and staged_text.begins_with("# Settings — 30 rows · 1 disabled · 0 missing\n"),
		"staged_preview"
	) and search_ok
	menu._settings_search_set_for_smoke("language")
	await get_tree().process_frame
	var scroll: ScrollContainer = menu._settings_overlay.find_child(
		"SettingsScroll", true, false
	) as ScrollContainer
	if scroll != null:
		scroll.scroll_vertical = 240
	menu.settings_export_button().grab_focus()
	await get_tree().process_frame
	var search_copy: Dictionary = menu.copy_settings_export()
	var search_export: Dictionary = menu.export_settings_tsv()
	search_ok = _check(
		menu._settings_search_active
			and not menu._settings_export_actions_row.is_visible_in_tree()
			and menu.settings_export_text() == staged_text
			and str(search_copy.get("text", "")) == staged_text
			and str(search_export.get("text", "")) == staged_text
			and _read_text(export_rel) == staged_text
			and menu.settings_export_rows().size() == EXPECTED_ROWS,
		"search_scroll_focus_independent"
	) and search_ok
	var staged_state: Dictionary = menu._menu_settings_state()
	var reversed_state := {}
	var keys: Array = staged_state.keys()
	keys.sort()
	keys.reverse()
	for key in keys:
		reversed_state[key] = staged_state[key]
	search_ok = _check(
		MenuSettings.settings_export_build_text(
			reversed_state, MenuSettings.defaults(), en_i18n
		) == staged_text,
		"payload_order_independent"
	) and search_ok
	menu._on_settings_search_clear_pressed()
	await get_tree().process_frame
	if scroll != null:
		scroll.scroll_vertical = 0
	search_ok = _check(
		menu._settings_export_actions_row.is_visible_in_tree()
			and menu.settings_export_text() == staged_text,
		"search_clear_restores"
	) and search_ok

	# Cancel restores staged previews, closes, returns focus to Settings; then
	# Reset restores defaults and never writes settings.
	var cancel_event := InputEventAction.new()
	cancel_event.action = "ui_cancel"
	cancel_event.pressed = true
	menu._unhandled_input(cancel_event)
	await get_tree().process_frame
	focus_ok = _check(
		not menu._settings_overlay.visible
			and menu._volume == MenuSettings.DEFAULT_VOLUME
			and menu._muted == MenuSettings.DEFAULT_MUTED
			and menu._window_mode == MenuSettings.DEFAULT_WINDOW_MODE
			and menu._fps_cap == MenuSettings.DEFAULT_FPS_CAP
			and menu._focus_index == menu._index_of("settings")
			and menu._buttons[menu._index_of("settings")].focus_mode == Control.FOCUS_ALL
			and not FileAccess.file_exists(settings_path),
		"cancel_restores"
	) and focus_ok
	var after_cancel_copy: Dictionary = menu.copy_settings_export()
	focus_ok = _check(
		str(after_cancel_copy.get("status", "")) == "closed"
			and menu._settings_status.text == en_i18n.t(
				"base.ui.menu.settings.export.copy_closed"
			),
		"closed_after_cancel"
	) and focus_ok
	menu._open_settings()
	await get_tree().process_frame
	menu._on_settings_reset()
	await get_tree().process_frame
	focus_ok = _check(
		menu._settings_status.text == en_i18n.t("base.ui.menu.settings.reset_done")
			and menu.settings_export_text() == expected_en
			and not FileAccess.file_exists(settings_path),
		"reset_unaffected"
	) and focus_ok
	_write_text(export_rel, expected_en)

	# --- EN/DE keys + pseudo bounds -------------------------------------------
	var pseudo_path := _arg_value("--pseudo-locale", "")
	var pseudo_table: Dictionary = {}
	if pseudo_path.is_empty():
		i18n_ok = _check(false, "pseudo_path") and i18n_ok
	else:
		var parsed = JSON.parse_string(_read_text(pseudo_path))
		if parsed is Dictionary:
			pseudo_table = parsed
		else:
			i18n_ok = _check(false, "pseudo_table") and i18n_ok
	var keys_ok := true
	var pseudo_ok := not pseudo_table.is_empty()
	for raw_key in EXPORT_I18N_KEYS:
		var key := str(raw_key)
		var en_text := en_i18n.t(key)
		var de_text := de_i18n.t(key)
		if not en_i18n.has_key(key, "en") or not de_i18n.has_key(key, "de"):
			keys_ok = false
		if en_text.is_empty() or de_text.is_empty() \
				or en_text.begins_with("!") or de_text.begins_with("!") \
				or en_text == de_text:
			keys_ok = false
		if not pseudo_table.has(key):
			pseudo_ok = false
		else:
			var pseudo_text := str(pseudo_table[key])
			if not pseudo_text.begins_with("«") or pseudo_text.length() > 120:
				pseudo_ok = false
	i18n_ok = _check(keys_ok, "i18n_en_de_keys") and i18n_ok
	i18n_ok = _check(pseudo_ok, "i18n_pseudo_bounds") and i18n_ok
	if not pseudo_table.is_empty():
		menu._i18n.set_override_table(pseudo_table)
		menu._apply_locale("en")
		await get_tree().process_frame
		var pseudo_snapshot: Dictionary = menu.accessibility_snapshot()
		var pseudo_export: String = menu.settings_export_text()
		i18n_ok = _check(
			menu.settings_copy_button().text.begins_with("«")
				and menu.settings_export_button().text.begins_with("«")
				and menu.settings_copy_button().text.length() <= 120
				and menu.settings_export_button().text.length() <= 120
				and _a11y_bounded(pseudo_snapshot)
				and pseudo_export.begins_with("# «")
				and not pseudo_export.contains("!base.ui.")
				and str(pseudo_snapshot["settings"]["export_copy"]["description"]).length()
					<= A11Y_DESC_LIMIT
				and str(pseudo_snapshot["live"]["settings_export_live"]) == "polite"
				and menu._settings_export_live.accessibility_description.length()
					<= A11Y_LIVE_LIMIT,
			"i18n_pseudo_ui"
		) and i18n_ok
		menu._i18n.set_override_table({})
		menu._apply_locale("en")
		await get_tree().process_frame

	# --- cleanup and untouched default profile --------------------------------
	menu._on_settings_cancel()
	await get_tree().process_frame
	menu.queue_free()
	await get_tree().process_frame
	_remove_tree(ProjectSettings.globalize_path(profile_dir))
	_remove_tree(ProjectSettings.globalize_path(EXPORT_DIR))
	_remove_tree(ProjectSettings.globalize_path(FAILURE_DIR))
	if FileAccess.file_exists(BLOCKER):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(BLOCKER))
	readonly_ok = _check(
		not FileAccess.file_exists(settings_path)
			and FileAccess.file_exists(default_settings_path) == default_existed
			and _bytes(default_settings_path) == default_bytes
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(EXPORT_DIR)
			),
		"cleanup_default_untouched"
	) and readonly_ok

	var ok := (
		copy_ok and export_ok and full_ok and search_ok and escape_ok
		and absent_ok and empty_ok and bounds_ok and focus_ok and pad_ok
		and i18n_ok and readonly_ok and _failures.is_empty()
	)
	print(
		(
			"SETTINGS_EXPORT status=%s checks=%d copy=1 export=1 full=1 "
			+ "search=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 "
			+ "i18n=1 readonly=1"
		) % ["ok" if ok else "error", _checks]
	)
	for failure in _failures:
		print("SETTINGS_EXPORT_FAIL ", failure)
	get_tree().quit(0 if ok else 1)
