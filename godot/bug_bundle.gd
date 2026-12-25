extends RefCounted

## Local bug-report bundle writer (docs/107 §8, docs/100 F-4y).
##
## The pause menu's **Report a problem** action calls `write()`. A bundle is a
## plain directory under `user://reports/<UTC timestamp>/`:
##
##     manifest.json        build/platform/locale/profile/world/settings/contents
##     log.txt              redacted tail of the most recent log (opt-in)
##     save.json            read-only copy of the current save (opt-in)
##     save-note.txt        "the city was not saved" note (opt-in, unsaved)
##     screenshot.png       the current frame (optional)
##
## Nothing is uploaded. The directory, not an archive, is the deliverable, and
## the caller reveals its absolute path in the pause status line.
##
## Consent is the `[privacy] crash_reports` setting shared with the crash
## wrapper: `off` still writes a manual bundle but excludes the save and logs;
## `ask` includes them only when the caller opted in for this bundle; `always`
## includes them. The writer takes the already-resolved `include_save_logs`
## flag, so the UI owns the single per-bundle prompt.
##
## Atomicity: every file is written into a sibling `<name>.partial` directory
## and renamed into place only after the manifest lands. Any failure removes
## the partial tree, so a failed report never leaves a half-bundle behind.
##
## Size: the save is copied only when it is at most `MAX_SAVE_BYTES` (64 MiB);
## a larger save is noted in the manifest and never copied. The log tail is
## bounded by lines and bytes.
##
## Redaction: home/project/user-data paths become placeholders, secret-looking
## keys (`token`, `password`, `secret`, ...) are dropped from the settings
## snapshot, and credential/token patterns are replaced in every string. The
## manifest contains no absolute paths at all.
##
## Reproducibility: for an unchanged world, two bundles produce byte-identical
## `manifest.json` except for the `timestamp` field (and therefore the
## directory name). Key order is sorted, and volatile values (paths, sizes of
## generated PNGs, upload state) are not recorded.

const FORMAT := "townsmith-bug-bundle"
const FORMAT_VERSION := 1
const DEFAULT_ROOT := "user://reports"
const TIMESTAMP_SUFFIX := ".partial"
const MAX_SAVE_BYTES := 64 * 1024 * 1024
const LOG_TAIL_MAX_LINES := 200
const LOG_TAIL_MAX_BYTES := 64 * 1024
const SECRET_KEY_TOKENS := [
	"password", "passwd", "secret", "token", "api_key", "apikey",
	"access_key", "private_key", "authorization", "credential",
	"session_id", "cookie",
]
const SECRET_SECTIONS := ["server", "auth", "account", "network", "credentials"]
const MODES := ["off", "ask", "always"]
## Written instead of a save when the city is unsaved; the export plan reports
## its exact byte size.
const SAVE_NOTE_TEXT := "The city was not saved when this bundle was written.\n"

var reports_root := DEFAULT_ROOT
## Test seam: force a timestamp (ISO) instead of reading the clock.
var timestamp_override := ""
## Test seam: fail after a named stage so the smoke can prove cleanup.
var test_fail_stage := ""


## Sanitize a consent token. Mirrors `PrivacyConsent.sanitize`.
static func sanitize_mode(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return "ask"
	var value := str(raw).strip_edges().to_lower()
	return value if MODES.has(value) else "ask"


## Bundle root. `TOWNSMITH_REPORT_DIR` lets a portable install or a support
## session choose another user-writable directory; otherwise the player's
## Godot user data directory holds `user://reports`.
static func default_root() -> String:
	var override := OS.get_environment("TOWNSMITH_REPORT_DIR").strip_edges()
	return override if not override.is_empty() else DEFAULT_ROOT


## Pure size decision used by the writer and the confirmation preview.
static func save_fits(size_bytes: int) -> bool:
	return size_bytes >= 0 and size_bytes <= MAX_SAVE_BYTES


## Write one bundle. `options`:
##   context: Dictionary     tick/day/save_path/settings_path/profile/locale
##   mode: String            off|ask|always
##   include_save_logs: bool the per-bundle answer in ask mode
##   screenshot: Image       optional current frame (empty Image means none)
##   log_path: String        optional explicit log file
##   timestamp: String       optional ISO override (smoke)
## Returns `{ok, path, files, manifest, error}`; `path` is the final bundle
## directory on success and empty on failure.
func write(options: Dictionary) -> Dictionary:
	var context: Dictionary = options.get("context", {})
	var mode := sanitize_mode(options.get("mode", "ask"))
	var include_save_logs := mode == "always" or (
		mode == "ask" and bool(options.get("include_save_logs", false))
	)
	var timestamp := str(options.get("timestamp", "")).strip_edges()
	if timestamp.is_empty():
		timestamp = timestamp_override
	if timestamp.is_empty():
		timestamp = _now_iso()
	var dir_name := _dir_name(timestamp)
	var root := reports_root if not reports_root.is_empty() else default_root()
	var root_error := DirAccess.make_dir_recursive_absolute(root)
	if root_error != OK and root_error != ERR_ALREADY_EXISTS:
		return {"ok": false, "path": "", "files": [], "manifest": {}, "error": "root"}

	var final_dir := _unique_path(root, dir_name)
	var partial_dir := final_dir + TIMESTAMP_SUFFIX
	_remove_tree(partial_dir)
	var made := DirAccess.make_dir_recursive_absolute(partial_dir)
	if made != OK and made != ERR_ALREADY_EXISTS:
		return {"ok": false, "path": "", "files": [], "manifest": {}, "error": "partial"}

	var homes := _home_paths()
	var files: Array = []
	var excluded_reason := "consent_off" if mode == "off" else "consent_declined"
	var contents := {
		"manifest": {"included": true, "file": "manifest.json"},
		"log": {"included": false, "reason": excluded_reason},
		"save": {"included": false, "reason": excluded_reason},
		"screenshot": {"included": false},
	}
	var manifest := {
		"format": FORMAT,
		"format_version": FORMAT_VERSION,
		"timestamp": timestamp,
		"build": _build_identity(),
		"platform": {
			"os": OS.get_name(),
			"arch": Engine.get_architecture_name(),
			"godot": str(Engine.get_version_info().get("string", "")),
		},
		"locale": str(context.get("locale", OS.get_locale())),
		"profile": str(context.get("profile", "default")),
		"world": {
			"tick": int(context.get("tick", 0)),
			"day": int(context.get("day", 0)),
			"saved": false,
		},
		"privacy": {
			"crash_reports": mode,
			"save_and_logs": "included" if include_save_logs else "excluded",
		},
		"settings": _settings_snapshot(str(context.get("settings_path", "")), homes),
		"contents": contents,
	}

	# --- save (opt-in, bounded, read-only) --------------------------------
	var save_path := str(context.get("save_path", ""))
	var save_present := not save_path.is_empty() and FileAccess.file_exists(save_path)
	manifest["world"]["saved"] = save_present
	var save_info := {"included": false, "reason": excluded_reason}
	if include_save_logs:
		if not save_present:
			save_info = {"included": false, "reason": "unsaved"}
			if _write_text(partial_dir.path_join("save-note.txt"), SAVE_NOTE_TEXT, homes):
				files.append("save-note.txt")
			else:
				return _fail(partial_dir, "save_note")
		else:
			var size := _file_size(save_path)
			if not save_fits(size):
				save_info = {
					"included": false,
					"reason": "too_large",
					"bytes": size,
					"limit_bytes": MAX_SAVE_BYTES,
				}
			else:
				var copied := _copy_read_only(save_path, partial_dir.path_join("save.json"))
				if not copied:
					return _fail(partial_dir, "save_copy")
				files.append("save.json")
				save_info = {
					"included": true,
					"file": "save.json",
					"bytes": size,
					"sha256": _safe_sha256(save_path),
					"read_only": true,
				}
	contents["save"] = save_info
	if not _stage_ok(partial_dir, "save", homes):
		return _fail(partial_dir, "save_stage")

	# --- log tail (opt-in) ------------------------------------------------
	var log_info := {"included": false, "reason": excluded_reason}
	if include_save_logs:
		var log_path := str(options.get("log_path", context.get("log_path", "")))
		if log_path.is_empty():
			log_path = find_log_path()
		var tail := _read_tail(log_path, homes)
		if bool(tail.get("ok", false)):
			if not _write_text(partial_dir.path_join("log.txt"), str(tail["text"]), homes):
				return _fail(partial_dir, "log_write")
			files.append("log.txt")
			log_info = {
				"included": true,
				"file": "log.txt",
			}
		else:
			log_info = {"included": false, "reason": str(tail.get("reason", "unavailable"))}
	contents["log"] = log_info
	if not _stage_ok(partial_dir, "log", homes):
		return _fail(partial_dir, "log_stage")

	# --- screenshot (optional, never gated by crash consent) --------------
	var screenshot = options.get("screenshot", null)
	var shot_info := {"included": false}
	if screenshot is Image and not (screenshot as Image).is_empty():
		var image: Image = screenshot
		var png_path := partial_dir.path_join("screenshot.png")
		if image.save_png(png_path) != OK:
			return _fail(partial_dir, "screenshot")
		files.append("screenshot.png")
		shot_info = {
			"included": true,
			"file": "screenshot.png",
			"width": image.get_width(),
			"height": image.get_height(),
		}
	contents["screenshot"] = shot_info

	# --- manifest last, then atomically publish ---------------------------
	var manifest_text := JSON.stringify(manifest, "  ", true) + "\n"
	if not _stage_ok(partial_dir, "manifest", homes):
		return _fail(partial_dir, "manifest_stage")
	if not _write_text(partial_dir.path_join("manifest.json"), manifest_text, homes):
		return _fail(partial_dir, "manifest_write")
	files.append("manifest.json")

	var rename_error := DirAccess.rename_absolute(partial_dir, final_dir)
	if rename_error != OK:
		return _fail(partial_dir, "rename")
	return {
		"ok": true,
		"path": final_dir,
		"files": files,
		"manifest": manifest,
		"error": "",
	}


## Candidate log files, most recent first. The smoke and support runs can set
## `TOWNSMITH_LOG_FILE`; a normal launch uses Godot file logging when it is
## enabled, then a crash-wrapper log from the checkout.
func find_log_path() -> String:
	var explicit := OS.get_environment("TOWNSMITH_LOG_FILE")
	if not explicit.is_empty() and FileAccess.file_exists(explicit):
		return explicit
	var direct := "user://logs/godot.log"
	if FileAccess.file_exists(direct):
		return direct
	var best := ""
	var best_time := -1
	for dir_path in ["user://logs", _project_root().path_join("crash_reports/logs")]:
		var dir := DirAccess.open(dir_path)
		if dir == null:
			continue
		for name in dir.get_files():
			if not (name.to_lower().ends_with(".log")):
				continue
			var candidate: String = dir_path.path_join(str(name))
			var modified := int(FileAccess.get_modified_time(candidate))
			if modified > best_time:
				best_time = modified
				best = candidate
	return best


## Absolute path for a bundle root (`user://` paths globalize). Used by the UI
## to reveal the folder without writing anything.
static func absolute_path(path: String) -> String:
	return ProjectSettings.globalize_path(path)


# --- Copy / Export TSV ------------------------------------------------------
#
# The Report a problem dialog can copy or export the bundle file list as TSV.
# Rows come from `plan()`, a read-only projection of the same inclusion rules
# `write()` applies, in the fixed `EXPORT_KINDS` order: never a focus,
# selection, scroll, or dictionary insertion order. Copy/export is read-only:
# it never writes a bundle, copies the save, truncates a log, or mutates the
# plan it was given.

const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "bug_bundle.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_STATUS_LIMIT := 160
const NOT_AVAILABLE := "—"
## Fixed artifact order: manifest first, optional screenshot last.
const EXPORT_KINDS := ["manifest", "save", "log", "screenshot"]
const EXPORT_COLUMNS := [
	["file", "base.ui.pause.report.export.column.file", "File"],
	["kind", "base.ui.pause.report.export.column.kind", "Kind"],
	["bytes", "base.ui.pause.report.export.column.bytes", "Bytes"],
	["state", "base.ui.pause.report.export.column.state", "State"],
	["reason", "base.ui.pause.report.export.column.reason", "Reason"],
	["missing", "base.ui.pause.report.export.column.missing", "Missing"],
]


static func export_filename() -> String:
	return EXPORT_FILENAME


static func export_path() -> String:
	return EXPORT_DIR.path_join(EXPORT_FILENAME)


static func _export_t(
	i18n, key: String, fallback: String, params := {}
) -> String:
	if i18n != null and i18n.has_method("t"):
		return str(i18n.t(key, params))
	var text := fallback
	for name in params:
		text = text.replace("{%s}" % str(name), str(params[name]))
	return text


static func _export_bounded(text: String, limit := EXPORT_STATUS_LIMIT) -> String:
	var one_line := text.replace("\r", " ").replace("\n", " ").replace("\t", " ")
	one_line = one_line.strip_edges()
	if one_line.length() > limit:
		one_line = one_line.substr(0, limit)
	return one_line


## Read-only projection of the bundle artifacts the current options select.
## `options` mirrors `write()`: context (save_path/log_path), mode,
## include_save_logs, and screenshot (bool or Image). Each entry is
## `{included, file, bytes, reason, limit_bytes}` with `bytes` -1 when the
## size cannot be known before writing.
static func plan(options: Dictionary) -> Dictionary:
	var context: Dictionary = options.get("context", {})
	var mode := sanitize_mode(options.get("mode", "ask"))
	var include_save_logs := mode == "always" or (
		mode == "ask" and bool(options.get("include_save_logs", false))
	)
	var excluded_reason := "consent_off" if mode == "off" else "consent_declined"
	var save_path := str(context.get("save_path", ""))
	var save_present := not save_path.is_empty() and FileAccess.file_exists(save_path)
	var save_size := -1
	if save_present:
		var save_file := FileAccess.open(save_path, FileAccess.READ)
		if save_file != null:
			save_size = save_file.get_length()
			save_file.close()
	var save_entry := {
		"included": false,
		"file": "",
		"bytes": -1,
		"reason": excluded_reason,
		"limit_bytes": 0,
	}
	if include_save_logs:
		if not save_present:
			save_entry = {
				"included": true,
				"file": "save-note.txt",
				"bytes": SAVE_NOTE_TEXT.to_utf8_buffer().size(),
				"reason": "unsaved",
				"limit_bytes": 0,
			}
		elif not save_fits(save_size):
			save_entry = {
				"included": false,
				"file": "",
				"bytes": save_size,
				"reason": "too_large",
				"limit_bytes": MAX_SAVE_BYTES,
			}
		else:
			save_entry = {
				"included": true,
				"file": "save.json",
				"bytes": save_size,
				"reason": "included",
				"limit_bytes": 0,
			}
	var log_path := str(options.get("log_path", context.get("log_path", "")))
	var log_present := not log_path.is_empty() and FileAccess.file_exists(log_path)
	var log_entry := {
		"included": false,
		"file": "",
		"bytes": -1,
		"reason": excluded_reason,
		"limit_bytes": 0,
	}
	if include_save_logs:
		if log_present:
			log_entry = {
				"included": true,
				"file": "log.txt",
				"bytes": -1,
				"reason": "included",
				"limit_bytes": LOG_TAIL_MAX_BYTES,
			}
		else:
			log_entry = {
				"included": false,
				"file": "",
				"bytes": -1,
				"reason": "unavailable",
				"limit_bytes": 0,
			}
	var shot_value = options.get("screenshot", false)
	var shot_wanted := false
	if shot_value is bool:
		shot_wanted = bool(shot_value)
	elif shot_value is Image:
		shot_wanted = not (shot_value as Image).is_empty()
	return {
		"mode": mode,
		"include_save_logs": include_save_logs,
		"manifest": {
			"included": true,
			"file": "manifest.json",
			"bytes": -1,
			"reason": "always",
			"limit_bytes": 0,
		},
		"save": save_entry,
		"log": log_entry,
		"screenshot": {
			"included": shot_wanted,
			"file": "screenshot.png" if shot_wanted else "",
			"bytes": -1,
			"reason": "selected" if shot_wanted else "not_selected",
			"limit_bytes": 0,
		},
	}


static func _kind_label(i18n, kind: String) -> String:
	var fallback := kind.capitalize()
	return _export_t(
		i18n, "base.ui.pause.report.export.kind." + kind, fallback
	)


static func _reason_label(i18n, reason: String) -> String:
	var fallbacks := {
		"always": "Always included",
		"included": "Included",
		"selected": "Selected",
		"not_selected": "Not selected",
		"consent_off": "Crash reports are Off",
		"consent_declined": "Declined for this bundle",
		"unsaved": "City not saved",
		"too_large": "Save too large",
		"unavailable": "Log not found",
		"unreadable": "Log unreadable",
	}
	var fallback := str(fallbacks.get(reason, "Unknown reason"))
	return _export_t(
		i18n, "base.ui.pause.report.export.reason." + reason, fallback
	)


static func _state_label(i18n, included: bool) -> String:
	return _export_t(
		i18n,
		"base.ui.pause.report.export.state.included" if included
			else "base.ui.pause.report.export.state.skipped",
		"Included" if included else "Skipped"
	)


static func _missing_label(i18n, code: String) -> String:
	var fallbacks := {
		"file": "No bundle file",
		"bytes": "Byte size unavailable",
	}
	return _export_t(
		i18n,
		"base.ui.pause.report.export.missing." + code,
		str(fallbacks.get(code, "Unavailable"))
	)


static func _export_row(i18n, kind: String, entry: Dictionary) -> Array:
	var missing: Array = []
	var file_text := str(entry.get("file", ""))
	if file_text.is_empty():
		file_text = NOT_AVAILABLE
		missing.append(_missing_label(i18n, "file"))
	var bytes_value := int(entry.get("bytes", -1))
	var bytes_text := NOT_AVAILABLE
	if bytes_value >= 0:
		bytes_text = str(bytes_value)
	else:
		missing.append(_missing_label(i18n, "bytes"))
	var missing_text := _export_t(
		i18n, "base.ui.pause.report.export.missing.none", "None"
	)
	if not missing.is_empty():
		missing_text = " · ".join(missing)
	return [
		file_text,
		_kind_label(i18n, kind),
		bytes_text,
		_state_label(i18n, bool(entry.get("included", false))),
		_reason_label(i18n, str(entry.get("reason", ""))),
		missing_text,
	]


## Localized header row in the fixed `EXPORT_COLUMNS` order.
static func export_columns(i18n = null) -> Array:
	var columns: Array = []
	for column in EXPORT_COLUMNS:
		columns.append(_export_t(i18n, str(column[1]), str(column[2])))
	return columns


## One row per modeled artifact in the fixed `EXPORT_KINDS` order. An empty
## plan exports nothing; a partial plan keeps every row and marks absent
## values with `—` plus a localized Missing reason.
static func export_rows(i18n = null, plan_data: Dictionary = {}) -> Array:
	if plan_data.is_empty():
		return []
	var rows: Array = []
	for kind in EXPORT_KINDS:
		var value = plan_data.get(kind, {})
		var entry: Dictionary = value if value is Dictionary else {}
		rows.append(_export_row(i18n, str(kind), entry))
	return rows


## Quote a TSV cell when it contains a tab, LF, CR, quote, or backslash:
## quotes double and backslashes become `\\`, so a literal `\t` can never be
## mistaken for a column break. Plain cells stay byte-identical.
static func escape_tsv(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n") or value.contains("\r")
		or value.contains("\"") or value.contains("\\")
	):
		return value
	return "\"" + value.replace("\\", "\\\\").replace("\"", "\"\"") + "\""


static func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(escape_tsv(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(escape_tsv(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


## Summary comment plus header and rows, LF endings and a trailing newline.
static func export_text(i18n = null, plan_data: Dictionary = {}) -> String:
	var rows := export_rows(i18n, plan_data)
	if rows.is_empty():
		return ""
	var included := 0
	for kind in EXPORT_KINDS:
		var entry = plan_data.get(kind, {})
		if entry is Dictionary and bool((entry as Dictionary).get("included", false)):
			included += 1
	var summary := _export_t(
		i18n,
		"base.ui.pause.report.export.summary",
		"Bug report bundle · {rows} rows · {included} included · {skipped} skipped",
		{
			"rows": str(rows.size()),
			"included": str(included),
			"skipped": str(rows.size() - included),
		}
	)
	summary = summary.replace("\t", " ").replace("\r", " ").replace("\n", " ")
	summary = summary.strip_edges()
	return "# " + summary + "\n" + format_tsv(export_columns(i18n), rows) + "\n"


static func export_within_bounds(
	i18n = null,
	plan_data: Dictionary = {},
	max_rows := MAX_EXPORT_ROWS,
	max_bytes := MAX_EXPORT_BYTES
) -> bool:
	var row_cap := max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	var byte_cap := max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES
	var rows := export_rows(i18n, plan_data)
	if rows.is_empty() or rows.size() > row_cap:
		return false
	return export_text(i18n, plan_data).to_utf8_buffer().size() <= byte_cap


## Copy the bundle TSV. The exact text is always recorded in the result;
## `clipboard_seam(text) -> bool` is the headless test hook, and the real
## DisplayServer clipboard is used only when it exists. A refused or headless
## clipboard reports an honest unavailable status instead of pretending.
static func copy_bundle(
	i18n = null,
	plan_data: Dictionary = {},
	clipboard_seam := Callable()
) -> Dictionary:
	var rows := export_rows(i18n, plan_data)
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"text": "",
		"rows": rows.size(),
		"clipboard": false,
		"written": false,
		"message": "",
	}
	if rows.is_empty():
		result["message"] = _export_bounded(_export_t(
			i18n, "base.ui.pause.report.export.copy_empty",
			"No bundle rows to copy."
		))
		return result
	var text := export_text(i18n, plan_data)
	result["text"] = text
	var written := false
	var reason := ""
	if clipboard_seam.is_valid():
		var accepted = clipboard_seam.call(text)
		written = bool(accepted) if accepted is bool else true
		if written:
			result["clipboard"] = true
		else:
			reason = "refused"
	else:
		var headless := DisplayServer.get_name() == "headless"
		var has_clipboard := DisplayServer.has_feature(
			DisplayServer.FEATURE_CLIPBOARD
		)
		if not headless and has_clipboard:
			DisplayServer.clipboard_set(text)
			result["clipboard"] = true
			written = true
		else:
			reason = "headless" if headless else "no_clipboard"
	result["ok"] = true
	result["written"] = written
	result["status"] = "copied" if written else "unavailable"
	result["reason"] = reason
	if written:
		result["message"] = _export_bounded(_export_t(
			i18n, "base.ui.pause.report.export.copied",
			"Copied {rows} bundle rows.",
			{"rows": str(rows.size())}
		))
	else:
		result["message"] = _export_bounded(_export_t(
			i18n, "base.ui.pause.report.export.copy_unavailable",
			"Clipboard unavailable; {rows} bundle rows recorded.",
			{"rows": str(rows.size())}
		))
	return result


## Export the bundle TSV atomically: write a `.tmp` sibling, then rename, so a
## partial file never appears under the final name. Oversize plans refuse
## before any filesystem write. `path` overrides
## `user://exports/bug_bundle.tsv`; a trailing slash or existing directory
## target gets the filename appended.
static func export_bundle(
	path := "",
	i18n = null,
	plan_data: Dictionary = {},
	max_rows := MAX_EXPORT_ROWS,
	max_bytes := MAX_EXPORT_BYTES
) -> Dictionary:
	var result := {
		"ok": false,
		"status": "empty",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
		"message": "",
	}
	var row_cap := max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	var byte_cap := max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES
	var rows := export_rows(i18n, plan_data)
	result["rows"] = rows.size()
	if rows.is_empty():
		result["message"] = _export_bounded(_export_t(
			i18n, "base.ui.pause.report.export.empty",
			"No bundle rows to export."
		))
		return result
	var content := export_text(i18n, plan_data)
	var content_bytes := content.to_utf8_buffer().size()
	if rows.size() > row_cap or content_bytes > byte_cap:
		result["status"] = "too_large"
		result["error"] = "too_large"
		result["message"] = _export_bounded(_export_t(
			i18n, "base.ui.pause.report.export.too_large",
			"Bundle file list too large to export."
		))
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = EXPORT_DIR.path_join(EXPORT_FILENAME)
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
		target = target.path_join(EXPORT_FILENAME)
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
		result["message"] = _export_bounded(_export_t(
			i18n, "base.ui.pause.report.export.failed",
			"Export failed: {reason}.", {"reason": fail_reason}
		))
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content_bytes
	result["text"] = content
	result["message"] = _export_bounded(_export_t(
		i18n, "base.ui.pause.report.export.exported",
		"Exported {rows} bundle rows to {file}.",
		{"rows": str(rows.size()), "file": abs_path.get_file()}
	))
	return result


# --- internals -------------------------------------------------------------

func _now_iso() -> String:
	var parts := Time.get_datetime_dict_from_system(true)
	return "%04d-%02d-%02dT%02d:%02d:%02dZ" % [
		int(parts.get("year", 1970)), int(parts.get("month", 1)),
		int(parts.get("day", 1)), int(parts.get("hour", 0)),
		int(parts.get("minute", 0)), int(parts.get("second", 0)),
	]


## Compact directory name from an ISO timestamp. Non-matching text is reduced
## to its digits plus the `T`/`Z`, so a hostile value cannot escape the root.
func _dir_name(timestamp: String) -> String:
	var compact := ""
	for index in timestamp.length():
		var ch := timestamp.substr(index, 1)
		if ch >= "0" and ch <= "9":
			compact += ch
	if compact.length() >= 14:
		return compact.substr(0, 8) + "T" + compact.substr(8, 6) + "Z"
	return "00000000T000000Z"


func _unique_path(root: String, base: String) -> String:
	var candidate := root.path_join(base)
	var suffix := 2
	while DirAccess.dir_exists_absolute(candidate) or FileAccess.file_exists(candidate):
		candidate = root.path_join("%s_%d" % [base, suffix])
		suffix += 1
	return candidate


## Fail after writing one artifact. The default empty stage is a no-op; the
## smoke sets `test_fail_stage` to prove cleanup. Never reads or mutates files.
func _stage_ok(partial_dir: String, stage: String, homes: Array) -> bool:
	if test_fail_stage != stage:
		return true
	# Leave a marker so the smoke also proves the partial tree existed.
	_write_text(partial_dir.path_join("test-fail.marker"), stage, homes)
	return false


func _fail(partial_dir: String, error: String) -> Dictionary:
	_remove_tree(partial_dir)
	return {"ok": false, "path": "", "files": [], "manifest": {}, "error": error}


func _write_text(path: String, text: String, homes: Array) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(redact(text, homes))
	file.flush()
	file.close()
	return true


func _copy_read_only(source: String, target: String) -> bool:
	var from := ProjectSettings.globalize_path(source)
	var to := ProjectSettings.globalize_path(target)
	var error := DirAccess.copy_absolute(from, to)
	if error != OK:
		return false
	FileAccess.set_unix_permissions(to, 0x124)
	return FileAccess.file_exists(target)


func _file_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	var size := file.get_length()
	file.close()
	return size


func _safe_sha256(path: String) -> String:
	if path.is_empty() or not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_sha256(ProjectSettings.globalize_path(path))


## Bounded, redacted tail of `path`. Missing/unreadable files report a reason
## instead of failing the bundle.
func _read_tail(path: String, homes: Array) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {"ok": false, "reason": "unavailable"}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "reason": "unreadable"}
	var length := file.get_length()
	var start := maxi(0, length - LOG_TAIL_MAX_BYTES)
	file.seek(start)
	var text := file.get_buffer(length - start).get_string_from_utf8()
	file.close()
	# Drop a partial first line created by the byte window, unless the window
	# starts at the beginning of the file.
	if start > 0:
		var newline := text.find("\n")
		if newline >= 0:
			text = text.substr(newline + 1)
	var lines := text.split("\n", true)
	var truncated := lines.size() > LOG_TAIL_MAX_LINES
	if truncated:
		lines = lines.slice(lines.size() - LOG_TAIL_MAX_LINES)
	text = "\n".join(lines)
	if not text.ends_with("\n"):
		text += "\n"
	return {
		"ok": true,
		"text": redact(text, homes),
		"lines": lines.size(),
		"truncated": truncated or start > 0,
	}


## Flatten the settings file into a sorted, secret-free snapshot. Sections that
## hold server/account state are dropped entirely, keys that look like
## credentials are skipped, and every string is path/credential redacted.
func _settings_snapshot(path: String, homes: Array) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {"loaded": false}
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return {"loaded": false}
	var snapshot := {"loaded": true}
	var sections := config.get_sections()
	sections.sort()
	for section in sections:
		if SECRET_SECTIONS.has(str(section).to_lower()):
			continue
		var values := {}
		var keys := config.get_section_keys(section)
		keys.sort()
		for key in keys:
			if _is_secret_key(str(key)):
				continue
			values[str(key)] = _redact_value(config.get_value(section, key), homes)
		snapshot[str(section)] = values
	return snapshot


func _is_secret_key(key: String) -> bool:
	var lowered := key.to_lower()
	for token in SECRET_KEY_TOKENS:
		if lowered.contains(token):
			return true
	return false


func _redact_value(value, homes: Array):
	match typeof(value):
		TYPE_STRING, TYPE_STRING_NAME:
			return redact(str(value), homes)
		TYPE_ARRAY:
			var out: Array = []
			for item in value:
				out.append(_redact_value(item, homes))
			return out
		TYPE_DICTIONARY:
			var out := {}
			for key in value:
				if _is_secret_key(str(key)):
					out[str(key)] = "<redacted>"
				else:
					out[str(key)] = _redact_value(value[key], homes)
			return out
		_:
			return value


## Replace absolute home/project/user-data paths and credential-shaped text.
## `homes` is the ordered list from `_home_paths()`, longest first so a nested
## path is replaced before its parent.
static func redact(text: String, extras: Array = []) -> String:
	if text.is_empty():
		return text
	var result := text
	for pair in _redaction_pairs(extras):
		var needle := str(pair[0])
		if needle.length() > 1:
			result = result.replace(needle, str(pair[1]))
	result = _regex_sub(
		result,
		r"(?i)(?:/home|/Users)/[^/\\\s\x22\x27]+",
		"<home>"
	)
	result = _regex_sub(
		result,
		r"[A-Za-z]:\\+Users\\+[^\\\s\x22\x27]+",
		"<home>"
	)
	result = _regex_sub(
		result,
		r"(?i)(bearer\s+)[A-Za-z0-9._~+/=-]+",
		"$1<redacted>"
	)
	result = _regex_sub(
		result,
		r'(?i)((?:password|passwd|secret|token|api[_-]?key|access[_-]?key|'
		+ r'private[_-]?key|authorization|credential|session[_-]?id|cookie)'
		+ r'\s*[:=]\s*)(\x22[^\x22]*\x22|[^\s,;]+)',
		"$1<redacted>"
	)
	result = _regex_sub(
		result,
		r"(?i)(https?://)[^/\s:@]+:[^/\s@]+@",
		"$1<redacted>@"
	)
	return result


static func _regex_sub(text: String, pattern: String, replacement: String) -> String:
	var regex := RegEx.new()
	if regex.compile(pattern) != OK:
		return text
	return regex.sub(text, replacement, true)


## Home, checkout, and user-data prefixes mapped to stable placeholders.
static func _redaction_pairs(extras: Array) -> Array:
	var pairs: Array = []
	var seen := {}
	for item in extras:
		var path := str(item).strip_edges()
		if path.length() > 1 and not seen.has(path):
			seen[path] = true
			pairs.append([path, "<home>"])
	for path in _home_paths():
		if not seen.has(path):
			seen[path] = true
			pairs.append([path, "<home>"])
	# Longest first so a nested path never leaves a parent fragment behind.
	pairs.sort_custom(func(a, b): return str(a[0]).length() > str(b[0]).length())
	return pairs


static func _home_paths() -> Array:
	var paths: Array = []
	for key in ["HOME", "USERPROFILE"]:
		var value := OS.get_environment(key)
		if not value.is_empty():
			paths.append(value)
	var user_data := OS.get_user_data_dir()
	if not user_data.is_empty():
		paths.append(user_data)
		paths.append(user_data.get_base_dir())
	var project := _project_root()
	if not project.is_empty():
		paths.append(project)
	return paths


static func _project_root() -> String:
	return ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")


## `{version, commit}` from an exported `version.json`, the environment, or a
## developer checkout. Never shells out: this runs inside the pause menu.
func _build_identity() -> Dictionary:
	var version := OS.get_environment("TOWNSMITH_VERSION").strip_edges()
	var commit := OS.get_environment("TOWNSMITH_COMMIT").strip_edges()
	if FileAccess.file_exists("res://version.json"):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://version.json"))
		if parsed is Dictionary:
			if version.is_empty():
				version = str(parsed.get("version", ""))
			if commit.is_empty():
				commit = str(parsed.get("commit", ""))
	if version.is_empty() or commit.is_empty():
		var found := _checkout_identity()
		if version.is_empty():
			version = str(found.get("version", ""))
		if commit.is_empty():
			commit = str(found.get("commit", ""))
	return {
		"version": version if not version.is_empty() else "0.0.0-dev",
		"commit": commit if not commit.is_empty() else "unknown",
	}


func _checkout_identity() -> Dictionary:
	var dir := _project_root()
	for _step in 6:
		var manifest := dir.path_join("Cargo.toml")
		var dot_git := dir.path_join(".git")
		if FileAccess.file_exists(manifest) \
			and (DirAccess.dir_exists_absolute(dot_git) or FileAccess.file_exists(dot_git)):
			return {
				"version": _version_from_manifest(manifest),
				"commit": _git_commit(dir, dot_git),
			}
		var parent := dir.get_base_dir()
		if parent == dir or parent.is_empty():
			break
		dir = parent
	return {}


func _version_from_manifest(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var in_package := false
	while not file.eof_reached():
		var line := file.get_line().strip_edges()
		if line.begins_with("[") and line.ends_with("]"):
			in_package = line == "[workspace.package]"
			continue
		if in_package and line.begins_with("version"):
			var parts := line.split("=", false, 1)
			if parts.size() == 2:
				return parts[1].strip_edges().trim_prefix("\"").trim_suffix("\"")
	file.close()
	return ""


func _git_commit(work_dir: String, dot_git: String) -> String:
	var git_dir := dot_git
	if FileAccess.file_exists(dot_git):
		var pointer := FileAccess.get_file_as_string(dot_git).strip_edges()
		if pointer.begins_with("gitdir:"):
			git_dir = pointer.substr("gitdir:".length()).strip_edges()
			if not git_dir.is_absolute_path():
				git_dir = work_dir.path_join(git_dir).simplify_path()
	var head := _read_head(git_dir)
	if not head.begins_with("ref:"):
		return head.substr(0, 7) if head.length() >= 7 else head
	var ref := head.substr(4).strip_edges()
	var ref_path := git_dir.path_join(ref)
	if not FileAccess.file_exists(ref_path):
		var common := git_dir.path_join("commondir")
		if FileAccess.file_exists(common):
			var common_dir := FileAccess.get_file_as_string(common).strip_edges()
			if not common_dir.is_absolute_path():
				common_dir = git_dir.path_join(common_dir).simplify_path()
			ref_path = common_dir.path_join(ref)
	if not FileAccess.file_exists(ref_path):
		return ""
	var value := FileAccess.get_file_as_string(ref_path).strip_edges()
	return value.substr(0, 7) if value.length() >= 7 else value


func _read_head(git_dir: String) -> String:
	var head := git_dir.path_join("HEAD")
	if not FileAccess.file_exists(head):
		return ""
	return FileAccess.get_file_as_string(head).strip_edges()


static func _remove_tree(path: String) -> void:
	if path.is_empty():
		return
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
