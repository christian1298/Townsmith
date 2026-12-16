#!/usr/bin/env bash
# Deterministic civic service staffing readiness smoke (docs/101, docs/100).
#
# Builds the debug GDExtension, imports once (with the usual single retry for
# a clean worktree), runs the staffing fixture twice headless, and requires the
# same marker both times. Also checks the EN/DE world table so the new section
# keys cannot land in only one locale.
#
# Success:
#   SERVICE_STAFFING status=ok checks=<n> staffed=1 short=1 empty=1 missing=1 warn=1 dedupe=1 readonly=1 pad=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^SERVICE_STAFFING status=ok checks=[0-9]+ staffed=1 short=1 empty=1 missing=1 warn=1 dedupe=1 readonly=1 pad=1 i18n=1$'

run_staffing() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" res://service_staffing_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $godot_status -ne 0 ]]; then
		echo "Service staffing smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Service staffing smoke failed: missing translation key" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^SERVICE_STAFFING status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Service staffing smoke failed: no SERVICE_STAFFING status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Service staffing smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_staffing "$SMOKE_DIR/first.marker"
run_staffing "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Service staffing smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Service staffing smoke failed: locale table is not green" >&2
	exit 1
fi

echo "SERVICE_STAFFING_SMOKE OK ${FIRST_MARKER#SERVICE_STAFFING }"
