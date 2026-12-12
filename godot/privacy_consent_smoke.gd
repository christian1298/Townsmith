extends SceneTree

## Headless contract for the crash-report consent setting (docs/107).
##
## Asserts the default is `ask` when the key is absent, every mode persists
## across a reload, an unknown value falls back to `ask`, and `off` suppresses
## capture through the same shell predicate `scripts/crash_report.sh` sources.
##
## Run it with:
##   godot --headless --path godot --script res://privacy_consent_smoke.gd

const MenuSettings = preload("res://menu_settings.gd")
const PrivacyConsent = preload("res://privacy_consent.gd")

const SETTINGS_PATH := "user://settings_privacy_consent_smoke.cfg"


func _init() -> void:
	var status := "ok"
	var checks := 0
	var default_ok := false
	var persist_ok := true
	var capture_ok := true
	_remove(SETTINGS_PATH)

	# 1. Missing file/key -> ask.
	var defaults := MenuSettings.load_from(SETTINGS_PATH)
	checks += 1
	if str(defaults.get("crash_reports", "")) == PrivacyConsent.DEFAULT_MODE:
		default_ok = true
	else:
		status = "default"

	# 2. Wrong types and unknown tokens sanitize to ask.
	checks += 1
	if MenuSettings.sanitize_crash_reports("sometimes") != "ask" \
			or MenuSettings.sanitize_crash_reports(null) != "ask" \
			or MenuSettings.sanitize_crash_reports(7) != "ask" \
			or MenuSettings.sanitize_crash_reports(true) != "ask":
		status = "invalid"
		persist_ok = false

	# 3. Every value round-trips through the real settings file.
	for mode in PrivacyConsent.MODES:
		checks += 1
		if MenuSettings.save_to(
				SETTINGS_PATH, 50, false, null, null, null, null, null, null,
				null, null, null, null, null, mode) != OK:
			status = "save_" + mode
			persist_ok = false
			continue
		var loaded := MenuSettings.load_from(SETTINGS_PATH)
		checks += 1
		if str(loaded.get("crash_reports", "")) != mode:
			status = "persist_" + mode
			persist_ok = false
		if MenuSettings.crash_capture_enabled(
				loaded.get("crash_reports", "")) != PrivacyConsent.capture_enabled(mode):
			status = "capture_" + mode
			capture_ok = false

	# 4. An invalid value written directly to the file falls back to ask.
	var config := ConfigFile.new()
	config.set_value("settings", "version", MenuSettings.VERSION)
	config.set_value("privacy", "crash_reports", "sometimes")
	checks += 1
	if config.save(SETTINGS_PATH) != OK:
		status = "invalid_write"
		persist_ok = false
	else:
		var invalid := MenuSettings.load_from(SETTINGS_PATH)
		checks += 1
		if str(invalid.get("crash_reports", "")) != "ask":
			status = "invalid_load"
			persist_ok = false

	# 5. `off` suppresses capture in the exact helper crash_report.sh sources.
	var project_dir := ProjectSettings.globalize_path("res://").trim_suffix("/")
	var helper := project_dir.get_base_dir().path_join("scripts/privacy_consent.sh")
	var settings_file := ProjectSettings.globalize_path(SETTINGS_PATH)
	var helper_output: Array = []
	MenuSettings.save_to(
		SETTINGS_PATH, 50, false, null, null, null, null, null, null, null,
		null, null, null, null, "off")
	checks += 1
	if OS.execute("bash", [helper, "--capture", settings_file], helper_output, true) != 1:
		status = "shell_off"
		capture_ok = false
	MenuSettings.save_to(
		SETTINGS_PATH, 50, false, null, null, null, null, null, null, null,
		null, null, null, null, "ask")
	checks += 1
	if OS.execute("bash", [helper, "--capture", settings_file], helper_output, true) != 0:
		status = "shell_ask"
		capture_ok = false
	helper_output.clear()
	checks += 1
	if OS.execute("bash", [helper, "--mode", settings_file], helper_output, true) != 0 \
			or helper_output.is_empty() \
			or str(helper_output[0]).strip_edges() != "ask":
		status = "shell_mode"
		capture_ok = false

	_remove(SETTINGS_PATH)
	if status != "ok":
		print("PRIVACY_CONSENT status=error checks=%d problem=%s" % [checks, status])
		quit(1)
		return
	if not default_ok or not persist_ok or not capture_ok:
		print("PRIVACY_CONSENT status=error checks=%d problem=flags" % checks)
		quit(1)
		return
	print("PRIVACY_CONSENT status=ok default=ask off=1 ask=1 always=1 persist=1 capture=1")
	quit(0)


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
