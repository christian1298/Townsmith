extends RefCounted

## Crash-report consent modes (docs/107).
##
## Pure and dependency-free: the menu, `MenuSettings`, the headless privacy
## smoke, and the shell wrapper all decide "may we write a local report?" from
## the same three tokens. There is no upload path in this slice, so the
## predicate only gates local capture; `upload_enabled` is deliberately false
## and named so a future upload slice must change it explicitly.

const MODES := ["off", "ask", "always"]
const DEFAULT_MODE := "ask"
const SETTINGS_SECTION := "privacy"
const SETTINGS_KEY := "crash_reports"


## One of `MODES`; wrong types, unknown tokens, and null fall back to `ask`.
## The write path sanitizes too, so a bad value can never reach the file.
static func sanitize(raw) -> String:
	if typeof(raw) != TYPE_STRING and typeof(raw) != TYPE_STRING_NAME:
		return DEFAULT_MODE
	var value := str(raw).strip_edges().to_lower()
	return value if MODES.has(value) else DEFAULT_MODE


## `off` writes nothing; `ask` and `always` may write a local report.
static func capture_enabled(raw) -> bool:
	return sanitize(raw) != "off"


## `ask` wants the consent copy surfaced before/with the first local capture.
## The report and the Settings hint carry the same copy today.
static func should_prompt(raw) -> bool:
	return sanitize(raw) == "ask"


## No telemetry or crash upload exists in this slice. Kept explicit so a
## future upload path cannot be mistaken for enabled behaviour.
static func upload_enabled(_raw) -> bool:
	return false


## OptionButton index for a sanitized mode, always valid.
static func mode_index(raw) -> int:
	return MODES.find(sanitize(raw))
