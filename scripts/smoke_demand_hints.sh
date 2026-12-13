#!/usr/bin/env bash
# Headless contract for the KEY_F spatial demand hints overlay.
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), runs the fixture scene twice headless, and requires the same
# marker both times. The static EN/DE table check runs here too, so the new
# hints keys cannot land in only one locale.
#
# Success:
#   DEMAND_HINTS status=ok checks=<n> hints=1 off=1 empty=1 both=1 jobs=1 legend=1 pad=1
#   DEMAND_HINTS_SMOKE status=ok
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

CONTRACT='^DEMAND_HINTS status=ok checks=[0-9]+ hints=1 off=1 empty=1 both=1 jobs=1 legend=1 pad=1$'

run_hints() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://demand_hints_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Demand hints smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Demand hints smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fq 'DEMAND_HINTS_SMOKE status=ok' <<<"$output"; then
		echo "Demand hints smoke failed: no DEMAND_HINTS_SMOKE status=ok" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^DEMAND_HINTS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Demand hints smoke failed: no DEMAND_HINTS status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Demand hints smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_hints "$SMOKE_DIR/first.marker"
run_hints "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Demand hints smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Demand hints smoke failed: locale table is not green" >&2
	exit 1
fi

echo "DEMAND_HINTS_SMOKE OK ${FIRST_MARKER#DEMAND_HINTS }"
