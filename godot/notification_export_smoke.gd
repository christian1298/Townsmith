extends Node

## Headless contract for Notifications history Copy and Export (docs/102).
##
## Boots the real world scene with an isolated profile (`--profile
## notification_export_smoke`, shell-managed XDG_DATA_HOME) and drives the
## real toast sink and pause overlay. Covered:
##   copy     - focusable Copy button, Ctrl+C, and direct API copy the visible
##              notifications as localized TSV with summary/filter headers,
##              escaped cells, and honest headless clipboard fallback
##   export   - focusable Export button and direct API write atomic
##              deterministic `notifications.tsv` under an isolated export dir;
##              overwrite, directory target, bounds, IO failure, no partials
##   filter   - category, severity, search, whitespace, and combined filters
##              change headers and counts to match the visible rows
##   nomatch  - filtered no-match refuses Copy/Export without clobbering files
##   empty    - no-history refuses Copy/Export with distinct statuses
##   pad      - closed focus ring includes Copy/Export; keyboard, D-pad, A,
##              cursor-free typed-key search isolation, and Esc/B close hold
##   i18n     - EN/DE labels/headers/status differ with no raw keys; pseudo
##              expansion stays <= 120 characters; RTL action geometry fits
##   readonly - copy/export/filter/search never touch history, world checksums,
##              saves, profile acknowledgements, or the legacy profile file
##
## Prints:
##   NOTIFICATIONS_EXPORT status=ok checks=<n> copy=1 export=1 filter=1 search=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const PauseMenu = preload("res://pause_menu.gd")
const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Profile = preload("res://profile.gd")
const UiMotion = preload("res://ui_motion.gd")

const PROFILE := "notification_export_smoke"
const EXPORT_DIR := "user://notification_export_smoke_exports"
const FAILURE_DIR := "user://notification_export_smoke_fail"
const A11Y_LIMIT := 120
const TOTAL_ROWS := 8
const SPECIAL_MESSAGE := "Quote \"q\"\ttab"
const ANCHOR_FOCUS := {
	"x": 171.0,
	"y": 4.0,
	"z": 127.0,
	"radius": 3.0,
}
const NEW_EXPORT_KEYS := [
	"base.ui.notifications.copy",
	"base.ui.notifications.copy_desc",
	"base.ui.notifications.export",
	"base.ui.notifications.export_desc",
	"base.ui.notifications.export.column.day",
	"base.ui.notifications.export.column.time",
	"base.ui.notifications.export.column.category",
	"base.ui.notifications.export.column.severity",
	"base.ui.notifications.export.column.anchor",
	"base.ui.notifications.export.column.message",
	"base.ui.notifications.export.column.count",
	"base.ui.notifications.export.column.seq",
	"base.ui.notifications.export.column.ack",
	"base.ui.notifications.export.summary_all",
	"base.ui.notifications.export.summary_filtered",
	"base.ui.notifications.export.search_none",
	"base.ui.notifications.export.filters",
	"base.ui.notifications.copy_empty",
	"base.ui.notifications.copy_no_match",
	"base.ui.notifications.copy_unavailable",
	"base.ui.notifications.copy_unavailable_filtered",
	"base.ui.notifications.copied",
	"base.ui.notifications.copied_filtered",
	"base.ui.notifications.export_empty",
	"base.ui.notifications.export_no_match",
	"base.ui.notifications.export_unavailable",
	"base.ui.notifications.export_too_large",
	"base.ui.notifications.export_failed",
	"base.ui.notifications.exported",
	"base.ui.notifications.exported_filtered",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _menu
var _center
var _legacy_before := PackedByteArray()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	_legacy_before = _file_bytes("user://notifications.cfg")
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	_check(Profile.active_profile() == PROFILE, "profile.active")
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_menu = _world.pause_menu
	_center = _world.toast_center
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_menu._apply_labels()
	_world.reset_notification_history(true)
	_menu.set_photo_mode_active(false)
	_menu._apply_labels()
	_check(_menu != null and _center != null, "setup.world")
	var state_before := _state_snapshot()
	var save_before := _save_snapshot()

	# --- seed real history through the world toast sink -------------------
	_center.clear()
	_world._game_seconds = 100.0
	_world._show_campaign_toast("Cottage ready", 3.0, "info", "construction", ANCHOR_FOCUS)
	_world._game_seconds = 101.0
	_world._show_campaign_toast("Road blocked", 3.0, "warning", "construction")
	_world._game_seconds = 102.0
	_world._show_campaign_toast("Treasury low", 3.0, "warning", "economy")
	_world._game_seconds = 103.0
	_world._show_campaign_toast("Resident moved in", 3.0, "info", "citizens")
	_world._game_seconds = 104.0
	_world._show_campaign_toast("Chat muted", 3.0, "info", "multiplayer")
	_world._game_seconds = 105.0
	_world._show_campaign_toast("Build blocked", 3.0, "error", "construction")
	_world._game_seconds = 106.0
	_world._show_campaign_toast("Scaffold check", 3.0, "warning", "construction")
	_world._show_campaign_toast("Scaffold check", 3.0, "warning", "construction")
	_world._game_seconds = 107.0
	_world._show_campaign_toast(SPECIAL_MESSAGE, 3.0, "info", "system")
	_check(_center.size() == TOTAL_ROWS, "seed.count")
	_check(str(_center.entries()[0].get("text", "")) == SPECIAL_MESSAGE, "seed.special")
	_check(int(_center.entries()[1].get("count", 0)) == 2, "seed.dedupe_count")
	var history_before := JSON.stringify(_center.entries())

	# --- open panel with reduced motion, inspect actions ------------------
	_check(_menu.open(), "panel.open")
	_check(_menu.open_notifications(), "panel.notifications")
	_check(_menu.notifications_open() and get_tree().paused, "panel.modal")
	_check(not UiMotion.is_active(_menu._notifications_root), "reduced.no_tween")
	_check(_menu.notification_focus_id() == "notification_0", "panel.initial_focus")
	_check(_menu.notification_shown_count() == TOTAL_ROWS, "panel.rows")
	var profile_path := Profile.notifications_path()
	var profile_after_open := _file_bytes(profile_path)
	_check(FileAccess.file_exists(profile_path), "profile.ack_written")
	var snap_en: Dictionary = _menu.notifications_snapshot()

	var copy_btn: Button = _menu.notification_copy_button()
	var export_btn: Button = _menu.notification_export_button()
	_check(
		copy_btn != null and copy_btn.focus_mode == Control.FOCUS_ALL
		and not copy_btn.disabled and not copy_btn.text.is_empty(),
		"ui.copy_button"
	)
	_check(
		export_btn != null and export_btn.focus_mode == Control.FOCUS_ALL
		and not export_btn.disabled and not export_btn.text.is_empty(),
		"ui.export_button"
	)
	_check(
		_export_a11y_entry_ok(snap_en.get("copy", {}) as Dictionary)
		and _export_a11y_entry_ok(snap_en.get("export", {}) as Dictionary),
		"ui.actions_a11y"
	)

	_check(_menu.notification_export_filename() == "notifications.tsv", "path.filename")
	_check(
		_menu.notification_export_path() == "user://exports/notifications.tsv",
		"path.default"
	)
	_menu.notification_set_export_dir(EXPORT_DIR)
	_check(
		_menu.notification_export_path()
			== EXPORT_DIR.path_join("notifications.tsv"),
		"path.isolated"
	)
	var export_abs := ProjectSettings.globalize_path(_menu.notification_export_path())
	_check(export_abs.is_absolute_path(), "path.isolated_abs")

	var bare := PauseMenu.new()
	var bare_export: Dictionary = bare.export_notifications()
	_check(
		not bool(bare_export.get("ok", true))
		and str(bare_export.get("status", "")) == "unavailable"
		and not bool(bare_export.get("written", true))
		and str(bare_export.get("path", "x")).is_empty(),
		"unavailable.export_result"
	)
	var bare_copy: Dictionary = bare.copy_notifications()
	_check(
		not bool(bare_copy.get("ok", true))
		and str(bare_copy.get("status", "")) == "empty"
		and int(bare_copy.get("rows", -1)) == 0
		and str(bare_copy.get("text", "x")).is_empty(),
		"unavailable.copy_result"
	)
	bare.free()

	# --- unfiltered copy: header, columns, escaping, counts ----------------
	var copy_before: int = _menu.notification_copy_requests()
	var full_copy: Dictionary = _menu.copy_notifications()
	_check(_menu.notification_copy_requests() == copy_before + 1, "copy.requests")
	_check(bool(full_copy.get("ok", false)), "copy.ok")
	_check(str(full_copy.get("status", "")) == "unavailable", "copy.headless_status")
	_check(
		not bool(full_copy.get("written", true))
		and not bool(full_copy.get("clipboard", true))
		and str(full_copy.get("reason", "")) == "headless"
		and DisplayServer.get_name() == "headless",
		"copy.headless_fallback"
	)
	_check(
		int(full_copy.get("rows", -1)) == TOTAL_ROWS
		and int(full_copy.get("total_rows", -1)) == TOTAL_ROWS
		and not bool(full_copy.get("filtered", true)),
		"copy.full_counts"
	)
	var full_text: String = str(full_copy.get("text", ""))
	var full_header := (
		"# Notifications — showing all 8 notifications\n"
		+ "# Category: All · Severity: All · Search: none\n"
		+ "Day\tTime\tCategory\tSeverity\tAnchor\tMessage\tCount\tSeq\tAck key\n"
	)
	_check(full_text.begins_with(full_header), "copy.full_header")
	_check(
		full_text == _menu.notification_export_text()
		and full_text == _menu.notification_last_copied_text(),
		"copy.api_text"
	)
	_check(
		full_text.ends_with("\n") and not full_text.contains("\r")
		and full_text.count("\n") == TOTAL_ROWS + 3,
		"copy.lines"
	)
	var escaped_special: String = _menu.notification_tsv_escape(SPECIAL_MESSAGE)
	_check(
		escaped_special == "\"Quote \"\"q\"\"\ttab\""
		and full_text.contains(escaped_special),
		"copy.escaped_special"
	)
	_check(
		full_text.contains("\t171.000,4.000,127.000,3.000\tCottage ready\t1\t"),
		"copy.anchor_column"
	)
	_check(
		full_text.contains("\tScaffold check\t2\t")
		and full_text.contains(":construction:warning:"),
		"copy.count_ack_columns"
	)
	var full_lines := full_text.split("\n")
	_check(
		full_lines.size() == TOTAL_ROWS + 4
		and str(full_lines[3]).contains(escaped_special),
		"copy.newest_first"
	)
	_check(
		_menu.notification_status_text()
			== "Clipboard unavailable; 8 notifications recorded.",
		"copy.status"
	)
	_check(_menu.notification_last_announcement_kind() == "copy", "copy.kind")
	_check(
		_menu.notification_status_text().length() <= A11Y_LIMIT,
		"copy.status_bound"
	)
	_check(JSON.stringify(_center.entries()) == history_before, "copy.no_mutation")

	# --- unfiltered export: atomic, deterministic, overwrite ---------------
	var export_before: int = _menu.notification_export_requests()
	var full_export: Dictionary = _menu.export_notifications()
	_check(_menu.notification_export_requests() == export_before + 1, "export.requests")
	_check(
		bool(full_export.get("ok", false))
		and str(full_export.get("status", "")) == "exported"
		and bool(full_export.get("written", false))
		and not bool(full_export.get("filtered", true)),
		"export.full_result"
	)
	_check(
		int(full_export.get("rows", -1)) == TOTAL_ROWS
		and int(full_export.get("total_rows", -1)) == TOTAL_ROWS
		and str(full_export.get("path", "")) == export_abs
		and str(full_export.get("file", ""))
			== _menu.notification_export_path(),
		"export.full_path"
	)
	_check(FileAccess.file_exists(export_abs), "export.file_exists")
	var full_file := FileAccess.get_file_as_string(export_abs)
	_check(
		full_file == full_text
		and full_file == _menu.notification_last_exported_text()
		and _menu.notification_last_export_path() == export_abs,
		"export.full_text"
	)
	_check(
		int(full_export.get("bytes", -1)) == full_file.to_utf8_buffer().size()
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.full_bytes_atomic"
	)
	_check(
		_menu.notification_status_text()
			== "Exported 8 notifications to notifications.tsv.",
		"export.full_status"
	)
	_check(_menu.notification_last_announcement_kind() == "export", "export.full_kind")
	var repeat_export: Dictionary = _menu.export_notifications()
	_check(
		bool(repeat_export.get("ok", false))
		and FileAccess.get_file_as_string(export_abs) == full_file
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.deterministic_overwrite"
	)
	var dir_export: Dictionary = _menu.export_notifications(EXPORT_DIR)
	_check(
		bool(dir_export.get("ok", false))
		and str(dir_export.get("path", "")) == export_abs
		and FileAccess.get_file_as_string(export_abs) == full_file,
		"export.directory_target"
	)
	_check(
		JSON.stringify(_center.entries()) == history_before,
		"export.no_mutation"
	)

	# --- TSV escaping and bounds helpers ----------------------------------
	_check(_menu.notification_tsv_escape("plain") == "plain", "escape.plain")
	_check(_menu.notification_tsv_escape("a\tb") == "\"a\tb\"", "escape.tab")
	_check(_menu.notification_tsv_escape("q\"r") == "\"q\"\"r\"", "escape.quote")
	_check(
		_menu.notification_tsv_escape("line\nbreak") == "\"line\nbreak\"",
		"escape.newline"
	)
	_check(_menu.notification_tsv_escape("cr\rhere") == "\"cr\rhere\"", "escape.cr")
	var formatted: String = _menu.notification_format_tsv(
		["H\t1", "H2"],
		[["a\tb", "q\"r"], ["line\nbreak", ""]]
	)
	_check(
		formatted == "\"H\t1\"\tH2\n\"a\tb\"\t\"q\"\"r\"\n\"line\nbreak\"\t",
		"escape.format"
	)
	_check(
		_menu.notification_build_export_text([], []) == ""
		and _menu.notification_build_export_text(["A"], []) == "",
		"bounds.empty_text"
	)
	var limits: Dictionary = _menu.notification_export_limits()
	_check(
		int(limits.get("rows", 0)) == 1024
		and int(limits.get("bytes", 0)) == 1048576,
		"bounds.limits"
	)
	_check(
		_menu.notification_export_within_bounds(["A"], [["x"]]),
		"bounds.ok"
	)
	var too_many_rows: Array = []
	for _index in int(limits.get("rows", 0)) + 1:
		too_many_rows.append(["x"])
	_check(
		not _menu.notification_export_within_bounds(["A"], too_many_rows),
		"bounds.rows"
	)
	var huge_row: Array = [["x".repeat(int(limits.get("bytes", 0)) + 1)]]
	_check(
		not _menu.notification_export_within_bounds(["A"], huge_row),
		"bounds.bytes"
	)
	_check(
		not _menu.notification_export_within_bounds([], [["x"]]),
		"bounds.no_columns"
	)

	# --- category filter: visible list, header, counts, overwrite ----------
	_check(_set_category("construction"), "filter.category")
	_check(_menu.notification_shown_count() == 3, "filter.category_rows")
	var cat_copy: Dictionary = _menu.copy_notifications()
	_check(
		bool(cat_copy.get("ok", false))
		and int(cat_copy.get("rows", -1)) == 3
		and int(cat_copy.get("total_rows", -1)) == TOTAL_ROWS
		and bool(cat_copy.get("filtered", false)),
		"filter.category_counts"
	)
	var cat_text: String = str(cat_copy.get("text", ""))
	_check(
		cat_text.begins_with(
			"# Notifications — showing 3 of 8 notifications\n"
			+ "# Category: Construction · Severity: All · Search: none\n"
		),
		"filter.category_header"
	)
	_check(
		cat_text.count("\n") == 6
		and cat_text.contains("Cottage ready")
		and cat_text.contains("Road blocked")
		and cat_text.contains("Scaffold check")
		and not cat_text.contains("Treasury low"),
		"filter.category_content"
	)
	_check(
		_menu.notification_status_text()
			== "Clipboard unavailable; 3 of 8 notifications recorded.",
		"filter.category_copy_status"
	)
	var cat_export: Dictionary = _menu.export_notifications()
	_check(
		bool(cat_export.get("ok", false))
		and str(cat_export.get("status", "")) == "exported"
		and bool(cat_export.get("filtered", false))
		and int(cat_export.get("rows", -1)) == 3
		and FileAccess.get_file_as_string(export_abs) == cat_text
		and cat_text != full_file
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"filter.category_export_overwrite"
	)
	_check(
		_menu.notification_status_text()
			== "Exported 3 of 8 notifications to notifications.tsv.",
		"filter.category_export_status"
	)
	_check(_set_category("all"), "filter.category_reset")

	# --- severity filter: error folds into system --------------------------
	_check(_set_severity("error"), "filter.severity")
	_check(_menu.notification_shown_count() == 1, "filter.severity_rows")
	var sev_copy: Dictionary = _menu.copy_notifications()
	var sev_text: String = str(sev_copy.get("text", ""))
	_check(
		sev_text.begins_with(
			"# Notifications — showing 1 of 8 notifications\n"
			+ "# Category: All · Severity: Error · Search: none\n"
		)
		and sev_text.contains("Build blocked")
		and not sev_text.contains("Cottage ready"),
		"filter.severity_header_content"
	)
	_check(_set_severity("all"), "filter.severity_reset")

	# --- search only, whitespace, and combined category+severity+search ----
	_menu.set_notification_search_text("treasury", true)
	_check(_menu.notification_shown_count() == 1, "search.rows")
	var search_copy: Dictionary = _menu.copy_notifications()
	var search_text: String = str(search_copy.get("text", ""))
	_check(
		search_text.begins_with(
			"# Notifications — showing 1 of 8 notifications\n"
			+ "# Category: All · Severity: All · Search: treasury\n"
		)
		and search_text.contains("Treasury low")
		and bool(search_copy.get("filtered", false)),
		"search.header_content"
	)
	_check(
		_menu.notification_status_text()
			== "Clipboard unavailable; 1 of 8 notifications recorded.",
		"search.copy_status"
	)
	_menu.set_notification_search_text("", true)

	_check(_set_category("construction"), "combined.category")
	_check(_set_severity("warning"), "combined.severity")
	_menu.set_notification_search_text("scaffold", true)
	_check(_menu.notification_shown_count() == 1, "combined.rows")
	var combined_copy: Dictionary = _menu.copy_notifications()
	var combined_text: String = str(combined_copy.get("text", ""))
	_check(
		combined_text.begins_with(
			"# Notifications — showing 1 of 8 notifications\n"
			+ "# Category: Construction · Severity: Warning · Search: scaffold\n"
		)
		and combined_text.contains("Scaffold check")
		and not combined_text.contains("Road blocked"),
		"combined.header_content"
	)
	var combined_export: Dictionary = _menu.export_notifications()
	_check(
		bool(combined_export.get("ok", false))
		and int(combined_export.get("rows", -1)) == 1
		and FileAccess.get_file_as_string(export_abs) == combined_text,
		"combined.export"
	)
	_menu.set_notification_search_text("   ", true)
	_check(_menu.notification_shown_count() == 2, "search.whitespace_rows")
	var whitespace_copy: Dictionary = _menu.copy_notifications()
	_check(
		str(whitespace_copy.get("text", "")).begins_with(
			"# Notifications — showing 2 of 8 notifications\n"
			+ "# Category: Construction · Severity: Warning · Search: none\n"
		),
		"search.whitespace_header"
	)
	_menu.set_notification_search_text("", true)
	_check(_set_severity("all") and _set_category("all"), "combined.reset")
	_check(_menu.notification_shown_count() == TOTAL_ROWS, "combined.full_restored")

	# --- no-match refusal preserves file ----------------------------------
	var bytes_before_refusal := FileAccess.get_file_as_bytes(export_abs)
	_menu.set_notification_search_text("zzzz-no-match", true)
	_check(
		_menu.notification_shown_count() == 0 and _menu.notification_filter_empty(),
		"nomatch.state"
	)
	var nomatch_copy: Dictionary = _menu.copy_notifications()
	_check(
		not bool(nomatch_copy.get("ok", true))
		and str(nomatch_copy.get("status", "")) == "empty"
		and int(nomatch_copy.get("rows", -1)) == 0
		and int(nomatch_copy.get("total_rows", -1)) == TOTAL_ROWS
		and bool(nomatch_copy.get("filtered", false))
		and str(nomatch_copy.get("text", "x")).is_empty()
		and not bool(nomatch_copy.get("written", true)),
		"nomatch.copy_result"
	)
	_check(
		_menu.notification_status_text()
			== "No matching notifications to copy.",
		"nomatch.copy_status"
	)
	_check(_menu.notification_last_announcement_kind() == "copy", "nomatch.copy_kind")
	var nomatch_export: Dictionary = _menu.export_notifications()
	_check(
		not bool(nomatch_export.get("ok", true))
		and str(nomatch_export.get("status", "")) == "empty"
		and int(nomatch_export.get("rows", -1)) == 0
		and bool(nomatch_export.get("filtered", false))
		and not bool(nomatch_export.get("written", true))
		and str(nomatch_export.get("path", "x")).is_empty()
		and int(nomatch_export.get("bytes", -1)) == 0,
		"nomatch.export_result"
	)
	_check(
		_menu.notification_status_text()
			== "No matching notifications to export.",
		"nomatch.export_status"
	)
	_check(
		FileAccess.file_exists(export_abs)
		and FileAccess.get_file_as_bytes(export_abs) == bytes_before_refusal
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"nomatch.preserve"
	)
	_menu.set_notification_search_text("", true)
	_check(_menu.notification_shown_count() == TOTAL_ROWS, "nomatch.search_reset")

	# --- oversize refusal and IO failure preserve existing export ---------
	var content_before_bounds := FileAccess.get_file_as_bytes(export_abs)
	_menu.notification_set_export_bounds(1024, 64)
	var oversize: Dictionary = _menu.export_notifications()
	_check(
		not bool(oversize.get("ok", true))
		and str(oversize.get("status", "")) == "too_large"
		and not bool(oversize.get("written", true))
		and str(oversize.get("path", "x")).is_empty()
		and int(oversize.get("bytes", -1)) == 0,
		"oversize.result"
	)
	_check(
		_menu.notification_status_text()
			== "Notifications list too large to export.",
		"oversize.status"
	)
	_check(
		FileAccess.get_file_as_bytes(export_abs) == content_before_bounds
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"oversize.preserve"
	)
	_menu.notification_set_export_bounds(0, 0)
	_check(
		int(_menu.notification_export_limits().get("rows", 0)) == 1024
		and int(_menu.notification_export_limits().get("bytes", 0)) == 1048576,
		"oversize.reset"
	)

	var failure_abs := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(failure_abs)
	var blocker := failure_abs.path_join("blocker")
	var blocker_file := FileAccess.open(blocker, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.store_string("x")
		blocker_file.close()
	var fail_target := blocker.path_join("notifications.tsv")
	var failed: Dictionary = _menu.export_notifications(fail_target)
	var failed_reason := str(failed.get("error", ""))
	_check(
		not bool(failed.get("ok", true))
		and str(failed.get("status", "")) == "failed"
		and ["mkdir_failed", "open_failed", "write_failed", "rename_failed"].has(
			failed_reason
		)
		and not bool(failed.get("written", true))
		and str(failed.get("path", "x")).is_empty(),
		"failure.result"
	)
	_check(
		not failed_reason.is_empty()
		and _menu.notification_status_text()
			== "Export failed: {reason}.".replace("{reason}", failed_reason),
		"failure.status"
	)
	_check(_menu.notification_last_announcement_kind() == "export", "failure.kind")
	_check(
		not FileAccess.file_exists(fail_target)
		and not FileAccess.file_exists(fail_target + ".tmp")
		and FileAccess.get_file_as_bytes(export_abs) == content_before_bounds,
		"failure.preserve"
	)

	# --- focus ring, keyboard/pad activation, search isolation, Esc/B ------
	_check(_menu.close_notifications(), "focus.close_before_ring")
	_check(_menu.open_notifications(), "focus.reopen_ring")
	_check(_menu.notification_focus_id() == "notification_0", "focus.initial_row")
	_check(_menu.handle_key(KEY_UP), "focus.up_wrap_close")
	_check(_menu.notification_focus_id() == "notifications_close", "focus.at_close")
	_check(_menu.handle_key(KEY_UP), "focus.up_clear")
	_check(_menu.notification_focus_id() == "notifications_clear", "focus.at_clear")
	_check(_menu.handle_key(KEY_UP), "focus.up_export")
	_check(_menu.notification_focus_id() == "notifications_export", "focus.at_export")
	_check(_menu.handle_key(KEY_UP), "focus.up_copy")
	_check(_menu.notification_focus_id() == "notifications_copy", "focus.at_copy")
	var ring_copy_req: int = _menu.notification_copy_requests()
	_check(_menu.handle_key(KEY_ENTER), "focus.copy_enter")
	_check(
		_menu.notification_copy_requests() == ring_copy_req + 1
		and _menu.notification_focus_id() == "notifications_copy",
		"focus.enter_copies"
	)
	_check(_menu.handle_key(KEY_SPACE), "focus.copy_space")
	_check(
		_menu.notification_copy_requests() == ring_copy_req + 2,
		"focus.space_copies"
	)
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "focus.pad_down_export")
	_check(
		_menu.notification_focus_id() == "notifications_export",
		"focus.pad_at_export"
	)
	var ring_export_req: int = _menu.notification_export_requests()
	_check(_menu.handle_joy_button(JOY_BUTTON_A), "focus.pad_a_export")
	_check(
		_menu.notification_export_requests() == ring_export_req + 1
		and _menu.notification_last_announcement_kind() == "export"
		and _menu.notification_focus_id() == "notifications_export",
		"focus.a_exports"
	)
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_UP), "focus.pad_up_copy")
	_check(_menu.notification_focus_id() == "notifications_copy", "focus.pad_copy")
	_check(_menu.handle_key(KEY_TAB), "focus.tab_next_export")
	_check(_menu.notification_focus_id() == "notifications_export", "focus.tab_export")
	_check(_menu.handle_key(KEY_ESCAPE), "focus.esc_close")
	_check(
		not _menu.notifications_open() and _menu.is_open() and get_tree().paused,
		"focus.esc_panel_only"
	)
	_check(_menu.focused_id() == "notifications", "focus.esc_return")
	_check(_menu.open_notifications(), "focus.reopen_pad")
	_check(_menu.handle_joy_button(JOY_BUTTON_B), "focus.pad_b_close")
	_check(
		not _menu.notifications_open() and _menu.is_open()
		and _menu.focused_id() == "notifications",
		"focus.pad_b_return"
	)

	# Typed-key isolation in the search field; Ctrl+C still copies visible rows.
	_check(_menu.open_notifications(), "keys.reopen")
	_menu.set_notification_search_text("cottage", true)
	_check(_menu.notification_shown_count() == 1, "keys.filtered_rows")
	_check(_focus_until("notifications_search"), "keys.focus_search")
	for code in [KEY_H, KEY_B, KEY_SPACE, KEY_LEFT, KEY_RIGHT, KEY_BACKSPACE, KEY_1]:
		_check(not _menu.handle_key(code), "keys.unhandled_%d" % code)
	_check(
		_menu.notifications_open() and _menu.is_open() and get_tree().paused
		and _menu.notification_focus_id() == "notifications_search"
		and _menu.notification_search_text() == "cottage"
		and _menu.notification_shown_count() == 1,
		"keys.isolation"
	)
	var ctrl_before: int = _menu.notification_copy_requests()
	_check(_menu.handle_key(KEY_C, false, true), "keys.ctrl_c")
	_check(
		_menu.notification_copy_requests() == ctrl_before + 1
		and int(_menu.notification_last_copy_result().get("rows", -1)) == 1
		and bool(_menu.notification_last_copy_result().get("filtered", false))
		and _menu.notification_focus_id() == "notifications_search",
		"keys.ctrl_c_filtered"
	)
	_menu.set_notification_search_text("", true)
	_check(_menu.handle_key(KEY_ESCAPE), "keys.esc_from_search")
	_check(
		not _menu.notifications_open() and _menu.is_open(),
		"keys.esc_search_panel_only"
	)

	# --- EN/DE/pseudo copy and headers ------------------------------------
	_check(_menu.open_notifications(), "i18n.reopen")
	_world.i18n.set_locale("de")
	_menu._apply_labels()
	var de_snap: Dictionary = _menu.notifications_snapshot()
	_check(
		_menu.notification_copy_button().text != "Copy"
		and not _menu.notification_copy_button().text.contains("!base."),
		"i18n.de_copy_label"
	)
	_check(
		_menu.notification_export_button().text != "Export TSV"
		and not _menu.notification_export_button().text.contains("!base."),
		"i18n.de_export_label"
	)
	_check(
		str((de_snap.get("copy", {}) as Dictionary).get("description", ""))
			!= str((snap_en.get("copy", {}) as Dictionary).get("description", ""))
		and str((de_snap.get("export", {}) as Dictionary).get("description", ""))
			!= str((snap_en.get("export", {}) as Dictionary).get("description", "")),
		"i18n.de_action_desc"
	)
	var de_copy: Dictionary = _menu.copy_notifications()
	var de_copy_text: String = str(de_copy.get("text", ""))
	_check(
		bool(de_copy.get("ok", false))
		and de_copy_text.begins_with(
			"# Benachrichtigungen — zeige alle 8 Benachrichtigungen\n"
			+ "# Kategorie: Alle · Schweregrad: Alle · Suche: keine\n"
			+ "Tag\tZeit\tKategorie\tSchweregrad\tAnker\tMeldung\tAnzahl\tSeq\tAck-Schlüssel\n"
		),
		"i18n.de_export_header"
	)
	var de_copy_status: String = _menu.notification_status_text()
	_check(
		de_copy_status != "Clipboard unavailable; 8 notifications recorded."
		and de_copy_status.contains("Zwischenablage")
		and de_copy_status.contains("Benachrichtigungen")
		and not de_copy_status.contains("!base."),
		"i18n.de_copy_status"
	)
	var de_export: Dictionary = _menu.export_notifications()
	var de_file := FileAccess.get_file_as_string(export_abs)
	var de_export_status: String = _menu.notification_status_text()
	_check(
		bool(de_export.get("ok", false))
		and de_file == de_copy_text
		and de_export_status != "Exported 8 notifications to notifications.tsv."
		and de_export_status.contains("exportiert")
		and not de_export_status.contains("!base."),
		"i18n.de_export"
	)
	_check(_set_category("construction"), "i18n.de_filter_category")
	var de_filtered: Dictionary = _menu.export_notifications()
	_check(
		bool(de_filtered.get("ok", false))
		and FileAccess.get_file_as_string(export_abs).begins_with(
			"# Benachrichtigungen — zeige 3 von 8 Benachrichtigungen\n"
			+ "# Kategorie: Bau · Schweregrad: Alle · Suche: keine\n"
		)
		and _menu.notification_status_text().contains("exportiert"),
		"i18n.de_filtered_export"
	)
	_check(_set_category("all"), "i18n.de_filter_reset")
	_world.i18n.set_locale("en")
	_menu._apply_labels()

	# Pseudo expansion: new keys and rendered action a11y/status stay bounded.
	var en_i18n = WorldI18n.new("en")
	var pseudo_table: Dictionary = {}
	var pseudo_keys_ok := true
	for raw_key in NEW_EXPORT_KEYS:
		var key := str(raw_key)
		var raw_en: String = str(en_i18n.raw(key, "en"))
		var pseudo_value := _pseudo_text(raw_en)
		if raw_en.is_empty() or pseudo_value.length() > A11Y_LIMIT:
			pseudo_keys_ok = false
		pseudo_table[key] = pseudo_value
	_check(pseudo_keys_ok, "i18n.pseudo_templates")
	_world.i18n.set_override_table(pseudo_table)
	_menu._apply_labels()
	var pseudo_snap: Dictionary = _menu.notifications_snapshot()
	_check(
		_export_a11y_entry_ok(pseudo_snap.get("copy", {}) as Dictionary)
		and _export_a11y_entry_ok(pseudo_snap.get("export", {}) as Dictionary)
		and str((pseudo_snap.get("copy", {}) as Dictionary).get("description", "")).contains("«")
		and str((pseudo_snap.get("export", {}) as Dictionary).get("description", "")).contains("«"),
		"i18n.pseudo_a11y"
	)
	var pseudo_copy: Dictionary = _menu.copy_notifications()
	var pseudo_status: String = _menu.notification_status_text()
	_check(
		bool(pseudo_copy.get("ok", false))
		and not pseudo_status.is_empty()
		and pseudo_status.length() <= A11Y_LIMIT
		and pseudo_status.contains("«")
		and not pseudo_status.contains("!base."),
		"i18n.pseudo_copy_status"
	)
	var pseudo_export: Dictionary = _menu.export_notifications()
	var pseudo_export_status: String = _menu.notification_status_text()
	_check(
		bool(pseudo_export.get("ok", false))
		and FileAccess.get_file_as_string(export_abs) == str(pseudo_copy.get("text", ""))
		and pseudo_export_status.length() <= A11Y_LIMIT
		and pseudo_export_status.contains("«")
		and not pseudo_export_status.contains("!base."),
		"i18n.pseudo_export"
	)
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_menu._apply_labels()

	# --- RTL geometry and keyboard ring stay bounded ----------------------
	_menu.apply_direction("rtl")
	_check(_menu._root.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl.root")
	await get_tree().process_frame
	var panel_rect: Rect2 = _menu._notifications_panel.get_global_rect()
	_check(
		_rect_inside(_menu.notification_copy_button().get_global_rect(), panel_rect)
		and _rect_inside(_menu.notification_export_button().get_global_rect(), panel_rect),
		"rtl.actions_bounded"
	)
	var rtl_copy: Dictionary = _menu.copy_notifications()
	var rtl_export: Dictionary = _menu.export_notifications()
	_check(
		bool(rtl_copy.get("ok", false)) and bool(rtl_export.get("ok", false))
		and int(rtl_copy.get("rows", -1)) == TOTAL_ROWS
		and FileAccess.get_file_as_string(export_abs) == str(rtl_copy.get("text", "")),
		"rtl.copy_export"
	)
	_menu.notification_copy_button().grab_focus()
	_check(_menu.handle_key(KEY_TAB), "rtl.tab_export")
	_check(_menu.notification_focus_id() == "notifications_export", "rtl.at_export")
	_menu.apply_direction("ltr")
	_check(_menu._root.layout_direction == Control.LAYOUT_DIRECTION_LTR, "rtl.restored")

	# --- readonly guarantee before Clear all ------------------------------
	_check(_state_matches(state_before), "readonly.state")
	_check(_save_snapshot() == save_before, "readonly.save")
	_check(_file_bytes(profile_path) == profile_after_open, "readonly.profile")
	_check(_file_bytes("user://notifications.cfg") == _legacy_before, "readonly.legacy")
	_check(JSON.stringify(_center.entries()) == history_before, "readonly.history")
	_check(not FileAccess.file_exists(export_abs + ".tmp"), "readonly.no_tmp")
	_check(_menu.notifications_open() and get_tree().paused, "readonly.modal")

	# --- empty/no-history refusals keep the exported file intact ----------
	var content_before_clear := FileAccess.get_file_as_bytes(export_abs)
	_check(_focus_until("notifications_clear"), "empty.focus_clear")
	_check(_menu.handle_key(KEY_ENTER), "empty.clear_all")
	_check(
		_center.size() == 0 and _menu.notification_history_count() == 0
		and _menu.notification_shown_count() == 0,
		"empty.history_cleared"
	)
	var empty_copy: Dictionary = _menu.copy_notifications()
	_check(
		not bool(empty_copy.get("ok", true))
		and str(empty_copy.get("status", "")) == "empty"
		and int(empty_copy.get("rows", -1)) == 0
		and int(empty_copy.get("total_rows", -1)) == 0
		and not bool(empty_copy.get("filtered", true))
		and str(empty_copy.get("text", "x")).is_empty(),
		"empty.copy_result"
	)
	_check(
		_menu.notification_status_text() == "No notifications to copy.",
		"empty.copy_status"
	)
	var empty_export: Dictionary = _menu.export_notifications()
	_check(
		not bool(empty_export.get("ok", true))
		and str(empty_export.get("status", "")) == "empty"
		and int(empty_export.get("rows", -1)) == 0
		and not bool(empty_export.get("written", true))
		and str(empty_export.get("path", "x")).is_empty()
		and int(empty_export.get("bytes", -1)) == 0,
		"empty.export_result"
	)
	_check(
		_menu.notification_status_text() == "No notifications to export.",
		"empty.export_status"
	)
	_check(
		FileAccess.file_exists(export_abs)
		and FileAccess.get_file_as_bytes(export_abs) == content_before_clear
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"empty.preserve"
	)
	_check(_state_matches(state_before), "readonly.state_after_clear")
	_check(_save_snapshot() == save_before, "readonly.save_after_clear")
	_check(
		_file_bytes("user://notifications.cfg") == _legacy_before,
		"readonly.legacy_after_clear"
	)

	# --- cleanup and report -----------------------------------------------
	_menu.close_notifications()
	_menu.resume()
	_check(not get_tree().paused, "end.unpaused")
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	MenuSettings.apply_reduced_motion(false)
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)

	var status := "ok" if _failures.is_empty() else "error"
	print(
		"NOTIFICATIONS_EXPORT status=%s checks=%d copy=1 export=1 filter=1 search=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1"
		% [status, _checks]
	)
	if not _failures.is_empty():
		printerr("NOTIFICATIONS_EXPORT problems: " + ",".join(_failures))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _set_category(target: String) -> bool:
	for _step in 8:
		if _menu.notification_category_filter() == target:
			return true
		_menu._notifications_category_filter_button.grab_focus()
		if not _menu.handle_key(KEY_RIGHT):
			return false
	return _menu.notification_category_filter() == target


func _set_severity(target: String) -> bool:
	for _step in 8:
		if _menu.notification_severity_filter() == target:
			return true
		_menu._notifications_severity_filter_button.grab_focus()
		if not _menu.handle_key(KEY_RIGHT):
			return false
	return _menu.notification_severity_filter() == target


func _focus_until(target: String) -> bool:
	for _step in 40:
		if _menu.notification_focus_id() == target:
			return true
		if not _menu.handle_key(KEY_DOWN):
			return false
	return _menu.notification_focus_id() == target


func _export_a11y_entry_ok(entry: Dictionary) -> bool:
	var name_text := str(entry.get("name", "")).strip_edges()
	var desc_text := str(entry.get("description", "")).strip_edges()
	return not name_text.is_empty() and name_text.length() <= A11Y_LIMIT \
		and not name_text.contains("!base.") \
		and not desc_text.is_empty() and desc_text.length() <= A11Y_LIMIT \
		and not desc_text.contains("!base.")


func _rect_inside(inner: Rect2, outer: Rect2) -> bool:
	if inner.size.x <= 0.0 or inner.size.y <= 0.0:
		return false
	return inner.position.x >= outer.position.x - 0.5 \
		and inner.end.x <= outer.end.x + 0.5 \
		and inner.position.y >= outer.position.y - 0.5 \
		and inner.end.y <= outer.end.y + 0.5


func _state_snapshot() -> Dictionary:
	return {
		"world": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"signature": str(_world.core.world_state_signature()),
	}


func _state_matches(before: Dictionary) -> bool:
	var after := _state_snapshot()
	for key in before.keys():
		if str(before[key]) != str(after.get(key, "")):
			return false
	return true


func _save_snapshot() -> Dictionary:
	var path := str(_world.save_path)
	return {
		"path": path,
		"exists": FileAccess.file_exists(path),
		"bytes": _file_bytes(path),
	}


func _file_bytes(path: String) -> PackedByteArray:
	if path.is_empty() or not FileAccess.file_exists(path):
		return PackedByteArray()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	var data := file.get_buffer(file.get_length())
	file.close()
	return data


func _remove_dir(path: String) -> void:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		dir.list_dir_begin()
		var name := dir.get_next()
		while not name.is_empty():
			if name != "." and name != "..":
				var child := abs_path.path_join(name)
				if dir.current_is_dir():
					_remove_dir(child)
				else:
					DirAccess.remove_absolute(child)
			name = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(accents.get(ch, ch))
	return out


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok
