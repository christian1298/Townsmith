#!/usr/bin/env bash
# Shared crash-consent predicate for the local crash wrapper (docs/107).
#
# `scripts/crash_report.sh` sources this file, and
# `scripts/smoke_privacy_consent.sh` drives the CLI form. Keeping the tokens
# and the `off` check here means the wrapper, the menu, and the smoke cannot
# drift; the Godot side mirrors these three modes in `godot/privacy_consent.gd`.
#
# Usage:
#   scripts/privacy_consent.sh --mode [settings.cfg]    # prints off|ask|always
#   scripts/privacy_consent.sh --capture [settings.cfg] # exit 0 if allowed
#
# Missing files, missing keys, malformed sections, and unknown tokens all
# resolve to `ask` (the default). The parser is deliberately small: Godot's
# ConfigFile writes `[privacy] crash_reports="ask"`, one key per line.
set -euo pipefail

PRIVACY_DEFAULT="${PRIVACY_DEFAULT:-ask}"
PRIVACY_MODES="off ask always"


## One of off/ask/always; anything else is the default.
privacy_sanitize_mode() {
	local mode
	mode="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]"'"'")"
	case "$mode" in
		off|ask|always) printf '%s\n' "$mode" ;;
		*) printf '%s\n' "$PRIVACY_DEFAULT" ;;
	esac
}


## Read `[privacy] crash_reports` from a Godot ConfigFile. Prints a sanitized
## mode even when the file or key is absent.
privacy_mode_from_settings() {
	local path="${1:-}" mode=""
	if [[ -n "$path" && -f "$path" ]]; then
		mode="$(awk '
			function trim(value) {
				sub(/^[[:space:]]+/, "", value)
				sub(/[[:space:]]+$/, "", value)
				return value
			}
			/^[[:space:]]*\[/ {
				section = $0
				sub(/^[[:space:]]*\[/, "", section)
				sub(/\][[:space:]]*$/, "", section)
				next
			}
			section == "privacy" {
				line = $0
				sub(/#.*/, "", line)
				if (line ~ /^[[:space:]]*crash_reports[[:space:]]*=/) {
					sub(/^[^=]*=/, "", line)
					line = trim(line)
					sub(/^"/, "", line)
					sub(/"$/, "", line)
					sub(/^'\''/, "", line)
					sub(/'\''$/, "", line)
					print line
					exit
				}
			}
		' "$path" 2>/dev/null || true)"
	fi
	privacy_sanitize_mode "$mode"
}


## True (exit 0) when the mode may write a local report.
privacy_capture_enabled() {
	[[ "$(privacy_sanitize_mode "${1:-}")" != "off" ]]
}


if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
	case "${1:-}" in
		--mode)
			privacy_mode_from_settings "${2:-}"
			;;
		--capture)
			if privacy_capture_enabled "$(privacy_mode_from_settings "${2:-}")"; then
				exit 0
			fi
			exit 1
			;;
		--help|-h)
			sed -n '2,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			;;
		*)
			echo "usage: $(basename "$0") --mode [settings.cfg] | --capture [settings.cfg]" >&2
			exit 2
			;;
	esac
fi
