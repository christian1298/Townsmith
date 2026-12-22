extends SceneTree

## Headless contract for the in-game bug-report bundle (docs/107 §8).
##
## Drives the real `bug_bundle.gd` writer and the real pause-menu modal with
## isolated fixtures under `user://bug_bundle_smoke`:
##
##   BUG_BUNDLE status=ok checks=<n> write=1 manifest=1 redact=1 consent=1 \
##     bounds=1 pad=1 stable=1
##
## Usage (wrapped by scripts/smoke_bug_bundle.sh):
##   godot --headless --path godot -s res://bug_bundle_smoke.gd -- --bug-bundle-smoke

const BugBundle = preload("res://bug_bundle.gd")
const PauseMenuScene = preload("res://pause_menu.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const STAMP_A := "2026-12-12T10:00:00Z"
const STAMP_B := "2026-12-12T10:00:01Z"
const OVERSIZE_BYTES := 65 * 1024 * 1024

var _checks := 0
var _failures: PackedStringArray = []
var _completed := false
var _root_dir := ""
var _fixtures := ""
var _save_path := ""
var _oversize_path := ""
var _log_path := ""
var _settings_always := ""
var _settings_ask := ""
var _settings_off := ""


func _initialize() -> void:
	await _run()
	if not _completed and _failures.is_empty():
		_failures.append("run_incomplete")
	if _failures.is_empty():
		print(
			(
				"BUG_BUNDLE status=ok checks=%d write=1 manifest=1 redact=1 "
				+ "consent=1 bounds=1 pad=1 stable=1"
			) % _checks
		)
		quit(0)
	else:
		printerr("BUG_BUNDLE_FAIL " + ", ".join(_failures))
		print("BUG_BUNDLE status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	_setup_fixtures()
	if not _failures.is_empty():
		return
	var ok := true
	ok = _writer_contract() and ok
	ok = _consent_contract() and ok
	ok = _redaction_contract() and ok
	ok = _stability_contract() and ok
	ok = _failure_contract() and ok
	ok = (await _pad_contract()) and ok
	_completed = ok
	if ok:
		# Keep artifacts on failure for triage; a passing run leaves no 65 MiB
		# fixture or bundle behind in the developer's user directory.
		_remove_tree(_root_dir)


func _setup_fixtures() -> void:
	_root_dir = OS.get_user_data_dir().path_join("bug_bundle_smoke")
	_remove_tree(_root_dir)
	DirAccess.make_dir_recursive_absolute(_root_dir)
	_fixtures = _root_dir.path_join("fixtures")
	DirAccess.make_dir_recursive_absolute(_fixtures)
	# Deterministic build identity, regardless of the checkout state.
	OS.set_environment("TOWNSMITH_VERSION", "9.9.9")
	OS.set_environment("TOWNSMITH_COMMIT", "deadbee")

	_save_path = _fixtures.path_join("city.json")
	_write_text(_save_path, JSON.stringify({
		"format_version": 1,
		"city": "Riverton",
		"placements": [1, 2, 3],
	}) + "\n")

	_oversize_path = _fixtures.path_join("oversize.json")
	var big := FileAccess.open(_oversize_path, FileAccess.WRITE)
	if big != null:
		big.seek(OVERSIZE_BYTES - 1)
		big.store_8(0)
		big.close()

	var home := OS.get_environment("HOME")
	_log_path = _fixtures.path_join("godot.log")
	var lines := PackedStringArray()
	for index in 300:
		lines.append("line %d: ordinary engine output" % (index + 1))
	lines.append("request token=log-secret-123 path=%s/city.sav" % home)
	lines.append("Authorization: Bearer abc.def.ghi")
	lines.append("opened https://user:pass@example.com/private")
	lines.append("last line before the report")
	_write_text(_log_path, "\n".join(lines) + "\n")

	var base_settings := "\n".join([
		"[settings]",
		"version=1",
		"",
		"[audio]",
		"master_volume=80",
		"muted=false",
		"",
		"[display]",
		"last_path=\"%s/city.sav\"" % home,
		"",
		"[accessibility]",
		"reduced_motion=false",
		"",
		"[server]",
		"token=\"supersecret-token\"",
		"host=\"127.0.0.1\"",
		"",
		"[privacy]",
		"crash_reports=\"%s\"",
		"",
	])
	_settings_always = _fixtures.path_join("settings_always.cfg")
	_settings_ask = _fixtures.path_join("settings_ask.cfg")
	_settings_off = _fixtures.path_join("settings_off.cfg")
	_write_text(_settings_always, base_settings % "always")
	_write_text(_settings_ask, base_settings % "ask")
	_write_text(_settings_off, base_settings % "off")
	_check(FileAccess.file_exists(_settings_always), "fixture_settings")
	_check(FileAccess.file_exists(_log_path), "fixture_log")


func _context(settings_path: String, save_path: String) -> Dictionary:
	return {
		"tick": 4321,
		"day": 12,
		"save_path": save_path,
		"settings_path": settings_path,
		"profile": "sandbox",
		"locale": "en",
		"log_path": _log_path,
	}


func _new_writer(root: String) -> RefCounted:
	var writer := BugBundle.new()
	writer.reports_root = root.path_join("reports")
	return writer


func _read_manifest(dir_path: String) -> Dictionary:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(
		dir_path.path_join("manifest.json")
	))
	return parsed if parsed is Dictionary else {}


## One bundle with every artifact. This is the primary "write=1 manifest=1"
## proof and also feeds the redaction and stability checks.
func _writer_contract() -> bool:
	var writer := _new_writer(_root_dir.path_join("full"))
	var image := Image.create(8, 6, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.2, 0.4, 0.8, 1.0))
	var result: Dictionary = writer.write({
		"context": _context(_settings_always, _save_path),
		"mode": "always",
		"include_save_logs": true,
		"screenshot": image,
		"timestamp": STAMP_A,
	})
	_check(bool(result.get("ok", false)), "write_ok")
	var dir_path := str(result.get("path", ""))
	_check(not dir_path.is_empty() and DirAccess.dir_exists_absolute(dir_path), "write_dir")
	var names: Array = []
	if not dir_path.is_empty():
		var dir := DirAccess.open(dir_path)
		if dir != null:
			names = dir.get_files()
			names.sort()
	_check(names == ["log.txt", "manifest.json", "save.json", "screenshot.png"], "write_files")
	_check(not _has_partial(_root_dir.path_join("full")), "write_no_partial")

	var manifest := _read_manifest(dir_path)
	_check(not manifest.is_empty(), "manifest_parses")
	_check(str(manifest.get("format", "")) == BugBundle.FORMAT, "manifest_format")
	_check(int(manifest.get("format_version", 0)) == BugBundle.FORMAT_VERSION, "manifest_version")
	_check(str(manifest.get("timestamp", "")) == STAMP_A, "manifest_timestamp")
	var build: Dictionary = manifest.get("build", {})
	_check(str(build.get("version", "")) == "9.9.9", "manifest_build_version")
	_check(str(build.get("commit", "")) == "deadbee", "manifest_build_commit")
	var platform: Dictionary = manifest.get("platform", {})
	_check(not str(platform.get("os", "")).is_empty(), "manifest_platform")
	_check(str(manifest.get("locale", "")) == "en", "manifest_locale")
	_check(str(manifest.get("profile", "")) == "sandbox", "manifest_profile")
	var world: Dictionary = manifest.get("world", {})
	_check(int(world.get("tick", -1)) == 4321 and int(world.get("day", -1)) == 12, "manifest_world")
	_check(bool(world.get("saved", false)), "manifest_saved")
	var privacy: Dictionary = manifest.get("privacy", {})
	_check(str(privacy.get("crash_reports", "")) == "always", "manifest_privacy")
	_check(str(privacy.get("save_and_logs", "")) == "included", "manifest_privacy_include")
	var settings: Dictionary = manifest.get("settings", {})
	_check(bool(settings.get("loaded", false)), "manifest_settings_loaded")
	_check(int((settings.get("audio", {}) as Dictionary).get("master_volume", -1)) == 80, "manifest_settings_audio")
	var contents: Dictionary = manifest.get("contents", {})
	var save_info: Dictionary = contents.get("save", {})
	_check(bool(save_info.get("included", false)), "manifest_save_included")
	_check(int(save_info.get("bytes", -1)) == _file_size(_save_path), "manifest_save_bytes")
	_check(str(save_info.get("sha256", "")) == FileAccess.get_sha256(_save_path), "manifest_save_sha")
	_check(bool(save_info.get("read_only", false)), "manifest_save_readonly")
	var log_info: Dictionary = contents.get("log", {})
	_check(bool(log_info.get("included", false)), "manifest_log_included")
	var shot_info: Dictionary = contents.get("screenshot", {})
	_check(bool(shot_info.get("included", false)), "manifest_screenshot_included")
	_check(int(shot_info.get("width", 0)) == 8 and int(shot_info.get("height", 0)) == 6, "manifest_screenshot_size")
	_check(FileAccess.file_exists(dir_path.path_join("screenshot.png")), "screenshot_file")

	# The save copy is byte-identical and read-only on POSIX.
	var copied := FileAccess.get_file_as_string(dir_path.path_join("save.json"))
	_check(copied == FileAccess.get_file_as_string(_save_path), "save_bytes_identical")
	if OS.get_name() != "Windows":
		var perms := FileAccess.get_unix_permissions(dir_path.path_join("save.json"))
		_check((perms & 0x92) == 0, "save_read_only")

	# The log tail is bounded and carries the newest line.
	var log_text := FileAccess.get_file_as_string(dir_path.path_join("log.txt"))
	_check(log_text.contains("last line before the report"), "log_tail_newest")
	_check(log_text.split("\n").size() <= BugBundle.LOG_TAIL_MAX_LINES + 2, "log_tail_bounded")
	return true


## Consent matrix: Off excludes save and logs even when the caller asks; Ask
## includes them only when the one-time answer is yes; Always includes them.
func _consent_contract() -> bool:
	var off := _new_writer(_root_dir.path_join("off"))
	var off_result: Dictionary = off.write({
		"context": _context(_settings_off, _save_path),
		"mode": "off",
		"include_save_logs": true,
		"timestamp": STAMP_A,
	})
	_check(bool(off_result.get("ok", false)), "off_write_ok")
	var off_dir := str(off_result.get("path", ""))
	_check(not _has_partial(_root_dir.path_join("off")), "off_no_partial")
	_check(not FileAccess.file_exists(off_dir.path_join("save.json")), "off_no_save")
	_check(not FileAccess.file_exists(off_dir.path_join("log.txt")), "off_no_log")
	var off_manifest := _read_manifest(off_dir)
	var off_contents: Dictionary = off_manifest.get("contents", {})
	_check(not bool((off_contents.get("save", {}) as Dictionary).get("included", true)), "off_manifest_save")
	_check(not bool((off_contents.get("log", {}) as Dictionary).get("included", true)), "off_manifest_log")
	_check(str((off_contents.get("save", {}) as Dictionary).get("reason", "")) == "consent_off", "off_save_reason")
	_check(str((off_contents.get("log", {}) as Dictionary).get("reason", "")) == "consent_off", "off_log_reason")
	_check(str(off_manifest.get("privacy", {}).get("save_and_logs", "")) == "excluded", "off_privacy")

	var ask := _new_writer(_root_dir.path_join("ask_declined"))
	var ask_result: Dictionary = ask.write({
		"context": _context(_settings_ask, _save_path),
		"mode": "ask",
		"include_save_logs": false,
		"timestamp": STAMP_A,
	})
	var ask_dir := str(ask_result.get("path", ""))
	_check(bool(ask_result.get("ok", false)), "ask_declined_write")
	_check(not FileAccess.file_exists(ask_dir.path_join("save.json")), "ask_declined_no_save")
	_check(not FileAccess.file_exists(ask_dir.path_join("log.txt")), "ask_declined_no_log")

	var ask_yes := _new_writer(_root_dir.path_join("ask_yes"))
	var yes_result: Dictionary = ask_yes.write({
		"context": _context(_settings_ask, _save_path),
		"mode": "ask",
		"include_save_logs": true,
		"timestamp": STAMP_A,
	})
	_check(bool(yes_result.get("ok", false)), "ask_yes_write")
	var yes_dir := str(yes_result.get("path", ""))
	_check(FileAccess.file_exists(yes_dir.path_join("save.json")), "ask_yes_save")
	_check(FileAccess.file_exists(yes_dir.path_join("log.txt")), "ask_yes_log")

	# Unsaved world: a note, never an empty or stale save copy.
	var unsaved := _new_writer(_root_dir.path_join("unsaved"))
	var unsaved_result: Dictionary = unsaved.write({
		"context": _context(_settings_always, ""),
		"mode": "always",
		"include_save_logs": true,
		"timestamp": STAMP_A,
	})
	var unsaved_dir := str(unsaved_result.get("path", ""))
	_check(bool(unsaved_result.get("ok", false)), "unsaved_write")
	_check(FileAccess.file_exists(unsaved_dir.path_join("save-note.txt")), "unsaved_note")
	_check(str(_read_manifest(unsaved_dir).get("contents", {}).get("save", {}).get("reason", "")) == "unsaved", "unsaved_reason")

	# Oversized save: excluded with an explicit note in the manifest.
	var bounds := _new_writer(_root_dir.path_join("bounds"))
	var bounds_result: Dictionary = bounds.write({
		"context": _context(_settings_always, _oversize_path),
		"mode": "always",
		"include_save_logs": true,
		"timestamp": STAMP_A,
	})
	_check(bool(bounds_result.get("ok", false)), "bounds_write")
	var bounds_dir := str(bounds_result.get("path", ""))
	_check(not FileAccess.file_exists(bounds_dir.path_join("save.json")), "bounds_no_save")
	var bounds_save: Dictionary = _read_manifest(bounds_dir).get("contents", {}).get("save", {})
	_check(not bool(bounds_save.get("included", true)), "bounds_excluded")
	_check(str(bounds_save.get("reason", "")) == "too_large", "bounds_reason")
	_check(int(bounds_save.get("bytes", 0)) == OVERSIZE_BYTES, "bounds_bytes")
	_check(int(bounds_save.get("limit_bytes", 0)) == BugBundle.MAX_SAVE_BYTES, "bounds_limit")
	return true


## No credential, token, or absolute home path may survive in any bundle file.
func _redaction_contract() -> bool:
	var writer := _new_writer(_root_dir.path_join("redact"))
	var result: Dictionary = writer.write({
		"context": _context(_settings_always, _save_path),
		"mode": "always",
		"include_save_logs": true,
		"timestamp": STAMP_A,
	})
	var dir_path := str(result.get("path", ""))
	_check(bool(result.get("ok", false)), "redact_write")
	var manifest_text := FileAccess.get_file_as_string(dir_path.path_join("manifest.json"))
	var log_text := FileAccess.get_file_as_string(dir_path.path_join("log.txt"))
	var combined := manifest_text + "\n" + log_text
	var home := OS.get_environment("HOME")
	var forbidden := [
		"supersecret-token",
		"log-secret-123",
		"abc.def.ghi",
		"user:pass@example.com",
	]
	for needle in forbidden:
		_check(not combined.contains(needle), "redact_secret_" + str(needle).substr(0, 8))
	if not home.is_empty():
		_check(not combined.contains(home), "redact_home")
	# The settings snapshot drops the whole server section, not just one key.
	var manifest := _read_manifest(dir_path)
	var settings: Dictionary = manifest.get("settings", {})
	_check(not settings.has("server"), "redact_server_section")
	_check(str(combined).contains("<redacted>"), "redact_marker")
	_check(str(combined).contains("<home>"), "redact_home_marker")
	return true


## Two bundles of an unchanged world differ only in `timestamp`.
func _stability_contract() -> bool:
	var first_writer := _new_writer(_root_dir.path_join("stable"))
	var first: Dictionary = first_writer.write({
		"context": _context(_settings_always, _save_path),
		"mode": "always",
		"include_save_logs": true,
		"timestamp": STAMP_A,
	})
	var second: Dictionary = first_writer.write({
		"context": _context(_settings_always, _save_path),
		"mode": "always",
		"include_save_logs": true,
		"timestamp": STAMP_B,
	})
	_check(bool(first.get("ok", false)) and bool(second.get("ok", false)), "stable_write")
	var manifest_a := _read_manifest(str(first.get("path", ""))).duplicate(true)
	var manifest_b := _read_manifest(str(second.get("path", ""))).duplicate(true)
	manifest_a.erase("timestamp")
	manifest_b.erase("timestamp")
	_check(JSON.stringify(manifest_a, "  ", true) == JSON.stringify(manifest_b, "  ", true), "stable_manifest")
	_check(str(first.get("path", "")).get_file() != str(second.get("path", "")).get_file(), "stable_dirs")
	return true


## A failure after a partial write leaves no directory and no `.partial` tree.
func _failure_contract() -> bool:
	var writer := _new_writer(_root_dir.path_join("failure"))
	writer.test_fail_stage = "log"
	var result: Dictionary = writer.write({
		"context": _context(_settings_always, _save_path),
		"mode": "always",
		"include_save_logs": true,
		"timestamp": STAMP_A,
	})
	writer.test_fail_stage = ""
	_check(not bool(result.get("ok", true)), "failure_reports_error")
	_check(str(result.get("error", "")) == "log_stage", "failure_stage")
	_check(not _has_partial(_root_dir.path_join("failure")), "failure_partial_cleaned")
	return true


## The real pause modal: Report is in the pad ring, the preview names exactly
## what will be written, Ask prompts once, and the path is revealed on success.
func _pad_contract() -> bool:
	var i18n := WorldI18n.new()
	i18n.set_locale("en")
	var menu = PauseMenuScene.instantiate()
	root.add_child(menu)
	await process_frame
	await process_frame
	menu.configure(
		i18n,
		Callable(),
		"res://main_menu.tscn",
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		null,
		Callable(),
		Callable(self, "_ui_report_context")
	)
	var ui_root := _root_dir.path_join("ui")
	menu.set_settings_path(_settings_ask)
	menu.set_reports_root(ui_root)
	menu.open()
	var reached := false
	for _step in 40:
		if menu.focused_id() == "report":
			reached = true
			break
		menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	_check(reached, "pad_report_row")
	var opened: bool = menu.handle_joy_button(JOY_BUTTON_A) and menu.report_open()
	_check(opened, "pad_report_open")
	_check(menu.focused_id() == "report_cancel", "pad_cancel_default")
	_check(menu.report_focus_order() == [
		"report_screenshot", "report_consent", "report_copy", "report_export",
		"report_write", "report_cancel",
	], "pad_ring")
	# Up → Write, Export, Copy, Consent, Screenshot; Down reverses.
	menu.handle_joy_button(JOY_BUTTON_DPAD_UP)
	_check(menu.focused_id() == "report_write", "pad_write_focus")
	menu.handle_joy_button(JOY_BUTTON_DPAD_UP)
	_check(menu.focused_id() == "report_export", "pad_export_focus")
	menu.handle_joy_button(JOY_BUTTON_DPAD_UP)
	_check(menu.focused_id() == "report_copy", "pad_copy_focus")
	menu.handle_joy_button(JOY_BUTTON_DPAD_UP)
	_check(menu.focused_id() == "report_consent", "pad_consent_focus")

	var preview_before: Dictionary = menu.report_preview()
	_check(preview_before.get("items", []).has("manifest.json"), "preview_manifest")
	_check(not preview_before.get("items", []).has("save.json"), "preview_ask_declined")
	# The ask row is the single prompt and toggles with A.
	menu.handle_joy_button(JOY_BUTTON_A)
	var preview_yes: Dictionary = menu.report_preview()
	_check(preview_yes.get("items", []).has("save.json"), "preview_save")
	_check(preview_yes.get("items", []).has("log.txt"), "preview_log")
	_check(str(preview_yes.get("text", "")).contains("manifest.json"), "preview_text")
	_check(str(preview_yes.get("privacy", "")).contains("Ask"), "preview_privacy")

	# Screenshot is optional and previewed without being written yet.
	menu.handle_joy_button(JOY_BUTTON_DPAD_UP)
	_check(menu.focused_id() == "report_screenshot", "pad_screenshot_focus")
	menu.handle_joy_button(JOY_BUTTON_A)
	_check(menu.report_preview().get("items", []).has("screenshot.png"), "preview_screenshot")
	menu.handle_joy_button(JOY_BUTTON_A)
	_check(not menu.report_preview().get("items", []).has("screenshot.png"), "preview_screenshot_off")

	# Write with the pad; the write is synchronous because the shot is off.
	for _step in 4:
		menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	_check(menu.focused_id() == "report_write", "pad_write_again")
	menu.handle_joy_button(JOY_BUTTON_A)
	_check(not menu.report_open(), "pad_write_closes")
	_check(menu.report_write_count() == 1, "pad_write_count")
	_check(menu.report_failure_count() == 0, "pad_write_no_failure")
	var written: String = menu.report_last_path()
	_check(DirAccess.dir_exists_absolute(written), "pad_write_dir")
	_check(menu.status_text().contains(written), "pad_path_revealed")
	_check(FileAccess.file_exists(written.path_join("manifest.json")), "pad_manifest")
	_check(FileAccess.file_exists(written.path_join("save.json")), "pad_save")
	_check(FileAccess.file_exists(written.path_join("log.txt")), "pad_log")

	# a11y: every report control names itself and stays under the 160-char cap.
	var a11y: Dictionary = menu.report_a11y()
	for key in [
		"title", "hint", "preview", "status", "screenshot", "consent",
		"copy", "export", "write", "cancel",
	]:
		var entry: Dictionary = a11y.get(key, {})
		var name_text := str(entry.get("name", ""))
		var desc_text := str(entry.get("description", ""))
		_check(not name_text.is_empty(), "a11y_name_" + key)
		_check(not desc_text.is_empty() and desc_text.length() <= 160, "a11y_desc_" + key)
	var en_title := str((a11y.get("title", {}) as Dictionary).get("name", ""))

	# EN → DE relabels the modal and its preview.
	menu.open_report()
	i18n.set_locale("de")
	menu.configure(
		i18n,
		Callable(),
		"res://main_menu.tscn",
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		null,
		Callable(),
		Callable(self, "_ui_report_context")
	)
	var de_a11y: Dictionary = menu.report_a11y()
	var de_title := str((de_a11y.get("title", {}) as Dictionary).get("name", ""))
	_check(not de_title.is_empty() and de_title != en_title, "pad_locale")
	_check(str(menu.report_preview().get("text", "")).contains("Enthält"), "pad_locale_preview")
	i18n.set_locale("en")

	# Off hides the ask row and never previews the save/logs.
	menu.set_settings_path(_settings_off)
	menu.configure(
		i18n,
		Callable(),
		"res://main_menu.tscn",
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		null,
		Callable(),
		Callable(self, "_ui_report_context")
	)
	_check(menu.report_focus_order() == [
		"report_screenshot", "report_copy", "report_export",
		"report_write", "report_cancel",
	], "pad_off_ring")
	var off_preview: Dictionary = menu.report_preview()
	_check(not off_preview.get("items", []).has("save.json"), "pad_off_no_save_preview")
	_check(str(off_preview.get("privacy", "")).contains("Off"), "pad_off_privacy")
	menu.handle_key(KEY_ESCAPE)
	_check(not menu.report_open(), "pad_off_close")
	menu.resume()
	menu.queue_free()
	await process_frame

	_remove_tree(ui_root)
	return true


func _ui_report_context() -> Dictionary:
	return {
		"tick": 11,
		"day": 2,
		"save_path": _save_path,
		"profile": "sandbox",
		"log_path": _log_path,
	}


# --- helpers ---------------------------------------------------------------

func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_failures.append("write_fixture:" + path)
		return
	file.store_string(text)
	file.close()


func _has_partial(root: String) -> bool:
	var dir := DirAccess.open(root)
	if dir == null:
		return false
	for name in dir.get_directories():
		if name.ends_with(BugBundle.TIMESTAMP_SUFFIX):
			return true
	return false


func _file_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	var size := file.get_length()
	file.close()
	return size


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for name in dir.get_files():
		DirAccess.remove_absolute(path.path_join(name))
	for name in dir.get_directories():
		_remove_tree(path.path_join(name))
	DirAccess.remove_absolute(path)
