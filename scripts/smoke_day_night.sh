#!/usr/bin/env bash
# Headless contract for the visual day/night cycle (docs/100, docs/102).
#
# Runs the standalone GDScript contract and requires the exact marker:
#   DAY_NIGHT status=ok checks=<n> noon=1 dusk=1 night=1 floor=1 off=1 frozen=1 persist=1
#
# The checks cover the sun/moon angle, energy, and warm/cool colour ordering at
# noon, dusk, and midnight; the night ambient floor; Off pinning noon; a paused
# clock leaving the light unchanged; and `[gameplay] day_night` persistence.
# It also reports the measured per-apply cost and the one-light expectation.
# No display, socket, save, or human input is required.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# Godot 4.7 can abort the first headless import in a clean worktree. Retry once.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	--script res://day_night_smoke.gd 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT" >&2
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Day/night smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^DAY_NIGHT ' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^DAY_NIGHT status=ok checks=[0-9]+ noon=1 dusk=1 night=1 floor=1 off=1 frozen=1 persist=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Day/night smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
if ! grep -q '^DAY_NIGHT_COST updates=20000 ' <<<"$OUTPUT"; then
	echo "Day/night smoke did not report its cost line" >&2
	exit 1
fi

printf '%s\n' "$LINE"
