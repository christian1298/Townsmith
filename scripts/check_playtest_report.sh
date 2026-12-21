#!/usr/bin/env bash
# Summarize Q-101 and M0 playtest capture reports
# (docs/66 - Playtest Kit.md §9; docs/playtest/README.md).
#
# With no arguments, reads every *.json in docs/playtest/ and prints the
# aggregate plus the machine-readable marker:
#
#   PLAYTEST_SUMMARY reports=N completed=N issues=N status=ok|partial
#
# Explicit arguments:
#
#   ./scripts/check_playtest_report.sh path/to/q101_capture.json
#   ./scripts/check_playtest_report.sh path/to/m0_capture.json
#   ./scripts/check_playtest_report.sh docs/playtest --markdown /tmp/summary.md
#   ./scripts/check_playtest_report.sh --json path/to/q101_capture.json
#   ./scripts/check_playtest_report.sh --self-test
#
# --json emits one compact deterministic JSON summary on stdout instead of the
# text aggregate. Strict CLI parsing rejects --json=VALUE, duplicate --json,
# unknown flags, and stray positionals with exit 2; errors with --json print a
# bounded deterministic JSON error object on stdout and exit 2.
#
# Captures exported by godot/playtest_capture.tscn (default Q-101 or
# `--profile m0`) default to user:// (Linux:
# ~/.local/share/godot/app_userdata/"Townsmith Phase 0"/q101_playtest_*.json),
# or wherever --output pointed. Copy the files to keep into docs/playtest/:
#
#   mkdir -p docs/playtest
#   cp ~/.local/share/godot/app_userdata/"Townsmith Phase 0"/q101_playtest_*.json \
#       docs/playtest/
#   ./scripts/check_playtest_report.sh
#
# Env:
#   PLAYTEST_DIR    report directory (default docs/playtest)
#   PLAYTEST_MD     write the Markdown aggregate to this path
#   PLAYTEST_JSON   write the deterministic JSON aggregate to this path
#
# Exit: 0 = reports read (marker status is ok or partial); 2 = no reports,
# malformed/unsupported input, invalid arguments, or an unwritable output path.
# A failure prints PLAYTEST_SUMMARY_ERROR (or wrapper diagnostics) and no
# marker; with --json it also prints one JSON error object on stdout.
#
# The summarizer is measurement-free and observation-only. It counts what an
# observer already recorded; it does not run the route or answer Q-101.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PY="$ROOT/scripts/summarize_playtest.py"
REPORT_DIR="${PLAYTEST_DIR:-$ROOT/docs/playtest}"

if [[ ! -f "$PY" ]]; then
	echo "check_playtest_report: missing $PY" >&2
	exit 2
fi

json_hint=0
for arg in "$@"; do
	case "$arg" in
		--json|--json=*) json_hint=1 ;;
	esac
done

emit_cli_error_json() {
	local code="$1"
	local message="$2"
	local path="${3:-arguments}"
	JSON_ERROR_CODE="$code" \
		JSON_ERROR_MESSAGE="$message" \
		JSON_ERROR_PATH="$path" \
		python3 - <<'PY'
import json
import os


def bound(value, limit):
    text = " ".join(str(value).split())
    if len(text) > limit:
        text = text[: limit - 3] + "..."
    return text


payload = {
    "check_schema": 1,
    "tool": "check_playtest_report",
    "status": "error",
    "passed": False,
    "failed": True,
    "code": bound(os.environ["JSON_ERROR_CODE"], 64),
    "path": bound(os.environ["JSON_ERROR_PATH"], 240),
    "error": bound(os.environ["JSON_ERROR_MESSAGE"], 512),
    "marker": "",
}
print(json.dumps(payload, ensure_ascii=True, sort_keys=True, separators=(",", ":")))
PY
}

cli_error() {
	local code="$1"
	local message="$2"
	local path="${3:-arguments}"
	echo "check_playtest_report: $message" >&2
	if [[ "$json_hint" == "1" ]]; then
		emit_cli_error_json "$code" "$message" "$path"
	fi
	exit 2
}

JSON=0
SELF_TEST=0
MARKDOWN=""
MARKDOWN_SET=0
REPORTS=()

while [[ $# -gt 0 ]]; do
	case "$1" in
		--json)
			if [[ "$JSON" == "1" ]]; then
				cli_error duplicate_json "duplicate argument: --json"
			fi
			JSON=1
			shift
			;;
		--json=*)
			cli_error invalid_json_value "invalid argument: $1"
			;;
		--self-test)
			if [[ "$SELF_TEST" == "1" ]]; then
				cli_error duplicate_self_test "duplicate argument: --self-test"
			fi
			SELF_TEST=1
			shift
			;;
		--markdown)
			if [[ "$MARKDOWN_SET" == "1" ]]; then
				cli_error duplicate_markdown "duplicate argument: --markdown"
			fi
			if [[ $# -lt 2 || "$2" == --* ]]; then
				cli_error missing_markdown_value "missing value for --markdown"
			fi
			MARKDOWN="$2"
			MARKDOWN_SET=1
			shift 2
			;;
		--markdown=*)
			if [[ "$MARKDOWN_SET" == "1" ]]; then
				cli_error duplicate_markdown "duplicate argument: --markdown"
			fi
			MARKDOWN="${1#--markdown=}"
			if [[ -z "$MARKDOWN" ]]; then
				cli_error missing_markdown_value "missing value for --markdown"
			fi
			MARKDOWN_SET=1
			shift
			;;
		--help|-h)
			# Preserve the Python summarizer's argparse help behavior.
			exec python3 "$PY" --help
			;;
		--)
			cli_error unknown_option "unknown argument: $1"
			;;
		-*)
			cli_error unknown_option "unknown argument: $1"
			;;
		*)
			REPORTS+=("$1")
			shift
			;;
	esac
done

if [[ "$SELF_TEST" == "1" ]]; then
	if [[ ${#REPORTS[@]} -gt 0 ]]; then
		cli_error unexpected_positional "unexpected positional argument: ${REPORTS[0]}"
	fi
	if [[ "$MARKDOWN_SET" == "1" ]]; then
		cli_error invalid_argument "--markdown cannot be combined with --self-test"
	fi
	if [[ "$JSON" == "1" ]]; then
		exec python3 "$PY" --self-test --stdout-json
	fi
	exec python3 "$PY" --self-test
fi

if [[ "$JSON" == "1" ]]; then
	if [[ ${#REPORTS[@]} -eq 0 ]]; then
		shopt -s nullglob
		REPORTS=("$REPORT_DIR"/*.json)
		shopt -u nullglob
		if [[ ${#REPORTS[@]} -eq 0 ]]; then
			cli_error no_reports "no capture reports in $REPORT_DIR" "$REPORT_DIR"
		fi
	fi
	ARGS=(--stdout-json)
	if [[ "$MARKDOWN_SET" == "1" ]]; then
		ARGS+=(--markdown "$MARKDOWN")
	fi
	exec python3 "$PY" "${REPORTS[@]}" "${ARGS[@]}"
fi

# No arguments: summarize the report directory and honor the env overrides.
if [[ ${#REPORTS[@]} -eq 0 && "$MARKDOWN_SET" == "0" ]]; then
	shopt -s nullglob
	REPORTS=("$REPORT_DIR"/*.json)
	shopt -u nullglob
	if [[ ${#REPORTS[@]} -eq 0 ]]; then
		cat >&2 <<EOF
check_playtest_report: no capture reports in $REPORT_DIR

Usage:
  ./scripts/check_playtest_report.sh [REPORT...] [--markdown PATH] [--json PATH]

With no REPORT, every *.json in the report directory is summarized (default:
docs/playtest). Export a capture from godot/playtest_capture.tscn (F7; add
`--profile m0` for the M0 First Settlement route) and copy it into that
directory, or pass the exported file or directory explicitly.

  user:// path (Linux):
    ~/.local/share/godot/app_userdata/Townsmith Phase 0/q101_playtest_*.json

  ./scripts/check_playtest_report.sh \\
    ~/.local/share/godot/app_userdata/"Townsmith Phase 0"/q101_playtest_*.json

  # Fixtures and tool checks:
  ./scripts/check_playtest_report.sh --self-test

Expected marker:
  PLAYTEST_SUMMARY reports=N completed=N issues=N status=ok|partial

A summary is not a playtest: a human must run the Q-101 or M0 session and
record it in docs/66 §8 or docs/playtest/README.md before this wrapper has
anything to aggregate.
EOF
		exit 2
	fi

	ARGS=("$REPORT_DIR")
	if [[ -n "${PLAYTEST_MD:-}" ]]; then
		ARGS+=(--markdown "$PLAYTEST_MD")
	fi
	if [[ -n "${PLAYTEST_JSON:-}" ]]; then
		ARGS+=(--json "$PLAYTEST_JSON")
	fi
	exec python3 "$PY" "${ARGS[@]}"
fi

# Explicit arguments without --json: preserve the historical forwarding path.
ARGS=()
if [[ "$MARKDOWN_SET" == "1" ]]; then
	ARGS+=(--markdown "$MARKDOWN")
fi
if [[ ${#REPORTS[@]} -gt 0 ]]; then
	exec python3 "$PY" "${REPORTS[@]}" "${ARGS[@]}"
fi
exec python3 "$PY" "${ARGS[@]}"
