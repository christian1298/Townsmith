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
#
# --json prints exactly one compact JSON object on stdout instead of the text
# form (the optional settings path is never echoed):
#   {"status":"ok","mode":"ask","capture":true}
# `--mode --json` exits 0. `--capture --json` keeps the capture exit status
# (0 when allowed, 1 when off) and prints the same object; `status` describes
# the query, `capture` and the exit status carry the consent decision.
# Bad arguments exit 2 with a bounded stderr diagnostic; when an exact --json
# or a malformed --json=VALUE was supplied, stdout also gets:
#   {"status":"error","code":"invalid_arguments","message":"<bounded text>"}
# Duplicate flags, --json=VALUE, --mode=VALUE, --capture=VALUE, unknown flags,
# a second settings path, and a settings path without --mode/--capture are
# rejected. --help/-h prints the text usage and exits 0.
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
	JSON=0
	JSON_HINT=0
	MODE=""
	SETTINGS=""
	SETTINGS_SET=0
	MODE_VALUE=""
	CAPTURE_JSON=false

	# An exact --json, or a malformed --json=VALUE, means argument errors also
	# get the JSON error object on stdout.
	for arg in "$@"; do
		case "$arg" in
			--json | --json=*) JSON_HINT=1 ;;
		esac
	done

	usage() {
		echo "usage: $(basename "$0") --mode [settings.cfg] | --capture [settings.cfg]" >&2
	}

	# Collapse a diagnostic to one bounded line.
	bound_text() {
		local text="$1" limit="${2:-240}"
		text="${text//$'\n'/ }"
		text="${text//$'\r'/ }"
		text="${text//$'\t'/ }"
		if (( ${#text} > limit )); then
			text="${text:0:limit-3}..."
		fi
		printf '%s' "$text"
	}

	json_escape() {
		local value="$1"
		value="${value//\\/\\\\}"
		value="${value//\"/\\\"}"
		value="${value//$'\n'/ }"
		value="${value//$'\r'/ }"
		value="${value//$'\t'/ }"
		printf '%s' "$value"
	}

	emit_error_json() {
		local message
		message="$(bound_text "$1")"
		printf '{"status":"error","code":"invalid_arguments","message":"%s"}\n' \
			"$(json_escape "$message")"
	}

	# Strict CLI failure: bounded stderr, plus JSON on stdout when requested.
	cli_error() {
		local message
		message="$(bound_text "$1")"
		printf 'privacy_consent: %s\n' "$message" >&2
		usage
		if (( JSON_HINT )); then
			emit_error_json "$message"
		fi
		exit 2
	}

	# No arguments keeps the historical usage-only exit.
	if [[ $# -eq 0 ]]; then
		usage
		exit 2
	fi

	while [[ $# -gt 0 ]]; do
		case "$1" in
			--mode | --capture)
				if [[ "$MODE" == "$1" ]]; then
					cli_error "duplicate argument: $1"
				elif [[ -n "$MODE" ]]; then
					cli_error "cannot combine $MODE and $1"
				fi
				MODE="$1"
				shift
				;;
			--json)
				if (( JSON )); then
					cli_error "duplicate argument: --json"
				fi
				JSON=1
				shift
				;;
			--json=* | --mode=* | --capture=*)
				cli_error "invalid argument: $1"
				;;
			--help | -h)
				sed -n '2,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
				exit 0
				;;
			-*)
				cli_error "unknown argument: $1"
				;;
			*)
				if [[ -z "$MODE" || "$SETTINGS_SET" -eq 1 ]]; then
					cli_error "unexpected positional argument: $1"
				fi
				SETTINGS="$1"
				SETTINGS_SET=1
				shift
				;;
		esac
	done

	if [[ -z "$MODE" ]]; then
		cli_error "missing --mode or --capture"
	fi

	MODE_VALUE="$(privacy_mode_from_settings "$SETTINGS")"
	if privacy_capture_enabled "$MODE_VALUE"; then
		CAPTURE_JSON=true
	fi

	if (( JSON )); then
		printf '{"status":"ok","mode":"%s","capture":%s}\n' "$MODE_VALUE" "$CAPTURE_JSON"
	elif [[ "$MODE" == "--mode" ]]; then
		printf '%s\n' "$MODE_VALUE"
	fi

	if [[ "$MODE" == "--capture" && "$CAPTURE_JSON" == false ]]; then
		exit 1
	fi
fi
