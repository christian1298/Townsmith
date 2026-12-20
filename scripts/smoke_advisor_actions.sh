#!/usr/bin/env bash
# Headless contract for actionable F1 advisor rows (docs/57, docs/101, B-101).
#
# Builds the debug GDExtension, imports once with the usual single retry for a
# clean worktree, runs `godot/advisor_actions_smoke.tscn` twice under a temp
# XDG_DATA_HOME, requires the exact marker plus identical output, and checks the
# static EN/DE table and pseudo-locale guard.
#
# Success:
#   ADVISOR_ACTIONS status=ok checks=<n> rows=1 act=1 focus=1 missing=1 readonly=1 pad=1 i18n=1
#   ADVISOR_DISMISS status=ok checks=<n> dismiss=1 isolate=1 rearm=1 focus=1 pad=1 i18n=1
#   ADVISOR_HISTORY status=ok checks=<n> persist=1 reload=1 isolate=1 history=1 rearm=1 clear=1 pad=1 i18n=1
#   ADVISOR_MUTE status=ok checks=<n> mute=1 persist=1 reload=1 isolate=1 history=1 clear=1 pad=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^ADVISOR_ACTIONS status=ok checks=[0-9]+ rows=1 act=1 focus=1 missing=1 readonly=1 pad=1 i18n=1$'
DISMISS_CONTRACT='^ADVISOR_DISMISS status=ok checks=[0-9]+ dismiss=1 isolate=1 rearm=1 focus=1 pad=1 i18n=1$'
HISTORY_CONTRACT='^ADVISOR_HISTORY status=ok checks=[0-9]+ persist=1 reload=1 isolate=1 history=1 rearm=1 clear=1 pad=1 i18n=1$'
MUTE_CONTRACT='^ADVISOR_MUTE status=ok checks=[0-9]+ mute=1 persist=1 reload=1 isolate=1 history=1 clear=1 pad=1 i18n=1$'

run_smoke() {
	local log="$1"
	local data_dir
	data_dir="$(mktemp -d "$SMOKE_DIR/data.XXXXXX")"
	local output
	local godot_status
	set +e
	output="$(TOWNSMITH_PROFILE="" XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://advisor_actions_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Advisor actions smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Advisor actions smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker dismiss_marker history_marker mute_marker
	marker="$(grep '^ADVISOR_ACTIONS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Advisor actions smoke failed: no ADVISOR_ACTIONS status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Advisor actions smoke contract mismatch: $marker" >&2
		exit 1
	fi
	dismiss_marker="$(grep '^ADVISOR_DISMISS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$dismiss_marker" ]]; then
		echo "Advisor actions smoke failed: no ADVISOR_DISMISS status marker" >&2
		exit 1
	fi
	if [[ ! "$dismiss_marker" =~ $DISMISS_CONTRACT ]]; then
		echo "Advisor dismiss smoke contract mismatch: $dismiss_marker" >&2
		exit 1
	fi
	history_marker="$(grep '^ADVISOR_HISTORY status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$history_marker" ]]; then
		echo "Advisor actions smoke failed: no ADVISOR_HISTORY status marker" >&2
		exit 1
	fi
	if [[ ! "$history_marker" =~ $HISTORY_CONTRACT ]]; then
		echo "Advisor history smoke contract mismatch: $history_marker" >&2
		exit 1
	fi
	mute_marker="$(grep '^ADVISOR_MUTE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$mute_marker" ]]; then
		echo "Advisor actions smoke failed: no ADVISOR_MUTE status marker" >&2
		exit 1
	fi
	if [[ ! "$mute_marker" =~ $MUTE_CONTRACT ]]; then
		echo "Advisor mute smoke contract mismatch: $mute_marker" >&2
		exit 1
	fi
	printf '%s\n%s\n%s\n%s\n' "$marker" "$dismiss_marker" "$history_marker" "$mute_marker" >"$log"
}

run_smoke "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Advisor actions smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Advisor actions smoke failed: locale table is not green" >&2
	exit 1
fi

echo "Checking pseudo-locale guard..."
PSEUDO_OUTPUT="$("$ROOT/scripts/smoke_pseudo_guard.sh")"
printf '%s\n' "$PSEUDO_OUTPUT"
if ! grep -Fq 'PSEUDO_GUARD status=ok' <<<"$PSEUDO_OUTPUT"; then
	echo "Advisor actions smoke failed: pseudo guard is not green" >&2
	exit 1
fi

echo "ADVISOR_ACTIONS_SMOKE OK"
printf '%s\n' "$FIRST_MARKER"
