#!/usr/bin/env bash
# Wrap a Godot run and capture a local crash/incident report.
#
# Usage:
#   GODOT=/path/to/godot ./scripts/crash_report.sh [godot args...]
#   GODOT=/path/to/godot ./scripts/crash_report.sh --out /tmp/incidents --headless
#   ./scripts/crash_report.sh --settings /path/settings.cfg [godot args...]
#   ./scripts/crash_report.sh --self-test
#
# Every run tees stdout/stderr to crash_reports/logs/godot_<UTC>.log. A non-zero
# exit, including a signal recorded as 128+N, writes crash_reports/crash_<UTC>/
# with report.md, godot.log and environment.txt. The wrapper never uploads
# anything, never copies save contents, and returns the child's exit status so
# callers can gate on it. Reports are local only and gitignored.
#
# The `[privacy] crash_reports` setting (`off`, `ask`, `always`) gates the
# wrapper. `off` runs the child, writes no log or report, and prints
# `CRASH_CONSENT skipped=1 reason=off`. The settings path comes from
# `--settings`, then `TOWNSMITH_SETTINGS`, then the Godot user data directory.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$ROOT/scripts/crash_report.sh"
# shellcheck source=privacy_consent.sh
source "$ROOT/scripts/privacy_consent.sh"
GODOT_BIN="${GODOT:-godot}"
OUT_ROOT="${TOWNSMITH_CRASH_DIR:-$ROOT/crash_reports}"
SETTINGS_FILE="${TOWNSMITH_SETTINGS:-}"
SELF_TEST=0
GODOT_ARGS=()

usage() {
	sed -n '2,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--self-test)
			SELF_TEST=1
			shift
			;;
		--out)
			[[ $# -ge 2 ]] || { echo "--out needs a directory" >&2; exit 2; }
			OUT_ROOT="$2"
			shift 2
			;;
		--out=*)
			OUT_ROOT="${1#--out=}"
			shift
			;;
		--settings)
			[[ $# -ge 2 ]] || { echo "--settings needs a path" >&2; exit 2; }
			SETTINGS_FILE="$2"
			shift 2
			;;
		--settings=*)
			SETTINGS_FILE="${1#--settings=}"
			shift
			;;
		--help|-h)
			usage
			exit 0
			;;
		--)
			shift
			GODOT_ARGS+=("$@")
			break
			;;
		*)
			GODOT_ARGS+=("$1")
			shift
			;;
	esac
done

utc_stamp() {
	date -u +%Y%m%dT%H%M%S%3NZ
}

# Bash reports a signal death as 128+N. Name it for the report; anything else
# is a normal exit status.
signal_name() {
	local status="$1" name
	if (( status > 128 && status < 160 )); then
		name="$(kill -l $((status - 128)) 2>/dev/null || true)"
		name="${name#SIG}"
		printf '%s\n' "${name:-UNKNOWN}"
	else
		printf 'none\n'
	fi
}

user_dir() {
	printf '%s\n' "${TOWNSMITH_USER_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/godot/app_userdata/Townsmith Phase 0}"
}

# `--settings` wins, then `TOWNSMITH_SETTINGS`, then the Godot user directory.
settings_path() {
	printf '%s\n' "${SETTINGS_FILE:-$(user_dir)/settings.cfg}"
}

# Shared environment block: same fields as scripts/collect_logs.sh plus the
# crash-specific result. Duplicated here because that script is unchanged.
write_environment() {
	local out="$1" status="$2" sig="$3"
	{
		echo "collected_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
		echo "report_kind=crash"
		echo "exit_code=$status"
		echo "exit_signal=$sig"
		echo "host=$(uname -srm)"
		echo "cwd=$ROOT"
		echo "git_commit=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
		echo "git_branch=$(git -C "$ROOT" branch --show-current 2>/dev/null || echo unknown)"
		echo "git_dirty=$BUILD_DIRTY"
		echo "godot=${GODOT_BIN}"
		echo "godot_version=${GODOT_VERSION}"
		echo "command=${CHILD_DISPLAY}"
		echo "user_dir=$(user_dir)"
		echo "settings=$(settings_path)"
		echo "crash_reports=${CRASH_MODE}"
		echo "save_dir=$(user_dir)/world_placement"
	} > "$out"
}

# One line per argument, safely quoted for the report.
describe_command() {
	local arg out=""
	for arg in "$@"; do
		printf -v arg '%q' "$arg"
		out+="${out:+ }$arg"
	done
	printf '%s\n' "$out"
}

write_report() {
	local report="$1" status="$2" sig="$3" log="$4"
	{
		echo "# Townsmith incident report"
		echo
		echo "> [!warning] Local only. This directory was written by"
		echo "> \`scripts/crash_report.sh\` and is not uploaded anywhere."
		echo "> Review \`godot.log\` and \`environment.txt\` before sharing."
		echo
		echo "| Field | Value |"
		echo "|---|---|"
		echo "| Captured (UTC) | $(date -u +%Y-%m-%dT%H:%M:%SZ) |"
		echo "| Exit code | \`$status\` |"
		echo "| Signal | \`$sig\` |"
		echo "| Build commit | \`$BUILD_COMMIT\` |"
		echo "| Branch | \`$BUILD_BRANCH\` |"
		echo "| Worktree dirty | \`$BUILD_DIRTY\` |"
		echo "| Godot | \`$GODOT_BIN\` (\`$GODOT_VERSION\`) |"
		echo "| Host | \`$(uname -srm)\` |"
		echo "| Crash consent | \`$CRASH_MODE\` |"
		echo
		echo "## Command"
		echo
		echo '```text'
		echo "godot --path godot $CHILD_DISPLAY"
		echo '```'
		echo
		echo "## Files"
		echo
		echo "- \`godot.log\` — full stdout/stderr of the run (teed live)."
		echo "- \`environment.txt\` — collected_at, exit code/signal, git, Godot, user paths."
		echo
		echo "## Consent"
		echo
		echo "The settings file recorded \`[privacy] crash_reports=$CRASH_MODE\`."
		echo "Local crash reports only. Off: none. Ask: after a crash. Always:"
		echo "automatic. No upload. This wrapper has no network or upload path;"
		echo "review the log and environment before sharing them."
		echo
		echo "## Next steps"
		echo
		echo "1. Read the log tail below; correlate with the last action before the exit."
		echo "2. Attach this directory (or its three files) to the bug report."
		echo "3. For settings and save-slot checksums, run"
		echo "   \`./scripts/collect_logs.sh --log <this-dir>/godot.log\`."
		echo "4. Save JSON is never copied unless you pass \`--include-saves\`"
		echo "   to \`collect_logs.sh\`; the wrapper itself copies no player data."
		echo "5. Nothing is sent over the network and no crash is uploaded."
		echo
		echo "## Log tail (last 40 lines)"
		echo
		echo '```text'
		tail -n 40 "$log" || true
		echo '```'
	} > "$report"
}

# --- self-test -------------------------------------------------------------
# Runs the wrapper twice against simulated children (fail, clean) and once
# against a self-signalling child, then asserts the files and markers.
self_test() {
	local tmp failures=0
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-crash-report.XXXXXX")"
	trap "rm -rf '$tmp'" EXIT
	mkdir -p "$tmp/out"

	fail() {
		echo "CRASH_REPORT_SELFTEST case=$CASE status=failed check=$1" >&2
		failures=$((failures + 1))
	}

	run_case() {
		local label="$1" child="$2" expected_status="$3" expected_kind="$4"
		local out="$tmp/$label.out" status=0 marker path before after
		local expected_code="$expected_status"
		CASE="$label"
		before="$(find "$tmp/out" -mindepth 1 -maxdepth 1 -type d -name 'crash_*' | wc -l)"

		set +e
		CRASH_REPORT_TEST_CHILD="$child" "$SELF" --out "$tmp/out" >"$out" 2>&1
		status=$?
		set -e
		cat "$out"

		[[ $status -eq $expected_status ]] || fail "exit=$status want=$expected_status"

		if [[ "$expected_kind" == "captured" ]]; then
			marker="$(grep -E '^CRASH_REPORT status=captured ' "$out" | tail -1 || true)"
			[[ -n "$marker" ]] || { fail "marker-captured"; return; }
			path="${marker#CRASH_REPORT status=captured path=}"
			[[ "$path" == *" exit="* ]] || { fail "marker-shape"; return; }
			local marker_exit="${path##*exit=}"
			path="${path% exit=*}"
			[[ "$marker_exit" == "$expected_code" ]] || fail "marker-exit=$marker_exit"
			[[ -d "$path" ]] || { fail "report-dir"; return; }
			[[ "$(basename "$path")" =~ ^crash_[0-9]{8}T[0-9]{6}[0-9]{3}Z(_[0-9]+)?$ ]] ||
				fail "report-name=$(basename "$path")"
			local f
			for f in report.md godot.log environment.txt; do
				[[ -s "$path/$f" ]] || fail "missing-$f"
			done
			[[ -s "$path/report.md" ]] && {
				grep -q "^| Exit code | \`$expected_code\` |$" "$path/report.md" || fail "report-exit"
				grep -q "^| Signal | \`$EXPECTED_SIGNAL\` |$" "$path/report.md" || fail "report-signal"
				grep -q '^> \[!warning\] Local only\.' "$path/report.md" || fail "report-local-only"
			}
			[[ -s "$path/environment.txt" ]] && {
				grep -q "^exit_code=$expected_code$" "$path/environment.txt" || fail "env-exit"
				grep -q "^exit_signal=$EXPECTED_SIGNAL$" "$path/environment.txt" || fail "env-signal"
				grep -q '^git_commit=' "$path/environment.txt" || fail "env-commit"
				grep -q '^godot_version=' "$path/environment.txt" || fail "env-godot"
			}
			[[ -s "$path/godot.log" ]] && {
				grep -q "$CHILD_MARKER" "$path/godot.log" || fail "log-tee"
			}
		else
			marker="$(grep -E '^CRASH_REPORT status=clean ' "$out" | tail -1 || true)"
			[[ -n "$marker" ]] || { fail "marker-clean"; return; }
			path="${marker#CRASH_REPORT status=clean path=}"
			[[ -f "$path" ]] || { fail "clean-log"; return; }
			[[ -s "$path" ]] || fail "clean-log-empty"
			grep -q "$CHILD_MARKER" "$path" || fail "clean-log-tee"
			after="$(find "$tmp/out" -mindepth 1 -maxdepth 1 -type d -name 'crash_*' | wc -l)"
			[[ "$before" == "$after" ]] || fail "clean-created-report"
		fi
	}

	EXPECTED_SIGNAL=none CHILD_MARKER='child-fail-marker'
	run_case fail 'printf "child-fail-marker\n"; printf "simulated failure\n" >&2; exit 7' 7 captured
	EXPECTED_SIGNAL=TERM CHILD_MARKER='child-signal-marker'
	run_case signal 'printf "child-signal-marker\n"; kill -TERM $$' 143 captured
	EXPECTED_SIGNAL=none CHILD_MARKER='child-clean-marker'
	run_case clean 'printf "child-clean-marker\n"; exit 0' 0 clean

	# The clean case must not have written a crash report, and the two captured
	# cases must be distinct directories.
	[[ "$(find "$tmp/out" -mindepth 1 -maxdepth 1 -type d -name 'crash_*' | wc -l)" -eq 2 ]] ||
		fail "report-count"

	# `[privacy] crash_reports=off` still runs the child but writes nothing.
	CASE=consent_off
	local off_settings="$tmp/off.cfg" off_out="$tmp/off.out" off_status=0
	printf '[settings]\nversion=1\n\n[privacy]\ncrash_reports="off"\n' > "$off_settings"
	set +e
	TOWNSMITH_SETTINGS="$off_settings" CRASH_REPORT_TEST_CHILD='printf "off-child-marker\n"; exit 9' \
		"$SELF" --out "$tmp/out" >"$off_out" 2>&1
	off_status=$?
	set -e
	cat "$off_out"
	[[ $off_status -eq 9 ]] || fail "consent-off-exit=$off_status"
	grep -qx 'CRASH_CONSENT skipped=1 reason=off' "$off_out" || fail "consent-off-marker"
	[[ "$(find "$tmp/out" -mindepth 1 -maxdepth 1 -type d -name 'crash_*' | wc -l)" -eq 2 ]] ||
		fail "consent-off-report"
	[[ "$(find "$tmp/out" -mindepth 1 -maxdepth 1 -type f -name 'godot_*' | wc -l)" -eq 0 ]] ||
		fail "consent-off-log"

	if [[ $failures -ne 0 ]]; then
		echo "CRASH_REPORT_SELFTEST status=failed failures=$failures" >&2
		exit 1
	fi
	echo "CRASH_REPORT_SELFTEST status=ok cases=4 captured=2 clean=1 signal=1 consent=1"
}

if [[ $SELF_TEST -eq 1 ]]; then
	self_test
	exit 0
fi

# --- build identity and toolchain (captured before the run) -----------------
BUILD_COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
BUILD_BRANCH="$(git -C "$ROOT" branch --show-current 2>/dev/null || echo unknown)"
if [[ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null || true)" ]]; then
	BUILD_DIRTY=yes
else
	BUILD_DIRTY=no
fi
GODOT_VERSION="not-found"
if command -v "$GODOT_BIN" >/dev/null 2>&1; then
	GODOT_VERSION="$("$GODOT_BIN" --version 2>/dev/null | head -1 || true)"
	[[ -n "$GODOT_VERSION" ]] || GODOT_VERSION=unknown
fi

# Test-only hook: scripts/smoke_crash_report.sh drives the wrapper through
# --self-test, which sets this so no Godot install is required.
if [[ -n "${CRASH_REPORT_TEST_CHILD:-}" ]]; then
	CHILD_DISPLAY="<simulated: $CRASH_REPORT_TEST_CHILD>"
else
	CHILD_DISPLAY="$(describe_command ${GODOT_ARGS[@]+"${GODOT_ARGS[@]}"})"
	if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
		echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
		exit 127
	fi
fi

# The menu and this wrapper share `[privacy] crash_reports`; `off` must not
# create the log directory or a report, but the wrapped process still runs.
CRASH_MODE="$(privacy_mode_from_settings "$(settings_path)")"
if ! privacy_capture_enabled "$CRASH_MODE"; then
	echo "CRASH_CONSENT skipped=1 reason=off"
	set +e
	if [[ -n "${CRASH_REPORT_TEST_CHILD:-}" ]]; then
		bash -c "$CRASH_REPORT_TEST_CHILD"
		STATUS=$?
	else
		"$GODOT_BIN" --path "$ROOT/godot" ${GODOT_ARGS[@]+"${GODOT_ARGS[@]}"}
		STATUS=$?
	fi
	set -e
	exit "$STATUS"
fi

mkdir -p "$OUT_ROOT/logs"
OUT_ROOT="$(cd "$OUT_ROOT" && pwd)"
STAMP="$(utc_stamp)"
RUN_LOG="$OUT_ROOT/logs/godot_$STAMP.log"
[[ -e "$RUN_LOG" ]] && RUN_LOG="$OUT_ROOT/logs/godot_${STAMP}_$$.log"
REPORT="$OUT_ROOT/crash_$STAMP"
[[ -e "$REPORT" ]] && REPORT="$OUT_ROOT/crash_${STAMP}_$$"

echo "CRASH_REPORT_RUN status=started log=$RUN_LOG commit=$BUILD_COMMIT" >&2

set +e
if [[ -n "${CRASH_REPORT_TEST_CHILD:-}" ]]; then
	bash -c "$CRASH_REPORT_TEST_CHILD" 2>&1 | tee "$RUN_LOG"
	STATUS=${PIPESTATUS[0]}
else
	"$GODOT_BIN" --path "$ROOT/godot" ${GODOT_ARGS[@]+"${GODOT_ARGS[@]}"} 2>&1 | tee "$RUN_LOG"
	STATUS=${PIPESTATUS[0]}
fi
set -e

SIGNAL="$(signal_name "$STATUS")"

if [[ $STATUS -eq 0 ]]; then
	echo "CRASH_REPORT status=clean path=$RUN_LOG"
	exit 0
fi

mkdir -p "$REPORT"
mv "$RUN_LOG" "$REPORT/godot.log"
LOG="$REPORT/godot.log"
write_environment "$REPORT/environment.txt" "$STATUS" "$SIGNAL"
write_report "$REPORT/report.md" "$STATUS" "$SIGNAL" "$LOG"

# `ask` shows the consent copy on the first captured crash. The same copy is
# in Settings; the menu reads the setting, this file is the local record.
if [[ "$CRASH_MODE" == "ask" && ! -e "$OUT_ROOT/CONSENT.txt" ]]; then
	{
		echo "Townsmith crash reports are local only."
		echo "Off: none. Ask: after a crash. Always: automatic. No upload."
		echo "This build has no telemetry or network upload path."
		echo "Delete crash_reports/ and log_bundles/ to remove local evidence."
	} > "$OUT_ROOT/CONSENT.txt"
	echo "CRASH_CONSENT mode=ask notice=first"
fi

echo "CRASH_REPORT status=captured path=$REPORT exit=$STATUS"
exit "$STATUS"
