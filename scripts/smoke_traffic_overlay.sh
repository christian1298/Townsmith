#!/usr/bin/env bash
# Headless contract for the F7 traffic congestion heatmap metric.
#
# Runs the real world scene in a private user directory and drives the existing
# overlay: no road store -> unavailable(code), a road with no workers -> empty,
# a completed home/workplace commute -> nonzero cells/legend/peak, the 0.5 s
# refresh cadence, metric switching, hide/reopen retention, and the LB/RB pad
# taps. Also checks the EN/DE heatmap table.
#
# Success:
#   TRAFFIC_OVERLAY status=ok checks=<n> metric=1 peak=1 empty=1 unavailable=1 legend=1 pad=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^TRAFFIC_OVERLAY status=ok checks=[0-9]+ metric=1 peak=1 empty=1 unavailable=1 legend=1 pad=1$'

run_overlay() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		-s res://traffic_overlay_smoke.gd -- --traffic-overlay-smoke 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Traffic overlay smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Traffic overlay smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^TRAFFIC_OVERLAY status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Traffic overlay smoke failed: no TRAFFIC_OVERLAY status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Traffic overlay contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_overlay "$SMOKE_DIR/first.marker"
run_overlay "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Traffic overlay smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Traffic overlay smoke failed: locale table is not green" >&2
	exit 1
fi

echo "TRAFFIC_OVERLAY_SMOKE OK ${FIRST_MARKER#TRAFFIC_OVERLAY }"
